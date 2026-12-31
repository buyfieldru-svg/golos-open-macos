# Golos Open

A small macOS menu-bar dictation client based on the original Golos project. Hold a selectable modifier, speak Russian, release it, and insert the recognized text into the same foreground application. This is an **initial source preview**, not a binary release or an exact reproduction of a separately installed Golos version.

## Русский

Golos Open — приложение голосового ввода для macOS. Исходный интерфейс HUD и список горячих клавиш перенесены из собственного Golos, облачный обмен и разрешения переработаны для публичной версии. По умолчанию диктовка выключена. Никаких обращений к API при запуске.

### Требования и сборка

- macOS 12 или новее, Xcode Command Line Tools или Xcode с совместимым Swift/SDK. Архитектура выбирается на текущем Mac (`x86_64` или `arm64`).
- Для распознавания нужен Интернет и свой ключ [Groq](https://console.groq.com/keys). Тарифы и ограничения зависят от вашего аккаунта; проект не обещает бесплатное использование.
- Сначала выполните автономные синтетические проверки, затем соберите приложение (Python 3 нужен только для дополнительного аудита исходников):
  ```sh
  python3 scripts/check-source.py
  ./scripts/test.sh
  ./scripts/build.sh
  ```
- Скрипт сборки создаёт только `.build/GolosOpen.app`. Он не устанавливает и не запускает приложение. Если результат уже существует, переместите его самостоятельно перед новой сборкой.
- При желании скопируйте это приложение в свою папку Applications и откройте самостоятельно. Публичная версия имеет отдельное имя и bundle ID, не должна заменять другие приложения Golos. Сборка ad-hoc; после пересборки macOS может повторно запросить разрешения.
- Для удаления завершите Golos Open, удалите только его собственную копию .app и при необходимости отзовите права в Системных настройках → Конфиденциальность и безопасность.

### Как работает

1. Откройте меню Golos Open и выберите **Enable cloud dictation…**.
2. Прочитайте уведомление об отправке записи в Groq; введите свой ключ в защищённое поле. Ключ хранится только в памяти текущего сеанса.
3. Разрешите микрофон и универсальный доступ (Accessibility), когда macOS спросит. Без явного включения приложение не запрашивает этих прав.
4. Выберите клавишу и модель Whisper. Зажмите клавишу, произнесите фразу и отпустите. Короткая дозапись 0,7 с; максимум 60 с: если клавиша всё ещё удерживается или рекордер неожиданно остановился, запись отменяется без отправки. Любая другая клавиша во время записи отменяет её.
5. Перед записью проверяется доступное через Accessibility редактируемое поле и его окно. Изменение фокуса отменяет запись или запрос; перед отправкой и вставкой сверяется точное AX-поле, окно и процесс. При недоступной идентичности, защищённом поле или Secure Input приложение отказывается от работы. Текст вставляется Unicode-событиями, без Return, Tab, команд и буфера обмена.
6. **Disable cloud dictation** отменяет дальнейшую запись и активный запрос по возможности, убирает ключ из памяти. Уже отправленную поставщику запись отозвать невозможно.

### Конфиденциальность и ограничения

- Обрабатывается русская речь; используется официальный endpoint Groq и модели Whisper Large v3 / Turbo. Один принятый фрагмент — один запрос, без автоматического повторения или платной проверки ключа.
- Микрофон работает только при нажатии выбранной клавиши в явно включённом сеансе. Для отмены используются события других клавиш, но их содержимое не сохраняется и не передаётся. Приложение не ведёт журнал текста, клавиш, аудио или ответов API.
- Временная WAV-запись находится в уникальном каталоге с правами 0700; каталог удаляется до отправки. Ошибка удаления блокирует отправку и новые записи, выключает облачный сеанс; приложение сохраняет идентичность собственного каталога для явной повторной очистки. Обычный выход отменяется, пока очистка не завершена; принудительное или аварийное завершение во время записи может оставить временный файл до очистки ОС.
- Буфер обмена не читается и не изменяется; Unicode-вставка поддерживается не всеми приложениями. Проверяются PID, идентичность окна и конкретного AX-поля, без чтения содержимого поля; если приложение не поддерживает доступное редактируемое поле/уведомления AX, диктовка не стартует. Работа AX на разных приложениях ещё не проверена в реальном использовании. Некоторые терминалы и удалённые рабочие столы могут не принимать события; не диктуйте пароли, ключи или чувствительные данные.
- Groq получает аудио, ключ в заголовке и параметры запроса. Обращайтесь к условиям и политике обработки данных поставщика. Проект не управляет его сроками хранения и не обещает нулевую стоимость.
- Локальный Whisper, дополнительная правка Claude и особая синхронизация буфера Microsoft Remote Desktop не входят в этот первоначальный публичный вариант. Они должны добавляться только с отдельными проверками безопасности.

## English

Golos Open is a macOS menu-bar push-to-talk dictation **source preview**. The HUD and modifier-key choices derive from the original Golos project. Russian speech is transcribed via Groq’s documented Whisper audio transcription endpoint after explicit session consent.

### Build and use

Requirements: macOS 12+, a compatible Swift/Xcode toolchain, Internet access, and your own Groq key. The build uses the native architecture; Intel/Apple Silicon support is intended but each build must be independently verified.

```sh
./scripts/test.sh
./scripts/build.sh
```

The build produces `.build/GolosOpen.app` and does not install or launch anything. Copy only this app to your Applications folder if desired. The app has its own bundle identifier, distinct from existing Golos installs. To uninstall, quit it, remove only that app and revoke its permissions in macOS Settings if desired.

Choose **Enable cloud dictation…**, read the disclosure, enter your own API key, and grant microphone/Accessibility permissions. Hold the selected modifier in an application, speak, and release; The 60-second cap and an unexpected recorder stop cancel without upload. Other key presses cancel active recording. Only a genuine matched key release can send audio. Disable to stop the session. The key remains only in memory until disabling/quitting. There is no automatic provider key check, automatic retry, telemetry or transcript logging.

### Privacy / current limitations

Audio is sent to Groq only after opt-in, using its documented HTTPS endpoint, and may incur account charges. Temporary audio resides in a unique private directory, deleted before upload. If exact cleanup fails, cloud is disabled and no new recording or upload is allowed until the owned directory is retried. Normal quit is blocked until pending cleanup succeeds; forced termination or a crash during recording can leave a temporary file for OS cleanup. No clipboard reading or writing. A recording requires an observable editable AX field and window; the app checks exact field/window/process identity, never reads field content, and cancels on AX focus notifications, workspace activation or periodic drift checks. Secure Input, unsupported controls or a changed target refuse upload/insertion; a request already sent cannot be recalled. Live AX behaviour on different applications remains unverified in this source preview. Do not dictate secrets into this tool. The cloud provider sees the audio and may process/store it under its own terms. Model availability and prices can change.

This initial public branch does not include local Whisper, Claude text correction, or remote-desktop-specific clipboard handling. It does not replace a separately installed Golos app or claim binary parity with it. No third-party executable, model weights, credentials, recordings, private history, or user configuration are included.

## Development / maintenance

- Bug reports: describe OS version, architecture, toolchain, selected model, and reproducible steps without any audio, dictation text, key, or personal logs.
- Before release: run the offline synthetic tests and build, review privacy/permissions, then explicitly validate user-authorized recording and insertion on a test machine. Do not test a real provider account automatically.
- Current build validation status is documented in `RELEASE-STATUS.md`. No support promises beyond tested evidence.
- Official references: [Groq Speech to Text](https://console.groq.com/docs/speech-to-text) and [API reference](https://console.groq.com/docs/api-reference).
- See [LICENSE](LICENSE).

