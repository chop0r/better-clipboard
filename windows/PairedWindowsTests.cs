using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.ComponentModel;
using System.Threading;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Text;
using System.Web.Script.Serialization;
using System.Windows.Forms;

internal static class PairedWindowsTests {
    const BindingFlags Instance=BindingFlags.Instance|BindingFlags.NonPublic|BindingFlags.Public;
    static FieldInfo Field(object o,string name){return o.GetType().GetField(name,Instance);}
    static object Call(object o,string method,params object[] args){return o.GetType().GetMethod(method,Instance).Invoke(o,args);}
    static void Check(bool good,string message){if(!good)throw new Exception(message);}
    static void Mode(PairedLink link,string mode){
        link.GetType().GetProperty("Mode",Instance).SetValue(link,mode,null);
        Field(link,"confirmed").SetValue(link,mode);
    }
    static string B64(byte[] data){return Convert.ToBase64String(data).TrimEnd('=').Replace('+','-').Replace('/','_');}
    static void CheckHistoryCompatibility(string root){
        string path=Path.Combine(root,"history.bin");
        var text=Encoding.UTF8.GetBytes("legacy synthetic record");
        var captured=new DateTime(2026,1,1,0,0,0,DateTimeKind.Utc);
        foreach(bool oldTimestamp in new[]{false,true}){
            using(var old=new BinaryWriter(File.Create(path))){
                old.Write(0x42434331);old.Write(1);old.Write((byte)0);old.Write(false);
                old.Write(text.Length);old.Write(text);
                if(oldTimestamp)old.Write(captured.Ticks);
            }
            using(var history=new History(true)){
                Field(history,"folder").SetValue(history,root);
                Call(history,"ReadHistory");
                var items=(List<Clip>)Field(history,"items").GetValue(history);
                Check(items.Count==1&&items[0].Payload.SequenceEqual(text),"Legacy entry not loaded");
                Check(items[0].SourceDevice==null&&!items[0].Shareable,"Legacy entry acquired sharing metadata");
                if(oldTimestamp)Check(items[0].CapturedUtc==captured,"Legacy capture time changed");
                items[0].SourceDevice="Fixture peer";items[0].Shareable=true;
                Call(history,"Save");
            }
            // The previous reader can still consume the original record prefix.
            using(var legacyReader=new BinaryReader(File.OpenRead(path))){
                Check(legacyReader.ReadInt32()==0x42434331&&legacyReader.ReadInt32()==1&&legacyReader.ReadByte()==0,
                    "Legacy reader cannot parse new history header");
                Check(!legacyReader.ReadBoolean(),"Legacy pin changed");
                Check(legacyReader.ReadBytes(legacyReader.ReadInt32()).SequenceEqual(text),"Legacy reader saw altered payload");
            }
        }
        File.Delete(path);
    }

    static void WaitUi(Func<bool> ready){
        var timeout=Stopwatch.StartNew();
        while(!ready()&&timeout.ElapsedMilliseconds<4000){Application.DoEvents();Thread.Sleep(10);}
        Check(ready(),"Permission window did not finish its mock check");
    }

