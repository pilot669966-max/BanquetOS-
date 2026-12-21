# Gemini Proxy Worker (BanquetOS)

Защищённый прокси к Gemini API для приложения BanquetOS.

## Что проверяется

- Все запросы кроме `OPTIONS` обязаны иметь `Authorization: Bearer <Supabase JWT>`.
  - Нет заголовка/пустой токен → `401 {"error":"Missing authorization token"}`.
  - Токен не прошёл `GET ${SUPABASE_URL}/auth/v1/user` → `401 {"error":"Invalid or expired token"}`.
- Rate-limit по `user.id`: по умолчанию 30 запросов/минуту, при превышении → `429`.

## Переменные окружения

| Переменная | Обязательна | Назначение |
| --- | --- | --- |
| `SUPABASE_URL` | да | URL проекта Supabase, например `https://xxxx.supabase.co` |
| `SUPABASE_ANON_KEY` | да | anon-ключ Supabase для запроса `/auth/v1/user` |
| `GEMINI_API_KEY` | да | ключ Gemini API для `/v1beta/normalize-ingredients` |
| `GEMINI_MODEL` | нет | модель нормализации (по умолчанию `gemini-2.5-flash`) |
| `RATE_LIMIT_PER_MINUTE` | нет | лимит на пользователя в минуту (по умолчанию `30`) |

## Деплой

```powershell
cd cloudflare-worker
npm install -g wrangler   # если ещё не установлен
wrangler login
wrangler secret put SUPABASE_URL
wrangler secret put SUPABASE_ANON_KEY
wrangler secret put GEMINI_API_KEY
wrangler deploy
```

Клиентские запросы (`lib/services/gemini_service.dart`) должны передавать
`Authorization: Bearer <accessToken>` для `/v1beta/models...` и
`/v1beta/normalize-ingredients`. Для генерации клиент также передаёт
`x-goog-api-key`; если он не передан, Worker использует `GEMINI_API_KEY`.
