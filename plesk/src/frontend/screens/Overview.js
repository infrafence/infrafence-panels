// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

import {
    createElement,
    useMemo,
    useState,
    Button,
    Grid,
    GridCol,
    Hint,
    Label,
    Link,
    Panel,
    Section,
    SectionItem,
    Status,
    Text,
} from '@plesk/ui-library';
import AttackMap from '../AttackMap';
import { code, errorText, has, t, tn } from '../i18n';
import { dateTime, number, relative } from '../format';
import { attention, eventDetails, isResolved } from '../lib/agent';
import { scoreView } from '../lib/score';
import { Mono, RefreshButton, Time, useAgent } from '../common';
import { SEVERITY_INTENT } from './Findings';

const DASH = '–';

const protection = status => {
    if (!status.agent_running) {
        return { key: 'stopped', intent: 'danger', text: t('overview.state.stopped') };
    }
    if (status.protection === 'disabled') {
        return { key: 'disabled', intent: 'danger', text: t('overview.state.disabled'), hint: t('overview.state.disabled.text') };
    }
    if (status.suspended) {
        return { key: 'suspended', intent: 'danger', text: t('overview.state.suspended') };
    }
    if (!status.connected) {
        return { key: 'offline', intent: 'warning', text: t('overview.state.disconnected') };
    }
    if (status.monitor_mode) {
        return { key: 'monitor', intent: 'warning', text: t('overview.state.monitor') };
    }
    return { key: 'protected', intent: 'success', text: t('overview.state.protected') };
};

/**
 * AutoMode is the object the dashboard sends, passed through by the agent, or null. Today's
 * dashboards send null; a known on/off or state field is shown when present.
 */
const automode = value => {
    if (value === null || value === undefined || typeof value !== 'object') {
        return { intent: 'inactive', text: t('overview.automodeNotReported') };
    }
    if (typeof value.enabled === 'boolean') {
        return value.enabled
            ? { intent: 'success', text: t('automode.on') }
            : { intent: 'inactive', text: t('automode.off') };
    }
    const state = typeof value.state === 'string' ? value.state : value.mode;
    if (typeof state === 'string' && state) {
        return { intent: 'info', text: code('automode', state) };
    }
    return { intent: 'info', text: t('overview.automodeSet') };
};

const Count = ({ value, label, onClick, intent }) => (
    <div className="infrafence__count">
        <Link onClick={onClick} className="infrafence__count-value">
            <Text intent={intent}>{value}</Text>
        </Link>
        <div>{label}</div>
    </div>
);

const EventName = ({ event }) => {
    const { summary } = eventDetails(event);
    return (
        <span className="infrafence__event-name">
            {has(`event.${event.type}`) ? t(`event.${event.type}`) : <span>{t('event.unknown')} <Mono>{event.type}</Mono></span>}
            {event.source_ip ? <span className="infrafence__muted">{` ${t('attention.from', { ip: event.source_ip })}`}</span> : null}
            {summary ? <span className="infrafence__muted"> <Mono>{summary}</Mono></span> : null}
        </span>
    );
};

const Attention = ({ view, error, go }) => {
    let empty = null;
    if (!view) {
        empty = error ? errorText(error) : null;
    } else if (!view.events.length) {
        empty = view.resolvedCount ? t('attention.empty_resolved') : t('attention.empty');
    }
    return (
        <Panel
            title={t('attention.events')}
            extra={view ? (
                <span className="infrafence__muted infrafence__extra">
                    {t('attention.counts', { critical: number(view.critical), warning: number(view.warning) })}
                </span>
            ) : null}
        >
            {empty ? <p className="infrafence__muted">{empty}</p> : null}
            {view && view.events.length ? (
                <ul className="infrafence__events">
                    {view.events.map((event, i) => (
                        <li key={i}>
                            <Status intent={SEVERITY_INTENT[event.severity] || 'inactive'} compact>{code('severity', event.severity)}</Status>
                            <EventName event={event} />
                            <Time value={event.time} />
                        </li>
                    ))}
                </ul>
            ) : null}
            {view && view.resolvedCount ? (
                <ul className="infrafence__events infrafence__muted" aria-label={t('attention.resolved')}>
                    {view.resolved.map((event, i) => (
                        <li key={i}>
                            <Label intent="success" view="light">{t('state.resolved')}</Label>
                            <span className="infrafence__event-name">
                                {code('event', event.type, { raw: true })}
                                {event.resolved_how ? ` · ${code('resolved_how', event.resolved_how)}` : ''}
                            </span>
                            <Time value={event.resolved_at} />
                        </li>
                    ))}
                </ul>
            ) : null}
            {view && (view.events.length || view.resolvedCount) ? (
                <Link onClick={() => go('events')}>{t('attention.all')}</Link>
            ) : null}
        </Panel>
    );
};

