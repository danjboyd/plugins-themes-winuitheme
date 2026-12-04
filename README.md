# GNUstep WinUI Theme

A GNUstep theme that makes ordinary GNUstep apps look and behave like
WinUI 3 apps on Windows 11, without changing the apps. Document windows,
menu bars, toolbars, inspectors, tables, dialogs and split views take
WinUI's controls, colours, type, motion and title bar. The apps keep
GNUstep's structure; this isn't an attempt to turn GNUstep into a XAML
framework.

![ThemeDemo's controls page under WinUITheme, light and dark](Docs/Images/controls-light-dark.png)

| | |
| --- | --- |
| ![Text input and an open pop-up list](Docs/Images/popup-open-light.png) | ![Tables and outlines](Docs/Images/data-views-dark.png) |
| ![An alert, drawn as WinUI's ContentDialog](Docs/Images/alert-light.png) | ![The Dusk contrast theme](Docs/Images/controls-dusk.png) |

**What it covers:**
- WinUI 3's controls and type: Segoe UI Variable, 32px controls, the accent
  colour, light and dark following Windows.
- Windows' contrast themes, followed live.
- The app's own WinUI title bar, Mica and DWM shadows.
- WinUI's motion: hover fades, sliding menus, the switch knob, the
  dialog scale-in.
- Windows' own Open, Save, Print and Page Setup dialogs.
- Per-monitor DPI, and single-row chrome (the toolbar in the menu bar's
  row, as in Notepad and Paint).
- Menus behind a "..." See more button instead of a menu bar, as Edge
  and File Explorer have them (`WinUIThemeMenuStyle = more`).
- Window tabs in the title bar, off by default for now.

The theme measures within tolerance of a WinUI 3 reference app, page for
page, in light and dark (`Tests/Scripts/Compare-Reference.ps1`).

**Status: alpha.** Releases are `0.1.0-alphaN` pre-releases; see
[`CHANGELOG.md`](./CHANGELOG.md). Windows only, built with MSYS2's
CLANG64 GNUstep. It's in use in
[ScreenshotTool](https://github.com/danjboyd/ScreenshotTool) and
[ObjcMarkdown](https://github.com/danjboyd/ObjcMarkdown)'s Windows
installers.

## Install

You need MSYS2's GNUstep in the CLANG64 environment
(`pacman -S mingw-w64-clang-x86_64-gnustep-gui mingw-w64-clang-x86_64-gnustep-back`),
with gnustep-gui 0.32 or later.

1. Download `WinUITheme-<version>-msys2-clang64.zip` from the
   [latest release](https://github.com/danjboyd/plugins-themes-winuitheme/releases).
2. Unzip it and copy `WinUITheme.theme` into a GNUstep `Themes` directory:
   for every user, MSYS2's (`C:\msys64\clang64\lib\GNUstep\Themes`); for
   yourself, your own, in a CLANG64 shell:

   ```sh
   mkdir -p "$(gnustep-config --variable=GNUSTEP_USER_LIBRARY)/Themes"
   cp -r WinUITheme.theme "$(gnustep-config --variable=GNUSTEP_USER_LIBRARY)/Themes/"
   ```

   Put it in one of them only: a copy in your own directory hides MSYS2's.
3. Choose it, for every app:

   ```sh
   defaults write NSGlobalDomain GSTheme WinUITheme
   ```

   or for one app (`defaults write <App> GSTheme WinUITheme`), or for one
   run (`openapp <App> -GSTheme WinUITheme`).
4. For the WinUI title bar, shadows and sharp text on scaled displays,
   install the carried libs-back too (see [Requirements](#requirements)).
   The theme works without it, with Windows' own caption.

**Shipping it with an app:** put `WinUITheme.theme` in the Themes
directory your installer's `GNUstep.conf` names, make `GSTheme WinUITheme` one of
the app's defaults, and ship the carried libs-back with it.
Pin a release tag, not `main`. ScreenshotTool's MSI, built with
[gnustep-packager](https://github.com/danjboyd/gnustep-packager), is a
worked example.

## Requirements

- **gnustep-gui 0.32 or later.** 0.31 misreads the theme's override
  names.
- **The carried libs-back, for the full WinUI look.** Some of what a WinUI
  app does on Windows needs changes in libs-back, GNUstep's Windows
  backend, that GNUstep hasn't released yet. Until it has, they're carried
  on [`danjboyd/libs-back`'s `carry` branch](https://github.com/danjboyd/libs-back/tree/carry)
  and released as an MSYS2 package that replaces `gnustep-back`. Apps that
  use this theme should build against it and ship it:

  ```sh
  # in a CLANG64 shell, from the carry release's assets
  pacman -U mingw-w64-clang-x86_64-gnustep-back-0.32.0.N-1-any.pkg.tar.zst
  ```

  gnustep-packager's MSI workflow installs it from the release. Each theme
  release names the `carry` release it was tested with in `CHANGELOG.md`.
  What needs it, and what a stock libs-back does instead:

  | Feature | With a stock libs-back |
  | --- | --- |
  | WinUI's title bar, drawn by the theme | Windows' caption, coloured to match |
  | Shadows on menus, tool tips and flyouts (and, on Windows 11 with a GPU, DWM's rounded corners on them) | No shadow; DWM may not round them |
  | Window tabs in the title bar (`WinUIThemeWindowTabs`) | The tab bar in its own row above the content |
  | Sharp at 125%, 150% and other display scales, and rescaled when moved to a monitor with another scale (per-monitor DPI awareness, `GSBackDPIAware`) | Windows stretches the app's windows on a scaled display, so text and lines are blurred |
  | On a second monitor of another size or scale, menus and pop-up lists drawn at that monitor's scale, and windows there finding their screen (`carry-0.32.0.4`) | One scale for every monitor, the primary's, stretched by Windows |

  Everything else in the theme works with a stock libs-back. Each change
  is also sent to GNUstep, and leaves `carry` once GNUstep releases it.

## Metrics for Gorm and Nib Apps

Apps whose windows are built in code get WinUI's metrics: 14px Segoe UI
Variable, 32px controls and tabs, WinUI's button margins. Apps with a main
Gorm or nib file (`NSMainNibFile`, `NSMainStoryboardFile` or
`GSMainMarkupFile` in their Info.plist) get `compact` metrics instead:
GNUstep's 12pt interface font, WinUI's compact 24px control height, no
minimum tab height and GNUstep's own button margins, so layouts made at
GNUstep's sizes keep fitting their text. Menus keep WinUI's size either way.

`WinUIThemeMetrics`, `winui` or `compact`, overrides the choice: in the
app's Info.plist (an app laid out for WinUI's metrics declares `winui`), or
as a user default, which wins over the Info.plist:

```sh
defaults write SystemPreferences WinUIThemeMetrics compact
```

### Designing a WinUI app in Gorm

Gorm itself runs with compact metrics (its own windows come from Gorm files
laid out at GNUstep's). An app meant to look like a WinUI app needs its
windows laid out at WinUI's metrics instead:

1. Declare it in the app's Info.plist, so it runs with WinUI's metrics even
   though it has a main Gorm file:

   ```
   WinUIThemeMetrics = winui;
   ```

   With GNUstep Make, put this in `APPNAMEInfo.plist` next to the makefile.
2. Install the WinUI palette (`Palettes/WinUI`): controls at WinUI's sizes,
   32pt Button and AccentButton (the default button, Return as its key
   equivalent), TextBox, ComboBox (a pop-up button, and an editable combo
   box), AutoSuggestBox (a search field), CheckBox, RadioButton and
   ToggleSwitch (`NSSwitch`), and labels in WinUI's type ramp. Gorm's own
   palettes make 22pt controls. It needs Gorm installed (it links Gorm's
   InterfaceBuilder library):

   ```sh
   make palette installpalette GNUSTEP_INSTALLATION_DOMAIN=USER
   defaults write Gorm UserPalettes \
     "(\"$(cygpath -m "$(gnustep-config --variable=GNUSTEP_USER_LIBRARY)")/ApplicationSupport/Palettes/WinUI.palette\")"
   ```

   (or open it once with Palettes > Open... in Gorm's Tools menu, which
   remembers it). It appears as the last icon in Gorm's palette panel.
3. Lay its windows out in Gorm running with WinUI's metrics, so what you see
   is what the app will show:

   ```sh
   openapp Gorm -WinUIThemeMetrics winui
   ```

   Gorm's own panels and inspectors are cramped at this size, but the
   document's windows show the app's real text and control sizes. Size push
   buttons, text fields and pop-ups 32pt high and keep to WinUI's 4pt grid:
   8pt between related controls, more between groups.
4. Leave control fonts at the system font's default size (Gorm's default,
   and the palette's). Those are archived as "the system font" with no size
   and follow the metrics the app runs with: 14px Segoe UI Variable under
   WinUI's, 12pt under compact. The palette's Body label is the system font
   and its BodyStrong the bold system font (the theme's Semibold), both at
   the default size. Caption (12px), Subtitle (20px Semibold) and Title
   (28px Semibold) have WinUI's fixed sizes: they're archived as the system
   and bold system fonts at that size, so they keep the theme's face but not
   a size change. Any font given an explicit size keeps it.

## High Contrast

With a Windows contrast theme on (Aquatic, Desert, Dusk, Night sky or a
custom one), apps take that theme's colours, as WinUI apps do through their
`SystemColor*` resources: Window and WindowText for surfaces and text,
Hilight and HilightText for selection and the accent, GrayText for disabled
text, and ButtonFace and ButtonText for buttons. They follow a change of
theme while running, and so does the theme's title bar (Window, WindowText,
GrayText, and Hilight under the pointer); Windows' own caption, where the
backend draws it, follows them itself.

To check an app under a contrast theme without changing the desktop, name
one: `--contrast-theme dusk` on the command line, or the
`WinUIThemeContrastTheme` default (`aquatic`, `desert`, `dusk`,
`night-sky`, or a `.theme` file's path). The colours are read from Windows'
own theme files.

## Popover Panels

GNUstep's `NSPopover` can't become key and draws a fixed panel
(gnustep/libs-gui#988), so apps show popovers in a borderless panel of
their own. A panel whose class adopts the empty protocol
`GSThemePopoverPanel` is drawn as a WinUI flyout: the MenuFlyout's fill and
1px stroke, with 8px corners and a shadow from DWM, and no arrow. It's
owned by the app's main window and kept out of the taskbar and Alt+Tab, and
it can still become key. The theme declares `GSThemeDrawsPopoverPanels =
YES` in its `Info-gnustep.plist`; apps check it through `[[GSTheme theme]
infoDictionary]` and leave the panel's background to the theme only then
(ScreenshotTool does). Other borderless windows keep their own look.

## Open, Save and Print Dialogs

`NSOpenPanel` and `NSSavePanel` show Windows' file dialogs, with the
panel's allowed types as the dialog's filters; folder choice, multiple
selection and the chosen paths come back as GNUstep's panels give them.
GNUstep's own panel stays when the dialog couldn't do what the app asked:
an accessory view (other than `NSDocument`'s File Type pop-up, whose job
the filters do), or a delegate that filters or checks names
(`-panel:shouldEnableURL:`, `-panel:isValidFilename:` and the like).

Print shows Windows' print dialog (Windows 11's own, for `PrintDlgW`),
seeded from the operation's `NSPrintInfo`; the printer, copies,
collation, page range, paper and orientation chosen go back into it, and
Cancel cancels. Page Setup shows Windows' page setup dialog for the
paper, orientation, margins and printer. A print panel with an accessory
view stays GNUstep's.

`WinUIThemeNativeFileDialogs NO` and `WinUIThemeNativePrintDialogs NO`
(user defaults) keep GNUstep's panels.

Known limits, in GNUstep rather than the theme: GNUstep's Windows printing
sends the job to the printer as PostScript, which most printers (Print to
PDF among them) can't read (#69); and `+[NSPageLayout pageLayout]` can't
load its panel on Windows with gui 0.32, so the theme runs Page Setup from
`-[NSApplication runPageLayout:]` and `NSDocument`'s, and an app that asks
`NSPageLayout` for the panel itself gets an error.

## Title Bar

A WinUI app draws its own title bar: the app's icon and the window's title
on the window's background, and WinUI's 46x32 caption buttons (the close
button red under the pointer). With the libs-back that our MSIs ship
(`danjboyd/libs-back`'s `carry` branch, which has
`GSBackClientDrawsCaptions`), the theme does the same. The backend keeps
Windows' frame (the border, shadow, Snap and the system menu) and leaves
the caption row to the gui; the theme draws it at the top of the client
area, above the menu bar, and tells the backend which parts drag the
window and which are the buttons. Windows then moves the window, maximizes
it on a double click, shows the system menu on a right click and shows
Snap Layouts over the maximize button, as with its own caption.

A window without a close button has no caption buttons and no icon, as
Windows draws it. With a stock libs-back, or with
`defaults write NSGlobalDomain GSBackClientDrawsCaptions NO`, Windows
keeps its own caption, coloured to match (#83).

## Mica

On Windows 11 (22H2 and later) a main or document window shows Windows'
Mica backdrop, the desktop's colour blurred, through its title bar, menu
bar and toolbar, as Windows 11's own apps do; the window's content keeps
its solid background. The theme sets the window's system backdrop and
leaves those rows transparent, so it works with a stock libs-back too
(under Windows' own caption). Panels, dialogs and alerts have none, nor
does a window in high contrast or with Windows' transparency effects
off. An inactive window shows Mica's solid colour, as Windows draws it.
`defaults write NSGlobalDomain WinUIThemeMica NO` turns it off.

An app can have Mica behind the whole window instead, as WinUI's settings
pages and forms do: `WinUIThemeMicaContent = YES` in its Info.plist (or the
same user default). The window's background then stays transparent, and
cards, text boxes and buttons draw on Mica as layers. Views that fill
themselves with the window's colour hide it where they are.

## Toolbar in the Menu Bar

Notepad and Paint have one row under the title bar: the menus at its
start, the commands after them. An app whose toolbar suits that (a few
icons) declares it in its Info.plist:

```
GSThemeToolbarInMenuBar = YES;
```

A window with a menu bar then shows its toolbar in the menu bar's row
(#91): the menu titles keep the room they need, the toolbar takes the
rest, so items after a flexible space sit at the row's end. Items are
icon-only 32pt buttons with 16pt icons, as a compact CommandBar's, their
labels shown as tool tips; a label-only toolbar keeps its text buttons.
When the row is too narrow, the toolbar's items fold into its ">>" first,
and the menus fold into their "..." only once the toolbar is down to one
button. The content takes the toolbar's row back. A window without a
menu bar (a panel) keeps the toolbar in a row of its own, and hiding the
toolbar leaves the menu bar alone.

The key is theme-neutral, so another theme may read it too. A user
default overrides the app: `defaults write <app> GSThemeToolbarInMenuBar
NO` for one app, or `NSGlobalDomain` for every app that doesn't say NO
itself. A change applies to open windows, which keep their frames.

## Menus Behind "..." (WinUIThemeMenuStyle)

Edge and File Explorer have no menu bar: their commands end in a "..."
See more button whose flyout holds the rest. An app whose menus suit
that declares it in its Info.plist:

```
WinUIThemeMenuStyle = more;
```

The menu bar's titles then all fold into its "..." button (#130),
which opens a WinUI menu flyout with the app's menus as submenus (File,
Edit, View...). A window with a toolbar shows it in the same row, its
commands first and the "..." at the row's end, as a CommandBar has
them, whatever `GSThemeToolbarInMenuBar` says. A window without one has
no row: the button sits in the title bar, right after the tabs or, with
no tabs, before the caption buttons. (On a stock libs-back, where Windows
draws the title bar, it keeps a slim row with the button at its end.)
The menus are the app's
own, so key equivalents and validation work as before, and the keyboard
still reaches them: Alt or F10 selects the button, Down or Enter opens
it, and Alt plus a menu's first letter opens the flyout and that menu.

With the window's tabs in the title bar (the carried libs-back) and no
toolbar showing, the "..." goes into the title bar right after the tabs'
"+", as Windows Terminal has its menu, and the menu bar's row goes: the
window is its title bar and its content (#134).

`menubar` is the default. A user default overrides the app, as for
`GSThemeToolbarInMenuBar`: `defaults write <app> WinUIThemeMenuStyle
more` for one app, or `NSGlobalDomain` for every app whose Info.plist
doesn't say `menubar`. A change applies to open windows. The Adwaita
theme's `GnomeThemeMenuStyle = primary` is the GNOME counterpart; WinUI's
three-line button is a navigation pane's toggle, not a menu, so the
theme uses "..." as Windows' own apps do.

## Paused and Error Progress

WinUI's ProgressBar can show that a task is paused (a yellow bar) or
failed (a red one); NSProgressIndicator has no such state. The theme
adds `-setGSThemeState:` to NSProgressIndicator, taking `@"paused"`,
`@"error"` or nil, a theme-neutral name any theme may implement. Other
themes and AppKit don't have it, so ask first:

```objc
if ([indicator respondsToSelector: @selector(setGSThemeState:)])
  {
    [indicator performSelector: @selector(setGSThemeState:) withObject: @"error"];
  }
```

The bar is then SystemFillColorCaution or SystemFillColorCritical; an
indeterminate bar stops and fills its track, as WinUI's does. High
contrast keeps the highlight colour, and the spinning style (a
ProgressRing, which has no such states) is unchanged.

## Accent Buttons

WinUI's AccentButton marks a view's main command (ScreenshotTool's
Copy) without being the window's default button. In AppKit the only way
to get it is a Return key equivalent, which takes Return from the
window's text views. The theme adds `-setGSThemeStyle:` to `NSButton`
and `NSButtonCell`, taking `@"accent"` (any other value, nil included,
is a regular button), a theme-neutral name the Adwaita theme also
implements (its suggested-action). Ask first:

```objc
if ([button respondsToSelector: @selector(setGSThemeStyle:)])
  {
    [button performSelector: @selector(setGSThemeStyle:) withObject: @"accent"];
  }
```

The button is drawn as an AccentButton; Return is left alone. While a
visible button in a window asks for the accent, the window's default
(Return) button is drawn as a regular button, so the app's chosen
primary command is the only accent one; Return still presses the
default button. The Adwaita theme does the same.

## Motion

WinUI eases between states, and so does the theme:
- the pointer-over and pressed fills of buttons, pop-ups, combo boxes,
  checkboxes and radios, and the pointer-over fills of text boxes and the
  caption buttons, fade in and out over WinUI's 83ms;
- a toggle switch's knob slides across and its track cross-fades, and a
  checkbox's tick draws in, over 167ms;
- menus, tool tips and popover flyouts fade in over about 167ms as they
  open, a menu bar's menus, context menus, pop-up lists and flyouts
  sliding 8pt down into place;
- alerts open as WinUI's ContentDialog does: their content scales from
  105% to 100% over 250ms, opaque after the first 83ms.

Windows' "Animation effects" setting (Settings, Accessibility, Visual
effects) turns it off, as it does in WinUI apps; `defaults write
NSGlobalDomain WinUIThemeAnimations NO` (or `YES`) overrides it for
GNUstep apps. Not done: high contrast's pressed buttons, which change
at once with their titles. A dialog's frame and border don't scale, only
its content, which a layered window's alpha can't do.

## Window Tabs

Apps get Apple's `NSWindow` tabbing API (`-addTabbedWindow:ordered:`,
`tabbingIdentifier`, `tabGroup`, `-newWindowForTab:`, `-selectNextTab:` and
the rest) from the shared code in `Source/WindowTabbing`. The
theme installs it from `-initWithBundle:`, before calling GSTheme's, when
`NSWindow` lacks it: GSTheme records the methods a theme overrides there,
and an override installed after the tabbing hooks calls them as its
original. GSTheme loads the user's theme as `NSApplication` is made, so
the API is there before an app sets up its first window. Apps that check
`[NSWindow instancesRespondToSelector: @selector(addTabbedWindow:ordered:)]`
(ObjcMarkdown) find it.

**On by default** since 0.1.0-alpha7 (#72): apps that find the API use
it (ObjcMarkdown turns its documents into window tabs).
`WinUIThemeWindowTabs NO` (a user default, or `-WinUIThemeWindowTabs NO`
on the command line) turns them off.

On Windows: the hidden tabs are ordered out, so the taskbar and Alt+Tab
show one entry per group; selecting a tab gives it the group's frame and,
from the theme, its Windows placement (maximized, and the size to restore
to); closing the selected tab shows its neighbour first, so the app doesn't
take it for its last window; Ctrl+Tab, Ctrl+Shift+Tab and Ctrl+Page
Up/Down switch tabs even from a text view. A tab keeps its group's frame
when the theme gives it the menu bar.

The theme draws the bar as WinUI's TabView (Notepad, Terminal), from its
`generic.xaml` resources: a 40px strip (8px above 32px tabs) on a step
darker than the window, tabs 100 to 240px wide sharing it from 4px in from
each end, titles at 12px
ending in an ellipsis; the selected tab in the window's colour with 8px top
corners and small flares into the strip's foot, semibold, with no line under
it so it runs into the content; other tabs with a hover fill and a divider
between them; a 32x24 close button on every tab (WinUI's default
CloseButtonOverlayMode, Auto, means Always), shown as a dot while the tab's
window has unsaved changes and the pointer isn't on the tab, as Notepad
does; a "+" right after the last tab when something answers
`-newWindowForTab:`. High contrast uses ButtonFace, Window, WindowText,
Hilight and HilightText as WinUI's TabView does.

A window that can be a tab shows the bar from the start, with its one
tab and the "+", as Notepad and Terminal open (#133): a titled window,
not a panel, whose tabbing mode isn't Disallowed, with something that
answers `-newWindowForTab:` (the "+" opens a tab through it). Hide Tab
Bar (`-toggleTabBar:`) hides it, and Show Tab Bar brings it back.

With the theme's title bar (the carried libs-back) the tabs are in the
title bar, as Windows 11's tabbed apps have them (#83): after the app's
icon, as wide as the tabs and the "+" need, with at least 48px of the row
left to drag the window by before the caption buttons; the tabs narrow
(down to 40px) rather than run past it. The row is the strip's colour
while tabs show, so the selected tab joins the menu bar below, as in
Notepad, and the tabs show the windows' titles. Every caption is 40px
tall while tabs are on, so a window keeps its shape as its second tab
opens. Windows' caption (a stock libs-back) keeps the bar in its own row
above the content, under the menu bar and the toolbar.

An app that compiles the shared code in itself, as its `Examples/TabDemo`
does, brings a second copy of `NSWindowTabGroup` and the other classes.
Since `4cb1b63` the copy whose classes the runtime kept does the work and
the other defers to it (it tells them apart by module: `dladdr()`, or
`GetModuleHandleExW` on Windows since `a5cb18a`). That hasn't been tried on
Windows; apps should rely on the theme (or libs-gui, later)
for the API.

## Settings

Every setting the theme reads, in one place. User defaults go in an
app's domain (`defaults write <bundle identifier> ...`) or in
`NSGlobalDomain` for every app; Info.plist keys are declared by the app.
The first group is meant for apps and users. The others are overrides
for checking an app and for the theme's own tests: they may change
before 0.2 (the 0.1.0-beta1 gate in `Docs/RELEASE_READINESS.md` decides
which become public).

| Name | Where | Values | Default | Section |
| --- | --- | --- | --- | --- |
| `WinUIThemeMetrics` | Info.plist, user default | `winui`, `compact` | `compact` for apps with a main nib or Gorm file, else `winui` | Metrics for Gorm and Nib Apps |
| `WinUIThemeMenuStyle` | Info.plist, user default | `menubar`, `more` | `menubar` | Menus Behind "..." |
| `GSThemeToolbarInMenuBar` | Info.plist, user default | YES, NO | NO | Toolbar in the Menu Bar |
| `WinUIThemeWindowTabs` | user default | YES, NO | YES | Window Tabs |
| `WinUIThemeMica` | user default | YES, NO | YES | Mica |
| `WinUIThemeMicaContent` | Info.plist, user default | YES, NO | NO | Mica |
| `WinUIThemeAnimations` | user default | YES, NO | Windows' "Animation effects" | Motion |
| `WinUIThemeOverlayScrollbars` | user default | YES, NO | Windows' "Always show scrollbars" off, and not in high contrast | |
| `WinUIThemeNativeFileDialogs`, `WinUIThemeNativePrintDialogs` | user default | YES, NO | YES | Open, Save and Print Dialogs |

For checking an app (each wins over what Windows says):

| Name | Values | What it does |
| --- | --- | --- |
| `WinUIThemeContrastTheme`, `--contrast-theme` | `aquatic`, `desert`, `dusk`, `night-sky`, a `.theme` path | a contrast theme's colours (High Contrast) |
| `WinUIThemeHighContrast`, `--high-contrast` | YES, NO | high contrast on or off |
| `--mode` | `light`, `dark` | the colour mode |
| `WinUIThemePreferDark`, `WinUIThemePreferLight` | YES | the colour mode |
| `WinUIThemeColorScheme` | 1 (light), 2 (dark) | the colour mode |
| `WinUIThemeAccentColorHex` | `#RRGGBB` | the accent colour |
| `WinUIThemeReducedTransparency`, `--reduced-transparency` | YES, NO | Windows' transparency effects off (no Mica) |
| `WinUIThemeTextScaleFactor` | 100 to 225 | Windows' Text size, in percent |
| `WinUIThemeDesktopScaleFactor`, `--scale` | 1.0, 1.25, 1.5 ... | the display scale the theme's metrics assume |
| `WinUIThemeInterfaceFontName`, `WinUIThemeInterfaceFontSize` | a font name, points | the interface font |
| `WinUIThemeMonospaceFontName`, `WinUIThemeMonospaceFontSize` | a font name, points | the monospaced font |

Diagnostics, not settings:

| Name | What it does |
| --- | --- |
| `WinUIThemeTraceScrollers` | logs scroll views' tiles and scroller flips (#145) |
| `WinUIThemeDisableWindowIntegration` | YES leaves Windows' window attributes alone: the theme sets no DWM caption colours, Mica, popup shadows or rounding |

## Build

Build the theme bundle:

```sh
make
```

Build and install the theme bundle on this Windows/MSYS2 machine:

```powershell
powershell -ExecutionPolicy Bypass -File Scripts/Build-ThemeBundle.ps1
powershell -ExecutionPolicy Bypass -File Scripts/Install-ThemeBundle.ps1
```

Build the GNUstep demo harness:

```sh
make -C Examples/ThemeDemo
```

Build the WinUI 3 reference harness:

```powershell
powershell -ExecutionPolicy Bypass -File Reference/WinUI3ReferenceApp/build.ps1
```

## Repository Layout

```text
Source/                    Theme implementation
Source/Settings/           Settings and metrics model
Source/Rendering/          Palette and future rendering code
Source/Native/             Reserved for later Windows adapters
Source/WindowTabbing/      Shared window tabbing code (vendored)
Resources/                 Theme bundle metadata and future assets
Examples/ThemeDemo/        GNUstep-side review harness
Examples/Shared/PageContract/
Reference/WinUI3ReferenceApp/
Tests/Scripts/             Validation and capture helpers
Docs/                      Roadmap and design notes
```

## Key Documents

- [Implementation Roadmap](./Docs/IMPLEMENTATION_ROADMAP.md)
- [Windows Build Notes](./Docs/WINDOWS_BUILD.md)
- [Surface Ownership Matrix](./Docs/SURFACE_OWNERSHIP_MATRIX.md)
- [Harness Review Notes](./Docs/HARNESS_REVIEW.md)
- [Upstream Boundaries](./Docs/UPSTREAM_BOUNDARIES.md)
- [Variant And Accessibility Review](./Docs/VARIANT_AND_ACCESSIBILITY_REVIEW.md)
- [ObjcMarkdown Validation](./Docs/OBJCMARKDOWN_VALIDATION.md)
- [Release Readiness](./Docs/RELEASE_READINESS.md)
- [Post-Release Backlog](./Docs/POST_RELEASE_BACKLOG.md)

## License

WinUITheme is licensed under the GNU Lesser General Public License, version
2.1 or (at your option) any later version (LGPL-2.1-or-later). That covers
the whole repository: the theme sources, the examples, the scripts, the WinUI 3
reference app and the resources.

`Source/WindowTabbing` is a copy of
[danjboyd/gnustep-window-tabbing](https://github.com/danjboyd/gnustep-window-tabbing)
at its `main`, `800adc6` (`800adc647b0543e49c90542ccec0d9607ee47c7a`,
the merge of danjboyd/gnustep-window-tabbing#2, the same tree as its
head `1b3ee12`: its `Headers`, `Source`,
`GSWindowTabbing.make` and `LICENSE`). That is its `main` (dragging and
scrolling tabs, and the Windows fixes) plus the theme hooks
`-windowTabBarShowsSingleTabForWindow:` and
`-showTabbedWindow:inPlaceOfWindow:frame:maximized:makeKey:`. It is also
LGPL-2.1-or-later. Don't edit it here: change the shared repository, then
replace the directory with those files from a checkout
(`git archive <commit> Headers Source GSWindowTabbing.make LICENSE`) and
record the new hash here.

See [COPYING.LIB](./COPYING.LIB).
