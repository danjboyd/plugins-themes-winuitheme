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

#import "WinUIThemeDrawing.h"
#import "../Native/WinUIThemeToolbarInMenuBar.h"

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSTheme.h>

/* The menu bar in a window, from the keyboard (#78) and when it's too
   narrow for its titles (#77).

   Keyboard: Alt pressed and released alone, or F10, selects the bar's first
   title and underlines each title's access key; Left and Right move along
   the bar, Down, Enter or the access key opens a menu, Up and Down move in
   it, Right opens a submenu and Left closes it, Enter picks an item, Esc
   closes a menu and then leaves the bar. Alt+letter opens the menu whose
   title starts with that letter, unless a menu item has Alt+letter as its
   key equivalent. GNUstep menus have no access keys, so a title's first
   letter is its access key, as most Windows apps choose.

   Overflow: the titles that don't fit fold into a "..." button at the
   bar's end (CommandBar's "See more"), whose menu holds them. Every
   window's bar shows the same main menu, so the menu is left as it is (key
   equivalents and validation keep working): a folded title gets an empty
   rect, which nothing draws or hits, and the overflow menu is a copy made
   each time it opens. From the Adwaita theme (its #25). With
   WinUIThemeMenuStyle `more` (#130) every title folds, so the bar is the
   button alone, as Edge and File Explorer have no menu bar.

   libs-gui's menu tracking follows only the pointer, so a session of the
   theme's own runs the menus opened from the keyboard or the overflow
   button: it opens and highlights them with NSMenuView's own methods and
   takes the keys, presses and pointer moves -[NSApplication sendEvent:]
   gets while it lasts (WinUIThemeFocus.m calls in). It runs no event loop
   of its own. */

typedef struct
{
  NSInteger folded;   /* The first folded title, or NSNotFound. */
  NSRect overflow;    /* The overflow button; empty when nothing folds. */
} WinUIThemeMenuBarFold;

/* WinUI's AppBarButton is 40px wide in a CommandBar's compact row. */
const CGFloat WinUIThemeMenuBarOverflowButtonWidth = 40.0;
#define WinUIThemeOverflowButtonWidth WinUIThemeMenuBarOverflowButtonWidth

@interface NSMenu (WinUIThemeMenuBarKeyboardPrivate)
- (BOOL) _ownedByPopUp;
@end

@interface NSWindow (WinUIThemeMenuBarKeyboardPrivate)
- (void) _terminateBackendWindow;
@end

/* The overflow button's menu is a copy of the folded titles, made at each
   opening, with copies of their submenus. Something in libs-gui keeps the
   copies' windows once the theme lets them go: each opening left its
   Windows windows behind, with their DCs and bitmaps (10 GDI and 5 USER
   objects in Invito Agent Workforce, workforce-winqa 2026-12-09; Windows
   allows a process 10,000). So the copies' windows give their Windows
   windows up as they're hidden (one-shot), and those made ahead for
   submenus that never showed go as the copy is let go. */
static void
WinUIThemeOverflowCopyWindows(NSMenu *menu, BOOL release)
{
  NSWindow *window = [(NSView *)[menu menuRepresentation] window];
  NSEnumerator *enumerator = [[menu itemArray] objectEnumerator];
  NSMenuItem *item = nil;

  if (release == NO)
    {
      [window setOneShot: YES];
    }
  else if (window != nil && [window isVisible] == NO && [window windowNumber] != 0
           && [window respondsToSelector: @selector(_terminateBackendWindow)])
    {
      [window _terminateBackendWindow];
    }
  while ((item = [enumerator nextObject]) != nil)
    {
      if ([item hasSubmenu])
        {
          WinUIThemeOverflowCopyWindows([item submenu], release);
        }
    }
}

/* Whether any window of a copy, or of its submenus' copies, is still on
   the screen (as one closed in a swap stays a moment, WinUIThemeMotion.m). */
static BOOL
WinUIThemeOverflowCopyShown(NSMenu *menu)
{
  NSEnumerator *enumerator = [[menu itemArray] objectEnumerator];
  NSMenuItem *item = nil;

  if ([[(NSView *)[menu menuRepresentation] window] isVisible])
    {
      return YES;
    }
  while ((item = [enumerator nextObject]) != nil)
    {
      if ([item hasSubmenu] && WinUIThemeOverflowCopyShown([item submenu]))
        {
          return YES;
        }
    }
  return NO;
}

/* The overflow menus closed, kept until none of their windows is on the
   screen and the action an item of them sent has run. Let go as they
   closed, a copy was freed while its views were still in a window that
   draws and takes the pointer: in Invito Agent Workforce, "..." > Edit >
   Copy, twice, then a click crashed the app, and with zombies on a freed
   NSMenu got -isTornOff and a freed NSMenuView retain, isHidden and
   hitTest: (workforce-winqa, build 18, 2026-12-22).

   When they go: never while an action picked from the session runs
   (WinUIThemeOverflowActionDepth: the action may open menus, or the "..."
   menu again, which retires and releases in turn); otherwise as the next
   one opens, as another closes, and in any case a second after each close
   or pick, then each second until all of them are off the screen, so the
   last one doesn't stay for want of a next opening. A copy is a plain
   NSMenu of the app's items, so it may go after a theme switch too; at
   exit nothing needs to run. */
static NSMutableArray *WinUIThemeOverflowRetired = nil;
static NSUInteger WinUIThemeOverflowActionDepth = 0;
static const NSTimeInterval WinUIThemeOverflowReleaseDelay = 1.0;

@interface WinUIThemeOverflowReleaser : NSObject
+ (void) releaseRetired: (id)unused;
@end

static void
WinUIThemeScheduleRetiredRelease(void)
{
  Class releaser = [WinUIThemeOverflowReleaser class];

  if ([WinUIThemeOverflowRetired count] == 0)
    {
      return;
    }
  [NSObject cancelPreviousPerformRequestsWithTarget: releaser
                                           selector: @selector(releaseRetired:)
                                             object: nil];
  [releaser performSelector: @selector(releaseRetired:)
                 withObject: nil
                 afterDelay: WinUIThemeOverflowReleaseDelay
                    inModes: [NSArray arrayWithObjects: NSDefaultRunLoopMode,
                                      NSEventTrackingRunLoopMode, NSModalPanelRunLoopMode, nil]];
}

static void
WinUIThemeReleaseRetiredOverflows(void)
{
  NSUInteger index = [WinUIThemeOverflowRetired count];

  if (WinUIThemeOverflowActionDepth > 0)
    {
      return;
    }
  while (index-- > 0)
    {
      NSMenu *menu = [WinUIThemeOverflowRetired objectAtIndex: index];

      if (WinUIThemeOverflowCopyShown(menu) == NO)
        {
          WinUIThemeOverflowCopyWindows(menu, YES);
          [WinUIThemeOverflowRetired removeObjectAtIndex: index];
        }
    }
}

@implementation WinUIThemeOverflowReleaser
+ (void) releaseRetired: (id)unused
{
  WinUIThemeReleaseRetiredOverflows();
  WinUIThemeScheduleRetiredRelease();
}
@end

/* Takes the overflow menu that just closed (and the caller's reference).
   Those closed before it go first, if they can; it stays at least until
   the next release, so an item picked from it runs with it whole. */
static void
WinUIThemeRetireOverflow(NSMenu *menu)
{
  WinUIThemeReleaseRetiredOverflows();
  if (WinUIThemeOverflowRetired == nil)
    {
      WinUIThemeOverflowRetired = [NSMutableArray new];
    }
  [WinUIThemeOverflowRetired addObject: menu];
  RELEASE(menu);
  WinUIThemeScheduleRetiredRelease();
}

static BOOL
WinUIThemeIsWindowMenuBar(NSMenuView *view)
{
  NSWindow *window = [view window];

  return (view != nil && [view isHorizontal] && window != nil
          && [window menu] == [view menu]
          && NSInterfaceStyleForKey(@"NSMenuInterfaceStyle", view) == NSWindows95InterfaceStyle);
}

