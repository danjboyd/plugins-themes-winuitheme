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
#import "../Settings/WinUIThemeSettings.h"

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSTheme.h>
#import <objc/runtime.h>

/* WinUI's ScrollBar (#29). The content runs under the scroll bars, which
   show only while it scrolls or the pointer is over them, then fade: a 2px
   indicator while scrolling; under the pointer a track with a 6px thumb
   and arrow glyphs at its ends. Ported from the Adwaita theme's overlay
   scrollers.

   With Windows' "Automatically hide scroll bars" off, in high contrast, or
   with WinUIThemeOverlayScrollbars NO, scroll bars keep their strips and
   are always shown, expanded.

   libs-gui lays the scroll view out (-tile) with the scrollers beside the
   content; here the clip view (and a table's header) is widened under
   them and they're put on top. Overlapping the content brings three
   things to take care of: the clip view must redraw rather than copy its
   pixels on scrolling (it would copy the scroller's along), a scroller's
   redraws go through the scroll view (it's no longer opaque), and a
   hidden scroller lets presses through to the content. */

/* How long the indicator stays after the last scroll, and how long it
   takes to fade. */
static const NSTimeInterval WinUIThemeOverlayLinger = 1.0;
static const NSTimeInterval WinUIThemeOverlayFade = 0.2;
static const NSTimeInterval WinUIThemeOverlayStep = 0.04;

static char WinUIThemeOverlayStateKey;

@interface NSObject (WinUIThemeOverlayScrollers)
- (NSView *) headerView;
@end

BOOL
WinUIThemeUsesOverlayScrollers(void)
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  GSTheme *theme = [GSTheme theme];

  if ([theme isKindOfClass: [WinUITheme class]] == NO)
    {
      return NO;
    }
  if ([defaults objectForKey: @"WinUIThemeOverlayScrollbars"] != nil)
    {
      return [defaults boolForKey: @"WinUIThemeOverlayScrollbars"];
    }
  if ([[(WinUITheme *)theme settings] highContrastEnabled])
    {
      return NO;
    }
  return [[(WinUITheme *)theme settings] dynamicScrollbarsEnabled];
}

/* Whether scroll bars overlaid when last looked at: -1 not yet. */
static int WinUIThemeOverlayScrollersWere = -1;

static void
WinUIThemeRetileScrollViews(NSView *view)
{
  NSEnumerator *subviews = [[view subviews] objectEnumerator];
  NSView *subview;

  if ([view isKindOfClass: [NSScrollView class]])
    {
      NSScrollView *scrollView = (NSScrollView *)view;

      [scrollView tile];
      [scrollView reflectScrolledClipView: [scrollView contentView]];
      [scrollView setNeedsDisplay: YES];
    }
  while ((subview = [subviews nextObject]) != nil)
    {
      WinUIThemeRetileScrollViews(subview);
    }
}

/* The setting is read as a scroll view lays itself out, so one already
   open kept the old layout (content beside the strip, or under none)
   until it next resized, though Theme Settings applies it live. */
void
WinUIThemeOverlayScrollersSettingChanged(void)
{
  int now = WinUIThemeUsesOverlayScrollers() ? 1 : 0;
  BOOL changed = (WinUIThemeOverlayScrollersWere != -1 && now != WinUIThemeOverlayScrollersWere);
  NSEnumerator *windows;
  NSWindow *window;

  WinUIThemeOverlayScrollersWere = now;
  if (changed == NO || NSApp == nil)
    {
      return;
    }
  windows = [[NSApp windows] objectEnumerator];
  while ((window = [windows nextObject]) != nil)
    {
      NSView *frameView = [[window contentView] superview];

      WinUIThemeRetileScrollViews(frameView != nil ? frameView : [window contentView]);
    }
}

/* A scroll view's overlay scrollers: shown how much, the pointer over
   which, when to start fading. */
@interface WinUIThemeOverlayState : NSObject
{
@public
  NSScrollView *scrollView;     /* Not retained: it holds this. */
  CGFloat alpha;
  NSScroller *hovered;          /* Not retained: a subview of scrollView. */
  NSDate *hideAt;
  NSTimer *timer;
  NSPoint origin;
  BOOL originKnown;
  /* Widening the clip view has libs-gui reflect the scroll and, with
     auto-hiding scrollers, tile again: that nested tile is skipped. */
  BOOL adjusting;
  NSTrackingRectTag tags[2];
}
- (void) reveal;
- (void) redisplay;
- (void) tick: (NSTimer *)timer;
- (void) stopTimer;
@end

/* The fade timer's target. A timer retains its target, so the state
   can't be: it would outlive its scroll view (which holds it) and tick on
   freed views (plugins-themes-Adwaita#38). The state stops the timer and
   lets go of this when it goes. */
@interface WinUIThemeOverlayTicker : NSObject
{
@public
  WinUIThemeOverlayState *state;        /* Not retained. */
}
@end

@implementation WinUIThemeOverlayTicker

- (void) tick: (NSTimer *)timer
{
  [state tick: timer];
}

@end

