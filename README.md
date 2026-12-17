# Better Clipboard

Free, open-source clipboard history for **macOS and Windows**, with an optional shared clipboard and file/folder transfer over your local network. **0.5.0-beta.1** adds LAN file & folder transfers, independent Clipboard/Files toggles and per-device pause.

**English** | [Русский](#русская-версия) | [Pairing guide / Сопряжение](docs/PAIRING.md)

![Clipboard history](docs/screenshots/panel.png)

Bottom position (a strip of cards):

![Bottom strip](docs/screenshots/strip.png)

## New in 0.5 beta

- **LAN file and folder transfer (`files-v1`)**: copy files or nested folders in Finder (`⌘C`) or Explorer (`Ctrl+C`) and paste them natively (`Ctrl+V` / `⌘V`) on another paired device over mutual TLS 1.3. Supports empty directories, Cyrillic paths, streaming progress cards with speed/ETA, **Cancel** and **Retry**, and `SHA-256` verification without blocking text/PNG sync.
- **Independent toggles**: **Clipboard** (text/PNG, on by default) and **Files** (files/folders, off by default) can be toggled independently in Devices and Settings.
- **Per-device pause**: pause or resume exchange with an individual paired device (`⏸` / `▶`); pause state persists across restarts.
- **Clipboard & cache protection**: newer local copies are never overwritten by background file downloads, active clipboard files are protected from eviction, and `partial-*` staging directories are cleaned up automatically.
- Pair nearby devices once: compare the code and confirm on **both** screens. Saved public-key trust lets them reconnect when addresses change; no cloud account is required.
- **Offline** closes networking. **Manual** sends a selected history item with right-click → Send to… → device. **Online** automatically shares newly copied items according to your Clipboard/Files toggles.
- Filter received history by device name, together with search and pinned items. A first-launch wizard guides the required permissions.
- Devices need a reachable local network and suitable firewall permissions; VPN networks may restrict discovery or connections.

### Current interface and pairing

![Launch choice after successful Mac installation — preview](docs/screenshots/installer-finish.png)

[Step-by-step Mac ↔ Windows pairing guide](docs/PAIRING.md): open Devices on both computers, compare the code, confirm on **both** screens, then choose Manual or Online. No invitation key is needed for a saved pair.

The native macOS screens below use demonstration devices/history, not personal data or a live pairing code.

![Devices, connection status and sharing modes](docs/screenshots/current-devices.png)

<img src="docs/screenshots/current-history.png" alt="Current history" width="340"> <img src="docs/screenshots/current-source-filter.png" alt="Received history filtered by sender" width="340">

Windows0.4.0-beta.3 captures Win for quick-paste only while history has focus; releasing it without a digit is handled without invoking Start. Numeric hints are compact and highlight while the modifier is held. Keyboard state regressions passed; physical-key verification is still requested during beta testing.

## Features

- Global hotkey (default **⇧⌘V**, configurable) opens the history as a **narrow column at the edge of the screen** (right by default; left, or a **strip of cards along the bottom**, in Settings); the same key closes it.
- Remembers **text, links, images (screenshots) and files**, with a **large thumbnail** for every image.
- **⌘1 … ⌘9** pastes the Nth item instantly: ⌘1 is the last thing you copied. Hold **⌘** and the numbers light up in large badges.
- Search as you type, **↑ / ↓** and **Enter** to paste, **click** to paste, right-click menu.
- **Pin** items (⌘P) so they are never removed; **⌘⌫** deletes an item.
- **Works with [Better Screenshot](https://github.com/chop0r/better-screenshot)**: click the **pencil** on an image or right-click → *Edit in Better Screenshot* to open it in the editor — annotate, blur, crop, copy again.
- Pleasant **copy sound** with a choice of 10 sounds (or off) in Settings.
- Ignores passwords: skips items that password managers mark as secret (1Password, Bitwarden, KeePassXC, …). **Pause recording** from the menu bar at any time.
- **Universal Clipboard** (iPhone → Mac) is picked up too, see the note below.
- **Auto-clean**: remove items older than 24 hours / 7 days / 30 days (or never) in Settings; pinned items are always kept. History size 50–1000 items, stored only on your Mac (`~/Library/Application Support/Better Clipboard`).
- **Launch at login** (on by default after the first run), 8 languages: English (default), Русский, Українська, Deutsch, Français, Español, 简体中文, 日本語 (translations made with AI; corrections welcome).

## Install

Optional: both installers can also install Better Screenshot. Leave the checkbox off if you already have the editor.

1. Download **Better-Clipboard-0.5.0-beta.1-macOS.dmg** or **Better-Clipboard-0.5.0-beta.1-Windows-Setup.exe** from [the beta release](https://github.com/chop0r/better-clipboard/releases/tag/v0.5.0-beta.1).
2. **macOS15+ (Apple Silicon / Intel):** open the DMG and **Install Better Clipboard.app**. It uses the standard macOS package installer with administrator approval. Better Screenshot is optional (unchecked). After success, choose **Launch Better Clipboard** and click **Finish**, or leave it off.
3. **Windows11:** run Setup.exe. It installs per user, creates a Start menu entry and supports removal through Installed apps. The installer offers Install Better Screenshot as an optional unchecked task. The final page offers Launch Better Clipboard; silent installation does not launch it. Follow the LAN permission wizard if sharing is needed; local history works without network access.

These beta installers are not Developer ID/Authenticode signed or notarized. The operating system may ask you to review the publisher. No security settings are changed automatically. History, preferences and paired-device keys are preserved across installer updates/uninstall; removing the app does not erase your history.

For a clean switch from older portable copies, quit them and remove their old autostart entry before installing. Do not run two copies against the same history directory. This is a beta: independent Mac/Windows transfer, normal paste and reconnect acceptance is still incomplete; do not rely on automatic sharing for critical content.

The app lives in the menu bar (clipboard icon) and has no Dock icon.

## Notes

- Better Screenshot is a separate free app. If it is not installed, the pencil offers its download page or opens the image in your default app.
- Only **plain text** is kept for text items (formatting is not preserved).
- **Universal Clipboard:** what you copy on an iPhone / iPad (same Apple ID, Handoff on) appears on the Mac's clipboard, and Better Clipboard records it like any other copy. The full existing history is **not** synced between devices; it only contains what passed through this Mac's clipboard. Large images from the iPhone may take a few seconds to arrive.

## Build from source

macOS: Swift 5.9+ (Command Line Tools) and Go1.26+. Windows: see [Windows build and installer instructions](windows/README.md).

```bash
./build.sh              # builds "Better Clipboard.app"
./package.sh 0.5.0-beta.1      # universal .dmg installer in dist/
```

## Links

- Source code: [github.com/chop0r/better-clipboard](https://github.com/chop0r/better-clipboard)
- Author: [@chop0r](https://github.com/chop0r)
- Screenshots and screen recording: [Better Screenshot](https://github.com/chop0r/better-screenshot)

## Support the author

The app is free. If it is useful to you and you want to say thanks: [DonationAlerts](https://www.donationalerts.com/r/chopor). Thank you!

## Made with AI

This project was created with the help of an AI assistant (Claude by Anthropic) under the author's direction. As with any software, read the code and test it before relying on it.

## License

[MIT](LICENSE) — use it freely.

---

<a id="русская-версия"></a>

# Русская версия

[↑ English](#better-clipboard)

![История буфера обмена](docs/screenshots/panel.png)

Положение «снизу» (лента карточек):

![Лента снизу](docs/screenshots/strip.png)

История буфера обмена для **macOS и Windows**. В **0.5.0-beta.1** добавлены передача файлов и папок по локальной сети, независимые галочки «Буфер» и «Файлы», а также пауза отдельных устройств. Бесплатно и с открытым кодом.

Свяжите устройства один раз: сравните код и подтвердите **на обоих экранах**. «Офлайн» отключает сеть; «Принудительно» — отправка выбранной записи через ПКМ → «Отправить на…»; «Онлайн» — автоматический обмен новыми копиями.
- **Передача файлов и папок (`files-v1`)**: копируйте файлы, несколько элементов и вложенные/пустые папки в Finder (`⌘C`) или Проводнике (`Ctrl+C`) и вставляйте штатно (`Ctrl+V` / `⌘V`) на другом устройстве. Потоковая передача чанками с проверкой `SHA-256` не блокирует обмен текстом и скриншотами; в окне устройств отображаются прогресс, скорость, оставшееся время, кнопки **«Отмена»** и **«Повторить»**.
- **Независимые настройки**: **«Буфер»** (текст/PNG, вкл. по умолчанию) и **«Файлы»** (выкл. по умолчанию) переключаются раздельно.
- **Пауза отдельных устройств**: кнопка `⏸` / `▶` приостанавливает обмен только с выбранным устройством (сохраняется после перезапуска).
- **Защита буфера и кэша**: более свежий локальный буфер не перезаписывается фоновой загрузкой; файлы в активном буфере защищены от автоочистки кэша (`8 ГиБ`, `24 ч`), а временные `partial-*` удаляются при отмене, обрыве или старте.
- Полученное в истории можно отфильтровать по имени устройства. Новые экраны показаны выше с демонстрационной историей.

## Сопряжение и общий буфер

[Пошаговая инструкция с новыми экранами](docs/PAIRING.md). Откройте устройства на Mac и Windows, выберите соседа, сравните код и подтвердите **на обоих экранах**. После «Подключено» режим «Онлайн» передаёт новые текст/PNG, «Принудительно» позволяет отправить выбранную запись через ПКМ. В истории можно фильтровать полученное по имени компьютера. Старые BC1-приглашения остаются в расширенном разделе.

В Windows исправлена обработка Win при открытой истории и уменьшены цифровые подсказки. Обычная клавиша Win вне истории остаётся системной. Физическую клавиатуру проверьте при beta-тестировании: автоматические проверки состояния клавиш её не заменяют.

## Возможности

- Глобальная горячая клавиша (по умолчанию **⇧⌘V**, меняется) открывает историю **узким столбцом у края экрана** (по умолчанию справа; слева или **лентой карточек снизу** — в настройках); то же сочетание её закрывает.
- Запоминает **текст, ссылки, изображения (скриншоты) и файлы**; у каждого изображения **крупная миниатюра**.
- **⌘1 … ⌘9** мгновенно вставляет N-й элемент: ⌘1 — последнее скопированное. Если зажать **⌘**, номера загораются крупными плашками.
- Поиск прямо при вводе, **↑ / ↓** и **Enter** — вставить, **клик** — вставить, меню по правой кнопке.
- **Закрепление** элементов (⌘P): они никогда не удаляются; **⌘⌫** удаляет элемент.
- **Работает с [Better Screenshot](https://github.com/chop0r/better-screenshot)**: **карандаш** на изображении или правая кнопка → «Править в Better Screenshot» открывает его из истории в редакторе — рисовать, замазывать, обрезать, снова копировать.
- Приятный **звук копирования**: 10 звуков на выбор (или выключить) в настройках.
- Не запоминает пароли: пропускает данные, которые менеджеры паролей помечают секретными (1Password, Bitwarden, KeePassXC и др.). **Приостановить запись** можно в меню в любой момент.
- **Универсальный буфер** (iPhone → Mac) тоже подхватывается, см. примечание ниже.
- **Автоочистка**: удалять элементы старше 24 часов / 7 дней / 30 дней (или никогда) — в настройках; закреплённые остаются всегда. Размер истории 50–1000 элементов; хранится только на вашем Mac (`~/Library/Application Support/Better Clipboard`).
- **Запуск при входе** (по умолчанию включён после первого запуска), 8 языков: English (по умолчанию), Русский, Українська, Deutsch, Français, Español, 简体中文, 日本語 (переводы сделаны нейросетью, правки приветствуются).

## Установка

В обоих установщиках есть необязательная галочка **«Установить Better Screenshot»**, по умолчанию выключена. На Mac она в окне установщика.

1. Скачайте **macOS.dmg** или **Windows-Setup.exe** из [общего beta-релиза](https://github.com/chop0r/better-clipboard/releases/tag/v0.5.0-beta.1).
2. На Mac откройте DMG и **Install Better Clipboard.app**. Мастер установит приложение в «Программы» после системного подтверждения администратора. После успеха можно выбрать «Запустить Better Clipboard» и нажать «Готово». Нужна macOS15+; Apple Silicon и Intel. При первом запуске мастер поможет с разрешениями.
3. На Windows11 запустите Setup.exe. Приложение устанавливается для текущего пользователя, появляется в меню «Пуск» и удаляется через «Установленные приложения». Для обмена разрешите локальную сеть в мастере; без неё локальная история работает.

Beta-установщики пока без сертификатов Apple/Microsoft и нотариализации. Системные подтверждения остаются за пользователем. История, настройки и доверенные устройства при обновлении/удалении сохраняются. Старую portable-копию сначала закройте и уберите из автозапуска; не запускайте две копии с общей папкой истории.

Полная независимая проверка Mac ↔ Windows (передача, штатная вставка, переподключение) ещё не завершена. Для обмена нужна доступная локальная сеть; VPN и правила брандмауэра могут мешать обнаружению или соединению.

Приложение живёт в строке меню (значок буфера) и не показывается в Dock.

## Примечания

- Better Screenshot — отдельное бесплатное приложение. Если его нет, карандаш предложит страницу загрузки или откроет изображение в программе по умолчанию.
- Для текста сохраняется только **простой текст** (форматирование не сохраняется).
- **Универсальный буфер:** то, что вы скопировали на iPhone / iPad (тот же Apple ID, включён Handoff), появляется в буфере Mac, и Better Clipboard записывает это как обычное копирование. Старая история целиком между устройствами **не синхронизируется**: в ней только то, что прошло через буфер этого Mac. Большие изображения с iPhone могут идти несколько секунд.

## Сборка из исходников

Нужны Swift5.9+ (Command Line Tools) и Go1.26+. Windows: [сборка и установщик](windows/README.md).

```bash
./build.sh              # собирает "Better Clipboard.app"
./package.sh 0.5.0-beta.1      # универсальный .dmg в dist/
```

## Ссылки

- Исходный код: [github.com/chop0r/better-clipboard](https://github.com/chop0r/better-clipboard)
- Автор: [@chop0r](https://github.com/chop0r)
- Скриншоты и запись экрана: [Better Screenshot](https://github.com/chop0r/better-screenshot)

## Поддержать автора

Приложение бесплатное. Если оно вам полезно и хочется сказать спасибо: [DonationAlerts](https://www.donationalerts.com/r/chopor). Спасибо!

## Создано с помощью ИИ

Проект создан с помощью ИИ-ассистента (Claude от Anthropic) под руководством автора. Как и любое ПО, перед использованием прочитайте код и протестируйте.

## Лицензия

[MIT](LICENSE) — используйте свободно.
