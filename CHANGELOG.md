# Changelog

Releases of the WinUI theme for GNUstep. Versions are semver pre-releases
(`0.1.0-alphaN`). Each release has a "Version" commit that sets
`GSThemeVersion` in `WinUIThemeInfo.plist`, and an annotated tag on `main`.
Apps that bundle the theme should pin a tag, not `main`.

## 0.1.0-alpha22 (2027-01-02)

One label fix on alpha21. Tested on stock MSYS2 gnustep-base 1.32 and
gnustep-gui/back 0.33, and on gnustep-cli 0.1.16's GNUstep.

**Labels**
- A wrapping label whose later lines are in a smaller font shows all of
  its lines when the text itself fits the frame. The theme asked for room
  for two lines of the label's own font, so a 33pt label holding 13pt text
  and a line of 0.95 monospaced text (32.6pt) was centred on one line and
  lost its second. In AIManager that hid the line saying a command runs
  outside the sandbox, just above "Allow once". QuirkProbe
  `label-smaller-second-line`, with `label-one-line-tall-centred` for a
  single line in a tall frame. Invoke-QuirkProbe.ps1 gains `scaled-175`.

**Tests**
- At 125% and 150% on a per-monitor DPI back end (gnustep-cli), the six
  checks upset by forcing GSScaleFactor on a 100% monitor report KNOWN
  with the reason instead of FAIL (#277). backend=carry stops at once on
  gui 0.33, naming carry-src and cli.

## 0.1.0-alpha21 (2026-12-31)

One menu fix on alpha20. Tested on stock MSYS2 gnustep-base 1.32 and
gnustep-gui/back 0.33, and on gnustep-cli 0.1.16's GNUstep.

**Menus**
- A context menu opened from the keyboard near the bottom of the screen,
  without room below its line, opens up from the line's top, so the text
  being typed stays in sight. It opened up from the line's bottom, over
  the text. A right click still opens up from the pointer. QuirkProbe
  `context-menu-key-flips-above-line` (#276).

## 0.1.0-alpha20 (2026-12-31)

Two menu fixes on alpha19. Tested on stock MSYS2 gnustep-base 1.32 and
gnustep-gui/back 0.33, and on gnustep-cli 0.1.16's GNUstep.

**Menus**
- A context menu asked for from the keyboard in a text view opens at
  its caret. alpha19 said it did, but it opened in the middle of the
  view: the theme misread libs-gui's caret rectangle. QuirkProbe
  `context-menu-key-reaches-view` (#275).
- `-[NSScreen visibleFrame]` is Windows' work area, less the taskbar, so
  a context menu opened near the bottom of the screen, submenus, tool
  tips and the date picker stay above the taskbar. libs-gui counted the
  whole screen as visible. QuirkProbe `screen-visible-frame-work-area`
  (#275).

## 0.1.0-alpha19 (2026-12-31)

Two fixes on alpha18: a text view's keyboard context menu opens again,
and a tab moved by -addTabbedWindow:ordered: lands where it was asked.
Tested on stock MSYS2 gnustep-base 1.32 and gnustep-gui/back 0.33, and
on gnustep-cli 0.1.16's GNUstep.

**Keyboard**
- Shift+F10 and the menu key open the theme's context menu in a text view
  whose subclass has its own `-keyDown:`, at the caret. alpha18 passed the
  keys to it first, and NSTextView kept them, so AIManager's chat box
  opened no menu. Other views with their own `-keyDown:` still get the
  keys first. QuirkProbe `context-menu-key-reaches-view` (#274).

**Window tabs**
- `-addTabbedWindow:ordered:` on a window already in the group puts it
  right after (or before) the receiver. Moving it rightwards it landed
  one place further on. A dragged tab still ends at the slot it's dropped
  in. The same change as gnustep-window-tabbing PR #6. QuirkProbe
  `window-tab-move-keeps-place` (#272).

**Trellis**
- The role-pack test builds Trellis 0.14.4 (#273).

## 0.1.0-alpha18 (2026-12-31)

One keyboard fix on alpha17, found in AIManager's Card Table and needed by
CocoaTerminal. Tested on stock MSYS2 gnustep-base 1.32 and
gnustep-gui/back 0.33, and on gnustep-cli 0.1.16's GNUstep.

**Keyboard**
- Shift+F10 and the menu key go first to a view with its own `-keyDown:`,
  the menu key as `NSMenuFunctionKey`. The theme opened its context menu
  before the view saw either key, so a canvas couldn't open the selected
  item's menu, and a terminal couldn't pass Shift+F10 to its program. The
  theme's menu now follows only when the key reaches the window unused.
  Views without their own `-keyDown:` get the menu at once, as before.
- A context menu opened from the keyboard on a view without a caret or a
  selected row opens in the middle of the view, not at its bottom-left
  corner. QuirkProbe `context-menu-key-reaches-view` (#271).

**Trellis**
- The role-pack test builds Trellis 0.14.3 (#270).

## 0.1.0-alpha17 (2026-12-31)

One fix on alpha16, found in AIManager: at 125% and 150% on gnustep-gui
0.32, views were drawn twice. Tested on stock MSYS2 gnustep-base 1.32 and
gnustep-gui/back 0.33, and on gnustep-cli 0.1.16's GNUstep.

**Drawing**
- At a display scale that isn't a whole number, a view marked for display
  is drawn once. libs-gui 0.32 drew it again over itself without its
  background: text went bold, a hover's grey piled up, and at 125% a
  see-through box turned black. libs-gui 0.33 fixed this (a5fb6a2bc); the
  theme applies the same test on 0.32, and steps aside on 0.33 and later.
  QuirkProbe `partial-redraw-once` (#269).

## 0.1.0-alpha16 (2026-12-31)

Fixes for Trellis pages in dark and from the keyboard, found in AIManager
on alpha15. A selected list row and a multi-line text box take dark
mode's colours. In a view switcher or segmented control, the focus ring
goes round the segment the keyboard marked, so Space's choice shows, and
clicks near the edge between two tabs pick the tab drawn there. Tested on
stock MSYS2 gnustep-base 1.32 and gnustep-gui/back 0.33, and on
gnustep-cli 0.1.16's GNUstep.

**Trellis**
- A selected list-row is dark grey in dark mode (#393939 on the #202020
  window), not the light theme's #eaeaea. New palette colour
  `listSelectionColor` (#263).
- A `<textarea>` (a text view in a bezelled scroll view) has the same
  fill as a one-line text box. In dark it showed a darker rectangle
  inside the box. QuirkProbe `textview-textbox-fill` (#264).
- A view switcher's segments answer `-widthForSegment:` with the width
  each is drawn at, where an app left them at 0. Trellis places its focus
  ring and finds the clicked segment from those widths, and shared the
  control equally. QuirkProbe `selector-bar-segment-widths` (#265).
- The focus ring goes round the segment a Trellis 0.14 segmented control
  marked for the keyboard (`-trellisFocusRingRect`), and follows Left and
  Right. It stayed round the whole control. QuirkProbe
  `focus-ring-marked-segment` (#266).

## 0.1.0-alpha15 (2026-12-30)

Trellis 0.14 pages load: AIManager's Needs you opens again. The "..."
button's icon shows, it keeps its face after a choice, and its menu shows
its titles whole at every text size. A selected list row stands out from
the one under the pointer. Tested on stock MSYS2 gnustep-base 1.32 and
gnustep-gui/back 0.33, and on gnustep-cli 0.1.16's GNUstep.

**Menus**
- An icon-only pull-down (Trellis's `kind="menu"` with an icon) draws its
  icon, 38pt wide, where it drew an empty drop-down 136pt wide.
  QuirkProbe `pulldown-face-after-choice`.
- A pull-down keeps its face after an item is chosen, and its open menu
  marks no item. QuirkProbe `pulldown-face-after-choice`,
  `pulldown-menu-marks-nothing`.
- A pop-up's menu leaves its titles the room the theme draws them in. The
  widest title was cut ("Open its ch"). libs-gui sizes the menu in the
  font the pop-up had when its items were added; it's now sized again as
  it opens. QuirkProbe `popup-menu-title-room-long`, `-short`.

**Trellis**
- A selected list-row has a fill as well as its accent bar, and the
  hover and pressed layers are fainter, so the selected row stays the
  most visible one.
- The role pack takes every prop and slot Trellis 0.14's own packs give
  its roles. A page that used one didn't load under alpha14: a list-row
  with `slot="detail"` kept AIManager's Needs you from opening. New:
  list-row `detail`, `tone`, `emphasis`, `pattern` and `action`; row-list
  `heading-end`, folding, `action` and `autosave`; card `title`, `status`,
  `title-end`, `footer`, `size`, `surface` and its states; `tone`,
  `emphasis`, `pattern` and `surface` on tags, badges and banners;
  entry-row `layout`; nav-item `badge-kind`. With the defaults, pages look
  as before.
- CI checks the pack against Trellis's own packs, so a missing prop or
  slot fails the build, and renders a page that uses the new parts
  (`Tests/Trellis/trellis-014-parts.trellis`). The Trellis test now runs
  on Trellis 0.14.0.

## 0.1.0-alpha14 (2026-12-30)

Menus no longer flash, stay open or leave anything behind, and the largest
memory leak in apps that draw check boxes is gone. Controls look, move and
answer the keyboard as WinUI 3's do, measured against them. Those on cards mix
their fills over the card, not the window. Lines are crisp at 125% and
150%, and labels fit at larger Windows text sizes. A role pack draws
Trellis apps as WinUI 3. Tested on stock MSYS2 gnustep-base 1.32 and
gnustep-gui/back 0.33; gnustep-gui 0.32 or later is required.

**Memory**
- Drawing or sizing a check box or radio button raised an exception that
  Windows' GNUstep runtime never frees: 74% of what Invito Agent Workforce
  gained in a soak. It's no longer raised (#249).
- The "..." menu's copies were kept alive by the same exceptions, about 3
  menus and 8 items per opening. They now all go, as do their Windows
  windows (#247, #249). QuirkProbe `menu-bar-overflow-frees-windows`,
  `menu-bar-overflow-frees-menus`.

**Menus**
- Picking from the "..." menu no longer crashes the app on a later click:
  the menu's copies now stay until none of their windows is on the screen
  and the picked action has run. Seen in Invito Agent Workforce build 18.
  QuirkProbe `menu-bar-overflow-picks`.
- A pick from the "..." menu in a second window now runs. Closing the menus
  could make another window key before the menu session ended, and the
  pick was lost. Seen in Invito Agent Workforce build 19.
- No flash before the "..." menu, and no blank frame as a menu opens or
  one submenu replaces another, with animations on or off (#236, #240,
  #242).
- A menu closes when its window is asked to close, when you switch to
  another app, and with Escape after another key (#241, #244, #245).
  Escape on a clicked "..." menu leaves the button as it was (#237).
- Letting go of AltGr no longer selects the menu bar (#246).
- A tool tip or a hover fill no longer stays after the pointer jumps off its
  window (#250). QuirkProbe `tooltip-hides-after-jump`.
- Menus and tool tips belong to the key window, so a tip over a panel no
  longer brings the main window in front of it (#239).

**Matching WinUI 3**
- The theme is now measured against Microsoft's own controls on each push,
  in light and dark, with disabled, off and on states and larger text
  (#251). The differences it found are fixed:
- Disabled text has WinUI's lower contrast; a disabled accent button stays
  a filled button; a disabled slider has WinUI's greys and dot.
- A check box's tick is WinUI's size and weight, placeholder text is the
  secondary text colour, and a switch that's off has WinUI's knob and fill.
- At a larger Windows text size, fonts grow as WinUI's do: body text is
  19.5px at 150%, where it was 21. Nothing changes at 100%.

**Moving and answering keys as WinUI 3 does**
- Each push also records how the controls move, and compares 85 keyboard
  and pointer actions, against Microsoft's own controls (#252). What
  differed is fixed, all but what's listed last.
- A menu slides open behind the edge it opens from, where it faded in. A
  drop-down's list opens over its control, from its middle, with rows 37pt
  apart. Buttons, check boxes, radio buttons, switches and combo boxes
  change at WinUI's pace. Submenus and flyouts still fade in.
- An alert takes the keyboard as it opens, so Enter and Escape answer it,
  and the arrow keys move between its buttons.
- Enter presses the focused button. The arrow keys move among radio
  buttons without choosing one (Space does) and through a drop-down, which
  also takes Home, End and letters, and opens with Space, Enter, F4 and
  Alt+Down. Shift+F10 and the menu key open a context menu at its view.
- Kept as GNUstep's: a click on a check box, radio button or pop-up
  doesn't move the focus to it, Page Up and Page Down move a slider, and
  undo in a text field is the app's to turn on.

**Focus**
- The focus ring shows whole round a control in a container just its size
  (#235). A shortcut such as Ctrl+` no longer makes it show (#231).
- A text box redraws whole as focus comes and goes (#238).

**Text size and labels**
- A segmented control's `-cellSize` is wide enough for its labels, and a
  label that Windows' text size made too wide for a button or segment of
  fixed width shrinks to fit, down to its size at 100% (#230).
  QuirkProbe `size-to-fit-segmented`, `text-size-fixed-button`,
  `text-size-fixed-segment`.
- Labels under 13pt, and icon-font glyphs, are centred by their own line;
  they sat 1 to 3pt high. QuirkProbe `label-small-centred`,
  `label-icon-centred`.

**Controls on cards**
- Buttons, text boxes, check boxes, sliders, progress bars, level
  indicators, switches and segmented tracks mix their translucent fills
  over the card they sit on (#207, #209, #211, #214, #215).

**Lines, scale and redraws**
- Split view dividers and separators draw on whole device pixels at 125%
  and 150% (#197). The caption's first pixel column drags the window at
  150% (#200).
- A bordered pop-up button is at least as tall as a Button (32 px at
  100%), as WinUI's ComboBox is; it was 26 next to them (#86, #256).
- Drawing a button or pop-up no longer asks for another draw (#194; #202,
  #203).
- A new horizontal slider's track is horizontal on its first paint (#224).
- An indeterminate bar in a square frame is drawn as a ProgressRing.

**Apps and settings**
- A search field gives its text as it's typed. It was a letter behind in
  `controlTextDidChange:`, and empty when it sends the whole search
  string, so a list filtered as you type, as in AIManager's Ctrl+K, never
  narrowed and Return opened the old text. QuirkProbe
  `search-value-while-typing`.
- Switching Windows' contrast theme on or off no longer ends the app on
  libs-back builds that re-activate the theme on `WM_THEMECHANGED`, such
  as gnustep-cli 0.1.16's: activating the active theme again raised
  inside the window procedure. QuirkProbe `theme-reactivate`.
- A window loaded from a nib in an app built in code gets compact metrics,
  so its labels and buttons fit (#182, #204).
- `Resources/ThemeSettings.plist` describes the theme's settings for the
  Theme Settings app (#196). The overlay scroll bar setting applies to
  open windows (#213), and live settings work on gnustep-base 1.32 (#233).
- Switching live between WinUITheme and another theme no longer crashes
  (#234).

**Trellis and icons**
- `Resources/Trellis/roles.trellis` draws Trellis's roles as WinUI 3:
  cards, InfoBars, settings rows, dialogs, forms, the navigation pane
  (#225, #227, #229, #232, #248), and PersonPictures, Expanders and
  callout cards. It needs Trellis 0.13.1 or later.
- Cards, settings groups and list rows in Trellis screens sit on WinUI's
  card layer, a step lighter than the page (#FAFAFB on #F3F3F3, #2A2A2A on
  #202020); they were the page's colour. InfoBars and callout cards take
  the severity's tinted fill under a neutral stroke instead of a coloured
  outline. The theme adds `successBackgroundColor` and
  `criticalBackgroundColor` (#255). The Trellis picture test checks both.
- More of Trellis's roles match WinUI 3 (#256). Success and error tags
  take the warning tag's tinted fill. A token field ("Add people") is a
  TextBox with the other text boxes' fill. ContentDialog and empty-state
  titles are Subtitle (20) and field headers Body (14). The selected
  navigation item uses WinUI's subtle fill, and Highlight with
  HighlightText in high contrast, where it was unreadable. The theme adds
  `textBoxBackgroundColor`, `layerBackgroundColor` and the
  `navigationSelection*` colours.
- Beside the navigation pane, a Trellis page's content sits on WinUI's
  layer, a step lighter than the window (#F9F9F9 on #F3F3F3, #282828 on
  #202020), as Windows 11's Settings does. This needs a Trellis newer than
  0.13.3 (the picture test pins f1a438a4); with an older one the content
  keeps the window's colour. A settings row leaves 20 px between its icon
  and its title, SettingsCard's gap (#256).
- The Trellis picture test renders high contrast too, and measures
  Button, TextBox and ComboBox heights, settings row spacing, corners,
  the navigation item, the type ramp and the content layer against WinUI's
  numbers (#256).
- A Trellis window header's subtitle and search box go in the title bar
  (#226).
- A page's title can sit in its header, large, with a subtitle under it,
  instead of in the title bar (#253). An app opts in with a small role pack
  of its own; see `Docs/TRELLIS_ROLE_PACK.md`. Titles stay in the title bar
  by default.
- GNOME symbolic icon names are drawn with Windows' Segoe Fluent Icons
  (#228).
- The fixed-width font falls back to Consolas, not Courier New, where
  Cascadia Mono isn't installed (#254).

**Scrollers**
- Under overlay scrollers, an overflow of one device pixel or less at the
  window's scale (1pt at 100%, 0.8pt at 125%, 0.667pt at 150%) no longer
  turns an auto-hiding scroller on. Larger overflows still do, on any
  axis, as apps that rely on libs-gui's auto-hiding expect. Markdown
  Viewer's source pane got a horizontal scroller from 0.667pt at 150%
  (#190). QuirkProbe `scroller-autohide-snap-overflow`.

**Scroll origin at 125% and 150%**
- At a fractional scale, libs-gui's clip view moved a scroll view's origin
  by a fraction of a pixel on every layout with nothing scrolled, so the
  content crept and the overlay scrollbar showed at rest. The theme's
  `-constrainScrollPoint:` puts the document on the pixel grid instead
  (#191). QuirkProbe `scroll-origin-settles`. Tested at a real 125% and
  150% with the carried libs-back. No real app has run it at those scales.
- QuirkProbe's `scaled-125` passes on the stock libs-back, and CI runs it
  (#191).

**Segmented controls**
- `-setEnabled:NO` dims the labels and icons. The theme asked only
  `-isEnabledForSegment:`, so a disabled control stayed at full strength.
  A segment now counts as enabled only if the cell is too (#187).
  QuirkProbe `segment-disabled-dims`.
- `-setGSThemeStyle: @"selector-bar"` on a segmented control draws it as
  WinUI's SelectorBar: plain labels, with an accent pill under the selected
  one (#253). Trellis's `<view-switcher kind="scope">` asks for it.
  QuirkProbe `selector-bar-size`, `selector-bar-no-track`,
  `selector-bar-click`, `selector-bar-pill`.
- The SelectorBar answers the pointer as WinUI's does: a label dims under
  the pointer and more while pressed, the item is picked on release over
  it, and the accent pill grows in over 167 ms. At 150% the pill sits at
  the bottom edge again; it was 3pt high (#254). QuirkProbe
  `selector-bar-hover`, `selector-bar-press`.

**Menu style `more`**
- The "..." goes in the title bar whenever the theme draws the caption
  and no toolbar is showing: right after the tabs, or before the caption
  buttons. A window with no toolbar no longer keeps an empty row (#185).
- Removing a menu refunds the row it was charged, so the window no longer
  ends a row off (#185). QuirkProbe `menu-style-more-no-tabs`,
  `menu-row-refund`.
- Hiding the toolbar gives up its whole row and showing it takes the row
  back, so the content keeps its size (#188). QuirkProbe
  `menu-style-more-toolbar-toggle`.

**Toolbar**
- The ">>" is drawn in the title's colour, like a template image, so it
  reads in dark mode at every scale (#181). QuirkProbe
  `toolbar-overflow-chevron-ink`.

**QuirkProbe checks**
- The date flyout's timer events post through `-postEventFromTimer:`, so
  CI's light run no longer hangs after them (#179).
- `menu-style-more-fresh-flags`: the "..." flyout's copied submenus are
  validated before they show (#186).
- `mica-chrome` reports its caption part as skipped, with the reason,
  when another window covers the probe's (#189).

**Docs**
- `Docs/RELEASE_READINESS.md` brought up to date as of alpha13, and the
  segmented track follow-up corrected (#180, #189).
- `Scripts/Run-ObjcMarkdownValidation.ps1` puts GPUpdaterCore's and
  GPUpdaterUI's `obj` folders on `PATH` (#180).

**QuirkProbe and CI**
- The full matrix runs on hosted Windows runners (#220, #223), a hang
  leaves every thread's backtrace (#217), and an exception fails its check
  (#218). Smaller check fixes: #195, #198, #201, #205, #206, #208, #210,
  #212, #216, #219, #221, #243.

## 0.1.0-alpha13 (2026-10-22)

Window tabs move onto the shared tabbing code's `main`: tabs drag and
scroll, and the theme no longer patches the shared code at run time.
The toolbar's overflow brings back items that fit, and customising drops
land at the pointer. The theme also builds off Windows. Requires
gnustep-gui 0.32 or later. Tested with the carried libs-back
`carry-0.32.0.5`, which apps on alpha13 should ship: it spaces text
evenly at 125% and 150% in system DPI aware apps.

**Window tabs**
- `Source/WindowTabbing` is danjboyd/gnustep-window-tabbing's `main`
  (`800adc6`): tabs drag and scroll, the bar fades at its edges, tabs
  keep the group's frame as a menu bar comes or goes, the selected tab
  takes the maximized state, and a switch shows the new tab before
  hiding the old one (#165).
- The theme's run-time replacements of `-[NSWindowTabGroup
  isTabBarVisible]`, `-_toggleTabBar` and `-_switchToWindow:` are gone;
  it implements the shared code's hooks instead: the bar shows one tab
  and its "+" as Windows 11's apps open
  (`-windowTabBarShowsSingleTabForWindow:`), and a never-shown tab is
  set up behind the old one and brought forward drawn
  (`-showTabbedWindow:inPlaceOfWindow:frame:maximized:makeKey:`) (#165).

**Toolbar**
- When the last item to go into ">>" leaves room for items of its
  priority that went before it, they come back, leftmost first:
  ScreenshotTool's Colour and Copy once its wide Tools has gone. Lower
  ones stay in ">>", so no item is kept while one above it isn't. With
  every item at the same priority the toolbar is libs-gui's. The same
  rule as the Adwaita theme's (Adwaita#81, #175). QuirkProbe
  `toolbar-overflow-same-priority-returns`.
- Dragging while customising a toolbar with items in ">>" before the end
  dropped the item one or more places early: libs-gui counted the items
  shown. Drops now land at the pointer, and an item dragged out of ">>"
  goes where a new one would (Adwaita#80, #175). QuirkProbe
  `toolbar-insertion-index`.

**Portability**
- The theme builds and links off Windows (checked on Debian 13): the
  contrast helpers, Motion and the caption keep their Win32 calls under
  `_WIN32`, the caption buttons use `NSWindow`'s own methods there, and
  `uuid` and `gdi32` are linked only on Windows (#176). Nothing changes
  on Windows. The theme isn't supported or checked by eye off Windows.

**The carried libs-back**
- `carry-0.32.0.5` turns cairo's hinted glyph metrics off for a system
  DPI aware app whose screen isn't at 100%, as it already did for
  `GSScaleFactor` and per-monitor DPI: at 125% and 150% glyphs were
  spaced unevenly ("px  PNG", the K and B of "KB" overlapping;
  ScreenshotTool #306, danjboyd/libs-back#1). QuirkProbe
  `font-hinting-system-dpi` (#177); it skips on a stock libs-back.

**Docs and references**
- The README's settings reference lists every key the theme reads, and
  `Docs/RELEASE_READINESS.md` has the beta1 gate's known-gaps triage
  (#158).
- The specimens pages measure WinUI's whole type ramp; Caption (12px) is
  2.5% narrower than WinUI's, kept on purpose and reported as known
  (#159).
- The WinUI 3 reference app has the Toolkit's `Segmented` and WinUI's
  `SelectorBar` side by side; the theme stays with Segmented (#162).

## 0.1.0-alpha12 (2026-10-21)

One performance fix: typing in a text view no longer redraws it a second
time on every key. Requires gnustep-gui 0.32 or later. Tested with the
carried libs-back `carry-0.32.0.4`, as alpha11 was. Window tabs are
unchanged from alpha9; the new tab code (#165) moves to alpha13.
Markdown Viewer 0.2.5 moves to it.

**Fixes**
- Every key press redisplayed the focused view whole, with its focus
  ring's margin, unless the ring was already drawn around it. Text views
  never draw one (text inputs show an underline), nor do custom views
  that take focus or disabled controls, so each keystroke in an editor
  cost an extra full redraw (ObjcMarkdown #164). Only enabled controls
  that draw the ring are redisplayed for it now, after a key and when
  keyboard focus is shown or hidden (#173). QuirkProbe
  `focus-no-redisplay-per-key`.

## 0.1.0-alpha11 (2026-10-20)

The toolbar in the menu bar's row is CommandBar's standard size, easier
to hit by touch, and a toolbar too narrow for its items puts the least
important ones in its ">>" menu first. Requires gnustep-gui 0.32 or
later. Tested with the carried libs-back `carry-0.32.0.4`, as alpha10
was. ScreenshotTool 0.3.2 moves to it.

**Toolbar**
- The menu bar's row holding the toolbar (#91) is 40pt, not 32: its
  buttons are 36pt with 20pt icons (from 32 and 16), and its view items
  (segmented controls, push buttons, the colour well) 32pt tall (from
  24). A segmented control's icons in a toolbar are at most 20pt, as
  its buttons'. Compact metrics keep the 32pt row. Windows with a
  toolbar in the row are 8pt taller; the content keeps its size, and a
  frame saved by an older build comes back 8pt shorter once (#170).
- Toolbar items have 8pt between them, from 4, in either row (#170).
- A colour well in a toolbar stays WinUI's colour DropDownButton, with
  its chevron, at the 40pt row's height: it's at least 1.5 times as
  wide as tall (#170).
- A toolbar too narrow for its items keeps them by `visibilityPriority`,
  as AppKit does: the lowest priority goes into ">>" first, the last of
  equals first, a separator with the item before it, and the rest close
  up; the ">>" menu lists them in the toolbar's order. With every item
  at the default it's as before, the last ones first. An app can ask
  `[[GSTheme theme] toolbarHonoursVisibilityPriority]`; the Adwaita
  theme keeps the same rules (#171).

## 0.1.0-alpha10 (2026-10-20)

A data-loss fix and two refinements. Save As and Save a Copy replaced an
existing file without asking, in every app; Windows' replace prompt is
back. Compact metrics draw control titles at the size they were measured
at, and the date flyout's up and down buttons repeat while held.
Requires gnustep-gui 0.32 or later. Tested with the carried libs-back
`carry-0.32.0.4`, as alpha9 was. Window tabs are unchanged from alpha9.
Apps on alpha8 or alpha9 should move to it.

**Fixes**
- Saving over an existing file replaced it without asking (#168): the
  theme's native Save dialog set its options without
  `FOS_OVERWRITEPROMPT`, and GNUstep's own check doesn't run when the
  theme answers the panel. Windows now asks "already exists. Do you want
  to replace it?", with No the default; No leaves the file and keeps the
  dialog open (#166).
- Under `WinUIThemeMetrics=compact`, control titles were measured in the
  cell's 12pt font but drawn at 13pt, so they were cut off at both ends
  (libs-sharing's share sheet). Compact now draws them in the 12pt font;
  popups, browsers and the date picker follow. Normal metrics keep the
  13pt minimum (#164).

**Controls**
- The date and time flyout's up and down buttons repeat while held, as
  WinUI's RepeatButton: after 250ms, every 250ms, until the button comes
  up, the pointer leaves or the flyout closes (#161). QuirkProbe
  `date-picker-flyout-repeat`.

**Development**
- CI builds the theme, QuirkProbe and ThemeDemo on every push, with
  MSYS2's stock CLANG64 GNUstep, and runs QuirkProbe's light
  configuration (#160, #167).

## 0.1.0-alpha9 (2026-10-16)

A refinement and two window fixes. A colour well in a toolbar is WinUI's
colour DropDownButton, as ScreenshotTool's redesign asked. Switching tabs
no longer moves a snapped window, and a window with its toolbar in the
menu bar's row no longer comes back shorter at every launch. Requires
gnustep-gui 0.32 or later. Tested with the carried libs-back
`carry-0.32.0.4`, as alpha8 was. Apps on alpha8 should move to it.

**Controls**
- A colour well in a toolbar, wider than tall, is WinUI's colour
  DropDownButton, as Paint's and the Toolkit's ColorPickerButton: a small
  rounded swatch at the start and the drop-down chevron at the end; it
  still opens the colour panel (#151, ScreenshotTool's redesign). A well
  in a form stays the swatch button. QuirkProbe `color-well-drop-down`.

**Fixes**
- Switching tabs moved a snapped window 7px (#153): the selected tab's
  window went through libs-gui's on-screen constraint. When neither tab
  is maximized, the selected tab now takes the previous one's exact
  window rect. QuirkProbe `window-tab-takes-exact-rect`.
- A window whose toolbar sits in the menu bar's row came back the
  toolbar's height (32px) shorter at every launch (#155): its saved frame
  left the toolbar out, though it adds no row of its own. The theme's
  saved frames count it now. Frames saved by older builds are already
  short; they stop shrinking but don't grow back. QuirkProbe
  `toolbar-in-menu-bar-saved-frame`.

## 0.1.0-alpha8 (2026-10-15)

A fix and a refinement. Markdown Viewer crashed (a stack overflow) at
125% and 150% on the DPI-aware carried backend, at launch at 125% and on
a new tab or typing at 150%. It needs a gnustep-gui with upstream
3f5efad1b's -_autohideScrollers, which Markdown Viewer ships; it isn't
new in alpha7 (alpha5 and alpha6 crash too). ScreenshotTool, whose
gnustep-gui lacks that commit, isn't affected. And a window's default
(Return) button no longer draws as a second accent button beside one the
app marked accent, as in the Adwaita theme. Requires gnustep-gui 0.32 or
later. Tested with the carried libs-back `carry-0.32.0.4`, as alpha7
was. Apps on alpha7 should move to it.

**Controls**
- A window's default (Return) button is drawn as a regular button while
  a visible button in the window asks for the accent
  (`-setGSThemeStyle: @"accent"`): ScreenshotTool's Open... beside its
  accent Take Screenshot (#147). Return still presses it. The Adwaita
  theme has the same rule. QuirkProbe `default-button-yields-accent`.

**Fixes**
- At 125% and 150% on the DPI-aware carried backend a scroll view whose
  auto-hiding scroller sat at its threshold tiled itself without end and
  overflowed the stack: Markdown Viewer crashed at launch at 125% and on
  a new tab at 150% (#145). Setting the scroller's frame snapped the clip
  view to the pixel grid, the scroll was reflected and the scroller
  flipped, tiling again. The theme's tile allows one nested tile (a
  scroller shown or hidden) and drops deeper ones. QuirkProbe
  `scroll-view-tile-settles`.
- With overlay scrollers, libs-gui master's auto-hiding (3f5efad1b,
  which Markdown Viewer ships) counted a shown scroller's width twice, so
  the scroller flipped on every layout near its threshold and typing at
  150% slowed to seconds a line (#145). The theme decides it as overlay
  scrollers need: the document larger than the clip view.

## 0.1.0-alpha7 (2026-10-15)

Window tabs from the start, as Notepad and Terminal open: on by default,
an app that tabs shows its tab strip with one tab and a "+", and with
the menus behind "..." the "..." sits beside the "+", as in Terminal.
Fixes from trying it in Markdown Viewer and ScreenshotTool: submenus
beside their item, menus closing as the window moves, no flash on "+",
compact controls in the single row, per-app defaults under the app's
bundle identifier, and the segmented control. Accent buttons without a
Return key: `-setGSThemeStyle: @"accent"`, as the Adwaita theme has it.
Requires gnustep-gui 0.32 or later. Tested with the carried libs-back
`carry-0.32.0.4` (`danjboyd/libs-back`), as alpha6 was; tabs sit in the
title bar only with it (a stock libs-back gives them a row of their
own). Apps that use NSWindow's tabbing API (Markdown Viewer) get tabs
from this release; `WinUIThemeWindowTabs NO` turns them off.

**Controls**
- Accent buttons without a default button's Return:
  `-[NSButton setGSThemeStyle: @"accent"]` (or on its cell), a
  theme-neutral name the Adwaita theme also implements; any other value
  is a regular button. ScreenshotTool's Copy uses it (ScreenshotTool#221).
  QuirkProbe `button-style-accent`.

**Window tabs**
- Window tabs are on by default (#72): apps that use NSWindow's tabbing
  API (ObjcMarkdown) get WinUI's TabView, in the title bar with the
  carried libs-back. `WinUIThemeWindowTabs NO` turns them off.
- A window that can be a tab shows its tab strip with one tab and a
  "+", as Notepad and Terminal open (#133); the shared code showed it
  only from the second tab. That's a titled window, not a panel, whose
  tabbing mode isn't Disallowed, with something answering
  `-newWindowForTab:`. Hide Tab Bar (`-toggleTabBar:`) still hides it.
  QuirkProbe `window-single-tab`.
- Selecting a tab (a click, the "+", Ctrl+Tab) shows the new tab's
  window before the old one goes, so the window no longer vanishes for a
  moment (#137). A new tab's window (the "+") is set up behind the old
  one and brought forward 0.1s later, once the app has laid it out and
  it has drawn: shown at once, Windows drew its own title bar over blank
  content first. Windows' show and hide animations are off for the swap.
  QuirkProbe `window-tab-switch-shows-first`.

**Chrome**
- A user default for one app (`defaults write <bundle id> WinUIThemeMenuStyle
  more`, or `GSThemeToolbarInMenuBar`) applies: the theme read the domain
  named after the process, where NSUserDefaults names it after the app's
  bundle identifier when it has one (#139).
- In the menu bar's row a toolbar item's own view (a segmented control, a
  push button) is a compact 24pt control, 4pt clear of the row's top and
  foot, and a compact segmented control's icons are 16pt, as the row's
  own; they kept their height and met the title bar (#140, ScreenshotTool's
  tools and Copy). QuirkProbe `toolbar-in-menu-bar-views`.
- With `WinUIThemeMenuStyle = more`, tabs in the title bar (the carried
  libs-back) and no toolbar showing, the "..." sits in the title bar right
  after the tabs' "+", as Windows Terminal has its menu, and the menu
  bar's row goes (#134). QuirkProbe `menu-style-more-title-bar`.

**Menus** (#136)
- A submenu opens beside the item that opened it, its first item level
  with that item, as on Windows; libs-gui put its top at the parent
  menu's top, so the "..." flyout's Help and a context menu's last
  submenu were reached across their siblings. At the screen's right edge
  it opens to the left; at the foot it moves up. QuirkProbe
  `menu-submenu-beside-item`.
- Heading from an item to its open submenu, the pointer may cross the
  item's siblings: they take over only once it rests on them (0.3s), the
  "safe triangle" towards the submenu. QuirkProbe `menu-submenu-aim`.
- Dragging or resizing a window closes its open menus and flyouts, as a
  press outside them does; they stayed behind on the screen. QuirkProbe
  `menu-closes-on-window-move`.

**Controls**
- A segmented control's label and its selection pill share a centre: in
  an end segment wider than its label, the pill sat under the label's
  start (#138, Markdown Viewer's Read/Edit/Split). QuirkProbe
  `segment-label-centred`.
- Every segment's label is in the primary text colour, as the Toolkit's
  Segmented control draws them and as the segments' icons already were;
  unselected labels were grey (#141). QuirkProbe
  `segment-unselected-label-colour`.

## 0.1.0-alpha6 (2026-10-15)

New chrome for apps that ask for it: the toolbar in the menu bar's row,
as Notepad and Paint have it, and menus behind a "..." button, as Edge
and File Explorer have them. Also slider ticks, paused and error
progress, the alert's scale-in and a scroller fix at 150%. Requires
gnustep-gui 0.32 or later. Tested with the carried libs-back
`carry-0.32.0.4` (`danjboyd/libs-back`), as alpha5 was. Both kinds of
chrome are off unless an app's Info.plist or a user default turns them
on; ObjcMarkdown already declares `GSThemeToolbarInMenuBar`, so it gets
one row when it moves to this release.

**Chrome**
- Single-row chrome (#91): an app that declares `GSThemeToolbarInMenuBar`
  in its Info.plist gets its toolbar in the menu bar's row, as Notepad
  and Paint have it:
  - the menu titles first, then icon-only 32pt commands named by tool
    tips;
  - the toolbar folds into its ">>" before the menus fold;
  - the content keeps its size;
  - a user default overrides the app, and a change applies to open
    windows.

  ObjcMarkdown already declares it. QuirkProbe `toolbar-in-menu-bar`,
  `toolbar-in-menu-bar-off`.
- Menus behind "..." (#130): `WinUIThemeMenuStyle = more` in an app's
  Info.plist (or as a user default) folds the menu bar into its "..."
  See more button, as Edge and File Explorer have no menu bar:
  - the button opens a menu flyout with the app's menus as submenus;
  - a toolbar shares the row, its commands first and the "..." at the
    row's end, as CommandBar's;
  - Alt, F10 and Alt plus a menu's first letter reach the menus as
    before; key equivalents are unchanged;
  - `menubar` is the default, and a change applies to open windows.

  QuirkProbe `menu-style-more`, `menu-style-more-toolbar`.

**Controls** (#105)
- Sliders draw their tick marks (`-setNumberOfTickMarks:`), as WinUI's
  TickBar; libs-gui kept them but drew none. QuirkProbe `slider-ticks`.
- Progress bars can show a paused or failed task, as WinUI's ProgressBar
  does: `-[NSProgressIndicator setGSThemeState:]` with `@"paused"` or
  `@"error"`. It's a theme-neutral name; ask `-respondsToSelector:`
  first. QuirkProbe `progress-states`.

**Motion** (#105)
- Alerts open as WinUI's ContentDialog does: their content scales from
  105% to 100% about its centre over 250ms, opaque after 83ms. It's a
  snapshot of the drawn content shown scaled over it, removed at the
  end; a layered window's alpha can't scale the window. QuirkProbe
  `motion-dialog-scales`.

**Fixes**
- At a fractional window scale (a 150% monitor on the DPI-aware carried
  backend) a scroll view showed its overlay indicator over content at
  rest after its first display: the clip view's snap to the pixel grid
  was taken for a scroll. QuirkProbe `scroller-hidden-at-rest` in the
  `scaled-150` configuration.

**Testing**
- QuirkProbe sets centre and right alignment as the running gui numbers
  them, so it runs clean on libs-gui master too.

## 0.1.0-alpha5 (2026-10-15)

One fix for alpha4 on a scaled display. Requires gnustep-gui 0.32 or
later. Tested with the carried libs-back `carry-0.32.0.4`
(`danjboyd/libs-back`), as alpha4 was. Apps on alpha4 should move to it,
above all those on the carried, DPI-aware backend.

**Fixes**
- At 125% and 150% on the DPI-aware carried backend, an item after a
  flexible space went into the toolbar's ">>" menu with the row half
  empty (ScreenshotTool's Copy, found by the ScreenshotTool session).
  libs-gui rounds the space's frame to device pixels, a fraction of a
  point past the toolbar's width, and its own fit test then fails; the
  space gives the excess back. alpha3 didn't show it: its process was
  DPI-unaware, so the gui drew at 1.0. QuirkProbe
  `toolbar-flexible-space-scaled`.

## 0.1.0-alpha4 (2026-10-14)

Shadows, per-monitor DPI, Mica and title-bar tabs (which came after
alpha3), the rest of #105's motion and controls, the date picker's gaps,
context menus at the screen's edges, and fixes for scaled displays and a
second monitor found on two-monitor VMs at 125% and 150%. Requires
gnustep-gui 0.32 or later. Tested with the carried libs-back
`carry-0.32.0.4` (`danjboyd/libs-back`), which the title bar, shadows,
per-monitor DPI and the second-monitor fixes need; see "Requirements" in
`README.md`. Apps on alpha3 should move to it with `carry-0.32.0.4`.

**Motion** (#105)
- A radio's dot grows in as it's checked and shrinks away as another
  takes the check (167ms).
- A toggle switch's knob is 14px under the pointer and stretches to
  17x14 while it's held, towards the side it will go; the switch flips
  on a release over it, as WinUI's does (libs-gui flipped it on the
  press).
- List rows' and menu items' pointer-over fills fade in and out over
  83ms, the old row or item fading as the new one comes up.
- An overlay scroll bar eases between the 2px indicator and the
  expanded bar (167ms).
- Menus, pop-up lists and context menus slide in from the side they
  open on: down below the pointer or the menu bar, up when they open
  above it; a submenu slides in from beside its menu; combo box lists
  fade and slide in too.
- QuirkProbe `motion-radio-dot-grows`, `motion-row-hover-fades`,
  `motion-switch-knob-stretches`; menu-item fades checked in ObjcMarkdown
  (the probe's offscreen menus don't redraw highlighted items through
  the theme).

**Controls**
- A combo box's list is WinUI's ComboBox drop-down: a flyout with the
  menu's fill, border, shadow and rounding, as wide as the combo box,
  32px items with their text 12px in, against the field's edge (#105).
- A control that appears under a still pointer shows its pointer-over
  fill at once; one whose window moved or resized under the pointer (a
  caption button as the window restores) loses it (#105). QuirkProbe
  `hover-appears-under-pointer`.
- The combo box list's selected item has the accent pill: the list's
  window never becomes key, so the pill was the inactive grey (#105).
  QuirkProbe `combo-list-selection-accent`.
- Browser rows get the hover fill under the pointer, fading in and out
  over 83ms, as lists do (#58, #105). QuirkProbe `browser-row-hover`.
- Box titles are WinUI's BodyStrong at the body size (14px times the
  text size), and the box lays its title out for it; libs-gui gave every
  box the small system font. An app's own title font stays (#27, #105).
  QuirkProbe `box-title-size`.
- **Date picker** (#56, #105):
  - a picker with a date and a time gives each field its own pointer-over
    and pressed state; they lit together;
  - the flyout's column under the pointer shows LoopingSelector's up and
    down buttons over its ends (34px, an 8px caret), a step each;
  - a calendar-style picker with time elements has a TimePicker field
    under the calendar; only the calendar showed.
  - QuirkProbe `date-picker-field-hover`, `date-picker-flyout-arrows`,
    `date-picker-calendar-time`.
- Toolbar separators are WinUI's AppBarSeparator, a solid 1px divider
  line; libs-gui drew a dashed image (#105). QuirkProbe
  `toolbar-separator`.
- **A Windows text size change reaches open windows**: controls, table
  cells, box titles, tab views and plain text views at the theme's sizes
  take the new ones, tables at the theme's row height the new height, and
  menus resize. Only controls made afterwards changed. Fonts and sizes an
  app chose stay, as do frames (#105). QuirkProbe `live-text-size`.

**Menus**
- **Context menus flip at the screen's edges**, as Windows' do: one that
  would run off the right edge opens to the left of the pointer, one that
  would run off the foot opens upwards, sliding in from that side (#105).
  QuirkProbe `context-menu-edges` (with `-Pointer`).
- **A click on an item with a submenu** opens the submenu and leaves the
  menus open, as on Windows; libs-gui closed every menu. Found with real
  clicks in Gorm's Tools > Palettes (#19). QuirkProbe
  `menu-submenu-click-stays-open` (real clicks, with `-Pointer`).

**Windows**
- **Context menus stay open after a right-click**, as Windows' do, and
  the release picks nothing. They slide into place with their corner
  under the pointer, so the items moved under a pointer that hadn't, and
  Windows sends the release into the menu's window, on its first item;
  either ended tracking, and a real right-click in ObjcMarkdown's editor
  closed the menu 3 times in 5. The opening release is now dropped while
  the pointer stays where it pressed: 10 in 10 stay open. QuirkProbe
  `context-menu-click-stays-open` (real right-clicks, with `-Pointer`).
- **Mica with the theme's title bar:** DWM drew its own caption buttons
  over the theme's (doubled glyphs), because the frame reached into the
  client area from the top; it now reaches in from the bottom. Found with
  real input in ObjcMarkdown. QuirkProbe `mica-chrome` compares the close
  button's ink on the screen with and without Mica.
- Menus, tool tips, pop-up lists, flyouts and the date picker's flyout
  have Windows' shadow, with the carried libs-back (`carry-0.32.0.2`),
  which gives a borderless window a frame for DWM's shadow when the gui
  asks for one (`-setHasShadow:`); DWM also rounds them on Windows 11 with
  a GPU. A stock libs-back ignores the request (#39). QuirkProbe
  `menu-popup-shadow`.
- **Display scaling:** with the carried libs-back (`carry-0.32.0.3`) the
  theme makes apps per-monitor DPI aware (`GSBackDPIAware` in its
  `GSThemeDomain`): on a 125% or 150% display gnustep-gui draws each
  window sharp at its monitor's scale, where Windows stretched it
  blurred, and a window moved to a monitor with another scale takes the
  size Windows suggests. The theme draws in points then, letting the gui
  scale. A stock libs-back stays DPI-unaware (#105). QuirkProbe
  `dpi-per-monitor-aware`.
- **Window tabs in the title bar:** with the carried libs-back, window
  tabs (`WinUIThemeWindowTabs`) sit in the theme's title bar after the
  app's icon, as Notepad's do, with the row beside them left to drag the
  window by; the row takes the strip's colour, and the tabs narrow to fit
  rather than run under the caption buttons. Captions are 40px while tabs
  are on. A stock libs-back keeps the bar above the content (#83).
  QuirkProbe `window-tab-bar`, `window-tab-title-bar-hit-test`.
- **Mica:** on Windows 11 22H2 and later, main and document windows show
  Windows' Mica backdrop through the title bar, menu bar and toolbar,
  which leave their background transparent, with the content solid, as
  Windows 11's apps do; caption, menu bar and toolbar hover fills are
  WinUI's translucent ones over it. Not panels, dialogs or alerts, high
  contrast or with transparency effects off; `WinUIThemeMica NO` turns it
  off. Works with a stock libs-back (#47). QuirkProbe `mica-chrome`.
- **Tool tips on a scaled display** hold their text: libs-gui gives the
  tip's size in points as its frame, in pixels, so the padded tip was
  too small by the scale and clipped its text. QuirkProbe
  `tooltip-scaled`.
- **The theme's title bar on a scaled display** (found on a two-monitor
  VM at 125% and 150%): the menu bar and content started half a caption
  too high, over the title and caption buttons, and the top of the menu
  titles dragged the window. The caption's height (points) now counts in
  the window's offsets (pixels) at the screen's scale, and the content
  meets the caption's foot exactly (#105). QuirkProbe
  `client-caption-row-scaled`.
- **Flyouts on a scaled display:** the date picker's flyout opened about
  110px too high at 150%, and a combo box's list showed 2 of its 3 rows;
  both are now placed in pixels from their size in points (#105).
  QuirkProbe `date-picker-flyout-scaled`, `combo-list-scaled`.
- **A window that fills the screen keeps its caption** when it gets a
  menu bar or toolbar: libs-gui sized the decoration for a taller window
  that the screen didn't allow, so the caption lay above the window and a
  gap opened above the content (ThemeDemo at 125% and 150%, any window
  as tall as the screen at 100%). QuirkProbe
  `decoration-fits-tall-window`.
- **A second monitor:**
  - tool tips open on the monitor the pointer is on; libs-gui kept them
    on the main screen;
  - with the carried libs-back `carry-0.32.0.4`, each monitor's frame is
    flipped against the primary's height, as window coordinates are, so
    on a monitor shorter than the primary (or not level with it) windows
    find their screen and its scale; menus and pop-up lists drew at the
    primary's scale there;
  - `carry-0.32.0.4` also keeps a window the gui moved to another monitor
    at the size the gui gave it, where `WM_DPICHANGED` shrank reused menu
    panels by the ratio of the scales (menu text cut off);
  - and turns hinted glyph metrics off for a DPI-aware app, as libs-back
    already did under `GSScaleFactor`: text views at 125% and 150%
    spaced some words unevenly.

**Testing**
- `Invoke-QuirkProbe.ps1 -Backend DIR` and `Invoke-ThemeDemoScript.ps1
  -Backend DIR` run on a libs-back bundle of one's choosing, such as the
  carry build, copied into the test home, without replacing MSYS2's.
- Checked on temporary OCI Windows Server 2025 VMs with two monitors
  (1920x1080 at 150% and 1280x800 at 125%): drags and Win+Shift+Arrow
  between them rescale windows sharply; the caption, menus, pop-up
  lists, combo lists, date flyouts, tool tips and text views are right
  on both.

**Known issues**
- **A second monitor:** the first menu shown after launch can have a
  dark strip on its right until it opens again; a pop-up list on a
  monitor at another scale from the one it last opened on is narrower
  than its button; a window grows by a few pixels each time it moves to
  another monitor and back.
- **Minimum and maximum sizes** an app gives in points
  (`-setMinSize:`) are taken as pixels on a scaled display, as
  gnustep-gui treats frame sizes; `-setContentMinSize:` is scaled.
- **Motion:** alerts fade but don't scale as WinUI's ContentDialog does.
- **Unchecked on a GPU:** Mica's blur, and DWM's rounding of menus, tool
  tips and flyouts.
- Window tabs stay off by default (#72); paused and error progress and
  slider tick marks wait on an API decision.

## 0.1.0-alpha3 (2026-10-13)

The fix for alpha2's stack overrun, measured agreement with WinUI 3's
controls, more motion, and menus that never take the focus. Every app
built with alpha2 should move to it. Requires gnustep-gui 0.32 or later.
Tested with the carried libs-back `carry-0.32.0.1`
(`danjboyd/libs-back`), which the title bar needs; see "Requirements" in
`README.md`.

**Measured against WinUI**
- `Compare-Reference.ps1` finds no measurement out of tolerance in light
  or dark (#105):
  - The light window is SolidBackgroundFillColorBase, #F3F3F3, a WinUI
    window's page; it was #F9F9F9.
  - Button, combo box and text box borders lie over the window, not the
    control's fill, as WinUI's do; in dark mode the lighter edge is the
    top.
  - Button titles sit in the middle; they were 2px low.
  - The slider thumb is 22px and centred on the track, around a 10px dot
    (14px under the pointer, 8px pressed).

**Motion** (#105)
- Pressed fills fade in and out over 83ms, as hover fills do: buttons,
  pop-ups, combo boxes, checkboxes and radios.
- A toggle switch's knob slides across and its track cross-fades; a
  checkbox's tick draws in (167ms).
- A menu bar's menus, context menus, pop-up lists and flyouts slide 8pt
  down into place as they fade in; alerts fade in.

**Windows**
- Menus and tool tips are owned by the app's main window and are never
  activated, so the window you were typing in keeps the focus; alerts are
  owned by it and have no taskbar button of their own, as a Windows
  message box hasn't (#30).
- A dialog or panel that can't be resized has no maximize button: libs-
  back's `setmaxsize` toggled it on. Minimize and maximize follow the
  window's style mask and maximum size (#67).

**Menus**
- Redo shows Ctrl+Y, as on Windows, and Ctrl+Y redoes; the app's
  Ctrl+Shift+Z still does. Left alone when something else has Ctrl+Y
  (#92).
- In high contrast an open pop-up marks its selected item in Highlight,
  with its title and pill in HighlightText, as WinUI's ComboBox does
  (#82).
- A focused, empty text field keeps its placeholder behind the caret until
  the first character, and shows it again when the text is deleted, as
  WinUI's TextBox does (#102).

**Fixes**
- A disabled toolbar item's icon stays dimmed when its button redraws on
  its own; it darkened until it looked enabled (#110).
- Reading Windows' "Animation effects" setting overran the stack by three
  bytes, which could stop an app with "stack smashing detected" when a
  hover faded.
- A push button no longer sets its title again each time it's drawn,
  which asked for another redraw every time.

**Documentation**
- `README.md` has a "Requirements" section: gnustep-gui 0.32, and the
  carried libs-back, what needs it and what a stock libs-back does
  instead.

**Known issues**
- **Motion:** no list-row or menu-item hover fades, radio dot, pressed
  switch stretch, side-opening flyouts, scroll bar rail transition,
  indeterminate ProgressBar or ProgressRing yet; alerts fade but don't
  scale (#105).
- **Menus** never take activation (#30); a real click on a menu item is
  unchecked here, as only synthesized and pointer-moving checks ran.
- **Windows:**
  - The title bar needs the carried libs-back; a stock libs-back keeps
    Windows' caption.
  - libs-back's windows are DPI-unaware, so a window doesn't rescale on a
    monitor with a different scale.
  - No Mica backdrop (#47).
  - Window tabs are off by default (#72), and not in the title bar (#83).
- **Printing:** GNUstep's Windows printing sends PostScript, which most
  printers can't read. `+[NSPageLayout pageLayout]` can't load its panel on
  Windows with gui 0.32.
- Menu and tool-tip rounding and shadows, and Snap, are unchecked on real
  Windows 11 hardware with a GPU.

## 0.1.0-alpha2 (2026-10-12)

Menu bar keyboard access, Windows' print and page setup dialogs, popover
flyouts, Windows-style window and alert captions, the theme's own title
bar, and the first motion. Requires gnustep-gui 0.32 or later; the title
bar also needs the carried libs-back below.

**Menus and keyboard**
- **Menu bar from the keyboard:** Alt alone or F10 selects the first
  title and underlines the access keys; arrows, Enter, access keys and Esc
  work as in Win32 menus, and Alt+letter opens a menu unless an item has
  it as its shortcut (#78).
- **Overflow:** a bar too narrow for its titles folds the rest into a
  "..." button whose menu holds them, reachable from the keyboard too
  (#77).

**Dialogs**
- **Print:** Windows' print dialog is seeded from the operation's
  `NSPrintInfo`, and the printer, copies, collation, page range, paper and
  orientation chosen go back into it; Cancel cancels (#69).
- **Page setup:** Windows' page setup dialog, from
  `-[NSApplication runPageLayout:]` and `NSDocument`'s.
- **Fallbacks:** GNUstep's panels stay where Windows' can't do what the
  app asked: an accessory view, or a delegate that filters or checks names
  (#20). `WinUIThemeNativeFileDialogs NO` and `WinUIThemeNativePrintDialogs
  NO` keep them always.
- **File types:** an Open dialog shows every allowed type at once, under
  "All supported files", with a filter per type named from the registry
  (#76).

**Windows**
- **Title bar:** with a libs-back that leaves the caption to the gui
  (`GSBackClientDrawsCaptions`, in `danjboyd/libs-back`'s `carry` branch,
  `carry-0.32.0.1`), the theme draws WinUI's title bar: the app's icon,
  the title and the 46x32 caption buttons, in light, dark and the contrast
  themes. Windows keeps the frame, Snap, Snap Layouts and the system menu.
  A stock libs-back keeps Windows' caption (#83). QuirkProbe
  `client-caption-row`, `client-caption-hit-test`,
  `client-caption-no-system-menu`.
- **Window titles:** a document window is captioned "README.md - App"
  (the app's `CFBundleDisplayName`, then `CFBundleName`), with "*" before
  it while edited, where GNUstep showed "README.md  --  ~/folder" (#33).
  `[window title]` is unchanged. QuirkProbe `window-title-document`,
  `window-title-app-set`.
- **Alerts:** an alert libs-gui left as "Alert", "Critical",
  "Information" or blank is captioned with the app's name (#79). QuirkProbe
  `alert-caption-app-name`.
- **Popover panels:** a panel whose class adopts `GSThemePopoverPanel` is
  drawn as a WinUI flyout, owned by the main window and kept out of the
  taskbar and Alt+Tab (#101, part of #30). The theme declares
  `GSThemeDrawsPopoverPanels`.
- **Window tabs:** redone on the reviewed shared gnustep-window-tabbing
  code (`4cb1b63`) with its three Windows fixes; still off by default
  (`WinUIThemeWindowTabs`, #72).

**Motion**
- **Hover fades:** buttons, pop-ups, combo boxes, checkboxes, radios, text
  boxes and the caption buttons fade their pointer-over fills over WinUI's
  83ms instead of switching (#105).
- **Opening fades:** menus, tool tips and popover flyouts fade in over
  about 167ms.
- Both follow Windows' "Animation effects" setting; the
  `WinUIThemeAnimations` default overrides it. QuirkProbe
  `motion-hover-fades`, `motion-opens-fade-in`.

**Fixes**
- The font panel's browser titles are upright WinUI section labels (#74).
- Split view dividers are WinUI's hairline, without NeXT's dimple (#75).
- Checkboxes with the box after the title draw it there (#80); a small
  checked radio keeps its accent ring (#81).
- Segmented controls, sliders and text fields report a push button's
  height from `-cellSize` (#86).
- Toolbar icons draw at 20pt without resizing the app's images (#89).
- `toolTipColor` and `toolTipTextColor` are the flyout's, as the theme's
  tips (#95).
- An autoresizing table fits beside a scroll bar that keeps its strip (high
  contrast, classic scroll bars) instead of running under it (#103).

**Testing**
- QuirkProbe runs in a home directory of its own, so it neither reads nor
  writes the user's GNUstep defaults; the checks that move the real
  pointer run only with `-Pointer` (#98).
- `Tests/Scripts/Invoke-DialogCheck.ps1` drives the native dialogs.
- `Tests/Scripts/Compare-Reference.ps1` measures a specimens page in the
  WinUI 3 reference app and ThemeDemo, light and dark (#105).

**Known issues**
- **Measured against WinUI** (`Compare-Reference.ps1`): button titles sit
  2px low; button, combo box and text box strokes are lighter in light and
  brighter in dark than WinUI's; the slider thumb is 2px short. The light
  window background is #F9F9F9 where WinUI's page is #F3F3F3.
- **Motion** covers hover fills and opening fades only: no pressed fades,
  switch knob, checkbox tick, flyout slide or dialog entrance yet (#105).
- **Printing:** GNUstep's Windows printing sends PostScript, which most
  printers can't read. `+[NSPageLayout pageLayout]` can't load its panel on
  Windows with gui 0.32.
- **Windows:**
  - The title bar needs `danjboyd/libs-back`'s `carry` build
    (`carry-0.32.0.1`); a stock libs-back keeps Windows' caption.
  - Dialogs and panels get a maximize button, from libs-back (#67).
  - Menus and tool tips still lack an owner and WS_EX_TOOLWINDOW (#30).
  - Window tabs are off by default (#72), and not in the title bar (#83).
- **Fidelity:**
  - In high contrast an open pop-up doesn't mark its selected item (#82).
  - A focused text field hides its placeholder (#102).
  - Redo is Ctrl+Shift+Z, not Ctrl+Y (#92).
- Menu and tool-tip rounding and shadows, and Snap, are unchecked on real
  Windows 11 hardware with a GPU.

## 0.1.0-alpha1 (2026-10-08)

The first tagged release, covering the Adwaita parity work (#50, phases A
to J) and the fixes since. Requires gnustep-gui 0.32 or later.

**Controls**
- **Buttons:** WinUI's Button and AccentButton, with hover, pressed and
  disabled states, an elevation border and regular-weight titles (#38).
  The default button's title shows on its accent fill (#53). No glossy
  highlights (#10). 4px control and 8px overlay corners (#35).
- **Text input:** TextBox chrome with an accent underline on focus (#37).
  AutoSuggestBox search fields (#9). ComboBox pop-ups and combo boxes
  (#40, #8).
- **Toggles:** checkboxes and radios in every palette (#5), and the
  ToggleSwitch (#6).
- **Range controls:** Slider (#41), ProgressBar and ProgressRing (#42),
  steppers (#7).
- **Other controls:** Segmented control (#48), SelectorBar tab views (#49),
  the colour button (#26), DatePicker, TimePicker and CalendarView (#56),
  and level indicators as ProgressBar and RatingControl (#57).
- **Boxes and forms:** NSBox as cards, and NSForm entries as TextBoxes
  (#27).
- **Sizing:** `-sizeToFit` and `-cellSize` follow the theme's drawing (#14).

**Lists, menus and windows**
- **Tables and outlines:** WinUI defaults (#28), a subtle selection with an
  accent pill (#43), selected rows readable in every palette (#66), headers
  drawn once (#3), and outline chevrons placed before the title (#51).
- **Browsers:** NSBrowser columns as WinUI lists (#58).
- **Scroll bars:** WinUI's thin rail, overlaid and auto-hidden (#29). They
  sit on the trailing edge (#4), and draw over content that redraws itself
  (#87).
- **Menus:** MenuFlyout menus (#39), with Windows conventions: no
  application menu, About in Help, Exit in File (#24). Pop-ups stay open
  after the click that opens them (#54). A window made after launch gets
  the menu bar (#1).
- **Toolbars:** WinUI CommandBar-style toolbars (#21).
- **Alerts and tool tips:** alerts laid out as ContentDialog (#23), and
  tool tips as WinUI's ToolTip (#22).
- **Focus:** WinUI's focus visual, shown after keyboard navigation (#36).
- **Images:** template and symbolic images tinted with the text colour
  (#25, #64).

**Appearance and settings**
- **Palette:** WinUI 3 light and dark, with Windows' accent palette (#34).
- **High contrast:** the active Windows contrast theme's system colours
  (#45). `--contrast-theme` loads one for testing.
- **Type:** the Segoe UI Variable type ramp, with Semibold for bold (#44).
  Wrapped labels show all their lines (#15). Text alignment follows
  libs-gui's numbering (#13).
- **Live settings:** theme, accent, contrast and text size follow Windows
  while an app runs (#46).
- **Metrics:** compact metrics for Gorm and nib apps, with
  `WinUIThemeMetrics` to override (#31). A Gorm palette of controls at
  WinUI's sizes is in `Palettes/WinUI` (#32).
- **Window tabs:** Apple's `NSWindow` tabbing API, drawn as WinUI's
  TabView. It's off unless `WinUIThemeWindowTabs` is YES, until checked
  with ObjcMarkdown (#72).

**Under the hood**
- GSTheme override hooks (#12), which reach subclasses through an
  original-method helper (#2). The build works without the gnustep CLI
  (#11).
- QuirkProbe: about 120 pixel and geometry checks in eight configurations
  (#16).
- ThemeDemo: fixes and new surfaces (#18), and scriptable commands for
  captures (#17).
- Licensed LGPL-2.1-or-later (#62).

**Known issues**
- **Dialogs:** open and save dialogs show one file type at a time (#76).
  The print panel drops the printer, copies and page range (#69). The
  native dialogs haven't been verified at run time (#20).
- **Menu bar:** no keyboard access (#78), and menus past a narrow window's
  edge can't be reached (#77).
- **Windows:**
  - Dialogs and panels get a maximize button, from libs-back (#67).
  - Popup windows lack WS_EX_TOOLWINDOW and an owner (#30).
  - Document titles aren't Windows-style (#33).
  - Window tabs are off by default (#72), and not in the title bar (#83).
- **Fidelity:**
  - The font panel's browser titles are upside down (#74).
  - Split view dividers are dark grey with NeXT's dimple (#75).
  - Alerts are captioned "Alert" (#79).
  - Checkboxes with the box after the title draw it first (#80), and a
    small checked radio looks empty (#81).
  - In high contrast an open pop-up doesn't mark its selected item (#82).
  - `cellSize` under-reports some heights (#86).
  - The toolbar resizes the app's own images (#89).
