STATUS: IN_PROGRESS
# План: защита Worker JWT, офлайн-шрифты и защищённая релизная сборка

## Ветвь A. Защита Cloudflare Worker и авторизация запросов из Flutter
- [ ] A1. Создать `cloudflare-worker/src/index.js`, `cloudflare-worker/wrangler.toml`, `cloudflare-worker/README.md`: обязательный `Authorization: Bearer <JWT>` для всех запросов кроме `OPTIONS`; пустой/отсутствующий токен → `401 {"error":"Missing authorization token"}`, невалидный → `401 {"error":"Invalid or expired token"}`; проверка через Supabase `GET /auth/v1/user`; rate-limit по `user.id` (30/мин) → `429`; проксирование Gemini и нормализации ингредиентов; env `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `GEMINI_API_KEY`.
- [ ] A2. `lib/services/gemini_service.dart`: перед запросами к Worker брать `AuthService.instance.accessToken` (при необходимости обновлять через `ensureFreshAccessToken()`); при отсутствии сессии не отправлять запрос и бросать `GeminiException('Требуется авторизация для использования ИИ-функций')`; добавить `Authorization: Bearer <token>` во все запросы к Worker (`_resolveModels`, `_ask`, `normalizeIngredients`).
- [ ] A3. Проверить `flutter analyze --no-pub` по затронутым файлам и поведение Worker (401 без/с невалидным JWT, 200 с валидным).

## Ветвь B. Локальные офлайн-шрифты GolosText и JetBrainsMono
- [ ] B1. Скачать `GolosText.ttf` и `JetBrainsMono.ttf` из `google/fonts` в `assets/fonts/`; зарегистрировать семейства `GolosText` и `JetBrainsMono` в `pubspec.yaml`. Roboto оставить для PDF (используется в `lib/utils/*_pdf.dart`).
- [ ] B2. Заменить `GoogleFonts.*` в `lib/theme/app_theme.dart` и `lib/theme/app_text_styles.dart` на локальные `fontFamily` с сохранением `FontFeature.tabularFigures()`; убрать зависимость `google_fonts` из `pubspec.yaml` и обновить lock через `flutter pub get`.
- [ ] B3. Проверить `flutter analyze --no-pub` по затронутым файлам.

## Ветвь C. Защищённая релизная сборка
- [ ] C1. `android/app/build.gradle.kts`: для release включить `isMinifyEnabled = true`, `isShrinkResources = true`, подключить `proguard-rules.pro`; создать `android/app/proguard-rules.pro` с правилами для JSON/Hive/PDF/ML Kit и сетевых моделей.
- [ ] C2. `.gitignore`: добавить `symbols/`; создать `build_release.ps1` со сборкой `--release --split-per-abi --obfuscate --split-debug-info=build/app/outputs/symbols`; обновить `.github/workflows/release-apk.yml` на обфускацию и split-per-abi.
- [ ] C3. Собрать релизный APK и проверить отсутствие локальных путей разработчика в бинарнике.

## Ветвь D. Интеграция и проверка
- [ ] D1. `flutter pub get`, `flutter analyze --no-pub`, профильные тесты.
- [ ] D2. Проверить критерии приёмки и закрыть план (`STATUS: COMPLETED`).
