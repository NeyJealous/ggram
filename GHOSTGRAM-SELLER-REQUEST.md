# Заявка на профили iOS Ad Hoc для Ghostgram

Прошу подтвердить возможность выпуска **отдельных explicit-профилей** для одного iPhone. Сначала прошу оценить стоимость строк 1–2, затем 1–3 и полного набора 1–7. Строка 8 опциональна. Все варианты включают обновление основного профиля.

Нужно сохранить Team ID и App ID Prefix `6W5YZYQ73R`, исходный Bundle ID и зарегистрированное у вас устройство. Все профили должны включать один и тот же действующий сертификат Distribution для этой установки, UDID того же iPhone и `get-task-allow = false`. Прошу сообщить срок действия профилей и сертификата. Текущая подпись истекает 20.01.2027. Не отзывайте старую подпись до согласования перехода.

Прошу зарегистрировать для этих целей **выделенную** App Group `group.app.desert4117.clementine4062` и подтвердить, что к ней не подключат посторонние приложения. В таблице «Группа» означает наличие именно этого значения в массиве `com.apple.security.application-groups` **каждого** соответствующего профиля.

| № | Точный Bundle ID с учётом регистра | Возможности профиля |
| --- | --- | --- |
| 1 | `app.desert4117.clementine4062` | Группа, Push Notifications production, Communication Notifications, Time Sensitive Notifications, прежний Keychain. Для полной Siri также SiriKit |
| 2 | `app.desert4117.clementine4062.NotificationService` | Группа |
| 3 | `app.desert4117.clementine4062.NotificationContent` | Группа |
| 4 | `app.desert4117.clementine4062.Share` | Группа |
| 5 | `app.desert4117.clementine4062.Widget` | Группа |
| 6 | `app.desert4117.clementine4062.SiriIntents` | Группа. Прошу проверить поддержку Intents с SiriKit в основном приложении |
| 7 | `app.desert4117.clementine4062.BroadcastUpload` | Группа |
| 8 | `app.desert4117.clementine4062.WidgetRuntime` | Отдельный профиль для ExtensionKit с совместимостью Enhanced Security. Общая группа для этой цели не нужна |

Для всех целей нужен `application-identifier = 6W5YZYQ73R.<точный Bundle ID из таблицы>` и `com.apple.developer.team-identifier = 6W5YZYQ73R`. Стандартный доступ каждой цели к своему Keychain должен сохраняться. Для основного приложения прошу проверить следующие значения.

- `aps-environment = production`
- `com.apple.developer.usernotifications.communication = true`
- `com.apple.developer.usernotifications.time-sensitive = true`
- `keychain-access-groups` разрешает `6W5YZYQ73R.app.desert4117.clementine4062` (в профиле допустима стандартная маска `6W5YZYQ73R.*`)
- `com.apple.developer.siri = true` при заказе поддержки полноценных запросов Siri в строке 6

Для строки 8 прошу проверить совместимость с настройками подписи из [приложения к заявке](GHOSTGRAM-EXTENSION-SIGNING.md#widgetruntime). Если есть ограничения, исключите строку 8 из расчёта основного комплекта.

Не требуется давать расширениям приватную группу Keychain основного приложения. Отдельные APNs для расширений, Notification Filtering, Network Extension и доступ к серверам не запрашиваются. Если выделенная группа недоступна, прошу сообщить об этом до заказа и не менять Bundle ID. Нужны файлы `.mobileprovision` через защищённый канал. Пароль, приватный ключ, Apple ID, коды входа и APNs-ключ для этой проверки не передаются.
