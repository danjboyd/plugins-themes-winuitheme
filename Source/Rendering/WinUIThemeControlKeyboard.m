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

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

/* The keys WinUI's controls take and libs-gui's don't (#105), as recorded
   by Tests/Scripts/Compare-Behaviour.ps1: Enter presses the focused
   button; the arrows move along a group of radio buttons; Space flips a
   switch; a slider's arrows move it by a hundredth of its range; a closed
   drop-down takes the arrows, Home, End and letters, and opens with
   Enter, Space, F4 or Alt+Down; Left and Right move between a dialog's
   buttons; Shift+F10 and the menu key open the context menu. Ctrl+A, C, X
   and V work in text where the app's menus have no such item.

   A view with its own -keyDown: gets Shift+F10 and the menu key first
   (the menu key as NSMenuFunctionKey); the theme's context menu opens
   only when the key reaches the window unused. Text views are the
   exception: NSTextView's -keyDown: keeps every key, so the menu opens
   for them first, whatever a subclass does with other keys.

   -[NSApplication sendEvent:] (WinUIThemeFocus.m) offers each key here
   first. Keys in an open menu are WinUIThemeMenuTracking.m's. */

static const unsigned short WinUIThemeMenuKeyCode = 0x5D;

static unichar
WinUIThemeControlKey(NSEvent *event)
{
  NSString *characters = [event charactersIgnoringModifiers];

  return ([characters length] > 0) ? [characters characterAtIndex: 0] : 0;
}

static BOOL
WinUIThemeKeyIsReturn(unichar key)
{
  return key == NSCarriageReturnCharacter || key == NSEnterCharacter || key == NSNewlineCharacter;
}

static BOOL
WinUIThemeButtonIsToggle(NSButton *button)
{
  NSButtonCell *cell = [button cell];

  return WinUIThemeButtonCellIsRadio(cell) || WinUIThemeButtonCellIsCheckbox(cell);
}

/* Views as they're read: top to bottom, then left to right. */
static NSInteger
WinUIThemeCompareReadingOrder(id first, id second, void *context)
{
  NSRect a = [first convertRect: [first bounds] toView: nil];
  NSRect b = [second convertRect: [second bounds] toView: nil];

  (void)context;
  if (fabs(NSMidY(a) - NSMidY(b)) > 2.0)
    {
      return NSMidY(a) > NSMidY(b) ? NSOrderedAscending : NSOrderedDescending;
    }
  if (NSMidX(a) == NSMidX(b))
    {
      return NSOrderedSame;
    }
  return NSMidX(a) < NSMidX(b) ? NSOrderedAscending : NSOrderedDescending;
}

/* The enabled buttons beside `button` that go with it: the radio buttons
   of its group (the same superview and action), or a dialog's buttons. */
static NSArray *
WinUIThemeButtonsWith(NSButton *button, BOOL radio)
{
  NSMutableArray *buttons = [NSMutableArray array];
  NSEnumerator *views = [[[button superview] subviews] objectEnumerator];
  NSView *view = nil;

  while ((view = [views nextObject]) != nil)
    {
      NSButton *other = (NSButton *)view;

      if ([view isKindOfClass: [NSButton class]] == NO || [view isHidden] || [other isEnabled] == NO
          || [other acceptsFirstResponder] == NO)
        {
          continue;
        }
      if (radio == NO || (WinUIThemeButtonCellIsRadio([other cell])
                          && sel_isEqual([other action], [button action])))
        {
          [buttons addObject: view];
        }
    }
  [buttons sortUsingFunction: WinUIThemeCompareReadingOrder context: NULL];
  return buttons;
}

/* Focus to the button `step` along from `button`; it stays at the ends. */
static BOOL
WinUIThemeMoveFocusAmong(NSArray *buttons, NSButton *button, NSInteger step)
{
  NSUInteger index = [buttons indexOfObjectIdenticalTo: button];
  NSInteger next = (NSInteger)index + step;

  if (index == NSNotFound || [buttons count] < 2)
    {
      return NO;
    }
  if (next >= 0 && next < (NSInteger)[buttons count])
    {
      [[button window] makeFirstResponder: [buttons objectAtIndex: next]];
    }
  return YES;
}

BOOL
WinUIThemePopupItemIsStop(NSMenu *menu, NSInteger index)
{
  NSMenuItem *item = nil;

  if (index < 0 || index >= [menu numberOfItems])
    {
      return NO;
    }
  item = (NSMenuItem *)[menu itemAtIndex: index];
  return [item isSeparatorItem] == NO && [[item title] length] > 0 && [item isEnabled];
}

