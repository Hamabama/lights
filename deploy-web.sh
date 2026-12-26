#!/bin/bash
# Publish web/ to the gh-pages branch (GitHub Pages: https://hamabama.github.io/lights/).
# Usage: ./deploy-web.sh ["optional commit message"]
set -euo pipefail
cd "$(dirname "$0")"

export GIT_TERMINAL_PROMPT=0
REPO_URL="$(git remote get-url origin 2>/dev/null || echo https://github.com/Hamabama/lights.git)"
NAME="$(git config user.name || echo hamabama)"
EMAIL="$(git config user.email || echo yastr.dima@gmail.com)"
MSG="${1:-Deploy Lights PWA}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp -R web/. "$TMP/"
touch "$TMP/.nojekyll"

cd "$TMP"
git init -q -b gh-pages
git add -A
git -c user.name="$NAME" -c user.email="$EMAIL" commit -q -m "$MSG"
git remote add origin "$REPO_URL"
git push -q --force origin gh-pages:gh-pages
echo "Published web/ to gh-pages — https://hamabama.github.io/lights/"
