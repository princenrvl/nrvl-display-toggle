// Everything that needs no Windows call: settings, shortcuts, links, update check. Also compiled into tests/.
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Text.RegularExpressions;

namespace NRVL.DisplayToggle
{
    public class DisplayMonitor
    {
        public string Key;      // the monitor's device path: the same after a restart
        public string Name;
        public bool IsOn;
        public string GdiName;  // \\.\DISPLAY1 while on, otherwise null

        /// <summary>The monitor a name from a link or the command line means: an exact name first, then a unique part of one.</summary>
        public static DisplayMonitor Find(string query, IEnumerable<DisplayMonitor> monitors)
        {
            var exact = monitors.FirstOrDefault(m => m.Name.Equals(query, StringComparison.OrdinalIgnoreCase));
            if (exact != null) return exact;
            var partial = monitors.Where(m => m.Name.IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0).ToList();
            return partial.Count == 1 ? partial[0] : null;
        }
    }

    public class Shortcut
    {
        public const int Alt = 1, Ctrl = 2, Shift = 4, Win = 8; // RegisterHotKey's own values
        public int Modifiers { get; set; }
        public int Key { get; set; } // virtual-key code

        public Shortcut() { }
        public Shortcut(int key, bool shift = false) { Key = key; Modifiers = Ctrl | Alt | (shift ? Shift : Win); } // all four together is Windows' own Office key

        public bool Same(Shortcut other) => other != null && other.Key == Key && other.Modifiers == Modifiers;

        static readonly Dictionary<int, string> names = new Dictionary<int, string>
        {
            [0x08] = "Backspace", [0x09] = "Tab", [0x0D] = "Enter", [0x20] = "Space", [0x21] = "PgUp", [0x22] = "PgDn", [0x23] = "End",
            [0x24] = "Home", [0x25] = "←", [0x26] = "↑", [0x27] = "→", [0x28] = "↓", [0x2D] = "Ins",
            [0xBA] = ";", [0xBB] = "=", [0xBC] = ",", [0xBD] = "-", [0xBE] = ".", [0xBF] = "/", [0xC0] = "`", [0xDB] = "[", [0xDC] = "\\", [0xDD] = "]", [0xDE] = "'",
        };

        public override string ToString()
        {
            var text = (Modifiers & Ctrl) != 0 ? "Ctrl+" : "";
            if ((Modifiers & Alt) != 0) text += "Alt+";
            if ((Modifiers & Shift) != 0) text += "Shift+";
            if ((Modifiers & Win) != 0) text += "Win+";
            if (Key >= '0' && Key <= '9' || Key >= 'A' && Key <= 'Z') return text + (char)Key;
            if (Key >= 0x60 && Key <= 0x69) return text + "Num " + (Key - 0x60);
            if (Key >= 0x70 && Key <= 0x87) return text + "F" + (Key - 0x6F);
            return text + (names.TryGetValue(Key, out var name) ? name : "Key " + Key);
        }
    }

    public enum Power { Leave, On, Off, HandOff }

    public class SceneState
    {
        public Power Power { get; set; }
        public int? Brightness { get; set; } // percent; null leaves it
    }

    public class Scene
    {
        public string Id { get; set; } = Guid.NewGuid().ToString();
        public string Name { get; set; } = "";
        public Dictionary<string, SceneState> Monitors { get; set; } = new Dictionary<string, SceneState>();
    }

    public class Settings
    {
        /// <summary>Action → shortcut. Actions: toggle:&lt;monitor&gt;, handoff:&lt;monitor&gt;, brightness.up/down, volume.up/down, mute, allon, scene:&lt;id&gt;.</summary>
        public Dictionary<string, Shortcut> Shortcuts { get; set; } = new Dictionary<string, Shortcut>();
        /// <summary>Monitor → the input (VCP 0x60 value) the other computer is on.</summary>
        public Dictionary<string, int> OtherInput { get; set; } = new Dictionary<string, int>();
        /// <summary>Monitor → the input this PC is on, learned while the monitor shows it.</summary>
        public Dictionary<string, int> PcInput { get; set; } = new Dictionary<string, int>();
        public List<Scene> Scenes { get; set; } = new List<Scene>();
        public bool RestoreWindows { get; set; }
        /// <summary>Monitors (and "global") that already got default shortcuts, so a cleared one stays cleared.</summary>
        public List<string> Seeded { get; set; } = new List<string>();
        /// <summary>Monitors switched to the other computer, so bringing them back also switches the input back.</summary>
        public List<string> HandedOff { get; set; } = new List<string>();
        public string NotifiedVersion { get; set; }

