# BanquetOS — Google Play Data Safety

Актуально на 24.12.2026. Документ содержит готовые ответы для раздела **Data Safety** в Google Play Console и краткое примечание для **App Store Privacy**. Ответы соответствуют фактической архитектуре BanquetOS: мобильное приложение, Supabase Auth/PostgreSQL, Cloudflare Worker/KV, Google Gemini API, GitHub Pages и Google Play.

Оператор: **Головко Евгений Олегович**, физическое лицо, Республика Беларусь.  
Поддержка и удаление данных: **pilot669966@gmail.com**, Telegram **@golovkojenia**.

---

## 1. Краткие ответы для формы Google Play

| Вопрос формы | Ответ |
|---|---|
| Собирает или передаёт приложение данные пользователей? | **Да** (собирает; продажи данных и передачи рекламным сетям нет) |
| Передаются ли данные третьим лицам (Shared)? | **Нет** — с учётом примечания о Google Gemini в разделе 4. Supabase, Cloudflare и Google Gemini выступают обработчиками по поручению Оператора |
| Все ли собираемые данные шифруются при передаче? | **Да** — HTTPS/TLS |
| Предоставляется ли способ запросить удаление данных? | **Да** — в приложении (**Настройки → Аккаунт → Удалить аккаунт**) и через поддержку `pilot669966@gmail.com` / Telegram `@golovkojenia`; срок до 30 календарных дней после подтверждения запроса |
| Предоставляется ли удаление аккаунта? | **Да** — в приложении (**Настройки → Аккаунт → Удалить аккаунт**, необратимо) или по запросу в поддержку; удаление необратимо |
| Продаются ли данные? | **Нет** |
| Используются ли данные для рекламы или маркетинга? | **Нет** |
| Используются ли данные для отслеживания (tracking)? | **Нет** |
| Проводилась ли независимая проверка безопасности? | **Нет** |
| Есть ли данные, собираемые для детей? | **Нет**; приложение предназначено для пользователей 18+ и профессионального использования |
| Запрашиваются ли особые категории данных? | **Нет** (геолокация, контакты, здоровье, биометрия, SMS, звонки, аудио, платёжные реквизиты не собираются) |

---

## 2. Собираемые типы данных

В таблице использованы названия категорий и типов данных из формы Google Play Data Safety.

| Категория Google Play | Тип данных | Что именно собирается | Collected | Shared | Обязательность | Цели |
|---|---|---|---|---|---|---|
| Personal info | Email address | Email учётной записи; используется для входа, подтверждения email, сброса пароля и связи | Да | Нет | Required | App functionality; Account management |
| Personal info | User IDs | Supabase user id (UUID) | Да | Нет | Required | App functionality; Account management; Fraud prevention, security, and compliance |
| Personal info | Other info | Данные обращения в поддержку: имя или ник Telegram, текст сообщения, контактные данные, которые пользователь указал сам | Да, только при обращении | Нет | Optional | App functionality; Account management |
| Financial info | Purchase history | Тариф, срок лицензии, факт оплаты, дата активации, статус лицензии, хеш лицензионного ключа | Да | Нет | Required для платных тарифов | App functionality; Account management; Fraud prevention, security, and compliance |
| App activity | Other user-generated content | Данные синхронизации `chef_sync_data`: меню, блюда, технологические карты, ингредиенты, продукты, расчёты, заметки и иной контент, который пользователь сохраняет в приложении | Да | Нет | Required | App functionality; Account management |
| Messages | Other in-app messages | Текст AI-запросов, промпты, названия продуктов и иной текст, отправляемый в AI-функциях | Да, только при использовании AI | Нет | Optional | App functionality |
| Photos and videos | Photos | Фотографии, загружаемые для AI-распознавания и обработки | Да, только при использовании AI | Нет | Optional | App functionality |
| Files and docs | Files and docs | PDF и иные документы, загружаемые для AI-обработки | Да, только при использовании AI | Нет | Optional | App functionality |
| Device or other IDs | Device or other IDs | `device_id`, имя устройства; IP-адрес и user-agent в технических журналах инфраструктуры | Да | Нет | Required | App functionality; Account management; Fraud prevention, security, and compliance |

### Пояснения к таблице

