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

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSTheme.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

/* Menu tracking as on Windows: a click on a menu bar title, a pop-up button
   or a context menu opens the menu, which stays open after the click's
   release; a click on an item picks it; press, drag and release onto an
   item picks it too; a click on an item with a submenu opens the submenu
   and leaves both open; a press outside the menus closes them and goes
   nowhere else; Escape closes them. Adapted from the Adwaita theme.

   libs-gui master (a84b42471) ignores the opening click's release itself.
   In gui 0.32 any release ends menu tracking (82717eefe), so a click
   opened a menu and closed it again; there the theme drops that release
   while the pointer is still on the item it started on. Master, which has
   -[NSImage isTemplate] (added after a84b42471, not in 0.32), is left to
   do it itself. */

@interface NSMenu (WinUIThemeMenuTrackingPrivate)
- (BOOL) _ownedByPopUp;
- (NSPopUpButtonCell *) _owningPopUp;
@end

/* The menu view tracking (innermost), the item the press started on, and
   whether that press's release is still to be dropped. */
static NSMenuView *WinUIThemeTrackingMenuView = nil;
static NSInteger WinUIThemeTrackingFirstIndex = -1;
static BOOL WinUIThemeTrackingIgnoresRelease = NO;
/* Where the pointer was as tracking began, on the screen. */
static NSPoint WinUIThemeTrackingStartPoint;

/* The outermost menu view tracking, and whether the release of a press
   that closed the menus is still to come. */
static NSMenuView *WinUIThemeTrackingRootView = nil;
static BOOL WinUIThemeDropNextRelease = NO;

/* Ends menu tracking without running an item: with nothing highlighted, a
   mouse up ends it. Two are posted: gui 0.32 stops at the first, while
   master ignores a first release when the pointer hasn't left the first
   item; a spare release does nothing. They carry no window, which tells
   them from the user's. */
static BOOL WinUIThemeMenuDismissed = NO;
/* Posted releases not yet fetched: one is left over when the first ends
   tracking, and is dropped rather than reach the next menu or a window. */
static NSUInteger WinUIThemeSpareReleases = 0;
/* Each outermost menu tracking, and the one the spares were posted for. */
static NSUInteger WinUIThemeTrackingSession = 0;
static NSUInteger WinUIThemeSpareSession = 0;

static void
WinUIThemeEndMenuTracking(NSMenu *menu, NSTimeInterval timestamp)
{
  NSEvent *release = nil;

  WinUIThemeMenuDismissed = YES;
  while (menu != nil)
    {
      [[menu menuRepresentation] setHighlightedItemIndex: -1];
      menu = [menu attachedMenu];
    }
  release = [NSEvent mouseEventWithType: NSLeftMouseUp
                               location: NSZeroPoint
                          modifierFlags: 0
                              timestamp: timestamp
                           windowNumber: 0
                                context: nil
                            eventNumber: 0
                             clickCount: 1
                               pressure: 0.0];
  [NSApp postEvent: release atStart: YES];
  [NSApp postEvent: release atStart: NO];
  WinUIThemeSpareReleases = 2;
  WinUIThemeSpareSession = WinUIThemeTrackingSession;
}

/* Whether the app had the foreground as tracking began: the menus close
   when it is lost, as a native menu's do, not when it never had it. */
static BOOL WinUIThemeTrackingInForeground = NO;

BOOL
WinUIThemeAppIsForeground(void)
{
#ifdef _WIN32
  HWND foreground = GetForegroundWindow();
  DWORD process = 0;

  if (foreground == NULL)
    {
      return NO;
    }
  GetWindowThreadProcessId(foreground, &process);
  return process == GetCurrentProcessId();
#else
  return YES;
#endif
}

/* Keys in an open menu, as WinUI's MenuFlyout and ComboBox take them: the
   arrows, Home and End move the highlight (round the ends in a menu, not
   in a drop-down, where a letter moves it too), Enter and Space pick, and
   Right and Left open and close a submenu. libs-gui's loop puts the
   highlight back under the pointer a hundred times a second, so after a
   key it's kept from looking until the pointer moves. */
