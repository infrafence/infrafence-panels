#!/bin/sh
# install.sh / uninstall.sh / pages / gate / wrapper test, run as root inside
# a throwaway container by test/install-test.sh. Never run it on a real server.
set -u
[ -f /.dockerenv ] || [ -n "${container:-}" ] || { echo "refusing to run outside a container" >&2; exit 1; }

HERE=$(cd "$(dirname "$0")" && pwd)
SRC_RO=${DA_SRC:-$(cd "$HERE/../.." && pwd)}
DA=/usr/local/directadmin
PLUGIN=$DA/plugins/infrafence
LIBEXEC=/usr/local/libexec/infrafence-da
GATE=$LIBEXEC/infrafence-gate
WRAPPER=$LIBEXEC/infrafence-panel
PASS=0 FAIL=0

ok()   { PASS=$((PASS + 1)); echo "ok $PASS - $*"; }
nok()  { FAIL=$((FAIL + 1)); echo "not ok - $*"; }
# The output of the last command run by t/tnot is kept in /tmp/t.out.
t()    { desc=$1; shift; if "$@" >/tmp/t.new 2>&1; then ok "$desc"; else nok "$desc"; sed 's/^/#   /' /tmp/t.new; fi; mv /tmp/t.new /tmp/t.out; }
tnot() { desc=$1; shift; if "$@" >/tmp/t.new 2>&1; then nok "$desc"; sed 's/^/#   /' /tmp/t.new; else ok "$desc"; fi; mv /tmp/t.new /tmp/t.out; }
has()  { grep -q -- "$2" "$1"; }

snapshot() { find /usr/local /home -xdev 2>/dev/null | grep -v '^/usr/local/share/man' | sort; }

# The release as build.sh lays it out, from the read-only source: the plugin
# with its copy of Template Toolkit (from the test image) and the static gate
# test/install-test.sh built (in /gate). Without one, install.sh builds the
# gate with the image's compiler; section 13 always does.
SRC=/tmp/infrafence-da-src
rm -rf $SRC
mkdir -p $SRC
(cd "$SRC_RO" && tar cf - install.sh uninstall.sh VERSION plugin) | (cd $SRC && tar xf - --no-same-owner)
cp -r /opt/infrafence-tt/lib/. $SRC/plugin/lib/
cp $SRC/VERSION $SRC/plugin/VERSION
ARCH=$(uname -m)
PREBUILT=
if [ -f /gate/infrafence-gate-$ARCH ]; then
    cp /gate/infrafence-gate-$ARCH $SRC/plugin/exec/
    PREBUILT=$SRC/plugin/exec/infrafence-gate-$ARCH
fi
# As packaging/build.sh writes it.
(cd $SRC/plugin/exec && sha256sum $(ls infrafence-gate-* 2>/dev/null) infrafence-panel gate.c > SHA256SUMS)
chmod -R go-w $SRC

. "$HERE/page.sh"

echo "# 1. without DirectAdmin the checks fail and nothing changes"
before=$(snapshot)
tnot "install.sh refuses a server without DirectAdmin" sh $SRC/install.sh
t "error names DirectAdmin" has /tmp/t.out "DirectAdmin is not installed"
t "nothing was changed" test "$before" = "$(snapshot)"

echo "# 2. fake DirectAdmin tree"
t "fake tree" sh "$HERE/fake-directadmin.sh"

echo "# 3. --check changes nothing"
before=$(snapshot)
t "install.sh --check passes" sh $SRC/install.sh --check
t "nothing was changed" test "$before" = "$(snapshot)"

echo "# 4. install"
t "install.sh" sh $SRC/install.sh
t "plugin.conf"            has $PLUGIN/plugin.conf '^id=infrafence$'
t "plugin.conf version"    has $PLUGIN/plugin.conf "^version=$(cat $SRC/VERSION)\$"
t "VERSION at the fixed path" test "$(cat $PLUGIN/VERSION)" = "$(cat $SRC/VERSION)"
t "pages executable"       test -x $PLUGIN/admin/index.raw -a -x $PLUGIN/admin/index.html
t "menu hooks"             test -f $PLUGIN/hooks/admin_txt.html -a -f $PLUGIN/images/admin_icon.svg
t "plugin owned by diradmin" test "$(stat -c %U $PLUGIN/admin/index.raw)" = diradmin
tnot "nothing in the plugin writable by others" sh -c "find $PLUGIN -perm /022 | grep ."
t "gate setuid root"       test "$(stat -c '%U %a' $GATE)" = "root 4755"
t "wrapper root 0755"      test "$(stat -c '%U %a' $WRAPPER)" = "root 755"
t "libexec marker"         test -f $LIBEXEC/.infrafence-da
if [ -n "$PREBUILT" ]; then
    t "the release's static gate" cmp $GATE $PREBUILT