static WinUIThemeOverlayState *
WinUIThemeOverlayStateFor(NSScrollView *scrollView, BOOL create)
{
  WinUIThemeOverlayState *state = objc_getAssociatedObject(scrollView, &WinUIThemeOverlayStateKey);

  if (state == nil && create)
    {
      state = AUTORELEASE([WinUIThemeOverlayState new]);
      state->scrollView = scrollView;
      objc_setAssociatedObject(scrollView, &WinUIThemeOverlayStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  return state;
}

@implementation WinUIThemeOverlayState

- (void) dealloc
{
  [self stopTimer];
  RELEASE(hideAt);
  [super dealloc];
}

- (void) stopTimer
{
  if (timer != nil)
    {
      WinUIThemeOverlayTicker *ticker = [timer userInfo];

      ticker->state = nil;
      [timer invalidate];
      DESTROY(timer);
    }
}

/* The scrollers' strips, redrawn from the scroll view: they aren't
   opaque, and what's under them has to be drawn first. */
- (void) redisplay
{
  NSScroller *scrollers[2] = { [scrollView verticalScroller], [scrollView horizontalScroller] };
  int i;

  for (i = 0; i < 2; i++)
    {
      if (scrollers[i] != nil && [scrollers[i] superview] == scrollView && [scrollers[i] isHidden] == NO)
        {
          [scrollView setNeedsDisplayInRect: [scrollers[i] frame]];
        }
    }
}

- (void) startTimer
{
  if (timer == nil)
    {
      WinUIThemeOverlayTicker *ticker = AUTORELEASE([WinUIThemeOverlayTicker new]);

      ticker->state = self;
      timer = RETAIN([NSTimer timerWithTimeInterval: WinUIThemeOverlayStep
                                             target: ticker
                                           selector: @selector(tick:)
                                           userInfo: ticker
                                            repeats: YES]);
      [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSDefaultRunLoopMode];
      [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
      [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSModalPanelRunLoopMode];
    }
}

- (void) reveal
{
  ASSIGN(hideAt, [NSDate dateWithTimeIntervalSinceNow: WinUIThemeOverlayLinger]);
  if (alpha < 1.0)
    {
      alpha = 1.0;
      [self redisplay];
    }
  [self startTimer];
}

- (void) tick: (NSTimer *)aTimer
{
  NSTimeInterval left = [hideAt timeIntervalSinceNow];

  /* Kept while the pointer is over a scroller or its thumb is dragged. */
  if (hovered != nil || [[scrollView verticalScroller] hitPart] == NSScrollerKnob
      || [[scrollView horizontalScroller] hitPart] == NSScrollerKnob)
    {
      ASSIGN(hideAt, [NSDate dateWithTimeIntervalSinceNow: WinUIThemeOverlayLinger]);
      return;
    }
  if (left > 0.0)
    {
      return;
    }
  alpha = MAX(0.0, 1.0 + left / WinUIThemeOverlayFade);
  [self redisplay];
  if (alpha <= 0.0)
    {
      [self stopTimer];
    }
}

@end

static BOOL
WinUIThemeScrollerIsHorizontal(NSScroller *scroller)
{
  NSRect bounds = [scroller bounds];

  return NSWidth(bounds) >= NSHeight(bounds);
}

/* A filled triangle pointing up, down, left or right, about 8px across:
   the scroll bar's arrow glyphs. */
static void
WinUIThemeDrawScrollArrow(NSRect rect, BOOL horizontal, BOOL increment, BOOL flipped, NSColor *color)
{
  NSBezierPath *path = [NSBezierPath bezierPath];
  NSPoint center = NSMakePoint(floor(NSMidX(rect)) + 0.5, floor(NSMidY(rect)) + 0.5);
  CGFloat half = 3.5;
  CGFloat depth = 2.5;

  if (horizontal)
    {
      CGFloat direction = increment ? 1.0 : -1.0;

      [path moveToPoint: NSMakePoint(center.x + direction * depth, center.y)];
      [path lineToPoint: NSMakePoint(center.x - direction * depth, center.y - half)];
      [path lineToPoint: NSMakePoint(center.x - direction * depth, center.y + half)];
    }
  else
    {
      /* Increment is down the screen. */
      CGFloat direction = (increment == flipped) ? 1.0 : -1.0;

      [path moveToPoint: NSMakePoint(center.x, center.y + direction * depth)];
      [path lineToPoint: NSMakePoint(center.x - half, center.y - direction * depth)];
      [path lineToPoint: NSMakePoint(center.x + half, center.y - direction * depth)];
    }
  [path closePath];
  [color set];
  [path fill];
}

/* A scroll bar at `alpha`: the 2px indicator, or expanded, the track,
   thumb and arrows; `expansion` runs between them, 0 to 1, as the bar
   eases open and shut (#105). `background` is the track's colour
   expanded, or nil for none (always-shown bars sit on the scroll view's
   rail). */
static void
WinUIThemeDrawScrollBar(WinUITheme *theme, NSScroller *scroller, CGFloat alpha, CGFloat expansion,
                        NSColor *background)
{
  NSRect bounds = [scroller bounds];
  BOOL horizontal = WinUIThemeScrollerIsHorizontal(scroller);
  BOOL dark = [[theme settings] prefersDarkAppearance];
  BOOL highContrast = [[theme settings] highContrastEnabled];
  NSScrollerPart hit = [scroller hitPart];
  BOOL dragging = (hit == NSScrollerKnob);
  NSColor *ink = highContrast
    ? WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor])
    : (dark ? [NSColor whiteColor] : [NSColor blackColor]);
  /* ControlStrongFillColorDefault: black at 45%, white at 54%. */
  CGFloat strong = highContrast ? 1.0 : (dark ? 0.544 : 0.446);
  NSRect knob = [scroller rectForPart: NSScrollerKnob];
  NSRect decrement = [scroller rectForPart: NSScrollerDecrementLine];
  NSRect increment = [scroller rectForPart: NSScrollerIncrementLine];
  BOOL scrollable = ([scroller isEnabled] && [scroller knobProportion] < 0.999 && NSIsEmptyRect(knob) == NO);
  BOOL expanded = (expansion > 0.0);
  CGFloat thickness = 2.0 + 4.0 * expansion;
  NSRect thumb;

  if (alpha <= 0.0)
    {
      return;
    }

  if (expanded && background != nil)
    {
      CGFloat radius = MIN(6.0, MIN(NSWidth(bounds), NSHeight(bounds)) / 2.0);

      [[background colorWithAlphaComponent: [background alphaComponent] * alpha * expansion] set];
      [WinUIThemeRoundedPath(NSInsetRect(bounds, 1.0, 1.0), radius) fill];
    }
  if (scrollable == NO)
    {
      return;
    }

  if (horizontal)
    {
      CGFloat edge = [scroller isFlipped] ? NSMaxY(bounds) - 3.0 - thickness : NSMinY(bounds) + 3.0;
      CGFloat y = round(edge + (floor(NSMidY(bounds) - thickness / 2.0) - edge) * expansion);

      thumb = NSMakeRect(NSMinX(knob) + 2.0, y, MAX(thickness, NSWidth(knob) - 4.0), thickness);
    }
  else
    {
      CGFloat edge = NSMaxX(bounds) - 3.0 - thickness;
      CGFloat x = round(edge + (floor(NSMidX(bounds) - thickness / 2.0) - edge) * expansion);

      thumb = NSMakeRect(x, NSMinY(knob) + 2.0, thickness, MAX(thickness, NSHeight(knob) - 4.0));
    }
  [[ink colorWithAlphaComponent: MIN(1.0, strong * (dragging ? 1.3 : 1.0)) * alpha] set];
  [WinUIThemeRoundedPath(thumb, thickness / 2.0) fill];

  if (expanded)
    {
      if (NSIsEmptyRect(decrement) == NO)
        {
          WinUIThemeDrawScrollArrow(decrement, horizontal, NO, [scroller isFlipped],
                                    [ink colorWithAlphaComponent:
                                      MIN(1.0, strong * (hit == NSScrollerDecrementLine ? 1.3 : 1.0)) * alpha * expansion]);
        }
      if (NSIsEmptyRect(increment) == NO)
        {
          WinUIThemeDrawScrollArrow(increment, horizontal, YES, [scroller isFlipped],
                                    [ink colorWithAlphaComponent:
                                      MIN(1.0, strong * (hit == NSScrollerIncrementLine ? 1.3 : 1.0)) * alpha * expansion]);
        }
    }
}

/* Tracking rects on the scrollers' strips (whose presses the scrollers
   take only while shown): the pointer reveals and expands them. Owned by
   the scroll view, so they go with it. */
static void
WinUIThemeUpdateOverlayTracking(NSScrollView *scrollView, WinUIThemeOverlayState *state)
{
  NSScroller *scrollers[2] = { [scrollView verticalScroller], [scrollView horizontalScroller] };
  BOOL has[2] = { [scrollView hasVerticalScroller], [scrollView hasHorizontalScroller] };
  int i;

  for (i = 0; i < 2; i++)
    {
      if (state->tags[i] != 0)
        {
          [scrollView removeTrackingRect: state->tags[i]];
          state->tags[i] = 0;
        }
      if ([scrollView window] != nil && has[i] && scrollers[i] != nil && [scrollers[i] isHidden] == NO)
        {
          state->tags[i] = [scrollView addTrackingRect: [scrollers[i] frame]
                                                 owner: scrollView
                                              userData: (void *)scrollers[i]
                                          assumeInside: NO];
        }
    }
}

@implementation WinUITheme (Scrollers)

/* Always-shown scroll bars (and scrollers outside scroll views): expanded,
   on the strip's rail. */
- (void) drawScrollerRect: (NSRect)rect
                   inView: (NSView *)view
                  hitPart: (NSScrollerPart)hitPart
             isHorizontal: (BOOL)isHorizontal
{
  (void)hitPart;
  (void)isHorizontal;

  [WinUIThemeColorFromTheme(self, @"surfaceColor", [NSColor controlBackgroundColor]) set];
  NSRectFill(rect);
  WinUIThemeDrawScrollBar(self, (NSScroller *)view, 1.0, YES, nil);
}

@end

/* A table whose columns autoresize, made as wide as its scroll view (the
   usual way, ScreenshotTool's font picker): when the vertical scroller
   keeps a strip (high contrast, scroll bars always shown) the clip view is
   narrower, but libs-gui only refits tables using the older
   -setAutoresizesAllColumnsToFit:, so the rows' trailing content ran under
   the strip. Cocoa fits them; so does the theme, when there's no
   horizontal scroller to reach what's past the edge. gui 0.32 doesn't
   keep a table's column autoresizing style (its accessors are stubs), so
   the theme keeps it (below). */
static void
WinUIThemeFitTableToClipView(NSScrollView *scrollView)
{
  id documentView = [scrollView documentView];
  NSTableView *table = nil;
  NSTableViewColumnAutoresizingStyle style;
  NSInteger columns;
  CGFloat width;
  CGFloat visible;

  if ([documentView isKindOfClass: [NSTableView class]] == NO
      || ([scrollView hasHorizontalScroller] && [[scrollView horizontalScroller] isHidden] == NO))
    {
      return;
    }
  table = (NSTableView *)documentView;
  style = [table columnAutoresizingStyle];
  columns = [table numberOfColumns];
  if (style == NSTableViewNoColumnAutoresizing || columns == 0)
    {
      return;
    }
  width = NSMaxX([table rectOfColumn: columns - 1]);
  visible = NSWidth([[scrollView contentView] bounds]);
  if (width <= visible + 0.5)
    {
      return;
    }
  if (style == NSTableViewLastColumnOnlyAutoresizingStyle)
    {
      [table sizeLastColumnToFit];
    }
  else
    {
      [table sizeToFit];
    }
}

static char WinUIThemeColumnAutoresizingStyleKey;

@interface NSScrollView (WinUIThemeAutohidePrivate)
- (void) _setHasVertScroller: (BOOL)flag;
- (void) _setHasHorizScroller: (BOOL)flag;
@end

/* A requested-scroller flag of libs-gui master's -_autohideScrollers
   (c97f03291), or -1 where the scroll view has none (3f5efad1b alone,
   as Markdown Viewer ships it, decides both axes). */
static int
WinUIThemeScrollerRequested(NSScrollView *scrollView, const char *name)
{
  Ivar ivar = class_getInstanceVariable([NSScrollView class], name);

  if (ivar == NULL)
    {
      return -1;
    }
  return *(BOOL *)((char *)scrollView + ivar_getOffset(ivar)) ? 1 : 0;
}

/* The most a document can overflow its clip view by through the clip view's
   pixel snap alone, in points: one device pixel at the window's scale (1 at
   100%, 0.8 at 125%, 0.667 at 150%), with a little room for rounding. */
static CGFloat
WinUIThemeScrollerSnapOverflow(NSScrollView *scrollView)
{
  CGFloat factor = [[scrollView window] userSpaceScaleFactor];

  return ((factor > 0.0) ? 1.0 / factor : 1.0) + 0.01;
}

/* Inside -reflectScrolledClipView:, where libs-gui 0.32 decides. */
static NSUInteger WinUIThemeReflecting = 0;

/* Overlay scrollers only: classic ones keep libs-gui's way. */
static BOOL
WinUIThemeOverflowIsSnap(NSScrollView *scrollView, BOOL horizontal)
{
  NSView *documentView = [[scrollView contentView] documentView];
  CGFloat overflow;

  if (documentView == nil || WinUIThemeUsesOverlayScrollers() == NO)
    {
      return NO;
    }
  overflow = horizontal
    ? NSWidth([documentView frame]) - NSWidth([[scrollView contentView] bounds])
    : NSHeight([documentView frame]) - NSHeight([[scrollView contentView] bounds]);
  return overflow > 0.0 && overflow <= WinUIThemeScrollerSnapOverflow(scrollView);
}

@implementation WinUITheme (ScrollerOverrides)

/* The style the app asked for, kept for WinUIThemeFitTableToClipView;
   none until it asks, as libs-gui answers. */
- (void) _overrideNSTableViewMethod_setColumnAutoresizingStyle: (NSTableViewColumnAutoresizingStyle)style
{
  typedef void (*SetIMP)(id, SEL, NSTableViewColumnAutoresizingStyle);
  SetIMP originalIMP = (SetIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTableView class]);

  objc_setAssociatedObject(self, &WinUIThemeColumnAutoresizingStyleKey,
                           [NSNumber numberWithInteger: style], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, style);
    }
}

