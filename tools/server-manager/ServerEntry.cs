using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

namespace FateServerManager {
    internal static class ServerEntry {
        internal static string Engine(string home) {
            // Keep the Godot basename and directory: worker launches, PCK and data paths depend on them.
            string path = Path.Combine(home, "FateServer.bin");
            if (!File.Exists(path)) throw new FileNotFoundException("服务内核缺失，请完整解压一体版服务端。", path);
            return path;
        }

        // ProcessStartInfo on .NET Framework takes a command line, not an argv array.
        static string Quote(string value) {
            var text = new StringBuilder("\""); int slashes = 0;
            foreach (char c in value) {
                if (c == '\\') { slashes++; continue; }
                text.Append('\\', c == '"' ? slashes * 2 + 1 : slashes);
                text.Append(c); slashes = 0;
            }
            return text.Append('\\', slashes * 2).Append('"').ToString();
        }

        [DllImport("kernel32.dll")] static extern bool AttachConsole(uint pid);
        [STAThread] static int Main(string[] args) {
            string home = AppDomain.CurrentDomain.BaseDirectory;
#if CONSOLE_ENTRY
            if (args.Length == 0) args = new string[] { "--headless" };
#else
            if (args.Length == 0) {
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new ManagerWindow(home));
                return 0;
            }
            AttachConsole(UInt32.MaxValue);
#endif
            try {
                var start = new ProcessStartInfo(Engine(home), String.Join(" ", Array.ConvertAll(args, Quote))) { UseShellExecute = false };
                // Console control events also reach the child. Let it finish its own shutdown.
                Console.CancelKeyPress += delegate(object sender, ConsoleCancelEventArgs e) { e.Cancel = true; };
                using (var child = Process.Start(start)) { child.WaitForExit(); return child.ExitCode; }
            } catch (Exception e) { Console.Error.WriteLine(e.Message); return 2; }
        }
    }
}
