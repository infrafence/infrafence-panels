#!/bin/sh
# Builds a fake DirectAdmin tree inside a throwaway container, with just
# enough for install.sh, uninstall.sh, the plugin's pages and its gate:
#   - /usr/local/directadmin/directadmin (fake-da.c: `v`, and `page` to run a
#     plugin page as an account, the way DirectAdmin does)
#   - the diradmin account, two admins (admin, admin2), a reseller and two users
#     with sites under /home/<user>/domains/<domain>/public_html
#   - data/admin/admin.list and reseller.list, data/users/<user>/,
#     data/sessions/da_sess_<id> (key=, ip=), owned by diradmin
#   - the plugins directory
# Never run this on a real server.
set -eu
[ -f /.dockerenv ] || [ -n "${container:-}" ] || { echo "refusing to run outside a container" >&2; exit 1; }

HERE=$(cd "$(dirname "$0")" && pwd)
DA=/usr/local/directadmin

mkdir -p $DA/data/admin $DA/data/users $DA/data/sessions $DA/plugins $DA/scripts/custom
cc -O2 -o $DA/directadmin "$HERE/fake-da.c"
# As on a current DirectAdmin server: the binary root's and 0755 (others may
# run it), its directory diradmin's (scripts/set_permissions.sh).
chown root:root $DA/directadmin
chmod 0755 $DA/directadmin
# The gate's test helpers (test/install/helpers.c, gate-probe.pl).
cc -O2 -o /usr/local/bin/gate-helpers "$HERE/helpers.c"
install -m 0755 "$HERE/gate-probe.pl" /usr/local/bin/gate-probe

id diradmin >/dev/null 2>&1 || useradd -r -M -d $DA -s /bin/false diradmin
for u in admin admin2 reseller1 alice bob; do
    id "$u" >/dev/null 2>&1 || useradd -m -s /bin/sh "$u"
done
printf 'admin\nadmin2\n' > $DA/data/admin/admin.list
printf 'reseller1\n' > $DA/data/admin/reseller.list
for u in admin admin2 reseller1 alice bob; do
    mkdir -p $DA/data/users/$u
    printf 'username=%s\nlanguage=en\n' "$u" > $DA/data/users/$u/user.conf
done
for s in alice:alice.example alice:alice.example.net bob:bob.example; do
    u=${s%%:*} d=${s#*:}
    mkdir -p /home/$u/domains/$d/public_html
    chown -R $u:$u /home/$u/domains
done
chown -R diradmin:diradmin $DA/data
chmod 0700 $DA/data/admin
chmod 0600 $DA/data/admin/admin.list $DA/data/admin/reseller.list
chown diradmin:diradmin $DA
chmod 0755 $DA
chmod 0700 $DA/data/sessions

# A live session per account that may open the page: SESSION_ID Sess<user>,
# key Key<user>Key<user>. (key= and ip= as CSF reads them; username= is a guess.)
for u in admin admin2 reseller1 alice; do
    printf 'key=Key%sKey%s\nip=192.0.2.10\nusername=%s\n' "$u" "$u" "$u" > $DA/data/sessions/da_sess_Sess$u
    chown diradmin:diradmin $DA/data/sessions/da_sess_Sess$u
    chmod 0600 $DA/data/sessions/da_sess_Sess$u
done

# Anything that would restart a service logs the call instead.
for s in systemctl service; do
    printf '#!/bin/sh\necho "%s $*" >> /var/log/fake-restarts.log\n' "$s" > /usr/local/sbin/$s
    chmod 0755 /usr/local/sbin/$s
done
echo "fake DirectAdmin tree ready"
