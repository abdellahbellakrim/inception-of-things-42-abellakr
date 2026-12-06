#!/usr/bin/env bash
set -euo pipefail

if ! command -v brew >/dev/null 2>&1; then
  echo "Homebrew is required: https://brew.sh" >&2
  exit 1
fi

# --- Docker Desktop ---
if [ ! -d /Applications/Docker.app ]; then
  brew install --cask docker-desktop
fi

# --- k3d, kubectl, argocd CLI ---
for tool in k3d kubectl argocd; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    brew install "$tool"
  fi
done

# --- Start Docker Desktop and wait for it ---
if ! docker info >/dev/null 2>&1; then
  open -a Docker
  echo "Waiting for Docker Desktop to start..."
  until docker info >/dev/null 2>&1; do sleep 2; done
fi

echo "All tools are installed and Docker is running."
