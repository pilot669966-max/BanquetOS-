import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import worker from '../src/index.js';

const SUPABASE_URL = 'https://example.supabase.co';
const SERVICE_KEY = 'service-role-key';

function baseEnv(overrides = {}) {
  return {
    SUPABASE_URL,
    SUPABASE_ANON_KEY: 'anon-key',
    SUPABASE_SERVICE_ROLE_KEY: SERVICE_KEY,
    GEMINI_API_KEY: 'gemini-key',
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

function fakeKv(initial = {}) {
  const store = new Map(Object.entries(initial));
  return {
    store,
    async get(key) {
      return store.has(key) ? store.get(key) : null;
    },
    async put(key, value) {
      store.set(key, value);
    },
  };
}

function mockFetch(t, handler) {
  const calls = [];
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (url, init = {}) => {
    const call = { url: String(url), init };
    calls.push(call);
    return handler(call);
  };
  t.after(() => {
    globalThis.fetch = originalFetch;
  });
  return calls;
}

function request(method, path, { body, token = 'valid-jwt', headers = {} } = {}) {
  const initHeaders = { 'Content-Type': 'application/json', ...headers };
  if (token !== null) initHeaders.Authorization = `Bearer ${token}`;
  return new Request(`https://worker.test${path}`, {
    method,
    headers: initHeaders,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
}

function sha256Hex(text) {
  return crypto.createHash('sha256').update(text).digest('hex');
}

function futureIso(days = 30) {
  return new Date(Date.now() + days * 86400000).toISOString();
}

function entRow(overrides = {}) {
  return {
    user_id: 'u1',
    plan: 'chef',
    source: 'license',
    expires_at: futureIso(30),
    max_devices: 3,
    ai_limit: 1000,
    ai_used: 0,
    ai_period_start: new Date().toISOString(),
    revoked_at: null,
    ...overrides,
  };
}

function licenseRow(overrides = {}) {
  return {
    id: 'lic-1',
    key_hash: sha256Hex('KEY-1'),
    plan: 'chef',
    duration_days: 30,
    expires_at: null,
    bound_user_id: null,
    bound_device_id: null,
    bound_at: null,
    activated_expires_at: null,
    revoked_at: null,
    ...overrides,
  };
}

/** Стандартный мок GET /auth/v1/user + произвольные REST-ответы. */
function mockSupabase(t, { entitlement, license, devices = [], onRest } = {}) {
  return mockFetch(t, (call) => {
    const { url, init = {} } = call;
    if (url.includes('/auth/v1/user')) return jsonResponse(200, { id: 'u1', email: 'chef@example.com' });
    if (url.includes('/rest/v1/user_entitlements')) {
      if (onRest) {
        const custom = onRest(call);
        if (custom) return custom;
      }
      if (init.method === 'POST') return jsonResponse(201, [entitlement || entRow()]);
      if (init.method === 'PATCH') return jsonResponse(200, [entitlement || entRow()]);
      return jsonResponse(200, entitlement ? [entitlement] : []);
    }
    if (url.includes('/rest/v1/license_keys')) {
      if (init.method === 'PATCH') {
        return jsonResponse(200, [
          licenseRow({ bound_user_id: 'u1', bound_device_id: 'device-1' }),
        ]);
      }
      return jsonResponse(200, license ? [license] : []);
    }
    if (url.includes('/rest/v1/user_devices')) {
      if (init.method === 'GET') return jsonResponse(200, devices.map((id) => ({ device_id: id })));
      if (init.method === 'PATCH') return new Response(null, { status: 204 });
      if (init.method === 'POST') return new Response(null, { status: 201 });
      if (init.method === 'DELETE') return new Response(null, { status: 204 });
    }
    if (url.includes('/auth/v1/signup')) {
      return jsonResponse(200, {
        access_token: 'access-u1',
        refresh_token: 'refresh-u1',
        expires_in: 3600,
        expires_at: 1893456000,
        user: { id: 'u1', email: 'new@example.com' },
      });
    }
    if (url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, {
        access_token: 'access-u1',
        refresh_token: 'refresh-u1',
        expires_in: 3600,
        expires_at: 1893456000,
        user: { id: 'u1', email: 'chef@example.com' },
      });
    }
    if (url.includes('/auth/v1/logout')) return new Response(null, { status: 204 });
    if (url.includes('generativelanguage')) {
      return jsonResponse(200, { candidates: [{ content: { parts: [{ text: '{"ok":1}' }] } }] });
    }
    throw new Error(`unexpected fetch ${init.method || 'GET'} ${url}`);
  });
}

// ---------- GET /v1/entitlement ----------

test('GET /v1/entitlement: без JWT → 401', async (t) => {
  mockFetch(t, () => jsonResponse(200, {}));
  const res = await worker.fetch(request('GET', '/v1/entitlement', { token: null }), baseEnv());
  assert.equal(res.status, 401);
});

test('GET /v1/entitlement: активный тариф chef и сброс месячного счётчика', async (t) => {
  const oldPeriod = new Date(Date.now() - 45 * 86400000).toISOString();
  mockSupabase(t, {
    entitlement: entRow({ ai_used: 57, ai_period_start: oldPeriod }),
  });
  const res = await worker.fetch(request('GET', '/v1/entitlement'), baseEnv());
  assert.equal(res.status, 200);
  const { entitlement } = await res.json();
  assert.equal(entitlement.active, true);
  assert.equal(entitlement.plan, 'chef');
  assert.equal(entitlement.max_devices, 3);
  assert.equal(entitlement.ai_limit, 1000);
  assert.equal(entitlement.ai_used, 0);
  const now = new Date();
  assert.equal(
    entitlement.ai_period_start,
    new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1)).toISOString(),
  );
});

test('GET /v1/entitlement: trial не сбрасывает счётчик и хранит лимит 30', async (t) => {
  void t;
  mockSupabase(t, {
    entitlement: entRow({ plan: 'trial', source: 'trial', max_devices: 1, ai_limit: 30, ai_used: 7 }),
  });
  const res = await worker.fetch(request('GET', '/v1/entitlement'), baseEnv());
  const { entitlement } = await res.json();
  assert.equal(entitlement.active, true);
  assert.equal(entitlement.plan, 'trial');
  assert.equal(entitlement.ai_limit, 30);
  assert.equal(entitlement.ai_used, 7);
  assert.equal(entitlement.max_devices, 1);
});

test('GET /v1/entitlement: истёкший/отозванный/отсутствующий → active=false, plan=null', async (t) => {
  for (const row of [
    entRow({ expires_at: new Date(Date.now() - 86400000).toISOString() }),
    entRow({ revoked_at: new Date().toISOString() }),
    null,
  ]) {
    mockSupabase(t, { entitlement: row });
    const res = await worker.fetch(request('GET', '/v1/entitlement'), baseEnv());
    assert.equal(res.status, 200);
    const { entitlement } = await res.json();
    assert.equal(entitlement.active, false);
    assert.equal(entitlement.plan, null);
    assert.equal(entitlement.max_devices, 0);
    assert.equal(entitlement.ai_limit, 0);
    assert.equal(entitlement.ai_used, 0);
  }
});

test('GET /v1/entitlement: отсутствие таблицы → 502 ENTITLEMENT_STORE_MISSING', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return jsonResponse(200, { id: 'u1' });
    return jsonResponse(404, { code: 'PGRST205', message: 'table not found' });
  });
  const res = await worker.fetch(request('GET', '/v1/entitlement'), baseEnv());
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'ENTITLEMENT_STORE_MISSING');
});