static WinUIThemeMenuBarFold
WinUIThemeMenuBarFolding(NSMenuView *bar)
{
  typedef NSRect (*RectIMP)(id, SEL, NSInteger);
  SEL selector = @selector(rectOfItemAtIndex:);
  RectIMP originalIMP = (RectIMP)WinUIThemeOriginalMethod(selector, bar, [NSMenuView class]);
  WinUIThemeMenuBarFold fold = { NSNotFound, NSZeroRect };
  NSInteger count = [[bar menu] numberOfItems];
  NSRect visible;
  NSRect first;
  CGFloat start;
  NSInteger index;

  if (originalIMP == NULL || count == 0 || WinUIThemeIsWindowMenuBar(bar) == NO)
    {
      return fold;
    }
  /* The window clips a bar wider than itself. */
  visible = [bar visibleRect];
  if (NSWidth(visible) <= 0.0)
    {
      return fold;
    }
  first = originalIMP(bar, selector, 0);
  if (WinUIThemeMenuStyleIsMore())
    {
      /* Every title folds: the button at the bar's end. */
      start = MAX(NSMinX(visible), NSMaxX(visible) - MAX(0.0, NSMinX(first)) - WinUIThemeOverflowButtonWidth);
      fold.overflow = NSMakeRect(start, NSMinY(first), WinUIThemeOverflowButtonWidth, NSHeight(first));
      fold.folded = 0;
      return fold;
    }
  if (NSMaxX(originalIMP(bar, selector, count - 1)) <= NSMaxX(visible))
    {
      return fold;
    }
  /* At the bar's end, as far in as the first title is. */
  start = MAX(NSMinX(first), NSMaxX(visible) - MAX(0.0, NSMinX(first)) - WinUIThemeOverflowButtonWidth);
  fold.overflow = NSMakeRect(start, NSMinY(first), WinUIThemeOverflowButtonWidth, NSHeight(first));
  for (index = 0; index < count; index++)
    {
      if (NSMaxX(originalIMP(bar, selector, index)) > NSMinX(fold.overflow))
        {
          fold.folded = index;
          break;
        }
    }
  return fold;
}

/* The bar's titles shown, then the overflow button when there is one:
   the session's index space. */
static NSInteger
WinUIThemeMenuBarShownCount(NSMenuView *bar, WinUIThemeMenuBarFold fold)
{
  return (fold.folded == NSNotFound) ? [[bar menu] numberOfItems] : fold.folded;
}

static NSInteger
WinUIThemeMenuBarStopCount(NSMenuView *bar, WinUIThemeMenuBarFold fold)
{
  return WinUIThemeMenuBarShownCount(bar, fold) + ((fold.folded == NSNotFound) ? 0 : 1);
}

/* The window's menu bar, if it has one. */
static NSMenuView *
WinUIThemeFindMenuBar(NSView *view, NSUInteger depth)
{
  NSEnumerator *enumerator = nil;
  NSView *subview = nil;

  if ([view isKindOfClass: [NSMenuView class]] && WinUIThemeIsWindowMenuBar((NSMenuView *)view))
    {
      return (NSMenuView *)view;
    }
  if (depth == 0)
    {
      return nil;
    }
  enumerator = [[view subviews] objectEnumerator];
  while ((subview = [enumerator nextObject]) != nil)
    {
      NSMenuView *found = WinUIThemeFindMenuBar(subview, depth - 1);

      if (found != nil)
        {
          return found;
        }
    }
  return nil;
}

static NSMenuView *
WinUIThemeMenuBarOfWindow(NSWindow *window)
{
  NSView *frameView = [[window contentView] superview];

  if (window == nil || [window menu] == nil || frameView == nil)
    {
      return nil;
    }
  return WinUIThemeFindMenuBar(frameView, 3);
}

/* A menu title's or item's access key: its first letter or digit,
   lowercased; 0 when it has none. */
static unichar
WinUIThemeAccessKey(NSString *title)
{
  NSCharacterSet *alphanumerics = [NSCharacterSet alphanumericCharacterSet];
  NSUInteger index;

  for (index = 0; index < [title length]; index++)
    {
      unichar c = [title characterAtIndex: index];

      if ([alphanumerics characterIsMember: c])
        {
          return [[[NSString stringWithCharacters: &c length: 1] lowercaseString] characterAtIndex: 0];
        }
    }
  return 0;
}

NSRange
WinUIThemeMenuAccessKeyRange(NSString *title)
{
  NSCharacterSet *alphanumerics = [NSCharacterSet alphanumericCharacterSet];
  NSUInteger index;

  for (index = 0; index < [title length]; index++)
    {
      if ([alphanumerics characterIsMember: [title characterAtIndex: index]])
        {
          return [title rangeOfComposedCharacterSequenceAtIndex: index];
        }
    }
  return NSMakeRange(NSNotFound, 0);
}

/* Whether a menu item in `menu` or its submenus has Alt+`key` as its key
   equivalent; the app's shortcut then wins over the access key. */
static BOOL
WinUIThemeMenuHasAltKeyEquivalent(NSMenu *menu, NSString *key)
{
  NSEnumerator *enumerator = [[menu itemArray] objectEnumerator];
  NSMenuItem *item = nil;
  NSUInteger modifiers = NSShiftKeyMask | NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask;

  while ((item = [enumerator nextObject]) != nil)
    {
      if (([item keyEquivalentModifierMask] & modifiers) == NSAlternateKeyMask
          && [[item keyEquivalent] caseInsensitiveCompare: key] == NSOrderedSame)
        {
          return YES;
        }
      if ([item hasSubmenu] && WinUIThemeMenuHasAltKeyEquivalent([item submenu], key))
        {
          return YES;
        }
    }
  return NO;
}

static BOOL
WinUIThemeMenuItemIsStop(NSMenu *menu, NSInteger index)
{
  NSMenuItem *item = (NSMenuItem *)[menu itemAtIndex: index];

  return ([item isSeparatorItem] == NO && [[item title] length] > 0);
}

/* The session. */
static NSMenuView *WinUIThemeSessionBar = nil;
static BOOL WinUIThemeSessionAccessKeys = NO;
/* The selected title in the bar's stops (WinUIThemeMenuBarStopCount). */
static NSInteger WinUIThemeSessionIndex = -1;
/* The menus open, outermost first. */
static NSMutableArray *WinUIThemeSessionMenus = nil;
/* The overflow menu while it's open (also the first of the menus). */
static NSMenu *WinUIThemeSessionOverflow = nil;
static NSMenu *WinUIThemeOverflowHolder = nil;
/* The item a press in an open menu started on, picked by its release. */
static NSMenu *WinUIThemeSessionPressMenu = nil;
static NSInteger WinUIThemeSessionPressIndex = -1;
static BOOL WinUIThemeSessionBarTracksMoves = NO;
/* Looks, while the session lasts, for the app losing the foreground. */
static NSTimer *WinUIThemeSessionForegroundTimer = nil;

/* Alt down with nothing else pressed since; Alt down at all. */
static BOOL WinUIThemeAltAlone = NO;
static BOOL WinUIThemeAltHeld = NO;
static NSMenuView *WinUIThemeAltBar = nil;

/* Counts the sessions, telling one from another on the same bar. */
static NSUInteger WinUIThemeSessionSerial = 0;
/* The session whose menus are closing, or 0. */
static NSUInteger WinUIThemeSessionClosing = 0;
/* The bar's window while it closes: visible and key as it says so. */
static NSWindow *WinUIThemeSessionLeavingWindow = nil;
/* How often a window became key while a session was on, and how often of
   those inside the hiding of a menu's window. */
static NSUInteger WinUIThemeKeyChanges = 0;
static NSUInteger WinUIThemeKeyChangesInHiding = 0;

static void WinUIThemeEndMenuBarSession(void);
static void WinUIThemeSessionHoverItem(NSUInteger level, NSInteger index);
static void WinUIThemeOpenSessionSubmenu(NSUInteger level, NSInteger index, BOOL highlightFirst);
static void WinUIThemeCloseSessionMenus(NSUInteger level);

/* Aiming at an open submenu (the "safe triangle"): moving from an item
   towards the submenu it opened, the pointer may cross its siblings; they
   don't take over while it heads for the submenu, until it rests. Where
   the pointer was at the last move, on the screen. */
static NSPoint WinUIThemeSessionLastPointer;
static BOOL WinUIThemeSessionHasLastPointer = NO;
/* How long a pointer resting on a sibling takes to switch to it. */
static const NSTimeInterval WinUIThemeSubmenuAimDelay = 0.3;

@interface WinUIThemeMenuBarSessionObserver : NSObject
+ (void) windowWillLeave: (NSNotification *)notification;
+ (void) windowBecameKey: (NSNotification *)notification;
+ (void) hoverSettled: (id)unused;
+ (void) checkForeground: (NSTimer *)timer;
@end

