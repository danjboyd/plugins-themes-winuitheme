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

#import "WinUIThemeCaption.h"
#import "WinUIThemeWindowIntegration.h"
#import "../WinUITheme.h"
#import "../Rendering/WinUIThemeDrawing.h"
#import "../Settings/WinUIThemeSettings.h"
#import "WinUIThemeToolbarInMenuBar.h"

#import <GNUstepGUI/GSDisplayServer.h>
#import <GNUstepGUI/GSWindowDecorationView.h>
#import "GSWindowTabbing.h"
#import <objc/runtime.h>

#ifdef _WIN32
#include <windows.h>
#endif

/* What danjboyd/libs-back's WIN32Server adds (win32-client-caption); asked
   for with -respondsToSelector:, so a stock backend keeps Windows' caption. */
@interface GSDisplayServer (WinUIThemeClientCaption)
- (BOOL) clientDrawsCaptions;
- (void) setCaptionRegionRects: (const NSRect *)rects
                         kinds: (const int *)kinds
                         count: (unsigned)count
                     forWindow: (int)win;
@end

/* GSCaptionRegionKind */
enum
{
  WinUIThemeCaptionRegionDrag = 1,
  WinUIThemeCaptionRegionMinimize = 2,
  WinUIThemeCaptionRegionZoom = 3,
  WinUIThemeCaptionRegionClose = 4
};

typedef enum
{
  WinUIThemeCaptionMinimize,
  WinUIThemeCaptionZoom,
  WinUIThemeCaptionClose
} WinUIThemeCaptionButtonKind;

static WinUITheme *
WinUIThemeCaptionTheme(void)
{
  GSTheme *theme = [GSTheme theme];

  return [theme isKindOfClass: [WinUITheme class]] ? (WinUITheme *)theme : nil;
}

static CGFloat
WinUIThemeCaptionDensity(void)
{
  CGFloat scale = [[WinUIThemeCaptionTheme() settings] desktopScaleFactor];

  return (scale > 0.0) ? scale : 1.0;
}

static BOOL
WinUIThemeCaptionHighContrast(void)
{
  return [[WinUIThemeCaptionTheme() settings] highContrastEnabled];
}

static BOOL
WinUIThemeCaptionDark(void)
{
  WinUIThemeSettings *settings = [WinUIThemeCaptionTheme() settings];

  return [settings highContrastEnabled] == NO && [settings prefersDarkAppearance];
}

static NSColor *
WinUIThemeCaptionContrast(NSString *name, NSColor *fallback)
{
  NSColor *color = [[WinUIThemeCaptionTheme() settings] contrastColor: name];

  return (color != nil) ? color : fallback;
}

static NSColor *
WinUIThemeCaptionBackground(void)
{
  NSColor *window = WinUIThemeColorFromTheme(WinUIThemeCaptionTheme(), @"windowBackgroundColor",
                                             [NSColor windowBackgroundColor]);

  if (WinUIThemeCaptionHighContrast())
    {
      return WinUIThemeCaptionContrast(@"Window", window);
    }
  return window;
}

/* TextFillColorPrimary, and TextFillColorDisabled for an inactive window
   (as Windows' own caption dims). */
static NSColor *
WinUIThemeCaptionTextColor(BOOL active)
{
  NSColor *text = WinUIThemeColorFromTheme(WinUIThemeCaptionTheme(), @"labelColor",
                                           [NSColor controlTextColor]);

  if (WinUIThemeCaptionHighContrast())
    {
      return active ? WinUIThemeCaptionContrast(@"WindowText", text)
                    : WinUIThemeCaptionContrast(@"GrayText", text);
    }
  if (active)
    {
      return text;
    }
  return WinUIThemeBlendColor(WinUIThemeCaptionBackground(), text, 0.36);
}

BOOL
WinUIThemeDrawsCaptionForStyle(NSUInteger style)
{
  static int clientDrawsCaptions = -1;

  if ((style & (NSTitledWindowMask | NSClosableWindowMask)) == 0)
    {
      return NO;
    }
  if (clientDrawsCaptions < 0)
    {
      GSDisplayServer *server = GSCurrentServer();

      if (server == nil)
        {
          return NO;
        }
      clientDrawsCaptions = [server respondsToSelector: @selector(clientDrawsCaptions)]
        && [server respondsToSelector:
             @selector(setCaptionRegionRects:kinds:count:forWindow:)]
        && [server handlesWindowDecorations]
        && [server clientDrawsCaptions];
    }
  return clientDrawsCaptions;
}

/* Whether captions hold window tabs (#83): the theme installed window
   tabbing (WinUIThemeWindowTabs), so a window's tabs go in its title bar. */
static BOOL
WinUIThemeCaptionHoldsTabs(void)
{
  return [NSWindow instancesRespondToSelector: @selector(addTabbedWindow:ordered:)];
}

/* The menu bar's view: the "..." button's width with the bar's inset
   either side of it. */
static CGFloat
WinUIThemeCaptionMenuBarWidth(NSMenuView *menuView)
{
  return WinUIThemeMenuBarOverflowButtonWidth + 2.0 * WinUIThemeMenuBarFirstTitleInset(menuView);
}

