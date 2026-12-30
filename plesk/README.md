# InfraFence for Plesk

**Status: available.** Install it from your InfraFence dashboard (Panel plugins › Plesk); it needs agent
1.0.58 or later (older ones neither list the domains nor read the sites' HTTPS logs). How it is tested: [TESTING.md](TESTING.md).

A Plesk Obsidian extension (18.0.60 or later, Linux) that shows what the InfraFence agent on the server is
doing, inside Plesk, and lets the administrator act on it. It has the same screens as the
[WHM plugin](../whm/README.md), and the same plans: **Basic, Pro and AutoMode** and the free trial (not Starter).
Guide: [Plesk extension](https://infrafence.com/docs/plesk-extension).

| Screen | What it shows | Actions |
|---|---|---|
| Overview | Protection status, security score and grade, whether anything needs attention; attacks, critical events, bans and findings; the last 24 hours' critical events still open and the latest resolved; what takes points off the score; a world map of where the attacks came from (24 hours or 7 days); technical details | Open in InfraFence |
| Bans | Active bans: address, reason, who banned it, when, expiry | Unban, Unban and allow |
| Whitelist | Addresses that are never banned, from this server and from the dashboard | Add address, Remove (entries added here) |
| Findings | Malware and file integrity findings, and whether each is resolved | Manage in InfraFence (link) |
| SSH logins | The known SSH logins of the last 30 days, and whether InfraFence never bans the address | Add to whitelist |
| Database clients | The regular clients of the database, cache and admin ports | Add to whitelist |
| Events | Recent security events with their state and details, filtered by period, state and severity | |
| Coexistence | The other security tools the agent found (Imunify360/ImunifyAV, fail2ban, CrowdSec, Plesk Firewall, BitNinja, Monarx, firewalld, ufw, ModSecurity and its rule sets…) and what InfraFence does about each | |
| Domains | Sites as the agent reads them from Plesk, and whether the scheduled scan covers them | Scan now (sites the agent can scan) |

**Plans.** On Starter, or when the subscription is not active, the extension shows no data and its actions are
off, until the organization is on a paid plan again. The agent refuses the commands itself; `Api.php` checks the
plan too, for older agents.

**Updates.** The extension is updated from the dashboard with a fresh install command, not with the agent. It
says when a newer release is available (agent 1.0.58 or later reports the installed version to the dashboard).

When the agent is missing, the extension shows one screen that sends the administrator to the dashboard
(Servers > Add server, https://infrafence.com/add-server) to get the install command.
It also adds a button on the Home page and in the left navigation, a status block on the Home page
(Security section of Customize), and Plesk Action Log events for every change.

Text is in en-US, it-IT, es-ES, fr-FR, de-DE, pt-PT and pt-BR.

![Overview](src/_meta/screenshots/1.png)

## How it works

```
browser ──(Plesk session, CSRF token)──▶ htdocs/api.php: Plesk SDK middleware        runs as psaadm
                                          Session ▸ UserRole(admin) ▸ Csrf ▸ plib/library/Api.php
                                                          │ pm_ApiCli::callSbin('infrafence-panel', [argv…])
                                                          ▼
                                   /usr/local/psa/admin/sbin/modules/infrafence/infrafence-panel   root
                                                          │ validates, clears the environment, exec (no shell)
                                                          ▼
                                   infrafence-agent panel <command> [args] --json      (docs/panel-json.md)
```

- **Administrator only.** The agent's data is server-wide (all accounts' sites, bans, events and findings),
  so the extension never shows it to resellers or customers. The page controller has `$_accessLevel = 'admin'`; the
  JSON API (`htdocs/api.php`) runs Plesk's SDK middleware `UserRole` with the administrator role only, then
  checks the session again; the Home block and the buttons exist only for the administrator.
- **Changes are POST only**, confirmed by the user in a dialog, and must carry the session's forgery
  protection token: Plesk's SDK middleware `Plesk\SDK\Middleware\Access\Csrf` checks it against the session
  and answers 403 when it is missing or wrong, before the extension's code runs. Requests without a Plesk
  session get 400. Every JSON reply has `X-Content-Type-Options: nosniff` and `Cache-Control: no-store`.
- **Preflight before every change.** The agent must report `agent_running`, and the target must exist in
  the agent's current state: the address must be banned to unban it, an entry must be in the whitelist and
  added from the panel to remove it, the document root must be a site the agent marks `scannable`.
- **Input is validated three times**: in the browser, in PHP (one IPv4 or IPv6 address, no ranges, no
  unspecified, broadcast or multicast address; notes up to 200 bytes), and in the root wrapper. The agent
  checks everything again.
- **The wrapper** (`src/sbin/infrafence-panel`):
  - refuses to run unless it is root (`not_root`); clears `BASH_ENV`, `ENV` and `CDPATH`, sets a safe `IFS`,
    and execs the agent with an empty environment, without a shell;
  - accepts only the contract commands and options, and checks each value against the agent's own rules;
  - for `scan`, resolves the document root with `readlink -e`, requires it inside the Plesk vhosts directory
    (`HTTPD_VHOSTS_D`), refuses one that is or goes through a symlink below it (`not_scannable`), and passes the
    resolved path to the agent, which checks again that it is a site's document root owned by its account;
  - runs the agent only if the binary and every directory above it, up to `/`, are owned by root and not
    writable by group or others (`agent_untrusted`);
  - stops the agent after the time it is given (`--timeout`, at most 25 seconds).

  Its refusals use the agent's error shape and codes, plus `agent_not_installed` and `agent_untrusted` of
  its own; exit status 1. Plesk installs it 0755 root:root (it does so for every module sbin file, and an
  extension's install scripts run as psaadm and cannot change that); it is run as root only through Plesk's
  setuid helper `mod_wrapper`, and run directly by anyone else it refuses at once.
- **One deadline per request.** A change makes up to four agent calls (status, the preflight list, the
  change, and the allow of "Unban and allow"); they share one deadline of 50 seconds, well below PHP's time
  limit, and each call gets only the time that is left.
- **Logs.** The agent's English `message` goes to the Plesk log with control characters replaced, so a
  reply cannot forge or split log lines.
- **It changes nothing on the host by itself.** Installing the extension adds files under Plesk's own
  directories only. It never touches iptables, nftables, ModSecurity, fail2ban or other tools; all changes
  go through the agent, which reports them to the dashboard as `panel_*` events with the Plesk login as
  the actor (`--actor admin`). Removing the extension leaves nothing behind.
- **No credentials.** The extension stores no token. "Open in InfraFence" is a plain https link to the
  server's page on the dashboard; the user signs in there normally.

The UI is React on the Plesk UI library that Plesk itself loads (the `plesk-ui-library` AMD module), so it
follows the panel version and its themes (the default Contrast theme and the dark theme) without any
styling of its own beyond spacing. The map is drawn from outlines in `src/htdocs/map/`
(Natural Earth, public domain); nothing is loaded from other sites. Names and log text that carry invisible or
direction-changing characters are shown with their code (`\u{202E}`), so a file name cannot pass for another.

## Agent replies

The replies are documented in [docs/panel-json.md](../docs/panel-json.md), the agent's own reference (the
same file in both plugins), and `dev/fixtures/` holds the agent's real outputs (`testdata/panel/*.json` of the
agent repository, unchanged). The extension follows them field by field:

- `status`: protection state from `agent_running`, `suspended`, `connected` and `monitor_mode`; `version`,
  `last_heartbeat`, `last_sync`, `plan`, `agent_id`, `dashboard_url` (https only). `automode` is shown as "not
  reported" while the dashboard sends `null`. Without a running agent the `null` fields show as "–".
- `bans`: `reason` is free text (shown as is, escaped), `created` and `expires` may be `null`, `total` beyond the
  500 listed is mentioned; `monitor_mode` is announced. `unban` replies: `scope`, `source` and `lifted_until`
  are shown ("lifted on this server only, until …"), with `reported`, `threat_feed` and `firewall_pending`.
- `allow`: one address only; `already`, `banned`, `own_address` and `loopback_address` each get their own
  message. `allowlist`: `source` `panel` entries can be removed, `dashboard` entries (and ranges) cannot.
- `findings`: `name`, `status` `detected`/`quarantined`, `detected` and `last_seen`; severities of both kinds.
- `events`: known `type` codes are translated, unknown ones shown as sent; `source` is "Reported by".
- `coexistence`: only the tools found; "What InfraFence does" is translated by `action_id`, and the agent's
  English `action` is shown for English or for an id this version does not know.
- `sites`: `scan_covered` ("Scheduled scan"), `scannable` (Scan now only when true), `malware_scan_enabled`
  (a notice when `false`), `kind` shown when the panel has several kinds (cPanel).
- Errors: every code in the reference has a translated message; `message` (English) is written to the Plesk
  log only.

## Layout

```
plesk/
  VERSION                  the extension's version; also in the zip, where the agent reads it
  build.sh                 tests, then dist/infrafence-plesk-<version>.zip and dist/SHA256SUMS (Docker, Python 3)
  test.sh                  the tests that need no Plesk
  package.json             the build's only dependency, esbuild (the zip contains no node modules)
  src/                     the extension: everything here except frontend/ goes into the zip
    meta.xml
    _meta/                 icons and catalog screenshots
    htdocs/                index.php, css/, images/, map/, dist/main.js (built)
    htdocs/api.php         JSON API entry point: Plesk SDK middleware (session, admin role, CSRF)
    plib/controllers/      IndexController (the page)
    plib/hooks/            Navigation, CustomButtons, Home (status block), ActionLog
    plib/library/          Api (the JSON actions), Agent (calls the wrapper), Validate, Config, Messages, HomeBlock
    plib/resources/locales/
    sbin/infrafence-panel  root wrapper
    frontend/              React sources (not shipped); lib/ holds the rules without UI
  tests/                   PHP tests with stand-ins for Plesk's classes, Node tests of frontend/lib
  dev/
    mock-agent             stand-in for infrafence-agent built on the reference outputs
    fixtures/              the agent's reference outputs (copied from the agent repository, unchanged)
    check-mock.py          the mock answers like the reference: keys, exit status, bytes
    install-mock.sh        puts the mock on a test container or VM
    test-wrapper.sh        checks that the wrapper refuses everything outside the contract
    check-locales.php      every locale has every key
    build-ui.mjs, zip.py   used by build.sh
```

## Build

```sh
./test.sh     # PHP syntax, languages, unit tests, the mock against the reference
./build.sh    # the same, then dist/infrafence-plesk-<version>.zip and dist/SHA256SUMS
```

Needs Docker (images pinned by digest in `dev/images.sh`) and Python 3.

### Releasing

A release is a tag `plesk-vX.Y.Z` that matches `VERSION`. Its files are `infrafence-plesk-X.Y.Z.zip` and
`SHA256SUMS`, built by `./build.sh`. They are published in the private repository the dashboard serves the
plugins from.

## Install

Customers install it from the dashboard: Panel plugins › Plesk gives the command to run as root on the server.
From source:

```sh
plesk bin extension -i infrafence-plesk-<version>.zip   # install or upgrade
plesk bin extension -u infrafence                       # remove
```

Optional setting in `/usr/local/psa/admin/conf/panel.ini` (https links only):

```ini
[ext-infrafence]
; where the "agent not installed" screen sends the administrator to add this server
addServerUrl = "https://infrafence.com/add-server"
```

"Open in InfraFence" always uses the `dashboard_url` the agent reports.

Testing: see [TESTING.md](TESTING.md).
