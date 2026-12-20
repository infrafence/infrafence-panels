#!/bin/sh
# Builds the release files into directadmin/dist/, using Docker only:
#   infrafence-da-VERSION.tar.gz   install.sh inside (what the dashboard's install command runs)
#   infrafence.tar.gz              the plugin directory itself, plugin.conf at the top, for
#                                  DirectAdmin's Plugin Manager (it names the plugin's
#                                  directory after the file, so the name never changes)
#   SHA256SUMS
#
# Both carry the setuid gate built static (musl) for x86_64 and aarch64, so the
# server needs no compiler, exec/SHA256SUMS (the gates, the root wrapper and
# the gate's source, checked by scripts/install.sh before it installs them as
# root), and the pure-Perl part of Template Toolkit
# (packaging/vendor-tt.sh). File modes are normalised at every step (only the
# owner may write), so the result is the same whatever the umask or the modes
# of the checkout. BUILD_UMASK (default 022) is the umask inside the build
# containers. DIST overrides directadmin/dist. TT_TARBALL is a local copy of
# the pinned Template Toolkit release (otherwise downloaded from CPAN).
#
# The containers only read the source (mounted read-only) and hand their
# result back as a tar stream on stdout.
set -eu
# macOS tar: no extended attributes in the streams handed to the containers.
export COPYFILE_DISABLE=1
DAD=$(cd "$(dirname "$0")/.." && pwd)
VERSION=$(cat "$DAD/VERSION")
DIST=${DIST:-$DAD/dist}
BUILD_UMASK=${BUILD_UMASK:-022}
mkdir -p "$DIST"
DIST=$(cd "$DIST" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

echo "== setuid gate (static, musl)"
mkdir -p "$WORK/gate"
for arch in x86_64 aarch64; do
    case $arch in x86_64) platform=linux/amd64 ;; aarch64) platform=linux/arm64 ;; esac
    docker run --rm --platform "$platform" -v "$DAD/plugin/exec":/src:ro alpine:3.20 sh -euc "
      apk add -q build-base >/dev/null
      mkdir /out
      cc -O2 -Wall -Wextra -Werror -static -s -Wl,--build-id=none -o /out/infrafence-gate-$arch /src/gate.c
      chmod 0644 /out/infrafence-gate-$arch
      tar cf - -C /out .
    " | tar xf - -C "$WORK/gate"
done

echo "== tarballs (Debian 12)"
TT_MOUNT=
if [ -n "${TT_TARBALL:-}" ]; then
    TT_MOUNT="-v $(cd "$(dirname "$TT_TARBALL")" && pwd)/$(basename "$TT_TARBALL"):/tt.tar.gz:ro"
fi
mkdir -p "$WORK/dist"
# shellcheck disable=SC2086
tar cf - -C "$WORK/gate" . | docker run --rm -i -v "$DAD/..":/repo:ro $TT_MOUNT \
    -e VERSION="$VERSION" -e BUILD_UMASK="$BUILD_UMASK" debian:12 sh -euc '
  umask "$BUILD_UMASK"
  mkdir /gate /dist && tar xf - -C /gate
  apt-get -qq update >/dev/null && apt-get -qq install -y --no-install-recommends curl ca-certificates >/dev/null
  N=infrafence-da-$VERSION
  R=/tmp/$N
  mkdir -p $R
  cd /repo/directadmin
  cp -r install.sh uninstall.sh VERSION README.md plugin $R/
  cp /repo/LICENSE $R/LICENSE
  P=$R/plugin
  rm -f $P/exec/infrafence-gate-*
  cp /gate/infrafence-gate-x86_64 /gate/infrafence-gate-aarch64 $P/exec/
  # What scripts/install.sh checks before it installs anything as root.
  (cd $P/exec && sha256sum infrafence-gate-x86_64 infrafence-gate-aarch64 infrafence-panel gate.c > SHA256SUMS)
  TT=""; [ -f /tt.tar.gz ] && TT=/tt.tar.gz
  sh /repo/directadmin/packaging/vendor-tt.sh $P $TT >&2
  cp VERSION $P/VERSION
  cp /repo/LICENSE $P/LICENSE
  sed -i "s/^version=.*/version=$VERSION/" $P/plugin.conf
  chmod -R u=rwX,go=rX $R
  chmod 0755 $R/install.sh $R/uninstall.sh $P/admin/index.html $P/admin/index.raw $P/scripts/*.sh $P/exec/infrafence-panel
  chmod 0644 $P/exec/infrafence-gate-*
  T="--owner=0 --group=0 --numeric-owner --sort=name --mtime=@0"
  (cd /tmp && tar $T -czf /dist/$N.tar.gz $N)
  (cd $P && tar $T -czf /dist/infrafence.tar.gz .)
  (cd /dist && sha256sum $N.tar.gz infrafence.tar.gz > SHA256SUMS)
  tar cf - -C /dist .
' | tar xf - -C "$WORK/dist"
cp "$WORK/dist"/* "$DIST/"
ls -l "$DIST"
