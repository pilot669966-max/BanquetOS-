/**
 * Cloudflare Worker — защищённый прокси к Gemini API для BanquetOS.
 *
 * Обязанности:
 *  1. Все запросы кроме OPTIONS должны содержать Authorization: Bearer <Supabase JWT>.
 *  2. JWT проверяется через Supabase Auth: GET ${SUPABASE_URL}/auth/v1/user.
 *  3. Простой rate-limit по user.id (RATE_LIMIT_PER_MINUTE, по умолчанию 30/мин).
 *  4. Проксирование /v1beta/models... в Google Generative Language API.
 *  5. POST /v1beta/normalize-ingredients — LLM-нормализация ингредиентов.
 *
 * Безопасность (F1): CORS только для доверенных origin (ALLOWED_ORIGINS),
 * лимит размера тела запроса (MAX_BODY_BYTES, по умолчанию 256 КБ, ответ 413),
 * таймаут запросов к upstream (UPSTREAM_TIMEOUT_MS, по умолчанию 25 с, ответ 504).
 */

const DEFAULT_RATE_LIMIT = 30;
const DEFAULT_SYNC_RATE_LIMIT = 60;
const DEFAULT_AUTH_RATE_LIMIT = 30;
const DEFAULT_MAX_DEVICES = 1;
const DEVICES_TABLE = 'user_devices';
const ENTITLEMENTS_TABLE = 'user_entitlements';
const LICENSE_KEYS_TABLE = 'license_keys';
const RATE_WINDOW_MS = 60_000;
const TRIAL_DURATION_DAYS = 14;
const TRIAL_AI_LIMIT = 30;
const TRIAL_MAX_DEVICES = 1;
const AI_CACHE_TTL_SECONDS = 30 * 24 * 60 * 60;
const REPLACE_DEVICE_WINDOW_MS = 30 * 24 * 60 * 60 * 1000;
const REPLACE_DEVICE_MAX = 2;
const PLAN_LIMITS = {
  trial: { maxDevices: 1, aiLimit: 30 },
  start: { maxDevices: 1, aiLimit: 300 },
  chef: { maxDevices: 3, aiLimit: 1000 },
  catering: { maxDevices: 10, aiLimit: 3000 },
  unlimited: { maxDevices: -1, aiLimit: -1 },
};
const DEFAULT_GEMINI_MODEL = 'gemini-3.5-flash-lite';
const UPSTREAM_BASE = 'https://generativelanguage.googleapis.com';
const DEFAULT_ALLOWED_ORIGINS = ['https://pilot669966-max.github.io'];
const DEFAULT_MAX_BODY_BYTES = 256 * 1024;
const DEFAULT_SYNC_MAX_BODY_BYTES = 2 * 1024 * 1024;
// Фото/PDF передаются inline (base64), поэтому лимит заметно выше текстовых запросов.
const DEFAULT_AI_MAX_BODY_BYTES = 20 * 1024 * 1024;
const DEFAULT_UPSTREAM_TIMEOUT_MS = 25_000;
const SYNC_DELTA_COLLECTIONS = [
  'products',
  'recipes',
  'orders',
  'menu_templates',
  'ingredient_aliases',
];

/** In-memory окно запросов по пользователям (на изолят Worker). */
const rateBuckets = new Map();

/** Разрешённые origin из env.ALLOWED_ORIGINS (через запятую) или значение по умолчанию. */
function allowedOrigins(env) {
  const configured = String(env?.ALLOWED_ORIGINS || '')
    .split(',')
    .map((value) => value.trim())
    .filter(Boolean);
  return configured.length > 0 ? configured : DEFAULT_ALLOWED_ORIGINS;
}

/**
 * CORS-заголовки только для доверенных origin. Запросы без Origin
 * (нативные клиенты Flutter) не получают ACAO, но обрабатываются.
 */
function corsHeaders(request, env) {
  const origin = request.headers.get('Origin');
  if (!origin) return {};
  if (!allowedOrigins(env).includes(origin)) return {};
  return {
    'Access-Control-Allow-Origin': origin,
    'Vary': 'Origin',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Authorization, Content-Type, x-goog-api-key',
  };
}

function maxBodyBytes(env) {
  const parsed = Number.parseInt(env?.MAX_BODY_BYTES || '', 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : DEFAULT_MAX_BODY_BYTES;
}

function syncMaxBodyBytes(env) {
  const parsed = Number.parseInt(env?.SYNC_MAX_BODY_BYTES || '', 10);
  return Number.isFinite(parsed) && parsed > 0
    ? parsed
    : DEFAULT_SYNC_MAX_BODY_BYTES;
}

/** Лимит тела для /ai/generate (по умолчанию 20 МБ: фото/PDF в base64). */
function aiMaxBodyBytes(env) {
  const parsed = Number.parseInt(env?.AI_MAX_BODY_BYTES || '', 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : DEFAULT_AI_MAX_BODY_BYTES;
}

function upstreamTimeoutMs(env) {
  const parsed = Number.parseInt(env?.UPSTREAM_TIMEOUT_MS || '', 10);
  return Number.isFinite(parsed) && parsed > 0
    ? parsed
    : DEFAULT_UPSTREAM_TIMEOUT_MS;
}

function jsonResponse(status, payload, cors = {}, extraHeaders = {}) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...cors,
      ...extraHeaders,
    },
  });
}

function errorResponse(status, message, cors = {}, extraHeaders = {}) {
  return jsonResponse(status, { error: message }, cors, extraHeaders);
}

/** Читает тело запроса с ограничением размера; при превышении возвращает 413. */
async function readLimitedBody(request, env, cors, limitOverride) {
  const limit = limitOverride ?? maxBodyBytes(env);
  const rawLength = request.headers.get('Content-Length');
  if (rawLength) {
    const declared = Number.parseInt(rawLength, 10);
    if (Number.isFinite(declared) && declared > limit) {
      return { response: errorResponse(413, 'Request body too large', cors) };
    }
  }
  const text = await request.text();
  if (new TextEncoder().encode(text).byteLength > limit) {
    return { response: errorResponse(413, 'Request body too large', cors) };
  }
  return { text };
}

/** fetch с таймаутом; бросает ошибку с code='UPSTREAM_TIMEOUT' при превышении. */
async function fetchWithTimeout(url, init, env) {
  const controller = new AbortController();
  const timer = setTimeout(
    () => controller.abort(),
    upstreamTimeoutMs(env),
  );
  try {
    return await fetch(url, { ...init, signal: controller.signal });
  } catch (error) {
    if (controller.signal.aborted) {
      const timeoutError = new Error('Upstream timeout');
      timeoutError.code = 'UPSTREAM_TIMEOUT';
      throw timeoutError;
    }
    throw error;
  } finally {
    clearTimeout(timer);
  }
}

function bearerToken(request) {
  const raw = request.headers.get('Authorization') || '';
  const match = raw.match(/^Bearer\s+(.+)$/i);
  return match ? match[1].trim() : '';
}

/**
 * Проверяет JWT через Supabase /auth/v1/user.
 * Возвращает объект пользователя либо null, если токен недействителен.
 */
async function validateSupabaseToken(token, env) {
  if (!env.SUPABASE_URL || !env.SUPABASE_ANON_KEY) return null;
  const url = `${env.SUPABASE_URL.replace(/\/+$/, '')}/auth/v1/user`;
  try {
    const response = await fetchWithTimeout(
      url,
      {
        method: 'GET',
        headers: {
          Authorization: `Bearer ${token}`,
          apikey: env.SUPABASE_ANON_KEY,
        },
      },
      env,
    );
    if (response.status !== 200) return null;
    const user = await response.json();
    return user && typeof user === 'object' ? user : null;
  } catch (_) {
    return null;
  }
}

/** Проверка лимита по bucket-ключу: true — можно выполнять, false — лимит превышен. */
function checkBucketRateLimit(bucketKey, limit) {
  const now = Date.now();
  const key = String(bucketKey);
  const fresh = (rateBuckets.get(key) || []).filter((ts) => now - ts < RATE_WINDOW_MS);
  if (fresh.length >= limit) {
    rateBuckets.set(key, fresh);
    return false;
  }
  fresh.push(now);
  rateBuckets.set(key, fresh);
  // Периодическая чистка, чтобы Map не рос бесконечно в долгоживущем изоляте.
  if (rateBuckets.size > 1000) {
    for (const [id, stamps] of rateBuckets) {
      if (!stamps.some((ts) => now - ts < RATE_WINDOW_MS)) rateBuckets.delete(id);
    }
  }
  return true;
}

/** Общий лимит запросов (Gemini-маршруты). */
function checkRateLimit(userId, env) {
  const limit = Number.parseInt(env.RATE_LIMIT_PER_MINUTE || '', 10) || DEFAULT_RATE_LIMIT;
  return checkBucketRateLimit(String(userId || 'unknown'), limit);
}

