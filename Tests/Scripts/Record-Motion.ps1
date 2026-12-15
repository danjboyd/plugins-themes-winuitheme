param(
  [string]$OutputDirectory,
  [string]$Theme,
  [string]$ReferenceExe,
  [ValidateSet("light", "dark")]
  [string]$Mode = "light",
  [int]$Repeats = 6,
  [int]$TimeoutSeconds = 60
)

# Records the theme's motion next to WinUI 3's (#105). The reference app and
# ThemeDemo show the same controls at the same places (their specimens and
# states pages, as Compare-Reference.ps1 uses); this moves the real pointer
# over each, presses, lets go and leaves, in both, and records the screen
# around the control at every composed frame. measure_motion.py then compares
# how far along each change is at each moment.
#
# It takes over the pointer and raises the two apps' windows, and turns
# Windows' "Animation effects" on while it runs (put back after), so it's for
# CI or a machine nobody's using. Build first, as for Compare-Reference.ps1.
# The exit code is the number of differences out of tolerance.

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if ([string]::IsNullOrWhiteSpace($ReferenceExe)) {
  $ReferenceExe = Join-Path $repoRoot "Reference\WinUI3ReferenceApp\bin\Debug\net8.0-windows10.0.22621.0\win-x64\WinUI3ReferenceApp.exe"
}
if (-not (Test-Path $ReferenceExe)) {
  throw "Missing $ReferenceExe. Build it with Reference/WinUI3ReferenceApp/build.ps1."
}
$python = (Get-Command python -ErrorAction Stop).Source
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
  $OutputDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ("winui-motion-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
}
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path $OutputDirectory).Path

if (-not ("WinUIThemeMotion.Recorder" -as [type])) {
  Add-Type -TypeDefinition @"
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
            SetWindowPos(hWnd, (IntPtr)(-1), 0, 0, 0, 0, 0x0001 | 0x0040);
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
        public static void Escape() { keybd_event(0x1B, 1, 0, IntPtr.Zero); keybd_event(0x1B, 1, 2, IntPtr.Zero); }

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
"@
}

# The controls (measure_specimens.py's slots, x y width height on the
# canvas), where the pointer goes on each, and how many clicks to record: a
# box or switch is clicked on and then off again; a radio button only on.
$controls = @(
  @{ Page = "specimens"; Name = "button"; Slot = 12, 20, 128, 44; Point = 76, 40; Clicks = 1; Reset = $true },
  @{ Page = "specimens"; Name = "accent-button"; Slot = 148, 20, 128, 44; Point = 212, 40; Clicks = 1; Reset = $true },
  @{ Page = "specimens"; Name = "combo-box"; Slot = 492, 8, 184, 120; Point = 560, 40; Clicks = 1; Reset = $true; Opens = $true },
  @{ Page = "states"; Name = "check-box"; Slot = 12, 84, 30, 40; Point = 26, 104; Clicks = 2; Reset = $true },
  @{ Page = "states"; Name = "toggle-switch"; Slot = 556, 84, 52, 40; Point = 582, 104; Clicks = 2; Reset = $true },
  @{ Page = "states"; Name = "radio-button"; Slot = 420, 84, 30, 40; Point = 434, 104; Clicks = 1; Reset = $false }
)

