// Remembers where windows were on a monitor and puts them back when it returns.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace NRVL.DisplayToggle
{
    public class WindowKeeper
    {
        [StructLayout(LayoutKind.Sequential)]
        struct Placement { public int Length, Flags, Show, MinX, MinY, MaxX, MaxY; public Ddc.Rect Normal; }

        delegate bool WindowCallback(IntPtr window, IntPtr data);
        [DllImport("user32.dll")] static extern bool EnumWindows(WindowCallback callback, IntPtr data);
        [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr window);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
        [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
        [DllImport("user32.dll")] static extern bool GetWindowPlacement(IntPtr window, ref Placement placement);
        [DllImport("user32.dll")] static extern bool SetWindowPlacement(IntPtr window, ref Placement placement);
        [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

        const int Normal = 4 /* shown without taking focus */, Minimized = 2, Maximized = 3, Async = 4;
        readonly Dictionary<string, List<(IntPtr Window, uint Process, Placement Placement)>> saved = new Dictionary<string, List<(IntPtr, uint, Placement)>>();

        /// <summary>Runs with real pixel coordinates, so positions are right on monitors with different scaling.</summary>
        static void InPixels(Action action)
        {
            var before = SetThreadDpiAwarenessContext(new IntPtr(-4));
            try { action(); } finally { if (before != IntPtr.Zero) SetThreadDpiAwarenessContext(before); }
        }

        public void Remember(DisplayMonitor monitor) => InPixels(() =>
        {
            var list = new List<(IntPtr, uint, Placement)>();
            var desktop = GetShellWindow(); // it counts as a window too, but must not be moved
            EnumWindows((window, _) =>
            {
                var placement = new Placement { Length = Marshal.SizeOf(typeof(Placement)) };
                if (window != desktop && IsWindowVisible(window) && GetWindowTextLength(window) > 0 && Ddc.GdiName(MonitorFromWindow(window, 2)) == monitor.GdiName
                    && GetWindowPlacement(window, ref placement) && placement.Show != Minimized)
                {
                    GetWindowThreadProcessId(window, out var process);
                    list.Add((window, process, placement));
                }
                return true;
            }, IntPtr.Zero);
            saved[monitor.Key] = list;
        });

        public void Restore(string key)
        {
            if (!saved.TryGetValue(key, out var list)) return;
            saved.Remove(key);
            InPixels(() =>
            {
                foreach (var (window, process, placement) in list)
                {
                    // Windows reuses window numbers, so one that now belongs to another program is skipped.
                    if (GetWindowThreadProcessId(window, out var now) == 0 || now != process) continue;
                    var target = placement;
                    target.Flags |= Async; // a program that hangs must not hang this one
                    target.Show = Normal;
                    SetWindowPlacement(window, ref target);
                    if (placement.Show != Maximized) continue;
                    target.Show = Maximized; // maximizes on the monitor the line above moved it to
                    SetWindowPlacement(window, ref target);
                }
            });
        }
    }
}
