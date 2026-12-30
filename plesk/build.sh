#!/bin/sh
# Runs the tests and builds dist/infrafence-plesk-<version>.zip and dist/SHA256SUMS. Needs only Docker and Python 3.
#
# Install it with:  plesk bin extension -i infrafence-plesk-<version>.zip
set -eu
cd "$(dirname "$0")"
. ./dev/images.sh

version=$(cat VERSION)
echo "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || { echo "bad VERSION: $version" >&2; exit 1; }

./test.sh

rm -rf build/ext
mkdir -p build/ext/htdocs/dist dist
cp -R src/_meta src/plib src/sbin build/ext/
cp -R src/htdocs/api.php src/htdocs/index.php src/htdocs/css src/htdocs/images src/htdocs/map build/ext/htdocs/
cp ../LICENSE build/ext/
# The agent reads the installed version from this file, like the other plugins' VERSION.
printf '%s\n' "$version" > build/ext/plib/VERSION
sed "s/@VERSION@/$version/" src/meta.xml > build/ext/meta.xml

# Everything happens inside the container; only the bundle comes out, on standard output.
docker run --rm -v "$PWD":/ext:ro "$NODE_IMAGE" sh -ec '
    mkdir /work && cd /work
    cp -R /ext/package.json /ext/package-lock.json /ext/src /ext/dev .
    npm ci --no-audit --no-fund --silent --ignore-scripts >&2
    node dev/build-ui.mjs /work/main.js >&2
    cat /work/main.js' > build/ext/htdocs/dist/main.js
[ -s build/ext/htdocs/dist/main.js ]

file="infrafence-plesk-$version.zip"
python3 -I dev/zip.py build/ext "dist/$file"
cd dist
if command -v sha256sum >/dev/null; then sha256sum "$file"; else shasum -a 256 "$file"; fi > SHA256SUMS
cat SHA256SUMS
