#!/bin/sh
# Renders every screen (dev/render) and takes screenshots with headless Chrome,
# each screen inside the stand-in for DirectAdmin's Evolution page
# (dev/stub/evolution.html), as admin/index.html frames it.
#   dev/screenshots.sh OUTDIR [LANG]
# WIDTH and HEIGHT set the window (default 1280x1000).
# Needs Docker (for Template Toolkit) and Google Chrome or Chromium.
set -eu
OUT=${1:?usage: dev/screenshots.sh OUTDIR [LANG]}
LANG_=${2:-en}
HERE=$(cd "$(dirname "$0")/.." && pwd)
CHROME=${CHROME:-"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"}
[ -x "$CHROME" ] || CHROME=$(command -v chromium || command -v google-chrome)
PORT=${PORT:-8766}

mkdir -p "$OUT/html" "$OUT/png"
OUT=$(cd "$OUT" && pwd)
docker build -q -t infrafence-da-test:debian12 -f "$HERE/dev/Dockerfile.test" "$HERE" >/dev/null
# The container reads the source only and hands the pages back as a tar stream.
docker run --rm -v "$HERE":/src/directadmin:ro infrafence-da-test:debian12 \
    sh -c "perl dev/render /tmp/out $LANG_ >/dev/null && tar cf - -C /tmp/out ." | tar xf - -C "$OUT/html"

python3 -m http.server "$PORT" --bind 127.0.0.1 -d "$OUT/html" >/dev/null 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
sleep 1

for f in "$OUT/html/$LANG_"/da-*.html; do
  name=$(basename "$f" .html)
  name=${name#da-}
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --user-data-dir="$OUT/.chrome" \
    --virtual-time-budget=3000 --window-size=${WIDTH:-1280},${HEIGHT:-1000} \
    --screenshot="$OUT/png/$LANG_-$name.png" "http://127.0.0.1:$PORT/$LANG_/da-$name.html" >/dev/null 2>&1
  echo "$OUT/png/$LANG_-$name.png"
done
