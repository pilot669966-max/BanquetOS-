# BanquetOS

Flutter-приложение для поваров и организаторов банкетов: учёт продуктов, рецептов,
технологических карт, банкетов, заказов, смет, закупок и подготовительных списков,
AI-помощник, сканеры и облачная синхронизация.

## Возможности

- **Продукты и рецепты** — каталог продуктов, рецептуры и техкарты.
- **Банкеты и меню** — планирование банкетов, шаблоны меню, расчёт на количество гостей.
- **Заказы и сметы** — оформление заказов, быстрый калькулятор сметы, расходы и закупки.
- **Импорт** — добавление заказа из текста, фото (OCR) и Excel-файлов.
- **AI-помощник** — генерация идей и текстов через Cloudflare Worker (Google Gemini).
- **Сканеры и списки** — сканирование штрихкодов, список закупок и подготовки.
- **Аккаунт и синхронизация** — Supabase Auth, синхронизация данных между устройствами,
  ограничение числа активных устройств.

## Стек

- Flutter/Dart, `StatefulWidget` и `ValueNotifier` (без сторонних стейт-менеджеров)
- `hive`, `shared_preferences`, `flutter_secure_storage` — локальное хранение и секреты
- `pdf`, `excel`, `image_picker`, `file_picker`, `share_plus` — экспорт, импорт и обмен файлами
- Supabase Auth + RLS/RPC — аккаунты и синхронизация
- Cloudflare Worker — прокси к Gemini, авторизация и синхронизация

## Настройка окружения

1. Скопируйте `.env.example` в `.env` и заполните публичные значения:
   - `SUPABASE_URL`, `SUPABASE_ANON_KEY` — из настроек проекта Supabase;
   - `WORKER_URL` — адрес Cloudflare Worker (legacy-алиас `SYNC_WORKER_URL`).
2. Секреты (`GEMINI_API_KEY`, `SUPABASE_SERVICE_ROLE_KEY`) задаются только в
   Cloudflare Worker Secret и не хранятся в приложении и `.env`.
3. Подробные инструкции:
   - [`docs/SUPABASE_AUTH_SETUP.md`](docs/SUPABASE_AUTH_SETUP.md) — Supabase Auth и redirect URLs;
   - [`docs/SUPABASE_SYNC_SETUP.md`](docs/SUPABASE_SYNC_SETUP.md) — схема синхронизации и RLS;
   - [`cloudflare-worker/README.md`](cloudflare-worker/README.md) — развёртывание Worker.

## Сборка

```powershell
flutter pub get
flutter analyze --no-pub
flutter test
```

Релизная сборка выполняется скриптом `build_release.ps1` (AAB и split-APK) с
передачей версии из `pubspec.yaml`. Требования к подписи и release-конфигурации
описаны в `docs/PRODUCTION_CONFIG.md` и `docs/NATIVE_RELEASE_CHECKLIST.md`.

## Документация

- [`PLAN.md`](PLAN.md) — текущий план работ перед продажей.
- [`docs/`](docs/) — настройка Supabase, юридические страницы и чек-листы релиза.

## Поддержка

Вопросы и сообщения об ошибках — через раздел «О приложении» в приложении
или по контакту, указанному в настройках.
