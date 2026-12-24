# Production-конфигурация BanquetOS

Чек-лист и контракт production-конфигурации: Supabase, Cloudflare Worker,
дисциплина `.env` и проверка перед релизом. Детальные инструкции — в
[`SUPABASE_AUTH_SETUP.md`](SUPABASE_AUTH_SETUP.md),
[`SUPABASE_SYNC_SETUP.md`](SUPABASE_SYNC_SETUP.md) и
[`../cloudflare-worker/README.md`](../cloudflare-worker/README.md).

Публичные адреса:
- Cloudflare Worker: `https://banquetos.pilot669966.workers.dev`
- GitHub Pages (страницы Auth): `https://pilot669966-max.github.io/BanquetOS-/`

## 1. Контракт `.env` и приоритет источников

В `.env` и в `--dart-define` допускаются **только публичные** значения:

| Переменная | Обязательна | Назначение |
|---|---|---|
| `SUPABASE_URL` | да | URL проекта Supabase (`https://<project-ref>.supabase.co`) |
| `SUPABASE_ANON_KEY` | да | публичный `anon`-ключ Supabase (`Project Settings → API`) |
| `WORKER_URL` | нет | базовый URL Cloudflare Worker (по умолчанию `https://banquetos.pilot669966.workers.dev`) |
| `SYNC_WORKER_URL` | нет | legacy-алиас `WORKER_URL`; используется, только если `WORKER_URL` не задан |

**Запрещено** хранить в `.env`, `--dart-define`, `assets` и мобильном
приложении: `GEMINI_API_KEY`, `SUPABASE_SERVICE_ROLE_KEY`, пароли/токены
Supabase, любые другие серверные секреты. Они задаются только как
Cloudflare Worker Secret (`wrangler secret put ...`).

`SUPABASE_ANON_KEY` не является секретом: это публичный идентификатор проекта,
который передаётся в заголовке `apikey`. Доступ к данным защищают RLS-политики
Supabase (`authenticated` + `auth.uid() = user_id`) и проверка JWT в Worker.

### Приоритет источников в `KeysService`

`lib/services/keys_service.dart` (пустые значения и пробелы игнорируются,
URL нормализуется: добавляется `https://`, убираются завершающие `/`):

- `SUPABASE_URL`, `SUPABASE_ANON_KEY`:
  `flutter_secure_storage` → `--dart-define` → `.env`.
- `WORKER_URL`:
  `flutter_secure_storage` (`sync_worker_url`) → `--dart-define WORKER_URL` →
  `.env WORKER_URL` → `--dart-define SYNC_WORKER_URL` →
  `.env SYNC_WORKER_URL` → значение по умолчанию
  `https://banquetos.pilot669966.workers.dev`.

`--dart-define` имеет приоритет над `.env`, поэтому `.env` не переопределяет
значения, переданные при сборке.

### Решение по `.env` в assets (осознанно)

`.env` **осознанно включён** в `flutter.assets` (`pubspec.yaml`), чтобы
собранный APK мог использовать runtime-конфигурацию (`main.dart` загружает
`dotenv.load(fileName: '.env')`). Это допустимо только при жёстком соблюдении
контракта:

- в `.env` находятся исключительно публичные значения из таблицы выше;
- `.env` извлекается из APK, поэтому не считается хранилищем секретов;
- безопасность обеспечивается RLS в Supabase и проверкой JWT/секретами на
  стороне Cloudflare Worker.

Если требуется полностью отказаться от `.env` в APK, это отдельное решение:
нужно убрать `.env` из `flutter.assets` и передавать `SUPABASE_URL`,
`SUPABASE_ANON_KEY`, `WORKER_URL` только через `--dart-define` (плюс
предусмотреть сборку без файла `.env`). Без такого согласования действует
текущий контракт.

### Дисциплина репозитория

- `.gitignore` игнорирует `.env` и `.env.*`, исключения — `.env.example` и
  `.env.sample`.
