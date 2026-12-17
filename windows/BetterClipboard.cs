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
    internal bool Shareable;
    internal string SourceDevice;
    internal DateTime CapturedUtc=DateTime.UtcNow;
    internal byte[] Payload;
    internal string[] Strings {
        get { return System.Text.Encoding.UTF8.GetString(Payload).Split('\0'); }
    }
    internal string Title {
        get {
            if(Kind==1) return Ui.Label("Screenshot / image");
            if(Kind==2) return String.Join(", ",Strings.Select(Path.GetFileName));
            return Strings[0].Replace("\r"," ").Replace("\n"," ");
        }
    }
}

internal sealed class History : Form {
    readonly List<Clip> items=new List<Clip>();
    readonly ListBox list=new ListBox();
    readonly Dictionary<Clip,Bitmap> previews=new Dictionary<Clip,Bitmap>();
    readonly Dictionary<Clip,Size> imageSizes=new Dictionary<Clip,Size>();
    readonly TextBox search=new TextBox();
    readonly Panel header=new Panel();
    readonly ComboBox sourceFilter=new ComboBox{Dock=DockStyle.Fill,DropDownStyle=ComboBoxStyle.DropDownList,FlatStyle=FlatStyle.Flat,DrawMode=DrawMode.OwnerDrawFixed};
    readonly TableLayoutPanel historyBar=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=1,RowCount=2};
    readonly TableLayoutPanel historyTop=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=3,RowCount=1,Margin=Padding.Empty};
    readonly TableLayoutPanel historySources=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=2,RowCount=1,Margin=Padding.Empty};
    readonly Label sourceLabel=new Label{Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft,AutoEllipsis=true};
    bool refreshingSources;
    Label footer;
    Button footerSettings;
    readonly FlowLayoutPanel strip=new FlowLayoutPanel();
    readonly System.Windows.Forms.Timer panelTimer=new System.Windows.Forms.Timer{Interval=16};
    static readonly string[] MacSounds={"Pop","Tink","Glass","Ping","Bottle","Morse","Purr","Frog","Hero","Funk"};
    readonly System.Media.SoundPlayer fallbackChime=new System.Media.SoundPlayer(CreateCopyChime());
    System.Media.SoundPlayer importedChime;
    readonly Font badgeFont=new Font("Segoe UI",13,FontStyle.Bold);
    bool quickKeys,pointerDown;
    bool bottomStrip;
    bool pinnedOnly;
    Button allTab,pinnedTab;
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern IntPtr SendMessage(IntPtr hwnd,int message,IntPtr wparam,string text);
    bool light=SettingsWindow.Read("Clipboard","Light",0,1)==1;
    Color Surface{get{return light?Color.FromArgb(224,225,228):Color.FromArgb(96,96,96);}}
    Color PanelInk{get{return light?Color.FromArgb(32,34,37):Color.White;}}
    Color TabFill(bool active){return light?(active?Color.White:Color.FromArgb(210,211,214)):
        (active?Color.FromArgb(150,150,150):Color.FromArgb(105,105,105));}
    static readonly Color SelectedColor=Color.FromArgb(8,122,246);
    readonly NotifyIcon tray=new NotifyIcon();
    readonly string folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Better Clipboard");
    readonly Shortcut shortcut;
    bool WindowsHeld{get{return shortcut!=null&&shortcut.WindowsDown;}}
    bool HistoryHasFocus{get{return Visible&&ContainsFocus;}}
    IntPtr target;
    uint ownSequence,observedSequence;
    int alternative=SettingsWindow.Read("Clipboard","Alternative",0,3);
    bool replace=SettingsWindow.Read("Clipboard","ReplaceShortcut",1,1)==1;
    bool autoPaste=SettingsWindow.Read("Clipboard","AutoPaste",1,1)==1;
    int position=SettingsWindow.Read("Clipboard","Position",1,2);
    SettingsWindow settings;
    LanWindow lan;
    PairedLink paired;
    DevicesWindow devicesWindow;
    PermissionsWindow permissionsWindow;
    LanFirewall lanFirewall;
    static readonly int[] HistorySizes={50,100,200,500};
    static readonly int[] RetentionDays={0,1,7,30};
    int retention=SettingsWindow.Read("Clipboard","Retention",0,3);
    bool copySound=SettingsWindow.Read("Clipboard","CopySound",1,1)==1;
    int soundIndex=SettingsWindow.Read("Clipboard","SoundIndex",0,MacSounds.Length-1);
    int historySize=SettingsWindow.Read("Clipboard","HistorySize",1,3);
    readonly Label empty=new Label{Dock=DockStyle.Fill,TextAlign=ContentAlignment.TopCenter,Padding=new Padding(8,18,8,0)};
    bool exiting;
    bool paused;
    internal History(bool preview=false) {
        Icon=Native.AppIcon;
        Text="Better Clipboard"; Width=340; Height=640; ShowInTaskbar=false;
        FormBorderStyle=FormBorderStyle.None; BackColor=Surface; ForeColor=PanelInk;
        Font=new Font("Segoe UI",9); Padding=new Padding(6);
        Resize+=(sender,e)=>RoundPanel();RoundPanel();
        StartPosition=FormStartPosition.Manual; TopMost=true; KeyPreview=true;
        header.Dock=DockStyle.Top;
        var all=allTab=MakeButton(Ui.Label("All"),()=>SelectTab(false));
        var pinned=pinnedTab=MakeButton(Ui.Label("Pinned"),()=>SelectTab(true));
        allTab.BackColor=TabFill(true);
        all.AutoSize=false;pinned.AutoSize=false;all.Dock=DockStyle.Fill;pinned.Dock=DockStyle.Fill;
        search.Dock=DockStyle.Fill;search.BackColor=TabFill(false);search.ForeColor=PanelInk;
        search.BorderStyle=BorderStyle.FixedSingle;search.AccessibleName=Ui.Label("Search");
        SendMessage(search.Handle,0x1501,IntPtr.Zero,Ui.Label("⌕  Search"));
        search.TextChanged+=(sender,e)=>Fill();
        historyTop.Controls.Add(all,0,0);historyTop.Controls.Add(pinned,1,0);historyTop.Controls.Add(search,2,0);
        historySources.Controls.Add(sourceLabel,0,0);historySources.Controls.Add(sourceFilter,1,0);
        historyBar.Controls.Add(historyTop,0,0);historyBar.Controls.Add(historySources,0,1);
        header.Controls.Add(historyBar);
        LayoutHistoryBar(96);
        list.Dock=DockStyle.Fill;list.DrawMode=DrawMode.OwnerDrawVariable;list.IntegralHeight=false;
        list.BorderStyle=BorderStyle.None;list.BackColor=Surface;list.ForeColor=PanelInk;
        list.MeasureItem+=(sender,e)=>{
            var item=(Clip)list.Items[e.Index];
            e.ItemHeight=item.Kind==1?76:49;
        };
        list.DrawItem+=DrawRow;
        list.DoubleClick+=(sender,e)=>Paste(Selected());
        list.MouseDown+=(sender,e)=>{
            int index=list.IndexFromPoint(e.Location);
            if(index<0)return;
            list.SelectedIndex=index;
            if(e.Button==MouseButtons.Left && e.X>list.ClientSize.Width-43 && ((Clip)list.Items[index]).Kind==1)Edit();
        };
        footer=new Label{Dock=DockStyle.Bottom,Height=23,AccessibleName="Enter paste, Windows 1 to 9 quick paste, Control P pin, Delete remove",
            ForeColor=light?Color.DimGray:Color.FromArgb(205,205,205),Font=new Font("Segoe UI",8)};
        footerSettings=new Button{Dock=DockStyle.Right,Width=26,FlatStyle=FlatStyle.Flat,Text="\u2699",
            Font=new Font("Segoe UI Symbol",10),ForeColor=footer.ForeColor,BackColor=Color.Transparent,
            Cursor=Cursors.Hand,TabStop=false,AccessibleName=Ui.Label("Settings…")};
        footerSettings.FlatAppearance.BorderSize=0;
        footerSettings.FlatAppearance.MouseOverBackColor=Color.FromArgb(40,128,128,128);
        footerSettings.Click+=(sender,e)=>{Hide();OpenSettings();};
        footer.Controls.Add(footerSettings);
        footer.Paint+=(sender,e)=>{
            string left=Ui.Label("↵ paste    "),right=Ui.Label(" 1–9 quick paste    Ctrl P pin    Del delete");
            int first=TextRenderer.MeasureText(left,footer.Font,Size.Empty,TextFormatFlags.NoPadding).Width;
            int last=TextRenderer.MeasureText(right,footer.Font,Size.Empty,TextFormatFlags.NoPadding).Width;
            int avail=Math.Max(0,footer.Width-footerSettings.Width);
            int x=Math.Max(6,(avail-first-last-8)/2),y=(footer.Height-footer.Font.Height)/2;
            TextRenderer.DrawText(e.Graphics,left,footer.Font,new Point(x,y),footer.ForeColor,TextFormatFlags.NoPadding);
            DrawWindows(e.Graphics,x+first,y+(footer.Font.Height-8)/2,8,footer.ForeColor);
            TextRenderer.DrawText(e.Graphics,right,footer.Font,new Point(x+first+8,y),footer.ForeColor,TextFormatFlags.NoPadding);
        };
        var rowMenu=new ContextMenuStrip();
        var sendTo=new ToolStripMenuItem(Ui.Label("Send to…"));
        rowMenu.Opening+=(sender,e)=>{
            var selected=Selected();
            sendTo.Visible=paired!=null&&paired.Mode!="offline"&&paired.CanSendItem(selected);
            PopulateDestinations(sendTo,selected);
        };
        rowMenu.Items.Add(sendTo);
        rowMenu.Items.Add(Ui.Label("Paste"),null,(s,e)=>Paste(Selected()));
        rowMenu.Items.Add(Ui.Label("Edit image"),null,(s,e)=>Edit());
        rowMenu.Items.Add(Ui.Label("Pin / unpin"),null,(s,e)=>Pin());
        rowMenu.Items.Add(Ui.Label("Delete"),null,(s,e)=>DeleteSelected());
        list.ContextMenuStrip=rowMenu;
        panelTimer.Tick+=(sender,e)=>UpdatePanelInput(WindowsHeld,
            Native.Down(0x01)||Native.Down(0x02)||Native.Down(0x04),Cursor.Position,rowMenu.Visible||sourceFilter.DroppedDown);
        VisibleChanged+=(sender,e)=>{
            if(Visible){
                pointerDown=Native.Down(0x01)||Native.Down(0x02)||Native.Down(0x04);
                SetQuickKeys(WindowsHeld&&HistoryHasFocus);panelTimer.Start();
            }else{panelTimer.Stop();SetQuickKeys(false);}
        };
        Deactivate+=(sender,e)=>{
            if(Visible)BeginInvoke((Action)(()=>{
                if(Visible && !ContainsFocus && !rowMenu.Visible && !sourceFilter.DroppedDown && !Bounds.Contains(Cursor.Position))Hide();
            }));
        };
        strip.Dock=DockStyle.Fill;strip.WrapContents=false;strip.AutoScroll=true;strip.Visible=false;
        strip.Padding=new Padding(6,7,0,0);strip.ContextMenuStrip=rowMenu;
        list.SelectedIndexChanged+=(sender,e)=>{if(bottomStrip)strip.Invalidate(true);};
        sourceFilter.AccessibleName=Ui.Label("Filter by device");
        sourceFilter.DrawItem+=(sender,e)=>{
            if(e.Index<0)return;
            bool selected=(e.State&DrawItemState.Selected)!=0&&(e.State&DrawItemState.ComboBoxEdit)==0;
            using(var background=new SolidBrush(selected?SelectedColor:sourceFilter.BackColor))
                e.Graphics.FillRectangle(background,e.Bounds);
            var text=Rectangle.Inflate(e.Bounds,-4,0);
            TextRenderer.DrawText(e.Graphics,sourceFilter.Items[e.Index].ToString(),sourceFilter.Font,text,
                selected?Color.White:sourceFilter.ForeColor,TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|
                TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine);
        };
        sourceFilter.SelectedIndexChanged+=(sender,e)=>{if(!refreshingSources)Fill();};
        sourceLabel.Text=Ui.Label("Source");
        sourceLabel.ForeColor=PanelInk;
        sourceFilter.BackColor=TabFill(false);
        sourceFilter.ForeColor=PanelInk;
        Controls.Add(list);Controls.Add(strip);Controls.Add(empty);Controls.Add(footer);Controls.Add(header);
        var menu=new ContextMenuStrip();
        menu.Items.Add(Ui.Label("Open history"),null,(s,e)=>OpenPanel());
        var pause=new ToolStripMenuItem(Ui.Label("Pause history")){CheckOnClick=true};
        pause.CheckedChanged+=(s,e)=>paused=pause.Checked;menu.Items.Add(pause);
        menu.Items.Add(Ui.Label("Devices…"),null,(s,e)=>OpenDevices());
        menu.Items.Add(Ui.Label("Permissions…"),null,(s,e)=>OpenPermissions());
        menu.Items.Add(Ui.Label("Settings…"),null,(s,e)=>OpenSettings());
        menu.Items.Add(Ui.Label("Clear unpinned history…"),null,(s,e)=>{
            if(MessageBox.Show(Ui.Label("Delete all unpinned items?"),"Better Clipboard",MessageBoxButtons.OKCancel,MessageBoxIcon.Warning)!=DialogResult.OK)return;
            items.RemoveAll(item=>!item.Pinned);Save();Fill();
        });
        menu.Items.Add(Ui.Label("Exit"),null,(s,e)=>{exiting=true;Close();Application.ExitThread();});
        if(position==2)SetBottomStrip(true);
        Fill();
        if(preview)return;
        tray.Icon=Native.AppIcon;tray.Text="Better Clipboard";tray.ContextMenuStrip=menu;tray.Visible=true;
        tray.DoubleClick+=(s,e)=>OpenPanel();
        var handle=Handle;
        ReadHistory();
        lanFirewall=new LanFirewall(Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"BetterClipboardLink.exe"));
        paired=new PairedLink(this,Path.Combine(folder,"paired-devices"),ReceivePaired,ReceivePairedFiles,ReadClipboardFileDropPaths);
        paired.Changed+=()=>{
            if(paired.Mode=="offline"&&lan!=null&&!lan.IsDisposed)lan.Close();
        };
        if(paired.Mode!="offline")BeginInvoke((Action)paired.Start);
        if(!Native.AddClipboardFormatListener(handle)) throw new InvalidOperationException("Clipboard listener failed.");
        shortcut=new Shortcut(this,Matches,(key)=>{
            if(key=='V') {if(Visible) Hide();else OpenPanel();}
            else if(HistoryHasFocus && key-'1'<list.Items.Count) Paste(list.Items[key-'1'] as Clip);
        },()=>HistoryHasFocus);
        if(!shortcut.Installed) tray.ShowBalloonTip(5000,"Better Clipboard",Ui.Label("Hotkeys unavailable. Open history from the tray."),ToolTipIcon.Warning);
    }
    async void OfferFirstPermissions(){
        if(lanFirewall==null||SettingsWindow.Read("Clipboard",lanFirewall.SeenSetting,0,1)==1)return;
        var access=await System.Threading.Tasks.Task.Run(()=>lanFirewall.Check());
        if(IsDisposed)return;
        bool seen=SettingsWindow.Read("Clipboard",lanFirewall.SeenSetting,0,1)==1;
        if(LanFirewall.ShouldOffer(seen,access))OpenPermissions();
    }
    void OpenPermissions(){
        if(lanFirewall==null)return;
        if(permissionsWindow==null||permissionsWindow.IsDisposed){
            permissionsWindow=new PermissionsWindow(lanFirewall,()=>paired.SetMode("offline"));
            permissionsWindow.Shown+=(s,e)=>SettingsWindow.Write("Clipboard",lanFirewall.SeenSetting,1);
        }
        permissionsWindow.Show();
        permissionsWindow.Activate();
    }
    void OpenDevices(){
        if(paired==null)return;
        if(devicesWindow==null||devicesWindow.IsDisposed)devicesWindow=new DevicesWindow(paired,OpenLan);
        devicesWindow.Show();
        devicesWindow.Activate();
    }
    void PopulateDestinations(ToolStripMenuItem menu,Clip item){
        foreach(var old in menu.DropDownItems.Cast<ToolStripItem>().ToArray())old.Dispose();
        if(paired!=null&&paired.CanSendItem(item)){
            foreach(var device in paired.Destinations(item.Kind==2)){
                var id=device.ID;
                // Text is a device label, not a mnemonic or a command.
                menu.DropDownItems.Add(device.Name.Replace("&","&&"),null,(sender,e)=>paired.Send(item,id));
            }
        }
        if(menu.DropDownItems.Count==0)
            menu.DropDownItems.Add(new ToolStripMenuItem(Ui.Label("No connected devices")){Enabled=false});
    }
    void OpenLan(){
        if(lan==null||lan.IsDisposed)lan=new LanWindow(()=>FromClipboard(Clipboard.GetDataObject()),ReceiveLan);
        lan.Show();
        lan.Activate();
    }
    void OpenSettings() {
        if(settings!=null && !settings.IsDisposed){settings.Activate();return;}
        settings=new SettingsWindow(Ui.Label("Better Clipboard Settings"),530,!light);
        settings.Info(Ui.Label("Windows shortcut"),"Win + V");
        settings.Choice(Ui.Label("Alternative shortcut"),SettingsWindow.AlternativeShortcuts("V"),alternative,v=>{
            alternative=v;SettingsWindow.Write("Clipboard","Alternative",v);
        });
        settings.Choice(Ui.Label("History size"),new[]{Ui.Label("50 items"),Ui.Label("100 items"),Ui.Label("200 items"),Ui.Label("500 items")},historySize,v=>{
            historySize=v;SettingsWindow.Write("Clipboard","HistorySize",v);
        });
        settings.Choice(Ui.Label("Auto-clear"),new[]{Ui.Label("Never"),Ui.Label("After 1 day"),Ui.Label("After 7 days"),Ui.Label("After 30 days")},retention,v=>{
            retention=v;SettingsWindow.Write("Clipboard","Retention",v);
        });
        settings.Choice(Ui.Label("Panel position"),new[]{Ui.Label("Left"),Ui.Label("Right"),Ui.Label("Bottom")},position,v=>{
            position=v;SettingsWindow.Write("Clipboard","Position",v);
            SetBottomStrip(v==2);if(Visible)PlacePanel();
        });
        settings.Choice(Ui.Label("Appearance"),new[]{Ui.Label("Dark"),Ui.Label("Light")},light?1:0,v=>{
            light=v==1;SettingsWindow.Write("Clipboard","Light",v);
            BackColor=list.BackColor=Surface;
            ForeColor=list.ForeColor=search.ForeColor=allTab.ForeColor=pinnedTab.ForeColor=empty.ForeColor=PanelInk;
            search.BackColor=sourceFilter.BackColor=TabFill(false);
            sourceLabel.ForeColor=sourceFilter.ForeColor=PanelInk;
            footer.ForeColor=footerSettings.ForeColor=light?Color.DimGray:Color.FromArgb(205,205,205);
            allTab.BackColor=TabFill(!pinnedOnly);pinnedTab.BackColor=TabFill(pinnedOnly);
            Invalidate(true);
        });
        settings.Toggle(Ui.Label("Paste automatically"),autoPaste,v=>{
            autoPaste=v;SettingsWindow.Write("Clipboard","AutoPaste",v?1:0);
        });
        settings.Toggle(Ui.Label("Replace Windows shortcut"),replace,v=>{
            replace=v;SettingsWindow.Write("Clipboard","ReplaceShortcut",v?1:0);
        });
        settings.Toggle(Ui.Label("Play a sound on copy"),copySound,v=>{
            copySound=v;SettingsWindow.Write("Clipboard","CopySound",v?1:0);
            if(v)PlayCopyChime();
        });
        var available=Enumerable.Range(0,MacSounds.Length).Where(i=>i==0||File.Exists(MacSoundFile(i))).ToList();
        settings.Choice(Ui.Label("Copy sound"),available.Select(i=>i==0&&!File.Exists(MacSoundFile(i))
            ?Ui.Label("Built-in chime"):MacSounds[i]).ToArray(),Math.Max(0,available.IndexOf(soundIndex)),v=>{
            soundIndex=available[v];SettingsWindow.Write("Clipboard","SoundIndex",soundIndex);
            PlayCopyChime();
        });
        settings.Choice(Ui.Label("Interface language (restart)"),new[]{"English","Русский"},Ui.Russian?1:0,
            v=>SettingsWindow.Write("Clipboard","UiLanguage",v));
        settings.StartAtLogin("Better Clipboard");
        bool clipOn=paired!=null?paired.ShareClipboard:SettingsWindow.Read("Clipboard","ShareClipboard",1,1)==1;
        bool filesOn=paired!=null?paired.ShareFiles:SettingsWindow.Read("Clipboard","ShareFiles",0,1)==1;
        settings.Toggle(Ui.Label("Clipboard")+" — "+Ui.Label("Sync text and images"),clipOn,v=>{
            bool f=paired!=null?paired.ShareFiles:SettingsWindow.Read("Clipboard","ShareFiles",0,1)==1;
            if(paired!=null)paired.SetSharePolicy(v,f);
            else SettingsWindow.Write("Clipboard","ShareClipboard",v?1:0);
        });
        settings.Toggle(Ui.Label("Files")+" — "+Ui.Label("Sync files and folders"),filesOn,v=>{
            bool c=paired!=null?paired.ShareClipboard:SettingsWindow.Read("Clipboard","ShareClipboard",1,1)==1;
            if(paired!=null)paired.SetSharePolicy(c,v);
            else SettingsWindow.Write("Clipboard","ShareFiles",v?1:0);
        });
        settings.ActionButton(Ui.Label("Devices…"),OpenDevices);
        settings.ActionButton(Ui.Label("Permissions…"),OpenPermissions);
        settings.Icon=Native.AppIcon;
        settings.Show();
    }
    Button MakeButton(string label,Action action) {
        var b=new Button{Text=label,AutoSize=true,FlatStyle=FlatStyle.Flat,BackColor=TabFill(false),ForeColor=PanelInk,Margin=new Padding(2)};
        b.FlatAppearance.BorderSize=0;b.Margin=new Padding(0,0,0,0);
        b.Click+=(s,e)=>action();
        b.Paint+=(sender,e)=>{
            var g=e.Graphics;
            g.Clear(Surface);g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var path=Round(Rectangle.Inflate(b.ClientRectangle,-1,-1),6))
                using(var brush=new SolidBrush(b.BackColor))g.FillPath(brush,path);
            TextRenderer.DrawText(g,b.Text,b.Font,b.ClientRectangle,b.ForeColor,
                TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPadding);
            if(b.Focused)ControlPaint.DrawFocusRectangle(g,Rectangle.Inflate(b.ClientRectangle,-5,-4));
        };
        return b;
    }
    static void DrawWindows(Graphics g,int x,int y,int size,Color color){
        int pane=(size-1)/2;
        using(var fill=new SolidBrush(color)){
            g.FillRectangle(fill,x,y,pane,pane);g.FillRectangle(fill,x+pane+1,y,pane,pane);
            g.FillRectangle(fill,x,y+pane+1,pane,pane);g.FillRectangle(fill,x+pane+1,y+pane+1,pane,pane);
        }
    }
    void UpdatePanelInput(bool win,bool down,Point pointer,bool menuVisible){
        SetQuickKeys(win&&HistoryHasFocus);
        if(down&&!pointerDown&&!Bounds.Contains(pointer)&&!menuVisible)Hide();
        pointerDown=down;
    }
    void SetQuickKeys(bool enabled){
        if(quickKeys==enabled)return;
        quickKeys=enabled;
        list.Invalidate();strip.Invalidate(true);
    }
    void DrawQuickNumber(Graphics g,Rectangle bounds,int number,bool selected){
        var color=selected?Color.White:(light?Color.FromArgb(85,89,97):Color.FromArgb(216,218,222));
        if(quickKeys){
            using(var path=Round(bounds,8))
            using(var fill=new SolidBrush(selected?Color.FromArgb(55,255,255,255):(light?Color.FromArgb(205,219,239):Color.FromArgb(127,140,159))))
                g.FillPath(fill,path);
            color=selected||!light?Color.White:Color.FromArgb(29,55,89);
        }
        TextRenderer.DrawText(g,number.ToString(),quickKeys?badgeFont:Font,bounds,color,
            TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter|TextFormatFlags.NoPadding);
    }
    static MemoryStream CreateCopyChime(){
        const int rate=22050,count=2205;
        var stream=new MemoryStream();
        using(var writer=new BinaryWriter(stream,System.Text.Encoding.ASCII,true)){
            writer.Write(System.Text.Encoding.ASCII.GetBytes("RIFF"));
            writer.Write(36+count*2);
            writer.Write(System.Text.Encoding.ASCII.GetBytes("WAVEfmt "));
            writer.Write(16);writer.Write((short)1);writer.Write((short)1);
            writer.Write(rate);writer.Write(rate*2);writer.Write((short)2);writer.Write((short)16);
            writer.Write(System.Text.Encoding.ASCII.GetBytes("data"));writer.Write(count*2);
            for(int i=0;i<count;i++){
                double t=(double)i/rate,envelope=Math.Min(1,i/85.0)*Math.Pow(1.0-i/(double)count,2);
                writer.Write((short)((Math.Sin(2*Math.PI*880*t)+0.4*Math.Sin(2*Math.PI*1320*t))*12000*envelope));
            }
        }
        stream.Position=0;return stream;
    }
    static string MacSoundFile(int index){
        return Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"Sounds",MacSounds[index]+".wav");
    }
    void PlayCopyChime(){
        string path=MacSoundFile(soundIndex);
        try{
            if(File.Exists(path)){
                if(importedChime==null)importedChime=new System.Media.SoundPlayer(path);
                else if(importedChime.SoundLocation!=path)importedChime.SoundLocation=path;
                importedChime.Play();
            }else fallbackChime.Play();
        }catch(InvalidOperationException){fallbackChime.Play();}
        catch(IOException){fallbackChime.Play();}
    }

    void RoundPanel(){
        using(var path=Round(new Rectangle(0,0,Width,Height),14))Region=new Region(path);
    }
    void SetBottomStrip(bool enabled){
        bottomStrip=enabled;
        list.Visible=!enabled;strip.Visible=enabled;
        if(!enabled)ClearStrip();
        Fill();
    }
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(Point point,uint flags);
    [DllImport("Shcore.dll")] static extern int GetDpiForMonitor(IntPtr monitor,int kind,out uint x,out uint y);
    static int MonitorDpi(Point point){
        try{
            uint x,y;
            if(GetDpiForMonitor(MonitorFromPoint(point,2),0,out x,out y)==0 && x>=72 && x<=480)return (int)x;
        }catch(DllNotFoundException){}
        catch(EntryPointNotFoundException){}
        return 96;
    }
    static int Scale(int value,int dpi){return (value*dpi+48)/96;}
    void LayoutHistoryBar(int dpi){
        historyBar.SuspendLayout();
        try{
            historyBar.Padding=new Padding(Scale(5,dpi),Scale(4,dpi),Scale(5,dpi),Scale(5,dpi));
            historyBar.RowStyles.Clear();
            historyBar.RowStyles.Add(new RowStyle(SizeType.Absolute,Scale(25,dpi)));
            historyBar.RowStyles.Add(new RowStyle(SizeType.Absolute,Scale(25,dpi)));
            historyTop.ColumnStyles.Clear();
            historyTop.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,Scale(43,dpi)));
            historyTop.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,Scale(110,dpi)));
            historyTop.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
            historySources.ColumnStyles.Clear();
            historySources.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,Scale(68,dpi)));
            historySources.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
            search.Margin=new Padding(Scale(6,dpi),Scale(2,dpi),0,0);
            allTab.Margin=pinnedTab.Margin=new Padding(0,0,Scale(2,dpi),Scale(2,dpi));
            sourceFilter.Margin=new Padding(0,Scale(2,dpi),0,0);
            sourceFilter.ItemHeight=Scale(18,dpi);
            sourceLabel.Margin=new Padding(Scale(3,dpi),0,0,0);
            header.Height=Scale(59,dpi);
        }finally{historyBar.ResumeLayout(true);}
    }
    void PlacePanel(){
        var pointer=Cursor.Position;
        var area=Screen.FromPoint(pointer).WorkingArea;
        int dpi=MonitorDpi(pointer),margin=Scale(10,dpi);
        LayoutHistoryBar(dpi);
        Size=bottomStrip?new Size(Math.Max(1,area.Width-2*margin),Math.Min(area.Height,Scale(284,dpi))):
            new Size(Math.Min(area.Width,Scale(340,dpi)),Math.Max(1,area.Height-2*margin));
        Location=new Point(bottomStrip||position==0?area.Left+margin:area.Right-Width-margin,area.Bottom-Height-margin);
    }
    void ClearStrip(){
        while(strip.Controls.Count>0)strip.Controls[0].Dispose();
    }
    void FillStrip(){
        ClearStrip();
        for(int i=0;i<list.Items.Count;i++){
            int index=i;
            var item=(Clip)list.Items[index];
            var card=new Panel{Size=new Size(200,170),Margin=new Padding(0,0,8,0),Cursor=Cursors.Hand,
                AccessibleName=item.Title};
            card.Paint+=(sender,e)=>DrawCard(e.Graphics,card.ClientRectangle,item,index);
            card.MouseDown+=(sender,e)=>{
                list.SelectedIndex=index;strip.Invalidate(true);
                if(e.Button==MouseButtons.Left && item.Kind==1 && e.Y>140 && e.X>163)Edit();
            };
            card.DoubleClick+=(sender,e)=>Paste(item);
            strip.Controls.Add(card);
        }
    }
    void DrawCard(Graphics g,Rectangle bounds,Clip item,int index){
        bool selected=list.SelectedIndex==index;
        g.SmoothingMode=SmoothingMode.AntiAlias;g.Clear(Surface);
        using(var path=Round(Rectangle.Inflate(bounds,-1,-1),12))
        using(var fill=new SolidBrush(selected?SelectedColor:TabFill(false)))
        using(var border=new Pen(selected?SelectedColor:Color.FromArgb(108,108,108),selected?2:1)){
            g.FillPath(fill,path);g.DrawPath(border,path);
        }
        if(index<9)DrawQuickNumber(g,new Rectangle(9,8,26,24),index+1,selected);
        Bitmap thumb;
        if(previews.TryGetValue(item,out thumb)){
            var box=new Rectangle(20,40,160,100);
            float scale=Math.Min((float)box.Width/thumb.Width,(float)box.Height/thumb.Height);
            float w=thumb.Width*scale,h=thumb.Height*scale;
            g.DrawImage(thumb,box.X+(box.Width-w)/2,box.Y+(box.Height-h)/2,w,h);
            TextRenderer.DrawText(g,"↗",Font,new Rectangle(171,145,22,17),Color.DeepSkyBlue,TextFormatFlags.HorizontalCenter);
        }else{
            int top=item.Kind==2?76:40;
            if(item.Kind==2)TextRenderer.DrawText(g,"▤",Font,new Rectangle(10,40,40,28),selected?Color.White:PanelInk);
            TextRenderer.DrawText(g,item.Title,Font,new Rectangle(10,top,180,139-top),selected?Color.White:PanelInk,
                TextFormatFlags.EndEllipsis|TextFormatFlags.WordBreak);
        }
        if(item.Pinned)TextRenderer.DrawText(g,"★",Font,new Rectangle(176,8,18,18),selected?Color.White:PanelInk);
        string detail=item.SourceDevice??(item.Kind==1?Ui.Label("Image · PNG"):item.Kind==2?Ui.Label("Files"):Ui.Label("Text"));
        TextRenderer.DrawText(g,detail,Font,
            new Rectangle(10,146,153,16),selected?Color.White:PanelInk,TextFormatFlags.EndEllipsis|TextFormatFlags.SingleLine);
    }
    void SelectTab(bool pinned) {
        pinnedOnly=pinned;
        allTab.BackColor=TabFill(!pinned);
        pinnedTab.BackColor=TabFill(pinned);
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
    void DrawRow(object sender,DrawItemEventArgs e) {
        if(e.Index<0)return;
        var item=(Clip)list.Items[e.Index];
        bool selected=(e.State&DrawItemState.Selected)!=0;
        var r=e.Bounds;
        e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
        using(var fill=new SolidBrush(Surface))e.Graphics.FillRectangle(fill,r);
        if(selected)using(var path=Round(new Rectangle(r.X,r.Y+1,r.Width,r.Height-2),9))
            using(var fill=new SolidBrush(SelectedColor))e.Graphics.FillPath(fill,path);
        var badge=new Rectangle(r.X+28,r.Y+(r.Height-24)/2,26,24);
        if(e.Index<9)DrawQuickNumber(e.Graphics,badge,e.Index+1,selected);
        var preview=new Rectangle(r.X+71,r.Y+(r.Height-(item.Kind==1?59:25))/2,item.Kind==1?87:26,item.Kind==1?59:25);
        Bitmap thumbnail;
        if(previews.TryGetValue(item,out thumbnail)){
            using(var path=Round(preview,5)){
                var state=e.Graphics.Save();e.Graphics.SetClip(path);
                e.Graphics.FillRectangle(Brushes.DimGray,preview);
                float scale=Math.Min((float)preview.Width/thumbnail.Width,(float)preview.Height/thumbnail.Height);
                var w=thumbnail.Width*scale;var h=thumbnail.Height*scale;
                e.Graphics.DrawImage(thumbnail,preview.X+(preview.Width-w)/2,preview.Y+(preview.Height-h)/2,w,h);
                e.Graphics.Restore(state);e.Graphics.DrawPath(Pens.DimGray,path);
            }
        }
        else TextRenderer.DrawText(e.Graphics,item.Kind==2?"▤":(item.Title.StartsWith("http",StringComparison.OrdinalIgnoreCase)?"↗":"≡"),
            Font,preview,selected?Color.White:PanelInk,TextFormatFlags.HorizontalCenter|TextFormatFlags.VerticalCenter);
        int start=item.Kind==1?168:108;
        var label=new Rectangle(r.X+start,r.Y+6,Math.Max(0,r.Width-start-(item.Kind==1?41:15)),r.Height-12);
        var main=item.Kind==1?new Rectangle(label.X,label.Y+17,label.Width,18):
            item.SourceDevice==null?label:new Rectangle(label.X,label.Y,label.Width,20);
        TextRenderer.DrawText(e.Graphics,(item.Pinned?"★ ":"")+(item.Kind==1?Ui.Label("Image"):item.Title),Font,main,selected?Color.White:PanelInk,
            TextFormatFlags.EndEllipsis|TextFormatFlags.VerticalCenter|(item.Kind==1?TextFormatFlags.SingleLine:TextFormatFlags.WordBreak));
        if(item.Kind==1) {
            var details=new Rectangle(label.X,label.Y+34,label.Width,16);
            Size size;
            string summary=imageSizes.TryGetValue(item,out size)?size.Width+"×"+size.Height+" · PNG":"PNG";
            if(item.SourceDevice!=null)summary+=" · "+item.SourceDevice;
            TextRenderer.DrawText(e.Graphics,summary,Font,details,
                selected?Color.White:(light?Color.DimGray:Color.LightGray),TextFormatFlags.EndEllipsis|TextFormatFlags.SingleLine);
            TextRenderer.DrawText(e.Graphics,"↗",Font,new Rectangle(r.Right-36,r.Y,26,r.Height),
                selected?Color.White:(light?Color.RoyalBlue:Color.DeepSkyBlue),TextFormatFlags.VerticalCenter|TextFormatFlags.HorizontalCenter);
        }
        if(item.Kind!=1&&item.SourceDevice!=null){
            var origin=new Rectangle(label.X,label.Y+21,label.Width,16);
            TextRenderer.DrawText(e.Graphics,item.SourceDevice,Font,origin,selected?Color.White:PanelInk,
                TextFormatFlags.EndEllipsis|TextFormatFlags.SingleLine);
        }
    }
    bool Matches(int key,bool win) {
        bool ctrl=Native.Down(0x11), alt=Native.Down(0x12), shift=Native.Down(0x10);
        if(key=='V') return (replace && win && !ctrl && !alt && !shift)||
            (!win && SettingsWindow.MatchesAlternative(alternative,ctrl,alt,shift));
        return HistoryHasFocus && win && !ctrl && !alt && !shift && key>='1' && key<='9';
    }
    void OpenPanel() {
        if(Visible){Activate();return;}
        target=Native.GetForegroundWindow();
        PlacePanel();
        Fill();Show();Activate();
        if(bottomStrip)search.Focus();else list.Focus();
    }
    protected override void OnFormClosing(FormClosingEventArgs e) {
        if(!exiting && e.CloseReason==CloseReason.UserClosing){e.Cancel=true;Hide();}
        base.OnFormClosing(e);
    }
    protected override bool ProcessCmdKey(ref Message msg, Keys key) {
        if(key==Keys.Escape){Hide();return true;}
        if(key==Keys.Enter){Paste(Selected());return true;}
        if(bottomStrip && (key==Keys.Left||key==Keys.Right) && !search.Focused && list.Items.Count>0){
            list.SelectedIndex=Math.Max(0,Math.Min(list.Items.Count-1,list.SelectedIndex+(key==Keys.Right?1:-1)));
            strip.ScrollControlIntoView(strip.Controls[list.SelectedIndex]);return true;
        }
        if(key==Keys.Delete){DeleteSelected();return true;}
        if(key==(Keys.Control|Keys.P)){Pin();return true;}
        return base.ProcessCmdKey(ref msg,key);
    }
    protected override void WndProc(ref Message m) {
        if(m.Msg==0x02E0)LayoutHistoryBar((int)(m.WParam.ToInt64()&0xffff));
        if(m.Msg==0x031D && !paused){
            uint sequence=Native.GetClipboardSequenceNumber();
            if(sequence!=ownSequence&&sequence!=observedSequence)
                try{CaptureClipboard();observedSequence=sequence;}catch(Exception e){Debug.WriteLine(e.Message);}
        }
        base.WndProc(ref m);
    }
    internal static Clip FromClipboard(IDataObject data) {
        if(data==null || data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing",false) ||
            data.GetDataPresent("org.nspasteboard.ConcealedType",false) ||
            data.GetDataPresent("org.nspasteboard.TransientType",false) ||
            data.GetDataPresent("org.nspasteboard.AutoGeneratedType",false) ||
            data.GetDataPresent("de.petermaurer.TransientPasteboardType",false) ||
            data.GetDataPresent("com.agilebits.onepassword",false))return null;
        bool shareable=!ExplicitlyDisabled(data,"CanUploadToCloudClipboard");
        if(ExplicitlyDisabled(data,"CanIncludeInClipboardHistory"))return null;
        var paths=data.GetData(DataFormats.FileDrop) as string[];
        if(paths!=null && paths.Length>0){
            var validPaths=paths.Where(p=>!String.IsNullOrWhiteSpace(p)).ToArray();
            if(validPaths.Length==0)return null;
            var filesItem=Pack(2,String.Join("\0",validPaths));
            filesItem.Shareable=shareable;
            return filesItem;
        }
        using(var bmp=ClipImage.Read(data)) {
            if(bmp!=null) return new Clip{Kind=1,Payload=ClipImage.Encode(bmp),Shareable=shareable};
        }
        string text=data.GetData(DataFormats.UnicodeText) as string;
        if(String.IsNullOrEmpty(text)||SharingPayload.IsInvitation(text))return null;
        var item=Pack(0,text);item.Shareable=shareable;return item;
    }
    static bool ExplicitlyDisabled(IDataObject data,string format){
        if(!data.GetDataPresent(format,false))return false;
        var value=data.GetData(format,false);
        var stream=value as MemoryStream;
        var bytes=stream==null?value as byte[]:stream.ToArray();
        if(value is int)return (int)value==0;
        // An unrecognized privacy marker must not permit uploading.
        return bytes==null||bytes.Length<4||BitConverter.ToInt32(bytes,0)==0;
    }
    static Clip Pack(byte kind,string value) {
        return new Clip{Kind=kind,Payload=System.Text.Encoding.UTF8.GetBytes(value)};
    }
    static string[] ReadClipboardFileDropPaths(){
        try{
            var data=Clipboard.GetDataObject();
            return data==null?null:data.GetData(DataFormats.FileDrop) as string[];
        }catch(Exception){return null;}
    }
    bool IsIncomingStagedClip(Clip item){
        return item!=null&&item.Kind==2&&paired!=null&&paired.IsStagedTransferPath(item.Strings);
    }
    void CaptureClipboard(bool notify=true) {
        var item=FromClipboard(Clipboard.GetDataObject());
        if(item==null)return;
        StoreClip(item,notify);
        if(paired!=null){
            paired.ProtectClipboardPaths(item.Kind==2?item.Strings:null);
            bool sent=paired.Online&&!IsIncomingStagedClip(item)&&paired.Send(item,null);
            if(!sent)paired.NotifyLocalCopy();
            else paired.BumpLocalCopyGeneration();
        }
    }
    void ReceiveLan(string kind,byte[] bytes){
        StoreIncoming(kind,bytes,null);
    }
    void ReceivePaired(SharingEvent item,byte[] bytes){
        StorePaired(item,bytes,paired.Online,WriteSystemClipboard);
    }
    void ReceivePairedFiles(SharingEvent item,bool shouldApply){
        StorePairedFiles(item,shouldApply,WriteSystemClipboard);
    }
    internal void StorePairedFiles(SharingEvent item,bool shouldApply,Action<Clip> applyClipboard){
        if(item==null||item.Paths==null||item.Paths.Length==0)return;
        var cleanPaths=item.Paths.Where(p=>!String.IsNullOrWhiteSpace(p)).ToArray();
        if(cleanPaths.Length==0)return;
        var clip=new Clip{
            Kind=2,
            Payload=System.Text.Encoding.UTF8.GetBytes(String.Join("\0",cleanPaths)),
            SourceDevice=SharingPayload.DeviceName(item.Name),
            Shareable=true,
        };
        StoreClip(clip,false);
        if(shouldApply&&applyClipboard!=null)applyClipboard(clip);
    }
    internal void StorePaired(SharingEvent item,byte[] bytes,bool online,Action<Clip> applyClipboard){
        var clip=StoreIncoming(item.Kind,bytes,SharingPayload.DeviceName(item.Name));
        if(clip!=null&&item.Apply&&online)applyClipboard(clip);
    }
    Clip StoreIncoming(string kind,byte[] bytes,string source){
        if(!SharingPayload.Valid(kind,bytes))return null;
        if(kind=="png"){
            using(var image=ClipImage.Decode(bytes)){
                if(image.Width<1||image.Height<1)return null;
            }
        }
        var item=new Clip{Kind=kind=="png"?(byte)1:(byte)0,Payload=bytes,SourceDevice=source,Shareable=true};
        StoreClip(item,false);
        return item;
    }
    void StoreClip(Clip item,bool notify){
        if(item.Payload.Length>32*1024*1024)return;
        var duplicate=items.Find(x=>x.Kind==item.Kind && x.Payload.SequenceEqual(item.Payload));
        if(duplicate!=null){item.Pinned=duplicate.Pinned;items.Remove(duplicate);}
        items.Insert(0,item);
        if(retention>0){
            var cutoff=DateTime.UtcNow.AddDays(-RetentionDays[retention]);
            items.RemoveAll(x=>!x.Pinned && x.CapturedUtc<cutoff);
        }
        if(copySound && notify)PlayCopyChime();
        while(items.Count>HistorySizes[historySize] || items.Sum(x=>(long)x.Payload.Length)>96*1024*1024) {
            var old=items.FindLastIndex(x=>!x.Pinned);
            if(old<0) break;
            items.RemoveAt(old);
        }
        Save();
        if(Visible) Fill();
    }
    string RefreshSources(){
        int previousIndex=sourceFilter.SelectedIndex;
        var previous=previousIndex>1?sourceFilter.SelectedItem as string:null;
        var names=items.Select(item=>item.SourceDevice).Where(name=>name!=null)
            .Distinct(StringComparer.CurrentCultureIgnoreCase).OrderBy(name=>name,StringComparer.CurrentCultureIgnoreCase).ToArray();
        var choices=new[]{Ui.Label("All devices"),Ui.Label("This device")}.Concat(names).ToArray();
        refreshingSources=true;
        try{
            if(!sourceFilter.Items.Cast<string>().SequenceEqual(choices)){
                sourceFilter.Items.Clear();
                sourceFilter.Items.AddRange(choices);
                int index=Array.FindIndex(names,name=>String.Equals(previous,name,StringComparison.CurrentCultureIgnoreCase));
                sourceFilter.SelectedIndex=previousIndex==1?1:index<0?0:index+2;
            }
            return sourceFilter.SelectedIndex>1?sourceFilter.SelectedItem as string:null;
        }finally{refreshingSources=false;}
    }
    void Fill() {
        var source=RefreshSources();
        bool localOnly=sourceFilter.SelectedIndex==1;
        list.BeginUpdate();
        try {
            var selected=Selected();
            list.Items.Clear();
            ClearPreviews();
            for(int i=0;i<items.Count;i++){
                var item=items[i]; var text=item.Title;
                if(pinnedOnly&&!item.Pinned || localOnly&&item.SourceDevice!=null ||
                    source!=null&&!String.Equals(item.SourceDevice,source,StringComparison.CurrentCultureIgnoreCase))continue;
                if(search.Text.Length>0&&text.IndexOf(search.Text,StringComparison.CurrentCultureIgnoreCase)<0&&
                    (item.SourceDevice==null||item.SourceDevice.IndexOf(search.Text,StringComparison.CurrentCultureIgnoreCase)<0))continue;
                if(text.Length>90)text=text.Substring(0,90)+"…";
                if(item.Kind==1) try {
                    using(var image=ClipImage.Decode(item.Payload)) {
                        imageSizes[item]=image.Size;
                        double scale=Math.Min(1,Math.Min((bottomStrip?160.0:87.0)/image.Width,(bottomStrip?100.0:59.0)/image.Height));
                        previews[item]=new Bitmap(image,Math.Max(1,(int)(image.Width*scale)),Math.Max(1,(int)(image.Height*scale)));
                    }
                } catch(ArgumentException){}
                list.Items.Add(item);
            }
            if(list.Items.Count>0)list.SelectedIndex=selected!=null && list.Items.Contains(selected)?list.Items.IndexOf(selected):0;
            if(bottomStrip)FillStrip();
            empty.Text=search.TextLength>0||sourceFilter.SelectedIndex>0?Ui.Label("No results"):pinnedOnly?Ui.Label("No pinned items"):Ui.Label("Clipboard history is empty");
            empty.ForeColor=PanelInk;
            bool noItems=list.Items.Count==0;
            empty.Visible=noItems;
            list.Visible=!noItems&&!bottomStrip;
            strip.Visible=!noItems&&bottomStrip;
        } finally {list.EndUpdate();}
    }
    void ClearPreviews(){
        foreach(var thumbnail in previews.Values)thumbnail.Dispose();
        previews.Clear();imageSizes.Clear();
    }
    Clip Selected(){return list.SelectedItem as Clip;}
    void Pin(){var item=Selected();if(item!=null){item.Pinned=!item.Pinned;Save();Fill();}}
    void DeleteSelected(){var item=Selected();if(item!=null){items.Remove(item);Save();Fill();}}
    void WriteSystemClipboard(Clip item){
        if(item.Kind==1){using(var image=ClipImage.Decode(item.Payload))ClipImage.Write(image);}
        else if(item.Kind==2){
            var paths=new System.Collections.Specialized.StringCollection();
            paths.AddRange(item.Strings);Clipboard.SetFileDropList(paths);
        }else Clipboard.SetText(item.Strings[0]);
        ownSequence=Native.GetClipboardSequenceNumber();
        if(paired!=null)paired.ProtectClipboardPaths(item.Kind==2?item.Strings:null);
    }
    void Paste(Clip item) {
        if(item==null)return;
        try{WriteSystemClipboard(item);}
        catch(Exception e){MessageBox.Show(this,e.Message,Text);return;}
        Hide();
        if(!autoPaste || target==IntPtr.Zero || (Native.GetForegroundWindow()!=target && !Native.SetForegroundWindow(target)))return;
        var timer=new System.Windows.Forms.Timer{Interval=45};
        int waits=0;
        timer.Tick+=(s,e)=>{
            if(++waits<25 && (WindowsHeld||Native.Down(0x11)||Native.Down(0x12)||Native.Down(0x10)))return;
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
        if(!File.Exists(editor))
            editor=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs","Better Screenshot","BetterScreenshot.exe");
        if(!File.Exists(editor)){MessageBox.Show(this,Ui.Label("Place BetterScreenshot.exe alongside BetterClipboard.exe."),Text);return;}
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
                int count=r.ReadInt32();if(count<0 || count>(r.BaseStream.Length-r.BaseStream.Position)/6)return;
                for(int i=0;i<count;i++){
                    var item=new Clip {Kind=r.ReadByte(),Pinned=r.ReadBoolean()};
                    int size=r.ReadInt32();
                    if(item.Kind>2||size<0||size>32*1024*1024||size>r.BaseStream.Length-r.BaseStream.Position)throw new InvalidDataException();
                    item.Payload=r.ReadBytes(size);items.Add(item);
                }
                if(r.BaseStream.Length-r.BaseStream.Position>=8L*items.Count){
                    foreach(var item in items){
                        long ticks=r.ReadInt64();
                        if(ticks>0 && ticks<=DateTime.MaxValue.Ticks)item.CapturedUtc=new DateTime(ticks,DateTimeKind.Utc);
                    }
                }
                ReadSharingMetadata(r);
            }
        } catch(IOException){items.Clear();}
    }
    const int SharingMetadataMagic=0x31534D42;
    void ReadSharingMetadata(BinaryReader reader){
        var stream=reader.BaseStream;
        if(stream.Length-stream.Position<8||reader.ReadInt32()!=SharingMetadataMagic||reader.ReadInt32()!=items.Count)return;
        try{
            foreach(var item in items){
                bool canShare=reader.ReadBoolean();
                int size=reader.ReadUInt16();
                if(size>512||size>stream.Length-stream.Position)break;
                if(size>0)item.SourceDevice=SharingPayload.DeviceName(System.Text.Encoding.UTF8.GetString(reader.ReadBytes(size)));
                item.Shareable=canShare;
            }
        }catch(EndOfStreamException){}
    }
    void Save() {
        Directory.CreateDirectory(folder);
        var tmp=StorePath+".tmp";
        using(var w=new BinaryWriter(File.Create(tmp))) {
            w.Write(0x42434331);w.Write(items.Count);
            foreach(var x in items){w.Write(x.Kind);w.Write(x.Pinned);w.Write(x.Payload.Length);w.Write(x.Payload);}
            foreach(var x in items)w.Write(x.CapturedUtc.Ticks);
            w.Write(SharingMetadataMagic);w.Write(items.Count);
            foreach(var x in items){
                w.Write(x.Shareable);
                var name=x.SourceDevice==null?new byte[0]:System.Text.Encoding.UTF8.GetBytes(x.SourceDevice);
                w.Write((ushort)name.Length);w.Write(name);
            }
        }
        if(File.Exists(StorePath))File.Replace(tmp,StorePath,null);else File.Move(tmp,StorePath);
    }
    protected override void Dispose(bool disposing) {
        if(disposing){
            if(permissionsWindow!=null)permissionsWindow.Dispose();
            if(devicesWindow!=null)devicesWindow.Dispose();
            if(paired!=null)paired.Dispose();
            if(lan!=null)lan.Dispose();
            if(shortcut!=null)shortcut.Dispose();
            if(IsHandleCreated)Native.RemoveClipboardFormatListener(Handle);
            panelTimer.Dispose();badgeFont.Dispose();fallbackChime.Stream.Dispose();fallbackChime.Dispose();
            if(importedChime!=null)importedChime.Dispose();
            tray.Dispose();ClearPreviews();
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
            using(var form=new History()){
                form.BeginInvoke((Action)(()=>{
                    if(args.Length==1&&args[0]=="--lan")form.OpenLan();
                    else if(args.Length==1&&args[0]=="--devices")form.OpenDevices();
                    else if(args.Length==1&&args[0]=="--permissions"){form.OpenPermissions();return;}
                    form.OfferFirstPermissions();
                }));
                Application.Run();
            }
        }
    }
}
