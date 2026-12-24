// Attaching and detaching monitors with Windows' own display configuration calls (QueryDisplayConfig, SetDisplayConfig).
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.InteropServices;

namespace NRVL.DisplayToggle
{
    public static class DisplayConfig
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct Luid { public uint Low; public int High; }

        [StructLayout(LayoutKind.Sequential)]
        public struct PathSource { public Luid Adapter; public uint Id, ModeIndex, Status; }

        [StructLayout(LayoutKind.Sequential)]
        public struct PathTarget
        {
            public Luid Adapter; public uint Id, ModeIndex, Technology, Rotation, Scaling, RefreshNumerator, RefreshDenominator, ScanLine;
            public int Available; public uint Status;
        }

        [StructLayout(LayoutKind.Sequential)]
        public struct PathInfo { public PathSource Source; public PathTarget Target; public uint Flags; }

        /// <summary>A union: X and Y mean something only when Type is SourceMode. The Raw fields cover all of it, so copies keep every byte.</summary>
        [StructLayout(LayoutKind.Explicit, Size = 64)]
        public struct ModeInfo
        {
            [FieldOffset(0)] public uint Type;
            [FieldOffset(4)] public uint Id;
            [FieldOffset(8)] public Luid Adapter;
            [FieldOffset(16)] public ulong Raw0;
            [FieldOffset(24)] public ulong Raw1;
            [FieldOffset(32)] public ulong Raw2;
            [FieldOffset(40)] public ulong Raw3;
            [FieldOffset(48)] public ulong Raw4;
            [FieldOffset(56)] public ulong Raw5;
            [FieldOffset(28)] public int X;
            [FieldOffset(32)] public int Y;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct TargetName
        {
            public uint Type, Size; public Luid Adapter; public uint Id;
            public uint Flags, Technology; public ushort Manufacturer, Product; public uint Connector;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string FriendlyName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string DevicePath;
        }

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        public struct SourceName
        {
            public uint Type, Size; public Luid Adapter; public uint Id;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string GdiName;
        }

        const uint AllPaths = 1, ActivePaths = 2;                                                  // QueryDisplayConfig
        const uint TopologySupplied = 0x10, UseSupplied = 0x20, Apply = 0x80, AllowChanges = 0x400, AllowPathOrder = 0x2000; // SetDisplayConfig
        const uint PathActive = 1, SourceMode = 1, NoMode = 0xFFFFFFFF;

