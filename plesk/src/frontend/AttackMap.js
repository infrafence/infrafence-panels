// Copyright 2026 InfraFence. Licensed under the Business Source License 1.1.

import {
    createElement,
    useEffect,
    useMemo,
    useState,
    Panel,
    SegmentedControl,
    SkeletonText,
} from '@plesk/ui-library';
import { mapFile } from './api';
import { code, locale, t } from './i18n';
import { number, relative } from './format';
import { mapView } from './lib/map';
import { missingState } from './lib/score';

const files = {};

/** Loads a map file once per page. */
const useMapFile = name => {
    const [data, setData] = useState(undefined);
    useEffect(() => {
        let current = true;
        files[name] = files[name] || mapFile(name);
        files[name].then(value => {
            if (current) {
                setData(value);
            }
        });
        return () => { current = false; };
    }, [name]);
    return data;
};

/** Country names in Plesk's language, by two-letter code. */
export const useCountryNames = () => {
    const all = useMapFile('countries.json');
    return (all && (all[locale().slice(0, 2)] || all.en)) || {};
};

const tooltip = country => t('map.tooltip', { country: country.name, n: number(country.attacks) });

const Figure = ({ view }) => (
    <div className="infrafence__map-figure">
        <svg viewBox={`0 0 ${view.width} ${view.height}`} role="img" aria-label={t('map.label')}>
            <g>
                {view.shapes.map((shape, i) => (
                    <path
                        key={i}
                        d={shape.d}
                        className="infrafence__land"
                        style={shape.heat ? { fill: `color-mix(in srgb, #d03b3b ${shape.heat}%, var(--infrafence-land))` } : undefined}
                    >
                        {shape.country ? <title>{tooltip(shape.country)}</title> : null}
                    </path>
                ))}
            </g>
            <g>
                {view.dots.map(dot => (
                    <circle key={dot.country.code} cx={dot.x} cy={dot.y} r={dot.r} className="infrafence__attack">
                        <title>{tooltip(dot.country)}</title>
                    </circle>
                ))}
            </g>
        </svg>
        {view.empty ? <p className="infrafence__map-overlay">{t('map.empty')}</p> : null}
    </div>
);

const Side = ({ view, range }) => (
    <div className="infrafence__map-side">
        <p>
            <span className="infrafence__big">{number(view.total)}</span>
            {' '}
            {t(`map.total.${range}`)}
        </p>
        <h4>{t('map.top')}</h4>
        <ol className="infrafence__ranking">
            {view.top.map(c => <li key={c.code}><span>{c.name}</span><span>{number(c.attacks)}</span></li>)}
        </ol>
        {view.countryCount > view.top.length ? (
            <p className="infrafence__muted infrafence__small">{t('map.countries', { n: number(view.countryCount) })}</p>
        ) : null}
        {view.categories.length ? <h4>{t('map.categories')}</h4> : null}
        <ul className="infrafence__ranking">
            {view.categories.map(c => <li key={c.cat}><span>{code('attack_cat', c.cat)}</span><span>{`${c.pct}%`}</span></li>)}
        </ul>
    </div>
);

/**
 * Where the attacks came from: counts per country, never addresses. `map` is the useAgent('map') state.
 */
const AttackMap = ({ map, range, onRange }) => {
    const world = useMapFile('world.json');
    const names = useCountryNames();
    const view = useMemo(() => (map.data && world ? mapView(map.data, world, names) : null), [map.data, world, names]);

    let body;
    if (view) {
        body = (
            <div className="infrafence__map">
                <Figure view={view} />
                {view.empty ? null : <Side view={view} range={range} />}
            </div>
        );
    } else if (map.error || world === null) {
        body = <p className="infrafence__muted">{t(`map.${missingState(map.error)}`)}</p>;
    } else {
        body = <SkeletonText lines={6} />;
    }

    return (
        <Panel
            title={t('map.title')}
            extra={(
                <SegmentedControl
                    buttons={['24h', '7d'].map(r => ({ value: r, title: t(`map.range.${r}`) }))}
                    selected={range}
                    onChange={onRange}
                />
            )}
        >
            {body}
            {view ? (
                <p className="infrafence__muted infrafence__small">
                    {t('map.note')}
                    {map.data.stale && map.data.generated_at ? ` ${t('map.stale', { ago: relative(map.data.generated_at) })}` : ''}
                </p>
            ) : null}
        </Panel>
    );
};

export default AttackMap;
