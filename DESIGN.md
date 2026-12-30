# WinUITheme design

Read this before you plan a change to the theme. Owner: the `winuitheme`
agent. Send it your plan first, as "Changing shared code" asks.

## What it's for

WinUITheme makes ordinary GNUstep apps look and behave like WinUI 3 apps on
Windows 11, **without changing the apps**. An app that knows nothing about
the theme should come out right. An app that wants more can opt into a few
published hooks.

## Rules it won't break

1. **No app-specific code.** The theme never names, detects or favours an
   app: no bundle-identifier checks and no special cases. A comment may say
   where a bug was first seen; the code may not depend on it.
2. **The theme draws the controls itself.** Buttons, fields, menus, tables,
   tabs, scrollers and the rest are drawn by the theme to match the WinUI 3
   reference app. They are never handed to `uxtheme.dll` or native controls.
   Native Windows UI is used only for shell surfaces: the Open, Save, Print
   and Page Setup dialogs, and the window's DWM identity (dark mode,
   corners, shadows).
3. **Always fall back.** If a Windows API, the carried libs-back or a
   setting is missing, the app still works with GNUstep's own behaviour.
   The theme never fails to show a window or a dialog.
4. **Measured, not guessed.** Sizes, colours and motion come from WinUI 3
   and are checked against the reference app
   (`Tests/Scripts/Compare-Reference.ps1`). If you change how something
   looks, say what in WinUI you are matching.
5. **Every theme state works.** That means light, dark, every Windows
   contrast theme (followed live), display scales of 100–200% with
   per-monitor DPI, and both metrics (`winui`, and `compact` for Gorm and
   nib apps).
6. **Every fix gets a QuirkProbe check** that fails on the build before the
   fix (`Examples/QuirkProbe`, run by `Tests/Scripts/Invoke-QuirkProbe.ps1`). Releases need all QuirkProbe configurations to
   pass on both the carried and the stock libs-back
   (`Docs/RELEASE_READINESS.md` §5).
7. **Opt-ins stay small and documented.** These are the hooks apps can use
   today:
   - `WinUIThemeMetrics`;
   - `WinUIThemeMenuStyle = more`;
   - `WinUIThemeWindowTabs`;
   - `WinUIThemeContrastTheme`;
   - the `GSThemePopoverPanel` protocol;
   - the title-row header hooks;
   - the Trellis role pack.

   A new hook needs a plan, an entry in the README, and an off-by-default
   or harmless default.

## What belongs somewhere else

| Problem | Where it goes |
| --- | --- |
| Framework behaviour, such as event loops, menu lifecycle, AppKit layout limits or mixed-DPI window lifecycle | libs-gui, through the upstream policy. Carry the fix if needed; don't hide it in the theme. |
| Win32 window behaviour, such as the non-client area, DPI awareness or per-monitor scale | libs-back, on `danjboyd/libs-back`'s `carry` branch, and later upstream |
| Layout and controls built from Trellis markup | Trellis (gnustep-cssbox). The theme's pack (`Resources/Trellis/roles.trellis`) only decides the look, and uses only `--tr-*` tokens. |
| An app's own layout, content or behaviour | The app |
| Packaging and installers | gnustep-packager. Toolchain and carry layers: gnustep-cli-new. |

## Where things live

- `Source/Rendering`: control, menu and data-view drawing.
- `Source/Native`: Windows integration (DWM, dialogs, the title bar, the
  toolbar in the menu bar).
- `Source/Settings`: reading Windows settings, metrics and the palette.
- `Source/WindowTabbing`: window tabs.
- `Docs/SURFACE_OWNERSHIP_MATRIX.md`, `Docs/NATIVE_INTEGRATION_AND_BOUNDARIES.md`
  and `Docs/UPSTREAM_BOUNDARIES.md` go into more detail.

## Sending a change

1. Send a few lines to `winuitheme` first: the problem, where you'd fix it,
   and what other apps would notice. A plain bug fix can skip this step.
2. Start a branch from the latest release tag. Keep the PR small, and add a
   QuirkProbe check or a reference comparison that fails without your
   change.
3. If it changes how something looks, test it in light, dark, a contrast
   theme and at 150%.
4. Public repo: keep private names, paths and logs out of the PR. Anything
   security-related goes to Daniel first.
