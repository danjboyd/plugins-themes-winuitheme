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

. (Join-Path $PSScriptRoot "ComparisonApps.ps1")

# The controls (measure_specimens.py's slots, x y width height on the
# canvas), where the pointer goes on each, and how many clicks to record: a
# box or switch is clicked on and then off again; a radio button only on.
$controls = @(
  @{ Page = "specimens"; Name = "button"; Slot = 12, 20, 128, 44; Point = 76, 40; Clicks = 1; Reset = $true },
  @{ Page = "specimens"; Name = "accent-button"; Slot = 148, 20, 128, 44; Point = 212, 40; Clicks = 1; Reset = $true },
  @{ Page = "specimens"; Name = "combo-box"; Slot = 492, 8, 184, 120; Point = 560, 40; Clicks = 1; Reset = $true; Opens = "click" },
  @{ Page = "behaviour"; Name = "drop-down"; Slot = 504, 0, 200, 240; Point = 600, 104; Clicks = 1; Reset = $true; Opens = "click" },
  @{ Page = "behaviour"; Name = "context-menu"; Slot = 60, 150, 200, 170; Point = 76, 168; Clicks = 1; Reset = $true; Opens = "rightclick" },
  @{ Page = "behaviour"; Name = "dialog"; Slot = 0, 0, 720, 440; Point = 212, 168; Clicks = 1; Reset = $true; Opens = "click" },
  @{ Page = "states"; Name = "check-box"; Slot = 12, 84, 30, 40; Point = 26, 104; Clicks = 2; Reset = $true },
  @{ Page = "states"; Name = "toggle-switch"; Slot = 556, 84, 52, 40; Point = 582, 104; Clicks = 2; Reset = $true },
  @{ Page = "states"; Name = "radio-button"; Slot = 420, 84, 30, 40; Point = 434, 104; Clicks = 1; Reset = $false }
)

$recorder = [WinUIThemeMotion.Recorder]
$recorder::Prepare()
$animations = $recorder::Animations
Write-Host "Windows' animation effects were $(if ($animations) { 'on' } else { 'off' })"
$recorder::Animations = $true
try {
  foreach ($app in @("reference", "theme")) {
    foreach ($page in @("specimens", "states", "behaviour")) {
      $process = Start-ComparisonApp $app $page $Mode $OutputDirectory $ReferenceExe $Theme $TimeoutSeconds
      try {
        $origin = Show-ComparisonApp $process $app $TimeoutSeconds $OutputDirectory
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
                @(@("enter", "move", $px, $py), @("open", $control.Opens, 0, 0), @("leave", "move", $restX, $restY))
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
