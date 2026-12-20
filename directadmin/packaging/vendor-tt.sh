#!/bin/sh
# Copies the pure-Perl part of Template Toolkit into DEST/lib, for the plugin's
# templates (the same Template Toolkit syntax as the WHM plugin, whose Perl
# cPanel ships with it). DirectAdmin's system Perl has no Template Toolkit, and
# the plugin installs no package, so the release carries this one copy, read
# only by the plugin (`use lib` puts it first).
#
#   packaging/vendor-tt.sh DEST [TARBALL]
#
# The release is pinned by version and SHA-256; TARBALL is a local copy of it
# (otherwise it is downloaded from CPAN). Only the modules the plugin loads are
# copied: no XS stash, no plugins, no tools, no documentation.
# Template Toolkit is free software under the same terms as Perl itself
# (Artistic License or GPL); see DEST/lib/Template/NOTICE.
set -eu
DEST=${1:?usage: packaging/vendor-tt.sh DEST [TARBALL]}
TARBALL=${2:-}
TT_VERSION=3.102
TT_SHA256=d161c89dee9b213a7c55709ea782e2dd5923dbd1215b9576612889e6e74a2e06
TT_URL=https://cpan.metacpan.org/authors/id/T/TO/TODDR/Template-Toolkit-$TT_VERSION.tar.gz

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ -z "$TARBALL" ]; then
    TARBALL=$work/tt.tar.gz
    curl -sSfL -o "$TARBALL" "$TT_URL"
fi
sum=$( (sha256sum "$TARBALL" 2>/dev/null || shasum -a 256 "$TARBALL") | cut -d' ' -f1)
[ "$sum" = "$TT_SHA256" ] || { echo "vendor-tt: checksum mismatch for $TARBALL ($sum)" >&2; exit 1; }

tar xzf "$TARBALL" -C "$work"
S=$work/Template-Toolkit-$TT_VERSION/lib
mkdir -p "$DEST/lib/Template/Namespace"
install -m 0644 "$S/Template.pm" "$DEST/lib/Template.pm"
for m in Base Config Constants Context Directive Document Exception Filters Grammar Iterator Parser \
         Plugin Plugins Provider Service Stash VMethods; do
    install -m 0644 "$S/Template/$m.pm" "$DEST/lib/Template/$m.pm"
done
install -m 0644 "$S/Template/Namespace/Constants.pm" "$DEST/lib/Template/Namespace/Constants.pm"
cat > "$DEST/lib/Template/NOTICE" <<EOF
Template Toolkit $TT_VERSION (pure-Perl modules only), from
$TT_URL
SHA-256 $TT_SHA256

Copyright (C) 1996-2022 Andy Wardley. All Rights Reserved.
This module is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License or the GNU General Public
License, version 1 or later). The files are copied unchanged.
EOF
chmod 0644 "$DEST/lib/Template/NOTICE"