static NSMenuView *
WinUIThemeCaptionMenuView(NSView *decoration)
{
  NSEnumerator *e = [[decoration subviews] objectEnumerator];
  NSView *view;

  while ((view = [e nextObject]) != nil)
    {
      if ([view isKindOfClass: [NSMenuView class]])
        {
          return (NSMenuView *)view;
        }
    }
  return nil;
}

BOOL
WinUIThemeMenuBarInTitleBar(NSWindow *window)
{
  NSToolbar *toolbar = [window toolbar];

  return window != nil && [window menu] != nil
    && WinUIThemeMenuStyleIsMore()
    && WinUIThemeDrawsCaptionForStyle([window styleMask])
    && (toolbar == nil || [toolbar isVisible] == NO);
}

CGFloat
WinUIThemeCaptionHeight(void)
{
  /* The height of Windows' caption buttons, which WinUI's title bar keeps
     (TitleBar's standard height without a search box or tabs); with tabs,
     TabView's strip (8px over 32px tabs), as Notepad's title bar is. Every
     caption is that tall then, so a window keeps its shape as its second
     tab opens. */
  return round((WinUIThemeCaptionHoldsTabs() ? 40.0 : 32.0) * WinUIThemeCaptionDensity());
}

#ifdef _WIN32
static HWND
WinUIThemeCaptionWindowHandle(NSWindow *window)
{
  if (window == nil || [window respondsToSelector: @selector(windowHandle)] == NO)
    {
      return NULL;
    }
  return (HWND)[window windowHandle];
}
#endif

static BOOL
WinUIThemeCaptionWindowIsZoomed(NSWindow *window)
{
#ifdef _WIN32
  return IsZoomed(WinUIThemeCaptionWindowHandle(window)) ? YES : NO;
#else
  return [window isZoomed];
#endif
}

/* A maximized window's top lies off the screen by its frame's depth (the
   backend starts the client area below it, so the gui's top rows are out of
   sight): the caption's visible part is that much shorter. */
static CGFloat
WinUIThemeCaptionHiddenTop(NSWindow *window)
{
#ifdef _WIN32
  HWND hwnd = WinUIThemeCaptionWindowHandle(window);
  RECT windowRect;
  POINT origin = {0, 0};

  if (hwnd == NULL || IsZoomed(hwnd) == FALSE)
    {
      return 0.0;
    }
  GetWindowRect(hwnd, &windowRect);
  ClientToScreen(hwnd, &origin);
  return MAX(0, origin.y - windowRect.top);
#else
  return 0.0;
#endif
}

/* Key or main, or Windows' active window (a modal panel GNUstep hasn't
   made key yet: Windows' own caption is drawn active then). */
static BOOL
WinUIThemeCaptionWindowIsActive(NSWindow *window)
{
#ifdef _WIN32
  HWND hwnd = WinUIThemeCaptionWindowHandle(window);

  return [window isKeyWindow] || [window isMainWindow]
    || (hwnd != NULL && GetActiveWindow() == hwnd);
#else
  return [window isKeyWindow] || [window isMainWindow];
#endif
}

/* Windows gives a window caption buttons (and an icon) only with a system
   menu, which the backend gives a closable window. */
static BOOL
WinUIThemeCaptionHasSystemMenu(NSWindow *window)
{
  return ([window styleMask] & NSClosableWindowMask) != 0;
}

/* What a window's header puts in its title bar (Trellis's <window-header>,
   through -setGSThemeSubtitle: and -setGSThemeTitlebarAccessoryView:
   below): a subtitle after the title, as WinUI's TitleBar has, and a view
   (the header's search box) centred in the row, as WinUI's TitleBar holds
   an AutoSuggestBox. */
static char WinUIThemeCaptionSubtitleKey;
static char WinUIThemeCaptionAccessoryKey;

static NSString *
WinUIThemeCaptionSubtitle(NSWindow *window)
{
  return (window != nil) ? objc_getAssociatedObject(window, &WinUIThemeCaptionSubtitleKey) : nil;
}

static NSView *
WinUIThemeCaptionAccessory(NSWindow *window)
{
  return (window != nil) ? objc_getAssociatedObject(window, &WinUIThemeCaptionAccessoryKey) : nil;
}

@interface WinUIThemeCaptionButton : NSView
{
  WinUIThemeCaptionButtonKind _kind;
  BOOL _pressed;
}
- (id) initWithKind: (WinUIThemeCaptionButtonKind)kind;
- (WinUIThemeCaptionButtonKind) kind;
@end

@interface WinUIThemeCaptionView : NSView
{
  WinUIThemeCaptionButton *_minimize;
  WinUIThemeCaptionButton *_zoom;
  WinUIThemeCaptionButton *_close;
  NSView *_tabBar;                /* the window's tab bar, when it's here */
  NSRect _menuBarFrame;           /* the "..." beside it (#134), or empty */
  NSView *_accessory;             /* the header's search box, when shown */
}
- (void) layoutButtons;
- (void) layoutTabBar;
- (void) placeMenuBarIn: (NSView *)decoration;
- (void) layoutAccessory;
- (void) declareRegions: (int)windowNumber;
@end

@implementation WinUIThemeCaptionButton

- (id) initWithKind: (WinUIThemeCaptionButtonKind)kind
{
  self = [super initWithFrame: NSZeroRect];
  if (self != nil)
    {
      _kind = kind;
    }
  return self;
}

