// NRVL Display Toggle for Windows — NRVL Apps, created by NRVL in NRVL Labs.
// Tray app that hands external monitors to another computer (through the monitor's KVM) and back,
// and controls their brightness, volume and input from the keyboard.
using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace NRVL.DisplayToggle
{
    static class Program
    {
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string className, string title);
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr window, int message, IntPtr w, ref CopyData data);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, int message, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int process);

        [StructLayout(LayoutKind.Sequential)]
        public struct CopyData { public IntPtr Kind; public int Size; public IntPtr Data; }

        static Mutex running;

        [STAThread]
        static int Main(string[] args)
        {
            var first = args.Length > 0 ? args[0] : "";
            if (first == "--self-test")
            {
                try { SelfTest.Run(); DisplayConfig.Monitors(); return 0; }
                catch (Exception error) { File.WriteAllText("self-test.txt", error.ToString()); return 1; }
            }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            if (first == "--uninstall") { Installer.Uninstall(); return 0; }
            // After an update or installation: let the copy that started this one finish first.
            var restarted = first == "--wait";
            if (restarted && args.Length > 1 && int.TryParse(args[1], out var id))
            {
                try { Process.GetProcessById(id).WaitForExit(10000); } catch (ArgumentException) { } // already gone
                first = "";
                args = new string[0];
            }

            string link = null;
            if (first != "")
            {
                link = Command.Link(args);
                if (Command.Parse(link) == null)
                {
                    MessageBox.Show("Use: toggle|on|off|handoff <monitor>\nbrightness|volume [monitor] <0-100|+n|-n>\nmute [monitor]\nscene <name>\nall-on", "NRVL Display Toggle", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    return 2;
                }
                if (SendToRunningCopy(link)) return 0;
            }
            else if (!restarted && !Installer.IsInstalledCopy)
            {
                var answer = MessageBox.Show("Install NRVL Display Toggle on this PC?\n\nYes: adds it to the Start menu, for you only.\nNo: runs it from here without installing.",
                    "NRVL Display Toggle " + Application.ProductVersion, MessageBoxButtons.YesNoCancel, MessageBoxIcon.Question);
                if (answer == DialogResult.Cancel) return 0;
                if (answer == DialogResult.Yes)
                {
                    try { CloseRunningCopy(); Installer.Install(); return 0; }
                    catch (Exception error)
                    {
                        MessageBox.Show(error.Message, "Couldn't install", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        return 1;
                    }
                }
            }

            running = new Mutex(true, @"Local\NRVLDisplayToggle", out var isFirst);
            if (!isFirst)
            {
                MessageBox.Show("NRVL Display Toggle is already running. Look for its icon near the clock; it may be behind the ^ arrow.", "NRVL Display Toggle", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return 0;
            }
            try { File.Delete(Application.ExecutablePath + ".old"); } catch (Exception) { } // the previous version; next start tries again
            Application.Run(new TrayApp(link));
            GC.KeepAlive(running);
            return 0;
        }

        static bool SendToRunningCopy(string link)
        {
            var window = FindWindow(null, MessageWindow.WindowTitle);
            if (window == IntPtr.Zero) return false;
            AllowSetForegroundWindow(-1);
            var bytes = Encoding.UTF8.GetBytes(link);
            var memory = Marshal.AllocHGlobal(bytes.Length);
            try
            {
                Marshal.Copy(bytes, 0, memory, bytes.Length);
                var data = new CopyData { Size = bytes.Length, Data = memory };
                SendMessage(window, 0x004A, IntPtr.Zero, ref data); // WM_COPYDATA
            }
            finally { Marshal.FreeHGlobal(memory); }
            return true;
        }

        public static void CloseRunningCopy()
        {
            var window = FindWindow(null, MessageWindow.WindowTitle);
            if (window == IntPtr.Zero) return;
            PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero); // WM_CLOSE
            for (var i = 0; i < 50 && FindWindow(null, MessageWindow.WindowTitle) != IntPtr.Zero; i++) Thread.Sleep(100);
            Thread.Sleep(300); // the file is released just after its window closes
        }
    }

    /// <summary>The hidden window that receives shortcuts, links from other copies, and display changes.</summary>
    public class MessageWindow : NativeWindow
    {
        public const string WindowTitle = "NRVL Display Toggle Messages";
        [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
        [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr window, int id);

        readonly System.Collections.Generic.List<string> actions = new System.Collections.Generic.List<string>();
        public event Action<string> Pressed, LinkReceived;
        public event Action DisplaysChanged, CloseRequested;

        public MessageWindow() => CreateHandle(new CreateParams { Caption = WindowTitle });

        /// <summary>Replaces every registered shortcut and returns the actions whose keys another program already owns.</summary>
        public System.Collections.Generic.List<string> Register(System.Collections.Generic.IEnumerable<System.Collections.Generic.KeyValuePair<string, Shortcut>> shortcuts)
        {
            for (var id = 0; id < actions.Count; id++) UnregisterHotKey(Handle, id);
            actions.Clear();
            var taken = new System.Collections.Generic.List<string>();
            foreach (var pair in shortcuts)
            {
                // Held keys repeat only for levels; a repeating toggle would flicker the monitor.
                var repeats = pair.Key.StartsWith("brightness.") || pair.Key.StartsWith("volume.");
                if (!RegisterHotKey(Handle, actions.Count, (uint)pair.Value.Modifiers | (repeats ? 0u : 0x4000u), (uint)pair.Value.Key)) taken.Add(pair.Key);
                actions.Add(pair.Key);
            }
            return taken;
        }

        protected override void WndProc(ref Message m)
        {
            switch (m.Msg)
            {
                case 0x0312: // WM_HOTKEY
                    var id = m.WParam.ToInt32();
                    if (id >= 0 && id < actions.Count) Pressed?.Invoke(actions[id]);
                    return;
                case 0x004A: // WM_COPYDATA
                    var data = (Program.CopyData)Marshal.PtrToStructure(m.LParam, typeof(Program.CopyData));
                    if (data.Size > 0 && data.Size < 4096)
                    {
                        var bytes = new byte[data.Size];
                        Marshal.Copy(data.Data, bytes, 0, bytes.Length);
                        var link = Encoding.UTF8.GetString(bytes);
                        SynchronizationContext.Current.Post(_ => LinkReceived?.Invoke(link), null); // the sender is waiting, so answer first
                    }
                    m.Result = new IntPtr(1);
                    return;
                case 0x007E: DisplaysChanged?.Invoke(); break; // WM_DISPLAYCHANGE
                case 0x0010: CloseRequested?.Invoke(); return; // WM_CLOSE
            }
            base.WndProc(ref m);
        }
    }
}
