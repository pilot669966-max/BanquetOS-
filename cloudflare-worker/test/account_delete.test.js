import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';

const SUPABASE_URL = 'https://example.supabase.co';
const SERVICE_KEY = 'service-role-key';
const ANON_KEY = 'anon-key';

function baseEnv(overrides = {}) {
  return {
    SUPABASE_URL,
    SUPABASE_ANON_KEY: ANON_KEY,
    SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
    UPSTREAM_TIMEOUT_MS: '1000',
    ...overrides,
  };
}

function jsonResponse(status, payload) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function sessionData(accessToken = 'access-check') {
  return {
    access_token: accessToken,
    token_type: 'bearer',
    refresh_token: 'refresh-check',
    expires_in: 3600,
    expires_at: 1893456000,
    user: { id: 'session-user', email: 'chef@example.com' },
  };
}

function deleteRequest({
  token = 'valid-jwt',
  body = { confirm: 'DELETE', password: 'secret1' },
  rawBody,
  method = 'POST',
} = {}) {
  const headers = { 'Content-Type': 'application/json' };
  if (token !== null) headers.Authorization = `Bearer ${token}`;
  const init = { method, headers };
  if (method !== 'GET' && method !== 'HEAD') {
    init.body = rawBody !== undefined ? rawBody : JSON.stringify(body);
  }
  return new Request('https://worker.test/v1/account/delete', init);
}

/** Подменяет глобальный fetch и возвращает журнал вызовов. */
function mockFetch(t, handler) {
  const calls = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (url, init = {}) => {
    const call = { url: String(url), init };
    calls.push(call);
    return handler(call, calls.length - 1);
  };
  t.after(() => {
    globalThis.fetch = originalFetch;
  });
  return calls;
}

function fakeKv() {
  const deleted = [];
  return {
    deleted,
    delete: async (key) => {
      deleted.push(key);
    },
  };
}

function restCalls(calls) {
  return calls.filter((call) => call.url.includes('/rest/v1/'));
}

function adminCalls(calls) {
  return calls.filter((call) => call.url.includes('/auth/v1/admin/users/'));
}

test('account/delete: успешное удаление — пароль, отзыв сессии, service-role очистка, admin DELETE, KV', async (t) => {
  const userId = 'user 42/delete';
  const encoded = encodeURIComponent(userId);
  const kv = fakeKv();
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user` && call.init.method === 'GET') {
      return jsonResponse(200, { id: userId, email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData('access-check'));
    }
    if (call.url === `${SUPABASE_URL}/auth/v1/logout`) {
      return new Response(null, { status: 204 });
    }
    if (call.url.startsWith(`${SUPABASE_URL}/rest/v1/license_keys`) && call.init.method === 'PATCH') {
      return new Response(null, { status: 204 });
    }
    if (call.url.startsWith(`${SUPABASE_URL}/rest/v1/chef_sync_data`) && call.init.method === 'DELETE') {
      return new Response(null, { status: 204 });
    }
    if (call.url.startsWith(`${SUPABASE_URL}/rest/v1/user_devices`) && call.init.method === 'DELETE') {
      return new Response(null, { status: 204 });
    }
    if (call.url.startsWith(`${SUPABASE_URL}/rest/v1/user_entitlements`) && call.init.method === 'DELETE') {
      return new Response(null, { status: 204 });
    }
    if (call.url.startsWith(`${SUPABASE_URL}/auth/v1/admin/users/`) && call.init.method === 'DELETE') {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.init.method} ${call.url}`);
  });

  const res = await worker.fetch(
    deleteRequest({
      // userId в теле должен игнорироваться — используется только JWT.
      body: { confirm: 'DELETE', password: 'secret1', userId: 'attacker' },
    }),
    baseEnv({ LICENSES_KV: kv }),
  );
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });

  const tokenCall = calls.find((c) => c.url.includes('/auth/v1/token?grant_type=password'));
  assert.ok(tokenCall);
  assert.equal(tokenCall.init.headers.apikey, ANON_KEY);
  assert.deepEqual(JSON.parse(tokenCall.init.body), {
    email: 'chef@example.com',
    password: 'secret1',
  });

  const logoutCall = calls.find((c) => c.url === `${SUPABASE_URL}/auth/v1/logout`);
  assert.ok(logoutCall);
  assert.equal(logoutCall.init.method, 'POST');
  assert.equal(logoutCall.init.headers.apikey, ANON_KEY);
  assert.equal(logoutCall.init.headers.Authorization, 'Bearer access-check');

  const rest = restCalls(calls);
  assert.deepEqual(
    rest.map((c) => [c.init.method, c.url]),
    [
      ['PATCH', `${SUPABASE_URL}/rest/v1/license_keys?bound_user_id=eq.${encoded}`],
      ['DELETE', `${SUPABASE_URL}/rest/v1/chef_sync_data?user_id=eq.${encoded}`],
      ['DELETE', `${SUPABASE_URL}/rest/v1/user_devices?user_id=eq.${encoded}`],
      ['DELETE', `${SUPABASE_URL}/rest/v1/user_entitlements?user_id=eq.${encoded}`],
    ],
  );
  for (const call of rest) {
    assert.equal(call.init.headers.apikey, SERVICE_KEY);
    assert.equal(call.init.headers.Authorization, `Bearer ${SERVICE_KEY}`);
  }
  assert.deepEqual(JSON.parse(rest[0].init.body), {
    bound_user_id: null,
    bound_device_id: null,
  });

  const admins = adminCalls(calls);
  assert.equal(admins.length, 1);
  assert.equal(admins[0].init.method, 'DELETE');
  assert.equal(admins[0].url, `${SUPABASE_URL}/auth/v1/admin/users/${encoded}`);
  assert.equal(admins[0].init.headers.apikey, SERVICE_KEY);
  assert.equal(admins[0].init.headers.Authorization, `Bearer ${SERVICE_KEY}`);

  assert.ok(calls.indexOf(logoutCall) < calls.indexOf(rest[0]));
  assert.ok(calls.indexOf(rest[3]) < calls.indexOf(admins[0]));
  assert.deepEqual(kv.deleted, [`replace_device:${userId}`]);
});

