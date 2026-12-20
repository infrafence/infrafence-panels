#!/bin/sh
#
# Run by DirectAdmin's Plugin Manager, as root, after it replaces the plugin's
# files with a newer release: the same set-up as install.sh (the gate and the
# wrapper of the new release, file modes). Each admin's language choice stays.

set -eu
exec /bin/sh "$(cd "$(dirname "$0")" && pwd -P)/install.sh" "$@"
