param(
  [string]$OutputDirectory,
  [string]$Theme,
  [string]$ReferenceExe,
  [int]$TimeoutSeconds = 60
)

# Compares how the theme's controls act with WinUI 3's (#105): which keys
# move, change, open and close what, and what a drag off a pressed button
# does. The reference app and ThemeDemo have a behaviour page that puts every
# control back to its start, focuses the one asked for, and keeps writing
# where things stand; this sends both the same keys and pointer moves and
# compares. The differences kept on purpose are in $kept, with why.
#
# It takes over the keyboard and pointer, so it's for CI or a machine
# nobody's using. Build first, as for Compare-Reference.ps1. The exit code
# is the number of differences not in $kept.

$ErrorActionPreference = "Stop"
$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if ([string]::IsNullOrWhiteSpace($ReferenceExe)) {
  $ReferenceExe = Join-Path $repoRoot "Reference\WinUI3ReferenceApp\bin\Debug\net8.0-windows10.0.22621.0\win-x64\WinUI3ReferenceApp.exe"
}
if (-not (Test-Path $ReferenceExe)) {
  throw "Missing $ReferenceExe. Build it with Reference/WinUI3ReferenceApp/build.ps1."
}
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) {
  $OutputDirectory = Join-Path ([System.IO.Path]::GetTempPath()) ("winui-behaviour-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
}
New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
$OutputDirectory = (Resolve-Path $OutputDirectory).Path
. (Join-Path $PSScriptRoot "ComparisonApps.ps1")

$keys = @{
  tab = 0x09; enter = 0x0D; shift = 0x10; ctrl = 0x11; alt = 0x12; esc = 0x1B; space = 0x20; pageup = 0x21; pagedown = 0x22
  end = 0x23; home = 0x24; left = 0x25; up = 0x26; right = 0x27; down = 0x28; delete = 0x2E
  a = 0x41; t = 0x54; z = 0x5A; f4 = 0x73; f10 = 0x79; menukey = 0x5D
}
# Where each control is clicked, on the canvas.
$points = @{ button = 76, 40; check = 166, 40; radio2 = 302, 80; switch = 446, 40; combo = 600, 104; menu = 76, 168; dialog = 212, 168; clear = 340, 200 }

# What to focus, then the steps: keys ("shift+tab"), or the pointer ("press
# button", "drag clear", "release", "click check", "rightclick menu").
$scenarios = @(
  @("button", "tab"), @("check", "tab"), @("radio1", "tab"), @("switch", "tab"), @("slider", "tab"), @("combo", "tab"), @("text", "tab"),
  @("check", "shift+tab"), @("radio1", "shift+tab"), @("switch", "shift+tab"), @("combo", "shift+tab"), @("text", "shift+tab"),
  @("button", "space"), @("button", "enter"), @("check", "space"), @("check", "enter"), @("switch", "space"), @("switch", "enter"),
  @("radio1", "down"), @("radio1", "right"), @("radio1", "up"), @("radio1", "down,down"), @("radio1", "down,down,down"),
  @("slider", "right"), @("slider", "left"), @("slider", "up"), @("slider", "down"), @("slider", "pageup"), @("slider", "pagedown"), @("slider", "home"), @("slider", "end"),
  @("combo", "down"), @("combo", "up"), @("combo", "down,down"), @("combo", "end"), @("combo", "t"), @("combo", "space"), @("combo", "enter"), @("combo", "f4"), @("combo", "alt+down"),
  @("combo", "alt+down,down,enter"), @("combo", "alt+down,down,esc"), @("combo", "alt+down,end,enter"), @("combo", "alt+down,t,enter"), @("combo", "alt+down,alt+up"),
  @("text", "t"), @("text", "end,t"), @("text", "home,t"), @("text", "end,t,ctrl+z"), @("text", "esc"), @("text", "enter"), @("text", "end,ctrl+a,t"),
  @("menu", "shift+f10"), @("menu", "menukey"), @("menu", "shift+f10,down,enter"), @("menu", "shift+f10,esc"), @("menu", "rightclick menu"), @("menu", "rightclick menu,down,down,enter"), @("menu", "rightclick menu,up,enter"), @("menu", "rightclick menu,click clear"),
  @("dialog", "space"), @("dialog", "space,enter"), @("dialog", "space,esc"), @("dialog", "space,tab,enter"), @("dialog", "space,right,enter"),
  @("button", "press button"), @("button", "press button,drag clear"), @("button", "press button,drag clear,release"), @("button", "press button,drag clear,drag button,release"),
  @("check", "press check,drag clear,release"), @("button", "click check"), @("button", "click radio2"), @("button", "click switch"), @("button", "click combo"), @("button", "click combo,esc"), @("button", "click combo,click clear"), @("button", "click button"),
  @("combo", "space,down,enter"), @("combo", "space,click clear"), @("combo", "click combo,down,enter"), @("combo", "click combo,end,enter"), @("menu", "shift+f10,up,enter"), @("menu", "shift+f10,end,enter"), @("dialog", "space,left,enter"), @("dialog", "space,tab,tab,enter")
)

$noFocus = "kept: libs-gui gives no button the focus on a click, so one can act on the text being edited"
$kept = @{
  "slider: pageup" = "kept: GNUstep's Page Up and Down move a slider, WinUI's don't"
  "slider: pagedown" = "kept: GNUstep's Page Up and Down move a slider, WinUI's don't"
  "text: end,t,ctrl+z" = "kept: undo in a text field is the app's to turn on in GNUstep"
  "button: click check" = $noFocus
  "button: click radio2" = $noFocus
  "button: click combo,esc" = $noFocus
  "button: click combo,click clear" = $noFocus
}

$driver = [WinUIThemeMotion.Recorder]
$driver::Prepare()

function Send-Keys([string]$Chord) {
  $names = $Chord.Split("+")
  foreach ($name in $names) { $driver::Key([byte]$keys[$name], $false) }
  [array]::Reverse($names)
  foreach ($name in $names) { $driver::Key([byte]$keys[$name], $true) }
}

function Invoke-Step([string]$Step, [int]$X, [int]$Y) {
  $words = $Step.Split(" ")
  if ($words.Count -eq 1 -and $Step -ne "release") { Send-Keys $Step; return }
  if ($Step -eq "release") { $driver::Button($false, $true); return }
  $point = $points[$words[1]]
  # Arriving in two moves, as a hand does.
  $driver::Move($X + $point[0] - 3, $Y + $point[1])
  Start-Sleep -Milliseconds 40
  $driver::Move($X + $point[0], $Y + $point[1])
  Start-Sleep -Milliseconds 40
  if ($words[0] -eq "drag") { return }
  $right = $words[0] -eq "rightclick"
  $driver::Button($right, $false)
  if ($words[0] -ne "press") {
    Start-Sleep -Milliseconds 40
    $driver::Button($right, $true)
  }
}

# The state once it has said the same for 250ms.
function Read-State([string]$File, [string]$Sequence) {
  $deadline = (Get-Date).AddSeconds(4)
  $last = $null; $since = Get-Date
  while ((Get-Date) -lt $deadline) {
    $text = try { [System.IO.File]::ReadAllText($File) } catch { $null }
    if ($text -ne $last) { $last = $text; $since = Get-Date }
    elseif ($text -and $text.EndsWith(" end") -and $text.StartsWith("seq=$Sequence ") -and ((Get-Date) - $since).TotalMilliseconds -ge 250) {
      return $text.Substring("seq=$Sequence ".Length, $text.Length - "seq=$Sequence  end".Length)
    }
    Start-Sleep -Milliseconds 20
  }
  return "no answer: $last"
}

# The app reads the file many times a second: one being read can't be
# written, so try again.
function Write-Command([string]$File, [string]$Text) {
  for ($try = 1; ; $try++) {
    try { [System.IO.File]::WriteAllText($File, $Text); return }
    catch { if ($try -ge 100) { throw }; Start-Sleep -Milliseconds 20 }
  }
}

$results = @{}
foreach ($app in @("reference", "theme")) {
  $results[$app] = @()
  $directory = Join-Path $OutputDirectory "state-$app"
  New-Item -ItemType Directory -Force -Path $directory | Out-Null
  $process = Start-ComparisonApp $app "behaviour" "light" $OutputDirectory $ReferenceExe $Theme $TimeoutSeconds @("--behaviour-dir", $directory)
  try {
    $ox, $oy = (Show-ComparisonApp $process $app $TimeoutSeconds $OutputDirectory).Split(",") | ForEach-Object { [int]$_ }
    $sequence = 0
    foreach ($scenario in $scenarios) {
      $sequence++
      $driver::Move($ox + $points.clear[0], $oy + $points.clear[1])
      Write-Command (Join-Path $directory "command.txt") "$sequence $($scenario[0])"
      $state = Join-Path $directory "state.txt"
      $start = Read-State $state $sequence
      foreach ($step in $scenario[1].Split(",")) {
        Invoke-Step $step $ox $oy
        Start-Sleep -Milliseconds 350
      }
      $end = Read-State $state $sequence
      $results[$app] += , @($start, $end)
      # Let go of everything, and close what's open.
      if ($scenario[1] -match "press" -and $scenario[1] -notmatch "release") {
        Invoke-Step "drag clear" $ox $oy
        $driver::Button($false, $true)
      }
      for ($try = 0; $try -lt 3 -and (Read-State $state $sequence) -notmatch "open=none"; $try++) { Send-Keys "esc"; Start-Sleep -Milliseconds 300 }
      if ($process.HasExited) { throw "$app quit during: focus $($scenario[0]), $($scenario[1])" }
    }
  } finally {
    if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }
    Start-Sleep -Seconds 1
  }
}

