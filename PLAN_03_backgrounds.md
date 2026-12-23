# PLAN 3/4 — Ветвь В: Задники на остальных экранах

STATUS: COMPLETED

Разрешённые файлы: `lib/screens/import/file_import_screen.dart`, `lib/screens/scanner/receipt_scan_screen.dart`, `lib/screens/scanner/recipe_scan_screen.dart`, `lib/screens/product_edit_screen.dart`, `lib/screens/recipe_edit_screen.dart`, `lib/screens/prep_list_screen.dart`, `lib/screens/purchase_list_screen.dart`, `lib/screens/kitchen_task_preview_screen.dart`, `lib/screens/banquet_estimate_preview_screen.dart`, `lib/screens/placeholder_screen.dart`

## Диагностика
`BanquetPatternBackground` есть у settings/orders/products/cookbook/banquet/about/menu_templates/quick_estimate/paywall; отсутствует у перечисленных ниже экранов.

## Задачи
- [x] [C1] `file_import_screen.dart`, `receipt_scan_screen.dart`, `recipe_scan_screen.dart`, `product_edit_screen.dart`, `recipe_edit_screen.dart` — обернуть `Scaffold` в `BanquetPatternBackground` + `backgroundColor: Colors.transparent`. Критерий: виден задник.
- [x] [C2] `prep_list_screen.dart`, `purchase_list_screen.dart`, `kitchen_task_preview_screen.dart`, `banquet_estimate_preview_screen.dart`, `placeholder_screen.dart` — то же. Критерий: виден задник.

Примечание: код C1–C2 внесён; `flutter analyze --no-pub` по 10 файлам — `No issues found!`.
