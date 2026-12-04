using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

internal sealed class SharingEvent {
    public SharingEvent(){}
    public string Type{get;set;}
    public string ID{get;set;}
    public string Name{get;set;}
    public string Mode{get;set;}
    public string Code{get;set;}
    public string Text{get;set;}
    public string Kind{get;set;}
    public string Data{get;set;}
    public bool Trusted{get;set;}
    public bool Connected{get;set;}
    public bool Apply{get;set;}
    public bool Approved{get;set;}
    internal bool Unavailable{get;set;}
}

internal static class SharingPayload {
    static readonly UTF8Encoding StrictUtf8=new UTF8Encoding(false,true);
    sealed class Envelope {
        public Envelope(){}
        public int Version{get;set;}
        public string Address{get;set;}
        public string Pin{get;set;}
        public string Token{get;set;}
    }
    static byte[] Base64Url(string value){
        return Convert.FromBase64String(value.Replace('-','+').Replace('_','/')+
            new string('=',(4-value.Length%4)%4));
    }
    internal static bool IsInvitation(string value){
        if(String.IsNullOrWhiteSpace(value))return false;
        string text=value.Trim();
        if(text.StartsWith("BC1-",StringComparison.Ordinal))return true;
        if(text.Length<80 || text.Length>1024 || text.Any(c=>!(Char.IsLetterOrDigit(c)||c=='-'||c=='_')))return false;
        try{
            var payload=new JavaScriptSerializer().Deserialize<Envelope>(StrictUtf8.GetString(Base64Url(text)));
            if(payload==null || payload.Version!=1 || String.IsNullOrEmpty(payload.Address) ||
                String.IsNullOrEmpty(payload.Token) || String.IsNullOrEmpty(payload.Pin) ||
                payload.Pin.Length!=64 || !payload.Pin.All(Uri.IsHexDigit) || Base64Url(payload.Token).Length!=32)return false;
            int separator=payload.Address.LastIndexOf(':');
            int port;
            IPAddress ip;
            return separator>0 && IPAddress.TryParse(payload.Address.Substring(0,separator).Trim('[',']'),out ip)
                && Int32.TryParse(payload.Address.Substring(separator+1),out port) && port>0 && port<=65535;
        }catch(ArgumentException){return false;}
        catch(InvalidOperationException){return false;}
        catch(FormatException){return false;}
    }
    internal static bool Valid(string kind,byte[] bytes){
        if(bytes==null||bytes.Length==0)return false;
        if(kind=="text"){
            if(bytes.Length>1024*1024)return false;
            try{
                string value=StrictUtf8.GetString(bytes);
                return value.IndexOf('\0')<0 && !IsInvitation(value);
            }catch(DecoderFallbackException){return false;}
        }
        if(kind!="png"||bytes.Length<33||bytes.Length>32*1024*1024)return false;
        byte[] signature={137,80,78,71,13,10,26,10};
        for(int i=0;i<signature.Length;i++)if(bytes[i]!=signature[i])return false;
        long width=BigEndian32(bytes,16),height=BigEndian32(bytes,20);
        return bytes[12]=='I'&&bytes[13]=='H'&&bytes[14]=='D'&&bytes[15]=='R'&&
            width>0&&height>0&&width<=40000000&&height<=40000000&&width*height<=40000000;
    }
    static long BigEndian32(byte[] bytes,int index){
        return (long)bytes[index]<<24 | (long)bytes[index+1]<<16 | (long)bytes[index+2]<<8 | bytes[index+3];
    }
    internal static string Kind(Clip item){return item.Kind==0?"text":item.Kind==1?"png":null;}
    internal static bool CanSend(Clip item){
        return item!=null && item.Shareable && Valid(Kind(item),item.Payload);
    }
    internal static string DeviceName(string name){
        if(String.IsNullOrWhiteSpace(name))return Ui.Label("Unknown device");
        var clean=new string(name.Where(c=>!Char.IsControl(c)).Take(128).ToArray()).Trim();
        return clean.Length==0?Ui.Label("Unknown device"):clean;
    }
}

