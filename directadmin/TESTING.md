# Testing the DirectAdmin plugin

## Without DirectAdmin (Docker)

| Command | What it covers |
|---|---|
| `make test` | `perl -c` of every module, both pages and the mock agent; `bash -n` of the wrapper; the versions in `VERSION`, `App.pm` and `plugin.conf`; input validation; calling the agent through the gate (argv, `--timeout` from the page's deadline, only the session variables passed, `gate_missing`) and directly (timeouts, invalid output, clean environment, owner checks); the controller (pages, confirmation step, form token from the DirectAdmin session, Origin/Referer and port checks, every action's argv, validation before any change, the `denied` page); the DirectAdmin request (POST in the environment, `pipe_post` on stdin, size cap); rendering every screen in 6 languages; escaping of hostile agent output; translation files; the `page_unprotected` and `da_untrusted` refusals (403 with their reasons); `index.raw` makes itself not dumpable as its first code (checked by running its `BEGIN` block: `PR_GET_DUMPABLE` 0, `/proc` files root's); the session removed from `%ENV` right after the request is read; the `directadmin` scenario (Brute Force Monitor, MySQL access hosts, DirectAdmin document roots); `admin/index.html`. Runs as root and as an unprivileged user. |
| `make install-test` | On a fake DirectAdmin tree (`test/install/fake-directadmin.sh`), on Debian 12, Ubuntu 24.04 and AlmaLinux 8, 9 and 10: the checks fail cleanly without DirectAdmin; `--check` changes nothing; install, install again, `scripts/install.sh` and `scripts/update.sh` from the installed copy (same files), refusal outside `plugins/infrafence`; the pages run as the admin's account by the fake DirectAdmin binary, without and with the (mock) agent: status line and headers, the frame page, bans, Italian, confirmation, a bad token or another session's token (403, nothing asked), unban and scan with `--actor admin`, the language choice in the admin's home (0700/0600); plans and the update notice; **the gate**: a user and a reseller reaching the page get 403 and no data, as do a wrong or missing session and a `USERNAME` that is not the account; run outside DirectAdmin by the admin, a user or nobody it refuses; no arguments (argc 0), too many or too long arguments, a group-writable wrapper, a gate without its setuid bit; **the same-uid attack**: a dumpable Perl page, a non-dumpable caller that is not Perl, and DirectAdmin's binary started by the admin account itself are refused, a real page's `/proc` files are root's; **DirectAdmin's binary**: group-writable, setuid or owned by the admin is refused and `--check` says so, 0755 is noted, `da_binary_strict=yes` refuses 0755 and accepts 0700, a DirectAdmin replaced while the page runs (`exe` " (deleted)") is accepted; **the session file**: another admin's `username=`, a past `expiry=` refused, a future one and a file with neither accepted; **what the wrapper inherits**: `/` as directory, no blocked or ignored signal, stdin on `/dev/null` when closed, no other descriptors, two variables; a gate whose plugin or install marker is gone answers `gate_missing`; **the wrapper**: 40 inputs outside the contract (unknown commands, injected IPs, ranges, actors, repeated options, notes, limits, times, hours, paths outside `/home/<user>/domains/`, a symlinked document root, timeouts), run by the admin account, an untrusted agent; a note that contains an option's name accepted; a foreign `/usr/local/libexec/infrafence-da` refused; the on/off state kept; uninstall, `--check`, the marker rule; the Plugin Manager's way (unpack as diradmin, `scripts/install.sh` with the release's gate, `scripts/uninstall.sh`; without a prebuilt gate, a source that is not root's is not compiled); **what install.sh installs as root**: a changed wrapper or prebuilt gate, a missing `SHA256SUMS` and a changed `gate.c` are refused with nothing changed, a root-owned matching `gate.c` is built and works; no temporary directory left behind; and that no service is restarted. The containers run with `--cap-add SYS_PTRACE`, which root has on a server. |
| `make packages` | Builds `dist/` in Docker: the static gate for x86_64 and aarch64 (Alpine, musl), `infrafence-da-VERSION.tar.gz`, `infrafence.tar.gz` and `SHA256SUMS`, with owners and times normalised. |
| `make screenshots` | Renders every screen with the mock agent inside a stand-in for the Evolution page and saves PNGs to `docs/screenshots/` (needs Chrome or Chromium). |

The fake tree only exists inside throwaway containers; the test scripts refuse to run outside one. The fake
DirectAdmin binary is a small C program (`test/install/fake-da.c`) so that the gate finds it as
`/proc/<pid>/exe` among its ancestors, as it would find DirectAdmin.

## Scope: server-wide data, admins only

Every reply from the agent covers the whole server. The plugin is therefore for DirectAdmin admins only, never
for resellers or users:

- The menu entry is an admin hook (`hooks/admin_txt.html`); there are no reseller or user hooks.
- DirectAdmin serves `CMD_PLUGINS_ADMIN` to admins only. Even if a reseller or a user opens the page, it runs as
  their own account, and the gate refuses them (not in `admin.list`). Covered by `make install-test`.
- A website, cron job or shell of an admin account cannot use the gate: it needs a live DirectAdmin session,
  a non-dumpable Perl page as its parent, and DirectAdmin, running as root or diradmin, among that page's
  ancestors. It cannot borrow an open page either: the page is not dumpable, so its environment and ptrace
  are closed to the account. Covered by `make install-test`.

## On a real DirectAdmin server

Nothing here has been done yet. Use a test server or VM with a DirectAdmin trial licence, never a customer's
production server: Debian 12 or AlmaLinux 9 first, then Ubuntu 24.04, AlmaLinux 8 and 10, CloudLinux, and
DirectAdmin both before and after 1.689.

### 0. Before you start

    /usr/local/directadmin/directadmin v
    ls -l /usr/local/directadmin/plugins/ /usr/local/directadmin/data/sessions/ | head
    cat /usr/local/directadmin/data/admin/admin.list
    perl -MJSON::PP -MDigest::SHA -MTime::HiRes -e 'print "perl ok\n"'
    findmnt -no OPTIONS --target /usr/local
    ls -ln /usr/local/directadmin/directadmin /usr/bin/da; ls -ldn /usr/local/directadmin
    sysctl kernel.yama.ptrace_scope; uname -m; readlink -f /usr/bin/perl
    iptables-save | md5sum > /root/ifn-before.iptables
    systemctl list-units --state=running --no-legend | md5sum > /root/ifn-before.units

### 1. Install from the tarball, without the agent

    tar xzf infrafence-da-1.0.0.tar.gz && cd infrafence-da-1.0.0
    ./install.sh --check          # every line "ok"; nothing changed
    ./install.sh
    ./install.sh                  # again: same result, no errors

- [ ] **Extra Features** shows **InfraFence** with its icon, for an admin only (log in as a reseller and a user: no entry).
- [ ] The page opens inside Evolution (header, menu, breadcrumb), not as a bare page. The frame grows to the
      page's height (no inner scroll bar) and shrinks again on a shorter page.
- [ ] It shows "The InfraFence agent is not installed on this server" with the Add server button.
- [ ] `ls -l /usr/local/libexec/infrafence-da/`: `infrafence-gate` is `-rwsr-xr-x root root`, `infrafence-panel` `-rwxr-xr-x root root`.
- [ ] Firewall rules and running units are unchanged; DirectAdmin was not restarted.

### 2. Confirm what this plugin assumes about DirectAdmin

These were taken from the documentation, CSF and other plugins, not seen on a server. Check each, and fix the
plugin where one is wrong.

- [ ] The page runs as the admin's own account: add `print STDERR "uid=$<\n"` to a copy, or
      `ps -o user,args -C perl` while a page loads.
- [ ] The session file is `/usr/local/directadmin/data/sessions/da_sess_<SESSION_ID>`, owned by root or
      diradmin, with `key=<SESSION_KEY>` and a non-empty `ip=` line. If the gate answers "No valid DirectAdmin
      session." for a logged-in admin, compare the file with the environment (print `SESSION_ID` to stderr in a
      copy of `index.raw`). `session_check=no` in `/usr/local/libexec/infrafence-da/gate.conf` turns the check
      off until the gate is fixed.