fi
t "pages compile"          /usr/bin/perl -c $PLUGIN/admin/index.raw
tnot "no temporary directories left" sh -c "ls -a $DA /usr/local/libexec | grep -q 'infrafence-\\(new\\|old\\)'"

echo "# 5. install again (idempotent), then from the installed copy (Plugin Manager's install.sh)"
first=$(snapshot)
t "install.sh again" sh $SRC/install.sh
t "same files" test "$first" = "$(snapshot)"
t "scripts/install.sh" sh $PLUGIN/scripts/install.sh
t "same files" test "$first" = "$(snapshot)"
t "scripts/update.sh" sh $PLUGIN/scripts/update.sh
t "same files" test "$first" = "$(snapshot)"
cp -r $PLUGIN /tmp/elsewhere
tnot "scripts/install.sh outside the plugins directory" sh /tmp/elsewhere/scripts/install.sh
t "says where" has /tmp/t.out "must be installed as $PLUGIN"
rm -rf /tmp/elsewhere

echo "# 6. pages without the agent"
t "GET overview" page GET ""
t "status line 200" has /tmp/page.out '^HTTP/1.1 200 OK'
t "not installed page" has /tmp/page.out 'agent is not installed'
t "framed by DirectAdmin only" has /tmp/page.out "^Content-Security-Policy: .*frame-ancestors 'self'"
t "index.html" env PAGE_SCRIPT=index.html sh -c ". $HERE/page.sh; page GET page=bans"
t "frame of index.raw" has /tmp/page.out 'src="index.raw?page=bans"'

echo "# 7. pages with the (mock) agent"
mkdir -p /opt/infrafence/bin
cp "$SRC_RO/dev/mock-agent" /opt/infrafence/bin/infrafence-agent
cp -r "$SRC_RO/dev/fixtures" "$SRC_RO/dev/scenarios" /opt/infrafence/bin/
cp $SRC/VERSION /opt/infrafence/VERSION
chown -R root:root /opt/infrafence; chmod -R go-w /opt/infrafence; chmod 0755 /opt/infrafence/bin/infrafence-agent
printf 'MOCK_AGENT_LOG=/tmp/mock-argv.log\n' > /opt/infrafence/bin/mock.conf
t "overview"       page GET ""
t "protected"      has /tmp/page.out 'Protected'
t "map drawn"      has /tmp/page.out 'class="ifn-map-svg"'
t "bans"           page GET "page=bans"
t "ban listed"     has /tmp/page.out '203.0.113.7'
t "italian"        env PAGE_LANG=it sh -c ". $HERE/page.sh; page GET page=bans"
t "italian text"   has /tmp/page.out 'lang="it"'
t "confirm page"   page GET "page=bans&action=unban&ip=203.0.113.7"
TOKEN=$(token)
t "token in the form" has /tmp/page.out "name=\"csrf\" value=\"$TOKEN\""
rm -f /tmp/mock-argv.log
t "bad token"      page POST "" "page=bans&action=unban&ip=203.0.113.7&confirm=1&csrf=0000000000000000000000000000000000000000000000000000000000000000"
t "403"            has /tmp/page.out '^HTTP/1.1 403'
tnot "no unban asked" grep -q '"unban"' /tmp/mock-argv.log
t "token of another session" sh -c ". $HERE/page.sh; PAGE_USER=admin2; page POST '' 'page=bans&action=unban&ip=203.0.113.7&confirm=1&csrf=$TOKEN'"
t "403"            has /tmp/page.out '^HTTP/1.1 403'
t "unban"          page POST "" "page=bans&action=unban&ip=203.0.113.7&confirm=1&csrf=$TOKEN"
t "303"            has /tmp/page.out '^HTTP/1.1 303'
t "location"       has /tmp/page.out '^Location: index.raw?page=bans&notice=unban_ok&ip=203.0.113.7'
t "actor is the DirectAdmin admin" has /tmp/mock-argv.log '"unban","203.0.113.7","--actor","admin"'
t "scan of a DirectAdmin document root" sh -c "printf 'MOCK_AGENT_SCENARIO=directadmin\nMOCK_AGENT_LOG=/tmp/mock-argv.log\n' > /opt/infrafence/bin/mock.conf; . $HERE/page.sh; page POST '' 'page=sites&action=scan&path=/home/alice/domains/alice.example/public_html&confirm=1&csrf=$TOKEN'"
t "303"            has /tmp/page.out '^HTTP/1.1 303'
t "wrapper passed the path" has /tmp/mock-argv.log '"scan","/home/alice/domains/alice.example/public_html","--actor","admin"'
printf 'MOCK_AGENT_LOG=/tmp/mock-argv.log\n' > /opt/infrafence/bin/mock.conf
t "language"       page POST "" "page=bans&action=language&lang=it&csrf=$TOKEN"
t "303"            has /tmp/page.out '^HTTP/1.1 303'
P=/home/admin/.infrafence-da/prefs
t "prefs file in the admin's home" test -f $P/admin.json
t "prefs owned by the admin" test "$(stat -c '%U %a' $P/admin.json)" = "admin 600"
t "prefs dir 0700" test "$(stat -c %a $P)" = 700
t "now italian"    page GET "page=bans"
t "italian text"   has /tmp/page.out 'lang="it"'
t "other admin"    sh -c ". $HERE/page.sh; PAGE_USER=admin2; page GET page=bans"
t "keeps DirectAdmin's language" has /tmp/page.out 'lang="en"'
t "language back"  page POST "" "page=bans&action=language&lang=da&csrf=$TOKEN"
t "no stderr from the page" test ! -s /tmp/page.err