static BOOL WinUIThemeKeysHoldHighlight = NO;
static NSPoint WinUIThemeKeysPointer;
static BOOL WinUIThemeNextMenuFromKeyboard = NO;
static BOOL WinUIThemeTrackingStartsFromKeyboard = NO;
/* The item a key picked: it runs once tracking is over. */
static NSMenu *WinUIThemePickedMenu = nil;
static NSInteger WinUIThemePickedIndex = -1;

void
WinUIThemeMenuOpensFromKeyboard(BOOL keyboard)
{
  WinUIThemeNextMenuFromKeyboard = keyboard;
}

static void
WinUIThemeHoldHighlight(void)
{
  WinUIThemeKeysHoldHighlight = YES;
  WinUIThemeKeysPointer = [NSEvent mouseLocation];
}

static BOOL
WinUIThemeTrackedItemIsStop(NSMenu *menu, NSInteger index)
{
  return index >= 0 && index < [menu numberOfItems]
    && [(NSMenuItem *)[menu itemAtIndex: index] isSeparatorItem] == NO;
}

/* The item `step` on from `from`, round the ends. */
static NSInteger
WinUIThemeTrackedItemFrom(NSMenu *menu, NSInteger from, NSInteger step)
{
  NSInteger count = [menu numberOfItems];
  NSInteger tries;

  for (tries = 0; tries < count; tries++)
    {
      from = (from + step + count) % count;
      if (WinUIThemeTrackedItemIsStop(menu, from))
        {
          return from;
        }
    }
  return -1;
}

static NSInteger
WinUIThemeFirstTrackedItem(NSMenu *menu)
{
  NSPopUpButtonCell *cell = [menu respondsToSelector: @selector(_owningPopUp)] ? [menu _owningPopUp] : nil;

  if (cell != nil && [cell pullsDown] == NO && [cell indexOfSelectedItem] >= 0)
    {
      return [cell indexOfSelectedItem];
    }
  return WinUIThemeTrackedItemFrom(menu, -1, 1);
}

static void
WinUIThemeHighlightTracked(NSMenu *menu, NSInteger index)
{
  NSMenuView *view = [menu menuRepresentation];

  if ([menu attachedMenu] != nil)
    {
      [[[menu attachedMenu] menuRepresentation] setHighlightedItemIndex: -1];
      [view detachSubmenu];
    }
  [view setHighlightedItemIndex: index];
  WinUIThemeHoldHighlight();
}

static BOOL
WinUIThemeEnterSubmenu(NSMenu *menu, NSInteger index)
{
  NSMenu *submenu = nil;

  if (WinUIThemeTrackedItemIsStop(menu, index) == NO
      || (submenu = [(NSMenuItem *)[menu itemAtIndex: index] submenu]) == nil)
    {
      return NO;
    }
  if ([menu attachedMenu] != submenu)
    {
      [[menu menuRepresentation] attachSubmenuForItemAtIndex: index];
    }
  [[submenu menuRepresentation] setHighlightedItemIndex: WinUIThemeTrackedItemFrom(submenu, -1, 1)];
  WinUIThemeHoldHighlight();
  return YES;
}

