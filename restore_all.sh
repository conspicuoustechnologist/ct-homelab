#!/bin/bash
# Restore everything after a fresh bootstrap: .env and site config, Pi-hole,
# Claude config, Samba. Starts the containers, since Pi-hole must be running.
# Usage: bash restore_all.sh [pihole-backup-file]
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

bash "$SCRIPT_DIR/restore_env.sh"

echo "==> Starting services with the restored config..."
(cd "${HOMELAB_DIR:-$HOME/ct-homelab}" && docker compose up -d --build)

bash "$SCRIPT_DIR/restore_pihole.sh" "$@"
bash "$SCRIPT_DIR/restore_claude.sh"
bash "$SCRIPT_DIR/restore_samba.sh"