- [ ] The session file's other lines: is there a user name (`username=`, `user=`) or an expiry (`expiry=`,
      `expires=`, `expire=`, as seconds since 1970)? The gate checks them when present. If DirectAdmin uses
      other names or another time format, report it so the gate can check them too. Log out: the session file
      is removed (or the page answers 403).
- [ ] DirectAdmin's binary: `ls -ln /usr/local/directadmin/directadmin` is owned by uid 0, not writable by
      group or others (expected `-rwxr-xr-x 0 0`). `./install.sh --check` reports its mode. Also try
      `da_binary_strict=yes` in `gate.conf` with `chmod 0700` on the binary (and restore it), then let
      DirectAdmin update itself once (`da update` or the panel) while a page is open: the plugin keeps working
      after the update and the mode is unchanged.
- [ ] DirectAdmin runs the page's Perl directly: `pstree -p` while a page loads shows
      `directadmin─perl─infrafence-gate─infrafence-panel` (the gate answers "...run only from DirectAdmin." when
      DirectAdmin is not among the page's ancestors, and `page_unprotected` when its parent is not the page).
      Check the DirectAdmin process that starts the page runs as root or diradmin (`ps -o user,pid,args`).
- [ ] The page is not dumpable: while a page loads (a slow screen, e.g. Events), `ls -ln /proc/<perl pid>/`
      shows `status`, `environ`, `mem` owned by uid 0; `su - admin -c 'cat /proc/<pid>/environ'` fails;
      with `kernel.yama.ptrace_scope=0`, `su - admin -c 'gdb -p <pid>'` (or `strace -p`) is refused.
- [ ] DirectAdmin passes `HTTP_HOST`, `SERVER_PORT`, and `HTTP_ORIGIN` or `HTTP_REFERER` to the page (if not, the
      plugin's Origin check is skipped and only the token and DirectAdmin's own referer check apply).
- [ ] A POST arrives in the `POST` variable (or on stdin with `?pipe_post=yes`).
- [ ] `index.raw`: DirectAdmin passes the status line and headers through as printed (303 after an action,
      403 on a bad token, `Content-Security-Policy`, `X-Frame-Options`).
- [ ] Evolution runs the frame page's script (the height), and does not block the same-origin frame.
- [ ] `LANGUAGE` carries DirectAdmin's language (switch to Italian in DirectAdmin: the plugin follows).

### 3. With the mock agent (before the real agent knows DirectAdmin)

    install -o root -g root -m 0755 dev/mock-agent /opt/infrafence/bin/infrafence-agent
    cp -r dev/fixtures dev/scenarios /opt/infrafence/bin/
    cp VERSION /opt/infrafence/VERSION
    printf 'MOCK_AGENT_SCENARIO=directadmin\nMOCK_AGENT_LOG=/tmp/mock-argv.log\n' > /opt/infrafence/bin/mock.conf

- [ ] Every screen in the table of [README.md](README.md) shows data. Coexistence lists Brute Force Monitor;
      Database clients lists "DirectAdmin: MySQL access hosts".
- [ ] Unban, Whitelist, Remove and Scan ask for confirmation, then run: `/tmp/mock-argv.log` shows
      `--actor <admin name>`.
- [ ] The language selector: pick Italiano, log out and in: still Italian. `ls -la ~admin/.infrafence-da/prefs/`.
- [ ] Log in as a second admin: their own language, and `--actor` is their name.
- [ ] Log in as admin, then "Login as" a reseller or user (`IS_LOGIN_AS`): no InfraFence entry for them.
- [ ] Open `/CMD_PLUGINS_ADMIN/infrafence/index.raw` directly as a reseller and as a user: refused by DirectAdmin
      or by the gate, never data.
- [ ] Post a form from another site (a local HTML file with the same fields): refused.
- [ ] As the admin account in a shell (`su - admin`): `/usr/local/libexec/infrafence-da/infrafence-gate status`
      answers `not_allowed`, also with `USERNAME`, `SESSION_ID` and `SESSION_KEY` copied from a live session.

### 4. With the real agent

- [ ] The same screens with the agent's own data; Sites lists the DirectAdmin users' domains.
- [ ] A scan of a document root under `/home/<user>/domains/<domain>/public_html` starts.
- [ ] Once the agent knows the plugin: the Overview shows **Plugin version**, and a newer release shows the notice.

### 5. Plugin Manager, update, removal

- [ ] Plugin Manager › Add plugin › URL of `infrafence.tar.gz` (password asked) installs it as
      `plugins/infrafence`, runs `scripts/install.sh` as root (the gate is installed), and the entry appears.
- [ ] Plugin Manager › Deactivate / Activate: the entry goes and comes back; `./install.sh` from a newer tarball
      keeps it deactivated.
- [ ] Plugin Manager › Uninstall: `/usr/local/libexec/infrafence-da` and `~admin/.infrafence-da` are gone,
      the agent stays.
- [ ] `./uninstall.sh` from the tarball does the same; running it again is harmless.
- [ ] Firewall rules and running units are unchanged after each step.
