using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Threading;
using System.Windows.Forms;

internal sealed class Clip {
    internal byte Kind;
    internal bool Pinned;
    internal byte[] Payload;
    internal string[] Strings {
        get { return System.Text.Encoding.UTF8.GetString(Payload).Split('\0'); }
    }
    internal string Title {
        get {
            if(Kind==1) return "Screenshot / image";
            if(Kind==2) return String.Join(", ",Strings.Select(Path.GetFileName));
            return Strings[0].Replace("\r"," ").Replace("\n"," ");
        }
    }
}

internal sealed class History : Form {
    readonly List<Clip> items=new List<Clip>();
    readonly ListView list=new ListView();
    readonly ImageList previews=new ImageList();
    readonly TextBox search=new TextBox();
    bool pinnedOnly;
    Button allTab,pinnedTab;
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern IntPtr SendMessage(IntPtr hwnd,int message,IntPtr wparam,string text);
    static readonly Color Surface=Color.FromArgb(72,72,72);
    static readonly Color SelectedColor=Color.FromArgb(8,122,246);
    readonly NotifyIcon tray=new NotifyIcon();
    readonly string folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Better Clipboard");
    readonly Shortcut shortcut;
    IntPtr target;
    uint ownSequence;
    bool replace=true;
    bool exiting;
    bool paused;
    internal History(bool preview=false) {
        Text="Better Clipboard"; Width=340; Height=640; ShowInTaskbar=false;
        FormBorderStyle=FormBorderStyle.None; BackColor=Surface; ForeColor=Color.White;
        Font=new Font("Segoe UI",9); Padding=new Padding(6);
        using(var path=Round(new Rectangle(0,0,Width,Height),14))Region=new Region(path);
        StartPosition=FormStartPosition.Manual; TopMost=true; KeyPreview=true;
        var top=new TableLayoutPanel{Dock=DockStyle.Top,Height=45,ColumnCount=3,Padding=new Padding(4,4,4,14)};
        top.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,62));
        top.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,90));
        top.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        var all=allTab=MakeButton("All",()=>SelectTab(false));
        var pinned=pinnedTab=MakeButton("Pinned",()=>SelectTab(true));
        allTab.BackColor=Color.FromArgb(112,112,112);
        all.Dock=DockStyle.Fill;pinned.Dock=DockStyle.Fill;
        search.Dock=DockStyle.Fill;search.BackColor=Color.FromArgb(96,96,96);search.ForeColor=Color.White;
        search.BorderStyle=BorderStyle.FixedSingle;search.Margin=new Padding(6,1,0,0);search.AccessibleName="Search";
        SendMessage(search.Handle,0x1501,IntPtr.Zero,"⌕  Search");
        search.TextChanged+=(s,e)=>Fill();
        top.Controls.Add(all,0,0);top.Controls.Add(pinned,1,0);top.Controls.Add(search,2,0);
        previews.ImageSize=new Size(78,56); previews.ColorDepth=ColorDepth.Depth32Bit;
        list.Dock=DockStyle.Fill; list.View=View.Details; list.FullRowSelect=true;
        list.HeaderStyle=ColumnHeaderStyle.None; list.MultiSelect=false; list.SmallImageList=previews;
        list.BorderStyle=BorderStyle.None;list.BackColor=Surface;list.ForeColor=Color.White;
        list.OwnerDraw=true;list.HideSelection=false;
        list.DrawSubItem+=DrawRow;
        list.Columns.Add("Item",320);
        list.ClientSizeChanged+=(s,e)=>list.Columns[0].Width=Math.Max(0,list.ClientSize.Width);
        list.Columns[0].Width=328;
        list.DoubleClick+=(s,e)=>Paste(Selected());
        list.MouseDown+=(s,e)=>{
            var hit=list.GetItemAt(e.X,e.Y);
            if(e.Button==MouseButtons.Left && hit!=null && e.X>list.ClientSize.Width-43 && ((Clip)hit.Tag).Kind==1){
                hit.Selected=true; Edit();
            }
        };
        var footer=new Label{Dock=DockStyle.Bottom,Height=23,Text="↵ paste    Win 1–9 quick paste    Ctrl P pin    Del delete",
            ForeColor=Color.FromArgb(176,176,176),Font=new Font("Segoe UI",8),TextAlign=ContentAlignment.MiddleCenter};
        var rowMenu=new ContextMenuStrip();
        rowMenu.Items.Add("Paste",null,(s,e)=>Paste(Selected()));
        rowMenu.Items.Add("Edit image",null,(s,e)=>Edit());
        rowMenu.Items.Add("Pin / unpin",null,(s,e)=>Pin());
        rowMenu.Items.Add("Delete",null,(s,e)=>DeleteSelected());
        list.ContextMenuStrip=rowMenu;
        Controls.Add(list);Controls.Add(footer);Controls.Add(top);
        var menu=new ContextMenuStrip();
        menu.Items.Add("Open history",null,(s,e)=>OpenPanel());
        var sys=new ToolStripMenuItem("Replace Windows Win+V"){Checked=true,CheckOnClick=true};
        sys.CheckedChanged+=(s,e)=>replace=sys.Checked; menu.Items.Add(sys);
        var pause=new ToolStripMenuItem("Pause history"){CheckOnClick=true};
        pause.CheckedChanged+=(s,e)=>paused=pause.Checked;menu.Items.Add(pause);
        menu.Items.Add("Exit",null,(s,e)=>{exiting=true;Close();Application.ExitThread();});
        if(preview)return;
        tray.Icon=SystemIcons.Application;tray.Text="Better Clipboard";tray.ContextMenuStrip=menu;tray.Visible=true;
        tray.DoubleClick+=(s,e)=>OpenPanel();
        var handle=Handle;
        ReadHistory();
        if(!Native.AddClipboardFormatListener(handle)) throw new InvalidOperationException("Clipboard listener failed.");
        try { CaptureClipboard(); } catch {}
        shortcut=new Shortcut(this,Matches,(key)=>{
            if(key=='V') {if(Visible) Hide();else OpenPanel();}
            else if(Visible && key-'1'<list.Items.Count) Paste(list.Items[key-'1'].Tag as Clip);
        });
        if(!shortcut.Installed) tray.ShowBalloonTip(5000,"Better Clipboard","Hotkeys unavailable. Open history from the tray.",ToolTipIcon.Warning);
    }
    Button MakeButton(string label,Action action) {
        var b=new Button{Text=label,AutoSize=true,FlatStyle=FlatStyle.Flat,BackColor=Color.FromArgb(90,90,90),ForeColor=Color.White,Margin=new Padding(2)};
        b.FlatAppearance.BorderSize=0;
        b.Click+=(s,e)=>action();
        return b;
    }
    void SelectTab(bool pinned) {
        pinnedOnly=pinned;
        allTab.BackColor=pinned?Color.FromArgb(90,90,90):Color.FromArgb(112,112,112);
        pinnedTab.BackColor=pinned?Color.FromArgb(112,112,112):Color.FromArgb(90,90,90);
        Fill();
    }
    static GraphicsPath Round(Rectangle r,int radius) {
        var path=new GraphicsPath();
        int d=Math.Min(radius*2,Math.Min(r.Width,r.Height));
        if(d<=1){path.AddRectangle(r);return path;}
        path.AddArc(r.Left,r.Top,d,d,180,90);path.AddArc(r.Right-d,r.Top,d,d,270,90);
        path.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);path.AddArc(r.Left,r.Bottom-d,d,d,90,90);
        path.CloseFigure();return path;
    }
    void DrawRow(object sender,DrawListViewSubItemEventArgs e) {
        var item=(Clip)e.Item.Tag;
        var r=e.Bounds;
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        using(var fill=new SolidBrush(Surface))e.Graphics.FillRectangle(fill,r);
        if(e.Item.Selected)using(var path=Round(new Rectangle(r.X,r.Y+1,r.Width,r.Height-2),9))
            using(var fill=new SolidBrush(SelectedColor))e.Graphics.FillPath(fill,path);
        var badge=new Rectangle(r.X+18,r.Y+(r.Height-26)/2,48,26);
        if(e.ItemIndex<9){
            using(var path=Round(badge,8))using(var fill=new SolidBrush(e.Item.Selected?Color.FromArgb(92,161,248):Color.FromArgb(63,80,103)))
                e.Graphics.FillPath(fill,path);
            TextRenderer.DrawText(e.Graphics,"Win "+(e.ItemIndex+1),Font,badge,e.Item.Selected?Color.White:Color.FromArgb(36,146,255),
                TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPadding);
        }
        var preview=new Rectangle(r.X+72,r.Y+(r.Height-49)/2,item.Kind==1?83:26,49);
        if(e.Item.ImageIndex>=0)e.Graphics.DrawImage(previews.Images[e.Item.ImageIndex],preview);
        else TextRenderer.DrawText(e.Graphics,item.Kind==2?"▤":(item.Title.StartsWith("http",StringComparison.OrdinalIgnoreCase)?"↗":"≡"),
            Font,preview,Color.LightGray,TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter);
        int start=item.Kind==1?168:108;
        var label=new Rectangle(r.X+start,r.Y+6,Math.Max(0,r.Width-start-(item.Kind==1?41:15)),r.Height-12);
        var main=item.Kind==1?new Rectangle(label.X,label.Y+7,label.Width,20):label;
        TextRenderer.DrawText(e.Graphics,(item.Pinned?"★ ":"")+(item.Kind==1?"Image":item.Title),Font,main,Color.White,
            TextFormatFlags.EndEllipsis|TextFormatFlags.VerticalCenter|(item.Kind==1?TextFormatFlags.SingleLine:TextFormatFlags.WordBreak));
        if(item.Kind==1) {
            var details=new Rectangle(label.X,label.Y+28,label.Width,16);
            TextRenderer.DrawText(e.Graphics,"PNG · "+String.Format("{0:N0} KB",item.Payload.Length/1024.0),Font,details,
                e.Item.Selected?Color.White:Color.LightGray,TextFormatFlags.EndEllipsis|TextFormatFlags.SingleLine);
            TextRenderer.DrawText(e.Graphics,"↗",Font,new Rectangle(r.Right-36,r.Y,26,r.Height),
                e.Item.Selected?Color.White:Color.DeepSkyBlue,TextFormatFlags.VerticalCenter|TextFormatFlags.HorizontalCenter);
        }
    }
    bool Matches(int key,bool win) {
        bool ctrl=Native.Down(0x11), alt=Native.Down(0x12), shift=Native.Down(0x10);
        if(key=='V') return !shift && ((replace && win && !ctrl && !alt)||(!win && ctrl && alt));
        return Visible && win && !ctrl && !alt && !shift && key>='1' && key<='9';
    }
    void OpenPanel() {
        if(Visible){Activate();return;}
        target=Native.GetForegroundWindow();
        var area=Screen.FromPoint(Cursor.Position).WorkingArea;
        Location=new Point(area.Right-Width-10,area.Bottom-Height-10);
        Fill();Show();Activate();list.Focus();
    }
    protected override void OnFormClosing(FormClosingEventArgs e) {
        if(!exiting && e.CloseReason==CloseReason.UserClosing){e.Cancel=true;Hide();}
        base.OnFormClosing(e);
    }
    protected override bool ProcessCmdKey(ref Message msg, Keys key) {
        if(key==Keys.Escape){Hide();return true;}
        if(key==Keys.Enter){Paste(Selected());return true;}
        if(key==Keys.Delete){DeleteSelected();return true;}
        if(key==(Keys.Control|Keys.P)){Pin();return true;}
        return base.ProcessCmdKey(ref msg,key);
    }
    protected override void WndProc(ref Message m) {
        if(m.Msg==0x031D && Native.GetClipboardSequenceNumber()!=ownSequence && !paused)
            try {CaptureClipboard();} catch(Exception e) {Debug.WriteLine(e.Message);}
        base.WndProc(ref m);
    }
    internal static Clip FromClipboard(IDataObject data) {
        if(data==null || data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing",false)) return null;
        if(data.GetDataPresent("CanIncludeInClipboardHistory",false)) {
            var stream=data.GetData("CanIncludeInClipboardHistory",false) as MemoryStream;
            var bytes=stream==null?data.GetData("CanIncludeInClipboardHistory",false) as byte[]:stream.ToArray();
            if(bytes!=null && bytes.Length>=4 && BitConverter.ToInt32(bytes,0)==0) return null;
        }
        var paths=data.GetData(DataFormats.FileDrop) as string[];
        if(paths!=null && paths.Length>0) return Pack(2,String.Join("\0",paths));
        using(var bmp=ClipImage.Read(data)) {
            if(bmp!=null) return new Clip{Kind=1,Payload=ClipImage.Encode(bmp)};
        }
        string text=data.GetData(DataFormats.UnicodeText) as string;
        return String.IsNullOrEmpty(text)?null:Pack(0,text);
    }
    static Clip Pack(byte kind,string value) {
        return new Clip{Kind=kind,Payload=System.Text.Encoding.UTF8.GetBytes(value)};
    }
    void CaptureClipboard() {
        var item=FromClipboard(Clipboard.GetDataObject());
        if(item==null || item.Payload.Length>32*1024*1024) return;
        var duplicate=items.Find(x=>x.Kind==item.Kind && x.Payload.SequenceEqual(item.Payload));
        if(duplicate!=null){item.Pinned=duplicate.Pinned;items.Remove(duplicate);}
        items.Insert(0,item);
        while(items.Count>100 || items.Sum(x=>(long)x.Payload.Length)>96*1024*1024) {
            var old=items.FindLastIndex(x=>!x.Pinned);
            if(old<0) break;
            items.RemoveAt(old);
        }
        Save();
        if(Visible) Fill();
    }
    void Fill() {
        list.BeginUpdate();
        try {
            list.Items.Clear();previews.Images.Clear();
            for(int i=0;i<items.Count;i++){
                var item=items[i]; var text=item.Title;
                if((pinnedOnly && !item.Pinned) || (search.Text.Length>0 && text.IndexOf(search.Text,StringComparison.CurrentCultureIgnoreCase)<0))continue;
                if(text.Length>90)text=text.Substring(0,90)+"…";
                var row=new ListViewItem((i<9?"["+(i+1)+"] ":"")+(item.Pinned?"★ ":"")+text){Tag=item};
                if(item.Kind==1) try {
                    using(var image=ClipImage.Decode(item.Payload)) {
                        previews.Images.Add(new Bitmap(image,78,56));row.ImageIndex=previews.Images.Count-1;
                    }
                } catch(ArgumentException){}
                list.Items.Add(row);
            }
            if(list.Items.Count>0)list.Items[0].Selected=true;
        } finally {list.EndUpdate();}
    }
    Clip Selected(){return list.SelectedItems.Count==0?null:list.SelectedItems[0].Tag as Clip;}
    void Pin(){var item=Selected();if(item!=null){item.Pinned=!item.Pinned;Save();Fill();}}
    void DeleteSelected(){var item=Selected();if(item!=null){items.Remove(item);Save();Fill();}}
    void Paste(Clip item) {
        if(item==null)return;
        try {
            if(item.Kind==1) {using(var img=ClipImage.Decode(item.Payload)) ClipImage.Write(img);}
            else if(item.Kind==2) {var paths=new System.Collections.Specialized.StringCollection();paths.AddRange(item.Strings);Clipboard.SetFileDropList(paths);}
            else Clipboard.SetText(item.Strings[0]);
            ownSequence=Native.GetClipboardSequenceNumber();
        } catch(Exception e){MessageBox.Show(this,e.Message,Text);return;}
        Hide();
        if(target==IntPtr.Zero || (Native.GetForegroundWindow()!=target && !Native.SetForegroundWindow(target)))return;
        var timer=new System.Windows.Forms.Timer{Interval=45};
        int waits=0;
        timer.Tick+=(s,e)=>{
            if(++waits<25 && (Native.Down(0x5B)||Native.Down(0x5C)||Native.Down(0x11)||Native.Down(0x12)||Native.Down(0x10)))return;
            timer.Stop();timer.Dispose();
            if(waits>=25 || Native.GetForegroundWindow()!=target)return;
            Native.keybd_event(0x11,0,0,UIntPtr.Zero);
            Native.Tap((byte)'V');
            Native.keybd_event(0x11,0,2,UIntPtr.Zero);
        };
        timer.Start();
    }
    void Edit() {
        var item=Selected();if(item==null || item.Kind!=1)return;
        var editor=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"BetterScreenshot.exe");
        if(!File.Exists(editor)){MessageBox.Show(this,"Place BetterScreenshot.exe alongside BetterClipboard.exe.",Text);return;}
        var bridge=Path.Combine(folder,"edit");
        Directory.CreateDirectory(bridge);
        var file=Path.Combine(bridge,Guid.NewGuid().ToString("N")+".png");
        File.WriteAllBytes(file,item.Payload);
        try {
            Process.Start(new ProcessStartInfo(editor,"--edit-temp \""+file+"\""){UseShellExecute=false});
            Hide();
        } catch(Exception e){File.Delete(file);MessageBox.Show(this,e.Message,Text);}
    }
    string StorePath {get {return Path.Combine(folder,"history.bin");}}
    void ReadHistory() {
        if(!File.Exists(StorePath))return;
        try {
            using(var r=new BinaryReader(File.OpenRead(StorePath))) {
                if(r.ReadInt32()!=0x42434331)return;
                int count=r.ReadInt32();if(count<0 || count>100)return;
                for(int i=0;i<count;i++){
                    var item=new Clip {Kind=r.ReadByte(),Pinned=r.ReadBoolean()};
                    int size=r.ReadInt32();
                    if(item.Kind>2||size<0||size>32*1024*1024||size>r.BaseStream.Length-r.BaseStream.Position)throw new InvalidDataException();
                    item.Payload=r.ReadBytes(size);items.Add(item);
                }
            }
        } catch(IOException){items.Clear();}
    }
    void Save() {
        Directory.CreateDirectory(folder);
        var tmp=StorePath+".tmp";
        using(var w=new BinaryWriter(File.Create(tmp))) {
            w.Write(0x42434331);w.Write(items.Count);
            foreach(var x in items){w.Write(x.Kind);w.Write(x.Pinned);w.Write(x.Payload.Length);w.Write(x.Payload);}
        }
        if(File.Exists(StorePath))File.Replace(tmp,StorePath,null);else File.Move(tmp,StorePath);
    }
    protected override void Dispose(bool disposing) {
        if(disposing){
            if(shortcut!=null)shortcut.Dispose();
            if(IsHandleCreated)Native.RemoveClipboardFormatListener(Handle);
            tray.Dispose();previews.Dispose();
        }
        base.Dispose(disposing);
    }
    [STAThread] static void Main(string[] args) {
        if(args.Length==1 && args[0]=="--self-test"){
            var data=new DataObject();data.SetText("alpha");var item=FromClipboard(data);
            if(item==null||item.Kind!=0||item.Title!="alpha")Environment.Exit(1);
            using(var bmp=new Bitmap(4,4)){bmp.SetPixel(0,0,Color.Red);using(var copy=ClipImage.Decode(ClipImage.Encode(bmp)))if(copy.GetPixel(0,0).ToArgb()!=Color.Red.ToArgb())Environment.Exit(2);}
            return;
        }
        bool first;
        using(var mutex=new Mutex(true,@"Local\BetterClipboard.Windows",out first)) {
            if(!first)return;
            Native.EnableDpi();Application.EnableVisualStyles();
            using(var form=new History())Application.Run();
        }
    }
}
