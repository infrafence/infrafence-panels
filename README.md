# InfraFence Panel Integrations

Plugins that bring [InfraFence](https://infrafence.com) server protection into the hosting control panels:

| Folder | Panel | Status | Docs |
|---|---|---|---|
| [`whm/`](whm/) | cPanel & WHM (WHM » Plugins) | available | [WHM plugin](https://infrafence.com/docs/whm-plugin) |
| [`directadmin/`](directadmin/) | DirectAdmin plugin (admin level, Extra Features) | available | [DirectAdmin plugin](https://infrafence.com/docs/directadmin-plugin) |
| [`plesk/`](plesk/) | Plesk Obsidian extension (administrator) | available | [Plesk extension](https://infrafence.com/docs/plesk-extension) |

**Plans:** included in the Basic, Pro and AutoMode plans and in the free trial (not
Starter). Install them from your InfraFence dashboard (Panel plugins). On Starter,
or when the subscription is no longer active, a plugin shows no data and its actions are off until the
organization is on a paid plan again. Developers can build the packages from source (see
[whm/README.md](whm/README.md), [directadmin/README.md](directadmin/README.md) and
[plesk/README.md](plesk/README.md)).

**DirectAdmin:** the DirectAdmin plugin has the same screens as the WHM plugin, in the same six languages,
inside DirectAdmin's Evolution skin. It needs agent 1.0.50 or later. See
[directadmin/README.md](directadmin/README.md).

**Plesk:** the Plesk extension has the same screens, inside Plesk Obsidian 18.0.60 or later on Linux, for the
administrator only. It needs agent 1.0.58 or later. See [plesk/README.md](plesk/README.md).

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