- `.env` — локальный файл, в git не добавляется и не коммитится.
- В репозитории (tracked-файлах) нет реальных ключей/секретов.
- Проверка:
  - `git check-ignore -v .env` — должен показать правило из `.gitignore`;
  - `git ls-files -- .env` — пусто;
  - `git ls-files -- '*.env*'` — только `.env.example` (и `.env.sample`, если есть);
  - `git grep -n -I -E "AIza[0-9A-Za-z_-]{20,}|eyJhbGciOi"` — совпадений быть не должно.

## 2. Supabase (production checklist)

> Проверка production-состояния Supabase невозможна без доступа к проекту (SQL/консоль). Ниже отмечено только то, что подтверждается репозиторием; остальные пункты нужно пройти в Supabase Dashboard/SQL Editor.

- [x] Проект Supabase создан; из **Project Settings → API** взяты `Project URL`
      и ключ **publishable (public)**. — production-проект `alugefsieqciabtbcmdo`
      (`https://alugefsieqciabtbcmdo.supabase.co`), локальный `.env` содержит
      непустые `SUPABASE_URL` и `SUPABASE_ANON_KEY` (`sb_publishable_...`);
      legacy JWT-ключи (`anon`/`service_role`) отключены 23.12.2026, Worker
      использует `sb_secret_...`.
- [x] **Authentication → Sign In / Providers → Email**: включён провайдер Email с
      методом Password и **Confirm email = ON**. — проверено 23.12.2026 через `POST /auth/v1/signup`: ответ 200 без `access_token`, `email_verified=false`, `confirmation_sent_at` заполнен; вход до подтверждения возвращает `400 email_not_confirmed`.
- [ ] **Authentication → URL Configuration**:
      - Site URL: `https://pilot669966-max.github.io/BanquetOS-/confirm.html`;
      - Redirect URLs:
        `https://pilot669966-max.github.io/BanquetOS-/confirm.html`,
        `https://pilot669966-max.github.io/BanquetOS-/reset-password.html`
        (допустимо добавить `https://pilot669966-max.github.io/BanquetOS-/`).
      — требуется проверка в Dashboard.
- [x] Публичные юридические страницы GitHub Pages
      `https://pilot669966-max.github.io/BanquetOS-/privacy-policy.html` и
      `https://pilot669966-max.github.io/BanquetOS-/terms.html` открываются без
      авторизации (HTTP 200). — проверено 23.12.2026.
- [x] **Authentication → Emails → SMTP**: подключён custom SMTP Resend
      (`smtp.resend.com:465`, user `resend`, sender name `BanquetOS`,
      admin/sender `onboarding@resend.dev`, `rate_limit_email_sent=30`).
      Восстановление пароля `POST /auth/v1/recover` для
      `pilot669966@gmail.com` возвращает `200`, письмо «Reset your password»
      доставлено (Resend message id `01a2a49d-b9e7-78a9-9cc1-ae8aefa7b0ae`,
      статус `delivered`, 23.12.2026 20:35:30Z).
      **Ограничение песочницы Resend:** домен не верифицирован, отправитель
      `onboarding@resend.dev` доставляет письма только на email владельца
      аккаунта Resend (`pilot669966@gmail.com`). Для отправки на произвольные
      адреса нужно верифицировать домен в Resend и обновить sender в Supabase
      Auth; до этого регистрация/сброс пароля для сторонних email работать не
      будут.
      **Решение 24.12.2026 (вариант A — пилот):** ограничение песочницы Resend
      принято осознанно на время пилота; домен не покупаем. Письма
      подтверждения/сброса доставляются только на `pilot669966@gmail.com`;
      аккаунты сторонних пользователей заводятся вручную. Перед публичной
      продажей нужно вернуться к варианту B (верифицированный домен в Resend +
      обновление sender в Supabase Auth).