echo "# 7b. a plan without the plugin: no data asked, a forged action never reaches the agent"
printf 'MOCK_AGENT_SCENARIO=starter\nMOCK_AGENT_LOG=/tmp/mock-argv.log\n' > /opt/infrafence/bin/mock.conf
rm -f /tmp/mock-argv.log
t "starter overview" page GET ""
t "plan banner"    has /tmp/page.out 'included in the Basic, Pro and AutoMode plans'
t "forged unban"   page POST "" "page=bans&action=unban&ip=203.0.113.7&confirm=1&csrf=$TOKEN"
t "403"            has /tmp/page.out '^HTTP/1.1 403'
tnot "only status asked" grep -v '"status"' /tmp/mock-argv.log

echo "# 7c. a newer plugin release: a notice on every page"
printf 'MOCK_AGENT_PLUGIN_LATEST=9.0.0\n' > /opt/infrafence/bin/mock.conf
t "update overview" page GET ""
t "update notice"  has /tmp/page.out 'A new version of the plugin is available (9.0.0)'
rm -f /opt/infrafence/bin/mock.conf /tmp/mock-argv.log

echo "# 8. who may use it: the gate"
for u in alice reseller1; do
    t "$u: page runs"  sh -c ". $HERE/page.sh; PAGE_USER=$u; page GET page=bans"
    t "$u: 403"        has /tmp/page.out '^HTTP/1.1 403'
    t "$u: says why"   has /tmp/page.out 'DirectAdmin did not confirm your admin session'
    tnot "$u: no data" grep -q '203.0.113.7' /tmp/page.out
done
t "wrong session key"   sh -c ". $HERE/page.sh; PAGE_KEY=KeyadminWrong; page GET page=bans"
t "403"                 has /tmp/page.out '^HTTP/1.1 403'
t "no session"          sh -c ". $HERE/page.sh; PAGE_SESSION=; PAGE_KEY=; page GET page=bans"
t "403"                 has /tmp/page.out '^HTTP/1.1 403'
# Not checked: whose session it is (DirectAdmin's session file format is not
# documented; CSF checks only key= and ip= too). An admin holding another
# admin's session key is that admin already.
t "USERNAME of another account" sh -c "env -i PATH=/usr/bin:/bin REQUEST_METHOD=GET QUERY_STRING= USERNAME=admin2 SESSION_ID=Sessadmin2 SESSION_KEY=Keyadmin2Keyadmin2 $DA/directadmin page admin $PLUGIN/admin/index.raw > /tmp/page.out"
t "403 before anything" has /tmp/page.out '^HTTP/1.1 403'