/* The item a key moves to in a drop-down's menu from `from`: the arrows
   by one, Home and End to the ends, a letter to the next that starts with
   it. `from` when there's none; NSNotFound for another key. */
NSInteger
WinUIThemePopupIndexForKey(NSMenu *menu, NSInteger from, unichar key)
{
  NSInteger count = [menu numberOfItems];
  NSInteger index;
  NSInteger step = 1;

  switch (key)
    {
      case NSDownArrowFunctionKey:
        index = from + 1;
        break;
      case NSUpArrowFunctionKey:
        index = from - 1;
        step = -1;
        break;
      case NSHomeFunctionKey:
        index = 0;
        break;
      case NSEndFunctionKey:
        index = count - 1;
        step = -1;
        break;
      default:
        {
          NSString *typed = nil;
          NSInteger tries;

          if (key <= ' ' || key >= 0xF700
              || [[NSCharacterSet alphanumericCharacterSet] characterIsMember: key] == NO)
            {
              return NSNotFound;
            }
          typed = [NSString stringWithCharacters: &key length: 1];
          for (tries = 1; tries <= count; tries++)
            {
              index = (MAX(from, -1) + tries) % count;
              if (WinUIThemePopupItemIsStop(menu, index)
                  && [[[menu itemAtIndex: index] title] rangeOfString: typed
                       options: NSCaseInsensitiveSearch | NSAnchoredSearch].location != NSNotFound)
                {
                  return index;
                }
            }
          return from;
        }
    }
  while (index >= 0 && index < count)
    {
      if (WinUIThemePopupItemIsStop(menu, index))
        {
          return index;
        }
      index += step;
    }
  return from;
}

/* Opens the drop-down as a click does, so the same loop runs its menu. */
static void
WinUIThemeOpenPopup(NSPopUpButton *popup, NSEvent *key)
{
  NSRect bounds = [popup bounds];
  NSEvent *press = [NSEvent mouseEventWithType: NSLeftMouseDown
                                      location: [popup convertPoint: NSMakePoint(NSMidX(bounds), NSMidY(bounds))
                                                             toView: nil]
                                 modifierFlags: 0
                                     timestamp: [key timestamp]
                                  windowNumber: [[popup window] windowNumber]
                                       context: [key context]
                                   eventNumber: 0
                                    clickCount: 1
                                      pressure: 1.0];

  WinUIThemeMenuOpensFromKeyboard(YES);
  [[popup cell] trackMouse: press inRect: bounds ofView: popup untilMouseUp: YES];
  WinUIThemeMenuOpensFromKeyboard(NO);
  [popup setNeedsDisplay: YES];
}

static BOOL
WinUIThemePopupKey(NSPopUpButton *popup, NSEvent *event, unichar key, NSUInteger modifiers)
{
  NSInteger selected = [popup indexOfSelectedItem];
  NSInteger index;

  if ([popup numberOfItems] == 0)
    {
      return NO;
    }
  if (modifiers == 0 && (key == ' ' || WinUIThemeKeyIsReturn(key)))
    {
      WinUIThemeOpenPopup(popup, event);
      return YES;
    }
  if ([popup pullsDown])
    {
      return NO;
    }
  if ((modifiers == 0 && key == NSF4FunctionKey)
      || (modifiers == NSAlternateKeyMask
          && (key == NSDownArrowFunctionKey || key == NSUpArrowFunctionKey)))
    {
      WinUIThemeOpenPopup(popup, event);
      return YES;
    }
  if (modifiers != 0)
    {
      return NO;
    }
  index = WinUIThemePopupIndexForKey([popup menu], selected, key);
  if (index == NSNotFound)
    {
      return NO;
    }
  if (index != selected && index >= 0)
    {
      [[popup menu] performActionForItemAtIndex: index];
      [popup synchronizeTitleAndSelectedItem];
      [popup setNeedsDisplay: YES];
    }
  return YES;
}

/* WinUI's slider moves by SmallChange, 1 on its 0 to 100. libs-gui moves
   by a twentieth of the range; its Page Up and Down, which WinUI's
   ignores, are left as they are. */
static BOOL
WinUIThemeSliderKey(NSSlider *slider, unichar key)
{
  double least = [slider minValue];
  double most = [slider maxValue];
  double value = [slider doubleValue];
  double step = (most - least) / 100.0;
  double moved;

  if ([slider allowsTickMarkValuesOnly] || most <= least)
    {
      return NO;
    }
  if (key == NSLeftArrowFunctionKey || key == NSDownArrowFunctionKey)
    {
      step = -step;
    }
  else if (key != NSRightArrowFunctionKey && key != NSUpArrowFunctionKey)
    {
      return NO;
    }
  moved = MIN(most, MAX(least, value + step));
  if (moved != value)
    {
      [slider setDoubleValue: moved];
      [slider sendAction: [slider action] to: [slider target]];
    }
  return YES;
}

