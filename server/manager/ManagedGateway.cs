using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Collections.Generic;

namespace FateServerManager {
    internal sealed class ManagedGateway {
        readonly string home;
        readonly JavaScriptSerializer json = new JavaScriptSerializer();
        string control, instance, runDir;
        Process process;
        public ManagedGateway(string home) { this.home = home; }
        public bool Running { get { return process != null && !process.HasExited; } }
        public bool Ready { get { return Running && !String.IsNullOrEmpty(instance); } }
        public int? ExitCode { get { return process != null && process.HasExited ? (int?)process.ExitCode : null; } }
        public DateTime StartedAtUtc { get; private set; }
        public string LogPath { get { return Path.Combine(runDir ?? home,"gateway.log"); } }
        public string RunDirectory { get { return runDir; } }
        public void Start(ConfigDocument config) {
            if (Running) throw new InvalidOperationException("服务端正在运行");
            string exe = ServerEntry.Engine(home);
            string id = Guid.NewGuid().ToString("N");
            runDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"FateDomination","manager",id);
            control = Path.Combine(runDir,"control");
            Directory.CreateDirectory(control);
            var launch = new ConfigDocument(config.Render());
            // The server is given a fresh control directory in this Windows user's profile;
            // do not activate an old administrator's shared command directory by accident.
            launch.Set("server.console_dir", json.Serialize(control.Replace('\\','/')));
            string path = Path.Combine(runDir,"launch.cfg");
            File.WriteAllText(path,launch.Render(),new UTF8Encoding(false));
            instance = null;
            StartedAtUtc = DateTime.UtcNow;
            if (process != null) process.Dispose();
            process = Process.Start(new ProcessStartInfo(exe,"--headless --log-file \"" + LogPath + "\" -- --server-gateway --config \"" + path + "\"") { WorkingDirectory=home,UseShellExecute=false,CreateNoWindow=true });
        }
        public void Observe() {
            if (!Running || Ready) return;
            string file = Path.Combine(control,"control.json");
            if (!File.Exists(file)) return;
            var state = json.Deserialize<Dictionary<string,object>>(File.ReadAllText(file));
            if (Convert.ToInt32(state["pid"]) != process.Id) throw new InvalidDataException("控制目录与启动进程不匹配");
            string value = state["instance"] as string;
            Guid guid;
            if (!Guid.TryParseExact(value,"N",out guid)) throw new InvalidDataException("控制实例回执无效");
            instance = value;
        }
        public async Task<Dictionary<string,object>> Request(string command) {
            if (!Ready) throw new InvalidOperationException("本机服务端尚未就绪");
            var owner = process;
            string id = Guid.NewGuid().ToString("N"), root = control;
            string file = Path.Combine(root,id), reply = file+".response.json";
            File.WriteAllText(file+".tmp",json.Serialize(new { instance=instance,command=command }),new UTF8Encoding(false));
            File.Move(file+".tmp",file+".request.json");
            var timer = Stopwatch.StartNew();
            while (!File.Exists(reply)) {
                if (owner != process || timer.ElapsedMilliseconds > 12000 || owner.HasExited) throw new IOException("没有取得命令回执；请查看日志，不要自动重复提交。");
                await Task.Delay(80);
            }
            var response = json.Deserialize<Dictionary<string,object>>(File.ReadAllText(reply));
            File.Delete(reply);
            if (!Object.Equals(response["ok"],true)) throw new InvalidOperationException(response.ContainsKey("error") ? Convert.ToString(response["error"]) : "服务端拒绝命令");
            return response;
        }
    }
}