        /// <summary>Gives new monitors and first-time users their default shortcuts. True when something was added.</summary>
        public bool Seed(IEnumerable<DisplayMonitor> monitors)
        {
            var changed = false;
            bool Taken(Shortcut s) => Shortcuts.Values.Any(s.Same);
            if (!Seeded.Contains("global"))
            {
                Seeded.Add("global");
                changed = true;
                var defaults = new Dictionary<string, Shortcut>
                {
                    ["brightness.up"] = new Shortcut(0x26), ["brightness.down"] = new Shortcut(0x28),
                    ["volume.up"] = new Shortcut(0xBB), ["volume.down"] = new Shortcut(0xBD), ["mute"] = new Shortcut('0'),
                };
                foreach (var pair in defaults) if (!Taken(pair.Value)) Shortcuts[pair.Key] = pair.Value;
            }
            foreach (var monitor in monitors.Where(m => !Seeded.Contains(m.Key)).ToList())
            {
                Seeded.Add(monitor.Key);
                changed = true;
                // The first free digit; Shift on the same digit hands off.
                var digit = Enumerable.Range('1', 9).FirstOrDefault(d => !Taken(new Shortcut(d)));
                if (digit == 0) continue;
                Shortcuts["toggle:" + monitor.Key] = new Shortcut(digit);
                if (!Taken(new Shortcut(digit, true))) Shortcuts["handoff:" + monitor.Key] = new Shortcut(digit, true);
            }
            return changed;
        }
    }

    public static class Json
    {
        static readonly DataContractJsonSerializerSettings options = new DataContractJsonSerializerSettings { UseSimpleDictionaryFormat = true };

        public static byte[] Write<T>(T value)
        {
            using (var stream = new MemoryStream())
            {
                new DataContractJsonSerializer(typeof(T), options).WriteObject(stream, value);
                return stream.ToArray();
            }
        }

        public static T Read<T>(byte[] data)
        {
            using (var stream = new MemoryStream(data)) return (T)new DataContractJsonSerializer(typeof(T), options).ReadObject(stream);
        }
    }

    /// <summary>nrvl-display://&lt;action&gt;?monitor=&lt;name&gt;&amp;value=&lt;n&gt;, the same links as on the Mac.</summary>
    public class Command
    {
        public string Action, Monitor, Scene;
        public int Value;       // a percentage
        public bool Relative;   // "+10" and "-10" adjust the current level

        public static Command Parse(string link)
        {
            if (!Uri.TryCreate(link, UriKind.Absolute, out var url) || url.Scheme != "nrvl-display") return null;
            var query = new Dictionary<string, string>();
            foreach (var part in url.Query.TrimStart('?').Split('&'))
            {
                var at = part.IndexOf('=');
                if (at > 0 && at < part.Length - 1) query[part.Substring(0, at)] = Uri.UnescapeDataString(part.Substring(at + 1));
            }
            query.TryGetValue("monitor", out var monitor);
            var command = new Command { Action = url.Host.ToLowerInvariant(), Monitor = monitor };
            switch (command.Action)
            {
                case "toggle": case "on": case "off": case "handoff":
                    return monitor == null ? null : command;
                case "brightness": case "volume":
                    if (!query.TryGetValue("value", out var raw)) return null;
                    command.Relative = raw[0] == '+' || raw[0] == '-';
                    if (!int.TryParse(raw, out command.Value)) return null;
                    return command.Value >= -100 && command.Value <= 100 ? command : null;
                case "scene":
                    return query.TryGetValue("name", out command.Scene) ? command : null;
                case "mute": case "all-on":
                    return command;
                default:
                    return null;
            }
        }

        /// <summary>Turns command-line words into a link, e.g. "toggle dell" or "brightness dell +10".</summary>
        public static string Link(string[] words)
        {
            if (words[0].StartsWith("nrvl-display:", StringComparison.OrdinalIgnoreCase)) return words[0];
            var action = words[0].ToLowerInvariant();
            var rest = words.Skip(1).ToList();
            var query = "";
            if ((action == "brightness" || action == "volume") && rest.Count > 0)
            {
                query = "value=" + Uri.EscapeDataString(rest.Last()); // the value is last; a monitor before it is optional
                rest.RemoveAt(rest.Count - 1);
            }
            if (rest.Count > 0)
                query += (query == "" ? "" : "&") + (action == "scene" ? "name=" : "monitor=") + Uri.EscapeDataString(string.Join(" ", rest));
            return "nrvl-display://" + action + (query == "" ? "" : "?" + query);
        }
    }

    public class Update
    {
        public string Version, Notes, Page, Download, Sha256;

        public class Release
        {
            public class Asset { public string name { get; set; } public string digest { get; set; } public string browser_download_url { get; set; } }
            public string tag_name { get; set; }
            public string body { get; set; }
            public string html_url { get; set; }
            public List<Asset> assets { get; set; }
        }