/* A key while `root`'s menu tracks; YES when it ended tracking. */
static BOOL
WinUIThemeTrackedMenuKey(NSMenu *root, NSEvent *event)
{
  NSString *characters = [event charactersIgnoringModifiers];
  unichar key = [characters length] > 0 ? [characters characterAtIndex: 0] : 0;
  NSPopUpButtonCell *cell = [root respondsToSelector: @selector(_owningPopUp)] ? [root _owningPopUp] : nil;
  BOOL list = (cell != nil && [cell pullsDown] == NO);
  NSMenu *menu = root;
  NSMenu *parent = nil;
  NSInteger index;

  if ([[root menuRepresentation] isHorizontal])
    {
      menu = [root attachedMenu];
      if (menu == nil)
        {
          return NO;
        }
    }
  /* Into the submenus the keys have gone into: one the pointer only
     opened has nothing highlighted yet. */
  while ([menu attachedMenu] != nil && [[[menu attachedMenu] menuRepresentation] highlightedItemIndex] >= 0)
    {
      parent = menu;
      menu = [menu attachedMenu];
    }
  index = [[menu menuRepresentation] highlightedItemIndex];

  switch (key)
    {
      case 0x1b:
        if (parent != nil)
          {
            WinUIThemeHighlightTracked(parent, [[parent menuRepresentation] highlightedItemIndex]);
            return NO;
          }
        WinUIThemeEndMenuTracking(root, [event timestamp]);
        return YES;
      case NSLeftArrowFunctionKey:
        if (parent != nil)
          {
            WinUIThemeHighlightTracked(parent, [[parent menuRepresentation] highlightedItemIndex]);
          }
        return NO;
      case NSRightArrowFunctionKey:
        WinUIThemeEnterSubmenu(menu, index);
        return NO;
      case NSF4FunctionKey:
        if (list)
          {
            WinUIThemeEndMenuTracking(root, [event timestamp]);
          }
        return list;
      case '\r':
      case '\n':
      case 0x03:
      case ' ':
        if (WinUIThemeEnterSubmenu(menu, index))
          {
            return NO;
          }
        if (WinUIThemeTrackedItemIsStop(menu, index) == NO
            || [(NSMenuItem *)[menu itemAtIndex: index] isEnabled] == NO)
          {
            return NO;
          }
        ASSIGN(WinUIThemePickedMenu, menu);
        WinUIThemePickedIndex = index;
        WinUIThemeEndMenuTracking(root, [event timestamp]);
        return YES;
      default:
        break;
    }

  if (list)
    {
      NSInteger next;

      if (([event modifierFlags] & NSAlternateKeyMask) != 0
          && (key == NSUpArrowFunctionKey || key == NSDownArrowFunctionKey))
        {
          WinUIThemeEndMenuTracking(root, [event timestamp]);
          return YES;
        }
      next = WinUIThemePopupIndexForKey(menu, index >= 0 ? index : WinUIThemeFirstTrackedItem(menu), key);
      if (next != NSNotFound && next >= 0)
        {
          WinUIThemeHighlightTracked(menu, next);
        }
      return NO;
    }
  switch (key)
    {
      /* With nothing highlighted, WinUI's focus is on the first item all
         the same: Down goes to the second. */
      case NSDownArrowFunctionKey:
      case NSUpArrowFunctionKey:
        WinUIThemeHighlightTracked(menu,
          WinUIThemeTrackedItemFrom(menu, index >= 0 ? index : WinUIThemeTrackedItemFrom(menu, -1, 1),
                                    key == NSDownArrowFunctionKey ? 1 : -1));
        break;
      case NSHomeFunctionKey:
        WinUIThemeHighlightTracked(menu, WinUIThemeTrackedItemFrom(menu, -1, 1));
        break;
      case NSEndFunctionKey:
        WinUIThemeHighlightTracked(menu, WinUIThemeTrackedItemFrom(menu, 0, -1));
        break;
      default:
        break;
    }
  return NO;
}

/* GNUstep's menu tracking ignores keys, so a timer in the tracking mode
   looks for them. Those it has no use for are dropped, as a native menu keeps them from the window: left
   queued, one hid an Escape after it, and a Ctrl+Q quit the app once the
   menu closed. The timer also closes the menus when the app
   loses the foreground. */
@interface WinUIThemeMenuEscape : NSObject
+ (void) closeMenuOnEscape: (NSTimer *)timer;
@end

@implementation WinUIThemeMenuEscape

+ (void) closeMenuOnEscape: (NSTimer *)timer
{
  NSEvent *key = nil;
  NSMenu *menu = [timer userInfo];

  if (WinUIThemeMenuDismissed == NO && WinUIThemeTrackingInForeground
      && WinUIThemeAppIsForeground() == NO)
    {
      WinUIThemeEndMenuTracking(WinUIThemeTrackingRootView != nil
                                  ? [WinUIThemeTrackingRootView menu] : menu, 0);
      [timer invalidate];
      return;
    }
  /* The menu is on its way out: keys from here are the window's. */
  if (WinUIThemeMenuDismissed)
    {
      return;
    }
  while ((key = [NSApp nextEventMatchingMask: NSKeyDownMask
                                   untilDate: [NSDate distantPast]
                                      inMode: NSEventTrackingRunLoopMode
                                     dequeue: YES]) != nil)
    {
      if (WinUIThemeTrackedMenuKey(menu, key))
        {
          [timer invalidate];
          return;
        }
    }
}

