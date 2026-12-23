# PLAN 2/4 — Ветвь Б: Тема (кнопки, шрифты, статус-бар)

STATUS: COMPLETED

Разрешённые файлы: `lib/theme/app_theme.dart`, `lib/theme/app_text_styles.dart`, `lib/main.dart`

## Диагностика
- Вертикальный текст («Дата: …», «Блюда (36)», «Вст/ави/ть»): `app_theme.dart` — `minimumSize: Size.fromHeight(kMinTouchTarget)` даёт `Size(double.infinity, 48)`. В `Row` это сжимает `Expanded(Text)` до ~1 символа.
- Статус-бар: стиль задан только в `main.dart` (`MaterialApp.builder`), но `AppBar` имеет собственный `AnnotatedRegion`; `AppBarTheme.systemOverlayStyle` не задан.
- Шрифты: кнопочные темы задают `textStyle` без `fontFamily` и перекрывают дефолтный `labelLarge` (GolosText) → Roboto; `dialogTheme`, `snackBarTheme`, `chipTheme`, `bottomNavigationBarTheme`, `statusBadgeWidget`, `categoryBadgeWidget` — тоже без `fontFamily`.

## Задачи
- [x] [B1] `app_theme.dart` — заменить `Size.fromHeight(kMinTouchTarget)` на `Size(0, kMinTouchTarget)` в `elevatedButtonTheme`, `outlinedButtonTheme`, `textButtonTheme`. Критерий: `Row` с `Expanded(Text)` не сжимает текст по буквам.
- [x] [B2] `app_theme.dart` (и `app_text_styles.dart` при необходимости) — явный `fontFamily: 'GolosText'` во всех `TextStyle` темы: кнопки, dialog title/content, snackbar, chip, bottomNavigationBar labels, `statusBadgeWidget`, `categoryBadgeWidget`. Критерий: ни один стиль темы не остаётся без семейства (кроме `number()`/`JetBrainsMono`).
- [x] [B3] `app_theme.dart` — `AppBarTheme.systemOverlayStyle: SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: AppColors.card, systemNavigationBarIconBrightness: Brightness.dark)`; `main.dart` — продублировать стиль через `SystemChrome.setSystemUIOverlayStyle` при старте. Критерий: тёмные иконки статус-бара на всех экранах.

Примечание: код B1–B3 внесён, ожидает проверки `flutter analyze --no-pub` и ревью.
