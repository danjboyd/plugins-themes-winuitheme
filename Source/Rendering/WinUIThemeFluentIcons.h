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

#ifndef GNUstep_WINUITHEME_FLUENTICONS_H
#define GNUstep_WINUITHEME_FLUENTICONS_H

#import <AppKit/AppKit.h>

/* GNOME symbolic icon names drawn with Windows' Segoe Fluent Icons (or
   Segoe MDL2 Assets), as WinUI's FontIcon draws them: on activation the
   theme names an image for each entry of Resources/FluentIcons.plist, so
   +[NSImage imageNamed: @"mail-attachment-symbolic"] (and Trellis's
   icon="mail-attachment") gets the Fluent glyph. With neither font
   installed (Linux, an old Windows) it names nothing, and the app's own
   images stand. An image an app already loaded under a name keeps it. */
void WinUIThemeFluentIconsActivate(NSBundle *themeBundle);
void WinUIThemeFluentIconsDeactivate(void);

/* The font the glyphs are drawn with, or nil when neither is installed. */
NSString *WinUIThemeFluentIconsFontName(void);

#endif
