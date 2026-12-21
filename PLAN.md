STATUS: COMPLETED

# План: регистрация с подтверждением email (Confirm email = ON)

## Цель
Перевести регистрацию в приложении на режим Supabase **Confirm email = ON**:
- после регистрации пользователь получает письмо со ссылкой подтверждения и входит только после подтверждения email;
- страница-заглушка после подтверждения размещается на GitHub Pages;
- приложение понятно объясняет, что нужно проверить почту, позволяет отправить письмо повторно и корректно сообщает об ошибке входа до подтверждения;
- сброс пароля и deep-link остаются вне рамок этого плана.

## Решения
- Supabase: провайдер Email + Password включён, **Confirm email = ON**, встроенный SMTP (на время теста; учесть лимиты писем в час).
- `Site URL` и `Redirect URLs`: `https://pilot669966-max.github.io/BanquetOS-/confirm.html` (заглушка из `docs/confirm.html`).
- Заглушка: один статический HTML-файл в стиле приложения, без внешних зависимостей и скриптов.
- В приложении: постоянный блок «Проверьте почту» после регистрации, кнопка «Отправить письмо ещё раз», понятная ошибка при входе до подтверждения, нейтральный текст для уже зарегистрированного email, быстрый переход на «Вход».
- Сброс пароля («Забыли пароль?») и deep-link — позже, отдельной задачей.

## Ограничения
- Новые пакеты не подключать, `pubspec.yaml` не менять.
- Состояние только через `StatefulWidget` / `ValueNotifier` / `ListenableBuilder`.
- Правки точечные, без переписывания несвязанных частей файлов.
- Сетевые запросы Supabase — с существующим таймаутом `6s` (`AuthService.networkTimeout`).
- Токены, пароли, email и ключи не логировать (`print` / `debugPrint`).
- `test/widget_test.dart` не менять; он должен оставаться зелёным.
- `lib/services/sync_service.dart` не менять.
- В git пушить только относящиеся к задаче файлы; не коммитить чужие изменения из рабочего дерева.

## Контракт

### Модели (`lib/models/auth_models.dart`)
- `AuthResult`: добавить поле `emailConfirmationRequired` (bool, по умолчанию `false`); `AuthResult.ok([message, emailConfirmationRequired])` или именованный параметр — при `signUp` без `access_token` выставлять `true`.
- Остальные модели (`AuthAccessState`, `AuthStatus`) не меняются.

### `AuthService` (`lib/services/auth_service.dart`)
- `signIn`: при `400/401` разбирать тело ответа; если `error_code == 'email_not_confirmed'` или `message` содержит `Email not confirmed` → `AuthResult.fail('Подтвердите email по ссылке из письма, затем войдите.')`. Для остальных `400/401` оставить «Неверный email или пароль.».
- `signUp`: при `2xx` без `access_token` возвращать `AuthResult.ok('Регистрация выполнена — подтвердите email по ссылке', emailConfirmationRequired: true)` (сессию не сохранять). `422` оставить «Такой email уже зарегистрирован».
- Новый метод `Future<AuthResult> resendConfirmation(String email)`:
  - проверка конфигурации Supabase (тот же текст ошибки, что в `signIn`/`signUp`);
  - `POST {url}/auth/v1/resend` с `_headers(key)` и телом `{"type":"signup","email":email}`;
  - `2xx` → `AuthResult.ok('Письмо отправлено повторно')`;
  - `429` → понятное сообщение о слишком частой отправке;
  - прочие ошибки → `_httpError(response)`; сеть/таймаут → `_networkError(e)`.
- Таймаут 6 с, отсутствие логирования секретов и остальная логика сессии/триала/refresh не меняются.

