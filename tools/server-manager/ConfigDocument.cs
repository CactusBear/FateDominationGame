using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace FateServerManager {
    // Only edit existing, unambiguous scalar fields. Leave other ConfigFile values,
    // section order, comments and whitespace intact for Godot's own loader.
    internal sealed class ConfigDocument {
        readonly string original;
        readonly string newline;
        readonly string[] lines;
        readonly Dictionary<string, int> positions = new Dictionary<string, int>(StringComparer.Ordinal);
        static readonly Regex Header = new Regex(@"^\s*\[([A-Za-z0-9_]+)\]\s*(?:;.*)?$");
        static readonly Regex Entry = new Regex(@"^(\s*([A-Za-z0-9_]+)\s*=\s*)(.*)$");
        public ConfigDocument(string text) {
            original = text;
            newline = text.Contains("\r\n") ? "\r\n" : "\n";
            lines = text.Replace("\r\n", "\n").Split('\n');
            string section = "";
            for (int i = 0; i < lines.Length; i++) {
                Match m = Header.Match(lines[i]);
                if (m.Success) { section = m.Groups[1].Value; continue; }
                m = Entry.Match(lines[i]);
                if (!m.Success) continue;
                string key = section + "." + m.Groups[2].Value;
                if (positions.ContainsKey(key)) throw new InvalidDataException("重复配置：" + key);
                positions.Add(key, i);
            }
        }
        static int Comment(string value) {
            bool quoted = false, escape = false;
            for (int i = 0; i < value.Length; i++) {
                char c = value[i];
                if (escape) { escape = false; continue; }
                if (quoted && c == '\\') { escape = true; continue; }
                if (c == '"') quoted = !quoted;
                if (!quoted && c == ';') return i;
            }
            return value.Length;
        }
        int Position(string key) {
            int i;
            if (!positions.TryGetValue(key, out i)) throw new InvalidDataException("配置缺少 " + key + "，请与随包模板核对；原文件未覆盖。");
            return i;
        }
        public string Get(string key) {
            string v = Entry.Match(lines[Position(key)]).Groups[3].Value;
            return v.Substring(0, Comment(v)).Trim();
        }
        public void Set(string key, string literal) {
            if (literal.IndexOfAny(new char[] {'\r','\n','\0'}) >= 0) throw new ArgumentException("配置值不可换行");
            int i = Position(key);
            Match m = Entry.Match(lines[i]);
            string v = m.Groups[3].Value;
            int end = v.Substring(0, Comment(v)).TrimEnd().Length;
            lines[i] = m.Groups[1].Value + literal + v.Substring(end);
        }
        public string Render() { return String.Join(newline, lines); }
        public void Save(string path) {
            if (File.ReadAllText(path) != original) throw new IOException("配置已被其他程序修改，请重新载入。");
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllText(temp, Render(), new UTF8Encoding(false));
                File.Replace(temp, path, path + ".bak", true);
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