/* The caret in a text view, in its own coordinates. libs-gui's
   -firstRectForCharacterRange: gives the text container's coordinates, and
   nothing for an empty selection, so it's found from the layout. */
static NSRect
WinUIThemeTextViewCaretRect(NSTextView *view)
{
  NSLayoutManager *layout = [view layoutManager];
  NSTextContainer *container = [view textContainer];
  NSString *string = [view string];
  NSUInteger length = [string length];
  NSUInteger location = [view selectedRange].location;
  NSPoint origin = [view textContainerOrigin];
  NSRect caret = NSZeroRect;

  if (layout == nil || container == nil)
    {
      return NSZeroRect;
    }
  if (length == 0)
    {
      caret = [layout extraLineFragmentRect];
      caret.size.width = 1.0;
    }
  else if (location >= length
           && [string characterAtIndex: length - 1] == '\n'
           && NSIsEmptyRect([layout extraLineFragmentRect]) == NO)
    {
      caret = [layout extraLineFragmentRect];
      caret.size.width = 1.0;
    }
  else
    {
      NSUInteger index = MIN(location, length - 1);
      NSRange glyphs = [layout glyphRangeForCharacterRange: NSMakeRange(index, 1)
                                      actualCharacterRange: NULL];

      caret = [layout boundingRectForGlyphRange: glyphs inTextContainer: container];
      if (location >= length)
        {
          caret.origin.x = NSMaxX(caret);
        }
      caret.size.width = 1.0;
    }
  if (NSHeight(caret) <= 0.0)
    {
      return NSZeroRect;
    }
  return NSOffsetRect(caret, origin.x, origin.y);
}

/* Where a context menu asked for from the keyboard opens, in the view:
   under the caret or the selected row, or in the middle of the view. */
static NSPoint
WinUIThemeContextMenuPoint(NSView *view, CGFloat *lineTop)
{
  NSRect rect = [view visibleRect];
  BOOL whole = YES;

  if ([view isKindOfClass: [NSTableView class]] && [(NSTableView *)view selectedRow] >= 0)
    {
      NSRect row = NSIntersectionRect(rect, [(NSTableView *)view rectOfRow: [(NSTableView *)view selectedRow]]);

      whole = NSIsEmptyRect(row);
      rect = whole ? rect : row;
    }
  else if ([view isKindOfClass: [NSTextView class]])
    {
      NSRect caret = NSIntersectionRect(rect, WinUIThemeTextViewCaretRect((NSTextView *)view));

      whole = NSIsEmptyRect(caret);
      rect = whole ? rect : caret;
    }
  if (whole)
    {
      *lineTop = NSMidY(rect);
      return NSMakePoint(NSMidX(rect), NSMidY(rect));
    }
  *lineTop = [view isFlipped] ? NSMinY(rect) : NSMaxY(rect);
  return NSMakePoint(NSMinX(rect), [view isFlipped] ? NSMaxY(rect) : NSMinY(rect));
}

static BOOL
WinUIThemeOpenContextMenu(NSView *view, NSEvent *key)
{
  NSWindow *window = [view window];
  CGFloat lineTop = 0.0;
  NSPoint inView = WinUIThemeContextMenuPoint(view, &lineTop);
  NSPoint point = [view convertPoint: inView toView: nil];
  NSPoint top = [view convertPoint: NSMakePoint(inView.x, lineTop) toView: nil];
  NSEvent *press = [NSEvent mouseEventWithType: NSRightMouseDown
                                      location: point
                                 modifierFlags: 0
                                     timestamp: [key timestamp]
                                  windowNumber: [window windowNumber]
                                       context: [key context]
                                   eventNumber: 0
                                    clickCount: 1
                                      pressure: 1.0];
  NSView *holder = view;
  NSMenu *menu = nil;

  while (holder != nil && (menu = [holder menuForEvent: press]) == nil)
    {
      holder = [holder superview];
    }
  if (menu == nil || [menu numberOfItems] == 0)
    {
      return NO;
    }
  WinUIThemeSetContextMenuAnchor([window convertBaseToScreen: point],
                                 [window convertBaseToScreen: top].y);
  WinUIThemeMenuOpensFromKeyboard(YES);
  [NSMenu popUpContextMenu: menu withEvent: press forView: holder];
  WinUIThemeMenuOpensFromKeyboard(NO);
  WinUIThemeClearContextMenuAnchor();
  return YES;
}

