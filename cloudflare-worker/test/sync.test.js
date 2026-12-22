import test from 'node:test';
import assert from 'node:assert/strict';
import worker from '../src/index.js';

const SUPABASE_URL = 'https://example.supabase.co';
const SERVICE_KEY = 'service-role-key';

function baseEnv(overrides = {}) {
  return {
    SUPABASE_URL,
    SUPABASE_ANON_KEY: 'anon-key',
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

function syncPost(body, token = 'valid-jwt') {
  const headers = { 'Content-Type': 'application/json' };
  if (token !== null) headers.Authorization = `Bearer ${token}`;
  return new Request('https://worker.test/v1/sync', {
    method: 'POST',
    headers,
    body: JSON.stringify(body),
  });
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

function rpcCalls(calls) {
  return calls.filter((call) => call.url.includes('/rest/v1/rpc/chef_sync_merge'));
}

function authOk(userId) {
  return jsonResponse(200, { id: userId });
}

test('delta: не-объект отклоняется с 400 без вызова RPC', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-delta-1');
    return jsonResponse(200, {});
  });
  const res = await worker.fetch(
    syncPost({ delta: 'not-an-object' }),
    baseEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal(rpcCalls(calls).length, 0);
});

test('delta: коллекция не массив отклоняется с 400 без вызова RPC', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-delta-2');
    return jsonResponse(200, {});
  });
  const res = await worker.fetch(
    syncPost({ delta: { products: { id: 'p1' } } }),
    baseEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal(rpcCalls(calls).length, 0);
  const payload = await res.json();
  assert.match(payload.error, /products/);
});

test('delta: валидный объект доходит до RPC', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-delta-3');
    return jsonResponse(200, { ok: true });
  });
  const res = await worker.fetch(
    syncPost({
      delta: {
        products: [{ id: 'p1' }],
        recipes: [],
        settings: { currency: 'BYN' },
      },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  assert.equal(rpcCalls(calls).length, 1);
});

test('RPC: PGRST202 → 502 SYNC_RPC_MISSING', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-err-1');
    return jsonResponse(404, { code: 'PGRST202', message: 'function not found' });
  });
  const res = await worker.fetch(syncPost({ delta: {} }), baseEnv());
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'SYNC_RPC_MISSING');
});

test('RPC: 42883 → 502 SYNC_RPC_MISSING', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-err-2');
    return jsonResponse(400, { code: '42883', message: 'undefined function' });
  });
  const res = await worker.fetch(syncPost({ delta: {} }), baseEnv());
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'SYNC_RPC_MISSING');
});

test('RPC: 401 → 502 WORKER_MISCONFIGURED', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-err-3');
    return jsonResponse(401, { message: 'Invalid API key' });
  });
  const res = await worker.fetch(syncPost({ delta: {} }), baseEnv());
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'WORKER_MISCONFIGURED');
});

test('RPC: прочая ошибка upstream → 502', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-err-4');
    return jsonResponse(500, { message: 'database exploded' });
  });
  const res = await worker.fetch(syncPost({ delta: {} }), baseEnv());
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, undefined);
  assert.match(payload.error, /database exploded/);
});

test('RPC: таймаут upstream → 504', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-timeout');
    return new Promise((_, reject) => {
      call.init.signal?.addEventListener('abort', () => {
        reject(new Error('aborted'));
      });
    });
  });
  const res = await worker.fetch(
    syncPost({ delta: {} }),
    baseEnv({ UPSTREAM_TIMEOUT_MS: '20' }),
  );
  assert.equal(res.status, 504);
});

test('авторизация: пустой токен → 401 без вызова RPC', async (t) => {
  const calls = mockFetch(t, () => jsonResponse(200, { id: 'unexpected' }));
  const res = await worker.fetch(syncPost({ delta: {} }, null), baseEnv());
  assert.equal(res.status, 401);
  assert.equal(rpcCalls(calls).length, 0);
});

test('авторизация: невалидный токен → 401 без вызова RPC', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) {
      return jsonResponse(401, { message: 'invalid JWT' });
    }
    return jsonResponse(200, {});
  });
  const res = await worker.fetch(syncPost({ delta: {} }, 'bad-jwt'), baseEnv());
  assert.equal(res.status, 401);
  assert.equal(calls.filter((c) => c.url.includes('/auth/v1/user')).length, 1);
  assert.equal(rpcCalls(calls).length, 0);
});

test('RPC: пробрасываются заголовки apikey и Authorization service_role', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-headers');
    return jsonResponse(200, { ok: true });
  });
  const res = await worker.fetch(syncPost({ delta: {} }), baseEnv());
  assert.equal(res.status, 200);
  const rpcs = rpcCalls(calls);
  assert.equal(rpcs.length, 1);
  const { init } = rpcs[0];
  assert.equal(init.headers.apikey, SERVICE_KEY);
  assert.equal(init.headers.Authorization, `Bearer ${SERVICE_KEY}`);
  assert.equal(rpcs[0].url, `${SUPABASE_URL}/rest/v1/rpc/chef_sync_merge`);
  const body = JSON.parse(init.body);
  assert.equal(body.p_user_id, 'user-headers');
  assert.deepEqual(body.p_delta, {});
});

test('RPC: новый sb_secret ключ передаётся только в apikey без Authorization', async (t) => {
  const secret = 'sb_secret_test_key';
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return authOk('user-secret');
    return jsonResponse(200, { payload: {}, cursor: null, applied: 0 });
  });
  const res = await worker.fetch(
    syncPost({ delta: {} }),
    baseEnv({ SUPABASE_SERVICE_ROLE_KEY: secret }),
  );
  assert.equal(res.status, 200);
  const rpcs = rpcCalls(calls);
  assert.equal(rpcs.length, 1);
  assert.equal(rpcs[0].init.headers.apikey, secret);
  assert.equal(rpcs[0].init.headers.Authorization, undefined);

  const pullRes = await worker.fetch(
    new Request('https://worker.test/v1/sync', {
      method: 'GET',
      headers: { Authorization: 'Bearer valid-jwt' },
    }),
    baseEnv({ SUPABASE_SERVICE_ROLE_KEY: secret }),
  );
  assert.equal(pullRes.status, 200);
  const pullCall = calls.find((c) => c.url.includes('/rest/v1/chef_sync_data'));
  assert.equal(pullCall.init.headers.apikey, secret);
  assert.equal(pullCall.init.headers.Authorization, undefined);
});