# Runs a command as an account, as a website or a cron job of that account
# would (runuser is not in every minimal image).
as_user() { u=$1; shift; /usr/bin/perl -MPOSIX -e '@p = getpwnam(shift) or die; POSIX::setgid($p[3]); $) = "$p[3] $p[3]"; POSIX::setuid($p[2]); $< == $p[2] && $> == $p[2] or die; exec @ARGV or die' "$u" "$@"; }

# The gate run by the admin account, not from DirectAdmin (a website, a cron
# job, a shell of the account), with a live session in its environment.
gate_as() { u=$1; shift; as_user $u env -i PATH=/usr/bin:/bin USERNAME=$u SESSION_ID=Sess$u SESSION_KEY=Key${u}Key$u $GATE "$@"; }
expect_gate() {
    want=$1 desc=$2; shift 2
    out=$("$@" 2>&1); code=$?
    case "$out" in
        *"\"error\":\"$want\""*) [ $code -eq 1 ] && ok "gate: $desc ($want)" || nok "gate: $desc: exit $code" ;;
        *) nok "gate: $desc: want $want, got: $out" ;;
    esac
}
expect_gate not_allowed "admin outside DirectAdmin" gate_as admin status
expect_gate not_allowed "user outside DirectAdmin" gate_as alice status
expect_gate not_allowed "nobody" as_user nobody env -i PATH=/usr/bin:/bin $GATE status
# Through DirectAdmin, the probe (test/install/gate-probe.pl, a Perl page that
# makes itself not dumpable as admin/index.raw does) runs the gate with the
# arguments in PROBE. PROBE_USER, PROBE_SESSION and PROBE_KEY change who asks.
# PROBE_PAGE runs another page instead. A script, so that env can set these.
cat > /usr/local/bin/probe-da <<'EOF'
#!/bin/sh
u=${PROBE_USER:-admin}
exec env -i PATH=/usr/bin:/bin USERNAME=$u SESSION_ID=${PROBE_SESSION:-Sess$u} SESSION_KEY=${PROBE_KEY:-Key${u}Key$u} \
    PROBE="${1:-}" PROBE_DUMPABLE=${PROBE_DUMPABLE:-} PROBE_SIGNALS=${PROBE_SIGNALS:-} PROBE_CLOSE_STDIN=${PROBE_CLOSE_STDIN:-} \
    PROBE_EXTRA_FD=${PROBE_EXTRA_FD:-} PROBE_SLEEP=${PROBE_SLEEP:-} \
    /usr/local/directadmin/directadmin page $u ${PROBE_PAGE:-/usr/local/bin/gate-probe}
EOF
chmod 0755 /usr/local/bin/probe-da
probe() { /usr/local/bin/probe-da "$@"; }
probe status > /tmp/probe.out 2>&1
t "gate: through DirectAdmin, a contract command runs" has /tmp/probe.out '"ok":true'
expect_gate bad_request "too many arguments" probe "$(printf 'x %.0s' $(seq 1 17))"
expect_gate bad_request "argument too long" probe "allow 192.0.2.1 --note $(head -c 5000 /dev/zero | tr '\0' a) --actor admin"
expect_gate bad_request "argc 0" as_user admin env -i PATH=/usr/bin:/bin USERNAME=admin /usr/local/bin/gate-helpers argc0 $GATE
chmod 0775 $WRAPPER
expect_gate agent_untrusted "wrapper writable by its group" probe status
chmod 0755 $WRAPPER
chmod 0755 $GATE
expect_gate not_root "gate not setuid" probe status
chmod 4755 $GATE

