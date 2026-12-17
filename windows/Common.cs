using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

internal static class Native {
    internal static readonly Icon AppIcon=Icon.ExtractAssociatedIcon(Application.ExecutablePath)??SystemIcons.Application;
    [DllImport("user32.dll")] internal static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] internal static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] internal static extern bool AddClipboardFormatListener(IntPtr hwnd);
    [DllImport("user32.dll")] internal static extern bool RemoveClipboardFormatListener(IntPtr hwnd);
    [DllImport("user32.dll")] internal static extern uint GetClipboardSequenceNumber();
    [DllImport("user32.dll")] internal static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] internal static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] internal static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    internal static bool Down(int key) { return (GetAsyncKeyState(key) & 0x8000) != 0; }
    internal static void Tap(byte key) {
        keybd_event(key, 0, 0, UIntPtr.Zero);
        keybd_event(key, 0, 2, UIntPtr.Zero);
    }
    internal static void EnableDpi() {
        try { SetProcessDpiAwarenessContext(new IntPtr(-4)); }
        catch (EntryPointNotFoundException) {}
    }
}

internal sealed class WindowsKeyState {
    internal const int Left=0x5B,Right=0x5C;
    int down,captured;

    internal static bool IsWindowsKey(int key){return key==Left||key==Right;}
    internal bool IsDown{get{return down!=0;}}
    internal bool PassedDown{get{return (down&~captured)!=0;}}

    internal void Seed(bool left,bool right){down=(left?1:0)|(right?2:0);captured=0;}

    internal bool Handle(int key,bool pressed,bool capture){
        int bit=key==Left?1:2;
        if(pressed){
            if((down&bit)==0 && capture)captured|=bit;
            down|=bit;
            return (captured&bit)!=0;
        }
        // Suppress the matching release even after the history window loses focus.
        bool suppress=(captured&bit)!=0;
        captured&=~bit;
        down&=~bit;
        return suppress;
    }
}

internal sealed class Shortcut : IDisposable {
    delegate IntPtr Proc(int code, IntPtr msg, IntPtr payload);
    [DllImport("user32.dll", SetLastError=true)] static extern IntPtr SetWindowsHookEx(int type, Proc proc, IntPtr module, uint tid);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr handle,int code,IntPtr msg,IntPtr data);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr handle);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);
    readonly Proc callback;
    readonly Control dispatcher;
    readonly Func<int,bool,bool> match;
    readonly Action<int> run;
    IntPtr handle;
    readonly System.Collections.Generic.HashSet<int> swallowed=new System.Collections.Generic.HashSet<int>();
    readonly WindowsKeyState windowsKeys=new WindowsKeyState();
    readonly Func<bool> captureWindows;
    internal bool WindowsDown{get{return Installed?windowsKeys.IsDown:Native.Down(WindowsKeyState.Left)||Native.Down(WindowsKeyState.Right);}}
    internal bool Installed { get { return handle != IntPtr.Zero; } }
    internal Shortcut(Control dispatcher, Func<int,bool,bool> match, Action<int> run, Func<bool> captureWindows) {
        this.dispatcher=dispatcher; this.match=match; this.run=run;
        this.captureWindows=captureWindows;
        windowsKeys.Seed(Native.Down(WindowsKeyState.Left),Native.Down(WindowsKeyState.Right));
        callback=Hook;
        handle=SetWindowsHookEx(13,callback,GetModuleHandle(null),0);
    }
    IntPtr Hook(int code, IntPtr msg, IntPtr payload) {
        if(code>=0 && (Marshal.ReadInt32(payload,8)&0x10)==0) {
            int key=Marshal.ReadInt32(payload), message=msg.ToInt32();
            bool pressed=message==0x100||message==0x104;
            bool released=message==0x101||message==0x105;
            if(WindowsKeyState.IsWindowsKey(key)&&(pressed||released)){
                if(windowsKeys.Handle(key,pressed,pressed&&captureWindows()))return new IntPtr(1);
            }else if(swallowed.Contains(key)){
                if(released)swallowed.Remove(key);
                return new IntPtr(1);
            }else if(pressed && match(key,windowsKeys.IsDown)){
                swallowed.Add(key);
                // Win+V can start before history has focus; preserve its existing Start-menu masking.
                if(windowsKeys.PassedDown)Native.Tap(0xFF);
                dispatcher.BeginInvoke((Action)(() => run(key)));
                return new IntPtr(1);
            }
        }
        return CallNextHookEx(handle,code,msg,payload);
    }
    public void Dispose() { if(handle!=IntPtr.Zero) {UnhookWindowsHookEx(handle); handle=IntPtr.Zero;} }
}