@implementation WinUIThemeMenuBarSessionObserver
+ (void) windowWillLeave: (NSNotification *)notification
{
  NSString *name = [notification name];
  NSWindow *outerLeaving = WinUIThemeSessionLeavingWindow;

  if ([notification object] != [WinUIThemeSessionBar window])
    {
      return;
    }
  /* Lost as this session's own menus close: WinUIThemeCloseSessionMenus
     sees to it once they have. */
  if (WinUIThemeSessionClosing == WinUIThemeSessionSerial
      && [name isEqualToString: NSWindowDidResignKeyNotification])
    {
      return;
    }
  if ([name isEqualToString: NSWindowWillCloseNotification])
    {
      WinUIThemeSessionLeavingWindow = [notification object];
    }
  NS_DURING
    {
      WinUIThemeEndMenuBarSession();
    }
  NS_HANDLER
    {
      WinUIThemeSessionLeavingWindow = outerLeaving;
      [localException raise];
    }
  NS_ENDHANDLER
  WinUIThemeSessionLeavingWindow = outerLeaving;
}

+ (void) windowBecameKey: (NSNotification *)notification
{
  WinUIThemeKeyChanges++;
  if (WinUIThemeMenuWindowIsHiding())
    {
      WinUIThemeKeyChangesInHiding++;
    }
}

/* Another app came to the front: the menus close, as a native menu's do.
   libs-back doesn't deactivate the app (w32_activate.m), so its window
   stays key and nothing says so. */
+ (void) checkForeground: (NSTimer *)timer
{
  if (WinUIThemeAppIsForeground() == NO)
    {
      WinUIThemeEndMenuBarSession();
    }
}

/* The pointer rested on a sibling of an open submenu's item: that item
   takes over, if the pointer is still on it. */
+ (void) hoverSettled: (id)unused
{
  /* Where the last move left the pointer (it hasn't moved since). */
  NSPoint point = WinUIThemeSessionLastPointer;
  NSInteger level;

  if (WinUIThemeSessionBar == nil || WinUIThemeSessionHasLastPointer == NO)
    {
      return;
    }
  for (level = (NSInteger)[WinUIThemeSessionMenus count] - 1; level >= 0; level--)
    {
      NSMenuView *view = [[WinUIThemeSessionMenus objectAtIndex: level] menuRepresentation];
      NSWindow *window = [view window];

      if (window != nil && NSPointInRect(point, [window frame]))
        {
          NSPoint local = [view convertPoint: [window convertScreenToBase: point] fromView: nil];
          NSInteger index = [view indexOfItemAtPoint: local];

          if (index >= 0 && index != [view highlightedItemIndex])
            {
              WinUIThemeSessionHoverItem((NSUInteger)level, index);
            }
          return;
        }
    }
}
@end

/* Whether `point` (on the screen) is inside the triangle from the last
   pointer position to the near edge of the submenu open from the menu at
   `level`. */
static BOOL
WinUIThemeSessionAimsAtSubmenu(NSUInteger level, NSPoint point)
{
  NSWindow *parent = nil;
  NSWindow *submenu = nil;
  NSRect frame;
  CGFloat nearX;
  NSPoint a, b, c;
  CGFloat d1, d2, d3;

  if (WinUIThemeSessionHasLastPointer == NO || level + 1 >= [WinUIThemeSessionMenus count])
    {
      return NO;
    }
  parent = [[[WinUIThemeSessionMenus objectAtIndex: level] menuRepresentation] window];
  submenu = [[[WinUIThemeSessionMenus objectAtIndex: level + 1] menuRepresentation] window];
  if (parent == nil || submenu == nil)
    {
      return NO;
    }
  frame = [submenu frame];
  nearX = (NSMidX(frame) >= NSMidX([parent frame])) ? NSMinX(frame) : NSMaxX(frame);
  a = WinUIThemeSessionLastPointer;
  b = NSMakePoint(nearX, NSMaxY(frame));
  c = NSMakePoint(nearX, NSMinY(frame));
  /* The pointer has to be moving towards the submenu at all. */
  if (fabs(point.x - nearX) >= fabs(a.x - nearX))
    {
      return NO;
    }
  d1 = (point.x - b.x) * (a.y - b.y) - (a.x - b.x) * (point.y - b.y);
  d2 = (point.x - c.x) * (b.y - c.y) - (b.x - c.x) * (point.y - c.y);
  d3 = (point.x - a.x) * (c.y - a.y) - (c.x - a.x) * (point.y - a.y);
  return !(((d1 < 0) || (d2 < 0) || (d3 < 0)) && ((d1 > 0) || (d2 > 0) || (d3 > 0)));
}

/* The pointer on item `index` of the open menu at `level`: it opens that
   item's submenu or closes deeper ones, and is highlighted. */
static void
WinUIThemeSessionHoverItem(NSUInteger level, NSInteger index)
{
  NSMenu *menu = [WinUIThemeSessionMenus objectAtIndex: level];

  if ([(NSMenuItem *)[menu itemAtIndex: index] hasSubmenu])
    {
      WinUIThemeOpenSessionSubmenu(level, index, NO);
    }
  else
    {
      WinUIThemeCloseSessionMenus(level + 1);
      [[menu menuRepresentation] setHighlightedItemIndex: index];
    }
}

BOOL
WinUIThemeMenuAccessKeysVisible(void)
{
  return ((WinUIThemeSessionBar != nil && WinUIThemeSessionAccessKeys)
          || (WinUIThemeAltHeld && WinUIThemeAltBar != nil));
}

CGFloat
WinUIThemeMenuBarFirstTitleInset(NSMenuView *bar)
{
  typedef NSRect (*RectIMP)(id, SEL, NSInteger);
  SEL selector = @selector(rectOfItemAtIndex:);
  RectIMP originalIMP = (RectIMP)WinUIThemeOriginalMethod(selector, bar, [NSMenuView class]);

  if (originalIMP == NULL || [[bar menu] numberOfItems] == 0)
    {
      return 0.0;
    }
  return MAX(0.0, NSMinX(originalIMP(bar, selector, 0)));
}

NSRect
WinUIThemeMenuBarOverflowRect(NSMenuView *bar)
{
  return WinUIThemeMenuBarFolding(bar).overflow;
}

BOOL
WinUIThemeMenuBarOverflowSelected(NSMenuView *bar)
{
  WinUIThemeMenuBarFold fold;

  if (bar == nil || bar != WinUIThemeSessionBar)
    {
      return NO;
    }
  fold = WinUIThemeMenuBarFolding(bar);
  return (fold.folded != NSNotFound
          && WinUIThemeSessionIndex == WinUIThemeMenuBarShownCount(bar, fold));
}

/* Whether the session `serial` is still the one that's on. */
static BOOL
WinUIThemeSessionIsCurrent(NSUInteger serial)
{
  return WinUIThemeSessionBar != nil && WinUIThemeSessionSerial == serial;
}

/* Closes the open menus from `level` in; the item whose submenu closed
   stays highlighted, and so does the bar's title. Hiding a menu can call
   out to the app, which may end this session or start another: what closes
   is taken out of the session's state first, and the state is only touched
   again if the session is still on. */
static void
WinUIThemeCloseSessionMenusFrom(NSUInteger level, NSUInteger serial)
{
  NSMenuView *bar = AUTORELEASE(RETAIN(WinUIThemeSessionBar));
  NSMenuView *parentView = nil;
  NSMenu *overflow = nil;

  if (level > 0)
    {
      parentView = [[WinUIThemeSessionMenus objectAtIndex: level - 1] menuRepresentation];
      parentView = AUTORELEASE(RETAIN(parentView));
    }
  else
    {
      overflow = WinUIThemeSessionOverflow;
      WinUIThemeSessionOverflow = nil;
    }
  [WinUIThemeSessionMenus removeObjectsInRange:
    NSMakeRange(level, [WinUIThemeSessionMenus count] - level)];

  if (parentView != nil)
    {
      NSInteger highlighted = [parentView highlightedItemIndex];

      [parentView detachSubmenu];
      [parentView setHighlightedItemIndex: highlighted];
    }
  else if (overflow != nil)
    {
      [[overflow menuRepresentation] detachSubmenu];
      [overflow close];
      WinUIThemeRetireOverflow(overflow);
      [bar setNeedsDisplay: YES];
    }
  else
    {
      [bar detachSubmenu];
    }
  if (level == 0 && WinUIThemeSessionIsCurrent(serial))
    {
      WinUIThemeMenuBarFold fold = WinUIThemeMenuBarFolding(bar);

      [bar setHighlightedItemIndex: (WinUIThemeSessionIndex < WinUIThemeMenuBarShownCount(bar, fold))
                                     ? WinUIThemeSessionIndex : -1];
    }
}

/* Gives the key window back to `window`, the bar's, when hiding the
   session's menus handed it on by itself. That is taken as shown only when,
   since the closing began, exactly one window became key, it did so inside
   the hiding of a menu's window, and it still is. Any other change is the
   app's or the user's, and stays. This goes by when the change came, not by
   who made it: an app that makes the same window key itself just then, or a
   click delivered inside the hiding, looks the same and is undone. Each
   step may call out, so what it relies on is looked at again before the
   next. */
