# Shared by the plugin's scripts (install.sh, update.sh, uninstall.sh) and by
# the release's install.sh / uninstall.sh. Sourced, never run.
#
# The plugin lives in $PLUGIN (DirectAdmin's plugins directory). Two files
# must run as root and so live outside it, in $LIBEXEC, owned by root:
#   infrafence-gate   the setuid gate (exec/gate.c), mode 4755
#   infrafence-panel  the wrapper it execs (exec/infrafence-panel), mode 0755
# Every directory created by the plugin carries the $MARKER file, so the
# uninstaller removes only what is its own.

DA=/usr/local/directadmin
PLUGINS=$DA/plugins
PLUGIN=$PLUGINS/infrafence
LIBEXEC=/usr/local/libexec/infrafence-da
MARKER=.infrafence-da
PERL=/usr/bin/perl
# Core modules the plugin and its copy of Template Toolkit load. On the RHEL
# family many are separate perl-* packages, not all installed with perl-interpreter
# (AlmaLinux 9 has no locale.pm without perl-locale, AlmaLinux 10 no lib.pm
# without perl-lib).
PERL_MODULES="Config JSON::PP Digest::SHA Time::HiRes Time::Local IO::Select Socket Cwd Fcntl POSIX File::Basename File::Spec File::Path Scalar::Util Exporter constant base lib locale overload bytes Encode"

say()  { printf '%s\n' "$*"; }
warn() { printf 'infrafence-da: %s\n' "$*" >&2; }
die()  { warn "$*"; exit 1; }

FAILED=0
fail_check() { warn "check failed: $*"; FAILED=1; }
ok_check()   { say  "  ok  $*"; }

# A path is ours if it does not exist or carries our marker file.
ours() {
    [ ! -e "$1" ] || [ -f "$1/$MARKER" ]
}

# The mount options of the filesystem that holds $1 (the longest mount point
# that is a prefix of it).
mount_options() {
    awk -v p="$1" '
        { mp = $2; gsub(/\\040/, " ", mp)
          if ((p == mp || index(p, mp == "/" ? "/" : mp "/") == 1) && length(mp) >= best) { best = length(mp); opts = $4 } }
        END { print opts }' /proc/self/mounts 2>/dev/null
}

# The architecture names of the release's prebuilt gates.
gate_arch() {
    case $(uname -m) in
        amd64) echo x86_64 ;;
        arm64) echo aarch64 ;;
        *) uname -m ;;
    esac
}

# Whether $1 is owned by root, not a symlink and not writable by group or others.
root_owned() {
    [ ! -L "$1" ] && [ -e "$1" ] || return 1
    set -- $(stat -c '%u %a' "$1" 2>/dev/null) || return 1
    [ "${1:-}" = 0 ] && [ $(( 0${2:-777} & 022 )) -eq 0 ]
}

# Copies $1/$2 into the directory $3 (root's) and checks the copy against
# $1/SHA256SUMS, which packaging/build.sh writes for every file of exec/:
# what is checked is what gets installed, whatever happens to $1 meanwhile.
# The list ships in the same directory as the files: it catches a damaged or
# partly replaced plugin, not someone who can rewrite the whole directory
# (root or diradmin, whom the gate trusts anyway: DirectAdmin's sessions and
# admin.list are theirs). Prints the reason on failure.
copy_verified() {
    dir=$1 name=$2 into=$3
    if [ ! -f "$dir/SHA256SUMS" ] || [ -L "$dir/SHA256SUMS" ]; then
        echo "$dir/SHA256SUMS is missing (install from a release built by packaging/build.sh)"
        return 1
    fi
    if [ ! -f "$dir/$name" ] || [ -L "$dir/$name" ]; then
        echo "$dir/$name is missing"
        return 1
    fi
    cp "$dir/SHA256SUMS" "$into/.sums" && cp "$dir/$name" "$into/$name" || { echo "cannot copy $dir/$name"; return 1; }
    want=$(awk -v f="$name" '$2 == f || $2 == "*" f { print $1; exit }' "$into/.sums")
    got=$(sha256sum "$into/$name" | cut -d' ' -f1)
    rm -f "$into/.sums"
    if [ -z "$want" ] || [ "$want" != "$got" ]; then
        rm -f "$into/$name"
        echo "$dir/$name does not match the release's SHA256SUMS"
        return 1
    fi
}

