# Сборка Ghostgram только с iPhone (без ПК и Mac)

Всё делается из **Safari**, стандартных **Команд (Shortcuts)** и приложения **Файлы**. Исходники собираются на macOS-сервере GitHub Actions. Приложение GitHub для iOS может скрывать настройки: открывай ссылки в Safari, при необходимости через кнопку **аА → Запросить настольный веб-сайт**.

> Никогда не добавляй .p12, .mobileprovision, пароль, api_hash или их Base64-представление в репозиторий / Issues / workflow_dispatch inputs / чат. Перед добавлением Secrets убедись, что репозиторий **Private**.

## Шаг 1. Переключить ggram в Private

Открой [настройки репозитория](https://github.com/NeyJealous/ggram/settings) → внизу страницы **Danger Zone → Change repository visibility → Make private**. Пройди подтверждения. Инструкция GitHub: https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/setting-repository-visibility.

## Шаг 2. Telegram API — не нужен для первой тестовой сборки

Workflow уже настроен: если ты не заполнил оба поля `TG_API_ID` и `TG_API_HASH`, используется официальный тестовый API Telegram-iOS — `api_id=8` и публичный sample hash. **Ничего не регистрируй на my.telegram.org прямо сейчас**. Telegram ограничивает этот API; тестовый режим не предназначен для постоянного использования. Документация: https://core.telegram.org/api/obtaining_api_id.

Позднее, когда регистрация заработает, можно будет добавить свой `TG_API_ID` как Actions Variable и `TG_API_HASH` как Actions Secret. Они должны быть заданы одновременно.

## Шаг 3. Подготовить сертификаты в «Файлах»

Сохрани оба исходных вложения из этого чата в приложение **Файлы → На iPhone** (или iCloud Drive): файл `.p12` и файл `.mobileprovision`. Используй именно бинарные оригиналы, не текстовое превью.

GitHub Secrets принимают текст. Чтобы безопасно преобразовать бинарный файл в Base64 прямо на iPhone, в стандартных **Командах** создай команду «Файл в Base64» с тремя действиями:

1. **Выбрать файл** / Select File (выбор нескольких отключён).
2. **Кодировать в Base64** / Base64 Encode (режим Encode).
3. **Скопировать в буфер обмена** / Copy to Clipboard.

Запусти команду и выбери сначала `.p12`. Текст попадёт в буфер обмена. Никуда публично его не вставляй.

## Шаг 4. Добавить три GitHub Actions Secrets

Открой [Secrets → Actions](https://github.com/NeyJealous/ggram/settings/secrets/actions) → **New repository secret**. Введи точное имя и значение.

| Имя секрета | Что вставить |
|---|---|
| `P12_BASE64` | Результат команды Base64 для файла `.p12` |
| `P12_PASSWORD` | Пароль твоего P12 |
| `MAIN_PROFILE_BASE64` | Результат той же команды Base64, но выбери `.mobileprovision` |

Для каждого секрета нажми **Add secret**. Важно: при создании второго Base64 повторно запусти «Файл в Base64» с профилем; не вставляй ту же строку второй раз.

**Переменные TG_API_ID и TG_API_HASH сейчас не нужны.** Проверь названия всех трёх Secrets. GitHub скрывает содержимое сохранённых секретов, это нормально.

## Шаг 5. Запустить сборку и скачать IPA

Открой [Build personal Ghostgram IPA](https://github.com/NeyJealous/ggram/actions/workflows/personal-ipa-v2.yml) → **Run workflow** → ветка `main` → **Run workflow**.

Если кнопку не видно, открой страницу в режиме настольного сайта. Когда сборка завершится успешно, файл `Ghostgram-Lite-<номер>.ipa` появится в [Releases](https://github.com/NeyJealous/ggram/releases). Внутри workflow настроена обязательная проверка, что репозиторий Private, сверка сертификата и provisioning profile и проверка подписи готовой IPA.

> Это ещё не гарантия успешного входа, звонков и Push: текущая Lite-сборка отключает отдельные расширения Telegram, так как пока предоставлен только один provisioning profile. Первый реальный запуск CI может выявить ошибки upstream и Bazel; их следует исправлять по журналу Actions.

### Если возникла ошибка

Открой красный запуск → задачу `build` → название упавшего шага → скопируй **только текст ошибки**, но не публикуй секреты/содержимое конфигурации или личные данные из логов. 
