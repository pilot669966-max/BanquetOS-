# Архитектура проекта (ChefBook)

## 1. Дерево модулей `lib/`

- `main.dart` — точка входа, `_initApp()`, тема, `MaterialApp`.
- `core/widgets/nav_icons.dart` — общие иконки навигации.
- `data/database_service.dart` — центральное Hive-хранилище (CRUD/merge/миграции).
- `data/reference_products.dart` — справочник продуктов.
- `data/waste_norms.dart` — нормы отходов.
- `models/` — доменные модели/DTO (`toJson/fromJson`, без Hive-адаптеров): `product`, `recipe`, `banquet_order`, `app_settings`, `menu_template`, `inventory_item`, `stock_movement`, `price_history_entry`, `audit_log_entry`, `auth_models`, `entitlement`, `team_member`, `order_import_draft`, `scan_results`.
- `screens/` — экраны: корень (`main_screen`, `auth_gate`, `orders_screen`, `cookbook_screen`, `products_screen`, `warehouse_screen`, `settings_screen`, `banquet_screen`, `paywall_screen`, `calendar_screen`, `prep_list_screen`, `purchase_list_screen`, `product_edit_screen`, `recipe_edit_screen`, `product_merge_screen`, `menu_templates_screen`, `team_screen`, `about_screen`, PDF-preview) + `auth/`, `orders/`, `import/`, `scanner/`, `estimates/`, `widgets/`.
- `services/` — сервисы/интеграции (см. раздел 3).
- `theme/app_theme.dart` — светлая/тёмная тема.
- `utils/` — парсинг/PDF/экспорт: `recipe_resolver`, `product_dedupe`, `*_pdf`, `image_pick`, `text_encoding`.
- `widgets/` — переиспользуемые виджеты (настройки, брендинг, backup, лого, баннеры).
- `test/` — unit/widget/smoke тесты.
- `packages/lucide_icons` — локальный пакет иконок.

## 2. Слой данных (Storage)

**Hive** (`DatabaseService.init`, `lib/data/database_service.dart`): `Hive.initFlutter('chefbook_db')`; в тестах `Hive.init(path)` / in-memory (`bytes: Uint8List(0)`). Адаптеры/`@HiveType` отсутствуют — все модели сериализуются вручную в JSON-карты.

Боксы (тип → имя):
- `Box<Map>` `products` — продукты.
- `Box<Map>` `recipes` — рецепты.
- `Box<Map>` `orders` — заказы.
- `Box<Map>` `menu_templates` — шаблоны меню.
- `Box<Map>` `settings` — настройки и служебные ключи.
- `Box<String>` `ingredient_aliases` — алиасы ингредиентов.
- `Box<Map>` `price_history` — история цен.
- `Box<Map>` `inventory_items` — складские позиции.
- `Box<Map>` `stock_movements` — движения по складу.
- `Box<Map>` `audit_log` — журнал аудита.

Служебные ключи в боксе `settings`: `app_settings`, `sync_cursor_v1`, `purged_tombstones_v1`, `migration_water_excluded_v1`.

**SharedPreferences** (`lib/services/role_service.dart`):
- `role_service_state_v1` — JSON состояние ролей/команды (`version/currentMemberId/members`).

**flutter_secure_storage**:
- `KeysService`: `supabase_url`, `supabase_anon_key`, `kitchen_code`, `sync_worker_url`.
- `AuthService`: `auth_session_token`, `auth_user_email`, `auth_trial_started_at`, `auth_last_seen_at`, `auth_refresh_token`, `auth_user_id`, `auth_token_expires_at`, `auth_device_id`, `auth_subscription_json`, `auth_pending_local_wipe`, `auth_server_time_at`, `auth_server_time_local_at`.
- `EntitlementService`: `entitlement_cache_json`, `entitlement_cache_mac_key_v1`.

## 3. Управление состоянием и сервисы

Сторонних стейт-менеджеров нет; используются встроенные `ChangeNotifier`/`ValueNotifier`/`setState`.

- `DatabaseService` (`ChangeNotifier`) — единое Hive-хранилище; используется всеми экранами.
- `SyncService` (`ChangeNotifier`) — синхронизация с Supabase.
- `AuditLogService` (`ChangeNotifier`) — журнал аудита (лимит записей).
- `RoleService` (`ChangeNotifier`) — роли/команда (SharedPreferences).
- `AuthService` (`ValueNotifier<AuthStatus> statusNotifier`) — авторизация/триал.
- `EntitlementService` (`ValueNotifier<EntitlementSnapshot> stateNotifier`) — доступ/лицензия.
- `KeysService` — хранение ключей/env.
- `GeminiService` — ИИ-распознавание (через worker).
- `BackupExportService` — бэкап/экспорт.
- `RecipePersistService` — сохранение рецептов.
- `IngredientMapper` — маппинг ингредиентов.
- `http_retry.dart` — ретраи HTTP (408/429/5xx).

## 4. Навигация и экраны

- Вход: `main.dart` → `runApp(ChefBookApp())`; `MaterialApp.home = AuthGate(child: MainScreen())`. Named routes/GoRouter нет; навигация через `Navigator.push`/`showDialog`/`showModalBottomSheet`.
- `AuthGate`: по `AuthService.statusNotifier` (+`EntitlementService.stateNotifier`) → splash / `AuthScreen` / `PaywallScreen` / `MainScreen` (с `TrialBanner`/`ClockTamperedBanner`).
- `MainScreen`: `PageView` + `BottomNavigationBar` (5 вкладок): `OrdersScreen`, `CookbookScreen`, `ProductsScreen`, `WarehouseScreen`, `SettingsScreen`.
- Дочерние: `BanquetScreen`, `CalendarScreen`, `PrepListScreen`, `PurchaseListScreen`, `MenuTemplatesScreen`, `ProductEditScreen`, `ProductMergeScreen`, `RecipeEditScreen`, `TeamScreen`, `AboutScreen`; импорт `FileImportScreen`/`RecipeFileImportScreen`/`OrderImportScreen`; сканеры `ReceiptScanScreen`/`RecipeScanScreen`; оценки `QuickEstimateScreen`; PDF-preview.

## 5. Внешние интеграции

- **Supabase (REST)**: Auth REST (`auth_service.dart`); таблица `chef_sync_data` (`sync_service.dart`), REST `${supabaseUrl}/rest/v1/...`.
- **Cloudflare Worker** `banquetos`: базовый URL `https://banquetos.pilot669966.workers.dev`; `/v1/me`, `/v1/entitlement`, `/v1beta/models`, `/v1beta/normalize-ingredients`, `/ai/generate`.
- **Gemini**: только через worker (Bearer Supabase JWT), таймауты 25/45с, fallback-модели.
- **PDF**: `pdf` (`utils/*_pdf.dart`) + `share_plus` + `path_provider`.
- **Excel**: `excel` + `spreadsheet_decoder` (импорт).
- **Файлы/изображения**: `file_picker`, `image_picker`.
- **Env**: `flutter_dotenv` (`.env` в `main.dart`, fallback в `KeysService`).