# What changed from the start, as "focus=check slider=51".
function Get-Change($Pair) {
  if ($Pair[0] -like "no answer*" -or $Pair[1] -like "no answer*") { return "?? " + $Pair[0] + " / " + $Pair[1] }
  $from = $Pair[0].Split(" "); $to = $Pair[1].Split(" ")
  $changed = for ($i = 0; $i -lt $to.Count; $i++) { if ($to[$i] -ne $from[$i]) { $to[$i] } }
  if ($changed) { return $changed -join " " } else { return "nothing" }
}

$off = 0; $keptCount = 0
$lines = @("# Behaviour against WinUI 3", "", "What each action changes, starting from the named control focused.", "",
           "| Focus | Action | WinUI 3 | The theme | |", "| --- | --- | --- | --- | --- |")
for ($i = 0; $i -lt $scenarios.Count; $i++) {
  $a = Get-Change $results.reference[$i]; $b = Get-Change $results.theme[$i]
  $same = $a -eq $b
  $why = $kept["$($scenarios[$i][0]): $($scenarios[$i][1])"]
  if ($same) { $verdict = "ok" } elseif ($why) { $verdict = $why; $keptCount++ } else { $verdict = "**off**"; $off++ }
  $lines += "| $($scenarios[$i][0]) | $($scenarios[$i][1]) | $a | $b | $verdict |"
}
$lines += @("", "$off of $($scenarios.Count) actions differ from WinUI 3 that should match; $keptCount more are kept different on purpose.")
$lines | Set-Content -Encoding UTF8 (Join-Path $OutputDirectory "behaviour.md")
$lines | Write-Output
exit $off