- [ ] **Authentication → Emails → Templates**: после подключения custom SMTP
      доступно редактирование шаблонов; сейчас используются стандартные
      шаблоны Supabase (Confirm signup / Reset password) со ссылкой
      `{{ .ConfirmationURL }}`, ведущей на Redirect URL из раздела выше.
      Русские тексты шаблонов — отдельная задача. Срок жизни ссылки
      подтверждения 24 часа, ссылки сброса — не короче 1 часа; минимальная
      длина пароля не больше 6 символов — проверить в **Sign In / Providers →
      Email** (или Sessions/Settings).
- [x] `docs/reset-password.html` (блок `<script>`) содержит публичные
      `SUPABASE_URL` и `SUPABASE_ANON_KEY` того же проекта (совпадают с локальным `.env`); `service_role` там не используется.
      - Замечание: `docs/confirm.html` не содержит `SUPABASE_URL`/`SUPABASE_ANON_KEY` (проверить, что это ожидаемо для его логики).
- [x] **RLS на таблице `public.chef_sync_data`**: RLS включён
      (`relrowsecurity = true`), активна политика `owner full access` для роли
      `authenticated` с `using (auth.uid() = user_id)` и
      `with check (auth.uid() = user_id)`, политик для `anon`/`public` нет,
      `grant select, insert, update, delete ... to authenticated` выполнен,
      уникальный индекс на `user_id` создан. — проверено 23.12.2026: обнаружена и удалена лишняя политика `Allow all access` (роль `public`, `true/true`); осталась только `owner full access`. Через REST с publishable-ключом без токена: `GET` → `200 []`, `POST` → `401 42501` (RLS).
- [x] **Таблица устройств `public.user_devices` для Worker-auth**: применён
      `docs/supabase_auth_devices.sql` (таблица, уникальные индексы, RLS,
      доступ только для `service_role`). Используется Worker для лимита
      устройств (`MAX_DEVICES_PER_USER`) и `replace-device`. — проверено 23.12.2026: таблица существует, `anon`/publishable получают `42501`, `sb_secret_`-ключ читает/пишет через REST.
- [x] **RPC `public.chef_sync_merge`**: применён `docs/supabase_sync_merge.sql`
      (функция `SECURITY DEFINER`), `execute` отозван у
      `public, anon, authenticated` и выдан только `service_role`. — проверено 23.12.2026: `prosecdef = true`, `proacl = postgres=X/postgres, service_role=X/postgres`.
- [x] Проверочные SQL-запросы из `docs/SUPABASE_SYNC_SETUP.md` (разделы 1 и
      «Серверный merge») выполняются и дают ожидаемый результат. — проверено 23.12.2026 в SQL Editor: `RLS = true` у `chef_sync_data` и `user_devices`, уникальный индекс `chef_sync_data_user_id_key`, политика только `owner full access`.
- [x] В production-сборке приложения и на страницах GitHub Pages не
      используется `service_role` — в `docs/reset-password.html` и `docs/confirm.html` не найден; в `lib/` и `.env` — не найден (в `.env` только 3 публичных ключа).
- [ ] **Резервное копирование Supabase настроено и проверено**: ежедневные бэкапы
      в **Database → Backups**, вторая копия вне провайдера, учебное
      восстановление в тестовый проект (проверка `chef_sync_data` и RPC
      `chef_sync_merge`). Инструкция и чек-лист — в
      [`BACKUP_SETUP.md`](BACKUP_SETUP.md). — требуется проверка в Dashboard.

## 3. Cloudflare Worker (production checklist)

Секреты Worker (задаются только через `wrangler secret put`, не в
`wrangler.toml`, не в `.env`, не в git):

- [x] `SUPABASE_URL` — URL production-проекта Supabase. — проверено 23.12.2026 через `wrangler secret list`.
- [x] `SUPABASE_ANON_KEY` — anon-ключ того же проекта (для проверки JWT через
      `GET /auth/v1/user`). — проверено 23.12.2026 через `wrangler secret list`.