/** Отдельный bucket лимита для /v1/sync, не зависимый от Gemini-лимита. */
function checkSyncRateLimit(userId, env) {
  const limit =
    Number.parseInt(env.SYNC_RATE_LIMIT_PER_MINUTE || '', 10) ||
    DEFAULT_SYNC_RATE_LIMIT;
  return checkBucketRateLimit(`sync:${String(userId || 'unknown')}`, limit);
}

function stripCodeFences(text) {
  const trimmed = String(text || '').trim();
  const fenced = trimmed.match(/^```(?:json)?\s*([\s\S]*?)\s*```$/i);
  return fenced ? fenced[1].trim() : trimmed;
}

/** Превращает ответ Gemini generateContent в текст. */
function extractCandidateText(data) {
  const parts = data?.candidates?.[0]?.content?.parts;
  if (!Array.isArray(parts)) return '';
  return parts
    .map((part) => (typeof part?.text === 'string' ? part.text : ''))
    .join('');
}

/** Вызов generateContent с ключом из env. */
async function callGeminiGenerateContent(env, model, body, cors) {
  const apiKey = env.GEMINI_API_KEY;
  if (!apiKey) {
    return errorResponse(500, 'GEMINI_API_KEY is not configured', cors);
  }
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      `${UPSTREAM_BASE}/v1beta/models/${encodeURIComponent(model)}:generateContent`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': apiKey,
        },
        body: JSON.stringify(body),
      },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return errorResponse(504, 'Gemini API request timed out', cors);
    }
    return errorResponse(502, 'Upstream Gemini API request failed', cors);
  }
  const text = await upstream.text();
  if (!upstream.ok) {
    return new Response(text, {
      status: upstream.status,
      headers: { 'Content-Type': 'application/json; charset=utf-8', ...cors },
    });
  }
  let data;
  try {
    data = JSON.parse(text);
  } catch (_) {
    return errorResponse(502, 'Invalid response from Gemini API', cors);
  }
  return data;
}

function buildNormalizationPrompt(payload) {
  const ingredients = Array.isArray(payload.ingredients) ? payload.ingredients : [];
  const steps = typeof payload.steps === 'string' ? payload.steps.trim() : '';
  return [
    'Ты нормализатор ингредиентов для профессиональной кухни (Беларусь/Россия).',
    'Для каждого входного ингредиента верни каноническое кулинарное название на русском,',
    'количество и единицу измерения. Омонимы (масло, мука, молоко, сливки, сыр) требуют уточнения,',
    'если тип неясен из названия или шагов рецепта.',
    'Верни СТРОГО JSON без пояснений в формате:',
    '{"ingredients":[{"raw_name":"...","canonical_name":"...","amount":0,"unit":"г",',
    '"is_homonym":false,"needs_clarification":false,"candidates":[]}]}',
    'Если canonical_name не определён — null, needs_clarification=true и перечисли варианты в candidates.',
    steps ? `Шаги рецепта для контекста:\n${steps}` : '',
    `Входные ингредиенты:\n${JSON.stringify(ingredients)}`,
  ]
    .filter(Boolean)
    .join('\n');
}

/** Сколько секунд ждать до сброса квоты AI (начало следующего месяца / конец trial). */
function aiQuotaRetryAfter(view, now) {
  if (view.plan === 'trial') {
    const expiresMs = view.expires_at
      ? new Date(view.expires_at).getTime()
      : now.getTime() + 30 * 86400000;
    return Math.max(1, Math.ceil((expiresMs - now.getTime()) / 1000));
  }
  return Math.max(1, Math.ceil((nextUtcMonthStartMs(now) - now.getTime()) / 1000));
}

/**
 * Атомарное (optimistic) списание одного AI-запроса с проверкой активного
 * entitlement и месячного/суммарного лимита. Возвращает `{ entitlement }`
 * либо `{ response }` с ошибкой.
 */
async function consumeAiQuota(env, userId, cors) {
  const now = new Date();
  for (let attempt = 0; attempt < 2; attempt += 1) {
    const fetched = await fetchEntitlementRow(env, cors, userId);
    if (fetched.response) return { response: fetched.response };
    const row = fetched.row;
    const view = buildEntitlementView(row, now);
    if (!row || !view.active) {
      return {
        response: entitlementError(403, 'ENTITLEMENT_REQUIRED', 'Active entitlement is required', cors),
      };
    }
    if (view.ai_limit >= 0 && view.ai_used >= view.ai_limit) {
      return {
        response: entitlementError(
          429,
          'AI_QUOTA_EXCEEDED',
          'AI quota exceeded',
          cors,
          { 'Retry-After': String(aiQuotaRetryAfter(view, now)) },
        ),
      };
    }
    const dbUsed = Number.isFinite(Number(row.ai_used)) ? Number(row.ai_used) : 0;
    const nextUsed = view.ai_used + 1;
    const patchPath =
      `${ENTITLEMENTS_TABLE}?user_id=eq.${encodeURIComponent(userId)}` +
      `&ai_used=eq.${dbUsed}`;
    const patched = await serviceRestFetch(env, cors, patchPath, {
      method: 'PATCH',
      headers: { Prefer: 'return=representation' },
      body: {
        ai_used: nextUsed,
        ai_period_start: view.ai_period_start,
        updated_at: now.toISOString(),
      },
    });
    if (patched.response) return { response: patched.response };
    if (!patched.ok) return { response: entitlementStoreFailure(patched, cors) };
    if (Array.isArray(patched.data) && patched.data.length > 0) {
      return { entitlement: buildEntitlementView(patched.data[0], now) };
    }
  }
  return {
    response: entitlementError(429, 'RATE_LIMITED', 'Concurrent quota update, retry', cors, {
      'Retry-After': '1',
    }),
  };
}

/** Best-effort возврат списанной квоты, если вызов Gemini завершился ошибкой. */
async function refundAiQuota(env, userId) {
  try {
    const res = await serviceRestFetch(
      env,
      {},
      `${ENTITLEMENTS_TABLE}?user_id=eq.${encodeURIComponent(userId)}&select=ai_used&limit=1`,
    );
    if (res.response || !res.ok || !Array.isArray(res.data) || !res.data[0]) return;
    const used = Number(res.data[0].ai_used) || 0;
    if (used <= 0) return;
    await serviceRestFetch(
      env,
      {},
      `${ENTITLEMENTS_TABLE}?user_id=eq.${encodeURIComponent(userId)}&ai_used=eq.${used}`,
      {
        method: 'PATCH',
        headers: { Prefer: 'return=minimal' },
        body: { ai_used: used - 1, updated_at: new Date().toISOString() },
      },
    );
  } catch (_) {
    // Возврат квоты не должен ломать ответ об ошибке Gemini.
  }
}

function cachedJsonResponse(cachedText, cors) {
  return new Response(cachedText, {
    status: 200,
    headers: { 'Content-Type': 'application/json; charset=utf-8', ...cors },
  });
}

async function aiCachePut(env, key, payload) {
  await kvPutText(env, key, JSON.stringify(payload), {
    expirationTtl: AI_CACHE_TTL_SECONDS,
  });
}

/** POST /v1beta/normalize-ingredients — нормализация через Gemini. */
async function handleNormalizeIngredients(request, env, cors, userId) {
  const body = await readLimitedBody(request, env, cors);
  if (body.response) return body.response;
  let payload;
  try {
    payload = JSON.parse(body.text);
  } catch (_) {
    return errorResponse(400, 'Invalid JSON body', cors);
  }
  const input = Array.isArray(payload?.ingredients) ? payload.ingredients : [];
  if (input.length === 0) return jsonResponse(200, { ingredients: [] }, cors);

  const enforce = hasLicensesKv(env);
  let cacheKey = null;
  if (enforce) {
    cacheKey = `aicache:${await sha256Hex(`normalize\n${body.text}`)}`;
    const cached = await kvGetText(env, cacheKey);
    if (cached) return cachedJsonResponse(cached, cors);
    const quota = await consumeAiQuota(env, userId, cors);
    if (quota.response) return quota.response;
  }

  const model = env.GEMINI_MODEL || DEFAULT_GEMINI_MODEL;
  const result = await callGeminiGenerateContent(
    env,
    model,
    {
      contents: [
        {
          role: 'user',
          parts: [{ text: buildNormalizationPrompt(payload) }],
        },
      ],
      generationConfig: {
        temperature: 0.1,
        responseMimeType: 'application/json',
      },
    },
    cors,
  );
  if (result instanceof Response) {
    if (enforce) await refundAiQuota(env, userId);
    return result;
  }

  const text = extractCandidateText(result);
  if (!text.trim()) {
    if (enforce) await refundAiQuota(env, userId);
    return errorResponse(502, 'Empty response from Gemini API', cors);
  }

  let parsed;
  try {
    parsed = JSON.parse(stripCodeFences(text));
  } catch (_) {
    if (enforce) await refundAiQuota(env, userId);
    return errorResponse(502, 'Failed to parse normalization response', cors);
  }
  const normalized = Array.isArray(parsed?.ingredients) ? parsed.ingredients : [];
  const responsePayload = { ingredients: normalized };
  if (enforce) await aiCachePut(env, cacheKey, responsePayload);
  return jsonResponse(200, responsePayload, cors);
}