### UI (`lib/screens/auth/auth_screen.dart`)
- Состояние `_pendingEmail` (email, ожидающий подтверждения).
- После `signUp` с `emailConfirmationRequired == true`: показывать постоянный блок вместо исчезающего SnackBar:
  - заголовок «Подтвердите email»;
  - текст «Мы отправили письмо на `<email>`. Перейдите по ссылке из письма, затем вернитесь в приложение и войдите.»;
  - нейтральная строка «Если адрес новый — проверьте почту. Если вы уже регистрировались — войдите.»;
  - кнопка «Отправить письмо ещё раз» (вызывает `resendConfirmation`, блокируется на время запроса, результат — SnackBar);
  - действие «Перейти ко входу» (переключает сегмент на `Вход`, сбрасывает `_pendingEmail`, сохраняет введённый email).
- При обычном успешном входе/регистрации с сессией поведение прежнее (`pop()`/SnackBar).
- Валидация email и пароля ≥ 6, показ/скрытие пароля и офлайн-подсказка сохраняются.

## Этап 0 — Настройка Supabase Dashboard (вручную)

- [x] [S-1] `Authentication → Providers → Email`: провайдер включён, **Confirm email = ON**.
- [x] [S-2] `Authentication → URL Configuration`: `Site URL` = `https://pilot669966-max.github.io/BanquetOS-/confirm.html`, `Redirect URLs` = этот же URL (допустимо добавить корень `https://pilot669966-max.github.io/BanquetOS-/`).
- [x] [S-3] `Authentication → Email Templates → Confirm signup`: русский текст «Подтвердите email, затем вернитесь в приложение ChefBook и войдите по email и паролю».
- [x] [S-4] `Authentication → Settings`: срок жизни ссылки подтверждения 24 ч (`86400` с), минимальная длина пароля ≤ 6.
- [x] [S-5] Почта: встроенный SMTP Supabase; учесть лимит писем в час, проверять «Спам». Свой SMTP — позже.

## Этап 1 — Заглушка и GitHub Pages

Разрешённые файлы:
- `docs/confirm.html` (новый)

- [x] [G-1] Создать `docs/confirm.html` — статическая страница в стиле приложения: заголовок «Email подтверждён», текст «Вернитесь в приложение ChefBook и войдите по email и паролю», без внешних зависимостей и скриптов.
- [x] [G-2] Закоммитить и запушить только `docs/confirm.html` в `main`.
- [x] [G-3] Включить GitHub Pages из папки `/docs` (Settings → Pages или `gh api`), дождаться публикации и проверить, что `https://pilot669966-max.github.io/BanquetOS-/confirm.html` открывается.

## Этап 2 — Код приложения

### Ветвь A — модели, AuthService, тесты сервиса

Разрешённые файлы:
- `lib/models/auth_models.dart`
- `lib/services/auth_service.dart`
- `test/auth_service_test.dart`

- [x] [A-1] `lib/models/auth_models.dart` — добавить `emailConfirmationRequired` в `AuthResult` (по умолчанию `false`), обновить конструкторы/`ok`/`fail` без изменения существующего API.
- [x] [A-2] `lib/services/auth_service.dart` — `signIn` различает `email_not_confirmed`; `signUp` без `access_token` выставляет `emailConfirmationRequired: true`; добавить `resendConfirmation(email)` (`POST /auth/v1/resend`, таймаут 6 с, обработка 2xx/429/сеть/нет конфигурации).
- [x] [A-3] `test/auth_service_test.dart` — добавить тесты:
  - `signIn` с `error_code: email_not_confirmed` → сообщение про подтверждение email;
  - `signIn` с неверными данными (`invalid_credentials`) → «Неверный email или пароль.»;
  - `signUp` без `access_token` → `emailConfirmationRequired == true`, сессия не сохранена;
  - `resendConfirmation`: успех (метод POST, путь `/auth/v1/resend`, тело `type: signup` и `email`), 429, сеть/таймаут, отсутствие конфигурации Supabase.
  - Готово: `flutter analyze --no-pub lib/models/auth_models.dart lib/services/auth_service.dart test/auth_service_test.dart`.

### Ветвь B — экран входа/регистрации и UI-тесты

Разрешённые файлы:
- `lib/screens/auth/auth_screen.dart`
- `test/auth_gate_test.dart`

