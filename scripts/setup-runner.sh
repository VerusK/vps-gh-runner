#!/usr/bin/env bash
set -euo pipefail

# GitHub Actions Self-Hosted Runner Setup (Docker-based, ephemeral)
# Uses myoung34/github-actions-runner image
#
# Usage:
#   ./scripts/setup-runner.sh --host root@1.2.3.4 --token ghp_xxx --repo owner/repo [--runners 2] [--labels l1,l2] [--remove]

RUNNERS=2
LABELS="self-hosted,linux,x64"
REMOVE=false
BASE_DIR="/opt/github-runners"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Setup GitHub Actions self-hosted runners on a remote VPS via Docker.

Required:
  --host USER@HOST      SSH target (e.g. root@1.2.3.4)
  --token TOKEN         GitHub PAT (fine-grained with Administration: Read & Write)
  --repo OWNER/REPO     GitHub repository (e.g. user/my-project)

Optional:
  --runners N           Number of runner instances (default: 2)
  --labels LABELS       Comma-separated labels (default: self-hosted,linux,x64)
  --remove              Stop and remove runners from VPS

Examples:
  $(basename "$0") --host root@1.2.3.4 --token ghp_xxx --repo myorg/myrepo
  $(basename "$0") --host root@1.2.3.4 --token ghp_xxx --repo myorg/myrepo --runners 4
  $(basename "$0") --host root@1.2.3.4 --repo myorg/myrepo --remove
EOF
    exit 1
}

log() { echo "==> $*"; }
err() { echo "ERROR: $*" >&2; exit 1; }

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --host)    HOST="$2"; shift 2 ;;
        --token)   TOKEN="$2"; shift 2 ;;
        --repo)    REPO="$2"; shift 2 ;;
        --runners) RUNNERS="$2"; shift 2 ;;
        --labels)  LABELS="$2"; shift 2 ;;
        --remove)  REMOVE=true; shift ;;
        -h|--help) usage ;;
        *) err "Unknown option: $1" ;;
    esac
done

[[ -z "${HOST:-}" ]] && err "--host is required"
[[ -z "${REPO:-}" ]] && err "--repo is required"

if [[ "$REMOVE" == "false" && -z "${TOKEN:-}" ]]; then
    err "--token is required for setup (GitHub PAT with repo admin access)"
fi

# Per-repo directory: /opt/github-runners/owner-repo
REPO_SLUG="${REPO//\//-}"
RUNNER_DIR="${BASE_DIR}/${REPO_SLUG}"

SSH_OPTS="-o StrictHostKeyChecking=accept-new -o ConnectTimeout=10"

ssh_cmd() {
    ssh $SSH_OPTS "$HOST" "$@"
}

# ── Remove mode ──────────────────────────────────────────────────────────────
if [[ "$REMOVE" == "true" ]]; then
    log "Removing runners for $REPO from $HOST..."
    ssh_cmd "cd $RUNNER_DIR 2>/dev/null && sudo docker compose down --remove-orphans 2>/dev/null || true; rm -rf $RUNNER_DIR"
    log "Runners for $REPO removed from $HOST ($RUNNER_DIR)"
    exit 0
fi

# ── Validate token format ────────────────────────────────────────────────────
if [[ ! "$TOKEN" =~ ^(ghp_|github_pat_) ]]; then
    echo "WARNING: Token doesn't look like a GitHub PAT (expected ghp_ or github_pat_ prefix)."
    echo "Registration tokens (ghr_) won't work with ephemeral runners — they expire after 1 hour."
    read -rp "Continue anyway? [y/N] " confirm
    [[ "$confirm" =~ ^[Yy]$ ]] || exit 1
fi

# ── Install Docker on VPS if needed ──────────────────────────────────────────
log "Checking Docker on $HOST..."

ssh_cmd bash <<'INSTALL_DOCKER'
if command -v docker &>/dev/null && docker compose version &>/dev/null; then
    echo "Docker and Compose already installed"
    exit 0
fi

echo "Installing Docker..."
export DEBIAN_FRONTEND=noninteractive

sudo apt-get update -qq
sudo apt-get install -y -qq ca-certificates curl gnupg >/dev/null

sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg 2>/dev/null
sudo chmod a+r /etc/apt/keyrings/docker.gpg

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

sudo apt-get update -qq
sudo apt-get install -y -qq docker-ce docker-ce-cli containerd.io docker-compose-plugin >/dev/null

sudo systemctl enable --now docker

# Add current user to docker group
sudo usermod -aG docker $USER
echo "Docker installed successfully (re-login may be needed for docker group)"
INSTALL_DOCKER

# ── Build shared runner image (once) ─────────────────────────────────────────
log "Building runner image on $HOST..."

ssh_cmd "sudo mkdir -p $BASE_DIR && sudo chown \$(id -u):\$(id -g) $BASE_DIR"

# Copy Dockerfile + entrypoint to base dir
scp $SSH_OPTS "$PROJECT_DIR/runner/Dockerfile" "$PROJECT_DIR/runner/entrypoint.sh" "$HOST:$BASE_DIR/"

# Build image (shared across all repos)
ssh_cmd "cd $BASE_DIR && sudo docker build -q -t github-runner:local ."

# ── Deploy per-repo config ───────────────────────────────────────────────────
log "Deploying config for $REPO to $HOST:$RUNNER_DIR..."

ssh_cmd "mkdir -p $RUNNER_DIR"

# Copy docker-compose.yml
scp $SSH_OPTS "$PROJECT_DIR/runner/docker-compose.yml" "$HOST:$RUNNER_DIR/"

# Generate hostname-based prefix
RUNNER_PREFIX=$(ssh_cmd "hostname -s" | tr -d '\n')

# Create .env file with restricted permissions
ssh_cmd bash <<ENV_SCRIPT
cat > $RUNNER_DIR/.env <<EOF
REPO=$REPO
ACCESS_TOKEN=$TOKEN
RUNNER_PREFIX=${RUNNER_PREFIX}-${REPO_SLUG}
LABELS=$LABELS
EOF
chmod 600 $RUNNER_DIR/.env
ENV_SCRIPT

# ── Start runners ────────────────────────────────────────────────────────────
log "Starting $RUNNERS runner(s) for $REPO..."

ssh_cmd "cd $RUNNER_DIR && sudo docker compose up -d --scale runner=$RUNNERS"

# ── Verify ───────────────────────────────────────────────────────────────────
log "Verifying runners..."
sleep 5
ssh_cmd "cd $RUNNER_DIR && sudo docker compose ps"

echo ""
log "Done! $RUNNERS runner(s) deployed on $HOST"
log "Runners will appear in: https://github.com/$REPO/settings/actions/runners"
echo ""
echo "To check status:  ssh $HOST 'cd $RUNNER_DIR && docker compose ps'"
echo "To view logs:     ssh $HOST 'cd $RUNNER_DIR && docker compose logs -f runner'"
echo "To remove:        $(basename "$0") --host $HOST --repo $REPO --remove"