@end

/* Dragging or resizing a window while a menu tracks closes the menus, as
   a press outside them does. Windows runs the drag itself (the title bar
   is its, the gui sees no press), sending the gui the window's moves as
   it goes; the menus are hidden at the first and tracking ends after.
   Menus' own windows, tool tips and other panels moving are left alone. */
@interface WinUIThemeMenuMoveWatcher : NSObject
+ (void) windowMoved: (NSNotification *)notification;
@end

@implementation WinUIThemeMenuMoveWatcher
+ (void) windowMoved: (NSNotification *)notification
{
  NSWindow *window = [notification object];
  NSMenuView *root = WinUIThemeTrackingRootView;
  NSMenu *menu = nil;

  if (root == nil || WinUIThemeMenuDismissed || [window isKindOfClass: [NSPanel class]])
    {
      return;
    }
  menu = [root isHorizontal] ? [[root menu] attachedMenu] : [root menu];
  while (menu != nil)
    {
      [[[menu menuRepresentation] window] orderOut: nil];
      menu = [menu attachedMenu];
    }
  WinUIThemeEndMenuTracking([root menu], 0);
}
@end

static BOOL
WinUIThemeEventIsOutsideMenus(NSEvent *event)
{
  NSWindow *window = [event window];
  NSPoint point = (window != nil)
    ? [window convertBaseToScreen: [event locationInWindow]]
    : [event locationInWindow];
  NSMenuView *root = WinUIThemeTrackingRootView;
  NSMenu *menu = [root menu];

  if ([root isHorizontal])
    {
      NSRect bar = [root convertRect: [root bounds] toView: nil];

      bar.origin = [[root window] convertBaseToScreen: bar.origin];
      if (NSPointInRect(point, bar))
        {
          return NO;
        }
      menu = [menu attachedMenu];
    }
  while (menu != nil)
    {
      NSWindow *menuWindow = [[menu menuRepresentation] window];

      if (menuWindow != nil && [menuWindow isVisible]
          && NSPointInRect(point, [menuWindow frame]))
        {
          return NO;
        }
      menu = [menu attachedMenu];
    }
  return YES;
}

/* YES for an event over an item with a submenu in one of the open menus,
   not counting the menu bar, whose titles keep libs-gui's handling. */
static BOOL
WinUIThemeEventIsOnSubmenuItem(NSEvent *event)
{
  NSWindow *window = [event window];
  NSPoint point = (window != nil)
    ? [window convertBaseToScreen: [event locationInWindow]]
    : [event locationInWindow];
  NSMenuView *root = WinUIThemeTrackingRootView;
  NSMenu *menu = [root menu];

  if ([root isHorizontal])
    {
      menu = [menu attachedMenu];
    }
  while (menu != nil)
    {
      NSMenuView *menuView = (NSMenuView *)[menu menuRepresentation];
      NSWindow *menuWindow = [menuView window];

      if ([menuView isKindOfClass: [NSMenuView class]] && menuWindow != nil && [menuWindow isVisible]
          && NSPointInRect(point, [menuWindow frame]))
        {
          NSPoint local = [menuView convertPoint: [menuWindow convertScreenToBase: point] fromView: nil];
          NSInteger index = [menuView indexOfItemAtPoint: local];

          return index >= 0 && index < [menu numberOfItems] && [[menu itemAtIndex: index] hasSubmenu];
        }
      menu = [menu attachedMenu];
    }
  return NO;
}

static BOOL
WinUIThemeMenuTrackingEndsOnFirstRelease(void)
{
  static int ends = -1;

  if (ends < 0)
    {
      ends = [NSImage instancesRespondToSelector: @selector(isTemplate)] ? 0 : 1;
    }
  return ends == 1;
}

/* The item under an event in the tracking menu view: where the event is
   when it's in that view's window, else where the pointer is. */
static NSInteger
WinUIThemeTrackingIndexForEvent(NSEvent *event)
{
  NSMenuView *menuView = WinUIThemeTrackingMenuView;
  NSWindow *window = [menuView window];
  NSPoint location = (event != nil && [event window] == window)
    ? [event locationInWindow]
    : [window mouseLocationOutsideOfEventStream];

  return [menuView indexOfItemAtPoint: [menuView convertPoint: location fromView: nil]];
}

