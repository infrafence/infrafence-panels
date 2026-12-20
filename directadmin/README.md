# InfraFence for DirectAdmin

**Status: available.** Install it from your InfraFence dashboard (Panels › DirectAdmin); it needs agent
1.0.50 or later. How it is tested: [TESTING.md](TESTING.md).

A DirectAdmin plugin for the admin level: **Extra Features » InfraFence**, inside the Evolution skin. It
shows what the InfraFence agent on the server is doing and lets you act on it. It has the same screens as the
[WHM plugin](../whm/README.md), in the same six languages, and the same plans: **Basic, Pro and AutoMode** and the
free trial (not Starter).

| Screen | What it shows |
|---|---|
| Overview | At a glance: protection status, security score and grade, and whether anything needs attention; the key figures (attacks, critical events, bans, findings); the last 24 hours' critical events still open (and the latest ones resolved) and what takes points off the score, with a link to fix it in InfraFence; a world map of where this server's attacks came from (24 hours or 7 days); then the technical details (agent version, plugin version, heartbeat, plan, AutoMode) |
| Bans | Active bans; unban, or add the address to the whitelist |
| Whitelist | Addresses that are never banned, from this server and from the dashboard; add and remove |
| Findings | Malware and file integrity findings, and whether each is resolved |
| SSH logins | The known SSH logins of the last 30 days, and whether InfraFence never bans the address; add one to the whitelist |
| Database clients | The regular clients of the database, cache and admin ports and DirectAdmin's MySQL access hosts; add one to the whitelist |
| Events | Recent security events with their state, filtered by state and severity, and their details |
| Coexistence | Other security tools found (CSF, lfd, DirectAdmin's Brute Force Monitor, ModSecurity…) and how InfraFence works with each |
| Sites | Users, domains and document roots (`/home/<user>/domains/<domain>/public_html`) with malware scan coverage; start a scan |

What each screen needs from the agent, the plan rules (Starter, subscription not active, plan not known yet),
the "agent not installed" page and the notice of a newer plugin release are the same as in WHM: see
[../whm/README.md](../whm/README.md). Three things depend on agent work that is not done yet (see
[What the agent adds](#what-the-agent-adds)): finding this plugin's version, DirectAdmin's MySQL access hosts
on Database clients, and Brute Force Monitor on Coexistence. Until then those parts show what the agent
already sends.

![Overview](docs/screenshots/en-overview.png)

## How it works

The plugin is a thin interface. Every screen runs one command as root and reads JSON:

    infrafence-agent panel <command> [args] --json

(see [../docs/panel-contract.md](../docs/panel-contract.md) and [../docs/panel-json.md](../docs/panel-json.md)).
It holds no InfraFence credentials and never changes the firewall, Brute Force Monitor or any other tool by
itself.

### Who runs what

DirectAdmin runs a plugin's admin pages as the **UNIX account of the admin who is logged in** (`admin`, or any
other admin), not as root and not as `diradmin`
([plugin structure](https://docs.directadmin.com/developer/plugins/structure.html),
[writing a plugin](https://docs.directadmin.com/directadmin/customizing-workflow/writing-a-plugin.html)). The
agent's panel command needs root. Two programs, owned by root and outside the plugin directory, bridge that:

    admin page (admin's uid)
      -> /usr/local/libexec/infrafence-da/infrafence-gate     setuid root, C (plugin/exec/gate.c)
         -> /usr/local/libexec/infrafence-da/infrafence-panel root, bash (plugin/exec/infrafence-panel)
            -> infrafence-agent panel <command> ... --json

- **The gate** refuses, with the agent's error shape, unless every check below passes:
  - at least one argument, at most 16, each at most 4096 bytes;
  - the plugin is installed (its directory, `plugin.conf` and the install marker): a gate left behind after
    the plugin was deleted by hand does nothing (`gate_missing`);
  - the real user is in DirectAdmin's `data/admin/admin.list`, and is the `USERNAME` DirectAdmin passed;
  - `SESSION_ID` and `SESSION_KEY` name a live DirectAdmin session (`data/sessions/da_sess_<id>` with that `key=`
    and an `ip=`; the file owned by root or diradmin, not a symlink, not writable by others). If the file has
    a `username=` or `user=` line, it must name the caller; if it has `expiry=`, `expires=` or `expire=`, that
    time must not have passed;
  - DirectAdmin's binary (`/usr/local/directadmin/directadmin`) is root's, not writable by group or others and
    not setuid (`da_untrusted` otherwise); with `da_binary_strict=yes` in `gate.conf`, others may not even run it;
  - its direct parent is the plugin page: a process of the caller that runs the system Perl (`/usr/bin/perl`)
    and is **not dumpable** (`page_unprotected` otherwise; see below);
  - DirectAdmin's binary, running as root or diradmin, is among the page's nearest ancestors: a copy of
    DirectAdmin the admin account starts itself runs as that account and does not count. A website, cron job
    or shell of the admin account cannot use the gate.

  It becomes fully root (no supplementary groups) before reading other processes, and checks that the wrapper
  and every directory above it are root's and not writable by others. It execs the wrapper from `/`, with
  descriptors 0-2 open (on `/dev/null` if the caller closed them) and no others, no blocked or ignored
  signal, a two-variable environment (`PATH`, `LC_ALL=C`), umask 077, and no shell. The same checks as
  ConfigServer's CSF plugin for DirectAdmin, and more, in one place.
- **The page protects itself.** The page runs as the admin's UNIX account, like that account's websites and
  cron jobs. Such a process could read the page's session from `/proc/<pid>/environ`, or attach to it with
  ptrace (`kernel.yama.ptrace_scope=0` on RHEL-family systems) and make it run the gate. So the first thing
  `admin/index.raw` does, in a `BEGIN` block before it loads any module or reads anything, is
  `prctl(PR_SET_DUMPABLE, 0)` (x86_64 and aarch64): the kernel then makes its `/proc` files root's and refuses
  ptrace from the account. The page removes `SESSION_ID` and `SESSION_KEY` from its environment once read and
  passes them only to the gate. The gate refuses a dumpable parent. What remains is the short time between
  DirectAdmin starting Perl and that first line (the interpreter starting up), and DirectAdmin's other,
  unprotected pages of the same admin. On another architecture, or with a Perl elsewhere, the plugin
  refuses rather than run unprotected. The gate needs `CAP_SYS_PTRACE` to see what a non-dumpable process
  runs, which root has on a normal server (not in a container that drops it).
- **The wrapper** accepts only the panel commands and their documented options (each at most once),
  validates every value (IP addresses, `--limit`, `--since`, `--hours 24|168`, notes, actor), and checks that
  a scan target is a directory under `/home/<user>/domains/` of a DirectAdmin user that resolves to itself
  (`not_scannable` for a symlink). It finds the agent only at fixed paths, checks it is root's, and runs it
  through `timeout`, with a clean environment and no shell. Run by anyone but root, it refuses (`not_root`).

Why a setuid gate and not the alternatives:

- **sudo** is not installed on every DirectAdmin server (minimal Debian). `requiretty` is set on some EL7 and
  CloudLinux 7 systems. It would log every page view. And a sudoers rule lets any process of the admin account
  run the command: it cannot check the DirectAdmin session or that DirectAdmin started it.
- **`admin_run_as=root`** in `plugin.conf` exists only from DirectAdmin 1.689 (November 2025,
  [changelog](https://docs.directadmin.com/changelog/version-1.689.html)). It would run the whole page,
  template rendering and request parsing included, as root. The gate keeps the root part to about 600
  lines of C and 300 of bash.
- The release carries the gate built static (musl) for x86_64 and aarch64, so the server needs no compiler,
  and `exec/SHA256SUMS` for the gates, the wrapper and `gate.c`. Before it installs anything as root,
  `install.sh` copies each file into a root-only directory and checks the copy against that list; a
  missing list or a mismatch stops the install. On another architecture it builds the gate with `cc` from
  `gate.c`, only when that source is root's (the release tarball unpacked by root, not a copy the Plugin
  Manager unpacked as diradmin) and matches the list. The list travels with the files: it catches a damaged
  or partly replaced plugin directory. Who can rewrite the whole directory is root or diradmin, and
  diradmin is trusted anyway (DirectAdmin's sessions and `admin.list` are its files). The release itself is
  checked by the dashboard's signed download and the release `SHA256SUMS`.
- If `/usr/local` is mounted `nosuid`, the gate cannot work: `install.sh --check` says so, and nothing is
  changed.

### The pages

- `admin/index.html` is what DirectAdmin's menu opens. DirectAdmin wraps it in the Evolution skin, and it
  prints only a same-origin frame of `admin/index.raw`, plus a short script that sets the frame's height
  from a message the plugin page sends, checking the message's origin and sender.
- `admin/index.raw` is the plugin itself, a Perl CGI in DirectAdmin's raw mode
  ([raw mode](https://docs.directadmin.com/developer/plugins/raw_mode.html)). It prints its own status line and
  headers, and the full page in the plugin's own stylesheet: Evolution's colours, the WHM plugin's markup. It
  sends `X-Frame-Options: SAMEORIGIN` and a Content Security Policy that allows only its inline style and
  script, images from the same server and framing by DirectAdmin.
- **Perl**, like the WHM plugin, with the same modules (`InfraFence::DA::*`, copied from `InfraFence::WHM::*`
  and adapted) and templates. Only core modules of the system Perl are used. Perl is on every DirectAdmin
  server that runs CSF, Exim or SpamAssassin, but it is not guaranteed: `install.sh --check` says what is
  missing. Template Toolkit's pure-Perl modules come with the plugin (`packaging/vendor-tt.sh`, pinned by
  version and SHA-256), because DirectAdmin's Perl has no Template Toolkit.
- **Access.** The page answers only when it runs as the account DirectAdmin says is logged in, and never as
  root. Everything else is the gate's job: a user or reseller who reaches the page gets "DirectAdmin did not
  confirm your admin session" (HTTP 403), and no data.
- **Changes.** Unban, allow, remove and scan always show a confirmation page first. They, and the language
  selector, run only on a POST that carries the form token:
  HMAC-SHA256 of the DirectAdmin session id, keyed with the session key (both from DirectAdmin's
  environment; nothing is stored). When DirectAdmin passes the request's host, the `Origin` or `Referer` must be
  this server and port too. DirectAdmin's own referer check
  ([`check_referer`](https://docs.directadmin.com/directadmin/general-usage/all-directadmin-conf-values.html))
  still applies first. `--actor` is the DirectAdmin admin's user name.
- **Input, output, map, score.** As in WHM: addresses validated, notes capped, everything escaped in the
  templates, messages from a fixed list, the map drawn on the server as inline SVG, nothing loaded from other
  sites. The "Open in InfraFence" link sends no referrer.
- **Language.** The text follows DirectAdmin's language (`LANGUAGE`): English, Italian, Spanish, French,
  German or Portuguese (`plugin/locale/*.json`, the WHM plugin's strings with DirectAdmin's names). Each admin can
  pick another with the selector at the top. The choice is stored in the admin's own home,
  `~/.infrafence-da/prefs/<user>.json` (directory 0700, file 0600), because that is the only place the page
  can write. "Same as DirectAdmin" removes it.

## Install

When the plugin is ready, it will be installed from the InfraFence dashboard (Panel plugins › DirectAdmin), with
a signed install command to run as root, like the WHM plugin. Until then, from source.

**From the release tarball**, as root:

    tar xzf infrafence-da-VERSION.tar.gz
    cd infrafence-da-VERSION
    ./install.sh --check    # optional: only run the checks
    ./install.sh

**From DirectAdmin's Plugin Manager** (Admin › Extra Features › Plugin Manager › Add plugin): upload or give the
URL of `infrafence.tar.gz`. The file must keep that name: DirectAdmin names the plugin's directory after it.
DirectAdmin then runs `scripts/install.sh` as root.

Both check the server first: root, Linux, DirectAdmin, Perl and its modules, bash, `timeout`, `getent` and
GNU `readlink`, `sha256sum`, a gate for this architecture and a wrapper that match `exec/SHA256SUMS`,
DirectAdmin's binary owned by root and not writable by others, `/usr/local` not `nosuid`, no foreign files
in the way, and free space. If a check fails, nothing is changed. Services are never restarted, and DirectAdmin itself needs no
restart: it reads plugins from disk.

To remove: `./uninstall.sh` from the tarball, or `/usr/local/directadmin/plugins/infrafence/scripts/uninstall.sh --all`,
or Plugin Manager › Uninstall (which runs `scripts/uninstall.sh`). Each removes the gate, the wrapper and each
admin's language choice, only where the `.infrafence-da` marker is, and never the agent.

### Updating the plugin

Like WHM, from the dashboard and separately from the agent: a fresh install command replaces the plugin in place.
It keeps each admin's language and the plugin's on/off state in DirectAdmin. `plugin.conf` has no `update_url`,
so DirectAdmin's own update check is off. The Overview shows both versions and, once the agent reports
`plugin_latest`, a notice when a newer release exists.

### Files

| Path | |
|---|---|
| `/usr/local/directadmin/plugins/infrafence/` | the plugin: `plugin.conf`, `admin/index.html`, `admin/index.raw`, menu hooks and icon, Perl modules, Template Toolkit, templates, translations, world map data, scripts; owned by diradmin, writable only by its owner |
| `/usr/local/directadmin/plugins/infrafence/VERSION` | the plugin's version, read by the agent |
| `/usr/local/libexec/infrafence-da/infrafence-gate` | the setuid gate, root, 4755 |
| `/usr/local/libexec/infrafence-da/infrafence-panel` | the root wrapper, root, 0755 |
| `/usr/local/libexec/infrafence-da/gate.conf` | optional, root's, kept across updates: `session_check=no` turns off the session check, for a DirectAdmin release that keeps its sessions elsewhere; `da_binary_strict=yes` also refuses when others may run DirectAdmin's binary (mode `0700`/`0750`) |
| `/usr/local/directadmin/plugins/infrafence/exec/SHA256SUMS` | the checksums `install.sh` checks the gate, the wrapper and `gate.c` against |
| `~<admin>/.infrafence-da/prefs/<admin>.json` | each admin's language choice, written by the plugin |

## What the agent adds

The plugin works with today's agent. These are needed on the agent's side (infrafence-agent), and the plugin is
ready for them:

- `panelPluginByPanel` in `cmd/infrafence-agent/panelplugin.go`: a `directadmin` entry that reads
  `/usr/local/directadmin/plugins/infrafence/VERSION` (no package), so `status` carries `plugin_installed` and
  the dashboard can offer updates.
- `db-clients`: DirectAdmin's MySQL access hosts as declared clients. They are the hosts of the database
  users in `mysql.user`, which agent 1.0.43 and later already reads (`source: "mysql_grants"`), but with
  `/root/.my.cnf`, which DirectAdmin does not write: the agent must also try DirectAdmin's own option file,
  `/usr/local/directadmin/conf/my.cnf` (user `da_admin`). The plugin labels both `mysql_grants` and
  `directadmin_access_hosts`.
- `coexistence`: DirectAdmin's Brute Force Monitor, `id: "bfm"`, `kind: "brute_force"`, `action_id: "coexist_bfm"`.
- `control_panel: "directadmin"` in `status` and `sites`, with sites under `/home/<user>/domains/<domain>/public_html`.

`dev/scenarios/directadmin/` holds the replies the plugin expects.

## Development

    make test           # unit, controller and rendering tests (Docker, Debian 12), as root and as uid 1000
    make install-test   # install.sh, uninstall.sh, the pages, the gate and the wrapper on a fake DirectAdmin tree:
                        # Debian 12, Ubuntu 24.04, AlmaLinux 8, 9, 10
    make packages       # dist/: infrafence-da-VERSION.tar.gz, infrafence.tar.gz, SHA256SUMS
    make screenshots    # renders every screen with the mock agent in a stand-in for Evolution and captures it

`dev/mock-agent` is the WHM plugin's mock agent, with one more scenario, `directadmin` (see
[dev/README.md](dev/README.md)). `test/install/fake-directadmin.sh` builds the fake tree in a container: a
compiled stand-in for `/usr/local/directadmin/directadmin` that runs a page as the admin's account the way
DirectAdmin does (so the gate finds it among its ancestors), `admin.list`, sessions, users and their domains.
[TESTING.md](TESTING.md) covers the checks on a real DirectAdmin server.

### Releasing

A release is a tag `da-vX.Y.Z` that matches `VERSION`. Its files are `infrafence-da-X.Y.Z.tar.gz` (for
`install.sh`), `infrafence.tar.gz` (for the Plugin Manager) and `SHA256SUMS`, built by `make packages` and tested
by `make test` and `make install-test`.

Before a release: bump `VERSION`, `$VERSION` in `plugin/lib/InfraFence/DA/App.pm` and `version=` in
`plugin/plugin.conf` (all three checked by `t/00-compile.t`).

## Layout

    install.sh, uninstall.sh      release install and removal (run as root)
    VERSION
    plugin/                       what goes to /usr/local/directadmin/plugins/infrafence
      plugin.conf
      admin/index.html            the menu page: frames index.raw inside the Evolution skin
      admin/index.raw             the plugin (Perl CGI, raw mode)
      hooks/, images/             the Extra Features menu entry and icon
      lib/InfraFence/DA/          App (controller), Agent (calls the gate), CGI, I18n, Map, Prefs, Score, Util, Validate
      templates/infrafence/       Template Toolkit templates (the WHM plugin's, plus _page.tmpl)
      locale/, map/               translations; world outline (Natural Earth, public domain)
      exec/gate.c                 the setuid gate
      exec/infrafence-panel       the root wrapper
      scripts/                    install.sh, update.sh, uninstall.sh, run by the Plugin Manager; common.sh
    packaging/                    build.sh, vendor-tt.sh
    dev/                          mock agent, fixtures, scenarios, render, screenshots, Evolution stand-in
    t/                            unit, controller and rendering tests
    test/                         install test on a fake DirectAdmin tree
    docs/screenshots/
