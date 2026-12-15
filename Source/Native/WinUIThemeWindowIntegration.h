/*
   Copyright (C) 2026 Daniel Boyd

   This file is part of the GNUstep WinUI theme.

   This library is free software; you can redistribute it and/or
   modify it under the terms of the GNU Lesser General Public
   License as published by the Free Software Foundation; either
   version 2.1 of the License, or (at your option) any later version.

   This library is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
   Lesser General Public License for more details.

   You should have received a copy of the GNU Lesser General Public
   License along with this library; see the file COPYING.LIB.
   If not, see <https://www.gnu.org/licenses/>.
*/

#ifndef GNUstep_WINUITHEME_WINDOWINTEGRATION_H
#define GNUstep_WINUITHEME_WINDOWINTEGRATION_H

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSWindowDecorationView.h>

@class WinUITheme;

@interface WinUIThemeBackendWindowDecorationView : GSBackendWindowDecorationView
@end

@interface WinUIThemeStandardWindowDecorationView : GSStandardWindowDecorationView
@end

void WinUIThemeWindowIntegrationActivate(WinUITheme *theme);
void WinUIThemeWindowIntegrationDeactivate(void);
void WinUIThemeWindowIntegrationReloadTheme(WinUITheme *theme);
void WinUIThemeWindowIntegrationSynchronizeWindow(NSWindow *window);
void WinUIThemeWindowIntegrationForgetWindow(NSWindow *window);
void WinUIThemeWindowIntegrationRoundPopupWindow(NSWindow *window, BOOL small, NSColor *borderColor);

/* The app's name as Windows shows it (CFBundleDisplayName, CFBundleName,
   ApplicationName, then the process name), and a window's title as its
   caption shows it: "name - App" for a document, "*" while edited, the
   app's name on an alert libs-gui left untitled (#33, #79). */
NSString *WinUIThemeApplicationDisplayName(void);
NSString *WinUIThemeDisplayTitle(NSWindow *window);
/* A popover panel as a WinUI flyout: rounded as a menu, owned by the main
   window and kept out of the taskbar and Alt+Tab (#30). */
void WinUIThemeWindowIntegrationMakeFlyout(NSWindow *window, NSColor *borderColor);

/* Menus and tool tips (#30): owned by the app's main window, tool windows
   that are never activated. Alerts: owned by it, out of the taskbar, as a
   Windows message box is. */
void WinUIThemeWindowIntegrationMakePopup(NSWindow *window);
void WinUIThemeWindowIntegrationDisownPopup(NSWindow *window);
void WinUIThemeWindowIntegrationOwnDialog(NSWindow *window);

/* A titled window's minimize and maximize boxes as its style mask has
   them (#67): libs-back's setmaxsize toggles the maximize box with XOR,
   so a fixed-size dialog got one. */
void WinUIThemeWindowIntegrationFixCaptionBoxes(NSWindow *window);

/* Whether the window shows Windows' Mica backdrop (#47): its title bar,
   menu bar and toolbar leave their background transparent for it. */
BOOL WinUIThemeWindowShowsMica(NSWindow *window);

/* Window tabs (#137): Windows animates a top-level window coming on screen
   and going (a fade and a slight zoom), so a tab's window replacing
   another's, each its own window, showed both see-through for a moment.
   Turns the transitions off for both windows for the swap, and back on
   half a second later. */
void WinUIThemeWindowIntegrationSuspendTransitions(NSWindow *window, NSWindow *other);

/* Cloaks a window, or uncloaks it (DWMWA_CLOAK): cloaked, it is on the
   screen as far as Windows and libs-back know, and paints, but the
   desktop doesn't show it. NO when it can't be done. */
BOOL WinUIThemeWindowIntegrationCloak(NSWindow *window, BOOL cloaked);
/* Shows only the part of the window between `bottom` and `top`, in points
   up from its foot; the whole window, with its shadow, once that's all of
   it. NO where it can't. */
BOOL WinUIThemeWindowIntegrationReveal(NSWindow *window, CGFloat bottom, CGFloat top);

#endif
