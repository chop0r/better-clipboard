using System;
using System.ComponentModel;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Forms;

internal enum FirewallAccess { Ready, Missing, Conflict, Unavailable }
internal enum FirewallChange { Completed, Cancelled, Failed }

internal sealed class LanFirewall {
    readonly string helper, ruleBase;
    readonly Func<ProcessStartInfo,int> run;
    readonly Func<string,bool> exists;

    internal LanFirewall(string helper,Func<ProcessStartInfo,int> run=null,Func<string,bool> exists=null){
        this.helper=Path.GetFullPath(helper);
        if(!String.Equals(Path.GetFileName(this.helper),"BetterClipboardLink.exe",StringComparison.OrdinalIgnoreCase))
            throw new ArgumentException("Expected BetterClipboardLink.exe");
        using(var sha=SHA256.Create()){
            var hash=sha.ComputeHash(Encoding.UTF8.GetBytes(this.helper.ToUpperInvariant()));
            ruleBase="BetterClipboard-LAN-"+BitConverter.ToString(hash,0,12).Replace("-","");
        }
        this.run=run??RunProcess;
        this.exists=exists??File.Exists;
    }

    internal string SeenSetting{get{return ruleBase+"-Seen";}}
    internal static bool ShouldOffer(bool seen,FirewallAccess access){
        return !seen&&access!=FirewallAccess.Ready;
    }

    internal bool HelperPresent{get{return exists(helper);}}

    internal FirewallAccess Check(){
        if(!exists(helper))return FirewallAccess.Unavailable;
        try{
            switch(run(StartInfo(false))){
                case 0:return FirewallAccess.Ready;
                case 10:return FirewallAccess.Missing;
                case 11:return FirewallAccess.Conflict;
                default:return FirewallAccess.Unavailable;
            }
        }catch(Win32Exception){return FirewallAccess.Unavailable;}
        catch(InvalidOperationException){return FirewallAccess.Unavailable;}
    }

    internal FirewallChange Request(){
        if(!exists(helper))return FirewallChange.Failed;
        try{return run(StartInfo(true))==0?FirewallChange.Completed:FirewallChange.Failed;}
        catch(Win32Exception ex){return ex.NativeErrorCode==1223?FirewallChange.Cancelled:FirewallChange.Failed;}
        catch(InvalidOperationException){return FirewallChange.Failed;}
    }

    ProcessStartInfo StartInfo(bool elevate){
        string path=Convert.ToBase64String(Encoding.UTF8.GetBytes(helper));
        string script="$app=[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('"+path+"'))\n"+
            "$base='"+ruleBase+"'\n$apply=$"+(elevate?"true":"false")+"\n"+Script;
        string shell=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
        return new ProcessStartInfo(shell,"-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand "+
            Convert.ToBase64String(Encoding.Unicode.GetBytes(script))){
            UseShellExecute=elevate,Verb=elevate?"runas":"",CreateNoWindow=!elevate,
            WorkingDirectory=Environment.SystemDirectory,WindowStyle=ProcessWindowStyle.Hidden
        };
    }

    static int RunProcess(ProcessStartInfo info){
        using(var child=Process.Start(info))
            return child!=null&&child.WaitForExit(30000)?child.ExitCode:-1;
    }

    // Only the helper path is supplied as data. The elevated operation is fixed.
    const string Script=@"
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME 'Modules'
Import-Module -Name (Join-Path $PSHOME 'Modules\NetSecurity') -ErrorAction Stop
if(!(Test-Path -LiteralPath $app -PathType Leaf)){exit 12}
$spec=@(
    @{Name=$base+'-TCP';Protocol='TCP';Number=6;Port='Any'},
    @{Name=$base+'-mDNS';Protocol='UDP';Number=17;Port='5353'}
)
function Exact-Rule($rule,$item){
    $program=$rule|Get-NetFirewallApplicationFilter
    $address=$rule|Get-NetFirewallAddressFilter
    $port=$rule|Get-NetFirewallPortFilter
    return ($rule.Enabled -eq 'True' -and $rule.Direction -eq 'Inbound' -and
      $rule.Action -eq 'Allow' -and $rule.Profile -eq 'Private' -and
      $program.Program -eq $app -and
      @($address.LocalAddress).Count -eq 1 -and @($address.LocalAddress)[0] -eq 'Any' -and
      @($port.RemotePort).Count -eq 1 -and @($port.RemotePort)[0] -eq 'Any' -and
      @($address.RemoteAddress).Count -eq 1 -and @($address.RemoteAddress)[0] -eq 'LocalSubnet' -and
      ($port.Protocol -eq $item.Protocol -or $port.Protocol -eq $item.Number) -and
      @($port.LocalPort).Count -eq 1 -and @($port.LocalPort)[0] -eq $item.Port)
}
function Check-Rule($item,$store){
    $queryErrors=@()
    $rules=@(Get-NetFirewallRule -Name $item.Name -PolicyStore $store -ErrorAction SilentlyContinue -ErrorVariable queryErrors)
    foreach($queryError in $queryErrors){
        if($queryError.CategoryInfo.Category -ne 'ObjectNotFound'){throw $queryError}
    }
    if($rules.Count -eq 0){return 10}
    if($rules.Count -ne 1 -or !(Exact-Rule $rules[0] $item)){return 11}
    return 0
}
$created=@()
try{
    if($apply){
        foreach($item in $spec){
            if((Check-Rule $item 'PersistentStore') -eq 11){exit 11}
        }
        foreach($item in $spec){
            $match=Check-Rule $item 'PersistentStore'
            if($match -eq 0){continue}
            if($match -ne 10){throw 'Rule conflict'}
            $ruleArgs=@{Name=$item.Name;DisplayName=$item.Name;PolicyStore='PersistentStore';
                Program=$app;Direction='Inbound';Action='Allow';Enabled='True';Profile='Private';
                RemoteAddress='LocalSubnet';Protocol=$item.Protocol;LocalPort=$item.Port}
            $created+=New-NetFirewallRule @ruleArgs
        }
    }
    $missing=$false
    foreach($item in $spec){
        $match=Check-Rule $item 'ActiveStore'
        if($match -eq 11){if($apply){throw 'Rule conflict'};exit 11}
        if($match -eq 10){$missing=$true}
    }
    if($missing){if($apply){throw 'Rules not effective'};exit 10}
    exit 0
}catch{
    foreach($rule in $created){$rule | Remove-NetFirewallRule -ErrorAction SilentlyContinue}
    exit 12
}
";
}

