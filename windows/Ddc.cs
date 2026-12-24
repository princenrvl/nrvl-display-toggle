// DDC/CI: the monitor's own settings (brightness, volume, input), sent over the video cable through Windows' dxva2.dll.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

namespace NRVL.DisplayToggle
{
    public class Level { public int Current, Max; }

    public static class Ddc
    {
        public const byte Brightness = 0x10, Input = 0x60, Volume = 0x62, Mute = 0x8D; // mute: 1 = muted, 2 = sound on

        /// <summary>Common input codes. Monitors may use others; Settings accepts any number.</summary>
        public static readonly (int Code, string Name)[] Inputs =
        {
            (0x0F, "DisplayPort 1"), (0x10, "DisplayPort 2"), (0x11, "HDMI 1"), (0x12, "HDMI 2"),
            (0x13, "HDMI 3"), (0x1B, "USB-C"), (0x19, "Thunderbolt"), (0x03, "DVI"), (0x01, "VGA"),
        };

        public static string InputName(int code)
        {
            foreach (var input in Inputs) if (input.Code == code) return input.Name;
            return "Input " + code;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode, Pack = 1)]
        struct PhysicalMonitor { public IntPtr Handle; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description; }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct MonitorInfo { public int Size; public Rect Monitor, Work; public uint Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Device; }

        [StructLayout(LayoutKind.Sequential)]
        public struct Rect { public int Left, Top, Right, Bottom; }

        delegate bool MonitorCallback(IntPtr monitor, IntPtr hdc, IntPtr rect, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr hdc, IntPtr clip, MonitorCallback callback, IntPtr data);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetMonitorInfo(IntPtr monitor, ref MonitorInfo info);
        [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr monitor, out uint count);
        [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr monitor, uint count, [Out] PhysicalMonitor[] monitors);
        [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitors(uint count, PhysicalMonitor[] monitors);
        [DllImport("dxva2.dll")] static extern bool GetVCPFeatureAndVCPFeatureReply(IntPtr monitor, byte code, IntPtr type, out uint current, out uint max);
        [DllImport("dxva2.dll")] static extern bool SetVCPFeature(IntPtr monitor, byte code, uint value);

        /// <summary>The name of the screen a monitor handle belongs to, e.g. \\.\DISPLAY1.</summary>
        public static string GdiName(IntPtr monitor)
        {
            var info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
            return GetMonitorInfo(monitor, ref info) ? info.Device : null;
        }

        /// <summary>The screens right now. Windows Forms' own list can lag behind a change this app has just made.</summary>
        public static List<(IntPtr Handle, string GdiName, System.Drawing.Rectangle Bounds, bool IsPrimary)> Screens()
        {
            var list = new List<(IntPtr, string, System.Drawing.Rectangle, bool)>();
            EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (handle, a, b, c) =>
            {
                var info = new MonitorInfo { Size = Marshal.SizeOf(typeof(MonitorInfo)) };
                if (GetMonitorInfo(handle, ref info))
                    list.Add((handle, info.Device, System.Drawing.Rectangle.FromLTRB(info.Monitor.Left, info.Monitor.Top, info.Monitor.Right, info.Monitor.Bottom), (info.Flags & 1) != 0));
                return true;
            }, IntPtr.Zero);
            return list;
        }

        static readonly SemaphoreSlim oneAtATime = new SemaphoreSlim(1);
        static readonly Dictionary<string, int> pending = new Dictionary<string, int>(); // latest value per screen and control

        // Each exchange takes about 50 ms and monitors answer "busy" now and then, so this runs off the main thread and retries.
        static async Task<T> Talk<T>(string gdiName, Func<IntPtr, T> exchange) where T : class
        {
            await oneAtATime.WaitAsync();
            try
            {
                return await Task.Run(() =>
                {
                    var handle = Screens().Find(s => s.GdiName == gdiName).Handle;
                    if (handle == IntPtr.Zero || !GetNumberOfPhysicalMonitorsFromHMONITOR(handle, out var count) || count == 0) return null;
                    var monitors = new PhysicalMonitor[count];
                    if (!GetPhysicalMonitorsFromHMONITOR(handle, count, monitors)) return null;
                    try
                    {
                        for (var attempt = 0; attempt < 4; attempt++)
                        {
                            // shortcut: mirrored monitors share one handle and only the first is controlled, until someone needs both
                            var result = exchange(monitors[0].Handle);
                            if (result != null) return result;
                            Thread.Sleep(60);
                        }
                        return null;
                    }
                    finally { DestroyPhysicalMonitors(count, monitors); }
                });
            }
            finally { oneAtATime.Release(); }
        }

        /// <summary>The current level, or null when the monitor doesn't answer.</summary>
        public static Task<Level> Read(string gdiName, byte code) => Talk(gdiName, handle =>
            GetVCPFeatureAndVCPFeatureReply(handle, code, IntPtr.Zero, out var current, out var max) ? new Level { Current = (int)current, Max = (int)max } : null);

        /// <summary>Writes a value. When several arrive quickly (a slider drag, a held key) only the latest is sent.</summary>
        public static async Task<bool> Write(string gdiName, byte code, int value)
        {
            var slot = gdiName + code;
            lock (pending)
            {
                var queued = pending.ContainsKey(slot);
                pending[slot] = value;
                if (queued) return true;
            }
            int? latest = null;
            var sent = await Talk(gdiName, handle =>
            {
                lock (pending)
                {
                    if (latest == null) { latest = pending[slot]; pending.Remove(slot); }
                }
                if (!SetVCPFeature(handle, code, (uint)latest)) return null;
                Thread.Sleep(50); // monitors need 50 ms between commands
                return "sent";
            });
            // A monitor that could not be reached at all must not leave its value waiting forever.
            if (latest == null) lock (pending) pending.Remove(slot);
            return sent != null;
        }
    }
}
