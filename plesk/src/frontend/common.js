// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

import {
    createElement,
    useCallback,
    useEffect,
    useRef,
    useState,
    Alert,
    Button,
    Dialog,
    Label,
    Paragraph,
    SkeletonText,
    Toaster,
} from '@plesk/ui-library';
import { get, post } from './api';
import { code, errorText, sentences, t } from './i18n';
import { dateTime, relative } from './format';
import { visible } from './lib/agent';

let toaster = null;

/**
 * Mounted once by App; toast() then reports action results in Plesk's own toaster style.
 */
export const ToastHost = () => <Toaster ref={instance => { toaster = instance; }} />;

export const toast = (intent, message) => {
    if (toaster && message) {
        toaster.add({ intent, message, autoClosable: intent !== 'danger' });
    }
};

/**
 * Loads one read endpoint and keeps the last good reply while reloading (not when other parameters fail). With `skip` it does not load yet.
 */
export const useAgent = (action, params = {}, { skip = false } = {}) => {
    const key = JSON.stringify(params);
    const [state, setState] = useState({ loading: true, data: null, error: null, key });
    const seq = useRef(0);

    const reload = useCallback(() => {
        const id = ++seq.current;
        setState(s => ({ ...s, loading: true }));
        return get(action, JSON.parse(key)).then(reply => {
            if (id !== seq.current) {
                return reply;
            }
            setState(s => (reply.ok
                ? { loading: false, data: reply, error: null, key }
                : { loading: false, data: s.key === key ? s.data : null, error: reply.error, key }));
            return reply;
        });
    }, [action, key]);

    useEffect(() => {
        if (!skip) {
            reload();
        }
    }, [reload, skip]);

    return { ...state, reload };
};

export const Time = ({ value, empty = '' }) => {
    if (!value) {
        return <span className="infrafence__muted">{empty}</span>;
    }
    return <span title={dateTime(value)}>{relative(value)}</span>;
};

export const Mono = ({ children }) => (
    <span className={/^[\d.]+$/.test(children) ? 'infrafence__mono infrafence__nowrap' : 'infrafence__mono'}>{visible(children)}</span>
);

/**
 * Error of one screen. When the agent is stopped, App already says so above the tabs.
 */
export const ErrorAlert = ({ error, onRetry, status }) => (status && !status.agent_running && error === 'agent_not_running' ? null : (
    <Alert intent={error === 'agent_not_running' ? 'warning' : 'danger'}>
        {errorText(error)}
        {onRetry ? (
            <span className="infrafence__alert-action">
                <Button ghost onClick={onRetry} icon="refresh">{t('common.retry')}</Button>
            </span>
        ) : null}
    </Alert>
));

export const RefreshButton = ({ loading, onClick }) => (
    <Button icon="refresh" ghost state={loading ? 'loading' : undefined} onClick={onClick} tooltip={t('common.refresh')}>
        {t('common.refresh')}
    </Button>
);

/**
 * Confirmation for every action that changes something. `onConfirm` returns a promise;
 * the dialog stays open with the button in its loading state until it settles.
 */
export const ConfirmDialog = ({ isOpen, title, children, confirmText, intent = 'primary', onConfirm, onClose, canConfirm = true }) => {
    const [busy, setBusy] = useState(false);

    useEffect(() => {
        if (!isOpen) {
            setBusy(false);
        }
    }, [isOpen]);

    const confirm = () => {
        if (busy) {
            return;
        }
        setBusy(true);
        Promise.resolve(onConfirm()).finally(() => setBusy(false));
    };

    return (
        <Dialog
            isOpen={isOpen}
            title={title}
            size="sm"
            onClose={busy ? undefined : onClose}
            canClose={!busy}
            cancelButton={{ children: t('common.cancel'), disabled: busy }}
            buttons={(
                <Button intent={intent} state={busy ? 'loading' : undefined} disabled={!canConfirm} onClick={confirm}>
                    {confirmText}
                </Button>
            )}
        >
            {typeof children === 'string' ? <Paragraph>{children}</Paragraph> : children}
        </Dialog>
    );
};

/**
 * Runs an action and reports the outcome in a toast. Resolves to the agent reply.
 */
export const runAction = (promise, successMessage) => promise.then(reply => {
    if (reply.ok) {
        toast('success', successMessage);
    } else {
        toast('danger', errorText(reply.error));
    }
    return reply;
});

export const ListLoading = () => (
    <div className="infrafence__list-loading">
        <SkeletonText lines={4} />
    </div>
);

export const Dash = () => <span className="infrafence__muted">–</span>;

/**
 * "Resolved", and how and when, for a problem the agent says is resolved.
 */
export const Resolved = ({ item }) => (
    <span>
        <Label intent="success" view="light">{t('state.resolved')}</Label>
        <div className="infrafence__muted infrafence__small">
            {item.resolved_how ? `${code('resolved_how', item.resolved_how)} · ` : ''}
            <Time value={item.resolved_at} />
        </div>
    </span>
);

/**
 * Adds a known address (an SSH login, a database client) to the whitelist, with a note saying where it
 * comes from. `address` null: closed.
 */
export const WhitelistDialog = ({ address, note, onClose, onDone }) => {
    const confirm = () => post('allow', { ip: address, note }).then(reply => {
        if (!reply.ok) {
            toast('danger', errorText(reply.error));
            return;
        }
        const ip = reply.ip || address;
        if (reply.own_address) {
            toast('warning', t('allowlist.ownAddress', { ip }));
        } else if (reply.already) {
            toast('info', t('allowlist.already', { ip }));
        } else {
            toast(reply.banned ? 'warning' : 'success', sentences(
                t('allowlist.added', { ip }),
                reply.banned ? t('allowlist.alsoBanned') : '',
                reply.reported === false ? t('result.notReported') : '',
            ));
        }
        onClose();
        onDone();
    });

    return (
        <ConfirmDialog
            isOpen={!!address}
            title={t('allowlist.addTitle')}
            confirmText={t('allowlist.addConfirm')}
            onConfirm={confirm}
            onClose={onClose}
        >
            <Paragraph><Mono>{address}</Mono></Paragraph>
            <Paragraph>{t('allowlist.addText')}</Paragraph>
        </ConfirmDialog>
    );
};