- **JWT и refresh-токены** не являются отдельным типом данных в анкете: это токены сессии, которые хранятся на устройстве и используются для аутентификации. Они защищены HTTPS/TLS и не передаются рекламным сетям.
- **Пароль** обрабатывается Supabase Auth; Оператор не получает его в открытом виде.
- **AI-промпты** отнесены к типу «Сообщения → Другие сообщения в приложении», поскольку это текст, который пользователь отправляет AI-ассистенту внутри приложения. Если в вашей анкете удобнее использовать единый тип пользовательского контента, выберите «App activity → Other user-generated content» и отметьте его как Required; фото, PDF и остальные ответы при этом не меняются.
- **IP-адрес и user-agent** обрабатываются инфраструктурой Supabase, Cloudflare и GitHub Pages автоматически. Они не используются для определения местоположения, рекламы или профилирования.
- **Данные синхронизации** могут содержать сведения о продуктах, блюдах, ценах и расчётах, которые пользователь вносит самостоятельно. Приложение не проверяет их содержание, но хранит и синхронизирует их для работы функций.
- **Платёжные реквизиты** (номера карт, банковские счета) не собираются. Оплата происходит вне приложения; Оператор получает только подтверждение оплаты, тариф и срок лицензии.

---

## 3. Данные, которые не собираются

| Категория Google Play | Тип данных | Ответ |
|---|---|---|
| Location | Approximate location, Precise location | Нет |
| Personal info | Name, Address, Phone number, Race and ethnicity, Political or religious beliefs, Sexual orientation | Нет |
| Financial info | User payment info, Credit score, Other financial info | Нет |
| Health and fitness | Health info, Fitness info | Нет |
| Messages | Emails, SMS or MMS | Нет (текст AI-запросов учитывается в строке «Other in-app messages») |
| Photos and videos | Videos | Нет |
| Audio files | Voice or sound recordings, Music files, Other audio files | Нет |
| Calendar | Calendar events | Нет |
| Contacts | Contacts | Нет |
| App activity | App interactions, In-app search history, Installed apps, Other actions | Нет |
| Web browsing | Web browsing history | Нет |
| App info and performance | Crash logs, Diagnostics, Other app performance data | Нет |
| Device or other IDs | Рекламный идентификатор (AAID) | Нет |

Если в будущем в приложение будут добавлены аналитика, crash-reporting, рекламный идентификатор, push-уведомления или иные SDK, анкету и настоящий файл нужно обновить до публикации релиза.

---

## 4. Примечание о Google Gemini и ответе «Shared»

В таблице раздела 2 указано **Shared = Нет**, потому что Supabase, Cloudflare и Google Gemini используются как обработчики (service providers), действующие по поручению Оператора и в объёме, необходимом для работы приложения. Это раскрыто в Политике конфиденциальности.

Если Google Play или ваша юридическая оценка потребует считать Google Gemini самостоятельным третьим лицом, измените ответ только для AI-контента:

| Тип данных | Collected | Shared | Получатель |
|---|---|---|---|
| Messages → Other in-app messages | Да | Да | Google Gemini |
| Photos and videos → Photos | Да | Да | Google Gemini |
| Files and docs → Files and docs | Да | Да | Google Gemini |

Для остальных типов данных Shared остаётся **Нет**: email, Supabase user id, лицензионные данные, данные синхронизации и device_id в Google Gemini не передаются. Продажи данных и передачи рекламным сетям нет в любом случае.

---

## 5. Шифрование и удаление данных

### Шифрование при передаче

- Все сетевые запросы между приложением, Supabase, Cloudflare Worker, Google Gemini API и GitHub Pages выполняются по **HTTPS/TLS**.
- Серверные секреты (ключи Supabase, Cloudflare, Google Gemini) находятся только на серверной стороне и не включаются в приложение.
- Для целей Data Safety: **Data encrypted in transit — Yes**.

### Удаление данных и аккаунта

