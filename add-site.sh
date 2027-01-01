#!/bin/bash
# Add a new site to the nginx stack.
# Creates the nginx template, updates docker-compose.yml and .env,
# creates the content directory, and adds a Pi-hole DNS record.
#
# Usage: bash add-site.sh <name> <host> <dir>
# Example: bash add-site.sh mysite mysite.ct.home /home/jd/sites/mysite
set -e

HOMELAB_DIR="${HOMELAB_DIR:-$HOME/ct-homelab}"

_env_get() {
    local key="$1"
    [ -f "$HOMELAB_DIR/.env" ] && grep -E "^${key}=" "$HOMELAB_DIR/.env" | cut -d= -f2 | sed 's/[[:space:]]*#.*//' | xargs || true
}

SITE_NAME="${1:-}"
SITE_HOST="${2:-}"
SITE_DIR="${3:-}"

if [ -z "$SITE_NAME" ]; then
    read -r -p "Site name (one word, no spaces): " SITE_NAME
fi
if [ -z "$SITE_HOST" ]; then
    DOMAIN="$(_env_get DOMAIN)"
    DOMAIN="${DOMAIN:-ct.home}"
    SITE_HOST_DEFAULT="${SITE_NAME}.${DOMAIN}"
    read -r -p "Local hostname [$SITE_HOST_DEFAULT]: " SITE_HOST
    SITE_HOST="${SITE_HOST:-$SITE_HOST_DEFAULT}"
fi
if [ -z "$SITE_DIR" ]; then
    SITE_DIR_DEFAULT="$HOME/sites/$SITE_NAME"
    read -r -p "Site files directory [$SITE_DIR_DEFAULT]: " SITE_DIR
    SITE_DIR="${SITE_DIR:-$SITE_DIR_DEFAULT}"
fi

if [ -z "$SITE_NAME" ] || [ -z "$SITE_HOST" ] || [ -z "$SITE_DIR" ]; then
    echo "ERROR: all three values are required." >&2
    exit 1
fi

SITE_DIR="$(realpath -m "$SITE_DIR")"

VAR_PREFIX="${SITE_NAME^^}"
VAR_PREFIX="${VAR_PREFIX//-/_}"

TEMPLATE="$HOMELAB_DIR/nginx/templates/${SITE_NAME}.conf.template"
COMPOSE="$HOMELAB_DIR/docker-compose.override.yml"
ENV_FILE="$HOMELAB_DIR/.env"
LOCAL_DNS="$HOMELAB_DIR/pihole/etc-dnsmasq.d/01-local-dns.conf"

PI_IP="${PI_IP:-$(_env_get PI_IP)}"
PI_IP="${PI_IP:-$(hostname -I | awk '{print $1}')}"

echo ""

# 1. nginx template
if [ -f "$TEMPLATE" ]; then
    echo "ERROR: $TEMPLATE already exists" >&2
    exit 1
fi

cat > "$TEMPLATE" << EOF
server {
    listen 80;
    server_name \${${VAR_PREFIX}_HOST};
    root /var/www/${SITE_NAME};
    index index.html;

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
echo "==> Created: $TEMPLATE"

# 2. docker-compose.override.yml -- create or append site entries
python3 - << PYEOF
import sys, os

override_path = "$COMPOSE"
site_name = "$SITE_NAME"
var_prefix = "$VAR_PREFIX"

indent = '      '
new_vol = indent + "- \${" + var_prefix + "_DIR}:/var/www/" + site_name + ":ro\n"
new_env = indent + "- " + var_prefix + "_HOST=\${" + var_prefix + "_HOST}\n"

if not os.path.exists(override_path):
    content = (
        "services:\n"
        "  nginx:\n"
        "    volumes:\n" + new_vol +
        "    environment:\n" + new_env
    )
    with open(override_path, 'w') as f:
        f.write(content)
    print("==> Created: " + override_path)
else:
    with open(override_path) as f:
        lines = f.readlines()

    last_vol = last_env = -1
    for i, line in enumerate(lines):
        s = line.strip()
        if s.startswith('- \${') and ':/var/www/' in s:
            last_vol = i
        if s.startswith('- ') and '_HOST=' in s:
            last_env = i

    if last_vol == -1 or last_env == -1:
        print("ERROR: could not find insertion points in docker-compose.override.yml", file=sys.stderr)
        sys.exit(1)

    lines.insert(last_env + 1, new_env)
    lines.insert(last_vol + 1, new_vol)

    with open(override_path, 'w') as f:
        f.writelines(lines)
    print("==> Updated: " + override_path)
PYEOF

# 3. .env
if grep -qE "^${VAR_PREFIX}_DIR=" "$ENV_FILE" 2>/dev/null; then
    echo "WARNING: ${VAR_PREFIX}_DIR already in .env, skipping"
else
    printf "\n%s_DIR=%s\n%s_HOST=%s\n" "$VAR_PREFIX" "$SITE_DIR" "$VAR_PREFIX" "$SITE_HOST" >> "$ENV_FILE"
    echo "==> Updated: $ENV_FILE"
fi

# 4. content directory
mkdir -p "$SITE_DIR"
echo "==> Created: $SITE_DIR"

# 5. Pi-hole DNS record
if [ -f "$LOCAL_DNS" ]; then
    if grep -q "$SITE_HOST" "$LOCAL_DNS"; then
        echo "==> DNS record for $SITE_HOST already exists, skipping"
    else
        echo "address=/$SITE_HOST/$PI_IP" | sudo tee -a "$LOCAL_DNS" > /dev/null
        echo "==> Added DNS record: $SITE_HOST -> $PI_IP"
        if docker ps --format '{{.Names}}' | grep -q '^pihole$'; then
            docker restart pihole > /dev/null
            echo "==> Restarted pihole"
        fi
    fi
else
    echo "WARNING: $LOCAL_DNS not found -- add DNS record manually in Pi-hole"
fi

# 6. optionally clone a git repo into the site directory
echo ""
CLONED=0
read -r -p "Clone a git repository into $SITE_DIR? [y/N] " CLONE_REPO
if [[ "$CLONE_REPO" =~ ^[Yy]$ ]]; then
    read -r -p "Repository URL: " REPO_URL
    if [ -n "$REPO_URL" ]; then
        # convert GitHub HTTPS URLs to SSH so private repos work
        REPO_URL=$(echo "$REPO_URL" | sed 's|https://github.com/|git@github.com:|' | sed 's|\.git/*$||').git
        git clone "$REPO_URL" "$SITE_DIR"
        echo "==> Cloned $REPO_URL into $SITE_DIR"
        CLONED=1
    else
        echo "No URL provided, skipping."
    fi
fi

echo ""
if [ "$CLONED" -eq 1 ]; then
    echo "==> Rebuilding nginx..."
    # Run it from the folder instead of using -f, which would skip
    # docker-compose.override.yml, where the added sites' settings are
    (cd "$HOMELAB_DIR" && docker compose up -d --build nginx)
    echo ""
    echo "================================================================"
    echo "  Site added: $SITE_NAME"
    echo "  Host:       $SITE_HOST -> $PI_IP"
    echo "  Files:      $SITE_DIR"
    echo "================================================================"
else
    echo "================================================================"
    echo "  Site added: $SITE_NAME"
    echo "  Host:       $SITE_HOST -> $PI_IP"
    echo "  Files:      $SITE_DIR"
    echo ""
    echo "  Deploy files to $SITE_DIR, then:"
    echo "  cd $HOMELAB_DIR && docker compose up -d --build"
    echo "================================================================"
fi
echo ""
