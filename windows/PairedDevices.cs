using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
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
    public bool Paused{get;set;}
    public bool SupportsFiles{get;set;}
    public bool Apply{get;set;}
    public bool Approved{get;set;}
    public bool? Clipboard{get;set;}
    public bool? Files{get;set;}
    public string[] Paths{get;set;}
    public string TransferID{get;set;}
    public string ReplacesID{get;set;}
    public string Direction{get;set;}
    public string State{get;set;}
    public string Title{get;set;}
    public int ItemCount{get;set;}
    public long TransferredBytes{get;set;}
    public long TotalBytes{get;set;}
    public long SpeedBytesPerSec{get;set;}
    public long RemainingSeconds{get;set;}
    public bool CanCancel{get;set;}
    public bool CanRetry{get;set;}
    internal bool Unavailable{get;set;}
}

internal sealed class FileTransferView {
    internal string TransferID;
    internal string Direction;
    internal string PeerID;
    internal string PeerName;
    internal string Title;
    internal int ItemCount;
    internal string State;
    internal long TransferredBytes;
    internal long TotalBytes;
    internal long SpeedBytesPerSec;
    internal long RemainingSeconds=-1;
    internal bool CanCancel;
    internal bool CanRetry;
    internal string ErrorCode;
    internal bool ClipboardPreserved;
    internal uint StartLocalGeneration;
    internal DateTime UpdatedUtc=DateTime.UtcNow;
}

internal static class TransferFormat {
    internal static string Bytes(long value){
        if(value<0)value=0;
        if(value<1024)return value+" "+Ui.Label("B");
        double kib=value/1024.0;
        if(kib<1024)return kib.ToString("0.0")+" "+Ui.Label("KiB");
        double mib=kib/1024.0;
        if(mib<1024)return mib.ToString("0.0")+" "+Ui.Label("MiB");
        double gib=mib/1024.0;
        return gib.ToString("0.00")+" "+Ui.Label("GiB");
    }
    internal static string Eta(long seconds){
        if(seconds<0)return null;
        if(seconds<60)return String.Format(Ui.Label("{0} s"),Math.Max(1L,seconds));
        return String.Format(Ui.Label("{0} min {1:00} s"),seconds/60,seconds%60);
    }
    internal static string Reason(string code){
        if(String.IsNullOrWhiteSpace(code))return Ui.Label("Transfer failed");
        switch(code){
            case "files_disabled": return Ui.Label("Files disabled on other device");
            case "insufficient_space": return Ui.Label("Not enough disk space on receiver");
            case "device_paused": return Ui.Label("Device is paused");
            case "connection_lost": return Ui.Label("Connection interrupted");
            case "file checksum mismatch": return Ui.Label("File checksum mismatch");
            case "source file changed since copy":
            case "source file changed before opening":
            case "source file changed during transfer":
                return Ui.Label("Source file changed during transfer");
            case "peer does not support file transfer":
                return Ui.Label("Peer does not support file transfer");
            default: return code;
        }
    }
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
    internal static bool CanSendFiles(Clip item){
        if(item==null || item.Kind!=2 || !item.Shareable || item.Payload==null || item.Payload.Length==0)return false;
        var paths=item.Strings;
        if(paths==null || paths.Length==0)return false;
        foreach(var p in paths){
            if(String.IsNullOrWhiteSpace(p))return false;
            try{
                if(!Path.IsPathRooted(p))return false;
                if(!File.Exists(p) && !Directory.Exists(p))return false;
            }catch(ArgumentException){return false;}
        }
        return true;
    }
    internal static string DeviceName(string name){
        if(String.IsNullOrWhiteSpace(name))return Ui.Label("Unknown device");
        var clean=new string(name.Where(c=>!Char.IsControl(c)).Take(128).ToArray()).Trim();
        return clean.Length==0?Ui.Label("Unknown device"):clean;
    }
}