/**
 * POST /ai/generate — единый генеративный маршрут для клиента приложения.
 * Принимает `{ model, contents, generationConfig, ... }`, вызывает
 * Gemini generateContent с серверным ключом и возвращает `{ text, candidates, model }`.
 */
async function handleAiGenerate(request, env, cors, userId) {
  if (request.method !== 'POST') return errorResponse(405, 'Method not allowed', cors);
  const body = await readLimitedBody(request, env, cors, aiMaxBodyBytes(env));
  if (body.response) return body.response;
  let payload;
  try {
    payload = JSON.parse(body.text);
  } catch (_) {
    return errorResponse(400, 'Invalid JSON body', cors);
  }
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return errorResponse(400, 'Invalid JSON body', cors);
  }
  const requested = typeof payload.model === 'string' ? payload.model.trim() : '';
  const model = /^[a-zA-Z0-9._-]+$/.test(requested)
    ? requested
    : env.GEMINI_MODEL || DEFAULT_GEMINI_MODEL;
  const { model: _ignored, ...rest } = payload;
  if (!Array.isArray(rest.contents) || rest.contents.length === 0) {
    return errorResponse(400, 'contents is required', cors);
  }

  const enforce = hasLicensesKv(env);
  let cacheKey = null;
  if (enforce) {
    cacheKey = `aicache:${await sha256Hex(`generate\n${model}\n${body.text}`)}`;
    const cached = await kvGetText(env, cacheKey);
    if (cached) return cachedJsonResponse(cached, cors);
    const quota = await consumeAiQuota(env, userId, cors);
    if (quota.response) return quota.response;
  }

  const result = await callGeminiGenerateContent(env, model, rest, cors);
  if (result instanceof Response) {
    if (enforce) await refundAiQuota(env, userId);
    return result;
  }
  const text = extractCandidateText(result);
  const responseBody = { ...result, model };
  if (text.trim()) responseBody.text = text;
  if (enforce) await aiCachePut(env, cacheKey, responseBody);
  return jsonResponse(200, responseBody, cors);
}

const SYNC_RPC_MISSING_CODES = new Set(['PGRST202', '42883']);

/** Валидация структуры delta; возвращает текст ошибки или null. */
function validateSyncDelta(delta) {
  if (!delta || typeof delta !== 'object' || Array.isArray(delta)) {
    return 'delta must be an object';
  }
  for (const key of SYNC_DELTA_COLLECTIONS) {
    if (!Object.prototype.hasOwnProperty.call(delta, key)) continue;
    if (!Array.isArray(delta[key])) return `delta.${key} must be an array`;
  }
  if (Object.prototype.hasOwnProperty.call(delta, 'settings')) {
    const settings = delta.settings;
    if (!settings || typeof settings !== 'object' || Array.isArray(settings)) {
      return 'delta.settings must be an object';
    }
  }
  return null;
}

/**
 * Заголовки для запросов к Supabase с service-role ключом.
 * Новые секретные ключи (sb_secret_...) не являются JWT: передача их
 * в Authorization: Bearer даёт 401, поэтому они идут только в apikey.
 * Legacy JWT (eyJ...) и прочие ключи пробрасываются в оба заголовка.
 */
function serviceRoleHeaders(serviceKey) {
  const headers = { apikey: serviceKey };
  if (!serviceKey.startsWith('sb_')) {
    headers.Authorization = `Bearer ${serviceKey}`;
  }
  return headers;
}

/**
 * POST /v1/sync — merge дельты пользователя через RPC public.chef_sync_merge.
 * LWW-merge идемпотентен (RPC с FOR UPDATE), поэтому клиент может безопасно
 * повторять POST после сетевой ошибки или таймаута.
 */
async function handleSyncMerge(request, env, cors, userId) {
  const serviceKey = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) {
    return jsonResponse(
      502,
      {
        error: 'SUPABASE_SERVICE_ROLE_KEY is not configured',
        code: 'WORKER_MISCONFIGURED',
      },
      cors,
    );
  }
  const body = await readLimitedBody(
    request,
    env,
    cors,
    syncMaxBodyBytes(env),
  );
  if (body.response) return body.response;
  let parsed;
  try {
    parsed = JSON.parse(body.text);
  } catch (_) {
    return errorResponse(400, 'Invalid JSON body', cors);
  }
  const delta = parsed?.delta;
  const deltaError = validateSyncDelta(delta);
  if (deltaError) {
    return errorResponse(400, deltaError, cors);
  }
  const url = `${env.SUPABASE_URL.replace(/\/+$/, '')}/rest/v1/rpc/chef_sync_merge`;
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      url,
      {
        method: 'POST',
        headers: {
          ...serviceRoleHeaders(serviceKey),
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ p_user_id: userId, p_delta: delta }),
      },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return errorResponse(504, 'Supabase RPC request timed out', cors);
    }
    return errorResponse(502, 'Supabase RPC request failed', cors);
  }
  const text = await upstream.text();
  if (upstream.ok) {
    return new Response(text, {
      status: upstream.status,
      headers: { 'Content-Type': 'application/json; charset=utf-8', ...cors },
    });
  }
  let errorPayload = null;
  try {
    errorPayload = JSON.parse(text);
  } catch (_) {
    errorPayload = null;
  }
  const rpcCode = String(errorPayload?.code || '');
  const rpcMessage =
    (typeof errorPayload?.message === 'string' && errorPayload.message) ||
    (typeof errorPayload?.error === 'string' && errorPayload.error) ||
    '';
  if (
    upstream.status === 404 ||
    SYNC_RPC_MISSING_CODES.has(rpcCode) ||
    /PGRST202|42883/.test(text)
  ) {
    return jsonResponse(
      502,
      {
        error: 'Supabase RPC chef_sync_merge is missing',
        code: 'SYNC_RPC_MISSING',
      },
      cors,
    );
  }
  if (upstream.status === 401) {
    return jsonResponse(
      502,
      {
        error: 'SUPABASE_SERVICE_ROLE_KEY is rejected by Supabase (401)',
        code: 'WORKER_MISCONFIGURED',
      },
      cors,
    );
  }
  return jsonResponse(
    502,
    { error: rpcMessage || 'Supabase RPC request failed' },
    cors,
  );
}

/** GET /v1/sync — pull-only: текущий payload и cursor (updated_at в ISO-UTC). */
async function handleSyncPull(env, cors, userId) {
  const serviceKey = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) {
    return errorResponse(502, 'SUPABASE_SERVICE_ROLE_KEY is not configured', cors);
  }
  const url =
    `${env.SUPABASE_URL.replace(/\/+$/, '')}/rest/v1/chef_sync_data` +
    `?user_id=eq.${encodeURIComponent(userId)}&select=payload,updated_at`;
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      url,
      {
        method: 'GET',
        headers: serviceRoleHeaders(serviceKey),
      },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return errorResponse(504, 'Supabase request timed out', cors);
    }
    return errorResponse(502, 'Supabase request failed', cors);
  }
  const text = await upstream.text();
  if (!upstream.ok) {
    return new Response(text, {
      status: upstream.status,
      headers: { 'Content-Type': 'application/json; charset=utf-8', ...cors },
    });
  }
  let rows;
  try {
    rows = JSON.parse(text);
  } catch (_) {
    return errorResponse(502, 'Invalid response from Supabase', cors);
  }
  const row = Array.isArray(rows) ? rows[0] : null;
  if (!row) return jsonResponse(200, { payload: {}, cursor: null }, cors);
  const updated = row.updated_at ? new Date(row.updated_at) : null;
  const cursor =
    updated && !Number.isNaN(updated.getTime()) ? updated.toISOString() : null;
  return jsonResponse(200, { payload: row.payload ?? {}, cursor }, cors);
}

/** Проксирование запросов /v1beta/models... в Gemini API. */
async function proxyToGemini(request, env, cors) {
  const incomingUrl = new URL(request.url);
  const targetUrl = new URL(`${UPSTREAM_BASE}${incomingUrl.pathname}${incomingUrl.search}`);

  const headers = new Headers();
  for (const [name, value] of request.headers) {
    const lower = name.toLowerCase();
    if (['host', 'authorization', 'content-length', 'connection'].includes(lower)) continue;
    headers.set(name, value);
  }
  // Если клиент не передал ключ, используем ключ из окружения Worker.
  const hasQueryKey = targetUrl.searchParams.has('key');
  if (!hasQueryKey && !headers.has('x-goog-api-key') && env.GEMINI_API_KEY) {
    headers.set('x-goog-api-key', env.GEMINI_API_KEY);
  }

  const init = { method: request.method, headers };
  if (request.method !== 'GET' && request.method !== 'HEAD') {
    const body = await readLimitedBody(request, env, cors);
    if (body.response) return body.response;
    init.body = body.text;
  }
  try {
    const upstream = await fetchWithTimeout(targetUrl.toString(), init, env);
    const responseHeaders = new Headers(upstream.headers);
    for (const [name, value] of Object.entries(cors)) {
      responseHeaders.set(name, value);
    }
    return new Response(upstream.body, {
      status: upstream.status,
      statusText: upstream.statusText,
      headers: responseHeaders,
    });
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return errorResponse(504, 'Upstream Gemini API request timed out', cors);
    }
    return errorResponse(502, 'Upstream Gemini API request failed', cors);
  }
}