test('account/delete: неверный пароль → 401 INVALID_CREDENTIALS без очистки и admin DELETE', async (t) => {
  const userId = 'user-wrong-pass';
  const kv = fakeKv();
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: userId, email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(400, { error: 'invalid_grant', error_description: 'Invalid login credentials' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });

  const res = await worker.fetch(
    deleteRequest({ body: { confirm: 'DELETE', password: 'wrong' } }),
    baseEnv({ LICENSES_KV: kv }),
  );
  assert.equal(res.status, 401);
  const payload = await res.json();
  assert.equal(payload.code, 'INVALID_CREDENTIALS');
  assert.equal(restCalls(calls).length, 0);
  assert.equal(adminCalls(calls).length, 0);
  assert.equal(calls.some((c) => c.url.includes('/auth/v1/logout')), false);
  assert.deepEqual(kv.deleted, []);
});

test('account/delete: неверный confirm, пустой пароль, битый/пустой JSON → 400 INVALID_REQUEST', async (t) => {
  const userId = 'user-bad-body';
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: userId, email: 'chef@example.com' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });

  const cases = [
    { body: { confirm: 'delete', password: 'secret1' } },
    { body: { confirm: 'DELETE', password: '' } },
    { body: { confirm: 'DELETE', password: '   ' } },
    { body: { confirm: 'DELETE' } },
    { rawBody: '{broken json' },
    { rawBody: '' },
  ];
  for (const item of cases) {
    const res = await worker.fetch(deleteRequest(item), baseEnv());
    assert.equal(res.status, 400);
    const payload = await res.json();
    assert.equal(payload.error, 'INVALID_REQUEST');
  }
  assert.equal(calls.some((c) => c.url.includes('/auth/v1/token')), false);
  assert.equal(restCalls(calls).length, 0);
  assert.equal(adminCalls(calls).length, 0);
});

test('account/delete: GET → 405', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: 'user-get-405', email: 'chef@example.com' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(deleteRequest({ method: 'GET' }), baseEnv());
  assert.equal(res.status, 405);
  assert.equal(calls.some((c) => c.url.includes('/auth/v1/token')), false);
  assert.equal(restCalls(calls).length, 0);
});

test('account/delete: без JWT → 401 без обращения к Supabase', async (t) => {
  const calls = mockFetch(t, () => {
    throw new Error('fetch not expected');
  });
  const res = await worker.fetch(deleteRequest({ token: null }), baseEnv());
  assert.equal(res.status, 401);
  assert.equal(calls.length, 0);
});