# Puts the gate for this machine in the directory $2 (root's), as
# infrafence-gate: the release's prebuilt static binary for this
# architecture, checked against SHA256SUMS; else one built here from
# exec/gate.c with the C compiler, only when that source is root's (so not a
# copy DirectAdmin's Plugin Manager unpacked as diradmin) and matches
# SHA256SUMS. Prints the reason on failure.
gate_binary() {
    src=$1 out=$2
    arch=$(gate_arch)
    if [ -f "$src/exec/infrafence-gate-$arch" ]; then
        copy_verified "$src/exec" "infrafence-gate-$arch" "$out" || return 1
        mv "$out/infrafence-gate-$arch" "$out/infrafence-gate"
        return 0
    fi
    cc=$(command -v cc || command -v gcc || true)
    if [ -z "$cc" ]; then
        echo "the release has no gate for $arch and no C compiler is installed"
        return 1
    fi
    if ! root_owned "$src/exec/gate.c" || ! root_owned "$src/exec"; then
        echo "no gate for $arch, and $src/exec/gate.c is not root's: run the release's install.sh as root to build it"
        return 1
    fi
    copy_verified "$src/exec" gate.c "$out" || return 1
    "$cc" -O2 -o "$out/infrafence-gate" "$out/gate.c" >/dev/null 2>&1 || { rm -f "$out/gate.c"; echo "the gate does not compile here"; return 1; }
    rm -f "$out/gate.c"
}

# The checks of an install or update. $1: the plugin files (an installed
# plugin directory, or the release's plugin/).
preflight() {
    src=$1
    say "Checking this server (InfraFence DirectAdmin plugin ${VERSION:-unknown})"

    [ "$(id -u)" -eq 0 ] && ok_check "running as root" || fail_check "run this script as root"
    [ "$(uname -s)" = Linux ] && ok_check "Linux" || fail_check "this is not a Linux server"

    if [ -x "$DA/directadmin" ] && [ -d "$DA/data/admin" ]; then
        dav=$("$DA/directadmin" v 2>/dev/null | head -n 1 || true)
        ok_check "DirectAdmin ${dav:-found}"
    else
        fail_check "DirectAdmin is not installed ($DA/directadmin not found)"
    fi

    if [ -x "$PERL" ] && "$PERL" $(for m in $PERL_MODULES; do printf -- '-M%s ' "$m"; done) -e 1 >/dev/null 2>&1; then
        ok_check "Perl with the modules the plugin uses"
    else
        fail_check "$PERL with $PERL_MODULES is required (RHEL family: dnf install perl; Debian, Ubuntu: apt-get install perl)"
    fi
    if [ -x "$PERL" ] && "$PERL" -I"$src/lib" -e 'require Template::Config; $Template::Config::STASH = "Template::Stash"; require Template; Template->new or die' >/dev/null 2>&1; then
        ok_check "Template Toolkit (the plugin's own copy)"
    else
        fail_check "the plugin's copy of Template Toolkit ($src/lib/Template.pm) does not load"
    fi

    if [ -x /bin/bash ] && command -v timeout >/dev/null 2>&1 && command -v getent >/dev/null 2>&1 && readlink -e / >/dev/null 2>&1 &&
        command -v sha256sum >/dev/null 2>&1; then
        ok_check "bash, timeout, getent, readlink, sha256sum"
    else
        fail_check "/bin/bash, timeout, getent, GNU readlink and sha256sum are required"
    fi

    # Checked in a directory of root's own, removed at once.
    check_dir=$(mktemp -d)
    if why=$(gate_binary "$src" "$check_dir"); then
        ok_check "setuid gate for $(gate_arch)"
    else
        fail_check "$why"
    fi
    if why=$(copy_verified "$src/exec" infrafence-panel "$check_dir"); then
        ok_check "root wrapper matches the release"
    else
        fail_check "$why"
    fi
    rm -rf "$check_dir"

    # The gate trusts DirectAdmin's own binary only when root owns it and
    # others cannot change it (exec/gate.c).
    if root_owned "$DA/directadmin" && [ $(( 0$(stat -c %a "$DA/directadmin") & 06000 )) -eq 0 ]; then
        mode=$(stat -c %a "$DA/directadmin")
        if [ $(( 0$mode & 07 )) -eq 0 ]; then
            ok_check "$DA/directadmin is root's, mode $mode"
        else
            ok_check "$DA/directadmin is root's, mode $mode (others may run it; the gate counts only a DirectAdmin running as root or diradmin)"
        fi
    elif [ -e "$DA/directadmin" ]; then
        fail_check "$DA/directadmin must be owned by root, not writable by group or others, not setuid (now: $(stat -c '%U %a' "$DA/directadmin"))"
    fi

    case ",$(mount_options /usr/local/libexec)," in
        *,nosuid,*) fail_check "/usr/local is mounted nosuid: the gate cannot run as root" ;;
        *) ok_check "/usr/local allows setuid programs" ;;
    esac

    if ours "$LIBEXEC"; then
        ok_check "no conflicting files"
    else
        fail_check "$LIBEXEC exists but was not installed by this plugin; remove it first"
    fi

    free_kb=$(df -Pk /usr/local 2>/dev/null | awk 'NR==2 {print $4}')
    case ${free_kb:-} in
        ''|*[!0-9]*) fail_check "cannot read free disk space on /usr/local" ;;
        *) [ "$free_kb" -ge 10240 ] && ok_check "disk space" || fail_check "less than 10 MB free on /usr/local" ;;
    esac

    for f in plugin.conf admin/index.html admin/index.raw hooks/admin_txt.html images/admin_icon.svg \
             exec/infrafence-panel lib/InfraFence/DA/App.pm lib/Template.pm locale/en.json map/world.json \
             templates/infrafence/main.tmpl scripts/install.sh; do
        [ -f "$src/$f" ] || fail_check "package file missing: $f"
    done

    agent=
    for a in /usr/local/bin/infrafence-agent /usr/bin/infrafence-agent /usr/sbin/infrafence-agent /opt/infrafence/bin/infrafence-agent; do
        if [ -e "$a" ]; then agent=$a; break; fi
    done
    if [ -n "$agent" ]; then
        ok_check "InfraFence agent found at $agent"
    else
        say "  --  InfraFence agent not found; the plugin will show how to install it"
    fi

    [ "$FAILED" -eq 0 ]
}

