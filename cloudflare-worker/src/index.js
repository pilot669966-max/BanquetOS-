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
const RATE_WINDOW_MS = 60_000;
const DEFAULT_GEMINI_MODEL = 'gemini-2.5-flash';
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

/** POST /v1beta/normalize-ingredients — нормализация через Gemini. */
async function handleNormalizeIngredients(request, env, cors) {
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
  if (result instanceof Response) return result;

  const text = extractCandidateText(result);
  if (!text.trim()) return errorResponse(502, 'Empty response from Gemini API', cors);

  let parsed;
  try {
    parsed = JSON.parse(stripCodeFences(text));
  } catch (_) {
    return errorResponse(502, 'Failed to parse normalization response', cors);
  }
  const normalized = Array.isArray(parsed?.ingredients) ? parsed.ingredients : [];
  return jsonResponse(200, { ingredients: normalized }, cors);
}

/**
 * POST /ai/generate — единый генеративный маршрут для клиента приложения.
 * Принимает `{ model, contents, generationConfig, ... }`, вызывает
 * Gemini generateContent с серверным ключом и возвращает `{ text, candidates, model }`.
 */
async function handleAiGenerate(request, env, cors) {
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
  const result = await callGeminiGenerateContent(env, model, rest, cors);
  if (result instanceof Response) return result;
  const text = extractCandidateText(result);
  const responseBody = { ...result, model };
  if (text.trim()) responseBody.text = text;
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

// ---------- Worker Auth: /auth/login | /auth/refresh | /auth/logout | /auth/replace-device ----------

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

/** Вход: устройство уже привязано или есть свободный слот, иначе 403. */
async function authorizeDeviceLogin(env, cors, userId, deviceId, deviceName) {
  const limit = maxDevicesPerUser(env);
  if (limit === 0) return null;
  const listed = await listUserDevices(env, userId, cors);
  if (listed.response) return listed.response;
  const known = listed.devices.some((row) => row?.device_id === deviceId);
  if (known) {
    await touchUserDevice(env, userId, deviceId);
    return null;
  }
  if (listed.devices.length >= limit) return deviceLimitResponse(cors);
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
  const deviceError = await replaceUserDevice(
    env,
    cors,
    userId,
    creds.deviceId,
    creds.deviceName,
  );
  if (deviceError) return deviceError;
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
  if (pathname === '/auth/login') return handleAuthLogin(request, env, cors);
  if (pathname === '/auth/refresh') return handleAuthRefresh(request, env, cors);
  if (pathname === '/auth/logout') return handleAuthLogout(request, env, cors);
  if (pathname === '/auth/replace-device') return handleAuthReplaceDevice(request, env, cors);
  return errorResponse(404, 'Not found', cors);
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

    if (pathname === '/ai/generate') {
      return handleAiGenerate(request, env, cors);
    }
    if (pathname === '/v1beta/normalize-ingredients') {
      if (request.method !== 'POST') return errorResponse(405, 'Method not allowed', cors);
      return handleNormalizeIngredients(request, env, cors);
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
