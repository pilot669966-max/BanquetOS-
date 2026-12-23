# PLAN 1/4 — Ветвь А: Импорт заказа (PDF-разбор, строка кнопок, задник)

STATUS: COMPLETED

Разрешённые файлы: `lib/models/order_import_draft.dart`, `lib/services/gemini_service.dart`, `lib/screens/orders/order_import_screen.dart`, `lib/screens/orders/order_import_review_screen.dart`

## Диагностика
- `order_import_screen.dart:119` — `allowedExtensions: ['xlsx','xls','csv']`, нет ветки `pdf`.
- В `gemini_service.dart` нет `parseOrderPdf` (есть только `parsePricePdf` для прайсов).
- Экран `file_import_screen.dart` PDF уже поддерживает — используем как образец.

## Задачи
- [x] [A1] `order_import_draft.dart` — добавить `pdf` в `OrderImportSource`; `gemini_service.dart` — метод `parseOrderPdf(Uint8List bytes)` по образцу `parseOrderXls` (`inline_data` с `mime_type: 'application/pdf'`, `_orderPrompt`, `_documentTimeout`, проверки пустого файла и лимита `_maxInlineBytes`), черновик с источником `pdf`. Критерий: PDF-байты уходят в разбор заказа, результат — `OrderImportDraft`.
- [x] [A2] `order_import_screen.dart` — `pdf` в `allowedExtensions`, ветка `ext == 'pdf'` (и сигнатура `%PDF`) → `parseOrderPdf`, тексты карточки «Excel / CSV / PDF», сообщение об ошибке про `.pdf`; строку кнопок перекомпоновать (гибкие ширины и компактные отступы), чтобы «Вставить» и «Распознать» были в одну строку. Критерий: .pdf выбирается и разбирается, подписи кнопок не переносятся.
- [x] [A3] `order_import_screen.dart`, `order_import_review_screen.dart` — обернуть `Scaffold` в `BanquetPatternBackground` + `backgroundColor: Colors.transparent`. Критерий: виден общий задник.

Проверка: `flutter analyze --no-pub` по 4 файлам ветви — `No issues found!` (83.3s).