echo "# 8b. the same-uid attack: only the protected page, started by DirectAdmin running as root"
expect_gate page_unprotected "a dumpable Perl page" env PROBE_DUMPABLE=1 /usr/local/bin/probe-da status
cat > /usr/local/bin/gate-probe-c <<EOF
#!/bin/sh
exec /usr/local/bin/gate-helpers nodump $GATE status
EOF
chmod 0755 /usr/local/bin/gate-probe-c
expect_gate page_unprotected "a protected caller that is not Perl" env PROBE_PAGE=/usr/local/bin/gate-probe-c /usr/local/bin/probe-da
# The admin account starts DirectAdmin's binary itself (it is 0755, as on a
# real server), as its own child: that DirectAdmin runs as admin, not root.
expect_gate not_allowed "DirectAdmin started by the admin account" as_user admin /usr/local/bin/probe-da status
# A page process is not dumpable: the files of its /proc directory are root's.
cat > /usr/local/bin/page-owner <<'EOF'
#!/usr/bin/perl
BEGIN { open my $fh, '<', '/usr/local/directadmin/plugins/infrafence/admin/index.raw' or die; local $/; my $src = <$fh>; my ($begin) = $src =~ /^(BEGIN \{.*?^\})/ms or die; eval $begin; die $@ if $@ }
print( ( stat "/proc/$$/status" )[4], "\n" );
EOF
chmod 0755 /usr/local/bin/page-owner
printf '#!/usr/bin/perl\nprint( ( stat "/proc/$$/status" )[4], "\\n" );\n' > /usr/local/bin/page-owner-plain
chmod 0755 /usr/local/bin/page-owner-plain
t "the page's BEGIN block makes it not dumpable" sh -c "env PROBE_PAGE=/usr/local/bin/page-owner /usr/local/bin/probe-da | grep -qx 0"
t "without it, the page is the admin's" sh -c "env PROBE_PAGE=/usr/local/bin/page-owner-plain /usr/local/bin/probe-da | grep -qx $(id -u admin)"

echo "# 8c. DirectAdmin's binary: root's, not changeable by others"
chmod 0775 $DA/directadmin
expect_gate da_untrusted "DirectAdmin writable by its group" probe status
t "install.sh --check reports it" sh -c "! sh $SRC/install.sh --check > /tmp/check.out 2>&1; grep -q 'must be owned by root' /tmp/check.out"
chmod 4755 $DA/directadmin
expect_gate da_untrusted "DirectAdmin setuid" probe status
chmod 0755 $DA/directadmin; chown admin $DA/directadmin
expect_gate da_untrusted "DirectAdmin owned by the admin" probe status
chown root $DA/directadmin; chmod 0755 $DA/directadmin
t "install.sh --check: mode 755 noted" sh -c "sh $SRC/install.sh --check | grep -q 'directadmin is root.s, mode 755 (others may run it'"
printf 'da_binary_strict=yes\n' > $LIBEXEC/gate.conf
expect_gate da_untrusted "strict: others may run DirectAdmin" probe status
chmod 0700 $DA/directadmin
probe status > /tmp/probe.out 2>&1
t "strict: DirectAdmin 0700 accepted" has /tmp/probe.out '"ok":true'
chmod 0755 $DA/directadmin; rm -f $LIBEXEC/gate.conf
# DirectAdmin updated while the page runs: its exe is "... (deleted)".
env PROBE_SLEEP=2 /usr/local/bin/probe-da status > /tmp/probe.out 2>&1 &
sleep 1
cp -p $DA/directadmin /tmp/da.new && mv -f /tmp/da.new $DA/directadmin
wait
t "DirectAdmin replaced by an update: still accepted" has /tmp/probe.out '"ok":true'

echo "# 8d. the session file"
S=$DA/data/sessions
mk_session() { printf "$2" > $S/da_sess_$1; chown diradmin:diradmin $S/da_sess_$1; chmod 0600 $S/da_sess_$1; }
mk_session SessOther 'key=KeyOtherKeyOther\nip=192.0.2.10\nusername=admin2\n'
expect_gate not_allowed "another admin's session" env PROBE_SESSION=SessOther PROBE_KEY=KeyOtherKeyOther /usr/local/bin/probe-da status
mk_session SessOld "key=KeyOldKeyOld\nip=192.0.2.10\nexpiry=$(( $(date +%s) - 60 ))\n"
expect_gate not_allowed "an expired session" env PROBE_SESSION=SessOld PROBE_KEY=KeyOldKeyOld /usr/local/bin/probe-da status
mk_session SessNew "key=KeyNewKeyNew\nip=192.0.2.10\nexpiry=$(( $(date +%s) + 600 ))\n"
t "a session that expires later" sh -c "env PROBE_SESSION=SessNew PROBE_KEY=KeyNewKeyNew /usr/local/bin/probe-da status | grep -q '\"ok\":true'"
mk_session SessNoName 'key=KeyA2KeyA2\nip=192.0.2.10\n'
t "a session without a user name (as CSF reads it)" sh -c "env PROBE_SESSION=SessNoName PROBE_KEY=KeyA2KeyA2 /usr/local/bin/probe-da status | grep -q '\"ok\":true'"
rm -f $S/da_sess_SessOther $S/da_sess_SessOld $S/da_sess_SessNew $S/da_sess_SessNoName