# Installs the gate and the wrapper in $LIBEXEC, built in a temporary sibling
# and swapped in, so a page never runs a half-copied wrapper.
install_root_helpers() {
    src=$1
    parent=$(dirname "$LIBEXEC")
    mkdir -p "$parent"
    chown root:root "$parent" 2>/dev/null || true
    chmod go-w "$parent"
    tmp=$(mktemp -d "$parent/.infrafence-da-new.XXXXXX")
    chmod 0700 "$tmp"
    # Copied into root's directory first, then checked there: nothing can
    # change between the check and the install.
    why=$(gate_binary "$src" "$tmp") || { rm -rf "$tmp"; die "$why"; }
    why=$(copy_verified "$src/exec" infrafence-panel "$tmp") || { rm -rf "$tmp"; die "$why"; }
    chown root:root "$tmp/infrafence-panel" "$tmp/infrafence-gate"
    chmod 0755 "$tmp/infrafence-panel"
    chmod 4755 "$tmp/infrafence-gate"
    printf '%s\n' "${VERSION:-unknown}" > "$tmp/$MARKER"
    chmod 0644 "$tmp/$MARKER"
    chown root:root "$tmp" "$tmp/$MARKER"
    chmod 0755 "$tmp"
    # Root's own setting, kept across updates (see exec/gate.c).
    if [ -f "$LIBEXEC/gate.conf" ] && [ ! -L "$LIBEXEC/gate.conf" ]; then
        install -o root -g root -m 0644 "$LIBEXEC/gate.conf" "$tmp/gate.conf"
    fi
    if [ -e "$LIBEXEC" ]; then
        old=$(mktemp -d "$parent/.infrafence-da-old.XXXXXX")
        rmdir "$old"
        mv "$LIBEXEC" "$old"
        mv "$tmp" "$LIBEXEC"
        rm -rf "$old"
    else
        mv "$tmp" "$LIBEXEC"
    fi
}

# The plugin's own files, owned by diradmin like every DirectAdmin plugin
# (DirectAdmin writes plugin.conf when a plugin is turned on or off), readable
# by all (the pages run as the admin's account), writable by nobody else.
# Pages and scripts are executable. Nothing here runs as root through the
# plugin: what does lives in $LIBEXEC.
fix_plugin_modes() {
    dir=$1
    owner=root:root
    id diradmin >/dev/null 2>&1 && owner=diradmin:diradmin
    chown -R "$owner" "$dir"
    find "$dir" -type d -exec chmod 0755 {} +
    find "$dir" -type f -exec chmod 0644 {} +
    chmod 0755 "$dir"/admin/index.html "$dir"/admin/index.raw "$dir"/scripts/*.sh
}

# The directory each DirectAdmin admin keeps the plugin's language choice in
# (InfraFence::DA::Prefs), when it carries the marker.
admin_state_dirs() {
    [ -r "$DA/data/admin/admin.list" ] || return 0
    while IFS= read -r u; do
        case $u in ''|*[!a-z0-9_-]*) continue ;; esac
        home=$(getent passwd "$u" | cut -d: -f6)
        case $home in /?*) ;; *) continue ;; esac
        d=$home/.infrafence-da
        [ -d "$d" ] && [ ! -L "$d" ] && [ -f "$d/$MARKER" ] && printf '%s\n' "$d"
    done < "$DA/data/admin/admin.list"
}