static BOOL
WinUIThemeMenuIsOwnedByPopUp(NSMenu *menu)
{
  return [menu respondsToSelector: @selector(_ownedByPopUp)]
    && [menu _ownedByPopUp];
}

@implementation WinUITheme (MenuTracking)

/* While a menu tracks: a press, or the pointer onto another item, is
   something happening, and the release after it ends tracking as usual;
   in 0.32 a release still on the first item is dropped. A press outside
   the menus closes them. */
- (NSEvent *) _overrideNSApplicationMethod_nextEventMatchingMask: (NSUInteger)mask
                                                       untilDate: (NSDate *)expiration
                                                          inMode: (NSString *)mode
                                                         dequeue: (BOOL)flag
{
  typedef NSEvent *(*NextIMP)(id, SEL, NSUInteger, NSDate *, NSString *, BOOL);
  NextIMP originalIMP = (NextIMP)WinUIThemeOriginalMethod(_cmd, self, [NSApplication class]);
  NSEvent *event = nil;

  if (WinUIThemeTrackingRootView != nil && WinUIThemeTrackingStartsFromKeyboard && flag)
    {
      NSMenu *menu = [WinUIThemeTrackingRootView menu];

      WinUIThemeTrackingStartsFromKeyboard = NO;
      WinUIThemeHighlightTracked(menu, WinUIThemeFirstTrackedItem(menu));
    }
  event = originalIMP(self, _cmd, mask, expiration, mode, flag);

  while (event != nil && flag)
    {
      NSEventType type = [event type];

      if (WinUIThemeTrackingRootView != nil && WinUIThemeMenuDismissed == NO)
        {
          /* libs-gui's loop closes a drop-down as a modifier key goes up
             or down: letting Alt go after Alt+Down would. */
          if (type == NSFlagsChanged && [WinUIThemeTrackingRootView isHorizontal] == NO)
            {
              WinUIThemeMenuBarHandleEvent(event);
              WinUIThemeMenuBarAltIsNotAlone();
              event = originalIMP(self, _cmd, mask, expiration, mode, flag);
              continue;
            }
          if (WinUIThemeKeysHoldHighlight)
            {
              NSPoint point = [NSEvent mouseLocation];

              if (type == NSLeftMouseDown || type == NSRightMouseDown || type == NSOtherMouseDown
                  || fabs(point.x - WinUIThemeKeysPointer.x) > 2.0
                  || fabs(point.y - WinUIThemeKeysPointer.y) > 2.0)
                {
                  WinUIThemeKeysHoldHighlight = NO;
                }
              else if (type == NSPeriodic || type == NSMouseMoved || type == NSLeftMouseDragged
                       || type == NSRightMouseDragged || type == NSOtherMouseDragged)
                {
                  event = originalIMP(self, _cmd, mask, expiration, mode, flag);
                  continue;
                }
            }
        }

      /* A window asked to close (WM_CLOSE: the taskbar's Close, a session
         ending) as a menu tracks: the menus close, as a native menu's do,
         and the close goes on. libs-gui's tracking hands the close to its
         window and tracks on, so the app looked hung (Workforce stress
         run). */
      if (WinUIThemeTrackingRootView != nil && WinUIThemeMenuDismissed == NO
          && type == NSAppKitDefined && [event subtype] == GSAppKitWindowClose)
        {
          WinUIThemeEndMenuTracking([WinUIThemeTrackingRootView menu], [event timestamp]);
          break;
        }

      if (WinUIThemeSpareReleases > 0 && type == NSLeftMouseUp && [event windowNumber] == 0)
        {
          WinUIThemeSpareReleases--;
          if (WinUIThemeTrackingRootView == nil
              || WinUIThemeSpareSession != WinUIThemeTrackingSession)
            {
              event = originalIMP(self, _cmd, mask, expiration, mode, flag);
              continue;
            }
          break;
        }
      if (WinUIThemeDropNextRelease && [event windowNumber] != 0
          && (type == NSLeftMouseUp || type == NSRightMouseUp || type == NSOtherMouseUp))
        {
          WinUIThemeDropNextRelease = NO;
          event = originalIMP(self, _cmd, mask, expiration, mode, flag);
          continue;
        }
      /* A click on an item with a submenu opens the submenu and leaves
         the menus open, as on Windows: libs-gui ends tracking on any
         release over an item. */
      if (WinUIThemeTrackingRootView != nil && [event windowNumber] != 0
          && (type == NSLeftMouseUp || type == NSRightMouseUp || type == NSOtherMouseUp)
          && WinUIThemeEventIsOnSubmenuItem(event))
        {
          event = originalIMP(self, _cmd, mask, expiration, mode, flag);
          continue;
        }
      if (WinUIThemeTrackingRootView != nil
          && (type == NSLeftMouseDown || type == NSRightMouseDown || type == NSOtherMouseDown)
          && WinUIThemeEventIsOutsideMenus(event))
        {
          WinUIThemeTrackingIgnoresRelease = NO;
          WinUIThemeDropNextRelease = YES;
          WinUIThemeEndMenuTracking([WinUIThemeTrackingRootView menu], [event timestamp]);
          event = originalIMP(self, _cmd, mask, expiration, mode, flag);
          continue;
        }
      break;
    }
  while (WinUIThemeTrackingIgnoresRelease && event != nil && flag)
    {
      NSEventType type = [event type];

      if (type == NSLeftMouseDown || type == NSRightMouseDown || type == NSOtherMouseDown)
        {
          WinUIThemeTrackingIgnoresRelease = NO;
        }
      else if (type == NSPeriodic || type == NSLeftMouseDragged || type == NSRightMouseDragged
               || type == NSOtherMouseDragged || type == NSMouseMoved)
        {
          NSPoint point = [NSEvent mouseLocation];

          /* The pointer onto another item. Only if the pointer moved: a
             menu that slides into place as it opens (#105) moves its items
             under a pointer that stays where it pressed, and a context
             menu opens with its corner there. */
          if (WinUIThemeTrackingIndexForEvent(event) != WinUIThemeTrackingFirstIndex
              && (fabs(point.x - WinUIThemeTrackingStartPoint.x) > 2.0
                  || fabs(point.y - WinUIThemeTrackingStartPoint.y) > 2.0))
            {
              WinUIThemeTrackingIgnoresRelease = NO;
            }
        }
      else if (type == NSLeftMouseUp || type == NSRightMouseUp || type == NSOtherMouseUp)
        {
          NSPoint point = [NSEvent mouseLocation];

          /* Released on the first item, or where it was pressed: a menu
             that opened under the pointer has an item there now, and
             Windows picks nothing on that release. */
          WinUIThemeTrackingIgnoresRelease = NO;
          if (WinUIThemeTrackingIndexForEvent(event) == WinUIThemeTrackingFirstIndex
              || (fabs(point.x - WinUIThemeTrackingStartPoint.x) <= 2.0
                  && fabs(point.y - WinUIThemeTrackingStartPoint.y) <= 2.0))
            {
              event = originalIMP(self, _cmd, mask, expiration, mode, flag);
              continue;
            }
        }
      break;
    }
  return event;
}

