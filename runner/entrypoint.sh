#!/bin/bash
set -euo pipefail

# Required env vars
: "${ACCESS_TOKEN:?ACCESS_TOKEN is required}"
: "${REPO_URL:?REPO_URL is required}"

RUNNER_NAME="${RUNNER_NAME_PREFIX:-$(hostname)}-$(cat /proc/sys/kernel/random/uuid | cut -c1-8)"
LABELS="${LABELS:-self-hosted,linux,x64}"
RUNNER_DIR="/home/runner"

# Fix Docker socket permissions — match host GID
if [[ -S /var/run/docker.sock ]]; then
    SOCK_GID=$(stat -c '%g' /var/run/docker.sock)
    if ! id -G | grep -qw "$SOCK_GID"; then
        sudo groupadd -g "$SOCK_GID" -o dockerhost 2>/dev/null || true
        sudo usermod -aG dockerhost runner
    fi
fi

# Extract owner/repo from URL
REPO_PATH="${REPO_URL#https://github.com/}"

# Get a fresh registration token from PAT
echo "Obtaining registration token for ${REPO_PATH}..."
REG_TOKEN=$(curl -s -X POST \
    -H "Authorization: token ${ACCESS_TOKEN}" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${REPO_PATH}/actions/runners/registration-token" | jq -r '.token')

if [[ -z "$REG_TOKEN" || "$REG_TOKEN" == "null" ]]; then
    echo "ERROR: Failed to obtain registration token. Check ACCESS_TOKEN permissions." >&2
    exit 1
fi

# Cleanup on exit
cleanup() {
    echo "Removing runner..."
    cd "$RUNNER_DIR"
    REMOVE_TOKEN=$(curl -s -X POST \
        -H "Authorization: token ${ACCESS_TOKEN}" \
        -H "Accept: application/vnd.github+json" \
        "https://api.github.com/repos/${REPO_PATH}/actions/runners/remove-token" | jq -r '.token')
    ./config.sh remove --token "$REMOVE_TOKEN" 2>/dev/null || true
}
trap cleanup SIGTERM SIGINT

# Configure runner
cd "$RUNNER_DIR"
./config.sh \
    --url "$REPO_URL" \
    --token "$REG_TOKEN" \
    --name "$RUNNER_NAME" \
    --labels "$LABELS" \
    --ephemeral \
    --unattended \
    --replace \
    --disableupdate

echo "Runner '${RUNNER_NAME}' configured. Starting..."
./run.sh &
wait $!