- [x] `SUPABASE_SERVICE_ROLE_KEY` — service-role ключ для `/v1/sync` и RPC
      `chef_sync_merge` (в приложение не передаётся). — проверено 23.12.2026 через `wrangler secret list` (используется `sb_secret_...`).
- [x] `GEMINI_API_KEY` — ключ Gemini API для `/v1beta/normalize-ingredients`
      (на клиент не передаётся). — проверено 23.12.2026 через `wrangler secret list`.

Необязательные переменные (`[vars]` в `cloudflare-worker/wrangler.toml` или
`wrangler secret put` для чувствительных к раскрытию значений):

| Переменная | По умолчанию | Назначение |
|---|---|---|
| `ALLOWED_ORIGINS` | `https://pilot669966-max.github.io` | разрешённые Origin через запятую (CORS); при смене домена GitHub Pages/добавлении веб-клиента обновить |
| `RATE_LIMIT_PER_MINUTE` | `30` | лимит Gemini-маршрутов (и `/health`) на `user.id` в минуту |
| `SYNC_RATE_LIMIT_PER_MINUTE` | `60` | отдельный лимит `/v1/sync` на `user.id` в минуту |
| `AUTH_RATE_LIMIT_PER_MINUTE` | `30` | лимит `/auth/*` на IP/маршрут в минуту |
| `MAX_DEVICES_PER_USER` | `1` | максимум активных устройств на пользователя; `off`/`0` отключает проверку (временная механика до решения M0) |
| `GEMINI_MODEL` | `gemini-3.5-flash-lite` | модель нормализации ингредиентов |
| `MAX_BODY_BYTES` | `262144` (256 КБ) | лимит тела прочих запросов |
| `SYNC_MAX_BODY_BYTES` | `2097152` (2 МБ) | лимит тела `POST /v1/sync` |
| `UPSTREAM_TIMEOUT_MS` | `25000` | таймаут запросов к upstream, мс |

- [x] `ALLOWED_ORIGINS` соответствует реальным origin клиентов. Запросы без
      `Origin` (нативные Flutter-клиенты) не получают CORS-заголовков, но
      обрабатываются; `OPTIONS` с чужим `Origin` получает `403`. — проверено 23.12.2026: `wrangler.toml`/код Worker задают `https://pilot669966-max.github.io` по умолчанию.
- [ ] Переменные заданы в production-окружении и не попадают в клиентскую
      сборку. — требуется проверка.
- [x] `wrangler deploy` выполнен после изменения секретов/переменных. — 23.12.2026 задеплоена актуальная версия Worker; `SUPABASE_SERVICE_ROLE_KEY` переустановлен корректным `sb_secret_...` (передаётся только в `apikey`).
- [x] Worker-auth (`POST /auth/login`, `/auth/refresh`, `/auth/logout`, `/auth/replace-device`) проверен на production: логин/обновление токена/выход, лимит устройств `DEVICE_LIMIT_EXCEEDED` (403) при `MAX_DEVICES_PER_USER=1`, замена устройства через `replace-device`. — проверено 23.12.2026 на `https://banquetos.pilot669966.workers.dev`.
- [ ] Rate limits проверены: превышение возвращает `429` с `Retry-After: 60`
      (лимиты хранятся в памяти изолята Worker — это приблизительный, а не
      глобальный счётчик). — требуется проверка с токеном.

### Health-check

Маршруты `GET /health` и `GET /` возвращают `200 {"ok":true,"user_id":"..."}`
только при валидном `Authorization: Bearer <Supabase JWT>`; без токена или с
просроченным токеном — `401`. Отдельного публичного health-эндпоинта без
авторизации нет.

```powershell
# Доступность Worker без токена: ожидается 401 (не 5xx, не таймаут)
curl.exe -sS -o NUL -w "%{http_code}`n" https://banquetos.pilot669966.workers.dev/health