// ---------- Monetization: entitlement, license keys, trial, AI quota ----------

function entitlementError(status, code, message, cors = {}, extraHeaders = {}) {
  return jsonResponse(status, { error: code, message: message || code }, cors, extraHeaders);
}

function hasLicensesKv(env) {
  return Boolean(env?.LICENSES_KV);
}

async function sha256Hex(text) {
  const data = new TextEncoder().encode(String(text));
  const digest = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(digest))
    .map((byte) => byte.toString(16).padStart(2, '0'))
    .join('');
}

async function kvGetText(env, key) {
  const kv = env?.LICENSES_KV;
  if (!kv) return null;
  try {
    return await kv.get(key);
  } catch (_) {
    return null;
  }
}

async function kvPutText(env, key, value, options) {
  const kv = env?.LICENSES_KV;
  if (!kv) return false;
  try {
    await kv.put(key, value, options);
    return true;
  } catch (_) {
    return false;
  }
}

async function serviceRestFetch(env, cors, path, init = {}) {
  const serviceKey = env?.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) {
    return {
      response: jsonResponse(
        502,
        { error: 'SUPABASE_SERVICE_ROLE_KEY is not configured', code: 'WORKER_MISCONFIGURED' },
        cors,
      ),
    };
  }
  const headers = { ...serviceRoleHeaders(serviceKey) };
  if (init.headers) Object.assign(headers, init.headers);
  if (init.body !== undefined) headers['Content-Type'] = 'application/json';
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      `${supabaseBase(env)}/rest/v1/${path}`,
      {
        method: init.method || 'GET',
        headers,
        body: init.body !== undefined ? JSON.stringify(init.body) : undefined,
      },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return {
        response: entitlementError(504, 'UPSTREAM_TIMEOUT', 'Supabase request timed out', cors),
      };
    }
    return {
      response: entitlementError(502, 'SUPABASE_REQUEST_FAILED', 'Supabase request failed', cors),
    };
  }
  const text = await upstream.text();
  return {
    upstream,
    status: upstream.status,
    ok: upstream.ok,
    text,
    data: parseJsonSafe(text),
  };
}

function isEntitlementStoreMissing(res) {
  const code = String(res?.data?.code || '');
  return (
    res?.status === 404 ||
    code === 'PGRST205' ||
    code === '42P01' ||
    /PGRST205|42P01/.test(res?.text || '')
  );
}

function entitlementStoreFailure(res, cors) {
  if (isEntitlementStoreMissing(res)) {
    return jsonResponse(
      502,
      {
        error: 'Supabase entitlement tables are missing',
        code: 'ENTITLEMENT_STORE_MISSING',
      },
      cors,
    );
  }
  if (res.status === 401) {
    return jsonResponse(
      502,
      {
        error: 'SUPABASE_SERVICE_ROLE_KEY is rejected by Supabase (401)',
        code: 'WORKER_MISCONFIGURED',
      },
      cors,
    );
  }
  return entitlementError(502, 'SUPABASE_REQUEST_FAILED', 'Supabase request failed', cors);
}

function isoOrNull(value) {
  if (!value) return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date.toISOString();
}

function utcMonthStartIso(now) {
  return new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1)).toISOString();
}

function nextUtcMonthStartMs(now) {
  return Date.UTC(now.getUTCFullYear(), now.getUTCMonth() + 1, 1);
}

function planLimits(plan) {
  return PLAN_LIMITS[plan] || { maxDevices: 0, aiLimit: 0 };
}

/**
 * Представление entitlement для клиента. Для платных тарифов ai_used
 * сбрасывается при смене календарного месяца (UTC) без записи в БД;
 * запись происходит при следующем списании квоты.
 */
function buildEntitlementView(row, now = new Date()) {
  const checkedAt = now.toISOString();
  const inactive = {
    active: false,
    plan: null,
    expires_at: null,
    source: null,
    max_devices: 0,
    ai_limit: 0,
    ai_used: 0,
    ai_period_start: null,
    checked_at: checkedAt,
  };
  if (!row) return inactive;
  const expiresAt = isoOrNull(row.expires_at);
  const notExpired = !expiresAt || new Date(expiresAt).getTime() > now.getTime();
  if (row.revoked_at || !notExpired) return inactive;

  const limits = planLimits(row.plan);
  const maxDevices = Number.isFinite(Number(row.max_devices))
    ? Number(row.max_devices)
    : limits.maxDevices;
  const aiLimit = Number.isFinite(Number(row.ai_limit))
    ? Number(row.ai_limit)
    : limits.aiLimit;
  let aiPeriodStart = isoOrNull(row.ai_period_start) || now.toISOString();
  let aiUsed = Number.isFinite(Number(row.ai_used)) ? Number(row.ai_used) : 0;
  if (row.plan !== 'trial') {
    const monthStart = utcMonthStartIso(now);
    if (new Date(aiPeriodStart).getTime() < new Date(monthStart).getTime()) {
      aiPeriodStart = monthStart;
      aiUsed = 0;
    }
  }
  return {
    active: true,
    plan: row.plan || null,
    expires_at: expiresAt,
    source: row.source || null,
    max_devices: maxDevices,
    ai_limit: aiLimit,
    ai_used: aiUsed,
    ai_period_start: aiPeriodStart,
    checked_at: checkedAt,
  };
}

async function fetchEntitlementRow(env, cors, userId) {
  const res = await serviceRestFetch(
    env,
    cors,
    `${ENTITLEMENTS_TABLE}?user_id=eq.${encodeURIComponent(userId)}&select=*&limit=1`,
  );
  if (res.response) return { response: res.response };
  if (!res.ok) return { response: entitlementStoreFailure(res, cors) };
  if (!Array.isArray(res.data)) {
    return {
      response: entitlementError(502, 'SUPABASE_REQUEST_FAILED', 'Invalid response from Supabase', cors),
    };
  }
  return { row: res.data[0] || null };
}

async function upsertEntitlementRow(env, cors, body) {
  const res = await serviceRestFetch(env, cors, `${ENTITLEMENTS_TABLE}?on_conflict=user_id`, {
    method: 'POST',
    headers: { Prefer: 'resolution=merge-duplicates,return=representation' },
    body,
  });
  if (res.response) return res;
  if (!res.ok) return { response: entitlementStoreFailure(res, cors) };
  const row = Array.isArray(res.data) ? res.data[0] : null;
  if (row) return { row };
  return fetchEntitlementRow(env, cors, body.user_id);
}

async function ensureActiveEntitlement(env, cors, userId) {
  const fetched = await fetchEntitlementRow(env, cors, userId);
  if (fetched.response) return fetched.response;
  const view = buildEntitlementView(fetched.row);
  if (!view.active) {
    return entitlementError(403, 'ENTITLEMENT_REQUIRED', 'Active entitlement is required', cors);
  }
  return null;
}

function handleGetEntitlement(env, cors, userId) {
  return fetchEntitlementRow(env, cors, userId).then((fetched) => {
    if (fetched.response) return fetched.response;
    return jsonResponse(200, { entitlement: buildEntitlementView(fetched.row) }, cors);
  });
}

async function fetchLicenseRowByHash(env, cors, keyHash) {
  const res = await serviceRestFetch(
    env,
    cors,
    `${LICENSE_KEYS_TABLE}?key_hash=eq.${encodeURIComponent(keyHash)}&select=*&limit=1`,
  );
  if (res.response) return { response: res.response };
  if (!res.ok) return { response: entitlementStoreFailure(res, cors) };
  if (!Array.isArray(res.data)) {
    return {
      response: entitlementError(502, 'SUPABASE_REQUEST_FAILED', 'Invalid response from Supabase', cors),
    };
  }
  return { row: res.data[0] || null };
}

