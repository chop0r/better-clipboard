using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

internal sealed class LanWindow : Form {
    sealed class Message {
        public Message(){}
        public string Type{get;set;}
        public string Address{get;set;}
        public string Invite{get;set;}
        public string Kind{get;set;}
        public string Data{get;set;}
        public string Text{get;set;}
    }
    readonly ComboBox interfaces=new ComboBox{Dock=DockStyle.Fill,DropDownStyle=ComboBoxStyle.DropDownList};
    readonly TextBox invitation=new TextBox{Dock=DockStyle.Fill};
    readonly Label status=new Label{Dock=DockStyle.Fill,AutoEllipsis=true,TextAlign=ContentAlignment.MiddleLeft};
    readonly Button listen=new Button{Text="Create invitation",AutoSize=true};
    readonly Button pair=new Button{Text="Join",AutoSize=true};
    readonly Button send=new Button{Text="Send clipboard",AutoSize=true,Enabled=false};
    readonly Button stop=new Button{Text="Disconnect",AutoSize=true};
    readonly Func<Clip> read;
    readonly Action<string,byte[]> receive;
    readonly object writeLock=new object();
    Process helper;
    bool connected;

    internal LanWindow(Func<Clip> read,Action<string,byte[]> receive){
        this.read=read;this.receive=receive;
        Text="Better Clipboard 0.4 — LAN exchange";Icon=Native.AppIcon;
        ClientSize=new Size(490,176);StartPosition=FormStartPosition.CenterScreen;
        FormBorderStyle=FormBorderStyle.FixedDialog;MaximizeBox=false;
        var table=new TableLayoutPanel{Dock=DockStyle.Fill,ColumnCount=1,RowCount=4,Padding=new Padding(12)};
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,30));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,31));
        table.RowStyles.Add(new RowStyle(SizeType.Absolute,38));
        table.RowStyles.Add(new RowStyle(SizeType.Percent,100));
        var buttons=new FlowLayoutPanel{Dock=DockStyle.Fill,WrapContents=false};
        buttons.Controls.AddRange(new Control[]{listen,pair,send,stop});
        table.Controls.Add(interfaces,0,0);table.Controls.Add(invitation,0,1);
        table.Controls.Add(buttons,0,2);table.Controls.Add(status,0,3);
        Controls.Add(table);
        foreach(var address in NetworkInterface.GetAllNetworkInterfaces()
            .Where(net=>net.OperationalStatus==OperationalStatus.Up)
            .SelectMany(net=>net.GetIPProperties().UnicastAddresses).Select(entry=>entry.Address)
            .Where(address=>address.AddressFamily==System.Net.Sockets.AddressFamily.InterNetwork)
            .Select(address=>address.ToString()).Where(IsLocalAddress).Distinct()
            .OrderBy(address=>address.StartsWith("127.",StringComparison.Ordinal)))
            interfaces.Items.Add(address);
        if(interfaces.Items.Count>0)interfaces.SelectedIndex=0;
        listen.Enabled=interfaces.Items.Count>0;
        status.Text="Create an invitation or paste one from the other device.";
        listen.Click+=(s,e)=>BeginLink(new Message{Type="listen",Address=interfaces.Text+":0"});
        pair.Click+=(s,e)=>BeginLink(new Message{Type="pair",Invite=invitation.Text.Trim()});
        stop.Click+=(s,e)=>EndLink("Disconnected.");
        send.Click+=(s,e)=>SendCurrent();
    }
    static bool IsLocalAddress(string value){
        var b=IPAddress.Parse(value).GetAddressBytes();
        return b[0]==10||b[0]==127||(b[0]==172&&b[1]>=16&&b[1]<=31)||(b[0]==192&&b[1]==168)||(b[0]==169&&b[1]==254);
    }
    internal static bool IsInvitation(string value){
        return value!=null && value.TrimStart().StartsWith("BC1-",StringComparison.Ordinal);
    }
    void SetBusy(bool busy){
        listen.Enabled=!busy&&interfaces.Items.Count>0;
        pair.Enabled=!busy;interfaces.Enabled=!busy;send.Enabled=connected;
    }
    void BeginLink(Message request){
        try{
            if(request.Type=="pair"&&!IsInvitation(request.Invite)){status.Text="Paste a Better Clipboard invitation.";return;}
            string exe=Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"BetterClipboardLink.exe");
            if(!File.Exists(exe)){status.Text="BetterClipboardLink.exe is missing from this build.";return;}
            EndLink("Connecting…");
            var child=new Process{StartInfo=new ProcessStartInfo(exe){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,
                StandardOutputEncoding=Encoding.UTF8
            },EnableRaisingEvents=true};
            child.OutputDataReceived+=(s,e)=>{
                if(e.Data==null)return;
                try{
                    var response=Serializer().Deserialize<Message>(e.Data);
                    byte[] data=response.Type=="received"?Convert.FromBase64String(response.Data):null;
                    Post(child,()=>HandleEvent(response,data));
                }catch(Exception ex){Post(child,()=>status.Text=ex.Message);}
            };
            child.Exited+=(s,e)=>Post(child,()=>EndLink("LAN helper stopped."));
            helper=child;
            child.Start();child.BeginOutputReadLine();
            SetBusy(true);
            SendMessage(request);
        }catch(Exception ex){EndLink(ex.Message);}
    }
    void HandleEvent(Message message,byte[] data){
        switch(message.Type){
            case "invite":
                invitation.Text=message.Invite;invitation.SelectAll();invitation.Focus();
                status.Text="Copy this invitation to the other device. It expires in three minutes.";
                break;
            case "connected":
                connected=true;invitation.Clear();SetBusy(true);status.Text="Connected.";
                break;
            case "received":
                try{receive(message.Kind,data);status.Text="Received. Open clipboard history to paste.";}
                catch(Exception ex){status.Text="Could not save the received item: "+ex.Message;}
                break;
            case "sent": status.Text="Sent."; break;
            case "error":
                if(connected)status.Text=message.Text;
                else EndLink(message.Text);
                break;
            case "disconnected": EndLink("The other device disconnected."); break;
        }
    }
    void SendCurrent(){
        try{
            var clip=read();
            if(!SharingPayload.CanSend(clip)){
                status.Text="Copy text or an image first.";return;
            }
            if(clip.Payload.Length>(clip.Kind==0?1:32)*1024*1024){
                status.Text="Clipboard item is too large.";return;
            }
            status.Text="Sending…";
            SendMessage(new Message{Type="send",Kind=clip.Kind==0?"text":"png",Data=Convert.ToBase64String(clip.Payload)});
        }catch(Exception ex){status.Text=ex.Message;}
    }
    static JavaScriptSerializer Serializer(){return new JavaScriptSerializer{MaxJsonLength=46*1024*1024};}
    void SendMessage(Message message){
        var child=helper;
        if(child==null)return;
        Task.Run(()=>{
            try{
                var json=Serializer().Serialize(message);
                var bytes=Encoding.UTF8.GetBytes(json+"\n");
                lock(writeLock){child.StandardInput.BaseStream.Write(bytes,0,bytes.Length);child.StandardInput.BaseStream.Flush();}
            }catch(Exception ex){Post(child,()=>EndLink(ex.Message));}
        });
    }
    void Post(Process child,Action action){
        if(IsDisposed||!IsHandleCreated)return;
        try{BeginInvoke((Action)(()=>{if(!IsDisposed&&child==helper)action();}));}
        catch(InvalidOperationException){}
    }
    void EndLink(string text){
        var child=helper;helper=null;connected=false;
        if(child!=null){
            try{if(!child.HasExited)child.Kill();}catch(InvalidOperationException){}
            finally{child.Dispose();}
        }
        invitation.Clear();status.Text=text;SetBusy(false);
    }
    protected override void Dispose(bool disposing){
        if(disposing)EndLink("");
        base.Dispose(disposing);
    }
}
