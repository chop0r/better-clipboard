using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

internal static class Native {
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
    int swallowed;
    internal bool Installed { get { return handle != IntPtr.Zero; } }
    internal Shortcut(Control dispatcher, Func<int,bool,bool> match, Action<int> run) {
        this.dispatcher=dispatcher; this.match=match; this.run=run;
        callback=Hook;
        handle=SetWindowsHookEx(13,callback,GetModuleHandle(null),0);
    }
    IntPtr Hook(int code, IntPtr msg, IntPtr payload) {
        if(code>=0 && (Marshal.ReadInt32(payload,8)&0x10)==0) {
            int key=Marshal.ReadInt32(payload), message=msg.ToInt32();
            if(key==swallowed) {
                if(message==0x101 || message==0x105) swallowed=0;
                return new IntPtr(1);
            }
            if(message==0x100 || message==0x104) {
                bool win=Native.Down(0x5B)||Native.Down(0x5C);
                if(match(key,win)) {
                    swallowed=key;
                    if(win) Native.Tap(0xFF);
                    dispatcher.BeginInvoke((Action)(() => run(key)));
                    return new IntPtr(1);
                }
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
    internal SettingsWindow(string title,int height) {
        Text=title;ClientSize=new Size(440,height);FormBorderStyle=FormBorderStyle.FixedDialog;
        MaximizeBox=false;MinimizeBox=false;StartPosition=FormStartPosition.CenterScreen;
        Font=new Font("Segoe UI",9);ShowInTaskbar=false;
        fields.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,174));
        fields.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        Controls.Add(fields);
    }
    void Add(string title, Control control) {
        int row=fields.RowCount++;
        fields.RowStyles.Add(new RowStyle(SizeType.Absolute,32));
        fields.Controls.Add(new Label{Text=title,Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleRight},0,row);
        control.Anchor=AnchorStyles.Left;fields.Controls.Add(control,1,row);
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
    internal void Info(string title,string value) {
        Add(title,new Label{Text=value,AutoSize=true});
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