/** POST /v1/entitlement/activate — привязка ключа к user_id + device_id. */
async function handleEntitlementActivate(request, env, cors, userId) {
  const body = await readJsonObject(request, env, cors);
  if (body.response) return body.response;
  const payload = body.payload;
  const licenseKey = typeof payload.license_key === 'string' ? payload.license_key.trim() : '';
  const deviceId =
    typeof payload.device_id === 'string'
      ? payload.device_id.trim()
      : typeof payload.deviceId === 'string'
        ? payload.deviceId.trim()
        : '';
  const deviceName =
    typeof payload.device_name === 'string'
      ? payload.device_name.trim().slice(0, 200)
      : typeof payload.deviceName === 'string'
        ? payload.deviceName.trim().slice(0, 200)
        : '';
  if (!licenseKey || !deviceId) {
    return entitlementError(400, 'INVALID_REQUEST', 'license_key and device_id are required', cors);
  }

  const keyHash = await sha256Hex(licenseKey);
  const found = await fetchLicenseRowByHash(env, cors, keyHash);
  if (found.response) return found.response;
  const row = found.row;
  if (!row) return entitlementError(404, 'LICENSE_NOT_FOUND', 'License key not found', cors);
  if (row.revoked_at) return entitlementError(409, 'LICENSE_REVOKED', 'License key is revoked', cors);

  const now = new Date();
  const nowIso = now.toISOString();
  const rowKeyExpires = isoOrNull(row.expires_at);
  if (rowKeyExpires && new Date(rowKeyExpires).getTime() <= now.getTime()) {
    return entitlementError(410, 'LICENSE_EXPIRED', 'License key has expired', cors);
  }

  const alreadyBound = Boolean(row.bound_user_id);
  if (alreadyBound) {
    if (row.bound_user_id !== userId || row.bound_device_id !== deviceId) {
      return entitlementError(403, 'LICENSE_ALREADY_BOUND', 'License key is bound to another account or device', cors);
    }
  }

  const limits = planLimits(row.plan);
  const maxDevices = limits.maxDevices;
  const aiLimit = limits.aiLimit;

  const devicesResult = await listUserDevices(env, userId, cors);
  if (devicesResult.response) return devicesResult.response;
  const knownDevice = devicesResult.devices.some((item) => item?.device_id === deviceId);
  if (!knownDevice && maxDevices >= 0 && devicesResult.devices.length >= maxDevices) {
    return entitlementError(403, 'DEVICE_LIMIT_EXCEEDED', 'Device limit exceeded', cors);
  }

  let entitlementExpiresAt;
  if (alreadyBound) {
    entitlementExpiresAt =
      isoOrNull(row.activated_expires_at) ?? rowKeyExpires ?? null;
  } else {
    const durationDays = Number.parseInt(row.duration_days, 10);
    if (rowKeyExpires) {
      entitlementExpiresAt = rowKeyExpires;
    } else if (Number.isFinite(durationDays) && durationDays > 0) {
      entitlementExpiresAt = new Date(now.getTime() + durationDays * 86400000).toISOString();
    } else {
      entitlementExpiresAt = null;
    }
    const bindPath =
      `${LICENSE_KEYS_TABLE}?id=eq.${encodeURIComponent(row.id)}&bound_user_id=is.null`;
    const bound = await serviceRestFetch(env, cors, bindPath, {
      method: 'PATCH',
      headers: { Prefer: 'return=representation' },
      body: {
        bound_user_id: userId,
        bound_device_id: deviceId,
        bound_at: nowIso,
        activated_expires_at: entitlementExpiresAt,
      },
    });
    if (bound.response) return bound.response;
    if (!bound.ok) return entitlementStoreFailure(bound, cors);
    if (!Array.isArray(bound.data) || bound.data.length === 0) {
      // Ключ связали параллельно — сверяем фактического владельца.
      const refetched = await fetchLicenseRowByHash(env, cors, keyHash);
      if (refetched.response) return refetched.response;
      const latest = refetched.row;
      if (!latest || latest.bound_user_id !== userId || latest.bound_device_id !== deviceId) {
        return entitlementError(403, 'LICENSE_ALREADY_BOUND', 'License key is bound to another account or device', cors);
      }
      entitlementExpiresAt = isoOrNull(latest.activated_expires_at) ?? entitlementExpiresAt;
    }
  }

  const existing = await fetchEntitlementRow(env, cors, userId);
  if (existing.response) return existing.response;
  const entitlementBody = {
    user_id: userId,
    plan: row.plan,
    source: 'license',
    expires_at: entitlementExpiresAt,
    max_devices: maxDevices,
    ai_limit: aiLimit,
    revoked_at: null,
    updated_at: nowIso,
  };
  // При смене тарифа (в т.ч. trial → платный) счётчик AI начинается заново.
  if (!existing.row || existing.row.plan !== row.plan) {
    entitlementBody.ai_used = 0;
    entitlementBody.ai_period_start = nowIso;
  }
  const upserted = await upsertEntitlementRow(env, cors, entitlementBody);
  if (upserted.response) return upserted.response;

  if (!knownDevice) {
    const insertError = await insertUserDevice(env, userId, deviceId, deviceName, cors);
    if (insertError) return insertError;
  } else {
    await touchUserDevice(env, userId, deviceId);
  }

  return jsonResponse(200, { entitlement: buildEntitlementView(upserted.row, now) }, cors);
}

// ---------- Worker Auth: /auth/register | /auth/login | /auth/refresh | /auth/logout | /auth/replace-device ----------

function supabaseBase(env) {
  return String(env?.SUPABASE_URL || '').replace(/\/+$/, '');
}

