#!/usr/bin/env bash
# Idempotent provisioner: installs Docker Engine + the Compose plugin.
# Re-running it must be harmless. That is the whole discipline of IaC.
set -euo pipefail

echo "[provision] apt update"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq ca-certificates curl gnupg lsb-release

if ! command -v docker >/dev/null 2>&1; then
  echo "[provision] adding Docker's official apt repository"
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
    | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg

  echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
https://download.docker.com/linux/ubuntu $(lsb_release -cs) stable" \
    > /etc/apt/sources.list.d/docker.list

  apt-get update -qq
  echo "[provision] installing docker engine + compose plugin"
  apt-get install -y -qq docker-ce docker-ce-cli containerd.io \
                         docker-buildx-plugin docker-compose-plugin
else
  echo "[provision] docker already present, skipping install"
fi

echo "[provision] enabling service"
systemctl enable --now docker

# So `docker` works without sudo after re-login. `usermod -aG` is naturally
# idempotent, but guard anyway to keep the log honest.
if ! id -nG vagrant | grep -qw docker; then
  echo "[provision] adding vagrant user to docker group"
  usermod -aG docker vagrant
else
  echo "[provision] vagrant already in docker group"
fi

echo "[provision] versions:"
docker --version
docker compose version
echo "[provision] done"
