#!/bin/sh
# All the tests that need no Plesk, in Docker: PHP syntax, languages, PHP unit tests (tests/stubs.php stands in
# for the pm_* classes), the UI's rules, and the mock agent against the agent's reference outputs.
set -eu
cd "$(dirname "$0")"
. ./dev/images.sh
# The two suites do not depend on each other: they run at the same time.
docker run --rm -v "$PWD":/ext:ro -w /ext "$PHP_IMAGE" sh tests/php.sh &
php=$!
docker run --rm -v "$PWD":/ext:ro -w /ext "$NODE_IMAGE" sh -c 'node --test --test-reporter=dot tests/*.test.mjs && python3 -B dev/check-mock.py' &
node=$!
status=0
wait "$php" || status=1
wait "$node" || status=1
exit "$status"