- (NSTableViewColumnAutoresizingStyle) _overrideNSTableViewMethod_columnAutoresizingStyle
{
  NSNumber *style = objc_getAssociatedObject(self, &WinUIThemeColumnAutoresizingStyleKey);

  return (style != nil) ? (NSTableViewColumnAutoresizingStyle)[style integerValue]
                        : NSTableViewNoColumnAutoresizing;
}

/* How deeply each scroll view is tiling. At a fractional window scale
   (Markdown Viewer at 125% and 150% on the DPI-aware carried backend)
   tiling a scroll view whose auto-hiding scroller sits at its threshold
   never ended: setting the scroller's and clip view's frames snaps the
   clip view's origin to the pixel grid, libs-gui reflects that as a
   scroll, its -_autohideScrollers flips the scroller and tiles again, and
   the stack overflowed (0xc00000fd). One nested tile is libs-gui's own
   (a scroller shown or hidden re-tiles once); a tile nested deeper is
   dropped, and the scroll view keeps the layout it has. */
static NSMapTable *WinUIThemeTileDepths = NULL;
static const NSUInteger WinUIThemeMaximumTileDepth = 2;

/* WinUIThemeTraceScrollers YES (a user default or argument): counts of
   tiles, dropped nested tiles, auto-hide decisions and scroller flips,
   logged every 100 tiles and at each flip, to tell a scroller re-tiling
   per keystroke from the drawing (#145). */
