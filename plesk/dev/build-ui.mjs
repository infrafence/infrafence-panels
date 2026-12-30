// Bundles src/frontend into one AMD module (the output path is the argument). The UI library and React are
// not bundled: Plesk provides them at runtime (AMD module "plesk-ui-library"), so the screens always match
// the panel version and theme.
import { build } from 'esbuild';

await build({
    entryPoints: ['src/frontend/index.js'],
    outfile: process.argv[2],
    bundle: true,
    minify: true,
    format: 'cjs',
    target: ['es2020'],
    loader: { '.js': 'jsx' },
    jsx: 'transform',
    jsxFactory: 'createElement',
    jsxFragment: 'Fragment',
    external: ['@plesk/ui-library'],
    banner: { js: 'define(["plesk-ui-library"],function(__ui){var module={exports:{}},exports=module.exports,require=function(){return __ui};' },
    footer: { js: 'return module.exports;});' },
    logLevel: 'warning',
});