- (WinUIThemeCaptionButtonKind) kind
{
  return _kind;
}

- (BOOL) acceptsFirstMouse: (NSEvent *)event
{
  return YES;
}

- (BOOL) isEnabled
{
  NSUInteger style = [[self window] styleMask];

  switch (_kind)
    {
      case WinUIThemeCaptionMinimize:
        return (style & NSMiniaturizableWindowMask) != 0;
      case WinUIThemeCaptionZoom:
        return (style & NSResizableWindowMask) != 0;
      case WinUIThemeCaptionClose:
        return (style & NSClosableWindowMask) != 0;
    }
  return NO;
}

/* Through the window's system menu, as Windows' own caption buttons:
   minimizing and maximizing are Windows' (Snap and the restore size). */
- (void) perform
{
#ifdef _WIN32
  HWND hwnd = WinUIThemeCaptionWindowHandle([self window]);
  WPARAM command;

  if (hwnd == NULL)
    {
      return;
    }
  switch (_kind)
    {
      case WinUIThemeCaptionMinimize:
        command = SC_MINIMIZE;
        break;
      case WinUIThemeCaptionZoom:
        command = IsZoomed(hwnd) ? SC_RESTORE : SC_MAXIMIZE;
        break;
      default:
        command = SC_CLOSE;
        break;
    }
  PostMessageW(hwnd, WM_SYSCOMMAND, command, 0);
#else
  switch (_kind)
    {
      case WinUIThemeCaptionMinimize:
        [[self window] miniaturize: self];
        break;
      case WinUIThemeCaptionZoom:
        [[self window] zoom: self];
        break;
      default:
        [[self window] performClose: self];
        break;
    }
#endif
}

- (void) mouseDown: (NSEvent *)event
{
  NSEvent *current = event;
  BOOL inside = YES;

  if ([self isEnabled] == NO)
    {
      return;
    }
  _pressed = YES;
  [self setNeedsDisplay: YES];
  while ([current type] != NSLeftMouseUp)
    {
      current = [NSApp nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask
                                   untilDate: [NSDate distantFuture]
                                      inMode: NSEventTrackingRunLoopMode
                                     dequeue: YES];
      inside = NSMouseInRect([self convertPoint: [current locationInWindow] fromView: nil],
                             [self bounds], [self isFlipped]);
      if (inside != _pressed)
        {
          _pressed = inside;
          [self setNeedsDisplay: YES];
        }
    }
  _pressed = NO;
  WinUIThemeSetViewHovered(self, inside);
  [self setNeedsDisplay: YES];
  if (inside)
    {
      [self perform];
    }
}

/* Segoe Fluent Icons' caption glyphs (ChromeMinimize, ChromeMaximize,
   ChromeRestore, ChromeClose) drawn as 10px outlines with 1px lines. */
- (void) drawGlyphInRect: (NSRect)rect color: (NSColor *)color
{
  CGFloat density = WinUIThemeCaptionDensity();
  CGFloat size = round(10.0 * density);
  CGFloat line = MAX(1.0, round(density));
  NSRect glyph = NSMakeRect(floor(NSMidX(rect) - size / 2.0),
                            floor(NSMidY(rect) - size / 2.0), size, size);
  NSBezierPath *path = [NSBezierPath bezierPath];
  CGFloat inset = line / 2.0;

  [color set];
  [path setLineWidth: line];
  switch (_kind)
    {
      case WinUIThemeCaptionMinimize:
        [path moveToPoint: NSMakePoint(NSMinX(glyph), floor(NSMidY(glyph)) + inset)];
        [path lineToPoint: NSMakePoint(NSMaxX(glyph), floor(NSMidY(glyph)) + inset)];
        break;
      case WinUIThemeCaptionZoom:
        if (WinUIThemeCaptionWindowIsZoomed([self window]))
          {
            CGFloat step = round(2.0 * density);
            NSRect front = NSMakeRect(NSMinX(glyph), NSMinY(glyph),
                                      size - step, size - step);

            [path appendBezierPath:
              WinUIThemeRoundedPath(NSInsetRect(front, inset, inset), 1.0 * density)];
            [path moveToPoint: NSMakePoint(NSMinX(glyph) + step + inset, NSMaxY(front) + inset)];
            [path lineToPoint: NSMakePoint(NSMinX(glyph) + step + inset, NSMaxY(glyph) - inset)];
            [path lineToPoint: NSMakePoint(NSMaxX(glyph) - inset, NSMaxY(glyph) - inset)];
            [path lineToPoint: NSMakePoint(NSMaxX(glyph) - inset, NSMinY(glyph) + step + inset)];
            [path lineToPoint: NSMakePoint(NSMaxX(front) + inset, NSMinY(glyph) + step + inset)];
          }
        else
          {
            [path appendBezierPath:
              WinUIThemeRoundedPath(NSInsetRect(glyph, inset, inset), 1.0 * density)];
          }
        break;
      case WinUIThemeCaptionClose:
        [path moveToPoint: NSMakePoint(NSMinX(glyph), NSMinY(glyph))];
        [path lineToPoint: NSMakePoint(NSMaxX(glyph), NSMaxY(glyph))];
        [path moveToPoint: NSMakePoint(NSMinX(glyph), NSMaxY(glyph))];
        [path lineToPoint: NSMakePoint(NSMaxX(glyph), NSMinY(glyph))];
        break;
    }
  [path stroke];
}