echo "# 8e. what the wrapper inherits"
cp -p $WRAPPER /tmp/wrapper.keep
# Perl, which leaves signals as it found them (a shell blocks or ignores some itself).
cat > $WRAPPER <<'EOF'
#!/usr/bin/perl
use Cwd ();
open my $st, '<', '/proc/self/status' or die;
print grep { /^Sig(?:Blk|Ign):/ } <$st>;
close $st;
print 'cwd=', Cwd::getcwd(), "\n";
print 'fd0=', readlink('/proc/self/fd/0'), "\n";
opendir my $d, '/proc/self/fd' or die;
my @open = grep { /^\d+$/ && $_ > 2 && ( readlink("/proc/self/fd/$_") || '' ) eq '/etc/hostname' } readdir $d;
print 'hostname-open=', scalar @open, "\n";
print 'env=', join( ' ', map { "$_=$ENV{$_}" } sort keys %ENV ), " \n";
EOF
chown root:root $WRAPPER; chmod 0755 $WRAPPER
env PROBE_SIGNALS=1 PROBE_CLOSE_STDIN=1 PROBE_EXTRA_FD=1 /usr/local/bin/probe-da status > /tmp/probe.out 2>&1
t "wrapper runs in /" has /tmp/probe.out '^cwd=/$'
t "no blocked signal" has /tmp/probe.out '^SigBlk:[[:space:]]*0*$'
# Perl ignores SIGFPE (0x80) by itself when it starts; the probe ignored SIGINT (0x2).
t "no ignored signal (but Perl's own SIGFPE)" sh -c "grep -q '^SigIgn:[[:space:]]*0*80$' /tmp/probe.out || { cat /tmp/probe.out; false; }"
t "a closed stdin is /dev/null" has /tmp/probe.out '^fd0=/dev/null$'
t "other descriptors closed" has /tmp/probe.out '^hostname-open=0$'
t "two-variable environment" has /tmp/probe.out '^env=LC_ALL=C PATH=/usr/sbin:/usr/bin:/sbin:/bin $'
cp -p /tmp/wrapper.keep $WRAPPER

echo "# 8f. a gate left behind does nothing"
mv $PLUGIN/plugin.conf /tmp/plugin.conf.keep
expect_gate gate_missing "plugin removed by hand" probe status
mv /tmp/plugin.conf.keep $PLUGIN/plugin.conf
mv $LIBEXEC/.infrafence-da /tmp/marker.keep
expect_gate gate_missing "install marker missing" probe status
mv /tmp/marker.keep $LIBEXEC/.infrafence-da
probe status > /tmp/probe.out 2>&1
t "back in place: runs" has /tmp/probe.out '"ok":true'

