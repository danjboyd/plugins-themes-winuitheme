# Starts the WinUI 3 reference app and ThemeDemo on the same page, for
# Record-Motion.ps1 and Compare-Behaviour.ps1 to drive side by side.

if (-not ("WinUIThemeMotion.Recorder" -as [type])) {
  Add-Type -TypeDefinition (Get-Content -Raw (Join-Path $PSScriptRoot "ScreenDriver.cs"))
}

# $App is "reference" or "theme". Returns its process.
function Start-ComparisonApp([string]$App, [string]$Page, [string]$Mode, [string]$Directory,
                             [string]$ReferenceExe, [string]$Theme, [int]$TimeoutSeconds, [string[]]$More = @()) {
  if ($App -eq "reference") {
    return Start-Process -FilePath $ReferenceExe -ArgumentList (@("--page", $Page, "--mode", $Mode) + $More) -PassThru
  }
  # Invoke-ThemeDemoScript.ps1 waits for ThemeDemo, so it runs apart; its
  # script outlasts the test, which ends ThemeDemo itself.
  $script = Join-Path $Directory "themedemo-$Page.txt"
  @("wait 900", "quit") | Set-Content -Path $script
  $before = @(Get-Process ThemeDemo -ErrorAction SilentlyContinue | ForEach-Object Id)
  $arguments = (@("--page", $Page) + $More | ForEach-Object { "'$_'" }) -join ","
  $line = "& '$(Join-Path $PSScriptRoot 'Invoke-ThemeDemoScript.ps1')' -Script '$script' -OutputDirectory '$(Join-Path $Directory "themedemo-$Page")' -Mode $Mode -Arguments $arguments -TimeoutSeconds 900"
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

# Raises the app's window to the screen's top left, above everything, and
# returns where its canvas starts, as "x,y".
function Show-ComparisonApp($Process, [string]$App, [int]$TimeoutSeconds, [string]$Directory) {
  $driver = [WinUIThemeMotion.Recorder]
  $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
  $handle = [IntPtr]::Zero
  while ((Get-Date) -lt $deadline -and $handle -eq [IntPtr]::Zero) {
    Start-Sleep -Milliseconds 250
    $handle = $driver::FindWindow([uint32]$Process.Id)
  }
  if ($handle -eq [IntPtr]::Zero) { throw "$App showed no window" }
  Start-Sleep -Seconds 2
  $driver::Raise($handle)
  Start-Sleep -Seconds 1
  for ($try = 0; $try -lt 5; $try++) {
    $origin = $driver::FindOrigin()
    if ($null -ne $origin) { return $origin }
    if ($Process.HasExited) { throw "$App quit as it started, with $($Process.ExitCode)" }
    $driver::Raise($handle)
    Start-Sleep -Seconds 1
  }
  if ($Directory) {
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object System.Drawing.Bitmap $bounds.Width, $bounds.Height
    [System.Drawing.Graphics]::FromImage($bitmap).CopyFromScreen(0, 0, 0, 0, $bitmap.Size)
    $bitmap.Save((Join-Path $Directory "no-canvas-$App.png"))
  }
  throw "$App shows no magenta square on the screen"
}
