# Ghostgram — личная IPA-сборка

Персональная сборка [Ghostgram](https://github.com/ichmagmaus111/ghostgram), уже включающего модули Swiftgram. Этот репозиторий содержит **сборочный workflow**, исходники автоматически клонируются по зафиксированному коммиту.

## Тестовая сборка без собственного Telegram API

**Сейчас активирован тестовый режим.** Если `TG_API_ID` и `TG_API_HASH` не заданы, workflow использует открытые тестовые значения из Telegram-iOS (`api_id=8` и соответствующий public sample `api_hash`). Получать собственный API на my.telegram.org **пока не нужно**. Существующие персональные значения (если оба заданы) имеют приоритет. Не устанавливай только одно значение: сборка специально остановится. Тестовый API ограничен Telegram и не годится для постоянной версии клиента (возможен `API_ID_PUBLISHED_FLOOD`). Официально: https://core.telegram.org/api/obtaining_api_id.

Для запуска с iPhone открой [актуальную инструкцию](IPHONE_SETUP.md): нужны только **3 Secrets** (`P12_BASE64`, `P12_PASSWORD`, `MAIN_PROFILE_BASE64`) и перевод репозитория в Private.

## 📱 Вся настройка с iPhone (без компьютера)

**[Открыть пошаговую инструкцию для iPhone](IPHONE_SETUP.md).** Нужны только Safari, приложения «Файлы» и «Команды». Они позволяют переводить бинарные P12/профиль в Base64 локально, после чего только 3 секрета подписи вводятся через веб-интерфейс GitHub. Telegram API ID/Hash для текущего тестового режима не нужны. Собирает IPA удалённый GitHub Actions на macOS, Mac тебе не нужен.

**Сначала сделай репозиторий Private:** [Settings](https://github.com/NeyJealous/ggram/settings). Не добавляй приватные данные в публичные файлы или параметры ручного запуска workflow.

## Важно: сначала сделай репозиторий приватным

Сейчас `NeyJealous/ggram` **публичный**. Открой **Settings → General → Danger Zone → Change repository visibility → Private**. Workflow специально прекращает работу до использования Secrets, если репозиторий публичен: подписанная Ad Hoc IPA содержит профиль с идентификатором зарегистрированного iPhone.

Не добавляй сертификаты, профили, ключи и пароли в коммиты.

## Самостоятельная настройка одной командой (Windows)

Официальная утилита GitHub CLI: https://cli.github.com/. После установки выполни `gh auth login`. Получи свои Telegram `api_id` и `api_hash` на https://my.telegram.org/apps (инструкция ниже). Затем скачай [setup-windows.ps1](setup-windows.ps1) в папку с сертификатами и выполни в PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File ".\setup-windows.ps1" -P12Path ".\certificate.p12" -ProfilePath ".\profile.mobileprovision" -RunWorkflow
```

Скрипт сначала переключает `NeyJealous/ggram` в **Private** и проверяет результат. Только после этого он локально читает сертификат/профиль, безопасно отправляет их в GitHub Actions Secrets, запрашивает Telegram API ID/Hash и пароль P12 и запускает workflow (если передан `-RunWorkflow`). Не запускай скрипт из незнакомого источника и проверь его содержимое перед выполнением.

### Где получить Telegram API

1. В обычном Telegram войди в аккаунт, затем открой https://my.telegram.org.
2. Получи код подтверждения в Telegram и авторизуйся.
3. Выбери **API development tools**. Если приложение ещё не создавалось, укажи произвольные название и короткое имя, выбери платформу iOS и заполни обязательные поля.
4. Сохрани свои `api_id` (цифры) и `api_hash` (32 символа). Сервис обычно допускает только один API ID на один номер телефона. Не отправляй `api_hash` в чат или публичный код.

---

## Secrets и Variables (для собственного API, необязательно в тестовом режиме)

Для тестовой сборки добавь только три секретных значения сертификата и профиля. Следующие TG-поля нужны **только при переходе на собственный API**.

Settings → Secrets and variables → Actions → New repository secret:

| Secret | Значение |
|---|---|
| `P12_BASE64` | Base64 бинарного сертификата `.p12` |
| `P12_PASSWORD` | Пароль `.p12` |
| `MAIN_PROFILE_BASE64` | Base64 бинарного `.mobileprovision` |
| `TG_API_HASH` | Собственный `api_hash` из https://my.telegram.org/apps |

Во вкладке **Variables** добавь `TG_API_ID` (числовой `api_id` с https://my.telegram.org/apps).

Base64 на Windows (PowerShell, поменяй пути):
```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes('C:\path\certificate.p12'))
[Convert]::ToBase64String([IO.File]::ReadAllBytes('C:\path\profile.mobileprovision'))
```
Вставляй значения только в приватные Repository secrets.

## Сборка

**Actions → Build personal Ghostgram IPA → Run workflow**. Используется Xcode 26.2 на `macos-26-intel` и зафиксированный исходный коммит `13a43b9068cbbaf432d4f59b8412d1d81224939b`. При успехе IPA и SHA256 появятся в Releases.

**Lite:** текущие `.p12` и один профиль подходят только для основного приложения. У исходного Telegram/Swiftgram для сохранения базы необходима App Group `group.<Bundle ID>`, которой нет в текущем профиле. Workflow адаптирует хранилище к собственной песочнице приложения и выключает шесть расширений (Share, Notification Content/Service, Siri, Widget, Broadcast Upload). Даже при `aps-environment=production` доставка Telegram Push и звонков не гарантируется без корректной серверной APNs-регистрации.

Для полной сборки понадобятся ещё шесть отдельных профилей расширений и основной профиль, разрешающий нужную App Group, от той же Apple Developer Team. Не переключай этот workflow на Full до их получения.

**Статус:** проект CI подготовлен. IPA появится после заполнения настроек и реального успешного GitHub Actions; требуется отдельно проверить установку и вход на iPhone. Соблюдай лицензии проектов и условия Telegram API.