static int WinUIThemeTraceScrollersState = -1;
static unsigned long WinUIThemeTraceTiles = 0;
static unsigned long WinUIThemeTraceDropped = 0;
static unsigned long WinUIThemeTraceDecisions = 0;
static unsigned long WinUIThemeTraceFlips = 0;

static BOOL
WinUIThemeTracingScrollers(void)
{
  if (WinUIThemeTraceScrollersState < 0)
    {
      WinUIThemeTraceScrollersState
        = [[NSUserDefaults standardUserDefaults] boolForKey: @"WinUIThemeTraceScrollers"] ? 1 : 0;
    }
  return WinUIThemeTraceScrollersState == 1;
}

static void
WinUIThemeTraceCounts(NSString *event)
{
  NSLog(@"WinUITheme scrollers: %@ (tiles %lu, dropped %lu, decisions %lu, flips %lu)",
        event, WinUIThemeTraceTiles, WinUIThemeTraceDropped, WinUIThemeTraceDecisions, WinUIThemeTraceFlips);
}

- (void) _overrideNSScrollViewMethod_tile
{
  typedef void (*TileIMP)(id, SEL);
  TileIMP originalIMP = (TileIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);
  NSScrollView *scrollView = (NSScrollView *)self;
  NSClipView *clip;
  NSRect content;
  NSScroller *vertical, *horizontal;
  id documentView;
  WinUIThemeOverlayState *state = WinUIThemeOverlayStateFor(scrollView, NO);
  NSUInteger depth;

  WinUIThemeSyncBrowserColumn(scrollView);

  if (state != nil && state->adjusting)
    {
      return;
    }
  if (WinUIThemeTileDepths == NULL)
    {
      WinUIThemeTileDepths = NSCreateMapTable(NSNonOwnedPointerMapKeyCallBacks,
                                              NSIntegerMapValueCallBacks, 16);
    }
  depth = (NSUInteger)(uintptr_t)NSMapGet(WinUIThemeTileDepths, scrollView);
  if (WinUIThemeTracingScrollers())
    {
      WinUIThemeTraceTiles++;
      if (depth >= WinUIThemeMaximumTileDepth)
        {
          WinUIThemeTraceDropped++;
        }
      if (WinUIThemeTraceTiles % 100 == 0)
        {
          WinUIThemeTraceCounts(@"tick");
        }
    }
  if (depth >= WinUIThemeMaximumTileDepth)
    {
      return;
    }
  NSMapInsert(WinUIThemeTileDepths, scrollView, (void *)(uintptr_t)(depth + 1));
  if (originalIMP != NULL)
    {
      NS_DURING
        {
          originalIMP(self, _cmd);
        }
      NS_HANDLER
        {
          NSMapInsert(WinUIThemeTileDepths, scrollView, (void *)(uintptr_t)depth);
          [localException raise];
        }
      NS_ENDHANDLER
    }
  if (depth == 0)
    {
      NSMapRemove(WinUIThemeTileDepths, scrollView);
    }
  else
    {
      NSMapInsert(WinUIThemeTileDepths, scrollView, (void *)(uintptr_t)depth);
    }
  if (WinUIThemeUsesOverlayScrollers() == NO)
    {
      WinUIThemeFitTableToClipView(scrollView);
      return;
    }
  state = WinUIThemeOverlayStateFor(scrollView, YES);
  state->adjusting = YES;
  clip = [scrollView contentView];
  content = [clip frame];
  vertical = [scrollView hasVerticalScroller] ? [scrollView verticalScroller] : nil;
  horizontal = [scrollView hasHorizontalScroller] ? [scrollView horizontalScroller] : nil;
  if (vertical != nil && [vertical superview] == scrollView)
    {
      NSRect strip = [vertical frame];

      content = NSUnionRect(content, NSMakeRect(NSMinX(strip), NSMinY(content), NSWidth(strip), NSHeight(content)));
    }
  if (horizontal != nil && [horizontal superview] == scrollView)
    {
      NSRect strip = [horizontal frame];

      content = NSUnionRect(content, NSMakeRect(NSMinX(content), NSMinY(strip), NSWidth(content), NSHeight(strip)));
    }
  /* Inside the scroll view's border. */
  if ([scrollView borderType] != NSNoBorder)
    {
      content = NSIntersectionRect(content, NSInsetRect([scrollView bounds], 1.0, 1.0));
    }
  if (NSEqualRects(content, [clip frame]) == NO)
    {
      [clip setFrame: content];
    }
  [clip setCopiesOnScroll: NO];
  /* A table's header runs as wide as its rows. */
  documentView = [scrollView documentView];
  if ([documentView respondsToSelector: @selector(headerView)])
    {
      NSView *headerClip = [[documentView headerView] superview];

      if ([headerClip superview] == scrollView)
        {
          NSRect header = [headerClip frame];

          header.origin.x = NSMinX(content);
          header.size.width = NSWidth(content);
          [headerClip setFrame: header];
        }
    }
  /* Above the content they overlap. */
  if (vertical != nil && [vertical superview] == scrollView && [[scrollView subviews] lastObject] != vertical)
    {
      RETAIN(vertical);
      [vertical removeFromSuperviewWithoutNeedingDisplay];
      [scrollView addSubview: vertical];
      RELEASE(vertical);
    }
  /* The horizontal one just below the vertical one, or on top without
     it. Without a vertical scroller in the view (nil, or kept after
     -setHasVerticalScroller: NO), "below" it meant below everything,
     under the clip view, which hid the horizontal scroller. */
  if (horizontal != nil && [horizontal superview] == scrollView && [[scrollView subviews] lastObject] != horizontal)
    {
      BOOL besideVertical = (vertical != nil && [vertical superview] == scrollView);

      if (besideVertical == NO || [[scrollView subviews] lastObject] != vertical)
        {
          RETAIN(horizontal);
          [horizontal removeFromSuperviewWithoutNeedingDisplay];
          if (besideVertical)
            {
              [scrollView addSubview: horizontal positioned: NSWindowBelow relativeTo: vertical];
            }
          else
            {
              [scrollView addSubview: horizontal];
            }
          RELEASE(horizontal);
        }
    }
  WinUIThemeFitTableToClipView(scrollView);
  state->adjusting = NO;
  WinUIThemeUpdateOverlayTracking(scrollView, state);
}

