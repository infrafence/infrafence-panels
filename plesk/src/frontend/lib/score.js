// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

// The security score as `panel score` sends it (the dashboard computes it): the grade, the items that
// take points off with the values their sentences need, and the 30-day trend.

const int = (value, max = 999999999) => (Number.isInteger(value) && value >= 0 && value <= max ? value : null);

export const grade = score => (score >= 90 ? 'A' : score >= 75 ? 'B' : score >= 60 ? 'C' : score >= 40 ? 'D' : 'F');

const INTENT = { A: 'success', B: 'success', C: 'warning', D: 'warning', F: 'danger' };

/** Why there is no score or map to show, from the agent's error. */
export const missingState = error => {
    if (error === 'unknown_command') {
        return 'old_agent';
    }
    return error === 'not_connected' ? 'not_connected' : 'unavailable';
};

const args = (item, format) => {
    // A value the reply lacks shows as a dash, never as a placeholder.
    const out = {};
    ['failed', 'total', 'packages', 'critical', 'other', 'members', 'n', 'ports', 'version', 'latest'].forEach(k => { out[k] = '–'; });
    const detail = item.detail && typeof item.detail === 'object' ? item.detail : {};
    ['failed', 'total', 'packages', 'critical', 'other', 'members'].forEach(k => {
        if (int(detail[k]) !== null) {
            out[k] = format(detail[k]);
        }
    });
    const n = int(item.key === 'malware' ? detail.critical : detail.packages);
    if (n !== null) {
        out.n = format(n);
    }
    if (Array.isArray(detail.ports)) {
        const ports = detail.ports.filter(p => int(p, 65535) !== null).slice(0, 10);
        if (ports.length) {
            out.ports = ports.join(', ');
        }
    }
    ['version', 'latest'].forEach(k => {
        if (typeof detail[k] === 'string' && /^[0-9A-Za-z][0-9A-Za-z.+~-]{0,31}$/.test(detail[k])) {
            out[k] = detail[k];
        }
    });
    return out;
};

const WIDTH = 220;
const HEIGHT = 44;

// Oldest on the left. The scale fits the values (at least 10 points tall), so a small change is visible.
const sparkline = trend => {
    let lo = Math.min(...trend.map(p => p.score));
    let hi = Math.max(...trend.map(p => p.score));
    if (hi - lo < 10) {
        const mid = (hi + lo) / 2;
        lo = mid - 5;
        hi = mid + 5;
    }
    const dx = (WIDTH - 4) / (trend.length - 1);
    return {
        width: WIDTH,
        height: HEIGHT,
        points: trend.map((p, i) => `${(2 + i * dx).toFixed(1)},${(2 + ((HEIGHT - 4) * (hi - p.score)) / (hi - lo)).toFixed(1)}`).join(' '),
        from: trend[0].score,
        to: trend[trend.length - 1].score,
    };
};

export const scoreView = (reply, error, format = String) => {
    if (!reply) {
        return { state: missingState(error) };
    }
    const score = int(reply.score, 100);
    if (score === null) {
        return { state: 'unavailable' };
    }
    const items = (Array.isArray(reply.items) ? reply.items : [])
        .filter(i => i && typeof i.key === 'string' && /^[a-z][a-z0-9_]{0,47}$/.test(i.key) && int(i.points, 100))
        .slice(0, 20)
        .map(i => ({ key: i.key, points: i.points, args: args(i, format) }))
        .sort((a, b) => b.points - a.points);
    const trend = (Array.isArray(reply.trend) ? reply.trend : [])
        .filter(p => p && /^\d{4}-\d\d-\d\d$/.test(p.day) && int(p.score, 100) !== null)
        .sort((a, b) => (a.day < b.day ? -1 : 1))
        .slice(-31);
    const letter = grade(score);
    return {
        state: 'ok',
        score,
        grade: letter,
        intent: INTENT[letter],
        items,
        stale: !!reply.stale,
        generatedAt: reply.generated_at,
        delta: trend.length > 1 ? score - trend[0].score : null,
        spark: trend.length > 1 ? sparkline(trend) : null,
    };
};
