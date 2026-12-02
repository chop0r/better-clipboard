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