/* Freed: its overlay state stops its fade timer and forgets it, even
   where the state itself outlives it (plugins-themes-Adwaita#38). */
- (void) _overrideNSScrollViewMethod_dealloc
{
  typedef void (*DeallocIMP)(id, SEL);
  DeallocIMP originalIMP = (DeallocIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);
  WinUIThemeOverlayState *state = objc_getAssociatedObject(self, &WinUIThemeOverlayStateKey);

  if (state != nil)
    {
      [state stopTimer];
      state->scrollView = nil;
      state->hovered = nil;
      objc_setAssociatedObject(self, &WinUIThemeOverlayStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd);
    }
}

- (void) _overrideNSScrollViewMethod_viewDidMoveToWindow
{
  typedef void (*MovedIMP)(id, SEL);
  MovedIMP originalIMP = (MovedIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);
  WinUIThemeOverlayState *state;

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd);
    }
  state = WinUIThemeOverlayStateFor((NSScrollView *)self, NO);
  if (state != nil && WinUIThemeUsesOverlayScrollers())
    {
      WinUIThemeUpdateOverlayTracking((NSScrollView *)self, state);
    }
}

/* libs-gui master shows and hides auto-hiding scrollers here, from the
   area the clip view would have without scrollers: its bounds plus each
   shown scroller's width. Overlay scrollers sit over the content, so the
   clip view already has that area, and a shown scroller's width counted
   twice: shown, the content seemed to fit and the scroller hid; hidden,
   it didn't fit and it showed again. In Markdown Viewer's editor at 125%
   and 150% that flipped on every layout and keystroke, which the clip
   view's pixel snap kept re-triggering (#145). With overlay scrollers a
   scroller is needed when the document is larger than the clip view, by
   more than a device pixel (WinUIThemeScrollerSnapOverflow). Classic
   scrollers keep libs-gui's way. Where libs-gui has the requested flags
   (c97f03291) only a requested axis gets a scroller, set with its private
   setters as it does; 3f5efad1b alone decides both axes with the public
   ones. */