internal sealed class PairedLink : IDisposable {
    static readonly string[] Modes={"offline","manual","online"};
    const int MaxVisibleTransfers=6;
    sealed class Command {
        internal readonly SharingEvent Packet;
        internal readonly byte[] Bytes;
        internal Command(SharingEvent packet,byte[] bytes){Packet=packet;Bytes=bytes;}
    }
    sealed class Service : IDisposable {
        internal readonly Process Process;
        internal readonly BlockingCollection<Command> Queue=new BlockingCollection<Command>(32);
        internal Service(Process process){Process=process;}
        public void Dispose(){
            try{Queue.CompleteAdding();}catch(ObjectDisposedException){}
            try{if(!Process.HasExited)Process.Kill();}catch(InvalidOperationException){}
            finally{Process.Dispose();}
        }
    }
    readonly Control dispatcher;
    readonly string stateDirectory;
    readonly string transferCachePrefix;
    readonly Action<SharingEvent,byte[]> receive;
    readonly Action<SharingEvent,bool> receiveFiles;
    readonly Func<string[]> readInitialProtectedPaths;
    readonly Dictionary<string,SharingEvent> devices=new Dictionary<string,SharingEvent>(StringComparer.Ordinal);
    readonly Dictionary<string,SharingEvent> forgetting=new Dictionary<string,SharingEvent>(StringComparer.Ordinal);
    readonly List<FileTransferView> transfers=new List<FileTransferView>();
    Service service;
    bool started,chooser,disposed;
    string confirmed="offline";
    uint localCopyGeneration;
    internal SharingEvent Prompt{get;private set;}
    internal event Action Changed;
    internal string Mode{get;private set;}
    internal bool ShareClipboard{get;private set;}
    internal bool ShareFiles{get;private set;}
    internal string Status{get;private set;}
    internal bool Online{get{return Mode=="online"&&confirmed=="online";}}

