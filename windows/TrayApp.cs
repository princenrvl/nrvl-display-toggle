// The tray icon, its menu, and every action the menu, shortcuts and links can run.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

namespace NRVL.DisplayToggle
{
    public class TrayApp : ApplicationContext
    {
        static readonly string settingsFile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NRVL Display Toggle", "settings.json");
        public static readonly Icon AppIcon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);

        public readonly NotifyIcon Tray = new NotifyIcon();
        public readonly Hud Hud = new Hud();
        public readonly MessageWindow Messages = new MessageWindow();
        public readonly Settings Settings;
        public List<DisplayMonitor> Monitors = new List<DisplayMonitor>();
        /// <summary>Actions whose shortcut another program already owns.</summary>
        public List<string> TakenShortcuts = new List<string>();

        readonly WindowKeeper windows = new WindowKeeper();
        readonly ContextMenuStrip menu = new ContextMenuStrip();
        readonly Dictionary<string, Level> levels = new Dictionary<string, Level>(); // "<monitor>|<control>" → last reading
        readonly HashSet<string> noDdc = new HashSet<string>();
        readonly Updater updater;
        DateTime lastPowerChange;
        SettingsForm settingsForm;

        public TrayApp(string link)
        {
            Settings = Load();
            Application.ThreadException += (s, e) => Alert("Something went wrong", e.Exception.Message);
            _ = Hud.Handle; // created now, so the first badge appears at once
            Tray.Text = "NRVL Display Toggle";
            Tray.ContextMenuStrip = menu;
            menu.Opening += (s, e) => { e.Cancel = false; OpenMenu(); };
            menu.Opened += (s, e) => KeepOnScreen();
            // A left click opens the menu too; Windows Forms only does it for the right button.
            Tray.MouseUp += (s, e) =>
            {
                if (e.Button == MouseButtons.Left) typeof(NotifyIcon).GetMethod("ShowContextMenu", BindingFlags.Instance | BindingFlags.NonPublic)?.Invoke(Tray, null);
            };
            Messages.Pressed += Perform;
            Messages.LinkReceived += Run;
            Messages.DisplaysChanged += () => { noDdc.Clear(); Refresh(); };
            Messages.CloseRequested += Quit;
            Installer.Register();
            Refresh();
            RegisterShortcuts();
            Tray.Visible = true;
            updater = new Updater(this);
            Build(); // Windows Forms places the menu by its size before Opening fills it, so it must not start out empty
            if (link != null) Run(link);
        }

        static Settings Load()
        {
            try { return Json.Read<Settings>(File.ReadAllBytes(settingsFile)); }
            catch (Exception error) when (error is FileNotFoundException || error is DirectoryNotFoundException) { return new Settings(); }
            catch (Exception)
            {
                File.Copy(settingsFile, settingsFile + ".damaged", true); // kept, because the next save replaces the original
                return new Settings();
            }
        }

        public void Save()
        {
            Directory.CreateDirectory(Path.GetDirectoryName(settingsFile));
            File.WriteAllBytes(settingsFile + ".new", Json.Write(Settings));
            // Swapped in whole, so a crash never leaves half a file.
            if (File.Exists(settingsFile)) File.Replace(settingsFile + ".new", settingsFile, null); else File.Move(settingsFile + ".new", settingsFile);
        }

        public void Refresh()
        {
            Monitors = DisplayConfig.Monitors();
            if (Settings.Seed(Monitors)) { Save(); RegisterShortcuts(); }
            var old = Tray.Icon;
            Tray.Icon = TrayIcon(Monitors.All(m => m.IsOn));
            if (old != null) DestroyIcon(old.Handle);
        }

        [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr icon);

