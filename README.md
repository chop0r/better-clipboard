# Better Clipboard

Free, open-source clipboard history for macOS with search, pins, image previews, and quick paste.

**English** | [Русский](#русская-версия)

![Clipboard history](docs/screenshots/panel.png)

![Bottom strip](docs/screenshots/strip.png)

<a id="macos-screenshots"></a>
<details>
<summary>More macOS screenshots · Ещё скриншоты macOS</summary>

| Search · Поиск | Edited screenshot in history · Снимок после правки | Settings · Настройки |
| --- | --- | --- |
| <img src="docs/screenshots/macos-history-search.png" width="155" alt="Search results in Better Clipboard"> | <img src="docs/screenshots/macos-screenshot-history.png" width="155" alt="Original and edited screenshots in clipboard history"> | <img src="docs/screenshots/macos-settings.png" width="340" alt="Better Clipboard settings"> |

</details>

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

1. Download `Better-Clipboard-*.dmg` from [Releases](../../releases) and drag the app into Applications. Requires macOS 15 or newer; Apple Silicon and Intel.
2. The app is not signed with an Apple Developer certificate, so on first launch: right-click → **Open**. If macOS says the app is damaged:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Better Clipboard.app"
   ```
3. To paste automatically after choosing an item, allow the app in System Settings → Privacy & Security → **Accessibility**. Without it the item is only put on the clipboard and you press ⌘V yourself (or turn automatic pasting off in Settings).

The app lives in the menu bar (clipboard icon) and has no Dock icon.

## Notes

- Better Screenshot is a separate free app. If it is not installed, the pencil offers its download page or opens the image in your default app.
- Only **plain text** is kept for text items (formatting is not preserved).
- **Universal Clipboard:** what you copy on an iPhone / iPad (same Apple ID, Handoff on) appears on the Mac's clipboard, and Better Clipboard records it like any other copy. The history itself is **not** synced between devices; it only contains what passed through this Mac's clipboard. Large images from the iPhone may take a few seconds to arrive.

## Build from source

Needs Swift 5.9+ (Command Line Tools are enough).

```bash
./build.sh              # builds "Better Clipboard.app"
./package.sh 0.1.0      # universal .dmg installer in dist/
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

Бесплатная история буфера для macOS с поиском, закреплением, миниатюрами и быстрой вставкой.

[Ещё скриншоты macOS](#macos-screenshots)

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

1. Скачайте `Better-Clipboard-*.dmg` в [Releases](../../releases) и перетащите приложение в «Программы». Нужна macOS 15 или новее; Apple Silicon и Intel.
2. Приложение не подписано сертификатом Apple Developer, поэтому при первом запуске: правая кнопка → **Открыть**. Если macOS пишет, что приложение повреждено:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Better Clipboard.app"
   ```
3. Чтобы вставка происходила автоматически после выбора, разрешите приложение в Системные настройки → Конфиденциальность и безопасность → **Универсальный доступ**. Без этого элемент только кладётся в буфер, а ⌘V нужно нажать самому (или выключите автовставку в настройках).

Приложение живёт в строке меню (значок буфера) и не показывается в Dock.

## Примечания

- Better Screenshot — отдельное бесплатное приложение. Если его нет, карандаш предложит страницу загрузки или откроет изображение в программе по умолчанию.
- Для текста сохраняется только **простой текст** (форматирование не сохраняется).
- **Универсальный буфер:** то, что вы скопировали на iPhone / iPad (тот же Apple ID, включён Handoff), появляется в буфере Mac, и Better Clipboard записывает это как обычное копирование. Сама история между устройствами **не синхронизируется**: в ней только то, что прошло через буфер этого Mac. Большие изображения с iPhone могут идти несколько секунд.

## Сборка из исходников

Нужен Swift 5.9+ (достаточно Command Line Tools).

```bash
./build.sh              # собирает "Better Clipboard.app"
./package.sh 0.1.0      # универсальный .dmg в dist/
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
