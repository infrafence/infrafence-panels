// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

import {
    createElement,
    useMemo,
    useState,
    Alert,
    Label,
    List,
    ListAction,
    ListActions,
    ListEmptyView,
    Paragraph,
    Toolbar,
    ToolbarGroup,
} from '@plesk/ui-library';
import { code, t, tn } from '../i18n';
import { number } from '../format';
import { isPlain } from '../lib/agent';
import { Dash, ErrorAlert, ListLoading, Mono, RefreshButton, Time, useAgent, WhitelistDialog } from '../common';
import { ACCESS_AGENT } from './Logins';

// Product names of the database, cache and admin ports the agent may close.
const PORT_NAMES = {
    3306: 'MySQL/MariaDB',
    5432: 'PostgreSQL',
    6379: 'Redis',
    27017: 'MongoDB',
    9200: 'Elasticsearch',
    11211: 'Memcached',
    2375: 'Docker API',
    2376: 'Docker API',
    5984: 'CouchDB',
    8086: 'InfluxDB',
};

const Clients = ({ status }) => {
    const clients = useAgent('clients');
    const [adding, setAdding] = useState(null);
    const data = clients.data;
    const rows = useMemo(
        () => (data ? data.clients.slice(0, 500).map((c, i) => ({ ...c, key: `${i}|${c.port}|${c.ip}` })) : []),
        [data],
    );

    if (clients.error === 'unknown_command') {
        return <Alert intent="info">{t('access.needs_agent', { version: ACCESS_AGENT })}</Alert>;
    }

    const days = { days: (data && data.min_days) || 3, window: (data && data.window_days) || 7 };
    const unlisted = rows.filter(r => !r.allowed).length;

    const columns = [
        {
            key: 'port',
            title: t('col.port'),
            render: row => (
                <span>
                    <Mono>{String(row.port)}</Mono>
                    {PORT_NAMES[row.port] ? <span className="infrafence__muted">{` ${PORT_NAMES[row.port]}`}</span> : null}
                </span>
            ),
        },
        {
            key: 'ip',
            title: t('col.address'),
            type: 'title',
            render: row => (
                <div>
                    <Mono>{row.ip}</Mono>
                    {isPlain(row.host) && row.host !== row.ip ? <div className="infrafence__muted infrafence__small">{row.host}</div> : null}
                </div>
            ),
        },
        { key: 'source', title: t('col.source'), render: row => code('client_source', row.source, { raw: true }) },
        {
            key: 'days',
            title: t('col.days_seen'),
            render: row => (Number.isInteger(row.days) ? t('clients.days', { n: row.days, window: days.window }) : <Dash />),
        },
        { key: 'first_seen', title: t('col.first_seen'), render: row => <Time value={row.first_seen} empty="–" /> },
        { key: 'last_seen', title: t('col.last_seen'), render: row => <Time value={row.last_seen} empty="–" /> },
        {
            key: 'actions',
            type: 'actions',
            render: row => {
                if (row.allowed) {
                    return <Label intent="success" view="light">{t('access.allowed')}</Label>;
                }
                // The plugin adds single addresses only.
                if (String(row.ip).includes('/')) {
                    return <span className="infrafence__muted">{t('clients.range_in_dashboard')}</span>;
                }
                return (
                    <ListActions>
                        <ListAction primary icon="plus" onClick={() => setAdding(row.ip)}>{t('action.allow_add')}</ListAction>
                    </ListActions>
                );
            },
        },
    ];

    return (
        <div>
            {clients.error ? <ErrorAlert error={clients.error} onRetry={clients.reload} status={status} /> : null}
            <Paragraph className="infrafence__intro">{t('clients.intro', days)}</Paragraph>
            {unlisted ? <Alert intent="warning">{tn('clients.unlisted', unlisted, number)}</Alert> : null}
            {clients.error && !data ? null : (
                <List
                    columns={columns}
                    data={rows}
                    rowKey="key"
                    toolbar={(
                        <Toolbar>
                            <ToolbarGroup title={t('common.refresh')}>
                                <RefreshButton loading={clients.loading} onClick={clients.reload} />
                            </ToolbarGroup>
                        </Toolbar>
                    )}
                    emptyView={clients.loading && !data ? <ListLoading /> : (
                        <ListEmptyView title={t('clients.empty', days)} />
                    )}
                />
            )}
            {rows.length ? <Paragraph className="infrafence__muted">{t('clients.legend')}</Paragraph> : null}
            {data && data.total > rows.length ? (
                <Paragraph className="infrafence__muted">
                    {t('list.limited', { shown: number(rows.length), total: number(data.total) })}
                </Paragraph>
            ) : null}
            <WhitelistDialog address={adding} note={t('clients.note')} onClose={() => setAdding(null)} onDone={clients.reload} />
        </div>
    );
};

export default Clients;