function Start-App([string]$App, [string]$Page) {
  if ($App -eq "reference") {
    return Start-Process -FilePath $ReferenceExe -ArgumentList @("--page", $Page, "--mode", $Mode) -PassThru
  }
  # Invoke-ThemeDemoScript.ps1 waits for ThemeDemo, so it runs apart; the
  # script outlasts the recording, which ends it.
  $script = Join-Path $OutputDirectory "themedemo-$Page.txt"
  @("wait 600", "quit") | Set-Content -Path $script
  $before = @(Get-Process ThemeDemo -ErrorAction SilentlyContinue | ForEach-Object Id)
  $line = "& '$(Join-Path $PSScriptRoot 'Invoke-ThemeDemoScript.ps1')' -Script '$script' -OutputDirectory '$(Join-Path $OutputDirectory "themedemo-$Page")' -Mode $Mode -Arguments '--page','$Page' -TimeoutSeconds 600"
  if (-not [string]::IsNullOrWhiteSpace($Theme)) { $line += " -Theme '$Theme'" }
  $shell = (Get-Process -Id $PID).Path
  Start-Process -FilePath $shell -ArgumentList @("-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", "`"$line`"") -WindowStyle Hidden | Out-Null
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  while ((Get-Date) -lt $deadline) {
    $found = Get-Process ThemeDemo -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Id } | Select-Object -First 1
    if ($null -ne $found) { return $found }
    Start-Sleep -Milliseconds 200
  }
  throw "ThemeDemo didn't start"
}

$recorder = [WinUIThemeMotion.Recorder]
$recorder::Prepare()
$animations = $recorder::Animations
Write-Host "Windows' animation effects were $(if ($animations) { 'on' } else { 'off' })"
$recorder::Animations = $true
try {
  foreach ($app in @("reference", "theme")) {
    foreach ($page in @("specimens", "states")) {
      $process = Start-App $app $page
      try {
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        $handle = [IntPtr]::Zero
        while ((Get-Date) -lt $deadline -and $handle -eq [IntPtr]::Zero) {
          Start-Sleep -Milliseconds 250
          $handle = $recorder::FindWindow([uint32]$process.Id)
        }
        if ($handle -eq [IntPtr]::Zero) { throw "$app showed no window" }
        Start-Sleep -Seconds 2
        $recorder::Raise($handle)
        Start-Sleep -Seconds 1
        $origin = $recorder::FindOrigin()
        if ($null -eq $origin) { throw "$app's $page page shows no magenta square on the screen" }
        $ox, $oy = $origin.Split(",") | ForEach-Object { [int]$_ }
        # Clear of every control, and inside the window.
        $restX = $ox + 340; $restY = $oy + 8
        $recorder::Move($restX, $restY)
        Start-Sleep -Milliseconds 500

        for ($repeat = 1; $repeat -le $Repeats; $repeat++) {
          foreach ($control in $controls | Where-Object { $_.Page -eq $page }) {
            # A radio button that's on stays on: only its first click changes it.
            if ($repeat -gt 1 -and -not $control.Reset) { continue }
            $sx, $sy, $sw, $sh = $control.Slot
            $px = $ox + $control.Point[0]; $py = $oy + $control.Point[1]
            for ($click = 1; $click -le $control.Clicks; $click++) {
              $phases = if ($control.Opens) {
                # Its list opens; Escape closes it, unrecorded.
                @(@("enter", "move", $px, $py), @("open", "click", 0, 0), @("leave", "move", $restX, $restY))
              } else {
                @(@("enter", "move", $px, $py), @("press", "down", 0, 0), @("release", "up", 0, 0), @("leave", "move", $restX, $restY))
              }
              foreach ($phase in $phases) {
                $file = Join-Path $OutputDirectory "$app--$($control.Name)--$click-$($phase[0])--$repeat.frames"
                $count = $recorder::Record($file, $ox + $sx, $oy + $sy, $sw, $sh, $phase[1], $phase[2], $phase[3], 500)
                if ($phase[0] -eq "open") {
                  $recorder::Escape()
                  Start-Sleep -Milliseconds 500
                }
                # Not a whole number of frames, so the repeats fall at
                # different moments between them.
                Start-Sleep -Milliseconds (150 + 7 * $repeat)
              }
            }
          }
        }
        Write-Host "$app ${page}: recorded, $count frames in the last half second"
      } finally {
        if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
        Start-Sleep -Seconds 1
      }
    }
  }
} finally {
  $recorder::Animations = $animations
}

& $python -I (Join-Path $PSScriptRoot "measure_motion.py") $OutputDirectory --report (Join-Path $OutputDirectory "motion-$Mode.md")
exit $LASTEXITCODE