// ---------- POST /v1/entitlement/activate ----------

test('POST /v1/entitlement/activate: нет license_key/device_id → 400 INVALID_REQUEST', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return jsonResponse(200, { id: 'u1' });
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', { body: { license_key: 'KEY-1' } }),
    baseEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal((await res.json()).error, 'INVALID_REQUEST');
});

test('POST /v1/entitlement/activate: неверный ключ → 404 LICENSE_NOT_FOUND', async (t) => {
  mockSupabase(t, { license: null });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', {
      body: { license_key: 'WRONG', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 404);
  assert.equal((await res.json()).error, 'LICENSE_NOT_FOUND');
});

test('POST /v1/entitlement/activate: отозванный ключ → 409 LICENSE_REVOKED', async (t) => {
  mockSupabase(t, { license: licenseRow({ revoked_at: new Date().toISOString() }) });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', {
      body: { license_key: 'KEY-1', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 409);
  assert.equal((await res.json()).error, 'LICENSE_REVOKED');
});

test('POST /v1/entitlement/activate: истёкший ключ → 410 LICENSE_EXPIRED', async (t) => {
  mockSupabase(t, {
    license: licenseRow({ expires_at: new Date(Date.now() - 86400000).toISOString() }),
  });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', {
      body: { license_key: 'KEY-1', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 410);
  assert.equal((await res.json()).error, 'LICENSE_EXPIRED');
});