static void
WinUIThemeTakeBackKeyWindow(NSWindow *window, NSUInteger serial, NSUInteger changes,
                            NSUInteger hidingChanges, BOOL wasMain)
{
  NSWindow *taker = [NSApp keyWindow];

  if (WinUIThemeSessionIsCurrent(serial) == NO
      || window == WinUIThemeSessionLeavingWindow
      || taker == nil || taker == window
      || WinUIThemeKeyChanges != changes + 1
      || WinUIThemeKeyChangesInHiding != hidingChanges + 1
      || [window isVisible] == NO
      || WinUIThemeAppIsForeground() == NO)
    {
      return;
    }
  changes = WinUIThemeKeyChanges;
  [window makeKeyWindow];
  if (WinUIThemeSessionIsCurrent(serial) == NO || WinUIThemeKeyChanges != changes + 1
      || [window isKeyWindow] == NO || [window isVisible] == NO
      || WinUIThemeAppIsForeground() == NO)
    {
      return;
    }
  if (wasMain && [NSApp mainWindow] == taker)
    {
      [window makeMainWindow];
      if (WinUIThemeSessionIsCurrent(serial) == NO || WinUIThemeKeyChanges != changes + 1
          || [window isKeyWindow] == NO || [window isVisible] == NO
          || WinUIThemeAppIsForeground() == NO)
        {
          return;
        }
    }
  [window orderFront: nil];
}

/* Closes the open menus from `level` in, the bar's window staying key.

   A menu's window can have the foreground on Windows (libs-back's
   -orderwindow::: gives it), and hiding the window in front makes Windows
   activate another one, which libs-back makes key at once, inside the
   hiding. With another window of the app taking over, the session, told
   its window had left, ended inside its own closing and raised; an item
   picked then didn't run, and libs-gui drops the exception silently.
   Reproduced on X11 with that hand-over imitated. It fits the picks lost
   from a second window's "..." menu in Invito Agent Workforce (build 19,
   2026-12-23), but hasn't been confirmed on Windows.

   So this session's window losing the key window to its own closing doesn't
   end it here (windowWillLeave:); the window takes it back where that can
   be told from any other change, and the session ends if it stays lost. */
static void
WinUIThemeCloseSessionMenus(NSUInteger level)
{
  NSUInteger serial = WinUIThemeSessionSerial;
  NSUInteger changes = WinUIThemeKeyChanges;
  NSUInteger hidingChanges = WinUIThemeKeyChangesInHiding;
  NSUInteger outerClosing = WinUIThemeSessionClosing;
  NSWindow *window = nil;
  BOOL wasKey = NO;
  BOOL wasMain = NO;

  if (level >= [WinUIThemeSessionMenus count])
    {
      return;
    }
  window = RETAIN([WinUIThemeSessionBar window]);
  wasKey = [window isKeyWindow];
  wasMain = [window isMainWindow];
  WinUIThemeSessionClosing = serial;
  NS_DURING
    {
      WinUIThemeCloseSessionMenusFrom(level, serial);
      if (wasKey && [window isKeyWindow] == NO)
        {
          WinUIThemeTakeBackKeyWindow(window, serial, changes, hidingChanges, wasMain);
        }
    }
  NS_HANDLER
    {
      WinUIThemeSessionClosing = outerClosing;
      RELEASE(window);
      [localException raise];
    }
  NS_ENDHANDLER
  WinUIThemeSessionClosing = outerClosing;
  if (wasKey && [window isKeyWindow] == NO && WinUIThemeSessionIsCurrent(serial))
    {
      WinUIThemeEndMenuBarSession();
    }
  RELEASE(window);
}

static void
WinUIThemeEndMenuBarSession(void)
{
  NSMenuView *bar = WinUIThemeSessionBar;
  NSUInteger serial = WinUIThemeSessionSerial;

  if (bar == nil)
    {
      return;
    }
  [WinUIThemeSessionForegroundTimer invalidate];
  DESTROY(WinUIThemeSessionForegroundTimer);
  WinUIThemeCloseSessionMenus(0);
  /* Ended already, or replaced, by what the closing called. */
  if (WinUIThemeSessionIsCurrent(serial) == NO)
    {
      return;
    }
  [bar setHighlightedItemIndex: -1];
  if (WinUIThemeSessionBarTracksMoves == NO)
    {
      [[bar window] setAcceptsMouseMovedEvents: NO];
    }
  [[NSNotificationCenter defaultCenter] removeObserver: [WinUIThemeMenuBarSessionObserver class]];
  [NSObject cancelPreviousPerformRequestsWithTarget: [WinUIThemeMenuBarSessionObserver class]];
  WinUIThemeSessionHasLastPointer = NO;
  WinUIThemeSessionBar = nil;
  WinUIThemeSessionIndex = -1;
  WinUIThemeSessionPressMenu = nil;
  WinUIThemeSessionPressIndex = -1;
  WinUIThemeSessionAccessKeys = NO;
  [bar setNeedsDisplay: YES];
  RELEASE(bar);
}

static void
WinUIThemeBeginMenuBarSession(NSMenuView *bar, BOOL accessKeys)
{
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  NSWindow *window = [bar window];

  WinUIThemeEndMenuBarSession();
  if (WinUIThemeSessionMenus == nil)
    {
      WinUIThemeSessionMenus = [NSMutableArray new];
    }
  WinUIThemeSessionSerial++;
  WinUIThemeSessionBar = RETAIN(bar);
  WinUIThemeSessionAccessKeys = accessKeys;
  WinUIThemeSessionIndex = -1;
  /* The pointer moving onto another title or item follows it. */
  WinUIThemeSessionBarTracksMoves = [window acceptsMouseMovedEvents];
  [window setAcceptsMouseMovedEvents: YES];
  [center addObserver: [WinUIThemeMenuBarSessionObserver class]
             selector: @selector(windowWillLeave:)
                 name: NSWindowDidResignKeyNotification
               object: window];
  [center addObserver: [WinUIThemeMenuBarSessionObserver class]
             selector: @selector(windowWillLeave:)
                 name: NSWindowWillCloseNotification
               object: window];
  [center addObserver: [WinUIThemeMenuBarSessionObserver class]
             selector: @selector(windowBecameKey:)
                 name: NSWindowDidBecomeKeyNotification
               object: nil];
  /* Dragging or resizing the window (its title bar is Windows', which the
     gui doesn't see pressed) closes the menus, as a press outside them
     does; they don't stay behind on the screen. */
  [center addObserver: [WinUIThemeMenuBarSessionObserver class]
             selector: @selector(windowWillLeave:)
                 name: NSWindowDidMoveNotification
               object: window];
  [center addObserver: [WinUIThemeMenuBarSessionObserver class]
             selector: @selector(windowWillLeave:)
                 name: NSWindowDidResizeNotification
               object: window];
  /* Not if it never had it, as in tests. */
  if (WinUIThemeAppIsForeground())
    {
      NSRunLoop *loop = [NSRunLoop currentRunLoop];

      WinUIThemeSessionForegroundTimer
        = RETAIN([NSTimer timerWithTimeInterval: 0.1
                                         target: [WinUIThemeMenuBarSessionObserver class]
                                       selector: @selector(checkForeground:)
                                       userInfo: nil
                                        repeats: YES]);
      [loop addTimer: WinUIThemeSessionForegroundTimer forMode: NSDefaultRunLoopMode];
      [loop addTimer: WinUIThemeSessionForegroundTimer forMode: NSEventTrackingRunLoopMode];
      [loop addTimer: WinUIThemeSessionForegroundTimer forMode: NSModalPanelRunLoopMode];
    }
  [bar setNeedsDisplay: YES];
}

/* Highlights the first item after (or before) the highlighted one,
   wrapping, that isn't a separator. */
static void
WinUIThemeMoveInMenu(NSMenu *menu, NSInteger step)
{
  NSMenuView *view = [menu menuRepresentation];
  NSInteger count = [menu numberOfItems];
  NSInteger index = [view highlightedItemIndex];
  NSInteger tries;

  if (count == 0)
    {
      return;
    }
  if (index < 0)
    {
      index = (step > 0) ? -1 : count;
    }
  for (tries = 0; tries < count; tries++)
    {
      index = (index + step + count) % count;
      if (WinUIThemeMenuItemIsStop(menu, index))
        {
          [view setHighlightedItemIndex: index];
          return;
        }
    }
}

static void
WinUIThemeHighlightFirst(NSMenu *menu)
{
  [[menu menuRepresentation] setHighlightedItemIndex: -1];
  WinUIThemeMoveInMenu(menu, 1);
}

