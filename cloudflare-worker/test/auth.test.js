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

function authPost(path, body, headers = {}) {
  return new Request(`https://worker.test${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', ...headers },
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

function sessionData(userId = 'user-1', email = 'chef@example.com') {
  return {
    access_token: `access-${userId}`,
    token_type: 'bearer',
    refresh_token: `refresh-${userId}`,
    expires_in: 3600,
    expires_at: 1893456000,
    user: { id: userId, email },
  };
}

function devicesCalls(calls) {
  return calls.filter((call) => call.url.includes('/rest/v1/user_devices'));
}

test('login: успешный вход привязывает устройство и возвращает сессию', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'GET') {
      return jsonResponse(200, []);
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'POST') {
      return new Response(null, { status: 201 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/login', {
      email: 'chef@example.com',
      password: 'secret1',
      deviceId: 'device-1',
      deviceName: 'Laptop',
    }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  const payload = await res.json();
  assert.equal(payload.access_token, 'access-user-1');
  assert.equal(payload.refresh_token, 'refresh-user-1');
  assert.equal(payload.user.id, 'user-1');
  assert.equal(payload.user.email, 'chef@example.com');
  assert.equal(payload.device_id, 'device-1');

  const tokenCall = calls.find((c) => c.url.includes('/auth/v1/token?grant_type=password'));
  assert.equal(tokenCall.init.headers.apikey, 'anon-key');
  assert.deepEqual(JSON.parse(tokenCall.init.body), {
    email: 'chef@example.com',
    password: 'secret1',
  });
  const insertCall = calls.find(
    (c) => c.url.includes('/rest/v1/user_devices') && c.init.method === 'POST',
  );
  assert.equal(insertCall.init.headers.apikey, SERVICE_KEY);
  const inserted = JSON.parse(insertCall.init.body);
  assert.equal(inserted.user_id, 'user-1');
  assert.equal(inserted.device_id, 'device-1');
  assert.equal(inserted.device_name, 'Laptop');
});

test('login: неверные учётные данные → 401 без обращения к устройствам', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token')) {
      return jsonResponse(400, { error: 'invalid_grant', error_description: 'Invalid login credentials' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/login', {
      email: 'chef@example.com',
      password: 'wrong',
      deviceId: 'device-1',
      deviceName: 'Laptop',
    }),
    baseEnv(),
  );
  assert.equal(res.status, 401);
  const payload = await res.json();
  assert.equal(payload.code, 'INVALID_CREDENTIALS');
  assert.equal(devicesCalls(calls).length, 0);
});

test('login: лимит устройств → 403 DEVICE_LIMIT_EXCEEDED и отзыв сессии Supabase', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'GET') {
      return jsonResponse(200, [{ device_id: 'other-device' }]);
    }
    if (call.url.includes('/auth/v1/logout')) {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/login', {
      email: 'chef@example.com',
      password: 'secret1',
      deviceId: 'device-1',
      deviceName: 'Laptop',
    }),
    baseEnv(),
  );
  assert.equal(res.status, 403);
  const payload = await res.json();
  assert.equal(payload.code, 'DEVICE_LIMIT_EXCEEDED');
  assert.equal(
    calls.filter((c) => c.url.includes('/rest/v1/user_devices') && c.init.method === 'POST').length,
    0,
  );
  const logoutCall = calls.find((c) => c.url.includes('/auth/v1/logout'));
  assert.equal(logoutCall.init.headers.Authorization, 'Bearer access-user-1');
});

test('login: то же устройство проходит и обновляет last_seen_at', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'GET') {
      return jsonResponse(200, [{ device_id: 'device-1' }]);
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'PATCH') {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/login', {
      email: 'chef@example.com',
      password: 'secret1',
      deviceId: 'device-1',
      deviceName: 'Laptop',
    }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  assert.equal(
    calls.filter((c) => c.url.includes('/rest/v1/user_devices') && c.init.method === 'PATCH').length,
    1,
  );
  assert.equal(
    calls.filter((c) => c.url.includes('/rest/v1/user_devices') && c.init.method === 'POST').length,
    0,
  );
});

test('login: отсутствие таблицы user_devices → 502 DEVICE_STORE_MISSING', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/rest/v1/user_devices')) {
      return jsonResponse(404, { code: 'PGRST205', message: "Could not find the table 'public.user_devices'" });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/login', {
      email: 'chef@example.com',
      password: 'secret1',
      deviceId: 'device-1',
      deviceName: 'Laptop',
    }),
    baseEnv(),
  );
  assert.equal(res.status, 502);
  const payload = await res.json();
  assert.equal(payload.code, 'DEVICE_STORE_MISSING');
});

test('login: MAX_DEVICES_PER_USER=off отключает проверку устройств', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/login', {
      email: 'chef@example.com',
      password: 'secret1',
      deviceId: 'device-1',
      deviceName: 'Laptop',
    }),
    baseEnv({ MAX_DEVICES_PER_USER: 'off' }),
  );
  assert.equal(res.status, 200);
  assert.equal(devicesCalls(calls).length, 0);
});

test('login: без deviceId → 400 без вызова Supabase', async (t) => {
  const calls = mockFetch(t, () => {
    throw new Error('fetch not expected');
  });
  const res = await worker.fetch(
    authPost('/auth/login', { email: 'chef@example.com', password: 'secret1' }),
    baseEnv(),
  );
  assert.equal(res.status, 400);
  assert.equal(calls.length, 0);
});

test('login: таймаут Supabase → 504', async (t) => {
  mockFetch(t, (call) => new Promise((_, reject) => {
    call.init.signal?.addEventListener('abort', () => reject(new Error('aborted')));
  }));
  const res = await worker.fetch(
    authPost('/auth/login', {
      email: 'chef@example.com',
      password: 'secret1',
      deviceId: 'device-1',
      deviceName: 'Laptop',
    }),
    baseEnv({ UPSTREAM_TIMEOUT_MS: '20' }),
  );
  assert.equal(res.status, 504);
});

test('refresh: успех при активном устройстве', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=refresh_token')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'GET') {
      return jsonResponse(200, [{ device_id: 'device-1' }]);
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'PATCH') {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/refresh', { refresh_token: 'refresh-old', deviceId: 'device-1' }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  const payload = await res.json();
  assert.equal(payload.access_token, 'access-user-1');
  assert.equal(payload.device_id, 'device-1');
  const tokenCall = calls.find((c) => c.url.includes('/auth/v1/token?grant_type=refresh_token'));
  assert.deepEqual(JSON.parse(tokenCall.init.body), { refresh_token: 'refresh-old' });
});

test('refresh: невалидный refresh_token → 401', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=refresh_token')) {
      return jsonResponse(400, { error: 'invalid_grant' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/refresh', { refresh_token: 'bad', deviceId: 'device-1' }),
    baseEnv(),
  );
  assert.equal(res.status, 401);
  const payload = await res.json();
  assert.equal(payload.code, 'INVALID_REFRESH_TOKEN');
});

test('refresh: устройство удалено/заменено → 403 DEVICE_LIMIT_EXCEEDED', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=refresh_token')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'GET') {
      return jsonResponse(200, [{ device_id: 'new-device' }]);
    }
    if (call.url.includes('/auth/v1/logout')) {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/refresh', { refresh_token: 'refresh-old', deviceId: 'old-device' }),
    baseEnv(),
  );
  assert.equal(res.status, 403);
  const payload = await res.json();
  assert.equal(payload.code, 'DEVICE_LIMIT_EXCEEDED');
  assert.equal(calls.some((c) => c.url.includes('/auth/v1/logout')), true);
});

test('replace-device: удаляет старые устройства, привязывает новое и возвращает сессию', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(200, sessionData());
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'DELETE') {
      return new Response(null, { status: 204 });
    }
    if (call.url.includes('/rest/v1/user_devices') && call.init.method === 'POST') {
      return new Response(null, { status: 201 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/replace-device', {
      email: 'chef@example.com',
      password: 'secret1',
      deviceId: 'device-2',
      deviceName: 'Phone',
    }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  const payload = await res.json();
  assert.equal(payload.device_id, 'device-2');
  const deleteCall = calls.find(
    (c) => c.url.includes('/rest/v1/user_devices') && c.init.method === 'DELETE',
  );
  assert.match(deleteCall.url, /user_id=eq\.user-1/);
  const insertCall = calls.find(
    (c) => c.url.includes('/rest/v1/user_devices') && c.init.method === 'POST',
  );
  assert.equal(JSON.parse(insertCall.init.body).device_id, 'device-2');
});

test('replace-device: неверный пароль → 401 и устройства не меняются', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/token?grant_type=password')) {
      return jsonResponse(400, { error: 'invalid_grant' });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/replace-device', {
      email: 'chef@example.com',
      password: 'wrong',
      deviceId: 'device-2',
      deviceName: 'Phone',
    }),
    baseEnv(),
  );
  assert.equal(res.status, 401);
  assert.equal(devicesCalls(calls).length, 0);
});

test('logout: вызывает Supabase logout с Bearer-токеном и возвращает 200', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/logout')) {
      return new Response(null, { status: 204 });
    }
    throw new Error(`unexpected fetch ${call.url}`);
  });
  const res = await worker.fetch(
    authPost('/auth/logout', {}, { Authorization: 'Bearer access-1' }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  const logoutCall = calls.find((c) => c.url.includes('/auth/v1/logout'));
  assert.equal(logoutCall.init.headers.Authorization, 'Bearer access-1');
});

test('logout: без токена → 401', async (t) => {
  const calls = mockFetch(t, () => {
    throw new Error('fetch not expected');
  });
  const res = await worker.fetch(authPost('/auth/logout', {}), baseEnv());
  assert.equal(res.status, 401);
  assert.equal(calls.length, 0);
});

test('auth: GET /auth/login → 405', async () => {
  const res = await worker.fetch(
    new Request('https://worker.test/auth/login', { method: 'GET' }),
    baseEnv(),
  );
  assert.equal(res.status, 405);
});

test('auth: неизвестный /auth/* → 404', async () => {
  const res = await worker.fetch(authPost('/auth/unknown', {}), baseEnv());
  assert.equal(res.status, 404);
});