echo "# 9. the wrapper refuses everything outside the panel contract"
expect() {
    want=$1; shift
    out=$($WRAPPER "$@" 2>&1); code=$?
    case "$out" in
        *"\"error\":\"$want\""*) [ $code -eq 1 ] && ok "wrapper: $want: $*" || nok "wrapper: $want: $*: exit $code" ;;
        *) nok "wrapper: $want: $*: got: $out" ;;
    esac
}
expect bad_request
expect unknown_command      rm -rf /
expect unknown_command      'status;id'
expect unknown_command      panel status
expect unknown_command      config
expect invalid_ip           unban '1.2.3.4;id' --actor admin
expect invalid_ip           unban '$(id)' --actor admin
expect invalid_ip           unban 1.2.3.4/24 --actor admin
expect invalid_ip           allow 10.0.0.0/8 --actor admin
expect invalid_ip           allow 999.1.1.1 --actor admin
expect invalid_ip           disallow 10.0.0.0/8 --actor admin
expect invalid_actor        unban 1.2.3.4
expect invalid_actor        unban 1.2.3.4 --actor 'x y'
expect invalid_actor        unban 1.2.3.4 --actor da:admin
expect invalid_actor        unban 1.2.3.4 --actor -x
expect bad_request          unban 1.2.3.4 --actor admin --actor root
expect bad_request          unban 1.2.3.4 5.6.7.8 --actor admin
expect bad_request          allow 1.2.3.4 --note '-x' --actor admin
expect bad_request          allow 1.2.3.4 --note "$(printf 'a\nb')" --actor admin
expect bad_request          allow 1.2.3.4 --note "$(printf '%0201d' 0)" --actor admin
expect bad_request          allow 1.2.3.4 --note a --note b --actor admin
expect bad_request          bans --limit 501
expect bad_request          bans --limit 0
expect bad_request          bans --limit 5 --limit 6
expect bad_request          bans --actor admin
expect bad_request          events --since 'yesterday'
expect bad_request          map --hours 48
expect bad_request          status --json
expect bad_request          status extra
expect invalid_path         scan relative/path --actor admin
expect invalid_path         scan /home/alice/domains/../../../etc --actor admin
expect invalid_path         scan '/home/alice/domains/a b' --actor admin
expect not_a_document_root  scan /etc --actor admin
expect not_a_document_root  scan /home/alice --actor admin
expect not_a_document_root  scan /home/alice/domains/no-such.example/public_html --actor admin
expect not_a_document_root  scan /home/nosuchuser/domains/x.example/public_html --actor admin
mkdir -p /home/alice/domains/evil.example; ln -s /home/alice/domains/alice.example/public_html /home/alice/domains/evil.example/public_html
expect not_scannable        scan /home/alice/domains/evil.example/public_html --actor admin
rm -rf /home/alice/domains/evil.example
expect bad_request          --timeout 0 status
expect bad_request          --timeout 26 status
expect bad_request          --timeout x status
out=$(as_user admin $WRAPPER status 2>&1)
case "$out" in *'"error":"not_root"'*) ok "wrapper: not_root when run by the admin account" ;; *) nok "wrapper as admin: $out" ;; esac
t "wrapper: a contract command reaches the agent" sh -c "$WRAPPER --timeout 5 bans --limit 5 | grep -q '\"ok\":true'"
# Options are told apart by name, not by text inside a value.
t "wrapper: a note that mentions an option" sh -c "$WRAPPER allow 192.0.2.77 --note 'moved --since today, --limit 5' --actor admin | grep -q '\"ok\":true'"
chmod 0777 /opt/infrafence/bin/infrafence-agent
expect agent_untrusted      status
chmod 0755 /opt/infrafence/bin/infrafence-agent

echo "# 10. conflicts are refused"
rm -rf /usr/local/libexec/infrafence-da.keep
mv $LIBEXEC /usr/local/libexec/infrafence-da.keep
mkdir -p $LIBEXEC; echo foreign > $LIBEXEC/infrafence-panel
before=$(snapshot)
tnot "foreign libexec directory refused" sh $SRC/install.sh
t "nothing was changed" test "$before" = "$(snapshot)"
rm -rf $LIBEXEC; mv /usr/local/libexec/infrafence-da.keep $LIBEXEC

echo "# 11. the on/off state DirectAdmin keeps in plugin.conf survives a reinstall"
sed -i 's/^active=.*/active=no/' $PLUGIN/plugin.conf
t "install.sh" sh $SRC/install.sh
t "still off" has $PLUGIN/plugin.conf '^active=no$'
sed -i 's/^active=.*/active=yes/' $PLUGIN/plugin.conf