- (void) drawRect: (NSRect)dirtyRect
{
  NSWindow *window = [self window];
  BOOL active = WinUIThemeCaptionWindowIsActive(window);
  BOOL enabled = [self isEnabled];
  CGFloat hovered;
  NSColor *fill = nil;
  NSColor *glyph = WinUIThemeCaptionTextColor(active);

  /* The pointer-over fill fades in and out (#105). */
  WinUIThemeTrackHover(self);
  hovered = WinUIThemeHoverAmount(self, enabled && WinUIThemeViewIsHovered(self));
  if (WinUIThemeCaptionHighContrast())
    {
      if (_pressed || hovered >= 0.5)
        {
          fill = WinUIThemeCaptionContrast(@"Hilight", glyph);
          glyph = WinUIThemeCaptionContrast(@"HilightText", WinUIThemeCaptionBackground());
        }
    }
  else if (_kind == WinUIThemeCaptionClose && (_pressed || hovered > 0.0))
    {
      /* CloseButtonBackgroundPointerOver (#C42B1C), at 90% pressed */
      NSColor *red = [NSColor colorWithCalibratedRed: 196.0 / 255.0 green: 43.0 / 255.0
                                                blue: 28.0 / 255.0 alpha: 1.0];

      fill = WinUIThemeWindowShowsMica(window)
        ? [red colorWithAlphaComponent: _pressed ? 0.9 : hovered]
        : WinUIThemeBlendColor(WinUIThemeCaptionBackground(), red, _pressed ? 0.9 : hovered);
      glyph = _pressed ? [NSColor colorWithCalibratedWhite: 1.0 alpha: 0.7]
                       : WinUIThemeBlendColor(glyph, [NSColor whiteColor], hovered);
    }
  else if (_pressed || hovered > 0.0)
    {
      /* SubtleFillColorSecondary under the pointer, Tertiary pressed */
      BOOL dark = WinUIThemeCaptionDark();
      NSColor *ink = dark ? [NSColor whiteColor] : [NSColor blackColor];

      CGFloat amount = _pressed ? (dark ? 0.042 : 0.024) : (dark ? 0.061 : 0.037) * hovered;

      /* Over Mica the fill is WinUI's own, translucent. */
      fill = WinUIThemeWindowShowsMica(window)
        ? [ink colorWithAlphaComponent: amount]
        : WinUIThemeBlendColor(WinUIThemeCaptionBackground(), ink, amount);
      if (_pressed)
        {
          glyph = WinUIThemeBlendColor(WinUIThemeCaptionBackground(), glyph, 0.62);
        }
    }
  if (enabled == NO)
    {
      glyph = WinUIThemeBlendColor(WinUIThemeCaptionBackground(), glyph, 0.36);
    }
  if (fill != nil)
    {
      [fill set];
      NSRectFill([self bounds]);
    }
  [self drawGlyphInRect: [self bounds] color: glyph];
}

@end

@implementation WinUIThemeCaptionView

- (id) initWithFrame: (NSRect)frame
{
  self = [super initWithFrame: frame];
  if (self != nil)
    {
      _minimize = [[WinUIThemeCaptionButton alloc] initWithKind: WinUIThemeCaptionMinimize];
      _zoom = [[WinUIThemeCaptionButton alloc] initWithKind: WinUIThemeCaptionZoom];
      _close = [[WinUIThemeCaptionButton alloc] initWithKind: WinUIThemeCaptionClose];
      [self addSubview: _minimize];
      [self addSubview: _zoom];
      [self addSubview: _close];
      [self setAutoresizingMask: NSViewWidthSizable | NSViewMinYMargin];
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_minimize);
  RELEASE(_zoom);
  RELEASE(_close);
  [super dealloc];
}

- (BOOL) isOpaque
{
  return YES;
}

- (CGFloat) visibleHeight
{
  return MAX(0.0, NSHeight([self bounds]) - WinUIThemeCaptionHiddenTop([self window]));
}

/* Windows' rule: a window with a system menu has a close button, and one
   that can be minimized or maximized shows both of those buttons (the one
   it can't use disabled); a window without one has no buttons. */
- (void) layoutButtons
{
  NSUInteger style = [[self window] styleMask];
  CGFloat width = round(46.0 * WinUIThemeCaptionDensity());
  CGFloat height = [self visibleHeight];
  CGFloat x = NSMaxX([self bounds]);
  BOOL buttons = WinUIThemeCaptionHasSystemMenu([self window]);
  BOOL sizes = buttons
    && (style & (NSMiniaturizableWindowMask | NSResizableWindowMask)) != 0;

  x -= width;
  [_close setFrame: NSMakeRect(x, 0, width, height)];
  [_close setHidden: buttons == NO];
  [_zoom setHidden: sizes == NO];
  [_minimize setHidden: sizes == NO];
  if (sizes)
    {
      x -= width;
      [_zoom setFrame: NSMakeRect(x, 0, width, height)];
      x -= width;
      [_minimize setFrame: NSMakeRect(x, 0, width, height)];
    }
}

/* Where the caption's drawing starts: after the app's icon, or at its
   edge. */