function authRateLimit(env) {
  const parsed = Number.parseInt(env?.AUTH_RATE_LIMIT_PER_MINUTE || '', 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : DEFAULT_AUTH_RATE_LIMIT;
}

/** Лимит устройств на пользователя; 0 / 'off' отключает проверку. */
function maxDevicesPerUser(env) {
  const raw = String(env?.MAX_DEVICES_PER_USER ?? '').trim().toLowerCase();
  if (raw === 'off' || raw === '0') return 0;
  const parsed = Number.parseInt(raw, 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : DEFAULT_MAX_DEVICES;
}

async function readJsonObject(request, env, cors) {
  const body = await readLimitedBody(request, env, cors);
  if (body.response) return { response: body.response };
  let payload;
  try {
    payload = JSON.parse(body.text);
  } catch (_) {
    return { response: errorResponse(400, 'Invalid JSON body', cors) };
  }
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return { response: errorResponse(400, 'Invalid JSON body', cors) };
  }
  return { payload };
}

function parseJsonSafe(text) {
  try {
    return JSON.parse(text);
  } catch (_) {
    return null;
  }
}

function isDeviceStoreMissing(status, text, payload) {
  const code = String(payload?.code || '');
  return (
    status === 404 ||
    code === 'PGRST205' ||
    code === '42P01' ||
    /PGRST205|42P01/.test(text || '')
  );
}

function deviceStoreMissingResponse(cors) {
  return jsonResponse(
    502,
    {
      error: 'Supabase table public.user_devices is missing',
      code: 'DEVICE_STORE_MISSING',
    },
    cors,
  );
}

/** Вызов Supabase Auth /auth/v1/token (password или refresh_token grant). */
async function supabaseTokenGrant(env, grantType, body, cors) {
  if (!supabaseBase(env) || !env.SUPABASE_ANON_KEY) {
    return {
      response: jsonResponse(
        502,
        { error: 'Supabase auth is not configured', code: 'WORKER_MISCONFIGURED' },
        cors,
      ),
    };
  }
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      `${supabaseBase(env)}/auth/v1/token?grant_type=${encodeURIComponent(grantType)}`,
      {
        method: 'POST',
        headers: {
          apikey: env.SUPABASE_ANON_KEY,
          Authorization: `Bearer ${env.SUPABASE_ANON_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(body),
      },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return { response: errorResponse(504, 'Supabase auth request timed out', cors) };
    }
    return { response: errorResponse(502, 'Supabase auth request failed', cors) };
  }
  const text = await upstream.text();
  const data = parseJsonSafe(text);
  if (!upstream.ok) {
    if (upstream.status === 400 || upstream.status === 401 || upstream.status === 422) {
      return {
        response:
          grantType === 'refresh_token'
            ? jsonResponse(
                401,
                { error: 'Invalid refresh token', code: 'INVALID_REFRESH_TOKEN' },
                cors,
              )
            : jsonResponse(
                401,
                { error: 'Invalid login credentials', code: 'INVALID_CREDENTIALS' },
                cors,
              ),
      };
    }
    if (upstream.status === 429) {
      return {
        response: errorResponse(429, 'Too many requests', cors, { 'Retry-After': '60' }),
      };
    }
    return { response: errorResponse(502, 'Supabase auth request failed', cors) };
  }
  if (!data || typeof data.access_token !== 'string' || !data.access_token) {
    return { response: errorResponse(502, 'Invalid response from Supabase auth', cors) };
  }
  return { data };
}

/** Best-effort отзыв сессии Supabase, если вход отклонён лимитом устройств. */
async function revokeSupabaseSession(env, accessToken) {
  if (!accessToken || !supabaseBase(env) || !env.SUPABASE_ANON_KEY) return;
  try {
    await fetchWithTimeout(
      `${supabaseBase(env)}/auth/v1/logout`,
      {
        method: 'POST',
        headers: {
          apikey: env.SUPABASE_ANON_KEY,
          Authorization: `Bearer ${accessToken}`,
        },
      },
      env,
    );
  } catch (_) {}
}

function deviceLimitResponse(cors) {
  return jsonResponse(
    403,
    {
      error: 'Device limit exceeded',
      code: 'DEVICE_LIMIT_EXCEEDED',
      message: 'DEVICE_LIMIT_EXCEEDED',
    },
    cors,
  );
}

function sessionPayload(data, deviceId) {
  const payload = {
    access_token: data.access_token,
    token_type: data.token_type || 'bearer',
    refresh_token: data.refresh_token,
    expires_in: data.expires_in,
    expires_at: data.expires_at,
    device_id: deviceId,
  };
  if (data.user && typeof data.user === 'object') {
    payload.user = { id: data.user.id, email: data.user.email };
  }
  if (payload.refresh_token === undefined) delete payload.refresh_token;
  if (payload.expires_in === undefined) delete payload.expires_in;
  if (payload.expires_at === undefined) delete payload.expires_at;
  return payload;
}

/** Список устройств пользователя через service role; возвращает Response при ошибке. */
async function listUserDevices(env, userId, cors) {
  const serviceKey = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) {
    return {
      response: jsonResponse(
        502,
        { error: 'SUPABASE_SERVICE_ROLE_KEY is not configured', code: 'WORKER_MISCONFIGURED' },
        cors,
      ),
    };
  }
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      `${supabaseBase(env)}/rest/v1/${DEVICES_TABLE}` +
        `?user_id=eq.${encodeURIComponent(userId)}&select=device_id`,
      { method: 'GET', headers: serviceRoleHeaders(serviceKey) },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return { response: errorResponse(504, 'Supabase request timed out', cors) };
    }
    return { response: errorResponse(502, 'Supabase request failed', cors) };
  }
  const text = await upstream.text();
  const parsed = parseJsonSafe(text);
  if (!upstream.ok) {
    if (isDeviceStoreMissing(upstream.status, text, parsed)) {
      return { response: deviceStoreMissingResponse(cors) };
    }
    if (upstream.status === 401) {
      return {
        response: jsonResponse(
          502,
          {
            error: 'SUPABASE_SERVICE_ROLE_KEY is rejected by Supabase (401)',
            code: 'WORKER_MISCONFIGURED',
          },
          cors,
        ),
      };
    }
    return { response: errorResponse(502, 'Supabase request failed', cors) };
  }
  if (!Array.isArray(parsed)) {
    return { response: errorResponse(502, 'Invalid response from Supabase', cors) };
  }
  return { devices: parsed };
}

async function touchUserDevice(env, userId, deviceId) {
  const serviceKey = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) return;
  try {
    await fetchWithTimeout(
      `${supabaseBase(env)}/rest/v1/${DEVICES_TABLE}` +
        `?user_id=eq.${encodeURIComponent(userId)}&device_id=eq.${encodeURIComponent(deviceId)}`,
      {
        method: 'PATCH',
        headers: {
          ...serviceRoleHeaders(serviceKey),
          'Content-Type': 'application/json',
          Prefer: 'return=minimal',
        },
        body: JSON.stringify({ last_seen_at: new Date().toISOString() }),
      },
      env,
    );
  } catch (_) {}
}

async function insertUserDevice(env, userId, deviceId, deviceName, cors) {
  const serviceKey = env.SUPABASE_SERVICE_ROLE_KEY;
  let upstream;
  try {
    upstream = await fetchWithTimeout(`${supabaseBase(env)}/rest/v1/${DEVICES_TABLE}`, {
      method: 'POST',
      headers: {
        ...serviceRoleHeaders(serviceKey),
        'Content-Type': 'application/json',
        Prefer: 'return=minimal',
      },
      body: JSON.stringify({
        user_id: userId,
        device_id: deviceId,
        device_name: deviceName || null,
        last_seen_at: new Date().toISOString(),
      }),
    }, env);
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return errorResponse(504, 'Supabase request timed out', cors);
    }
    return errorResponse(502, 'Supabase request failed', cors);
  }
  const text = await upstream.text();
  if (!upstream.ok) {
    const parsed = parseJsonSafe(text);
    if (isDeviceStoreMissing(upstream.status, text, parsed)) {
      return deviceStoreMissingResponse(cors);
    }
    return errorResponse(502, 'Supabase request failed', cors);
  }
  return null;
}

/**
 * Лимит устройств с учётом активного entitlement (если настроен KV).
 * 0 — проверка отключена, -1 — без лимита.
 */
async function effectiveDeviceLimit(env, cors, userId) {
  let limit = maxDevicesPerUser(env);
  if (hasLicensesKv(env)) {
    const fetched = await fetchEntitlementRow(env, cors, userId);
    if (!fetched.response && fetched.row) {
      const view = buildEntitlementView(fetched.row);
      if (view.active && Number.isFinite(view.max_devices)) limit = view.max_devices;
    }
  }
  return limit;
}

/** Вход: устройство уже привязано или есть свободный слот, иначе 403. */
async function authorizeDeviceLogin(env, cors, userId, deviceId, deviceName) {
  const limit = await effectiveDeviceLimit(env, cors, userId);
  if (limit === 0) return null;
  const listed = await listUserDevices(env, userId, cors);
  if (listed.response) return listed.response;
  const known = listed.devices.some((row) => row?.device_id === deviceId);
  if (known) {
    await touchUserDevice(env, userId, deviceId);
    return null;
  }
  if (limit > 0 && listed.devices.length >= limit) return deviceLimitResponse(cors);
  return insertUserDevice(env, userId, deviceId, deviceName, cors);
}

/** Refresh: устройство должно оставаться активным. */
async function verifyActiveDevice(env, cors, userId, deviceId) {
  const limit = maxDevicesPerUser(env);
  if (limit === 0) return null;
  const listed = await listUserDevices(env, userId, cors);
  if (listed.response) return listed.response;
  const known = listed.devices.some((row) => row?.device_id === deviceId);
  if (!known) return deviceLimitResponse(cors);
  await touchUserDevice(env, userId, deviceId);
  return null;
}

async function replaceUserDevice(env, cors, userId, deviceId, deviceName) {
  const limit = maxDevicesPerUser(env);
  if (limit === 0) return null;
  const serviceKey = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!serviceKey) {
    return jsonResponse(
      502,
      { error: 'SUPABASE_SERVICE_ROLE_KEY is not configured', code: 'WORKER_MISCONFIGURED' },
      cors,
    );
  }
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      `${supabaseBase(env)}/rest/v1/${DEVICES_TABLE}?user_id=eq.${encodeURIComponent(userId)}`,
      {
        method: 'DELETE',
        headers: { ...serviceRoleHeaders(serviceKey), Prefer: 'return=minimal' },
      },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return errorResponse(504, 'Supabase request timed out', cors);
    }
    return errorResponse(502, 'Supabase request failed', cors);
  }
  const text = await upstream.text();
  if (!upstream.ok) {
    const parsed = parseJsonSafe(text);
    if (isDeviceStoreMissing(upstream.status, text, parsed)) {
      return deviceStoreMissingResponse(cors);
    }
    return errorResponse(502, 'Supabase request failed', cors);
  }
  return insertUserDevice(env, userId, deviceId, deviceName, cors);
}

function readCredentials(payload) {
  const email = typeof payload.email === 'string' ? payload.email.trim() : '';
  const password = typeof payload.password === 'string' ? payload.password : '';
  const deviceId = typeof payload.deviceId === 'string' ? payload.deviceId.trim() : '';
  const deviceName =
    typeof payload.deviceName === 'string' ? payload.deviceName.trim().slice(0, 200) : '';
  if (!email || !password || !deviceId) return null;
  return { email, password, deviceId, deviceName };
}

/** Регистрация в Supabase Auth через /auth/v1/signup (anon key). */
async function supabaseSignup(env, email, password, cors) {
  if (!supabaseBase(env) || !env.SUPABASE_ANON_KEY) {
    return {
      response: jsonResponse(
        502,
        { error: 'Supabase auth is not configured', code: 'WORKER_MISCONFIGURED' },
        cors,
      ),
    };
  }
  let upstream;
  try {
    upstream = await fetchWithTimeout(
      `${supabaseBase(env)}/auth/v1/signup`,
      {
        method: 'POST',
        headers: {
          apikey: env.SUPABASE_ANON_KEY,
          Authorization: `Bearer ${env.SUPABASE_ANON_KEY}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({ email, password }),
      },
      env,
    );
  } catch (error) {
    if (error?.code === 'UPSTREAM_TIMEOUT') {
      return { response: entitlementError(504, 'UPSTREAM_TIMEOUT', 'Supabase auth request timed out', cors) };
    }
    return { response: entitlementError(502, 'SUPABASE_REQUEST_FAILED', 'Supabase auth request failed', cors) };
  }
  const text = await upstream.text();
  const data = parseJsonSafe(text);
  if (!upstream.ok) {
    if (upstream.status === 429) {
      return {
        response: entitlementError(429, 'RATE_LIMITED', 'Too many requests', cors, { 'Retry-After': '60' }),
      };
    }
    const message =
      (typeof data?.msg === 'string' && data.msg) ||
      (typeof data?.message === 'string' && data.message) ||
      (typeof data?.error_description === 'string' && data.error_description) ||
      '';
    if (upstream.status === 400 || upstream.status === 422) {
      if (/already|registered|exists/i.test(message)) {
        return {
          response: entitlementError(409, 'EMAIL_ALREADY_REGISTERED', message || 'Email already registered', cors),
        };
      }
      return { response: entitlementError(400, 'SIGNUP_FAILED', message || 'Signup failed', cors) };
    }
    return { response: entitlementError(502, 'SUPABASE_REQUEST_FAILED', 'Supabase auth request failed', cors) };
  }
  if (!data || typeof data !== 'object') {
    return { response: entitlementError(502, 'SUPABASE_REQUEST_FAILED', 'Invalid response from Supabase auth', cors) };
  }
  return { data };
}

