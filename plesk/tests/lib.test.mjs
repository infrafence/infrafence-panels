// The rules of src/frontend/lib, on the agent's reference outputs (dev/fixtures). Run: node --test tests/
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { attention, entitlement, eventDetails, isPlain, pluginUpdate, stateOf, versionCompare, visible } from '../src/frontend/lib/agent.js';
import { mapView } from '../src/frontend/lib/map.js';
import { missingState, scoreView } from '../src/frontend/lib/score.js';

const json = path => JSON.parse(readFileSync(new URL(path, import.meta.url)));
const fixture = name => json(`../dev/fixtures/${name}.json`);
const world = json('../src/htdocs/map/world.json');
const names = json('../src/htdocs/map/countries.json').en;

test('entitlement: the agent decides, older agents by plan and protection', () => {
    assert.equal(entitlement(fixture('status')), 'ok');
    assert.equal(entitlement(fixture('status_plan_required')), 'plan_required');
    assert.equal(entitlement(fixture('status_agent_not_running')), 'unknown');
    const old = { ok: true, agent_running: true };
    assert.equal(entitlement({ ...old, plan: 'pro', protection: 'active' }), 'ok');
    assert.equal(entitlement({ ...old, plan: 'starter', protection: 'active' }), 'plan_required');
    assert.equal(entitlement({ ...old, plan: 'basic', protection: 'disabled' }), 'unpaid');
    assert.equal(entitlement({ ...old, plan: null }), 'unknown');
    assert.equal(entitlement({ ...old, plan: 'pro', entitled: false }), 'unknown');
    assert.equal(entitlement(null), 'unknown');
});

test('plugin update: only a newer, well-formed version', () => {
    const status = latest => ({ agent_running: true, plugin_latest: latest });
    assert.equal(versionCompare('1.0.10', '1.0.9'), 1);
    assert.equal(pluginUpdate(status('1.0.10'), '1.0.9'), '1.0.10');
    assert.equal(pluginUpdate(status('1.0.0'), '1.0.0'), null);
    assert.equal(pluginUpdate(status('<b>9'), '1.0.0'), null);
    assert.equal(pluginUpdate(status(null), '1.0.0'), null);
});

test('attention: resolved problems leave the list, info events are not problems', () => {
    const view = attention(fixture('events').events);
    assert.ok(view.events.every(e => e.state !== 'resolved' && e.severity !== 'info'));
    assert.equal(view.critical + view.warning >= view.events.length, true);
    assert.ok(view.resolvedCount >= view.resolved.length && view.resolved.length > 0);
    assert.equal(stateOf({ type: 'x' }), 'open');
    assert.equal(stateOf({ state: null }), '');
    assert.equal(stateOf({ state: 'resolved' }), 'resolved');
    const sorted = attention([
        { severity: 'warning', time: '2026-10-16T12:00:00Z' },
        { severity: 'critical', time: '2026-10-16T10:00:00Z' },
        { severity: 'high', time: '2026-10-16T11:00:00Z' },
    ]);
    assert.deepEqual(sorted.events.map(e => e.severity), ['high', 'critical', 'warning']);
});

test('event details: checked, in order, with a summary', () => {
    const mail = eventDetails({ type: 'mail_brute_force', details: { attempts: '6', auth_method: 'plain', protocol: 'imap', target_user: 'info@example.com' } });
    assert.equal(mail.summary, 'info@example.com · IMAP · PLAIN');
    assert.deepEqual(mail.facts.map(f => f.key), ['target_user', 'protocol', 'auth_method', 'attempts']);
    const cve = eventDetails({ type: 'web_exploit', details: { cve: 'cve-2021-44228', cves: 'CVE-2021-44228, x, CVE-2014-6271' } });
    assert.deepEqual(cve.cves, ['CVE-2021-44228', 'CVE-2014-6271']);
    const bad = eventDetails({ type: 'x', details: { target_user: 'a\u202Eb', attempts: '1;2', mta: { a: 1 }, bind_address: '0.0.0.0' } });
    assert.deepEqual(bad, { facts: [], cves: [], summary: '' });
    assert.equal(eventDetails({ type: 'x' }).facts.length, 0);
    assert.equal(isPlain('root\u200B'), false);
});

test('score: grade, items by weight, trend', () => {
    const view = scoreView(fixture('score'), null);
    assert.equal(view.score, 72);
    assert.equal(view.grade, 'C');
    assert.equal(view.delta, 7);
    assert.deepEqual(view.items.map(i => i.key), ['exposed_ports', 'hardening']);
    assert.equal(view.items[0].args.ports, '3306, 6379');
    assert.equal(view.items[1].args.latest, '–');
    assert.ok(!/NaN|Infinity/.test(view.spark.points));
    assert.equal(scoreView({ ok: true, score: 101 }).state, 'unavailable');
    assert.equal(scoreView(null, 'unknown_command').state, 'old_agent');
    assert.equal(missingState('not_connected'), 'not_connected');
});

test('map: known countries, checked counts, shares', () => {
    const view = mapView(fixture('map'), world, names);
    assert.equal(view.total, 57);
    assert.deepEqual(view.top.map(c => c.name), ['China', 'United States', 'Brazil']);
    assert.deepEqual(view.categories.map(c => c.pct), [53, 37, 11]);
    assert.ok(view.dots.every(d => d.r >= 2.5 && d.r <= 22));
    const hostile = mapView({
        total: { attacks: 'x' },
        countries: [{ code: 'IT', attacks: 5 }, { code: 'IT', attacks: 9 }, { code: '<b>', attacks: 3 }, { code: 'FR', attacks: -1 }, null],
        categories: [{ cat: '<i>', attacks: 1 }],
    }, world, names);
    assert.equal(hostile.total, 5);
    assert.equal(hostile.categories.length, 0);
    const empty = mapView({ total: { attacks: 0 }, countries: [], categories: [] }, world, names);
    assert.ok(empty.empty && empty.shapes.every(s => s.heat === 0));
});

test('invisible and direction-changing characters in names are shown', () => {
    assert.equal(visible('/a/\u202Egpj.php'), '/a/\\u{202E}gpj.php');
    assert.equal(visible('à è/日本.php'), 'à è/日本.php');
    assert.equal(visible(null), null);
});
