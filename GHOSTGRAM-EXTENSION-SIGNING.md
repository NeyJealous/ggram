# Расширения Ghostgram 13.5 на iPhone

[Готовый текст для продавца](GHOSTGRAM-SELLER-REQUEST.md) · [Сводный отчёт](GHOSTGRAM-PERSONAL-BUILD-REPORT.md)

**Первый заказ — два explicit-профиля Ad Hoc с выделенной App Group.** Один заменяет профиль основного приложения, второй выдаётся для Notification Service. Если цель покупки только в восстановлении доставки, сначала проверьте Lite на iPhone. Расширение запускается уже после поступления подходящего уведомления. Даже полный комплект профилей не даст серверам Telegram полномочий отправлять в этот APNs topic.

Проверено по Ghostgram [3d21282](https://github.com/ichmagmaus111/ghostgram/tree/3d21282cdfde03d8f0abf18cb98a35954b87b256) и реальному основному профилю. Исследование отдельное от запуска №18. Изменений Bundle ID, CI, Keychain и каталогов Lite в рамках исследования нет. Профилей расширений пока нет, подпись, установка и работа этих целей на iPhone не проверялись.

## Варианты

| Комплект для iPhone | Подписываемые цели | Что ещё необходимо |
| --- | --- | --- |
| Lite | 1 | Существующий профиль. Личные данные остаются в Documents |
| Только штатный Notification Service (NSE) с приложением | 2 | Новые профили 1–2 из заявки, выбор единственного расширения в Bazel и безопасное открытие общей базы |
| Также Notification Content (NCE) | 3 | Добавить профиль 3. NCE рисует интерфейс поддерживаемых категорий при разворачивании уведомления |
| Все обычные iOS-расширения | 7 | Профили 1–7. Возможность полноценных команд Siri требует отдельной проверки |
| С опциональным WidgetRuntime | 8 | Дополнительно профиль 8 и проверка Enhanced Security |
| Приложение explicit и расширения wildcard | Зависит от кода | В штатной сборке такой набор не поддержан. Для текущих шести обычных расширений он не решает задачу совместного доступа |

### Почему wildcard не подходит для полной сборки

Apple позволяет [использовать wildcard для целей без специфических возможностей](https://developer.apple.com/library/archive/qa/qa1713/_index.html). Доступные возможности зависят от [вида App ID и членства команды](https://developer.apple.com/help/account/identifiers/register-an-app-id/). Для изолированной цели без особых прав теоретически возможна смешанная схема с отдельным подходящим wildcard-профилем той же команды и сертификата. Нужно отдельно подтвердить, что Apple разрешает конкретную цель, подпись и установку на этом устройстве. Идентификатор основного приложения в текущем профиле точный, дочерние Bundle ID в него не входят.

1. `6W5YZYQ73R.*` в **keychain-access-groups** разрешает конкретные группы Keychain при подписании. Идентичную строку в **application-identifier** проверяют отдельно. Эти поля выполняют разные функции. В самой подписи у каждой цели должен быть конкретный App ID. См. [Apple TN3125](https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles).
2. В официальном Python-коде отсутствует подбор по маске. Замена имени файла не меняет его содержимого. Ни общая маска команды, ни маска дочерних целей не создают требуемые файлы в каталоге Bazel.
3. Шесть обычных целей используют общий контейнер. Нужна разрешённая [App Group](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.application-groups) у приложения и всех её участников. Для заказа нужны явные App ID. Подмена прав в XML не даст доступа к группе.

## Один Notification Service

iOS допускает собственное изолированное NSE без общей группы и общего Keychain. Оно может изменить доступные поля или вернуть исходный контент через обработчик завершения. У него нет доступа к приватной базе Lite в Documents. Возможный отдельный эксперимент — минимальное NSE с обезличенным маркером на тестовом уведомлении. Такой код не реализован. Без общего канала его внутренний журнал не появится сам в основном приложении.

[Apple описывает условия запуска](https://developer.apple.com/documentation/usernotifications/modifying-content-in-newly-delivered-notifications) — доступный пользователю alert, словарь `aps.alert` с заголовком и текстом, `aps.mutable-content = 1`. Чистый фоновый push, VoIP и обычное сообщение без этого флага не являются проверкой NSE. Само расширение не регистрирует отдельный APNs-токен. NCE для его запуска не требуется.

В [штатном обработчике Ghostgram](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/NotificationService/Sources/NotificationService.swift#L802-L845) вычисляется `group.app.desert4117.clementine4062`, настраивается PasscodeCore, затем открываются контейнер, `telegram-data`, метаданные аккаунтов и параметры шифрования. Если URL контейнера отсутствует, инициализация обработчика прекращается. [Путь завершения и тайм-аут](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/NotificationService/Sources/NotificationService.swift#L2719-L2781) допускают возврат исходного содержимого. Штатная расшифровка, выбор аккаунта и правила Ghostgram без данных недоступны.

**Общий Keychain.** Отдельную общую запись в `keychain-access-groups` заказывать не нужно. [Apple разрешает использовать App Group для Keychain на iOS](https://developer.apple.com/documentation/security/sharing-access-to-keychain-items-among-a-collection-of-apps). [PasscodeCore](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/submodules/PasscodeCore/Sources/Passcode.swift#L72-L128) явно выбирает её для общих записей, а биометрические оставляет приложению. [BuildConfig](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/submodules/BuildConfig/Sources/BuildConfig.m#L368-L461) использует для параметров базы файл в корне данных. Простое открытие общего Keychain при разных файловых контейнерах проблему не решит. Приватный Keychain основной цели не нужно раздавать расширениям.

## Что запрашивает каждая цель

Общее для всех — действующая [подпись Ad Hoc](https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile/), правильные Team ID и application-identifier, доступ к собственному Keychain в рамках профиля, без отладочного доступа. В колонке прав перечислены дополнительные потребности именно кода Ghostgram. Наличие возможности в профиле проверяют отдельно от её присутствия в подписанном файле.

| Суффикс Bundle ID | Имя профиля после сортировки | Дополнительные права и обоснование |
| --- | --- | --- |
| Без суффикса | Telegram | Существующие production APNs, приватный Keychain, Communication и Time Sensitive. Для совместной работы добавить App Group. Для Siri см. ниже |
| [.NotificationService](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/NotificationService/Sources/NotificationService.swift#L813) | NotificationService | App Group для аккаунтов и обработки сообщений. Собственные Push Notifications, Siri и Filtering для базового запуска не требуются |
| [.NotificationContent](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/NotificationContent/NotificationViewController.swift#L28) | NotificationContent | App Group для отображения содержимого из данных аккаунта |
| [.Share](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/Share/ShareRootController.swift#L38) | Share | App Group для выбора аккаунта и отправки. Право задано также в [Bazel](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/BUILD#L1197-L1212) |
| [.Widget](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/WidgetKitWidget/TodayViewController.swift#L85) | Widget | App Group для общих данных и PasscodeCore |
| [.SiriIntents](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/SiriIntents/IntentHandler.swift#L73) | Intents | App Group для аккаунтов. Siri для полноценной поддержки голосовых команд включается в основной цели |
| [.BroadcastUpload](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/BroadcastUpload/BroadcastUploadExtension.swift#L325) | BroadcastUpload | App Group для обмена с процессом приложения. При недоступном контейнере трансляция завершается с ошибкой |
| [.WidgetRuntime](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeExtension/extension.bzl) | WidgetRuntime | Отдельный механизм ExtensionKit, без App Group в шаблоне. См. ниже |

В [основной цели](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/BUILD#L567-L635) Siri условно включается параметром `enable_siri`. Для команд за пределами Shortcuts следует разрешить `com.apple.developer.siri` у приложения и проверить SiriKit на устройстве. [Требование Apple для App Store](https://developer.apple.com/documentation/xcode/configuring-siri-support) нельзя трактовать как доказательство отказа установки Ad Hoc. [Communication Notifications](https://developer.apple.com/documentation/usernotifications/implementing-communication-notifications) включаются у приложения. Использование INSendMessageIntent в NSE само по себе не требует заказа полного SiriKit. В персональной версии важно сохранить оба уже доступных права уведомлений при переходе на полную подпись. Оригинальный шаблон коммуникаций зависит от Bundle ID.

Таким образом, среди шести штатных расширений нет полностью полезной цели, которой достаточно изолированного контейнера. WidgetRuntime обходится без общей группы, но использует особые настройки подписи. Встроенные framework, включая GGXrayCore и WidgetRuntimeFramework, подписываются внутри приложения и не требуют отдельного provisioning profile. Опциональное [приложение Apple Watch](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/BUILD#L2082-L2099) исключено из комплекта для iPhone.

## WidgetRuntime

[Шаблон подписи](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeExtension/extension.bzl) задаёт следующие значения. Это данные для проверки совместимости системных механизмов безопасности. Не все параметры обязательно заказываются как отдельная услуга Apple Developer.

| Ключ | Тип и значение |
| --- | --- |
| `com.apple.security.hardened-process` | Boolean true |
| `com.apple.security.hardened-process.dyld-ro` | Boolean true |
| `com.apple.security.hardened-process.enhanced-security-version-string` | String `1` |
| `com.apple.security.hardened-process.hardened-heap` | Boolean true |
| `com.apple.security.hardened-process.checked-allocations` | Boolean true |
| `com.apple.security.hardened-process.platform-restrictions-string` | String `2` |

Регистр суффикса важен. `.WidgetRuntime` обозначает Bundle ID расширения, `widgetRuntime` встречается в обозначении точки расширения. Для показа уведомлений эта цель не нужна. Наличие профиля не гарантирует выбор отдельного процесса для виджетов. В [правиле сборки](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/BUILD#L2099-L2114) отдельно отмечено управление на стороне сервера.

## Как собирается несколько профилей

[Сценарий релизной сборки](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/build-system/GGBuildRelease.sh) передаёт каталог `build-system/ghostgram-codesigning` в Make.py. В `profiles/` должны лежать отдельные файлы с окончанием `.mobileprovision`. [BuildConfiguration.py](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/build-system/Make/BuildConfiguration.py#L151-L221) читает CMS через OpenSSL, сопоставляет точный суффикс поля application-identifier с таблицей и копирует файл в каталог профилей Bazel. Окружение APNs берётся из основного профиля. [Make.py](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/build-system/Make/Make.py#L455-L515) отдельно проверяет присутствие WidgetRuntime.

Проверка локальным модульным тестом вызвала функции `copy_profiles_from_directory` и `resolve_aps_environment_from_directory` без изменения кода сборщика. Вывод OpenSSL заменялся тестовыми данными, входные файлы были пустыми. Проверялась только маршрутизация имён, действительных профилей расширений в тесте не было.

| Входные идентификаторы | Результат |
| --- | --- |
| Восемь точных ID из заявки | Все восемь правильно распределены |
| Основной и NotificationService | Telegram и NotificationService |
| Основной, `6W5YZYQ73R.*`, `6W5YZYQ73R.app.desert4117.clementine4062.*` | Только Telegram |
| Две те же маски без основного | Нет профилей, окружение APNs не определено |
| Дубль основного, NotificationServiceV1 и widgetRuntime | Только Telegram. Дубли попадают в один путь, неизвестные суффиксы игнорируются |

[Обычный набор Bazel](https://github.com/ichmagmaus111/ghostgram/blob/3d21282cdfde03d8f0abf18cb98a35954b87b256/Telegram/BUILD#L2152-L2171) включает шесть расширений с опциональным седьмым. Переключатель disableExtensions убирает весь список. Для одного NSE потребуется отдельно выбрать `NotificationServiceExtensionv1` в списке вложенных целей. Суффикс профиля остаётся `.NotificationService`. Одной загрузки двух профилей в текущий Lite CI недостаточно.

В [rules_apple](https://github.com/ali-fareed/rules_apple/blob/485016eb5b0948cc17307064e7977a6d68e94046/apple/internal/entitlements_support.bzl#L149-L174) при отсутствии явно заданного файла прав [значения извлекаются из профиля](https://github.com/ali-fareed/rules_apple/blob/485016eb5b0948cc17307064e7977a6d68e94046/tools/provisioning_profile_tool/provisioning_profile_tool.py#L125-L137). Для полной версии нужно заранее ограничить разрешения каждой цели, отклонить дубли и проверить реальные подписанные entitlements каждого исполняемого файла. Наличие всех файлов в каталоге не заменяет проверку CMS, срока действия, сертификата и устройств.

## Переход без потери данных

Текущий профиль допускает пять групп с префиксом `group.b91ad4e71d5598f1.` и номерами 1–5. Они не совпадают с вычисляемой группой приложения. Повторное использование одной из них возможно только после подтверждения изоляции и прав каждой цели, отдельной переработки выбора контейнера и проверки связи приватного Keychain с Bundle ID в PasscodeCore. Если у продавца нет возможности выделить группу только под эти цели, безопаснее сохранить Lite. Передача постороннему приложению доступа к общей базе опасна для аккаунтов.

1. До изменений сохранить рабочую Lite и резервную копию устройства. В отдельной сборке с тем же Team ID, App ID Prefix и Bundle ID проверить доступ к исходному приватному Keychain. Для расширений восстановить штатную логику PasscodeCore. Оставить биометрию в приватной области.
2. Не переключать базу простым изменением пути. Сначала на тестовых данных обеспечить согласованный снимок при остановленных процессах записи, учесть связанные файлы базы, ключевой материал и настройки. Проверить чтение общей копии и код-пароль до переключения. До готовности копии расширения не должны открывать базу.
3. Подтвердить сценарии прерывания миграции и возврата, затем проверить запуск, сохранность сессий, локальной истории и блокировки. После новых записей возврат к старой копии может потерять изменения. Установка прежнего IPA не восстанавливает состояние базы.
4. Отдельно проверить подпись каждого расширения и фактическую доставку [по инструкции](IPHONE_SETUP.md). Для проверки NSE нужен именно подходящий payload. Отсутствие такого теста оставляет результат неопределённым.

Миграция не выполнялась. В работающем варианте Lite по-прежнему используется путь сборки №14.