- (CGFloat) leadingInset
{
  CGFloat density = WinUIThemeCaptionDensity();

  if ([NSApp applicationIconImage] != nil && WinUIThemeCaptionHasSystemMenu([self window]))
    {
      return round(40.0 * density);
    }
  return round(8.0 * density);
}

/* The left edge of the caption buttons shown, or the caption's end. */
- (CGFloat) buttonsStart
{
  CGFloat start = NSMaxX([self bounds]);
  NSEnumerator *e = [[NSArray arrayWithObjects: _minimize, _zoom, _close, nil] objectEnumerator];
  NSView *button;

  while ((button = [e nextObject]) != nil)
    {
      if ([button isHidden] == NO)
        {
          start = MIN(start, NSMinX([button frame]));
        }
    }
  return start;
}

/* The window's tabs in the title bar (#83), as Notepad has them: after
   the icon, as wide as the tabs and the "+" need (each tab at most its
   maximum width), leaving the rest of the row, and at least 48px of it,
   to drag the window by. */
- (void) layoutTabBar
{
  NSWindow *window = [self window];
  GSTheme *theme = [GSTheme theme];
  NSView *bar = nil;
  NSView *accessory = WinUIThemeCaptionAccessory(window);
  NSEnumerator *e = [[self subviews] objectEnumerator];
  NSView *view;

  if (WinUIThemeCaptionHoldsTabs()
      && [theme windowTabBarPlacementForWindow: window] == GSWindowTabBarInTitleBar)
    {
      bar = GSWindowTabBarViewForWindow(window);
    }
  /* The header's search box stays put (a field being edited keeps its
     place); -layoutAccessory moves it. */
  while ((view = [e nextObject]) != nil)
    {
      if (view != bar && view != accessory && view != _minimize && view != _zoom && view != _close)
        {
          [view removeFromSuperview];
        }
    }
  _tabBar = bar;
  if (bar != nil)
    {
      CGFloat density = WinUIThemeCaptionDensity();
      CGFloat start = [self leadingInset];
      CGFloat available = [self buttonsStart] - round(48.0 * density) - start;
      NSMenuView *menuView = WinUIThemeCaptionMenuView([self superview]);

      if (menuView != nil && WinUIThemeMenuBarInTitleBar(window))
        {
          available -= WinUIThemeCaptionMenuBarWidth(menuView) - WinUIThemeMenuBarFirstTitleInset(menuView);
        }
      NSUInteger count = MAX(1, [[[window tabGroup] windows] count]);
      CGFloat newTab = ([NSApp targetForAction: @selector(newWindowForTab:) to: nil from: window] != nil)
        ? round(40.0 * density) : 0.0;
      CGFloat needed = 2.0 * [theme windowTabBarMarginForWindow: window]
        + count * [theme windowTabMaximumWidthForWindow: window] + newTab;

      if ([bar superview] != self)
        {
          [bar removeFromSuperview];
          [self addSubview: bar];
        }
      [bar setAutoresizingMask: NSViewNotSizable];
      [bar setFrame: NSMakeRect(start, 0.0, floor(MAX(0.0, MIN(needed, available))),
                                NSHeight([self bounds]))];
      [bar setNeedsDisplay: YES];
    }
}

/* The menu bar's view in the caption: after the tabs (#134), bottom-aligned
   with them so the button lines up with the "+", or with no tabs just
   before the caption buttons, as Edge has its "...". It's above the
   caption, which draws the strip it sits on, and stays the decoration's
   subview, where libs-gui finds it to lay out or remove. */
- (void) placeMenuBarIn: (NSView *)decoration
{
  NSWindow *window = [self window];
  NSMenuView *menuView = WinUIThemeCaptionMenuView(decoration);
  NSRect frame;
  CGFloat width;
  CGFloat height;

  _menuBarFrame = NSZeroRect;
  if (menuView == nil || WinUIThemeMenuBarInTitleBar(window) == NO)
    {
      return;
    }
  width = WinUIThemeCaptionMenuBarWidth(menuView);
  height = MIN(NSHeight([self bounds]), [NSMenuView menuBarHeight]);
  if (_tabBar != nil && [_tabBar superview] == self)
    {
      /* The button itself right after the tabs' "+", as Terminal's
         drop-down is: the bar's inset before it goes over the tab bar's
         empty end. */
      _menuBarFrame = NSMakeRect(NSMaxX([_tabBar frame]) - WinUIThemeMenuBarFirstTitleInset(menuView), 0.0,
                                 width, height);
    }
  else
    {
      _menuBarFrame = NSMakeRect([self buttonsStart] - width,
                                 floor(([self visibleHeight] - height) / 2.0), width, height);
    }
  frame = [decoration convertRect: _menuBarFrame fromView: self];
  if ([[decoration subviews] lastObject] != menuView)
    {
      RETAIN(menuView);
      [menuView removeFromSuperviewWithoutNeedingDisplay];
      [decoration addSubview: menuView];
      RELEASE(menuView);
    }
  [menuView setFrame: frame];
  [menuView setNeedsDisplay: YES];
}

