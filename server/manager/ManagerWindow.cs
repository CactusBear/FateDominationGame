using System;
using System.Collections;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Net;
using System.Diagnostics;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;

namespace FateServerManager {
    internal sealed class ManagerWindow : Form {
        readonly string home, cfg;
        readonly ManagedGateway gateway;
        ConfigDocument doc;
        readonly JavaScriptSerializer json = new JavaScriptSerializer();
        readonly Dictionary<string,TextBox> fields = new Dictionary<string,TextBox>();
        readonly CheckBox signal = new CheckBox {Text="启用短码信令（同号 TCP）",AutoSize=true};
        readonly ListView rooms = List("房间名称","房间 ID","状态"), clients = List("连接号","房间 ID","已挂接");
        readonly ListView direct = List("直连房间码","等待握手","已应答握手","邀请状态");
        readonly Label totals = new Label { Dock=DockStyle.Bottom,AutoSize=true,Padding=new Padding(6) };
        DateTime nextRefresh = DateTime.MinValue;
        readonly Label state = new Label {Text="未启动",AutoSize=true,Margin=new Padding(14,8,0,0)};
        readonly TextBox report = new TextBox {ReadOnly=true,Multiline=true,Dock=DockStyle.Bottom,Height=64,ScrollBars=ScrollBars.Vertical};
        readonly FlowLayoutPanel toolbar = Bar(), commands = Bar();
        readonly TabControl tabs = new TabControl {Dock=DockStyle.Fill};
        readonly TabPage settings = new TabPage("服务配置"), online = new TabPage("在线管理");
        readonly Timer tick = new Timer {Interval=400};
        Button start,stop,save;
        bool busy, readyBefore, runningBefore, closeAfterStop, stopWanted, stopSent;
        DateTime nextStopCheck;
        static FlowLayoutPanel Bar() { return new FlowLayoutPanel {Dock=DockStyle.Top,AutoSize=true,Padding=new Padding(5),WrapContents=true}; }
        static ListView List(params string[] titles) {
            var v=new ListView {Dock=DockStyle.Fill,View=View.Details,FullRowSelect=true,MultiSelect=false,HideSelection=false};
            foreach(string t in titles) v.Columns.Add(t,t.Contains("ID")?275:130);
            return v;
        }
        Button ButtonOn(Control parent,string text,Action action) {
            var b=new Button {Text=text,AutoSize=true,Height=32}; parent.Controls.Add(b);
            b.Click+=delegate {try {action();} catch(Exception e) {Message(e.Message);}};return b;
        }
        public ManagerWindow(string directory) {
            Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
            home=directory;cfg=Path.Combine(home,"server.cfg");gateway=new ManagedGateway(home);
            Text="Fate Domination · 本机服务端";MinimumSize=new Size(780,580);Size=new Size(920,690);StartPosition=FormStartPosition.CenterScreen;Font=new Font("Microsoft YaHei UI",9);
            Controls.Add(tabs);Controls.Add(report);Controls.Add(toolbar);tabs.TabPages.Add(settings);tabs.TabPages.Add(online);
            start=ButtonOn(toolbar,"启动服务",delegate {SaveConfig();gateway.Start(doc);Message("正在启动，请等待服务回执");UpdateState();});
            stop=ButtonOn(toolbar,"正常停服",delegate {if(Confirm("保存并关闭该服务端及其专服房间？")) RequestStop(false);});
            ButtonOn(toolbar,"运行日志",delegate {Open(gateway.LogPath);});ButtonOn(toolbar,"使用教学",delegate {Open(Path.Combine(home,"Windows服务端使用指南.md"));});toolbar.Controls.Add(state);
            var table=new TableLayoutPanel {Dock=DockStyle.Top,AutoSize=true,Padding=new Padding(14),ColumnCount=2};table.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute,175));table.ColumnStyles.Add(new ColumnStyle(SizeType.Percent,100));settings.AutoScroll=true;settings.Controls.Add(table);
            AddField(table,"server.server_name","服务名称");AddField(table,"server.bind_address","监听地址");AddField(table,"server.port","对外端口（UDP / TCP）");AddField(table,"server.max_rooms","最大房间数");AddField(table,"server.max_clients","最大客户端连接数");AddField(table,"server.internal_port_base","内部 UDP 起始端口");AddField(table,"server.internal_port_count","内部端口数");AddField(table,"relay.room_code_length","邀请码字符数");AddField(table,"relay.room_code_ttl_sec","邀请码有效期（秒）");
            int row=table.RowCount++;table.Controls.Add(signal,1,row);var actions=Bar();table.Controls.Add(actions,1,table.RowCount++);
            save=ButtonOn(actions,"保存配置",delegate {SaveConfig();Message("已保存，备份为 server.cfg.bak");});ButtonOn(actions,"重新载入",LoadConfig);ButtonOn(actions,"高级配置文件",delegate {Open(cfg);});
            var tables = new TableLayoutPanel {Dock=DockStyle.Fill,ColumnCount=1,RowCount=3};
            foreach(var v in new[]{direct,rooms,clients}){tables.RowStyles.Add(new RowStyle(SizeType.Percent,33.33f));tables.Controls.Add(v,0,tables.Controls.Count);}
            online.Controls.Add(tables);online.Controls.Add(totals);online.Controls.Add(commands);
            ButtonOn(commands,"刷新房间和玩家",RefreshOnline);ButtonOn(commands,"房间详情",delegate {RoomCommand("info",false);});ButtonOn(commands,"保存并关房",delegate {RoomCommand("close",true);});
            ButtonOn(commands,"移除所选连接",delegate {if(clients.SelectedItems.Count==0)throw new InvalidOperationException("请先选择在线连接");int id;if(!Int32.TryParse(clients.SelectedItems[0].Text,out id)||id<2)return;if(Confirm("断开所选连接 "+id+"？"))Run("kick "+id);});
            ButtonOn(commands,"短码服务状态",delegate {Run("relay status");});
            FormClosing+=delegate(object sender,FormClosingEventArgs e){
                if(!gateway.Running)return;
                e.Cancel=true;
                if(stopWanted){Message("正在保存并正常停服，请等待完成后自动关闭……");return;}
                if(Confirm("服务端正在运行。\n\n是否先保存所有专服房间并正常停服，完成后再关闭窗口？")) RequestStop(true);
            };
            Shown+=delegate {try{LoadConfig();}catch(Exception e){Message(e.Message);}UpdateState();tick.Start();};
            tick.Tick+=delegate {try{gateway.Observe();UpdateState();if(stopWanted){AdvanceStop();return;}if(gateway.Ready && tabs.SelectedTab==online && !busy && DateTime.UtcNow>=nextRefresh)RefreshOnline();}catch(Exception e){Message(e.Message);}};
        }
        void RequestStop(bool closeWindow){closeAfterStop |= closeWindow;stopWanted=true;Message(closeAfterStop?"正在保存并正常停服，完成后将自动关闭窗口……":"正在正常停服，等待保存并退出……");UpdateState();AdvanceStop();}
        async void AdvanceStop(){
            if(busy)return;
            if(!gateway.Running){bool close=closeAfterStop;stopWanted=stopSent=closeAfterStop=false;UpdateState();if(close)Close();return;}
            if(!gateway.Ready || (stopSent && DateTime.UtcNow<nextStopCheck))return;
            busy=true;
            try{
                string command=stopSent?"stop-status":"stop";stopSent=true;
                var reply=await gateway.Request(command);
                var result=(Dictionary<string,object>)reply["result"];
                if(Object.Equals(result["stage"],"failed"))throw new IOException("停服未完成："+json.Serialize(result["failures"]));
            }catch(Exception e){
                if(gateway.Running){
                    bool hadClose=closeAfterStop;
                    stopWanted=stopSent=closeAfterStop=false;
                    Message("正常停服失败："+e.Message);
                    if(hadClose)MessageBox.Show(this,"正常停服失败，未关闭窗口：\n\n"+e.Message,"停服未完成",MessageBoxButtons.OK,MessageBoxIcon.Warning);
                }
            }
            finally{nextStopCheck=DateTime.UtcNow.AddSeconds(1);busy=false;UpdateState();}
        }
        void Open(string file){if(!File.Exists(file))throw new FileNotFoundException("找不到文件",file);Process.Start(new ProcessStartInfo("notepad.exe","\""+file+"\""){UseShellExecute=false});}
        void AddField(TableLayoutPanel p,string key,string label){int r=p.RowCount++;p.Controls.Add(new Label {Text=label,AutoSize=true,Margin=new Padding(3,7,5,3)},0,r);var f=new TextBox{Dock=DockStyle.Fill};fields[key]=f;p.Controls.Add(f,1,r);}
        void LoadConfig(){doc=new ConfigDocument(File.ReadAllText(cfg));foreach(var field in fields){var raw=doc.Get(field.Key);field.Value.Text=raw.StartsWith("\"")?json.Deserialize<string>(raw):raw;}var roles=json.Deserialize<string[]>(doc.Get("server.roles"));signal.Checked=Array.IndexOf(roles,"relay")>=0;}
        void SaveConfig(){if(gateway.Running||doc==null)throw new InvalidOperationException("请先停止服务并载入配置");var pending=new Dictionary<string,string>();int first=0,count=0;
            foreach(var f in fields){string val=f.Value.Text.Trim();if(f.Key=="server.server_name"||f.Key=="server.bind_address"){if(f.Key.EndsWith("address")){IPAddress addr;if(val!="*"&&!IPAddress.TryParse(val,out addr))throw new InvalidDataException("监听地址请填本机 IP 或 *");} pending[f.Key]=json.Serialize(val);continue;}
                if(f.Key=="relay.room_code_ttl_sec"){double v;if(!Double.TryParse(val,System.Globalization.NumberStyles.Float,System.Globalization.CultureInfo.InvariantCulture,out v)||v<=0||Double.IsNaN(v)||Double.IsInfinity(v)||v>9e15)throw new InvalidDataException("邀请码有效期必须是有限正数");pending[f.Key]=v.ToString("R",System.Globalization.CultureInfo.InvariantCulture);continue;}
                int n;if(!Int32.TryParse(val,out n)||n<1||n>65535)throw new InvalidDataException("请输入 1 至 65535 之间的整数："+f.Key);if(f.Key.EndsWith("port_base"))first=n;if(f.Key.EndsWith("port_count"))count=n;pending[f.Key]=n.ToString();}
            if((long)first+count>65536)throw new InvalidDataException("内部端口范围超出 65535");var working=new ConfigDocument(doc.Render());foreach(var f in pending)working.Set(f.Key,f.Value);working.Set("server.roles",signal.Checked?"[\"game\", \"relay\"]":"[\"game\"]");working.Save(cfg);LoadConfig();}
        void UpdateState(){
            bool running=gateway.Running, ready=gateway.Ready;
            tick.Interval = ((running && !ready) || stopWanted) ? 100 : 400;
            state.Text=stopWanted&&running?"● 正在停服…":(ready?"● 运行中":(running?"● 启动中…":"已停止"));
            state.ForeColor=stopWanted&&running?Color.FromArgb(180,110,0):(ready?Color.FromArgb(24,128,56):(running?Color.FromArgb(180,110,0):SystemColors.ControlText));
            settings.Enabled=!running;start.Enabled=!running&&doc!=null&&!stopWanted;stop.Enabled=ready&&!busy&&!stopWanted;commands.Enabled=ready&&!busy&&!stopWanted;
            if(!running){rooms.Items.Clear();clients.Items.Clear();direct.Items.Clear();totals.Text="";}
            if(ready&&!readyBefore){
                double sec=Math.Max(0.1,(DateTime.UtcNow-gateway.StartedAtUtc).TotalSeconds);
                string port=fields.ContainsKey("server.port")?fields["server.port"].Text.Trim():"24680";
                string extra=signal.Checked?("；房间码直连本机可用 ws://127.0.0.1:"+port):"";
                Message(String.Format("服务已就绪（耗时 {0:F1} 秒），正在监听端口 {1}{2}",sec,port,extra));
                tabs.SelectedTab=online;RefreshOnline();
            } else if(!running&&runningBefore){
                if(readyBefore||stopWanted) Message("服务端已正常停止。");
                else Message("服务端启动失败并已退出（退出码 "+(gateway.ExitCode.HasValue?gateway.ExitCode.Value.ToString():"未知")+"），请点「运行日志」查看原因。");
            }
            readyBefore=ready;runningBefore=running;
        }
        void Message(string text){report.Text=text;}
        bool Confirm(string t){return MessageBox.Show(this,t,"确认管理操作",MessageBoxButtons.YesNo,MessageBoxIcon.Question,MessageBoxDefaultButton.Button2)==DialogResult.Yes;}
        void RoomCommand(string verb,bool sensitive){if(rooms.SelectedItems.Count==0)throw new InvalidOperationException("请先选择房间");string id=rooms.SelectedItems[0].SubItems[1].Text;Guid g;if(!Guid.TryParseExact(id,"N",out g))throw new InvalidDataException("房间 ID 无效");if(!sensitive||Confirm("正常关闭所选房间 "+rooms.SelectedItems[0].Text+"？"))Run("room "+id+" "+verb);}
        async void Run(string cmd){if(busy)return;busy=true;try{var reply=await gateway.Request(cmd);Message(json.Serialize(reply));}catch(Exception e){Message(e.Message);}finally{busy=false;UpdateState();}}
        async void RefreshOnline(){
            if(busy||!gateway.Ready)return;busy=true;
            try{
                var rr=await gateway.Request("rooms");var cc=await gateway.Request("list");var relay=await gateway.Request("relay status");
                Fill(rooms,rr,new[]{"name","id","ready"},1);Fill(clients,cc,new[]{"connection","room","attached"},0);
                var r=(Dictionary<string,object>)relay["result"];direct.BeginUpdate();
                try{direct.Items.Clear();foreach(Dictionary<string,object> item in (IEnumerable)r["registrations"]){
                    string code=Convert.ToString(item["code"]).ToUpperInvariant();if(code.Length==8)code=code.Insert(4,"-");
                    bool active=item["expires_in_msec"]!=null && Convert.ToInt64(item["expires_in_msec"])>0;
                    direct.Items.Add(new ListViewItem(new[]{code,Convert.ToString(item["pending_handshakes"]),Convert.ToString(item["answered_handshakes"]),active?"可加入":"已过期"}));
                }}finally{direct.EndUpdate();}
                totals.Text="直连房间："+direct.Items.Count+"　专服房间："+rooms.Items.Count+"　专服连接："+clients.Items.Count;
            }catch(Exception e){totals.Text="刷新失败，上方为上次结果："+e.Message;}finally{busy=false;nextRefresh=DateTime.UtcNow.AddSeconds(3);}
        }
        static void Fill(ListView list,Dictionary<string,object> reply,string[] keys,int identity){
            string selected=list.SelectedItems.Count==1?list.SelectedItems[0].SubItems[identity].Text:null;
            list.BeginUpdate();try{list.Items.Clear();foreach(Dictionary<string,object> row in (IEnumerable)reply["result"]){var cols=new string[keys.Length];for(int i=0;i<cols.Length;i++)cols[i]=row.ContainsKey(keys[i])?Convert.ToString(row[keys[i]]):"";var item=list.Items.Add(new ListViewItem(cols));item.Selected=cols[identity]==selected;}}finally{list.EndUpdate();}
        }
    }
}
