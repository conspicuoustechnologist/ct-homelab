#!/bin/bash
# Restore ~/.claude config from a private GitHub repo.
# Prompts for credentials interactively so nothing ends up in shell history.
# Run after bootstrap.sh + claude auth.
set -e

echo ""
echo "==> Restore Claude config from GitHub"
echo ""
read -r -p "    GitHub username: " GH_USER
read -r -s -p "    GitHub Personal Access Token: " GH_PAT
echo ""

# Pasting at a hidden prompt can add invisible characters, which git rejects
# with "Malformed input to a URL function". Drop paste markers, then keep only
# characters that GitHub usernames and tokens can contain.
_clean() {
    local LC_ALL=C value="$1"
    value="${value//$'\e[200~'/}"
    value="${value//$'\e[201~'/}"
    printf '%s' "${value//[^A-Za-z0-9_-]/}"
}
GH_USER="$(_clean "$GH_USER")"
GH_PAT="$(_clean "$GH_PAT")"
if [ -z "$GH_USER" ] || [ -z "$GH_PAT" ]; then
    echo "    ERROR: username and token are both required."
    exit 1
fi

REPO_URL="https://${GH_USER}@github.com/${GH_USER}/claude-config.git"
CLONE_URL="https://${GH_USER}:${GH_PAT}@github.com/${GH_USER}/claude-config.git"

# Clone to a temp dir first, so a bad token or no network leaves the
# existing ~/.claude untouched.
NEW_DIR="$(mktemp -d "$HOME/.claude.new.XXXXXX")"
trap 'rm -rf "$NEW_DIR"' EXIT

echo ""
echo "==> Cloning config repo..."
git clone "$CLONE_URL" "$NEW_DIR"

# Move the token out of the remote URL, so "git remote -v" doesn't show it.
# It's still plain text, but in a file only this user can read.
git -C "$NEW_DIR" remote set-url origin "$REPO_URL"
git -C "$NEW_DIR" config credential.helper "store --file=$HOME/.claude/.git/credentials"
(umask 077; echo "https://${GH_USER}:${GH_PAT}@github.com" > "$NEW_DIR/.git/credentials")
unset GH_PAT CLONE_URL

if [ -f "$HOME/.claude/.credentials.json" ]; then
    echo ""
    echo "==> Keeping existing credentials..."
    cp -p "$HOME/.claude/.credentials.json" "$NEW_DIR/.credentials.json"
fi

if [ -e "$HOME/.claude" ]; then
    OLD_DIR="$HOME/.claude.old.$(date +%Y-%m-%d-%H%M%S)"
    mv "$HOME/.claude" "$OLD_DIR"
    echo ""
    echo "==> Previous config kept at $OLD_DIR"
fi
mv "$NEW_DIR" "$HOME/.claude"

echo ""
echo "================================================================"
echo "  Done. Claude config restored."
echo "  Run 'claude' to verify."
echo "================================================================"
echo ""