/* The header's search box (Trellis's window-header, -setGSThemeTitlebar-
   AccessoryView:): centred in the row, as WinUI's TitleBar centres its
   AutoSuggestBox, at its own size but no wider than the room between what
   leads the row (the icon, or the tabs and their "...") and what ends it
   (the "..." and the caption buttons), with 8px either side. With less
   than 120px it's hidden: the row is left to drag the window by. */
- (void) layoutAccessory
{
  NSWindow *window = [self window];
  NSView *accessory = WinUIThemeCaptionAccessory(window);
  CGFloat density = WinUIThemeCaptionDensity();
  CGFloat margin = round(8.0 * density);
  CGFloat lead = [self leadingInset];
  CGFloat end = [self buttonsStart];
  CGFloat height = [self visibleHeight];
  NSSize size;
  CGFloat width;
  CGFloat x;

  _accessory = nil;
  if (accessory == nil)
    {
      return;
    }
  if ([accessory superview] != self)
    {
      RETAIN(accessory);
      [accessory removeFromSuperview];
      [self addSubview: accessory];
      RELEASE(accessory);
    }
  if (_tabBar != nil && [_tabBar superview] == self)
    {
      lead = MAX(lead, NSMaxX([_tabBar frame]));
    }
  if (NSIsEmptyRect(_menuBarFrame) == NO)
    {
      if (NSMinX(_menuBarFrame) <= lead + margin)
        {
          lead = MAX(lead, NSMaxX(_menuBarFrame));
        }
      else
        {
          end = MIN(end, NSMinX(_menuBarFrame));
        }
    }
  lead += margin;
  end -= margin;
  if (end - lead < round(120.0 * density))
    {
      [accessory setHidden: YES];
      return;
    }
  size = [accessory frame].size;
  width = MIN(size.width, end - lead);
  x = floor((NSWidth([self bounds]) - width) / 2.0);
  x = MAX(lead, MIN(x, end - width));
  size.height = MIN(size.height, MAX(0.0, height - 2.0 * round(4.0 * density)));
  [accessory setAutoresizingMask: NSViewNotSizable];
  [accessory setFrame: NSMakeRect(x, floor((height - size.height) / 2.0), floor(width), size.height)];
  [accessory setHidden: NO];
  [accessory setNeedsDisplay: YES];
  _accessory = accessory;
}

/* A caption region's edges in window base, whose units are the backing's
   device pixels: an edge within a hundredth of a whole pixel is put on it.
   The caption row's inset reaches the gui as the frame's whole-pixel
   offset over the scale (11px / 1.5 = 7.3333335pt in a float), and back
   in base it's a hair off the pixel (11.0000002). libs-back's hit test
   asks whether a whole-pixel point is in the rect, so the row's first
   column, x = 11.0, missed it and read as the client at a real 150%
   (#199). Edges between pixels (57.5px buttons at 125%) are left alone. */
static CGFloat
WinUIThemeRegionEdge(CGFloat edge)
{
  CGFloat whole = floor(edge + 0.5);

  return (fabs(edge - whole) < 0.01) ? whole : edge;
}

static NSRect
WinUIThemeRegionRect(NSRect rect)
{
  CGFloat minX = WinUIThemeRegionEdge(NSMinX(rect));
  CGFloat maxX = WinUIThemeRegionEdge(NSMaxX(rect));
  CGFloat minY = WinUIThemeRegionEdge(NSMinY(rect));
  CGFloat maxY = WinUIThemeRegionEdge(NSMaxY(rect));

  return NSMakeRect(minX, minY, maxX - minX, maxY - minY);
}

- (void) declareRegions: (int)windowNumber
{
  GSDisplayServer *server = GSCurrentServer();
  NSRect rects[8];
  int kinds[8];
  unsigned count = 0;
  NSRect gui[3];
  unsigned guiCount = 0;
  NSRect bounds = [self bounds];
  CGFloat x = NSMinX(bounds);
  unsigned i;

  if (windowNumber == 0
      || [server respondsToSelector: @selector(setCaptionRegionRects:kinds:count:forWindow:)] == NO)
    {
      return;
    }
  /* The tabs, the "..." and the header's search box are the gui's; the
     row around them drags the window. */
  if (_tabBar != nil && [_tabBar superview] == self)
    {
      gui[guiCount++] = [_tabBar frame];
    }
  if (NSIsEmptyRect(_menuBarFrame) == NO)
    {
      gui[guiCount++] = _menuBarFrame;
    }
  if (_accessory != nil && [_accessory superview] == self && [_accessory isHidden] == NO)
    {
      gui[guiCount++] = [_accessory frame];
    }
  /* Left to right (at most three). */
  for (i = 1; i < guiCount; i++)
    {
      unsigned j = i;

      while (j > 0 && NSMinX(gui[j - 1]) > NSMinX(gui[j]))
        {
          NSRect swap = gui[j - 1];

          gui[j - 1] = gui[j];
          gui[j] = swap;
          j--;
        }
    }
  for (i = 0; i <= guiCount; i++)
    {
      CGFloat gapEnd = (i < guiCount) ? NSMinX(gui[i]) : NSMaxX(bounds);

      if (gapEnd > x)
        {
          rects[count] = [self convertRect: NSMakeRect(x, NSMinY(bounds), gapEnd - x, NSHeight(bounds))
                                    toView: nil];
          kinds[count++] = WinUIThemeCaptionRegionDrag;
        }
      if (i < guiCount)
        {
          x = MAX(x, NSMaxX(gui[i]));
        }
    }
  if ([_minimize isHidden] == NO)
    {
      rects[count] = [_minimize convertRect: [_minimize bounds] toView: nil];
      kinds[count++] = WinUIThemeCaptionRegionMinimize;
      rects[count] = [_zoom convertRect: [_zoom bounds] toView: nil];
      kinds[count++] = WinUIThemeCaptionRegionZoom;
    }
  if ([_close isHidden] == NO)
    {
      rects[count] = [_close convertRect: [_close bounds] toView: nil];
      kinds[count++] = WinUIThemeCaptionRegionClose;
    }
  {
    unsigned i;

    for (i = 0; i < count; i++)
      {
        rects[i] = WinUIThemeRegionRect(rects[i]);
      }
  }
  [server setCaptionRegionRects: rects kinds: kinds count: count forWindow: windowNumber];
}

