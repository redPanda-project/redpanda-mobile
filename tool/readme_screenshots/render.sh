#!/usr/bin/env bash
# Renders the pictures of the README: the app screens and the title picture.
# Needs Flutter and Chrome (CHROME=<binary>, default google-chrome).
set -euo pipefail
cd "$(dirname "$0")/../.."
flutter test test/readme_screenshots/render.dart
"${CHROME:-google-chrome}" --headless --disable-gpu --hide-scrollbars \
  --allow-file-access-from-files --window-size=1600,860 \
  --screenshot="$PWD/docs/images/hero.png" \
  "file://$PWD/tool/readme_screenshots/hero.html"