static void WinUIThemeSelectBarStopInSwap(NSInteger index, BOOL open, BOOL highlightFirst);

/* Selects the bar's stop `index` and, with `open`, opens its menu. The
   menu it replaces leaves the screen as the new one is on it. */
static void
WinUIThemeSelectBarStop(NSInteger index, BOOL open, BOOL highlightFirst)
{
  WinUIThemeBeginMenuSwap();
  NS_DURING
    {
      WinUIThemeSelectBarStopInSwap(index, open, highlightFirst);
    }
  NS_HANDLER
    {
      WinUIThemeEndMenuSwap();
      [localException raise];
    }
  NS_ENDHANDLER
  WinUIThemeEndMenuSwap();
}

static void
WinUIThemeSelectBarStopInSwap(NSInteger index, BOOL open, BOOL highlightFirst)
{
  NSMenuView *bar = WinUIThemeSessionBar;
  NSMenu *barMenu = [bar menu];
  WinUIThemeMenuBarFold fold = WinUIThemeMenuBarFolding(bar);
  NSInteger shown = WinUIThemeMenuBarShownCount(bar, fold);
  NSUInteger serial = WinUIThemeSessionSerial;

  WinUIThemeCloseSessionMenus(0);
  if (WinUIThemeSessionIsCurrent(serial) == NO)
    {
      return;
    }
  WinUIThemeSessionIndex = index;
  if (index >= shown)
    {
      [bar setHighlightedItemIndex: -1];
      [bar setNeedsDisplayInRect: fold.overflow];
      if (open && fold.folded != NSNotFound)
        {
          NSMenu *overflow = [[NSMenu alloc] initWithTitle: @""];
          NSMenuView *overflowView = nil;
          NSWindow *overflowWindow = nil;
          NSRect button = [bar convertRect: fold.overflow toView: nil];
          NSPoint corner;
          NSRect frame;
          NSInteger item;

          WinUIThemeReleaseRetiredOverflows();
          for (item = fold.folded; item < [barMenu numberOfItems]; item++)
            {
              NSMenuItem *copy = [(NSMenuItem *)[barMenu itemAtIndex: item] copy];

              [overflow addItem: copy];
              RELEASE(copy);
            }
          WinUIThemeSessionOverflow = overflow;
          /* In Windows 95 style libs-gui shows no menu without a supermenu
             (it takes it for the main menu), so the copy gets one, never
             shown. */
          if (WinUIThemeOverflowHolder == nil)
            {
              WinUIThemeOverflowHolder = [[NSMenu alloc] initWithTitle: @""];
            }
          [overflow setSupermenu: WinUIThemeOverflowHolder];
          WinUIThemeOverflowCopyWindows(overflow, NO);
          [overflow update];
          [overflow sizeToFit];
          overflowView = [overflow menuRepresentation];
          overflowWindow = [overflowView window];
          /* Under the button, right edges aligned, as CommandBar's. */
          corner = [[bar window] convertBaseToScreen: NSMakePoint(NSMaxX(button), NSMinY(button))];
          frame = [overflowWindow frame];
          [overflowWindow setFrameOrigin: NSMakePoint(corner.x - NSWidth(frame), corner.y - NSHeight(frame))];
          [overflowWindow setAcceptsMouseMovedEvents: YES];
          [overflowWindow orderFrontRegardless];
          [WinUIThemeSessionMenus addObject: overflow];
          if (highlightFirst)
            {
              WinUIThemeHighlightFirst(overflow);
            }
        }
      return;
    }

  [bar setHighlightedItemIndex: index];
  if (fold.folded != NSNotFound)
    {
      [bar setNeedsDisplayInRect: fold.overflow];
    }
  if (open && [(NSMenuItem *)[barMenu itemAtIndex: index] hasSubmenu])
    {
      NSMenu *submenu = [(NSMenuItem *)[barMenu itemAtIndex: index] submenu];

      [bar attachSubmenuForItemAtIndex: index];
      [[[submenu menuRepresentation] window] setAcceptsMouseMovedEvents: YES];
      [WinUIThemeSessionMenus addObject: submenu];
      if (highlightFirst)
        {
          WinUIThemeHighlightFirst(submenu);
        }
    }
}

/* Opens the submenu of item `index` in the open menu at `level`. Already
   open (a click on its item, which a move onto it opened), it stays as it
   is: closed and opened again, it showed blank for a frame. The submenu
   it replaces leaves the screen as the new one is on it. */
static void
WinUIThemeOpenSessionSubmenu(NSUInteger level, NSInteger index, BOOL highlightFirst)
{
  NSMenu *menu = [WinUIThemeSessionMenus objectAtIndex: level];
  NSMenuView *view = [menu menuRepresentation];
  NSMenu *submenu = [(NSMenuItem *)[menu itemAtIndex: index] submenu];
  NSUInteger serial = WinUIThemeSessionSerial;

  if (submenu != nil && level + 1 < [WinUIThemeSessionMenus count]
      && [WinUIThemeSessionMenus objectAtIndex: level + 1] == submenu
      && [[(NSView *)[submenu menuRepresentation] window] isVisible])
    {
      WinUIThemeCloseSessionMenus(level + 2);
      [view setHighlightedItemIndex: index];
      if (highlightFirst)
        {
          WinUIThemeHighlightFirst(submenu);
        }
      return;
    }
  WinUIThemeBeginMenuSwap();
  NS_DURING
    {
      WinUIThemeCloseSessionMenus(level + 1);
      if (WinUIThemeSessionIsCurrent(serial))
        {
          [view setHighlightedItemIndex: index];
        }
      if (submenu != nil && WinUIThemeSessionIsCurrent(serial))
        {
          [view attachSubmenuForItemAtIndex: index];
          [[[submenu menuRepresentation] window] setAcceptsMouseMovedEvents: YES];
          [WinUIThemeSessionMenus addObject: submenu];
          if (highlightFirst)
            {
              WinUIThemeHighlightFirst(submenu);
            }
        }
    }
  NS_HANDLER
    {
      WinUIThemeEndMenuSwap();
      [localException raise];
    }
  NS_ENDHANDLER
  WinUIThemeEndMenuSwap();
}

/* The window an action's receiver belongs to and goes with: itself, a
   view's, or `window` for that window's delegate and controller; nil for
   the app's own (NSApp, its delegate). */
static NSWindow *
WinUIThemeWindowOfReceiver(id receiver, NSWindow *window)
{
  if ([receiver isKindOfClass: [NSWindow class]])
    {
      return receiver;
    }
  if ([receiver isKindOfClass: [NSView class]])
    {
      return [(NSView *)receiver window];
    }
  if (receiver != nil && (receiver == [window delegate] || receiver == [window windowController]))
    {
      return window;
    }
  return nil;
}

/* The window a pick's receiver belongs to, for as long as the pick lasts:
   whether it was on the screen then, and whether it has closed since, which
   a window that wasn't doesn't show otherwise. */
@interface WinUIThemePickOwner : NSObject
{
@public
  NSWindow *window;
  BOOL shown;
  BOOL closed;
}
- (id) initWithWindow: (NSWindow *)aWindow;
- (void) stop;
@end

@implementation WinUIThemePickOwner

- (id) initWithWindow: (NSWindow *)aWindow
{
  if ((self = [super init]) != nil && aWindow != nil)
    {
      window = RETAIN(aWindow);
      shown = [aWindow isVisible];
      [[NSNotificationCenter defaultCenter] addObserver: self
                                               selector: @selector(windowWillClose:)
                                                   name: NSWindowWillCloseNotification
                                                 object: aWindow];
    }
  return self;
}

- (void) windowWillClose: (NSNotification *)notification
{
  closed = YES;
}

- (void) stop
{
  [[NSNotificationCenter defaultCenter] removeObserver: self];
}

- (void) dealloc
{
  [self stop];
  RELEASE(window);
  DEALLOC
}

@end

/* Whether `item`, picked in `window`, can still run as it was picked: it is
   in the menu, enabled and unchanged, and its receiver, looked up or the
   item's own target, hasn't left its window (`owner`, whose window is nil
   for the app's own), nor gone with it. A window that wasn't on the screen
   at the pick needn't be, unless it closed: an item may be there to show
   it. */
static BOOL
WinUIThemePickedItemStands(NSMenu *menu, NSMenuItem *item, SEL action, id target,
                           id receiver, NSWindow *window, WinUIThemePickOwner *owner)
{
  if ([[menu itemArray] indexOfObjectIdenticalTo: item] == NSNotFound
      || [item isEnabled] == NO || [item action] != action || [item target] != target)
    {
      return NO;
    }
  if (action != NULL && receiver == nil)
    {
      return NO;
    }
  return owner->window == nil
    || (owner->closed == NO
        && WinUIThemeWindowOfReceiver(receiver, window) == owner->window
        && (owner->shown == NO || [owner->window isVisible]));
}

