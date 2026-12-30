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
    Text,
    Toolbar,
    ToolbarGroup,
} from '@plesk/ui-library';
import { t } from '../i18n';
import { dateTime, number } from '../format';
import { isPlain } from '../lib/agent';
import { useCountryNames } from '../AttackMap';
import { Dash, ErrorAlert, ListLoading, Mono, RefreshButton, Time, useAgent, WhitelistDialog } from '../common';

// The first agent with `panel ssh-logins` and `panel db-clients`.
export const ACCESS_AGENT = '1.0.41';

/**
 * Whether InfraFence never bans the address by itself, and why not. An agent that does not say
 * (`protected` missing) gets a dash: nothing is claimed either way.
 */
const Protection = ({ login }) => {
    if (login.protected === true) {
        return <Label intent="success" view="light">{t('logins.protected')}</Label>;
    }
    if (login.protected !== false) {
        return <Dash />;
    }
    const why = login.not_protected || {};
    if (why.reason === 'listed') {
        return <Text intent="warning">{t('logins.not_protected.listed')}</Text>;
    }
    const users = (Array.isArray(why.users) ? why.users : []).filter(u => u && isPlain(u.user)).slice(0, 5).map(u => {
        if (u.listed) {
            return t('logins.service_user.listed', { user: u.user });
        }
        return Number.isInteger(u.networks) ? t('logins.service_user.networks', { user: u.user, n: number(u.networks) }) : u.user;
    });
    return (
        <Text intent="warning">
            {users.length ? t('logins.not_protected.service_user', { users: users.join(', ') }) : t('logins.not_protected.unknown')}
        </Text>
    );
};

const seenIn = login => {
    if (login.imported && login.live) {
        return t('logins.seen.both');
    }
    return login.live ? t('logins.seen.live') : t('logins.seen.logs');
};

const Logins = ({ status }) => {
    const logins = useAgent('logins');
    const countries = useCountryNames();
    const [adding, setAdding] = useState(null);
    const data = logins.data;
    const rows = data ? data.logins : [];
    const hasProtection = useMemo(() => rows.some(r => 'protected' in r), [data]);

    if (logins.error === 'unknown_command') {
        return <Alert intent="info">{t('access.needs_agent', { version: ACCESS_AGENT })}</Alert>;
    }

    const columns = [
        { key: 'ip', title: t('col.address'), type: 'title', render: row => <Mono>{row.ip}</Mono> },
        {
            key: 'users',
            title: t('col.users'),
            render: row => {
                const users = (Array.isArray(row.users) ? row.users : []).filter(isPlain).slice(0, 5);
                return users.length ? <Mono>{users.join(', ')}</Mono> : <Dash />;
            },
        },
        { key: 'country', title: t('col.country'), render: row => (row.country ? countries[row.country] || row.country : <Dash />) },
        { key: 'first_at', title: t('col.first_login'), render: row => <Time value={row.first_at} empty="–" /> },
        { key: 'last_at', title: t('col.last_login'), render: row => <Time value={row.last_at} empty="–" /> },
        { key: 'logins', title: t('col.logins'), render: row => (Number.isInteger(row.logins) ? number(row.logins) : <Dash />) },
        { key: 'seen', title: t('col.seen_in'), render: seenIn },
        ...(hasProtection ? [{ key: 'protected', title: t('col.protection'), render: row => <Protection login={row} /> }] : []),
        {
            key: 'actions',
            type: 'actions',
            render: row => (row.allowed ? <Label intent="success" view="light">{t('access.allowed')}</Label> : (
                <ListActions>
                    <ListAction primary icon="plus" onClick={() => setAdding(row.ip)}>{t('action.allow_add')}</ListAction>
                </ListActions>
            )),
        },
    ];

    return (
        <div>
            {logins.error ? <ErrorAlert error={logins.error} onRetry={logins.reload} status={status} /> : null}
            <Paragraph className="infrafence__intro">
                {t('logins.intro')}
                {hasProtection ? ` ${t('logins.intro_protection')}` : ''}
            </Paragraph>
            {logins.error && !data ? null : (
                <List
                    columns={columns}
                    data={rows}
                    rowKey="ip"
                    toolbar={(
                        <Toolbar>
                            <ToolbarGroup title={t('common.refresh')}>
                                <RefreshButton loading={logins.loading} onClick={logins.reload} />
                            </ToolbarGroup>
                        </Toolbar>
                    )}
                    emptyView={logins.loading && !data ? <ListLoading /> : (
                        <ListEmptyView
                            title={t('logins.empty')}
                            description={data && !data.scanned_at ? t('logins.not_scanned') : null}
                        />
                    )}
                />
            )}
            {rows.length ? (
                <Paragraph className="infrafence__muted">
                    {t('logins.legend')}
                    {data.scanned_at ? ` ${t('logins.scanned', { time: dateTime(data.scanned_at) })}` : ''}
                </Paragraph>
            ) : null}
            {data && data.total > rows.length ? (
                <Paragraph className="infrafence__muted">
                    {t('list.limited', { shown: number(rows.length), total: number(data.total) })}
                </Paragraph>
            ) : null}
            <WhitelistDialog address={adding} note={t('logins.note')} onClose={() => setAdding(null)} onDone={logins.reload} />
        </div>
    );
};

export default Logins;