    static void CheckPermissions(){
        var helper=Path.Combine(Path.GetTempPath(),"Clipboard d'Azur","BetterClipboardLink.exe");
        var other=Path.Combine(Path.GetTempPath(),"Clipboard other build","BetterClipboardLink.exe");
        int elevated=0,checks=0,stayedLocal=0;
        var firewall=new LanFirewall(helper,info=>{
            var script=Encoding.Unicode.GetString(Convert.FromBase64String(info.Arguments.Split(' ').Last()));
            string encoded=Convert.ToBase64String(Encoding.UTF8.GetBytes(Path.GetFullPath(helper)));
            Check(script.Contains("FromBase64String('"+encoded+"')")&&!script.Contains(helper),"Executable path was not encoded safely");
            Check(script.Contains("Program=$app")&&script.Contains("Profile='Private'")&&
                  script.Contains("RemoteAddress='LocalSubnet'")&&script.Contains("Direction='Inbound'")&&
                  script.Contains("Protocol='TCP';Number=6;Port='Any'")&&script.Contains("Protocol='UDP';Number=17;Port='5353'"),
                  "Unexpected firewall rule scope");
            Check(script.Contains("Check-Rule $item 'ActiveStore'"),"Effective rules not verified");
            if(info.UseShellExecute){
                Check(info.Verb=="runas"&&script.Contains("$apply=$true"),"Request does not use consent flow");
                elevated++;
                throw new Win32Exception(1223);
            }
            Check(String.IsNullOrEmpty(info.Verb)&&script.Contains("$apply=$false"),"Read-only check can elevate or alter rules");
            checks++;
            return 10;
        },path=>path==Path.GetFullPath(helper));
        var moved=new LanFirewall(other,info=>10,path=>true);
        Check(firewall.SeenSetting!=moved.SeenSetting,"Moved helper shared the previous dismissal");
        Check(!LanFirewall.ShouldOffer(true,FirewallAccess.Missing)&&
              LanFirewall.ShouldOffer(false,FirewallAccess.Missing)&&
              !LanFirewall.ShouldOffer(false,FirewallAccess.Ready),"First-run decision is incorrect");
        Check(new LanFirewall(helper,info=>11,path=>true).Check()==FirewallAccess.Conflict,"Rule conflict reported as success");
        Check(new LanFirewall(helper,info=>-1,path=>true).Check()==FirewallAccess.Unavailable,"Unverified rule reported as success");
        using(var window=new PermissionsWindow(firewall,()=>stayedLocal++)){
            window.ShowInTaskbar=false;window.Opacity=0;window.Show();
            var allow=(Button)Field(window,"allow").GetValue(window);
            var local=(Button)Field(window,"local").GetValue(window);
            WaitUi(()=>allow.Enabled);
            Check(elevated==0,"First-run wizard triggered UAC");
            allow.PerformClick();WaitUi(()=>allow.Enabled);
            Check(elevated==1&&checks==2,"Cancellation did not recheck rule status");
            Check(((Label)Field(window,"detail").GetValue(window)).Text==Ui.Label("Windows confirmation was cancelled. Try again or continue locally."),
                "Cancellation not shown");
            local.PerformClick();
            Check(stayedLocal==1&&window.IsDisposed,"Continue locally did not close the wizard");
        }
        using(var granted=new PermissionsWindow(new LanFirewall(helper,info=>0,path=>true),()=>stayedLocal++)){
            granted.ShowInTaskbar=false;granted.Opacity=0;granted.Show();
            var done=(Button)Field(granted,"local").GetValue(granted);
            WaitUi(()=>done.Text==Ui.Label("Done"));
            done.PerformClick();
            Check(stayedLocal==1&&granted.IsDisposed,"Successful setup disabled sharing");
        }
        using(var reopened=new PermissionsWindow(firewall,()=>{})){
            reopened.ShowInTaskbar=false;reopened.Opacity=0;reopened.Show();
            WaitUi(()=>((Button)Field(reopened,"allow").GetValue(reopened)).Enabled);
            Check(checks==3&&elevated==1,"Reopening requests elevation without a click");
            reopened.Close();
        }
    }

    static void CheckHistoryBar(){
        using(var history=new History(true)){
            history.ShowInTaskbar=false;history.Opacity=0;history.Show();
            Call(history,"Fill");
            var filter=(ComboBox)Field(history,"sourceFilter").GetValue(history);
            var search=(TextBox)Field(history,"search").GetValue(history);
            var header=(Panel)Field(history,"header").GetValue(history);
            var pinned=(Button)Field(history,"pinnedTab").GetValue(history);
            Check(filter.Visible&&filter.Items.Count==2,"Source filter must be present in empty history");
            foreach(int dpi in new[]{96,144,192}){
                history.Width=340*dpi/96;
                Call(history,"LayoutHistoryBar",dpi);
                Application.DoEvents();
                var bounds=header.RectangleToScreen(header.ClientRectangle);
                var filterRect=filter.RectangleToScreen(filter.ClientRectangle);
                var searchRect=search.RectangleToScreen(search.ClientRectangle);
                Check(bounds.Contains(filterRect)&&bounds.Contains(searchRect)&&searchRect.Bottom<=filterRect.Top,
                    "History controls overlap or clip at "+dpi+" DPI");
                Check(search.Width>=90*dpi/96&&filter.Width>=140*dpi/96,"History controls are too narrow at "+dpi+" DPI");
                Check(pinned.Height<=25*dpi/96,"Pinned tab is too tall at "+dpi+" DPI");
            }
            var entries=(List<Clip>)Field(history,"items").GetValue(history);
            entries.Add(new Clip{Kind=0,Payload=Encoding.UTF8.GetBytes("local fixture")});
            entries.Add(new Clip{Kind=0,Payload=Encoding.UTF8.GetBytes("remote fixture"),SourceDevice="Fixture Mac"});
            Call(history,"Fill");
            var list=(ListBox)Field(history,"list").GetValue(history);
            filter.SelectedIndex=1;
            Check(list.Items.Count==1&&((Clip)list.Items[0]).SourceDevice==null,"Local filter did not hide remote entries");
            filter.SelectedItem="Fixture Mac";
            search.Text="unmatched";
            Check(list.Items.Count==0&&filter.Visible,"Search must coexist with filtering");
            search.Text="remote";
            Check(list.Items.Count==1&&((Clip)list.Items[0]).SourceDevice=="Fixture Mac","Search lost the selected device");
        }
    }