/* Runs `item` of `menu`, picked in `window` before the menus closed, with
   the action, target and receiver it had then. Closing them can call out to
   the app and change the key window, so nothing is looked up again, and the
   item runs only if it still stands, asked again after the notification that
   it will. It is sent as -performActionForItemAtIndex: does, but to that
   receiver, and the item isn't touched: the action may remove or retarget
   it. Observers see no notification for an item dropped before it, and both
   for one dropped after. The caller holds on to all of them. */
static void
WinUIThemeRunPickedItem(NSMenu *menu, NSMenuItem *item, SEL action, id target,
                        id receiver, NSWindow *window, WinUIThemePickOwner *owner)
{
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  NSDictionary *info = nil;

  if (WinUIThemePickedItemStands(menu, item, action, target, receiver, window, owner) == NO)
    {
      return;
    }
  info = [NSDictionary dictionaryWithObject: item forKey: @"MenuItem"];
  [center postNotificationName: NSMenuWillSendActionNotification object: menu userInfo: info];
  if (action != NULL
      && WinUIThemePickedItemStands(menu, item, action, target, receiver, window, owner))
    {
      [NSApp sendAction: action to: receiver from: item];
    }
  [center postNotificationName: NSMenuDidSendActionNotification object: menu userInfo: info];
}

/* Picks item `index` of the open menu at `level`: opens its submenu, or
   closes the menus and runs it. */
static void
WinUIThemeActivateSessionItem(NSUInteger level, NSInteger index, BOOL highlightFirst)
{
  NSMenu *menu = [WinUIThemeSessionMenus objectAtIndex: level];
  NSMenuItem *item = (NSMenuItem *)[menu itemAtIndex: index];
  NSWindow *window = nil;
  WinUIThemePickOwner *owner = nil;
  SEL action = NULL;
  id target = nil;
  id receiver = nil;

  if ([item hasSubmenu])
    {
      WinUIThemeOpenSessionSubmenu(level, index, highlightFirst);
      return;
    }
  if ([item isEnabled] == NO || WinUIThemeMenuItemIsStop(menu, index) == NO)
    {
      return;
    }
  RETAIN(menu);
  RETAIN(item);
  window = RETAIN([WinUIThemeSessionBar window]);
  action = [item action];
  target = RETAIN([item target]);
  receiver = target;
  if (target == nil && action != NULL)
    {
      receiver = [NSApp targetForAction: action];
    }
  RETAIN(receiver);
  owner = [[WinUIThemePickOwner alloc]
            initWithWindow: WinUIThemeWindowOfReceiver(receiver, window)];
  /* The "..." menu's copies stay while the action runs (above). */
  WinUIThemeOverflowActionDepth++;
  NS_DURING
    {
      WinUIThemeEndMenuBarSession();
      WinUIThemeRunPickedItem(menu, item, action, target, receiver, window, owner);
    }
  NS_HANDLER
    {
      WinUIThemeOverflowActionDepth--;
      RELEASE(menu);
      RELEASE(item);
      RELEASE(window);
      [owner stop];
      RELEASE(owner);
      RELEASE(target);
      RELEASE(receiver);
      WinUIThemeScheduleRetiredRelease();
      [localException raise];
    }
  NS_ENDHANDLER
  WinUIThemeOverflowActionDepth--;
  RELEASE(menu);
  RELEASE(item);
  RELEASE(window);
  [owner stop];
  RELEASE(owner);
  RELEASE(target);
  RELEASE(receiver);
  WinUIThemeScheduleRetiredRelease();
}

/* The stop whose title has access key `key`, or -1. A folded title's is
   the overflow button's, with the menu's index in it in `*folded`. */
static NSInteger
WinUIThemeBarStopForAccessKey(NSMenuView *bar, unichar key, NSInteger *foldedIndex)
{
  NSMenu *menu = [bar menu];
  WinUIThemeMenuBarFold fold = WinUIThemeMenuBarFolding(bar);
  NSInteger shown = WinUIThemeMenuBarShownCount(bar, fold);
  NSInteger count = [menu numberOfItems];
  NSInteger index;

  *foldedIndex = -1;
  for (index = 0; index < count; index++)
    {
      if (WinUIThemeMenuItemIsStop(menu, index)
          && WinUIThemeAccessKey([(NSMenuItem *)[menu itemAtIndex: index] title]) == key)
        {
          if (index < shown)
            {
              return index;
            }
          *foldedIndex = index - fold.folded;
          return shown;
        }
    }
  return -1;
}

/* Opens the bar's menu with access key `key`; NO when there's none. */
static BOOL
WinUIThemeOpenBarMenuForAccessKey(unichar key)
{
  NSInteger folded = -1;
  NSInteger stop = WinUIThemeBarStopForAccessKey(WinUIThemeSessionBar, key, &folded);

  if (stop < 0)
    {
      return NO;
    }
  WinUIThemeSelectBarStop(stop, YES, folded < 0);
  if (folded >= 0 && [WinUIThemeSessionMenus count] > 0)
    {
      WinUIThemeActivateSessionItem(0, folded, YES);
    }
  return YES;
}

/* A letter or digit in the open menu at `level`: the one item with that
   access key is picked; with several, the next is highlighted. */
static void
WinUIThemeAccessKeyInMenu(NSUInteger level, unichar key)
{
  NSMenu *menu = [WinUIThemeSessionMenus objectAtIndex: level];
  NSMenuView *view = [menu menuRepresentation];
  NSInteger count = [menu numberOfItems];
  NSInteger highlighted = [view highlightedItemIndex];
  NSInteger matches = 0;
  NSInteger firstMatch = -1;
  NSInteger nextMatch = -1;
  NSInteger index;

  for (index = 0; index < count; index++)
    {
      if (WinUIThemeMenuItemIsStop(menu, index)
          && WinUIThemeAccessKey([(NSMenuItem *)[menu itemAtIndex: index] title]) == key)
        {
          matches++;
          if (firstMatch < 0)
            {
              firstMatch = index;
            }
          if (nextMatch < 0 && index > highlighted)
            {
              nextMatch = index;
            }
        }
    }
  if (matches == 1)
    {
      WinUIThemeActivateSessionItem(level, firstMatch, YES);
    }
  else if (matches > 1)
    {
      WinUIThemeCloseSessionMenus(level + 1);
      [view setHighlightedItemIndex: (nextMatch >= 0) ? nextMatch : firstMatch];
    }
}

static unichar
WinUIThemeEventKey(NSEvent *event)
{
  NSString *characters = [event charactersIgnoringModifiers];

  return ([characters length] > 0) ? [characters characterAtIndex: 0] : 0;
}

static NSUInteger
WinUIThemeEventModifiers(NSEvent *event)
{
  return [event modifierFlags]
    & (NSShiftKeyMask | NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask);
}

static BOOL
WinUIThemeKeyIsAccessKey(unichar key)
{
  return (key < 0xF700 && key > ' '
          && [[NSCharacterSet alphanumericCharacterSet] characterIsMember: key]);
}

static unichar
WinUIThemeLowercaseKey(unichar key)
{
  return [[[NSString stringWithCharacters: &key length: 1] lowercaseString] characterAtIndex: 0];
}

