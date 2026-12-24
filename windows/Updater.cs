// Finds newer releases on GitHub, says what changed, and replaces this app with the new one.
using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net.Http;
using System.Security.Cryptography;
using System.Threading.Tasks;
using System.Windows.Forms;

namespace NRVL.DisplayToggle
{
    public class Updater
    {
        const string Feed = "https://api.github.com/repos/princenrvl/nrvl-display-toggle/releases/latest";
        static readonly HttpClient http = new HttpClient { Timeout = TimeSpan.FromMinutes(2) };
        readonly TrayApp app;
        readonly Timer timer = new Timer { Interval = 6 * 3600 * 1000 };
        bool busy;

        public Update Available { get; private set; }

        public Updater(TrayApp app)
        {
            this.app = app;
            http.DefaultRequestHeaders.UserAgent.ParseAdd("NRVL-Display-Toggle"); // GitHub refuses requests without one
            app.Tray.BalloonTipClicked += (s, e) => Offer();
            timer.Tick += (s, e) => Check();
            timer.Start();
            Check();
        }

        /// <summary>`asked`: the user chose Check for Updates, so every outcome is shown.</summary>
        public async void Check(bool asked = false)
        {
            try
            {
                Available = Update.In(await http.GetByteArrayAsync(Feed), Application.ProductVersion);
            }
            catch (Exception error)
            {
                if (asked) app.Alert("Couldn't check for updates", error.GetBaseException().Message);
                return;
            }
            if (asked)
            {
                if (Available == null) app.Alert("You're up to date", $"NRVL Display Toggle {Application.ProductVersion} is the latest version."); else Offer();
            }
            else if (Available != null && app.Settings.NotifiedVersion != Available.Version)
            {
                // One notification per version; the menu keeps offering the update after that.
                app.Settings.NotifiedVersion = Available.Version;
                app.Save();
                var notes = Available.Notes == "" ? "Click to see it." : Available.Notes;
                app.Tray.ShowBalloonTip(10000, $"NRVL Display Toggle {Available.Version} is available", notes.Length > 250 ? notes.Substring(0, 247) + "…" : notes, ToolTipIcon.Info);
            }
        }

        /// <summary>Shows what changed; Update Now does the rest.</summary>
        public async void Offer()
        {
            var update = Available;
            if (update == null || busy) return;
            busy = true;
            try
            {
                if (!Ask(update)) return;
                app.Hud.Show(Hud.Download, "Updating", "Version " + update.Version);
                await Install(update);
                Process.Start(Application.ExecutablePath, "--wait " + Process.GetCurrentProcess().Id);
                app.Quit();
            }
            catch (Exception error)
            {
                app.Alert("Couldn't update", error.GetBaseException().Message + "\n\nThe release page will open so you can download it yourself.");
                Process.Start(update.Page);
            }
            finally { busy = false; }
        }

        static bool Ask(Update update)
        {
            using (var form = new Form
            {
                Text = "Update", AutoScaleDimensions = new SizeF(96, 96), AutoScaleMode = AutoScaleMode.Dpi, ClientSize = new Size(440, 330), Font = SystemFonts.MessageBoxFont,
                FormBorderStyle = FormBorderStyle.FixedDialog, MaximizeBox = false, MinimizeBox = false, StartPosition = FormStartPosition.CenterScreen, TopMost = true, Icon = TrayApp.AppIcon,
            })
            {
                var title = new Label { Text = $"NRVL Display Toggle {update.Version} is available", Font = new Font(form.Font, FontStyle.Bold), Location = new Point(16, 16), AutoSize = true };
                var detail = new Label { Text = $"You have {Application.ProductVersion}. The app updates itself and reopens.", Location = new Point(16, 40), AutoSize = true };
                var notes = new TextBox { Text = update.Notes, AccessibleName = "What's new", Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical, BackColor = SystemColors.Window, Location = new Point(16, 68), Size = new Size(408, 210) };
                var now = new Button { Text = "&Update Now", DialogResult = DialogResult.OK, Location = new Point(216, 290), Size = new Size(110, 28) };
                var later = new Button { Text = "&Later", DialogResult = DialogResult.Cancel, Location = new Point(334, 290), Size = new Size(90, 28) };
                form.Controls.AddRange(new Control[] { now, later, title, detail, notes });
                form.AcceptButton = now;
                form.CancelButton = later;
                return form.ShowDialog() == DialogResult.OK;
            }
        }

        static async Task Install(Update update)
        {
            string current = Application.ExecutablePath, next = current + ".new", old = current + ".old";
            var data = await http.GetByteArrayAsync(update.Download);
            using (var sha = SHA256.Create())
            {
                if (!BitConverter.ToString(sha.ComputeHash(data)).Replace("-", "").Equals(update.Sha256, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("The download is damaged: its checksum doesn't match the release.");
            }
            File.WriteAllBytes(next, data);
            try
            {
                var info = FileVersionInfo.GetVersionInfo(next);
                if (info.ProductName != Application.ProductName || info.ProductVersion != update.Version)
                    throw new InvalidDataException($"The download isn't version {update.Version} of this app.");
                // Windows lets a running program be renamed but not overwritten.
                File.Delete(old);
                File.Move(current, old);
                try { File.Move(next, current); }
                catch { File.Move(old, current); throw; }
            }
            catch { File.Delete(next); throw; }
        }
    }
}