/** POST /auth/register — создание аккаунта и trial-entitlement (один trial на устройство). */
async function handleAuthRegister(request, env, cors) {
  const body = await readJsonObject(request, env, cors);
  if (body.response) return body.response;
  const payload = body.payload;
  const email = typeof payload.email === 'string' ? payload.email.trim() : '';
  const password = typeof payload.password === 'string' ? payload.password : '';
  const deviceId =
    typeof payload.device_id === 'string'
      ? payload.device_id.trim()
      : typeof payload.deviceId === 'string'
        ? payload.deviceId.trim()
        : '';
  const deviceName =
    typeof payload.device_name === 'string'
      ? payload.device_name.trim().slice(0, 200)
      : typeof payload.deviceName === 'string'
        ? payload.deviceName.trim().slice(0, 200)
        : '';
  if (!email || !password || !deviceId) {
    return entitlementError(400, 'INVALID_REQUEST', 'email, password and device_id are required', cors);
  }
  if (password.length < 6) {
    return entitlementError(400, 'INVALID_REQUEST', 'password must be at least 6 characters', cors);
  }
  if (!hasLicensesKv(env)) {
    return jsonResponse(
      502,
      { error: 'LICENSES_KV is not configured', code: 'WORKER_MISCONFIGURED' },
      cors,
    );
  }

  const trialKey = `trial_used:${deviceId}`;
  const alreadyUsed = await kvGetText(env, trialKey);
  if (alreadyUsed) {
    return entitlementError(409, 'TRIAL_ALREADY_USED', 'Trial already used on this device', cors);
  }

  const signup = await supabaseSignup(env, email, password, cors);
  if (signup.response) return signup.response;
  const data = signup.data;
  const user = data.user && typeof data.user === 'object' ? data.user : data;
  const userId = user?.id;
  if (!userId) {
    return entitlementError(502, 'SIGNUP_FAILED', 'Invalid response from Supabase auth', cors);
  }

  const now = new Date();
  const nowIso = now.toISOString();
  const trialExpiresAt = new Date(now.getTime() + TRIAL_DURATION_DAYS * 86400000).toISOString();
  const created = await upsertEntitlementRow(env, cors, {
    user_id: userId,
    plan: 'trial',
    source: 'trial',
    expires_at: trialExpiresAt,
    max_devices: TRIAL_MAX_DEVICES,
    ai_limit: TRIAL_AI_LIMIT,
    ai_used: 0,
    ai_period_start: nowIso,
    revoked_at: null,
    updated_at: nowIso,
  });
  if (created.response) return created.response;

  const sessionSource =
    data.session && typeof data.session === 'object' ? data.session : data;
  const hasSession =
    typeof sessionSource.access_token === 'string' && sessionSource.access_token.length > 0;
  let session = null;
  if (hasSession) {
    const insertError = await insertUserDevice(env, userId, deviceId, deviceName, cors);
    if (insertError) return insertError;
    const normalizedSession = {
      ...sessionSource,
      user: sessionSource.user || { id: userId, email: user.email || email },
    };
    session = sessionPayload(normalizedSession, deviceId);
  }

  const stored = await kvPutText(env, trialKey, nowIso);
  if (!stored) {
    return entitlementError(502, 'KV_WRITE_FAILED', 'Failed to store trial usage flag', cors);
  }

  return jsonResponse(
    200,
    {
      session,
      requires_email_confirmation: !hasSession,
      entitlement: buildEntitlementView(created.row, now),
    },
    cors,
  );
}

async function handleAuthLogin(request, env, cors) {
  const body = await readJsonObject(request, env, cors);
  if (body.response) return body.response;
  const creds = readCredentials(body.payload);
  if (!creds) return errorResponse(400, 'email, password and deviceId are required', cors);
  const grant = await supabaseTokenGrant(
    env,
    'password',
    { email: creds.email, password: creds.password },
    cors,
  );
  if (grant.response) return grant.response;
  const userId = grant.data.user?.id;
  if (!userId) return errorResponse(502, 'Invalid response from Supabase auth', cors);
  const deviceError = await authorizeDeviceLogin(
    env,
    cors,
    userId,
    creds.deviceId,
    creds.deviceName,
  );
  if (deviceError) {
    if (deviceError.status === 403) {
      await revokeSupabaseSession(env, grant.data.access_token);
    }
    return deviceError;
  }
  return jsonResponse(200, sessionPayload(grant.data, creds.deviceId), cors);
}

async function handleAuthReplaceDevice(request, env, cors) {
  const body = await readJsonObject(request, env, cors);
  if (body.response) return body.response;
  const creds = readCredentials(body.payload);
  if (!creds) return errorResponse(400, 'email, password and deviceId are required', cors);
  const grant = await supabaseTokenGrant(
    env,
    'password',
    { email: creds.email, password: creds.password },
    cors,
  );
  if (grant.response) return grant.response;
  const userId = grant.data.user?.id;
  if (!userId) return errorResponse(502, 'Invalid response from Supabase auth', cors);

  // Не чаще 2 замен устройств за 30 дней на аккаунт (история в KV).
  const nowMs = Date.now();
  const historyKey = `replace_device:${userId}`;
  let replaceHistory = [];
  if (hasLicensesKv(env)) {
    const rawHistory = await kvGetText(env, historyKey);
    const parsedHistory = parseJsonSafe(rawHistory);
    replaceHistory = Array.isArray(parsedHistory)
      ? parsedHistory.filter(
          (ts) => typeof ts === 'number' && nowMs - ts < REPLACE_DEVICE_WINDOW_MS,
        )
      : [];
    if (replaceHistory.length >= REPLACE_DEVICE_MAX) {
      await revokeSupabaseSession(env, grant.data.access_token);
      const oldest = Math.min(...replaceHistory);
      const retryAfterSec = Math.max(
        1,
        Math.ceil((oldest + REPLACE_DEVICE_WINDOW_MS - nowMs) / 1000),
      );
      return entitlementError(
        429,
        'REPLACE_DEVICE_LIMIT',
        'Device replacement limit exceeded',
        cors,
        { 'Retry-After': String(retryAfterSec) },
      );
    }
  }

  const deviceError = await replaceUserDevice(
    env,
    cors,
    userId,
    creds.deviceId,
    creds.deviceName,
  );
  if (deviceError) return deviceError;
  if (hasLicensesKv(env)) {
    replaceHistory.push(nowMs);
    await kvPutText(env, historyKey, JSON.stringify(replaceHistory), {
      expirationTtl: 31 * 24 * 60 * 60,
    });
  }
  return jsonResponse(200, sessionPayload(grant.data, creds.deviceId), cors);
}

async function handleAuthRefresh(request, env, cors) {
  const body = await readJsonObject(request, env, cors);
  if (body.response) return body.response;
  const refreshToken =
    typeof body.payload.refresh_token === 'string' ? body.payload.refresh_token.trim() : '';
  const deviceId =
    typeof body.payload.deviceId === 'string' ? body.payload.deviceId.trim() : '';
  if (!refreshToken) return errorResponse(400, 'refresh_token is required', cors);
  const grant = await supabaseTokenGrant(env, 'refresh_token', { refresh_token: refreshToken }, cors);
  if (grant.response) return grant.response;
  const userId = grant.data.user?.id;
  if (!userId) return errorResponse(502, 'Invalid response from Supabase auth', cors);
  if (maxDevicesPerUser(env) > 0 && !deviceId) {
    await revokeSupabaseSession(env, grant.data.access_token);
    return deviceLimitResponse(cors);
  }
  const deviceError = await verifyActiveDevice(env, cors, userId, deviceId);
  if (deviceError) {
    if (deviceError.status === 403) {
      await revokeSupabaseSession(env, grant.data.access_token);
    }
    return deviceError;
  }
  return jsonResponse(200, sessionPayload(grant.data, deviceId), cors);
}

async function handleAuthLogout(request, env, cors) {
  const token = bearerToken(request);
  if (!token) return errorResponse(401, 'Missing authorization token', cors);
  if (!supabaseBase(env) || !env.SUPABASE_ANON_KEY) {
    return jsonResponse(
      502,
      { error: 'Supabase auth is not configured', code: 'WORKER_MISCONFIGURED' },
      cors,
    );
  }
  try {
    await fetchWithTimeout(
      `${supabaseBase(env)}/auth/v1/logout`,
      {
        method: 'POST',
        headers: {
          apikey: env.SUPABASE_ANON_KEY,
          Authorization: `Bearer ${token}`,
        },
      },
      env,
    );
  } catch (_) {
    // Best-effort: клиент всё равно очищает сессию локально.
  }
  return jsonResponse(200, { ok: true }, cors);
}