internal sealed class PermissionsWindow : Form {
    readonly LanFirewall firewall;
    readonly Label state=new Label{Dock=DockStyle.Fill};
    readonly Label detail=new Label{Dock=DockStyle.Fill};
    readonly Button allow=new Button{AutoSize=true,Enabled=false};
    readonly Button check=new Button{AutoSize=true,Enabled=false};
    readonly Button local=new Button{AutoSize=true};
    bool ready;

    internal PermissionsWindow(LanFirewall firewall,Action stayLocal){
        this.firewall=firewall;
        Text=Ui.Label("Permissions…").TrimEnd('…');Icon=Native.AppIcon;
        StartPosition=FormStartPosition.CenterScreen;
        ClientSize=new Size(540,245);MinimumSize=new Size(540,270);
        Font=new Font("Segoe UI",9);MaximizeBox=false;
        var grid=new TableLayoutPanel{Dock=DockStyle.Fill,Padding=new Padding(16),ColumnCount=1,RowCount=4};
        grid.RowStyles.Add(new RowStyle(SizeType.Absolute,63));
        grid.RowStyles.Add(new RowStyle(SizeType.Absolute,34));
        grid.RowStyles.Add(new RowStyle(SizeType.Percent,100));
        grid.RowStyles.Add(new RowStyle(SizeType.Absolute,38));
        var intro=new Label{Dock=DockStyle.Fill,Text=Ui.Label("Local network access is needed to find and connect to other Better Clipboard devices. Local history and paste work without it.")};
        var buttons=new FlowLayoutPanel{Dock=DockStyle.Fill,Margin=new Padding(0),WrapContents=false};
        allow.Text=Ui.Label("Allow local network");check.Text=Ui.Label("Check again");local.Text=Ui.Label("Continue locally");
        buttons.Controls.AddRange(new Control[]{allow,check,local});
        grid.Controls.Add(intro,0,0);grid.Controls.Add(state,0,1);grid.Controls.Add(detail,0,2);grid.Controls.Add(buttons,0,3);
        Controls.Add(grid);
        Shown+=(s,e)=>RefreshAccess(false);
        check.Click+=(s,e)=>RefreshAccess(false);
        allow.Click+=(s,e)=>RefreshAccess(true);
        local.Click+=(s,e)=>{if(!ready)stayLocal();Close();};
    }

    void RefreshAccess(bool asked){
        allow.Enabled=false;check.Enabled=false;local.Enabled=!asked;
        state.Text=Ui.Label(asked?"Waiting for Windows confirmation…":"Checking local network permissions…");
        detail.Text="";
        Task.Run(()=>{
            var change=asked?firewall.Request():FirewallChange.Completed;
            return Tuple.Create(change,firewall.Check());
        }).ContinueWith(work=>{
            if(IsDisposed||!IsHandleCreated)return;
            var outcome=work.Status==TaskStatus.RanToCompletion?work.Result:
                Tuple.Create(FirewallChange.Failed,FirewallAccess.Unavailable);
            try{BeginInvoke((Action)(()=>{if(!IsDisposed)ShowOutcome(outcome);}));}
            catch(InvalidOperationException){}
        },TaskScheduler.Default);
    }

    void ShowOutcome(Tuple<FirewallChange,FirewallAccess> outcome){
        ready=outcome.Item2==FirewallAccess.Ready;
        local.Text=Ui.Label(ready?"Done":"Continue locally");
        check.Enabled=local.Enabled=true;
        allow.Enabled=firewall.HelperPresent&&(outcome.Item2==FirewallAccess.Missing||outcome.Item2==FirewallAccess.Unavailable);
        switch(outcome.Item2){
            case FirewallAccess.Ready:state.Text=Ui.Label("Private network rules are enabled.");break;
            case FirewallAccess.Missing:state.Text=Ui.Label("Local network permission is not set.");break;
            case FirewallAccess.Conflict:state.Text=Ui.Label("Existing firewall rules need review.");break;
            default:state.Text=Ui.Label("Could not verify local network permission.");break;
        }
        if(outcome.Item1==FirewallChange.Cancelled)detail.Text=Ui.Label("Windows confirmation was cancelled. Try again or continue locally.");
        else if(outcome.Item1==FirewallChange.Failed)detail.Text=Ui.Label("Windows did not apply the rules. Check again or continue locally.");
        else if(outcome.Item2==FirewallAccess.Missing)detail.Text=Ui.Label("Windows will ask for approval. Access is limited to this helper, Private networks and your local subnet.");
        else if(outcome.Item2==FirewallAccess.Ready)detail.Text=Ui.Label("The rules apply to Private networks. Connection also depends on the network and the other device.");
    }
}