/* Caps Lock reads as Shift in libs-back's key events. */
static BOOL
WinUIThemeShiftIsHeld(NSUInteger modifiers)
{
#ifdef _WIN32
  if ((GetKeyState(VK_CAPITAL) & 1) != 0 && GetKeyState(VK_SHIFT) >= 0)
    {
      return NO;
    }
#endif
  return (modifiers & NSShiftKeyMask) != 0;
}

/* Shift+F10, or the menu key: libs-back gives it no characters, and the
   theme passes it on as NSMenuFunctionKey. */
static BOOL
WinUIThemeIsContextMenuKey(NSEvent *event, unichar key, NSUInteger modifiers)
{
  if (modifiers == 0
      && (key == NSMenuFunctionKey || ([event keyCode] == WinUIThemeMenuKeyCode && key == 0)))
    {
      return YES;
    }
  return key == NSF10FunctionKey && modifiers == NSShiftKeyMask && WinUIThemeShiftIsHeld(modifiers);
}

/* Whether the view's -keyDown: is the app's (or another bundle's), not
   libs-gui's own. A text view never is: a subclass that sends Enter
   still passes other keys to NSTextView, which keeps them. */
static BOOL
WinUIThemeViewTakesItsOwnKeys(NSView *view)
{
  SEL selector = @selector(keyDown:);
  Class owner = [view class];
  IMP imp = [owner instanceMethodForSelector: selector];
  Class above;

  if ([view isKindOfClass: [NSText class]])
    {
      return NO;
    }

  while ((above = [owner superclass]) != Nil && [above instanceMethodForSelector: selector] == imp)
    {
      owner = above;
    }
#ifdef _WIN32
  {
    /* By the module the code is in: gnustep-cli's NSBundle gives the
       app's bundle for libs-gui's classes too. */
    IMP stock = [NSView instanceMethodForSelector: selector];
    HMODULE ownerModule = NULL;
    HMODULE stockModule = NULL;
    DWORD flags = GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS
      | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT;

    if (GetModuleHandleExW(flags, (LPCWSTR)(void *)imp, &ownerModule)
        && GetModuleHandleExW(flags, (LPCWSTR)(void *)stock, &stockModule))
      {
        return ownerModule != stockModule;
      }
  }
#endif
  return [NSBundle bundleForClass: owner] != [NSBundle bundleForClass: [NSView class]];
}

/* Ctrl+A, C, X and V in text, unless a menu item or button has the key. */
static BOOL
WinUIThemeTextKey(NSText *text, NSEvent *event, unichar key)
{
  SEL action = NULL;

  switch (key)
    {
      case 'a': action = @selector(selectAll:); break;
      case 'c': action = @selector(copy:); break;
      case 'x': action = @selector(cut:); break;
      case 'v': action = @selector(paste:); break;
      default: return NO;
    }
  if ([[text window] performKeyEquivalent: event] == NO
      && [[NSApp mainMenu] performKeyEquivalent: event] == NO
      && [[NSApp servicesMenu] performKeyEquivalent: event] == NO)
    {
      [text tryToPerform: action with: nil];
    }
  return YES;
}

