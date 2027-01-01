#!/bin/bash
# Restore Nginx Proxy Manager data from a backup.sh tarball.
# Uses the newest npm-*.tar.gz in BACKUP_DIR; pass a file to use another one.
# Usage: bash restore_npm.sh [backup-file]
set -e

HOMELAB_DIR="${HOMELAB_DIR:-$HOME/ct-homelab}"

_env_get() {
    local key="$1"
    [ -f "$HOMELAB_DIR/.env" ] && grep -E "^${key}=" "$HOMELAB_DIR/.env" | cut -d= -f2 | sed 's/[[:space:]]*#.*//' | xargs || true
}

BACKUP_DIR="${BACKUP_DIR:-$HOMELAB_DIR/backups}"
NPM_BACKUP="${NPM_BACKUP:-${1:-}}"

echo ""
echo "==> Restore Nginx Proxy Manager data"
echo ""

if [ -z "$NPM_BACKUP" ]; then
    # Newest by the date in the name. File dates can't be trusted: scp resets them.
    NPM_BACKUP=$(ls "$BACKUP_DIR"/npm-*.tar.gz 2>/dev/null \
        | sed -E 's/^(.*-([0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6})\.tar\.gz)$/\2 \1/' \
        | sort | tail -1 | cut -d' ' -f2- || true)
    if [ -z "$NPM_BACKUP" ]; then
        echo "    No NPM backup in $BACKUP_DIR, skipping."
        echo "    NPM will start empty. See the README to set up its two proxy hosts."
        exit 0
    fi
fi

if [ ! -f "$NPM_BACKUP" ]; then
    echo "    ERROR: backup file not found: $NPM_BACKUP"
    exit 1
fi
NPM_BACKUP=$(realpath "$NPM_BACKUP")
cd "$HOMELAB_DIR"

# What compose will really run, including the default if .env has no NPM_VERSION
ENV_VERSION=$(docker compose config --images | sed -n 's|^jc21/nginx-proxy-manager:||p')
BACKUP_VERSION=$(basename "$NPM_BACKUP" \
    | sed -nE 's/^npm-(.+)-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}\.tar\.gz$/\1/p')

echo "    Backup:             $NPM_BACKUP"
echo "    Backup was made on: NPM ${BACKUP_VERSION:-unknown}"
echo "    This will install:  NPM $ENV_VERSION"
echo ""
echo "    NOTE: the version comes from NPM_VERSION in .env. It's a fixed number, so"
echo "    NPM never updates on its own. If you never changed it, you're all set."
echo "    If you updated NPM, the two versions above should match, because an older"
echo "    NPM may not open a newer database."
echo ""

if [ "$BACKUP_VERSION" != "$ENV_VERSION" ]; then
    echo "    WARNING: the versions don't match."
    if [ -n "$BACKUP_VERSION" ]; then
        echo "    To fix it, answer N, set NPM_VERSION=$BACKUP_VERSION in $HOMELAB_DIR/.env,"
        echo "    and run this again. You can update NPM after the restore."
    fi
    echo ""
    read -r -p "    Restore anyway? [y/N] " CONFIRM
    if [[ ! "$CONFIRM" =~ ^[Yy]$ ]]; then
        echo "    Stopped. Nothing was changed."
        exit 1
    fi
fi

# Check the file before touching anything
tar tzf "$NPM_BACKUP" npm/data/database.sqlite > /dev/null

# npm/ belongs to root. Ask for the password now, before anything stops.
sudo -v
docker compose stop npm

# Move the current data away instead of extracting over it. Leftover database
# files from another run can corrupt the restored one.
if [ -d npm ]; then
    OLD="npm.old-$(date +"%Y-%m-%d-%H%M%S")"
    sudo mv npm "$OLD"
    echo "    Moved the current data to $HOMELAB_DIR/$OLD"
    echo "    Once NPM works, you can delete it: sudo rm -r $HOMELAB_DIR/$OLD"
fi

echo "==> Extracting backup..."
sudo tar xzf "$NPM_BACKUP" -C "$HOMELAB_DIR"

echo "==> Starting NPM..."
docker compose up -d npm

NPM_HOST="$(_env_get NPM_HOST)"
echo ""
echo "================================================================"
echo "  Done. NPM data restored from $NPM_BACKUP"
echo "  Admin UI: http://${NPM_HOST:-npm.ct.home}:81"
echo "================================================================"
echo ""