const trendText = delta => {
    if (delta > 0) {
        return t('score.up', { n: delta });
    }
    return delta < 0 ? t('score.down', { n: -delta }) : t('score.flat');
};

const Score = ({ view, loading, dashboardUrl }) => {
    if (view.state !== 'ok') {
        return (
            <Panel title={t('score.title')}>
                <p className="infrafence__muted">{loading ? '…' : t(`score.${view.state}`)}</p>
            </Panel>
        );
    }
    return (
        <Panel
            title={t('score.title')}
            extra={view.delta === null ? null : <span className="infrafence__muted infrafence__extra">{trendText(view.delta)}</span>}
        >
            {view.spark ? (
                <Text intent={view.intent}>
                    <svg
                        className="infrafence__spark"
                        viewBox={`0 0 ${view.spark.width} ${view.spark.height}`}
                        preserveAspectRatio="none"
                        role="img"
                        aria-label={t('score.trend', { from: view.spark.from, to: view.spark.to })}
                    >
                        <polyline points={view.spark.points} fill="none" stroke="currentColor" strokeWidth="1.5" vectorEffect="non-scaling-stroke" />
                    </svg>
                </Text>
            ) : null}
            {view.items.length ? (
                <ul className="infrafence__ranking">
                    {view.items.map(item => (
                        <li key={item.key}>
                            <span>{has(`score.item.${item.key}`) ? t(`score.item.${item.key}`, item.args) : t('score.item.other')}</span>
                            <span>{t('score.points', { n: item.points })}</span>
                        </li>
                    ))}
                </ul>
            ) : <p className="infrafence__muted">{t('score.none')}</p>}
            {view.items.length && dashboardUrl ? (
                <Link href={dashboardUrl} target="_blank" rel="noopener noreferrer">{t('score.fix')}</Link>
            ) : null}
            {view.stale && view.generatedAt ? (
                <p className="infrafence__muted infrafence__small">{t('score.updated', { ago: relative(view.generatedAt) })}</p>
            ) : null}
        </Panel>
    );
};

/** The one-line answer to "is anything wrong?", from what has been loaded so far. */
const verdict = (state, view, openFindings) => {
    if (view && view.critical) {
        return { intent: 'danger', text: tn('verdict.critical', view.critical, number) };
    }
    if (openFindings) {
        return { intent: 'danger', text: tn('verdict.findings', openFindings, number) };
    }
    if (view && view.warning) {
        return { intent: 'warning', text: tn('verdict.warning', view.warning, number) };
    }
    if (state.key !== 'protected') {
        return has(`verdict.state.${state.key}`) ? { intent: 'warning', text: t(`verdict.state.${state.key}`) } : null;
    }
    return view && openFindings === 0 ? { intent: 'success', text: t('verdict.ok') } : null;
};

const Headline = ({ status, state, score, result }) => (
    <Panel>
        <div className="infrafence__top">
            <div className="infrafence__top-state">
                <div className="infrafence__headline"><Status intent={state.intent}>{state.text}</Status></div>
                {state.hint ? <div className="infrafence__muted">{state.hint}</div> : null}
                {result ? <Text intent={result.intent}>{result.text}</Text> : null}
            </div>
            {score && score.state === 'ok' ? (
                <div>
                    <div className="infrafence__muted">{t('overview.score')}</div>
                    <span className="infrafence__big">{score.score}</span>
                    <span className="infrafence__muted">{` ${t('score.out_of')} `}</span>
                    <Label intent={score.intent} view="light">{t('overview.grade', { grade: score.grade })}</Label>
                </div>
            ) : null}
            <div>
                <Button
                    component="a"
                    href={status.dashboard_url || undefined}
                    target="_blank"
                    rel="noopener noreferrer"
                    intent="primary"
                    icon="arrow-diagonal-out"
                    disabled={!status.dashboard_url}
                    tooltip={t('overview.loginHint')}
                >
                    {t('common.openInInfrafence')}
                </Button>
            </div>
        </div>
    </Panel>
);