- (void) drawRect: (NSRect)dirtyRect
{
  NSWindow *window = [self window];
  BOOL active = WinUIThemeCaptionWindowIsActive(window);
  CGFloat density = WinUIThemeCaptionDensity();
  CGFloat height = [self visibleHeight];
  CGFloat x = round(16.0 * density);
  NSImage *icon = [NSApp applicationIconImage];
  NSString *title = WinUIThemeDisplayTitle(window);
  NSString *subtitle = WinUIThemeCaptionSubtitle(window);

  BOOL tabs = (_tabBar != nil && [_tabBar superview] == self);

  /* "Quarterly plan · Saved 10:42", as WinUI's TitleBar shows its
     Subtitle after the Title. */
  if ([title length] > 0 && [subtitle length] > 0)
    {
      title = [NSString stringWithFormat: @"%@ %C %@", title, (unichar)0x00B7, subtitle];
    }

  if (WinUIThemeWindowShowsMica(window))
    {
      NSRectFillUsingOperation([self bounds], NSCompositeClear);
    }
  else
    {
      /* Holding tabs, the row is the tab strip's colour, a step below the
         selected tab and the window, as Notepad's title bar is (#83). */
      [(tabs ? WinUIThemeWindowTabStripColor() : WinUIThemeCaptionBackground()) set];
      NSRectFill([self bounds]);
    }
  if (tabs)
    {
      /* The strip's foot line, under the whole row; the selected tab
         covers it. The tabs show the windows' titles. */
      [WinUIThemeWindowTabFootColor() set];
      NSRectFill(NSMakeRect(NSMinX([self bounds]), NSMinY([self bounds]), NSWidth([self bounds]), 1.0));
      title = nil;
    }

  if (icon != nil && WinUIThemeCaptionHasSystemMenu(window))
    {
      CGFloat size = round(16.0 * density);
      NSRect iconRect = NSMakeRect(x, floor((height - size) / 2.0), size, size);

      [icon drawInRect: iconRect
              fromRect: NSZeroRect
             operation: NSCompositeSourceOver
              fraction: active ? 1.0 : 0.6];
      x = NSMaxX(iconRect) + round(16.0 * density);
    }
  if ([title length] > 0)
    {
      WinUITheme *theme = WinUIThemeCaptionTheme();
      NSFont *base = [[theme settings] interfaceFont];
      CGFloat size = (theme != nil) ? [[theme settings] scaledTextSize: 12.0] : 12.0;
      NSFont *font = (base != nil) ? [NSFont fontWithName: [base fontName] size: size] : nil;
      NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
      NSDictionary *attributes;
      NSRect buttons = NSMakeRect(NSMaxX([self bounds]), 0, 0, 0);
      NSSize textSize;
      NSEnumerator *e = [[self subviews] objectEnumerator];
      NSView *button;

      if (font == nil)
        {
          font = [NSFont systemFontOfSize: size];
        }
      [paragraph setLineBreakMode: NSLineBreakByTruncatingTail];
      attributes = [NSDictionary dictionaryWithObjectsAndKeys:
        font, NSFontAttributeName,
        WinUIThemeCaptionTextColor(active), NSForegroundColorAttributeName,
        paragraph, NSParagraphStyleAttributeName, nil];
      RELEASE(paragraph);
      while ((button = [e nextObject]) != nil)
        {
          if ([button isHidden] == NO)
            {
              buttons.origin.x = MIN(NSMinX(buttons), NSMinX([button frame]));
            }
        }
      /* The title stops short of the "..." and the header's search box
         too. */
      if (NSIsEmptyRect(_menuBarFrame) == NO)
        {
          buttons.origin.x = MIN(NSMinX(buttons), NSMinX(_menuBarFrame));
        }
      if (_accessory != nil && [_accessory superview] == self && [_accessory isHidden] == NO
          && NSMinX([_accessory frame]) > x)
        {
          buttons.origin.x = MIN(NSMinX(buttons), NSMinX([_accessory frame]));
        }
      textSize = [title sizeWithAttributes: attributes];
      [title drawInRect: NSMakeRect(x, floor((height - textSize.height) / 2.0),
                                    MAX(0.0, NSMinX(buttons) - x - round(8.0 * density)),
                                    textSize.height)
         withAttributes: attributes];
    }
}

@end