    static void CheckWindowsKeyCapture(){
        int left=WindowsKeyState.Left,right=WindowsKeyState.Right;
        var keys=new WindowsKeyState();
        Check(!keys.Handle(left,true,false)&&keys.PassedDown,"Win press outside history passes");
        Check(!keys.Handle(left,true,true),"opening history during Win+V does not capture an earlier Win");
        Check(!keys.Handle(left,false,true)&&!keys.IsDown,"the earlier Win release reaches Windows");
        Check(keys.Handle(right,true,true)&&keys.IsDown&&!keys.PassedDown,"right Win in focused history is captured");
        Check(keys.Handle(right,true,false),"captured autorepeat stays suppressed after focus loss");
        Check(keys.Handle(left,true,true),"left Win can be captured independently");
        Check(keys.Handle(right,false,false)&&keys.IsDown,"right Win release after hide leaves left Win held");
        Check(keys.Handle(left,false,false)&&!keys.IsDown,"captured pair closes even after history hides");
        Check(!keys.Handle(right,true,false)&&!keys.Handle(right,false,false),"Win works outside history again");
        keys.Seed(true,false);
        Check(keys.IsDown&&keys.PassedDown&&!keys.Handle(left,false,true),"Win held before hook installation remains passed");
        Check(!keys.Handle(right,false,true)&&!keys.IsDown,"unmatched release is not swallowed");
        Check(!keys.Handle(left,true,false)&&keys.Handle(right,true,true)&&keys.PassedDown,"passed and captured keys can overlap");
        Check(keys.Handle(right,false,false)&&!keys.Handle(left,false,false)&&!keys.IsDown,"mixed releases stay paired");
    }
    [STAThread] static void Main(string[] args){
        CheckWindowsKeyCapture();
      try{
        string folder=args[0];
        Directory.CreateDirectory(folder);
        var text=Encoding.UTF8.GetBytes("Windows synthetic \u0401 \u0439");
        byte[] png;
        using(var image=new Bitmap(4,4)){image.SetPixel(0,0,Color.Red);png=ClipImage.Encode(image);}
        var invite=B64(Encoding.UTF8.GetBytes(new JavaScriptSerializer().Serialize(new{
            Version=1,Address="192.0.2.2:34000",Pin=new string('a',64),Token=B64(new byte[32])
        })));
        foreach(var value in new[]{invite,"BC1-"+invite}){
            var data=new DataObject();data.SetText(value);
            Check(History.FromClipboard(data)==null,"Pairing invitation reached history");
        }
        var normal=new DataObject();normal.SetText(B64(Encoding.UTF8.GetBytes(new string('t',128))));
        Check(History.FromClipboard(normal)!=null,"Ordinary base64 was blocked");
        var protectedData=new DataObject();protectedData.SetText("synthetic private");
        var windowsExcluded=new DataObject();windowsExcluded.SetText("synthetic excluded");
        windowsExcluded.SetData("ExcludeClipboardContentFromMonitorProcessing",false,new byte[1]);
        Check(History.FromClipboard(windowsExcluded)==null,"Windows protected content reached history");
        var historyDisabled=new DataObject();historyDisabled.SetText("synthetic history disabled");
        historyDisabled.SetData("CanIncludeInClipboardHistory",false,new MemoryStream(new byte[4]));
        Check(History.FromClipboard(historyDisabled)==null,"Disabled history flag was ignored");
        protectedData.SetData("CanUploadToCloudClipboard",false,new MemoryStream(new byte[4]));
        Check(!SharingPayload.CanSend(History.FromClipboard(protectedData)),"Local-only history item can be shared");
        protectedData.SetData("org.nspasteboard.ConcealedType",false,new byte[1]);
        Check(History.FromClipboard(protectedData)==null,"Password marker reached history");

        Application.EnableVisualStyles();
        CheckHistoryCompatibility(folder);
        CheckPermissions();
        CheckHistoryBar();
        using(var history=new History(true)){
          Field(history,"folder").SetValue(history,folder);
          PairedLink active=null;
          var applied=new List<Clip>();
          using(var link=new PairedLink(history,Path.Combine(folder,"paired"),
              (message,bytes)=>history.StorePaired(message,bytes,active.Online,applied.Add),
              (message,shouldApply)=>history.StorePairedFiles(message,shouldApply,applied.Add))){
            active=link;
            link.SetSharePolicy(true,false,false);
            Field(history,"paired").SetValue(history,link);
            var serviceType=typeof(PairedLink).GetNestedType("Service",BindingFlags.NonPublic);
            var fake=Activator.CreateInstance(serviceType,Instance,null,new object[]{new Process()},null);
            Field(link,"service").SetValue(link,fake);
            Field(link,"started").SetValue(link,true);
            var queue=Field(fake,"Queue").GetValue(fake);
            var take=queue.GetType().GetMethods().Single(m=>m.Name=="TryTake" && m.GetParameters().Length==2 &&
                m.GetParameters()[1].ParameterType==typeof(int));
            Func<object> next=()=>{
                var takeArgs=new object[]{null,3000};
                Check((bool)take.Invoke(queue,takeArgs),"Expected IPC command missing");
                return takeArgs[0];
            };
            Func<object,SharingEvent> packet=command=>(SharingEvent)Field(command,"Packet").GetValue(command);
            Mode(link,"manual");
            Call(link,"HandleEvent",new SharingEvent{Type="connected",ID="mac",Name="Design Mac",Trusted=true,Connected=true},null);
            using(var window=new DevicesWindow(link,()=>{})){
              window.ShowInTaskbar=false;window.Opacity=0;window.Show();
              Application.DoEvents();
              Check(packet(next()).Type=="pairing_window","Chooser did not open pairing window");
              Call(link,"HandleEvent",new SharingEvent{Type="pairing",ID="other",Name="Test peer",Code="314159"},null);
              Check(((Label)Field(window,"code").GetValue(window)).Text.Contains("314159"),"Code did not reach device UI");
              ((Button)Field(window,"confirm").GetValue(window)).PerformClick();
              var confirmation=packet(next());
              Check(confirmation.Type=="confirm"&&confirmation.ID=="other"&&confirmation.Approved,"Confirm button sent wrong command");
              window.Close();
              var close=packet(next());
              Check(close.Type=="pairing_window"&&!close.Approved,"Chooser did not disable pairing");
            }

            uint sequence=Native.GetClipboardSequenceNumber();
            Call(link,"HandleEvent",new SharingEvent{Type="received",Name="Design Mac",Kind="text",Apply=true},text);
            Check(applied.Count==0&&Native.GetClipboardSequenceNumber()==sequence,"Manual mode applied received clipboard");
            using(var destination=new ToolStripMenuItem()){
                var selected=((List<Clip>)Field(history,"items").GetValue(history))[0];
                var currentClipboardFixture=new DataObject();
                currentClipboardFixture.SetText("A newer synthetic local copy");
                var current=History.FromClipboard(currentClipboardFixture);
                Check(!current.Payload.SequenceEqual(selected.Payload),"Selected and current test data must differ");
                Call(history,"PopulateDestinations",destination,selected);
                Check(destination.DropDownItems.Count==1,"Expected one destination");
                ((ToolStripMenuItem)destination.DropDownItems[0]).PerformClick();
                var command=next();
                Check(packet(command).Type=="send"&&packet(command).ID=="mac"&&
                      ((byte[])Field(command,"Bytes").GetValue(command)).SequenceEqual(selected.Payload)&&
                      !((byte[])Field(command,"Bytes").GetValue(command)).SequenceEqual(current.Payload),
                      "Context menu did not send the selected record instead of the current-copy fixture");
                Check(!link.Send(selected,null),"Manual mode allows broadcast");
                Check(!link.Send(new Clip{Kind=2,Payload=Encoding.UTF8.GetBytes("file"),Shareable=true},"mac"),"Files can be sent");
                Mode(link,"online");
                Check(link.Send(selected,null)&&packet(next()).ID==null,"Online mode cannot queue broadcast");
            }
            Call(link,"HandleEvent",new SharingEvent{Type="received",Name="Other Mac",Kind="png",Apply=false},png);
            Check(applied.Count==0&&Native.GetClipboardSequenceNumber()==sequence,"Apply=false changed clipboard in Online");
            Call(link,"HandleEvent",new SharingEvent{Type="received",Name="Design Mac",Kind="text",Apply=true},text);
            Check(applied.Count==1&&applied[0].Payload.SequenceEqual(text),"Online with Apply=true did not call the writer");
            Check(Native.GetClipboardSequenceNumber()==sequence,"Isolated writer touched the real clipboard");
            Call(link,"HandleEvent",new SharingEvent{Type="device",ID="vanished",Name="Candidate"},null);
            Call(link,"HandleEvent",new SharingEvent{Type="device",ID="saved",Name="Saved device",Trusted=true},null);
            Call(link,"HandleEvent",new SharingEvent{Type="device_gone",ID="vanished",Name="Candidate"},null);
            Call(link,"HandleEvent",new SharingEvent{Type="device_gone",ID="saved",Name="Saved device",Trusted=true},null);
            Call(link,"HandleEvent",new SharingEvent{Type="device_gone",ID="mac",Name="Design Mac",Trusted=true},null);
            Check(!link.Devices().Any(x=>x.ID=="vanished"),"Expired candidate retained");
            Check(link.Devices().Any(x=>x.ID=="saved"&&x.Trusted&&x.Unavailable&&!x.Connected),"Saved peer not retained as unavailable");
            Check(link.Destinations().Any(x=>x.ID=="mac"),"Active peer lost on discovery expiry");
            Mode(link,"offline");
            Call(link,"HandleEvent",new SharingEvent{Type="mode",Mode="offline"},null);
            Check(link.Devices().All(x=>x.Trusted&&!x.Connected)&&link.Destinations().Length==0,"Offline left a destination online");
            Call(link,"HandleEvent",new SharingEvent{Type="received",Name="Design Mac",Kind="text",Apply=true},text);
            Check(applied.Count==1&&Native.GetClipboardSequenceNumber()==sequence,"Offline mode applied received clipboard");
            Check(File.Exists(Path.Combine(folder,"history.bin")),"Received history not written");
            var items=(List<Clip>)Field(history,"items").GetValue(history);
            items.Clear();Call(history,"ReadHistory");
            Check(items.Count==2&&items.Any(x=>x.SourceDevice=="Design Mac"&&x.Payload.SequenceEqual(text))&&
                 items.Any(x=>x.SourceDevice=="Other Mac"&&x.Payload.SequenceEqual(png)),"Provenance or received content lost on reload");
            Call(history,"Fill");
            var sources=(ComboBox)Field(history,"sourceFilter").GetValue(history);
            sources.SelectedItem="Design Mac";
            var rows=(ListBox)Field(history,"list").GetValue(history);
            Check(rows.Items.Count==1&&((Clip)rows.Items[0]).SourceDevice=="Design Mac","Source selection did not filter history");
            Field(history,"ownSequence").SetValue(history,sequence);
            var clipboardEvent=Message.Create(IntPtr.Zero,0x031D,IntPtr.Zero,IntPtr.Zero);
            Call(history,"WndProc",clipboardEvent);
            Check(items.Count==2&&Native.GetClipboardSequenceNumber()==sequence,"Own sequence guard did not suppress clipboard echo");

            // --- File transfer, Hub UI, loop guard, fresh-copy guard, and per-device pause tests ---
            string realFile=Path.Combine(folder,"Документ.txt");
            File.WriteAllText(realFile,"тест файла");
            var dropAllowed=new DataObject();
            dropAllowed.SetData(DataFormats.FileDrop,new[]{realFile});
            var fileClip=History.FromClipboard(dropAllowed);
            Check(fileClip!=null&&fileClip.Kind==2&&fileClip.Shareable,"FileDrop did not inherit Shareable=true");
            var dropBlocked=new DataObject();
            dropBlocked.SetData(DataFormats.FileDrop,new[]{realFile});
            dropBlocked.SetData("CanUploadToCloudClipboard",false,new MemoryStream(new byte[4]));
            var privateFileClip=History.FromClipboard(dropBlocked);
            Check(privateFileClip!=null&&!privateFileClip.Shareable&&!SharingPayload.CanSendFiles(privateFileClip),
                "CanUploadToCloudClipboard=0 did not block FileDrop sharing");

            Mode(link,"online");
            Call(link,"HandleEvent",new SharingEvent{Type="connected",ID="mac",Name="Design Mac",Trusted=true,Connected=true,SupportsFiles=true},null);
            Call(link,"HandleEvent",new SharingEvent{Type="connected",ID="legacy",Name="Old Win",Trusted=true,Connected=true,SupportsFiles=false},null);
            Check(link.ShareClipboard&&!link.ShareFiles,"Default toggles must be Clipboard=on, Files=off");
            Check(!link.Send(fileClip,null),"Files sent while Files checkbox is off");

            link.SetSharePolicy(true,true,false);
            var policyCmd=packet(next());
            Check(policyCmd.Type=="policy"&&policyCmd.Clipboard==true&&policyCmd.Files==true,"Policy command not sent");
            Check(!link.Send(fileClip,"legacy"),"Legacy peer without SupportsFiles accepted file transfer");
            Check(link.Send(fileClip,null),"Online file broadcast failed when Files=on");
            var sendFilesCmd=packet(next());
            Check(sendFilesCmd.Type=="send_files"&&sendFilesCmd.ID==null&&sendFilesCmd.Paths.SequenceEqual(new[]{realFile}),
                "Broadcast send_files payload mismatch");

            // Loop guard: staged incoming cache paths must never auto-broadcast.
            string stagedPath=Path.Combine(folder,"paired","file-transfers","ready-123","files","Документ.txt");
            Directory.CreateDirectory(Path.GetDirectoryName(stagedPath));
            File.WriteAllText(stagedPath,"staged");
            var stagedClip=new Clip{Kind=2,Payload=Encoding.UTF8.GetBytes(stagedPath),Shareable=true};
            Check(link.IsStagedTransferPath(stagedClip.Strings)&&!link.Send(stagedClip,null),
                "Incoming cached file path was allowed to auto-broadcast");

            // Incoming file transfer -> Ready to paste applies in Online mode when no newer local copy happened.
            int appliedBefore=applied.Count;
            Call(link,"HandleEvent",new SharingEvent{
                Type="file_transfer",TransferID="tr-1",Direction="incoming",State="transferring",
                ID="mac",Name="Design Mac",Title="Документ.txt",ItemCount=1,TransferredBytes=512,TotalBytes=1024,
                SpeedBytesPerSec=2048,RemainingSeconds=1,CanCancel=true
            },null);
            using(var window=new DevicesWindow(link,()=>{})){
                window.ShowInTaskbar=false;window.Opacity=0;window.Show();
                Application.DoEvents();
                Check(packet(next()).Type=="pairing_window","Chooser open missing");
                var host=(Panel)Field(window,"transfersHost").GetValue(window);
                Check(host.Controls.Count==1,"Transfer card was not rendered in DevicesWindow");
                var cancelBtn=host.Controls[0].Controls.OfType<Button>().Single();
                Check(cancelBtn.Visible&&cancelBtn.Text==Ui.Label("Cancel"),"Cancel button not visible during active transfer");
                cancelBtn.PerformClick();
                var cancelCmd=packet(next());
                Check(cancelCmd.Type=="cancel_transfer"&&cancelCmd.TransferID=="tr-1","Cancel button did not emit cancel_transfer");

                // Test per-device pause toggle from Hub
                link.SetDevicePaused("mac",true);
                var pauseCmd=packet(next());
                Check(pauseCmd.Type=="pause"&&pauseCmd.ID=="mac"&&pauseCmd.Paused,"Pause command not emitted");
                Check(!link.Destinations().Any(d=>d.ID=="mac")&&link.Destinations().Any(d=>d.ID=="legacy"),
                    "Paused device remained in active destinations or affected other devices");
                link.SetDevicePaused("mac",false);
                var resumeCmd=packet(next());
                Check(resumeCmd.Type=="pause"&&resumeCmd.ID=="mac"&&!resumeCmd.Paused,"Resume command not emitted");
                Call(link,"HandleEvent",new SharingEvent{Type="connected",ID="mac",Name="Design Mac",Trusted=true,Connected=true,SupportsFiles=true},null);

                // Complete tr-1 -> applies to clipboard
                Call(link,"HandleEvent",new SharingEvent{
                    Type="file_transfer",TransferID="tr-1",Direction="incoming",State="ready",
                    ID="mac",Name="Design Mac",Title="Документ.txt",ItemCount=1,TransferredBytes=1024,TotalBytes=1024,
                    Apply=true,Paths=new[]{stagedPath}
                },null);
                Check(applied.Count==appliedBefore+1&&applied.Last().Kind==2&&applied.Last().Strings[0]==stagedPath,
                    "Completed Online file transfer did not apply staged path to clipboard");

                // Now start tr-2, simulate a newer local copy mid-download, and verify clipboard is NOT overwritten!
                Call(link,"HandleEvent",new SharingEvent{
                    Type="file_transfer",TransferID="tr-2",Direction="incoming",State="transferring",
                    ID="mac",Name="Design Mac",Title="Второй.txt",ItemCount=1,TotalBytes=2048,CanCancel=true
                },null);
                link.NotifyLocalCopy();
                Check(packet(next()).Type=="local_copy","local_copy IPC not sent");
                Call(link,"HandleEvent",new SharingEvent{
                    Type="file_transfer",TransferID="tr-2",Direction="incoming",State="ready",
                    ID="mac",Name="Design Mac",Title="Второй.txt",ItemCount=1,TransferredBytes=2048,TotalBytes=2048,
                    Apply=true,Paths=new[]{stagedPath}
                },null);
                Check(applied.Count==appliedBefore+1,"Background file download overwrote a newer local clipboard copy");
                Check(link.Transfers().First(t=>t.TransferID=="tr-2").ClipboardPreserved,"ClipboardPreserved flag not set");

                // Failed outgoing transfer -> Retry button emits retry_transfer and ReplacesID replaces card in-place!
                Call(link,"HandleEvent",new SharingEvent{
                    Type="file_transfer",TransferID="out-1",Direction="outgoing",State="failed",
                    ID="mac",Name="Design Mac",Title="Архив.zip",ItemCount=1,TotalBytes=4096,CanRetry=true,Text="connection_lost"
                },null);
                Application.DoEvents();
                var retryBtn=host.Controls[0].Controls.OfType<Button>().Single();
                Check(retryBtn.Visible&&retryBtn.Text==Ui.Label("Retry"),"Retry button not shown on failed outgoing transfer");
                retryBtn.PerformClick();
                var retryCmd=packet(next());
                Check(retryCmd.Type=="retry_transfer"&&retryCmd.TransferID=="out-1","Retry button did not emit retry_transfer");
                int beforeReplaceCount=link.Transfers().Length;
                Call(link,"HandleEvent",new SharingEvent{
                    Type="file_transfer",TransferID="out-2",ReplacesID="out-1",Direction="outgoing",State="sent",
                    ID="mac",Name="Design Mac",Title="Архив.zip",ItemCount=1,TransferredBytes=4096,TotalBytes=4096,CanRetry=true
                },null);
                Check(link.Transfers().Length==beforeReplaceCount&&!link.Transfers().Any(t=>t.TransferID=="out-1")&&
                    link.Transfers().Any(t=>t.TransferID=="out-2"),"ReplacesID did not replace retried transfer card in-place");

                window.Close();
                Check(packet(next()).Type=="pairing_window","Chooser close missing");
            }
            File.Delete(realFile);
            Directory.Delete(Path.Combine(folder,"paired"),true);
            Field(history,"paired").SetValue(history,null);
          }
        }
        Console.WriteLine("PASS Windows v2: selected record, mode/apply ownership, discovery expiry, privacy, backward-compatible history and mocked first-run firewall consent");
      }catch(Exception e){Console.WriteLine(e.ToString());Environment.ExitCode=1;}
    }
}