/* Pop-up buttons get the menu bar's treatment: libs-gui master then
   ignores the release of the click that opened the menu (in 0.32 the
   theme drops it, above). */
- (BOOL) doesProcessEventsForPopUpMenu
{
  return YES;
}

/* The menu bar's, context and pop-up buttons' menus in Windows 95 style:
   Escape closes them, and in 0.32 the opening click's release is dropped. */
- (BOOL) _overrideNSMenuViewMethod_trackWithEvent: (NSEvent *)event
{
  typedef BOOL (*TrackIMP)(id, SEL, NSEvent *);
  TrackIMP originalIMP = (TrackIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuView class]);
  NSMenuView *menuView = (NSMenuView *)self;
  NSMenuView *outerView = WinUIThemeTrackingMenuView;
  NSMenuView *outerRoot = WinUIThemeTrackingRootView;
  NSInteger outerIndex = WinUIThemeTrackingFirstIndex;
  BOOL outerIgnores = WinUIThemeTrackingIgnoresRelease;
  NSPoint outerStart = WinUIThemeTrackingStartPoint;
  NSTimer *escape = nil;
  BOOL result = NO;

  if (originalIMP == NULL)
    {
      return NO;
    }
  if (NSInterfaceStyleForKey(@"NSMenuInterfaceStyle", menuView) != NSWindows95InterfaceStyle
      || ([menuView isHorizontal] == NO
          && [[menuView menu] isTransient] == NO
          && WinUIThemeMenuIsOwnedByPopUp([menuView menu]) == NO))
    {
      return originalIMP(self, _cmd, event);
    }

  escape = [NSTimer timerWithTimeInterval: 0.05
                                   target: [WinUIThemeMenuEscape class]
                                 selector: @selector(closeMenuOnEscape:)
                                 userInfo: [menuView menu]
                                  repeats: YES];
  [[NSRunLoop currentRunLoop] addTimer: escape forMode: NSEventTrackingRunLoopMode];
  if (outerRoot == nil)
    {
      NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

      WinUIThemeTrackingRootView = menuView;
      WinUIThemeMenuDismissed = NO;
      WinUIThemeKeysHoldHighlight = NO;
      WinUIThemeTrackingStartsFromKeyboard = WinUIThemeNextMenuFromKeyboard;
      WinUIThemeNextMenuFromKeyboard = NO;
      DESTROY(WinUIThemePickedMenu);
      WinUIThemeTrackingInForeground = WinUIThemeAppIsForeground();
      WinUIThemeTrackingSession++;
      [center addObserver: [WinUIThemeMenuMoveWatcher class]
                 selector: @selector(windowMoved:)
                     name: NSWindowDidMoveNotification
                   object: nil];
      [center addObserver: [WinUIThemeMenuMoveWatcher class]
                 selector: @selector(windowMoved:)
                     name: NSWindowDidResizeNotification
                   object: nil];
    }
  if (WinUIThemeMenuTrackingEndsOnFirstRelease())
    {
      WinUIThemeTrackingMenuView = menuView;
      WinUIThemeTrackingFirstIndex = WinUIThemeTrackingIndexForEvent(event);
      WinUIThemeTrackingStartPoint = [NSEvent mouseLocation];
      WinUIThemeTrackingIgnoresRelease = YES;
    }

  NS_DURING
    {
      result = originalIMP(self, _cmd, event);
    }
  NS_HANDLER
    {
      [escape invalidate];
      if (outerRoot == nil)
        {
          [[NSNotificationCenter defaultCenter] removeObserver: [WinUIThemeMenuMoveWatcher class]];
        }
      WinUIThemeTrackingRootView = outerRoot;
      WinUIThemeTrackingMenuView = outerView;
      WinUIThemeTrackingFirstIndex = outerIndex;
      WinUIThemeTrackingIgnoresRelease = outerIgnores;
      WinUIThemeTrackingStartPoint = outerStart;
      [localException raise];
    }
  NS_ENDHANDLER

  [escape invalidate];
  if (outerRoot == nil)
    {
      [[NSNotificationCenter defaultCenter] removeObserver: [WinUIThemeMenuMoveWatcher class]];
    }
  /* Dismissed by Escape or a press outside: master leaves the menu bar's
     menu attached when the pointer isn't on the bar; close it. */
  if (outerRoot == nil && WinUIThemeMenuDismissed && [menuView isHorizontal])
    {
      [menuView setHighlightedItemIndex: -1];
      [[[menuView menu] attachedMenu] close];
    }
  WinUIThemeTrackingRootView = outerRoot;
  WinUIThemeTrackingMenuView = outerView;
  WinUIThemeTrackingFirstIndex = outerIndex;
  WinUIThemeTrackingIgnoresRelease = outerIgnores;
  WinUIThemeTrackingStartPoint = outerStart;
  if (outerRoot == nil)
    {
      WinUIThemeKeysHoldHighlight = NO;
      WinUIThemeTrackingStartsFromKeyboard = NO;
      if (WinUIThemePickedMenu != nil)
        {
          NSMenu *picked = AUTORELEASE(RETAIN(WinUIThemePickedMenu));

          DESTROY(WinUIThemePickedMenu);
          [picked performActionForItemAtIndex: WinUIThemePickedIndex];
        }
    }
  return result;
}

@end