/* A key while the session runs. */
static void
WinUIThemeMenuSessionKey(NSEvent *event)
{
  unichar key = WinUIThemeEventKey(event);
  NSUInteger modifiers = WinUIThemeEventModifiers(event);
  NSMenuView *bar = WinUIThemeSessionBar;
  WinUIThemeMenuBarFold fold = WinUIThemeMenuBarFolding(bar);
  NSInteger stops = WinUIThemeMenuBarStopCount(bar, fold);
  NSInteger level = (NSInteger)[WinUIThemeSessionMenus count] - 1;
  NSMenu *innermost = (level >= 0) ? [WinUIThemeSessionMenus objectAtIndex: level] : nil;
  NSInteger highlighted = [[innermost menuRepresentation] highlightedItemIndex];

  switch (key)
    {
      case 0x1b:
        /* The overflow menu a press on the "..." button opened: Escape
           closes it and the session with it, as WinUI's CommandBar closes
           its More flyout, the button back as it was (App Starter,
           workforce-winqa 2026-12-04). A title's menu, or one opened from
           the keyboard (Alt, F10), leaves its title selected for the
           keys, as Windows' menu bar has it, until a second Escape. */
        if (level == 0 && WinUIThemeSessionAccessKeys == NO
            && innermost != nil && innermost == WinUIThemeSessionOverflow)
          {
            WinUIThemeEndMenuBarSession();
          }
        else if (level >= 0)
          {
            WinUIThemeCloseSessionMenus(level);
          }
        else
          {
            WinUIThemeEndMenuBarSession();
          }
        return;
      case NSF10FunctionKey:
        WinUIThemeEndMenuBarSession();
        return;
      case NSLeftArrowFunctionKey:
        if (level >= 1)
          {
            WinUIThemeCloseSessionMenus(level);
          }
        else if (stops > 0)
          {
            WinUIThemeSelectBarStop((WinUIThemeSessionIndex - 1 + stops) % stops, level == 0, YES);
          }
        return;
      case NSRightArrowFunctionKey:
        if (level >= 0 && highlighted >= 0
            && [(NSMenuItem *)[innermost itemAtIndex: highlighted] hasSubmenu])
          {
            WinUIThemeOpenSessionSubmenu(level, highlighted, YES);
          }
        else if (stops > 0)
          {
            WinUIThemeSelectBarStop((WinUIThemeSessionIndex + 1) % stops, level >= 0, YES);
          }
        return;
      case NSDownArrowFunctionKey:
      case NSUpArrowFunctionKey:
        if (level < 0)
          {
            WinUIThemeSelectBarStop(WinUIThemeSessionIndex, YES, YES);
            if (key == NSUpArrowFunctionKey && [WinUIThemeSessionMenus count] > 0)
              {
                NSMenu *opened = [WinUIThemeSessionMenus objectAtIndex: 0];

                [[opened menuRepresentation] setHighlightedItemIndex: -1];
                WinUIThemeMoveInMenu(opened, -1);
              }
          }
        else
          {
            WinUIThemeCloseSessionMenus(level + 1);
            WinUIThemeMoveInMenu(innermost, (key == NSDownArrowFunctionKey) ? 1 : -1);
          }
        return;
      case '\r':
      case '\n':
      case 0x03:
      case ' ':
        if (level < 0)
          {
            WinUIThemeSelectBarStop(WinUIThemeSessionIndex, YES, YES);
          }
        else if (highlighted >= 0)
          {
            WinUIThemeActivateSessionItem(level, highlighted, YES);
          }
        return;
      default:
        break;
    }

  if (WinUIThemeKeyIsAccessKey(key) == NO)
    {
      return;
    }
  key = WinUIThemeLowercaseKey(key);
  /* Alt+letter goes to the bar, as does a letter with no menu open. */
  if (level < 0 || (modifiers & NSAlternateKeyMask))
    {
      WinUIThemeOpenBarMenuForAccessKey(key);
    }
  else if ((modifiers & (NSControlKeyMask | NSCommandKeyMask)) == 0)
    {
      WinUIThemeAccessKeyInMenu(level, key);
    }
}

/* The level of the open menu shown in `window`, or -1. */
static NSInteger
WinUIThemeSessionLevelOfWindow(NSWindow *window)
{
  NSUInteger level;

  for (level = 0; window != nil && level < [WinUIThemeSessionMenus count]; level++)
    {
      if ([[[WinUIThemeSessionMenus objectAtIndex: level] menuRepresentation] window] == window)
        {
          return (NSInteger)level;
        }
    }
  return -1;
}

static NSInteger
WinUIThemeItemIndexForEvent(NSMenu *menu, NSEvent *event)
{
  NSMenuView *view = [menu menuRepresentation];

  return [view indexOfItemAtPoint: [view convertPoint: [event locationInWindow] fromView: nil]];
}

/* The bar's stop under an event in the bar's window, or -1. */
static NSInteger
WinUIThemeBarStopForEvent(NSEvent *event)
{
  NSMenuView *bar = WinUIThemeSessionBar;
  WinUIThemeMenuBarFold fold = WinUIThemeMenuBarFolding(bar);
  NSPoint point = [bar convertPoint: [event locationInWindow] fromView: nil];
  NSInteger index;

  if ([event window] != [bar window] || NSPointInRect(point, [bar bounds]) == NO)
    {
      return -1;
    }
  if (NSPointInRect(point, fold.overflow))
    {
      return WinUIThemeMenuBarShownCount(bar, fold);
    }
  index = [bar indexOfItemAtPoint: point];
  return (index >= 0 && index < WinUIThemeMenuBarShownCount(bar, fold)) ? index : -1;
}

static BOOL
WinUIThemeMenuSessionPointer(NSEvent *event)
{
  NSEventType type = [event type];
  NSWindow *window = [event window];
  NSInteger level = WinUIThemeSessionLevelOfWindow(window);
  NSInteger stop = WinUIThemeBarStopForEvent(event);
  BOOL menuOpen = ([WinUIThemeSessionMenus count] > 0);

  switch (type)
    {
      case NSLeftMouseDown:
      case NSRightMouseDown:
      case NSOtherMouseDown:
        WinUIThemeSessionPressMenu = nil;
        WinUIThemeSessionPressIndex = -1;
        if (level >= 0)
          {
            NSMenu *menu = [WinUIThemeSessionMenus objectAtIndex: level];
            NSInteger index = WinUIThemeItemIndexForEvent(menu, event);

            if (index >= 0)
              {
                WinUIThemeSessionPressMenu = menu;
                WinUIThemeSessionPressIndex = index;
                if ([(NSMenuItem *)[menu itemAtIndex: index] hasSubmenu])
                  {
                    WinUIThemeOpenSessionSubmenu(level, index, NO);
                  }
                else
                  {
                    WinUIThemeCloseSessionMenus(level + 1);
                    [[menu menuRepresentation] setHighlightedItemIndex: index];
                  }
              }
            return YES;
          }
        if (stop >= 0)
          {
            if (menuOpen && stop == WinUIThemeSessionIndex)
              {
                WinUIThemeEndMenuBarSession();
              }
            else
              {
                WinUIThemeSelectBarStop(stop, YES, NO);
              }
            return YES;
          }
        /* A press elsewhere closes the menus and goes nowhere else, as a
           press outside menus libs-gui tracks does (WinUIThemeMenuTracking.m);
           with only the bar selected it goes on to its view. */
        WinUIThemeEndMenuBarSession();
        return menuOpen;

      case NSLeftMouseUp:
      case NSRightMouseUp:
      case NSOtherMouseUp:
        if (WinUIThemeSessionPressMenu != nil && level >= 0
            && [WinUIThemeSessionMenus objectAtIndex: level] == WinUIThemeSessionPressMenu
            && WinUIThemeItemIndexForEvent(WinUIThemeSessionPressMenu, event) == WinUIThemeSessionPressIndex)
          {
            NSInteger index = WinUIThemeSessionPressIndex;

            WinUIThemeSessionPressMenu = nil;
            WinUIThemeSessionPressIndex = -1;
            if ([(NSMenuItem *)[[WinUIThemeSessionMenus objectAtIndex: level] itemAtIndex: index] hasSubmenu] == NO)
              {
                WinUIThemeActivateSessionItem(level, index, NO);
              }
          }
        return YES;

      case NSMouseMoved:
      case NSLeftMouseDragged:
        if (level >= 0)
          {
            NSMenu *menu = [WinUIThemeSessionMenus objectAtIndex: level];
            NSInteger index = WinUIThemeItemIndexForEvent(menu, event);
            NSPoint point = [window convertBaseToScreen: [event locationInWindow]];
            Class observer = [WinUIThemeMenuBarSessionObserver class];

            [NSObject cancelPreviousPerformRequestsWithTarget: observer];
            if (index >= 0 && index != [[menu menuRepresentation] highlightedItemIndex])
              {
                if (WinUIThemeSessionAimsAtSubmenu((NSUInteger)level, point))
                  {
                    /* On its way to the open submenu: the sibling takes
                       over only if the pointer rests on it. */
                    [observer performSelector: @selector(hoverSettled:)
                                   withObject: nil
                                   afterDelay: WinUIThemeSubmenuAimDelay
                                      inModes: [NSArray arrayWithObjects: NSDefaultRunLoopMode,
                                                        NSEventTrackingRunLoopMode,
                                                        NSModalPanelRunLoopMode, nil]];
                  }
                else
                  {
                    WinUIThemeSessionHoverItem((NSUInteger)level, index);
                  }
              }
            WinUIThemeSessionLastPointer = point;
            WinUIThemeSessionHasLastPointer = YES;
            return YES;
          }
        if (menuOpen && stop >= 0 && stop != WinUIThemeSessionIndex)
          {
            WinUIThemeSelectBarStop(stop, YES, NO);
            return YES;
          }
        return NO;

      default:
        return NO;
    }
}

