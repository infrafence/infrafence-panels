#!/bin/sh
#
# Removes what the InfraFence plugin keeps outside its own directory, as root:
# run by DirectAdmin's Plugin Manager before it deletes the plugin, and by the
# release's uninstall.sh.
#
#   .../scripts/uninstall.sh           remove the gate, the wrapper and each admin's language choice
#   .../scripts/uninstall.sh --all     also remove the plugin itself (an install from the
#                                      release tarball; the Plugin Manager removes it itself)
#   .../scripts/uninstall.sh --check   show what --all would remove; change nothing
#
# Safe to run again. Only what carries the .infrafence-da marker is removed.
# The InfraFence agent is not touched, and no service is restarted.

set -eu
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH

HERE=$(cd "$(dirname "$0")/.." && pwd -P)
. "$HERE/scripts/common.sh"

MODE=uninstall
ALL=0
case ${1:-} in
    '')        ;;
    --all)     ALL=1 ;;
    --check)   MODE=check; ALL=1 ;;
    -h|--help) sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)         warn "unknown option: $1"; exit 2 ;;
esac

[ "$(id -u)" -eq 0 ] || die "run this script as root"

ACTIONS=0
remove_dir() {
    [ -e "$1" ] || return 0
    if [ -L "$1" ] || [ ! -f "$1/$MARKER" ]; then
        warn "$1 was not installed by this plugin; leaving it"
        return 0
    fi
    if [ "$MODE" = check ]; then say "  remove $1"; ACTIONS=$((ACTIONS + 1)); return 0; fi
    rm -rf "$1"
}

# The gate first: nothing can reach the agent through the plugin afterwards.
remove_dir "$LIBEXEC"
for d in $(admin_state_dirs); do
    remove_dir "$d"
done

# The plugin's own directory goes last: its marker is what proves the rest is ours.
if [ "$ALL" -eq 1 ]; then
    remove_dir "$PLUGIN"
fi

if [ "$MODE" = check ]; then
    [ "$ACTIONS" -gt 0 ] || say "  nothing to remove"
    say "Nothing was changed."
elif [ "$ALL" -eq 1 ]; then
    say "InfraFence DirectAdmin plugin removed. No services were restarted."
fi
