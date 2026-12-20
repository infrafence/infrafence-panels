#!/bin/sh
#
# Sets up the InfraFence plugin in place, as root: run by DirectAdmin's Plugin
# Manager after it unpacks the plugin, and by the release's install.sh.
#
#   /usr/local/directadmin/plugins/infrafence/scripts/install.sh           check, then set up
#   /usr/local/directadmin/plugins/infrafence/scripts/install.sh --check   only run the checks
#
# It installs the setuid gate and the root wrapper in /usr/local/libexec/infrafence-da
# and sets the plugin's file modes. Safe to run again. It does not restart any
# service, and it does not touch the firewall or any other security tool. If a
# check fails, nothing is changed.

set -eu
umask 022
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

HERE=$(cd "$(dirname "$0")/.." && pwd -P)
. "$HERE/scripts/common.sh"
VERSION=$(cat "$HERE/VERSION" 2>/dev/null || echo unknown)

MODE=install
case ${1:-} in
    '')        ;;
    --check)   MODE=check ;;
    -h|--help) sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)         warn "unknown option: $1"; exit 2 ;;
esac

# The plugin's pages, the gate and the agent find it at one fixed place.
if [ "$HERE" != "$(cd "$PLUGIN" 2>/dev/null && pwd -P || echo "$PLUGIN")" ]; then
    die "the plugin must be installed as $PLUGIN, not $HERE (install it from the release tarball, or name the Plugin Manager upload infrafence.tar.gz)"
fi

if ! preflight "$HERE"; then
    [ "$MODE" = check ] && exit 1
    die "nothing was changed"
fi
if [ "$MODE" = check ]; then
    say "All checks passed. Nothing was changed."
    exit 0
fi

install_root_helpers "$HERE"
printf '%s\n' "$VERSION" > "$HERE/$MARKER"
fix_plugin_modes "$HERE"
say "InfraFence DirectAdmin plugin $VERSION set up. No services were restarted."