/* Alt, F10 and Alt+letter with no session. */
static BOOL
WinUIThemeMenuBarIdleEvent(NSEvent *event)
{
  NSEventType type = [event type];
  NSUInteger modifiers = WinUIThemeEventModifiers(event);
  NSMenuView *bar = nil;

  if (type == NSFlagsChanged)
    {
      BOOL alt = ((modifiers & NSAlternateKeyMask) != 0);

      if (alt && modifiers == NSAlternateKeyMask)
        {
          if (WinUIThemeAltHeld == NO)
            {
              WinUIThemeAltHeld = YES;
              WinUIThemeAltAlone = YES;
              ASSIGN(WinUIThemeAltBar, WinUIThemeMenuBarOfWindow([NSApp keyWindow]));
              [WinUIThemeAltBar setNeedsDisplay: YES];
            }
        }
      else
        {
          BOOL enter = (alt == NO && WinUIThemeAltHeld && WinUIThemeAltAlone);

          if (alt == NO || modifiers != NSAlternateKeyMask)
            {
              WinUIThemeAltAlone = NO;
            }
          /* Alt down with another modifier is Alt held too, not alone: as
             AltGr (Windows' LCtrl+RAlt) is let go, LCtrl goes first, and
             the Alt left alone a moment isn't a press, so its release
             doesn't select the bar (German: AltGr+Q, then Space, opened
             the menu instead of typing a space). */
          if (alt)
            {
              WinUIThemeAltHeld = YES;
            }
          if (alt == NO)
            {
              WinUIThemeAltHeld = NO;
              [WinUIThemeAltBar setNeedsDisplay: YES];
              bar = AUTORELEASE(RETAIN(WinUIThemeAltBar));
              DESTROY(WinUIThemeAltBar);
              if (enter && bar != nil && bar == WinUIThemeMenuBarOfWindow([NSApp keyWindow]))
                {
                  WinUIThemeBeginMenuBarSession(bar, YES);
                  WinUIThemeSelectBarStop(0, NO, NO);
                }
            }
        }
      return NO;
    }
  if (type != NSKeyDown)
    {
      if (type == NSLeftMouseDown || type == NSRightMouseDown || type == NSOtherMouseDown)
        {
          WinUIThemeAltAlone = NO;
        }
      return NO;
    }

  WinUIThemeAltAlone = NO;
  bar = WinUIThemeMenuBarOfWindow([NSApp keyWindow]);
  if (bar == nil)
    {
      return NO;
    }
  if (WinUIThemeEventKey(event) == NSF10FunctionKey && modifiers == 0)
    {
      WinUIThemeBeginMenuBarSession(bar, YES);
      WinUIThemeSelectBarStop(0, NO, NO);
      return YES;
    }
  if (modifiers == NSAlternateKeyMask && WinUIThemeKeyIsAccessKey(WinUIThemeEventKey(event)))
    {
      unichar key = WinUIThemeLowercaseKey(WinUIThemeEventKey(event));
      NSInteger folded = -1;

      if (WinUIThemeMenuHasAltKeyEquivalent([bar menu], [NSString stringWithCharacters: &key length: 1])
          || WinUIThemeBarStopForAccessKey(bar, key, &folded) < 0)
        {
          return NO;
        }
      WinUIThemeBeginMenuBarSession(bar, YES);
      WinUIThemeOpenBarMenuForAccessKey(key);
      return YES;
    }
  return NO;
}

void
WinUIThemeMenuBarAltIsNotAlone(void)
{
  WinUIThemeAltAlone = NO;
}

BOOL
WinUIThemeMenuBarHandleEvent(NSEvent *event)
{
  NSEventType type = [event type];

  if (WinUIThemeSessionBar == nil)
    {
      return WinUIThemeMenuBarIdleEvent(event);
    }
  if ([[WinUIThemeSessionBar window] isKeyWindow] == NO
      || [WinUIThemeSessionBar window] == nil)
    {
      WinUIThemeEndMenuBarSession();
      return WinUIThemeMenuBarIdleEvent(event);
    }

  switch (type)
    {
      case NSKeyDown:
        WinUIThemeAltAlone = NO;
        WinUIThemeMenuSessionKey(event);
        return YES;
      case NSKeyUp:
        return YES;
      case NSFlagsChanged:
        {
          NSUInteger modifiers = WinUIThemeEventModifiers(event);

          /* Alt pressed and released alone again leaves the bar. */
          if (modifiers == NSAlternateKeyMask)
            {
              WinUIThemeAltAlone = (WinUIThemeAltHeld == NO);
              WinUIThemeAltHeld = YES;
            }
          else
            {
              BOOL leave = (modifiers == 0 && WinUIThemeAltHeld && WinUIThemeAltAlone);

              WinUIThemeAltHeld = ((modifiers & NSAlternateKeyMask) != 0);
              WinUIThemeAltAlone = NO;
              if (WinUIThemeAltHeld == NO)
                {
                  DESTROY(WinUIThemeAltBar);
                }
              if (leave)
                {
                  WinUIThemeEndMenuBarSession();
                }
            }
          return YES;
        }
      default:
        return WinUIThemeMenuSessionPointer(event);
    }
}

/* For QuirkProbe: the overflow button, and whether this bar has the
   session with the menus it has open, outermost first (nil when it has
   none). */
@interface NSMenuView (WinUIThemeMenuBarProbe)
- (NSRect) winUIThemeOverflowRect;
- (NSArray *) winUIThemeSessionMenus;
- (NSUInteger) winUIThemeRetiredOverflowCount;
@end

@implementation NSMenuView (WinUIThemeMenuBarProbe)
- (NSRect) winUIThemeOverflowRect
{
  return WinUIThemeMenuBarFolding(self).overflow;
}

- (NSArray *) winUIThemeSessionMenus
{
  return (WinUIThemeSessionBar == self) ? [NSArray arrayWithArray: WinUIThemeSessionMenus] : nil;
}

/* The closed overflow menus the theme still keeps (any bar's). */
- (NSUInteger) winUIThemeRetiredOverflowCount
{
  return [WinUIThemeOverflowRetired count];
}
@end

/* A press on the overflow button opens its menu; NO for a press
   elsewhere. */
static BOOL
WinUIThemeMenuBarOverflowMouseDown(NSMenuView *bar, NSEvent *event)
{
  WinUIThemeMenuBarFold fold = WinUIThemeMenuBarFolding(bar);
  NSPoint point = [bar convertPoint: [event locationInWindow] fromView: nil];

  if (NSIsEmptyRect(fold.overflow) || NSPointInRect(point, fold.overflow) == NO)
    {
      return NO;
    }
  WinUIThemeBeginMenuBarSession(bar, NO);
  WinUIThemeSelectBarStop(WinUIThemeMenuBarShownCount(bar, fold), YES, NO);
  return YES;
}

@implementation WinUITheme (MenuBarKeyboard)

/* A folded title has no size, past the bar's end, so nothing draws or
   hits it. A title is the bar's height: libs-gui makes it the menu bar's
   32pt at the bar's foot, and the row holding a toolbar is taller. */
- (NSRect) _overrideNSMenuViewMethod_rectOfItemAtIndex: (NSInteger)index
{
  typedef NSRect (*RectIMP)(id, SEL, NSInteger);
  RectIMP originalIMP = (RectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuView class]);
  NSMenuView *menuView = (NSMenuView *)self;
  NSRect rect = (originalIMP != NULL) ? originalIMP(self, _cmd, index) : NSZeroRect;
  WinUIThemeMenuBarFold fold;

  if ([menuView isHorizontal] == NO)
    {
      return rect;
    }
  fold = WinUIThemeMenuBarFolding(menuView);
  if (fold.folded != NSNotFound && index >= fold.folded)
    {
      return NSMakeRect(NSMaxX([menuView bounds]), NSMinY(rect), 0.0, 0.0);
    }
  if (NSHeight([menuView bounds]) > NSHeight(rect) && NSWidth(rect) > 0.0)
    {
      rect.origin.y = NSMinY([menuView bounds]);
      rect.size.height = NSHeight([menuView bounds]);
    }
  return rect;
}

- (void) _overrideNSMenuViewMethod_mouseDown: (NSEvent *)event
{
  typedef void (*MouseDownIMP)(id, SEL, NSEvent *);
  MouseDownIMP originalIMP = (MouseDownIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuView class]);

  if ([(NSMenuView *)self isHorizontal]
      && WinUIThemeMenuBarOverflowMouseDown((NSMenuView *)self, event))
    {
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, event);
    }
}

@end
