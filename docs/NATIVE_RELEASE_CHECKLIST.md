# Ручной чек-лист native-настроек Android/iOS (R5)

**Статус:** заполнен по фактическому состоянию репозитория (23.12.2026); пункты, требующие сборки/устройства/аккаунтов магазинов, оставлены `[ ]` с пояснениями.  
**Область:** ручная проверка native-файлов перед релизом BanquetOS.  
**Дата проверки:** 23.12.2026.

> **Важно:** в рамках ветви R5 файлы `android/**` и `ios/**` не изменялись. По явному разрешению пользователя 23.12.2026 внесены исправления в `ios/Runner/Info.plist`, иконки Android/iOS (через `flutter_launcher_icons`), `pubspec.yaml` и индекс git (`android/chef_book_android.iml`). Остальные нативные файлы не менялись.

## Исходные данные из репозитория

- `pubspec.yaml`: имя пакета `chef_book`, описание содержит продукт **BanquetOS**, версия **`1.0.6+6`**.
- `pubspec.yaml`: `flutter_launcher_icons` включает Android (`ic_launcher`) и **iOS** (`ios: true`, `remove_alpha_ios: true`); иконки перегенерированы 23.12.2026 (`dart run flutter_launcher_icons`). `min_sdk_android: 21` относится к генерации иконок, а не к фактическому `minSdk` проекта.
- `pubspec.yaml`: в `assets` включён файл `.env`; фактически там только публичные значения (`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `WORKER_URL`).
- `build_release.ps1`: проверяет окружение, `flutter analyze --no-pub`, тесты, `.env` и наличие signing config; собирает **AAB** (`flutter build appbundle --release`) и **split-per-abi APK** (`flutter build apk --release --split-per-abi`) с `--obfuscate --split-debug-info=build/app/outputs/symbols/`. Версия и build парсятся из `pubspec.yaml` и передаются как `--dart-define=APP_VERSION` и `--dart-define=APP_BUILD_NUMBER`.
- `.github/workflows/release-apk.yml`: сборка по тегу `v*` (тег `v1.0.6` перенесён на `c46e0d6` и запушен 23.12.2026) или вручную (`workflow_dispatch`); проверяет секреты, передаёт `--dart-define` версии/`SUPABASE_*`; `.github/workflows/ci.yml` — analyze + test. Оба workflow создают placeholder `.env` (файл в `.gitignore`, но объявлен в `flutter.assets`). Результат 23.12.2026: `CI` — `success`; `Build and Release APK` по `v1.0.6` — `success`, релиз опубликован с 3 split-APK.
- `.env.example`: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `WORKER_URL`, `SYNC_WORKER_URL`; `GEMINI_API_KEY` в приложение не попадает.

## Как отмечать

- `[x]` — проверено и соответствует (источник указан в примечании).
- Оставить `[ ]` и записать замечание в раздел «Итог», если не соответствует или требует решения/действия пользователя.
- Пункт можно пометить `N/A`, если iOS-релиз или соответствующая функция не планируется; укажите это письменно.

---

## 1. Идентификаторы и название приложения

- [x] **Android applicationId** проверен в Gradle-конфигурации и **не содержит** `com.example.*` / `example`.
  - Фактическое значение: `by.chefbook.chef_book` (`android/app/build.gradle.kts:68`)
  - Совпадает с namespace/пакетом приложения: `[x] да  [ ] нет` (`namespace = "by.chefbook.chef_book"`, `MainActivity.kt` в том же пакете)
- [x] **Android display name** (`android:label` / строковые ресурсы) соответствует продукту **BanquetOS**.
  - Фактическое значение: `BanquetOS` (`android/app/src/main/AndroidManifest.xml:4`)
- [x] **iOS Bundle Identifier** (`PRODUCT_BUNDLE_IDENTIFIER`) проверен и **не содержит** `example`.
  - Фактическое значение: `by.chefbook.chefBook` (`ios/Runner.xcodeproj/project.pbxproj`); тесты — `by.chefbook.chefBook.RunnerTests`
  - Совпадение с App Store Connect нужно подтвердить вручную при создании записи: `[ ] да  [ ] нет`
- [x] **iOS display name** (`CFBundleDisplayName` / `CFBundleName`) соответствует продукту **BanquetOS**.
  - Фактическое значение: `CFBundleDisplayName = BanquetOS`, `CFBundleName = BanquetOS` (`ios/Runner/Info.plist`; исправлено с `Chef Book`/`chef_book` 23.12.2026).
- [ ] Для iOS подтверждено, нужен ли релиз в App Store; если нет — раздел iOS помечен `N/A`.
  - Требуется решение пользователя. Ниже раздел iOS заполнен как «планируется».

## 2. Версия и build

Целевые значения из `pubspec.yaml`: версия **`1.0.6`**, build **`6`** (`1.0.6+6`).

- [x] Android `versionName` = `1.0.6` — задаётся через `flutter.versionName` из `pubspec.yaml` (`android/app/build.gradle.kts:78`).
- [x] Android `versionCode` = `6` — задаётся через `flutter.versionCode` (`android/app/build.gradle.kts:77`). Для split-per-abi APK Flutter добавляет ABI-смещение к `versionCode` (см. комментарий в `build.gradle.kts:73-76`); в AAB для Play должен быть `6`.
- [x] iOS `CFBundleShortVersionString` = `1.0.6` — `$(FLUTTER_BUILD_NAME)` (`ios/Runner/Info.plist:21-22`).
- [x] iOS `CFBundleVersion` = `6` — `$(FLUTTER_BUILD_NUMBER)` (`ios/Runner/Info.plist:25-26`).
- [x] Учтено, что `build_release.ps1` парсит `version` из `pubspec.yaml` и передаёт `--dart-define=APP_VERSION=1.0.6` и `--dart-define=APP_BUILD_NUMBER=6`; нативные версии Android/iOS берутся из того же `pubspec.yaml`.
- [ ] Для каждого нового билда в магазине версия/build увеличиваются; повторно использованный build не загружается. — процессное требование, подтверждает пользователь.

## 3. Android: SDK и permissions

### 3.1. SDK

- [x] Фактический **`minSdk`** проверен в native-конфигурации (не путать с `min_sdk_android: 21` из `pubspec.yaml`).
  - Значение: `24` (Flutter SDK `FlutterExtension.kt`: `minSdkVersion = 24`, используется через `flutter.minSdkVersion`); совместимо с версиями плагинов и целевой аудиторией: `[x] да  [ ] нет`
- [x] Фактический **`targetSdk`** соответствует требованиям Google Play на дату публикации.
  - Значение: `36` (`flutter.targetSdkVersion`; Flutter SDK `FlutterExtension.kt`: `targetSdkVersion = 36`).
  - Требование Play на 31.08.2026 — target API 36 для новых приложений и обновлений; актуальность проверить в Play Console перед загрузкой.
- [x] `compileSdk` совместим с Flutter и подключёнными плагинами — `compileSdk = 36`, `ndkVersion = 28.2.13676358` (значения Flutter SDK). Фактическая release-сборка не запускалась (нет keystore/подписи) — проверить при сборке.

### 3.2. Permissions (только необходимые)

Проверены исходные манифесты (`main`/`debug`/`profile`) и `AndroidManifest.xml` подключённых плагинов в pub cache; merged manifest релизной сборки не собирался (нет keystore) — подтвердить на собранном артефакте.

- [x] **`android.permission.INTERNET`** присутствует — `android/app/src/main/AndroidManifest.xml:2` (также в debug/profile).
- [x] Нет разрешений, не требуемых функциональностью: `ACCESS_FINE_LOCATION`, `ACCESS_COARSE_LOCATION`, `RECORD_AUDIO`, `READ_CONTACTS`, `READ_CALL_LOG`, `MANAGE_EXTERNAL_STORAGE`, `REQUEST_INSTALL_PACKAGES`, `AD_ID` — в манифестах проекта и плагинов не найдены.
- [x] **Камера:** приложение использует съёмку через `image_picker` (`ImageSource.camera` в `receipt_scan_screen.dart`, `recipe_scan_screen.dart`, `image_pick.dart`). `android.permission.CAMERA` не объявлен и не требуется: съёмка идёт через системное приложение камеры по intent. Запрос разрешения — средствами `image_picker`/системного camera-приложения.
- [x] **Галерея/файлы:** `image_picker_android` и `file_picker` не добавляют `READ_EXTERNAL_STORAGE` / `WRITE_EXTERNAL_STORAGE` / `READ_MEDIA_IMAGES` (используются Photo Picker / SAF).
- [x] **Микрофон:** `RECORD_AUDIO` отсутствует; видео/аудио не записывается.
- [x] Необязательные hardware-фичи: разрешения/`uses-feature` для камеры не объявлены, ничего лишнего не требуется.
- [ ] Список permissions в итоговом отчёте Play Console / Data safety соответствует фактическому merged manifest. — подтвердить после сборки AAB (ожидаемо: `INTERNET`, `USE_BIOMETRIC` от `flutter_secure_storage`).

## 4. Android: подпись, иконки и release-конфигурация

- [x] Release-сборка подписана **release-ключом**, а не debug-ключом: `signingConfigs.release` создаётся только при наличии env-переменных; без них release-сборка падает с `GradleException` (`android/app/build.gradle.kts:38-108`).
- [x] Keystore и пароли **не хранятся в git**; передаются через `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`; `.gitignore` покрывает `*.jks`, `*.keystore`, `key.properties`. `android/key.properties` и keystore-файлы в рабочей копии отсутствуют.
- [x] В репозитории и истории git нет файлов keystore, паролей и закрытых ключей (проверено `git log --all --name-only` и `git ls-files`).
- [ ] Keystore и учётные данные сохранены в защищённом месте и зарезервированы — действие пользователя (локально keystore не найден).
- [ ] Проверено, используется ли Play App Signing; выгружаемый ключ и ключ подписи Play не перепутаны — действие пользователя в Play Console.
- [x] Подпись фактического артефакта проверена (`apksigner verify --print-certs` / отчёт Gradle); отпечаток SHA-256: `e9afbb5829eec2006e0113550f7090326ecc5fce0ce195f89156078d4b18f5eb` (подтверждено пользователем 23.12.2026).
- [ ] Иконка Android (`ic_launcher` / adaptive icon) визуально проверена на устройстве/эмуляторе.
  - Фактически: `adaptive_icon_background: "#FFFFFF"` в `pubspec.yaml` и `colors.xml` (`#FFFFFF`) соответствуют исходнику `assets/icon/app_icon.png` (белый фон + тёмная монограмма). Устаревший комментарий про «изумрудный фон + белый колпак» исправлен 23.12.2026. Визуальную проверку на устройстве выполнить при релизной сборке.
- [x] `flutter_launcher_icons` для Android запускался после последнего изменения иконок; результат соответствует `assets/icon/app_icon.png` — иконки перегенерированы 23.12.2026 (`dart run flutter_launcher_icons`, v0.14.4).
- [x] **Дистрибуция:** `build_release.ps1` собирает оба артефакта — **AAB** (`flutter build appbundle --release`) и **split-per-abi APK** (`flutter build apk --release --split-per-abi`). Для Google Play загружается AAB, split-APK — для прямой раздачи/тестирования.
- [ ] Символы обфускации из `build/app/outputs/symbols/` сохранены в надёжном месте для разбора стектрейсов — действие после первой release-сборки.

## 5. iOS: bundle ID, подпись, Info.plist и иконки

Если iOS-релиз не планируется, отметьте раздел как `N/A` и подтвердите это.

### 5.1. Идентификатор и подпись

- [x] Bundle Identifier уникален, не содержит `example`: `by.chefbook.chefBook`. Совпадение с App Store Connect — подтвердить при создании записи.
- [ ] Указана команда разработчика (**Development Team**) и корректный профиль подписи (distribution provisioning profile / App Store signing).
  - Фактически: `CODE_SIGN_STYLE = Automatic`, `DEVELOPMENT_TEAM` в `project.pbxproj` не задан — требуется настройка в Xcode/аккаунте пользователя.
- [x] Сертификаты и профили не лежат в git; приватные ключи хранятся в Keychain/защищённом хранилище.
- [ ] Проверена сборка Archive → Validate App / TestFlight без ошибок подписи — не выполнялась (нужен macOS/Xcode).
  - CocoaPods `Podfile` не требуется: проект использует Swift Package Manager (`FlutterGeneratedPluginSwiftPackage` в `ios/Runner.xcodeproj/project.pbxproj` и `ios/Flutter/ephemeral/Packages`).

### 5.2. Info.plist

- [x] `CFBundleDisplayName` / `CFBundleName` заданы корректно (BanquetOS): `BanquetOS` / `BanquetOS` (`ios/Runner/Info.plist`, исправлено 23.12.2026).
- [x] `CFBundleIdentifier` = `$(PRODUCT_BUNDLE_IDENTIFIER)`, версия и build соответствуют разделу 2 (`$(FLUTTER_BUILD_NAME)` / `$(FLUTTER_BUILD_NUMBER)`).
- [x] Если используется камера — есть `NSCameraUsageDescription` с понятным пользователю объяснением.
  - Добавлен 23.12.2026: «BanquetOS использует камеру для фотосъёмки чеков и рецептов.»
- [x] Если используется выбор фото/файлов из галереи — есть `NSPhotoLibraryUsageDescription`; если приложение сохраняет изображения в галерею — есть `NSPhotoLibraryAddUsageDescription`.
  - Добавлен `NSPhotoLibraryUsageDescription` 23.12.2026: «BanquetOS открывает галерею, чтобы выбрать фото чека или рецепта.» Сохранение в галерею не используется (`NSPhotoLibraryAddUsageDescription` не нужен).
- [x] Если используется запись видео/аудио — есть `NSMicrophoneUsageDescription`; если такая функция не нужна, разрешение и ключ отсутствуют. — запись видео/аудио не используется, ключ отсутствует корректно.
- [x] Другие используемые возможности (уведомления, контакты, геолокация и т.п.) имеют корректные purpose strings; неиспользуемые ключи отсутствуют.
- [x] **ATS:** в `NSAppTransportSecurity` нет `NSAllowsArbitraryLoads = true`; ключа `NSAppTransportSecurity` в `Info.plist` нет (действуют безопасные значения по умолчанию), все рабочие эндпоинты используют HTTPS.
- [ ] Проверены Privacy Manifest / Privacy Nutrition Labels для используемых плагинов и App Store Connect — не проверялось (в `ios/Runner` собственных `*.xcprivacy` нет).

### 5.3. Иконки и ресурсы

- [x] **Учесть:** в `pubspec.yaml` у `flutter_launcher_icons` ранее было `ios: false`; исправлено 23.12.2026 на `ios: true` + `remove_alpha_ios: true`, иконки перегенерированы (`dart run flutter_launcher_icons`, 21 PNG в `AppIcon.appiconset`, включая `Icon-App-1024x1024@1x.png` без прозрачности), содержимое соответствует `assets/icon/app_icon.png` (белый фон + тёмная монограмма).
- [x] Название, иконка и splash-экран на iOS соответствуют Android-версии и утверждённому бренду — название `BanquetOS`, иконка из того же исходника; splash — стандартный `LaunchScreen.storyboard` (визуально проверить на устройстве).
- [x] Deployment target iOS совместим с используемыми плагинами и выбранной версией ОС — `IPHONEOS_DEPLOYMENT_TARGET = 15.0`; `image_picker_ios` требует iOS 15.0, `share_plus` — 13.0.

## 6. Сетевые разрешения и секреты

- [x] На Android в release-манифесте отключён произвольный cleartext-трафик: атрибут `usesCleartextTraffic` не задан, при `targetSdk = 36` действует значение по умолчанию `false` (API 28+); network security config не подключает исключений.
- [x] На iOS ATS не разрешает произвольный HTTP; все URL из `.env`/`--dart-define` используют HTTPS.
- [x] Фактические значения `.env` для релиза проверены (без вывода значений): `SUPABASE_URL` — непустой HTTPS URL, `SUPABASE_ANON_KEY` — непустой не-плейсхолдер, `WORKER_URL` = `https://banquetos.pilot669966.workers.dev` (совпадает с production-адресом).
- [x] В `.env` и `--dart-define` нет приватных секретов: локальный `.env` содержит только `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `WORKER_URL`; `GEMINI_API_KEY` и аналогичные ключи хранятся только в Cloudflare Worker Secret.
- [x] Учтено, что `.env` включён в `assets` и извлекается из APK/IPA: там только публичные значения; при необходимости убрать `.env` из assets можно только отдельным изменением с разрешения пользователя.
- [x] Проверено, что release-сборка не использует локальные/отладочные URL и не зависит от `localhost` (в `.env` только HTTPS production-URL).
- [ ] Supabase RLS/политики настроены так, что публичный anon key не даёт лишнего доступа — проверка безопасности production, см. `docs/PRODUCTION_CONFIG.md` (без доступа к production не подтверждено).

## 7. Проверка release-сборки на устройстве

- [x] Собрана Release-сборка (APK/AAB; для iOS — Archive/TestFlight) с release-подписью. — Android split-APK собраны и опубликованы GitHub Actions (`v1.0.6`, run `51304857911`, release-keystore из GitHub Secrets). Локальные AAB/APK через `build_release.ps1` и iOS Archive не выполнялись.
- [ ] Установлена именно release-версия (не debug); в интерфейсе нет debug-баннера и отладочных данных.
- [ ] На Android проверены минимум одно реальное устройство/эмулятор с поддерживаемой архитектурой; split-per-abi APK устанавливаются и запускаются.
- [ ] Вход/регистрация и синхронизация с Supabase/Worker работают на release-сборке.
- [ ] Камера и выбор из галереи/файлов работают; запросы разрешений показываются корректно и не приводят к падению.
- [ ] Импорт Excel, генерация PDF и отправка через `share_plus` работают.
- [ ] Офлайн-сценарий и повторная синхронизация после появления сети проверены.
- [ ] `flutter_secure_storage` сохраняет/читает данные после перезапуска приложения.
- [ ] Проверены иконка, название, splash-экран, ориентация и отображение на разных размерах экрана.
- [ ] Для iOS (если применимо) проверены TestFlight-сборка, запросы разрешений, иконка и сетевые запросы.

---

## Итог и замечания пользователю

### Зафиксированные замечания

| № | Замечание | Статус / решение пользователя |
|---|-----------|-------------------------------|
| 1 | iOS-иконки: `ios: false` исправлено на `ios: true` + `remove_alpha_ios: true`, иконки перегенерированы из `assets/icon/app_icon.png` (21 PNG, 1024×1024 без прозрачности). | `[x] исправлено` |
| 2 | `build_release.ps1` собирает и **AAB**, и split-per-abi APK, но проверяет только наличие signing config (`android/key.properties` или env-переменные), а не корректность release-ключа и подписи артефактов. Проверить release-подпись AAB/APK и отпечаток ключа перед загрузкой в Google Play. | `[ ] принято  [ ] исправлено  [ ] N/A` |
| 3 | `adaptive_icon_background: "#FFFFFF"` соответствует фактическому исходнику иконки (белый фон + тёмная монограмма); устаревший комментарий про изумрудный фон исправлен в `pubspec.yaml`. Визуальная проверка на устройстве — при релизной сборке. | `[x] исправлено` |
| 4 | `.env` включён в `assets` и попадает в сборку; проверено, что там только публичные значения (`SUPABASE_URL`, `SUPABASE_ANON_KEY`, `WORKER_URL`), без секретов. | `[x] проверено` |
| 5 | Фактические applicationId/bundle ID, версии, SDK, permissions и подпись в `android/**` и `ios/**` проверены по коду — см. отметки выше. | `[x] проверено` |

### Новые замечания, найденные при проверке

- **iOS display name:** исправлено 23.12.2026 — `CFBundleDisplayName = BanquetOS`, `CFBundleName = BanquetOS`.
- **iOS usage strings:** исправлено 23.12.2026 — добавлены `NSCameraUsageDescription` и `NSPhotoLibraryUsageDescription` в `ios/Runner/Info.plist`.
- **iOS иконки:** исправлено 23.12.2026 — ранее стояла стандартная иконка Flutter; заменена на иконку приложения.
- **iOS подпись:** `DEVELOPMENT_TEAM` не задан (`CODE_SIGN_STYLE = Automatic`) — настроить в Xcode (действие пользователя).
- **Android keystore:** `android/key.properties` и keystore локально не найдены — release-сборка без env-переменных подписи невозможна (действие пользователя).
- **iOS CocoaPods:** `Podfile` не нужен — проект использует Swift Package Manager.
- **`android/chef_book_android.iml`:** удалён из индекса git (`git rm --cached`) 23.12.2026; локальный файл остался и покрыт `.gitignore`.

### Решение по релизу

- [ ] Все обязательные пункты проверены и соответствуют требованиям.
- [ ] Native-файлы не требуют изменений.
- [ ] Требуются изменения native-файлов (перечислить и получить отдельное разрешение пользователя): `________________`
- [x] Критичные native-настройки iOS исправлены (display name, usage strings, иконки); остаются действия пользователя: `DEVELOPMENT_TEAM`, keystore/подпись, release-сборка и проверка на устройстве, production-проверки Supabase/Worker.

**Проверил:** AI-агент по коду репозитория + внесённые исправления (без запуска release-сборки и без доступа к устройствам/аккаунтам магазинов)  
**Дата:** 23.12.2026  
**Итог:** `[ ] готово к release  [x] требует действий пользователя (подпись, keystore, release-сборка/устройство, production)  [ ] N/A для iOS`
