// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

// The attack map: turns the agent's `panel map` reply into what AttackMap.js draws over the world
// outlines in htdocs/map/world.json (Natural Earth, see htdocs/map/NOTICE). Same look as the InfraFence
// dashboard's map: a country is shaded by its share, and a dot sized by attacks (square-root scale)
// sits on it. Nothing unchecked is drawn: a country must be one the map knows, counts whole numbers.

const TOP = 5;
const DOT_MIN = 2.5;
const DOT_MAX = 22;

const count = value => (Number.isSafeInteger(value) && value > 0 ? value : 0);

const unique = key => {
    const seen = new Set();
    return item => !seen.has(item[key]) && seen.add(item[key]);
};

const byAttacks = (a, b) => b.attacks - a.attacks;

export const mapView = (reply, world, names) => {
    const known = new Set([...Object.keys(world.dots || {}), ...world.shapes.map(s => s[0]).filter(Boolean)]);
    const nameOf = code => names[code] || code;
    const countries = (Array.isArray(reply.countries) ? reply.countries : [])
        .filter(c => c && known.has(c.code) && count(c.attacks))
        .filter(unique('code'))
        .map(c => ({ code: c.code, name: nameOf(c.code), attacks: c.attacks }))
        .sort((a, b) => byAttacks(a, b) || (a.code < b.code ? -1 : 1));
    const sum = countries.reduce((n, c) => n + c.attacks, 0);
    const total = Math.max(sum, count(reply.total && reply.total.attacks));

    const categories = (Array.isArray(reply.categories) ? reply.categories : [])
        .filter(c => c && typeof c.cat === 'string' && /^[a-z][a-z0-9_]{0,31}$/.test(c.cat) && count(c.attacks))
        .filter(unique('cat'))
        .slice(0, 20)
        .sort(byAttacks);
    const categoryTotal = categories.reduce((n, c) => n + c.attacks, 0);

    const max = countries.length ? countries[0].attacks : 0;
    const attacked = new Map(countries.map(c => [c.code, c]));
    return {
        empty: total === 0,
        total,
        top: countries.slice(0, TOP),
        countryCount: countries.length,
        // Shares of the categories shown, at least 1%.
        categories: categories.map(c => ({ cat: c.cat, pct: Math.max(1, Math.round((100 * c.attacks) / categoryTotal)) })),
        width: world.width,
        height: world.height,
        // `heat` 0 is land without attacks, otherwise 10-32 (% of the critical colour).
        shapes: world.shapes.map(([code, d]) => {
            const country = attacked.get(code);
            return { d, country, heat: country ? Math.round(10 + 22 * Math.sqrt(country.attacks / max)) : 0 };
        }),
        // Small dots on top of big ones.
        dots: countries.filter(c => world.dots[c.code]).map(c => ({
            x: world.dots[c.code][0],
            y: world.dots[c.code][1],
            r: Number((DOT_MIN + (DOT_MAX - DOT_MIN) * Math.sqrt(c.attacks / max)).toFixed(1)),
            country: c,
        })),
    };
};