- **Канал удаления:** в приложении **Настройки → Аккаунт → Удалить аккаунт** (ввод текущего пароля и подтверждение словом `УДАЛИТЬ`; запрос уходит в Cloudflare Worker `POST /v1/account/delete`) или через поддержку — email `pilot669966@gmail.com` с темой «Удаление аккаунта BanquetOS» либо Telegram `@golovkojenia` (если нет доступа к аккаунту или пользователь предпочитает удаление по запросу).
- **Что удаляется:** учётная запись Supabase Auth, записи `user_devices`, данные `chef_sync_data`, права `user_entitlements`, лицензионные привязки (поля `bound_user_id` и `bound_device_id` в `license_keys` обнуляются), служебный KV-ключ `replace_device:<userId>`, а также локальные данные на устройстве, где выполнено удаление в приложении; принимаются меры по удалению из резервных копий в рамках их жизненного цикла.
- **Что может сохраниться:** минимальные сведения о факте оплаты, тарифе и сроке лицензии, а также сами записи лицензий без привязки к пользователю (для бухгалтерского учёта, антифрода и разрешения споров); флаг `trial_used`/`trial_used:<deviceId>` и обезличенные идентификаторы (включая локальные метки устройства), если это необходимо для исполнения закона или предотвращения повторного получения Trial и злоупотреблений. Кеш AI-ответов `aicache:*` в Cloudflare KV не привязан к аккаунту, при удалении аккаунта не очищается и истекает по TTL (30 дней).
- **Срок:** как правило, до 30 календарных дней с момента подтверждения запроса; резервные копии — в течение обычного цикла резервного копирования.
- **Важно:** удаление аккаунта необратимо; данные синхронизации и лицензионные привязки восстановить нельзя.

Для поля «URL для удаления данных» в Google Play Console используйте публичный URL страницы `docs/privacy-policy.html` на GitHub Pages — раздел **«Удаление аккаунта и данных»**. Если форма допускает `mailto:`, можно указать `mailto:pilot669966@gmail.com`. Отдельный URL не требуется, так как удаление доступно как в приложении, так и через поддержку.

---

## 6. App Store Privacy — краткое примечание

Если BanquetOS будет опубликовано в App Store, для раздела **App Privacy** в App Store Connect используйте следующие ответы.

| Категория App Store | Тип данных | Связано с пользователем | Отслеживание | Назначение | Комментарий |
|---|---|---|---|---|---|
| Contact Info | Email Address | Да | Нет | App Functionality | Email аккаунта, вход, подтверждение email, сброс пароля, поддержка |
| User Content | Photos or Videos | Да | Нет | App Functionality | Только фото, которые пользователь сам отправляет в AI-функциях |
| User Content | Other User Content | Да | Нет | App Functionality | Данные синхронизации, текст AI-запросов, промпты, названия продуктов, PDF |
| User Content | Customer Support | Да | Нет | App Functionality | Обращения в поддержку, если пользователь указал контактные данные |
| Identifiers | User ID | Да | Нет | App Functionality | Supabase user id |
| Identifiers | Device ID | Да | Нет | App Functionality | `device_id` для привязки устройства, лицензии и Trial |
| Purchases | Purchase History | Да | Нет | App Functionality | Тариф, срок лицензии, факт оплаты; без платёжных реквизитов |
| Diagnostics | Crash Data, Performance Data, Other Diagnostic Data | Нет | Нет | — | Не собираются, если в приложении нет crash/analytics SDK |

Дополнительно для App Privacy:

- **Data Used to Track You:** нет.
- **Data Linked to You:** перечисленные выше категории.
- **Data Not Linked to You:** в текущей конфигурации не заявляются, так как сбор данных связан с аккаунтом и устройством.
- **Third-Party Advertising:** нет.
- **Developer's Advertising or Marketing:** нет.
- **Payment Info:** нет; оплата происходит вне приложения, номера карт и банковские реквизиты не собираются.
- **Service providers:** Supabase, Cloudflare и Google Gemini используются как обработчики; это раскрыто в Политике конфиденциальности.

---

## 7. Чек-лист перед публикацией

- ☐ Публичные URL страниц `privacy-policy.html` и `terms.html` на GitHub Pages открываются без авторизации.
- ☐ В Play Console указан email поддержки `pilot669966@gmail.com` и при необходимости Telegram `@golovkojenia`.
- ☐ В Data Safety выбраны строки из раздела 2; для Google Gemini применено решение из раздела 4.
- ☐ Указано шифрование при передаче: **Yes**.
- ☐ Указано удаление данных и аккаунта: **Yes**; добавлен URL политики или `mailto:`.
- ☐ В описании приложения нет ценников и кнопок покупки внутри приложения; оплата описана как внешняя.
- ☐ Проверено, что в приложении нет сторонних analytics/crash SDK; при их появлении анкета обновлена.
- ☐ Возрастная аудитория и отсутствие ориентации на детей соответствуют разделу 12 Политики конфиденциальности.
- ☐ Тексты Политики, Соглашения и настоящего файла не содержат незаполненных полей и секретов.