- (void) _overrideNSScrollViewMethod__autohideScrollers
{
  typedef void (*AutohideIMP)(id, SEL);
  AutohideIMP originalIMP = (AutohideIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);
  NSScrollView *scrollView = (NSScrollView *)self;
  int requestsVertical = WinUIThemeScrollerRequested(scrollView, "_hasVertScrollerRequested");
  int requestsHorizontal = WinUIThemeScrollerRequested(scrollView, "_hasHorizScrollerRequested");
  NSView *documentView = [[scrollView contentView] documentView];
  NSSize documentSize, clipSize;
  BOOL needsVertical, needsHorizontal;

  if (WinUIThemeUsesOverlayScrollers() == NO)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd);
        }
      return;
    }
  if (documentView == nil)
    {
      return;
    }
  documentSize = [documentView frame].size;
  clipSize = [[scrollView contentView] bounds].size;
  needsVertical = documentSize.height > clipSize.height + WinUIThemeScrollerSnapOverflow(scrollView);
  needsHorizontal = documentSize.width > clipSize.width + WinUIThemeScrollerSnapOverflow(scrollView);
  if (WinUIThemeTracingScrollers())
    {
      BOOL shownVertical = ([scrollView verticalScroller] != nil
                            && [[scrollView verticalScroller] superview] == scrollView);
      BOOL shownHorizontal = ([scrollView horizontalScroller] != nil
                              && [[scrollView horizontalScroller] superview] == scrollView);

      WinUIThemeTraceDecisions++;
      if (shownVertical != needsVertical || shownHorizontal != needsHorizontal)
        {
          WinUIThemeTraceFlips++;
          WinUIThemeTraceCounts([NSString stringWithFormat:
            @"flip %@ v %d->%d h %d->%d, document %@, clip %@", [[scrollView documentView] class],
            shownVertical, needsVertical, shownHorizontal, needsHorizontal,
            NSStringFromSize(documentSize), NSStringFromSize(clipSize)]);
        }
    }
  if (requestsVertical >= 0 && requestsHorizontal >= 0
      && [scrollView respondsToSelector: @selector(_setHasVertScroller:)]
      && [scrollView respondsToSelector: @selector(_setHasHorizScroller:)])
    {
      [scrollView _setHasVertScroller: requestsVertical && needsVertical];
      [scrollView _setHasHorizScroller: requestsHorizontal && needsHorizontal];
    }
  else
    {
      [scrollView setHasVerticalScroller: needsVertical];
      [scrollView setHasHorizontalScroller: needsHorizontal];
    }
}

/* libs-gui 0.32 shows auto-hiding scrollers in -reflectScrolledClipView:
   with the public setters, for any overflow at all, on an axis the app
   asked for or not. Apps rely on that: ScreenshotTool's zoomed canvas asks
   for none. So those stay; only an overflow a pixel snap can make, which
   gave Markdown Viewer's source pane a scroller over 0.667pt at 1.5 (its
   #325), doesn't turn one on, under overlay scrollers. */
- (void) _overrideNSScrollViewMethod_setHasVerticalScroller: (BOOL)flag
{
  typedef void (*SetIMP)(id, SEL, BOOL);
  SetIMP originalIMP = (SetIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);

  if (flag && WinUIThemeReflecting > 0 && WinUIThemeOverflowIsSnap((NSScrollView *)self, NO))
    {
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, flag);
    }
}

- (void) _overrideNSScrollViewMethod_setHasHorizontalScroller: (BOOL)flag
{
  typedef void (*SetIMP)(id, SEL, BOOL);
  SetIMP originalIMP = (SetIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);

  if (flag && WinUIThemeReflecting > 0 && WinUIThemeOverflowIsSnap((NSScrollView *)self, YES))
    {
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, flag);
    }
}

/* libs-gui rounds a scroll origin by where that point is in the window now,
   which for the current origin is always the clip view's corner. When the
   corner is off the pixel grid, as a fractional window scale leaves it, each
   call adds the same fraction: 0.4pt per layout at 125%, so the content
   crept and the indicator showed at rest. This puts the document's origin
   on the grid instead, which doesn't depend on the current origin. Scrolls
   still differ by whole pixels, as the clip view's copy needs. */