BOOL
WinUIThemeControlHandleKey(NSEvent *event, BOOL focusWasVisible)
{
  NSWindow *window = [NSApp keyWindow];
  id responder = [window firstResponder];
  unichar key = WinUIThemeControlKey(event);
  NSUInteger modifiers = [event modifierFlags]
    & (NSShiftKeyMask | NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask);
  NSView *view = nil;

  if (window == nil || [event window] != window || [responder isKindOfClass: [NSView class]] == NO)
    {
      return NO;
    }
  view = AUTORELEASE(RETAIN((NSView *)responder));

  if (WinUIThemeIsContextMenuKey(event, key, modifiers))
    {
      if (WinUIThemeViewTakesItsOwnKeys(view) == NO)
        {
          return WinUIThemeOpenContextMenu(view, event);
        }
      if (key == 0)
        {
          unichar menuKey = NSMenuFunctionKey;
          NSString *characters = [NSString stringWithCharacters: &menuKey length: 1];

          /* Back through -sendEvent:, which now passes it on. */
          [NSApp sendEvent: [NSEvent keyEventWithType: [event type]
                                             location: [event locationInWindow]
                                        modifierFlags: [event modifierFlags] | NSFunctionKeyMask
                                            timestamp: [event timestamp]
                                         windowNumber: [event windowNumber]
                                              context: [event context]
                                           characters: characters
                          charactersIgnoringModifiers: characters
                                            isARepeat: [event isARepeat]
                                              keyCode: [event keyCode]]];
          return YES;
        }
      /* The view's -keyDown: first; -[NSWindow keyDown:] below if unused. */
      return NO;
    }
  if ([view isKindOfClass: [NSText class]])
    {
      return modifiers == NSCommandKeyMask && WinUIThemeTextKey((NSText *)view, event, key);
    }
  if ([view isKindOfClass: [NSControl class]] == NO || [(NSControl *)view isEnabled] == NO)
    {
      return NO;
    }
  /* Letters come with Shift under Caps Lock. */
  modifiers &= ~NSShiftKeyMask;
  if ([view isKindOfClass: [NSPopUpButton class]])
    {
      return WinUIThemePopupKey((NSPopUpButton *)view, event, key, modifiers);
    }
  if (modifiers != 0)
    {
      return NO;
    }
  if ([view isKindOfClass: [NSSlider class]])
    {
      return WinUIThemeSliderKey((NSSlider *)view, key);
    }
  if ([view isKindOfClass: [NSSwitch class]])
    {
      if (key != ' ')
        {
          return NO;
        }
      [(NSSwitch *)view performClick: nil];
      return YES;
    }
  if ([view isKindOfClass: [NSButton class]])
    {
      NSButton *button = (NSButton *)view;
      NSInteger step = 0;

      if (key == NSRightArrowFunctionKey || key == NSDownArrowFunctionKey)
        {
          step = 1;
        }
      else if (key == NSLeftArrowFunctionKey || key == NSUpArrowFunctionKey)
        {
          step = -1;
        }
      if (step != 0)
        {
          BOOL radio = WinUIThemeButtonCellIsRadio([button cell]);

          return (radio || WinUIThemeWindowIsAlert(window))
            && WinUIThemeMoveFocusAmong(WinUIThemeButtonsWith(button, radio), button, step);
        }
      if (WinUIThemeKeyIsReturn(key) && WinUIThemeButtonIsToggle(button) == NO)
        {
          /* With no ring to say this button has the focus, the window's
             default button comes first. */
          if (focusWasVisible || [window performKeyEquivalent: event] == NO)
            {
              [button performClick: nil];
            }
          return YES;
        }
    }
  return NO;
}

/* An alert as it's shown. libs-gui asks for the keyboard before the panel
   counts as visible, which does nothing, so its keys went to the window
   behind and were dropped: Enter and Escape didn't work. The default
   button has the focus, as ContentDialog's. */
void
WinUIThemeFocusAlert(NSWindow *window)
{
  NSEnumerator *views = [[[window contentView] subviews] objectEnumerator];
  NSView *view = nil;

  if ([NSApp isActive] == NO || [NSApp modalWindow] != window)
    {
      return;
    }
  if ([window isKeyWindow] == NO)
    {
      [window makeKeyWindow];
    }
  if ([[window firstResponder] isKindOfClass: [NSButton class]])
    {
      return;
    }
  while ((view = [views nextObject]) != nil)
    {
      if ([view isKindOfClass: [NSButton class]] && [view isHidden] == NO
          && [[(NSButton *)view keyEquivalent] isEqualToString: @"\r"])
        {
          [window makeFirstResponder: view];
          return;
        }
    }
}

typedef void (*WinUIThemeKeyDownIMP)(id, SEL, NSEvent *);

@implementation WinUITheme (ControlKeyboard)

/* Shift+F10 or the menu key that the first responder's own -keyDown:
   and those after it passed on: the theme's context menu for the first
   responder. (For other views -sendEvent: has already offered it.) */
- (void) _overrideNSWindowMethod_keyDown: (NSEvent *)event
{
  WinUIThemeKeyDownIMP originalIMP
    = (WinUIThemeKeyDownIMP)WinUIThemeOriginalMethod(_cmd, self, [NSWindow class]);
  NSWindow *window = (NSWindow *)self;
  id responder = [window firstResponder];
  NSUInteger modifiers = [event modifierFlags]
    & (NSShiftKeyMask | NSControlKeyMask | NSAlternateKeyMask | NSCommandKeyMask);

  if ([event type] == NSKeyDown
      && [responder isKindOfClass: [NSView class]]
      && WinUIThemeViewTakesItsOwnKeys((NSView *)responder)
      && WinUIThemeIsContextMenuKey(event, WinUIThemeControlKey(event), modifiers)
      && WinUIThemeOpenContextMenu(AUTORELEASE(RETAIN((NSView *)responder)), event))
    {
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, event);
    }
}

@end
