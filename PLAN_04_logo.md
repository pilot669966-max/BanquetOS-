# PLAN 4/4 — Ветвь Г: Логотип приложения

STATUS: COMPLETED

Разрешённые файлы: `lib/widgets/app_logo.dart` (новый), `lib/screens/auth/auth_screen.dart`, `lib/screens/about_screen.dart`

## Диагностика
`assets/icon/app_icon.png` (монограмма с ножом и пинцетом) подключён только в `auth_screen.dart:470` приватным `_AuthHeader`; в `about_screen.dart:71-83` вместо логотипа заглушка `LucideIcons.info`. Общего виджета логотипа нет.

## Задачи
- [x] [D1] создать `lib/widgets/app_logo.dart` — `AppLogo({double size = 64})`: `ClipRRect` + `Image.asset('assets/icon/app_icon.png', fit: BoxFit.contain)` с fallback из `_AuthHeader`. Критерий: единый виджет логотипа.
- [x] [D2] `auth_screen.dart` — `_AuthHeader` использует `AppLogo`. Критерий: логотип на входе как прежде, но через общий виджет.
- [x] [D3] `about_screen.dart` — заменить заглушку `LucideIcons.info` на `AppLogo`. Критерий: в «О приложении» логотип приложения.

Примечание: код D1–D3 внесён; `flutter analyze --no-pub` и code-review пройдены, изменения в коммите `169d450`.