static CGFloat
WinUIThemeSnapScrollOrigin(CGFloat proposed, CGFloat documentMin, CGFloat originMax,
                           CGFloat corner, CGFloat scale)
{
  CGFloat device, snapped;

  if (scale == 0.0)
    {
      return proposed;
    }
  device = floor(corner + scale * (documentMin - proposed) + 0.5);
  snapped = documentMin - (device - corner) / scale;
  if (snapped > originMax + 0.001)
    {
      snapped -= 1.0 / fabs(scale);
    }
  /* Last, so nothing shows before the document. */
  if (snapped < documentMin - 0.001)
    {
      snapped += 1.0 / fabs(scale);
    }
  return snapped;
}

- (NSPoint) _overrideNSClipViewMethod_constrainScrollPoint: (NSPoint)proposed
{
  NSClipView *clip = (NSClipView *)self;
  NSView *document = [clip documentView];
  NSRect bounds = [clip bounds];
  NSRect frame;
  NSPoint corner, unit, result;
  CGFloat maxX, maxY;

  if (document == nil)
    {
      return bounds.origin;
    }
  frame = [document frame];
  maxX = MAX(NSMinX(frame), NSMaxX(frame) - NSWidth(bounds));
  maxY = MAX(NSMinY(frame), NSMaxY(frame) - NSHeight(bounds));
  result.x = MIN(MAX(proposed.x, NSMinX(frame)), maxX);
  result.y = MIN(MAX(proposed.y, NSMinY(frame)), maxY);

  corner = [clip convertPoint: bounds.origin toView: nil];
  unit = [clip convertPoint: NSMakePoint(NSMinX(bounds) + 1.0, NSMinY(bounds) + 1.0) toView: nil];
  result.x = WinUIThemeSnapScrollOrigin(result.x, NSMinX(frame), maxX, corner.x, unit.x - corner.x);
  result.y = WinUIThemeSnapScrollOrigin(result.y, NSMinY(frame), maxY, corner.y, unit.y - corner.y);
  return result;
}

/* The content scrolled (by the wheel, the keyboard, the app): show the
   indicator for a while. The first call only records where it is. */
- (void) _overrideNSScrollViewMethod_reflectScrolledClipView: (NSClipView *)clipView
{
  typedef void (*ReflectIMP)(id, SEL, NSClipView *);
  ReflectIMP originalIMP = (ReflectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);
  WinUIThemeOverlayState *state;
  NSPoint origin;

  if (originalIMP != NULL)
    {
      WinUIThemeReflecting++;
      originalIMP(self, _cmd, clipView);
      WinUIThemeReflecting--;
    }
  if (WinUIThemeUsesOverlayScrollers() == NO)
    {
      return;
    }
  state = WinUIThemeOverlayStateFor((NSScrollView *)self, YES);
  origin = [[(NSScrollView *)self contentView] bounds].origin;
  /* Against the document, whose own origin can land off zero at a fractional
     scale: what shows only scrolled if the two moved apart. */
  origin.x -= NSMinX([[(NSScrollView *)self documentView] frame]);
  origin.y -= NSMinY([[(NSScrollView *)self documentView] frame]);
  /* Less than a device pixel from where it last scrolled isn't a scroll:
     at a fractional window scale the clip view snaps its origin to the
     pixel grid as it's first laid out, which showed the indicator over
     content at rest. Smaller steps still add up. */
  if (state->originKnown == NO)
    {
      state->origin = origin;
      state->originKnown = YES;
    }
  else
    {
      CGFloat factor = MAX(1.0, [[(NSView *)self window] userSpaceScaleFactor]);
      CGFloat moved = MAX(fabs(origin.x - state->origin.x), fabs(origin.y - state->origin.y));

      if (moved >= 1.0 / factor - 0.001)
        {
          [state reveal];
          state->origin = origin;
        }
    }
}

- (void) _overrideNSScrollViewMethod_mouseEntered: (NSEvent *)event
{
  typedef void (*MouseIMP)(id, SEL, NSEvent *);
  WinUIThemeOverlayState *state = WinUIThemeOverlayStateFor((NSScrollView *)self, NO);

  if (state != nil && [event trackingNumber] != 0
      && ([event trackingNumber] == state->tags[0] || [event trackingNumber] == state->tags[1]))
    {
      state->hovered = (NSScroller *)[event userData];
      [state reveal];
      [state redisplay];
      return;
    }
  {
    MouseIMP originalIMP = (MouseIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);

    if (originalIMP != NULL)
      {
        originalIMP(self, _cmd, event);
      }
  }
}

- (void) _overrideNSScrollViewMethod_mouseExited: (NSEvent *)event
{
  typedef void (*MouseIMP)(id, SEL, NSEvent *);
  WinUIThemeOverlayState *state = WinUIThemeOverlayStateFor((NSScrollView *)self, NO);

  if (state != nil && [event trackingNumber] != 0
      && ([event trackingNumber] == state->tags[0] || [event trackingNumber] == state->tags[1]))
    {
      state->hovered = nil;
      [state reveal];
      [state redisplay];
      return;
    }
  {
    MouseIMP originalIMP = (MouseIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);

    if (originalIMP != NULL)
      {
        originalIMP(self, _cmd, event);
      }
  }
}

/* libs-gui displays a view's dirty area, its subviews with it, and then
   the subviews still dirty, each on its own: content under an overlay bar
   that marked itself dirty (MarkdownViewer's preview does as it scrolls)
   was drawn after the bar and over it, so the bar never showed. While a
   bar shows, the strips content was drawn into are drawn again, content
   and bar together, in order. */
