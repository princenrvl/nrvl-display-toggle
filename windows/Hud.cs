// The brief on-screen badge, so a shortcut press is never silent.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;
using System.Windows.Forms;
using System.Windows.Forms.Automation;

namespace NRVL.DisplayToggle
{
    public class Hud : Form
    {
        // Characters of Segoe MDL2 Assets, the icon font in Windows 10 and 11.
        public const string Monitor = "\uE7F4", Switch = "\uE8AB", Sun = "\uE706", Speaker = "\uE767", Muted = "\uE74F",
            Warning = "\uE7BA", Question = "\uE897", Scenes = "\uE80A", Download = "\uE896";

        readonly Timer timer = new Timer();
        string glyph = "", title = "", detail = "";
        int? percent;

        public Hud()
        {
            FormBorderStyle = FormBorderStyle.None;
            ShowInTaskbar = false;
            StartPosition = FormStartPosition.Manual;
            TopMost = true;
            DoubleBuffered = true;
            BackColor = Color.FromArgb(32, 32, 32);
            ForeColor = Color.White;
            Opacity = 0.92;
            timer.Tick += (s, e) => { timer.Stop(); Hide(); };
        }

        protected override bool ShowWithoutActivation => true;

        protected override CreateParams CreateParams
        {
            get
            {
                var p = base.CreateParams;
                p.ExStyle |= 0x08000000 | 0x80 | 0x20; // never takes focus, not in Alt+Tab, clicks pass through
                return p;
            }
        }

        /// <summary>Shows the badge on a screen (the main one by default); `level` adds a bar.</summary>
        public void Show(string icon, string text, string subtitle, int? level = null, string gdiName = null)
        {
            glyph = icon; title = text; detail = subtitle; percent = level;
            var screen = Ddc.Screens().OrderByDescending(s => s.GdiName == gdiName).ThenByDescending(s => s.IsPrimary).Select(s => s.Bounds).FirstOrDefault();
            var size = 200 * DeviceDpi / 96;
            Bounds = new Rectangle(screen.Left + (screen.Width - size) / 2, screen.Top + (int)(screen.Height * 0.82) - size, size, size);
            using (var path = Rounded(ClientRectangle, size / 9)) { var old = Region; Region = new Region(path); old?.Dispose(); }
            Invalidate();
            Show();
            AccessibilityObject.RaiseAutomationNotification(AutomationNotificationKind.ActionCompleted, AutomationNotificationProcessing.MostRecent,
                percent == null ? $"{title} {detail}" : $"{title} {detail} {percent} percent");
            timer.Stop();
            timer.Interval = 1800;
            timer.Start();
        }

        static GraphicsPath Rounded(Rectangle r, int radius)
        {
            var path = new GraphicsPath();
            var d = radius * 2;
            path.AddArc(r.Left, r.Top, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Top, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.Left, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics;
            float u = Width / 200f;
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            using (var icon = new Font("Segoe MDL2 Assets", 64 * u, GraphicsUnit.Pixel))
            using (var bold = new Font("Segoe UI Semibold", 15 * u, GraphicsUnit.Pixel))
            using (var normal = new Font("Segoe UI", 12 * u, GraphicsUnit.Pixel))
            using (var gray = new SolidBrush(Color.FromArgb(190, 190, 190)))
            using (var track = new SolidBrush(Color.FromArgb(80, 80, 80)))
            using (var center = new StringFormat(StringFormatFlags.NoWrap) { Alignment = StringAlignment.Center, Trimming = StringTrimming.EllipsisCharacter })
            {
                g.DrawString(glyph, icon, Brushes.White, new RectangleF(0, 30 * u, Width, 80 * u), center);
                g.DrawString(title, bold, Brushes.White, new RectangleF(10 * u, 116 * u, Width - 20 * u, 24 * u), center);
                g.DrawString(detail, normal, gray, new RectangleF(10 * u, 140 * u, Width - 20 * u, 20 * u), center);
                if (percent == null) return;
                g.FillRectangle(track, 25 * u, 172 * u, 150 * u, 6 * u);
                g.FillRectangle(Brushes.White, 25 * u, 172 * u, 150 * u * percent.Value / 100, 6 * u);
            }
        }
    }
}