test('POST /v1/entitlement/activate: ключ привязан к другому пользователю → 403 LICENSE_ALREADY_BOUND', async (t) => {
  mockSupabase(t, {
    license: licenseRow({ bound_user_id: 'u-other', bound_device_id: 'device-x' }),
  });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', {
      body: { license_key: 'KEY-1', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, 'LICENSE_ALREADY_BOUND');
});

test('POST /v1/entitlement/activate: превышен лимит устройств → 403 DEVICE_LIMIT_EXCEEDED', async (t) => {
  mockSupabase(t, {
    license: licenseRow({ plan: 'start' }),
    devices: ['device-old'],
  });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', {
      body: { license_key: 'KEY-1', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, 'DEVICE_LIMIT_EXCEEDED');
});

test('POST /v1/entitlement/activate: успешная активация привязывает ключ и создаёт право', async (t) => {
  const calls = mockSupabase(t, { license: licenseRow(), devices: ['device-1'] });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', {
      body: { license_key: 'KEY-1', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  const { entitlement } = await res.json();
  assert.equal(entitlement.active, true);
  assert.equal(entitlement.plan, 'chef');
  assert.equal(entitlement.max_devices, 3);
  assert.equal(entitlement.ai_limit, 1000);
  assert.ok(entitlement.expires_at);

  const licenseGet = calls.find(
    (c) => c.url.includes('/rest/v1/license_keys') && /key_hash=eq\./.test(c.url),
  );
  assert.ok(licenseGet.url.includes(sha256Hex('KEY-1')));
  const licensePatch = calls.find(
    (c) => c.url.includes('/rest/v1/license_keys') && c.init.method === 'PATCH',
  );
  const patchBody = JSON.parse(licensePatch.init.body);
  assert.equal(patchBody.bound_user_id, 'u1');
  assert.equal(patchBody.bound_device_id, 'device-1');
  const upsert = calls.find(
    (c) => c.url.includes('/rest/v1/user_entitlements') && c.init.method === 'POST',
  );
  const upsertBody = JSON.parse(upsert.init.body);
  assert.equal(upsertBody.user_id, 'u1');
  assert.equal(upsertBody.plan, 'chef');
  assert.equal(upsertBody.max_devices, 3);
  assert.equal(upsertBody.ai_limit, 1000);
  assert.equal(upsertBody.ai_used, 0);
});

test('POST /v1/entitlement/activate: повторная активация тем же устройством идемпотентна', async (t) => {
  const boundExpires = futureIso(10);
  mockSupabase(t, {
    license: licenseRow({
      bound_user_id: 'u1',
      bound_device_id: 'device-1',
      activated_expires_at: boundExpires,
    }),
    entitlement: entRow({ expires_at: boundExpires }),
    devices: ['device-1'],
  });
  const res = await worker.fetch(
    request('POST', '/v1/entitlement/activate', {
      body: { license_key: 'KEY-1', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  const { entitlement } = await res.json();
  assert.equal(entitlement.active, true);
  assert.equal(entitlement.expires_at, boundExpires);
});

// ---------- POST /auth/register (trial) ----------

test('POST /auth/register: без LICENSES_KV → 502 WORKER_MISCONFIGURED', async (t) => {
  mockFetch(t, (call) => {
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    request('POST', '/auth/register', {
      token: null,
      body: { email: 'new@example.com', password: 'secret1', device_id: 'device-1' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 502);
  assert.equal((await res.json()).code, 'WORKER_MISCONFIGURED');
});

test('POST /auth/register: trial уже использован на устройстве → 409 TRIAL_ALREADY_USED', async (t) => {
  mockFetch(t, (call) => {
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    request('POST', '/auth/register', {
      token: null,
      body: { email: 'new@example.com', password: 'secret1', device_id: 'device-1' },
    }),
    baseEnv({ LICENSES_KV: fakeKv({ 'trial_used:device-1': '2026-12-23T00:00:00Z' }) }),
  );
  assert.equal(res.status, 409);
  assert.equal((await res.json()).error, 'TRIAL_ALREADY_USED');
});

test('POST /auth/register: создаёт trial на 14 дней, 1 устройство, 30 AI и помечает устройство', async (t) => {
  const kv = fakeKv();
  const calls = mockSupabase(t, {
    entitlement: entRow({
      plan: 'trial',
      source: 'trial',
      max_devices: 1,
      ai_limit: 30,
      ai_used: 0,
    }),
  });
  const res = await worker.fetch(
    request('POST', '/auth/register', {
      token: null,
      body: { email: 'new@example.com', password: 'secret1', device_id: 'device-1', device_name: 'Phone' },
    }),
    baseEnv({ LICENSES_KV: kv }),
  );
  assert.equal(res.status, 200);
  const payload = await res.json();
  assert.equal(payload.session.access_token, 'access-u1');
  assert.equal(payload.session.device_id, 'device-1');
  assert.equal(payload.requires_email_confirmation, false);
  assert.equal(payload.entitlement.active, true);
  assert.equal(payload.entitlement.plan, 'trial');
  assert.equal(payload.entitlement.max_devices, 1);
  assert.equal(payload.entitlement.ai_limit, 30);
  const upsert = calls.find(
    (c) => c.url.includes('/rest/v1/user_entitlements') && c.init.method === 'POST',
  );
  const body = JSON.parse(upsert.init.body);
  assert.equal(body.plan, 'trial');
  const days = (new Date(body.expires_at).getTime() - Date.now()) / 86400000;
  assert.ok(days > 13.9 && days <= 14);
  assert.ok(kv.store.has('trial_used:device-1'));
});

// ---------- AI quota / cache ----------

function aiPost(body) {
  return request('POST', '/ai/generate', {
    body: { model: 'gemini-2.5-flash', contents: [{ parts: [{ text: 'hi' }] }], ...body },
  });
}

test('/ai/generate: нет активного права → 403 ENTITLEMENT_REQUIRED', async (t) => {
  const calls = mockSupabase(t, { entitlement: null });
  const res = await worker.fetch(aiPost({}), baseEnv({ LICENSES_KV: fakeKv() }));
  assert.equal(res.status, 403);
  assert.equal((await res.json()).error, 'ENTITLEMENT_REQUIRED');
  assert.equal(calls.filter((c) => c.url.includes('generativelanguage')).length, 0);
});

test('/ai/generate: квота исчерпана → 429 AI_QUOTA_EXCEEDED с Retry-After', async (t) => {
  mockSupabase(t, {
    entitlement: entRow({ plan: 'trial', ai_limit: 30, ai_used: 30, expires_at: futureIso(5) }),
  });
  const res = await worker.fetch(aiPost({}), baseEnv({ LICENSES_KV: fakeKv() }));
  assert.equal(res.status, 429);
  assert.equal((await res.json()).error, 'AI_QUOTA_EXCEEDED');
  const retryAfter = Number(res.headers.get('Retry-After'));
  assert.ok(retryAfter > 0);
});

test('/ai/generate: успешный запрос списывает квоту и кешируется в KV', async (t) => {
  const kv = fakeKv();
  const calls = mockSupabase(t, {
    entitlement: entRow({ ai_used: 5 }),
    onRest: (call) => {
      if (call.url.includes('/rest/v1/user_entitlements') && call.init.method === 'PATCH') {
        return jsonResponse(200, [entRow({ ai_used: 6 })]);
      }
      return null;
    },
  });
  const res = await worker.fetch(aiPost({}), baseEnv({ LICENSES_KV: kv }));
  assert.equal(res.status, 200);
  assert.equal((await res.json()).text, '{"ok":1}');
  assert.ok([...kv.store.keys()].some((key) => key.startsWith('aicache:')));
  const patch = calls.find(
    (c) => c.url.includes('/rest/v1/user_entitlements') && c.init.method === 'PATCH',
  );
  assert.equal(JSON.parse(patch.init.body).ai_used, 6);

  // Повтор того же запроса берётся из кеша без обращения к Gemini и без списания квоты.
  const geminiBefore = calls.filter((c) => c.url.includes('generativelanguage')).length;
  const patchesBefore = calls.filter(
    (c) => c.url.includes('/rest/v1/user_entitlements') && c.init.method === 'PATCH',
  ).length;
  const cached = await worker.fetch(aiPost({}), baseEnv({ LICENSES_KV: kv }));
  assert.equal(cached.status, 200);
  assert.equal(calls.filter((c) => c.url.includes('generativelanguage')).length, geminiBefore);
  assert.equal(
    calls.filter((c) => c.url.includes('/rest/v1/user_entitlements') && c.init.method === 'PATCH')
      .length,
    patchesBefore,
  );
});

test('/ai/generate: ошибка Gemini возвращает списанную квоту', async (t) => {
  const kv = fakeKv();
  let used = 5;
  const calls = mockSupabase(t, {
    onRest: (call) => {
      if (call.url.includes('/rest/v1/user_entitlements')) {
        if (call.init.method === 'PATCH') {
          used = JSON.parse(call.init.body).ai_used;
        }
        return jsonResponse(200, [entRow({ ai_used: used })]);
      }
      return null;
    },
  });
  // Перехватываем Gemini-вызов ошибкой 500.
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (url, init = {}) => {
    if (String(url).includes('generativelanguage')) {
      return jsonResponse(500, { error: { message: 'boom' } });
    }
    return originalFetch(url, init);
  };
  t.after(() => {
    globalThis.fetch = originalFetch;
  });
  const res = await worker.fetch(aiPost({}), baseEnv({ LICENSES_KV: kv }));
  assert.equal(res.status, 500);
  const refunds = calls.filter(
    (c) =>
      c.init.method === 'PATCH' &&
      c.url.includes('/rest/v1/user_entitlements?user_id=eq.u1&ai_used=eq.6'),
  );
  assert.equal(refunds.length, 1);
  assert.equal(JSON.parse(refunds[0].init.body).ai_used, 5);
});

// ---------- replace-device лимит ----------

test('/auth/replace-device: третья замена за 30 дней → 429 REPLACE_DEVICE_LIMIT', async (t) => {
  const now = Date.now();
  const kv = fakeKv({
    'replace_device:u1': JSON.stringify([now - 1000, now - 2000]),
  });
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, {
        access_token: 'access-u1',
        refresh_token: 'refresh-u1',
        expires_in: 3600,
        expires_at: 1893456000,
        user: { id: 'u1', email: 'chef@example.com' },
      });
    }
    if (call.url.includes('/auth/v1/logout')) return new Response(null, { status: 204 });
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    request('POST', '/auth/replace-device', {
      token: null,
      body: { email: 'chef@example.com', password: 'secret1', deviceId: 'device-new' },
    }),
    baseEnv({ LICENSES_KV: kv }),
  );
  assert.equal(res.status, 429);
  assert.equal((await res.json()).error, 'REPLACE_DEVICE_LIMIT');
  const retryAfter = Number(res.headers.get('Retry-After'));
  assert.ok(retryAfter > 0);
});