async function handleAuthRoute(request, env, cors, pathname) {
  if (request.method !== 'POST') return errorResponse(405, 'Method not allowed', cors);
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  if (!checkBucketRateLimit(`auth:${ip}`, authRateLimit(env))) {
    return errorResponse(429, 'Too many requests', cors, { 'Retry-After': '60' });
  }
  if (pathname === '/auth/register') return handleAuthRegister(request, env, cors);
  if (pathname === '/auth/login') return handleAuthLogin(request, env, cors);
  if (pathname === '/auth/refresh') return handleAuthRefresh(request, env, cors);
  if (pathname === '/auth/logout') return handleAuthLogout(request, env, cors);
  if (pathname === '/auth/replace-device') return handleAuthReplaceDevice(request, env, cors);
  return errorResponse(404, 'Not found', cors);
}

// ---------- Account deletion: POST /v1/account/delete ----------

function accountDeleteFailed(cors) {
  return jsonResponse(
    502,
    { error: 'Failed to delete account data', code: 'ACCOUNT_DELETE_FAILED' },
    cors,
  );
}

function serviceRoleRejected(cors) {
  return jsonResponse(
    502,
    {
      error: 'SUPABASE_SERVICE_ROLE_KEY is rejected by Supabase (401)',
      code: 'WORKER_MISCONFIGURED',
    },
    cors,
  );
}

function isHttpUrl(value) {
  try {
    const parsed = new URL(value);
    return parsed.protocol === 'https:' || parsed.protocol === 'http:';
  } catch (_) {
    return false;
  }
}

/**
 * POST /v1/account/delete — необратимое удаление аккаунта.
 * userId берётся только из проверенного JWT; пароль подтверждается отдельным
 * password grant, затем данные очищаются service-role запросами и удаляется
 * пользователь Supabase Auth. При ошибке очистки Auth-пользователь остаётся,
 * чтобы повтор был безопасен.
 */
async function handleAccountDelete(request, env, cors, user) {
  const body = await readLimitedBody(request, env, cors);
  if (body.response) return body.response;
  let payload;
  try {
    payload = JSON.parse(body.text);
  } catch (_) {
    return entitlementError(400, 'INVALID_REQUEST', 'Invalid JSON body', cors);
  }
  if (!payload || typeof payload !== 'object' || Array.isArray(payload)) {
    return entitlementError(400, 'INVALID_REQUEST', 'Invalid JSON body', cors);
  }
  const password = typeof payload.password === 'string' ? payload.password : '';
  if (payload.confirm !== 'DELETE' || !password.trim()) {
    return entitlementError(
      400,
      'INVALID_REQUEST',
      'confirm must be "DELETE" and password is required',
      cors,
    );
  }

  const userId = user?.id || user?.sub;
  const email = typeof user?.email === 'string' ? user.email.trim() : '';
  if (!userId || !email) {
    return entitlementError(400, 'INVALID_REQUEST', 'Account email is required', cors);
  }

  // Подтверждение пароля текущей сессией Supabase; сессия сразу отзывается.
  const grant = await supabaseTokenGrant(env, 'password', { email, password }, cors);
  if (grant.response) return grant.response;
  await revokeSupabaseSession(env, grant.data?.access_token);

  const serviceKey =
    typeof env?.SUPABASE_SERVICE_ROLE_KEY === 'string'
      ? env.SUPABASE_SERVICE_ROLE_KEY.trim()
      : '';
  const base = supabaseBase(env);
  if (!serviceKey || !isHttpUrl(base)) {
    return jsonResponse(
      502,
      { error: 'Supabase service configuration is missing or invalid', code: 'WORKER_MISCONFIGURED' },
      cors,
    );
  }

  const uid = encodeURIComponent(userId);
  const cleanupSteps = [
    {
      method: 'PATCH',
      path: `${LICENSE_KEYS_TABLE}?bound_user_id=eq.${uid}`,
      body: { bound_user_id: null, bound_device_id: null },
    },
    {
      method: 'DELETE',
      path: `chef_sync_data?user_id=eq.${uid}`,
    },
    {
      method: 'DELETE',
      path: `${DEVICES_TABLE}?user_id=eq.${uid}`,
    },
    {
      method: 'DELETE',
      path: `${ENTITLEMENTS_TABLE}?user_id=eq.${uid}`,
    },
  ];

  for (const step of cleanupSteps) {
    const headers = { ...serviceRoleHeaders(serviceKey), Prefer: 'return=minimal' };
    if (step.body !== undefined) headers['Content-Type'] = 'application/json';
    let upstream;
    try {
      upstream = await fetchWithTimeout(
        `${base}/rest/v1/${step.path}`,
        {
          method: step.method,
          headers,
          body: step.body !== undefined ? JSON.stringify(step.body) : undefined,
        },
        env,
      );
    } catch (_) {
      return accountDeleteFailed(cors);
    }
    if (upstream.status === 404) continue;
    if (!upstream.ok) {
      if (upstream.status === 401) return serviceRoleRejected(cors);
      return accountDeleteFailed(cors);
    }
  }

  let adminDelete;
  try {
    adminDelete = await fetchWithTimeout(
      `${base}/auth/v1/admin/users/${uid}`,
      { method: 'DELETE', headers: serviceRoleHeaders(serviceKey) },
      env,
    );
  } catch (_) {
    return accountDeleteFailed(cors);
  }
  if (adminDelete.status !== 200 && adminDelete.status !== 204 && adminDelete.status !== 404) {
    if (adminDelete.status === 401) return serviceRoleRejected(cors);
    return accountDeleteFailed(cors);
  }

  // Best-effort: сбрасываем только историю замен устройств. trial_used:* и
  // aicache:* не привязаны к аккаунту и сохраняются.
  if (hasLicensesKv(env)) {
    try {
      await env.LICENSES_KV.delete(`replace_device:${userId}`);
    } catch (_) {}
  }

  return jsonResponse(200, { ok: true }, cors);
}

export default {
  async fetch(request, env) {
    const cors = corsHeaders(request, env);
    const { pathname } = new URL(request.url);

    if (request.method === 'OPTIONS') {
      const origin = request.headers.get('Origin');
      if (origin && !allowedOrigins(env).includes(origin)) {
        return errorResponse(403, 'Origin not allowed');
      }
      return new Response(null, { status: 204, headers: cors });
    }

    // Auth-маршруты вызываются до входа в аккаунт и не требуют JWT.
    if (pathname.startsWith('/auth/')) {
      return handleAuthRoute(request, env, cors, pathname);
    }

    const token = bearerToken(request);
    if (!token) {
      return errorResponse(401, 'Missing authorization token', cors);
    }

    // Без SUPABASE_URL/ANON_KEY невозможна проверка JWT, но для удаления
    // аккаунта по контракту это ошибка конфигурации Worker, а не 401.
    if (pathname === '/v1/account/delete' &&
        (!isHttpUrl(supabaseBase(env)) || !env.SUPABASE_ANON_KEY)) {
      return jsonResponse(
        502,
        { error: 'Supabase URL is missing or invalid', code: 'WORKER_MISCONFIGURED' },
        cors,
      );
    }

    const user = await validateSupabaseToken(token, env);
    if (!user) {
      return errorResponse(401, 'Invalid or expired token', cors);
    }

    const userId = user.id || user.sub;
    // /v1/sync использует отдельный bucket лимита, чтобы не конкурировать с Gemini.
    const isSync = pathname === '/v1/sync';
    const allowed = isSync
      ? checkSyncRateLimit(userId, env)
      : checkRateLimit(userId, env);
    if (!allowed) {
      return errorResponse(429, 'Too many requests', cors, { 'Retry-After': '60' });
    }

    if (pathname === '/v1/account/delete') {
      if (request.method !== 'POST') return errorResponse(405, 'Method not allowed', cors);
      return handleAccountDelete(request, env, cors, user);
    }
    if (pathname === '/v1/entitlement') {
      if (request.method !== 'GET') return errorResponse(405, 'Method not allowed', cors);
      return handleGetEntitlement(env, cors, userId);
    }
    if (pathname === '/v1/entitlement/activate') {
      if (request.method !== 'POST') return errorResponse(405, 'Method not allowed', cors);
      return handleEntitlementActivate(request, env, cors, userId);
    }
    if (pathname === '/ai/generate') {
      return handleAiGenerate(request, env, cors, userId);
    }
    if (pathname === '/v1beta/normalize-ingredients') {
      if (request.method !== 'POST') return errorResponse(405, 'Method not allowed', cors);
      return handleNormalizeIngredients(request, env, cors, userId);
    }
    if (pathname === '/v1beta/models' || pathname.startsWith('/v1beta/models/')) {
      return proxyToGemini(request, env, cors);
    }
    if (pathname === '/v1/sync') {
      if (request.method === 'GET') return handleSyncPull(env, cors, userId);
      if (request.method === 'POST') return handleSyncMerge(request, env, cors, userId);
      return errorResponse(405, 'Method not allowed', cors);
    }
    if (pathname === '/health' || pathname === '/') {
      return jsonResponse(200, { ok: true, user_id: userId }, cors);
    }
    return errorResponse(404, 'Not found', cors);
  },
};
