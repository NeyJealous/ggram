# Ghostgram — личная IPA-сборка

Персональная сборка [Ghostgram](https://github.com/ichmagmaus111/ghostgram), уже включающего модули Swiftgram. Этот репозиторий содержит **сборочный workflow**, исходники автоматически клонируются по зафиксированному коммиту.

## Важно: сначала сделай репозиторий приватным

Сейчас `NeyJealous/ggram` **публичный**. Открой **Settings → General → Danger Zone → Change repository visibility → Private**. Workflow специально прекращает работу до использования Secrets, если репозиторий публичен: подписанная Ad Hoc IPA содержит профиль с идентификатором зарегистрированного iPhone.

Не добавляй сертификаты, профили, ключи и пароли в коммиты.

## Secrets и Variables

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