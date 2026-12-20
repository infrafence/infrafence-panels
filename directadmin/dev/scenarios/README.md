Test-only variants of the replies in `../fixtures/` (which are copies of the agent's own outputs).
Same field names and shapes; only the values change. A file missing here falls back to `../fixtures/`.

- `empty/`: nothing banned, allowed, found or reported; no other security tools; no sites.
- `monitor/`: monitor mode on (detections reported, nothing banned).
- `restricted/`: a site whose document root does not belong to its account (`scannable: false`), a site
  without account or document root, and scheduled scans turned off.
- `resolved/`: events and findings as agent 1.0.34 and later send them, with `subject`, `state`, `resolved_at`
  and `resolved_how` (the agent's own reference outputs, plus one more resolved event): a `db_exposed` resolved
  by a port closed, malware quarantined, files marked as expected or resolved in the dashboard. The default
  fixtures are from an older agent, without `state`: every event counts as open.
- `access/`: events as agent 1.0.41 sends them, with `details` (the agent's own reference output): a mail attack
  with mailbox, protocol and method, a WAF block with a CVE, an exposed database with `bind_address`.
- `hostile/`: markup, quotes and `javascript:` links in every text field (`status` says `entitlement: "ok"` so
  the plan, itself hostile, does not hide the pages), and invalid country codes, counts,
  score items and dates in `map` and `score`, for the escaping and validation tests.
- `directadmin/`: a DirectAdmin server as the agent is to describe it once it knows the panel (see
  "What the agent adds" in `../../README.md`): `control_panel: "directadmin"`, sites under
  `/home/<user>/domains/<domain>/public_html` (kind `site`), DirectAdmin's Brute Force Monitor in `coexistence`
  (`id: "bfm"`, `action_id: "coexist_bfm"`) and the MySQL access hosts in `db-clients`
  (`source: "directadmin_access_hosts"`), next to a declared client as agent 1.0.43 and later sends it
  (`source: "mysql_grants"`, the hosts of MySQL's own accounts). Written for the plugin before the agent sends
  them; replace them with the agent's own outputs once it does.