internal sealed class PairedLink : IDisposable {
    static readonly string[] Modes={"offline","manual","online"};
    sealed class Command {
        internal readonly SharingEvent Packet;
        internal readonly byte[] Bytes;
        internal Command(SharingEvent packet,byte[] bytes){Packet=packet;Bytes=bytes;}
    }
    sealed class Service : IDisposable {
        internal readonly Process Process;
        internal readonly BlockingCollection<Command> Queue=new BlockingCollection<Command>(8);
        internal Service(Process process){Process=process;}
        public void Dispose(){
            try{Queue.CompleteAdding();}catch(ObjectDisposedException){}
            try{if(!Process.HasExited)Process.Kill();}catch(InvalidOperationException){}
            finally{Process.Dispose();}
        }
    }
    readonly Control dispatcher;
    readonly string stateDirectory;
    readonly Action<SharingEvent,byte[]> receive;
    readonly Dictionary<string,SharingEvent> devices=new Dictionary<string,SharingEvent>(StringComparer.Ordinal);
    readonly Dictionary<string,SharingEvent> forgetting=new Dictionary<string,SharingEvent>(StringComparer.Ordinal);
    Service service;
    bool started,chooser,disposed;
    string confirmed="offline";
    internal SharingEvent Prompt{get;private set;}
    internal event Action Changed;
    internal string Mode{get;private set;}
    internal string Status{get;private set;}
    internal bool Online{get{return Mode=="online"&&confirmed=="online";}}
    internal PairedLink(Control dispatcher,string directory,Action<SharingEvent,byte[]> receive){
        this.dispatcher=dispatcher;stateDirectory=directory;this.receive=receive;
        Mode=Modes[SettingsWindow.Read("Clipboard","SharingMode",0,2)];
        Status=DescribeMode();
    }
    internal SharingEvent[] Devices(){
        return devices.Values.Where(d=>Mode!="offline"||d.Trusted)
            .OrderByDescending(d=>d.Connected).ThenByDescending(d=>d.Trusted)
            .ThenBy(d=>d.Name,StringComparer.CurrentCultureIgnoreCase).ThenBy(d=>d.ID,StringComparer.Ordinal).ToArray();
    }
    internal SharingEvent[] Destinations(){
        return confirmed=="offline"||Mode=="offline"?new SharingEvent[0]:
            Devices().Where(d=>d.Connected&&d.Trusted).ToArray();
    }
    string DescribeMode(){
        if(Mode=="online")return Ui.Label("New copies are shared with connected devices.");
        if(Mode=="manual")return Ui.Label("Choose Send to… on an item in history.");
        return Ui.Label("Clipboard history stays on this device.");
    }
    void Notify(){if(Changed!=null)Changed();}
    void State(string value){Status=value;Notify();}
    internal void SetMode(string mode){
        int index=Array.IndexOf(Modes,mode);
        if(index<0||Mode==mode)return;
        Mode=mode;
        SettingsWindow.Write("Clipboard","SharingMode",index);
        if(mode=="offline"){confirmed="offline";ClearNearby();}
        if(!started){if(mode!="offline"||chooser)Start();}
        else if(!Queue(new SharingEvent{Type="mode",Mode=mode})&&mode=="offline")Disconnected(service);
        State(DescribeMode());
    }
    internal void SetChooser(bool open){
        chooser=open;
        if(!open)Prompt=null;
        if(open&&!started)Start();
        else if(started&&!Queue(new SharingEvent{Type="pairing_window",Approved=open})&&!open)
            Disconnected(service);
    }
    internal void Pair(string id){
        SharingEvent device;
        if(Mode=="offline"||!chooser||!devices.TryGetValue(id,out device)||device.Trusted)return;
        if(Queue(new SharingEvent{Type="pair",ID=id})){
            forgetting.Remove(id);
            State(Ui.Label("Waiting for a matching code…"));
        }
    }
    internal void Confirm(bool approved){
        var pending=Prompt;
        if(pending==null)return;
        if(Queue(new SharingEvent{Type="confirm",ID=pending.ID,Approved=approved})){
            Prompt=null;
            State(approved?Ui.Label("Waiting for the other device…"):Ui.Label("Pairing declined."));
        }
    }
    internal void Forget(string id){
        SharingEvent device;
        if(!devices.TryGetValue(id,out device)||!device.Trusted)return;
        if(Queue(new SharingEvent{Type="forget",ID=id})){
            forgetting[id]=device;
            devices.Remove(id);
            Notify();
        }
    }
    internal bool Send(Clip item,string id){
        if(!SharingPayload.CanSend(item)||Mode=="offline")return false;
        var destinations=Destinations();
        if(id==null&&(!Online||destinations.Length==0) || id!=null&&!destinations.Any(d=>d.ID==id))return false;
        return Queue(new SharingEvent{Type="send",ID=id,Kind=SharingPayload.Kind(item)},item.Payload);
    }
    internal void Start(){
        if(disposed||service!=null)return;
        var path=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"BetterClipboardLink.exe");
        if(!File.Exists(path)){State(Ui.Label("The device helper is missing."));return;}
        Process child=null;
        Service link=null;
        try{
            child=new Process{StartInfo=new ProcessStartInfo(path,"--service \""+stateDirectory+"\""){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true
            },EnableRaisingEvents=true};
            link=new Service(child);
            service=link;
            child.OutputDataReceived+=(s,e)=>ReadEvent(link,e.Data);
            child.Exited+=(s,e)=>Post(link,()=>Disconnected(link));
            if(!child.Start())throw new InvalidOperationException(Ui.Label("The device helper did not start."));
            child.BeginOutputReadLine();
            Task.Run(()=>WriteLoop(link));
        }catch(Exception ex){
            service=null;
            if(link!=null)link.Dispose();else if(child!=null)child.Dispose();
            State(ex.Message);
        }
    }
    static JavaScriptSerializer Serializer(){return new JavaScriptSerializer{MaxJsonLength=46*1024*1024};}
    void ReadEvent(Service link,string line){
        if(String.IsNullOrEmpty(line))return;
        try{
            var data=Serializer().Deserialize<SharingEvent>(line);
            if(data==null)return;
            byte[] bytes=data.Type=="received"&&data.Data!=null?Convert.FromBase64String(data.Data):null;
            if(data.Type=="received"&&!SharingPayload.Valid(data.Kind,bytes))return;
            Post(link,()=>HandleEvent(data,bytes));
        }catch(FormatException){Post(link,()=>State(Ui.Label("Invalid device response.")));}
        catch(ArgumentException){Post(link,()=>State(Ui.Label("Invalid device response.")));}
        catch(InvalidOperationException){Post(link,()=>State(Ui.Label("Invalid device response.")));}
    }
    void ClearNearby(){
        foreach(var id in devices.Keys.ToArray()){
            var device=devices[id];
            if(!device.Trusted)devices.Remove(id);
            else{device.Connected=false;device.Unavailable=true;}
        }
        Prompt=null;
    }
    void HandleEvent(SharingEvent message,byte[] bytes){
        switch(message.Type){
            case "identity":
                started=true;
                Queue(new SharingEvent{Type="mode",Mode=Mode});
                if(chooser)Queue(new SharingEvent{Type="pairing_window",Approved=true});
                break;
            case "mode":
                if(Modes.Contains(message.Mode))confirmed=message.Mode;
                if(confirmed=="offline")ClearNearby();
                State(DescribeMode());
                break;
            case "device_gone":
                if(String.IsNullOrWhiteSpace(message.ID))break;
                SharingEvent known;
                if(devices.TryGetValue(message.ID,out known)&&known.Connected)break;
                if(message.Connected&&Mode!="offline")break;
                if(message.Trusted){
                    message.Name=String.IsNullOrWhiteSpace(message.Name)&&known!=null?
                        known.Name:SharingPayload.DeviceName(message.Name);
                    message.Connected=false;message.Unavailable=true;
                    devices[message.ID]=message;
                }else devices.Remove(message.ID);
                Notify();
                break;
            case "device":
            case "connected":
            case "disconnected":
                if(String.IsNullOrWhiteSpace(message.ID))break;
                if(Mode=="offline"){
                    if(!message.Trusted)break;
                    message.Connected=false;
                    message.Unavailable=true;
                }else if(message.Type=="disconnected")message.Unavailable=true;
                message.Name=SharingPayload.DeviceName(message.Name);
                if(forgetting.ContainsKey(message.ID)){
                    if(!message.Trusted)forgetting.Remove(message.ID);
                    else if(message.Trusted)break;
                }
                if(message.Type=="disconnected"&&!message.Trusted)devices.Remove(message.ID);
                else devices[message.ID]=message;
                if(Prompt!=null&&Prompt.ID==message.ID&&message.Type!="device")Prompt=null;
                Notify();
                break;
            case "pairing":
                if(String.IsNullOrWhiteSpace(message.ID))break;
                if(!chooser||Mode=="offline"||String.IsNullOrWhiteSpace(message.Code)||message.Code.Length>16||
                    Prompt!=null&&Prompt.ID!=message.ID){
                    Queue(new SharingEvent{Type="confirm",ID=message.ID,Approved=false});
                    break;
                }
                message.Name=SharingPayload.DeviceName(message.Name);
                Prompt=message;Notify();
                break;
            case "received":
                try{receive(message,bytes);}catch(Exception ex){State(ex.Message);}
                break;
            case "error":
                // This IPC version does not emit a forget result for offline peers.
                if(forgetting.Count>0){
                    foreach(var item in forgetting)if(!devices.ContainsKey(item.Key))devices[item.Key]=item.Value;
                    forgetting.Clear();
                }
                Prompt=null;
                State(message.Text??Ui.Label("Device exchange failed."));
                break;
        }
    }
    bool Queue(SharingEvent packet,byte[] bytes=null){
        if(service==null||!started)return false;
        try{if(service.Queue.TryAdd(new Command(packet,bytes)))return true;}
        catch(InvalidOperationException){}
        State(Ui.Label("Device exchange is busy. Try again."));
        return false;
    }
    void WriteLoop(Service link){
        try{
            var serializer=Serializer();
            foreach(var command in link.Queue.GetConsumingEnumerable()){
                if(command.Bytes!=null)command.Packet.Data=Convert.ToBase64String(command.Bytes);
                link.Process.StandardInput.WriteLine(serializer.Serialize(command.Packet));
                link.Process.StandardInput.Flush();
            }
        }catch(Exception){Post(link,()=>Disconnected(link));}
    }
    void Post(Service link,Action action){
        if(disposed||dispatcher.IsDisposed||!dispatcher.IsHandleCreated)return;
        try{dispatcher.BeginInvoke((Action)(()=>{if(!disposed&&link==service)action();}));}
        catch(InvalidOperationException){}
    }
    void Disconnected(Service link){
        service=null;started=false;confirmed="offline";
        devices.Clear();forgetting.Clear();Prompt=null;
        if(link!=null)link.Dispose();
        State(Ui.Label("Device exchange stopped. Reopen Devices to retry."));
    }
    public void Dispose(){
        disposed=true;
        var link=service;service=null;
        if(link!=null)link.Dispose();
    }
}