- [x] [B-1] `lib/screens/auth/auth_screen.dart` — постоянный блок ожидания подтверждения email после регистрации (`_pendingEmail`), кнопка «Отправить письмо ещё раз» с блокировкой на время запроса, действие «Перейти ко входу», нейтральный текст для занятого email; поведение успешного входа с сессией и валидацию сохранить.
- [x] [B-2] `test/auth_gate_test.dart` — добавить виджет-тесты `AuthScreen`:
  - регистрация без сессии показывает постоянный блок «Подтвердите email» и email пользователя (не только SnackBar);
  - нажатие «Отправить письмо ещё раз» вызывает `resendConfirmation`;
  - «Перейти ко входу» переключает на режим входа и убирает блок ожидания;
  - при ошибке входа до подтверждения показывается сообщение про подтверждение email.
  - Готово: `flutter analyze --no-pub lib/screens/auth/auth_screen.dart test/auth_gate_test.dart`.

### Ветвь C — документация

Разрешённые файлы:
- `docs/SUPABASE_AUTH_SETUP.md`

- [x] [C-1] `docs/SUPABASE_AUTH_SETUP.md` — актуализировать под Confirm email = ON: настройка провайдера и Confirm email, Site URL/Redirect URLs с заглушкой GitHub Pages, русский шаблон письма, срок ссылки 24 ч, лимиты встроенного SMTP, сценарий регистрации → письмо → подтверждение в браузере → вход в приложении, кнопка повторной отправки, ошибка входа до подтверждения.

## Этап 3 — Интеграция и проверка

Разрешённые файлы (только точечные исправления несостыковок):
- `PLAN.md`
- `lib/models/auth_models.dart`, `lib/services/auth_service.dart`, `lib/screens/auth/auth_screen.dart`
- `test/auth_service_test.dart`, `test/auth_gate_test.dart`
- `docs/SUPABASE_AUTH_SETUP.md`, `docs/confirm.html`

Запрещено менять: `pubspec.yaml`, `lib/services/sync_service.dart`, `test/widget_test.dart`.

- [x] [I-1] `flutter analyze --fatal-infos --no-pub` — 0 ошибок, 0 предупреждений, 0 инфо.
- [x] [I-2] `flutter test --reporter expanded` — все тесты зелёные, включая `test/widget_test.dart`.
- [x] [I-3] Пересобрать release-APK (`flutter build apk --release`) и установить на ALT LX1 (`flutter install --release -d <device>`).
- [x] [I-4] Ручной сценарий на телефоне: регистрация нового email → письмо → вход до подтверждения (понятная ошибка) → клик по ссылке (открывается заглушка GitHub Pages) → вход в приложении → статус «Вход выполнен» → перезапуск без сети («Офлайн-сессия») → выход.
- [x] [I-5] Отметить выполненные пункты `- [x]` и после успешных проверок заменить первую строку на `STATUS: COMPLETED`.

## Критерии приёмки
- Supabase настроен на Confirm email = ON, Site URL/Redirect URLs указывают на рабочую заглушку `https://pilot669966-max.github.io/BanquetOS-/confirm.html`, письмо подтверждения на русском.
- После регистрации приложение показывает постоянный блок «Подтвердите email» с кнопкой повторной отправки и переходом ко входу; сессия не создаётся до подтверждения.
- Вход до подтверждения показывает сообщение «Подтвердите email по ссылке из письма, затем войдите.», а не «Неверный email или пароль».
- После подтверждения и входа сессия сохраняется, работают офлайн-сессия, refresh, триал и анти-чит как раньше.
- `flutter analyze --fatal-infos --no-pub` и `flutter test --reporter expanded` проходят без ошибок; release-APK установлен на телефон.

## Вне рамок (позже)
- Deep-link/App Links для автоматического возврата в приложение после подтверждения email.
- Сброс пароля «Забыли пароль?» внутри приложения.
- Свой SMTP для реальных рассылок.
