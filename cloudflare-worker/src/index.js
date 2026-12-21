/**
 * Cloudflare Worker — защищённый прокси к Gemini API для BanquetOS.
 *
 * Обязанности:
 *  1. Все запросы кроме OPTIONS должны содержать Authorization: Bearer <Supabase JWT>.
 *  2. JWT проверяется через Supabase Auth: GET ${SUPABASE_URL}/auth/v1/user.
 *  3. Простой rate-limit по user.id (RATE_LIMIT_PER_MINUTE, по умолчанию 30/мин).
 *  4. Проксирование /v1beta/models... в Google Generative Language API.
 *  5. POST /v1beta/normalize-ingredients — LLM-нормализация ингредиентов.
 */

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
  'Access-Control-Allow-Headers': 'Authorization, Content-Type, x-goog-api-key',
};

const DEFAULT_RATE_LIMIT = 30;
const RATE_WINDOW_MS = 60_000;
const DEFAULT_GEMINI_MODEL = 'gemini-2.5-flash';
const UPSTREAM_BASE = 'https://generativelanguage.googleapis.com';

/** In-memory окно запросов по пользователям (на изолят Worker). */
const rateBuckets = new Map();

function jsonResponse(status, payload, extraHeaders = {}) {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      ...CORS_HEADERS,
      ...extraHeaders,
    },
  });
}

function errorResponse(status, message, extraHeaders = {}) {
  return jsonResponse(status, { error: message }, extraHeaders);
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
    const response = await fetch(url, {
      method: 'GET',
      headers: {
        Authorization: `Bearer ${token}`,
        apikey: env.SUPABASE_ANON_KEY,
      },
    });
    if (response.status !== 200) return null;
    const user = await response.json();
    return user && typeof user === 'object' ? user : null;
  } catch (_) {
    return null;
  }
}

/** Проверка лимита запросов: true — можно выполнять, false — лимит превышен. */
function checkRateLimit(userId, env) {
  const limit = Number.parseInt(env.RATE_LIMIT_PER_MINUTE || '', 10) || DEFAULT_RATE_LIMIT;
  const now = Date.now();
  const key = String(userId || 'unknown');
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
async function callGeminiGenerateContent(env, model, body) {
  const apiKey = env.GEMINI_API_KEY;
  if (!apiKey) {
    return jsonResponse(500, { error: 'GEMINI_API_KEY is not configured' });
  }
  const upstream = await fetch(
    `${UPSTREAM_BASE}/v1beta/models/${encodeURIComponent(model)}:generateContent`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': apiKey,
      },
      body: JSON.stringify(body),
    },
  );
  const text = await upstream.text();
  if (!upstream.ok) {
    return new Response(text, {
      status: upstream.status,
      headers: { 'Content-Type': 'application/json; charset=utf-8', ...CORS_HEADERS },
    });
  }
  let data;
  try {
    data = JSON.parse(text);
  } catch (_) {
    return errorResponse(502, 'Invalid response from Gemini API');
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
async function handleNormalizeIngredients(request, env) {
  let payload;
  try {
    payload = await request.json();
  } catch (_) {
    return errorResponse(400, 'Invalid JSON body');
  }
  const input = Array.isArray(payload?.ingredients) ? payload.ingredients : [];
  if (input.length === 0) return jsonResponse(200, { ingredients: [] });

  const model = env.GEMINI_MODEL || DEFAULT_GEMINI_MODEL;
  const result = await callGeminiGenerateContent(env, model, {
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
  });
  if (result instanceof Response) return result;

  const text = extractCandidateText(result);
  if (!text.trim()) return errorResponse(502, 'Empty response from Gemini API');

  let parsed;
  try {
    parsed = JSON.parse(stripCodeFences(text));
  } catch (_) {
    return errorResponse(502, 'Failed to parse normalization response');
  }
  const normalized = Array.isArray(parsed?.ingredients) ? parsed.ingredients : [];
  return jsonResponse(200, { ingredients: normalized });
}

/** Проксирование запросов /v1beta/models... в Gemini API. */
async function proxyToGemini(request, env) {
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
    init.body = await request.text();
  }
  try {
    const upstream = await fetch(targetUrl.toString(), init);
    const responseHeaders = new Headers(upstream.headers);
    for (const [name, value] of Object.entries(CORS_HEADERS)) {
      responseHeaders.set(name, value);
    }
    return new Response(upstream.body, {
      status: upstream.status,
      statusText: upstream.statusText,
      headers: responseHeaders,
    });
  } catch (_) {
    return errorResponse(502, 'Upstream Gemini API request failed');
  }
}

export default {
  async fetch(request, env) {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const token = bearerToken(request);
    if (!token) {
      return errorResponse(401, 'Missing authorization token');
    }

    const user = await validateSupabaseToken(token, env);
    if (!user) {
      return errorResponse(401, 'Invalid or expired token');
    }

    const userId = user.id || user.sub;
    if (!checkRateLimit(userId, env)) {
      return errorResponse(429, 'Too many requests', { 'Retry-After': '60' });
    }

    const { pathname } = new URL(request.url);
    if (pathname === '/v1beta/normalize-ingredients') {
      if (request.method !== 'POST') return errorResponse(405, 'Method not allowed');
      return handleNormalizeIngredients(request, env);
    }
    if (pathname === '/v1beta/models' || pathname.startsWith('/v1beta/models/')) {
      return proxyToGemini(request, env);
    }
    if (pathname === '/health' || pathname === '/') {
      return jsonResponse(200, { ok: true, user_id: userId });
    }
    return errorResponse(404, 'Not found');
  },
};
