import Foundation

/// Languages in the order of the columns in `Strings.table`.
enum Lang {
    static let codes = ["en", "ru", "uk", "de", "fr", "es", "zh", "ja"]
    static let names = ["English", "Русский", "Українська", "Deutsch", "Français", "Español", "简体中文", "日本語"]
}

func tr(_ key: String) -> String {
    guard let row = Strings.table[key] else { return key }
    let i = Lang.codes.firstIndex(of: Settings.shared.language) ?? 0
    return i < row.count ? row[i] : row[0]
}

enum Links {
    static let repo = "https://github.com/chop0r/better-clipboard"
    static let author = "https://github.com/chop0r"
    static let screenshot = "https://github.com/chop0r/better-screenshot"
    static let support = "https://www.donationalerts.com/r/chopor"
}

enum Strings {
    // Columns: en, ru, uk, de, fr, es, zh, ja
    static let table: [String: [String]] = [
        "panel.hint.copy": ["↩ copy   ⌘V paste   ⌘P pin   ⌘⌫ delete", "↩ скопировать   ⌘V вставить   ⌘P закрепить   ⌘⌫ удалить", "↩ копіювати   ⌘V вставити   ⌘P закріпити   ⌘⌫ видалити", "↩ kopieren   ⌘V einsetzen   ⌘P anheften   ⌘⌫ löschen", "↩ copier   ⌘V coller   ⌘P épingler   ⌘⌫ supprimer", "↩ copiar   ⌘V pegar   ⌘P fijar   ⌘⌫ borrar", "↩ 复制   ⌘V 粘贴   ⌘P 固定   ⌘⌫ 删除", "↩ コピー   ⌘V ペースト   ⌘P 固定   ⌘⌫ 削除"],
        "lan.sendTo": ["Send to…", "Отправить на…", "Надіслати на…", "Senden an …", "Envoyer vers…", "Enviar a…", "发送到…", "送信先…"],
        "lan.noDevice": ["No connected device", "Нет подключённых устройств", "Немає підключених пристроїв", "Kein verbundenes Gerät", "Aucun appareil connecté", "Sin dispositivos conectados", "没有已连接的设备", "接続中のデバイスなし"],
        "lan.allSources": ["All devices", "Все устройства", "Усі пристрої", "Alle Geräte", "Tous les appareils", "Todos los dispositivos", "所有设备", "すべてのデバイス"],
        "menu.show": ["Show clipboard history", "Показать историю буфера", "Показати історію буфера", "Verlauf anzeigen", "Afficher l'historique", "Mostrar historial", "显示剪贴板历史", "履歴を表示"],
        "menu.pause": ["Pause recording", "Приостановить запись", "Призупинити запис", "Aufzeichnung pausieren", "Suspendre l'enregistrement", "Pausar registro", "暂停记录", "記録を一時停止"],
        "menu.resume": ["Resume recording", "Возобновить запись", "Відновити запис", "Aufzeichnung fortsetzen", "Reprendre l'enregistrement", "Reanudar registro", "恢复记录", "記録を再開"],
        "menu.clear": ["Clear history…", "Очистить историю…", "Очистити історію…", "Verlauf löschen …", "Effacer l'historique…", "Borrar historial…", "清除历史…", "履歴を消去…"],
        "menu.settings": ["Settings…", "Настройки…", "Налаштування…", "Einstellungen …", "Réglages…", "Ajustes…", "设置…", "設定…"],
        "menu.about": ["About Better Clipboard", "О программе Better Clipboard", "Про програму Better Clipboard", "Über Better Clipboard", "À propos de Better Clipboard", "Acerca de Better Clipboard", "关于 Better Clipboard", "Better Clipboard について"],
        "menu.quit": ["Quit", "Выйти", "Вийти", "Beenden", "Quitter", "Salir", "退出", "終了"],
        "menu.edit": ["Edit", "Правка", "Редагування", "Bearbeiten", "Édition", "Edición", "编辑", "編集"],
        "menu.cut": ["Cut", "Вырезать", "Вирізати", "Ausschneiden", "Couper", "Cortar", "剪切", "切り取り"],
        "menu.copy": ["Copy", "Копировать", "Копіювати", "Kopieren", "Copier", "Copiar", "复制", "コピー"],
        "menu.paste": ["Paste", "Вставить", "Вставити", "Einsetzen", "Coller", "Pegar", "粘贴", "ペースト"],
        "menu.selectall": ["Select All", "Выделить всё", "Вибрати все", "Alles auswählen", "Tout sélectionner", "Seleccionar todo", "全选", "すべてを選択"],
        "panel.search": ["Search", "Поиск", "Пошук", "Suchen", "Rechercher", "Buscar", "搜索", "検索"],
        "panel.all": ["All", "Все", "Усі", "Alle", "Tout", "Todo", "全部", "すべて"],
        "panel.pinned": ["Pinned", "Закреплённые", "Закріплені", "Angeheftet", "Épinglés", "Fijados", "已固定", "固定済み"],
        "panel.empty": ["Nothing copied yet", "Пока ничего не скопировано", "Поки нічого не скопійовано", "Noch nichts kopiert", "Rien de copié pour l'instant", "Aún no se ha copiado nada", "还没有复制任何内容", "まだ何もコピーされていません"],
        "panel.nomatch": ["No matches", "Ничего не найдено", "Нічого не знайдено", "Keine Treffer", "Aucun résultat", "Sin resultados", "没有匹配项", "一致なし"],
        "panel.hint": ["↩ paste   ⌘1–9 quick paste   ⌘P pin   ⌘⌫ delete",
                       "↩ вставить   ⌘1–9 быстрая вставка   ⌘P закрепить   ⌘⌫ удалить",
                       "↩ вставити   ⌘1–9 швидка вставка   ⌘P закріпити   ⌘⌫ видалити",
                       "↩ einfügen   ⌘1–9 schnell   ⌘P anheften   ⌘⌫ löschen",
                       "↩ coller   ⌘1–9 rapide   ⌘P épingler   ⌘⌫ supprimer",
                       "↩ pegar   ⌘1–9 rápido   ⌘P fijar   ⌘⌫ borrar",
                       "↩ 粘贴   ⌘1–9 快速粘贴   ⌘P 固定   ⌘⌫ 删除",
                       "↩ ペースト   ⌘1–9 クイック   ⌘P 固定   ⌘⌫ 削除"],
        "ctx.paste": ["Paste", "Вставить", "Вставити", "Einsetzen", "Coller", "Pegar", "粘贴", "ペースト"],
        "ctx.pin": ["Pin", "Закрепить", "Закріпити", "Anheften", "Épingler", "Fijar", "固定", "固定"],
        "ctx.unpin": ["Unpin", "Открепить", "Відкріпити", "Loslösen", "Désépingler", "Desfijar", "取消固定", "固定を解除"],
        "ctx.edit": ["Edit in Better Screenshot", "Править в Better Screenshot", "Редагувати в Better Screenshot", "In Better Screenshot bearbeiten", "Modifier dans Better Screenshot", "Editar en Better Screenshot", "在 Better Screenshot 中编辑", "Better Screenshot で編集"],
        "ctx.delete": ["Delete", "Удалить", "Видалити", "Löschen", "Supprimer", "Eliminar", "删除", "削除"],
        "row.image": ["Image", "Изображение", "Зображення", "Bild", "Image", "Imagen", "图片", "画像"],
        "row.files": ["%d files", "Файлов: %d", "Файлів: %d", "%d Dateien", "%d fichiers", "%d archivos", "%d 个文件", "%d 個のファイル"],
        "alert.bs.title": ["Better Screenshot is not installed", "Better Screenshot не установлен", "Better Screenshot не встановлено", "Better Screenshot ist nicht installiert", "Better Screenshot n'est pas installé", "Better Screenshot no está instalado", "未安装 Better Screenshot", "Better Screenshot がインストールされていません"],
        "alert.bs.text": ["Install it (it is free) to edit images from your clipboard history.", "Установите его (бесплатно), чтобы править изображения из истории буфера.", "Встановіть його (безкоштовно), щоб редагувати зображення з історії буфера.", "Installiere es (kostenlos), um Bilder aus dem Verlauf zu bearbeiten.", "Installez-le (gratuit) pour modifier les images de l'historique.", "Instálalo (gratis) para editar imágenes del historial.", "安装它（免费）即可编辑历史中的图片。", "インストールすると（無料）、履歴の画像を編集できます。"],
        "alert.bs.open": ["Open download page", "Открыть страницу загрузки", "Відкрити сторінку завантаження", "Download-Seite öffnen", "Ouvrir la page de téléchargement", "Abrir la página de descarga", "打开下载页面", "ダウンロードページを開く"],
        "alert.bs.preview": ["Open in default app", "Открыть в программе по умолчанию", "Відкрити у програмі за замовчуванням", "In Standardprogramm öffnen", "Ouvrir avec l'app par défaut", "Abrir con la app predeterminada", "用默认应用打开", "既定のアプリで開く"],
        "alert.edit.fail": ["Could not open the image in Better Screenshot", "Не удалось открыть изображение в Better Screenshot", "Не вдалося відкрити зображення в Better Screenshot", "Das Bild konnte nicht in Better Screenshot geöffnet werden", "Impossible d'ouvrir l'image dans Better Screenshot", "No se pudo abrir la imagen en Better Screenshot", "无法在 Better Screenshot 中打开图片", "Better Screenshot で画像を開けませんでした"],
        "alert.clear.title": ["Clear clipboard history?", "Очистить историю буфера?", "Очистити історію буфера?", "Verlauf löschen?", "Effacer l'historique ?", "¿Borrar el historial?", "清除剪贴板历史？", "履歴を消去しますか？"],
        "alert.clear.text": ["Pinned items will stay.", "Закреплённые элементы останутся.", "Закріплені елементи залишаться.", "Angeheftete Einträge bleiben erhalten.", "Les éléments épinglés seront conservés.", "Los elementos fijados se conservarán.", "已固定的项目会保留。", "固定した項目は残ります。"],
        "alert.clear.ok": ["Clear", "Очистить", "Очистити", "Löschen", "Effacer", "Borrar", "清除", "消去"],
        "alert.cancel": ["Cancel", "Отмена", "Скасувати", "Abbrechen", "Annuler", "Cancelar", "取消", "キャンセル"],
        "about.desc": ["Free, open-source clipboard history for macOS.", "Бесплатная история буфера обмена для macOS с открытым исходным кодом.", "Безкоштовна історія буфера обміну для macOS з відкритим кодом.", "Kostenloser Open-Source-Zwischenablageverlauf für macOS.", "Historique du presse-papiers gratuit et open source pour macOS.", "Historial del portapapeles para macOS, gratuito y de código abierto.", "免费开源的 macOS 剪贴板历史工具。", "macOS 用の無料オープンソースのクリップボード履歴。"],
        "about.source": ["Source code on GitHub", "Исходный код на GitHub", "Вихідний код на GitHub", "Quellcode auf GitHub", "Code source sur GitHub", "Código fuente en GitHub", "GitHub 上的源代码", "GitHub のソースコード"],
        "about.author": ["Author on GitHub", "Автор на GitHub", "Автор на GitHub", "Autor auf GitHub", "Auteur sur GitHub", "Autor en GitHub", "作者的 GitHub", "作者の GitHub"],
        "about.support": ["Support the author", "Поддержать автора", "Підтримати автора", "Den Autor unterstützen", "Soutenir l'auteur", "Apoyar al autor", "支持作者", "作者を支援"],
        "about.ai": ["Created with the help of AI (Claude by Anthropic).", "Создано с помощью нейросети (Claude от Anthropic).", "Створено за допомогою нейромережі (Claude від Anthropic).", "Mit Hilfe von KI (Claude von Anthropic) entstanden.", "Créé avec l'aide d'une IA (Claude d'Anthropic).", "Creado con ayuda de IA (Claude de Anthropic).", "由 AI（Anthropic 的 Claude）协助创建。", "AI（Anthropic の Claude）の協力で作られました。"],
        "set.title": ["Better Clipboard Settings", "Настройки Better Clipboard", "Налаштування Better Clipboard", "Einstellungen für Better Clipboard", "Réglages de Better Clipboard", "Ajustes de Better Clipboard", "Better Clipboard 设置", "Better Clipboard の設定"],
        "set.hotkey": ["Hotkey:", "Горячая клавиша:", "Гаряча клавіша:", "Tastenkürzel:", "Raccourci :", "Atajo:", "快捷键：", "ショートカット："],
        "set.limit": ["History size:", "Размер истории:", "Розмір історії:", "Verlaufsgröße:", "Taille de l'historique :", "Tamaño del historial:", "历史容量：", "履歴の数："],
        "set.items": ["%d items", "%d элементов", "%d елементів", "%d Einträge", "%d éléments", "%d elementos", "%d 项", "%d 件"],
        "set.auto": ["Paste automatically after choosing", "Вставлять автоматически после выбора", "Вставляти автоматично після вибору", "Nach der Auswahl automatisch einfügen", "Coller automatiquement après le choix", "Pegar automáticamente al elegir", "选择后自动粘贴", "選択後に自動でペースト"],
        "set.sound": ["Copy sound:", "Звук копирования:", "Звук копіювання:", "Kopierton:", "Son de copie :", "Sonido al copiar:", "复制提示音：", "コピー音："],
        "set.sound.off": ["Off", "Выключен", "Вимкнено", "Aus", "Désactivé", "Desactivado", "关闭", "オフ"],
        "set.clean": ["Auto-clean:", "Автоочистка:", "Автоочищення:", "Automatisch löschen:", "Nettoyage auto :", "Limpieza automática:", "自动清理：", "自動削除："],
        "clean.off": ["Never", "Никогда", "Ніколи", "Nie", "Jamais", "Nunca", "从不", "しない"],
        "clean.24": ["After 24 hours", "Через 24 часа", "Через 24 години", "Nach 24 Stunden", "Après 24 heures", "Tras 24 horas", "24 小时后", "24時間後"],
        "clean.168": ["After 7 days", "Через 7 дней", "Через 7 днів", "Nach 7 Tagen", "Après 7 jours", "Tras 7 días", "7 天后", "7日後"],
        "clean.720": ["After 30 days", "Через 30 дней", "Через 30 днів", "Nach 30 Tagen", "Après 30 jours", "Tras 30 días", "30 天后", "30日後"],
        "set.pos": ["Panel position:", "Положение окна:", "Розташування вікна:", "Position des Fensters:", "Position de la fenêtre :", "Posición de la ventana:", "窗口位置：", "ウィンドウの位置："],
        "pos.right": ["Right", "Справа", "Праворуч", "Rechts", "Droite", "Derecha", "右侧", "右"],
        "pos.left": ["Left", "Слева", "Ліворуч", "Links", "Gauche", "Izquierda", "左侧", "左"],
        "pos.bottom": ["Bottom", "Снизу", "Знизу", "Unten", "Bas", "Abajo", "底部", "下"],
        "set.lang": ["Language:", "Язык:", "Мова:", "Sprache:", "Langue :", "Idioma:", "语言：", "言語："],
        "set.press": ["Press shortcut…", "Нажмите сочетание…", "Натисніть комбінацію…", "Kürzel drücken …", "Appuyez sur le raccourci…", "Pulsa el atajo…", "请按下快捷键…", "ショートカットを押す…"],
        "set.login": ["Launch at login", "Запускать при входе", "Запускати під час входу", "Beim Anmelden starten", "Ouvrir à l'ouverture de session", "Abrir al iniciar sesión", "登录时启动", "ログイン時に起動"],
    ]
}