        /// <summary>One screen while a monitor is handed off, two when all are on, in the taskbar's own text colour.</summary>
        static Icon TrayIcon(bool allOn)
        {
            using (var theme = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
            using (var image = new Bitmap(32, 32))
            using (var g = Graphics.FromImage(image))
            {
                var color = (theme?.GetValue("SystemUsesLightTheme") as int?) == 1 ? Color.Black : Color.White;
                using (var brush = new SolidBrush(color))
                {
                    void Screen(int x, int y, int w, int h)
                    {
                        g.FillRectangle(brush, x, y, w, h);
                        g.FillRectangle(brush, x + w / 2 - 2, y + h, 4, 3);
                        g.FillRectangle(brush, x + w / 2 - 5, y + h + 3, 10, 2);
                    }
                    if (allOn)
                    {
                        Screen(0, 4, 21, 15);
                        g.CompositingMode = System.Drawing.Drawing2D.CompositingMode.SourceCopy;
                        g.FillRectangle(Brushes.Transparent, 14, 11, 18, 14);
                        Screen(16, 13, 16, 10);
                    }
                    else Screen(3, 5, 26, 18);
                }
                return Icon.FromHandle(image.GetHicon());
            }
        }

        public void RegisterShortcuts()
        {
            // Shortcuts of removed scenes are dropped; monitor shortcuts stay, so they work when it is plugged in again.
            TakenShortcuts = Messages.Register(Settings.Shortcuts.Where(s => !s.Key.StartsWith("scene:") || Settings.Scenes.Any(x => "scene:" + x.Id == s.Key)));
        }

        public void Quit()
        {
            Tray.Visible = false;
            ExitThread();
        }

        public void Alert(string title, string message) =>
            MessageBox.Show(message, title, MessageBoxButtons.OK, MessageBoxIcon.Information);

        // Actions

        async void Perform(string action)
        {
            var parts = action.Split(new[] { ':' }, 2);
            var monitor = parts.Length > 1 ? Monitors.FirstOrDefault(m => m.Key == parts[1]) : null;
            switch (parts[0])
            {
                case "toggle": if (monitor != null) Toggle(monitor); break;
                case "handoff": if (monitor != null) await HandOff(monitor); break;
                case "brightness.up": await Step(Ddc.Brightness, +1); break;
                case "brightness.down": await Step(Ddc.Brightness, -1); break;
                case "volume.up": await Step(Ddc.Volume, +1); break;
                case "volume.down": await Step(Ddc.Volume, -1); break;
                case "mute": await ToggleMute(UnderPointer()); break;
                case "allon": TurnAllOn(); break;
                case "scene": var scene = Settings.Scenes.FirstOrDefault(s => s.Id == parts[1]); if (scene != null) await Apply(scene); break;
            }
        }

        /// <summary>A second power change within a second is an impatient repeat, so it's dropped.</summary>
        bool Debounced()
        {
            if ((DateTime.UtcNow - lastPowerChange).TotalSeconds < 1) return false;
            lastPowerChange = DateTime.UtcNow;
            return true;
        }

        void Toggle(DisplayMonitor monitor)
        {
            if (!Debounced()) return;
            if (monitor.IsOn) TurnOff(monitor); else TurnOn(monitor);
            lastPowerChange = DateTime.UtcNow; // the change itself can take a second or two
        }

        /// <summary>Counts every screen, a laptop's own included: with nothing left on you could not see to turn one back.</summary>
        bool CanTurnOff(DisplayMonitor monitor)
        {
            if (DisplayConfig.ActiveCount() > 1) return true;
            Alert($"{monitor.Name} is the only screen on", "Turning it off would leave you with no screen. Turn another monitor on first.");
            return false;
        }

        void TurnOff(DisplayMonitor monitor, bool remember = true, string detail = "Handed off")
        {
            if (!monitor.IsOn || !CanTurnOff(monitor)) return;
            if (remember && Settings.RestoreWindows) windows.Remember(monitor);
            try { DisplayConfig.Detach(monitor.Key); }
            catch (Exception error) { Alert("Couldn't turn off " + monitor.Name, error.Message); return; }
            Refresh();
            Hud.Show(Hud.Switch, monitor.Name, detail);
        }

        bool TurnOn(DisplayMonitor monitor)
        {
            if (monitor.IsOn) return true;
            try { DisplayConfig.Attach(monitor.Key); }
            catch (Exception error) { Alert("Couldn't turn on " + monitor.Name, error.Message); return false; }
            Refresh();
            Hud.Show(Hud.Monitor, monitor.Name, "Back on this PC");
            Settled(monitor.Key);
            return true;
        }

        /// <summary>Finishes a return once Windows has arranged the screens.</summary>
        async void Settled(string key)
        {
            await Task.Delay(1000);
            var monitor = Monitors.FirstOrDefault(m => m.Key == key && m.IsOn);
            if (monitor == null) return;
            // Best effort: many monitors ignore input changes from an input they aren't showing.
            if (Settings.HandedOff.Remove(key))
            {
                Save();
                if (Settings.PcInput.TryGetValue(key, out var input)) await Ddc.Write(monitor.GdiName, Ddc.Input, input);
            }
            if (Settings.RestoreWindows) windows.Restore(key);
        }

        /// <summary>Switches the monitor to the other computer's input, then detaches it from this PC.</summary>
        async Task HandOff(DisplayMonitor monitor, bool isScene = false)
        {
            if (!isScene && !Debounced() || !monitor.IsOn) return;
            if (!Settings.OtherInput.TryGetValue(monitor.Key, out var input))
            {
                Alert("Choose the other computer's input", $"Hand Off needs to know which input of {monitor.Name} your other computer is plugged into. Pick it in Settings › Monitors.");
                OpenSettings();
                return;
            }
            if (!CanTurnOff(monitor)) return;
            var current = await Ddc.Read(monitor.GdiName, Ddc.Input);
            if (current == null)
            {
                Alert(monitor.Name + " isn't answering", "It didn't respond to display control (DDC/CI), so its input can't be switched. Check that DDC/CI is on in the monitor's own menu, then try again. Plain on/off still works.");
                return;
            }
            // While the monitor shows this PC, its current input is the PC's. Only the low byte is the input: a Dell U2723QE repeats it in the high byte.
            if ((current.Current & 0xFF) != input) Settings.PcInput[monitor.Key] = current.Current & 0xFF;
            // Remembered now: once the input switches, Windows may treat the monitor as unplugged and move its windows.
            if (Settings.RestoreWindows) windows.Remember(monitor);
            if (!await Ddc.Write(monitor.GdiName, Ddc.Input, input))
            {
                Alert("Couldn't switch " + monitor.Name, "The monitor didn't accept the input change.");
                return;
            }
            if (!Settings.HandedOff.Contains(monitor.Key)) Settings.HandedOff.Add(monitor.Key);
            Save();
            Refresh();
            var detail = "Switched to " + Ddc.InputName(input);
            var now = Monitors.FirstOrDefault(m => m.Key == monitor.Key);
            if (now != null && now.IsOn) TurnOff(now, false, detail); else Hud.Show(Hud.Switch, monitor.Name, detail); // already gone: nothing left to detach
        }

        void TurnAllOn()
        {
            foreach (var monitor in Monitors.Where(m => !m.IsOn).ToList()) TurnOn(monitor);
        }

        DisplayMonitor UnderPointer()
        {
            var screen = Ddc.Screens().Find(s => s.Bounds.Contains(Cursor.Position)).GdiName;
            var monitor = Monitors.FirstOrDefault(m => m.IsOn && m.GdiName == screen);
            if (monitor == null) Hud.Show(Hud.Question, "Point at a monitor", "Levels follow the pointer");
            return monitor;
        }

        static string Slot(DisplayMonitor monitor, byte control) => monitor.Key + "|" + control;

        /// <summary>A level, from memory when possible; says so on screen when the monitor can't.</summary>
        async Task<Level> LevelOf(DisplayMonitor monitor, byte control)
        {
            if (levels.TryGetValue(Slot(monitor, control), out var known)) return known;
            var level = await Ddc.Read(monitor.GdiName, control);
            if (level != null && level.Max > 0) return levels[Slot(monitor, control)] = level;
            Hud.Show(Hud.Warning, monitor.Name, control == Ddc.Volume ? "Has no volume control" : "Doesn't answer display control", null, monitor.GdiName);
            return null;
        }

        /// <summary>Steps a level on the monitor under the pointer: 16 steps from empty to full.</summary>
        async Task Step(byte control, int direction)
        {
            var monitor = UnderPointer();
            var level = monitor == null ? null : await LevelOf(monitor, control);
            if (level != null) SetLevel(monitor, control, level.Current + direction * Math.Max(1, level.Max / 16), level.Max);
        }

        void SetLevel(DisplayMonitor monitor, byte control, int value, int max, bool badge = true)
        {
            value = Math.Max(0, Math.Min(max, value));
            levels[Slot(monitor, control)] = new Level { Current = value, Max = max };
            _ = Ddc.Write(monitor.GdiName, control, value);
            if (badge) Hud.Show(control == Ddc.Brightness ? Hud.Sun : Hud.Speaker, monitor.Name, control == Ddc.Brightness ? "Brightness" : "Volume", value * 100 / max, monitor.GdiName);
        }

        async Task SetPercent(DisplayMonitor monitor, byte control, int percent, bool relative = false, bool badge = true)
        {
            var level = await LevelOf(monitor, control);
            if (level != null) SetLevel(monitor, control, (relative ? level.Current : 0) + percent * level.Max / 100, level.Max, badge);
        }

        async Task ToggleMute(DisplayMonitor monitor)
        {
            if (monitor == null) return;
            var state = await Ddc.Read(monitor.GdiName, Ddc.Mute);
            if (state == null) { Hud.Show(Hud.Muted, monitor.Name, "Mute isn't supported", null, monitor.GdiName); return; }
            var mute = state.Current != 1;
            _ = Ddc.Write(monitor.GdiName, Ddc.Mute, mute ? 1 : 2);
            Hud.Show(mute ? Hud.Muted : Hud.Speaker, monitor.Name, mute ? "Muted" : "Sound on", null, monitor.GdiName);
        }

        async Task Apply(Scene scene)
        {
            if (!Debounced()) return;
            SceneState State(DisplayMonitor m) => scene.Monitors.TryGetValue(m.Key, out var state) ? state : new SceneState();
            // Monitors come on first, and others go off only once they're back, so there is always a screen.
            foreach (var monitor in Monitors.Where(m => !m.IsOn && State(m).Power == Power.On).ToList()) if (!TurnOn(monitor)) return;
            var leaving = Monitors.Where(m => m.IsOn && (State(m).Power == Power.Off || State(m).Power == Power.HandOff)).ToList();
            if (DisplayConfig.ActiveCount() - leaving.Count < 1)
            {
                Alert(scene.Name + " would turn off every screen", "Its monitors were left on. Edit the scene so at least one screen stays on.");
                return;
            }
            foreach (var monitor in Monitors.Where(m => m.IsOn && !leaving.Contains(m) && State(m).Brightness != null).ToList())
                await SetPercent(monitor, Ddc.Brightness, State(monitor).Brightness.Value, badge: false);
            foreach (var key in leaving.Select(m => m.Key))
            {
                // Looked up again each time: turning one off can renumber the others.
                var monitor = Monitors.FirstOrDefault(m => m.Key == key);
                if (monitor == null) continue;
                if (State(monitor).Power == Power.HandOff) await HandOff(monitor, true); else TurnOff(monitor);
            }
            Hud.Show(Hud.Scenes, scene.Name, "Scene applied");
        }

        /// <summary>Runs a link, from the command line, a script or another program.</summary>
        async void Run(string link)
        {
            Refresh();
            var command = Command.Parse(link);
            if (command == null) { Hud.Show(Hud.Question, "Unknown command", link); return; }
            DisplayMonitor monitor = null;
            if (command.Monitor != null && (monitor = DisplayMonitor.Find(command.Monitor, Monitors)) == null) { Hud.Show(Hud.Question, "No monitor called", command.Monitor); return; }
            switch (command.Action)
            {
                case "toggle": Toggle(monitor); break;
                case "on": TurnOn(monitor); break;
                case "off": TurnOff(monitor); break;
                case "handoff": await HandOff(monitor); break;
                case "all-on": TurnAllOn(); break;
                case "mute": await ToggleMute(monitor ?? UnderPointer()); break;
                case "scene":
                    var scene = Settings.Scenes.FirstOrDefault(s => s.Name.Equals(command.Scene, StringComparison.OrdinalIgnoreCase));
                    if (scene == null) Hud.Show(Hud.Question, "No scene called", command.Scene); else await Apply(scene);
                    break;
                default:
                    monitor = monitor ?? UnderPointer();
                    if (monitor != null && monitor.IsOn) await SetPercent(monitor, command.Action == "brightness" ? Ddc.Brightness : Ddc.Volume, command.Value, command.Relative);
                    break;
            }
        }

        // Menu

        async void OpenMenu()
        {
            Refresh();
            Build();
            // Fresh readings for the sliders; the menu is rebuilt in place when a monitor answers for the first time.
            foreach (var monitor in Monitors.Where(m => m.IsOn && !noDdc.Contains(m.Key)).ToList())
            {
                foreach (var control in new[] { Ddc.Brightness, Ddc.Volume })
                {
                    var level = await Ddc.Read(monitor.GdiName, control);
                    if (!menu.Visible) return;
                    if (level != null && level.Max > 0)
                    {
                        var isNew = !levels.ContainsKey(Slot(monitor, control));
                        levels[Slot(monitor, control)] = level;
                        if (isNew) Build();
                        else foreach (var bar in menu.Items.OfType<ToolStripControlHost>().Select(h => h.Control).OfType<TrackBar>().Where(b => b.Name == Slot(monitor, control) && !b.Capture)) bar.Value = Math.Min(bar.Maximum, level.Current);
                    }
                    else if (control == Ddc.Brightness) { noDdc.Add(monitor.Key); break; }
                }
            }
        }

        void Build()
        {
            menu.SuspendLayout();
            foreach (var item in menu.Items.Cast<ToolStripItem>().ToList()) item.Dispose();
            menu.Items.Clear();
            ToolStripMenuItem Item(string text, Action click, string action = null)
            {
                var item = new ToolStripMenuItem(text.Replace("&", "&&"), null, (s, e) => click?.Invoke()) { Enabled = click != null };
                if (action != null && Settings.Shortcuts.TryGetValue(action, out var shortcut)) item.ShortcutKeyDisplayString = shortcut.ToString();
                return item;
            }

            if (Monitors.Count == 0) menu.Items.Add(Item("No external monitors", null));
            foreach (var monitor in Monitors)
            {
                var toggle = Item(monitor.Name, () => Toggle(monitor), "toggle:" + monitor.Key);
                toggle.Checked = monitor.IsOn;
                menu.Items.Add(toggle);
                if (!monitor.IsOn) continue;
                foreach (var control in new[] { Ddc.Brightness, Ddc.Volume })
                    if (levels.TryGetValue(Slot(monitor, control), out var level)) menu.Items.Add(Slider(monitor, control, level));
            }
            menu.Items.Add(new ToolStripSeparator());

            var handOff = Item("Hand Off to Other Computer", () => { });
            foreach (var monitor in Monitors)
            {
                var input = Settings.OtherInput.TryGetValue(monitor.Key, out var code) ? Ddc.InputName(code) : "choose input…";
                handOff.DropDownItems.Add(Item($"{monitor.Name} → {input}", monitor.IsOn ? () => _ = HandOff(monitor) : (Action)null, "handoff:" + monitor.Key));
            }
            handOff.Enabled = Monitors.Count > 0;
            menu.Items.Add(handOff);

            var scenes = Item("Scenes", () => { });
            foreach (var scene in Settings.Scenes) scenes.DropDownItems.Add(Item(scene.Name, () => _ = Apply(scene), "scene:" + scene.Id));
            if (Settings.Scenes.Count > 0) scenes.DropDownItems.Add(new ToolStripSeparator());
            scenes.DropDownItems.Add(Item("Edit Scenes…", OpenSettings));
            menu.Items.Add(scenes);
            menu.Items.Add(Item("Turn All Monitors On", Monitors.Any(m => !m.IsOn) ? TurnAllOn : (Action)null, "allon"));
            menu.Items.Add(new ToolStripSeparator());

            menu.Items.Add(Item("Settings…", OpenSettings));
            var login = Item("Launch at Login", () => Installer.LaunchAtLogin = !Installer.LaunchAtLogin);
            login.Checked = Installer.LaunchAtLogin;
            menu.Items.Add(login);
            menu.Items.Add(updater.Available == null ? Item("Check for Updates…", () => updater.Check(true)) : Item($"Update to {updater.Available.Version}…", updater.Offer));
            menu.Items.Add(Item("About NRVL Display Toggle", ShowAbout));
            menu.Items.Add(Item("Quit NRVL Display Toggle", Quit));
            menu.ResumeLayout();
            if (menu.Visible) KeepOnScreen();
        }

        /// <summary>Sliders that arrive while the menu is open make it taller, which would push its end behind the taskbar.</summary>
        void KeepOnScreen()
        {
            var area = Screen.FromControl(menu).WorkingArea;
            if (menu.Bottom > area.Bottom) menu.Top = Math.Max(area.Top, area.Bottom - menu.Height);
        }

        ToolStripControlHost Slider(DisplayMonitor monitor, byte control, Level level)
        {
            var bar = new TrackBar
            {
                Name = Slot(monitor, control), Maximum = level.Max, Value = Math.Min(level.Max, level.Current), TickStyle = TickStyle.None, AutoSize = false, Size = new Size(200, 26),
                SmallChange = Math.Max(1, level.Max / 16), LargeChange = Math.Max(1, level.Max / 8), BackColor = SystemColors.Menu,
                AccessibleName = $"{monitor.Name} {(control == Ddc.Brightness ? "brightness" : "volume")}",
            };
            bar.Scroll += (s, e) => SetLevel(monitor, control, bar.Value, level.Max, false);
            return new ToolStripControlHost(bar) { AutoSize = false, Size = new Size(200, 26), ToolTipText = control == Ddc.Brightness ? "Brightness" : "Volume" };
        }

        void OpenSettings()
        {
            if (settingsForm == null)
            {
                settingsForm = new SettingsForm(this);
                settingsForm.FormClosed += (s, e) => { settingsForm = null; };
                settingsForm.Show();
            }
            settingsForm.Activate();
        }

        void ShowAbout()
        {
            using (var form = new Form
            {
                Text = "About NRVL Display Toggle", AutoScaleDimensions = new SizeF(96, 96), AutoScaleMode = AutoScaleMode.Dpi, ClientSize = new Size(320, 230), Font = SystemFonts.MessageBoxFont,
                FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false, StartPosition = FormStartPosition.CenterScreen, Icon = AppIcon,
            })
            {
                Label Line(string text, int y, FontStyle style = FontStyle.Regular) =>
                    new Label { Text = text, Font = new Font(form.Font, style), TextAlign = ContentAlignment.MiddleCenter, Location = new Point(0, y), Size = new Size(320, 20) };
                var link = new LinkLabel { Text = "github.com/princenrvl", TextAlign = ContentAlignment.MiddleCenter, Location = new Point(0, 156), Size = new Size(320, 20) };
                link.LinkClicked += (s, e) => Process.Start("https://github.com/princenrvl");
                form.Controls.AddRange(new Control[]
                {
                    new PictureBox { Image = AppIcon.ToBitmap(), SizeMode = PictureBoxSizeMode.Zoom, Location = new Point(136, 16), Size = new Size(48, 48) },
                    Line("NRVL Display Toggle", 72, FontStyle.Bold), Line("Version " + Application.ProductVersion, 92),
                    Line("An NRVL Apps product", 116), Line("Created by NRVL in NRVL Labs", 134), link,
                    Line("© 2026 NRVL Apps. Open source, MIT License.", 190),
                });
                form.ShowDialog();
            }
        }
    }
}
