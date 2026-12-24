// The Settings window: window restore, monitors' inputs, shortcuts and scenes. Every change is saved at once.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace NRVL.DisplayToggle
{
    public class SettingsForm : Form
    {
        readonly TrayApp app;
        readonly TabPage shortcuts = new TabPage("Shortcuts"), scenes = new TabPage("Scenes");
        bool scaled; // Windows Forms has fitted the window to the screen's scaling; rows made later need it done by hand
        Settings Settings => app.Settings;

        public SettingsForm(TrayApp app)
        {
            this.app = app;
            SuspendLayout();
            Text = "NRVL Display Toggle Settings";
            Icon = TrayApp.AppIcon;
            Font = SystemFonts.MessageBoxFont;
            AutoScaleDimensions = new SizeF(96, 96);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(600, 500);
            MinimumSize = new Size(480, 360);
            StartPosition = FormStartPosition.CenterScreen;
            var tabs = new TabControl { Dock = DockStyle.Fill };
            var general = new TabPage("General");
            var monitors = new TabPage("Monitors");
            tabs.TabPages.AddRange(new[] { general, monitors, shortcuts, scenes });
            Controls.Add(tabs);
            Fill(general, General());
            Fill(monitors, Monitors());
            Fill(shortcuts, Shortcuts());
            Fill(scenes, Scenes());
            // Scenes get their own shortcut rows, so that list is made again whenever it is opened.
            tabs.Selected += (s, e) => { if (e.TabPage == shortcuts) Fill(shortcuts, Shortcuts()); };
            ResumeLayout();
            scaled = true;
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            app.RegisterShortcuts();
            base.OnFormClosed(e);
        }

        void Fill(TabPage page, IEnumerable<Control[]> rows)
        {
            var table = new TableLayoutPanel { Dock = DockStyle.Fill, AutoScroll = true, ColumnCount = 2, Padding = new Padding(12) };
            table.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            table.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
            foreach (var row in rows)
            {
                var y = table.RowCount++;
                table.RowStyles.Add(new RowStyle(SizeType.AutoSize));
                table.Controls.Add(row[0], 0, y);
                if (row.Length > 1) table.Controls.Add(row[1], 1, y); else table.SetColumnSpan(row[0], 2);
            }
            if (scaled) table.Scale(new SizeF(DeviceDpi / 96f, DeviceDpi / 96f));
            foreach (var old in page.Controls.Cast<Control>().ToList()) old.Dispose();
            page.Controls.Add(table);
        }

        static Control Note(string text) => new Label { Text = text, AutoSize = true, MaximumSize = new Size(540, 0), ForeColor = SystemColors.GrayText, Margin = new Padding(3, 6, 3, 10) };
        Control Heading(string text) => new Label { Text = text, UseMnemonic = false, AutoSize = true, Font = new Font(Font, FontStyle.Bold), Margin = new Padding(3, 10, 3, 4) };
        static Control Caption(string text) => new Label { Text = text, UseMnemonic = false, AutoSize = true, Margin = new Padding(3, 7, 3, 3) };

        IEnumerable<Control[]> General()
        {
            yield return new[] { Heading("Windows") };
            var restore = new CheckBox { Text = "Move windows back when a monitor returns", AutoSize = true, Checked = Settings.RestoreWindows };
            restore.CheckedChanged += (s, e) => { Settings.RestoreWindows = restore.Checked; app.Save(); };
            yield return new Control[] { restore };
            yield return new[] { Heading("Automation") };
            yield return new[] { Note("Scripts, Stream Deck and other launchers can run any action with a link:") };
            yield return new Control[] { new TextBox
            {
                AccessibleName = "Example links", ReadOnly = true, Multiline = true, Width = 540, Height = 110, Font = new Font("Consolas", 9),
                Text = string.Join(Environment.NewLine, "nrvl-display://toggle?monitor=dell", "nrvl-display://handoff?monitor=benq", "nrvl-display://brightness?monitor=dell&value=60",
                    "nrvl-display://volume?value=+10", "nrvl-display://scene?name=PC%20mode", "nrvl-display://all-on"),
            } };
        }

        IEnumerable<Control[]> Monitors()
        {
            if (app.Monitors.Count == 0) yield return new[] { Note("No external monitors.") };
            foreach (var monitor in app.Monitors)
            {
                yield return new[] { Heading(monitor.Name) };
                Settings.OtherInput.TryGetValue(monitor.Key, out var current); // 0 when not set
                var code = new NumericUpDown { Maximum = 255, Value = Math.Min(255, current), Width = 80, AccessibleName = monitor.Name + " input code" };
                var pick = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 200, AccessibleName = monitor.Name + ": other computer is on" };
                var codes = new[] { 0 }.Concat(Ddc.Inputs.Select(i => i.Code)).ToList();
                pick.Items.AddRange(new object[] { "Not set" }.Concat(Ddc.Inputs.Select(i => (object)i.Name)).Concat(new object[] { "Other (use the code below)" }).ToArray());
                void ShowPick() => pick.SelectedIndex = codes.IndexOf((int)code.Value) is var at && at >= 0 ? at : codes.Count;
                ShowPick();
                pick.SelectionChangeCommitted += (s, e) => { if (pick.SelectedIndex < codes.Count) code.Value = codes[pick.SelectedIndex]; };
                code.ValueChanged += (s, e) =>
                {
                    if (code.Value == 0) Settings.OtherInput.Remove(monitor.Key); else Settings.OtherInput[monitor.Key] = (int)code.Value;
                    ShowPick();
                    app.Save();
                };
                yield return new[] { Caption("Other computer is on"), pick };
                yield return new[] { Caption("Input code (if your monitor uses its own)"), code };
                if (Settings.PcInput.TryGetValue(monitor.Key, out var pc)) yield return new[] { Caption("This PC is on"), Caption(Ddc.InputName(pc)) };
            }
            yield return new[] { Note("Hand Off switches the monitor to the other computer's input, then hands it off. It needs DDC/CI, which some monitors turn off in their own menu.") };
        }

        IEnumerable<Control[]> Shortcuts()
        {
            var rows = app.Monitors.SelectMany(m => new[] { ("toggle:" + m.Key, "Toggle " + m.Name), ("handoff:" + m.Key, "Hand off " + m.Name) })
                .Concat(new[] { ("brightness.up", "Brightness up"), ("brightness.down", "Brightness down"), ("volume.up", "Volume up"), ("volume.down", "Volume down"),
                    ("mute", "Mute"), ("allon", "Turn all monitors on") })
                .Concat(Settings.Scenes.Select(s => ("scene:" + s.Id, "Scene: " + s.Name)));
            foreach (var (action, title) in rows) yield return new[] { Caption(title), new Recorder(app, action, title, () => Fill(shortcuts, Shortcuts())) };
            yield return new[] { Note("Click a shortcut, then press the new keys. Delete clears it, Esc cancels. Brightness and volume follow the monitor under the pointer.") };
        }

        IEnumerable<Control[]> Scenes()
        {
            foreach (var scene in Settings.Scenes)
            {
                var name = new TextBox { Text = scene.Name, Width = 200, AccessibleName = "Scene name" };
                name.TextChanged += (s, e) => { scene.Name = name.Text; app.Save(); };
                var delete = new Button { Text = "Delete Scene", AutoSize = true };
                delete.Click += (s, e) => { Settings.Scenes.Remove(scene); Settings.Shortcuts.Remove("scene:" + scene.Id); app.Save(); BeginInvoke((Action)(() => Fill(scenes, Scenes()))); };
                yield return new Control[] { name, delete };
                foreach (var monitor in app.Monitors)
                {
                    if (!scene.Monitors.TryGetValue(monitor.Key, out var state)) state = new SceneState();
                    var power = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 110, AccessibleName = monitor.Name };
                    power.Items.AddRange(new object[] { "Leave as is", "On", "Off", "Hand off" }); // in the order of Power
                    power.SelectedIndex = (int)state.Power;
                    var dim = new CheckBox { Text = "Brightness %", AutoSize = true, Checked = state.Brightness != null, Margin = new Padding(8, 5, 0, 0) };
                    var percent = new NumericUpDown { Maximum = 100, Value = state.Brightness ?? 50, Width = 56, Enabled = dim.Checked, AccessibleName = monitor.Name + " brightness" };
                    void Change(object s, EventArgs e)
                    {
                        state.Power = (Power)power.SelectedIndex;
                        state.Brightness = dim.Checked ? (int?)percent.Value : null;
                        percent.Enabled = dim.Checked;
                        scene.Monitors[monitor.Key] = state;
                        app.Save();
                    }
                    power.SelectedIndexChanged += Change;
                    dim.CheckedChanged += Change;
                    percent.ValueChanged += Change;
                    var row = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Margin = new Padding(0) };
                    row.Controls.AddRange(new Control[] { power, dim, percent });
                    yield return new[] { Caption(monitor.Name), row };
                }
            }
            var add = new Button { Text = "Add Scene", AutoSize = true, Margin = new Padding(3, 12, 3, 3) };
            add.Click += (s, e) => { Settings.Scenes.Add(new Scene { Name = "Scene " + (Settings.Scenes.Count + 1) }); app.Save(); BeginInvoke((Action)(() => Fill(scenes, Scenes()))); };
            yield return new Control[] { add };
            yield return new[] { Note("A scene sets several monitors at once, for example \"Other computer\": hand off the Dell and dim the BenQ. Give it a shortcut in the Shortcuts tab.") };
        }

        /// <summary>A button that records the next key press as an action's shortcut.</summary>
        class Recorder : Button
        {
            [DllImport("user32.dll")] static extern short GetKeyState(int key);
            readonly TrayApp app;
            readonly string action, title;
            readonly Action changed;
            bool recording;

            public Recorder(TrayApp app, string action, string title, Action changed)
            {
                this.app = app; this.action = action; this.title = title; this.changed = changed;
                AutoSize = true;
                MinimumSize = new Size(180, 0);
                ShowKeys();
            }

            void ShowKeys()
            {
                var has = app.Settings.Shortcuts.TryGetValue(action, out var shortcut);
                Text = recording ? "Press keys…" : !has ? "Record" : shortcut + (app.TakenShortcuts.Contains(action) ? " (used by another app)" : "");
                AccessibleName = title + ": " + Text;
            }

            protected override void OnClick(EventArgs e)
            {
                recording = true;
                app.Messages.Register(new Dictionary<string, Shortcut>()); // otherwise an existing shortcut fires instead of being recorded
                ShowKeys();
            }

            protected override void OnLostFocus(EventArgs e)
            {
                if (recording) Stop();
                base.OnLostFocus(e);
            }

            void Stop()
            {
                recording = false;
                app.RegisterShortcuts();
                ShowKeys();
            }

            protected override bool ProcessCmdKey(ref Message m, Keys keys)
            {
                if (!recording) return base.ProcessCmdKey(ref m, keys);
                var key = (int)(keys & Keys.KeyCode);
                if (key == 0x10 || key == 0x11 || key == 0x12 || key == 0x5B || key == 0x5C) return true; // still only holding Shift, Ctrl, Alt or Win
                if (key == (int)Keys.Escape) { Stop(); return true; }
                var modifiers = ((keys & Keys.Control) != 0 ? Shortcut.Ctrl : 0) | ((keys & Keys.Alt) != 0 ? Shortcut.Alt : 0) | ((keys & Keys.Shift) != 0 ? Shortcut.Shift : 0)
                    | (GetKeyState(0x5B) < 0 || GetKeyState(0x5C) < 0 ? Shortcut.Win : 0);
                if (modifiers == 0 && (key == (int)Keys.Delete || key == (int)Keys.Back)) app.Settings.Shortcuts.Remove(action);
                // A shortcut without Ctrl, Alt or Win would swallow ordinary typing everywhere.
                else if ((modifiers & ~Shortcut.Shift) == 0) { System.Media.SystemSounds.Beep.Play(); return true; }
                else
                {
                    var shortcut = new Shortcut { Key = key, Modifiers = modifiers };
                    // One shortcut, one action: taking it moves it here.
                    foreach (var other in app.Settings.Shortcuts.Where(s => s.Value.Same(shortcut)).Select(s => s.Key).ToList()) app.Settings.Shortcuts.Remove(other);
                    app.Settings.Shortcuts[action] = shortcut;
                }
                app.Save();
                Stop();
                BeginInvoke(changed);
                return true;
            }
        }
    }
}
