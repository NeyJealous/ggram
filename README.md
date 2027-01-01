# Ghostgram Personal для iPhone

Ветка `push-beta` собирает Ghostgram Lite на базе [официального коммита 3d21282c](https://github.com/ichmagmaus111/ghostgram/commit/3d21282cdfde03d8f0abf18cb98a35954b87b256). Репозиторий хранит сценарии сборки и изменения для персональной версии. Полная копия исходников загружается на раннере.

- [Сборка №19, проверка IPA и диагностика APNs](GHOSTGRAM-PERSONAL-19.md)
- [Отчёт, ограничения, проверки и откат](GHOSTGRAM-PERSONAL-BUILD-REPORT.md)
- [Установка и проверка уведомлений на iPhone](IPHONE_SETUP.md)
- [Варианты подписи расширений](GHOSTGRAM-EXTENSION-SIGNING.md) и [заявка продавцу](GHOSTGRAM-SELLER-REQUEST.md)
- [Запуски Actions](https://github.com/NeyJealous/ggram/actions/workflows/personal-ipa-v2.yml?query=branch%3Apush-beta)

## Запуск

Только владелец запускает сборку. Выберите **Actions → Build personal Ghostgram IPA v2 → Run workflow → push-beta**. Для GitHub CLI используйте следующую команду.

```sh
gh workflow run personal-ipa-v2.yml -R NeyJealous/ggram --ref push-beta -f telegram_api=test
```

Сценарий проверяет Xcode 27.1, Metal, submodules, официальные GGPatches и Swift-код, собирает Xray и вызывает GGBuildRelease.sh. С 31.12.2026 репозиторий публичный. В Artifacts на 14 дней попадают только зашифрованный age файл IPA и SHA-256 открытого IPA. Отфильтрованные логи шифруются отдельно на 7 дней. Закрытый ключ расшифровки остаётся у владельца вне Git. Устаревший workflow в main для этой сборки запускать нельзя. Публикации в Releases нет.

## Подпись и API

Для подписи используются три [Actions Secrets](https://github.com/NeyJealous/ggram/settings/secrets/actions) — `GG_P12_BASE64`, `GG_P12_PASSWORD` и `MAIN_PROFILE_BASE64`. Для уже настроенного репозитория повторная загрузка не нужна. Файл `ci/profile.py` сверяет отпечатки профиля и сертификата. При продлении сначала проверьте новую пару, её Team ID, Bundle ID, разрешения и список устройств, затем обновите отпечатки вместе с секретами. Не публикуйте IPA, профиль, ключи или пароли.

В №19 параметр `telegram_api=test` выбирает API ID 8 и секрет `GG_TEST_API_HASH`. Для своего приложения задайте **оба секрета** `TG_API_ID` и `TG_API_HASH` и выберите `telegram_api=personal`. При неполной паре в этом режиме сборка остановится. Автоматического перехода на тестовые данные нет. Смена API требует новой сборки и может потребовать повторного входа. [Правила Telegram](https://core.telegram.org/api/obtaining_api_id) и [настройка отправки push](https://core.telegram.org/api/push-updates).

Скрипт `setup-windows.ps1` предназначен только для замены секретов вручную. Он принимает пути `-P12Path` и `-ProfilePath`, запрашивает пароль скрытым вводом и передаёт значения в GitHub CLI через стандартный ввод. Флаг `-SetTelegramApi` дополнительно меняет оба секрета Telegram, `-RunWorkflow` запускает сборку на `push-beta` с режимом test по умолчанию. Для собственной пары выбирайте personal отдельно в Actions. Не запускайте скрипт для обычной пересборки.
