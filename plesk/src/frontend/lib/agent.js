// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

// The rules shared with the WHM and DirectAdmin plugins (whm/plugin/lib/InfraFence/WHM/App.pm): who may
// use the plugin, what counts as resolved, which details of an event are shown. No UI here, so that
// tests/lib.test.mjs can run them.

const PAID_PLANS = ['basic', 'pro', 'automode'];
export const GATES = ['plan_required', 'unpaid', 'unknown'];

/**
 * 'ok' when the plugin may show data and act, else why not: plan_required (Starter), unpaid
 * (protection switched off, e.g. the subscription stopped) or unknown (no plan from the dashboard
 * yet). The agent's own `entitlement` wins; agents before 1.0.34 send only plan and protection.
 */
export const entitlement = status => {
    if (!status || !status.ok || !status.agent_running) {
        return 'unknown';
    }
    if (status.entitlement === 'ok' || GATES.includes(status.entitlement)) {
        return status.entitlement;
    }
    const plan = typeof status.plan === 'string' && status.plan ? status.plan : null;
    if (plan && !PAID_PLANS.includes(plan)) {
        return 'plan_required';
    }
    if (status.protection === 'disabled') {
        return 'unpaid';
    }
    return !plan || ('entitled' in status && !status.entitled) ? 'unknown' : 'ok';
};

const VERSION = /^[0-9]{1,6}(\.[0-9]{1,6}){1,3}$/;

/** Compares two versions number by number: 1.0.10 is newer than 1.0.9. */
export const versionCompare = (a, b) => {
    const x = a.split('.').map(Number);
    const y = b.split('.').map(Number);
    for (let i = 0; i < Math.max(x.length, y.length); i++) {
        const d = (x[i] || 0) - (y[i] || 0);
        if (d) {
            return Math.sign(d);
        }
    }
    return 0;
};

/** The newer release the dashboard knows of (`plugin_latest`), or null. */
export const pluginUpdate = (status, version) => {
    const latest = status && status.agent_running ? status.plugin_latest : null;
    return typeof latest === 'string' && VERSION.test(latest) && VERSION.test(version) && versionCompare(latest, version) > 0
        ? latest
        : null;
};

const SEVERITY_RANK = { critical: 4, high: 3, warning: 2, medium: 2, low: 1, info: 0 };
export const SEVERITY_FILTER = { all: 0, warning: 2, critical: 3 };

export const severityRank = item => SEVERITY_RANK[item.severity] || 0;

export const isResolved = item => item.state === 'resolved';

/** resolved, open (also every event of an agent without `state`), or '' for an event that is not a problem. */
export const stateOf = item => {
    if (isResolved(item)) {
        return 'resolved';
    }
    return !('state' in item) || item.state === 'open' ? 'open' : '';
};

const time = value => Date.parse(value) || 0;

const ATTENTION_MAX = 10;
const RESOLVED_MAX = 3;

/** The Overview's "needs attention": open problems, the most severe first, and the last ones resolved. */
export const attention = events => {
    const problems = events.filter(e => severityRank(e) >= SEVERITY_FILTER.warning);
    const open = problems.filter(e => !isResolved(e)).map(e => ({ ...e, critical: severityRank(e) >= SEVERITY_FILTER.critical }));
    const critical = open.filter(e => e.critical).length;
    const seen = new Set();
    const resolved = problems
        .filter(isResolved)
        .sort((a, b) => time(b.resolved_at) - time(a.resolved_at))
        .filter(e => !e.subject || (!seen.has(e.subject) && seen.add(e.subject)));
    return {
        critical,
        warning: open.length - critical,
        events: open.sort((a, b) => b.critical - a.critical || time(b.time) - time(a.time)).slice(0, ATTENTION_MAX),
        resolved: resolved.slice(0, RESOLVED_MAX),
        resolvedCount: resolved.length,
    };
};

/**
 * Text from the agent shown as it is (mailboxes, user names, hosts): without control, format (bidi
 * overrides, zero-width) or line separator characters, so it cannot pass for another name.
 */
/**
 * Names and log text come from outside (a customer picks the file names): characters that are invisible
 * or change the reading direction are shown as \u{202E}, so that a name cannot pass for another one.
 */
export const visible = value => (typeof value === 'string'
    ? value.replace(/[\p{Cc}\p{Cf}\u2028\u2029]/gu, c => `\\u{${c.codePointAt(0).toString(16).toUpperCase().padStart(4, '0')}}`)
    : value);

export const isPlain = value => typeof value === 'string' && value !== '' && !/[\p{Cc}\p{Cf}\u2028\u2029]/u.test(value);

// The event details shown, in this order, with each one's length cap (agent 1.0.41 and later).
const DETAILS = [
    ['target_user', 254], ['protocol', 20], ['auth_method', 20], ['attempts', 6],
    ['recipient', 254], ['recipient_domain', 253], ['mta', 20],
    ['attack_type', 40], ['waf_ruleset', 40], ['domain', 253],
    ['service', 40], ['bind_address', 200],
];
const CVE = /^CVE-[0-9]{4}-[0-9]{4,7}$/;

/** { facts: [{ key, value }], cves, summary } of an event; all empty when it has no details. */
export const eventDetails = event => {
    const details = event.details && typeof event.details === 'object' ? event.details : {};
    const values = {};
    DETAILS.forEach(([key, max]) => {
        const value = typeof details[key] === 'number' ? String(details[key]) : details[key];
        const text = typeof value === 'string' ? value.trim() : '';
        if (text.length <= max && isPlain(text)) {
            values[key] = text;
        }
    });
    if (values.attempts && !/^[0-9]+$/.test(values.attempts)) {
        delete values.attempts;
    }
    if (event.type !== 'db_exposed') {
        delete values.bind_address;
    }
    ['protocol', 'auth_method'].forEach(key => {
        if (values[key]) {
            values[key] = values[key].toUpperCase();
        }
    });
    const cves = [...new Set([details.cve, details.cves]
        .filter(v => typeof v === 'string')
        .flatMap(v => v.slice(0, 200).split(','))
        .map(v => v.trim().toUpperCase())
        .filter(v => CVE.test(v)))].slice(0, 10);
    const mailbox = values.recipient ? `→ ${values.recipient}` : values.target_user;
    let summary = [mailbox, values.protocol, values.auth_method].filter(Boolean);
    if (!summary.length) {
        summary = cves.length ? cves : [values.bind_address].filter(Boolean);
    }
    return {
        facts: DETAILS.filter(([key]) => values[key]).map(([key]) => ({ key, value: values[key] })),
        cves,
        summary: summary.join(' · '),
    };
};
