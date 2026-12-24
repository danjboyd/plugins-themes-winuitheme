# The real-PC session: a runbook for gate 3 (#183, #184)

These are the checks that only a person at a real Windows 11 PC can do: a GPU, a real mouse and keyboard, and Windows Settings itself. Together they close RELEASE_READINESS.md gate 3 (#183, #184) and the five real-PC checks added on 2026-12-21. Work through them in order, in one sitting of about 90 minutes.

This VM can't do them. It has no GPU and one monitor, it blocks SendInput mouse buttons, and GNUstep apps must not run on it, because they write port names to HKCU. Use the separate test machine (#8635) or your own PC.

## Before you start (10 min)

1. **Machine:** Windows 11 23H2 or later, with a GPU (DWM composition on) and a mouse. Two monitors at different scales (100% and 150%) are needed only for section 7.
2. **Install:**
   - MSYS2 with the CLANG64 GNUstep packages, as in Docs/WINDOWS_BUILD.md;
   - the carried libs-back the release is tested with, carry-0.32.0.N, which apps ship (ask #567).
3. **Build the theme and ThemeDemo** from the release's tag, from the repo root:
   ```powershell
   powershell -ExecutionPolicy Bypass -File Scripts/Build-ThemeBundle.ps1
   powershell -ExecutionPolicy Bypass -File Scripts/Install-ThemeBundle.ps1
   powershell -ExecutionPolicy Bypass -File Scripts/Build-ThemeDemo.ps1
   ```
4. **Real app:** one real app on the same release: Markdown Viewer, ScreenshotTool or Invito Agent Workforce.
5. **Screenshots:** use Win+Shift+S. Save each one as `<section>-<step>-<light|dark>.png` in one folder, and note PASS or FAIL with one line per step in `results.txt` in that folder.
6. **Starting state:** Settings > Personalization > Colors: app mode **Light**, accent **Automatic** off, and the default blue accent.

Run ThemeDemo with:
```powershell
powershell -ExecutionPolicy Bypass -File Scripts/Run-ThemeDemo.ps1
```

## 1. Rounding and shadows with a GPU (#183, 10 min)

In ThemeDemo, Commands page, light, then repeat in dark:

| Step | Do | Pass when |
|---|---|---|
| 1.1 | Open a menu from the menu bar | 8 px rounded corners, a soft DWM shadow on all four sides, no square black corners |
| 1.2 | Open a submenu | Same rounding and shadow; the submenu overlaps its parent's edge by 4 px or less |
| 1.3 | Hover a toolbar button for 1 s | The tool tip has 4 px rounded corners and a shadow |
| 1.4 | Right-click a text field | The context menu is rounded and shadowed, at the pointer, and flips at the screen's bottom-right corner |
| 1.5 | Open a pop-up button and a combo box list, at 100% and then at 150% (Settings > Display > Scale) | Corners, item height (32 px at 100%) and hover as WinUI's MenuFlyout (from the 12-21 list) |

## 2. Snap and window tabs (#183, 10 min)

| Step | Do | Pass when |
|---|---|---|
| 2.1 | ThemeDemo's main window: Win+Left, then Win+Right, then Win+Up | The window snaps to the half or full screen; the title bar and caption buttons redraw at the new size with no gap or stale strip |
| 2.2 | Hover the maximize button | The Snap layouts flyout appears (Windows 11 only with a real caption) |
| 2.3 | Open two documents so the window shows tabs, then Win+Left | The tabbed window snaps as one; the tab row stays in the title bar |
| 2.4 | Drag a tab out to make its own window, then snap that window | A new window that snaps normally |
| 2.5 | Click a tab's close button 5 times quickly on 5 tabs | Each click closes exactly one tab (#165) |

## 3. Live settings from Windows Settings (#184, 15 min)

Keep ThemeDemo **and** the real app open throughout. Don't relaunch either one.

| Step | Do in Settings | Pass when, in both apps, within 1 s |
|---|---|---|
| 3.1 | Personalization > Colors > app mode: Dark | Windows, menus and controls turn dark; text stays readable |
| 3.2 | App mode back to Light | They turn light again |
| 3.3 | Accent colour: pick red (row 1) | Default buttons, selection, the focus ring and switches turn red |
| 3.4 | Accent: back to the default blue | Back to blue |
| 3.5 | Accessibility > Contrast themes: Night sky, Apply | Every surface takes the contrast theme's colours (black background, yellow or white text); nothing stays light |
| 3.6 | Change the contrast theme to Desert, Apply | The colours follow to Desert without a relaunch (#45) |
| 3.7 | Contrast themes: None, Apply | The normal light look returns |
| 3.8 | Accessibility > Text size: 125%, Apply | Text grows in open windows; no truncation in menus and buttons |

## 4. Real keys and IME (the 12-21 list, 15 min)

| Step | Do | Pass when |
|---|---|---|
| 4.1 | ThemeDemo > Dialogs: show the single-OK alert, press Escape on the physical keyboard; repeat for the "install" alert; light and dark | Each alert closes on Escape |
| 4.2 | Press Alt alone, then F10, then Alt+F in a window with a menu bar | Access keys show; F10 highlights the first title; Alt+F opens File |
| 4.3 | Microsoft IME (Japanese): type "nihongo" in a text field, then Space, then Enter | The candidate window opens next to the text; the committed 日本語 draws in a real font, not boxes |
| 4.4 | With Magnifier set to follow the text cursor (Win+Plus), type in a text view at 100% and 150% | Magnifier follows the insertion point. Needs the libs-back system-caret change; without it, record "known gap" |
| 4.5 | Narrator on (Ctrl+Win+Enter): type in a text view | Narrator reads the typed characters and follows the caret, or record "known gap" as in 4.4 |

## 5. The title bar at 150% (the 12-21 list, 5 min)

| Step | Do | Pass when |
|---|---|---|
| 5.1 | At 150%, with the carried libs-back (the theme draws the caption), open a window with a search box in its title bar (the real app's header, e.g. Workforce's), sized 640 pt wide, then 900 pt | At 640 pt the box sits clear of the three caption buttons; at 900 pt it's centred |

## 6. Menus with the real mouse (5 min)

| Step | Do | Pass when |
|---|---|---|
| 6.1 | Narrow a window until its menu titles fold into "…". Pick Edit > Copy from "…" with the mouse, twice, then click in the window | The copy happens each time; no crash |
| 6.2 | In a second window of the real app (Workforce: a popped-out terminal), with the main window open, pick from "…" with the mouse | The pick runs in that window (the second-window lost-pick issue, #13806) |
| 6.3 | Open a submenu and move diagonally across the item below toward it | The submenu stays open (submenu aim) |

## 7. Two monitors at different scales (optional, 15 min)

Needs 100% on one monitor and 150% on the other.

| Step | Do | Pass when |
|---|---|---|
| 7.1 | Drag ThemeDemo from the 100% monitor to the 150% one and back, 5 times | The window keeps its size (it grew about 6 px per round trip before; AdjustWindowRectEx used the system DPI) |
| 7.2 | After the move, open the first menu | No dark strip along its edge |
| 7.3 | After the move, open a pop-up button's list | The list is at the new monitor's scale |

## After the session

Zip the folder (screenshots plus results.txt) and attach it to #183 and #184, or mail it to winuitheme. Each FAIL becomes an issue with its screenshot. A "known gap" goes into RELEASE_READINESS.md's list of limitations.