test('account/delete: с битым JWT → 401 (общий фильтр)', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(401, { message: 'invalid JWT' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(deleteRequest({ token: 'bad-jwt' }), baseEnv());
  assert.equal(res.status, 401);
  assert.equal(calls.filter((c) => c.url === `${SUPABASE_URL}/auth/v1/user`).length, 1);
  assert.equal(calls.some((c) => c.url.includes('/auth/v1/token')), false);
  assert.equal(restCalls(calls).length, 0);
  assert.equal(adminCalls(calls).length, 0);
});

test('account/delete: нет SUPABASE_URL → 502 WORKER_MISCONFIGURED без обращения к Supabase', async (t) => {
  const calls = mockFetch(t, () => {
    throw new Error('fetch not expected');
  });
  const env = baseEnv();
  delete env.SUPABASE_URL;
  const res = await worker.fetch(deleteRequest(), env);
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'WORKER_MISCONFIGURED');
  assert.equal(calls.length, 0);
});

test('account/delete: при отсутствии service-key неверный пароль всё равно даёт 401', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: 'user-order', email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(400, { error: 'invalid_grant', error_description: 'Invalid login credentials' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const env = baseEnv();
  delete env.SUPABASE_SERVICE_ROLE_KEY;
  const res = await worker.fetch(
    deleteRequest({ body: { confirm: 'DELETE', password: 'wrong' } }),
    env,
  );
  assert.equal(res.status, 401);
  const payload = await res.json();
  assert.equal(payload.code, 'INVALID_CREDENTIALS');
  assert.equal(restCalls(calls).length, 0);
  assert.equal(adminCalls(calls).length, 0);
});

test('account/delete: нет SUPABASE_SERVICE_ROLE_KEY → 502 WORKER_MISCONFIGURED без удаления', async (t) => {
  const kv = fakeKv();
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: 'user-no-service', email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const env = baseEnv({ LICENSES_KV: kv });
  delete env.SUPABASE_SERVICE_ROLE_KEY;
  const res = await worker.fetch(deleteRequest(), env);
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'WORKER_MISCONFIGURED');
  assert.equal(restCalls(calls).length, 0);
  assert.equal(adminCalls(calls).length, 0);
  assert.deepEqual(kv.deleted, []);
});

test('account/delete: ошибка очистки (500 на chef_sync_data) → 502, admin DELETE не вызывается', async (t) => {
  const kv = fakeKv();
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: 'user-cleanup-error', email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/auth/v1/logout')) {
      return new Response(null, { status: 204 });
    }
    if (call.url.startsWith(`${SUPABASE_URL}/rest/v1/license_keys`)) {
      return new Response(null, { status: 204 });
    }
    if (call.url.startsWith(`${SUPABASE_URL}/rest/v1/chef_sync_data`)) {
      return jsonResponse(500, { message: 'database exploded' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(deleteRequest(), baseEnv({ LICENSES_KV: kv }));
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'ACCOUNT_DELETE_FAILED');
  assert.equal(adminCalls(calls).length, 0);
  assert.equal(calls.some((c) => c.url.includes('/rest/v1/user_devices')), false);
  assert.equal(calls.some((c) => c.url.includes('/rest/v1/user_entitlements')), false);
  assert.deepEqual(kv.deleted, []);
});

test('account/delete: 404 на admin DELETE → 200 (идемпотентность) и очистка KV', async (t) => {
  const userId = 'user-admin-404';
  const kv = fakeKv();
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: userId, email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/auth/v1/logout')) {
      return new Response(null, { status: 204 });
    }
    if (call.url.includes('/rest/v1/')) {
      return new Response(null, { status: 204 });
    }
    if (call.url.includes('/auth/v1/admin/users/')) {
      return jsonResponse(404, { message: 'User not found' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(deleteRequest(), baseEnv({ LICENSES_KV: kv }));
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
  assert.equal(adminCalls(calls).length, 1);
  assert.deepEqual(kv.deleted, [`replace_device:${userId}`]);
});

test('account/delete: 404 на REST-удалении считается идемпотентным', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: 'user-rest-404', email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/auth/v1/logout')) {
      return new Response(null, { status: 204 });
    }
    if (call.url.includes('/rest/v1/')) {
      return jsonResponse(404, { message: 'not found' });
    }
    if (call.url.includes('/auth/v1/admin/users/')) {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(deleteRequest(), baseEnv());
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
  assert.equal(restCalls(calls).length, 4);
  assert.equal(adminCalls(calls).length, 1);
});

test('account/delete: отсутствие LICENSES_KV не ломает удаление', async (t) => {
  mockFetch(t, (call) => {
    if (call.url === `${SUPABASE_URL}/auth/v1/user`) {
      return jsonResponse(200, { id: 'user-no-kv', email: 'chef@example.com' });
    }
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/auth/v1/logout')) {
      return new Response(null, { status: 204 });
    }
    if (call.url.includes('/rest/v1/') || call.url.includes('/auth/v1/admin/users/')) {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(deleteRequest(), baseEnv());
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), { ok: true });
});