    internal PairedLink(Control dispatcher,string directory,Action<SharingEvent,byte[]> receive,
        Action<SharingEvent,bool> receiveFiles=null,Func<string[]> readInitialProtectedPaths=null){
        this.dispatcher=dispatcher;stateDirectory=directory;this.receive=receive;
        this.receiveFiles=receiveFiles;this.readInitialProtectedPaths=readInitialProtectedPaths;
        transferCachePrefix=NormalizePrefix(Path.Combine(directory,"file-transfers"));
        Mode=Modes[SettingsWindow.Read("Clipboard","SharingMode",0,2)];
        ShareClipboard=SettingsWindow.Read("Clipboard","ShareClipboard",1,1)==1;
        ShareFiles=SettingsWindow.Read("Clipboard","ShareFiles",0,1)==1;
        Status=DescribeMode();
    }
    static string NormalizePrefix(string path){
        try{
            string full=Path.GetFullPath(path).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar);
            return full+Path.DirectorySeparatorChar;
        }catch(Exception){return path;}
    }
    internal bool IsStagedTransferPath(string[] paths){
        if(paths==null||paths.Length==0||String.IsNullOrEmpty(transferCachePrefix))return false;
        foreach(var p in paths){
            if(String.IsNullOrWhiteSpace(p))continue;
            try{
                string full=Path.GetFullPath(p);
                if(full.StartsWith(transferCachePrefix,StringComparison.OrdinalIgnoreCase))return true;
            }catch(Exception){}
        }
        return false;
    }
    internal SharingEvent[] Devices(){
        return devices.Values.Where(d=>Mode!="offline"||d.Trusted)
            .OrderByDescending(d=>d.Connected&&!d.Paused).ThenByDescending(d=>d.Trusted)
            .ThenBy(d=>d.Paused).ThenBy(d=>d.Name,StringComparer.CurrentCultureIgnoreCase)
            .ThenBy(d=>d.ID,StringComparer.Ordinal).ToArray();
    }
    internal SharingEvent[] Destinations(bool forFiles=false){
        return confirmed=="offline"||Mode=="offline"?new SharingEvent[0]:
            Devices().Where(d=>d.Connected&&d.Trusted&&!d.Paused&&(!forFiles||d.SupportsFiles)).ToArray();
    }
    internal FileTransferView[] Transfers(){
        return transfers.ToArray();
    }
    internal bool CanSendItem(Clip item){
        if(item==null||Mode=="offline")return false;
        if(item.Kind==2)return ShareFiles && SharingPayload.CanSendFiles(item);
        return ShareClipboard && SharingPayload.CanSend(item);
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
    internal void SetSharePolicy(bool clipboard,bool files,bool persist=true){
        if(ShareClipboard==clipboard&&ShareFiles==files)return;
        ShareClipboard=clipboard;
        ShareFiles=files;
        if(persist){
            SettingsWindow.Write("Clipboard","ShareClipboard",clipboard?1:0);
            SettingsWindow.Write("Clipboard","ShareFiles",files?1:0);
        }
        if(started)Queue(new SharingEvent{Type="policy",Clipboard=clipboard,Files=files});
        Notify();
    }
    internal void SetDevicePaused(string id,bool paused){
        SharingEvent device;
        if(String.IsNullOrWhiteSpace(id)||!devices.TryGetValue(id,out device)||!device.Trusted)return;
        if(Queue(new SharingEvent{Type="pause",ID=id,Paused=paused})){
            device.Paused=paused;
            if(paused)device.Connected=false;
            Notify();
        }
    }
    internal void NotifyLocalCopy(){
        localCopyGeneration++;
        if(started)Queue(new SharingEvent{Type="local_copy"});
    }
    internal void BumpLocalCopyGeneration(){
        localCopyGeneration++;
    }
    internal void ProtectClipboardPaths(string[] paths){
        if(!started)return;
        string[] protectedPaths=new string[0];
        if(paths!=null&&IsStagedTransferPath(paths)){
            protectedPaths=paths.Where(p=>!String.IsNullOrWhiteSpace(p)).ToArray();
        }
        Queue(new SharingEvent{Type="protect_files",Paths=protectedPaths});
    }
    internal void CancelTransfer(string transferId){
        if(String.IsNullOrWhiteSpace(transferId))return;
        Queue(new SharingEvent{Type="cancel_transfer",TransferID=transferId});
    }
    internal void RetryTransfer(string transferId){
        if(String.IsNullOrWhiteSpace(transferId))return;
        Queue(new SharingEvent{Type="retry_transfer",TransferID=transferId});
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
        if(item==null||Mode=="offline")return false;
        if(item.Kind==2){
            if(!ShareFiles||!SharingPayload.CanSendFiles(item))return false;
            if(id==null&&IsStagedTransferPath(item.Strings))return false;
            var fileTargets=Destinations(true);
            if(id==null&&(!Online||fileTargets.Length==0) || id!=null&&!fileTargets.Any(d=>d.ID==id))return false;
            return Queue(new SharingEvent{Type="send_files",ID=id,Paths=item.Strings});
        }
        if(!ShareClipboard||!SharingPayload.CanSend(item))return false;
        var destinations=Destinations(false);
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
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,
                StandardOutputEncoding=Encoding.UTF8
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
    void HandleFileTransferEvent(SharingEvent message){
        if(String.IsNullOrWhiteSpace(message.TransferID))return;
        FileTransferView view=null;
        if(!String.IsNullOrWhiteSpace(message.ReplacesID)){
            view=transfers.FirstOrDefault(t=>t.TransferID==message.ReplacesID);
            if(view!=null)view.TransferID=message.TransferID;
        }
        if(view==null)view=transfers.FirstOrDefault(t=>t.TransferID==message.TransferID);
        bool isNew=view==null;
        if(isNew){
            view=new FileTransferView{
                TransferID=message.TransferID,
                StartLocalGeneration=localCopyGeneration,
            };
            transfers.Insert(0,view);
        }else if(!String.IsNullOrWhiteSpace(message.ReplacesID)){
            view.StartLocalGeneration=localCopyGeneration;
            view.ClipboardPreserved=false;
        }
        view.Direction=message.Direction??view.Direction??"incoming";
        view.PeerID=message.ID??view.PeerID;
        view.PeerName=SharingPayload.DeviceName(message.Name??view.PeerName);
        if(!String.IsNullOrWhiteSpace(message.Title))view.Title=message.Title;
        if(message.ItemCount>0)view.ItemCount=message.ItemCount;
        view.State=message.State??"transferring";
        view.TransferredBytes=message.TransferredBytes;
        view.TotalBytes=message.TotalBytes;
        view.SpeedBytesPerSec=message.SpeedBytesPerSec;
        view.RemainingSeconds=view.State=="ready"||view.State=="sent"?0:
            (message.RemainingSeconds==0&&view.State=="transferring"?-1:message.RemainingSeconds);
        view.CanCancel=message.CanCancel;
        view.CanRetry=message.CanRetry;
        view.ErrorCode=message.Text;
        view.UpdatedUtc=DateTime.UtcNow;

        while(transfers.Count>MaxVisibleTransfers){
            int removable=transfers.FindLastIndex(t=>!t.CanCancel);
            if(removable<0)break;
            transfers.RemoveAt(removable);
        }

        if(view.Direction=="incoming"&&view.State=="ready"&&message.Paths!=null&&message.Paths.Length>0){
            bool localUnchanged=localCopyGeneration==view.StartLocalGeneration;
            bool shouldApply=message.Apply && Online && ShareFiles && localUnchanged;
            view.ClipboardPreserved=Online && ShareFiles && !shouldApply;
            if(receiveFiles!=null){
                try{receiveFiles(message,shouldApply);}catch(Exception ex){State(ex.Message);}
            }
        }
        Notify();
    }
    void HandleEvent(SharingEvent message,byte[] bytes){
        switch(message.Type){
            case "identity":
                started=true;
                if(readInitialProtectedPaths!=null){
                    try{ProtectClipboardPaths(readInitialProtectedPaths());}catch(Exception){}
                }
                Queue(new SharingEvent{Type="policy",Clipboard=ShareClipboard,Files=ShareFiles});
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
                    if(known!=null&&!message.Paused)message.Paused=known.Paused;
                    message.Connected=false;message.Unavailable=true;
                    devices[message.ID]=message;
                }else devices.Remove(message.ID);
                Notify();
                break;
            case "device":
            case "connected":
            case "disconnected":
                if(String.IsNullOrWhiteSpace(message.ID))break;
                SharingEvent existing;
                devices.TryGetValue(message.ID,out existing);
                if(Mode=="offline"){
                    if(!message.Trusted)break;
                    message.Connected=false;
                    message.Unavailable=true;
                }else if(message.Type=="disconnected"){
                    message.Unavailable=true;
                    message.Connected=false;
                }
                if(message.Type=="connected"&&!message.SupportsFiles&&existing!=null&&existing.SupportsFiles)
                    message.SupportsFiles=existing.SupportsFiles;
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
                if(!ShareClipboard)break;
                try{receive(message,bytes);}catch(Exception ex){State(ex.Message);}
                break;
            case "file_transfer":
                HandleFileTransferEvent(message);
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
            using(var stdin=new StreamWriter(link.Process.StandardInput.BaseStream,new UTF8Encoding(false),4096,true)){
                foreach(var command in link.Queue.GetConsumingEnumerable()){
                    if(command.Bytes!=null)command.Packet.Data=Convert.ToBase64String(command.Bytes);
                    stdin.WriteLine(serializer.Serialize(command.Packet));
                    stdin.Flush();
                }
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
    readonly CheckBox shareClipboard=new CheckBox{Text=Ui.Label("Clipboard"),AutoSize=true,Margin=new Padding(10,5,4,0)};
    readonly CheckBox shareFiles=new CheckBox{Text=Ui.Label("Files"),AutoSize=true,Margin=new Padding(6,5,0,0)};
    readonly ListView list=new ListView{Dock=DockStyle.Fill,View=View.Details,FullRowSelect=true,MultiSelect=false,HideSelection=false,OwnerDraw=true};
    readonly ImageList rowHeightSpacer=new ImageList{ImageSize=new Size(1,30)};
    readonly Label status=new Label{Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft,AutoEllipsis=true};
    readonly Label code=new Label{Dock=DockStyle.Fill,TextAlign=ContentAlignment.MiddleLeft,AutoEllipsis=true};
    readonly Button pair=ButtonFor("Pair");
    readonly Button forget=ButtonFor("Forget");
    readonly Button confirm=ButtonFor("Confirm");
    readonly Button decline=ButtonFor("Decline");
    readonly Button legacy=ButtonFor("Advanced connection…");
    readonly Panel transfersHost=new Panel{Dock=DockStyle.Fill,AutoScroll=true,Margin=new Padding(0,4,0,2)};
    readonly TableLayoutPanel table=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=1,RowCount=6,Padding=new Padding(14)};
    readonly ToolTip tips=new ToolTip();
    int hoverPauseIndex=-1;
    bool rendering;

    static Button ButtonFor(string title){return new Button{Text=Ui.Label(title),AutoSize=true};}

    internal DevicesWindow(PairedLink link,Action advanced){
        this.link=link;
        Icon=Native.AppIcon;Text=Ui.Label("Better Clipboard · Devices");
        StartPosition=FormStartPosition.CenterScreen;
        ClientSize=new Size(540,460);MinimumSize=new Size(490,390);
        Font=new Font("Segoe UI",9F);

        mode.Items.AddRange(new[]{Ui.Label("Offline"),Ui.Label("Manual"),Ui.Label("Online")});
        tips.SetToolTip(shareClipboard,Ui.Label("Sync text and images"));
        tips.SetToolTip(shareFiles,Ui.Label("Sync files and folders"));

        var topBar=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=3,RowCount=1,Margin=Padding.Empty};
        topBar.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        topBar.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        topBar.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        topBar.Controls.Add(mode,0,0);
        topBar.Controls.Add(shareClipboard,1,0);
        topBar.Controls.Add(shareFiles,2,0);

        list.SmallImageList=rowHeightSpacer;
        list.Columns.Add(Ui.Label("Device"),280);
        list.Columns.Add(Ui.Label("Status"),190);
        list.DrawColumnHeader+=(s,e)=>{e.DrawDefault=true;};
        list.DrawItem+=(s,e)=>{};
        list.DrawSubItem+=DrawDeviceSubItem;
        list.Resize+=(s,e)=>ResizeColumns();
        list.MouseMove+=OnListMouseMove;
        list.MouseLeave+=(s,e)=>{if(hoverPauseIndex!=-1){hoverPauseIndex=-1;list.Invalidate();}};
        list.MouseDown+=OnListMouseDown;
        list.KeyDown+=(s,e)=>{
            if(e.KeyCode==Keys.Space){
                var dev=Selected();
                if(dev!=null&&dev.Trusted){link.SetDevicePaused(dev.ID,!dev.Paused);e.Handled=true;e.SuppressKeyPress=true;}
            }
        };

        var actions=new FlowLayoutPanel{Dock=DockStyle.Fill,Margin=new Padding(0),WrapContents=false};
        actions.Controls.AddRange(new Control[]{pair,forget,legacy});

        var approval=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=3,Margin=new Padding(0)};
        approval.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));
        approval.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        approval.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        approval.Controls.Add(code,0,0);approval.Controls.Add(confirm,1,0);approval.Controls.Add(decline,2,0);

        table.RowStyles.Add(new RowStyle(SizeType.Absolute,32));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,28));
        table.RowStyles.Add(new RowStyle(SizeType.Percent,100));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,0));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,37));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,0));
        table.Controls.Add(topBar,0,0);
        table.Controls.Add(status,0,1);
        table.Controls.Add(list,0,2);
        table.Controls.Add(transfersHost,0,3);
        table.Controls.Add(actions,0,4);
        table.Controls.Add(approval,0,5);
        Controls.Add(table);

        mode.SelectedIndexChanged+=(s,e)=>{if(!rendering&&mode.SelectedIndex>=0)link.SetMode(new[]{"offline","manual","online"}[mode.SelectedIndex]);};
        shareClipboard.CheckedChanged+=(s,e)=>{if(!rendering)link.SetSharePolicy(shareClipboard.Checked,shareFiles.Checked);};
        shareFiles.CheckedChanged+=(s,e)=>{if(!rendering)link.SetSharePolicy(shareClipboard.Checked,shareFiles.Checked);};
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
        transfersHost.Resize+=(s,e)=>LayoutTransferCards();
        link.Changed+=Render;
        Shown+=(s,e)=>{ResizeColumns();link.SetChooser(true);};
        FormClosed+=(s,e)=>link.SetChooser(false);
        Render();
    }

    void ResizeColumns(){
        if(list.Columns.Count<2)return;
        int total=Math.Max(260,list.ClientSize.Width-4);
        int statusWidth=Math.Max(155,Math.Min(210,total*40/100));
        list.Columns[0].Width=Math.Max(140,total-statusWidth);
        list.Columns[1].Width=statusWidth;
    }

    internal Rectangle PauseButtonBounds(Rectangle statusSubItemBounds){
        int w=28,h=22;
        return new Rectangle(statusSubItemBounds.Right-w-6,statusSubItemBounds.Top+(statusSubItemBounds.Height-h)/2,w,h);
    }

    void OnListMouseMove(object sender,MouseEventArgs e){
        int nextHover=-1;
        var item=list.GetItemAt(e.X,e.Y);
        if(item!=null){
            var dev=item.Tag as SharingEvent;
            if(dev!=null&&dev.Trusted&&item.SubItems.Count>1){
                var btn=PauseButtonBounds(item.SubItems[1].Bounds);
                if(btn.Contains(e.Location))nextHover=item.Index;
            }
        }
        if(nextHover!=hoverPauseIndex){
            hoverPauseIndex=nextHover;
            list.Cursor=hoverPauseIndex>=0?Cursors.Hand:Cursors.Default;
            if(hoverPauseIndex>=0){
                var dev=(SharingEvent)list.Items[hoverPauseIndex].Tag;
                tips.SetToolTip(list,Ui.Label(dev.Paused?"Resume exchange":"Pause exchange"));
            }else tips.SetToolTip(list,null);
            list.Invalidate();
        }
    }

    void OnListMouseDown(object sender,MouseEventArgs e){
        if(e.Button!=MouseButtons.Left)return;
        var item=list.GetItemAt(e.X,e.Y);
        if(item==null||item.SubItems.Count<2)return;
        var dev=item.Tag as SharingEvent;
        if(dev!=null&&dev.Trusted&&PauseButtonBounds(item.SubItems[1].Bounds).Contains(e.Location)){
            item.Selected=true;
            link.SetDevicePaused(dev.ID,!dev.Paused);
        }
    }

    void DrawDeviceSubItem(object sender,DrawListViewSubItemEventArgs e){
        var dev=(SharingEvent)e.Item.Tag;
        bool selected=e.Item.Selected;
        var g=e.Graphics;
        g.SmoothingMode=SmoothingMode.AntiAlias;
        Color rowBack=selected?Color.FromArgb(226,238,255):(dev.Paused?Color.FromArgb(250,247,242):SystemColors.Window);
        using(var bg=new SolidBrush(rowBack))g.FillRectangle(bg,e.Bounds);

        if(e.ColumnIndex==0){
            Color nameColor=dev.Paused?Color.FromArgb(128,128,128):SystemColors.WindowText;
            var dotRect=new Rectangle(e.Bounds.Left+8,e.Bounds.Top+(e.Bounds.Height-8)/2,8,8);
            Color dotColor=dev.Paused?Color.FromArgb(217,119,6):(dev.Connected?Color.FromArgb(34,160,91):Color.FromArgb(170,175,182));
            using(var dot=new SolidBrush(dotColor))g.FillEllipse(dot,dotRect);
            var textRect=new Rectangle(e.Bounds.Left+22,e.Bounds.Top,Math.Max(10,e.Bounds.Width-26),e.Bounds.Height);
            TextRenderer.DrawText(g,dev.Name,Font,textRect,nameColor,
                TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine);
            return;
        }

        string statusLabel=Ui.Label(dev.Paused?"Paused":dev.Connected?"Connected":dev.Trusted?(dev.Unavailable?"Unavailable":"Paired"):"Nearby");
        Color statusColor=dev.Paused?Color.FromArgb(194,106,0):(dev.Connected?Color.FromArgb(24,134,75):Color.FromArgb(95,100,108));
        int rightReserve=dev.Trusted?38:6;
        var statusRect=new Rectangle(e.Bounds.Left+4,e.Bounds.Top,Math.Max(10,e.Bounds.Width-rightReserve-4),e.Bounds.Height);
        TextRenderer.DrawText(g,statusLabel,Font,statusRect,statusColor,
            TextFormatFlags.VerticalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine);

        if(dev.Trusted){
            var btn=PauseButtonBounds(e.Bounds);
            bool hovered=hoverPauseIndex==e.ItemIndex;
            Color btnFill=dev.Paused?(hovered?Color.FromArgb(255,228,186):Color.FromArgb(254,240,215)):
                (hovered?Color.FromArgb(215,225,240):Color.FromArgb(236,239,244));
            Color btnBorder=dev.Paused?Color.FromArgb(217,140,40):Color.FromArgb(190,196,206);
            Color iconColor=dev.Paused?Color.FromArgb(180,95,0):Color.FromArgb(65,72,82);
            using(var path=RoundRect(btn,5))
            using(var fill=new SolidBrush(btnFill))
            using(var pen=new Pen(btnBorder)){
                g.FillPath(fill,path);
                g.DrawPath(pen,path);
            }
            int cx=btn.Left+btn.Width/2,cy=btn.Top+btn.Height/2;
            using(var brush=new SolidBrush(iconColor)){
                if(dev.Paused){
                    // Resume triangle icon ▶
                    g.FillPolygon(brush,new[]{
                        new Point(cx-3,cy-5),
                        new Point(cx-3,cy+5),
                        new Point(cx+5,cy),
                    });
                }else{
                    // Pause bars icon ⏸
                    g.FillRectangle(brush,cx-4,cy-5,3,10);
                    g.FillRectangle(brush,cx+1,cy-5,3,10);
                }
            }
        }
    }

    static GraphicsPath RoundRect(Rectangle r,int radius){
        var p=new GraphicsPath();
        int d=Math.Min(radius*2,Math.Min(r.Width,r.Height));
        if(d<=1){p.AddRectangle(r);return p;}
        p.AddArc(r.Left,r.Top,d,d,180,90);
        p.AddArc(r.Right-d,r.Top,d,d,270,90);
        p.AddArc(r.Right-d,r.Bottom-d,d,d,0,90);
        p.AddArc(r.Left,r.Bottom-d,d,d,90,90);
        p.CloseFigure();
        return p;
    }

    SharingEvent Selected(){return list.SelectedItems.Count==0?null:(SharingEvent)list.SelectedItems[0].Tag;}

    void Actions(){
        var device=Selected();
        pair.Enabled=device!=null&&!device.Trusted&&link.Mode!="offline";
        forget.Enabled=device!=null&&device.Trusted;
        legacy.Enabled=link.Mode!="offline";
    }

    void LayoutTransferCards(){
        int width=Math.Max(220,transfersHost.ClientSize.Width-(transfersHost.VerticalScroll.Visible?18:2));
        int y=0;
        foreach(Control card in transfersHost.Controls){
            card.SetBounds(0,y,width,card.Height);
            y+=card.Height+6;
        }
    }

    Control BuildTransferCard(FileTransferView tr){
        var card=new Panel{Height=68,BackColor=Color.FromArgb(245,247,250)};
        var actionBtn=new Button{
            AutoSize=false,Size=new Size(84,23),FlatStyle=FlatStyle.System,
            Visible=tr.CanCancel||tr.CanRetry,
            Text=Ui.Label(tr.CanCancel?"Cancel":"Retry"),
            Tag=tr.TransferID,
        };
        actionBtn.Click+=(s,e)=>{
            if(tr.CanCancel)link.CancelTransfer(tr.TransferID);
            else if(tr.CanRetry)link.RetryTransfer(tr.TransferID);
        };
        card.Controls.Add(actionBtn);
        card.Resize+=(s,e)=>{actionBtn.Location=new Point(Math.Max(8,card.Width-actionBtn.Width-8),7);};
        actionBtn.Location=new Point(Math.Max(8,card.Width-actionBtn.Width-8),7);

        card.Paint+=(s,e)=>{
            var g=e.Graphics;
            g.SmoothingMode=SmoothingMode.AntiAlias;
            var rect=new Rectangle(0,0,card.Width-1,card.Height-1);
            using(var path=RoundRect(rect,7))
            using(var fill=new SolidBrush(Color.FromArgb(246,248,251)))
            using(var border=new Pen(Color.FromArgb(216,221,229))){
                g.FillPath(fill,path);
                g.DrawPath(border,path);
            }

            string dirPrefix=tr.Direction=="outgoing"?
                "↑ "+String.Format(Ui.Label("Sending to {0}"),tr.PeerName):
                "↓ "+String.Format(Ui.Label("Receiving from {0}"),tr.PeerName);
            string header=dirPrefix+" · "+(tr.Title??Ui.Label("Files"));
            int rightPad=actionBtn.Visible?actionBtn.Width+16:10;
            using(var bold=new Font(Font,FontStyle.Bold)){
                TextRenderer.DrawText(g,header,bold,new Rectangle(10,7,Math.Max(20,card.Width-14-rightPad),19),
                    Color.FromArgb(30,34,40),TextFormatFlags.EndEllipsis|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine);
            }

            // Progress bar
            var barBg=new Rectangle(10,32,Math.Max(20,card.Width-20),8);
            using(var bp=RoundRect(barBg,4))
            using(var bf=new SolidBrush(Color.FromArgb(224,228,235)))g.FillPath(bf,bp);

            double ratio=tr.State=="ready"||tr.State=="sent"?1.0:
                (tr.TotalBytes>0?Math.Max(0.0,Math.Min(1.0,(double)tr.TransferredBytes/tr.TotalBytes)):0.0);
            int fillW=(int)Math.Round(barBg.Width*ratio);
            if(fillW>0){
                Color barColor=tr.State=="ready"||tr.State=="sent"?Color.FromArgb(34,160,91):
                    tr.State=="failed"?Color.FromArgb(210,58,58):
                    tr.State=="cancelled"?Color.FromArgb(160,165,172):Color.FromArgb(8,122,246);
                var fillRect=new Rectangle(barBg.Left,barBg.Top,Math.Max(4,fillW),barBg.Height);
                using(var fp=RoundRect(fillRect,4))
                using(var ff=new SolidBrush(barColor))g.FillPath(ff,fp);
            }

            string detail;
            Color detailColor=Color.FromArgb(88,94,104);
            if(tr.State=="ready"){
                detail=(tr.ClipboardPreserved?Ui.Label("Ready in history (clipboard changed)"):Ui.Label("Ready to paste"))
                    +" · "+TransferFormat.Bytes(tr.TotalBytes);
                detailColor=Color.FromArgb(24,134,75);
            }else if(tr.State=="sent"){
                detail=Ui.Label("Sent")+" · "+TransferFormat.Bytes(tr.TotalBytes);
                detailColor=Color.FromArgb(24,134,75);
            }else if(tr.State=="cancelled"){
                detail=Ui.Label("Cancelled")+" · "+TransferFormat.Bytes(tr.TransferredBytes)+" / "+TransferFormat.Bytes(tr.TotalBytes);
            }else if(tr.State=="failed"){
                detail=TransferFormat.Reason(tr.ErrorCode);
                detailColor=Color.FromArgb(190,44,44);
            }else if(tr.State=="starting"){
                detail=Ui.Label("Preparing…")+" · "+TransferFormat.Bytes(tr.TotalBytes);
            }else{
                detail=TransferFormat.Bytes(tr.TransferredBytes)+" / "+TransferFormat.Bytes(tr.TotalBytes);
                if(tr.SpeedBytesPerSec>0)
                    detail+=" · "+String.Format(Ui.Label("{0}/s"),TransferFormat.Bytes(tr.SpeedBytesPerSec));
                string eta=TransferFormat.Eta(tr.RemainingSeconds);
                if(eta!=null)detail+=" · "+String.Format(Ui.Label("~{0} left"),eta);
            }
            TextRenderer.DrawText(g,detail,Font,new Rectangle(10,44,Math.Max(20,card.Width-20),18),
                detailColor,TextFormatFlags.EndEllipsis|TextFormatFlags.NoPrefix|TextFormatFlags.SingleLine);
        };
        return card;
    }

    void RenderTransfers(){
        var items=link.Transfers();
        transfersHost.SuspendLayout();
        try{
            while(transfersHost.Controls.Count>0)transfersHost.Controls[0].Dispose();
            foreach(var tr in items)transfersHost.Controls.Add(BuildTransferCard(tr));
            int visibleCount=Math.Min(items.Length,2);
            table.RowStyles[3].Height=items.Length==0?0:(visibleCount*74+4);
            LayoutTransferCards();
        }finally{transfersHost.ResumeLayout(true);}
    }

    void Render(){
        rendering=true;
        try{
            mode.SelectedIndex=link.Mode=="online"?2:link.Mode=="manual"?1:0;
            shareClipboard.Checked=link.ShareClipboard;
            shareFiles.Checked=link.ShareFiles;
            status.Text=link.Status;
            var selected=Selected();
            list.BeginUpdate();
            try{
                list.Items.Clear();
                foreach(var device in link.Devices()){
                    var row=new ListViewItem(device.Name){Tag=device};
                    row.SubItems.Add(Ui.Label(device.Paused?"Paused":device.Connected?"Connected":device.Trusted?(device.Unavailable?"Unavailable":"Paired"):"Nearby"));
                    list.Items.Add(row);
                    row.Selected=selected!=null&&selected.ID==device.ID;
                }
            }finally{list.EndUpdate();}
            RenderTransfers();
            var prompt=link.Prompt;
            table.RowStyles[5].Height=prompt==null?0:42;
            code.Text=prompt==null?"":String.Format(Ui.Label("Match code {0} on {1}"),prompt.Code,prompt.Name);
            confirm.Visible=decline.Visible=prompt!=null;
            Actions();
        }finally{rendering=false;}
    }

    protected override void Dispose(bool disposing){
        if(disposing){
            link.Changed-=Render;
            rowHeightSpacer.Dispose();
            tips.Dispose();
        }
        base.Dispose(disposing);
    }
}
