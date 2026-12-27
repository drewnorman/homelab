// Patch the pinned Jellyfin Web build. Fail on upstream changes to the getter
// or script URL so an upgrade cannot silently drop the household defaults.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { Script, runInNewContext } from 'node:vm';

const [, , webRoot, output] = process.argv;
const defaults = {
    textSize: '', // Jellyfin Web uses the empty value for Normal.
    textWeight: 'bold',
    textColor: '#ffffff',
    dropShadow: 'uniform',
    textBackground: 'rgba(0, 0, 0, 0.55)'
};

const bundle = 'main.jellyfin.bundle.js';
const source = readFileSync(join(webRoot, bundle), 'utf8');
const upstream = 'j={verticalPosition:-3,aspectMode:"contain"}';
assert.equal(source.split(`var ${upstream},`).length, 2, 'Review Jellyfin Web subtitle defaults');
const getter = 'function(e){return e=e||"localplayersubtitleappearance3",Object.assign(j,JSON.parse(this.get(e,!1)||"{}"))}';
assert.equal(source.split(getter).length, 2, 'Review Jellyfin Web subtitle preferences');

// Preserve Auto rendering and positioning. Merge into a fresh object so a
// saved override never changes the defaults for the next user on this device.
const replacement = getter.replace('Object.assign(j,', () =>
    `Object.assign({},j,${JSON.stringify(defaults)},`);
const patched = source.replace(getter, () => replacement);
new Script(patched, { filename: bundle });

const getAppearance = runInNewContext(`var ${upstream}; (${replacement})`);
const read = saved => ({ ...getAppearance.call({ get: () => saved }) });
const expected = { verticalPosition: -3, aspectMode: 'contain', ...defaults };
assert.deepEqual(read(null), expected);
const overrides = { textSize: 'small', textBackground: 'transparent', subtitleStyling: 'Native' };
assert.deepEqual(read(JSON.stringify(overrides)), { ...expected, ...overrides });
assert.deepEqual(read(null), expected);

// Change the cache key when the patched bundle changes, including on TVs.
const index = readFileSync(join(webRoot, 'index.html'), 'utf8');
const scriptUrl = /src="main\.jellyfin\.bundle\.js\?[a-f0-9]+"/g;
assert.equal(index.match(scriptUrl)?.length, 1, 'Review Jellyfin Web script URL');
const version = createHash('sha256').update(patched).digest('hex').slice(0, 20);
mkdirSync(output, { recursive: true });
writeFileSync(join(output, bundle), patched);
writeFileSync(join(output, 'index.html'), index.replace(scriptUrl, `src="${bundle}?${version}"`));