internal static class ClipImage {
    internal static byte[] Encode(Image image) {
        using(var stream=new MemoryStream()) {image.Save(stream,ImageFormat.Png);return stream.ToArray();}
    }
    internal static Bitmap Decode(byte[] png) {
        using(var stream=new MemoryStream(png,false))
        using(var image=Image.FromStream(stream)) return new Bitmap(image);
    }
    internal static void Write(Bitmap image) {
        var data=new DataObject();
        using(var stream=new MemoryStream(Encode(image),false))
        using(var bitmap=new Bitmap(image)) {
            data.SetData("PNG",false,stream);
            data.SetData(DataFormats.Bitmap,true,bitmap);
            Clipboard.SetDataObject(data,true,5,50);
        }
    }
    internal static Bitmap Read(IDataObject data) {
        if(data.GetDataPresent("PNG",false)) {
            var stream=data.GetData("PNG",false) as MemoryStream;
            if(stream!=null) return Decode(stream.ToArray());
            var bytes=data.GetData("PNG",false) as byte[];
            if(bytes!=null) return Decode(bytes);
        }
        var image=data.GetData(DataFormats.Bitmap,true) as Image;
        return image==null?null:new Bitmap(image);
    }
}

internal sealed class SettingsWindow : Form {
    readonly TableLayoutPanel fields=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=2,AutoScroll=true,Padding=new Padding(18)};
    internal SettingsWindow(string title,int height,bool dark=false) {
        Text=title;ClientSize=new Size(440,height);FormBorderStyle=FormBorderStyle.FixedDialog;
        MaximizeBox=false;MinimizeBox=false;StartPosition=FormStartPosition.CenterScreen;
        Font=new Font("Segoe UI",9);ShowInTaskbar=false;
        if(dark){BackColor=Color.FromArgb(44,48,50);ForeColor=Color.Gainsboro;}
        fields.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,174));
        fields.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        Controls.Add(fields);
    }
    void Add(string title, Control control) {
        int row=fields.RowCount++;
        fields.RowStyles.Add(new RowStyle(SizeType.Absolute,32));
        fields.Controls.Add(new Label{Text=title,Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleRight},0,row);
        control.Anchor=AnchorStyles.Left;
        if(control is ComboBox){control.BackColor=BackColor;control.ForeColor=ForeColor;}
        fields.Controls.Add(control,1,row);
    }
    internal void Choice(string title,string[] values,int chosen,Action<int> change) {
        var box=new ComboBox{Width=174,DropDownStyle=ComboBoxStyle.DropDownList};
        box.Items.AddRange(values);box.SelectedIndex=chosen;
        box.SelectedIndexChanged+=(s,e)=>change(box.SelectedIndex);Add(title,box);
    }
    internal void Toggle(string title,bool checkedValue,Action<bool> change) {
        var box=new CheckBox{Text=title,Checked=checkedValue,AutoSize=true};
        box.CheckedChanged+=(s,e)=>change(box.Checked);Add("",box);
    }
    internal void ActionButton(string title,Action action){
        var button=new Button{Text=title,AutoSize=true};
        button.Click+=(s,e)=>action();
        Add("",button);
    }
    internal void Info(string title,string value) {
        Add(title,new Label{Text=value,AutoSize=true});
    }
    internal static string[] AlternativeShortcuts(string key){
        return new[]{"Ctrl + Alt + "+key,"Ctrl + Shift + "+key,"Alt + Shift + "+key,Ui.Label("Disabled")};
    }
    internal static bool MatchesAlternative(int option,bool ctrl,bool alt,bool shift){
        switch(option){
            case 0:return ctrl && alt && !shift;
            case 1:return ctrl && !alt && shift;
            case 2:return !ctrl && alt && shift;
            default:return false;
        }
    }
    const string StartupKey=@"Software\Microsoft\Windows\CurrentVersion\Run";
    internal static bool StartsAtLogin(string name) {
        using(var key=Microsoft.Win32.Registry.CurrentUser.OpenSubKey(StartupKey))
            return key!=null && String.Equals(key.GetValue(name) as string,StartupCommand(),StringComparison.OrdinalIgnoreCase);
    }
    static string StartupCommand(){return "\""+Application.ExecutablePath+"\"";}
    internal void StartAtLogin(string name) {
        var box=new CheckBox{Text=Ui.Label("Start at sign-in"),Checked=StartsAtLogin(name),AutoSize=true};
        box.Click+=(s,e)=>{
            try{
                using(var key=Microsoft.Win32.Registry.CurrentUser.CreateSubKey(StartupKey)){
                    if(box.Checked)key.SetValue(name,StartupCommand());
                    else key.DeleteValue(name,false);
                }
            }catch(Exception ex){
                box.Checked=StartsAtLogin(name);
                MessageBox.Show(this,ex.Message,Text,MessageBoxButtons.OK,MessageBoxIcon.Warning);
            }
        };
        Add("",box);
    }
    static string Key(string app){return @"Software\Better Tools\"+app;}
    internal static int Read(string app,string name,int fallback,int max) {
        object value=Microsoft.Win32.Registry.GetValue(@"HKEY_CURRENT_USER\"+Key(app),name,fallback);
        return value is int && (int)value>=0 && (int)value<=max?(int)value:fallback;
    }
    internal static void Write(string app,string name,int value) {
        Microsoft.Win32.Registry.SetValue(@"HKEY_CURRENT_USER\"+Key(app),name,value);
    }
}

internal static class Ui {
    internal static readonly bool Russian=SettingsWindow.Read("Clipboard","UiLanguage",0,1)==1;
    static readonly System.Collections.Generic.Dictionary<string,string> Translations=new System.Collections.Generic.Dictionary<string,string>{
        {"Windows shortcut","Сочетание Windows"},
        {"Alternative shortcut","Доп. сочетание"},
        {"Disabled","Отключено"},
        {"Settings…","Настройки…"},
        {"Exit","Выход"},
        {"Appearance","Оформление"},
        {"Dark","Тёмное"},
        {"Light","Светлое"},
        {"Start at sign-in","Запускать при входе"},
        {"Devices…","Устройства…"},
        {"Better Clipboard · Devices","Better Clipboard · Устройства"},
        {"Send to…","Отправить на…"},
        {"No connected devices","Нет подключённых устройств"},
        {"Offline","Офлайн"},
        {"Manual","Принудительно"},
        {"Online","Онлайн"},
        {"Device","Устройство"},
        {"Status","Статус"},
        {"Pair","Связать"},
        {"Forget","Забыть"},
        {"Confirm","Подтвердить"},
        {"Decline","Отклонить"},
        {"Nearby","Рядом"},
        {"Unavailable","Недоступно"},
        {"Paired","Связано"},
        {"Connected","Подключено"},
        {"New copies are shared with connected devices.","Новые записи отправляются подключённым устройствам."},
        {"Choose Send to… on an item in history.","Нажмите ПКМ по записи и выберите «Отправить на…»."},
        {"Clipboard history stays on this device.","История буфера остаётся на этом устройстве."},
        {"Waiting for a matching code…","Ожидание кода…"},
        {"Waiting for the other device…","Ожидание подтверждения на другом устройстве…"},
        {"Pairing declined.","Привязка отклонена."},
        {"The device helper is missing.","Не найден компонент обмена."},
        {"The device helper did not start.","Компонент обмена не запустился."},
        {"Invalid device response.","Некорректный ответ компонента обмена."},
        {"Device exchange failed.","Ошибка обмена."},
        {"Device exchange is busy. Try again.","Обмен занят. Попробуйте снова."},
        {"Device exchange stopped. Reopen Devices to retry.","Обмен остановлен. Откройте «Устройства» снова."},
        {"Advanced connection…","Расширенное подключение…"},
        {"Forget this paired device?","Забыть это устройство?"},
        {"Match code {0} on {1}","Сверьте код {0} на {1}"},
        {"All devices","Все устройства"},
        {"This device","Это устройство"},
        {"Source","Источник"},
        {"Search","Поиск"},
        {"Filter by device","Фильтр по устройству"},
        {"Unknown device","Неизвестное устройство"},
        {"Permissions…","Разрешения…"},
        {"Local network access is needed to find and connect to other Better Clipboard devices. Local history and paste work without it.","Доступ к локальной сети нужен для поиска и подключения других устройств Better Clipboard. История и вставка работают и без него."},
        {"Allow local network","Разрешить локальную сеть"},
        {"Check again","Проверить снова"},
        {"Continue locally","Продолжить локально"},
        {"Done","Готово"},
        {"Waiting for Windows confirmation…","Ожидаем подтверждения Windows…"},
        {"Checking local network permissions…","Проверяем разрешения локальной сети…"},
        {"Private network rules are enabled.","Правила для частной сети включены."},
        {"Local network permission is not set.","Доступ к локальной сети не настроен."},
        {"Existing firewall rules need review.","Нужно проверить существующие правила брандмауэра."},
        {"Could not verify local network permission.","Не удалось проверить доступ к локальной сети."},
        {"Windows confirmation was cancelled. Try again or continue locally.","Подтверждение Windows отменено. Повторите попытку или продолжите локально."},
        {"Windows did not apply the rules. Check again or continue locally.","Windows не применила правила. Проверьте снова или продолжите локально."},
        {"Windows will ask for approval. Access is limited to this helper, Private networks and your local subnet.","Windows запросит подтверждение. Правила действуют только для этого компонента, частной сети и вашей локальной подсети."},
        {"The rules apply to Private networks. Connection also depends on the network and the other device.","Правила работают в частной сети. Подключение также зависит от сети и второго устройства."},
        {"LAN exchange…","Обмен по сети…"},
        {"Interface language (restart)","Язык интерфейса (перезапуск)"},
        {"Better Clipboard Settings","Настройки Better Clipboard"},
        {"All","Все"},
        {"Pinned","Закреплённые"},
        {"⌕  Search","⌕  Поиск"},
        {"Open history","Открыть историю"},
        {"Pause history","Приостановить историю"},
        {"Clear unpinned history…","Очистить незакреплённые…"},
        {"Delete all unpinned items?","Удалить все незакреплённые записи?"},
        {"Paste","Вставить"},
        {"Edit image","Редактировать изображение"},
        {"Pin / unpin","Закрепить / открепить"},
        {"Delete","Удалить"},
        {"History size","Размер истории"},
        {"50 items","50 элементов"},
        {"100 items","100 элементов"},
        {"200 items","200 элементов"},
        {"500 items","500 элементов"},
        {"Auto-clear","Автоочистка"},
        {"Never","Никогда"},
        {"After 1 day","Через 1 день"},
        {"After 7 days","Через 7 дней"},
        {"After 30 days","Через 30 дней"},
        {"Panel position","Положение окна"},
        {"Left","Слева"},
        {"Right","Справа"},
        {"Bottom","Снизу"},
        {"Paste automatically","Вставлять автоматически"},
        {"Replace Windows shortcut","Заменять горячую клавишу"},
        {"Play a sound on copy","Звук при копировании"},
        {"Copy sound","Сигнал копирования"},
        {"Built-in chime","Встроенный сигнал"},
        {"No results","Ничего не найдено"},
        {"No pinned items","Нет закреплённых записей"},
        {"Clipboard history is empty","История буфера пуста"},
        {"Screenshot / image","Снимок / изображение"},
        {"Image","Изображение"},
        {"Image · PNG","Изображение · PNG"},
        {"Files","Файлы"},
        {"Clipboard","Буфер"},
        {"Sync text and images","Синхронизировать текст и картинки"},
        {"Sync files and folders","Синхронизировать файлы и папки"},
        {"Paused","На паузе"},
        {"Pause exchange","Приостановить обмен"},
        {"Resume exchange","Возобновить обмен"},
        {"Transfers","Передачи"},
        {"Sending to {0}","Отправка на {0}"},
        {"Receiving from {0}","Получение от {0}"},
        {"Preparing…","Подготовка…"},
        {"Ready to paste","Готово к вставке"},
        {"Ready in history (clipboard changed)","Готово в истории (буфер изменён)"},
        {"Sent","Отправлено"},
        {"Cancelled","Отменено"},
        {"Cancel","Отмена"},
        {"Retry","Повторить"},
        {"Files disabled on other device","Обмен файлами выключен на другом устройстве"},
        {"Not enough disk space on receiver","Недостаточно свободного места у получателя"},
        {"Device is paused","Устройство на паузе"},
        {"Connection interrupted","Соединение прервано"},
        {"File checksum mismatch","Ошибка контрольной суммы файла"},
        {"Source file changed during transfer","Исходный файл изменился во время передачи"},
        {"Peer does not support file transfer","Устройство не поддерживает передачу файлов"},
        {"Transfer failed","Ошибка передачи"},
        {"~{0} left","осталось ~{0}"},
        {"{0}/s","{0}/с"},
        {"{0} s","{0} с"},
        {"{0} min {1:00} s","{0} мин {1:00} с"},
        {"B","Б"},
        {"KiB","КиБ"},
        {"MiB","МиБ"},
        {"GiB","ГиБ"},
        {"Text","Текст"},
        {"↵ paste    ","↵ вставить    "},
        {" 1–9 quick paste    Ctrl P pin    Del delete"," 1–9 вставка    Ctrl P закрепить    Del удалить"},
        {"Hotkeys unavailable. Open history from the tray.","Сочетания недоступны. Откройте историю через трей."},
        {"Place BetterScreenshot.exe alongside BetterClipboard.exe.","Поместите BetterScreenshot.exe рядом с BetterClipboard.exe."},
    };
    internal static string Label(string key){
        string value;
        return Russian && Translations.TryGetValue(key,out value)?value:key;
    }
}
