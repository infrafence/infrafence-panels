#!/bin/sh
#
# Removes the InfraFence plugin from DirectAdmin (an install from this tarball;
# a plugin added in DirectAdmin's Plugin Manager is removed there).
#
#   ./uninstall.sh           remove the plugin, its root helpers and each admin's language choice
#   ./uninstall.sh --check   show what would be removed; change nothing
#
# Safe to run again. Only files installed by this plugin are removed (they
# carry a .infrafence-da marker). The InfraFence agent is not touched, and no
# service is restarted. The same as
# /usr/local/directadmin/plugins/infrafence/scripts/uninstall.sh --all.

set -eu
SRC=$(cd "$(dirname "$0")" && pwd -P)
case ${1:-} in
    '')        exec /bin/sh "$SRC/plugin/scripts/uninstall.sh" --all ;;
    --check)   exec /bin/sh "$SRC/plugin/scripts/uninstall.sh" --check ;;
    -h|--help) sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)         echo "unknown option: $1" >&2; exit 2 ;;
esac
