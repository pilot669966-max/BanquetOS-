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

function aiPost(body, token = 'valid-jwt') {
  const headers = { 'Content-Type': 'application/json' };
  if (token !== null) headers.Authorization = `Bearer ${token}`;
  return new Request('https://worker.test/ai/generate', {
    method: 'POST',
    headers,
    body: JSON.stringify(body),
  });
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

test('/ai/generate: без токена 401', async (t) => {
  mockFetch(t, () => jsonResponse(200, {}));
  const res = await worker.fetch(
    aiPost({ model: 'gemini-2.5-flash', contents: [{ parts: [{ text: 'hi' }] }] }, null),
    baseEnv(),
  );
  assert.equal(res.status, 401);
});

test('/ai/generate: без contents 400 и без вызова Gemini', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return jsonResponse(200, { id: 'u1' });
    return jsonResponse(200, {});
  });
  const res = await worker.fetch(aiPost({ model: 'gemini-2.5-flash' }), baseEnv());
  assert.equal(res.status, 400);
  assert.equal(calls.filter((c) => c.url.includes('generativelanguage')).length, 0);
});

test('/ai/generate: возвращает text и передаёт модель в Gemini', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return jsonResponse(200, { id: 'u2' });
    return jsonResponse(200, {
      candidates: [{ content: { parts: [{ text: '{"ok":true}' }] } }],
    });
  });
  const res = await worker.fetch(
    aiPost({
      model: 'gemini-3-flash',
      contents: [{ role: 'user', parts: [{ text: 'hi' }] }],
      generationConfig: { temperature: 0.1, responseMimeType: 'application/json' },
    }),
    baseEnv(),
  );
  assert.equal(res.status, 200);
  const body = await res.json();
  assert.equal(body.text, '{"ok":true}');
  assert.equal(body.model, 'gemini-3-flash');
  const geminiCall = calls.find((c) => c.url.includes('generativelanguage'));
  assert.ok(geminiCall.url.endsWith('/v1beta/models/gemini-3-flash:generateContent'));
  const sent = JSON.parse(geminiCall.init.body);
  assert.equal(sent.model, undefined);
  assert.equal(sent.generationConfig.responseMimeType, 'application/json');
});

test('/ai/generate: некорректная модель заменяется на GEMINI_MODEL', async (t) => {
  const calls = mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return jsonResponse(200, { id: 'u3' });
    return jsonResponse(200, { candidates: [{ content: { parts: [{ text: 'ok' }] } }] });
  });
  const res = await worker.fetch(
    aiPost({ model: '../evil', contents: [{ parts: [{ text: 'hi' }] }] }),
    baseEnv({ GEMINI_MODEL: 'gemini-2.5-flash' }),
  );
  assert.equal(res.status, 200);
  const geminiCall = calls.find((c) => c.url.includes('generativelanguage'));
  assert.ok(geminiCall.url.endsWith('/v1beta/models/gemini-2.5-flash:generateContent'));
});

test('/ai/generate: ошибка Gemini пробрасывается со статусом', async (t) => {
  mockFetch(t, (call) => {
    if (call.url.includes('/auth/v1/user')) return jsonResponse(200, { id: 'u4' });
    return jsonResponse(404, { error: { message: 'model not found' } });
  });
  const res = await worker.fetch(
    aiPost({ model: 'gemini-404', contents: [{ parts: [{ text: 'hi' }] }] }),
    baseEnv(),
  );
  assert.equal(res.status, 404);
});
