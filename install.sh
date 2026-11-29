#!/bin/bash
# Installs the latest Twinkle into Applications and opens it.
#
#   curl -fsSL https://raw.githubusercontent.com/Earl-Cran/twinkle/main/install.sh | bash
#
# Running it again updates Twinkle to the latest version.
set -euo pipefail

REPO="Earl-Cran/twinkle"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Twinkle is a Mac app, so this only works on a Mac." >&2
  exit 1
fi

echo "Finding the latest Twinkle..."
MANIFEST="$(curl -fsSL "https://raw.githubusercontent.com/${REPO}/main/latest.json")"
VERSION="$(printf '%s\n' "${MANIFEST}" | sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' | head -n 1)"
URL="$(printf '%s\n' "${MANIFEST}" | sed -n 's/^ *"url": *"\([^"]*\)".*/\1/p' | head -n 1)"
if [ -z "${VERSION}" ] || [ -z "${URL}" ]; then
  echo "Couldn't read the latest version. Try again in a minute." >&2
  exit 1
fi
case "${URL}" in
  "https://raw.githubusercontent.com/${REPO}/"*|"https://github.com/${REPO}/"*) ;;
  *) echo "The download link doesn't point at the Twinkle repository, so stopping." >&2; exit 1 ;;
esac

# The main Applications folder if this account can write to it, otherwise the one in your home folder.
DEST="/Applications"
if [ ! -w "${DEST}" ]; then
  DEST="${HOME}/Applications"
  mkdir -p "${DEST}"
fi

WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

echo "Downloading Twinkle ${VERSION}..."
curl -fSL --progress-bar "${URL}" -o "${WORK}/Twinkle.zip"
ditto -x -k "${WORK}/Twinkle.zip" "${WORK}"
if [ ! -d "${WORK}/Twinkle.app" ]; then
  echo "The download didn't contain Twinkle. Try again in a minute." >&2
  exit 1
fi
# Refuse anything whose code signature is broken.
codesign --verify --deep --strict "${WORK}/Twinkle.app"

# Quit the copy that's running, if there is one.
if pgrep -x Twinkle >/dev/null 2>&1; then
  osascript -e 'tell application id "app.twinkle.lights" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x Twinkle >/dev/null 2>&1 || break
    sleep 0.5
  done
fi

rm -rf "${DEST}/Twinkle.app"
ditto "${WORK}/Twinkle.app" "${DEST}/Twinkle.app"
open "${DEST}/Twinkle.app"

echo "Twinkle ${VERSION} is installed in ${DEST} and running. Look for it in the menu bar"
