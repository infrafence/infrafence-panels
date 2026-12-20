#!/bin/sh
#
# Installs the InfraFence plugin for DirectAdmin (admin level: Extra Features » InfraFence).
#
#   ./install.sh           check the server, install the plugin, set up its root helpers
#   ./install.sh --check   only run the checks; change nothing
#
# The plugin goes to /usr/local/directadmin/plugins/infrafence, where
# DirectAdmin finds it; its setuid gate and root wrapper to
# /usr/local/libexec/infrafence-da. Safe to run again: an existing InfraFence
# install is replaced in place, and each admin's language choice and the
# plugin's on/off state in DirectAdmin are kept. It does not restart any
# service, and it does not touch the firewall, DirectAdmin's Brute Force
# Monitor or any other security tool. If a check fails, nothing is changed.

set -eu
umask 022
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

SRC=$(cd "$(dirname "$0")" && pwd -P)
P=$SRC/plugin
. "$P/scripts/common.sh"
VERSION=$(cat "$SRC/VERSION" 2>/dev/null || echo unknown)

MODE=install
case ${1:-} in
    '')        ;;
    --check)   MODE=check ;;
    -h|--help) sed -n '3,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)         warn "unknown option: $1"; exit 2 ;;
esac

checks() {
    preflight "$P" || FAILED=1
    if ours "$PLUGIN"; then
        ok_check "$PLUGIN is free or ours"
    else
        fail_check "$PLUGIN exists but was not installed by this plugin; remove it first"
    fi
    [ "$FAILED" -eq 0 ]
}

if [ "$MODE" = check ]; then
    if checks; then say "All checks passed. Nothing was changed."; exit 0; fi
    exit 1
fi
checks || die "nothing was changed"

# Build the new plugin directory next to DirectAdmin's plugins directory (same
# filesystem, but not inside it, so DirectAdmin never sees a half-copied
# plugin), then swap it in.
stage=$(mktemp -d "$DA/.infrafence-new.XXXXXX")
trap 'rm -rf "$stage"' EXIT
# As root, tar would keep the source's owners and modes: take neither.
(cd "$P" && tar cf - .) | (cd "$stage" && tar xf - --no-same-permissions --no-same-owner)
printf '%s\n' "$VERSION" > "$stage/VERSION"
printf '%s\n' "$VERSION" > "$stage/$MARKER"
sed "s/^version=.*/version=$VERSION/" "$P/plugin.conf" > "$stage/plugin.conf"
# Turned off in DirectAdmin's Plugin Manager: stays off.
if [ -f "$PLUGIN/plugin.conf" ] && grep -q '^active=no$' "$PLUGIN/plugin.conf"; then
    sed -i 's/^active=.*/active=no/' "$stage/plugin.conf"
fi
chmod 0755 "$stage"

old=
if [ -e "$PLUGIN" ]; then
    old=$(mktemp -d "$DA/.infrafence-old.XXXXXX")
    rmdir "$old"
    mv "$PLUGIN" "$old"
fi
mv "$stage" "$PLUGIN"
trap - EXIT

if ! /bin/sh "$PLUGIN/scripts/install.sh" >/dev/null; then
    rm -rf "$PLUGIN"
    if [ -n "$old" ]; then
        mv "$old" "$PLUGIN"
        warn "the previous plugin was put back"
    else
        warn "the new files were removed"
    fi
    die "could not set up the plugin (run $SRC/install.sh --check for details)"
fi
[ -n "$old" ] && rm -rf "$old"
say "InfraFence DirectAdmin plugin $VERSION installed: Extra Features » InfraFence. No services were restarted."
