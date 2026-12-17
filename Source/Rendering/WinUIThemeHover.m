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
#import <objc/runtime.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

/* Pointer-over state for controls, for WinUI's PointerOver visual states.
   libs-gui registers no tracking rects for buttons, so the theme adds one
   the first time a control is drawn (and again when its size changes; the
   rect is in view coordinates, so moves don't matter) and records enter
   and exit events. (The window's -mouseLocationOutsideOfEventStream goes
   stale at draw time.) */

static char WinUIThemeHoverTagKey;
static char WinUIThemeHoverSizeKey;
static char WinUIThemeHoverKey;
/* The window's frame when the pointer entered: a window that moved or
   resized under a still pointer sends no exit (#105). */
static char WinUIThemeHoverFrameKey;

/* Whether the real pointer is over the view, on top: Windows' own window
   under it is the view's. `where`, if given, is the pointer in the view. */
static BOOL
WinUIThemePointerIsOverAt(NSView *view, NSPoint *where)
{
#ifdef _WIN32
  NSWindow *window = [view window];
  POINT cursor;
  HWND under;
  NSPoint point;

  if (window == nil || [window isVisible] == NO
      || [window respondsToSelector: @selector(windowHandle)] == NO
      || GetCursorPos(&cursor) == FALSE)
    {
      return NO;
    }
  under = WindowFromPoint(cursor);
  if (under == NULL || GetAncestor(under, GA_ROOT) != (HWND)[window windowHandle])
    {
      return NO;
    }
  point = NSMakePoint(cursor.x, NSHeight([[NSScreen mainScreen] frame]) - cursor.y);
  point = [view convertPoint: [window convertScreenToBase: point] fromView: nil];
  if (where != NULL)
    {
      *where = point;
    }
  return NSMouseInRect(point, [view visibleRect], [view isFlipped]);
#else
  (void)view;
  (void)where;
  return NO;
#endif
}

static BOOL
WinUIThemePointerIsOver(NSView *view)
{
  return WinUIThemePointerIsOverAt(view, NULL);
}

BOOL
WinUIThemePointerButtonIsDown(void)
{
#ifdef _WIN32
  /* The physical button, so the right one where they're swapped. */
  return (GetAsyncKeyState(GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON) & 0x8000) != 0;
#else
  return NO;
#endif
}

void
WinUIThemeAskForPointerLeave(void)
{
#ifdef _WIN32
  POINT cursor;
  HWND under;
  DWORD process = 0;
  TRACKMOUSEEVENT track;

  if (GetCursorPos(&cursor) == FALSE || (under = WindowFromPoint(cursor)) == NULL)
    {
      return;
    }
  GetWindowThreadProcessId(under, &process);
  if (process != GetCurrentProcessId())
    {
      return;
    }
  track.cbSize = sizeof(track);
  track.dwFlags = TME_LEAVE;
  track.hwndTrack = under;
  track.dwHoverTime = 0;
  TrackMouseEvent(&track);
#endif
}