const Technical = ({ status, version, onRefresh }) => {
    const auto = automode(status.automode);
    let mode = DASH;
    if (status.monitor_mode === true) {
        mode = t('overview.modeMonitor');
    } else if (status.monitor_mode === false) {
        mode = t('overview.modeEnforce');
    }
    return (
        <Panel title={t('overview.details')} extra={<RefreshButton onClick={onRefresh} />}>
            <Section>
                <SectionItem title={t('overview.field.agent')}>
                    {status.version ? t('overview.agentVersion', { version: status.version }) : DASH}
                    {' · '}
                    {status.agent_running ? t('overview.running') : t('overview.notRunning')}
                </SectionItem>
                <SectionItem title={t('overview.plugin_version')}>{version || DASH}</SectionItem>
                <SectionItem title={t('overview.field.connection')}>
                    {status.connected ? t('overview.connected') : t('overview.notConnected')}
                </SectionItem>
                <SectionItem title={t('overview.field.heartbeat')}>
                    <Time value={status.last_heartbeat} empty={DASH} />
                </SectionItem>
                <SectionItem title={t('overview.field.sync')}>
                    <span title={dateTime(status.last_sync)}><Time value={status.last_sync} empty={DASH} /></span>
                </SectionItem>
                <SectionItem title={t('overview.field.mode')}>{mode}</SectionItem>
                <SectionItem title={t('overview.field.plan')}>{status.plan ? code('plan', status.plan) : DASH}</SectionItem>
                <SectionItem title={t('overview.field.automode')}>
                    <Status intent={auto.intent} compact>{auto.text}</Status>
                    <div><Hint>{t('overview.automodeHint')}</Hint></div>
                </SectionItem>
                {status.agent_id !== null && status.agent_id !== undefined ? (
                    <SectionItem title={t('overview.field.agentId')}><Mono>{String(status.agent_id)}</Mono></SectionItem>
                ) : null}
            </Section>
        </Panel>
    );
};

/** What the running agent of an entitled organization reports: figures, problems, score and map. */
const Live = ({ status, state, reloadStatus, go, version }) => {
    const [range, setRange] = useState('24h');
    const bans = useAgent('bans', { limit: 1 });
    const findings = useAgent('findings', { limit: 500 });
    const events = useAgent('events', { limit: 500, since: '24h' });
    const score = useAgent('score');
    const day = useAgent('map', { hours: 24 });
    const week = useAgent('map', { hours: 168 }, { skip: range === '24h' });

    const problems = useMemo(() => (events.data ? attention(events.data.events) : null), [events.data]);
    const scored = useMemo(() => scoreView(score.data, score.error, number), [score.data, score.error]);
    const open = findings.data ? findings.data.findings.filter(f => f.status === 'detected' && !isResolved(f)).length : null;
    const figure = value => (value === null || value === undefined ? DASH : number(value));
    const attacks = day.data && day.data.total ? day.data.total.attacks : null;

    const reload = () => [{ reload: reloadStatus }, bans, findings, events, score, day, ...(range === '24h' ? [] : [week])]
        .forEach(source => source.reload());

    return (
        <Grid xs={1} gap="md">
            <GridCol>
                <Headline status={status} state={state} score={scored} result={verdict(state, problems, open)} />
            </GridCol>
            <GridCol>
                <Panel>
                    <div className="infrafence__counts">
                        <Count
                            value={figure(attacks)}
                            label={t('overview.count.attacks')}
                            onClick={() => document.getElementById('infrafence-map').scrollIntoView({ behavior: 'smooth' })}
                        />
                        <Count
                            value={figure(problems && problems.critical)}
                            label={t('overview.count.critical')}
                            intent={problems && problems.critical ? 'danger' : undefined}
                            onClick={() => go('events')}
                        />
                        <Count value={figure(bans.data && bans.data.total)} label={t('overview.count.bans')} onClick={() => go('bans')} />
                        <Count
                            value={figure(open)}
                            label={t('overview.count.findings')}
                            intent={open ? 'danger' : undefined}
                            onClick={() => go('findings')}
                        />
                    </div>
                </Panel>
            </GridCol>
            <GridCol>
                <Grid xs={1} md={2} gap="md">
                    <GridCol><Attention view={problems} error={events.error} go={go} /></GridCol>
                    <GridCol><Score view={scored} loading={score.loading && !score.data} dashboardUrl={status.dashboard_url} /></GridCol>
                </Grid>
            </GridCol>
            <GridCol>
                <div id="infrafence-map">
                    <AttackMap map={range === '24h' ? day : week} range={range} onRange={setRange} />
                </div>
            </GridCol>
            <GridCol><Technical status={status} version={version} onRefresh={reload} /></GridCol>
        </Grid>
    );
};

const Overview = ({ status, reloadStatus, go, gate, version }) => {
    const state = protection(status);
    if (status.agent_running && !gate) {
        return <Live status={status} state={state} reloadStatus={reloadStatus} go={go} version={version} />;
    }
    return (
        <Grid xs={1} gap="md">
            <GridCol><Headline status={status} state={state} /></GridCol>
            <GridCol><Technical status={status} version={version} onRefresh={reloadStatus} /></GridCol>
        </Grid>
    );
};

export default Overview;