        /// <summary>The update a GitHub "latest release" reply offers, or null when it isn't newer or has no Windows download.</summary>
        public static Update In(byte[] reply, string current)
        {
            var release = Json.Read<Release>(reply);
            var version = (release.tag_name ?? "").TrimStart('v');
            if (!System.Version.TryParse(version, out var offered) || offered <= System.Version.Parse(current)) return null;
            var asset = release.assets?.FirstOrDefault(a => a.name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase));
            if (asset?.digest == null || !asset.digest.StartsWith("sha256:")) return null;
            return new Update
            {
                Version = version, Notes = Plain(release.body ?? ""), Page = release.html_url,
                Download = asset.browser_download_url, Sha256 = asset.digest.Substring("sha256:".Length),
            };
        }

        /// <summary>Release notes without Markdown marks, up to the manual install steps.</summary>
        static string Plain(string markdown)
        {
            var text = Regex.Split(markdown.Replace("\r", ""), @"\*\*Install")[0];
            text = Regex.Replace(text, @"^[-*] ", "• ", RegexOptions.Multiline);
            text = Regex.Replace(text, @"^#+ ", "", RegexOptions.Multiline);
            text = Regex.Replace(text, @"\[([^\]]*)\]\([^)]*\)", "$1");
            return text.Replace("**", "").Replace("`", "").Trim().Replace("\n", Environment.NewLine);
        }
    }

    public static class SelfTest
    {
        public static void Run()
        {
            void Check(bool ok, string what) { if (!ok) throw new Exception("self-test failed: " + what); }

            Check(Command.Parse("nrvl-display://toggle?monitor=dell") is Command toggle && toggle.Action == "toggle" && toggle.Monitor == "dell", "toggle link");
            Check(Command.Parse("nrvl-display://volume?value=+10") is Command volume && volume.Relative && volume.Value == 10, "relative link");
            Check(Command.Parse("nrvl-display://brightness?value=150") == null && Command.Parse("nrvl-display://toggle") == null, "bad links");
            Check(Command.Parse("https://toggle?monitor=dell") == null && Command.Parse("nonsense") == null, "other schemes");
            Check(Command.Parse(Command.Link(new[] { "brightness", "DELL", "U2723QE", "-10" })) is Command level
                  && level.Monitor == "DELL U2723QE" && level.Value == -10 && level.Relative, "command-line round trip");
            Check(Command.Parse(Command.Link(new[] { "scene", "PC", "mode" }))?.Scene == "PC mode", "command-line scene");

            var a = new DisplayMonitor { Key = "a", Name = "BenQ PD2730S" };
            var b = new DisplayMonitor { Key = "b", Name = "DELL U2723QE" };
            Check(DisplayMonitor.Find("dell", new[] { a, b }) == b && DisplayMonitor.Find("e", new[] { a, b }) == null, "unique partial names only");

            var settings = new Settings();
            Check(settings.Seed(new[] { a, b }) && settings.Shortcuts["toggle:a"].ToString() == "Ctrl+Alt+Win+1"
                  && settings.Shortcuts["handoff:b"].ToString() == "Ctrl+Alt+Shift+2", "monitor defaults");
            settings.Shortcuts.Remove("toggle:a");
            Check(!settings.Seed(new[] { a, b }) && !settings.Shortcuts.ContainsKey("toggle:a"), "a cleared shortcut stays cleared");
            settings.Scenes.Add(new Scene { Name = "PC", Monitors = { ["a"] = new SceneState { Power = Power.HandOff, Brightness = 40 } } });
            var saved = Json.Read<Settings>(Json.Write(settings));
            Check(saved.Scenes[0].Monitors["a"].Power == Power.HandOff && saved.Scenes[0].Monitors["a"].Brightness == 40
                  && saved.Shortcuts["toggle:b"].Same(settings.Shortcuts["toggle:b"]), "settings survive saving");
            Check(Json.Read<Settings>(Encoding.UTF8.GetBytes("{}")).Scenes != null, "settings from an older version get defaults");

            const string reply = "{\"tag_name\":\"v1.10.0\",\"html_url\":\"p\",\"body\":\"- **New** [things](u)\\n\\n**Install:** steps\",\"assets\":["
                + "{\"name\":\"a.dmg\",\"digest\":\"sha256:00\",\"browser_download_url\":\"m\"},{\"name\":\"a.exe\",\"digest\":\"sha256:ab\",\"browser_download_url\":\"w\"}]}";
            var update = Update.In(Encoding.UTF8.GetBytes(reply), "1.9.0");
            Check(update?.Version == "1.10.0" && update.Download == "w" && update.Sha256 == "ab" && update.Notes == "• New things", "update found");
            Check(Update.In(Encoding.UTF8.GetBytes(reply), "1.10.0") == null, "same version isn't an update");
            Check(Update.In(Encoding.UTF8.GetBytes(reply.Replace("a.exe", "b.dmg")), "1.0.0") == null, "a release without a Windows download isn't offered");

            DisplayConfig.SelfTest(Check);
        }
    }
}
