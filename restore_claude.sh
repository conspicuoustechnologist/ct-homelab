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

REPO_URL="https://${GH_USER}:${GH_PAT}@github.com/${GH_USER}/claude-config.git"
unset GH_PAT

# Clone to a temp dir first, so a bad token or no network leaves the
# existing ~/.claude untouched.
NEW_DIR="$(mktemp -d "$HOME/.claude.new.XXXXXX")"
trap 'rm -rf "$NEW_DIR"' EXIT

echo ""
echo "==> Cloning config repo..."
git clone "$REPO_URL" "$NEW_DIR"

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
