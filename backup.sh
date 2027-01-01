#!/bin/bash
# Back up Pi-hole configuration via the Teleporter API, and Nginx Proxy Manager
# data (SQLite database, generated configs, certificates).
# Saves timestamped files to BACKUP_DIR (default: ./backups/).
# Keeps the last KEEP_BACKUPS of each (default: 5).
# NPM stops for a few seconds so its database is copied safely, which means your
# sites go down for that long. DNS stays up.
#
# Usage:
#   bash backup.sh
#   BACKUP_DIR=/mnt/nas/pihole-backups bash backup.sh
set -e

HOMELAB_DIR="${HOMELAB_DIR:-${1:-$HOME/ct-homelab}}"

_env_get() {
    local key="$1"
    [ -f "$HOMELAB_DIR/.env" ] && grep -E "^${key}=" "$HOMELAB_DIR/.env" | cut -d= -f2 | sed 's/[[:space:]]*#.*//' | xargs || true
}

PIHOLE_WEBPASSWORD="${PIHOLE_WEBPASSWORD:-$(_env_get PIHOLE_WEBPASSWORD)}"

BACKUP_DIR="${BACKUP_DIR:-$(_env_get BACKUP_DIR)}"
BACKUP_DIR="${BACKUP_DIR:-$HOMELAB_DIR/backups}"
KEEP_BACKUPS="${KEEP_BACKUPS:-5}"

# Talk to Pi-hole directly, not through Nginx Proxy Manager
PIHOLE_URL="http://127.0.0.1:8081"

if [ -z "$PIHOLE_WEBPASSWORD" ]; then
    echo "ERROR: PIHOLE_WEBPASSWORD not set in .env or environment." >&2
    exit 1
fi

mkdir -p "$BACKUP_DIR"

echo "==> Authenticating with Pi-hole..."
AUTH=$(curl -sf -X POST "$PIHOLE_URL/api/auth" \
    -H "Content-Type: application/json" \
    -d "{\"password\":\"$PIHOLE_WEBPASSWORD\"}")

SID=$(echo "$AUTH" | grep -o '"sid":"[^"]*"' | cut -d'"' -f4)
CSRF=$(echo "$AUTH" | grep -o '"csrf":"[^"]*"' | cut -d'"' -f4)

if [ -z "$SID" ]; then
    echo "ERROR: Failed to authenticate with Pi-hole. Check PIHOLE_WEBPASSWORD." >&2
    exit 1
fi

TIMESTAMP=$(date +"%Y-%m-%d-%H%M%S")
OUTFILE="$BACKUP_DIR/pihole-$TIMESTAMP.zip"

echo "==> Downloading Teleporter backup..."
HTTP_STATUS=$(curl -s -o "$OUTFILE" -w "%{http_code}" \
    -b "sid=$SID" \
    -H "X-CSRF-TOKEN: $CSRF" \
    "$PIHOLE_URL/api/teleporter")

echo "==> Deleting session..."
curl -s -X DELETE "$PIHOLE_URL/api/auth" \
    -b "sid=$SID" \
    -H "X-CSRF-TOKEN: $CSRF" > /dev/null || true

if [ "$HTTP_STATUS" != "200" ]; then
    echo "ERROR: Teleporter export failed (HTTP $HTTP_STATUS)." >&2
    rm -f "$OUTFILE"
    exit 1
fi

echo "    Saved: $OUTFILE"

echo "==> Backing up .env..."
cp "$HOMELAB_DIR/.env" "$BACKUP_DIR/.env.backup"
echo "    Saved: $BACKUP_DIR/.env.backup"

if [ -f "$HOMELAB_DIR/docker-compose.override.yml" ]; then
    echo "==> Backing up docker-compose.override.yml..."
    cp "$HOMELAB_DIR/docker-compose.override.yml" "$BACKUP_DIR/docker-compose.override.yml.backup"
    echo "    Saved: $BACKUP_DIR/docker-compose.override.yml.backup"
fi

echo "==> Backing up nginx templates for added sites..."
# Untracked templates are the ones add-site.sh created. The rest come with the repo.
# Start clean so sites removed with remove-site.sh don't come back on restore.
rm -rf "$BACKUP_DIR/nginx-templates"
git -C "$HOMELAB_DIR" ls-files --others -- 'nginx/templates/*.conf.template' \
    | while read -r template; do
        mkdir -p "$BACKUP_DIR/nginx-templates"
        cp "$HOMELAB_DIR/$template" "$BACKUP_DIR/nginx-templates/"
        echo "    Saved: $BACKUP_DIR/nginx-templates/$(basename "$template")"
    done

if [ -d "$HOMELAB_DIR/npm" ]; then
    echo "==> Backing up Nginx Proxy Manager data..."
    cd "$HOMELAB_DIR"
    # npm/ belongs to root. Ask for the password now, before anything stops.
    sudo -v

    # The version goes in the filename, because the database has to be restored
    # on the same version. Use the running container: .env may have changed since.
    NPM_CONTAINER=$(docker compose ps -q npm)
    if [ -n "$NPM_CONTAINER" ]; then
        NPM_VERSION=$(docker inspect --format '{{.Config.Image}}' "$NPM_CONTAINER" | sed 's/.*://')
    else
        NPM_VERSION="${NPM_VERSION:-$(_env_get NPM_VERSION)}"
    fi
    NPM_OUTFILE="$BACKUP_DIR/npm-${NPM_VERSION:-unknown}-$TIMESTAMP.tar.gz"

    if [ -n "$NPM_CONTAINER" ]; then
        # Start it again even if the copy fails
        trap 'docker compose start npm' EXIT
        docker compose stop npm
    fi
    sudo tar czf "$NPM_OUTFILE" -C "$HOMELAB_DIR" npm
    sudo chown "$(id -u):$(id -g)" "$NPM_OUTFILE"
    chmod 600 "$NPM_OUTFILE"
    if [ -n "$NPM_CONTAINER" ]; then
        trap - EXIT
        docker compose start npm
    fi
    echo "    Saved: $NPM_OUTFILE"
fi

echo "==> Pruning old backups (keeping last $KEEP_BACKUPS)..."
ls -t "$BACKUP_DIR"/pihole-*.zip 2>/dev/null | tail -n +$((KEEP_BACKUPS + 1)) | xargs -r rm --
# Newest first by the date in the name, since the version comes before it
ls "$BACKUP_DIR"/npm-*.tar.gz 2>/dev/null \
    | sed -E 's/^(.*-([0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6})\.tar\.gz)$/\2 \1/' \
    | sort -r | tail -n +$((KEEP_BACKUPS + 1)) | cut -d' ' -f2- | xargs -r rm --
echo "    Done."