static void
WinUIThemeRecordHover(NSView *view, BOOL hover)
{
  objc_setAssociatedObject(view, &WinUIThemeHoverKey,
                           hover ? [NSNumber numberWithBool: YES] : nil,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  objc_setAssociatedObject(view, &WinUIThemeHoverFrameKey,
                           hover ? [NSValue valueWithRect: [[view window] frame]] : nil,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

@interface WinUIThemeHoverTracker : NSObject
+ (WinUIThemeHoverTracker *) sharedTracker;
@end

@implementation WinUIThemeHoverTracker

+ (WinUIThemeHoverTracker *) sharedTracker
{
  static WinUIThemeHoverTracker *tracker = nil;

  if (tracker == nil)
    {
      tracker = [WinUIThemeHoverTracker new];
    }
  return tracker;
}

- (void) setHover: (BOOL)hover forEvent: (NSEvent *)event
{
  NSView *view = (NSView *)[event userData];

  if (view == nil)
    {
      return;
    }
  WinUIThemeRecordHover(view, hover);
  [view setNeedsDisplay: YES];
}

- (void) mouseEntered: (NSEvent *)event
{
  [self setHover: YES forEvent: event];
  WinUIThemeAskForPointerLeave();
}

- (void) mouseExited: (NSEvent *)event
{
  [self setHover: NO forEvent: event];
}

@end

void
WinUIThemeTrackHover(NSView *view)
{
  NSNumber *tag = nil;
  NSValue *size = nil;
  NSSize bounds;

  if (view == nil || [view window] == nil)
    {
      return;
    }
  bounds = [view bounds].size;
  size = objc_getAssociatedObject(view, &WinUIThemeHoverSizeKey);
  if (size != nil && NSEqualSizes([size sizeValue], bounds))
    {
      return;
    }
  tag = objc_getAssociatedObject(view, &WinUIThemeHoverTagKey);
  if (tag != nil)
    {
      [view removeTrackingRect: [tag integerValue]];
    }
  tag = [NSNumber numberWithInteger: [view addTrackingRect: [view bounds]
                                                     owner: [WinUIThemeHoverTracker sharedTracker]
                                                  userData: view
                                              assumeInside: NO]];
  objc_setAssociatedObject(view, &WinUIThemeHoverTagKey, tag, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  objc_setAssociatedObject(view, &WinUIThemeHoverSizeKey, [NSValue valueWithSize: bounds],
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  /* A rect added under the pointer gets no entering, only the exit:
     a control that appears under the pointer is hovered from the start
     (#105). */
  if (WinUIThemeViewIsHovered(view) == NO && WinUIThemePointerIsOver(view))
    {
      WinUIThemeRecordHover(view, YES);
    }
}

/* For a view that learns of the pointer otherwise, as a table does from
   -mouseMoved:. A pointer already inside when the tracking rect was added
   brings no entering, only the exit when it leaves. */
void
WinUIThemeSetViewHovered(NSView *view, BOOL hovered)
{
  if (view == nil || WinUIThemeViewIsHovered(view) == hovered)
    {
      return;
    }
  WinUIThemeRecordHover(view, hovered);
}

BOOL
WinUIThemeViewIsHovered(NSView *view)
{
  NSValue *frame = nil;

  if (view == nil || objc_getAssociatedObject(view, &WinUIThemeHoverKey) == nil)
    {
      return NO;
    }
  /* The window moved or resized since the pointer came in (the caption's
     maximize button as the window restores): over it still, or not. */
  frame = objc_getAssociatedObject(view, &WinUIThemeHoverFrameKey);
  if (frame != nil && NSEqualRects([frame rectValue], [[view window] frame]) == NO)
    {
      if (WinUIThemePointerIsOver(view) == NO)
        {
          WinUIThemeRecordHover(view, NO);
          return NO;
        }
      WinUIThemeRecordHover(view, YES);
    }
  return YES;
}

/* Which of a view's items the pointer is over (a SelectorBar's), from a
   tracking rect for each. */
@interface WinUIThemeItemHover : NSObject
{
@public
  NSArray *_rects;
  NSMutableArray *_tags;
  NSInteger _over;
  NSRect _windowFrame;
  NSView *_view;  /* Not retained: it owns this. */
}
@end

@implementation WinUIThemeItemHover

- (void) dealloc
{
  RELEASE(_rects);
  RELEASE(_tags);
  [super dealloc];
}

/* From the real pointer, for what brings no event: an item that appears,
   or whose window moves, under a still pointer. */
- (void) readPointer
{
  NSPoint point;
  NSUInteger i;

  _over = NSNotFound;
  _windowFrame = [[_view window] frame];
  if (WinUIThemePointerIsOverAt(_view, &point) == NO)
    {
      return;
    }
  for (i = 0; i < [_rects count]; i++)
    {
      if (NSMouseInRect(point, [[_rects objectAtIndex: i] rectValue], [_view isFlipped]))
        {
          _over = i;
          return;
        }
    }
}

- (void) mouseEntered: (NSEvent *)event
{
  _over = (NSInteger)(intptr_t)[event userData];
  _windowFrame = [[_view window] frame];
  [_view setNeedsDisplay: YES];
  WinUIThemeAskForPointerLeave();
}

- (void) mouseExited: (NSEvent *)event
{
  /* The next item's entering may come first. */
  if (_over == (NSInteger)(intptr_t)[event userData])
    {
      _over = NSNotFound;
      [_view setNeedsDisplay: YES];
    }
}

@end

static char WinUIThemeItemHoverKey;

NSInteger
WinUIThemeHoveredItem(NSView *view, NSArray *rects)
{
  WinUIThemeItemHover *hover = nil;
  NSUInteger i;

  if (view == nil || [view window] == nil)
    {
      return NSNotFound;
    }
  hover = objc_getAssociatedObject(view, &WinUIThemeItemHoverKey);
  if (hover == nil)
    {
      hover = [WinUIThemeItemHover new];
      hover->_view = view;
      hover->_tags = [NSMutableArray new];
      hover->_over = NSNotFound;
      objc_setAssociatedObject(view, &WinUIThemeItemHoverKey, hover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      RELEASE(hover);
    }
  if ([hover->_rects isEqualToArray: rects] == NO)
    {
      for (i = 0; i < [hover->_tags count]; i++)
        {
          [view removeTrackingRect: [[hover->_tags objectAtIndex: i] integerValue]];
        }
      [hover->_tags removeAllObjects];
      for (i = 0; i < [rects count]; i++)
        {
          NSInteger tag = [view addTrackingRect: [[rects objectAtIndex: i] rectValue]
                                          owner: hover
                                       userData: (void *)(intptr_t)i
                                   assumeInside: NO];

          [hover->_tags addObject: [NSNumber numberWithInteger: tag]];
        }
      ASSIGN(hover->_rects, rects);
      [hover readPointer];
    }
  else if (hover->_over != NSNotFound
           && NSEqualRects(hover->_windowFrame, [[view window] frame]) == NO)
    {
      [hover readPointer];
    }
  return hover->_over;
}
