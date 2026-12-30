#!/bin/sh
# Run by ../test.sh. Exit status 0 only if everything passes.
set -eu
find src tests -name '*.php' -o -name '*.phtml' | while read -r f; do php -l "$f" >/dev/null || exit 1; done
bash -n src/sbin/infrafence-panel
php dev/check-locales.php
php tests/run.php
