// Drives and records the screen for Record-Motion.ps1 and Compare-Behaviour.ps1.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

namespace WinUIThemeMotion
{
    public static class Recorder
    {
        [StructLayout(LayoutKind.Sequential)]
        public struct RECT { public int Left, Top, Right, Bottom; }
        [StructLayout(LayoutKind.Sequential)]
        struct MOUSEINPUT { public int dx, dy; public uint mouseData, dwFlags, time; public IntPtr dwExtraInfo; }
        [StructLayout(LayoutKind.Sequential)]
        struct INPUT { public uint type; public MOUSEINPUT mi; }
        [StructLayout(LayoutKind.Sequential)]
        struct BITMAPINFO
        {
            public uint biSize; public int biWidth, biHeight; public ushort biPlanes, biBitCount;
            public uint biCompression, biSizeImage; public int biXPelsPerMeter, biYPelsPerMeter;
            public uint biClrUsed, biClrImportant, colors;
        }

        delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc proc, IntPtr lParam);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
        [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int w, int h, uint flags);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr hWnd);
        [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint count, INPUT[] inputs, int size);
        [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
        [DllImport("user32.dll")] static extern uint MapVirtualKey(uint code, uint type);
        [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, IntPtr extra);
        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hWnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hWnd, IntPtr dc);
        [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW")]
        static extern bool GetParameter(uint action, uint param, out int value, uint flags);
        [DllImport("user32.dll", EntryPoint = "SystemParametersInfoW")]
        static extern bool SetParameter(uint action, uint param, IntPtr value, uint flags);
        [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
        [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
        [DllImport("gdi32.dll")] static extern bool GdiFlush();
        [DllImport("gdi32.dll")] static extern IntPtr CreateDIBSection(IntPtr dc, ref BITMAPINFO info, uint usage, out IntPtr bits, IntPtr section, uint offset);
        [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr to, int x, int y, int w, int h, IntPtr from, int sx, int sy, uint rop);
        [DllImport("dwmapi.dll")] static extern int DwmFlush();

        public static bool Animations
        {
            get { int on; return !GetParameter(0x1042, 0, out on, 0) || on != 0; }
            set { SetParameter(0x1043, 0, (IntPtr)(value ? 1 : 0), 2); }
        }

        public static void Prepare() { SetProcessDPIAware(); }

        public static IntPtr FindWindow(uint processId)
        {
            IntPtr found = IntPtr.Zero;
            EnumWindows(delegate (IntPtr hWnd, IntPtr lParam)
            {
                uint pid; RECT r;
                GetWindowThreadProcessId(hWnd, out pid);
                if (pid != processId || !IsWindowVisible(hWnd) || !GetWindowRect(hWnd, out r)) return true;
                if (r.Right - r.Left < 400 || r.Bottom - r.Top < 240) return true;
                found = hWnd;
                return false;
            }, IntPtr.Zero);
            return found;
        }

        // Topmost at the screen's top left, so nothing covers it.
        public static void Raise(IntPtr hWnd)
        {
            // To the front, but not kept there: an app's menus and dialogs
            // are windows of their own, and would open behind it.
            SetWindowPos(hWnd, (IntPtr)(-1), 0, 0, 0, 0, 0x0001 | 0x0040);
            SetWindowPos(hWnd, (IntPtr)(-2), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0040);
            SetForegroundWindow(hWnd);
        }

        static void Mouse(uint flags, int x, int y)
        {
            var input = new INPUT[1];
            input[0].mi.dwFlags = flags;
            if ((flags & 0x8000) != 0)
            {
                input[0].mi.dx = (int)((x * 65536L + 32768) / GetSystemMetrics(0));
                input[0].mi.dy = (int)((y * 65536L + 32768) / GetSystemMetrics(1));
            }
            if (SendInput(1, input, Marshal.SizeOf(typeof(INPUT))) != 1)
                throw new InvalidOperationException("SendInput failed: " + Marshal.GetLastWin32Error());
        }
        public static void Move(int x, int y) { Mouse(0x8001, x, y); }
        public static void Escape() { Key(0x1B, false); Key(0x1B, true); }

        // A key down or up, with its scan code, as the keyboard sends it.
        public static void Key(byte key, bool up)
        {
            bool extended = (key >= 0x21 && key <= 0x28) || key == 0x2D || key == 0x2E;
            keybd_event(key, (byte)MapVirtualKey(key, 0), (extended ? 1u : 0u) | (up ? 2u : 0u), IntPtr.Zero);
        }
        public static void Button(bool right, bool up)
        {
            Mouse(right ? (up ? 0x0010u : 0x0008u) : (up ? 0x0004u : 0x0002u), 0, 0);
        }

        sealed class Grabber : IDisposable
        {
            IntPtr screen, memory, bitmap, old, bits;
            readonly int x, y, w, h;
            public Grabber(int x, int y, int w, int h)
            {
                this.x = x; this.y = y; this.w = w; this.h = h;
                screen = GetDC(IntPtr.Zero);
                memory = CreateCompatibleDC(screen);
                var info = new BITMAPINFO { biSize = 40, biWidth = w, biHeight = -h, biPlanes = 1, biBitCount = 32 };
                bitmap = CreateDIBSection(screen, ref info, 0, out bits, IntPtr.Zero, 0);
                if (bitmap == IntPtr.Zero) throw new InvalidOperationException("CreateDIBSection failed");
                old = SelectObject(memory, bitmap);
            }
            public byte[] Take()
            {
                // SRCCOPY | CAPTUREBLT: layered windows too.
                if (!BitBlt(memory, 0, 0, w, h, screen, x, y, 0x40CC0020)) throw new InvalidOperationException("BitBlt failed");
                GdiFlush();
                var data = new byte[w * h * 4];
                Marshal.Copy(bits, data, 0, data.Length);
                return data;
            }
            public void Dispose()
            {
                SelectObject(memory, old); DeleteObject(bitmap); DeleteDC(memory); ReleaseDC(IntPtr.Zero, screen);
            }
        }

        // The 8x8 magenta square's top left on the screen, as "x,y", or null.
        public static string FindOrigin()
        {
            int w = GetSystemMetrics(0), h = GetSystemMetrics(1);
            byte[] p;
            using (var g = new Grabber(0, 0, w, h)) p = g.Take();
            for (int y = 0; y < h - 8; y++)
                for (int x = 0; x < w - 8; x++)
                    if (Magenta(p, w, x, y) && Magenta(p, w, x + 7, y + 7)) return x + "," + y;
            return null;
        }
        static bool Magenta(byte[] p, int w, int x, int y)
        {
            int i = (y * w + x) * 4;
            return p[i + 2] > 240 && p[i + 1] < 30 && p[i] > 240;
        }

        // Takes one frame, sends the input, then a frame per composition
        // until `milliseconds` are up. Written as: int32 width, height,
        // count; then per frame a float64 time in ms after the input
        // (negative for the first) and its BGRA pixels.
        public static int Record(string path, int x, int y, int w, int h, string action, int px, int py, int milliseconds)
        {
            var frames = new List<byte[]>();
            var times = new List<double>();
            var clock = new Stopwatch();
            var priority = Thread.CurrentThread.Priority;
            Thread.CurrentThread.Priority = ThreadPriority.Highest;
            try
            {
                using (var g = new Grabber(x, y, w, h))
                {
                    DwmFlush();
                    frames.Add(g.Take()); times.Add(-1);
                    clock.Start();
                    if (action == "move") Move(px, py);
                    else if (action == "down") Mouse(0x0002, 0, 0);
                    else if (action == "up") Mouse(0x0004, 0, 0);
                    else if (action == "click") { Mouse(0x0002, 0, 0); Mouse(0x0004, 0, 0); }
                    else if (action == "rightclick") { Mouse(0x0008, 0, 0); Mouse(0x0010, 0, 0); }
                    else throw new ArgumentException(action);
                    while (clock.ElapsedMilliseconds < milliseconds)
                    {
                        if (DwmFlush() != 0) Thread.Sleep(5);
                        double at = clock.Elapsed.TotalMilliseconds;
                        frames.Add(g.Take()); times.Add(at);
                    }
                }
            }
            finally { Thread.CurrentThread.Priority = priority; }
            using (var writer = new BinaryWriter(File.Create(path)))
            {
                writer.Write(w); writer.Write(h); writer.Write(frames.Count);
                for (int i = 0; i < frames.Count; i++) { writer.Write(times[i]); writer.Write(frames[i]); }
            }
            return frames.Count;
        }
    }
}
