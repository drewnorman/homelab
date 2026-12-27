// Exercise the pinned Web assets, including the upgrade guards and TV cache key.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const [, , patcher, webRoot, patchedRoot] = process.argv;
const bundle = 'main.jellyfin.bundle.js';
const source = readFileSync(join(webRoot, bundle), 'utf8');
const index = readFileSync(join(webRoot, 'index.html'), 'utf8');
const fixture = mkdtempSync(join(tmpdir(), 'jellyfin-web-'));

function checkOutput(root) {
    const js = readFileSync(join(root, bundle), 'utf8');
    const key = createHash('sha256').update(js).digest('hex').slice(0, 20);
    assert.equal(readFileSync(join(root, 'index.html'), 'utf8'),
        index.replace(/main\.jellyfin\.bundle\.js\?[a-f0-9]+/, `${bundle}?${key}`));
    const defaults = js.match(/Object\.assign\(\{\},j,(\{[^}]+\}),JSON\.parse\(/);
    assert.ok(defaults, 'Missing patched subtitle getter');
    assert.deepEqual(JSON.parse(defaults[1]), {
        textSize: '',
        textWeight: 'bold',
        textColor: '#ffffff',
        dropShadow: 'uniform',
        textBackground: 'rgba(0, 0, 0, 0.55)'
    });
    return key;
}

function patch(js, html, error) {
    writeFileSync(join(fixture, bundle), js);
    writeFileSync(join(fixture, 'index.html'), html);
    const result = spawnSync(process.execPath, [patcher, fixture, fixture], { encoding: 'utf8' });
    if (error) {
        assert.notEqual(result.status, 0);
        assert.ok(result.stderr.includes(error), result.stderr);
    } else {
        assert.equal(result.status, 0, result.stderr);
    }
}

try {
    const original = checkOutput(patchedRoot);
    patch(source + '\n/* changed bundle */', index);
    assert.notEqual(checkOutput(fixture), original);
    patch(source.replace('verticalPosition:-3', 'verticalPosition:-2'), index, 'Review Jellyfin Web subtitle defaults');
    patch(source.replace('localplayersubtitleappearance3', 'changed'), index, 'Review Jellyfin Web subtitle preferences');
    patch(source, index.replace(bundle, 'changed.js'), 'Review Jellyfin Web script URL');
    patch(source, index + index, 'Review Jellyfin Web script URL');
} finally {
    rmSync(fixture, { recursive: true, force: true });
}
