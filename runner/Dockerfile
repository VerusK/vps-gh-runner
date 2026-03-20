FROM ghcr.io/actions/actions-runner:latest

USER root

# Install Docker CLI + sudo for docker socket group fix
RUN apt-get update -qq && \
    apt-get install -y -qq curl jq sudo >/dev/null && \
    curl -fsSL https://get.docker.com | sh >/dev/null 2>&1 && \
    echo "runner ALL=(root) NOPASSWD: /usr/sbin/groupadd*, /usr/sbin/usermod*" > /etc/sudoers.d/runner && \
    apt-get clean && rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

USER runner
ENTRYPOINT ["/entrypoint.sh"]
