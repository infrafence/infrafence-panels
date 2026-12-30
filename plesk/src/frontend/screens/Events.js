// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

import {
    createElement,
    useMemo,
    useState,
    Link,
    List,
    ListEmptyView,
    Paragraph,
    SegmentedControl,
    Status,
    Toolbar,
    ToolbarGroup,
} from '@plesk/ui-library';
import { code, t } from '../i18n';
import { eventDetails, isResolved, SEVERITY_FILTER, severityRank, stateOf } from '../lib/agent';
import { Dash, ErrorAlert, ListLoading, Mono, RefreshButton, Resolved, Time, useAgent } from '../common';
import { SEVERITY_INTENT } from './Findings';

const PERIODS = ['24h', '7d', '30d'];
const STATES = ['all', 'open', 'resolved'];
const SEVERITIES = ['all', 'warning', 'critical'];

// CVEs link to the Exploitation page of the InfraFence dashboard.
const EXPLOITATION_URL = 'https://infrafence.com/exploitation';

const Details = ({ event }) => {
    const { facts, cves, summary } = eventDetails(event);
    if (!facts.length && !cves.length) {
        return null;
    }
    return (
        <details className="infrafence__details">
            <summary>{summary ? <Mono>{summary}</Mono> : t('events.details')}</summary>
            <dl>
                {facts.map(({ key, value }) => (
                    <div key={key}>
                        <dt>{t(`detail.${key}`)}</dt>
                        <dd>{key === 'waf_ruleset' || key === 'attack_type' ? code(key, value, { raw: true }) : <Mono>{value}</Mono>}</dd>
                    </div>
                ))}
                {cves.length ? (
                    <div>
                        <dt>{t('detail.cve')}</dt>
                        <dd>
                            {cves.map(cve => (
                                <Link
                                    key={cve}
                                    className="infrafence__cve"
                                    href={`${EXPLOITATION_URL}?cve=${cve}`}
                                    target="_blank"
                                    rel="noopener noreferrer"
                                    title={t('detail.cve_link')}
                                >
                                    {cve}
                                </Link>
                            ))}
                        </dd>
                    </div>
                ) : null}
            </dl>
        </details>
    );
};

const Events = ({ status }) => {
    const [since, setSince] = useState('24h');
    const [state, setState] = useState('all');
    const [severity, setSeverity] = useState('all');
    const events = useAgent('events', { limit: 500, since });

    const rows = useMemo(
        () => (events.data ? events.data.events.map((e, i) => ({ ...e, key: `${i}|${e.time}|${e.type}` })) : [])
            .filter(e => state === 'all' || isResolved(e) === (state === 'resolved'))
            .filter(e => severityRank(e) >= SEVERITY_FILTER[severity]),
        [events.data, state, severity],
    );

    const columns = [
        { key: 'time', title: t('events.col.time'), render: row => <Time value={row.time} /> },
        // Event types are an open set: unknown ones are shown as the agent sends them.
        { key: 'type', title: t('events.col.type'), type: 'title', render: row => <div>{code('event', row.type, { raw: true })}<Details event={row} /></div> },
        {
            key: 'severity',
            title: t('events.col.severity'),
            render: row => <Status intent={SEVERITY_INTENT[row.severity] || 'inactive'} compact>{code('severity', row.severity)}</Status>,
        },
        {
            key: 'state',
            title: t('col.state'),
            render: row => {
                const value = stateOf(row);
                if (value === 'resolved') {
                    return <Resolved item={row} />;
                }
                return value ? t('state.open') : <Dash />;
            },
        },
        { key: 'source_ip', title: t('events.col.ip'), render: row => (row.source_ip ? <Mono>{row.source_ip}</Mono> : <span className="infrafence__muted">–</span>) },
        {
            key: 'source',
            title: t('events.col.origin'),
            render: row => (row.source ? code('origin', row.source, { raw: true }) : <span className="infrafence__muted">–</span>),
        },
    ];

    return (
        <div>
            {events.error ? <ErrorAlert error={events.error} onRetry={events.reload} status={status} /> : null}
            <Paragraph className="infrafence__intro">{t('events.intro')}</Paragraph>
            {events.error && !events.data ? null : (
                <List
                    columns={columns}
                    data={rows}
                    rowKey="key"
                    filtered={state !== 'all' || severity !== 'all'}
                    toolbar={(
                        <Toolbar>
                            <ToolbarGroup title={t('events.period')}>
                                <SegmentedControl
                                    buttons={PERIODS.map(p => ({ value: p, title: t(`events.since.${p}`) }))}
                                    selected={since}
                                    onChange={setSince}
                                />
                            </ToolbarGroup>
                            <ToolbarGroup title={t('col.state')}>
                                <SegmentedControl
                                    buttons={STATES.map(s => ({ value: s, title: t(`events.state.${s}`) }))}
                                    selected={state}
                                    onChange={setState}
                                />
                            </ToolbarGroup>
                            <ToolbarGroup title={t('events.col.severity')}>
                                <SegmentedControl
                                    buttons={SEVERITIES.map(s => ({ value: s, title: t(`events.severity.${s}`) }))}
                                    selected={severity}
                                    onChange={setSeverity}
                                />
                            </ToolbarGroup>
                            <ToolbarGroup title={t('common.refresh')}>
                                <RefreshButton loading={events.loading} onClick={events.reload} />
                            </ToolbarGroup>
                        </Toolbar>
                    )}
                    emptyView={events.loading && !events.data ? <ListLoading /> : (
                        <ListEmptyView title={events.data && events.data.events.length ? t('events.empty_filter') : t('events.empty')} />
                    )}
                />
            )}
        </div>
    );
};

export default Events;
