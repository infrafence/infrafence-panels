# InfraFence Panel Integrations

Plugins that bring [InfraFence](https://infrafence.com) server protection into the hosting control panels:

| Folder | Panel | Status | Docs |
|---|---|---|---|
| [`whm/`](whm/) | cPanel & WHM (WHM » Plugins) | available | [WHM plugin](https://infrafence.com/docs/whm-plugin) |
| [`plesk/`](plesk/) | Plesk Obsidian extension | in development | [Plesk extension](https://infrafence.com/docs/plesk-extension) |
| [`directadmin/`](directadmin/) | DirectAdmin plugin (admin level, Extra Features) | in development | [directadmin/README.md](directadmin/README.md) |

**Available (WHM):** included in the Basic, Pro and AutoMode plans (not Starter). Install it from your
InfraFence dashboard (Panels › cPanel & WHM). On Starter, or when the subscription is no longer active, the
plugin shows no data and its actions are off until the organization is on a paid plan again. Developers can
build the packages from source (see [whm/README.md](whm/README.md)).

**In development (Plesk):** the Plesk extension is not ready for production servers yet. It will be included
in the same paid plans.

**In development (DirectAdmin):** the DirectAdmin plugin has the same screens as the WHM plugin, in the same six
languages, inside DirectAdmin's Evolution skin. It is not ready for production servers yet and has not been tried
on a real DirectAdmin server. It will be included in the same paid plans. See
[directadmin/README.md](directadmin/README.md).

**WHM Overview:** the WHM plugin opens on an Overview with the protection status, the security score and
grade, the last 24 hours' critical events still open (problems resolved in the dashboard or by the agent,
such as a port closed, are shown as resolved and no longer counted; agent 1.0.34 or later), a map of where
the server's attacks came from (24 hours or 7 days) and the key figures, in the language each WHM user picks;
the Events screen filters by state (open, resolved) and by severity.
The score and the map come from the InfraFence dashboard through the agent's `panel score` and `panel map`
commands, which need agent 1.0.33 or later. The plugin is updated from the dashboard (Panel plugins), not with
the agent; from agent 1.0.35 and plugin 1.0.3 it says when a newer release is available. See
[whm/README.md](whm/README.md).

**WHM 1.1.0:** events show their details as in the dashboard (the mailbox, protocol and login method of a mail
attack, the CVE, attack type and site of a web firewall block, where an exposed database listens), and two new
screens list the **known SSH logins** of the last 30 days and the **regular clients of the database ports**
(with the Additional MySQL Access Hosts), each with **Add to whitelist**. They need agent 1.0.41 or later
(`panel ssh-logins`, `panel db-clients`, event `details`), which answers them from what it keeps on the server.
Overview for hosting providers: [InfraFence for cPanel & WHM](https://infrafence.com/integrations/cpanel-whm);
what the plugins show and need: [Hosting panels](https://infrafence.com/docs/hosting-panels).

The plugins are a thin interface. They talk to the InfraFence agent already installed on the server,
through `infrafence-agent panel …` (see [docs/panel-contract.md](docs/panel-contract.md); every field of every
reply is in [docs/panel-json.md](docs/panel-json.md)). They store no
InfraFence credentials, and they never change the firewall or ModSecurity by themselves.

## License

[Business Source License 1.1](LICENSE), like the agent: free for production use on any number of servers,
including your customers' servers, except to offer a competing product. Each version becomes Apache 2.0
four years after its first public release.
