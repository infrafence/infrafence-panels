// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

import {
    createElement,
    useEffect,
    useState,
    Alert,
    Fragment,
    Link,
    Paragraph,
    Skeleton,
    SkeletonText,
    Tab,
    Tabs,
} from '@plesk/ui-library';
import { code, t } from './i18n';
import { entitlement, pluginUpdate } from './lib/agent';
import { ErrorAlert, ToastHost, useAgent } from './common';
import Overview from './screens/Overview';
import Bans from './screens/Bans';
import AllowList from './screens/AllowList';
import Findings from './screens/Findings';
import Logins from './screens/Logins';
import Clients from './screens/Clients';
import Events from './screens/Events';
import Coexistence from './screens/Coexistence';
import Domains from './screens/Domains';
import NotInstalled from './screens/NotInstalled';

const SCREENS = [
    { id: 'overview', component: Overview },
    { id: 'bans', component: Bans },
    { id: 'allowlist', component: AllowList },
    { id: 'findings', component: Findings },
    { id: 'logins', component: Logins },
    { id: 'clients', component: Clients },
    { id: 'events', component: Events },
    { id: 'coexistence', component: Coexistence },
    { id: 'domains', component: Domains },
];

const screenFromHash = fallback => {
    const id = window.location.hash.replace(/^#/, '');
    return SCREENS.some(s => s.id === id) ? id : fallback;
};

// Settings > Billing and Panel plugins in the InfraFence dashboard. Plain links: the user signs in there.
const BILLING_URL = 'https://infrafence.com/billing';
const PLUGINS_URL = 'https://infrafence.com/panels';

const GATE_INTENT = { plan_required: 'warning', unpaid: 'danger', unknown: 'info' };

const ExternalLink = ({ href, children }) => (
    <Link href={href} target="_blank" rel="noopener noreferrer">{children}</Link>
);

/**
 * Why the plugin shows no data: it is part of the Basic, Pro and AutoMode plans and the free trial.
 */
const Gate = ({ gate, plan }) => (
    <Alert intent={GATE_INTENT[gate]}>
        <strong>{t(`gate.${gate}.title`)}</strong>
        {' '}
        {t(`gate.${gate}.text`, { plan: code('plan', plan) })}
        {gate === 'unknown' ? null : (
            <Fragment>
                {' '}
                <ExternalLink href={BILLING_URL}>{t(`gate.${gate}.link`)}</ExternalLink>
            </Fragment>
        )}
    </Alert>
);

const AgentState = ({ status }) => {
    if (!status.agent_running) {
        return <Alert intent="danger">{t('agent.stopped')}</Alert>;
    }
    if (status.suspended) {
        return <Alert intent="danger">{t('agent.suspended')}</Alert>;
    }
    return (
        <Fragment>
            {status.connected ? null : <Alert intent="warning">{t('agent.disconnected')}</Alert>}
            {status.monitor_mode ? <Alert intent="warning">{t('agent.monitorMode')}</Alert> : null}
        </Fragment>
    );
};

const App = ({ screen: initialScreen, addServerUrl, version }) => {
    const [screen, setScreen] = useState(() => screenFromHash(initialScreen));
    const status = useAgent('status');

    useEffect(() => {
        const onHash = () => setScreen(screenFromHash('overview'));
        window.addEventListener('hashchange', onHash);
        return () => window.removeEventListener('hashchange', onHash);
    }, []);

    const go = id => {
        if (window.location.hash !== `#${id}`) {
            window.history.pushState(null, '', `#${id}`);
        }
        setScreen(id);
    };

    if (status.loading && !status.data && !status.error) {
        return (
            <div className="infrafence__loading">
                <Skeleton height={40} />
                <SkeletonText lines={4} />
            </div>
        );
    }

    if (status.error === 'agent_not_installed') {
        return (
            <div className="infrafence__app">
                <NotInstalled addServerUrl={addServerUrl} onCheckAgain={status.reload} checking={status.loading} />
                <ToastHost />
            </div>
        );
    }

    if (!status.data) {
        return <ErrorAlert error={status.error} onRetry={status.reload} />;
    }

    const active = SCREENS.findIndex(s => s.id === screen);
    const Screen = SCREENS[active].component;
    // A stopped agent is reported on its own; what still answers then is up to the agent.
    const state = entitlement(status.data);
    const gate = status.data.agent_running && state !== 'ok' ? state : null;
    const update = gate ? null : pluginUpdate(status.data, version);

    return (
        <div className="infrafence__app">
            <Tabs active={active + 1}>
                {SCREENS.map(s => (
                    <Tab
                        key={s.id}
                        title={t(`tabs.${s.id}`)}
                        href={`#${s.id}`}
                        onClick={e => e.preventDefault()}
                        onActivate={() => go(s.id)}
                    />
                ))}
            </Tabs>
            <div className="infrafence__screen">
                {gate ? <Gate gate={gate} plan={status.data.plan} /> : <AgentState status={status.data} />}
                {update ? (
                    <Alert intent="info">
                        {t('update.text', { version: update })}
                        {' '}
                        <ExternalLink href={PLUGINS_URL}>{t('update.link')}</ExternalLink>
                    </Alert>
                ) : null}
                {gate && screen !== 'overview'
                    ? <Paragraph className="infrafence__muted">{t('gate.empty')}</Paragraph>
                    : <Screen status={status.data} reloadStatus={status.reload} go={go} gate={gate} version={version} />}
            </div>
            <ToastHost />
        </div>
    );
};

export default App;