echo "# 12. uninstall"
mkdir -p /home/admin2/.infrafence-da
t "uninstall.sh --check" sh $SRC/uninstall.sh --check
cp /tmp/t.out /tmp/check.out
t "lists the gate" has /tmp/check.out "remove $LIBEXEC"
t "lists the prefs" has /tmp/check.out "remove /home/admin/.infrafence-da"
t "lists the plugin" has /tmp/check.out "remove $PLUGIN"
t "gate still there" test -u $GATE
t "uninstall.sh" sh $SRC/uninstall.sh
t "plugin removed" test ! -e $PLUGIN
t "gate and wrapper removed" test ! -e $LIBEXEC
t "prefs removed" test ! -e /home/admin/.infrafence-da
t "a directory without the marker is kept" test -d /home/admin2/.infrafence-da
t "agent kept" test -x /opt/infrafence/bin/infrafence-agent
t "uninstall.sh again" sh $SRC/uninstall.sh

echo "# 13. Plugin Manager: unpacks the upload into plugins/infrafence and runs scripts/install.sh"
mkdir -p $PLUGIN
(cd $SRC/plugin && tar cf - .) | (cd $PLUGIN && tar xf -)
chown -R diradmin:diradmin $PLUGIN
if [ -n "$PREBUILT" ]; then
    t "scripts/install.sh" sh $PLUGIN/scripts/install.sh
    t "the release's gate, checked" cmp $GATE $PREBUILT
    t "page works" page GET "page=bans"
    t "200" has /tmp/page.out '^HTTP/1.1 200 OK'
fi
# Without a prebuilt gate for this machine the source would be compiled as
# root: not a source the Plugin Manager unpacked as diradmin.
find $PLUGIN/exec -name 'infrafence-gate-*' -delete
t "scripts/uninstall.sh (before the Plugin Manager deletes the directory)" sh $PLUGIN/scripts/uninstall.sh
t "gate removed" test ! -e $LIBEXEC
tnot "no prebuilt gate, source not root's: refused" sh $PLUGIN/scripts/install.sh
t "says why" has /tmp/t.out "gate.c is not root's"
t "nothing installed" test ! -e $LIBEXEC
t "plugin directory left to the Plugin Manager" test -d $PLUGIN
rm -rf $PLUGIN

echo "# 14. install.sh checks what it installs as root"
T=/tmp/infrafence-da-tampered
tmp_before=$(find /tmp -maxdepth 1 -name 'tmp.*' | sort)
rm -rf $T; cp -a $SRC $T
echo 'exec /bin/sh' >> $T/plugin/exec/infrafence-panel
before=$(snapshot)
tnot "a changed wrapper is refused" sh $T/install.sh
t "says why" has /tmp/t.out "infrafence-panel does not match"
t "nothing was changed" test "$before" = "$(snapshot)"
rm -rf $T; cp -a $SRC $T
if [ -n "$PREBUILT" ]; then
    printf 'x' >> $T/plugin/exec/infrafence-gate-$ARCH
    tnot "a changed prebuilt gate is refused" sh $T/install.sh
    t "says why" has /tmp/t.out "infrafence-gate-$ARCH does not match"
    rm -rf $T; cp -a $SRC $T
fi
rm -f $T/plugin/exec/SHA256SUMS
tnot "no SHA256SUMS: refused" sh $T/install.sh
t "says why" has /tmp/t.out "SHA256SUMS is missing"
t "nothing was changed" test "$before" = "$(snapshot)"
# No prebuilt gate, a root-owned source that matches: built here.
rm -rf $T; cp -a $SRC $T
find $T/plugin/exec -name 'infrafence-gate-*' -delete
t "no prebuilt gate: built from the root-owned source" sh $T/install.sh
t "gate installed" test -u $GATE
if [ -n "$PREBUILT" ]; then
    tnot "not the release's static gate" cmp -s $GATE $PREBUILT
fi
probe status > /tmp/probe.out 2>&1
t "the built gate works" has /tmp/probe.out '"ok":true'
sed -i 's/MAX_ARGS 16/MAX_ARGS 99/' $T/plugin/exec/gate.c
sh $T/uninstall.sh >/dev/null
tnot "a changed gate source is refused" sh $T/install.sh
t "says why" has /tmp/t.out "gate.c does not match"
rm -rf $T
t "no temporary directories left in /tmp" test "$tmp_before" = "$(find /tmp -maxdepth 1 -name 'tmp.*' | sort)"

t "no service restarted" test ! -s /var/log/fake-restarts.log

echo "1..$((PASS + FAIL))"
echo "# passed $PASS, failed $FAIL"
[ "$FAIL" -eq 0 ]
