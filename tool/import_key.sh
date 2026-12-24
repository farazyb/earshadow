#!/usr/bin/env bash
# Hands the OpenRouter key to a debug build on a USB-connected phone without
# typing it. Reads the key from the environment variable named by $1 (default
# OPENROUTER_API_KEY), so it is never on a command line, and leaves it in the
# app's private folder; the app moves it into Keystore-backed storage the next
# time it reads its scoring settings (a session start or the Scoring settings
# button) and deletes the file. Needs a debug APK (run-as) and adb.
set -euo pipefail
var="${1:-OPENROUTER_API_KEY}"
[ -n "${!var:-}" ] || { echo "Set $var to the key." >&2; exit 2; }
pkg=app.shadowing.screenless_shadowing
printf %s "${!var}" | adb shell "run-as $pkg sh -c 'cat > files/openrouter.key'"
echo "Key left for $pkg; open Scoring settings or start a session to import it."
