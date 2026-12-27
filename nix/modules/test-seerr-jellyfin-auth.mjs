// Exercise the installed routes with a synthetic session and no outbound requests.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createRequire } from 'node:module';

const require = createRequire(process.argv[2]);
const express = require('express');
const axios = require('axios');
const requests = [];
axios.defaults.adapter = async (request) => {
    requests.push(request);
    // Force the avatar route through both the Jellyfin and external fallback paths.
    if (new URL(request.url).pathname === '/UserImage') throw new Error('No avatar');
    return { status: 200, data: Buffer.from('fixture'), headers: { 'content-type': 'image/png' } };
};

const auth = require('./routes/auth').default;
const avatars = require('./routes/avatarproxy').default;
const user = { id: 2, jellyfinUserId: 'a'.repeat(32), jellyfinDeviceId: 'user-device', avatarVersion: '1' };
const admin = { id: 1, jellyfinDeviceId: 'admin-device' };
require('./lib/settings').getSettings = () => ({
    main: { mediaServerType: require('./constants/server').MediaServerType.JELLYFIN },
    jellyfin: { ip: 'jellyfin.invalid', port: 8096, urlBase: '', apiKey: 'test-key' }
});
require('./datasource').getRepository = () => ({
    findOne: async ({ where }) => where.id === admin.id ? admin : user,
    createQueryBuilder() { return this; },
    addSelect() { return this; },
    where(_query, { id }) { assert.equal(id, user.id); return this; },
    getOne: async () => user
});

const app = express();
let destroyed = false;
app.use((req, res, next) => {
    req.session = { userId: user.id, destroy(callback) { destroyed = true; callback(); } };
    next();
});
app.use('/auth', auth);
app.use('/avatar', avatars);
const server = app.listen(0, '127.0.0.1');
try {
    await once(server, 'listening');
    const base = `http://127.0.0.1:${server.address().port}`;
    const signal = AbortSignal.timeout(10000);
    const logout = await fetch(`${base}/auth/logout`, { method: 'POST', signal });
    assert.equal(logout.status, 200);
    assert.ok(destroyed);
    const avatar = await fetch(`${base}/avatar/${user.jellyfinUserId}`, { signal });
    assert.equal(avatar.status, 200);
    assert.equal(await avatar.text(), 'fixture');
} finally {
    server.close();
}

assert.equal(requests.length, 3);
const [logout, avatar, fallback] = requests;
assert.equal(logout.method, 'delete');
assert.equal(logout.url, 'http://jellyfin.invalid:8096/Devices');
assert.equal(logout.params.Id, user.jellyfinDeviceId);
assert.equal(avatar.method, 'get');
assert.equal(avatar.url, `http://jellyfin.invalid:8096/UserImage?UserId=${user.jellyfinUserId}`);
assert.match(avatar.headers.get('Authorization'), /DeviceId="admin-device"/);
for (const { headers } of [logout, avatar]) {
    assert.match(headers.get('Authorization'), /^MediaBrowser .*Token="test-key"$/);
    assert.ok(!headers.has('X-Emby-Authorization'));
}
assert.notEqual(new URL(fallback.url).origin, new URL(avatar.url).origin);
assert.ok(!fallback.headers.has('Authorization'));
assert.ok(!fallback.headers.has('X-Emby-Authorization'));
assert.ok(!JSON.stringify([fallback.url, fallback.params, fallback.headers]).includes('test-key'));