        [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
        [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint pathCount, [In, Out] PathInfo[] paths, ref uint modeCount, [In, Out] ModeInfo[] modes, IntPtr topology);
        [DllImport("user32.dll")] static extern int SetDisplayConfig(uint pathCount, PathInfo[] paths, uint modeCount, ModeInfo[] modes, uint flags);
        [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref TargetName name);
        [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref SourceName name);

        static void Query(uint flags, out PathInfo[] paths, out ModeInfo[] modes)
        {
            for (var attempt = 0; ; attempt++)
            {
                Throw(GetDisplayConfigBufferSizes(flags, out var pathCount, out var modeCount));
                paths = new PathInfo[pathCount];
                modes = new ModeInfo[modeCount];
                var error = QueryDisplayConfig(flags, ref pathCount, paths, ref modeCount, modes, IntPtr.Zero);
                if (error == 122 && attempt < 5) continue; // a monitor arrived between the two calls, so the buffer is too small
                Throw(error);
                Array.Resize(ref paths, (int)pathCount);
                Array.Resize(ref modes, (int)modeCount);
                return;
            }
        }

        static void Throw(int error) { if (error != 0) throw new Win32Exception(error); }

        static string Key(PathTarget target, out string name)
        {
            var info = new TargetName { Type = 2, Size = (uint)Marshal.SizeOf(typeof(TargetName)), Adapter = target.Adapter, Id = target.Id };
            var ok = DisplayConfigGetDeviceInfo(ref info) == 0 && !string.IsNullOrEmpty(info.DevicePath);
            name = ok && !string.IsNullOrEmpty(info.FriendlyName) ? info.FriendlyName : "Monitor";
            return ok ? info.DevicePath : null;
        }

        // Internal, LVDS, embedded DisplayPort and embedded UDI: a laptop's own screen.
        static bool IsBuiltIn(PathTarget t) => t.Technology == 0x80000000 || t.Technology == 6 || t.Technology == 11 || t.Technology == 13;

        /// <summary>Every connected external monitor, on or off, sorted by name so each keeps its place in the menu. Windows itself remembers detached ones.</summary>
        public static List<DisplayMonitor> Monitors()
        {
            Query(AllPaths, out var paths, out _);
            return paths.Where(p => p.Target.Available != 0 && !IsBuiltIn(p.Target))
                .GroupBy(p => (p.Target.Adapter, p.Target.Id))
                .Select(group =>
                {
                    var active = group.Where(p => (p.Flags & PathActive) != 0).Take(1).ToList();
                    var key = Key(group.First().Target, out var name);
                    return new DisplayMonitor { Key = key, Name = name, IsOn = active.Count > 0, GdiName = active.Select(p => Gdi(p.Source)).FirstOrDefault() };
                })
                .Where(m => m.Key != null)
                .OrderBy(m => m.Name, StringComparer.CurrentCultureIgnoreCase).ThenBy(m => m.Key, StringComparer.Ordinal).ToList();
        }

        static string Gdi(PathSource source)
        {
            var info = new SourceName { Type = 1, Size = (uint)Marshal.SizeOf(typeof(SourceName)), Adapter = source.Adapter, Id = source.Id };
            return DisplayConfigGetDeviceInfo(ref info) == 0 ? info.GdiName : null;
        }

        /// <summary>Screens Windows is drawing on right now, the built-in one included.</summary>
        public static int ActiveCount()
        {
            Query(ActivePaths, out var paths, out _);
            return paths.Length;
        }

        // Neither call below saves to Windows' display database, so signing out or restarting always brings every monitor back.

        public static void Detach(string key)
        {
            Query(ActivePaths, out var paths, out var modes);
            Remaining(ref paths, ref modes, p => Key(p.Target, out _) == key);
            if (paths.Length == 0) throw new InvalidOperationException("It is the only screen on.");
            Throw(SetDisplayConfig((uint)paths.Length, paths, (uint)modes.Length, modes, Apply | UseSupplied | AllowChanges));
        }

        /// <summary>Drops the matching paths and the modes only they used, and keeps one screen at (0,0): Windows needs a primary there.</summary>
        static void Remaining(ref PathInfo[] paths, ref ModeInfo[] modes, Func<PathInfo, bool> remove)
        {
            var keptModes = new List<ModeInfo>();
            var moved = new Dictionary<uint, uint>();
            var all = modes;
            uint Move(uint index)
            {
                if (index >= all.Length) return NoMode;
                if (!moved.TryGetValue(index, out var to))
                {
                    moved[index] = to = (uint)keptModes.Count;
                    keptModes.Add(all[index]);
                }
                return to;
            }
            paths = paths.Where(p => !remove(p)).ToArray();
            for (var i = 0; i < paths.Length; i++)
            {
                paths[i].Source.ModeIndex = Move(paths[i].Source.ModeIndex);
                paths[i].Target.ModeIndex = Move(paths[i].Target.ModeIndex);
            }
            modes = keptModes.ToArray();
            var sources = modes.Where(m => m.Type == SourceMode).ToList();
            if (sources.Count == 0 || sources.Any(m => m.X == 0 && m.Y == 0)) return;
            for (var i = 0; i < modes.Length; i++)
            {
                if (modes[i].Type != SourceMode) continue;
                modes[i].X -= sources[0].X;
                modes[i].Y -= sources[0].Y;
            }
        }

        public static void Attach(string key)
        {
            Query(AllPaths, out var all, out var modes);
            var active = all.Where(p => (p.Flags & PathActive) != 0).ToList();
            if (active.Any(p => Key(p.Target, out _) == key)) return;
            bool SameSource(PathInfo x, PathInfo y) => x.Source.Id == y.Source.Id && x.Source.Adapter.Equals(y.Source.Adapter);
            // A source already in use would mirror another screen instead of extending the desktop.
            var added = all.Where(p => p.Target.Available != 0 && !active.Any(a => SameSource(a, p)) && Key(p.Target, out _) == key).Take(1).ToList();
            if (added.Count == 0) throw new InvalidOperationException("Windows doesn't see it. It may be unplugged, or showing the other computer.");
            var path = added[0];
            path.Flags |= PathActive;
            path.Source.ModeIndex = path.Target.ModeIndex = NoMode;
            active.Add(path);

            // First ask for the layout Windows has saved for this set of screens: same places and resolutions as before.
            var saved = active.Select(p => { p.Source.ModeIndex = p.Target.ModeIndex = NoMode; return p; }).ToArray();
            if (SetDisplayConfig((uint)saved.Length, saved, 0, null, Apply | TopologySupplied | AllowPathOrder) == 0) return;
            // Otherwise keep the other screens as they are and let Windows place this one.
            Throw(SetDisplayConfig((uint)active.Count, active.ToArray(), (uint)modes.Length, modes, Apply | UseSupplied | AllowChanges));
        }

        public static void SelfTest(Action<bool, string> check)
        {
            // The sizes Windows' headers give; a wrong one would corrupt every call.
            check(Marshal.SizeOf(typeof(PathInfo)) == 72 && Marshal.SizeOf(typeof(ModeInfo)) == 64
                  && Marshal.SizeOf(typeof(TargetName)) == 420 && Marshal.SizeOf(typeof(SourceName)) == 84, "display structure sizes");
            check(Marshal.OffsetOf(typeof(ModeInfo), "X").ToInt32() == 28, "position offset");

            // Three screens side by side, the first one primary: removing it must make the next one primary and keep the gap.
            var paths = new PathInfo[3];
            var modes = new ModeInfo[6];
            for (uint i = 0; i < 3; i++)
            {
                paths[i].Target.Id = i;
                paths[i].Source.ModeIndex = i * 2;
                paths[i].Target.ModeIndex = i * 2 + 1;
                modes[i * 2] = new ModeInfo { Type = SourceMode, Id = i, X = (int)i * 1920, Y = 5 * (int)i };
                modes[i * 2 + 1] = new ModeInfo { Type = 2, Id = i, Raw5 = 7 + i };
            }
            Remaining(ref paths, ref modes, p => p.Target.Id == 0);
            check(paths.Length == 2 && modes.Length == 4, "one screen and its modes removed");
            check(modes[0].X == 0 && modes[0].Y == 0 && modes[2].X == 1920 && modes[2].Y == 5, "a remaining screen becomes primary");
            check(paths[1].Source.ModeIndex == 2 && paths[1].Target.ModeIndex == 3 && modes[3].Raw5 == 9, "modes follow their screens");
        }
    }
}
