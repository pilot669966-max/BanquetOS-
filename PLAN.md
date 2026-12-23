# PLAN: Индекс плана (PDF в импорте заказа + визуальные правки)

STATUS: COMPLETED

План разделён на 4 файла по ветвям:

1. `PLAN_01_order_pdf.md` — Ветвь А: импорт заказа (PDF-разбор, строка кнопок, задник).
2. `PLAN_02_theme.md` — Ветвь Б: тема (кнопки, шрифты, статус-бар).
3. `PLAN_03_backgrounds.md` — Ветвь В: задники на остальных экранах.
4. `PLAN_04_logo.md` — Ветвь Г: логотип приложения.

## Диагностика (корневые причины)

1. **PDF в «Импорте заказа»**: `lib/screens/orders/order_import_screen.dart:119` — `allowedExtensions: ['xlsx','xls','csv']`, нет ветки `pdf`; в `lib/services/gemini_service.dart` нет `parseOrderPdf` (есть только `parsePricePdf` для прайсов). Экран `file_import_screen.dart` PDF уже поддерживает.
2. **Вертикальный текст** («Дата: …», «Блюда (36)» по буквам, «Вст/ави/ть»): `lib/theme/app_theme.dart:351,364,375` — `minimumSize: Size.fromHeight(kMinTouchTarget)` даёт `Size(double.infinity, 48)`. В `Row` не-`Expanded` кнопка требует бесконечную ширину → `Expanded(Text)` сжимается до ~1 символа; в `Row` из двух `Expanded` кнопке «Вставить» не хватает ширины.
3. **Статус-бар (время/заряд белые)**: стиль задан только в `lib/main.dart:151` (`MaterialApp.builder`), но `AppBar` имеет собственный `AnnotatedRegion`; `AppBarTheme.systemOverlayStyle` (`app_theme.dart:276`) не задан.
4. **Шрифты**: кнопочные темы `app_theme.dart:352,366,376` задают `textStyle` без `fontFamily` и перекрывают дефолтный `labelLarge` (GolosText) → кнопки рендерятся Roboto; `dialogTheme`, `snackBarTheme`, `chipTheme`, `bottomNavigationBarTheme`, `statusBadgeWidget`, `categoryBadgeWidget` — тоже без `fontFamily`.
5. **Нет задника**: `BanquetPatternBackground` есть у settings/orders/products/cookbook/banquet/about/menu_templates/quick_estimate/paywall; отсутствует у order_import, order_import_review, file_import, receipt_scan, recipe_scan, product_edit, recipe_edit, prep_list, purchase_list, kitchen_task_preview, banquet_estimate_preview, placeholder.
6. **Логотип**: `assets/icon/app_icon.png` (монограмма с ножом и пинцетом) подключён только в `auth_screen.dart:470` приватным `_AuthHeader`; в `about_screen.dart:71-83` вместо логотипа заглушка `LucideIcons.info`. Общего виджета логотипа нет.

## Сборка / Интеграция
- [x] [I1] `flutter analyze --no-pub` по изменённым файлам + code-review всех веток; проверить, что кнопки в stretch-колонках остались на всю ширину; отметить все пункты `[x]` и выставить `STATUS: COMPLETED` во всех 4 файлах и здесь.
