// Puts the app in the user's own programs folder (no administrator needed), and takes it out again.
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;
using Microsoft.Win32;

namespace NRVL.DisplayToggle
{
    public static class Installer
    {
        const string Name = "NRVL Display Toggle";
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run", UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\" + Name, LinkKey = @"Software\Classes\nrvl-display";
        static readonly string folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", Name);
        static readonly string target = Path.Combine(folder, Name + ".exe");
        static readonly string startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), Name + ".lnk");

        public static bool IsInstalledCopy => string.Equals(Application.ExecutablePath, target, StringComparison.OrdinalIgnoreCase);

        public static void Install()
        {
            Directory.CreateDirectory(folder);
            File.WriteAllBytes(target, File.ReadAllBytes(Application.ExecutablePath));
            dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
            var shortcut = shell.CreateShortcut(startMenu);
            shortcut.TargetPath = target;
            shortcut.Save();
            Process.Start(target, "--wait " + Process.GetCurrentProcess().Id);
        }

        /// <summary>Keeps Windows' records pointing at this copy, on every start: the version changes with each update.</summary>
        public static void Register()
        {
            using (var link = Registry.CurrentUser.CreateSubKey(LinkKey))
            {
                link.SetValue("", "URL:" + Name);
                link.SetValue("URL Protocol", "");
                using (var command = link.CreateSubKey(@"shell\open\command")) command.SetValue("", $"\"{Application.ExecutablePath}\" \"%1\"");
            }
            if (!IsInstalledCopy) return;
            using (var entry = Registry.CurrentUser.CreateSubKey(UninstallKey))
            {
                entry.SetValue("DisplayName", Name);
                entry.SetValue("DisplayVersion", Application.ProductVersion);
                entry.SetValue("DisplayIcon", target);
                entry.SetValue("Publisher", "NRVL Apps");
                entry.SetValue("URLInfoAbout", "https://github.com/princenrvl/nrvl-display-toggle");
                entry.SetValue("InstallLocation", folder);
                entry.SetValue("UninstallString", $"\"{target}\" --uninstall");
                entry.SetValue("NoModify", 1);
                entry.SetValue("NoRepair", 1);
            }
        }

        public static bool LaunchAtLogin
        {
            get { using (var run = Registry.CurrentUser.OpenSubKey(RunKey)) return run?.GetValue(Name) != null; }
            set
            {
                using (var run = Registry.CurrentUser.CreateSubKey(RunKey))
                {
                    if (value) run.SetValue(Name, $"\"{Application.ExecutablePath}\""); else run.DeleteValue(Name, false);
                }
            }
        }

        public static void Uninstall()
        {
            if (MessageBox.Show("Remove NRVL Display Toggle from this PC?\n\nYour settings are kept in case you install it again.", Name, MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK) return;
            Program.CloseRunningCopy();
            LaunchAtLogin = false;
            Registry.CurrentUser.DeleteSubKeyTree(LinkKey, false);
            Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false);
            File.Delete(startMenu);
            if (!IsInstalledCopy) return;
            // A running program can't delete itself, so a hidden prompt does it a moment later. rmdir removes the folder only if it's empty.
            Process.Start(new ProcessStartInfo("cmd.exe", $"/c ping -n 3 127.0.0.1 >nul & del \"{target}\" \"{target}.old\" & rmdir \"{folder}\"")
                { CreateNoWindow = true, UseShellExecute = false, WorkingDirectory = Path.GetTempPath() });
        }
    }
}