- (void) _overrideNSScrollViewMethod_displayIfNeededInRectIgnoringOpacity: (NSRect)rect
{
  typedef void (*DisplayIMP)(id, SEL, NSRect);
  DisplayIMP originalIMP = (DisplayIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScrollView class]);
  NSScrollView *scrollView = (NSScrollView *)self;
  WinUIThemeOverlayState *state = WinUIThemeOverlayStateFor(scrollView, NO);
  BOOL contentDirty = [[scrollView contentView] needsDisplay];

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, rect);
    }
  if (contentDirty && state != nil && (state->alpha > 0.0 || state->hovered != nil)
      && WinUIThemeUsesOverlayScrollers())
    {
      NSScroller *scrollers[2] = { [scrollView verticalScroller], [scrollView horizontalScroller] };
      int i;

      for (i = 0; i < 2; i++)
        {
          if (scrollers[i] != nil && [scrollers[i] superview] == scrollView && [scrollers[i] isHidden] == NO)
            {
              NSRect strip = NSIntersectionRect(rect, [scrollers[i] frame]);

              if (NSIsEmptyRect(strip) == NO)
                {
                  [scrollView displayRectIgnoringOpacity: strip];
                }
            }
        }
    }
}

/* Over the content: see-through. */
- (BOOL) _overrideNSScrollerMethod_isOpaque
{
  typedef BOOL (*OpaqueIMP)(id, SEL);
  OpaqueIMP originalIMP;

  if ((WinUIThemeUsesOverlayScrollers() && [[(NSView *)self superview] isKindOfClass: [NSScrollView class]])
      || ([[(NSView *)self superview] isKindOfClass: [NSBrowser class]]
          && [[GSTheme theme] isKindOfClass: [WinUITheme class]]))
    {
      return NO;
    }
  originalIMP = (OpaqueIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScroller class]);
  return originalIMP != NULL ? originalIMP(self, _cmd) : YES;
}

/* Hidden, a scroller lets presses through to the content under it. */
- (NSView *) _overrideNSScrollerMethod_hitTest: (NSPoint)point
{
  typedef NSView *(*HitIMP)(id, SEL, NSPoint);
  HitIMP originalIMP = (HitIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScroller class]);
  NSView *superview = [(NSView *)self superview];

  if (WinUIThemeUsesOverlayScrollers() && [superview isKindOfClass: [NSScrollView class]])
    {
      WinUIThemeOverlayState *state = WinUIThemeOverlayStateFor((NSScrollView *)superview, NO);

      if (state == nil || (state->alpha <= 0.0 && state->hovered != (id)self))
        {
          return nil;
        }
    }
  return originalIMP != NULL ? originalIMP(self, _cmd, point) : nil;
}

/* A scroll view's scrollers draw here, enabled or not: overlaid, the
   indicator or the expanded bar at the state's opacity; always shown, the
   expanded bar on its rail. */
- (void) _overrideNSScrollerMethod_drawRect: (NSRect)rect
{
  typedef void (*DrawRectIMP)(id, SEL, NSRect);
  DrawRectIMP originalIMP = (DrawRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScroller class]);
  NSScroller *scroller = (NSScroller *)self;
  GSTheme *current = [GSTheme theme];
  WinUITheme *theme = [current isKindOfClass: [WinUITheme class]] ? (WinUITheme *)current : nil;
  NSView *superview = [scroller superview];

  /* NSBrowser's horizontal scroller (#58), shown only when there are
     columns to scroll to: the thin bar, on no rail. */
  if (theme != nil && [superview isKindOfClass: [NSBrowser class]])
    {
      WinUIThemeDrawScrollBar(theme, scroller, 1.0, 1.0, nil);
      return;
    }
  if (theme == nil || [superview isKindOfClass: [NSScrollView class]] == NO)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, rect);
        }
      return;
    }

  if (WinUIThemeUsesOverlayScrollers())
    {
      WinUIThemeOverlayState *state = WinUIThemeOverlayStateFor((NSScrollView *)superview, NO);
      BOOL expanded = (state != nil && (state->hovered == scroller || [scroller hitPart] != NSScrollerNoPart));
      BOOL dark = [[theme settings] prefersDarkAppearance];
      /* AcrylicBackgroundFillColorDefault's fallback, nearly opaque. */
      NSColor *track = WinUIThemeColorWithAlpha(WinUIThemeColorFromTheme(theme, @"menuBackgroundColor",
                                                                         [NSColor controlBackgroundColor]),
                                                dark ? 0.96 : 0.94);

      static char expansionKey;

      /* The rail eases open and shut over WinUI's 167ms (#105). */
      WinUIThemeDrawScrollBar(theme, scroller, state != nil ? state->alpha : 0.0,
                              WinUIThemeAnimatedValue(scroller, &expansionKey, expanded ? 1.0 : 0.0, 0.167, WinUIThemeCurveSettle),
                              track);
      return;
    }

  /* Where scroll bars are always shown (high contrast), a browser
     column's shows only when its rows overflow, as a WinUI list's (#58).
     -setAutohidesScrollers: would re-tile the column into a loop. The
     scroller's state doesn't tell (enabled, proportion 0): the rows'
     height against the column's does. */
  if (WinUIThemeIsBrowserColumn(superview)
      && NSHeight([[(NSScrollView *)superview documentView] frame])
         <= [(NSScrollView *)superview contentSize].height + 0.5)
    {
      [WinUIThemeBrowserCardColor(theme) set];
      NSRectFill(rect);
      return;
    }
  [theme drawScrollerRect: rect inView: scroller hitPart: [scroller hitPart]
             isHorizontal: WinUIThemeScrollerIsHorizontal(scroller)];
}

@end