internal sealed class DevicesWindow : Form {
    readonly PairedLink link;
    readonly ComboBox mode=new ComboBox{Dock=DockStyle.Fill,DropDownStyle=ComboBoxStyle.DropDownList};
    readonly ListView list=new ListView{Dock=DockStyle.Fill,View=View.Details,FullRowSelect=true,MultiSelect=false,HideSelection=false};
    readonly Label status=new Label{Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft,AutoEllipsis=true};
    readonly Label code=new Label{Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft,AutoEllipsis=true};
    readonly Button pair=ButtonFor("Pair");
    readonly Button forget=ButtonFor("Forget");
    readonly Button confirm=ButtonFor("Confirm");
    readonly Button decline=ButtonFor("Decline");
    readonly Button legacy=ButtonFor("Advanced connection…");
    readonly TableLayoutPanel table=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=1,RowCount=5,Padding=new Padding(14)};
    bool rendering;
    static Button ButtonFor(string title){return new Button{Text=Ui.Label(title),AutoSize=true};}
    internal DevicesWindow(PairedLink link,Action advanced){
        this.link=link;
        Icon=Native.AppIcon;Text=Ui.Label("Better Clipboard · Devices");
        StartPosition=FormStartPosition.CenterScreen;
        ClientSize=new Size(500,350);MinimumSize=new Size(450,340);
        mode.Items.AddRange(new[]{Ui.Label("Offline"),Ui.Label("Manual"),Ui.Label("Online")});
        list.Columns.Add(Ui.Label("Device"),286);
        list.Columns.Add(Ui.Label("Status"),152);
        var actions=new FlowLayoutPanel{Dock=DockStyle.Fill,Margin=new Padding(0),WrapContents=false};
        actions.Controls.AddRange(new Control[]{pair,forget,legacy});
        var approval=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=3,Margin=new Padding(0)};
        approval.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        approval.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        approval.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        approval.Controls.Add(code,0,0);approval.Controls.Add(confirm,1,0);approval.Controls.Add(decline,2,0);
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,32));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,34));
        table.RowStyles.Add(new RowStyle(SizeType.Percent,100));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,37));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,0));
        table.Controls.Add(mode,0,0);table.Controls.Add(status,0,1);table.Controls.Add(list,0,2);
        table.Controls.Add(actions,0,3);table.Controls.Add(approval,0,4);Controls.Add(table);
        mode.SelectedIndexChanged+=(s,e)=>{if(!rendering&&mode.SelectedIndex>=0)link.SetMode(new[]{"offline","manual","online"}[mode.SelectedIndex]);};
        list.SelectedIndexChanged+=(s,e)=>Actions();
        pair.Click+=(s,e)=>{var device=Selected();if(device!=null)link.Pair(device.ID);};
        forget.Click+=(s,e)=>{
            var device=Selected();
            if(device!=null&&MessageBox.Show(this,Ui.Label("Forget this paired device?"),Text,
                MessageBoxButtons.YesNo,MessageBoxIcon.Question)==DialogResult.Yes)link.Forget(device.ID);
        };
        confirm.Click+=(s,e)=>link.Confirm(true);
        decline.Click+=(s,e)=>link.Confirm(false);
        legacy.Click+=(s,e)=>advanced();
        link.Changed+=Render;
        Shown+=(s,e)=>link.SetChooser(true);
        FormClosed+=(s,e)=>link.SetChooser(false);
        Render();
    }
    SharingEvent Selected(){return list.SelectedItems.Count==0?null:(SharingEvent)list.SelectedItems[0].Tag;}
    void Actions(){
        var device=Selected();
        pair.Enabled=device!=null&&!device.Trusted&&link.Mode!="offline";
        forget.Enabled=device!=null&&device.Trusted;
        legacy.Enabled=link.Mode!="offline";
    }
    void Render(){
        rendering=true;
        try{
            mode.SelectedIndex=link.Mode=="online"?2:link.Mode=="manual"?1:0;
            status.Text=link.Status;
            var selected=Selected();
            list.BeginUpdate();
            try{
                list.Items.Clear();
                foreach(var device in link.Devices()){
                    var row=new ListViewItem(device.Name){Tag=device};
                    row.SubItems.Add(Ui.Label(device.Connected?"Connected":device.Trusted?(device.Unavailable?"Unavailable":"Paired"):"Nearby"));
                    list.Items.Add(row);
                    row.Selected=selected!=null&&selected.ID==device.ID;
                }
            }finally{list.EndUpdate();}
            var prompt=link.Prompt;
            table.RowStyles[4].Height=prompt==null?0:42;
            code.Text=prompt==null?"":String.Format(Ui.Label("Match code {0} on {1}"),prompt.Code,prompt.Name);
            confirm.Visible=decline.Visible=prompt!=null;
            Actions();
        }finally{rendering=false;}
    }
    protected override void Dispose(bool disposing){
        if(disposing)link.Changed-=Render;
        base.Dispose(disposing);
    }
}