# Полная проверка с токеном вошедшего пользователя: ожидается 200 {"ok":true,...}
curl.exe -sS -H "Authorization: Bearer <ACCESS_TOKEN>" https://banquetos.pilot669966.workers.dev/health
```

- [x] Health-check возвращает `401` без токена и `200` с токеном.
  - **Фактически 23.12.2026:** после передеплоя `GET /health` без токена возвращает `401 {"error":"Missing authorization token"}`, с валидным Supabase access token — `200 {"ok":true,"user_id":"..."}`.
- [x] Аутентифицированные запросы `/v1/sync` (GET/POST) и
      `/v1beta/normalize-ingredients` выполняются успешно (или возвращают
      ожидаемую ошибку конфигурации, если ключ Gemini не нужен на этом
      окружении). — `GET /v1/sync` → `200 {"payload":{},"cursor":null}`, `POST /v1/sync` с пустой дельтой → `200` (`applied: 0`); `/v1beta/normalize-ingredients` с реальным Gemini-ключом не проверялся.

## 4. Сборка и релиз

- [x] Версия `1.0.6+6` зафиксирована в `pubspec.yaml`; изменения закоммичены (`c18a7d2`, затем `c46e0d6`) и запушены в `origin/master`; тег `v1.0.6` перенесён на `c46e0d6` и запушен 23.12.2026.
- [x] GitHub Actions для `c46e0d6`: `CI` (analyze + test на Linux) — `success`; `Build and Release APK` по тегу `v1.0.6` — `success`, релиз `v1.0.6` опубликован с 3 split-APK (`arm64-v8a`, `armeabi-v7a`, `x86_64`). Причина прошлых падений — отсутствие `.env` в checkout (он в `.gitignore`, но объявлен в `flutter.assets`); в оба workflow добавлен шаг создания placeholder `.env`.
- [x] Публичные значения переданы в сборку: `--dart-define=SUPABASE_URL=...`,
      `--dart-define=SUPABASE_ANON_KEY=...` (опционально
      `--dart-define=WORKER_URL=...`); в GitHub Actions это
      `.github/workflows/release-apk.yml`.
- [x] `.env` не коммитится (`.gitignore:2`, `git ls-files -- .env` пуст); в репозитории только `.env.example` с публичными плейсхолдерами.
- [x] В собранном APK нет `GEMINI_API_KEY` и `SUPABASE_SERVICE_ROLE_KEY`
      (в локальном `.env` только `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `WORKER_URL`; секретов в tracked-файлах не найдено). — проверено 23.12.2026 на `app-arm64-v8a-release.apk` из релиза `v1.0.6`: `.env`-asset пустой, в `libapp.so` есть publishable-ключ `sb_publishable_...` и `WORKER_URL`, нет `sb_secret_*`, legacy JWT anon/service_role и Gemini-ключей.

## 5. Известные замечания (передать при релизе)

- `lib/main.dart` содержит устаревший комментарий «.env ... в APK не входит»,
  тогда как `pubspec.yaml` включает `.env` в `assets`; фактическое поведение —
  `.env` попадает в APK, поэтому в нём допустимы только публичные значения.
- `.github/workflows/ci.yml` и `release-apk.yml` создают пустой placeholder `.env` перед `flutter pub get`, т.к. `.env` объявлен в `flutter.assets`; в release-сборку попадает пустой `.env`, а параметры передаются через `--dart-define`. В релизе `v1.0.6` подтверждён publishable-ключ `sb_publishable_...`.
- Rate-limit Worker хранится в памяти изолята, поэтому лимит приблизительный
  и не гарантирует строгий глобальный порог.
- `docs/confirm.html` не содержит `SUPABASE_URL`/`SUPABASE_ANON_KEY`, в отличие от `docs/reset-password.html` — подтвердить, что это соответствует логике страницы подтверждения.
