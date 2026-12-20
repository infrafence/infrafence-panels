#!/bin/sh
# Runs test/install/run.sh in a fresh container per distribution, on a fake
# DirectAdmin tree (test/install/fake-directadmin.sh), with the setuid gate the
# release ships: built static with musl for this machine's architecture, as
# packaging/build.sh builds it.
#   test/install-test.sh [debian:12 ubuntu:24.04 almalinux:8 almalinux:9 almalinux:10]
set -eu
export COPYFILE_DISABLE=1
DAD=$(cd "$(dirname "$0")/.." && pwd)
BASES=${*:-"debian:12 ubuntu:24.04 almalinux:8 almalinux:9 almalinux:10"}
# Inside the tree (gitignored): Docker Desktop shares it, not the system temporary directory.
GATE_DIR=$DAD/.build/gate
mkdir -p "$GATE_DIR"
docker run --rm -v "$DAD/plugin/exec":/src:ro alpine:3.20 sh -euc '
  apk add -q build-base >/dev/null
  mkdir /out
  cc -O2 -Wall -Wextra -Werror -static -s -o /out/infrafence-gate-$(uname -m) /src/gate.c
  tar cf - -C /out .
' | tar xf - -C "$GATE_DIR"
rc=0
for b in $BASES; do
    tag=$(printf '%s' "$b" | tr -d ':.')
    echo "== $b"
    docker build -q --build-arg BASE=$b -t infrafence-da-test:$tag -f "$DAD/dev/Dockerfile.test" "$DAD" >/dev/null
    # CAP_SYS_PTRACE: root has it on a server, Docker drops it; the gate
    # needs it to see which program its (not dumpable) parent runs.
    docker run --rm --cap-add SYS_PTRACE -v "$DAD":/src/directadmin:ro -v "$GATE_DIR":/gate:ro infrafence-da-test:$tag \
        sh /src/directadmin/test/install/run.sh || rc=1
done
exit $rc