static WinUIThemeCaptionView *
WinUIThemeCaptionViewOf(GSWindowDecorationView *decoration)
{
  NSEnumerator *e = [[decoration subviews] objectEnumerator];
  NSView *view;

  while ((view = [e nextObject]) != nil)
    {
      if ([view isKindOfClass: [WinUIThemeCaptionView class]])
        {
          return (WinUIThemeCaptionView *)view;
        }
    }
  return nil;
}

void
WinUIThemeCaptionLayout(GSWindowDecorationView *decoration, NSWindow *window, int windowNumber)
{
  WinUIThemeCaptionView *caption = WinUIThemeCaptionViewOf(decoration);
  float l = 0.0, r = 0.0, t = 0.0, b = 0.0;
  NSRect bounds = [decoration bounds];
  CGFloat height = WinUIThemeCaptionHeight();
  NSRect frame;

  if (window == nil || WinUIThemeDrawsCaptionForStyle([window styleMask]) == NO)
    {
      [caption removeFromSuperview];
      return;
    }
  [GSCurrentServer() styleoffsets: &l : &r : &t : &b : [window styleMask]];
  /* The offsets are device pixels, the decoration's bounds points: on a
     scaled display, by the factor the gui lays the content out with. */
  if (([window styleMask] & NSUnscaledWindowMask) == 0)
    {
      CGFloat factor = [[NSScreen mainScreen] userSpaceScaleFactor];

      if (factor > 0.0)
        {
          l /= factor;
          r /= factor;
          t /= factor;
        }
    }
  frame = NSMakeRect(l, NSMaxY(bounds) - t - height, NSWidth(bounds) - l - r, height);
  if (caption == nil)
    {
      caption = [[WinUIThemeCaptionView alloc] initWithFrame: frame];
      [decoration addSubview: caption];
      RELEASE(caption);
    }
  else
    {
      [caption setFrame: frame];
    }
  [caption layoutButtons];
  [caption layoutTabBar];
  [caption placeMenuBarIn: decoration];
  [caption layoutAccessory];
  [caption setNeedsDisplay: YES];
  [caption declareRegions: windowNumber];
}

void
WinUIThemeCaptionSetNeedsDisplay(GSWindowDecorationView *decoration)
{
  WinUIThemeCaptionView *caption = WinUIThemeCaptionViewOf(decoration);
  NSEnumerator *e = [[caption subviews] objectEnumerator];
  NSView *button;

  [caption setNeedsDisplay: YES];
  while ((button = [e nextObject]) != nil)
    {
      [button setNeedsDisplay: YES];
    }
}

/* The window's decoration view, when it's one this theme lays a caption
   out in. */
static GSWindowDecorationView *
WinUIThemeCaptionDecorationOf(NSWindow *window)
{
  NSView *decoration = [[window contentView] superview];

  return [decoration isKindOfClass: [GSWindowDecorationView class]]
    ? (GSWindowDecorationView *)decoration : nil;
}

/* Theme-neutral hooks a window's header calls (Trellis's <window-header>,
   TRWindowHeader, since draft/0.13 f28e806), only where the window answers
   them. */
@implementation NSWindow (WinUIThemeTitleBarHeader)

/* The header's subtitle, after the title in the caption ("Title ·
   Subtitle"); nil or empty removes it. Where Windows draws the caption
   (a stock libs-back) it isn't shown. */
- (void) setGSThemeSubtitle: (NSString *)subtitle
{
  GSWindowDecorationView *decoration = WinUIThemeCaptionDecorationOf(self);

  objc_setAssociatedObject(self, &WinUIThemeCaptionSubtitleKey,
                           ([subtitle length] > 0) ? subtitle : nil,
                           OBJC_ASSOCIATION_COPY_NONATOMIC);
  if (decoration != nil && WinUIThemeCaptionViewOf(decoration) != nil)
    {
      WinUIThemeCaptionSetNeedsDisplay(decoration);
    }
}

- (NSString *) GSThemeSubtitle
{
  return WinUIThemeCaptionSubtitle(self);
}

/* The header's search box, for the caption to hold. Answers NO, keeping
   nothing, where this theme doesn't draw the window's caption (another
   theme is active, a stock libs-back, Linux, an untitled window): the
   header then leaves the search box in its toolbar. nil takes it away. */
- (BOOL) setGSThemeTitlebarAccessoryView: (NSView *)view
{
  GSWindowDecorationView *decoration = WinUIThemeCaptionDecorationOf(self);
  NSView *old = WinUIThemeCaptionAccessory(self);

  if (view != nil
      && (WinUIThemeCaptionTheme() == nil || WinUIThemeDrawsCaptionForStyle([self styleMask]) == NO
          || decoration == nil))
    {
      return NO;
    }
  if (old != nil && old != view && [[old superview] isKindOfClass: [WinUIThemeCaptionView class]])
    {
      [old removeFromSuperview];
    }
  objc_setAssociatedObject(self, &WinUIThemeCaptionAccessoryKey, view,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (decoration != nil && (view != nil || WinUIThemeCaptionViewOf(decoration) != nil))
    {
      WinUIThemeCaptionLayout(decoration, self, [self windowNumber]);
    }
  return YES;
}

- (NSView *) GSThemeTitlebarAccessoryView
{
  return WinUIThemeCaptionAccessory(self);
}

@end
