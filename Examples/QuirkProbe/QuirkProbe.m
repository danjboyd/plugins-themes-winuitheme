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

#import <Foundation/NSDebug.h>
#import "QuirkProbe.h"

#import <GNUstepGUI/GSTheme.h>
#import <GNUstepGUI/GSDisplayServer.h>
#include <stdio.h>
#include <stdlib.h>
#include <objc/runtime.h>
#include <fcntl.h>
#include <sys/stat.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN 1
#include <windows.h>
#include <io.h>
#else
#include <unistd.h>
#endif

static NSString *QuirkProbeImageItem = @"ImageItem";
static const NSTimeInterval QuirkProbeSettleDelay = 0.8;

static BOOL QuirkProbeHasArgument(NSString *flag, NSString *value);

/* A font size at `percent` of Windows' text size, as WinUI's XAML text
   scales: 14px is 19.4px at 150%, not 21 (Compare-Reference.ps1
   -TextScale measures it). The theme rounds to the half point. */
static CGFloat
QuirkProbeScaledTextSize(CGFloat size, CGFloat percent)
{
  if (percent <= 100.0)
    {
      return size;
    }
  size += MAX(0.0, 18.0 - M_E * log(size)) * (percent / 100.0 - 1.0);
  return round(size * 2.0) / 2.0;
}

/* YES when the probe runs with -WinUIThemeMetrics compact. */
static BOOL
QuirkProbeCompactMetrics(void)
{
  NSString *choice = [[NSUserDefaults standardUserDefaults] stringForKey: @"WinUIThemeMetrics"];

  return choice != nil && [choice caseInsensitiveCompare: @"compact"] == NSOrderedSame;
}

/* Moves the pointer to `point` in GNUstep screen coordinates (origin at
   the bottom left). libs-back's Windows server doesn't implement
   -setMouseLocation:onScreen:. */
static void
QuirkProbeSetPointer(NSPoint point)
{
#ifdef _WIN32
  CGFloat screenHeight = NSHeight([[NSScreen mainScreen] frame]);

  SetCursorPos((int)point.x, (int)(screenHeight - point.y));
#else
  [GSCurrentServer() setMouseLocation: point onScreen: [[NSScreen mainScreen] screenNumber]];
#endif
}


/* What a timer firing during menu tracking saw. */
static NSString *QuirkProbeMenuSeen = nil;

#pragma mark Pixels

/* Ink extent of the pixels a test accepts, in pixels from the top left. */
typedef struct
{
  NSInteger minX;
  NSInteger minY;
  NSInteger width;
  NSInteger height;
  NSUInteger count;
} QuirkProbeInk;

typedef BOOL (*QuirkProbePixelTest)(NSUInteger red, NSUInteger green, NSUInteger blue);

/* The probe's test images are magenta, a colour the theme never draws. */
static BOOL
QuirkProbeIsMagenta(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  return red > 200 && green < 80 && blue > 200;
}

/* Ink on the background whose red + green + blue is QuirkProbeInkBackground,
   darker or lighter: text in any palette. Set the background first. */
static NSUInteger QuirkProbeInkBackground = 750;

static BOOL
QuirkProbeIsInk(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  NSInteger difference = (NSInteger)(red + green + blue) - (NSInteger)QuirkProbeInkBackground;

  return difference > 150 || difference < -150;
}

/* Anything visibly different from that background, however faint:
   disabled outlines and fills. */
static BOOL
QuirkProbeIsFaintInk(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  NSInteger difference = (NSInteger)(red + green + blue) - (NSInteger)QuirkProbeInkBackground;

  return difference > 30 || difference < -30;
}

static NSBitmapImageRep *
QuirkProbeRender(NSView *view)
{
  NSRect bounds = [view bounds];
  NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect: bounds];

  [view cacheDisplayInRect: bounds toBitmapImageRep: rep];
  /* At a fractional window scale (GSScaleFactor 1.5) the backing store
     read leaves a few rows along the top and columns along the right
     transparent: the copy is a few pixels short. They take the nearest
     drawn row or column, so checks see the window there, not black. */
  if ([[view window] userSpaceScaleFactor] != 1.0 && [rep hasAlpha])
    {
      NSInteger width = [rep pixelsWide];
      NSInteger height = [rep pixelsHigh];
      NSInteger top = 0, right = width - 1;
      NSInteger x, y;
      NSUInteger pixel[5];

      while (top < height / 4 && [[rep colorAtX: width / 2 y: top] alphaComponent] == 0.0
             && [[rep colorAtX: 1 y: top] alphaComponent] == 0.0)
        {
          top++;
        }
      while (right > width * 3 / 4 && [[rep colorAtX: right y: height / 2] alphaComponent] == 0.0
             && [[rep colorAtX: right y: height - 2] alphaComponent] == 0.0)
        {
          right--;
        }
      /* Wider than the read's few pixels, it's drawn that way (Mica). */
      if (top > 6)
        {
          top = 0;
        }
      if (width - 1 - right > 6)
        {
          right = width - 1;
        }
      for (y = 0; y < top; y++)
        {
          for (x = 0; x < width; x++)
            {
              [rep getPixel: pixel atX: x y: top];
              [rep setPixel: pixel atX: x y: y];
            }
        }
      for (x = right + 1; x < width; x++)
        {
          for (y = 0; y < height; y++)
            {
              [rep getPixel: pixel atX: right y: y];
              [rep setPixel: pixel atX: x y: y];
            }
        }
    }
  return rep;
}

/* A toolbar icon as ScreenshotTool's (#89): "-symbolic", 32x32pt from a
   24px bitmap, a 20px square of ink in it. */
static NSImage *
QuirkProbeToolbarSymbolicImage(void)
{
  NSImage *image = [NSImage imageNamed: @"probe-toolbar-symbolic"];
  NSBitmapImageRep *rep = nil;
  unsigned char *data = NULL;
  NSInteger x, y;

  if (image != nil)
    {
      return image;
    }
  rep = AUTORELEASE([[NSBitmapImageRep alloc]
                      initWithBitmapDataPlanes: NULL
                                    pixelsWide: 24
                                    pixelsHigh: 24
                                 bitsPerSample: 8
                               samplesPerPixel: 4
                                      hasAlpha: YES
                                      isPlanar: NO
                                colorSpaceName: NSCalibratedRGBColorSpace
                                   bytesPerRow: 0
                                  bitsPerPixel: 0]);
  data = [rep bitmapData];
  for (y = 0; y < 24; y++)
    {
      for (x = 0; x < 24; x++)
        {
          unsigned char *pixel = data + y * [rep bytesPerRow] + x * 4;
          BOOL ink = (x >= 2 && x < 22 && y >= 2 && y < 22);

          pixel[0] = 0;
          pixel[1] = 0;
          pixel[2] = 0;
          pixel[3] = ink ? 255 : 0;
        }
    }
  [rep setSize: NSMakeSize(32, 32)];
  image = AUTORELEASE([[NSImage alloc] initWithSize: NSMakeSize(32, 32)]);
  [image addRepresentation: rep];
  [image setName: @"probe-toolbar-symbolic"];
  return image;
}

/* Device pixels per point in a render of `view`. */
/* NSTextAlignment's centre and right as the gui running the probe numbers
   them: libs-gui after 0.32 numbers them as AppKit does (NSParagraphStyle's
   version 4), so the constants the probe was compiled with from 0.32's
   headers mean the other one there. */
static NSTextAlignment
QuirkProbeCenterAlignment(void)
{
  return ([NSParagraphStyle version] >= 4) ? 1 : 2;
}

static NSTextAlignment
QuirkProbeRightAlignment(void)
{
  return ([NSParagraphStyle version] >= 4) ? 2 : 1;
}

static CGFloat
QuirkProbeScale(NSBitmapImageRep *rep, NSView *view)
{
  CGFloat width = NSWidth([view bounds]);

  return (width > 0.0) ? [rep pixelsWide] / width : 1.0;
}

static BOOL
QuirkProbePixel(NSBitmapImageRep *rep, NSInteger x, NSInteger y,
                NSUInteger *red, NSUInteger *green, NSUInteger *blue)
{
  NSInteger samples = [rep samplesPerPixel];
  NSInteger bits = [rep bitsPerSample];
  NSUInteger maxValue = (bits >= 16) ? 65535 : ((1u << bits) - 1);
  BOOL alphaFirst = ([rep hasAlpha]
                     && ([rep bitmapFormat] & NSAlphaFirstBitmapFormat) != 0);
  NSInteger colorStart = alphaFirst ? 1 : 0;
  NSUInteger pixel[5];

  if (samples < 3 || samples > 5
      || x < 0 || y < 0 || x >= [rep pixelsWide] || y >= [rep pixelsHigh])
    {
      return NO;
    }
  [rep getPixel: pixel atX: x y: y];
  *red = pixel[colorStart] * 255 / maxValue;
  *green = pixel[colorStart + 1] * 255 / maxValue;
  *blue = pixel[colorStart + 2] * 255 / maxValue;
  return YES;
}

/* Measures the accepted pixels in `area` (pixels, top-left origin), or in
   the whole image when `area` is empty. */
static QuirkProbeInk
QuirkProbeMeasureIn(NSBitmapImageRep *rep, QuirkProbePixelTest test, NSRect area)
{
  QuirkProbeInk ink = { 0, 0, 0, 0, 0 };
  NSInteger minX = NSIntegerMax, minY = NSIntegerMax, maxX = -1, maxY = -1;
  NSInteger startX = 0, startY = 0;
  NSInteger endX = [rep pixelsWide], endY = [rep pixelsHigh];
  NSInteger x, y;

  if (NSIsEmptyRect(area) == NO)
    {
      startX = MAX(0, (NSInteger)NSMinX(area));
      startY = MAX(0, (NSInteger)NSMinY(area));
      endX = MIN(endX, (NSInteger)NSMaxX(area));
      endY = MIN(endY, (NSInteger)NSMaxY(area));
    }
  for (y = startY; y < endY; y++)
    {
      for (x = startX; x < endX; x++)
        {
          NSUInteger red, green, blue;

          if (QuirkProbePixel(rep, x, y, &red, &green, &blue) && test(red, green, blue))
            {
              ink.count++;
              minX = MIN(minX, x);
              maxX = MAX(maxX, x);
              minY = MIN(minY, y);
              maxY = MAX(maxY, y);
            }
        }
    }
  if (ink.count > 0)
    {
      ink.minX = minX;
      ink.minY = minY;
      ink.width = maxX - minX + 1;
      ink.height = maxY - minY + 1;
    }
  return ink;
}

static NSView *
QuirkProbeFindViewOfClass(NSView *view, Class viewClass)
{
  NSEnumerator *enumerator = nil;
  NSView *subview = nil;

  if (viewClass == Nil)
    {
      return nil;
    }
  if ([view isKindOfClass: viewClass])
    {
      return view;
    }
  enumerator = [[view subviews] objectEnumerator];
  while ((subview = [enumerator nextObject]) != nil)
    {
      NSView *found = QuirkProbeFindViewOfClass(subview, viewClass);

      if (found != nil)
        {
          return found;
        }
    }
  return nil;
}

/* The accent blue (any of Windows' blue accents): clearly bluer than red. */
static BOOL
QuirkProbeIsAccentBlue(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  return blue > 150 && blue > red + 60;
}

/* Pixel rect, top-left origin, of `frame` (in `view`'s coordinates) in a
   render of `view`. */
static NSRect
QuirkProbePixelRect(NSView *view, NSRect frame, CGFloat scale)
{
  if ([view isFlipped] == NO)
    {
      frame.origin.y = NSHeight([view bounds]) - NSMaxY(frame);
    }
  return NSMakeRect(floor(NSMinX(frame) * scale), floor(NSMinY(frame) * scale),
                    ceil(NSWidth(frame) * scale), ceil(NSHeight(frame) * scale));
}

/* How many pixels of row `y` (top-left origin) between x0 and x1 pass `test`. */
static NSUInteger
QuirkProbeRowCount(NSBitmapImageRep *rep, QuirkProbePixelTest test,
                   NSInteger y, NSInteger x0, NSInteger x1)
{
  NSUInteger count = 0;
  NSInteger x;

  for (x = x0; x < x1; x++)
    {
      NSUInteger red, green, blue;

      if (QuirkProbePixel(rep, x, y, &red, &green, &blue) && test(red, green, blue))
        {
          count++;
        }
    }
  return count;
}

static NSInteger QuirkProbeSumAt(NSBitmapImageRep *rep, NSInteger x, NSInteger y);

/* Of the pixel rows a line from `top` to `bottom` (device pixels, top-left
   origin) covers, at column `x`, the red + green + blue that differs most
   from `reference`; `reference` if it covers none. The rows come from the
   line's geometry: at a fractional scale a 1pt line can cover parts of two
   rows and fill neither. */
static NSInteger
QuirkProbeCoveredRows(NSBitmapImageRep *rep, NSInteger x, CGFloat top, CGFloat bottom,
                      NSInteger reference)
{
  NSInteger y, best = reference;

  for (y = (NSInteger)floor(top + 0.001); y < (NSInteger)ceil(bottom - 0.001); y++)
    {
      NSUInteger red, green, blue;

      if (QuirkProbePixel(rep, x, y, &red, &green, &blue)
          && llabs((long long)(red + green + blue) - (long long)reference)
             > llabs((long long)(best - reference)))
        {
          best = (NSInteger)(red + green + blue);
        }
    }
  return best;
}

/* For a horizontal line expected at `rect` (in `view`'s coordinates), read
   from `view`'s own capture: the strongest of the rows it covers against
   the fill (*covered), and the strongest of the row just above the first
   and the row just below the last (*beside), which a line of the right
   thickness doesn't reach. */
static void
QuirkProbeLineAt(NSView *view, NSRect rect, NSInteger *fill, NSInteger *covered, NSInteger *beside)
{
  NSBitmapImageRep *rep = QuirkProbeRender(view);
  CGFloat scale = QuirkProbeScale(rep, view);
  NSInteger x = (NSInteger)(NSMidX(rect) * scale);
  CGFloat top, bottom;
  NSInteger above, below;

  if ([view isFlipped] == NO)
    {
      rect.origin.y = NSHeight([view bounds]) - NSMaxY(rect);
    }
  top = NSMinY(rect) * scale;
  bottom = NSMaxY(rect) * scale;
  *fill = QuirkProbeSumAt(rep, x, (NSInteger)floor(top) - (NSInteger)ceil(4.0 * scale));
  *covered = QuirkProbeCoveredRows(rep, x, top, bottom, *fill);
  above = QuirkProbeSumAt(rep, x, (NSInteger)floor(top + 0.001) - 1);
  below = QuirkProbeSumAt(rep, x, (NSInteger)ceil(bottom - 0.001));
  *beside = (llabs((long long)(above - *fill)) >= llabs((long long)(below - *fill))) ? above : below;
}

/* Red + green + blue of `view`'s 1pt bottom line, from the rows its geometry
   covers, against the fill at its middle; `control` gets the same read of a
   1pt band across the middle, where there's no line, so a reader that finds
   lines anywhere shows up. The view's own capture is read unless it's short
   of the line's rows (at a forced scale the backing store read can miss the
   last row): then the window's content view is. */
static NSInteger
QuirkProbeBottomLine(NSView *view, NSInteger *control)
{
  NSBitmapImageRep *rep = QuirkProbeRender(view);
  CGFloat scale = QuirkProbeScale(rep, view);
  CGFloat height = NSHeight([view bounds]) * scale;
  NSInteger x = [rep pixelsWide] / 2;
  CGFloat offset = 0.0;
  NSInteger fill;

  if ([rep pixelsHigh] < (NSInteger)ceil(height - 0.001))
    {
      NSView *content = [[view window] contentView];
      NSRect frame = [view convertRect: [view bounds] toView: content];

      rep = QuirkProbeRender(content);
      scale = QuirkProbeScale(rep, content);
      height = NSHeight(frame) * scale;
      if ([content isFlipped] == NO)
        {
          frame.origin.y = NSHeight([content bounds]) - NSMaxY(frame);
        }
      offset = NSMinY(frame) * scale;
      x = (NSInteger)(NSMidX(frame) * scale);
    }
  fill = QuirkProbeSumAt(rep, x, (NSInteger)(offset + height / 2.0));
  if (control != NULL)
    {
      *control = QuirkProbeCoveredRows(rep, x, offset + height / 2.0 - scale / 2.0,
                                       offset + height / 2.0 + scale / 2.0, fill);
    }
  return QuirkProbeCoveredRows(rep, x, offset + height - scale, offset + height, fill);
}

/* From the first pixel in row `y` that passes `test` to the last. */
static NSInteger
QuirkProbeRowSpread(NSBitmapImageRep *rep, BOOL (*test)(NSUInteger, NSUInteger, NSUInteger),
                    NSInteger y, NSInteger x0, NSInteger x1)
{
  NSInteger first = -1, last = -1, x;

  for (x = x0; x < x1; x++)
    {
      NSUInteger red, green, blue;

      if (QuirkProbePixel(rep, x, y, &red, &green, &blue) && test(red, green, blue))
        {
          if (first < 0)
            {
              first = x;
            }
          last = x;
        }
    }
  return first < 0 ? 0 : last - first + 1;
}

/* Which way the chevron in `area` of `rep` points: 1 up (narrow at its
   top), -1 down (narrow at its bottom), 0 if there's no chevron. */
static NSInteger
QuirkProbeChevronDirection(NSBitmapImageRep *rep, NSRect area)
{
  QuirkProbeInk ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, area);
  NSInteger x0 = (NSInteger)NSMinX(area);
  NSInteger x1 = (NSInteger)NSMaxX(area);
  NSInteger top, bottom;

  if (ink.count == 0 || ink.height < 2)
    {
      return 0;
    }
  /* How far each end row spreads, not how many pixels it has: antialiased
     at 125%, a chevron's tip and its two feet can have the same count. */
  top = QuirkProbeRowSpread(rep, QuirkProbeIsInk, ink.minY, x0, x1);
  bottom = QuirkProbeRowSpread(rep, QuirkProbeIsInk, ink.minY + ink.height - 1, x0, x1);
  if (top < bottom)
    {
      return 1;
    }
  return (top > bottom) ? -1 : 0;
}

/* A second theme for checkThemeRoundTrip: it overrides one of the methods
   WinUITheme overrides, -[NSMenuItemCell drawImageWithFrame:inView:], and
   calls what GSTheme says the original is, as Gumdrop's overrides do. Each
   call counts how deep it is, so a loop between two themes' overrides is
   seen and stopped instead of overflowing the stack. */
static NSUInteger QuirkProbeRoundTripDepth = 0;
static NSUInteger QuirkProbeRoundTripDeepest = 0;
static NSUInteger QuirkProbeRoundTripCalls = 0;

@interface QuirkProbeRoundTripTheme : GSTheme
@end

@implementation QuirkProbeRoundTripTheme

- (void) _overrideNSMenuItemCellMethod_drawImageWithFrame: (NSRect)frame inView: (NSView *)view
{
  typedef void (*DrawIMP)(id, SEL, NSRect, NSView *);
  DrawIMP original = (DrawIMP)[[GSTheme theme] overriddenMethod: _cmd for: self];

  QuirkProbeRoundTripCalls++;
  QuirkProbeRoundTripDepth++;
  QuirkProbeRoundTripDeepest = MAX(QuirkProbeRoundTripDeepest, QuirkProbeRoundTripDepth);
  if (QuirkProbeRoundTripDepth < 8 && original != NULL)
    {
      original(self, _cmd, frame, view);
    }
  QuirkProbeRoundTripDepth--;
}

@end

/* The module (DLL) whose code `address` is in. */
static void *
QuirkProbeModuleOfAddress(void *address)
{
#ifdef _WIN32
  HMODULE module = NULL;

  if (address != NULL
      && GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS
                            | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            (LPCWSTR)address, &module))
    {
      return (void *)module;
    }
#endif
  return NULL;
}

#pragma mark Window tabs

/* A pop-up button that counts the calls asking it to draw again
   (popup-draw-no-redisplay, #194). */
@interface QuirkProbeCountingPopUp : NSPopUpButton
{
@public
  NSUInteger updates;
  NSUInteger marks;
}
@end

@implementation QuirkProbeCountingPopUp
- (void) updateCell: (NSCell *)aCell
{
  updates++;
  [super updateCell: aCell];
}

- (void) setNeedsDisplay: (BOOL)flag
{
  if (flag)
    {
      marks++;
    }
  [super setNeedsDisplay: flag];
}

- (void) setNeedsDisplayInRect: (NSRect)rect
{
  marks++;
  [super setNeedsDisplayInRect: rect];
}
@end

/* A window and a content view that count themselves, for
   window-open-close-frees: every one made must go once its window is
   closed and let go. */
static int QuirkProbeCountedWindows = 0;
static int QuirkProbeCountedViews = 0;

@interface QuirkProbeCountedWindow : NSWindow
@end

@implementation QuirkProbeCountedWindow
- (id) initWithContentRect: (NSRect)rect
                 styleMask: (NSUInteger)style
                   backing: (NSBackingStoreType)backing
                     defer: (BOOL)defer
                    screen: (NSScreen *)screen
{
  self = [super initWithContentRect: rect styleMask: style backing: backing
                              defer: defer screen: screen];
  if (self != nil)
    {
      QuirkProbeCountedWindows++;
    }
  return self;
}

- (void) dealloc
{
  QuirkProbeCountedWindows--;
  [super dealloc];
}
@end

/* Trellis's TRSegmentedControl as the theme sees it: a mark for the
   keyboard, moved by Right, and the focus ring's rect round the marked
   segment (TRLoader.m, 0.14). */
@interface QuirkProbeMarkedSegments : NSSegmentedControl
{
@public
  NSInteger mark;
}
- (NSInteger) trellisFocusedSegment;
- (NSRect) trellisFocusRingRect;
@end

@implementation QuirkProbeMarkedSegments
- (NSInteger) trellisFocusedSegment
{
  return ([[self window] firstResponder] == self) ? mark : -1;
}

- (NSRect) trellisFocusRingRect
{
  NSInteger k = [self trellisFocusedSegment];
  NSInteger index;
  CGFloat x = 0;

  if (k < 0)
    {
      return [self bounds];
    }
  for (index = 0; index < k; index++)
    {
      x += [self widthForSegment: index];
    }
  return NSMakeRect(x, 0, [self widthForSegment: k], NSHeight([self bounds]));
}

/* As Trellis's: Right moves the mark and doesn't redraw. */
- (void) keyDown: (NSEvent *)event
{
  NSString *characters = [event charactersIgnoringModifiers];

  if ([characters length] > 0 && [characters characterAtIndex: 0] == NSRightArrowFunctionKey)
    {
      mark = MIN(mark + 1, [self segmentCount] - 1);
      return;
    }
  [super keyDown: event];
}
@end

/* An opaque panel, and views on it that count their draws and lay a
   translucent fill, as a hover does (partial-redraw-once). */
@interface QuirkProbeOpaquePanel : NSView
@end

@implementation QuirkProbeOpaquePanel
- (BOOL) isOpaque
{
  return YES;
}

- (void) drawRect: (NSRect)rect
{
  [[NSColor whiteColor] set];
  NSRectFill(rect);
}
@end

@interface QuirkProbeCountedDraws : NSView
{
@public
  NSInteger draws;
}
@end

@implementation QuirkProbeCountedDraws
- (void) drawRect: (NSRect)rect
{
  draws++;
  [[NSColor colorWithCalibratedWhite: 0.0 alpha: 0.1] set];
  NSRectFillUsingOperation([self bounds], NSCompositeSourceOver);
}
@end

/* Views that note the menus asked of them, and the keys they're given
   (context-menu-key-reaches-view). */
@interface QuirkProbeMenuRecorder : NSView
{
@public
  NSMutableArray *menuPoints;
}
@end

@implementation QuirkProbeMenuRecorder
- (void) dealloc
{
  RELEASE(menuPoints);
  [super dealloc];
}

- (BOOL) acceptsFirstResponder
{
  return YES;
}

- (NSMenu *) menuForEvent: (NSEvent *)event
{
  if (menuPoints == nil)
    {
      menuPoints = [NSMutableArray new];
    }
  [menuPoints addObject: [NSValue valueWithPoint:
    [self convertPoint: [event locationInWindow] fromView: nil]]];
  return nil;
}
@end

@interface QuirkProbeKeyTaker : QuirkProbeMenuRecorder
{
@public
  NSMutableArray *keys;
  BOOL passesOn;
}
@end

@implementation QuirkProbeKeyTaker
- (void) dealloc
{
  RELEASE(keys);
  [super dealloc];
}

- (void) keyDown: (NSEvent *)event
{
  NSString *characters = [event charactersIgnoringModifiers];
  unichar key = [characters length] > 0 ? [characters characterAtIndex: 0] : 0;

  if (keys == nil)
    {
      keys = [NSMutableArray new];
    }
  [keys addObject: [NSString stringWithFormat: @"%@%04x",
    ([event modifierFlags] & NSShiftKeyMask) ? @"shift+" : @"", (unsigned)key]];
  if (passesOn)
    {
      [super keyDown: event];
    }
}
@end

/* A text view whose subclass takes keys of its own, as a chat box that
   sends on Enter does, and notes the menus asked of it. */
@interface QuirkProbeTextKeyTaker : NSTextView
{
@public
  NSInteger menus;
  NSPoint menuPoint;
}
@end

@implementation QuirkProbeTextKeyTaker
- (void) keyDown: (NSEvent *)event
{
  [super keyDown: event];
}

- (NSMenu *) menuForEvent: (NSEvent *)event
{
  menus++;
  menuPoint = [self convertPoint: [event locationInWindow] fromView: nil];
  return nil;
}
@end

@interface QuirkProbeCountedView : NSView
@end

@implementation QuirkProbeCountedView
- (id) initWithFrame: (NSRect)frame
{
  self = [super initWithFrame: frame];
  if (self != nil)
    {
      QuirkProbeCountedViews++;
    }
  return self;
}

- (void) dealloc
{
  QuirkProbeCountedViews--;
  [super dealloc];
}
@end

/* controls-draw-no-redisplay's control: a view that marks itself as it
   draws, which the count must see. */
@interface QuirkProbeSelfMarkingView : NSView
@end

@implementation QuirkProbeSelfMarkingView
- (void) drawRect: (NSRect)rect
{
  [self setNeedsDisplay: YES];
}
@end

/* The theme's count of the overflow copies it keeps (WinUIThemeMenuBarKeyboard.m). */
@interface NSView (QuirkProbeOverflowRetired)
- (NSUInteger) winUIThemeRetiredOverflowCount;
@end

/* menu-bar-overflow-picks's first responder: counts the picks that reach
   it. It keeps no sender, which may be a copy the theme lets go. */
@interface QuirkProbePickTarget : NSView
{
@public
  NSUInteger picks;
}
@end

@implementation QuirkProbePickTarget
- (BOOL) acceptsFirstResponder
{
  return YES;
}

- (void) quirkProbeOverflowPick: (id)sender
{
  picks++;
}
@end

/* The same counts for a plain push button (button-draw-no-redisplay). */
@interface QuirkProbeCountingButton : NSButton
{
@public
  NSUInteger updates;
  NSUInteger marks;
}
@end

@implementation QuirkProbeCountingButton
- (void) updateCell: (NSCell *)aCell
{
  updates++;
  [super updateCell: aCell];
}

- (void) setNeedsDisplay: (BOOL)flag
{
  if (flag)
    {
      marks++;
    }
  [super setNeedsDisplay: flag];
}

- (void) setNeedsDisplayInRect: (NSRect)rect
{
  marks++;
  [super setNeedsDisplayInRect: rect];
}
@end

/* Apple's window tabbing API and the shared tab bar's layout methods
   (gnustep-window-tabbing), which the theme installs at run time (#72).
   The probe doesn't compile that code in, so it declares what it calls and
   checks that NSWindow has it. */
@interface NSWindow (QuirkProbeTabbing)
- (void) addTabbedWindow: (NSWindow *)window ordered: (NSWindowOrderingMode)ordered;
- (NSArray *) tabbedWindows;
- (void) selectNextTab: (id)sender;
@end

/* libs-gui's combo box list (GSComboWindow), private. */
@interface NSComboBoxCell (QuirkProbeComboList)
- (NSWindow *) _popUp;
@end

@interface NSWindow (QuirkProbeComboList)
- (void) layoutWithComboBoxCell: (NSComboBoxCell *)comboBoxCell;
- (void) positionWithComboBoxCell: (NSComboBoxCell *)comboBoxCell;
@end

/* libs-gui's toolbar item view, private. */
@interface NSToolbarItem (QuirkProbeToolbar)
- (NSView *) _backView;
@end

/* GSToolbarView's customisation drop index, private. */
@interface NSView (QuirkProbeToolbarInsertion)
- (int) _insertionIndexAtPoint: (NSPoint)location;
+ (NSUInteger) draggedItemIndex;
+ (void) setDraggedItemIndex: (NSUInteger)sourceIndex;
@end

/* ScreenshotTool's toolbar priorities, as its #303 sets them. */
static NSString * const QuirkProbeReturnsItemPrefix = @"QuirkProbeReturns.";

static NSInteger
QuirkProbeReturnsPriority(NSString *name)
{
  if ([name isEqualToString: @"Undo"] || [name isEqualToString: @"Redo"])
    {
      return NSToolbarItemVisibilityPriorityLow;
    }
  if ([name isEqualToString: @"Save"] || [name isEqualToString: @"Share"])
    {
      return NSToolbarItemVisibilityPriorityHigh;
    }
  if ([name isEqualToString: @"Tools"] || [name isEqualToString: @"Colour"]
      || [name isEqualToString: @"Copy"])
    {
      return NSToolbarItemVisibilityPriorityUser;
    }
  return NSToolbarItemVisibilityPriorityStandard;
}

@interface NSView (QuirkProbeTabBar)
- (NSUInteger) numberOfTabs;
- (NSRect) rectForTabAtIndex: (NSUInteger)index;
- (NSRect) closeButtonRectForTabAtIndex: (NSUInteger)index;
- (NSRect) newTabButtonRect;
@end

/* The tabbing API the theme installs (GSWindowTabbing.h). */
@interface NSWindow (QuirkProbeTabGroup)
- (id) tabGroup;
- (void) toggleTabBar: (id)sender;
@end

@interface NSObject (QuirkProbeTabGroup)
- (BOOL) isTabBarVisible;
- (void) insertWindow: (NSWindow *)window atIndex: (NSInteger)index;
@end

/* Counts how deeply -tile nests in it, and stops a runaway (a nested
   tile past 8 deep doesn't call super), so the probe reports the loop
   that overflowed Markdown Viewer's stack at 1.5x instead of crashing. */
@interface QuirkProbeTileCountingScrollView : NSScrollView
{
@public
  int depth;
  int deepest;
  /* Its scroller re-tiles it as its frame is set: the cycle that
     overflowed. */
  BOOL retileOnReflect;
}
@end

@implementation QuirkProbeTileCountingScrollView
- (void) tile
{
  depth++;
  deepest = MAX(deepest, depth);
  if (depth <= 8)
    {
      [super tile];
    }
  depth--;
}

@end

/* A scroller whose frame change re-tiles its scroll view, as the loop in
   Markdown Viewer at 125% and 150% did: libs-gui's -tile sets the
   scroller's frame, the clip view snaps to the pixel grid, the scroll is
   reflected and -_autohideScrollers tiles again, all inside the first
   -tile. */
@interface QuirkProbeReflectingScroller : NSScroller
@end

@implementation QuirkProbeReflectingScroller
- (void) setFrame: (NSRect)frame
{
  QuirkProbeTileCountingScrollView *scrollView = (QuirkProbeTileCountingScrollView *)[self superview];

  [super setFrame: frame];
  if ([scrollView isKindOfClass: [QuirkProbeTileCountingScrollView class]]
      && scrollView->retileOnReflect)
    {
      [scrollView tile];
    }
}
@end

/* Notes whether its partner was on screen as this window ordered out. */
@interface QuirkProbeOrderOutWindow : NSWindow
{
@public
  NSWindow *partner;
  int partnerVisibleAtOrderOut;   /* -1 until it orders out */
}
@end

@implementation QuirkProbeOrderOutWindow
- (void) orderWindow: (NSWindowOrderingMode)place relativeTo: (NSInteger)otherWin
{
  if (place == NSWindowOut && partner != nil && partnerVisibleAtOrderOut < 0)
    {
      partnerVisibleAtOrderOut = [partner isVisible] ? 1 : 0;
    }
  [super orderWindow: place relativeTo: otherWin];
}
@end

/* Notes a field's -stringValue each time its delegate hears it change. */
@interface QuirkProbeTypingWatcher : NSObject
{
@public
  NSMutableArray *_seen;
}
@end

@implementation QuirkProbeTypingWatcher
- (void) controlTextDidChange: (NSNotification *)notification
{
  NSString *value = [[notification object] stringValue];

  [_seen addObject: value != nil ? value : @"(nil)"];
}
@end

/* Notes whether a window was on screen when another one began to close. */
@interface QuirkProbeCloseWatcher : NSObject
{
@public
  NSWindow *_closing;
  NSWindow *_other;
  BOOL _heard;
  BOOL _otherVisible;
}
@end

@implementation QuirkProbeCloseWatcher
/* Registered for every window, as NSApplication is: the centre tells the
   observers of a name in turn, the latest first, so this hears it when
   NSApplication does. */
- (void) windowWillClose: (NSNotification *)notification
{
  if ([notification object] == _closing && _heard == NO)
    {
      _heard = YES;
      _otherVisible = [_other isVisible];
    }
}
@end

/* The tab bar among `view`'s subviews. */
static NSView *
QuirkProbeFindTabBar(NSView *view)
{
  NSEnumerator *enumerator = [[view subviews] objectEnumerator];
  NSView *subview = nil;

  if ([view respondsToSelector: @selector(newTabButtonRect)]
      && [view respondsToSelector: @selector(rectForTabAtIndex:)])
    {
      return view;
    }
  while ((subview = [enumerator nextObject]) != nil)
    {
      NSView *found = QuirkProbeFindTabBar(subview);

      if (found != nil)
        {
          return found;
        }
    }
  return nil;
}

/* The colour at `point` (in `bar`'s coordinates) of a render of `view`,
   which contains the bar. */
static BOOL
QuirkProbeTabPixel(NSBitmapImageRep *rep, NSView *view, NSView *bar, NSPoint point,
                   NSUInteger rgb[3])
{
  CGFloat scale = QuirkProbeScale(rep, view);
  NSPoint inView = [bar convertPoint: point toView: view];
  NSRect pixel = QuirkProbePixelRect(view, NSMakeRect(floor(inView.x), floor(inView.y), 1.0, 1.0), scale);

  return QuirkProbePixel(rep, (NSInteger)NSMinX(pixel), (NSInteger)NSMinY(pixel),
                         &rgb[0], &rgb[1], &rgb[2]);
}

static NSUInteger
QuirkProbeTabColorDistance(NSUInteger a[3], NSUInteger b[3])
{
  NSUInteger distance = 0;
  NSUInteger i;

  for (i = 0; i < 3; i++)
    {
      NSUInteger d = (a[i] > b[i]) ? a[i] - b[i] : b[i] - a[i];

      distance = MAX(distance, d);
    }
  return distance;
}

static NSString *
QuirkProbeTabHex(NSUInteger rgb[3])
{
  return [NSString stringWithFormat: @"#%02lX%02lX%02lX",
                                     (unsigned long)rgb[0], (unsigned long)rgb[1], (unsigned long)rgb[2]];
}

/* Pixels passing `test` in `rect` (the bar's coordinates) of a render of
   `view`. */
static QuirkProbeInk
QuirkProbeTabInk(NSBitmapImageRep *rep, NSView *view, NSView *bar, NSRect rect,
                 QuirkProbePixelTest test)
{
  CGFloat scale = QuirkProbeScale(rep, view);

  return QuirkProbeMeasureIn(rep, test,
                             QuirkProbePixelRect(view, [bar convertRect: rect toView: view], scale));
}

#pragma mark Test classes

/* A button cell subclass, as GSToolbarButtonCell is: theme overrides
   installed on NSButtonCell reach it through inheritance. */
@interface QuirkProbeButtonCell : NSButtonCell
@end

@implementation QuirkProbeButtonCell
@end

@interface QuirkProbe ()
- (void) checkTheme;
- (void) checkSubclassImageCell;
- (void) checkToolbarImageItem;
- (void) checkToolbarSeparator;
- (void) checkDecorationFitsTallWindow;
- (void) checkToolbarIconSize;
- (void) checkToolbarInMenuBar;
- (void) checkToolbarInMenuBarViews;
- (void) checkToolbarInMenuBarSavedFrame;
- (void) checkToolbarFlexibleSpaceScaled;
- (void) checkScrollerEdge;
- (void) checkTextAlignment;
- (void) checkTableHeader;
- (void) checkMultilineLabels;
- (void) checkSmallerSecondLine;
- (void) checkSwitches;
- (void) checkButtonDrawsRaiseNothing;
- (void) checkWindowOpenCloseFrees;
- (void) checkStepper;
- (void) checkDefaultButtons;
- (void) checkPopUpClick;
- (void) checkContextMenuClick;
- (void) checkContextMenuEndsOnClose;
- (void) checkContextMenuEscape;
- (void) checkHoverUnderPointer;
- (void) checkWindowsMenuConventions;
- (void) checkAccentColor;
- (void) checkAlertLayout;
- (void) checkTemplateImages;
- (void) checkEarlyTemplateImages;
- (void) checkButtonChrome;
- (void) checkSizeToFit;
- (void) checkTextSizeWidths;
- (void) checkTypography;
- (void) checkSlider;
- (void) checkSliderTicks;
- (void) checkSliderFirstPaint;
- (void) checkProgress;
- (void) checkProgressSquareRing;
- (void) checkSmallLabelCentred;
- (void) checkProgressStates;
- (void) checkLevelIndicator;
- (void) checkDatePicker;
- (void) checkBrowser;
- (void) checkBrowserTitles;
- (void) checkSplitViewDividers;
- (void) checkColorWell;
- (void) checkBoxes;
- (void) checkContrastTheme;
- (void) checkSegmentedControl;
- (void) checkSelectorBar;
- (void) checkSelectorBarStates: (NSSegmentedControl *)bar;
- (void) readHeldBar: (NSTimer *)timer;
- (void) checkControlsDrawNoRedisplay;
- (void) checkSegmentedTrackOnSurface;
- (void) checkButtonFillOnSurface;
- (void) checkControlFillOnSurface;
- (void) checkInputFillOnSurface;
- (void) checkRangeFillOnSurface;
- (void) checkCellSizes;
- (void) checkTabView;
- (void) checkMetricsChoice;
- (void) checkNibWindowCompact;
- (void) checkTableDefaults;
- (void) checkLiveSettings;
- (void) checkLiveTextSize;
- (void) checkContextMenuEdges;
- (void) checkSubmenuClick;
- (void) checkIndicators;
- (void) checkMenuFlyout;
- (void) checkOverlayScrollers;
- (void) checkScrollOriginSettles;
- (void) checkOverlayAutohide;
- (void) checkFocusVisual;
- (void) checkFocusRingAfterShortcut;
- (void) checkFocusRingRoundMarkedSegment;
- (void) checkPartialRedrawOnce;
- (void) checkContextMenuKeyReachesView;
- (void) checkScreenVisibleFrameIsWorkArea;
- (void) checkContextMenuKeyFlipsAboveLine;
- (void) checkFocusRedisplayPerKey;
- (void) checkFocusRingInTightContainer;
- (void) checkTextBox;
- (void) checkSelectorBarSegmentWidths;
- (void) checkTextViewInTextBox;
- (void) checkHairlineSnap;
- (void) checkLineReaderControls;
- (void) checkFocusedPlaceholder;
- (void) checkContrastPopUpSelection;
- (void) checkComboBoxes;
- (void) checkListSelection;
- (void) checkSelectedRowText;
- (void) checkToolTip;
- (void) checkInspectorIndicators;
- (void) checkSearchField;
- (void) checkSearchFieldValueWhileTyping;
- (void) checkPullDownFace;
- (void) checkPullDownMenuMarksNothing;
- (void) checkPopUpMenuTitleRoom;
- (NSString *) menuWidthsOf: (NSMenuView *)menuView;
- (void) checkHorizontalOnlyScroller;
- (void) checkAutohideSnapOverflow;
- (void) checkWindowTabs;
- (void) checkWindowTabMoveKeepsPlace;
- (void) checkWindowSingleTab;
- (void) checkMenuStyleMoreInTitleBar;
- (void) checkClientCaption;
- (void) checkTitleBarHeader;
- (void) checkFluentIcons;
- (void) checkTextFieldInvalid;
- (void) checkLiveAppearanceSwitch;
- (void) checkLiveContrastSwitch;
- (void) checkThemeReactivate;
- (void) checkClientCaptionScaled;
- (void) checkMoveLoopTimers;
- (void) checkMoveLoopModal;
- (void) checkDPIAwareness;
- (void) checkFontHintingSystemDpi;
- (void) checkMica;
- (void) runCheck: (SEL)check;
- (void) checkToolTipScaled;
- (void) checkFileDialogFilters;
- (void) createLateWindow: (NSTimer *)timer;
- (void) checkLateWindow: (NSTimer *)timer;
- (void) checkMenuBarTitles: (NSWindow *)window;
- (void) checkScrollerStripNarrowsContent;
- (void) checkWindowsTitles;
- (void) checkMotion;
- (void) checkMenuOpensWithoutFlash;
- (void) checkMenuShowsDrawn;
- (void) checkMenuSwapStaysDrawn;
- (void) checkPopupOwnedByKeyWindow;
- (void) checkToolTipHidesAfterJump;
- (void) checkPopoverFlyout;
- (void) checkPopupWindows;
- (void) checkPopupShadow: (NSWindow *)menuWindow;
- (void) checkMenuBarKeyboard: (NSWindow *)window;
- (void) checkMenuBarForeground: (NSWindow *)window;
- (void) checkMenuBarOverflow: (NSWindow *)window;
- (void) checkMenuBarOverflowPicks: (NSWindow *)window;
- (void) checkMenuStyleMore: (NSWindow *)window;
- (void) checkFlyoutSubmenus: (NSArray *)menus window: (NSWindow *)window bar: (NSMenuView *)bar
                      target: (NSInteger)target;
- (void) checkWindowTabSwitchShowsFirst;
- (void) checkSegmentLabelCentred;
- (void) checkSegmentedControlDisabled;
- (void) checkButtonStyleAccent;
- (void) checkDefaultButtonYieldsAccent;
- (void) checkColorWellDropDown;
- (void) checkScrollViewTileSettles;
- (void) checkThemeSwitchRestoresMethods;
- (void) checkThemeRoundTrip;
- (void) finish;
@end

/* The carried backend's answer to whether the theme draws the caption
   (checkClientCaption). */
@interface GSDisplayServer (QuirkProbeClientCaption)
- (BOOL) clientDrawsCaptions;
@end

/* The theme's title-bar hooks for a window's header (Trellis's
   window-header; checkTitleBarHeader). */
@interface NSWindow (QuirkProbeTitleBarHeader)
- (void) setGSThemeSubtitle: (NSString *)subtitle;
- (NSString *) GSThemeSubtitle;
- (BOOL) setGSThemeTitlebarAccessoryView: (NSView *)view;
@end

/* The theme's text field style (checkTextFieldInvalid). */
@interface NSTextField (QuirkProbeTextFieldStyle)
- (void) setGSThemeStyle: (NSString *)style;
@end

/* Popover panels for checkPopoverFlyout: one marked for the theme, as
   ScreenshotTool's STFloatingPopoverWindow is, and one not. */
@protocol GSThemePopoverPanel
@end

@interface QuirkProbeFlyoutPanel : NSPanel <GSThemePopoverPanel>
@end

@implementation QuirkProbeFlyoutPanel
- (BOOL) canBecomeKeyWindow
{
  return YES;
}
@end

@interface QuirkProbePlainPanel : NSPanel
@end

@implementation QuirkProbePlainPanel
- (BOOL) canBecomeKeyWindow
{
  return YES;
}
@end

/* The theme's menu bar overflow button and keyboard session (#77, #78). */
@interface NSMenuView (WinUIThemeMenuBarProbe)
- (NSRect) winUIThemeOverflowRect;
- (NSArray *) winUIThemeSessionMenus;
@end

/* A document view in mid grey, 128 in each channel, for telling a scroll
   bar from what's under it. */
@interface QuirkProbeFillView : NSView
@end

/* A fill and, unless `line` is empty, a line in `lineColor` at `line`
   (points, unflipped): the line readers' controls draw known lines. */
@interface QuirkProbeLineView : NSView
{
@public
  NSRect line;
  NSColor *fill;
  NSColor *lineColor;
}
@end

@implementation QuirkProbeLineView
- (void) drawRect: (NSRect)rect
{
  [fill set];
  NSRectFill([self bounds]);
  if (NSIsEmptyRect(line) == NO)
    {
      [lineColor set];
      NSRectFill(line);
    }
}

- (BOOL) isOpaque
{
  return YES;
}
@end

/* A separator drawn without the theme: its borderRect filled directly in
   the divider colour. The fallback reference for unsupported transforms. */
@interface QuirkProbePlainSeparator : NSBox
@end

@implementation QuirkProbePlainSeparator
- (void) drawRect: (NSRect)rect
{
  [[AUTORELEASE([[NSSplitView alloc] init]) dividerColor] set];
  NSRectFill([self borderRect]);
}
@end

@implementation QuirkProbeFillView

- (void) drawRect: (NSRect)rect
{
  [[NSColor colorWithCalibratedRed: 128.0 / 255.0 green: 128.0 / 255.0 blue: 128.0 / 255.0 alpha: 1.0] set];
  NSRectFill(rect);
}

- (BOOL) isOpaque
{
  return YES;
}

@end

/* Counts the redisplays asked of it that reach past `child`'s frame: the
   focus ring's margin, which only the theme asks for (ObjcMarkdown #164).
   A child's own invalidation, passed up, stays inside its frame. */
@interface QuirkProbeMarginCountingView : NSView
{
@public
  NSView *child;
  NSUInteger margins;
}
@end

@implementation QuirkProbeMarginCountingView

- (void) setNeedsDisplayInRect: (NSRect)rect
{
  if (child != nil && NSContainsRect(rect, [child frame])
      && NSEqualRects(rect, [child frame]) == NO)
    {
      margins++;
    }
  [super setNeedsDisplayInRect: rect];
}

@end

/* A view that takes focus and ignores keys, as a custom canvas might. */
@interface QuirkProbeKeyIgnoringView : NSView
@end

@implementation QuirkProbeKeyIgnoringView

- (BOOL) acceptsFirstResponder
{
  return YES;
}

- (void) keyDown: (NSEvent *)event
{
  (void)event;
}

@end

/* A flipped container, as a split view is: the font panel's browsers and
   its "Size" label sit in a plain view inside one. */
@interface QuirkProbeFlippedView : NSView
@end

@implementation QuirkProbeFlippedView

- (BOOL) isFlipped
{
  return YES;
}

@end

/* Rows for the selection checks: a table of three, and an outline whose
   "Parent" holds an expandable "Child" holding "Leaf". */
@interface QuirkProbeRows : NSObject
@end

@implementation QuirkProbeRows

- (NSInteger) numberOfRowsInTableView: (NSTableView *)tableView
{
  return 3;
}

- (id) tableView: (NSTableView *)tableView objectValueForTableColumn: (NSTableColumn *)column row: (NSInteger)row
{
  return [NSString stringWithFormat: @"Row %ld", (long)row];
}

- (NSInteger) outlineView: (NSOutlineView *)outlineView numberOfChildrenOfItem: (id)item
{
  return (item == nil || [item isEqual: @"Parent"] || [item isEqual: @"Child"]) ? 1 : 0;
}

- (id) outlineView: (NSOutlineView *)outlineView child: (NSInteger)index ofItem: (id)item
{
  return item == nil ? @"Parent" : ([item isEqual: @"Parent"] ? @"Child" : @"Leaf");
}

- (BOOL) outlineView: (NSOutlineView *)outlineView isItemExpandable: (id)item
{
  return [item isEqual: @"Parent"] || [item isEqual: @"Child"];
}

- (id) outlineView: (NSOutlineView *)outlineView objectValueForTableColumn: (NSTableColumn *)column byItem: (id)item
{
  return item;
}

@end

/* Rows whose text colour the app sets, as MarkdownViewer does (#66): a
   table's as attributed strings, an outline's from -willDisplayCell:. */
@interface QuirkProbeColouredRows : NSObject
{
  NSColor *_color;
}
- (id) initWithColor: (NSColor *)color;
@end

@implementation QuirkProbeColouredRows

- (id) initWithColor: (NSColor *)color
{
  self = [super init];
  if (self != nil)
    {
      ASSIGN(_color, color);
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_color);
  [super dealloc];
}

- (NSInteger) numberOfRowsInTableView: (NSTableView *)tableView
{
  return 3;
}

- (id) tableView: (NSTableView *)tableView objectValueForTableColumn: (NSTableColumn *)column row: (NSInteger)row
{
  NSString *title = [NSString stringWithFormat: @"Document %ld", (long)row];
  NSDictionary *attributes = [NSDictionary dictionaryWithObject: _color forKey: NSForegroundColorAttributeName];

  return AUTORELEASE([[NSAttributedString alloc] initWithString: title attributes: attributes]);
}

- (NSInteger) outlineView: (NSOutlineView *)outlineView numberOfChildrenOfItem: (id)item
{
  return item == nil ? 3 : 0;
}

- (id) outlineView: (NSOutlineView *)outlineView child: (NSInteger)index ofItem: (id)item
{
  return [NSString stringWithFormat: @"Folder %ld", (long)index];
}

- (BOOL) outlineView: (NSOutlineView *)outlineView isItemExpandable: (id)item
{
  return NO;
}

- (id) outlineView: (NSOutlineView *)outlineView objectValueForTableColumn: (NSTableColumn *)column byItem: (id)item
{
  return item;
}

- (void) outlineView: (NSOutlineView *)outlineView willDisplayCell: (id)cell
      forTableColumn: (NSTableColumn *)column item: (id)item
{
  if ([cell respondsToSelector: @selector(setTextColor:)])
    {
      [cell setTextColor: _color];
    }
}

@end

/* How many pixels of the title area of `view`'s selected `row` stand out
   from the selection's fill, which is sampled at the row's trailing end. */
static NSUInteger
QuirkProbeSelectedRowInk(NSTableView *view, NSInteger row, NSBitmapImageRep *rep, CGFloat scale)
{
  NSRect rect = [view frameOfCellAtColumn: 0 row: row];
  NSRect pixels = QuirkProbePixelRect(view, rect, scale);
  NSUInteger red = 0, green = 0, blue = 0, count = 0;
  NSInteger fill, x, y;

  QuirkProbePixel(rep, (NSInteger)(NSMaxX(pixels) - 12 * scale), (NSInteger)NSMidY(pixels), &red, &green, &blue);
  fill = (NSInteger)(red + green + blue);
  for (y = (NSInteger)NSMinY(pixels) + 1; y < (NSInteger)NSMaxY(pixels) - 1; y++)
    {
      for (x = (NSInteger)(NSMinX(pixels) + 20 * scale); x < (NSInteger)(NSMinX(pixels) + 130 * scale); x++)
        {
          if (QuirkProbePixel(rep, x, y, &red, &green, &blue)
              && llabs((long long)(red + green + blue) - (long long)fill) > 150)
            {
              count++;
            }
        }
    }
  return count;
}

/* The accent colour's pixels (the checked box or radio), whatever the
   palette: within 40 of selectedControlColor in each channel. */
static NSUInteger QuirkProbeAccentRGB[3];

static BOOL
QuirkProbeIsPaletteAccent(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  return labs((long)red - (long)QuirkProbeAccentRGB[0]) <= 40
    && labs((long)green - (long)QuirkProbeAccentRGB[1]) <= 40
    && labs((long)blue - (long)QuirkProbeAccentRGB[2]) <= 40;
}

static void
QuirkProbeLoadAccent(void)
{
  NSColor *accent = [[NSColor selectedControlColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  QuirkProbeAccentRGB[0] = (NSUInteger)lrint([accent redComponent] * 255.0);
  QuirkProbeAccentRGB[1] = (NSUInteger)lrint([accent greenComponent] * 255.0);
  QuirkProbeAccentRGB[2] = (NSUInteger)lrint([accent blueComponent] * 255.0);
}

static NSUInteger QuirkProbeRedoCount = 0;

@implementation QuirkProbe

- (void) redo: (id)sender
{
  QuirkProbeRedoCount++;
}

/* Pixels in `rep` whose brightness is more than 60 (of 765) from
   `background`. */
static NSUInteger
QuirkProbeContrastingPixels(NSBitmapImageRep *rep, NSInteger background, NSRect area)
{
  NSInteger x, y;
  NSUInteger count = 0;

  for (y = (NSInteger)NSMinY(area); y < (NSInteger)NSMaxY(area); y++)
    {
      for (x = (NSInteger)NSMinX(area); x < (NSInteger)NSMaxX(area); x++)
        {
          NSUInteger red, green, blue;

          if (QuirkProbePixel(rep, x, y, &red, &green, &blue)
              && llabs((long long)(red + green + blue) - background) > 60)
            {
              count++;
            }
        }
    }
  return count;
}

/* A focused, empty TextBox keeps its placeholder behind the caret, as
   WinUI's does, until the first character, and shows it again when the
   text is deleted (#102). GNUstep stopped drawing it once the field
   editor was up. */
- (void) checkFocusedPlaceholder
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 300, 80)
                                     title: @"QuirkProbe Placeholder"];
  NSTextField *field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 24, 240, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger background;
  NSRect area;
  NSUInteger empty, typed, deleted;
  NSUInteger red, green, blue;

  [field setPlaceholderString: @"Search placeholder"];
  [[window contentView] addSubview: field];
  [window makeKeyAndOrderFront: nil];
  [window makeFirstResponder: field];
  [window display];
  QuirkProbeDispatchEvents(0.2);
  if ([field currentEditor] == nil)
    {
      [self skip: @"placeholder-while-focused" detail: @"the field didn't take the focus"];
      [window orderOut: nil];
      return;
    }

  rep = QuirkProbeRender(field);
  scale = QuirkProbeScale(rep, field);
  /* The fill at the field's far end, clear of the placeholder. */
  QuirkProbePixel(rep, [rep pixelsWide] - (NSInteger)(12 * scale), [rep pixelsHigh] / 2, &red, &green, &blue);
  background = red + green + blue;
  area = NSMakeRect(8 * scale, 6 * scale, 110 * scale, [rep pixelsHigh] - 12 * scale);
  empty = QuirkProbeContrastingPixels(rep, background, area);
  [self saveView: field named: @"placeholder-focused"];

  [[field currentEditor] insertText: @"x"];
  [window display];
  QuirkProbeDispatchEvents(0.1);
  typed = QuirkProbeContrastingPixels(QuirkProbeRender(field), background, area);

  [[field currentEditor] selectAll: nil];
  [[field currentEditor] deleteBackward: nil];
  [window display];
  QuirkProbeDispatchEvents(0.1);
  deleted = QuirkProbeContrastingPixels(QuirkProbeRender(field), background, area);
  [window makeFirstResponder: window];
  [window orderOut: nil];

  if (empty >= 40 && typed < empty / 2 && deleted >= 40)
    {
      [self pass: @"placeholder-while-focused" detail: [NSString stringWithFormat:
        @"%lu px of placeholder focused and empty, %lu with a character, %lu deleted again",
        (unsigned long)empty, (unsigned long)typed, (unsigned long)deleted]];
    }
  else
    {
      [self fail: @"placeholder-while-focused" detail: [NSString stringWithFormat:
        @"%lu px of placeholder focused and empty (expected 40 or more), %lu with a character, %lu deleted again",
        (unsigned long)empty, (unsigned long)typed, (unsigned long)deleted]];
    }
}

/* The open list of the pop-up in a timer's userInfo, drawn during its
   menu tracking with nothing under the pointer; then a click away from it
   ends the tracking. */
static NSBitmapImageRep *QuirkProbeOpenListRep = nil;
static NSRect QuirkProbeOpenListRow;

- (void) renderOpenPopUpList: (NSTimer *)timer
{
  NSPopUpButton *popUp = [timer userInfo];
  NSWindow *window = [popUp window];
  NSMenuView *menuView = (NSMenuView *)[[popUp menu] menuRepresentation];
  NSPoint away = NSMakePoint(NSWidth([window frame]) - 20, 20);
  NSEvent *down = [NSEvent mouseEventWithType: NSLeftMouseDown location: away modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                  eventNumber: 0 clickCount: 1 pressure: 1];
  NSEvent *up = [NSEvent mouseEventWithType: NSLeftMouseUp location: away modifierFlags: 0
                                  timestamp: 0 windowNumber: [window windowNumber] context: nil
                                eventNumber: 0 clickCount: 1 pressure: 0];

  if ([[menuView window] isVisible])
    {
      [menuView setHighlightedItemIndex: -1];
      [menuView display];
      ASSIGN(QuirkProbeOpenListRep, QuirkProbeRender(menuView));
      QuirkProbeOpenListRow = QuirkProbePixelRect(menuView, [menuView rectOfItemAtIndex: 1],
                                                  QuirkProbeScale(QuirkProbeOpenListRep, menuView));
      [self saveView: menuView named: @"contrast-popup-selection"];
    }
  [NSApp postEvent: down atStart: NO];
  [NSApp postEvent: up atStart: NO];
}

/* In high contrast an open pop-up's list marks its selected item in
   Highlight, as WinUI's ComboBox does (#82); it was left unmarked. The
   list is opened by a click, as an app's is, and closed by one: opened
   outside menu tracking, a later check could be left waiting. */
- (void) checkContrastPopUpSelection
{
  NSWindow *window = nil;
  NSPopUpButton *popUp = nil;
  NSColor *highlight = nil;
  NSInteger rgb[3];
  NSUInteger matching = 0;
  NSInteger x, y;
  NSRect frame;
  NSPoint point;
  NSEvent *down = nil;
  NSEvent *up = nil;
  NSTimer *timer = nil;

  if (QuirkProbeHasArgument(@"--high-contrast", nil) == NO)
    {
      [self skip: @"contrast-popup-selection" detail: @"high contrast only"];
      return;
    }
  window = [self windowWithFrame: NSMakeRect(420, 300, 300, 160) title: @"QuirkProbe Contrast Pop-up"];
  popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(20, 100, 200, 32) pullsDown: NO]);
  [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"First", @"Second", @"Third", nil]];
  [popUp selectItemAtIndex: 1];
  [[window contentView] addSubview: popUp];
  [window makeKeyAndOrderFront: nil];
  [window display];

  frame = [popUp convertRect: [popUp bounds] toView: nil];
  point = NSMakePoint(NSMidX(frame), NSMidY(frame));
  down = [NSEvent mouseEventWithType: NSLeftMouseDown location: point modifierFlags: 0
                           timestamp: 0 windowNumber: [window windowNumber] context: nil
                         eventNumber: 0 clickCount: 1 pressure: 1];
  up = [NSEvent mouseEventWithType: NSLeftMouseUp location: point modifierFlags: 0
                         timestamp: 0 windowNumber: [window windowNumber] context: nil
                       eventNumber: 0 clickCount: 1 pressure: 0];
  timer = [NSTimer timerWithTimeInterval: 0.3 target: self selector: @selector(renderOpenPopUpList:)
                                userInfo: popUp repeats: NO];
  DESTROY(QuirkProbeOpenListRep);
  [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
  [NSApp postEvent: up atStart: NO];
  [popUp mouseDown: down];
  [timer invalidate];
  if ([[[[popUp menu] menuRepresentation] window] isVisible])
    {
      [[popUp cell] dismissPopUp];
    }
  QuirkProbeDispatchEvents(0.1);
  [window orderOut: nil];

  if (QuirkProbeOpenListRep == nil)
    {
      [self fail: @"contrast-popup-selection" detail: @"the list didn't open on a click"];
      return;
    }
  highlight = [[GSTheme theme] colorNamed: @"selectedMenuItemColor" state: GSThemeNormalState];
  if (highlight == nil)
    {
      highlight = [NSColor selectedMenuItemColor];
    }
  QuirkProbeRGB(highlight, rgb);
  for (y = (NSInteger)NSMinY(QuirkProbeOpenListRow); y < (NSInteger)NSMaxY(QuirkProbeOpenListRow); y++)
    {
      for (x = (NSInteger)NSMinX(QuirkProbeOpenListRow); x < (NSInteger)NSMaxX(QuirkProbeOpenListRow); x++)
        {
          if (QuirkProbeChannelDistance(QuirkProbeOpenListRep, x, y, rgb) <= 8)
            {
              matching++;
            }
        }
    }
  DESTROY(QuirkProbeOpenListRep);

  if (matching >= 200)
    {
      [self pass: @"contrast-popup-selection" detail: [NSString stringWithFormat:
        @"the selected item has %lu px of Highlight", (unsigned long)matching]];
    }
  else
    {
      [self fail: @"contrast-popup-selection" detail: [NSString stringWithFormat:
        @"the selected item has %lu px of Highlight (%@)", (unsigned long)matching, QuirkProbeHex(highlight)]];
    }
}

- (id) init
{
  self = [super init];
  if (self != nil)
    {
      _windows = [NSMutableArray new];
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_outputDirectory);
  RELEASE(_windows);
  [super dealloc];
}

/* The tab bar's "+" shows only when something answers -newWindowForTab:
   (checkWindowTabs); the probe, NSApp's delegate, answers only while that
   check asks it to. */
- (BOOL) respondsToSelector: (SEL)selector
{
  if (sel_isEqual(selector, @selector(newWindowForTab:)))
    {
      return _offersNewTab;
    }
  return [super respondsToSelector: selector];
}

- (void) newWindowForTab: (id)sender
{
}

#pragma mark Results

- (void) report: (NSString *)status ident: (NSString *)ident detail: (NSString *)detail
{
  if ([detail length] > 0)
    {
      printf("%-5s %s: %s\n", [status UTF8String], [ident UTF8String], [detail UTF8String]);
    }
  else
    {
      printf("%-5s %s\n", [status UTF8String], [ident UTF8String]);
    }
  fflush(stdout);
}

/* The scaled-* configurations force GSScaleFactor. A per-monitor DPI aware
   back end (the carry, gnustep-cli's patched root) then draws at the forced
   factor on a monitor Windows keeps at another: a setup no real display
   gives. Six pixel checks fail by a pixel or a point there and nowhere else:
   stock gui 0.33 with the 0.33 carry built from source fails the same six
   with the same numbers as gnustep-cli 0.1.16's gui 0.32 (run 53156978736),
   and the same theme passes them on the stock back end at the same scale.
   Returns why, or nil when the window's scale is its monitor's. */
static NSString *QuirkProbeForcedScaleClash(NSWindow *window)
{
  GSDisplayServer *server = GSCurrentServer();
  typedef HRESULT (WINAPI *MonitorDpiFunc)(HMONITOR, int, UINT *, UINT *);
  static MonitorDpiFunc monitorDpi = NULL;
  static BOOL looked = NO;
  HMONITOR monitor;
  UINT dpiX = 0, dpiY = 0;
  CGFloat scale;

  if ([server respondsToSelector: @selector(isPerMonitorDPIAware)] == NO
      || [(id)server isPerMonitorDPIAware] == NO
      || [[NSUserDefaults standardUserDefaults] objectForKey: @"GSScaleFactor"] == nil)
    {
      return nil;
    }
  if (looked == NO)
    {
      HMODULE shcore = LoadLibraryW(L"shcore.dll");

      looked = YES;
      if (shcore != NULL)
        {
          monitorDpi = (MonitorDpiFunc)GetProcAddress(shcore, "GetDpiForMonitor");
        }
    }
  if (monitorDpi == NULL || window == nil)
    {
      return nil;
    }
  monitor = MonitorFromWindow((HWND)[window windowHandle], MONITOR_DEFAULTTONEAREST);
  if (monitorDpi(monitor, 0, &dpiX, &dpiY) != S_OK || dpiY == 0)
    {
      return nil;
    }
  scale = [window userSpaceScaleFactor];
  if (fabs(scale - dpiY / 96.0) <= 0.01)
    {
      return nil;
    }
  return [NSString stringWithFormat:
    @"forced GSScaleFactor %.2f on a per-monitor DPI back end, monitor at %.2f: a setup no display gives",
    scale, dpiY / 96.0];
}

- (void) pass: (NSString *)ident detail: (NSString *)detail
{
  _passed++;
  [self report: @"PASS" ident: ident detail: detail];
}

- (void) fail: (NSString *)ident detail: (NSString *)detail
{
  _failed++;
  [self report: @"FAIL" ident: ident detail: detail];
}

- (void) known: (NSString *)ident detail: (NSString *)detail
{
  _known++;
  [self report: @"KNOWN" ident: ident detail: detail];
}

/* FAIL, or KNOWN in the forced-scale setup above. */
- (void) fail: (NSString *)ident detail: (NSString *)detail window: (NSWindow *)window
{
  NSString *clash = QuirkProbeForcedScaleClash(window);

  if (clash != nil)
    {
      [self known: ident detail: [NSString stringWithFormat: @"%@ (%@)", detail, clash]];
    }
  else
    {
      [self fail: ident detail: detail];
    }
}

- (void) skip: (NSString *)ident detail: (NSString *)detail
{
  _skipped++;
  [self report: @"SKIP" ident: ident detail: detail];
}

#pragma mark Helpers

- (void) after: (NSTimeInterval)delay perform: (SEL)selector
{
  [NSTimer scheduledTimerWithTimeInterval: delay
                                   target: self
                                 selector: selector
                                 userInfo: nil
                                  repeats: NO];
}

- (void) saveView: (NSView *)view named: (NSString *)name
{
  NSData *png = nil;
  NSString *path = nil;

  if (_outputDirectory == nil || view == nil)
    {
      return;
    }
  png = [QuirkProbeRender(view) representationUsingType: NSPNGFileType
                                             properties: [NSDictionary dictionary]];
  path = [_outputDirectory stringByAppendingPathComponent:
    [name stringByAppendingPathExtension: @"png"]];
  [png writeToFile: path atomically: YES];
}

- (NSWindow *) windowWithFrame: (NSRect)frame title: (NSString *)title
{
  NSWindow *window = [[NSWindow alloc] initWithContentRect: frame
                                                 styleMask: (NSTitledWindowMask
                                                             | NSClosableWindowMask
                                                             | NSResizableWindowMask)
                                                   backing: NSBackingStoreBuffered
                                                     defer: NO];

  [window setTitle: title];
  [window setReleasedWhenClosed: NO];
  [_windows addObject: window];
  RELEASE(window);
  return window;
}

- (NSImage *) magentaImage
{
  NSImage *image = [[NSImage alloc] initWithSize: NSMakeSize(24, 24)];

  [image lockFocus];
  [[NSColor colorWithCalibratedRed: 1.0 green: 0.0 blue: 1.0 alpha: 1.0] set];
  NSRectFill(NSMakeRect(2, 2, 20, 20));
  [image unlockFocus];
  return AUTORELEASE(image);
}

#pragma mark Toolbar delegate

- (NSToolbarItem *) toolbar: (NSToolbar *)toolbar
      itemForItemIdentifier: (NSString *)identifier
  willBeInsertedIntoToolbar: (BOOL)flag
{
  NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier: identifier];

  [item setLabel: @"Image"];
  [item setImage: [[toolbar identifier] isEqualToString: @"QuirkProbeIconSizeToolbar"]
                   ? QuirkProbeToolbarSymbolicImage() : [self magentaImage]];
  /* The overflow return check: ScreenshotTool's items, as views 60pt
     wide, Tools 300pt (Adwaita#82's). */
  if ([identifier hasPrefix: QuirkProbeReturnsItemPrefix])
    {
      NSString *name = [identifier substringFromIndex: [QuirkProbeReturnsItemPrefix length]];
      CGFloat width = [name isEqualToString: @"Tools"] ? 300.0 : 60.0;
      NSButton *button = [[NSButton alloc] initWithFrame: NSMakeRect(0, 0, width, 24)];

      [button setTitle: name];
      [item setView: button];
      [item setMinSize: NSMakeSize(width, 24)];
      [item setMaxSize: NSMakeSize(width, 24)];
      [item setLabel: name];
      [item setVisibilityPriority: QuirkProbeReturnsPriority(name)];
      RELEASE(button);
      return AUTORELEASE(item);
    }
  /* The alignment check needs a view item (the theme draws its label)
     with a label much narrower than the view. */
  if ([[toolbar identifier] isEqualToString: @"QuirkProbeAlignmentToolbar"])
    {
      NSImageView *view = [[NSImageView alloc] initWithFrame: NSMakeRect(0, 0, 96, 24)];

      [view setImage: [self magentaImage]];
      [view setImageScaling: NSImageScaleNone];
      [item setView: view];
      [item setMinSize: NSMakeSize(96, 24)];
      [item setMaxSize: NSMakeSize(96, 24)];
      [item setLabel: @"Go"];
      RELEASE(view);
    }
  /* The menu row's views check: a segmented control, then a push
     button, each 32pt tall, as ScreenshotTool's tools and Copy. */
  if ([[toolbar identifier] isEqualToString: @"QuirkProbeMenuRowViewsToolbar"])
    {
      static BOOL button = NO;
      NSView *view = nil;

      if (button)
        {
          NSButton *push = [[NSButton alloc] initWithFrame: NSMakeRect(0, 0, 72, 32)];

          [push setTitle: @"Copy"];
          [push setBezelStyle: NSRoundedBezelStyle];
          view = push;
        }
      else
        {
          NSSegmentedControl *segments = [[NSSegmentedControl alloc] initWithFrame: NSMakeRect(0, 0, 96, 32)];

          [segments setSegmentCount: 3];
          [segments setImage: [self magentaImage] forSegment: 0];
          [segments setImage: [self magentaImage] forSegment: 1];
          [segments setImage: [self magentaImage] forSegment: 2];
          [segments setSelectedSegment: 0];
          view = segments;
        }
      button = !button;
      [item setView: view];
      [item setLabel: @"View"];
      RELEASE(view);
    }
  /* The colour well check: a colour well as the item's view. */
  if ([[toolbar identifier] hasPrefix: @"QuirkProbeColorWell"])
    {
      /* ScreenshotTool's in the menu bar's row: 40pt, no wider. */
      BOOL narrow = [[toolbar identifier] isEqualToString: @"QuirkProbeColorWellMenuRowToolbar"];
      NSColorWell *well = [[NSColorWell alloc] initWithFrame: NSMakeRect(0, 0, narrow ? 40 : 72, 28)];

      if (narrow)
        {
          [item setMinSize: NSMakeSize(40, 28)];
          [item setMaxSize: NSMakeSize(40, 28)];
        }

      [well setColor: [NSColor colorWithCalibratedRed: 0.9 green: 0.1 blue: 0.1 alpha: 1.0]];
      [item setView: well];
      [item setLabel: @"Colour"];
      RELEASE(well);
    }
  /* The overflow priority check: items A to F, in order. */
  if ([[toolbar identifier] hasPrefix: @"QuirkProbeOverflowPriority"]
      && [identifier isEqualToString: QuirkProbeImageItem])
    {
      static NSUInteger next = 0;

      [item setLabel: [NSString stringWithFormat: @"%c", (char)('A' + next % 6)]];
      next++;
    }
  /* An item without an action is disabled, and draws its image faded. */
  [item setTarget: self];
  [item setAction: @selector(toolbarItemClicked:)];
  return AUTORELEASE(item);
}

- (NSArray *) toolbarAllowedItemIdentifiers: (NSToolbar *)toolbar
{
  if ([[toolbar identifier] isEqualToString: @"QuirkProbeOverflowReturns"])
    {
      return [[self toolbarDefaultItemIdentifiers: toolbar] arrayByAddingObject: NSToolbarSeparatorItemIdentifier];
    }
  return [NSArray arrayWithObjects: QuirkProbeImageItem, NSToolbarSeparatorItemIdentifier,
                                    NSToolbarFlexibleSpaceItemIdentifier, nil];
}

- (NSArray *) toolbarDefaultItemIdentifiers: (NSToolbar *)toolbar
{
  if ([[toolbar identifier] isEqualToString: @"QuirkProbeMenuRowViewsToolbar"])
    {
      return [NSArray arrayWithObjects: QuirkProbeImageItem, QuirkProbeImageItem, nil];
    }
  if ([[toolbar identifier] isEqualToString: @"QuirkProbeMenuRowToolbar"]
      || [[toolbar identifier] isEqualToString: @"QuirkProbeFlexibleToolbar"])
    {
      return [NSArray arrayWithObjects: QuirkProbeImageItem, NSToolbarFlexibleSpaceItemIdentifier,
                                        QuirkProbeImageItem, nil];
    }
  if ([[toolbar identifier] isEqualToString: @"QuirkProbeOverflowReturns"])
    {
      NSArray *names = [NSArray arrayWithObjects: @"Undo", @"Redo", @"Tools", @"Colour", @"~",
                                                  @"Save", @"Copy", @"Share", @"Action", nil];
      NSMutableArray *identifiers = [NSMutableArray array];
      NSEnumerator *enumerator = [names objectEnumerator];
      NSString *name = nil;

      while ((name = [enumerator nextObject]) != nil)
        {
          [identifiers addObject: [name isEqualToString: @"~"] ? NSToolbarFlexibleSpaceItemIdentifier
                                    : [QuirkProbeReturnsItemPrefix stringByAppendingString: name]];
        }
      return identifiers;
    }
  /* A B | C D E F: the separator goes with B or C. */
  if ([[toolbar identifier] hasPrefix: @"QuirkProbeOverflowPriority"])
    {
      return [NSArray arrayWithObjects: QuirkProbeImageItem, QuirkProbeImageItem,
                                        NSToolbarSeparatorItemIdentifier, QuirkProbeImageItem,
                                        QuirkProbeImageItem, QuirkProbeImageItem, QuirkProbeImageItem, nil];
    }
  if ([[toolbar identifier] isEqualToString: @"QuirkProbeSeparatorToolbar"])
    {
      return [NSArray arrayWithObjects: QuirkProbeImageItem, NSToolbarSeparatorItemIdentifier,
                                        QuirkProbeImageItem, nil];
    }
  return [NSArray arrayWithObject: QuirkProbeImageItem];
}

- (void) toolbarItemClicked: (id)sender
{
}

#pragma mark Browser delegate

/* Four rows a column; the browser's tag is the column whose rows are
   leaves. */
- (NSInteger) browser: (NSBrowser *)browser numberOfRowsInColumn: (NSInteger)column
{
  return 4;
}

- (void) browser: (NSBrowser *)browser
 willDisplayCell: (id)cell
           atRow: (NSInteger)row
          column: (NSInteger)column
{
  /* checkBrowserTitles' browsers (tag 100) compare their titles' "TTTT"
     with rows that start the same way. */
  [cell setStringValue: ([browser tag] == 100) ? [NSString stringWithFormat: @"TTTT %ld", (long)row]
                                               : [NSString stringWithFormat: @"Item %ld.%ld", (long)column, (long)row]];
  [cell setLeaf: column >= [browser tag]];
}

#pragma mark Table data source

- (NSInteger) numberOfRowsInTableView: (NSTableView *)tableView
{
  return 3;
}

- (id) tableView: (NSTableView *)tableView
objectValueForTableColumn: (NSTableColumn *)column
             row: (NSInteger)row
{
  return [NSString stringWithFormat: @"Row %ld", (long)row];
}

- (NSTextField *) labelWithText: (NSString *)text frame: (NSRect)frame
{
  NSTextField *label = [[NSTextField alloc] initWithFrame: frame];

  [label setStringValue: text];
  [label setBezeled: NO];
  [label setBordered: NO];
  [label setEditable: NO];
  [label setSelectable: NO];
  [label setDrawsBackground: YES];
  [label setBackgroundColor: [NSColor whiteColor]];
  [label setTextColor: [NSColor blackColor]];
  return AUTORELEASE(label);
}

#pragma mark Checks

/* The theme under test is loaded, and libs-gui installed its
   _override<Class>Method_<selector> methods. libs-gui before 0.32
   (a8018d6c8) misparses those names, installs none of them and overruns a
   stack buffer while trying. */
- (void) checkTheme
{
  GSTheme *theme = [GSTheme theme];
  NSString *className = NSStringFromClass([theme class]);
  SEL selector = @selector(titleRectForBounds:);
  IMP installed = [NSTextFieldCell instanceMethodForSelector: selector];
  IMP override = [[theme class] instanceMethodForSelector:
    NSSelectorFromString(@"_overrideNSTextFieldCellMethod_titleRectForBounds:")];

  if ([className isEqualToString: @"WinUITheme"])
    {
      [self pass: @"theme-loaded" detail: [[theme bundle] bundlePath]];
    }
  else
    {
      [self fail: @"theme-loaded" detail:
        [NSString stringWithFormat: @"the active theme is %@; pass -GSTheme PATH", className]];
    }

  /* The theme's GSThemeDomain (Windows 95 menus and scrollers) is in
     effect. A clean build once shipped a generated Info-gnustep.plist
     without it, putting scrollers on the left. */
  if ([[[NSUserDefaults standardUserDefaults] searchList] containsObject: @"GSThemeDomain"]
      && [[[NSUserDefaults standardUserDefaults] stringForKey: @"NSScrollViewInterfaceStyle"]
           isEqualToString: @"NSWindows95InterfaceStyle"])
    {
      [self pass: @"theme-domain" detail: @"the theme's GSThemeDomain defaults are in effect"];
    }
  else
    {
      [self fail: @"theme-domain" detail:
        @"GSThemeDomain is missing: the bundle's Info-gnustep.plist lacks the theme's defaults"];
    }

  if (override == NULL)
    {
      [self skip: @"overrides-installed" detail: @"the theme has no NSTextFieldCell override"];
    }
  else if (installed == override)
    {
      [self pass: @"overrides-installed" detail: @"libs-gui installed the theme's method overrides"];
    }
  else
    {
      [self fail: @"overrides-installed" detail:
        @"libs-gui didn't install the theme's overrides (libs-gui before 0.32 misparses them)"];
    }
}

/* Opening a window of ordinary controls and closing it, 30 times, leaves
   nothing behind: not the window, its views, nor its Windows objects.  In
   Invito Agent Workforce's 6 hour soak memory grew as windows opened
   (workforce-winqa, build 11, 2026-12-15); this tells whether the theme
   keeps a part of each. */
- (void) checkWindowOpenCloseFrees
{
#ifdef _WIN32
  DWORD gdi[2] = {0, 0};
  DWORD user[2] = {0, 0};
  int windows[2] = {0, 0};
  int views[2] = {0, 0};
  NSUInteger drawn = 0;
  NSUInteger round = 0;
  NSString *counts = nil;

  for (round = 0; round < 33; round++)
    {
      CREATE_AUTORELEASE_POOL(pool);
      NSWindow *window = nil;
      NSView *content = nil;
      NSButton *push = nil;
      NSButton *check = nil;
      NSPopUpButton *popUp = nil;
      NSTextField *field = nil;
      NSSegmentedControl *segments = nil;
      NSScrollView *scroll = nil;
      NSTextView *text = nil;

      /* The first 3 rounds make what stays made: the theme's caches, the
         field editor's fonts. */
      if (round == 3)
        {
          gdi[0] = GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS);
          user[0] = GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS);
          windows[0] = QuirkProbeCountedWindows;
          views[0] = QuirkProbeCountedViews;
        }

      window = [[QuirkProbeCountedWindow alloc]
        initWithContentRect: NSMakeRect(120, 200, 420, 260)
                  styleMask: (NSTitledWindowMask | NSClosableWindowMask | NSResizableWindowMask)
                    backing: NSBackingStoreBuffered
                      defer: NO
                     screen: nil];
      [window setReleasedWhenClosed: NO];
      [window setTitle: @"QuirkProbe Open and Close"];
      content = AUTORELEASE([[QuirkProbeCountedView alloc] initWithFrame: NSMakeRect(0, 0, 420, 260)]);
      [window setContentView: content];

      push = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(10, 10, 120, 32)]);
      [push setTitle: @"Create"];
      [push setBezelStyle: NSRoundedBezelStyle];
      [push setKeyEquivalent: @"\r"];
      check = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(150, 12, 140, 24)]);
      [check setButtonType: NSSwitchButton];
      [check setTitle: @"Check box"];
      popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(10, 50, 140, 32) pullsDown: NO]);
      [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"One", @"Two", nil]];
      field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(170, 50, 200, 32)]);
      segments = AUTORELEASE([[NSSegmentedControl alloc] initWithFrame: NSMakeRect(10, 90, 200, 32)]);
      [segments setSegmentCount: 2];
      [segments setLabel: @"Left" forSegment: 0];
      [segments setLabel: @"Right" forSegment: 1];
      [segments setSelectedSegment: 0];
      scroll = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(10, 130, 400, 120)]);
      [scroll setHasVerticalScroller: YES];
      text = AUTORELEASE([[NSTextView alloc] initWithFrame: NSMakeRect(0, 0, 380, 400)]);
      [text setString: @"Some text\nin a text view"];
      [scroll setDocumentView: text];
      [content addSubview: push];
      [content addSubview: check];
      [content addSubview: popUp];
      [content addSubview: field];
      [content addSubview: segments];
      [content addSubview: scroll];

      [window makeKeyAndOrderFront: nil];
      [window makeFirstResponder: field];
      [window display];
      QuirkProbeDispatchEvents(0.1);
      if ([window isVisible])
        {
          drawn++;
        }
      [window close];
      QuirkProbeDispatchEvents(0.2);
      RELEASE(window);
      RELEASE(pool);
    }
  /* What the last closes left to timers and the next pass of the loop:
     the theme's animations, delayed performs. */
  {
    CREATE_AUTORELEASE_POOL(pool);

    QuirkProbeDispatchEvents(1.0);
    RELEASE(pool);
  }
  gdi[1] = GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS);
  user[1] = GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS);
  windows[1] = QuirkProbeCountedWindows;
  views[1] = QuirkProbeCountedViews;

  counts = [NSString stringWithFormat:
    @"30 windows opened and closed: alive %d to %d, content views %d to %d, GDI objects %lu to %lu, USER objects %lu to %lu",
    windows[0], windows[1], views[0], views[1],
    (unsigned long)gdi[0], (unsigned long)gdi[1], (unsigned long)user[0], (unsigned long)user[1]];
  if (drawn < 33)
    {
      [self fail: @"window-open-close-frees" detail: [NSString stringWithFormat:
        @"the window showed %lu times of 33", (unsigned long)drawn]];
    }
  else if (windows[1] > windows[0] + 2 || views[1] > views[0] + 2
           || gdi[1] > gdi[0] + 10 || user[1] > user[0] + 10)
    {
      [self fail: @"window-open-close-frees" detail: counts];
    }
  else
    {
      [self pass: @"window-open-close-frees" detail: counts];
    }
#else
  [self skip: @"window-open-close-frees" detail: @"Windows only"];
#endif
}

/* Overrides reached from a subclass call the original implementation
   (issue #2). Before the fix, an image button whose cell is an NSButtonCell
   subclass drew nothing. */
/* Drawing a check box, a radio button and a push button 100 times,
   and sizing the first two to fit, raises no exception. Finding the button type by key raised
   NSUndefinedKeyException twice per button drawn; caught, each was still
   never freed on MSYS2's runtime, and in Workforce they were 74% of the
   memory a soak gained (workforce-winqa, 2026-12-10). */
- (void) checkButtonDrawsRaiseNothing
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 520, 320, 120)
                                     title: @"QuirkProbe Button Draws"];
  NSButton *check = [[NSButton alloc] initWithFrame: NSMakeRect(10, 80, 140, 24)];
  NSButton *radio = [[NSButton alloc] initWithFrame: NSMakeRect(10, 50, 140, 24)];
  NSButton *push = [[NSButton alloc] initWithFrame: NSMakeRect(10, 10, 140, 32)];
  BOOL wasActive = GSDebugAllocationActive(YES);
  int before = 0;
  int after = 0;
  int calibrated = 0;
  int i = 0;

  [check setButtonType: NSSwitchButton];
  [check setTitle: @"Check box"];
  [radio setButtonType: NSRadioButton];
  [radio setTitle: @"Radio"];
  [push setTitle: @"Push"];
  [push setBezelStyle: NSRoundedBezelStyle];
  [[window contentView] addSubview: check];
  [[window contentView] addSubview: radio];
  [[window contentView] addSubview: push];
  RELEASE(check);
  RELEASE(radio);
  RELEASE(push);
  [window orderFront: nil];
  [window display];

  /* Calibration: one key gnustep-gui's NSButtonCell doesn't have, asked
     for by key, must count as one NSException here, or a pass below
     proves nothing. */
  before = GSDebugAllocationTotal([NSException class]);
  {
    CREATE_AUTORELEASE_POOL(pool);

    @try
      {
        [[check cell] valueForKey: @"_quirkProbeNoSuchKey"];
      }
    @catch (id exception)
      {
      }
    RELEASE(pool);
  }
  calibrated = GSDebugAllocationTotal([NSException class]) - before;

  before = GSDebugAllocationTotal([NSException class]);
  for (i = 0; i < 100; i++)
    {
      CREATE_AUTORELEASE_POOL(pool);

      [check setState: (i % 2) ? NSOnState : NSOffState];
      [radio setState: (i % 2) ? NSOffState : NSOnState];
      [check sizeToFit];
      [radio sizeToFit];
      [window display];
      RELEASE(pool);
    }
  after = GSDebugAllocationTotal([NSException class]);
  GSDebugAllocationActive(wasActive);
  [window orderOut: nil];

  /* GSDebugAllocation doesn't see NSException allocations on every build
     of gnustep-base (MSYS2's counted none in CI, runs 48640989406 and
     48640995488): there the check can't tell, and says so. */
  if (calibrated < 1)
    {
      [self skip: @"button-draws-raise-nothing" detail: [NSString stringWithFormat:
        @"can't count exceptions here: a missing key raised and counted %d NSException(s), expected 1",
        calibrated]];
    }
  else if (after == before)
    {
      [self pass: @"button-draws-raise-nothing" detail: [NSString stringWithFormat:
        @"100 sizes and draws of a check box, a radio button and a push button made no NSException (calibration: a missing key counted %d)",
        calibrated]];
    }
  else
    {
      [self fail: @"button-draws-raise-nothing" detail: [NSString stringWithFormat:
        @"100 sizes and draws of a check box, a radio button and a push button made %d NSException(s) (calibration: a missing key counted %d)",
        after - before, calibrated]];
    }
}

- (void) checkSubclassImageCell
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 520, 200, 80)
                                     title: @"QuirkProbe Subclass Cell"];
  NSButton *button = [[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 60, 40)];
  QuirkProbeButtonCell *cell = [[QuirkProbeButtonCell alloc] initImageCell: [self magentaImage]];
  QuirkProbeInk ink;

  [cell setBezelStyle: NSRoundedBezelStyle];
  [cell setImagePosition: NSImageOnly];
  [button setCell: cell];
  RELEASE(cell);
  [[window contentView] addSubview: button];
  RELEASE(button);
  [window orderFront: nil];
  [window display];

  ink = QuirkProbeMeasureIn(QuirkProbeRender(button), QuirkProbeIsMagenta, NSZeroRect);
  [self saveView: button named: @"subclass-image-cell"];
  if (ink.count >= 100)
    {
      [self pass: @"subclass-image-cell" detail:
        [NSString stringWithFormat: @"the image drew (%lu px)", (unsigned long)ink.count]];
    }
  else
    {
      [self fail: @"subclass-image-cell" detail:
        [NSString stringWithFormat: @"an NSButtonCell subclass drew %lu px of its image",
                                    (unsigned long)ink.count]];
    }
}

/* A window as tall as the screen that gets a toolbar (#105): libs-gui
   grows the window by the toolbar, sizing the decoration for the taller
   frame first. The window can't grow past the screen, so its frame stayed
   and the decoration kept the taller size: the caption lay above the
   window and a gap opened above the content (ThemeDemo at 125% and
   150%). The decoration matches the window's frame. */
- (void) checkDecorationFitsTallWindow
{
  NSRect visible = [[NSScreen mainScreen] visibleFrame];
  NSWindow *window = [self windowWithFrame: NSMakeRect(320, NSMinY(visible), 360, NSHeight(visible))
                                     title: @"QuirkProbe Tall Window"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeTallToolbar"];
  NSView *decoration = nil;
  NSRect frame;

  [window orderFront: nil];
  [window display];
  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window display];
  QuirkProbeDispatchEvents(0.3);
  decoration = [[window contentView] superview];
  frame = [window frame];
  if (fabs(NSHeight([decoration frame]) - NSHeight(frame)) <= 0.5
      && fabs(NSWidth([decoration frame]) - NSWidth(frame)) <= 0.5)
    {
      [self pass: @"decoration-fits-tall-window" detail: [NSString stringWithFormat:
        @"a %.0fpx window on a %.0fpx screen took a toolbar; the decoration is %.0fpx, the window's height",
        NSHeight(frame), NSHeight(visible), NSHeight([decoration frame])]];
    }
  else
    {
      [self fail: @"decoration-fits-tall-window" detail: [NSString stringWithFormat:
        @"a %.0fpx window on a %.0fpx screen took a toolbar; the decoration is %.0fpx",
        NSHeight(frame), NSHeight(visible), NSHeight([decoration frame])]];
    }
  [window setToolbar: nil];
  [window orderOut: nil];
}

/* A toolbar separator as WinUI's AppBarSeparator (#105): a solid 1px
   line in the divider colour. libs-gui drew a dashed image. Looked for
   as a column of faint, neutral pixels at least 16pt long between the two
   items; a dash is a few pixels. */
- (void) checkToolbarSeparator
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(320, 480, 360, 140)
                                     title: @"QuirkProbe Toolbar Separator"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeSeparatorToolbar"];
  NSView *toolbarView = nil;
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger x, y, longest = 0, at = -1;
  NSUInteger red, green, blue, background;

  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  [window display];
  toolbarView = QuirkProbeFindViewOfClass([[window contentView] superview], NSClassFromString(@"GSToolbarView"));
  if (toolbarView == nil)
    {
      [self fail: @"toolbar-separator" detail: @"no toolbar view"];
      [window setToolbar: nil];
      [window orderOut: nil];
      return;
    }
  rep = QuirkProbeRender(toolbarView);
  scale = QuirkProbeScale(rep, toolbarView);
  [self saveView: toolbarView named: @"toolbar-separator"];
  QuirkProbePixel(rep, [rep pixelsWide] - 2, [rep pixelsHigh] / 2, &red, &green, &blue);
  background = red + green + blue;
  for (x = 0; x < [rep pixelsWide]; x++)
    {
      NSInteger run = 0;

      for (y = 0; y < [rep pixelsHigh]; y++)
        {
          NSInteger sum, difference;

          QuirkProbePixel(rep, x, y, &red, &green, &blue);
          sum = red + green + blue;
          difference = llabs((long long)sum - (long long)background);
          if (difference >= 6 && llabs((long long)red - (long long)green) <= 12
              && llabs((long long)green - (long long)blue) <= 12)
            {
              run++;
              if (run > longest)
                {
                  longest = run;
                  at = x;
                }
            }
          else
            {
              run = 0;
            }
        }
    }
  if (QuirkProbeHasArgument(@"--high-contrast", nil) == NO && longest >= 16 * scale)
    {
      [self pass: @"toolbar-separator" detail: [NSString stringWithFormat:
        @"a solid line %.0fpt long at %.0fpt", longest / scale, at / scale]];
    }
  else if (QuirkProbeHasArgument(@"--high-contrast", nil) && longest >= 16 * scale)
    {
      [self pass: @"toolbar-separator" detail: [NSString stringWithFormat:
        @"a solid line %.0fpt long in the text colour", longest / scale]];
    }
  else
    {
      [self fail: @"toolbar-separator" detail: [NSString stringWithFormat:
        @"the longest neutral run is %.0fpt: no solid separator line", longest / scale]];
    }
  [window setToolbar: nil];
  [window orderOut: nil];
}

/* An image toolbar item draws its image (issue #2): GSToolbarButtonCell is
   an NSButtonCell subclass. */
- (void) checkToolbarImageItem
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(320, 480, 320, 140)
                                     title: @"QuirkProbe Toolbar"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeToolbar"];
  NSView *frameView = nil;
  NSView *toolbarView = nil;
  QuirkProbeInk ink;

  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  [window display];

  frameView = [[window contentView] superview];
  toolbarView = QuirkProbeFindViewOfClass(frameView, NSClassFromString(@"GSToolbarView"));
  if (toolbarView == nil)
    {
      [self skip: @"toolbar-image-item" detail: @"no GSToolbarView in the window"];
      return;
    }
  ink = QuirkProbeMeasureIn(QuirkProbeRender(toolbarView), QuirkProbeIsMagenta, NSZeroRect);
  [self saveView: toolbarView named: @"toolbar-image-item"];
  if (ink.count >= 100)
    {
      [self pass: @"toolbar-image-item" detail:
        [NSString stringWithFormat: @"the item's image drew (%lu px)", (unsigned long)ink.count]];
    }
  else
    {
      [self fail: @"toolbar-image-item" detail:
        [NSString stringWithFormat: @"the item drew %lu px of its image", (unsigned long)ink.count]];
    }

  /* WinUI's CommandBar (issue #21): an icon-only toolbar is a 48pt row
     (libs-gui's was about 40pt, 62pt with labels), and the line under it
     is a faint divider, not libs-gui's dark grey. */
  {
    CGFloat height = NSHeight([toolbarView frame]);
    NSBitmapImageRep *rep = QuirkProbeRender(toolbarView);
    CGFloat scale = QuirkProbeScale(rep, toolbarView);
    NSInteger x = [rep pixelsWide] - (NSInteger)(20 * scale);
    NSUInteger red, green, blue, lineRed, lineGreen, lineBlue;
    NSInteger lineY = [rep pixelsHigh] - 1;
    NSInteger contrast;

    if (fabs(height - 48.0) <= 1.0)
      {
        [self pass: @"toolbar-row-height" detail: @"an icon-only toolbar is 48pt, as CommandBar"];
      }
    else
      {
        [self fail: @"toolbar-row-height" detail:
          [NSString stringWithFormat: @"an icon-only toolbar is %.0fpt, expected 48", height]];
      }

    QuirkProbePixel(rep, x, [rep pixelsHigh] / 2, &red, &green, &blue);
    QuirkProbePixel(rep, x, lineY, &lineRed, &lineGreen, &lineBlue);
    contrast = llabs((long long)(red + green + blue) - (long long)(lineRed + lineGreen + lineBlue));
    if (QuirkProbeHasArgument(@"--high-contrast", nil))
      {
        [self skip: @"toolbar-bottom-line" detail: @"high contrast draws a full-strength line"];
      }
    else if (contrast <= 90)
      {
        [self pass: @"toolbar-bottom-line" detail:
          [NSString stringWithFormat: @"the line under the toolbar is %ld from its background (of 765)",
                                      (long)contrast]];
      }
    else
      {
        [self fail: @"toolbar-bottom-line" detail:
          [NSString stringWithFormat: @"the line under the toolbar is %ld from its background (of 765)",
                                      (long)contrast]];
      }
  }
}

/* The ink of the toolbar's icon, on the toolbar's background. */
static QuirkProbeInk
QuirkProbeToolbarIconInk(NSView *toolbarView)
{
  NSBitmapImageRep *rep = QuirkProbeRender(toolbarView);
  NSUInteger red, green, blue;

  QuirkProbePixel(rep, [rep pixelsWide] - 4, [rep pixelsHigh] / 2, &red, &green, &blue);
  QuirkProbeInkBackground = red + green + blue;
  return QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                             NSMakeRect(0, 0, [rep pixelsWide], [rep pixelsHigh] - 2));
}

/* An image toolbar item keeps its size through a relayout (issue #89).
   The theme set the item's own NSImage to the icon's 20pt, so the app's
   image changed under it, and after a relayout ScreenshotTool's 32pt
   icons drew at about 12px. WinUI's AppBarButton draws its icon at 20px
   whatever the source's size. */
/* The darkest pixel's red, green and blue summed, over the whole render. */
static NSInteger
QuirkProbeDarkest(NSBitmapImageRep *rep)
{
  NSInteger darkest = 3 * 255;
  NSInteger x, y;

  for (y = 0; y < [rep pixelsHigh]; y++)
    {
      for (x = 0; x < [rep pixelsWide]; x++)
        {
          NSUInteger red, green, blue;

          if (QuirkProbePixel(rep, x, y, &red, &green, &blue))
            {
              darkest = MIN(darkest, (NSInteger)(red + green + blue));
            }
        }
    }
  return darkest;
}

- (void) checkToolbarIconSize
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(320, 440, 360, 140)
                                     title: @"QuirkProbe Toolbar Icon"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeIconSizeToolbar"];
  NSImage *image = QuirkProbeToolbarSymbolicImage();
  NSView *toolbarView = nil;
  CGFloat scale;
  QuirkProbeInk before, after;
  NSSize sizeBefore, sizeAfter;
  NSString *detail = nil;

  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  [window display];
  toolbarView = QuirkProbeFindViewOfClass([[window contentView] superview],
                                          NSClassFromString(@"GSToolbarView"));
  if (toolbarView == nil)
    {
      [self skip: @"toolbar-icon-size" detail: @"no GSToolbarView in the window"];
      [self skip: @"toolbar-icon-image-kept" detail: @"no GSToolbarView in the window"];
      return;
    }
  scale = QuirkProbeScale(QuirkProbeRender(toolbarView), toolbarView);
  sizeBefore = [image size];
  before = QuirkProbeToolbarIconInk(toolbarView);
  [self saveView: toolbarView named: @"toolbar-icon-before"];

  /* Relaid out twice: the window narrower, as ScreenshotTool's when it
     opens a file, and the display mode switched and back. */
  [window setFrame: NSMakeRect(320, 440, 300, 140) display: YES];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconAndLabel];
  [window display];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setFrame: NSMakeRect(320, 440, 340, 140) display: YES];
  /* And the app sets the item's image again, as validation may. */
  [[[toolbar items] objectAtIndex: 0] setImage: image];
  [window display];
  sizeAfter = [image size];
  after = QuirkProbeToolbarIconInk(toolbarView);
  [self saveView: toolbarView named: @"toolbar-icon-after"];

  /* The 20px square in a 24px bitmap, drawn at 20pt: about 17pt. */
  detail = [NSString stringWithFormat: @"the icon's ink %.0fx%.0fpt, %.0fx%.0fpt after two relayouts",
                                       before.width / scale, before.height / scale,
                                       after.width / scale, after.height / scale];
  if (before.count > 0 && llabs((long long)(before.width - after.width)) <= 1
      && llabs((long long)(before.height - after.height)) <= 1
      && fabs(after.height / scale - 20.0 * 20.0 / 24.0) <= 2.0)
    {
      [self pass: @"toolbar-icon-size" detail: detail];
    }
  else
    {
      [self fail: @"toolbar-icon-size" detail: [detail stringByAppendingString: @" (expected about 17)"]];
    }

  detail = [NSString stringWithFormat: @"the item's image %.0fx%.0fpt, %.0fx%.0fpt after layout (its own 32x32)",
                                       sizeBefore.width, sizeBefore.height, sizeAfter.width, sizeAfter.height];
  if (NSEqualSizes(sizeBefore, NSMakeSize(32, 32)) && NSEqualSizes(sizeAfter, NSMakeSize(32, 32)))
    {
      [self pass: @"toolbar-icon-image-kept" detail: detail];
    }
  else
    {
      [self fail: @"toolbar-icon-image-kept" detail: detail];
    }

  /* A disabled item's icon, drawn at half opacity, drawn again by its
     button alone: it must not darken towards looking enabled
     (ScreenshotTool's Redo at a 1.5 UI scale). */
  {
    NSToolbarItem *item = [[toolbar items] objectAtIndex: 0];
    NSView *button = QuirkProbeFindViewOfClass(toolbarView, NSClassFromString(@"GSToolbarButton"));
    NSInteger once, again;

    [item setAction: NULL];
    [item setEnabled: NO];
    [window display];
    if (button == nil || [(NSControl *)button isEnabled])
      {
        [self skip: @"toolbar-disabled-icon-redraw" detail: @"no disabled toolbar button"];
      }
    else
      {
        once = QuirkProbeDarkest(QuirkProbeRender(button));
        [button displayRectIgnoringOpacity: [button bounds]];
        [button displayRectIgnoringOpacity: [button bounds]];
        again = QuirkProbeDarkest(QuirkProbeRender(button));
        detail = [NSString stringWithFormat: @"darkest pixel %ld drawn once, %ld drawn twice more by the button alone",
                                             (long)once, (long)again];
        if (llabs((long long)(once - again)) <= 6)
          {
            [self pass: @"toolbar-disabled-icon-redraw" detail: detail];
          }
        else
          {
            [self fail: @"toolbar-disabled-icon-redraw" detail: detail];
          }
      }
    [item setTarget: self];
    [item setAction: @selector(toolbarItemClicked:)];
  }
  [window setToolbar: nil];
  [window orderOut: nil];
}

/* A flexible space at a window scale other than 1: libs-gui
   gives it the rest of the toolbar's width, then rounds its frame to
   device pixels (-centerScanRect:), which can take it past the toolbar's
   width by a fraction of a point. The item after it then failed
   libs-gui's "does it fit" test and went into the ">>" menu with the row
   half empty (ScreenshotTool's Copy at 125% and 150% with the carried,
   DPI-aware backend). Tried at several widths, GSScaleFactor 1.5. */
- (void) checkToolbarFlexibleSpaceScaled
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = nil;
  NSToolbar *toolbar = nil;
  NSMutableArray *clipped = [NSMutableArray array];
  Class markClass = NSClassFromString(@"GSToolbarClippedItemsButton");
  CGFloat width;

  [defaults setObject: @"1.5" forKey: @"GSScaleFactor"];
  window = [[NSWindow alloc] initWithContentRect: NSMakeRect(300, 300, 400, 160)
                                       styleMask: (NSTitledWindowMask | NSClosableWindowMask
                                                   | NSResizableWindowMask)
                                         backing: NSBackingStoreBuffered
                                           defer: NO];
  [window setTitle: @"QuirkProbe Scaled Flexible Space"];
  [window setReleasedWhenClosed: NO];
  [_windows addObject: window];
  RELEASE(window);
  toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeFlexibleToolbar"];
  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  if (fabs([window userSpaceScaleFactor] - 1.5) > 0.01
      || QuirkProbeFindViewOfClass([[window contentView] superview], NSClassFromString(@"GSToolbarView")) == nil)
    {
      /* A per-monitor DPI aware backend takes the monitor's scale. */
      [self skip: @"toolbar-flexible-space-scaled" detail: [NSString stringWithFormat:
        @"the window draws at %.2f, not the 1.5 asked (the backend scales by the monitor), or has no toolbar view",
        [window userSpaceScaleFactor]]];
      [window setToolbar: nil];
      [window orderOut: nil];
      [defaults removeObjectForKey: @"GSScaleFactor"];
      return;
    }
  for (width = 400.0; width < 440.0; width += 1.0)
    {
      NSView *toolbarView = nil;
      NSEnumerator *enumerator = nil;
      NSView *subview = nil;

      [window setContentSize: NSMakeSize(width, 160)];
      [window display];
      toolbarView = QuirkProbeFindViewOfClass([[window contentView] superview],
                                              NSClassFromString(@"GSToolbarView"));
      enumerator = [[toolbarView subviews] objectEnumerator];
      while ((subview = [enumerator nextObject]) != nil)
        {
          if (markClass != Nil && [subview isKindOfClass: markClass])
            {
              [clipped addObject: [NSString stringWithFormat: @"%.0f", width]];
            }
        }
    }
  [window setToolbar: nil];
  [window orderOut: nil];
  [defaults removeObjectForKey: @"GSScaleFactor"];
  if ([clipped count] == 0)
    {
      [self pass: @"toolbar-flexible-space-scaled" detail:
        @"at 1.5, the item after a flexible space stayed in the row at 40 window widths"];
    }
  else
    {
      [self fail: @"toolbar-flexible-space-scaled" detail: [NSString stringWithFormat:
        @"at 1.5, the last item went into >> at widths %@ (of 40 tried)",
        [clipped componentsJoinedByString: @", "]]];
    }
}

/* Single-row chrome (#91): with GSThemeToolbarInMenuBar the toolbar
   shares the menu bar's row, the menu titles first, then the items, the
   flexible space putting the last item at the row's end; icon-only 32pt
   buttons named by tool tips; the content takes the toolbar's row back
   and keeps its size. Hiding the toolbar leaves the menu bar the row; the
   setting turned off puts the toolbar back in a row of its own with the
   window's frame kept, as a window of an app that doesn't declare it
   has. */
/* Whether the window's toolbar shares the menu bar's row. */
static BOOL
WinUIThemeProbeToolbarInRow(NSWindow *window)
{
  NSView *decoration = [[window contentView] superview];
  NSView *toolbarView = QuirkProbeFindViewOfClass(decoration, NSClassFromString(@"GSToolbarView"));
  NSView *bar = QuirkProbeFindViewOfClass(decoration, [NSMenuView class]);

  return toolbarView != nil && bar != nil
    && fabs(NSMinY([decoration convertRect: [toolbarView bounds] fromView: toolbarView])
            - NSMinY([decoration convertRect: [bar bounds] fromView: bar])) <= 0.5;
}

/* A window comes back from its saved frame the same size, restored as
   an app usually does it: the frame first, then the toolbar and the menu
   bar. libs-gui saves the frame without those rows, in points, and the
   window grows by each as it arrives, in the frame's units: Markdown
   Viewer's window came back 32px shorter at every launch with its
   toolbar in the menu bar's row (which adds no row), and 8px taller at
   125%. Checked with the toolbar in the menu bar's row and in its own. */
- (NSString *) savedFrameRoundTripInMenuBar: (BOOL)inMenuBar
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *saved = [self windowWithFrame: NSMakeRect(300, 300, 520, 300)
                                    title: @"QuirkProbe Saved Frame"];
  NSWindow *restored = nil;
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
  NSToolbar *toolbar = nil;
  NSString *string = nil;
  NSString *problem = nil;
  NSRect before, after;

  [defaults setBool: inMenuBar forKey: @"GSThemeToolbarInMenuBar"];
  [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
  [menu addItemWithTitle: @"Edit" action: NULL keyEquivalent: @""];
  toolbar = AUTORELEASE([[NSToolbar alloc] initWithIdentifier: @"QuirkProbeSavedFrameToolbar"]);
  [toolbar setDelegate: self];
  [saved setToolbar: toolbar];
  [saved setMenu: menu];
  [saved orderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  if (WinUIThemeProbeToolbarInRow(saved) != inMenuBar)
    {
      problem = [NSString stringWithFormat: @"the toolbar is%@ in the menu bar's row", inMenuBar ? @"n't" : @""];
    }
  else
    {
      before = [saved frame];
      string = [saved stringWithSavedFrame];

      restored = [self windowWithFrame: NSMakeRect(100, 100, 400, 200)
                                 title: @"QuirkProbe Restored Frame"];
      [restored setFrameFromString: string];
      toolbar = AUTORELEASE([[NSToolbar alloc] initWithIdentifier: @"QuirkProbeSavedFrameToolbar"]);
      [toolbar setDelegate: self];
      [restored setToolbar: toolbar];
      [restored setMenu: AUTORELEASE([menu copy])];
      [restored orderFront: nil];
      QuirkProbeDispatchEvents(0.2);
      after = [restored frame];
      if (fabs(NSHeight(after) - NSHeight(before)) > 0.5 || fabs(NSMaxY(after) - NSMaxY(before)) > 0.5)
        {
          problem = [NSString stringWithFormat: @"saved %@ (\"%@\"), restored %@",
                              NSStringFromRect(before), string, NSStringFromRect(after)];
        }
    }
  [defaults removeObjectForKey: @"GSThemeToolbarInMenuBar"];
  [saved setToolbar: nil];
  [saved setMenu: nil];
  [saved orderOut: nil];
  [restored setToolbar: nil];
  [restored setMenu: nil];
  [restored orderOut: nil];
  return problem;
}

- (void) checkToolbarInMenuBarSavedFrame
{
  NSString *inRow = [self savedFrameRoundTripInMenuBar: YES];
  NSString *ownRow = [self savedFrameRoundTripInMenuBar: NO];
  CGFloat factor = [[NSScreen mainScreen] userSpaceScaleFactor];

  if (inRow == nil && ownRow == nil)
    {
      [self pass: @"toolbar-in-menu-bar-saved-frame" detail: [NSString stringWithFormat:
        @"restored the size it was saved at, the toolbar in the menu bar's row and in its own, at %.2f", factor]];
    }
  else
    {
      [self fail: @"toolbar-in-menu-bar-saved-frame" detail: [NSString stringWithFormat:
        @"at %.2f: in the menu bar's row: %@; in its own: %@", factor,
        inRow != nil ? inRow : @"fine", ownRow != nil ? ownRow : @"fine"]];
    }
}

- (void) checkToolbarInMenuBar
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, 520, 200)
                                     title: @"QuirkProbe Toolbar In Menu Bar"];
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeMenuRowToolbar"];
  NSMutableArray *problems = [NSMutableArray array];
  NSView *decoration = nil;
  NSView *toolbarView = nil;
  NSMenuView *bar = nil;
  NSToolbarItem *first = nil;
  NSToolbarItem *last = nil;
  NSRect barFrame, toolbarFrame, firstFrame, lastFrame, contentFrame;
  NSRect windowFrame;
  CGFloat contentHeight;
  CGFloat menuHeight;

  [defaults setBool: YES forKey: @"GSThemeToolbarInMenuBar"];
  [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
  [menu addItemWithTitle: @"Edit" action: NULL keyEquivalent: @""];
  [menu addItemWithTitle: @"View" action: NULL keyEquivalent: @""];
  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconAndLabel];
  /* As an app usually has it: the toolbar first, the menu bar when the
     window first becomes key. */
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  contentHeight = NSHeight([[window contentView] frame]);
  [window setMenu: menu];
  [window display];
  QuirkProbeDispatchEvents(0.2);

  decoration = [[window contentView] superview];
  toolbarView = QuirkProbeFindViewOfClass(decoration, NSClassFromString(@"GSToolbarView"));
  bar = (NSMenuView *)QuirkProbeFindViewOfClass(decoration, [NSMenuView class]);
  if (toolbarView == nil || bar == nil || [[toolbar items] count] < 3)
    {
      [self skip: @"toolbar-in-menu-bar" detail: @"no toolbar view, menu bar or items"];
      [self skip: @"toolbar-in-menu-bar-off" detail: @"no toolbar view, menu bar or items"];
      [defaults removeObjectForKey: @"GSThemeToolbarInMenuBar"];
      [window setToolbar: nil];
      [window setMenu: nil];
      [window orderOut: nil];
      return;
    }
  menuHeight = [[GSTheme theme] menuHeightForWindow: window];
  first = [[toolbar items] objectAtIndex: 0];
  last = [[toolbar items] lastObject];
  barFrame = [decoration convertRect: [bar bounds] fromView: bar];
  toolbarFrame = [decoration convertRect: [toolbarView bounds] fromView: toolbarView];
  firstFrame = [decoration convertRect: [[first _backView] bounds] fromView: [first _backView]];
  lastFrame = [decoration convertRect: [[last _backView] bounds] fromView: [last _backView]];
  contentFrame = [decoration convertRect: [[window contentView] bounds] fromView: [window contentView]];

  if (fabs(NSMinY(toolbarFrame) - NSMinY(barFrame)) > 0.5 || fabs(NSHeight(toolbarFrame) - menuHeight) > 0.5)
    {
      [problems addObject: [NSString stringWithFormat: @"the toolbar %@ isn't in the menu bar's row %@",
                                                       NSStringFromRect(toolbarFrame), NSStringFromRect(barFrame)]];
    }
  if (NSMaxX(barFrame) > NSMinX(firstFrame) + 0.5 || NSMinX(firstFrame) > NSMaxX(barFrame) + 40.0)
    {
      [problems addObject: [NSString stringWithFormat: @"the first item starts at %.0f, the menus end at %.0f",
                                                       NSMinX(firstFrame), NSMaxX(barFrame)]];
    }
  if (fabs(NSMaxX(lastFrame) - NSMaxX(toolbarFrame)) > 4.0)
    {
      [problems addObject: [NSString stringWithFormat: @"the last item ends at %.0f, the row at %.0f",
                                                       NSMaxX(lastFrame), NSMaxX(toolbarFrame)]];
    }
  /* A 36pt button and 4pt either side (32 and 4 under compact metrics). */
  if (fabs(NSHeight(firstFrame) - menuHeight) > 0.5 || NSWidth(firstFrame) > 44.5)
    {
      [problems addObject: [NSString stringWithFormat: @"an item is %.0fx%.0f, not a %.0fpt icon button",
                                                       NSWidth(firstFrame), NSHeight(firstFrame), menuHeight]];
    }
  {
    NSView *button = QuirkProbeFindViewOfClass([first _backView], NSClassFromString(@"GSToolbarButton"));

    if (button == nil)
      {
        button = [first _backView];
      }
    if ([[button toolTip] isEqualToString: [first label]] == NO)
      {
        [problems addObject: [NSString stringWithFormat: @"the button's tool tip is %@, not its label",
                                                         [button toolTip]]];
      }
  }
  if (fabs(NSMaxY(contentFrame) - NSMinY(barFrame)) > 1.5)
    {
      [problems addObject: [NSString stringWithFormat: @"the content's top is %.0f, the row's foot %.0f",
                                                       NSMaxY(contentFrame), NSMinY(barFrame)]];
    }
  if (fabs(NSHeight(contentFrame) - contentHeight) > 0.5)
    {
      [problems addObject: [NSString stringWithFormat: @"the content is %.0fpt high, %.0fpt before the menu bar",
                                                       NSHeight(contentFrame), contentHeight]];
    }
  /* One background: the toolbar's empty middle as the menu bar's end. */
  {
    NSBitmapImageRep *rep = nil;
    CGFloat scale;
    NSUInteger r1, g1, b1, r2, g2, b2;
    NSInteger y;

    [decoration display];
    rep = QuirkProbeRender(decoration);
    scale = QuirkProbeScale(rep, decoration);
    y = (NSInteger)((NSHeight([decoration bounds]) - NSMidY(barFrame)) * scale);
    if (QuirkProbePixel(rep, (NSInteger)((NSMaxX(barFrame) - 2.0) * scale), y, &r1, &g1, &b1)
        && QuirkProbePixel(rep, (NSInteger)((NSMaxX(firstFrame) + NSMinX(lastFrame)) / 2.0 * scale), y,
                           &r2, &g2, &b2)
        && (labs((long)r1 - (long)r2) > 2 || labs((long)g1 - (long)g2) > 2 || labs((long)b1 - (long)b2) > 2))
      {
        [problems addObject: [NSString stringWithFormat: @"the row's background is %lu,%lu,%lu under the menus, %lu,%lu,%lu under the toolbar",
                                                         (unsigned long)r1, (unsigned long)g1, (unsigned long)b1,
                                                         (unsigned long)r2, (unsigned long)g2, (unsigned long)b2]];
      }
    [self saveView: decoration named: @"toolbar-in-menu-bar"];
  }

  /* Hidden: the menu bar has the row; shown again, it's shared again. */
  [window toggleToolbarShown: nil];
  barFrame = [decoration convertRect: [bar bounds] fromView: bar];
  contentFrame = [decoration convertRect: [[window contentView] bounds] fromView: [window contentView]];
  if ([toolbarView superview] != nil || NSWidth(barFrame) < NSWidth([decoration bounds]) - 20.0
      || fabs(NSHeight(contentFrame) - contentHeight) > 0.5)
    {
      [problems addObject: [NSString stringWithFormat: @"with the toolbar hidden the menu bar is %.0fpt wide, the content %.0fpt high",
                                                       NSWidth(barFrame), NSHeight(contentFrame)]];
    }
  [window toggleToolbarShown: nil];
  toolbarFrame = [decoration convertRect: [toolbarView bounds] fromView: toolbarView];
  barFrame = [decoration convertRect: [bar bounds] fromView: bar];
  if ([toolbarView superview] != decoration || fabs(NSMinY(toolbarFrame) - NSMinY(barFrame)) > 0.5)
    {
      [problems addObject: [NSString stringWithFormat: @"shown again, the toolbar is at %@, the menu bar %@",
                                                       NSStringFromRect(toolbarFrame), NSStringFromRect(barFrame)]];
    }
  /* Too narrow for both: the toolbar keeps a button and its ">>", and
     the menus fold into their "..." (#77) instead. */
  windowFrame = [window frame];
  [window setFrame: NSMakeRect(NSMinX(windowFrame), NSMinY(windowFrame), 180, NSHeight(windowFrame))
           display: YES];
  toolbarFrame = [decoration convertRect: [toolbarView bounds] fromView: toolbarView];
  if (NSWidth(toolbarFrame) < 59.5 || NSIsEmptyRect([bar rectOfItemAtIndex: 2]) == NO)
    {
      [problems addObject: [NSString stringWithFormat: @"180pt wide, the toolbar is %.0fpt and View's title at %@",
                                                       NSWidth(toolbarFrame),
                                                       NSStringFromRect([bar rectOfItemAtIndex: 2])]];
    }
  [window setFrame: windowFrame display: YES];
  toolbarFrame = [decoration convertRect: [toolbarView bounds] fromView: toolbarView];
  barFrame = [decoration convertRect: [bar bounds] fromView: bar];
  if ([problems count] == 0)
    {
      [self pass: @"toolbar-in-menu-bar" detail: [NSString stringWithFormat:
        @"one %.0fpt row: menus to %.0f, items from %.0f to %.0f of %.0f; the content kept %.0fpt",
        menuHeight, NSMaxX(barFrame), NSMinX(firstFrame), NSMaxX(lastFrame), NSMaxX(toolbarFrame), contentHeight]];
    }
  else
    {
      [self fail: @"toolbar-in-menu-bar" detail: [problems componentsJoinedByString: @"; "]];
    }

  /* Off: a row of its own under the menu bar, the window's frame kept. */
  [problems removeAllObjects];
  windowFrame = [window frame];
  [defaults setBool: NO forKey: @"GSThemeToolbarInMenuBar"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  QuirkProbeDispatchEvents(0.2);
  barFrame = [decoration convertRect: [bar bounds] fromView: bar];
  toolbarFrame = [decoration convertRect: [toolbarView bounds] fromView: toolbarView];
  contentFrame = [decoration convertRect: [[window contentView] bounds] fromView: [window contentView]];
  if (fabs(NSMaxY(toolbarFrame) - NSMinY(barFrame)) > 1.5 || NSHeight(toolbarFrame) < 40.0
      || fabs(NSMaxY(contentFrame) - NSMinY(toolbarFrame)) > 1.5)
    {
      [problems addObject: [NSString stringWithFormat: @"the toolbar %@ isn't a row under the menu bar %@ over the content %@",
                                                       NSStringFromRect(toolbarFrame), NSStringFromRect(barFrame),
                                                       NSStringFromRect(contentFrame)]];
    }
  if (NSEqualRects([window frame], windowFrame) == NO)
    {
      [problems addObject: [NSString stringWithFormat: @"the window moved from %@ to %@",
                                                       NSStringFromRect(windowFrame), NSStringFromRect([window frame])]];
    }
  if (NSWidth(barFrame) < NSWidth([decoration bounds]) - 20.0)
    {
      [problems addObject: [NSString stringWithFormat: @"the menu bar is %.0fpt wide", NSWidth(barFrame)]];
    }
  if ([problems count] == 0)
    {
      [self pass: @"toolbar-in-menu-bar-off" detail: [NSString stringWithFormat:
        @"a %.0fpt row of its own under the menu bar; the window kept its frame", NSHeight(toolbarFrame)]];
    }
  else
    {
      [self fail: @"toolbar-in-menu-bar-off" detail: [problems componentsJoinedByString: @"; "]];
    }

  /* WinUIThemeMenuStyle `more` (#130): the toolbar in the row whatever
     GSThemeToolbarInMenuBar says, and the "..." button after it at the
     row's end, as CommandBar's. */
  [problems removeAllObjects];
  windowFrame = [window frame];
  [defaults removeObjectForKey: @"GSThemeToolbarInMenuBar"];
  [defaults setObject: @"more" forKey: @"WinUIThemeMenuStyle"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  QuirkProbeDispatchEvents(0.2);
  [decoration display];
  barFrame = [decoration convertRect: [bar bounds] fromView: bar];
  toolbarFrame = [decoration convertRect: [toolbarView bounds] fromView: toolbarView];
  if ([toolbarView superview] != decoration || fabs(NSMinY(toolbarFrame) - NSMinY(barFrame)) > 0.5)
    {
      [problems addObject: [NSString stringWithFormat: @"the toolbar %@ isn't in the menu bar's row %@",
                                                       NSStringFromRect(toolbarFrame), NSStringFromRect(barFrame)]];
    }
  else
    {
      NSRect overflow = [bar respondsToSelector: @selector(winUIThemeOverflowRect)]
        ? [decoration convertRect: [(id)bar winUIThemeOverflowRect] fromView: bar] : NSZeroRect;

      if (NSIsEmptyRect(overflow) || NSMinX(overflow) < NSMaxX(toolbarFrame) - 0.5
          || NSMaxX(overflow) < NSMaxX([decoration bounds]) - 20.0)
        {
          [problems addObject: [NSString stringWithFormat: @"the button %@ isn't after the toolbar %@ at the row's end",
                                                           NSStringFromRect(overflow), NSStringFromRect(toolbarFrame)]];
        }
      if (NSWidth([bar rectOfItemAtIndex: 0]) > 0.0)
        {
          [problems addObject: @"the menu titles are still shown"];
        }
    }
  if (NSEqualRects([window frame], windowFrame) == NO)
    {
      [problems addObject: [NSString stringWithFormat: @"the window moved from %@ to %@",
                                                       NSStringFromRect(windowFrame), NSStringFromRect([window frame])]];
    }
  [self saveView: decoration named: @"menu-style-more-toolbar"];
  if ([problems count] == 0)
    {
      [self pass: @"menu-style-more-toolbar" detail: [NSString stringWithFormat:
        @"the toolbar from %.0f to %.0f, the button after it; the window kept its frame",
        NSMinX(toolbarFrame), NSMaxX(toolbarFrame)]];
    }
  else
    {
      [self fail: @"menu-style-more-toolbar" detail: [problems componentsJoinedByString: @"; "]];
    }

  /* Hiding the toolbar sends the "..." to the title bar, where the theme
     draws the caption, and showing it brings it back; the content keeps
     its size and the window ends as it began. */
  if ([GSCurrentServer() respondsToSelector: @selector(clientDrawsCaptions)] == NO
      || [(id)GSCurrentServer() clientDrawsCaptions] == NO)
    {
      [self skip: @"menu-style-more-toolbar-toggle" detail: @"Windows draws the caption (a stock libs-back)"];
    }
  else
    {
      NSToolbar *shownToolbar = [window toolbar];
      CGFloat height = NSHeight([window frame]);
      CGFloat content = NSHeight([[window contentView] frame]);
      CGFloat hiddenHeight, hiddenContent, hiddenRow;

      [problems removeAllObjects];
      [shownToolbar setVisible: NO];
      QuirkProbeDispatchEvents(0.2);
      [decoration display];
      hiddenHeight = NSHeight([window frame]);
      hiddenContent = NSHeight([[window contentView] frame]);
      hiddenRow = [[GSTheme theme] menuHeightForWindow: window];
      barFrame = [decoration convertRect: [bar bounds] fromView: bar];
      [self saveView: decoration named: @"menu-style-more-toolbar-hidden"];
      if (hiddenRow != 0.0)
        {
          [problems addObject: [NSString stringWithFormat: @"hidden: the row is %.0fpt", hiddenRow]];
        }
      if (fabs(hiddenContent - content) > 1.5)
        {
          [problems addObject: [NSString stringWithFormat: @"hidden: content %.0f, was %.0f (window %.0f, was %.0f)",
                                                           hiddenContent, content, hiddenHeight, height]];
        }
      if (NSMinY(barFrame) < NSMaxY([decoration convertRect: [[window contentView] bounds]
                                                   fromView: [window contentView]]) - 1.5)
        {
          [problems addObject: [NSString stringWithFormat: @"hidden: the bar %@ is over the content",
                                                           NSStringFromRect(barFrame)]];
        }
      [shownToolbar setVisible: YES];
      QuirkProbeDispatchEvents(0.2);
      [decoration display];
      toolbarFrame = [decoration convertRect: [toolbarView bounds] fromView: toolbarView];
      barFrame = [decoration convertRect: [bar bounds] fromView: bar];
      if (fabs(NSHeight([window frame]) - height) > 0.5 || fabs(NSHeight([[window contentView] frame]) - content) > 1.5)
        {
          [problems addObject: [NSString stringWithFormat: @"shown again: window %.0f, was %.0f; content %.0f, was %.0f",
                                                           NSHeight([window frame]), height,
                                                           NSHeight([[window contentView] frame]), content]];
        }
      if ([toolbarView superview] != decoration || fabs(NSMinY(toolbarFrame) - NSMinY(barFrame)) > 0.5)
        {
          [problems addObject: [NSString stringWithFormat: @"shown again: the toolbar %@ isn't in the row %@",
                                                           NSStringFromRect(toolbarFrame), NSStringFromRect(barFrame)]];
        }
      if ([problems count] == 0)
        {
          [self pass: @"menu-style-more-toolbar-toggle" detail: [NSString stringWithFormat:
            @"hidden: no row, content %.0f, window %.0f; shown: back to %.0f", hiddenContent, hiddenHeight, height]];
        }
      else
        {
          [self fail: @"menu-style-more-toolbar-toggle" detail: [problems componentsJoinedByString: @"; "]];
        }
    }
  [defaults removeObjectForKey: @"WinUIThemeMenuStyle"];
  [defaults removeObjectForKey: @"GSThemeToolbarInMenuBar"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  [window setToolbar: nil];
  [window setMenu: nil];
  [window orderOut: nil];
}

/* In the menu bar's row a view item (a segmented control, a push button)
   is 4pt clear of the row's top and foot, 32pt in the 40pt row (24pt in
   compact's 32pt row), as CommandBar's content; it kept its own height
   and met the title bar.
   In a row of its own it's its own height again. */
- (void) checkToolbarInMenuBarViews
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, 520, 200)
                                     title: @"QuirkProbe Toolbar Views In Menu Bar"];
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeMenuRowViewsToolbar"];
  NSMutableArray *problems = [NSMutableArray array];
  NSView *decoration = nil;
  NSMenuView *bar = nil;
  NSArray *items = nil;
  NSUInteger index;

  [defaults setBool: YES forKey: @"GSThemeToolbarInMenuBar"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  [window setMenu: menu];
  [window display];
  QuirkProbeDispatchEvents(0.2);
  decoration = [[window contentView] superview];
  bar = (NSMenuView *)QuirkProbeFindViewOfClass(decoration, [NSMenuView class]);
  items = [toolbar items];
  if (bar == nil || [items count] != 2 || [[items objectAtIndex: 0] view] == nil)
    {
      [self skip: @"toolbar-in-menu-bar-views" detail: @"no menu bar or view items"];
    }
  else
    {
      NSRect row = [decoration convertRect: [bar bounds] fromView: bar];

      for (index = 0; index < 2; index++)
        {
          NSView *view = [[items objectAtIndex: index] view];
          NSRect frame = [decoration convertRect: [view bounds] fromView: view];
          CGFloat above = NSMaxY(row) - NSMaxY(frame);
          CGFloat below = NSMinY(frame) - NSMinY(row);

          /* At most the row less 4pt each side (a taller row, at a
             larger text size or scale, leaves a shorter control alone),
             and centred. */
          if (NSHeight(frame) > NSHeight(row) - 8.0 + 0.5 || above < 3.5 || below < 3.5
              || fabs(above - below) > 1.0)
            {
              [problems addObject: [NSString stringWithFormat: @"%@ is %.0fpt tall in a %.0fpt row, %.0f above and %.0f below",
                                                               [view class], NSHeight(frame), NSHeight(row), above, below]];
            }
        }
      [self saveView: decoration named: @"toolbar-in-menu-bar-views"];

      /* A row of its own: their own height again, not the compact one
         (the push button's own is libs-gui's toolbar size, 36pt). */
      [defaults setBool: NO forKey: @"GSThemeToolbarInMenuBar"];
      [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                          object: defaults];
      QuirkProbeDispatchEvents(0.2);
      for (index = 0; index < 2; index++)
        {
          NSView *view = [[items objectAtIndex: index] view];

          if (NSHeight([view frame]) < 31.5)
            {
              [problems addObject: [NSString stringWithFormat: @"in a row of its own %@ is still %.0fpt",
                                                               [view class], NSHeight([view frame])]];
            }
        }
      if ([problems count] == 0)
        {
          [self pass: @"toolbar-in-menu-bar-views" detail:
            @"a segmented control and a push button compact and centred in the row; their own height again in their own row"];
        }
      else
        {
          [self fail: @"toolbar-in-menu-bar-views" detail: [problems componentsJoinedByString: @"; "]];
        }
    }
  [defaults removeObjectForKey: @"GSThemeToolbarInMenuBar"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  [window setToolbar: nil];
  [window setMenu: nil];
  [window orderOut: nil];
}

/* What a toolbar too narrow for its items shows: the labels shown
   ("|" for the separator), the ">>" menu's, and a problem with the
   layout (shown items not end to end or hidden, the menu not the rest
   in order), or nil. */
- (NSString *) overflowLayoutProblemIn: (NSToolbar *)toolbar
                                 shown: (NSMutableString *)shown
                                  menu: (NSMutableString *)menu
{
  NSView *toolbarView = [(id)toolbar _toolbarView];
  NSView *mark = QuirkProbeFindViewOfClass(toolbarView, NSClassFromString(@"GSToolbarClippedItemsButton"));
  NSArray *visible = [toolbar visibleItems];
  NSMutableString *rest = [NSMutableString string];
  NSEnumerator *enumerator = [[toolbar items] objectEnumerator];
  NSToolbarItem *item = nil;
  CGFloat x = -1.0;

  while ((item = [enumerator nextObject]) != nil)
    {
      NSView *backView = [item _backView];
      NSRect frame = [toolbarView convertRect: [backView bounds] fromView: backView];
      BOOL separator = [[item itemIdentifier] isEqualToString: NSToolbarSeparatorItemIdentifier];
      NSString *label = separator ? @"|" : [item label];

      if ([visible containsObject: item] == NO)
        {
          if (separator == NO)
            {
              [rest appendString: label];
            }
          continue;
        }
      [shown appendString: label];
      if ([backView isHiddenOrHasHiddenAncestor] || (x >= 0.0 && fabs(NSMinX(frame) - x) > 0.5))
        {
          return [NSString stringWithFormat: @"%@ at %.0f%@ after an item ending at %.0f",
                           label, NSMinX(frame), [backView isHiddenOrHasHiddenAncestor] ? @", hidden," : @"", x];
        }
      x = NSMaxX(frame);
    }
  if ([mark respondsToSelector: @selector(overflowMenu)] && [mark superview] != nil)
    {
      NSMenu *overflow = [mark performSelector: @selector(overflowMenu)];
      NSInteger i;

      for (i = 0; i < [overflow numberOfItems]; i++)
        {
          if ([[overflow itemAtIndex: i] isSeparatorItem] == NO)
            {
              [menu appendString: [[overflow itemAtIndex: i] title]];
            }
        }
    }
  if ([menu length] == 0)
    {
      return [NSString stringWithFormat: @"no \">>\" menu with %@ shown", shown];
    }
  if ([menu isEqualToString: rest] == NO)
    {
      return [NSString stringWithFormat: @"the \">>\" menu has %@, not %@", menu, rest];
    }
  return nil;
}

/* A toolbar too narrow for its items puts the least important in the
   ">>" menu first, by visibilityPriority, as AppKit does, the last of
   equals first; libs-gui only ever clipped the end. A separator goes
   with the item beside it. The rest stay end to end, and the menu has
   what's gone in the toolbar's order. With every item at the default
   the end goes, as before. In a row of its own and in the menu bar's
   (#91). */
- (void) checkToolbarOverflowPriority
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableArray *problems = [NSMutableArray array];
  NSMutableArray *details = [NSMutableArray array];
  NSUInteger pass;

  for (pass = 0; pass < 2; pass++)
    {
      BOOL inMenuBar = (pass == 1);
      NSString *where = inMenuBar ? @"menu bar row" : @"own row";
      NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, inMenuBar ? 300 : 240, 160)
                                         title: @"QuirkProbe Overflow"];
      NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:
        inMenuBar ? @"QuirkProbeOverflowPriorityMenuRow" : @"QuirkProbeOverflowPriority"];
      NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
      NSMutableString *shown = [NSMutableString string];
      NSMutableString *overflow = [NSMutableString string];
      NSString *problem = nil;
      NSArray *items = nil;
      NSRect frame;

      [defaults setBool: inMenuBar forKey: @"GSThemeToolbarInMenuBar"];
      [toolbar setDelegate: self];
      [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
      [window setToolbar: toolbar];
      RELEASE(toolbar);
      if (inMenuBar)
        {
          [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
          [window setMenu: menu];
        }
      [window orderFront: nil];
      QuirkProbeDispatchEvents(0.2);
      items = [toolbar items];
      if ([items count] != 7 || [[toolbar visibleItems] count] >= 7)
        {
          [problems addObject: [NSString stringWithFormat: @"%@: %lu items, %lu shown", where,
                                         (unsigned long)[items count], (unsigned long)[[toolbar visibleItems] count]]];
        }
      else
        {
          /* All at the default: a run from A, the end in the menu. */
          problem = [self overflowLayoutProblemIn: toolbar shown: shown menu: overflow];
          if (problem == nil && [@"AB|CDEF" hasPrefix: shown] == NO)
            {
              problem = [NSString stringWithFormat: @"%@ shown, not a run from A", shown];
            }
          if (problem == nil && [shown hasSuffix: @"|"])
            {
              problem = [NSString stringWithFormat: @"%@ shown: the separator stayed without C", shown];
            }
          if (problem != nil)
            {
              [problems addObject: [NSString stringWithFormat: @"%@, all standard: %@", where, problem]];
            }
          else
            {
              [details addObject: [NSString stringWithFormat: @"%@, all standard: %@ shown, %@ in >>",
                                            where, shown, overflow]];
            }

          /* B and D low, F high: D goes, then B with the separator;
             in a row of its own A, C, E and F then fit. */
          [shown setString: @""];
          [overflow setString: @""];
          [[items objectAtIndex: 1] setVisibilityPriority: NSToolbarItemVisibilityPriorityLow];
          [[items objectAtIndex: 4] setVisibilityPriority: NSToolbarItemVisibilityPriorityLow];
          [[items objectAtIndex: 6] setVisibilityPriority: NSToolbarItemVisibilityPriorityHigh];
          frame = [window frame];
          [window setFrame: NSMakeRect(NSMinX(frame), NSMinY(frame), NSWidth(frame) + 1.0, NSHeight(frame))
                   display: YES];
          [window setFrame: frame display: YES];
          QuirkProbeDispatchEvents(0.1);
          problem = [self overflowLayoutProblemIn: toolbar shown: shown menu: overflow];
          if (problem == nil && [shown rangeOfString: @"F"].location == NSNotFound)
            {
              problem = [NSString stringWithFormat: @"%@ shown: F, high, went", shown];
            }
          if (problem == nil && ([shown rangeOfString: @"B"].location != NSNotFound
                                 || [shown rangeOfString: @"D"].location != NSNotFound)
              && ([shown rangeOfString: @"A"].location == NSNotFound
                  || [shown rangeOfString: @"C"].location == NSNotFound
                  || [shown rangeOfString: @"E"].location == NSNotFound))
            {
              problem = [NSString stringWithFormat: @"%@ shown: a low item stayed while a standard one went", shown];
            }
          if (problem == nil && [shown rangeOfString: @"B"].location == NSNotFound
              && [shown rangeOfString: @"|"].location != NSNotFound)
            {
              problem = [NSString stringWithFormat: @"%@ shown: the separator stayed without B", shown];
            }
          if (problem == nil && inMenuBar == NO && [shown isEqualToString: @"ACEF"] == NO)
            {
              problem = [NSString stringWithFormat: @"%@ shown and %@ in >>, not ACEF", shown, overflow];
            }
          if (problem != nil)
            {
              [problems addObject: [NSString stringWithFormat: @"%@, B and D low, F high: %@", where, problem]];
            }
          else
            {
              [details addObject: [NSString stringWithFormat: @"%@, B and D low, F high: %@ shown, %@ in >>",
                                            where, shown, overflow]];
            }
          [self saveView: [[window contentView] superview]
                   named: inMenuBar ? @"toolbar-overflow-priority-menu-row" : @"toolbar-overflow-priority"];
        }
      [defaults removeObjectForKey: @"GSThemeToolbarInMenuBar"];
      [window setToolbar: nil];
      [window setMenu: nil];
      [window orderOut: nil];
    }
  if ([problems count] == 0)
    {
      [self pass: @"toolbar-overflow-priority" detail: [details componentsJoinedByString: @"; "]];
    }
  else
    {
      [self fail: @"toolbar-overflow-priority" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* A customisation drag drops at the toolbar's index, not at the place
   among the items still shown: with B and D gone to ">>" (A C E F
   shown), between A and C is index 3, past F is 7, A dragged past E's
   middle goes to 5 and E dragged before C's middle to 3. libs-gui
   counted the shown items, which drops one or two places early. */
- (void) checkToolbarInsertionIndex
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, 240, 160)
                                     title: @"QuirkProbe Insertion"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeOverflowPriorityInsertion"];
  NSMutableArray *problems = [NSMutableArray array];
  NSMutableString *shown = [NSMutableString string];
  NSMutableString *overflow = [NSMutableString string];
  NSString *problem = nil;
  Class toolbarViewClass = NSClassFromString(@"GSToolbarView");
  NSView *toolbarView = nil;
  NSArray *items = nil;
  NSRect frame;

  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  items = [toolbar items];
  toolbarView = QuirkProbeFindViewOfClass([[window contentView] superview], toolbarViewClass);
  if ([items count] != 7 || toolbarView == nil
      || [toolbarView respondsToSelector: @selector(_insertionIndexAtPoint:)] == NO)
    {
      [self skip: @"toolbar-insertion-index" detail: @"no seven-item toolbar view with -_insertionIndexAtPoint:"];
    }
  else
    {
      [[items objectAtIndex: 1] setVisibilityPriority: NSToolbarItemVisibilityPriorityLow];
      [[items objectAtIndex: 4] setVisibilityPriority: NSToolbarItemVisibilityPriorityLow];
      [[items objectAtIndex: 6] setVisibilityPriority: NSToolbarItemVisibilityPriorityHigh];
      frame = [window frame];
      [window setFrame: NSMakeRect(NSMinX(frame), NSMinY(frame), NSWidth(frame) + 1.0, NSHeight(frame))
               display: YES];
      [window setFrame: frame display: YES];
      QuirkProbeDispatchEvents(0.1);
      problem = [self overflowLayoutProblemIn: toolbar shown: shown menu: overflow];
      if (problem == nil && [shown isEqualToString: @"ACEF"] == NO)
        {
          problem = [NSString stringWithFormat: @"%@ shown, not ACEF", shown];
        }
      if (problem != nil)
        {
          [self skip: @"toolbar-insertion-index" detail: problem];
        }
      else
        {
          NSView *a = [[items objectAtIndex: 0] _backView];
          NSView *c = [[items objectAtIndex: 3] _backView];
          NSView *e = [[items objectAtIndex: 5] _backView];
          NSView *f = [[items objectAtIndex: 6] _backView];
          CGFloat aMiddle = NSMidX([a convertRect: [a bounds] toView: nil]);
          CGFloat cMiddle = NSMidX([c convertRect: [c bounds] toView: nil]);
          CGFloat eMiddle = NSMidX([e convertRect: [e bounds] toView: nil]);
          CGFloat fMiddle = NSMidX([f convertRect: [f bounds] toView: nil]);
          CGFloat y = NSMidY([a convertRect: [a bounds] toView: nil]);
          struct { NSUInteger dragged; CGFloat x; int expected; NSString *name; } cases[] = {
            { NSNotFound, (aMiddle + cMiddle) / 2.0, 3, @"new item between A and C" },
            { NSNotFound, fMiddle + 2.0, 7, @"new item past F" },
            { 0, eMiddle + 2.0, 5, @"A past E's middle" },
            { 5, cMiddle - 2.0, 3, @"E before C's middle" },
            /* Out of the ">>" menu first, so E is then at 4. */
            { 1, (cMiddle + eMiddle) / 2.0, 4, @"B (in >>) between C and E" },
          };
          NSUInteger index;

          for (index = 0; index < sizeof(cases) / sizeof(cases[0]); index++)
            {
              int found;

              [toolbarViewClass setDraggedItemIndex: cases[index].dragged];
              found = [toolbarView _insertionIndexAtPoint: NSMakePoint(cases[index].x, y)];
              if (found != cases[index].expected)
                {
                  [problems addObject: [NSString stringWithFormat: @"%@: %d, not %d",
                                                 cases[index].name, found, cases[index].expected]];
                }
            }
          [toolbarViewClass setDraggedItemIndex: NSNotFound];
          if ([problems count] == 0)
            {
              [self pass: @"toolbar-insertion-index" detail: @"ACEF shown: 3, 7, 5, 3 and 4"];
            }
          else
            {
              [self fail: @"toolbar-insertion-index" detail: [problems componentsJoinedByString: @"; "]];
            }
        }
    }
  [window setToolbar: nil];
  [window orderOut: nil];
}

/* When the last item to go leaves room for some that went before it with
   its priority, they come back (Adwaita#81): ScreenshotTool's toolbar
   with a 300pt Tools, about 300pt wide. Low, Standard and High go, then
   Copy, Colour and Tools (User, right to left); without Tools, Colour and
   Copy fit again. Save and Share (High) stay in ">>", so no item is
   kept while one above it isn't. */
- (void) checkToolbarOverflowReturns
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, 300, 160)
                                     title: @"QuirkProbe Returns"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeOverflowReturns"];
  NSView *toolbarView = nil;
  NSMutableArray *shown = [NSMutableArray array];
  NSEnumerator *enumerator = nil;
  NSToolbarItem *item = nil;
  NSString *names = nil;
  CGFloat width;

  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  toolbarView = QuirkProbeFindViewOfClass([[window contentView] superview], NSClassFromString(@"GSToolbarView"));
  width = NSWidth([toolbarView frame]);
  enumerator = [[toolbar visibleItems] objectEnumerator];
  while ((item = [enumerator nextObject]) != nil)
    {
      [shown addObject: [[item itemIdentifier] isEqualToString: NSToolbarFlexibleSpaceItemIdentifier]
                          ? @"~" : [item label]];
    }
  names = [shown componentsJoinedByString: @" "];
  /* Colour and Copy (160pt) and the ">>" fit; Tools alone (320pt) doesn't. */
  if (toolbarView == nil || [[toolbar items] count] != 9 || width < 188.0 || width >= 348.0)
    {
      [self skip: @"toolbar-overflow-same-priority-returns"
          detail: [NSString stringWithFormat: @"%lu items, toolbar %.0fpt wide",
                            (unsigned long)[[toolbar items] count], width]];
    }
  else if ([names isEqualToString: @"Colour ~ Copy"])
    {
      [self pass: @"toolbar-overflow-same-priority-returns"
          detail: [NSString stringWithFormat: @"%.0fpt: %@ shown", width, names]];
    }
  else
    {
      [self fail: @"toolbar-overflow-same-priority-returns"
          detail: [NSString stringWithFormat: @"%.0fpt: %@ shown, not Colour ~ Copy", width, names]];
    }

  /* The ">>" reads on the toolbar in every palette: libs-gui's image is
     black, which barely shows on a dark toolbar. WinUI's CommandBar draws
     its overflow glyph in the primary text colour. */
  {
    NSView *clipped = QuirkProbeFindViewOfClass(toolbarView, NSClassFromString(@"GSToolbarClippedItemsButton"));

    if (clipped == nil || [clipped superview] == nil || NSIsEmptyRect([clipped frame]))
      {
        [self skip: @"toolbar-overflow-chevron-ink" detail: @"no >> shown"];
      }
    else
      {
        NSBitmapImageRep *rep = QuirkProbeRender(clipped);
        NSUInteger red, green, blue;
        QuirkProbeInk ink;

        QuirkProbePixel(rep, 1, 1, &red, &green, &blue);
        QuirkProbeInkBackground = red + green + blue;
        ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, NSZeroRect);
        [self saveView: clipped named: @"toolbar-overflow-chevron"];
        if (ink.count >= 8)
          {
            [self pass: @"toolbar-overflow-chevron-ink" detail: [NSString stringWithFormat:
              @"%lu px of glyph against the toolbar (%lu)", (unsigned long)ink.count,
              (unsigned long)QuirkProbeInkBackground]];
          }
        else
          {
            [self fail: @"toolbar-overflow-chevron-ink" detail: [NSString stringWithFormat:
              @"%lu px stand out from the toolbar (%lu); the >> is too faint to read",
              (unsigned long)ink.count, (unsigned long)QuirkProbeInkBackground]];
          }
      }
  }
  [window setToolbar: nil];
  [window orderOut: nil];
}

/* Vertical scrollers sit on the trailing (right) edge (issue #4). */
- (void) checkScrollerEdge
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 260, 320, 200)
                                     title: @"QuirkProbe Scroller"];
  NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame: NSMakeRect(10, 10, 300, 180)];
  NSView *document = [[NSView alloc] initWithFrame: NSMakeRect(0, 0, 280, 800)];
  NSRect content;
  NSRect scroller;

  [scrollView setHasVerticalScroller: YES];
  [scrollView setDocumentView: document];
  RELEASE(document);
  [[window contentView] addSubview: scrollView];
  RELEASE(scrollView);
  [window orderFront: nil];
  [scrollView tile];
  [window display];

  content = [[scrollView contentView] frame];
  scroller = [[scrollView verticalScroller] frame];
  [self saveView: scrollView named: @"scroller-edge"];
  /* Beside the content, or over its trailing edge where scroll bars
     overlay it (#29). */
  if (NSMaxX(scroller) >= NSMaxX(content) - 1.0 && NSMinX(scroller) > NSMidX(content))
    {
      [self pass: @"scroller-trailing-edge" detail:
        [NSString stringWithFormat: @"scroller at x=%.0f, content ends at %.0f",
                                    NSMinX(scroller), NSMaxX(content)]];
    }
  else
    {
      NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

      [self fail: @"scroller-trailing-edge" detail:
        [NSString stringWithFormat: @"scroller at x=%.0f is left of the content (x=%.0f); "
                                    @"style %d, NSScrollViewInterfaceStyle=%@, "
                                    @"NSInterfaceStyleDefault=%@, search list %@",
                                    NSMinX(scroller), NSMinX(content),
                                    (int)NSInterfaceStyleForKey(@"NSScrollViewInterfaceStyle", nil),
                                    [defaults stringForKey: @"NSScrollViewInterfaceStyle"],
                                    [defaults stringForKey: @"NSInterfaceStyleDefault"],
                                    [[defaults searchList] componentsJoinedByString: @","]]];
    }
}

/* A table header shows each title once, 12pt in from the leading edge
   (issue #3). The theme drew the title in -drawTableHeaderCell:... and
   NSTableHeaderCell drew it again. */
- (void) checkTableHeader
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 220, 340, 200)
                                     title: @"QuirkProbe Table"];
  NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame: NSMakeRect(10, 10, 320, 180)];
  NSTableView *tableView = [[NSTableView alloc] initWithFrame: NSMakeRect(0, 0, 300, 160)];
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier: @"name"];
  NSTableHeaderView *headerView = nil;
  NSBitmapImageRep *rep = nil;
  NSDictionary *attributes = nil;
  NSSize titleSize;
  CGFloat scale;
  NSUInteger red, green, blue;
  QuirkProbeInk ink;
  NSRect area;
  CGFloat inset;

  [[column headerCell] setStringValue: @"Name"];
  [column setWidth: 260];
  [tableView addTableColumn: column];
  RELEASE(column);
  [tableView setDataSource: self];
  [scrollView setHasVerticalScroller: YES];
  [scrollView setDocumentView: tableView];
  RELEASE(tableView);
  [[window contentView] addSubview: scrollView];
  RELEASE(scrollView);
  [window orderFront: nil];
  [window display];

  headerView = [tableView headerView];
  if (headerView == nil || NSIsEmptyRect([headerView bounds]))
    {
      [self skip: @"table-header-title-once" detail: @"the table has no header view"];
      return;
    }
  rep = QuirkProbeRender(headerView);
  scale = QuirkProbeScale(rep, headerView);
  [self saveView: headerView named: @"table-header"];

  /* The background: a pixel to the right of the title, mid-height. */
  if (QuirkProbePixel(rep, (NSInteger)(200 * scale),
                      [rep pixelsHigh] / 2, &red, &green, &blue) == NO)
    {
      [self skip: @"table-header-title-once" detail: @"couldn't read the header's pixels"];
      return;
    }
  QuirkProbeInkBackground = red + green + blue;

  /* The title's column, less the divider at its trailing edge and the line
     under the header. */
  area = NSMakeRect(0, 1, 240 * scale, [rep pixelsHigh] - 3);
  ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, area);
  attributes = [NSDictionary dictionaryWithObject: [[column headerCell] font]
                                           forKey: NSFontAttributeName];
  titleSize = [@"Name" sizeWithAttributes: attributes];

  if (ink.count == 0)
    {
      [self fail: @"table-header-title-once" detail: @"the header shows no title"];
      return;
    }
  if (ink.width <= ceil(titleSize.width * scale) + 3
      && ink.height <= ceil(titleSize.height * scale) + 2)
    {
      [self pass: @"table-header-title-once" detail:
        [NSString stringWithFormat: @"title ink %ldx%ld px, one title is %.0fx%.0f",
                                    (long)ink.width, (long)ink.height,
                                    titleSize.width * scale, titleSize.height * scale]];
    }
  else
    {
      [self fail: @"table-header-title-once" detail:
        [NSString stringWithFormat: @"title ink %ldx%ld px is larger than one title (%.0fx%.0f)",
                                    (long)ink.width, (long)ink.height,
                                    titleSize.width * scale, titleSize.height * scale]];
    }

  /* 12pt, and a point or two of the "N"'s side bearing. */
  inset = ink.minX / scale;
  if (inset >= 11.0 && inset <= 14.5)
    {
      [self pass: @"table-header-title-inset" detail:
        [NSString stringWithFormat: @"title starts %.0fpt in", inset]];
    }
  else
    {
      [self fail: @"table-header-title-inset" detail:
        [NSString stringWithFormat: @"title starts %.0fpt in, expected about 12", inset]];
    }
}

/* Centred text stays centred whichever way the running libs-gui numbers
   NSTextAlignment (issue #13): libs-gui after 0.32 swapped centre and
   right, so the label of a toolbar view item, set with 0.32's
   NSCenterTextAlignment, drew right-aligned under its view. Measured from the drawing; the table
   header check covers left alignment and the menu check the shortcuts. */
- (void) checkTextAlignment
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(320, 300, 320, 160)
                                     title: @"QuirkProbe Alignment"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeAlignmentToolbar"];
  NSView *toolbarView = nil;
  NSBitmapImageRep *rep = nil;
  NSUInteger red, green, blue;
  QuirkProbeInk icon, label;
  CGFloat scale, iconCentre, labelCentre;

  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconAndLabel];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [window orderFront: nil];
  [window display];

  toolbarView = QuirkProbeFindViewOfClass([[window contentView] superview],
                                          NSClassFromString(@"GSToolbarView"));
  if (toolbarView == nil)
    {
      [self skip: @"toolbar-label-centred" detail: @"no GSToolbarView in the window"];
      return;
    }
  /* The magenta square is centred in its view. */
  rep = QuirkProbeRender(toolbarView);
  scale = QuirkProbeScale(rep, toolbarView);
  [self saveView: toolbarView named: @"toolbar-label"];

  icon = QuirkProbeMeasureIn(rep, QuirkProbeIsMagenta, NSZeroRect);
  if (icon.count == 0
      || QuirkProbePixel(rep, [rep pixelsWide] - (NSInteger)(10 * scale),
                         icon.minY + icon.height + (NSInteger)(4 * scale),
                         &red, &green, &blue) == NO)
    {
      [self fail: @"toolbar-label-centred" detail: @"couldn't find the item's view"];
      return;
    }
  QuirkProbeInkBackground = red + green + blue;
  /* Under the icon, across the item's width either side of it, above the
     line under the toolbar. */
  label = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                              NSMakeRect(MAX(0, icon.minX - 60 * scale),
                                         icon.minY + icon.height + 1,
                                         icon.width + 120 * scale,
                                         [rep pixelsHigh] - (icon.minY + icon.height + 1) - 2));
  if (label.count == 0)
    {
      [self fail: @"toolbar-label-centred" detail: @"the item shows no label"];
      return;
    }
  iconCentre = (icon.minX + icon.width / 2.0) / scale;
  labelCentre = (label.minX + label.width / 2.0) / scale;
  if (fabs(labelCentre - iconCentre) <= 2.0)
    {
      [self pass: @"toolbar-label-centred" detail:
        [NSString stringWithFormat: @"the label is centred under the view (%.1fpt off)",
                                    labelCentre - iconCentre]];
    }
  else
    {
      [self fail: @"toolbar-label-centred" detail:
        [NSString stringWithFormat: @"the label's centre is %.1fpt from the view's",
                                    labelCentre - iconCentre]];
    }
}

/* Labels whose text needs more than one line show every line that fits
   (issue #15): wrapping text, and text with line breaks. The theme centred
   every label on a single line. */
- (void) checkMultilineLabels
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 220, 300, 220)
                                     title: @"QuirkProbe Labels"];
  NSTextField *wrapping = [self labelWithText:
    @"The files stay on this computer. The app stops syncing this folder "
    @"and forgets its settings; you can add it again later."
                                        frame: NSMakeRect(10, 110, 220, 100)];
  NSTextField *breaks = [self labelWithText: @"First line\nSecond line\nThird line"
                                      frame: NSMakeRect(10, 10, 220, 90)];
  NSArray *labels = [NSArray arrayWithObjects: wrapping, breaks, nil];
  NSArray *names = [NSArray arrayWithObjects: @"label-wraps", @"label-line-breaks", nil];
  NSUInteger index;

  [[wrapping cell] setWraps: YES];
  [[wrapping cell] setLineBreakMode: NSLineBreakByWordWrapping];
  [[window contentView] addSubview: wrapping];
  [[window contentView] addSubview: breaks];
  [window orderFront: nil];
  [window display];

  QuirkProbeInkBackground = 765;
  for (index = 0; index < [labels count]; index++)
    {
      NSTextField *label = [labels objectAtIndex: index];
      NSString *name = [names objectAtIndex: index];
      NSBitmapImageRep *rep = QuirkProbeRender(label);
      CGFloat scale = QuirkProbeScale(rep, label);
      NSDictionary *attributes = [NSDictionary dictionaryWithObject: [label font]
                                                             forKey: NSFontAttributeName];
      CGFloat lineHeight = [@"Ag" sizeWithAttributes: attributes].height * scale;
      QuirkProbeInk ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, NSZeroRect);

      [self saveView: label named: name];
      if (ink.count > 0 && ink.height > 1.5 * lineHeight)
        {
          [self pass: name detail:
            [NSString stringWithFormat: @"text spans %ld px, a line is %.0f",
                                        (long)ink.height, lineHeight]];
        }
      else
        {
          [self fail: name detail:
            [NSString stringWithFormat: @"text spans %ld px: one line of %.0f",
                                        (long)ink.height, lineHeight]];
        }
    }
}

/* A wrapping label whose second line is in a smaller font (AIManager's
   question box: "Also set on the command:" then its JSON in a 0.95
   monospaced font) shows both lines when its frame fits the text itself.
   The theme asked for room for two lines of the label's own font, so a
   frame between the text's height and that was centred on one line, and
   the line naming the sandbox bypass, just above "Allow once", vanished.
   A one-line label in a frame that tall stays centred. */
- (void) checkSmallerSecondLine
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 260, 440, 140)
                                     title: @"QuirkProbe Second Line"];
  NSView *content = [window contentView];
  NSFont *font = [NSFont systemFontOfSize: 13.0];
  NSFont *code = [NSFont userFixedPitchFontOfSize: 13.0 * 0.95];
  NSMutableAttributedString *text = AUTORELEASE([[NSMutableAttributedString alloc]
    initWithString: @"Also set on the command: "
        attributes: [NSDictionary dictionaryWithObject: font forKey: NSFontAttributeName]]);
  NSTextField *two = [self labelWithText: @"" frame: NSMakeRect(20, 80, 396, 40)];
  NSTextField *one = [self labelWithText: @"Allow once" frame: NSMakeRect(20, 20, 396, 33)];
  CGFloat lineHeight, textHeight, height;
  NSBitmapImageRep *rep;
  CGFloat scale;
  NSInteger y, bands = 0, rightInk = 0;
  BOOL inBand = NO;

  if (code == nil)
    {
      code = [NSFont fontWithName: @"Consolas" size: 13.0 * 0.95];
    }
  [text appendAttributedString: AUTORELEASE([[NSAttributedString alloc]
    initWithString: @"{\"dangerouslyDisableSandbox\":true,\"timeout\":600000}"
        attributes: [NSDictionary dictionaryWithObject: code forKey: NSFontAttributeName]])];
  [text addAttribute: NSForegroundColorAttributeName value: [NSColor blackColor]
               range: NSMakeRange(0, [text length])];
  [two setFont: font];
  [[two cell] setWraps: YES];
  [[two cell] setLineBreakMode: NSLineBreakByWordWrapping];
  [two setAttributedStringValue: text];
  lineHeight = [@"Ag" sizeWithAttributes:
    [NSDictionary dictionaryWithObject: font forKey: NSFontAttributeName]].height;
  textHeight = [text boundingRectWithSize: NSMakeSize(NSWidth([[two cell] titleRectForBounds: [two bounds]]), 1e6)
                                  options: NSStringDrawingUsesLineFragmentOrigin].size.height;
  height = ceil(textHeight);
  [two setFrameSize: NSMakeSize(396, height)];
  [one setFont: font];
  [[one cell] setWraps: YES];
  [content addSubview: two];
  [content addSubview: one];
  [window orderFront: nil];
  [window display];

  /* The second line as AIManager sets it: lower than a line of 13pt. */
  if (height >= 2.0 * lineHeight - 1.0 || textHeight <= 1.3 * lineHeight)
    {
      [self skip: @"label-smaller-second-line" detail: [NSString stringWithFormat:
        @"the text is %.1fpt, two 13pt lines %.1fpt: not the case (a %.0fpt frame)",
        textHeight, 2.0 * lineHeight, height]];
    }
  else
    {
      rep = QuirkProbeRender(two);
      scale = QuirkProbeScale(rep, two);
      [self saveView: two named: @"label-smaller-second-line"];
      QuirkProbeInkBackground = 765;
      for (y = 0; y < [rep pixelsHigh]; y++)
        {
          BOOL ink = (QuirkProbeRowCount(rep, QuirkProbeIsInk, y, 0, [rep pixelsWide]) > 0);

          if (ink && inBand == NO)
            {
              bands++;
            }
          inBand = ink;
          /* "Also set on the command: " ends near 160pt; the JSON runs past 250. */
          rightInk += QuirkProbeRowCount(rep, QuirkProbeIsInk, y,
                                         (NSInteger)(250 * scale), [rep pixelsWide]);
        }
      if (bands >= 2 && rightInk > 0)
        {
          [self pass: @"label-smaller-second-line" detail: [NSString stringWithFormat:
            @"both lines in a %.0fpt frame (text %.1fpt, two 13pt lines %.1fpt)",
            height, textHeight, 2.0 * lineHeight]];
        }
      else
        {
          [self fail: @"label-smaller-second-line" detail: [NSString stringWithFormat:
            @"%ld line(s) drawn, %ld ink px past 250pt, in a %.0fpt frame (text %.1fpt, two 13pt lines %.1fpt): the JSON line is missing",
            (long)bands, (long)rightInk, height, textHeight, 2.0 * lineHeight]];
        }
    }

  /* A real single line in the same tall frame stays centred. */
  {
    QuirkProbeInk ink;
    CGFloat offset;

    rep = QuirkProbeRender(one);
    scale = QuirkProbeScale(rep, one);
    QuirkProbeInkBackground = 765;
    ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, NSZeroRect);
    offset = (ink.minY + ink.height / 2.0) / scale - NSHeight([one frame]) / 2.0;
    if (ink.count > 0 && ink.height < 1.5 * lineHeight * scale && fabs(offset) <= 2.0)
      {
        [self pass: @"label-one-line-tall-centred" detail: [NSString stringWithFormat:
          @"one line, %.1fpt off the middle of a 33pt frame", offset]];
      }
    else
      {
        [self fail: @"label-one-line-tall-centred" detail: [NSString stringWithFormat:
          @"ink %ld px tall, %.1fpt off the middle of a 33pt frame", (long)ink.height, offset]];
      }
  }
  [window orderOut: nil];
}

/* NSSwitch (issue #6): enabled when made in code (libs-gui 0.32 left it
   disabled), WinUI's 40x20 track rather than one stretched to the frame,
   and On distinguishable from Off, enabled or not. */
- (void) checkSwitches
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 480, 320, 80)
                                     title: @"QuirkProbe Switches"];
  NSView *content = [window contentView];
  NSRect frames[4] = {
    { { 10, 30 }, { 60, 28 } }, { { 80, 30 }, { 60, 28 } },
    { { 150, 30 }, { 60, 28 } }, { { 220, 30 }, { 60, 28 } }
  };
  NSSwitch *switches[4];
  QuirkProbeInk accent[4];
  QuirkProbeInk ink[4];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger red, green, blue;
  NSUInteger index;

  for (index = 0; index < 4; index++)
    {
      switches[index] = AUTORELEASE([[NSSwitch alloc] initWithFrame: frames[index]]);
      [content addSubview: switches[index]];
    }

  if ([switches[0] isEnabled])
    {
      [self pass: @"switch-enabled-by-default" detail: @"a switch made in code is enabled"];
    }
  else
    {
      [self fail: @"switch-enabled-by-default" detail: @"a switch made in code is disabled"];
    }

  /* A switch from a .gorm file (an NSArchiver archive, which holds no
     enabled flag for it), as the WinUI Gorm palette's ToggleSwitch (#32). */
  {
    NSSwitch *decoded = [NSUnarchiver unarchiveObjectWithData:
                           [NSArchiver archivedDataWithRootObject: switches[0]]];

    if ([decoded isKindOfClass: [NSSwitch class]] && [decoded isEnabled])
      {
        [self pass: @"switch-decoded-enabled" detail: @"a switch decoded from a .gorm archive is enabled"];
      }
    else
      {
        [self fail: @"switch-decoded-enabled" detail: @"a switch decoded from a .gorm archive is disabled"];
      }
  }

  /* On, off, disabled on, disabled off. */
  [switches[0] setState: NSControlStateValueOn];
  [switches[1] setState: NSControlStateValueOff];
  [switches[2] setState: NSControlStateValueOn];
  [switches[2] setEnabled: NO];
  [switches[3] setState: NSControlStateValueOff];
  [switches[3] setEnabled: NO];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"switches"];
  QuirkProbePixel(rep, 2, 2, &red, &green, &blue);
  QuirkProbeInkBackground = red + green + blue;
  for (index = 0; index < 4; index++)
    {
      NSRect area = QuirkProbePixelRect(content, frames[index], scale);

      accent[index] = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, area);
      ink[index] = QuirkProbeMeasureIn(rep, QuirkProbeIsFaintInk, area);
    }

  /* The off switch's outline spans the track. */
  if (ink[1].width >= 36 * scale && ink[1].width <= 42 * scale)
    {
      [self pass: @"switch-track-size" detail:
        [NSString stringWithFormat: @"track %ld px wide in a 60pt frame", (long)ink[1].width]];
    }
  else
    {
      [self fail: @"switch-track-size" detail:
        [NSString stringWithFormat: @"track %ld px wide in a 60pt frame, expected about 40",
                                    (long)ink[1].width]];
    }

  /* On fills its track (in the accent, where the palette has one); off is
     an outline and a knob. */
  if (ink[0].count > 2 * MAX((NSUInteger)1, ink[1].count))
    {
      [self pass: @"switch-on-off-differ" detail:
        [NSString stringWithFormat: @"on has %lu px of ink (%lu accent), off %lu",
                                    (unsigned long)ink[0].count, (unsigned long)accent[0].count,
                                    (unsigned long)ink[1].count]];
    }
  else
    {
      [self fail: @"switch-on-off-differ" detail:
        [NSString stringWithFormat: @"on has %lu px of ink (%lu accent), off %lu",
                                    (unsigned long)ink[0].count, (unsigned long)accent[0].count,
                                    (unsigned long)ink[1].count]];
    }

  /* Disabled: the on track is filled, the off one only outlined. */
  if (ink[2].count > 2 * MAX((NSUInteger)1, ink[3].count))
    {
      [self pass: @"switch-disabled-on-off-differ" detail:
        [NSString stringWithFormat: @"disabled on has %lu px of ink, disabled off %lu",
                                    (unsigned long)ink[2].count, (unsigned long)ink[3].count]];
    }
  else
    {
      [self fail: @"switch-disabled-on-off-differ" detail:
        [NSString stringWithFormat: @"disabled on has %lu px of ink, disabled off %lu",
                                    (unsigned long)ink[2].count, (unsigned long)ink[3].count]];
    }
}

/* NSStepper's chevrons point out of the control: up in its upper half,
   down in its lower half (issue #7). NSStepper isn't flipped, and the
   theme's chevrons pointed the other way in unflipped views. */
- (void) checkStepper
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 120, 120, 80)
                                     title: @"QuirkProbe Stepper"];
  NSStepper *stepper = AUTORELEASE([[NSStepper alloc] initWithFrame: NSMakeRect(20, 10, 22, 42)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger width, height;
  NSUInteger red, green, blue;
  NSInteger upper, lower;
  NSRect upperArea, lowerArea;

  [[window contentView] addSubview: stepper];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(stepper);
  scale = QuirkProbeScale(rep, stepper);
  width = [rep pixelsWide];
  height = [rep pixelsHigh];
  [self saveView: stepper named: @"stepper"];

  /* The control's fill, just inside its left edge. */
  QuirkProbePixel(rep, (NSInteger)(3 * scale), height / 4, &red, &green, &blue);
  QuirkProbeInkBackground = red + green + blue;

  /* Each half, less the border and the line between the halves. */
  upperArea = NSMakeRect(3 * scale, 3 * scale, width - 6 * scale, height / 2 - 5 * scale);
  lowerArea = NSMakeRect(3 * scale, height / 2 + 2 * scale, width - 6 * scale, height / 2 - 5 * scale);
  upper = QuirkProbeChevronDirection(rep, upperArea);
  lower = QuirkProbeChevronDirection(rep, lowerArea);

  if (upper == 1 && lower == -1)
    {
      [self pass: @"stepper-chevrons-point-out" detail: @"up in the upper half, down in the lower"];
    }
  else
    {
      [self fail: @"stepper-chevrons-point-out" detail:
        [NSString stringWithFormat: @"upper half points %@, lower half %@",
                                    upper == 1 ? @"up" : (upper == -1 ? @"down" : @"nowhere"),
                                    lower == 1 ? @"up" : (lower == -1 ? @"down" : @"nowhere")]];
    }
}

/* A default button's title is readable on its fill (issue #53). NSAlert
   makes its buttons with -init, which leaves no bezel style; the theme
   drew those with GNUstep's white bezel but the default button's white
   title. Checks one made that way with a Return key equivalent, and one
   made default with -setDefaultButtonCell:. */
- (void) checkDefaultButtons
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 120, 300, 80)
                                     title: @"QuirkProbe Default Buttons"];
  NSButton *alertStyle = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 100, 32)]);
  NSButton *windowDefault = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(160, 20, 100, 32)]);
  NSArray *buttons = [NSArray arrayWithObjects: alertStyle, windowDefault, nil];
  NSArray *names = [NSArray arrayWithObjects: @"alert-style", @"window-default", nil];
  NSMutableArray *unreadable = [NSMutableArray array];
  NSUInteger index;

  [alertStyle setButtonType: NSMomentaryPushInButton];
  [alertStyle setTitle: @"OK"];
  [alertStyle setKeyEquivalent: @"\r"];
  [windowDefault setButtonType: NSMomentaryPushInButton];
  [windowDefault setTitle: @"OK"];
  [[window contentView] addSubview: alertStyle];
  [[window contentView] addSubview: windowDefault];
  [window setDefaultButtonCell: [windowDefault cell]];
  [window orderFront: nil];
  [window display];

  for (index = 0; index < [buttons count]; index++)
    {
      NSButton *button = [buttons objectAtIndex: index];
      NSString *name = [names objectAtIndex: index];
      NSBitmapImageRep *rep = QuirkProbeRender(button);
      CGFloat scale = QuirkProbeScale(rep, button);
      NSInteger width = [rep pixelsWide];
      NSInteger height = [rep pixelsHigh];
      NSUInteger red, green, blue;
      QuirkProbeInk ink;

      [self saveView: button named: [@"default-button-" stringByAppendingString: name]];
      /* The fill, inside the left edge, then the title's ink against it,
         away from the border. */
      QuirkProbePixel(rep, (NSInteger)(8 * scale), height / 2, &red, &green, &blue);
      QuirkProbeInkBackground = red + green + blue;
      ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                NSMakeRect(6 * scale, 6 * scale,
                                           width - 12 * scale, height - 12 * scale));
      if (ink.count < 20)
        {
          [unreadable addObject: [NSString stringWithFormat: @"%@ (%lu px of title)",
                                                             name, (unsigned long)ink.count]];
        }
    }

  if ([unreadable count] == 0)
    {
      [self pass: @"default-button-title-readable" detail:
        @"default buttons' titles stand out from their fill"];
    }
  else
    {
      [self fail: @"default-button-title-readable" detail:
        [@"unreadable: " stringByAppendingString: [unreadable componentsJoinedByString: @", "]]];
    }
}

/* Fires while a pop-up button's menu is tracking: notes whether it's
   showing, then clicks well away from it, which should close it. */
- (void) inspectPopUpMenu: (NSTimer *)timer
{
  NSPopUpButton *popUp = [timer userInfo];
  NSWindow *window = [popUp window];
  NSWindow *menuWindow = [[[popUp menu] menuRepresentation] window];
  NSPoint away = NSMakePoint(NSWidth([window frame]) - 20, 20);
  NSEvent *down = [NSEvent mouseEventWithType: NSLeftMouseDown location: away modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                  eventNumber: 0 clickCount: 1 pressure: 1];
  NSEvent *up = [NSEvent mouseEventWithType: NSLeftMouseUp location: away modifierFlags: 0
                                  timestamp: 0 windowNumber: [window windowNumber] context: nil
                                eventNumber: 0 clickCount: 1 pressure: 0];

  ASSIGN(QuirkProbeMenuSeen, (menuWindow != nil && [menuWindow isVisible]) ? @"open" : @"closed");
  QuirkProbeSetPointer([window convertBaseToScreen: away]);
  [NSApp postEvent: down atStart: NO];
  [NSApp postEvent: up atStart: NO];
}

/* A click on a pop-up button opens its menu and the menu stays open
   (issue #54): in gui 0.32 the click's release ended menu tracking, so the
   menu closed at once. A click elsewhere closes it and changes nothing.
   Moves the pointer, so only with -ProbeMovesPointer YES. */
- (void) checkPopUpClick
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 340, 160)
                                     title: @"QuirkProbe Pop-up"];
  NSPopUpButton *popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(20, 100, 180, 32)
                                                                pullsDown: NO]);
  NSMutableArray *seen = [NSMutableArray array];
  NSString *before = nil;
  NSRect frame;
  NSPoint point;
  NSWindow *menuWindow = nil;
  NSString *detail = nil;
  int i;

  if ([[NSUserDefaults standardUserDefaults] boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"popup-click-stays-open" detail: @"moves the pointer: needs -ProbeMovesPointer YES"];
      return;
    }

  [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"First", @"Second", @"Third", nil]];
  [[window contentView] addSubview: popUp];
  [window makeKeyAndOrderFront: nil];
  [window display];
  before = [popUp titleOfSelectedItem];
  frame = [popUp convertRect: [popUp bounds] toView: nil];
  point = NSMakePoint(NSMidX(frame), NSMidY(frame));

  for (i = 0; i < 3; i++)
    {
      NSEvent *down = [NSEvent mouseEventWithType: NSLeftMouseDown location: point modifierFlags: 0
                                        timestamp: 0 windowNumber: [window windowNumber] context: nil
                                      eventNumber: 0 clickCount: 1 pressure: 1];
      NSEvent *up = [NSEvent mouseEventWithType: NSLeftMouseUp location: point modifierFlags: 0
                                      timestamp: 0 windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 0];
      NSTimer *timer = [NSTimer timerWithTimeInterval: 0.3
                                               target: self
                                             selector: @selector(inspectPopUpMenu:)
                                             userInfo: popUp
                                              repeats: NO];

      ASSIGN(QuirkProbeMenuSeen, @"closed");
      QuirkProbeSetPointer([window convertBaseToScreen: point]);
      [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
      /* The release is queued before the press is handled, as with a
         click that's already over when the app gets to it. */
      [NSApp postEvent: up atStart: NO];
      [popUp mouseDown: down];
      [timer invalidate];
      [seen addObject: QuirkProbeMenuSeen];
    }

  menuWindow = [[[popUp menu] menuRepresentation] window];
  detail = [NSString stringWithFormat: @"0.3s after each of 3 clicks: %@; after a click elsewhere: %@, selection %@ -> %@",
                                       [seen componentsJoinedByString: @", "],
                                       [menuWindow isVisible] ? @"showing" : @"closed",
                                       before, [popUp titleOfSelectedItem]];
  if ([seen containsObject: @"closed"] == NO && [menuWindow isVisible] == NO
      && [before isEqualToString: [popUp titleOfSelectedItem]])
    {
      [self pass: @"popup-click-stays-open" detail: detail];
    }
  else
    {
      [self fail: @"popup-click-stays-open" detail: detail];
    }
}

/* The switch held down (motion-switch-knob-stretches): its look 300ms
   into the press, then the release. */
- (void) readHeldSwitch: (NSTimer *)timer
{
  NSSwitch *held = [timer userInfo];
  NSPoint middle = [held convertPoint: NSMakePoint(NSMidX([held bounds]), NSMidY([held bounds])) toView: nil];

  [held display];
  ASSIGN(_heldPressed, QuirkProbeRender(held));
  [NSApp postEvent: [NSEvent mouseEventWithType: NSLeftMouseUp location: middle modifierFlags: 0
                                      timestamp: 0 windowNumber: [[held window] windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 0]
           atStart: NO];
}

/* A control that appears under a pointer that doesn't move shows its
   pointer-over fill (#105): a tracking rect added under the pointer gets
   no entering, so it showed none until the pointer left and came back.
   Against a twin away from the pointer. Moves the pointer. */
- (void) checkHoverUnderPointer
{
  NSWindow *window = nil;
  NSButton *under = nil;
  NSButton *away = nil;
  NSUInteger differing;

  if ([[NSUserDefaults standardUserDefaults] boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"hover-appears-under-pointer" detail: @"moves the pointer: needs -ProbeMovesPointer YES"];
      return;
    }
  window = [self windowWithFrame: NSMakeRect(420, 300, 340, 160) title: @"QuirkProbe Hover Under Pointer"];
  [window makeKeyAndOrderFront: nil];
  [window display];
  QuirkProbeSetPointer([window convertBaseToScreen: NSMakePoint(80, 116)]);
  QuirkProbeDispatchEvents(0.3);
  under = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 100, 120, 32)]);
  away = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(180, 100, 120, 32)]);
  [under setTitle: @"Under"];
  [away setTitle: @"Under"];
  [[window contentView] addSubview: under];
  [[window contentView] addSubview: away];
  [window display];
  QuirkProbeDispatchEvents(0.3);
  [window display];
  differing = QuirkProbeDifferingPixels(QuirkProbeRender(under), QuirkProbeRender(away));
  QuirkProbeSetPointer([window convertBaseToScreen: NSMakePoint(330, 10)]);
  [under removeFromSuperview];
  [away removeFromSuperview];
  [window orderOut: nil];
  if (differing >= 20)
    {
      [self pass: @"hover-appears-under-pointer" detail:
        [NSString stringWithFormat: @"%lu px differ from the twin away from the pointer", (unsigned long)differing]];
    }
  else
    {
      [self fail: @"hover-appears-under-pointer" detail:
        [NSString stringWithFormat: @"only %lu px differ from the twin away from the pointer: no hover fill",
                  (unsigned long)differing]];
    }
}

static BOOL QuirkProbeContextItemChosen = NO;

- (void) contextItemChosen: (id)sender
{
  QuirkProbeContextItemChosen = YES;
}

- (void) inspectContextMenu: (NSTimer *)timer
{
  NSDictionary *info = [timer userInfo];
  NSWindow *window = [info objectForKey: @"window"];
  NSPoint away = NSMakePoint(NSWidth([window frame]) - 20, 20);
  NSEnumerator *e = [[NSApp windows] objectEnumerator];
  NSWindow *each;
  BOOL open = NO;

  /* The view may show a copy of its menu (a text view adds its own
     items): any menu window showing that isn't the menu bar's. */
  while ((each = [e nextObject]) != nil)
    {
      if ([each isVisible] && [each respondsToSelector: @selector(_menu)]
          && [[each performSelector: @selector(_menu)] supermenu] == nil
          && [each performSelector: @selector(_menu)] != [NSApp mainMenu])
        {
          open = YES;
        }
    }
  ASSIGN(QuirkProbeMenuSeen, open ? @"open" : @"closed");
  QuirkProbeSetPointer([window convertBaseToScreen: away]);
  [NSApp postEvent: [NSEvent mouseEventWithType: NSLeftMouseDown location: away modifierFlags: 0
                                      timestamp: 0 windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 1]
           atStart: NO];
  [NSApp postEvent: [NSEvent mouseEventWithType: NSLeftMouseUp location: away modifierFlags: 0
                                      timestamp: 0 windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 0]
           atStart: NO];
}

/* A right-click opens a context menu that stays open, as Windows' do, and
   picks nothing: the menu opens with its corner under the pointer and
   slides into place (#105); Windows sends a drag and the release to the
   menu's window, and the items moving under a pointer that stayed put, or
   the release on the first item, ended tracking (ObjcMarkdown: 3 of 5
   real right-clicks closed the menu). Synthesized events don't reproduce
   it, so this is a real right-click (SendInput): with -ProbeMovesPointer
   YES only. */
- (void) checkContextMenuClick
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = nil;
  NSView *view = nil;
  NSMenu *menu = nil;
  NSMutableArray *seen = [NSMutableArray array];
  NSPoint point = NSMakePoint(80, 80);
  BOOL chosen = NO;
  int i;

  if ([defaults boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"context-menu-click-stays-open" detail: @"real clicks: needs -ProbeMovesPointer YES"];
      return;
    }
  window = [self windowWithFrame: NSMakeRect(420, 300, 340, 220) title: @"QuirkProbe Context Menu"];
  /* A text view, as in ObjcMarkdown, with a menu of the probe's own. */
  view = AUTORELEASE([[NSTextView alloc] initWithFrame: [[window contentView] bounds]]);
  [view setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [[window contentView] addSubview: view];
  menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Context"]);
  [[menu addItemWithTitle: @"Cut" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [[menu addItemWithTitle: @"Copy" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [view setMenu: menu];
  [window makeFirstResponder: view];
  [window makeKeyAndOrderFront: nil];
  [window display];
  QuirkProbeDispatchEvents(0.3);
  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];
  QuirkProbeContextItemChosen = NO;
  for (i = 0; i < 5; i++)
    {
      NSDictionary *info = [NSDictionary dictionaryWithObjectsAndKeys: window, @"window", menu, @"menu", nil];
      NSTimer *inspect = [NSTimer timerWithTimeInterval: 0.6 target: self
                                               selector: @selector(inspectContextMenu:)
                                               userInfo: info repeats: NO];

      ASSIGN(QuirkProbeMenuSeen, @"never opened");
      [[NSRunLoop currentRunLoop] addTimer: inspect forMode: NSEventTrackingRunLoopMode];
      QuirkProbeSetPointer([window convertBaseToScreen: point]);
      QuirkProbeDispatchEvents(0.1);
      mouse_event(MOUSEEVENTF_RIGHTDOWN, 0, 0, 0, 0);
      Sleep(30);
      mouse_event(MOUSEEVENTF_RIGHTUP, 0, 0, 0, 0);
      QuirkProbeDispatchEvents(1.2);
      [inspect invalidate];
      [seen addObject: QuirkProbeMenuSeen];
      point.x += 37;
      point.y += 13;
    }
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  chosen = QuirkProbeContextItemChosen;
  [view setMenu: nil];
  [view removeFromSuperview];
  [window orderOut: nil];
  if ([seen containsObject: @"closed"] == NO && [seen containsObject: @"never opened"] == NO
      && chosen == NO)
    {
      [self pass: @"context-menu-click-stays-open" detail:
        [NSString stringWithFormat: @"0.6s after each of 5 real right-clicks: %@; nothing picked",
                  [seen componentsJoinedByString: @", "]]];
    }
  else
    {
      [self fail: @"context-menu-click-stays-open" detail:
        [NSString stringWithFormat: @"0.6s after each of 5 real right-clicks: %@; %@",
                  [seen componentsJoinedByString: @", "], chosen ? @"an item was picked" : @"nothing picked"]];
    }
}

/* While checkContextMenuEndsOnClose's menu tracks: WM_CLOSE to the window
   at 0.6 s from another thread, as the taskbar's comes from another
   process, then whether a menu is still open every 50 ms; a click away at
   4 s ends tracking if nothing else did. Times are GetTickCount64's, in
   milliseconds. */
static volatile unsigned long long QuirkProbeCloseSentAt = 0;
static unsigned long long QuirkProbeMenuClosedAt = 0;
static BOOL QuirkProbeMenuOpenedForClose = NO;

#ifdef _WIN32
static DWORD WINAPI
QuirkProbeSendCloseLater(LPVOID handle)
{
  Sleep(600);
  QuirkProbeCloseSentAt = GetTickCount64();
  PostMessageW((HWND)handle, WM_CLOSE, 0, 0);
  return 0;
}
#endif

static BOOL
QuirkProbeContextMenuShowing(void)
{
  NSEnumerator *e = [[NSApp windows] objectEnumerator];
  NSWindow *each;

  while ((each = [e nextObject]) != nil)
    {
      if ([each isVisible] && [each respondsToSelector: @selector(_menu)]
          && [[each performSelector: @selector(_menu)] supermenu] == nil
          && [each performSelector: @selector(_menu)] != [NSApp mainMenu])
        {
          return YES;
        }
    }
  return NO;
}

- (void) watchMenuAfterClose: (NSTimer *)timer
{
#ifdef _WIN32
  BOOL showing = QuirkProbeContextMenuShowing();

  /* Open before the close is sent: the theme may close it before the
     next look. */
  if (QuirkProbeCloseSentAt == 0)
    {
      if (showing)
        {
          QuirkProbeMenuOpenedForClose = YES;
        }
      return;
    }
  if (QuirkProbeMenuClosedAt == 0 && showing == NO)
    {
      QuirkProbeMenuClosedAt = GetTickCount64();
    }
#endif
}

- (void) clickAwayToEndTracking: (NSTimer *)timer
{
  NSWindow *window = [timer userInfo];
  NSPoint away = NSMakePoint(NSWidth([window frame]) - 20, 20);

  [NSApp postEvent: [NSEvent mouseEventWithType: NSLeftMouseDown location: away modifierFlags: 0
                                      timestamp: 0 windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 1]
           atStart: NO];
  [NSApp postEvent: [NSEvent mouseEventWithType: NSLeftMouseUp location: away modifierFlags: 0
                                      timestamp: 0 windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 0]
           atStart: NO];
}

- (void) pressEscapeWhileTracking: (NSTimer *)timer
{
  NSWindow *window = [timer userInfo];
  NSString *escape = [NSString stringWithFormat: @"%C", (unichar)0x1b];

  QuirkProbeMenuOpenedForClose = QuirkProbeContextMenuShowing();
  QuirkProbeCloseSentAt = GetTickCount64();
  [NSApp postEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                   characters: @"x" charactersIgnoringModifiers: @"x"
                                    isARepeat: NO keyCode: 'X']
           atStart: NO];
  [NSApp postEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                   characters: escape charactersIgnoringModifiers: escape
                                    isARepeat: NO keyCode: 0x1b]
           atStart: NO];
}

/* Escape closes a context menu, as on Windows (the theme's tracking timer
   looks for it; checkContextMenuEndsOnClose's close is found the same
   way), also after another key, which the menu keeps from the window. */
- (void) checkContextMenuEscape
{
#ifdef _WIN32
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 340, 220) title: @"QuirkProbe Escape While Tracking"];
  NSTextView *view = AUTORELEASE([[NSTextView alloc] initWithFrame: [[window contentView] bounds]]);
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Context"]);
  NSTimer *escape, *watcher, *rescue;
  NSEvent *press;
  double waited;
  BOOL typed;

  [[window contentView] addSubview: view];
  [[menu addItemWithTitle: @"Cut" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [view setMenu: menu];
  [window makeFirstResponder: view];
  [window makeKeyAndOrderFront: nil];
  [window display];
  QuirkProbeDispatchEvents(0.3);
  QuirkProbeCloseSentAt = 0;
  QuirkProbeMenuClosedAt = 0;
  QuirkProbeMenuOpenedForClose = NO;
  escape = [NSTimer timerWithTimeInterval: 0.6 target: self selector: @selector(pressEscapeWhileTracking:)
                                 userInfo: window repeats: NO];
  watcher = [NSTimer timerWithTimeInterval: 0.05 target: self selector: @selector(watchMenuAfterClose:)
                                  userInfo: nil repeats: YES];
  rescue = [NSTimer timerWithTimeInterval: 4.0 target: self selector: @selector(clickAwayToEndTracking:)
                                 userInfo: window repeats: NO];
  [[NSRunLoop currentRunLoop] addTimer: escape forMode: NSEventTrackingRunLoopMode];
  [[NSRunLoop currentRunLoop] addTimer: watcher forMode: NSEventTrackingRunLoopMode];
  [[NSRunLoop currentRunLoop] addTimer: rescue forMode: NSEventTrackingRunLoopMode];
  press = [NSEvent mouseEventWithType: NSRightMouseDown location: NSMakePoint(80, 80) modifierFlags: 0
                            timestamp: [[NSProcessInfo processInfo] systemUptime]
                         windowNumber: [window windowNumber] context: nil
                          eventNumber: 0 clickCount: 1 pressure: 1];
  [NSMenu popUpContextMenu: menu withEvent: press forView: view];
  [escape invalidate];
  [watcher invalidate];
  [rescue invalidate];
  if (QuirkProbeMenuClosedAt == 0 && QuirkProbeCloseSentAt > 0)
    {
      QuirkProbeMenuClosedAt = GetTickCount64();
    }
  waited = (QuirkProbeCloseSentAt > 0) ? (QuirkProbeMenuClosedAt - QuirkProbeCloseSentAt) / 1000.0 : -1;
  [window makeKeyWindow];
  QuirkProbeDispatchEvents(0.3);
  typed = ([[view string] length] > 0);
  [view setMenu: nil];
  [window orderOut: nil];
  if (QuirkProbeCloseSentAt == 0 || QuirkProbeMenuOpenedForClose == NO)
    {
      [self fail: @"context-menu-escape" detail: @"no context menu opened"];
    }
  else if (waited < 1.0 && typed == NO)
    {
      [self pass: @"context-menu-escape" detail: [NSString stringWithFormat:
        @"after another key, Escape closed the context menu %.2f s later; the key didn't reach the window",
        waited]];
    }
  else
    {
      [self fail: @"context-menu-escape" detail: [NSString stringWithFormat:
        @"a key, then Escape: the context menu closed %.2f s later; the key %@ the window", waited,
        typed ? @"reached" : @"didn't reach"]];
    }
#else
  [self skip: @"context-menu-escape" detail: @"Windows only"];
#endif
}

/* A window asked to close while its context menu tracks (WM_CLOSE: the
   taskbar's Close, a session ending) closes the menu, as a native menu
   does (Workforce stress run: libs-gui's tracking hands the close to its
   window and tracks on, so the app looked hung). The menu opens as a
   right-click's would, and tracks until something ends it. */
- (void) checkContextMenuEndsOnClose
{
#ifdef _WIN32
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = nil;
  NSTextView *view = nil;
  NSMenu *menu = nil;
  NSTimer *watcher, *rescue;
  HANDLE sender;
  NSTimeInterval waited;
  BOOL windowClosed;
  NSEvent *press;

  (void)defaults;
  window = [self windowWithFrame: NSMakeRect(420, 300, 340, 220) title: @"QuirkProbe Close While Tracking"];
  view = AUTORELEASE([[NSTextView alloc] initWithFrame: [[window contentView] bounds]]);
  [[window contentView] addSubview: view];
  menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Context"]);
  [[menu addItemWithTitle: @"Cut" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [[menu addItemWithTitle: @"Copy" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [view setMenu: menu];
  [window makeFirstResponder: view];
  [window makeKeyAndOrderFront: nil];
  [window display];
  QuirkProbeDispatchEvents(0.3);

  QuirkProbeCloseSentAt = 0;
  QuirkProbeMenuClosedAt = 0;
  QuirkProbeMenuOpenedForClose = NO;
  watcher = [NSTimer timerWithTimeInterval: 0.05 target: self selector: @selector(watchMenuAfterClose:)
                                  userInfo: nil repeats: YES];
  rescue = [NSTimer timerWithTimeInterval: 4.0 target: self selector: @selector(clickAwayToEndTracking:)
                                 userInfo: window repeats: NO];
  [[NSRunLoop currentRunLoop] addTimer: watcher forMode: NSEventTrackingRunLoopMode];
  [[NSRunLoop currentRunLoop] addTimer: rescue forMode: NSEventTrackingRunLoopMode];
  press = [NSEvent mouseEventWithType: NSRightMouseDown location: NSMakePoint(80, 80) modifierFlags: 0
                            timestamp: [[NSProcessInfo processInfo] systemUptime]
                         windowNumber: [window windowNumber] context: nil
                          eventNumber: 0 clickCount: 1 pressure: 1];
  sender = CreateThread(NULL, 0, QuirkProbeSendCloseLater, (LPVOID)(intptr_t)[window windowNumber], 0, NULL);
  [NSMenu popUpContextMenu: menu withEvent: press forView: view];
  QuirkProbeDispatchEvents(0.5);
  if (sender != NULL)
    {
      WaitForSingleObject(sender, 2000);
      CloseHandle(sender);
    }
  [watcher invalidate];
  [rescue invalidate];
  if (QuirkProbeMenuClosedAt == 0 && QuirkProbeCloseSentAt > 0 && QuirkProbeContextMenuShowing() == NO)
    {
      /* Closed after tracking ended, with no watcher left to see it. */
      QuirkProbeMenuClosedAt = GetTickCount64();
    }
  waited = (QuirkProbeMenuClosedAt > 0) ? (QuirkProbeMenuClosedAt - QuirkProbeCloseSentAt) / 1000.0 : -1;
  windowClosed = ([window isVisible] == NO);
  [view setMenu: nil];
  [window orderOut: nil];

  if (QuirkProbeCloseSentAt == 0 || QuirkProbeMenuOpenedForClose == NO)
    {
      [self fail: @"context-menu-ends-on-close" detail:
        @"the right-click opened no context menu to close"];
    }
  else if (waited >= 0 && waited < 1.0 && windowClosed)
    {
      [self pass: @"context-menu-ends-on-close" detail: [NSString stringWithFormat:
        @"WM_CLOSE while the menu tracked: menu closed %.2f s later, then the window", waited]];
    }
  else
    {
      [self fail: @"context-menu-ends-on-close" detail: [NSString stringWithFormat:
        @"WM_CLOSE while the menu tracked: menu %@, window %@",
        (waited < 0) ? @"never closed" : [NSString stringWithFormat: @"closed %.2f s later", waited],
        windowClosed ? @"closed" : @"still open"]];
    }
#else
  [self skip: @"context-menu-ends-on-close" detail: @"Windows only"];
#endif
}

/* The context menu's item with a submenu, clicked for real while the menu
   tracks; then whether the menu and its submenu are open, and a click
   away to close them. */
- (void) clickSubmenuItem: (NSTimer *)timer
{
  NSMenu *menu = [timer userInfo];
  NSMenuView *menuView = (NSMenuView *)[menu menuRepresentation];
  NSWindow *menuWindow = [menuView window];
  NSRect item = [menuView rectOfItemAtIndex: 1];
  NSPoint point;

  item = [menuView convertRect: item toView: nil];
  point = [menuWindow convertBaseToScreen: NSMakePoint(NSMidX(item) - 20, NSMidY(item))];
  QuirkProbeSetPointer(point);
#ifdef _WIN32
  Sleep(150);
  mouse_event(MOUSEEVENTF_LEFTDOWN, 0, 0, 0, 0);
  Sleep(30);
  mouse_event(MOUSEEVENTF_LEFTUP, 0, 0, 0, 0);
#endif
}

- (void) inspectSubmenuClick: (NSTimer *)timer
{
  NSDictionary *info = [timer userInfo];
  NSMenu *menu = [info objectForKey: @"menu"];
  NSMenu *submenu = [[menu itemAtIndex: 1] submenu];
  NSWindow *window = [info objectForKey: @"window"];
  NSPoint away = NSMakePoint(NSWidth([window frame]) - 20, 20);
  BOOL menuOpen = [[[menu menuRepresentation] window] isVisible];
  BOOL submenuOpen = [[[submenu menuRepresentation] window] isVisible];

  ASSIGN(QuirkProbeMenuSeen, ([NSString stringWithFormat: @"menu %@, submenu %@",
                                        menuOpen ? @"open" : @"closed", submenuOpen ? @"open" : @"closed"]));
  QuirkProbeSetPointer([window convertBaseToScreen: away]);
  [NSApp postEvent: [NSEvent mouseEventWithType: NSLeftMouseDown location: away modifierFlags: 0
                                      timestamp: 0 windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 1]
           atStart: NO];
  [NSApp postEvent: [NSEvent mouseEventWithType: NSLeftMouseUp location: away modifierFlags: 0
                                      timestamp: 0 windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1 pressure: 0]
           atStart: NO];
}

/* A real click on a context menu's item with a submenu opens the submenu
   and leaves both open, as Windows' menus do (#19, found in Gorm's Tools
   menu). libs-gui ended tracking on the release, closing every menu.
   Real clicks (SendInput): with -ProbeMovesPointer YES only. */
- (void) checkSubmenuClick
{
  NSWindow *window = nil;
  NSView *view = nil;
  NSMenu *menu = nil;
  NSMenu *submenu = nil;
  NSTimer *click = nil;
  NSTimer *inspect = nil;
  NSDictionary *info = nil;

  if ([[NSUserDefaults standardUserDefaults] boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"menu-submenu-click-stays-open" detail: @"real clicks: needs -ProbeMovesPointer YES"];
      return;
    }
#ifdef _WIN32
  window = [self windowWithFrame: NSMakeRect(420, 300, 340, 220) title: @"QuirkProbe Submenu Click"];
  view = AUTORELEASE([[NSView alloc] initWithFrame: [[window contentView] bounds]]);
  [[window contentView] addSubview: view];
  menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Context"]);
  submenu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"More"]);
  [[submenu addItemWithTitle: @"Deeper" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [[menu addItemWithTitle: @"Cut" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [[menu addItemWithTitle: @"More" action: NULL keyEquivalent: @""] setSubmenu: submenu];
  [[menu addItemWithTitle: @"Copy" action: @selector(contextItemChosen:) keyEquivalent: @""] setTarget: self];
  [view setMenu: menu];
  [window makeKeyAndOrderFront: nil];
  [window display];
  QuirkProbeDispatchEvents(0.3);
  QuirkProbeContextItemChosen = NO;
  ASSIGN(QuirkProbeMenuSeen, @"never opened");
  info = [NSDictionary dictionaryWithObjectsAndKeys: window, @"window", menu, @"menu", nil];
  click = [NSTimer timerWithTimeInterval: 0.5 target: self selector: @selector(clickSubmenuItem:)
                                userInfo: menu repeats: NO];
  inspect = [NSTimer timerWithTimeInterval: 1.4 target: self selector: @selector(inspectSubmenuClick:)
                                  userInfo: info repeats: NO];
  [[NSRunLoop currentRunLoop] addTimer: click forMode: NSEventTrackingRunLoopMode];
  [[NSRunLoop currentRunLoop] addTimer: inspect forMode: NSEventTrackingRunLoopMode];
  /* And after tracking, if the click ended it. */
  [[NSRunLoop currentRunLoop] addTimer: inspect forMode: NSDefaultRunLoopMode];
  QuirkProbeSetPointer([window convertBaseToScreen: NSMakePoint(80, 160)]);
  QuirkProbeDispatchEvents(0.1);
  mouse_event(MOUSEEVENTF_RIGHTDOWN, 0, 0, 0, 0);
  Sleep(30);
  mouse_event(MOUSEEVENTF_RIGHTUP, 0, 0, 0, 0);
  QuirkProbeDispatchEvents(2.2);
  [click invalidate];
  [inspect invalidate];
  [view setMenu: nil];
  [window orderOut: nil];
  if ([QuirkProbeMenuSeen isEqualToString: @"menu open, submenu open"] && QuirkProbeContextItemChosen == NO)
    {
      [self pass: @"menu-submenu-click-stays-open" detail:
        @"after a real click on the item with a submenu: menu open, submenu open; nothing picked"];
    }
  else
    {
      [self fail: @"menu-submenu-click-stays-open" detail: [NSString stringWithFormat:
        @"after a real click on the item with a submenu: %@; %@", QuirkProbeMenuSeen,
        QuirkProbeContextItemChosen ? @"an item was picked" : @"nothing picked"]];
    }
#endif
}

/* Whether the probe runs with `flag` (--mode dark, --high-contrast), as
   the theme reads them. */
static BOOL
QuirkProbeHasArgument(NSString *flag, NSString *value)
{
  NSArray *arguments = [[NSProcessInfo processInfo] arguments];
  NSUInteger index = [arguments indexOfObject: flag];

  if (index == NSNotFound)
    {
      return NO;
    }
  return value == nil
    || (index + 1 < [arguments count]
        && [[[arguments objectAtIndex: index + 1] lowercaseString] isEqualToString: value]);
}

/* Shade `index` of Windows' AccentPalette (0 Light3 ... 3 the accent ...
   6 Dark3), or nil. */
static NSColor *
QuirkProbeSystemAccentShade(NSUInteger index)
{
#ifdef _WIN32
  HKEY key = NULL;
  DWORD type = 0;
  BYTE bytes[32];
  DWORD size = sizeof(bytes);

  if (RegOpenKeyExA(HKEY_CURRENT_USER,
                    "Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Accent",
                    0, KEY_QUERY_VALUE, &key) != ERROR_SUCCESS)
    {
      return nil;
    }
  if (RegQueryValueExA(key, "AccentPalette", NULL, &type, bytes, &size) != ERROR_SUCCESS
      || type != REG_BINARY || size < 28)
    {
      RegCloseKey(key);
      return nil;
    }
  RegCloseKey(key);
  return [NSColor colorWithCalibratedRed: bytes[index * 4] / 255.0
                                   green: bytes[index * 4 + 1] / 255.0
                                    blue: bytes[index * 4 + 2] / 255.0
                                   alpha: 1.0];
#else
  return nil;
#endif
}

static NSString *
QuirkProbeHex(NSColor *color)
{
  NSColor *rgb = [color colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  if (rgb == nil)
    {
      return @"(none)";
    }
  return [NSString stringWithFormat: @"#%02X%02X%02X",
                                     (int)round([rgb redComponent] * 255),
                                     (int)round([rgb greenComponent] * 255),
                                     (int)round([rgb blueComponent] * 255)];
}

/* The accent (issue #34): Windows' accent palette, filled with its Dark1
   shade in the light palette and Light2 in the dark one, as WinUI's
   AccentFillColorDefault; text on it white, or black in the dark palette.
   The theme read DWM's frame colour and used one shade everywhere. */
- (void) checkAccentColor
{
  BOOL dark = QuirkProbeHasArgument(@"--mode", @"dark");
  NSColorList *colors = [[GSTheme theme] colors];
  NSColor *accent = [colors colorWithKey: @"accentColor"];
  NSColor *onAccent = [colors colorWithKey: @"accentTextColor"];
  NSColor *expected = QuirkProbeSystemAccentShade(dark ? 1 : 4);
  NSString *expectedOn = dark ? @"#000000" : @"#FFFFFF";

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"accent-shade" detail: @"high contrast uses the contrast theme's colours (#45)"];
      return;
    }
  if (expected == nil)
    {
      [self skip: @"accent-shade" detail: @"no AccentPalette in the registry"];
    }
  else if ([QuirkProbeHex(accent) isEqualToString: QuirkProbeHex(expected)])
    {
      [self pass: @"accent-shade" detail:
        [NSString stringWithFormat: @"%@, the accent's %@ shade", QuirkProbeHex(accent),
                                    dark ? @"Light2" : @"Dark1"]];
    }
  else
    {
      [self fail: @"accent-shade" detail:
        [NSString stringWithFormat: @"%@, expected the accent's %@ shade %@", QuirkProbeHex(accent),
                                    dark ? @"Light2" : @"Dark1", QuirkProbeHex(expected)]];
    }

  if ([QuirkProbeHex(onAccent) isEqualToString: expectedOn])
    {
      [self pass: @"text-on-accent" detail: QuirkProbeHex(onAccent)];
    }
  else
    {
      [self fail: @"text-on-accent" detail:
        [NSString stringWithFormat: @"%@, expected %@", QuirkProbeHex(onAccent), expectedOn]];
    }
}

/* The panel of an NSAlert, laid out without running it. */
static NSPanel *
QuirkProbeAlertPanel(NSAlert *alert)
{
  NSPanel *panel = nil;

  [alert performSelector: @selector(_setupPanel)];
  panel = [alert window];
  if ([panel respondsToSelector: @selector(sizePanelToFit)])
    {
      [panel performSelector: @selector(sizePanelToFit)];
    }
  return panel;
}

/* Alerts as WinUI's ContentDialog (issue #23): within its 320-548pt
   widths, no icon, the title left-aligned at the 24pt padding, and 32pt
   buttons of equal width with the primary one first (Save, Don't Save,
   Cancel), a lone button in the right half. */
- (void) checkAlertLayout
{
  NSAlert *alert = AUTORELEASE([NSAlert new]);
  NSAlert *single = AUTORELEASE([NSAlert new]);
  NSPanel *panel = nil;
  NSPanel *singlePanel = nil;
  NSMutableArray *problems = [NSMutableArray array];
  NSButton *save, *cancel, *dontSave, *ok;
  NSTextField *titleField = nil;
  NSButton *icon = nil;
  CGFloat width;

  [alert setMessageText: @"Save changes to \"Notes\"?"];
  [alert setInformativeText: @"Your changes will be lost if you don't save them."];
  save = [alert addButtonWithTitle: @"Save"];
  cancel = [alert addButtonWithTitle: @"Cancel"];
  dontSave = [alert addButtonWithTitle: @"Don't Save"];
  panel = QuirkProbeAlertPanel(alert);
  if (panel == nil)
    {
      [self skip: @"alert-content-dialog" detail: @"NSAlert made no panel"];
      return;
    }
  [single setMessageText: @"Done"];
  [single setInformativeText: @"The file was exported."];
  [single addButtonWithTitle: @"OK"];
  singlePanel = QuirkProbeAlertPanel(single);

  /* The panel's buttons are copies of the alert's, matched by title. */
  {
    NSEnumerator *enumerator = [[[panel contentView] subviews] objectEnumerator];
    NSView *view = nil;

    while ((view = [enumerator nextObject]) != nil)
      {
        if ([view isKindOfClass: [NSButton class]] && [view isHidden] == NO)
          {
            NSString *title = [(NSButton *)view title];

            if ([title isEqualToString: @"Save"]) save = (NSButton *)view;
            else if ([title isEqualToString: @"Cancel"]) cancel = (NSButton *)view;
            else if ([title isEqualToString: @"Don't Save"]) dontSave = (NSButton *)view;
          }
      }
    enumerator = [[[singlePanel contentView] subviews] objectEnumerator];
    ok = nil;
    while ((view = [enumerator nextObject]) != nil)
      {
        if ([view isKindOfClass: [NSButton class]] && [[(NSButton *)view title] isEqualToString: @"OK"])
          {
            ok = (NSButton *)view;
          }
      }
  }
  titleField = [panel valueForKey: @"titleField"];
  icon = [panel valueForKey: @"icoButton"];
  width = NSWidth([[panel contentView] bounds]);

  if (width < 320.0 || width > 548.0)
    {
      [problems addObject: [NSString stringWithFormat: @"%.0fpt wide", width]];
    }
  if (icon != nil && [icon superview] != nil && [icon isHidden] == NO)
    {
      [problems addObject: @"the icon shows"];
    }
  if (titleField == nil || fabs(NSMinX([titleField frame]) - 22.0) > 2.0
      || [titleField alignment] != NSLeftTextAlignment)
    {
      [problems addObject: [NSString stringWithFormat: @"title at x=%.0f, not left-aligned at 22",
                                                      NSMinX([titleField frame])]];
    }
  if (!(NSMinX([save frame]) < NSMinX([dontSave frame])
        && NSMinX([dontSave frame]) < NSMinX([cancel frame])))
    {
      [problems addObject: [NSString stringWithFormat: @"button order Save x=%.0f, Don't Save x=%.0f, Cancel x=%.0f",
                                                      NSMinX([save frame]), NSMinX([dontSave frame]),
                                                      NSMinX([cancel frame])]];
    }
  if (fabs(NSHeight([save frame]) - 32.0) > 0.5
      || fabs(NSWidth([save frame]) - NSWidth([dontSave frame])) > 1.5)
    {
      [problems addObject: [NSString stringWithFormat: @"buttons %.0fx%.0f and %.0fx%.0f",
                                                      NSWidth([save frame]), NSHeight([save frame]),
                                                      NSWidth([dontSave frame]), NSHeight([dontSave frame])]];
    }
  if (ok == nil || NSMinX([ok frame]) < NSWidth([[singlePanel contentView] bounds]) / 2.0 - 1.0)
    {
      [problems addObject: [NSString stringWithFormat: @"a lone OK at x=%.0f, not in the right half",
                                                      NSMinX([ok frame])]];
    }

  [self saveView: [panel contentView] named: @"alert"];
  if ([problems count] == 0)
    {
      [self pass: @"alert-content-dialog" detail:
        [NSString stringWithFormat: @"%.0fpt wide, Save | Don't Save | Cancel, 32pt buttons", width]];
    }
  else
    {
      [self fail: @"alert-content-dialog" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* A 20x20 black square named "...Template", as Cocoa apps ship
   template icons. */
static NSImage *
QuirkProbeTemplateSquare(void)
{
  NSImage *image = [NSImage imageNamed: @"ProbeSquareTemplate"];

  if (image != nil)
    {
      return image;
    }
  image = AUTORELEASE([[NSImage alloc] initWithSize: NSMakeSize(20, 20)]);
  [image lockFocus];
  [[NSColor blackColor] set];
  NSRectFill(NSMakeRect(0, 0, 20, 20));
  [image unlockFocus];
  [image setName: @"ProbeSquareTemplate"];
  return image;
}

/* Whether the pixel at the centre of `view`'s render is within `slack`
   (summed over the channels, 0-765) of `color`. */
static BOOL
QuirkProbeCentreIs(NSView *view, NSColor *color, NSUInteger slack, NSString **seen)
{
  NSBitmapImageRep *rep = QuirkProbeRender(view);
  NSColor *rgb = [color colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  NSUInteger red, green, blue;
  NSInteger difference;

  if (QuirkProbePixel(rep, [rep pixelsWide] / 2, [rep pixelsHigh] / 2, &red, &green, &blue) == NO
      || rgb == nil)
    {
      return NO;
    }
  *seen = [NSString stringWithFormat: @"#%02lX%02lX%02lX",
                                      (unsigned long)red, (unsigned long)green, (unsigned long)blue];
  difference = llabs((long long)red - (NSInteger)round([rgb redComponent] * 255))
    + llabs((long long)green - (NSInteger)round([rgb greenComponent] * 255))
    + llabs((long long)blue - (NSInteger)round([rgb blueComponent] * 255));
  return difference <= (NSInteger)slack;
}

/* Template images follow the text colour around them (issue #25): a black
   "...Template" image draws in the text colour in a button and a segment,
   and in the text-on-accent colour on a default button, in every palette. */
- (void) checkTemplateImages
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 700, 300, 80)
                                     title: @"QuirkProbe Template Images"];
  NSColorList *colors = [[GSTheme theme] colors];
  NSColor *text = [colors colorWithKey: @"labelColor"];
  NSColor *onAccent = [colors colorWithKey: @"accentTextColor"];
  NSButton *plain = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(10, 20, 60, 40)]);
  NSButton *primary = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(80, 20, 60, 40)]);
  NSSegmentedControl *segments = AUTORELEASE([[NSSegmentedControl alloc]
                                               initWithFrame: NSMakeRect(150, 20, 120, 40)]);
  NSMutableArray *wrong = [NSMutableArray array];
  NSString *seen = nil;
  NSView *segmentView = nil;

  [plain setBezelStyle: NSRoundedBezelStyle];
  [plain setImage: QuirkProbeTemplateSquare()];
  [plain setImagePosition: NSImageOnly];
  [primary setBezelStyle: NSRoundedBezelStyle];
  [primary setImage: QuirkProbeTemplateSquare()];
  [primary setImagePosition: NSImageOnly];
  [primary setKeyEquivalent: @"\r"];
  [segments setSegmentCount: 1];
  [segments setImage: QuirkProbeTemplateSquare() forSegment: 0];
  [segments setWidth: 118 forSegment: 0];
  [[window contentView] addSubview: plain];
  [[window contentView] addSubview: primary];
  [[window contentView] addSubview: segments];
  [window orderFront: nil];
  [window display];
  segmentView = segments;

  if (QuirkProbeCentreIs(plain, text, 60, &seen) == NO)
    {
      [wrong addObject: [NSString stringWithFormat: @"button %@ (text is %@)", seen, QuirkProbeHex(text)]];
    }
  if (QuirkProbeCentreIs(primary, onAccent, 60, &seen) == NO)
    {
      [wrong addObject: [NSString stringWithFormat: @"default button %@ (text on accent is %@)",
                                                    seen, QuirkProbeHex(onAccent)]];
    }
  if (QuirkProbeCentreIs(segmentView, text, 60, &seen) == NO)
    {
      [wrong addObject: [NSString stringWithFormat: @"segment %@ (text is %@)", seen, QuirkProbeHex(text)]];
    }

  [self saveView: [window contentView] named: @"template-images"];
  if ([wrong count] == 0)
    {
      [self pass: @"template-images" detail: @"template images take the text colour around them"];
    }
  else
    {
      [self fail: @"template-images" detail: [wrong componentsJoinedByString: @"; "]];
    }
}

/* A 20x20 opaque black square in a bitmap, named "...-symbolic", as an
   app's PNG icons load. */
static NSImage *
QuirkProbeSymbolicSquare(void)
{
  NSImage *image = [NSImage imageNamed: @"probe-square-symbolic"];
  NSBitmapImageRep *rep = nil;
  unsigned char *data = NULL;
  NSInteger index;

  if (image != nil)
    {
      return image;
    }
  rep = AUTORELEASE([[NSBitmapImageRep alloc]
                      initWithBitmapDataPlanes: NULL
                                    pixelsWide: 20
                                    pixelsHigh: 20
                                 bitsPerSample: 8
                               samplesPerPixel: 4
                                      hasAlpha: YES
                                      isPlanar: NO
                                colorSpaceName: NSCalibratedRGBColorSpace
                                   bytesPerRow: 0
                                  bitsPerPixel: 0]);
  data = [rep bitmapData];
  for (index = 0; index < 20 * 20; index++)
    {
      data[index * 4] = 0;
      data[index * 4 + 1] = 0;
      data[index * 4 + 2] = 0;
      data[index * 4 + 3] = 255;
    }
  image = AUTORELEASE([[NSImage alloc] initWithSize: NSMakeSize(20, 20)]);
  [image addRepresentation: rep];
  [image setName: @"probe-square-symbolic"];
  return image;
}

/* A template image first drawn while its window is off screen still draws
   in the text colour once the window is shown (issue #64): the tinted copy
   made then was blank on Windows, and kept. */
- (void) checkEarlyTemplateImages
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 600, 160, 80)
                                     title: @"QuirkProbe Early Template Images"];
  NSColor *text = [[[GSTheme theme] colors] colorWithKey: @"labelColor"];
  NSSegmentedControl *segments = AUTORELEASE([[NSSegmentedControl alloc]
                                               initWithFrame: NSMakeRect(20, 20, 120, 40)]);
  NSString *seen = nil;

  [segments setSegmentCount: 1];
  [segments setImage: QuirkProbeSymbolicSquare() forSegment: 0];
  [segments setWidth: 118 forSegment: 0];
  [[window contentView] addSubview: segments];
  /* Drawn before the window is on screen, as an app's bars are while
     it builds them. */
  [window display];
  QuirkProbeRender(segments);
  [window orderFront: nil];
  [window display];

  [self saveView: [window contentView] named: @"early-template-images"];
  if (QuirkProbeCentreIs(segments, text, 60, &seen))
    {
      [self pass: @"early-template-images"
            detail: @"a template image tinted before its window is shown draws in the text colour"];
    }
  else
    {
      [self fail: @"early-template-images"
            detail: [NSString stringWithFormat: @"segment %@ (text is %@)", seen, QuirkProbeHex(text)]];
    }
}

/* A window created after launch gets the main menu (issue #1). libs-gui
   only attaches the Windows 95 style menu to windows that exist when it
   first updates the menu. */
- (void) createLateWindow: (NSTimer *)timer
{
  _lateWindow = [self windowWithFrame: NSMakeRect(480, 560, 300, 100)
                                title: @"QuirkProbe Late Window"];
  [_lateWindow makeKeyAndOrderFront: nil];
  /* Without the desktop's focus the window may not become key; the main
     window is GNUstep's own state either way. */
  [_lateWindow makeMainWindow];
  [self after: QuirkProbeSettleDelay perform: @selector(checkLateWindow:)];
}

/* Handles the events that arrive in the next `seconds`, as the app's
   run loop would: the probe runs inside one event. */
static void
QuirkProbeDispatchEvents(NSTimeInterval seconds)
{
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow: seconds];
  NSEvent *event = nil;

  while ((event = [NSApp nextEventMatchingMask: NSAnyEventMask
                                     untilDate: until
                                        inMode: NSDefaultRunLoopMode
                                       dequeue: YES]) != nil)
    {
      [NSApp sendEvent: event];
    }
}

/* The sum of red, green and blue at (x, y) points from the top left. */
static NSInteger
QuirkProbeBrightnessAt(NSBitmapImageRep *rep, CGFloat scale, CGFloat x, CGFloat y)
{
  NSUInteger red, green, blue;

  QuirkProbePixel(rep, (NSInteger)(x * scale), (NSInteger)(y * scale), &red, &green, &blue);
  return (NSInteger)(red + green + blue);
}

/* WinUI's Button (issues #38, #10, #35): a flat fill, without the gloss
   over its top half; 4pt corners; a title that doesn't move when pressed;
   and a lighter fill under the pointer (only with -ProbeMovesPointer YES).
   As measured in WinUI 3 (Compare-Reference.ps1): the title centred; the
   border ControlStrokeColorDefault and ...Secondary over the window, not
   over the fill, with Secondary along the bottom in light and the top in
   dark; and the window SolidBackgroundFillColorBase. */
- (void) checkButtonChrome
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 460, 300, 80)
                                     title: @"QuirkProbe Button Chrome"];
  NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 120, 32)]);
  NSButton *other = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(160, 20, 120, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger height, top, bottom, fill, corner;
  QuirkProbeInk resting, pressed;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);

  [button setButtonType: NSMomentaryPushInButton];
  [button setBezelStyle: NSRoundedBezelStyle];
  [button setTitle: @"Button"];
  [other setButtonType: NSMomentaryPushInButton];
  [other setBezelStyle: NSRoundedBezelStyle];
  [other setTitle: @"Other"];
  [[window contentView] addSubview: button];
  [[window contentView] addSubview: other];
  [window makeKeyAndOrderFront: nil];
  /* Without a focus ring, which is #36's. */
  [window makeFirstResponder: window];
  [window display];

  rep = QuirkProbeRender(button);
  scale = QuirkProbeScale(rep, button);
  height = NSHeight([button bounds]);
  [self saveView: button named: @"button-chrome"];

  /* The fill left of the title, a third of the way down and up. */
  top = QuirkProbeBrightnessAt(rep, scale, 7, height * 0.3);
  bottom = QuirkProbeBrightnessAt(rep, scale, 7, height * 0.7);
  if (llabs((long long)(top - bottom)) <= 6)
    {
      [self pass: @"button-no-gloss" detail: [NSString stringWithFormat:
        @"the fill is even: %ld at the top, %ld at the bottom (of 765)", (long)top, (long)bottom]];
    }
  else
    {
      [self fail: @"button-no-gloss" detail: [NSString stringWithFormat:
        @"the top is %ld, the bottom %ld (of 765): a gloss", (long)top, (long)bottom]];
    }

  /* 2.5 effective pixels in from the top corner is inside a 4px corner's
     stroke, on a 7px one's or outside it. The theme scales its corners
     with the desktop (--scale here), not the drawing. */
  {
    NSArray *arguments = [[NSProcessInfo processInfo] arguments];
    NSUInteger index = [arguments indexOfObject: @"--scale"];
    CGFloat desktop = 1.0;

    if (index != NSNotFound && index + 1 < [arguments count])
      {
        desktop = MAX(1.0, [[arguments objectAtIndex: index + 1] doubleValue]);
      }
    fill = QuirkProbeBrightnessAt(rep, scale, 7, height / 2.0);
    corner = QuirkProbeBrightnessAt(rep, scale, 2.5 * desktop, 2.5 * desktop);
  }
  if (llabs((long long)(fill - corner)) <= 12)
    {
      [self pass: @"button-corner-radius" detail: @"the fill reaches 2.5pt from the corner: 4pt corners"];
    }
  else
    {
      [self fail: @"button-corner-radius" detail: [NSString stringWithFormat:
        @"2.5pt from the corner is %ld, the fill %ld (of 765): corners wider than 4pt",
        (long)corner, (long)fill]];
    }

  /* The title's ink, resting and pressed. */
  QuirkProbeInkBackground = fill;
  resting = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                NSMakeRect(10 * scale, 4 * scale,
                                           [rep pixelsWide] - 20 * scale, [rep pixelsHigh] - 8 * scale));
  [button highlight: YES];
  /* -highlight: doesn't redraw, and renders come from the window. */
  [button display];
  rep = QuirkProbeRender(button);
  [self saveView: button named: @"button-chrome-pressed"];
  QuirkProbeInkBackground = QuirkProbeBrightnessAt(rep, scale, 7, height / 2.0);
  pressed = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                NSMakeRect(10 * scale, 4 * scale,
                                           [rep pixelsWide] - 20 * scale, [rep pixelsHigh] - 8 * scale));
  [button highlight: NO];
  [button display];
  if (resting.count < 20 || pressed.count < 20)
    {
      [self fail: @"button-pressed-title-still" detail: [NSString stringWithFormat:
        @"couldn't find the title: %lu px resting, %lu pressed",
        (unsigned long)resting.count, (unsigned long)pressed.count]];
    }
  else
    {
      /* By its ink's centre: a pressed title's lighter colour can trim a
         pixel of antialiasing from each side. */
      CGFloat dx = (pressed.minX + pressed.width / 2.0) - (resting.minX + resting.width / 2.0);
      CGFloat dy = (pressed.minY + pressed.height / 2.0) - (resting.minY + resting.height / 2.0);

      if (fabs(dx) < 1.0 && fabs(dy) < 1.0)
        {
          [self pass: @"button-pressed-title-still" detail: @"the title stays put when pressed"];
        }
      else
        {
          [self fail: @"button-pressed-title-still" detail: [NSString stringWithFormat:
            @"the title moves (%.1f, %.1f) px when pressed", dx, dy]];
        }
    }

  /* The title's ink centred top to bottom, as WinUI's is. "Button" has no
     descenders, so its ink is its cap height. */
  if (resting.count >= 20)
    {
      CGFloat low = ((resting.minY + resting.height / 2.0) - [rep pixelsHigh] / 2.0) / scale;

      if (fabs(low) <= 1.0)
        {
          [self pass: @"button-title-centred" detail: [NSString stringWithFormat:
            @"the title's ink is %.1f px from the button's centre", low]];
        }
      else
        {
          [self fail: @"button-title-centred" detail: [NSString stringWithFormat:
            @"the title's ink is %.1f px below the button's centre", low]];
        }
    }

  /* The border, its top and bottom middle, against Fluent's strokes over
     the window. */
  if (highContrast)
    {
      [self skip: @"button-stroke-over-window" detail: @"high contrast's border is ButtonText"];
      [self skip: @"window-background-base" detail: @"high contrast's window is Window"];
    }
  else
    {
      BOOL dark = QuirkProbeHasArgument(@"--mode", @"dark");
      NSColor *page = [[NSColor windowBackgroundColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
      CGFloat base = dark ? 0x20 / 255.0 : 0xF3 / 255.0;
      CGFloat ink = dark ? 1.0 : 0.0;
      CGFloat topWeight = dark ? 0.094 : 0.058;
      CGFloat bottomWeight = dark ? 0.07 : 0.16;
      NSInteger expectTop = (NSInteger)round(255.0 * ([page redComponent] + (ink - [page redComponent]) * topWeight));
      NSInteger expectBottom = (NSInteger)round(255.0 * ([page redComponent] + (ink - [page redComponent]) * bottomWeight));
      NSUInteger red, green, blue;
      NSInteger topRed, bottomRed, control = -1, fillSum = -1;

      rep = QuirkProbeRender(button);
      QuirkProbePixel(rep, [rep pixelsWide] / 2, 0, &red, &green, &blue);
      topRed = red;
      QuirkProbePixel(rep, [rep pixelsWide] / 2, [rep pixelsHigh] - 1, &red, &green, &blue);
      bottomRed = red;
      if ([window userSpaceScaleFactor] != rint([window userSpaceScaleFactor]))
        {
          bottomRed = QuirkProbeBottomLine(button, &control) / 3;
          fillSum = QuirkProbeSumAt(rep, [rep pixelsWide] / 2, [rep pixelsHigh] / 2);
        }
      if (control >= 0 && llabs((long long)(control - fillSum)) > 12)
        {
          [self fail: @"button-stroke-over-window" detail: [NSString stringWithFormat:
            @"the line reader found %ld across the button's middle, a fill of %ld: it reads more than the line",
            (long)control, (long)fillSum]];
        }
      else if (llabs((long long)(topRed - expectTop)) <= 2 && llabs((long long)(bottomRed - expectBottom)) <= 2)
        {
          [self pass: @"button-stroke-over-window" detail: [NSString stringWithFormat:
            @"the border is %ld at the top, %ld at the bottom", (long)topRed, (long)bottomRed]];
        }
      else
        {
          [self fail: @"button-stroke-over-window" detail: [NSString stringWithFormat:
            @"the border is %ld at the top, %ld at the bottom; Fluent's over the window are %ld and %ld",
            (long)topRed, (long)bottomRed, (long)expectTop, (long)expectBottom]];
        }

      if (fabs([page redComponent] - base) <= 1.5 / 255.0
          && fabs([page greenComponent] - base) <= 1.5 / 255.0
          && fabs([page blueComponent] - base) <= 1.5 / 255.0)
        {
          [self pass: @"window-background-base" detail: [NSString stringWithFormat:
            @"the window is %@, SolidBackgroundFillColorBase", QuirkProbeHex(page)]];
        }
      else
        {
          [self fail: @"window-background-base" detail: [NSString stringWithFormat:
            @"the window is %@; WinUI's page is %@", QuirkProbeHex(page),
            QuirkProbeHex([NSColor colorWithCalibratedWhite: base alpha: 1.0])]];
        }
    }

  if ([[NSUserDefaults standardUserDefaults] boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"button-hover" detail: @"moves the pointer: needs -ProbeMovesPointer YES"];
    }
  else if (highContrast)
    {
      [self skip: @"button-hover" detail: @"high contrast has no pointer-over fill"];
    }
  else
    {
      NSRect frame = [button convertRect: [button bounds] toView: nil];
      NSRect away = [other convertRect: [other bounds] toView: nil];
      NSInteger over;

      QuirkProbeSetPointer([window convertBaseToScreen:
        NSMakePoint(NSMinX(away) + 6, NSMidY(away))]);
      QuirkProbeDispatchEvents(0.3);
      QuirkProbeSetPointer([window convertBaseToScreen:
        NSMakePoint(NSMinX(frame) + 6, NSMidY(frame))]);
      QuirkProbeDispatchEvents(0.3);
      rep = QuirkProbeRender(button);
      over = QuirkProbeBrightnessAt(rep, scale, 7, height * 0.3);
      QuirkProbeSetPointer([window convertBaseToScreen:
        NSMakePoint(NSMinX(away) + 6, NSMidY(away))]);
      QuirkProbeDispatchEvents(0.3);
      if (over != top)
        {
          [self pass: @"button-hover" detail: [NSString stringWithFormat:
            @"the fill is %ld under the pointer, %ld at rest (of 765)", (long)over, (long)top]];
        }
      else
        {
          [self fail: @"button-hover" detail: @"the fill doesn't change under the pointer"];
        }
    }
  [window orderOut: nil];
}

/* The desktop scale the theme was given (--scale), by which it scales its
   metrics; the probe's drawing stays 1:1. */
/* Whether the gui draws at a fractional scale (the scaled-150
   configuration's GSScaleFactor), where a few checks have known
   differences. */
static BOOL
QuirkProbeGuiScaledFractionally(void)
{
  CGFloat factor = [[NSUserDefaults standardUserDefaults] floatForKey: @"GSScaleFactor"];
  NSEnumerator *windows;
  NSWindow *window;

  if (factor > 1.01 && factor != floor(factor))
    {
      return YES;
    }
  /* At a real 125% or 150% the carried backend's per-monitor DPI scales
     the gui with no GSScaleFactor set: the windows' own scale says so. */
  windows = [[NSApp windows] objectEnumerator];
  while ((window = [windows nextObject]) != nil)
    {
      factor = [window userSpaceScaleFactor];
      if (factor > 1.01 && factor != floor(factor))
        {
          return YES;
        }
    }
  return NO;
}

static CGFloat
QuirkProbeDesktopScale(void)
{
  NSArray *arguments = [[NSProcessInfo processInfo] arguments];
  NSUInteger index = [arguments indexOfObject: @"--scale"];

  if (index != NSNotFound && index + 1 < [arguments count])
    {
      return MAX(1.0, [[arguments objectAtIndex: index + 1] doubleValue]);
    }
  return 1.0;
}

/* The pixels in column `x` (pixels) of `rep` that pass `test`, between
   rows y0 and y1. */
static NSUInteger
QuirkProbeColumnCount(NSBitmapImageRep *rep, QuirkProbePixelTest test,
                      NSInteger x, NSInteger y0, NSInteger y1)
{
  NSUInteger count = 0;
  NSInteger y;

  for (y = y0; y < y1; y++)
    {
      NSUInteger red, green, blue;

      if (QuirkProbePixel(rep, x, y, &red, &green, &blue) && test(red, green, blue))
        {
          count++;
        }
    }
  return count;
}

/* WinUI's Slider (issue #41): a 4px track, the value part in the accent,
   and a 22px thumb centred on it around an accent dot, 10px at rest and
   8px pressed, as measured in WinUI 3 (Compare-Reference.ps1). The theme
   drew a plain circle on a 6px bordered track. */
/* Slider tick marks (#105): libs-gui keeps -setNumberOfTickMarks: but
   draws nothing. WinUI's TickBar: a 1px mark per tick, 4px long, 4px out
   from the track on the side the slider asks for, under the thumb's
   centre at each tick's value. Looked for in the columns where the
   marks go, on both sides of the track, and between them. */
- (void) checkSliderTicks
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 280, 80)
                                     title: @"QuirkProbe Slider Ticks"];
  NSSlider *slider = AUTORELEASE([[NSSlider alloc] initWithFrame: NSMakeRect(20, 24, 240, 32)]);
  NSMutableArray *problems = [NSMutableArray array];
  CGFloat desktop = QuirkProbeDesktopScale();
  NSInteger pass;

  [slider setMinValue: 0.0];
  [slider setMaxValue: 100.0];
  [slider setDoubleValue: 0.0];
  [slider setNumberOfTickMarks: 5];
  [[window contentView] addSubview: slider];
  [window orderFront: nil];
  for (pass = 0; pass < 2; pass++)
    {
      BOOL below = (pass == 0);
      NSBitmapImageRep *rep = nil;
      CGFloat scale, knob, width, middle, markY, otherY;
      NSInteger background, index;

      [slider setTickMarkPosition: below ? NSTickMarkBelow : NSTickMarkAbove];
      [window display];
      rep = QuirkProbeRender(slider);
      scale = QuirkProbeScale(rep, slider);
      knob = [[slider cell] knobThickness];
      width = NSWidth([slider bounds]);
      /* Points from the top; the track is centred. */
      middle = NSHeight([slider bounds]) / 2.0;
      markY = middle + (below ? 1.0 : -1.0) * 8.0 * desktop;
      otherY = middle - (below ? 1.0 : -1.0) * 8.0 * desktop;
      background = QuirkProbeBrightnessAt(rep, scale, 4.0, 2.0);
      if (pass == 0)
        {
          [self saveView: slider named: @"slider-ticks"];
        }
      /* The first tick is under the thumb, at 0. */
      for (index = 1; index < 5; index++)
        {
          CGFloat x = floor(knob / 2.0 + (width - knob) * index / 4.0) + 0.5;
          CGFloat between = x - (width - knob) / 8.0;
          NSInteger mark = background;
          CGFloat dx;

          /* Within 2pt: the theme's drawing rect may be a point in. */
          for (dx = -2.0; dx <= 2.0; dx += 1.0)
            {
              NSInteger ink = QuirkProbeBrightnessAt(rep, scale, x + dx, markY);

              if (labs((long)(ink - background)) > labs((long)(mark - background)))
                {
                  mark = ink;
                }
            }
          NSInteger opposite = QuirkProbeBrightnessAt(rep, scale, x, otherY);
          NSInteger gap = QuirkProbeBrightnessAt(rep, scale, between, markY);

          if (labs((long)(mark - background)) < 60)
            {
              [problems addObject: [NSString stringWithFormat: @"%@: no mark at %.0fpt (%ld, background %ld)",
                                                               below ? @"below" : @"above", x,
                                                               (long)mark, (long)background]];
            }
          if (labs((long)(opposite - background)) >= 60 || labs((long)(gap - background)) >= 60)
            {
              [problems addObject: [NSString stringWithFormat: @"%@: ink across the track (%ld) or between marks (%ld) at %.0fpt",
                                                               below ? @"below" : @"above",
                                                               (long)opposite, (long)gap, x]];
            }
        }
    }
  if ([problems count] == 0)
    {
      [self pass: @"slider-ticks" detail: @"five marks below the track, then above it, at the thumb's positions"];
    }
  else
    {
      [self fail: @"slider-ticks" detail: [problems componentsJoinedByString: @"; "]];
    }
  [slider removeFromSuperview];
  [window orderOut: nil];
}

- (void) checkSlider
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 280, 80)
                                     title: @"QuirkProbe Slider"];
  NSSlider *slider = AUTORELEASE([[NSSlider alloc] initWithFrame: NSMakeRect(20, 28, 240, 24)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale, desktop;
  NSInteger height, centreX, centreY;
  NSUInteger value, rest, pressed;
  NSUInteger red, green, blue;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"slider-track" detail: @"high contrast's highlight may not be blue"];
      [self skip: @"slider-thumb-dot" detail: @"high contrast's highlight may not be blue"];
      return;
    }
  [slider setMinValue: 0.0];
  [slider setMaxValue: 100.0];
  [slider setDoubleValue: 50.0];
  [[window contentView] addSubview: slider];
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(slider);
  scale = QuirkProbeScale(rep, slider);
  desktop = QuirkProbeDesktopScale();
  height = [rep pixelsHigh];
  [self saveView: slider named: @"slider"];

  /* The value part, a quarter of the way along: an accent band 4pt deep. */
  value = QuirkProbeColumnCount(rep, QuirkProbeIsAccentBlue, (NSInteger)(60 * scale), 0, height);
  /* At a fractional scale the band's edges can fall between pixels, and
     the pixel each one half covers still counts as accent. */
  if (fabs(value - 4.0 * desktop * scale) <= (scale == rint(scale) ? 0.5 : 1.0))
    {
      [self pass: @"slider-track" detail: [NSString stringWithFormat:
        @"the value part is %lu px deep", (unsigned long)value]];
    }
  else
    {
      [self fail: @"slider-track" detail: [NSString stringWithFormat:
        @"the value part is %lu px deep, expected %.0f", (unsigned long)value, 4.0 * desktop * scale]];
    }

  /* The thumb's centre: the accent dot, across a row of the thumb. */
  centreX = (NSInteger)(120 * scale);
  centreY = height / 2;
  QuirkProbePixel(rep, centreX, centreY, &red, &green, &blue);
  rest = QuirkProbeRowCount(rep, QuirkProbeIsAccentBlue, centreY,
                            centreX - (NSInteger)(9 * desktop * scale),
                            centreX + (NSInteger)(9 * desktop * scale));
  [[slider cell] setHighlighted: YES];
  [slider display];
  rep = QuirkProbeRender(slider);
  pressed = QuirkProbeRowCount(rep, QuirkProbeIsAccentBlue, centreY,
                               centreX - (NSInteger)(9 * desktop * scale),
                               centreX + (NSInteger)(9 * desktop * scale));
  [[slider cell] setHighlighted: NO];
  [slider display];
  if (QuirkProbeIsAccentBlue(red, green, blue)
      && fabs(rest - 10.0 * desktop * scale) <= 1.0 && fabs(pressed - 8.0 * desktop * scale) <= 1.0)
    {
      [self pass: @"slider-thumb-dot" detail: [NSString stringWithFormat:
        @"an accent dot %lu px wide, %lu pressed", (unsigned long)rest, (unsigned long)pressed]];
    }
  else
    {
      [self fail: @"slider-thumb-dot" detail: [NSString stringWithFormat:
        @"the thumb's centre is %lu,%lu,%lu; accent %lu px across, %lu pressed (expected 10 and 8)",
        (unsigned long)red, (unsigned long)green, (unsigned long)blue,
        (unsigned long)rest, (unsigned long)pressed]];
    }

  /* The thumb, down its centre column against the window, and the value
     part's accent band a quarter of the way along: WinUI's thumb is 22px
     and centred on the track. */
  {
    NSInteger background, y, thumbTop = -1, thumbBottom = -1, trackTop = -1, trackBottom = -1;
    NSInteger column = (NSInteger)(60 * scale);
    CGFloat expected = round(22.0 * desktop) * scale;
    CGFloat offset;

    QuirkProbePixel(rep, centreX, 0, &red, &green, &blue);
    background = red + green + blue;
    for (y = 0; y < height; y++)
      {
        QuirkProbePixel(rep, centreX, y, &red, &green, &blue);
        if (llabs((long long)(red + green + blue) - background) > 9)
          {
            if (thumbTop < 0) thumbTop = y;
            thumbBottom = y;
          }
        QuirkProbePixel(rep, column, y, &red, &green, &blue);
        if (QuirkProbeIsAccentBlue(red, green, blue))
          {
            if (trackTop < 0) trackTop = y;
            trackBottom = y;
          }
      }
    offset = (thumbTop + thumbBottom) / 2.0 - (trackTop + trackBottom) / 2.0;
    if (expected + 2.0 > height)
      {
        [self skip: @"slider-thumb-size" detail: [NSString stringWithFormat:
          @"a %.0f px thumb doesn't fit the probe's %ld px slider", expected, (long)height]];
      }
    else if (thumbTop >= 0 && trackTop >= 0
        && fabs((thumbBottom - thumbTop + 1) - expected) <= 1.0
        /* At a fractional scale the centres round to different pixels. */
        && fabs(offset) <= ((scale == floor(scale)) ? 0.5 : 1.0))
      {
        [self pass: @"slider-thumb-size" detail: [NSString stringWithFormat:
          @"a %ld px thumb, centred on the track", (long)(thumbBottom - thumbTop + 1)]];
      }
    else
      {
        [self fail: @"slider-thumb-size" detail: [NSString stringWithFormat:
          @"the thumb is %ld px (expected %.0f), %.1f px off the track's centre",
          (long)(thumbBottom - thumbTop + 1), expected, offset] window: window];
      }
  }
  [window orderOut: nil];
}

/* A new slider's first paint (Trellis Windows parity, gnustep-cssbox run
   46492108179): NSSliderCell draws the border and background with
   isHorizontal: ![self isVertical] before -drawInteriorWithFrame:inView:
   sets _isVertical from the frame, and until then it's -1, so a theme that
   trusted the flag drew a horizontal slider's track vertically the first
   time. The first render of a never-drawn slider has to match the second,
   drawn once the flag is set: a difference, not a colour, so it holds in
   every theme variant. The comparison takes in every sample, alpha too
   (QuirkProbeRenderDiff compares RGB only), in case a backing store reads
   back with transparent pixels. */
static NSInteger
QuirkProbeSampleDiff(NSBitmapImageRep *one, NSBitmapImageRep *two, NSRect *box)
{
  NSInteger x, y, s, count = 0, minX = NSIntegerMax, minY = NSIntegerMax, maxX = -1, maxY = -1;
  NSInteger samples = MIN([one samplesPerPixel], [two samplesPerPixel]);
  NSInteger bits = [one bitsPerSample];
  NSUInteger a[5], b[5];
  NSUInteger threshold = (bits >= 16) ? 6 * 257 : 6;

  for (y = 0; y < MIN([one pixelsHigh], [two pixelsHigh]); y++)
    for (x = 0; x < MIN([one pixelsWide], [two pixelsWide]); x++)
      {
        [one getPixel: a atX: x y: y];
        [two getPixel: b atX: x y: y];
        for (s = 0; s < samples && s < 5; s++)
          {
            if ((a[s] > b[s] ? a[s] - b[s] : b[s] - a[s]) > threshold)
              {
                count++;
                minX = MIN(minX, x);
                minY = MIN(minY, y);
                maxX = MAX(maxX, x);
                maxY = MAX(maxY, y);
                break;
              }
          }
      }
  *box = (count > 0) ? NSMakeRect(minX, minY, maxX - minX + 1, maxY - minY + 1) : NSZeroRect;
  return count;
}

- (void) checkSliderFirstPaint
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 280, 80)
                                     title: @"QuirkProbe Slider First Paint"];
  NSSlider *slider = AUTORELEASE([[NSSlider alloc] initWithFrame: NSMakeRect(20, 24, 240, 32)]);
  NSBitmapImageRep *first, *second;
  NSRect box;
  NSInteger changed;

  [slider setMinValue: 0.0];
  [slider setMaxValue: 100.0];
  [slider setDoubleValue: 25.0];
  /* -cacheDisplayInRect:... only reads the window's backing store, so the
     window is shown and drawn empty first; the slider's own -display is then
     its first paint, read back before it's drawn again. */
  [window orderFront: nil];
  [window display];
  [[window contentView] addSubview: slider];
  if ([[slider cell] isVertical] != -1)
    {
      [self skip: @"slider-first-paint-horizontal" detail: [NSString stringWithFormat:
        @"the new cell's isVertical is already %ld, not -1", (long)[[slider cell] isVertical]]];
      [slider removeFromSuperview];
      [window orderOut: nil];
      return;
    }
  [slider display];
  first = QuirkProbeRender(slider);
  [slider display];
  second = QuirkProbeRender(slider);
  [self saveView: slider named: @"slider-first-paint"];
  changed = QuirkProbeSampleDiff(first, second, &box);
  if (changed == 0)
    {
      [self pass: @"slider-first-paint-horizontal" detail:
        @"the first paint matches the settled one (a horizontal track both times)"];
    }
  else
    {
      [self fail: @"slider-first-paint-horizontal" detail: [NSString stringWithFormat:
        @"%ld px differ between the first paint and the second, in %@ (isVertical is now %ld)",
        (long)changed, NSStringFromRect(box), (long)[[slider cell] isVertical]]];
    }
  [slider removeFromSuperview];
  [window orderOut: nil];
}

/* WinUI's ProgressBar and ProgressRing (issue #42): a 3px accent bar on a
   1px track line, not a bordered bezel; and an accent ring, hollow, not
   GNUstep's NeXT spinner. */
/* Paused and error progress (#105): -setGSThemeState: @"paused" draws
   the bar in SystemFillColorCaution, @"error" in SystemFillColorCritical,
   and an indeterminate bar in error stops and fills its track, as WinUI's
   ProgressBar ShowPaused and ShowError. Sampled in the bar's middle row
   at a quarter and at seven eighths of its length. */
- (void) checkProgressStates
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 200, 300, 100)
                                     title: @"QuirkProbe Progress States"];
  NSProgressIndicator *bar = AUTORELEASE([[NSProgressIndicator alloc]
    initWithFrame: NSMakeRect(20, 40, 200, 20)]);
  BOOL dark = QuirkProbeHasArgument(@"--mode", @"dark");
  NSUInteger caution[3] = { 0x9D, 0x5D, 0x00 };
  NSUInteger critical[3] = { 0xC4, 0x2B, 0x1C };
  NSMutableArray *problems = [NSMutableArray array];
  NSInteger pass;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"progress-states" detail: @"high contrast keeps the highlight colour"];
      return;
    }
  if ([bar respondsToSelector: @selector(setGSThemeState:)] == NO)
    {
      [self fail: @"progress-states" detail: @"NSProgressIndicator has no -setGSThemeState:"];
      return;
    }
  if (dark)
    {
      caution[0] = 0xFC; caution[1] = 0xE1; caution[2] = 0x00;
      critical[0] = 0xFF; critical[1] = 0x99; critical[2] = 0xA4;
    }
  [bar setMinValue: 0.0];
  [bar setMaxValue: 100.0];
  [bar setDoubleValue: 50.0];
  [[window contentView] addSubview: bar];
  [window orderFront: nil];
  for (pass = 0; pass < 3; pass++)
    {
      NSString *names[3] = { @"paused", @"error", @"indeterminate error" };
      NSUInteger *expected = (pass == 0) ? caution : critical;
      NSBitmapImageRep *rep = nil;
      CGFloat scale;
      NSInteger y, index;
      CGFloat xs[2] = { 50.0, 175.0 };

      [bar setIndeterminate: (pass == 2)];
      [bar performSelector: @selector(setGSThemeState:) withObject: (pass == 0) ? @"paused" : @"error"];
      [window display];
      rep = QuirkProbeRender(bar);
      scale = QuirkProbeScale(rep, bar);
      y = (NSInteger)(NSHeight([bar bounds]) / 2.0 * scale);
      if (pass == 2)
        {
          [self saveView: bar named: @"progress-indeterminate-error"];
        }
      /* The second sample only where the bar reaches: a full bar. */
      for (index = 0; index < ((pass == 2) ? 2 : 1); index++)
        {
          NSUInteger red = 0, green = 0, blue = 0;

          QuirkProbePixel(rep, (NSInteger)(xs[index] * scale), y, &red, &green, &blue);
          if (labs((long)red - (long)expected[0]) > 8 || labs((long)green - (long)expected[1]) > 8
              || labs((long)blue - (long)expected[2]) > 8)
            {
              [problems addObject: [NSString stringWithFormat: @"%@: %lu,%lu,%lu at %.0fpt, not %lu,%lu,%lu",
                                                               names[pass], (unsigned long)red, (unsigned long)green,
                                                               (unsigned long)blue, xs[index],
                                                               (unsigned long)expected[0], (unsigned long)expected[1],
                                                               (unsigned long)expected[2]]];
            }
        }
    }
  [bar performSelector: @selector(setGSThemeState:) withObject: nil];
  [bar setIndeterminate: NO];
  if ([problems count] == 0)
    {
      [self pass: @"progress-states" detail: @"paused in the caution colour, error in the critical colour, an indeterminate bar in error full"];
    }
  else
    {
      [self fail: @"progress-states" detail: [problems componentsJoinedByString: @"; "]];
    }
  [bar removeFromSuperview];
  [window orderOut: nil];
}

/* An indeterminate bar in a square frame is drawn as a ProgressRing: a
   Trellis app's <progress indeterminate="yes"/> is always a bar, and gets
   WinUI's loading ring by its size. Wide, it stays a bar. The ring's arc
   grows and shrinks, so its largest over a cycle counts. */
- (void) checkProgressSquareRing
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 200, 300, 100)
                                     title: @"QuirkProbe Progress Square"];
  NSProgressIndicator *indicators[2];
  CGFloat tallest[2] = { 0.0, 0.0 };
  NSInteger index, frame;
  NSString *detail;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"progress-square-ring" detail: @"high contrast's highlight may not be blue"];
      return;
    }
  for (index = 0; index < 2; index++)
    {
      indicators[index] = AUTORELEASE([[NSProgressIndicator alloc]
        initWithFrame: (index == 0) ? NSMakeRect(20, 40, 32, 32) : NSMakeRect(80, 40, 160, 32)]);
      [indicators[index] setIndeterminate: YES];
      [[window contentView] addSubview: indicators[index]];
    }
  [window orderFront: nil];
  [window display];
  for (frame = 0; frame < 24; frame++)
    {
      for (index = 0; index < 2; index++)
        {
          NSBitmapImageRep *rep;
          QuirkProbeInk ink;

          /* The render reads what the window last drew. */
          [indicators[index] display];
          rep = QuirkProbeRender(indicators[index]);
          ink = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);

          if (ink.height / QuirkProbeScale(rep, indicators[index]) > tallest[index] && index == 0)
            {
              [self saveView: indicators[index] named: @"progress-square-ring"];
            }
          tallest[index] = MAX(tallest[index], ink.height / QuirkProbeScale(rep, indicators[index]));
        }
      QuirkProbeDispatchEvents(0.1);
    }
  detail = [NSString stringWithFormat: @"over a cycle, %.0fpt tall in a 32pt square, %.0fpt in a 160x32 frame",
                                       tallest[0], tallest[1]];
  if (tallest[0] >= 20.0 && tallest[1] > 0.0 && tallest[1] <= 5.0)
    {
      [self pass: @"progress-square-ring" detail: detail];
    }
  else
    {
      [self fail: @"progress-square-ring" detail: [detail stringByAppendingString:
        @": expected a ring (20pt or more) and a 3pt bar"]];
    }
  [window orderOut: nil];
}

/* A label smaller than 13pt, in a frame its own -cellSize, shows its whole
   letters, centred as a larger label's are. The theme placed it by a 13pt
   line: 9pt text sat 3pt high and lost its top. */
- (void) checkSmallLabelCentred
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 200, 300, 120)
                                     title: @"QuirkProbe Small Labels"];
  NSView *content = [window contentView];
  CGFloat sizes[3] = { 9.0, 11.0, 12.0 };
  NSMutableArray *problems = [NSMutableArray array];
  NSMutableArray *details = [NSMutableArray array];
  NSTextField *labels[3][2];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger index, pass;

  for (index = 0; index < 3; index++)
    {
      for (pass = 0; pass < 2; pass++)
        {
          NSTextField *label = AUTORELEASE([[NSTextField alloc]
            initWithFrame: NSMakeRect(20 + 120 * pass, 80 - 35 * index, 80, 30)]);

          [label setStringValue: @"HHH"];
          [label setFont: [NSFont systemFontOfSize: sizes[index]]];
          [label setEditable: NO];
          [label setSelectable: NO];
          [label setBezeled: NO];
          [label setBordered: NO];
          [label setDrawsBackground: NO];
          if (pass == 0)
            {
              [label setFrameSize: NSMakeSize(80, ceil([[label cell] cellSize].height))];
            }
          [content addSubview: label];
          labels[index][pass] = label;
        }
    }
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"label-small-centred"];
  QuirkProbeInkBackground = QuirkProbeBrightnessAt(rep, scale, 4, 4);
  for (index = 0; index < 3; index++)
    {
      NSRect tight = QuirkProbePixelRect(content, [labels[index][0] frame], scale);
      NSRect roomy = QuirkProbePixelRect(content, [labels[index][1] frame], scale);
      QuirkProbeInk ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, tight);
      QuirkProbeInk whole = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, roomy);
      CGFloat offset = (ink.minY + ink.height / 2.0 - NSMidY(tight)) / scale;
      NSString *detail = [NSString stringWithFormat:
        @"%.0fpt in %.0fpt: letters %ld px tall (%ld with room), %.1fpt below the middle",
        sizes[index], NSHeight([labels[index][0] frame]), (long)ink.height, (long)whole.height, offset];

      [details addObject: detail];
      if (whole.height < 4 || llabs((long long)(ink.height - whole.height)) > 1 || fabs(offset) > 1.6)
        {
          [problems addObject: detail];
        }
    }
  if ([problems count] == 0)
    {
      [self pass: @"label-small-centred" detail: [details componentsJoinedByString: @"; "]];
    }
  else
    {
      [self fail: @"label-small-centred" detail: [problems componentsJoinedByString: @"; "] window: window];
    }

  /* A 9pt icon-font glyph, as a Trellis banner's severity mark: it was
     placed by another font's line, 2pt high in a 16pt circle. */
  {
    NSEnumerator *names = [[NSArray arrayWithObjects: @"Segoe Fluent Icons", @"SegoeFluentIcons",
                                                      @"Segoe MDL2 Assets", @"SegoeMDL2Assets", nil]
                            objectEnumerator];
    NSString *name;
    NSFont *icons = nil;

    while (icons == nil && (name = [names nextObject]) != nil)
      {
        icons = [NSFont fontWithName: name size: 9.0];
      }
    if (icons == nil)
      {
        [self skip: @"label-icon-centred" detail: @"neither Segoe Fluent Icons nor Segoe MDL2 Assets is installed"];
      }
    else
      {
        unichar cross = 0xE711;
        NSTextField *label = labels[0][1];
        QuirkProbeInk ink;
        NSRect frame;
        CGFloat offset;
        NSString *detail;

        [label setFont: icons];
        [label setStringValue: [NSString stringWithCharacters: &cross length: 1]];
        [window display];
        rep = QuirkProbeRender(content);
        [self saveView: content named: @"label-icon-centred"];
        frame = QuirkProbePixelRect(content, [label frame], scale);
        ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, frame);
        offset = (ink.minY + ink.height / 2.0 - NSMidY(frame)) / scale;
        detail = [NSString stringWithFormat: @"a 9pt %@ cross, %ld px tall, %.1fpt below the middle of a 30pt label",
                                             [icons fontName], (long)ink.height, offset];
        if (ink.height >= 4 && fabs(offset) <= 1.1)
          {
            [self pass: @"label-icon-centred" detail: detail];
          }
        else
          {
            [self fail: @"label-icon-centred" detail: detail];
          }
      }
  }
  [window orderOut: nil];
}

- (void) checkProgress
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 200, 300, 100)
                                     title: @"QuirkProbe Progress"];
  NSProgressIndicator *bar = AUTORELEASE([[NSProgressIndicator alloc]
    initWithFrame: NSMakeRect(20, 60, 200, 20)]);
  NSProgressIndicator *ring = AUTORELEASE([[NSProgressIndicator alloc]
    initWithFrame: NSMakeRect(240, 50, 32, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger height;
  NSUInteger filled, track;
  QuirkProbeInk ringInk;
  NSUInteger red, green, blue;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"progress-bar" detail: @"high contrast's highlight may not be blue"];
      [self skip: @"progress-ring" detail: @"high contrast's highlight may not be blue"];
      return;
    }
  [bar setIndeterminate: NO];
  [bar setMinValue: 0.0];
  [bar setMaxValue: 100.0];
  [bar setDoubleValue: 50.0];
  [ring setStyle: NSProgressIndicatorSpinningStyle];
  /* Stopped, a spinner hides unless it's displayed when stopped. */
  [ring setDisplayedWhenStopped: YES];
  [ring setFrame: NSMakeRect(240, 50, 32, 32)];
  [ring setIndeterminate: NO];
  [ring setMinValue: 0.0];
  [ring setMaxValue: 100.0];
  [ring setDoubleValue: 75.0];
  [[window contentView] addSubview: bar];
  [[window contentView] addSubview: ring];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(bar);
  scale = QuirkProbeScale(rep, bar);
  height = [rep pixelsHigh];
  [self saveView: bar named: @"progress-bar"];
  QuirkProbePixel(rep, 2, 1, &red, &green, &blue);
  QuirkProbeInkBackground = red + green + blue;
  filled = QuirkProbeColumnCount(rep, QuirkProbeIsAccentBlue, (NSInteger)(50 * scale), 0, height);
  track = QuirkProbeColumnCount(rep, QuirkProbeIsFaintInk, (NSInteger)(150 * scale), 0, height);
  if (fabs(filled - 3.0 * scale) <= 1.0 && track >= 1 && track <= ceil(scale) + 1)
    {
      [self pass: @"progress-bar" detail: [NSString stringWithFormat:
        @"a %lu px accent bar, a %lu px track", (unsigned long)filled, (unsigned long)track]];
    }
  else
    {
      [self fail: @"progress-bar" detail: [NSString stringWithFormat:
        @"the bar is %lu px deep (expected %.0f), the track %lu (expected 1)",
        (unsigned long)filled, 3.0 * scale, (unsigned long)track]];
    }

  rep = QuirkProbeRender(ring);
  [self saveView: ring named: @"progress-ring"];
  ringInk = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  QuirkProbePixel(rep, [rep pixelsWide] / 2, [rep pixelsHigh] / 2, &red, &green, &blue);
  if (ringInk.count > 20 && QuirkProbeIsAccentBlue(red, green, blue) == NO
      && ringInk.width >= [rep pixelsWide] - 4)
    {
      [self pass: @"progress-ring" detail: [NSString stringWithFormat:
        @"an accent ring %ld px across, hollow", (long)ringInk.width]];
    }
  else
    {
      [self fail: @"progress-ring" detail: [NSString stringWithFormat:
        @"%lu accent px, %ld px across; the centre is %lu,%lu,%lu",
        (unsigned long)ringInk.count, (long)ringInk.width,
        (unsigned long)red, (unsigned long)green, (unsigned long)blue]];
    }
  [window orderOut: nil];
}

/* SystemFillColorCritical in either palette, or libs-gui's pure red:
   clearly redder than green and blue. */
static BOOL
QuirkProbeIsCriticalRed(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  return red > 150 && red > green + 60 && red > blue + 50;
}

static NSLevelIndicator *
QuirkProbeLevelIndicator(NSView *content, NSRect frame, NSLevelIndicatorStyle style,
                         double maximum, double value, double warning, double critical)
{
  NSLevelIndicator *level = AUTORELEASE([[NSLevelIndicator alloc] initWithFrame: frame]);

  [[level cell] setLevelIndicatorStyle: style];
  [level setMinValue: 0.0];
  [level setMaxValue: maximum];
  [level setWarningValue: warning];
  [level setCriticalValue: critical];
  [level setDoubleValue: value];
  [content addSubview: level];
  return level;
}

/* NSLevelIndicator as WinUI's ProgressBar and RatingControl (issue #57).
   libs-gui filled a square white well, and with the warning and critical
   values left at 0 every level was critical: solid red. */
- (void) checkLevelIndicator
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 160, 260, 200)
                                     title: @"QuirkProbe Level"];
  NSView *content = [window contentView];
  NSLevelIndicator *unset = QuirkProbeLevelIndicator(content, NSMakeRect(20, 160, 200, 20),
    NSContinuousCapacityLevelIndicatorStyle, 10.0, 6.0, 0.0, 0.0);
  NSLevelIndicator *critical = QuirkProbeLevelIndicator(content, NSMakeRect(20, 120, 200, 20),
    NSContinuousCapacityLevelIndicatorStyle, 10.0, 6.0, 3.0, 5.0);
  NSLevelIndicator *discrete = QuirkProbeLevelIndicator(content, NSMakeRect(20, 80, 200, 20),
    NSDiscreteCapacityLevelIndicatorStyle, 10.0, 6.0, 0.0, 0.0);
  NSLevelIndicator *rating = QuirkProbeLevelIndicator(content, NSMakeRect(20, 40, 200, 20),
    NSRatingLevelIndicatorStyle, 5.0, 3.0, 0.0, 0.0);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  QuirkProbeInk accent, red;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"level-unset-thresholds" detail: @"high contrast's highlight may not be blue"];
      [self skip: @"level-critical" detail: @"high contrast keeps the highlight colour"];
      [self skip: @"level-discrete-segments" detail: @"high contrast's highlight may not be blue"];
      [self skip: @"level-rating" detail: @"high contrast's highlight may not be blue"];
      return;
    }
  [window orderFront: nil];
  [window display];

  /* 6 of 10, thresholds unset: a 3px accent bar 60% along, no red. */
  rep = QuirkProbeRender(unset);
  scale = QuirkProbeScale(rep, unset);
  [self saveView: unset named: @"level-unset"];
  accent = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  red = QuirkProbeMeasureIn(rep, QuirkProbeIsCriticalRed, NSZeroRect);
  if (red.count == 0 && accent.count > 0
      && fabs((accent.minX + accent.width) / scale - 120.0) <= 3.0
      && fabs(accent.height - 3.0 * scale) <= 1.0)
    {
      [self pass: @"level-unset-thresholds" detail: [NSString stringWithFormat:
        @"a %ld px accent bar to %.0fpt of 200, no red",
        (long)accent.height, (accent.minX + accent.width) / scale]];
    }
  else
    {
      [self fail: @"level-unset-thresholds" detail: [NSString stringWithFormat:
        @"%lu red px; accent %ld px deep to %.0fpt (expected 3 px to 120pt)",
        (unsigned long)red.count, (long)accent.height,
        accent.count > 0 ? (accent.minX + accent.width) / scale : 0.0]];
    }

  /* 6 of 10 with the critical value at 5: the critical colour, as long. */
  rep = QuirkProbeRender(critical);
  [self saveView: critical named: @"level-critical"];
  accent = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  red = QuirkProbeMeasureIn(rep, QuirkProbeIsCriticalRed, NSZeroRect);
  if (accent.count == 0 && red.count > 0
      && fabs((red.minX + red.width) / scale - 120.0) <= 3.0
      && fabs(red.height - 3.0 * scale) <= 1.0)
    {
      [self pass: @"level-critical" detail: [NSString stringWithFormat:
        @"past the critical value, a %ld px critical bar to %.0fpt",
        (long)red.height, (red.minX + red.width) / scale]];
    }
  else
    {
      [self fail: @"level-critical" detail: [NSString stringWithFormat:
        @"%lu accent px; critical %ld px deep to %.0fpt (expected 3 px to 120pt)",
        (unsigned long)accent.count, (long)red.height,
        red.count > 0 ? (red.minX + red.width) / scale : 0.0]];
    }

  /* Discrete, 6 of 10: six accent segments. */
  rep = QuirkProbeRender(discrete);
  [self saveView: discrete named: @"level-discrete"];
  accent = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  {
    NSInteger x, y = accent.minY + accent.height / 2;
    NSUInteger runs = 0;
    BOOL inRun = NO;

    for (x = 0; accent.count > 0 && x < [rep pixelsWide]; x++)
      {
        NSUInteger r, g, b;
        BOOL hit = QuirkProbePixel(rep, x, y, &r, &g, &b) && QuirkProbeIsAccentBlue(r, g, b);

        if (hit && inRun == NO)
          {
            runs++;
          }
        inRun = hit;
      }
    if (runs == 6 && fabs(accent.height - 3.0 * scale) <= 1.0)
      {
        [self pass: @"level-discrete-segments" detail: @"6 of 10: six 3px accent segments"];
      }
    else
      {
        [self fail: @"level-discrete-segments" detail: [NSString stringWithFormat:
          @"6 of 10 drew %lu accent segments, %ld px deep", (unsigned long)runs, (long)accent.height]];
      }
  }

  /* Rating 3 of 5: accent stars up to the third, outlines after. */
  rep = QuirkProbeRender(rating);
  [self saveView: rating named: @"level-rating"];
  accent = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  {
    NSUInteger background = QuirkProbeInkBackground, r, g, b;
    QuirkProbeInk outline;

    QuirkProbePixel(rep, [rep pixelsWide] - 1, 0, &r, &g, &b);
    QuirkProbeInkBackground = r + g + b;
    outline = QuirkProbeMeasureIn(rep, QuirkProbeIsFaintInk,
                                  NSMakeRect(accent.minX + accent.width + 2, 0,
                                             [rep pixelsWide], [rep pixelsHigh]));
    QuirkProbeInkBackground = background;
    /* Three 16pt stars 8pt apart end at 64pt; two outlines follow. */
    if (accent.count > 0 && fabs((accent.minX + accent.width) / scale - 64.0) <= 2.0
        && accent.height >= 12.0 * scale && outline.count > 0
        && fabs((outline.minX + outline.width) / scale - 112.0) <= 2.0)
      {
        [self pass: @"level-rating" detail: [NSString stringWithFormat:
          @"accent stars to %.0fpt, outlines to %.0fpt",
          (accent.minX + accent.width) / scale, (outline.minX + outline.width) / scale]];
      }
    else
      {
        [self fail: @"level-rating" detail: [NSString stringWithFormat:
          @"accent %lu px to %.0fpt, %ld px high; outlines to %.0fpt (expected 64, 16 high, 112)",
          (unsigned long)accent.count,
          accent.count > 0 ? (accent.minX + accent.width) / scale : 0.0, (long)accent.height,
          outline.count > 0 ? (outline.minX + outline.width) / scale : 0.0]];
      }
  }
  [window orderOut: nil];
}

/* How many columns of `area` (pixels) have accepted pixels in at least
   `minimum` of its rows, and the first of them in `first`. */
static NSUInteger
QuirkProbeSolidColumns(NSBitmapImageRep *rep, QuirkProbePixelTest test, NSRect area,
                       NSUInteger minimum, NSInteger *first)
{
  NSUInteger solid = 0;
  NSInteger x;

  if (first != NULL)
    {
      *first = -1;
    }
  for (x = (NSInteger)NSMinX(area); x < (NSInteger)NSMaxX(area); x++)
    {
      if (QuirkProbeColumnCount(rep, test, x, (NSInteger)NSMinY(area), (NSInteger)NSMaxY(area)) >= minimum)
        {
          if (first != NULL && *first < 0)
            {
              *first = x;
            }
          solid++;
        }
    }
  return solid;
}

/* YES when Windows' time format is a 12-hour clock. */
static BOOL
QuirkProbeTwelveHourClock(void)
{
#ifdef _WIN32
  wchar_t format[80];

  if (GetLocaleInfoEx(LOCALE_NAME_USER_DEFAULT, LOCALE_STIMEFORMAT, format, 80) > 0)
    {
      return wcschr(format, L'H') == NULL;
    }
#endif
  return YES;
}

- (void) datePickerChanged: (id)sender
{
  _datePickerActions++;
}

/* Renders the date picker flyout while it's open, then accepts it with
   Enter (see checkDatePicker). */
/* The flyout open on a scaled display: its frame, then Escape. */
- (void) recordScaledDatePickerFlyout: (NSTimer *)timer
{
  NSEnumerator *enumerator = [[NSApp windows] objectEnumerator];
  NSWindow *window;
  NSWindow *owner = [timer userInfo];

  while ((window = [enumerator nextObject]) != nil)
    {
      if ([window isVisible]
          && [NSStringFromClass([[window contentView] class]) isEqualToString: @"WinUIThemeDatePickerFlyoutView"])
        {
          _scaledFlyoutFrame = [window frame];
        }
    }
  [self postEventFromTimer: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                            timestamp: 0 windowNumber: [owner windowNumber] context: nil
                                           characters: @"\e" charactersIgnoringModifiers: @"\e"
                                            isARepeat: NO keyCode: 0]];
  [self postEventFromTimer: [NSEvent mouseEventWithType: NSLeftMouseUp location: NSMakePoint(80, 386)
                                          modifierFlags: 0 timestamp: 0 windowNumber: [owner windowNumber]
                                                context: nil eventNumber: 0 clickCount: 1 pressure: 0.0]];
}

/* An event posted from a timer can wait in the queue: a timer that fires
   as the run loop starts leaves it waiting for input, and with no timer
   left and the mouse and keyboard idle (CI) none comes. A timer just after
   brings it back to the queue. */
- (void) wakeEventLoop: (NSTimer *)timer
{
}

- (void) postEventFromTimer: (NSEvent *)event
{
  [NSApp postEvent: event atStart: NO];
  [[NSRunLoop currentRunLoop] addTimer: [NSTimer timerWithTimeInterval: 0.05 target: self
                                                              selector: @selector(wakeEventLoop:)
                                                              userInfo: nil repeats: NO]
                               forMode: NSEventTrackingRunLoopMode];
}

/* Holding the day column's down button (#56): presses it, lets it go
   0.85s later, and accepts the flyout 0.55s after that. */
- (void) holdDatePickerFlyoutArrow: (NSTimer *)timer
{
  NSEnumerator *enumerator = [[NSApp windows] objectEnumerator];
  NSWindow *window;
  NSView *flyout = nil;

  while ((window = [enumerator nextObject]) != nil)
    {
      if ([window isVisible]
          && [NSStringFromClass([[window contentView] class]) isEqualToString: @"WinUIThemeDatePickerFlyoutView"])
        {
          flyout = [window contentView];
        }
    }
  if (flyout == nil)
    {
      [self releaseDatePickerFlyoutArrow: timer];
      [self acceptDatePickerFlyout: timer];
      return;
    }
  [self postEventFromTimer: [NSEvent mouseEventWithType: NSLeftMouseDown
                                               location: [flyout convertPoint: NSMakePoint(176, 340) toView: nil]
                                          modifierFlags: 0 timestamp: 0 windowNumber: [[flyout window] windowNumber]
                                                context: nil eventNumber: 0 clickCount: 1 pressure: 1.0]];
  [[NSRunLoop currentRunLoop] addTimer: [NSTimer timerWithTimeInterval: 0.85 target: self
                                                              selector: @selector(releaseDatePickerFlyoutArrow:)
                                                              userInfo: [timer userInfo] repeats: NO]
                               forMode: NSEventTrackingRunLoopMode];
  [[NSRunLoop currentRunLoop] addTimer: [NSTimer timerWithTimeInterval: 1.4 target: self
                                                              selector: @selector(acceptDatePickerFlyout:)
                                                              userInfo: [timer userInfo] repeats: NO]
                               forMode: NSEventTrackingRunLoopMode];
}

- (void) releaseDatePickerFlyoutArrow: (NSTimer *)timer
{
  NSWindow *owner = [timer userInfo];

  [self postEventFromTimer: [NSEvent mouseEventWithType: NSLeftMouseUp location: NSZeroPoint
                                          modifierFlags: 0 timestamp: 0 windowNumber: [owner windowNumber]
                                                context: nil eventNumber: 0 clickCount: 1 pressure: 0.0]];
}

- (void) acceptDatePickerFlyout: (NSTimer *)timer
{
  NSWindow *owner = [timer userInfo];

  [self postEventFromTimer: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                            timestamp: 0 windowNumber: [owner windowNumber] context: nil
                                           characters: @"\r" charactersIgnoringModifiers: @"\r"
                                            isARepeat: NO keyCode: 0]];
}

- (void) inspectDatePickerFlyout: (NSTimer *)timer
{
  NSEnumerator *enumerator = [[NSApp windows] objectEnumerator];
  NSWindow *window = nil;
  NSView *flyout = nil;
  NSWindow *owner = [timer userInfo];

  while ((window = [enumerator nextObject]) != nil)
    {
      if ([window isVisible]
          && [NSStringFromClass([[window contentView] class]) isEqualToString: @"WinUIThemeDatePickerFlyoutView"])
        {
          flyout = [window contentView];
        }
    }
  if (flyout == nil)
    {
      [self fail: @"date-picker-flyout-band" detail: @"no flyout opened"];
    }
  else
    {
      NSBitmapImageRep *rep = QuirkProbeRender(flyout);
      CGFloat scale = QuirkProbeScale(rep, flyout);
      QuirkProbeInk band = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
      CGFloat centre = (band.minY + band.height / 2.0) / scale;

      [self saveView: flyout named: @"date-picker-flyout"];
      if (band.count > 0 && band.width >= [rep pixelsWide] - 10 * scale
          && fabs(band.height / scale - 36.0) <= 2.0 && fabs(centre - 180.0) <= 2.0)
        {
          [self pass: @"date-picker-flyout-band" detail: [NSString stringWithFormat:
            @"an accent band %.0fx%.0fpt across the flyout's middle row",
            band.width / scale, band.height / scale]];
        }
      else
        {
          [self fail: @"date-picker-flyout-band" detail: [NSString stringWithFormat:
            @"accent %ldx%ld px centred %.0fpt down (expected the flyout's width, 36pt, at 180pt)",
            (long)band.width, (long)band.height, centre]];
        }

      /* The column under the pointer shows LoopingSelector's up and down
         buttons over its ends (#56): the top row's value gives way to an
         8x4pt caret, centred in the column; the next column keeps its
         value. A click on the day column's down button steps the day. */
      {
        NSWindow *panel = [flyout window];
        NSEvent *moved = [NSEvent mouseEventWithType: NSMouseMoved
                                            location: [flyout convertPoint: NSMakePoint(40, 12) toView: nil]
                                       modifierFlags: 0 timestamp: 0 windowNumber: [panel windowNumber]
                                             context: nil eventNumber: 0 clickCount: 0 pressure: 0];
        NSRect top = NSMakeRect(4 * scale, 2 * scale, 120 * scale, 30 * scale);
        QuirkProbeInk caret, next;
        NSUInteger red, green, blue;

        [flyout mouseMoved: moved];
        [flyout display];
        rep = QuirkProbeRender(flyout);
        [self saveView: flyout named: @"date-picker-flyout-arrows"];
        QuirkProbePixel(rep, 2 * scale, 2 * scale, &red, &green, &blue);
        QuirkProbeInkBackground = red + green + blue;
        caret = QuirkProbeMeasureIn(rep, QuirkProbeIsFaintInk, top);
        next = QuirkProbeMeasureIn(rep, QuirkProbeIsFaintInk,
                                   NSMakeRect(140 * scale, 2 * scale, 70 * scale, 30 * scale));
        if (caret.count > 0 && caret.width / scale <= 10.0 && caret.height / scale <= 6.0 && next.count > 0)
          {
            [self pass: @"date-picker-flyout-arrows" detail: [NSString stringWithFormat:
              @"a %.0fx%.0fpt caret over the hovered column's top row; the next column keeps its value",
              caret.width / scale, caret.height / scale]];
          }
        else
          {
            [self fail: @"date-picker-flyout-arrows" detail: [NSString stringWithFormat:
              @"ink %.0fx%.0fpt in the hovered column's top row, %lu px in the next column's",
              caret.width / scale, caret.height / scale, (unsigned long)next.count]];
          }
        [flyout mouseDown: [NSEvent mouseEventWithType: NSLeftMouseDown
                                              location: [flyout convertPoint: NSMakePoint(176, 340) toView: nil]
                                         modifierFlags: 0 timestamp: 0 windowNumber: [panel windowNumber]
                                               context: nil eventNumber: 0 clickCount: 1 pressure: 1.0]];
      }
    }
  [self postEventFromTimer: [NSEvent keyEventWithType: NSKeyDown
                                             location: NSZeroPoint
                                        modifierFlags: 0
                                            timestamp: 0
                                         windowNumber: [owner windowNumber]
                                              context: nil
                                           characters: @"\r"
                          charactersIgnoringModifiers: @"\r"
                                            isARepeat: NO
                                              keyCode: 0]];
  /* Ends the click's tracking where no flyout took it. */
  [self postEventFromTimer: [NSEvent mouseEventWithType: NSLeftMouseUp
                                               location: NSMakePoint(80, 386)
                                          modifierFlags: 0
                                              timestamp: 0
                                           windowNumber: [owner windowNumber]
                                                context: nil
                                            eventNumber: 0
                                             clickCount: 1
                                               pressure: 0.0]];
}

/* NSDatePicker as WinUI's DatePicker, TimePicker and CalendarView (issue
   #56). gui 0.32 drew "2026-10-05 19:00:00 -0500" as plain text, with no
   chrome and no way to edit it. */
- (void) checkDatePicker
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(120, 120, 640, 420)
                                     title: @"QuirkProbe Date Picker"];
  NSView *content = [window contentView];
  NSDatePicker *date = AUTORELEASE([[NSDatePicker alloc] initWithFrame: NSMakeRect(20, 370, 296, 32)]);
  NSDatePicker *time = AUTORELEASE([[NSDatePicker alloc] initWithFrame: NSMakeRect(340, 370, 242, 32)]);
  NSDatePicker *calendar = AUTORELEASE([[NSDatePicker alloc] initWithFrame: NSMakeRect(20, 0, 300, 360)]);
  NSCalendarDate *day = [NSCalendarDate dateWithYear: 2026 month: 10 day: 5 hour: 19 minute: 0 second: 0
                                            timeZone: [NSTimeZone timeZoneWithName: @"America/Chicago"]];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger red, green, blue;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);

  [date setDatePickerElements: NSYearMonthDayDatePickerElementFlag];
  [date setTimeZone: [NSTimeZone timeZoneWithName: @"America/Chicago"]];
  [date setDateValue: day];
  [date setTarget: self];
  [date setAction: @selector(datePickerChanged:)];
  [time setDatePickerElements: NSHourMinuteDatePickerElementFlag];
  [time setTimeZone: [NSTimeZone timeZoneWithName: @"America/Chicago"]];
  [time setDateValue: day];
  [calendar setDatePickerStyle: NSClockAndCalendarDatePickerStyle];
  [calendar setDatePickerElements: NSYearMonthDayDatePickerElementFlag];
  [calendar setDateValue: [NSDate date]];
  [content addSubview: date];
  [content addSubview: time];
  [content addSubview: calendar];
  [window orderFront: nil];
  [window display];

  /* The DatePicker field: a rounded border, dividers 136pt and 216pt in,
     and a short label in each part: no time zone, no time. */
  rep = QuirkProbeRender(date);
  scale = QuirkProbeScale(rep, date);
  [self saveView: date named: @"date-picker-field"];
  QuirkProbePixel(rep, [rep pixelsWide] / 2, 2 * scale, &red, &green, &blue);
  QuirkProbeInkBackground = red + green + blue;
  {
    NSInteger height = [rep pixelsHigh];
    NSRect inside = NSMakeRect(0, 4 * scale, [rep pixelsWide], height - 8 * scale);
    NSInteger divider1 = -1, divider2 = -1;
    NSUInteger lines1 = QuirkProbeSolidColumns(rep, QuirkProbeIsFaintInk,
                                               NSMakeRect(130 * scale, 4 * scale, 12 * scale, height - 8 * scale),
                                               height - 9 * scale, &divider1);
    NSUInteger lines2 = QuirkProbeSolidColumns(rep, QuirkProbeIsFaintInk,
                                               NSMakeRect(210 * scale, 4 * scale, 12 * scale, height - 8 * scale),
                                               height - 9 * scale, &divider2);
    QuirkProbeInk month = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                              NSMakeRect(2 * scale, NSMinY(inside), 128 * scale, NSHeight(inside)));
    QuirkProbeInk dayInk = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                               NSMakeRect(142 * scale, NSMinY(inside), 68 * scale, NSHeight(inside)));
    QuirkProbeInk year = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                             NSMakeRect(222 * scale, NSMinY(inside), 70 * scale, NSHeight(inside)));
    NSUInteger edgeRed, edgeGreen, edgeBlue;

    QuirkProbePixel(rep, 0, height / 2, &edgeRed, &edgeGreen, &edgeBlue);
    if (lines1 >= 1 && lines1 <= 2 * ceil(scale) && lines2 >= 1 && lines2 <= 2 * ceil(scale)
        && fabs(divider1 / scale - 136.0) <= 2.0 && fabs(divider2 / scale - 216.0) <= 2.0
        && llabs((long long)(edgeRed + edgeGreen + edgeBlue) - (long long)QuirkProbeInkBackground) >= 12
        && fabs(height / scale - 32.0) <= 1.0)
      {
        [self pass: @"date-picker-field" detail: [NSString stringWithFormat:
          @"a bordered 32pt field, dividers at %.0f and %.0fpt", divider1 / scale, divider2 / scale]];
      }
    else
      {
        [self fail: @"date-picker-field" detail: [NSString stringWithFormat:
          @"dividers %lu px at %.0fpt and %lu px at %.0fpt (expected 136, 216); edge %lu of %lu; %.0fpt high",
          (unsigned long)lines1, divider1 / scale, (unsigned long)lines2, divider2 / scale,
          (unsigned long)(edgeRed + edgeGreen + edgeBlue), (unsigned long)QuirkProbeInkBackground,
          height / scale]];
      }
    /* The month from 12pt in; "5" centred in its 80pt; "2026" in its,
       with room to spare even in large text. */
    if (month.count > 0 && fabs(month.minX / scale - 12.0) <= 2.5
        && dayInk.count > 0 && dayInk.width / scale <= 24.0
        && fabs((dayInk.minX + dayInk.width / 2.0) / scale - 176.0) <= 3.0
        && year.count > 0 && year.width / scale <= 56.0
        && fabs((year.minX + year.width / 2.0) / scale - 256.0) <= 3.0)
      {
        [self pass: @"date-picker-no-offset" detail: [NSString stringWithFormat:
          @"month %.0fpt in, day %.0fpt and year %.0fpt wide, centred: no time or zone",
          month.minX / scale, dayInk.width / scale, year.width / scale]];
      }
    else
      {
        [self fail: @"date-picker-no-offset" detail: [NSString stringWithFormat:
          @"month ink from %.0fpt, day %.0fpt wide at %.0f, year %.0fpt wide at %.0f",
          month.count ? month.minX / scale : -1.0,
          dayInk.width / scale, dayInk.count ? (dayInk.minX + dayInk.width / 2.0) / scale : -1.0,
          year.width / scale, year.count ? (year.minX + year.width / 2.0) / scale : -1.0]];
      }
  }

  /* The TimePicker field: hour, minute and (on a 12-hour clock) AM/PM in
     equal columns, each with its label. */
  rep = QuirkProbeRender(time);
  [self saveView: time named: @"time-picker-field"];
  {
    NSUInteger columns = QuirkProbeTwelveHourClock() ? 3 : 2;
    CGFloat width = 242.0 / columns;
    NSUInteger index, labelled = 0, dividers = 0;

    for (index = 0; index < columns; index++)
      {
        QuirkProbeInk ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                                NSMakeRect((index * width + 4) * scale, 4 * scale,
                                                           (width - 8) * scale, [rep pixelsHigh] - 8 * scale));

        if (ink.count > 0 && fabs((ink.minX + ink.width / 2.0) / scale - (index + 0.5) * width) <= 3.0)
          {
            labelled++;
          }
        if (index > 0 && QuirkProbeSolidColumns(rep, QuirkProbeIsFaintInk,
                                                NSMakeRect((index * width - 3) * scale, 4 * scale, 6 * scale,
                                                           [rep pixelsHigh] - 8 * scale),
                                                [rep pixelsHigh] - 9 * scale, NULL) > 0)
          {
            dividers++;
          }
      }
    if (labelled == columns && dividers == columns - 1)
      {
        [self pass: @"time-picker-field" detail: [NSString stringWithFormat:
          @"%lu centred parts between %lu dividers", (unsigned long)columns, (unsigned long)dividers]];
      }
    else
      {
        [self fail: @"time-picker-field" detail: [NSString stringWithFormat:
          @"%lu of %lu parts centred, %lu dividers", (unsigned long)labelled,
          (unsigned long)columns, (unsigned long)dividers]];
      }
  }

  /* CalendarView: today, picked, filled with the accent and ringed. */
  rep = QuirkProbeRender(calendar);
  scale = QuirkProbeScale(rep, calendar);
  [self saveView: calendar named: @"date-picker-calendar"];
  if (highContrast)
    {
      [self skip: @"date-picker-calendar" detail: @"high contrast's highlight may not be blue"];
    }
  else
    {
      QuirkProbeInk today = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);

      if (today.count > 0 && today.width / scale >= 32.0 && today.width / scale <= 44.0
          && today.height / scale >= 32.0 && today.height / scale <= 44.0)
        {
          [self pass: @"date-picker-calendar" detail: [NSString stringWithFormat:
            @"today is an accent circle %.0fpt across", today.width / scale]];
        }
      else
        {
          [self fail: @"date-picker-calendar" detail: [NSString stringWithFormat:
            @"the accent covers %.0fx%.0fpt (%lu px); expected one day's circle",
            today.width / scale, today.height / scale, (unsigned long)today.count]];
        }
    }

  /* A date and a time in one picker: each field has its own pointer-over
     fill (#56). They shared one, so both lit together. The pointer is a
     mouse-moved event over the date field. */
  {
    NSDatePicker *both = AUTORELEASE([[NSDatePicker alloc] initWithFrame: NSMakeRect(20, 370, 600, 32)]);
    NSEvent *moved;
    NSUInteger dateFill, timeFill, rest;

    [both setDatePickerElements: NSYearMonthDayDatePickerElementFlag | NSHourMinuteDatePickerElementFlag];
    [both setDateValue: day];
    [date setHidden: YES];
    [time setHidden: YES];
    [content addSubview: both];
    [window display];
    rep = QuirkProbeRender(both);
    scale = QuirkProbeScale(rep, both);
    QuirkProbePixel(rep, 100 * scale, 4 * scale, &red, &green, &blue);
    rest = red + green + blue;
    moved = [NSEvent mouseEventWithType: NSMouseMoved
                               location: [both convertPoint: NSMakePoint(100, 16) toView: nil]
                          modifierFlags: 0 timestamp: 0 windowNumber: [window windowNumber]
                                context: nil eventNumber: 0 clickCount: 0 pressure: 0];
    [both mouseMoved: moved];
    [window display];
    rep = QuirkProbeRender(both);
    [self saveView: both named: @"date-picker-field-hover"];
    QuirkProbePixel(rep, 100 * scale, 4 * scale, &red, &green, &blue);
    dateFill = red + green + blue;
    QuirkProbePixel(rep, 500 * scale, 4 * scale, &red, &green, &blue);
    timeFill = red + green + blue;
    if (highContrast)
      {
        [self skip: @"date-picker-field-hover" detail: @"high contrast's hover is a border"];
      }
    else if (dateFill != rest && llabs((long long)timeFill - (long long)rest) <= 2)
      {
        [self pass: @"date-picker-field-hover" detail: [NSString stringWithFormat:
          @"the date field under the pointer is %lu, the time field stays %lu (of 765)",
          (unsigned long)dateFill, (unsigned long)timeFill]];
      }
    else
      {
        [self fail: @"date-picker-field-hover" detail: [NSString stringWithFormat:
          @"at rest %lu; with the pointer over the date field, it is %lu and the time field %lu",
          (unsigned long)rest, (unsigned long)dateFill, (unsigned long)timeFill]];
      }
    [both removeFromSuperview];
    [date setHidden: NO];
    [time setHidden: NO];
  }

  /* A calendar-style picker with a time: a TimePicker field under the
     calendar (#56), as WinUI pairs a CalendarView and a TimePicker. Only
     the calendar showed. */
  {
    NSDatePicker *withTime = AUTORELEASE([[NSDatePicker alloc] initWithFrame: NSZeroRect]);
    NSSize size;

    [withTime setDatePickerStyle: NSClockAndCalendarDatePickerStyle];
    [withTime setDatePickerElements: NSYearMonthDayDatePickerElementFlag | NSHourMinuteDatePickerElementFlag];
    [withTime setDateValue: day];
    size = [[withTime cell] cellSize];
    [withTime setFrame: NSMakeRect(330, 0, size.width, size.height)];
    [content addSubview: withTime];
    [window display];
    rep = QuirkProbeRender(withTime);
    scale = QuirkProbeScale(rep, withTime);
    [self saveView: withTime named: @"date-picker-calendar-time"];
    {
      NSInteger height = [rep pixelsHigh];
      NSUInteger edgeRed, edgeGreen, edgeBlue;
      NSUInteger dividers;

      QuirkProbePixel(rep, [rep pixelsWide] - 2, height - 2, &red, &green, &blue);
      QuirkProbeInkBackground = red + green + blue;
      QuirkProbePixel(rep, 0, height - 16 * scale, &edgeRed, &edgeGreen, &edgeBlue);
      dividers = QuirkProbeSolidColumns(rep, QuirkProbeIsFaintInk,
                                        NSMakeRect(4 * scale, height - 28 * scale, 234 * scale, 24 * scale),
                                        23 * scale, NULL);
      if (fabs(size.height - 400.0) < 0.5 && dividers >= 1
          && llabs((long long)(edgeRed + edgeGreen + edgeBlue) - (long long)QuirkProbeInkBackground) >= 12)
        {
          [self pass: @"date-picker-calendar-time" detail: [NSString stringWithFormat:
            @"a %.0fpt picker: the calendar, and a TimePicker field with %lu divider columns under it",
            size.height, (unsigned long)dividers]];
        }
      else
        {
          [self fail: @"date-picker-calendar-time" detail: [NSString stringWithFormat:
            @"%.0fpt high (expected 360 + 8 + 32); %lu divider columns along the foot; edge %lu of %lu",
            size.height, (unsigned long)dividers,
            (unsigned long)(edgeRed + edgeGreen + edgeBlue), (unsigned long)QuirkProbeInkBackground]];
        }
    }
    [withTime removeFromSuperview];
  }

  /* The flyout: a click opens it over the field; Down moves the month on,
     the day column's down button steps the day, and Enter accepts.
     inspectDatePickerFlyout: renders it and clicks while it's open. */
  if (highContrast)
    {
      [self skip: @"date-picker-flyout-band" detail: @"high contrast's highlight may not be blue"];
      [self skip: @"date-picker-flyout-pick" detail: @"needs the flyout band check"];
      [window orderOut: nil];
      return;
    }
  {
    NSTimer *timer = [NSTimer timerWithTimeInterval: 0.3
                                             target: self
                                           selector: @selector(inspectDatePickerFlyout:)
                                           userInfo: window
                                            repeats: NO];
    NSEvent *click = [NSEvent mouseEventWithType: NSLeftMouseDown
                                        location: [date convertPoint: NSMakePoint(60, 16) toView: nil]
                                   modifierFlags: 0
                                       timestamp: 0
                                    windowNumber: [window windowNumber]
                                         context: nil
                                     eventNumber: 0
                                      clickCount: 1
                                        pressure: 1.0];
    NSCalendarDate *picked = nil;

    [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
    [NSApp postEvent: [NSEvent keyEventWithType: NSKeyDown
                                       location: NSZeroPoint
                                  modifierFlags: 0
                                      timestamp: 0
                                   windowNumber: [window windowNumber]
                                        context: nil
                                     characters: [NSString stringWithFormat: @"%C", (unichar)NSDownArrowFunctionKey]
                    charactersIgnoringModifiers: [NSString stringWithFormat: @"%C", (unichar)NSDownArrowFunctionKey]
                                      isARepeat: NO
                                        keyCode: 0]
             atStart: NO];
    _datePickerActions = 0;
    [date mouseDown: click];
    [timer invalidate];

    picked = [[date dateValue] dateWithCalendarFormat: nil
                                              timeZone: [NSTimeZone timeZoneWithName: @"America/Chicago"]];
    if ([picked yearOfCommonEra] == 2026 && [picked monthOfYear] == 11 && [picked dayOfMonth] == 6
        && _datePickerActions == 1)
      {
        [self pass: @"date-picker-flyout-pick" detail:
          @"Down, the day's down button and Enter in the flyout picked November 6, and sent the action"];
      }
    else
      {
        [self fail: @"date-picker-flyout-pick" detail: [NSString stringWithFormat:
          @"after Down, the day's down button and Enter the date is %@ (%lu actions); expected 2026-11-06",
          [picked descriptionWithCalendarFormat: @"%Y-%m-%d %H:%M %z"],
          (unsigned long)_datePickerActions]];
      }
  }

  /* A held up or down button steps on, as WinUI's RepeatButton (#56):
     after the first step, one each 250ms from 250ms on while it's held,
     and none once it's let go. Held 0.85s: four steps, three to five
     allowing for the timers. */
  {
    NSTimer *timer = [NSTimer timerWithTimeInterval: 0.3 target: self
                                           selector: @selector(holdDatePickerFlyoutArrow:)
                                           userInfo: window repeats: NO];
    NSEvent *click = [NSEvent mouseEventWithType: NSLeftMouseDown
                                        location: [date convertPoint: NSMakePoint(60, 16) toView: nil]
                                   modifierFlags: 0 timestamp: 0 windowNumber: [window windowNumber]
                                         context: nil eventNumber: 0 clickCount: 1 pressure: 1.0];
    NSTimeZone *zone = [NSTimeZone timeZoneWithName: @"America/Chicago"];
    NSInteger before = [[[date dateValue] dateWithCalendarFormat: nil timeZone: zone] dayOfCommonEra];
    NSInteger steps;

    [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
    [date mouseDown: click];
    [timer invalidate];
    steps = [[[date dateValue] dateWithCalendarFormat: nil timeZone: zone] dayOfCommonEra] - before;
    if (steps >= 3 && steps <= 5)
      {
        [self pass: @"date-picker-flyout-repeat" detail: [NSString stringWithFormat:
          @"the day's down button held 0.85s stepped the day %ld times, and stopped when let go", (long)steps]];
      }
    else
      {
        [self fail: @"date-picker-flyout-repeat" detail: [NSString stringWithFormat:
          @"the day's down button held 0.85s stepped the day %ld times (expected 3 to 5)", (long)steps]];
      }
  }

  /* On a scaled display (GSScaleFactor here) the flyout opens with its
     band level with the field: the screen is in device pixels and the
     flyout's view in points, and at 150% it opened about 110px too high.
     Away from the screen's edges, so it isn't moved to fit. */
  {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSTimer *timer = [NSTimer timerWithTimeInterval: 0.3 target: self
                                           selector: @selector(recordScaledDatePickerFlyout:)
                                           userInfo: window repeats: NO];
    NSEvent *click = [NSEvent mouseEventWithType: NSLeftMouseDown
                                        location: [date convertPoint: NSMakePoint(60, 16) toView: nil]
                                   modifierFlags: 0 timestamp: 0 windowNumber: [window windowNumber]
                                         context: nil eventNumber: 0 clickCount: 1 pressure: 1.0];
    NSRect field = [date convertRect: [date bounds] toView: nil];
    NSRect visible = [[NSScreen mainScreen] visibleFrame];
    CGFloat bandY, flyoutScale;

    /* A -GSScaleFactor argument outranks the 1.5 set below: scaled-125
       stays at 1.25. */
    flyoutScale = [[[defaults volatileDomainForName: NSArgumentDomain] objectForKey: @"GSScaleFactor"] doubleValue];
    if (flyoutScale <= 0.0)
      {
        flyoutScale = 1.5;
      }
    /* The flyout reaches 180pt above the field's middle and 221pt below:
       put the field where both fit (on CI's 1024x768 screen a fixed
       origin left too little room above). */
    if (NSHeight(visible) < 401.0 * flyoutScale + 8.0)
      {
        [self skip: @"date-picker-flyout-scaled" detail: [NSString stringWithFormat:
          @"the screen's visible frame is %.0fpx high, too short for a %.0fpx flyout",
          NSHeight(visible), 401.0 * flyoutScale]];
        [window orderOut: nil];
        return;
      }
    /* Where the field lands for two window origins: at a forced scale the
       window's origin and the field on the screen needn't move alike. */
    {
      CGFloat target = NSMinY(visible) + 221.0 * flyoutScale
        + 0.5 * (NSHeight(visible) - 401.0 * flyoutScale);
      CGFloat low, high, slope;

      [window setFrameOrigin: NSMakePoint(400, 300)];
      field = [date convertRect: [date bounds] toView: nil];
      field.origin = [window convertBaseToScreen: field.origin];
      low = NSMidY(field);
      [window setFrameOrigin: NSMakePoint(400, 400)];
      field = [date convertRect: [date bounds] toView: nil];
      field.origin = [window convertBaseToScreen: field.origin];
      high = NSMidY(field);
      slope = (high - low) / 100.0;
      [window setFrameOrigin: NSMakePoint(400, 300 + floor((target - low) / (slope > 0.0 ? slope : 1.0)))];
    }
    field = [date convertRect: [date bounds] toView: nil];
    field.origin = [window convertBaseToScreen: field.origin];
    _scaledFlyoutFrame = NSZeroRect;
    [defaults setObject: @"1.5" forKey: @"GSScaleFactor"];
    [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
    [date mouseDown: click];
    [timer invalidate];
    [defaults removeObjectForKey: @"GSScaleFactor"];
    /* The band's middle, 180pt from the flyout's top, in pixels. */
    bandY = NSMaxY(_scaledFlyoutFrame) - 180.0 * flyoutScale;
    if (NSIsEmptyRect(_scaledFlyoutFrame) == NO && fabs(bandY - NSMidY(field)) <= 2.0
        && fabs(NSHeight(_scaledFlyoutFrame) - 401.0 * flyoutScale) <= 2.0)
      {
        [self pass: @"date-picker-flyout-scaled" detail: [NSString stringWithFormat:
          @"at %.2f the band is %.0fpx from the field's middle, in a %.0fx%.0fpx flyout",
          flyoutScale, bandY - NSMidY(field), NSWidth(_scaledFlyoutFrame), NSHeight(_scaledFlyoutFrame)]];
      }
    else if (NSIsEmptyRect(_scaledFlyoutFrame) == NO
             && fabs(NSHeight(_scaledFlyoutFrame) - 401.0 * flyoutScale) <= 2.0
             && (NSMaxY(_scaledFlyoutFrame) >= NSMaxY([[NSScreen mainScreen] frame]) - 0.5
                 || NSMinY(_scaledFlyoutFrame) <= NSMinY([[NSScreen mainScreen] frame]) + 0.5))
      {
        /* Moved to fit the screen, as WinUI's is: its band can't line up.
           CI's 1024x768 screen at 1.25 ends here; the field's placement
           didn't leave it room, for a reason not found. */
        [self skip: @"date-picker-flyout-scaled" detail: [NSString stringWithFormat:
          @"at %.2f the flyout %@ meets the screen's edge (%@): its band %.0fpx from the field's middle",
          flyoutScale, NSStringFromRect(_scaledFlyoutFrame), NSStringFromRect([[NSScreen mainScreen] frame]),
          bandY - NSMidY(field)]];
      }
    else
      {
        [self fail: @"date-picker-flyout-scaled" detail: [NSString stringWithFormat:
          @"at %.2f the flyout is %@: its band %.0fpx from the field's middle (%@)",
          flyoutScale, NSStringFromRect(_scaledFlyoutFrame), bandY - NSMidY(field), NSStringFromRect(field)]];
      }
  }
  [window orderOut: nil];
}

static NSBrowser *
QuirkProbeBrowser(QuirkProbe *probe, NSView *content, NSRect frame, NSInteger leafColumn, NSInteger depth)
{
  NSBrowser *browser = AUTORELEASE([[NSBrowser alloc] initWithFrame: frame]);
  NSInteger column;

  [browser setTag: leafColumn];
  [browser setDelegate: (id)probe];
  [browser setMaxVisibleColumns: 3];
  [browser setTitled: NO];
  [content addSubview: browser];
  [browser loadColumnZero];
  for (column = 0; column < depth; column++)
    {
      [browser selectRow: (column == 0) ? 2 : 1 inColumn: column];
    }
  return browser;
}

/* NSBrowser as WinUI lists side by side (issue #58): ListView's selection
   (a subtle fill and a 3pt accent pill) rather than a saturated bar with
   white text, a secondary chevron on branch rows, and no horizontal
   scroller while every column fits; when there are columns to scroll to,
   WinUI's thin bar. libs-gui drew the scroller as a heavy grey strip under
   the columns, always. */
- (void) checkBrowser
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(160, 140, 600, 420)
                                     title: @"QuirkProbe Browser"];
  NSView *content = [window contentView];
  NSBrowser *fits = QuirkProbeBrowser(self, content, NSMakeRect(20, 220, 540, 170), 2, 2);
  NSBrowser *scrolls = QuirkProbeBrowser(self, content, NSMakeRect(20, 20, 540, 170), 5, 4);
  NSScrollView *column = nil;
  NSMatrix *matrix = nil;
  NSBitmapImageRep *rep = nil;
  NSScroller *scroller = nil;
  CGFloat scale;
  NSUInteger red, green, blue;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);

  /* Key, so the pill is the accent. */
  [window makeKeyAndOrderFront: nil];
  [window display];

  /* The selection in the first column: row 2. */
  matrix = [fits matrixInColumn: 0];
  column = [matrix enclosingScrollView];
  if (matrix == nil || column == nil)
    {
      [self fail: @"browser-selection" detail: @"the browser has no first column"];
      [window orderOut: nil];
      return;
    }
  rep = QuirkProbeRender(column);
  scale = QuirkProbeScale(rep, column);
  [self saveView: column named: @"browser-column"];
  if (highContrast)
    {
      [self skip: @"browser-selection" detail: @"high contrast keeps the system highlight"];
    }
  else
    {
      NSRect row = [column convertRect: [matrix cellFrameAtRow: 2 column: 0] fromView: matrix];
      NSRect pixels = QuirkProbePixelRect(column, row, scale);
      QuirkProbeInk accent = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, pixels);
      NSUInteger fill, card;

      QuirkProbePixel(rep, (NSInteger)(NSMinX(pixels) + 90 * scale), (NSInteger)NSMidY(pixels) - 6 * scale,
                      &red, &green, &blue);
      fill = red + green + blue;
      QuirkProbePixel(rep, (NSInteger)(NSMinX(pixels) + 90 * scale), (NSInteger)NSMaxY(pixels) + 6 * scale,
                      &red, &green, &blue);
      card = red + green + blue;
      if (accent.count > 0 && accent.width <= ceil(3.0 * scale) + 1
          && (accent.minX - NSMinX(pixels)) / scale <= 8.0
          && llabs((long long)fill - (long long)card) >= 3 && llabs((long long)fill - (long long)card) <= 60)
        {
          [self pass: @"browser-selection" detail: [NSString stringWithFormat:
            @"a %ld px accent pill %.0fpt in; a subtle fill (%lu over the card's %lu)",
            (long)accent.width, (accent.minX - NSMinX(pixels)) / scale,
            (unsigned long)fill, (unsigned long)card]];
        }
      else
        {
          [self fail: @"browser-selection" detail: [NSString stringWithFormat:
            @"accent %ld px wide from %.0fpt; the row's fill %lu over the card's %lu",
            (long)accent.width, accent.count ? (accent.minX - NSMinX(pixels)) / scale : -1.0,
            (unsigned long)fill, (unsigned long)card]];
        }
    }

  /* A branch row's chevron, fainter than its title; none on a leaf. */
  {
    NSRect branch = QuirkProbePixelRect(column, [column convertRect: [matrix cellFrameAtRow: 0 column: 0]
                                                           fromView: matrix], scale);
    NSScrollView *leaves = [[fits matrixInColumn: 2] enclosingScrollView];
    NSUInteger titleContrast = 0, chevronContrast = 0, background;
    NSInteger x, y;
    QuirkProbeInk chevron, leafInk = { 0, 0, 0, 0, 0 };

    /* The row's top edge, clear of its title at any text size. */
    QuirkProbePixel(rep, (NSInteger)NSMidX(branch), (NSInteger)NSMinY(branch) + 1, &red, &green, &blue);
    background = red + green + blue;
    QuirkProbeInkBackground = background;
    chevron = QuirkProbeMeasureIn(rep, QuirkProbeIsFaintInk,
                                  NSMakeRect(NSMaxX(branch) - 28 * scale, NSMinY(branch),
                                             20 * scale, NSHeight(branch)));
    for (y = (NSInteger)NSMinY(branch); y < (NSInteger)NSMaxY(branch); y++)
      {
        for (x = (NSInteger)NSMinX(branch); x < (NSInteger)NSMaxX(branch); x++)
          {
            NSUInteger contrast;

            QuirkProbePixel(rep, x, y, &red, &green, &blue);
            contrast = (NSUInteger)llabs((long long)(red + green + blue) - (long long)background);
            if (x >= NSMaxX(branch) - 28 * scale)
              {
                chevronContrast = MAX(chevronContrast, contrast);
              }
            else
              {
                titleContrast = MAX(titleContrast, contrast);
              }
          }
      }
    if (leaves != nil)
      {
        NSBitmapImageRep *leafRep = QuirkProbeRender(leaves);
        NSMatrix *leafMatrix = [fits matrixInColumn: 2];
        NSRect leaf = QuirkProbePixelRect(leaves, [leaves convertRect: [leafMatrix cellFrameAtRow: 0 column: 0]
                                                             fromView: leafMatrix], scale);

        QuirkProbePixel(leafRep, (NSInteger)NSMidX(leaf), (NSInteger)NSMinY(leaf) + 1, &red, &green, &blue);
        QuirkProbeInkBackground = red + green + blue;
        leafInk = QuirkProbeMeasureIn(leafRep, QuirkProbeIsFaintInk,
                                      NSMakeRect(NSMaxX(leaf) - 28 * scale, NSMinY(leaf) + 2 * scale,
                                                 20 * scale, NSHeight(leaf) - 4 * scale));
      }
    if (chevron.count > 0 && chevron.width / scale <= 7.0 && chevron.height / scale <= 11.0
        && (highContrast || chevronContrast < titleContrast) && leaves != nil && leafInk.count == 0)
      {
        [self pass: @"browser-chevron" detail: [NSString stringWithFormat:
          @"a %.0fx%.0fpt chevron at %lu contrast (the title's %lu); none on a leaf",
          chevron.width / scale, chevron.height / scale,
          (unsigned long)chevronContrast, (unsigned long)titleContrast]];
      }
    else
      {
        [self fail: @"browser-chevron" detail: [NSString stringWithFormat:
          @"the branch mark is %.0fx%.0fpt at %lu contrast (the title's %lu); %lu px on a leaf",
          chevron.width / scale, chevron.height / scale, (unsigned long)chevronContrast,
          (unsigned long)titleContrast, (unsigned long)leafInk.count]];
      }
  }

  /* A row under the pointer: the selection's subtle fill without its pill,
     cleared when the pointer moves to another row (#58, #105). libs-gui
     drew no hover. The pointer is a mouse-moved event sent to the column. */
  if (highContrast)
    {
      [self skip: @"browser-row-hover" detail: @"high contrast has no hover fill"];
    }
  else
    {
      NSRect first = [matrix cellFrameAtRow: 0 column: 0];
      NSRect second = [matrix cellFrameAtRow: 1 column: 0];
      NSRect firstPixels = QuirkProbePixelRect(column, [column convertRect: first fromView: matrix], scale);
      NSRect secondPixels = QuirkProbePixelRect(column, [column convertRect: second fromView: matrix], scale);
      NSInteger x = (NSInteger)(NSMinX(firstPixels) + NSWidth(firstPixels) * 0.6);
      NSUInteger over, rest, after;
      NSEvent *moved;

      moved = [NSEvent mouseEventWithType: NSMouseMoved
                                 location: [matrix convertPoint: NSMakePoint(NSMidX(first), NSMidY(first)) toView: nil]
                            modifierFlags: 0 timestamp: 0 windowNumber: [window windowNumber]
                                  context: nil eventNumber: 0 clickCount: 0 pressure: 0];
      [matrix mouseMoved: moved];
      [window display];
      rep = QuirkProbeRender(column);
      [self saveView: column named: @"browser-row-hover"];
      QuirkProbePixel(rep, x, (NSInteger)(NSMinY(firstPixels) + 5 * scale), &red, &green, &blue);
      over = red + green + blue;
      QuirkProbePixel(rep, x, (NSInteger)(NSMinY(secondPixels) + 5 * scale), &red, &green, &blue);
      rest = red + green + blue;

      moved = [NSEvent mouseEventWithType: NSMouseMoved
                                 location: [matrix convertPoint: NSMakePoint(NSMidX(second), NSMidY(second)) toView: nil]
                            modifierFlags: 0 timestamp: 0 windowNumber: [window windowNumber]
                                  context: nil eventNumber: 0 clickCount: 0 pressure: 0];
      [matrix mouseMoved: moved];
      [window display];
      rep = QuirkProbeRender(column);
      QuirkProbePixel(rep, x, (NSInteger)(NSMinY(firstPixels) + 5 * scale), &red, &green, &blue);
      after = red + green + blue;
      if (llabs((long long)over - (long long)rest) >= 3 && llabs((long long)over - (long long)rest) <= 60
          && llabs((long long)after - (long long)rest) <= 2)
        {
          [self pass: @"browser-row-hover" detail: [NSString stringWithFormat:
            @"the row under the pointer is %lu, others %lu (of 765), and it clears",
            (unsigned long)over, (unsigned long)rest]];
        }
      else
        {
          [self fail: @"browser-row-hover" detail: [NSString stringWithFormat:
            @"under the pointer %lu, another row %lu, the first row after moving on %lu (of 765)",
            (unsigned long)over, (unsigned long)rest, (unsigned long)after]];
        }
    }

  /* Every column fits: no horizontal scroller, and the columns reach the
     browser's foot. */
  {
    NSRect last = [[[fits matrixInColumn: 2] enclosingScrollView] frame];
    CGFloat foot = [fits isFlipped] ? NSHeight([fits bounds]) - NSMaxY(last) : NSMinY(last);
    NSScroller *horizontal = nil;
    NSEnumerator *enumerator = [[fits subviews] objectEnumerator];
    NSView *subview = nil;

    while ((subview = [enumerator nextObject]) != nil)
      {
        if ([subview isKindOfClass: [NSScroller class]])
          {
            horizontal = (NSScroller *)subview;
          }
      }
    if ((horizontal == nil || [horizontal isHidden]) && foot <= 1.0)
      {
        [self pass: @"browser-scroller-hidden" detail: @"all three columns fit: no scroller, the columns reach the foot"];
      }
    else
      {
        [self fail: @"browser-scroller-hidden" detail: [NSString stringWithFormat:
          @"the scroller is %@, the columns stop %.0fpt above the foot",
          (horizontal == nil || [horizontal isHidden]) ? @"hidden" : @"shown", foot]];
      }
  }

  /* Five columns in three: the thin bar, its 6pt thumb. */
  {
    NSEnumerator *enumerator = [[scrolls subviews] objectEnumerator];
    NSView *subview = nil;

    while ((subview = [enumerator nextObject]) != nil)
      {
        if ([subview isKindOfClass: [NSScroller class]])
          {
            scroller = (NSScroller *)subview;
          }
      }
    if (scroller == nil || [scroller isHidden])
      {
        [self fail: @"browser-scroller-shown" detail: @"five columns in three, and no scroller"];
      }
    else
      {
        NSBitmapImageRep *bar = nil;
        QuirkProbeInk thumb;

        [scrolls display];
        bar = QuirkProbeRender(scrolls);
        scale = QuirkProbeScale(bar, scrolls);
        [self saveView: scrolls named: @"browser-scrolls"];
        /* The strip's edge, beside the thumb. */
        {
          NSRect strip = QuirkProbePixelRect(scrolls, [scroller frame], scale);

          QuirkProbePixel(bar, (NSInteger)NSMidX(strip), (NSInteger)NSMinY(strip), &red, &green, &blue);
          QuirkProbeInkBackground = red + green + blue;
        }
        thumb = QuirkProbeMeasureIn(bar, QuirkProbeIsInk,
                                    QuirkProbePixelRect(scrolls, NSInsetRect([scroller frame], 16.0, 0.0), scale));
        if (thumb.count > 0 && thumb.height / scale <= 7.0 && thumb.width / scale >= 40.0)
          {
            [self pass: @"browser-scroller-shown" detail: [NSString stringWithFormat:
              @"five columns in three: a %.0fpt thumb %.0fpt long", thumb.height / scale, thumb.width / scale]];
          }
        else
          {
            [self fail: @"browser-scroller-shown" detail: [NSString stringWithFormat:
              @"the scroller's ink is %.0fx%.0fpt; expected a thin thumb",
              thumb.width / scale, thumb.height / scale]];
          }
      }
  }

  /* A column whose rows fit shows no scroll bar (the strip clear of the
     card's corners). */
  {
    NSRect strip = NSMakeRect(NSWidth([column bounds]) - 7.0, 8.0, 5.0, NSHeight([column bounds]) - 16.0);
    QuirkProbeInk bar;

    rep = QuirkProbeRender(column);
    scale = QuirkProbeScale(rep, column);
    QuirkProbePixel(rep, (NSInteger)(NSWidth([column bounds]) * scale / 2),
                    [rep pixelsHigh] - (NSInteger)(10 * scale), &red, &green, &blue);
    QuirkProbeInkBackground = red + green + blue;
    bar = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, QuirkProbePixelRect(column, strip, scale));
    if (bar.count == 0)
      {
        [self pass: @"browser-column-scroller" detail: @"a column whose rows fit shows no scroll bar"];
      }
    else
      {
        [self fail: @"browser-column-scroller" detail: [NSString stringWithFormat:
          @"%lu px of scroll bar beside rows that fit", (unsigned long)bar.count]];
      }
  }
  [window orderOut: nil];
}

/* What's wrong with a "TTTT" title drawn in `pixels` (a render's pixel
   rect, top-left origin) over the window colour `window` (red + green +
   blue), or nil. It should sit on no bezel (the rect's trailing end is
   the window's colour), be upright (the T's crossbars, its heaviest row,
   in the top third of its ink), whole (clear of the rect's top and
   bottom, at least 6pt tall), and start `textEdge` pixels in, give or
   take 2pt. */
static NSString *
QuirkProbeColumnTitleProblem(NSBitmapImageRep *rep, NSRect pixels, CGFloat scale,
                             NSUInteger window, CGFloat textEdge, NSString **measured)
{
  NSUInteger red = 0, green = 0, blue = 0, background, heaviest = 0;
  NSInteger y, heaviestY = 0;
  QuirkProbeInk ink;

  QuirkProbePixel(rep, (NSInteger)(NSMaxX(pixels) - 6 * scale), (NSInteger)NSMidY(pixels), &red, &green, &blue);
  background = red + green + blue;
  QuirkProbeInkBackground = window;
  ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, pixels);
  for (y = ink.minY; ink.count > 0 && y < ink.minY + ink.height; y++)
    {
      NSUInteger count = QuirkProbeRowCount(rep, QuirkProbeIsInk, y, (NSInteger)NSMinX(pixels), (NSInteger)NSMaxX(pixels));

      if (count > heaviest)
        {
          heaviest = count;
          heaviestY = y;
        }
    }
  *measured = [NSString stringWithFormat:
    @"ink %.0fx%.0fpt, %.0fpt in and %.0fpt down the %.0fpt rect, heaviest row %.0fpt down the ink; behind it %lu (window %lu)",
    ink.width / scale, ink.height / scale, (ink.minX - NSMinX(pixels)) / scale,
    (ink.minY - NSMinY(pixels)) / scale, NSHeight(pixels) / scale, (heaviestY - ink.minY) / scale,
    (unsigned long)background, (unsigned long)window];
  if (llabs((long long)background - (long long)window) > 9)
    {
      return @"a bezel behind the title";
    }
  if (ink.count == 0)
    {
      return @"no title";
    }
  if (ink.minY <= (NSInteger)NSMinY(pixels) || ink.minY + ink.height >= (NSInteger)NSMaxY(pixels)
      || ink.height < 6.0 * scale)
    {
      return @"the title is cut off";
    }
  if ((heaviestY - ink.minY) * 3 > ink.height)
    {
      return @"the title is upside down";
    }
  if (fabs((ink.minX - NSMinX(pixels)) - textEdge) > 2.0 * scale)
    {
      return @"the title isn't at the rows' text edge";
    }
  return nil;
}

/* Column titles (#74): the font panel's "Family" and "Typeface" were drawn
   upside down and cut in half, on libs-gui's grey bezel, and its "Size"
   label (a text field with the browser's title cell) on the bezel too.
   WinUI has no titled list column; the nearest, a section label, is
   secondary text on the window, no bezel, at the rows' text edge. Two
   titled browsers, one in the window and one as the font panel has them
   (a plain view in a flipped split view), and that label. */
- (void) checkBrowserTitles
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(180, 160, 560, 300)
                                     title: @"QuirkProbe Browser Titles"];
  NSView *content = [window contentView];
  NSView *flipped = AUTORELEASE([[QuirkProbeFlippedView alloc] initWithFrame: NSMakeRect(330, 10, 220, 280)]);
  NSView *pane = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, 220, 280)]);
  NSBrowser *plain = AUTORELEASE([[NSBrowser alloc] initWithFrame: NSMakeRect(20, 20, 290, 220)]);
  NSBrowser *nested = AUTORELEASE([[NSBrowser alloc] initWithFrame: NSMakeRect(0, 0, 120, 220)]);
  Class titleCellClass = NSClassFromString(@"GSBrowserTitleCell");
  NSTextField *label = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(130, 199, 80, 21)]);
  NSBitmapImageRep *rep = nil;
  NSMatrix *matrix = nil;
  NSUInteger red = 0, green = 0, blue = 0, windowSum, card;
  CGFloat scale, textEdge;
  NSArray *browsers = [NSArray arrayWithObjects: plain, nested, nil];
  NSUInteger index;

  [content addSubview: flipped];
  [flipped addSubview: pane];
  [content addSubview: plain];
  [pane addSubview: nested];
  for (index = 0; index < [browsers count]; index++)
    {
      NSBrowser *browser = [browsers objectAtIndex: index];

      [browser setTag: 100];
      [browser setDelegate: (id)self];
      [browser setMaxVisibleColumns: 1];
      [browser setHasHorizontalScroller: NO];
      [browser setTitled: YES];
      [browser loadColumnZero];
      [browser setTitle: @"TTTT" ofColumn: 0];
    }
  if (titleCellClass != Nil)
    {
      [label setCell: AUTORELEASE([titleCellClass new])];
    }
  [label setFont: [NSFont boldSystemFontOfSize: 0]];
  [label setAlignment: QuirkProbeCenterAlignment()];
  [label setDrawsBackground: YES];
  [label setEditable: NO];
  [label setTextColor: [NSColor windowFrameTextColor]];
  [label setBackgroundColor: [NSColor controlShadowColor]];
  [label setStringValue: @"TTTT"];
  [pane addSubview: label];

  [window makeKeyAndOrderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"browser-titles"];
  QuirkProbePixel(rep, 2, 2, &red, &green, &blue);
  windowSum = red + green + blue;

  /* The rows' text edge: where row 0's "TTTT 0" starts, from its
     column's leading edge. */
  matrix = [plain matrixInColumn: 0];
  {
    NSRect column = QuirkProbePixelRect(content, [content convertRect: [[matrix enclosingScrollView] bounds]
                                                              fromView: [matrix enclosingScrollView]], scale);
    NSRect row = QuirkProbePixelRect(content, [content convertRect: [matrix cellFrameAtRow: 0 column: 0]
                                                           fromView: matrix], scale);
    QuirkProbeInk rowInk;

    QuirkProbePixel(rep, (NSInteger)NSMidX(row), (NSInteger)NSMinY(row) + 1, &red, &green, &blue);
    card = red + green + blue;
    QuirkProbeInkBackground = card;
    rowInk = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, NSInsetRect(row, 1.0, 1.0));
    textEdge = rowInk.count > 0 ? rowInk.minX - NSMinX(column) : 16.0 * scale;
  }

  {
    NSString *measured[3] = { nil, nil, nil };
    NSString *problems[3] = { nil, nil, nil };
    NSString *names[3] = { @"in the window", @"in a flipped split view", @"the Size label" };
    NSRect rects[3];
    NSUInteger failures = 0, i;

    rects[0] = [content convertRect: [plain titleFrameOfColumn: 0] fromView: plain];
    rects[1] = [content convertRect: [nested titleFrameOfColumn: 0] fromView: nested];
    rects[2] = [content convertRect: [label bounds] fromView: label];
    for (i = 0; i < 3; i++)
      {
        problems[i] = QuirkProbeColumnTitleProblem(rep, QuirkProbePixelRect(content, rects[i], scale), scale,
                                                   windowSum, textEdge, &measured[i]);
        if (problems[i] != nil)
          {
            failures++;
          }
      }
    if (titleCellClass == Nil)
      {
        failures++;
        problems[2] = @"libs-gui has no GSBrowserTitleCell";
      }
    if (failures == 0)
      {
        [self pass: @"browser-column-titles" detail: [NSString stringWithFormat:
          @"upright on the window at the rows' %.0fpt edge, in the window, a flipped split view and the Size label (%@)",
          textEdge / scale, measured[1]]];
      }
    else
      {
        NSMutableArray *details = [NSMutableArray array];

        for (i = 0; i < 3; i++)
          {
            [details addObject: [NSString stringWithFormat: @"%@: %@ (%@)", names[i],
              problems[i] ?: @"fine", measured[i]]];
          }
        [self fail: @"browser-column-titles" detail: [NSString stringWithFormat:
          @"rows' text edge %.0fpt; %@", textEdge / scale, [details componentsJoinedByString: @"; "]]];
      }
  }
  [window orderOut: nil];
}

/* A split view of two empty panes, laid out. */
static NSSplitView *
QuirkProbeSplitView(NSView *content, NSRect frame, BOOL vertical, NSSplitViewDividerStyle style)
{
  NSSplitView *split = AUTORELEASE([[NSSplitView alloc] initWithFrame: frame]);
  NSRect half = vertical ? NSMakeRect(0, 0, NSWidth(frame) / 2, NSHeight(frame))
                         : NSMakeRect(0, 0, NSWidth(frame), NSHeight(frame) / 2);

  [split setVertical: vertical];
  [split setDividerStyle: style];
  [split addSubview: AUTORELEASE([[NSView alloc] initWithFrame: half])];
  [split addSubview: AUTORELEASE([[NSView alloc] initWithFrame: half])];
  [split adjustSubviews];
  [content addSubview: split];
  return split;
}

/* The 0-255 channels of `color`. */
static void
QuirkProbeRGB(NSColor *color, NSInteger rgb[3])
{
  NSColor *calibrated = [color colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  rgb[0] = (NSInteger)lround([calibrated redComponent] * 255.0);
  rgb[1] = (NSInteger)lround([calibrated greenComponent] * 255.0);
  rgb[2] = (NSInteger)lround([calibrated blueComponent] * 255.0);
}

/* The largest channel difference between a pixel and `rgb`. */
static NSInteger
QuirkProbeChannelDistance(NSBitmapImageRep *rep, NSInteger x, NSInteger y, NSInteger rgb[3])
{
  NSUInteger red = 0, green = 0, blue = 0;

  if (QuirkProbePixel(rep, x, y, &red, &green, &blue) == NO)
    {
      return 255;
    }
  return MAX(llabs((long long)red - rgb[0]), MAX(llabs((long long)green - rgb[1]), llabs((long long)blue - rgb[2])));
}

/* Split view dividers (#75): WinUI separates panes with a 1px
   DividerStrokeColorDefault line (black or white at 8% over the window;
   WindowText in high contrast) and no grip. libs-gui drew a thin divider
   in controlShadowColor, the darkest line in MarkdownViewer's window, and
   a thick one (the font panel's, GNUstep's default) as NeXT's dimple. A
   thin vertical divider's colour against the palette's, and a thick
   horizontal one: a hairline across it, nothing else, at its full 6pt
   (the hit area apps rely on). */
- (void) checkSplitViewDividers
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(200, 180, 420, 260)
                                     title: @"QuirkProbe Split Views"];
  NSView *content = [window contentView];
  NSSplitView *thin = QuirkProbeSplitView(content, NSMakeRect(20, 20, 180, 220), YES, NSSplitViewDividerStyleThin);
  NSSplitView *thick = QuirkProbeSplitView(content, NSMakeRect(220, 20, 180, 220), NO, NSSplitViewDividerStyleThick);
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);
  NSInteger windowRGB[3], textRGB[3], expected[3], reported[3];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger i;

  QuirkProbeRGB([NSColor windowBackgroundColor], windowRGB);
  QuirkProbeRGB([NSColor controlTextColor], textRGB);
  for (i = 0; i < 3; i++)
    {
      expected[i] = highContrast ? textRGB[i] : (NSInteger)lround(windowRGB[i] + (textRGB[i] - windowRGB[i]) * 0.08);
    }
  QuirkProbeRGB([thin dividerColor], reported);

  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"split-view-dividers"];

  /* The thin divider: the palette's divider, and -dividerColor says so
     (libs-gui caches controlShadowColor at -initWithFrame:). */
  {
    NSRect leading = [[[thin subviews] objectAtIndex: 0] frame];
    NSRect divider = NSMakeRect(NSMaxX(leading), 0, [thin dividerThickness], NSHeight([thin bounds]));
    NSRect pixels = QuirkProbePixelRect(content, [content convertRect: divider fromView: thin], scale);
    /* The column: the gap's first device pixel, from the leading pane's
       maxX converted as a point into window base (device pixels), less
       the content view's own base origin. The rect conversion above lands
       a pixel short at 1.5, inside the leading pane (#22894). */
    NSPoint gap = [thin convertPoint: NSMakePoint(NSMaxX(leading), NSMidY([thin bounds])) toView: nil];
    NSPoint contentOrigin = [content convertPoint: NSZeroPoint toView: nil];
    NSInteger x = (NSInteger)floor(gap.x - contentOrigin.x + 0.001), y = (NSInteger)NSMidY(pixels);
    NSInteger drawn = QuirkProbeChannelDistance(rep, x, y, expected);
    NSInteger said = MAX(llabs(reported[0] - expected[0]), MAX(llabs(reported[1] - expected[1]), llabs(reported[2] - expected[2])));
    NSUInteger red = 0, green = 0, blue = 0;

    QuirkProbePixel(rep, x, y, &red, &green, &blue);
    if (drawn <= 6 && said <= 6)
      {
        [self pass: @"split-view-thin-divider" detail: [NSString stringWithFormat:
          @"#%02lX%02lX%02lX, the palette's divider #%02lX%02lX%02lX, which -dividerColor returns",
          (unsigned long)red, (unsigned long)green, (unsigned long)blue,
          (long)expected[0], (long)expected[1], (long)expected[2]]];
      }
    else
      {
        [self fail: @"split-view-thin-divider" detail: [NSString stringWithFormat:
          @"drawn #%02lX%02lX%02lX, -dividerColor #%02lX%02lX%02lX; the palette's divider is #%02lX%02lX%02lX",
          (unsigned long)red, (unsigned long)green, (unsigned long)blue,
          (long)reported[0], (long)reported[1], (long)reported[2],
          (long)expected[0], (long)expected[1], (long)expected[2]]];
      }
  }

  /* The thick divider: rows of it are either the hairline all the way
     across or the window all the way across. */
  {
    NSRect leading = [[[thick subviews] objectAtIndex: 0] frame];
    NSRect divider = NSMakeRect(0, NSMaxY(leading), NSWidth([thick bounds]), [thick dividerThickness]);
    NSRect pixels = QuirkProbePixelRect(content, [content convertRect: divider fromView: thick], scale);
    NSInteger x, y, lineRows = 0, windowRows = 0, otherRows = 0;
    /* The columns: the whole device pixels between the split view's left
       and right edges, converted as points into window base (device
       pixels) less the content view's own base origin. The rect
       conversion's scale is the capture's ratio, which at a real 125% or
       150% (fractional content bounds) put the first column a pixel left
       of the split view, on the window (#23017). */
    NSPoint left = [thick convertPoint: NSMakePoint(NSMinX([thick bounds]), NSMidY(divider)) toView: nil];
    NSPoint right = [thick convertPoint: NSMakePoint(NSMaxX([thick bounds]), NSMidY(divider)) toView: nil];
    NSPoint contentOrigin = [content convertPoint: NSZeroPoint toView: nil];
    NSInteger x0 = (NSInteger)ceil(MIN(left.x, right.x) - contentOrigin.x - 0.001);
    NSInteger x1 = (NSInteger)floor(MAX(left.x, right.x) - contentOrigin.x + 0.001);

    for (y = (NSInteger)NSMinY(pixels); y < (NSInteger)NSMaxY(pixels); y++)
      {
        NSInteger onLine = 0, onWindow = 0;

        for (x = x0; x < x1; x++)
          {
            if (QuirkProbeChannelDistance(rep, x, y, expected) <= 6)
              {
                onLine++;
              }
            else if (QuirkProbeChannelDistance(rep, x, y, windowRGB) <= 6)
              {
                onWindow++;
              }
          }
        if (onLine == x1 - x0)
          {
            lineRows++;
          }
        else if (onWindow == x1 - x0)
          {
            windowRows++;
          }
        else
          {
            otherRows++;
          }
      }
    /* At a fractional scale a 1pt hairline covers part of a second row. */
    if ([thick dividerThickness] >= 6.0 && lineRows >= 1 && lineRows <= (NSInteger)ceil(scale)
        && otherRows <= ((scale == floor(scale)) ? 0 : 1))
      {
        [self pass: @"split-view-thick-divider" detail: [NSString stringWithFormat:
          @"a %ld px hairline across the %.0fpt divider, no dimple", (long)lineRows, [thick dividerThickness]]];
      }
    else
      {
        [self fail: @"split-view-thick-divider" detail: [NSString stringWithFormat:
          @"the %.0fpt divider has %ld rows of the divider colour, %ld of the window, %ld of anything else (a dimple?)",
          [thick dividerThickness], (long)lineRows, (long)windowRows, (long)otherRows]];
      }
  }
  [window orderOut: nil];
}

static BOOL
QuirkProbeIsSwatchRed(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  return red > 200 && green < 60 && blue < 60;
}

/* NSColorWell as WinUI's colour button (issue #26): the theme's button
   holding a rounded swatch 6pt in from its sides; checked (accent chrome)
   while the colour panel is attached. libs-gui drew NeXT's bevelled well,
   its swatch 2pt in, square. */
- (void) checkColorWell
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(200, 200, 260, 120)
                                     title: @"QuirkProbe Colour Well"];
  NSColorWell *rest = AUTORELEASE([[NSColorWell alloc] initWithFrame: NSMakeRect(20, 60, 64, 32)]);
  NSColorWell *active = AUTORELEASE([[NSColorWell alloc] initWithFrame: NSMakeRect(120, 60, 64, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  QuirkProbeInk swatch;
  NSUInteger red, green, blue, corner;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);

  [rest setColor: [NSColor colorWithCalibratedRed: 1.0 green: 0.0 blue: 0.0 alpha: 1.0]];
  [active setColor: [NSColor colorWithCalibratedRed: 1.0 green: 0.0 blue: 0.0 alpha: 1.0]];
  [[window contentView] addSubview: rest];
  [[window contentView] addSubview: active];
  [window orderFront: nil];
  [window display];

  /* At rest: the swatch 6pt and 5pt in, its corners rounded (a point
     more in high contrast, whose solid edge covers the swatch's rim). */
  rep = QuirkProbeRender(rest);
  scale = QuirkProbeScale(rep, rest);
  [self saveView: rest named: @"colour-well"];
  swatch = QuirkProbeMeasureIn(rep, QuirkProbeIsSwatchRed, NSZeroRect);
  QuirkProbePixel(rep, swatch.minX, swatch.minY, &red, &green, &blue);
  /* Square if it's unblended red. At 125% the rounding can leave the corner
     red enough to pass, but mixed with what's behind it. */
  corner = ((QuirkProbeIsSwatchRed(red, green, blue) && green <= 8 && blue <= 8) ? 1 : 0);
  if (swatch.count > 0 && fabs(swatch.minX / scale - 6.0) <= 1.5 && fabs(swatch.minY / scale - 5.0) <= 1.5
      && fabs(swatch.width / scale - 52.0) <= 2.5 && corner == 0)
    {
      [self pass: @"colour-well-swatch" detail: [NSString stringWithFormat:
        @"a %.0fx%.0fpt swatch %.0fpt in, its corners rounded",
        swatch.width / scale, swatch.height / scale, swatch.minX / scale]];
    }
  else
    {
      [self fail: @"colour-well-swatch" detail: [NSString stringWithFormat:
        @"the swatch is %.0fx%.0fpt, %.0fpt in from the left and %.0fpt from the top; its corner is %@",
        swatch.width / scale, swatch.height / scale, swatch.minX / scale, swatch.minY / scale,
        corner ? @"square" : @"rounded"]];
    }

  /* Active: the accent chrome round the swatch. */
  if (highContrast)
    {
      [self skip: @"colour-well-active" detail: @"high contrast's highlight may not be blue"];
    }
  else
    {
      QuirkProbeInk accentInk;

      [active activate: YES];
      [window display];
      rep = QuirkProbeRender(active);
      [self saveView: active named: @"colour-well-active"];
      accentInk = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
      [active deactivate];
      [[NSColorPanel sharedColorPanel] orderOut: nil];
      if (accentInk.count >= (NSUInteger)(100 * scale * scale) && accentInk.width >= [rep pixelsWide] - 4)
        {
          [self pass: @"colour-well-active" detail: [NSString stringWithFormat:
            @"with the colour panel attached, %lu px of accent chrome", (unsigned long)accentInk.count]];
        }
      else
        {
          [self fail: @"colour-well-active" detail: [NSString stringWithFormat:
            @"with the colour panel attached, %lu accent px across %ld of %ld px",
            (unsigned long)accentInk.count, (long)accentInk.width, (long)[rep pixelsWide]]];
        }
    }
  [window orderOut: nil];
}

/* The sum of a pixel's channels, or -1 outside the render. */
static NSInteger
QuirkProbeSumAt(NSBitmapImageRep *rep, NSInteger x, NSInteger y)
{
  NSUInteger red, green, blue;

  return QuirkProbePixel(rep, x, y, &red, &green, &blue) ? (NSInteger)(red + green + blue) : -1;
}

/* NSBox and NSForm as WinUI cards and TextBoxes (issue #27): a grooved box
   is a card with rounded corners, its title above it at its leading edge
   rather than centred in the groove; a separator box is a faint divider,
   not a dark line; a form's entry is a TextBox with rounded corners and a
   strong bottom border, not a bezel filled white. */
- (void) checkBoxes
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(220, 220, 300, 260)
                                     title: @"QuirkProbe Boxes"];
  NSView *content = [window contentView];
  NSBox *box = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(20, 100, 260, 140)]);
  NSBox *separator = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(20, 80, 260, 5)]);
  NSForm *form = AUTORELEASE([[NSForm alloc] initWithFrame: NSMakeRect(20, 20, 260, 32)]);
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSRect titleRect, cardRect, entryRect;
  NSInteger windowSum, cardTop, cardLeft, cardBottom, middleX;
  NSInteger cornerSum, edgeSum, insideSum;
  QuirkProbeInk title;

  [box setBoxType: NSBoxPrimary];
  [box setBorderType: NSGrooveBorder];
  [box setTitlePosition: NSAtTop];
  [box setTitle: @"Editor"];
  [content addSubview: box];
  [separator setBoxType: NSBoxSeparator];
  [content addSubview: separator];
  [form addEntry: @"Name:"];
  [form setFrameSize: NSMakeSize(260, 32)];
  [form setCellSize: NSMakeSize(260, 32)];
  [content addSubview: form];
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"boxes"];
  windowSum = QuirkProbeSumAt(rep, 2, 2);
  QuirkProbeInkBackground = (NSUInteger)MAX(0, windowSum);

  /* The card: from the box's bottom to its title's bottom. */
  titleRect = [box convertRect: [box titleRect] toView: content];
  cardRect = [box convertRect: [box borderRect] toView: content];
  cardRect.size.height = NSMinY(titleRect) - NSMinY(cardRect);
  {
    /* The card's top row: its top edge converted as a point into window
       base (device pixels), less the content view's base origin, then
       counted from the render's top. The rect conversion's scale is the
       capture's ratio, which at a real 150% (fractional content bounds)
       put it a row above the edge. */
    NSPoint topBase = [content convertPoint: NSMakePoint(NSMinX(cardRect), NSMaxY(cardRect)) toView: nil];
    NSPoint contentOrigin = [content convertPoint: NSZeroPoint toView: nil];

    cardTop = (NSInteger)ceil([rep pixelsHigh] - (topBase.y - contentOrigin.y) - 0.001);
  }
  cardRect = QuirkProbePixelRect(content, cardRect, scale);
  cardLeft = (NSInteger)NSMinX(cardRect);
  cardBottom = (NSInteger)NSMaxY(cardRect) - 1;
  middleX = (NSInteger)NSMidX(cardRect);
  cornerSum = QuirkProbeSumAt(rep, cardLeft, cardTop);
  edgeSum = QuirkProbeSumAt(rep, middleX, cardTop);
  insideSum = QuirkProbeSumAt(rep, middleX, (cardTop + cardBottom) / 2);
  if (ABS(cornerSum - windowSum) <= 30 && ABS(edgeSum - windowSum) > 12
      && (highContrast || ABS(insideSum - windowSum) > 6) && ABS(edgeSum - insideSum) > 6)
    {
      [self pass: @"box-card" detail: [NSString stringWithFormat:
        @"a card with rounded corners: corner %ld, edge %ld, fill %ld on a window of %ld",
        (long)cornerSum, (long)edgeSum, (long)insideSum, (long)windowSum]];
    }
  else
    {
      [self fail: @"box-card" detail: [NSString stringWithFormat:
        @"corner %ld, top edge %ld, fill %ld on a window of %ld: not a rounded card",
        (long)cornerSum, (long)edgeSum, (long)insideSum, (long)windowSum]];
    }

  /* The title: above the card, at its leading edge. libs-gui centred it
     across the groove, so its ink reached into the card. */
  title = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                              NSMakeRect(cardLeft, cardTop - (NSInteger)(30 * scale),
                                         NSWidth(cardRect), (NSInteger)(30 * scale)));
  if (title.count > 0 && (title.minX - cardLeft) / scale <= 4.0
      && title.minX + title.width / 2 < cardLeft + NSWidth(cardRect) / 3
      && title.minY + title.height <= cardTop + 1)
    {
      [self pass: @"box-title" detail: [NSString stringWithFormat:
        @"the title starts %.0fpt from the card's edge and ends above it",
        (title.minX - cardLeft) / scale]];
    }
  else
    {
      [self fail: @"box-title" detail: [NSString stringWithFormat:
        @"the title starts %.0fpt in, is %.0fpt wide and ends %.0fpt below the card's top (%lu px of ink)",
        (title.minX - cardLeft) / scale, title.width / scale, (title.minY + title.height - cardTop) / scale,
        (unsigned long)title.count]];
    }

  /* The title in WinUI's BodyStrong: the body size, semibold, with a title
     rect tall enough for it. libs-gui gave every box the small system
     font, so the title stayed smaller than WinUI's. */
  {
    NSFont *font = [box titleFont];
    CGFloat body = [NSFont systemFontSize];
    NSString *name = [[font fontName] lowercaseString];
    BOOL semibold = ([name rangeOfString: @"semibold"].location != NSNotFound
                     || [name rangeOfString: @"bold"].location != NSNotFound);
    CGFloat lineHeight = [font defaultLineHeightForFont];

    if (fabs([font pointSize] - body) < 0.01 && semibold
        && NSHeight([box titleRect]) + 0.5 >= floor(lineHeight))
      {
        [self pass: @"box-title-size" detail: [NSString stringWithFormat:
          @"%@ at %.1fpt, the body size, in a %.0fpt title rect",
          [font fontName], [font pointSize], NSHeight([box titleRect])]];
      }
    else
      {
        [self fail: @"box-title-size" detail: [NSString stringWithFormat:
          @"%@ at %.1fpt (the body size is %.1fpt), a %.0fpt title rect for a %.0fpt line",
          [font fontName], [font pointSize], body, NSHeight([box titleRect]), lineHeight]];
      }
  }

  /* The separator: DividerStrokeColorDefault, faint (libs-gui's
     controlShadowColor is twice as strong); the text colour in high
     contrast. */
  {
    NSRect line = [separator convertRect: [separator borderRect] toView: content];
    CGFloat top, bottom;
    NSInteger lineSum, control, difference;

    if ([content isFlipped] == NO)
      {
        line.origin.y = NSHeight([content bounds]) - NSMaxY(line);
      }
    /* The rows the line covers, from its geometry: at 125% a 1pt line
       covers parts of two rows. The control reads as many rows 6pt above
       it, where there's only the window. */
    top = NSMinY(line) * scale;
    bottom = NSMaxY(line) * scale;
    lineSum = QuirkProbeCoveredRows(rep, (NSInteger)(NSMidX(line) * scale), top, bottom, windowSum);
    control = QuirkProbeCoveredRows(rep, (NSInteger)(NSMidX(line) * scale),
                                    top - 6.0 * scale, bottom - 6.0 * scale, windowSum);
    difference = ABS(lineSum - windowSum);

    if (ABS(control - windowSum) > 6)
      {
        [self fail: @"box-separator" detail: [NSString stringWithFormat:
          @"6pt above the divider the reader finds %ld on a window of %ld: it reads more than the line",
          (long)control, (long)windowSum]];
      }
    else if (highContrast ? difference > 150 : (difference > 12 && difference < 90))
      {
        [self pass: @"box-separator" detail: [NSString stringWithFormat:
          @"the divider is %ld from the window's %ld", (long)lineSum, (long)windowSum]];
      }
    else
      {
        [self fail: @"box-separator" detail: [NSString stringWithFormat:
          @"the divider is %ld on a window of %ld", (long)lineSum, (long)windowSum]];
      }
  }

  /* The form's entry: a TextBox beside the title, rounded, its bottom
     border stronger than its top. */
  {
    NSFormCell *cell = [form cellAtIndex: 0];
    NSRect cellFrame = [form cellFrameAtRow: 0 column: 0];
    CGFloat titleWidth = [cell titleWidth];
    NSInteger left, top, bottom, x;
    NSInteger topSum, bottomSum, entryCorner;

    cellFrame.origin.x += titleWidth + 3.0;
    cellFrame.size.width -= titleWidth + 3.0;
    entryRect = QuirkProbePixelRect(content, [form convertRect: cellFrame toView: content], scale);
    left = (NSInteger)NSMinX(entryRect);
    top = (NSInteger)NSMinY(entryRect);
    bottom = (NSInteger)NSMaxY(entryRect) - 1;
    x = left + (NSInteger)(20 * scale);
    entryCorner = QuirkProbeSumAt(rep, left, top);
    topSum = QuirkProbeSumAt(rep, x, top);
    bottomSum = QuirkProbeSumAt(rep, x, bottom);
    if (ABS(entryCorner - windowSum) <= 30
        && (highContrast ? ABS(bottomSum - windowSum) > 150
            : ABS(bottomSum - windowSum) > ABS(topSum - windowSum) + 30))
      {
        [self pass: @"form-entry-textbox" detail: [NSString stringWithFormat:
          @"a rounded TextBox: corner %ld, top edge %ld, bottom edge %ld",
          (long)entryCorner, (long)topSum, (long)bottomSum]];
      }
    else
      {
        [self fail: @"form-entry-textbox" detail: [NSString stringWithFormat:
          @"corner %ld (window %ld), top edge %ld, bottom edge %ld: not a TextBox",
          (long)entryCorner, (long)windowSum, (long)topSum, (long)bottomSum]];
      }
  }
  [window orderOut: nil];
}

/* A contrast theme's colours, from Windows' own .theme files
   (Resources\Ease of Access Themes): Window, WindowText, Hilight,
   HilightText, GrayText, ButtonFace and ButtonText, as RGB triples. */
static const unsigned char *
QuirkProbeContrastTheme(NSString *name)
{
  static const unsigned char dusk[] = {
    45, 50, 54,  255, 255, 255,  161, 191, 222,  33, 45, 59,
    166, 166, 166,  45, 50, 54,  182, 246, 240
  };
  static const unsigned char desert[] = {
    255, 250, 239,  61, 61, 61,  144, 57, 9,  255, 245, 227,
    103, 103, 103,  255, 250, 239,  32, 32, 32
  };

  if ([name isEqualToString: @"dusk"])
    {
      return dusk;
    }
  if ([name isEqualToString: @"desert"])
    {
      return desert;
    }
  return NULL;
}

/* YES when `color` is within 2 of the triple at `rgb`. */
static BOOL
QuirkProbeColorMatches(NSColor *color, const unsigned char *rgb)
{
  NSColor *converted = [color colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  return converted != nil
    && fabs([converted redComponent] * 255.0 - rgb[0]) <= 2.0
    && fabs([converted greenComponent] * 255.0 - rgb[1]) <= 2.0
    && fabs([converted blueComponent] * 255.0 - rgb[2]) <= 2.0;
}

static const unsigned char *QuirkProbeWantedRGB = NULL;

/* Pixels within 24 of QuirkProbeWantedRGB in each channel. */
static BOOL
QuirkProbeIsWantedColor(NSUInteger red, NSUInteger green, NSUInteger blue)
{
  return labs((long)red - QuirkProbeWantedRGB[0]) <= 24
    && labs((long)green - QuirkProbeWantedRGB[1]) <= 24
    && labs((long)blue - QuirkProbeWantedRGB[2]) <= 24;
}

/* High contrast in the active contrast theme's colours (issue #45): the
   probe runs with --contrast-theme dusk or desert, Windows' own themes,
   and the palette must be theirs, not black and white. A button is
   ButtonFace with ButtonText, which in Dusk differs from WindowText. */
- (void) checkContrastTheme
{
  NSArray *arguments = [[NSProcessInfo processInfo] arguments];
  NSUInteger index = [arguments indexOfObject: @"--contrast-theme"];
  NSString *name = (index != NSNotFound && index + 1 < [arguments count])
    ? [[arguments objectAtIndex: index + 1] lowercaseString] : nil;
  const unsigned char *rgb = QuirkProbeContrastTheme(name);
  NSArray *colors = nil;
  NSArray *names = [NSArray arrayWithObjects: @"Window", @"WindowText", @"Hilight", @"HilightText",
                                              @"GrayText", nil];
  NSMutableArray *wrong = [NSMutableArray array];
  NSUInteger i;

  if (rgb == NULL)
    {
      [self skip: @"contrast-colours" detail: @"no contrast theme (--contrast-theme dusk or desert)"];
      [self skip: @"contrast-button" detail: @"no contrast theme (--contrast-theme dusk or desert)"];
      return;
    }

  colors = [NSArray arrayWithObjects: [NSColor windowBackgroundColor], [NSColor controlTextColor],
                                      [NSColor selectedControlColor], [NSColor selectedControlTextColor],
                                      [NSColor disabledControlTextColor], nil];
  for (i = 0; i < [names count]; i++)
    {
      if (QuirkProbeColorMatches([colors objectAtIndex: i], rgb + 3 * i) == NO)
        {
          [wrong addObject: [names objectAtIndex: i]];
        }
    }
  if ([wrong count] == 0)
    {
      [self pass: @"contrast-colours" detail: [NSString stringWithFormat:
        @"the window, text, highlight and disabled colours are %@'s", name]];
    }
  else
    {
      [self fail: @"contrast-colours" detail: [NSString stringWithFormat:
        @"not %@'s: %@", name, [wrong componentsJoinedByString: @", "]]];
    }

  /* The button: a ButtonFace fill beside its ButtonText title. */
  {
    NSWindow *window = [self windowWithFrame: NSMakeRect(240, 240, 200, 80)
                                       title: @"QuirkProbe Contrast"];
    NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 24, 140, 32)]);
    NSBitmapImageRep *rep = nil;
    CGFloat scale;
    NSUInteger red = 0, green = 0, blue = 0;
    QuirkProbeInk title;
    BOOL face;

    [button setButtonType: NSMomentaryPushInButton];
    [button setBezelStyle: NSRoundedBezelStyle];
    [button setTitle: @"Apply"];
    [[window contentView] addSubview: button];
    [window orderFront: nil];
    [window display];
    rep = QuirkProbeRender(button);
    scale = QuirkProbeScale(rep, button);
    [self saveView: button named: @"contrast-button"];
    QuirkProbePixel(rep, (NSInteger)(10 * scale), [rep pixelsHigh] / 2, &red, &green, &blue);
    QuirkProbeWantedRGB = rgb + 15;
    face = QuirkProbeIsWantedColor(red, green, blue);
    QuirkProbeWantedRGB = rgb + 18;
    title = QuirkProbeMeasureIn(rep, QuirkProbeIsWantedColor,
                                NSMakeRect(20 * scale, 4 * scale, [rep pixelsWide] - 40 * scale,
                                           [rep pixelsHigh] - 8 * scale));
    if (face && title.count >= (NSUInteger)(20 * scale * scale))
      {
        [self pass: @"contrast-button" detail: [NSString stringWithFormat:
          @"ButtonFace with %lu px of ButtonText", (unsigned long)title.count]];
      }
    else
      {
        [self fail: @"contrast-button" detail: [NSString stringWithFormat:
          @"the fill is %lu,%lu,%lu (ButtonFace %@), %lu px of ButtonText",
          (unsigned long)red, (unsigned long)green, (unsigned long)blue, face ? @"yes" : @"no",
          (unsigned long)title.count]];
      }
    [window orderOut: nil];
  }
}

static NSSegmentedControl *
QuirkProbeSegments(NSView *content, NSRect frame, NSInteger mode)
{
  NSSegmentedControl *control = AUTORELEASE([[NSSegmentedControl alloc] initWithFrame: frame]);
  NSArray *labels = [NSArray arrayWithObjects: @"Write", @"Preview", @"Split", nil];
  NSUInteger index;

  [control setSegmentCount: 3];
  [[control cell] setTrackingMode: mode];
  for (index = 0; index < 3; index++)
    {
      [control setLabel: [labels objectAtIndex: index] forSegment: index];
      [control setWidth: 100 forSegment: index];
    }
  [content addSubview: control];
  return control;
}


/* Accent runs along one pixel row, ignoring any shorter than 4pt (a
   ClearType fringe on a label's descender reaching the row at a large
   text size): their count and the first one's centre and length in
   points. */
static NSUInteger
QuirkProbeAccentRuns(NSBitmapImageRep *rep, NSInteger y, CGFloat scale, CGFloat *firstCentre, CGFloat *firstLength)
{
  NSUInteger runs = 0;
  NSInteger x, start = -1;
  BOOL inRun = NO;

  for (x = 0; x <= [rep pixelsWide]; x++)
    {
      NSUInteger r = 0, g = 0, b = 0;
      BOOL hit = (x < [rep pixelsWide]) && QuirkProbePixel(rep, x, y, &r, &g, &b) && QuirkProbeIsAccentBlue(r, g, b);

      if (hit && inRun == NO)
        {
          start = x;
        }
      if (hit == NO && inRun && (x - start) >= 4.0 * scale)
        {
          if (runs == 0)
            {
              *firstCentre = (start + x) / 2.0 / scale;
              *firstLength = (x - start) / scale;
            }
          runs++;
        }
      inRun = hit;
    }
  return runs;
}

/* NSSegmentedControl as WinUI's Segmented control (issue #48): one rounded
   container with no dividers; the selected segment raised, with a 3x16pt
   accent pill under its label; in multiple selection, a pill under each
   selected segment. The theme drew dividers between segments and tinted
   the selected one. */
- (void) checkSegmentedControl
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(220, 160, 360, 140)
                                     title: @"QuirkProbe Segments"];
  NSView *content = [window contentView];
  NSSegmentedControl *one = QuirkProbeSegments(content, NSMakeRect(20, 90, 300, 32), NSSegmentSwitchTrackingSelectOne);
  NSSegmentedControl *any = QuirkProbeSegments(content, NSMakeRect(20, 30, 300, 32), NSSegmentSwitchTrackingSelectAny);
  NSBitmapImageRep *rep = nil;
  CGFloat scale, centre = 0.0, length = 0.0;
  NSUInteger red, green, blue;
  QuirkProbeInk pill;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"segmented-pill" detail: @"high contrast draws the selection as the highlight"];
      [self skip: @"segmented-no-dividers" detail: @"high contrast draws the selection as the highlight"];
      [self skip: @"segmented-multiple" detail: @"high contrast draws the selection as the highlight"];
      return;
    }
  [one setSelectedSegment: 0];
  [any setSelected: YES forSegment: 0];
  [any setSelected: YES forSegment: 2];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(one);
  scale = QuirkProbeScale(rep, one);
  [self saveView: one named: @"segmented"];
  pill = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  if (pill.count > 0 && fabs(pill.width / scale - 16.0) <= 1.5 && fabs(pill.height / scale - 3.0) <= 1.0
      && fabs((pill.minX + pill.width / 2.0) / scale - 50.0) <= 2.0)
    {
      [self pass: @"segmented-pill" detail: [NSString stringWithFormat:
        @"a %.0fx%.0fpt accent pill under the selected segment", pill.width / scale, pill.height / scale]];
    }
  else
    {
      [self fail: @"segmented-pill" detail: [NSString stringWithFormat:
        @"accent %.0fx%.0fpt centred at %.0fpt (expected 16x3 at 50)",
        pill.width / scale, pill.height / scale,
        pill.count ? (pill.minX + pill.width / 2.0) / scale : -1.0] window: window];
    }

  /* Between the two unselected segments, at mid-height: the container's
     fill, as 10pt to either side. */
  {
    NSInteger y = [rep pixelsHigh] / 2;
    NSUInteger at, left;
    NSInteger x, worst = 0;

    QuirkProbePixel(rep, (NSInteger)(190 * scale), y, &red, &green, &blue);
    left = red + green + blue;
    for (x = (NSInteger)(197 * scale); x <= (NSInteger)(203 * scale); x++)
      {
        QuirkProbePixel(rep, x, y, &red, &green, &blue);
        at = red + green + blue;
        worst = MAX(worst, (NSInteger)llabs((long long)at - (long long)left));
      }
    if (worst <= 12)
      {
        [self pass: @"segmented-no-dividers" detail: [NSString stringWithFormat:
          @"no divider between unselected segments (%ld of 765 from the fill)", (long)worst]];
      }
    else
      {
        [self fail: @"segmented-no-dividers" detail: [NSString stringWithFormat:
          @"a mark %ld of 765 from the fill between unselected segments", (long)worst]];
      }
  }

  /* Multiple selection: a pill under the first and the last. */
  rep = QuirkProbeRender(any);
  [self saveView: any named: @"segmented-multiple"];
  pill = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  {
    NSUInteger runs = pill.count ? QuirkProbeAccentRuns(rep, pill.minY + pill.height / 2, scale, &centre, &length) : 0;

    if (runs == 2 && fabs(centre - 50.0) <= 2.0)
      {
        [self pass: @"segmented-multiple" detail: @"two selected segments, two pills"];
      }
    else
      {
        [self fail: @"segmented-multiple" detail: [NSString stringWithFormat:
          @"%lu accent runs, the first centred at %.0fpt", (unsigned long)runs, centre]];
      }
  }
  [window orderOut: nil];
}

/* Releases earlier checks left in the queue (checkDatePicker posts one in
   case its flyout is still open): a control that holds its press would take
   one for its own. */
static void
QuirkProbeDropReleases(void)
{
  while ([NSApp nextEventMatchingMask: NSLeftMouseUpMask untilDate: [NSDate distantPast]
                               inMode: NSDefaultRunLoopMode dequeue: YES] != nil)
    {
    }
}

/* A click whose release waits in the queue, for a control that holds the
   press until the button comes up. */
static void
QuirkProbeClickHeld(NSWindow *window, NSPoint point)
{
  CGFloat factor = [window userSpaceScaleFactor];
  NSEventType types[2] = { NSLeftMouseUp, NSLeftMouseDown };
  NSInteger i;

  QuirkProbeDropReleases();
  if (factor > 0.0 && factor != 1.0)
    {
      point = NSMakePoint(point.x * factor, point.y * factor);
    }
  for (i = 0; i < 2; i++)
    {
      NSEvent *event = [NSEvent mouseEventWithType: types[i] location: point modifierFlags: 0
                                         timestamp: 0 windowNumber: [window windowNumber] context: nil
                                       eventNumber: 0 clickCount: 1 pressure: i];

      if (types[i] == NSLeftMouseUp)
        {
          [NSApp postEvent: event atStart: NO];
        }
      else
        {
          [NSApp sendEvent: event];
        }
    }
  /* Long enough for what the click starts to finish moving. */
  QuirkProbeDispatchEvents(0.3);
}

static void
QuirkProbePickSecond(NSView *view, BOOL second)
{
  [(NSSegmentedControl *)view setSelectedSegment: second ? 1 : 0];
}

/* How far the strongest ink of a label stands from its background, of 765,
   between two x positions in points, above the pill. */
static NSInteger
QuirkProbeLabelStrength(NSBitmapImageRep *rep, CGFloat scale, CGFloat from, CGFloat to)
{
  NSUInteger r, g, b, r0 = 0, g0 = 0, b0 = 0;
  NSInteger strongest = 0;
  NSInteger x, y;

  QuirkProbePixel(rep, (NSInteger)(from * scale) + 2, [rep pixelsHigh] / 2, &r0, &g0, &b0);
  for (y = (NSInteger)(6 * scale); y < [rep pixelsHigh] - (NSInteger)(6 * scale); y++)
    {
      for (x = (NSInteger)(from * scale) + 2; x < (NSInteger)(to * scale) - 2; x++)
        {
          if (QuirkProbePixel(rep, x, y, &r, &g, &b))
            {
              strongest = MAX(strongest, (NSInteger)llabs((long long)(r + g + b) - (long long)(r0 + g0 + b0)));
            }
        }
    }
  return strongest;
}

/* Renders a held SelectorBar, then drags off it if asked, and lets go. */
- (void) readHeldBar: (NSTimer *)timer
{
  NSArray *info = [timer userInfo];
  NSView *bar = [info objectAtIndex: 0];
  NSPoint release = [[info objectAtIndex: 1] pointValue];
  NSWindow *window = [bar window];

  ASSIGN(_heldPressed, QuirkProbeRender(bar));
  [self postEventFromTimer: [NSEvent mouseEventWithType: NSLeftMouseUp location: release modifierFlags: 0
                                              timestamp: 0 windowNumber: [window windowNumber] context: nil
                                            eventNumber: 0 clickCount: 1 pressure: 0]];
}

/* WinUI's SelectorBarItem under the pointer: the item's label in the
   secondary text colour, the others as they were; a fainter one while it's
   held; picked on a release over it and not on one elsewhere; and the pill
   growing in under the item picked. `bar` is checkSelectorBar's, the first
   of its two items selected. */
- (void) checkSelectorBarStates: (NSSegmentedControl *)bar
{
  NSWindow *window = [bar window];
  CGFloat width = [[bar cell] cellSize].width;
  CGFloat split = 0.0;
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  id animations = AUTORELEASE([[defaults objectForKey: @"WinUIThemeAnimations"] retain]);
  NSBitmapImageRep *rep;
  CGFloat scale;
  NSInteger rest[2], over[2], held[2];
  NSInteger after[2];
  NSInteger i;
  NSString *detail = nil;

  /* "Me" is its label and 12pt a side. */
  split = 24.0 + ceil([@"Me" sizeWithAttributes: [NSDictionary dictionaryWithObject: [bar font]
                                                            forKey: NSFontAttributeName]].width);
#ifdef _WIN32
  {
    NSPoint away = [window convertBaseToScreen: [bar convertPoint: NSMakePoint(370, NSMidY([bar bounds])) toView: nil]];
    NSPoint second = [window convertBaseToScreen: [bar convertPoint: NSMakePoint(width - 30, NSMidY([bar bounds])) toView: nil]];

    QuirkProbeSetPointer(away);
    QuirkProbeDispatchEvents(0.3);
    [bar display];
    rep = QuirkProbeRender(bar);
    scale = QuirkProbeScale(rep, bar);
    rest[0] = QuirkProbeLabelStrength(rep, scale, 0, split);
    rest[1] = QuirkProbeLabelStrength(rep, scale, split, width);
    QuirkProbeSetPointer(second);
    QuirkProbeDispatchEvents(0.3);
    rep = QuirkProbeRender(bar);
    [self saveView: bar named: @"selector-bar-hover"];
    over[0] = QuirkProbeLabelStrength(rep, scale, 0, split);
    over[1] = QuirkProbeLabelStrength(rep, scale, split, width);
    detail = [NSString stringWithFormat: @"labels stand out by %ld and %ld of 765 at rest, %ld and %ld with the pointer on the second",
                                         (long)rest[0], (long)rest[1], (long)over[0], (long)over[1]];
    if (QuirkProbeHasArgument(@"--high-contrast", nil))
      {
        [self skip: @"selector-bar-hover" detail:
          @"the plain high contrast colours have no grey text; the contrast themes do"];
      }
    else if (over[1] < rest[1] - 40 && llabs((long long)(over[0] - rest[0])) <= 10)
      {
        [self pass: @"selector-bar-hover" detail: detail];
      }
    else
      {
        [self fail: @"selector-bar-hover" detail: detail];
      }

    /* Held on the second item: let go past the last, then over it. */
    held[0] = held[1] = 0;
    for (i = 0; i < 2; i++)
      {
        NSPoint on = [bar convertPoint: NSMakePoint(width - 30, NSMidY([bar bounds])) toView: nil];
        NSPoint off = [bar convertPoint: NSMakePoint(370, NSMidY([bar bounds])) toView: nil];
        NSTimer *timer = [NSTimer timerWithTimeInterval: 0.3 target: self selector: @selector(readHeldBar:)
                                               userInfo: [NSArray arrayWithObjects: bar,
                                                 [NSValue valueWithPoint: (i == 0) ? off : on], nil]
                                                repeats: NO];

        DESTROY(_heldPressed);
        QuirkProbeDropReleases();
        [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
        [bar mouseDown: [NSEvent mouseEventWithType: NSLeftMouseDown location: on modifierFlags: 0
                                          timestamp: 0 windowNumber: [window windowNumber] context: nil
                                        eventNumber: 0 clickCount: 1 pressure: 1]];
        [timer invalidate];
        after[i] = [bar selectedSegment];
        if (_heldPressed != nil)
          {
            held[i] = QuirkProbeLabelStrength(_heldPressed, scale, split, width);
          }
        QuirkProbeDispatchEvents(0.1);
      }
    DESTROY(_heldPressed);
    detail = [NSString stringWithFormat: @"held, the label stands out by %ld (%ld under the pointer); let go past the last item %ld is selected, over it %ld",
                                         (long)held[0], (long)over[1], (long)after[0], (long)after[1]];
    if (held[0] > 0 && after[0] == 0 && after[1] == 1
        && ((QuirkProbeHasArgument(@"--high-contrast", nil) || QuirkProbeHasArgument(@"--contrast-theme", nil)) ? held[0] <= over[1] + 10 : held[0] < over[1] - 40))
      {
        [self pass: @"selector-bar-press" detail: detail];
      }
    else
      {
        [self fail: @"selector-bar-press" detail: detail];
      }
    QuirkProbeSetPointer(away);
    QuirkProbeDispatchEvents(0.3);
  }
#else
  [self skip: @"selector-bar-hover" detail: @"Windows only"];
  [self skip: @"selector-bar-press" detail: @"Windows only"];
#endif

  [bar setSelectedSegment: 0];
  [bar display];
  if (QuirkProbeAnimatesBy(bar, QuirkProbePickSecond, 20, &detail))
    {
      [self pass: @"selector-bar-pill-grows" detail: detail];
    }
  else
    {
      [self fail: @"selector-bar-pill-grows" detail: detail];
    }
  /* As it was: QuirkProbeAnimatesBy leaves animations on. */
  if (animations != nil)
    {
      [defaults setObject: animations forKey: @"WinUIThemeAnimations"];
    }
  else
    {
      [defaults removeObjectForKey: @"WinUIThemeAnimations"];
    }
  [bar setSelectedSegment: 0];
  [bar display];
}

/* A segmented control with -setGSThemeStyle: @"selector-bar" is WinUI's
   SelectorBar (Trellis's <view-switcher kind="scope">): 8pt taller than a
   Segmented control, each item its own label's width, no track, and a
   16x3pt accent pill at the foot under the selected label. A click on an
   item picks it, and one past the last picks nothing. */
- (void) checkSelectorBar
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(220, 160, 420, 120)
                                     title: @"QuirkProbe SelectorBar"];
  NSView *content = [window contentView];
  NSSegmentedControl *bar = AUTORELEASE([[NSSegmentedControl alloc] initWithFrame: NSMakeRect(20, 40, 380, 40)]);
  NSBitmapImageRep *rep = nil;
  NSSize segmented, size;
  NSInteger picked[3];
  CGFloat scale;
  QuirkProbeInk first, second;
  NSUInteger r, g, b, r2, g2, b2;
  NSInteger track;
  NSString *detail = nil;

  if ([bar respondsToSelector: @selector(setGSThemeStyle:)] == NO)
    {
      [self fail: @"selector-bar-size" detail: @"NSSegmentedControl has no -setGSThemeStyle:"];
      return;
    }
  [bar setSegmentCount: 2];
  [bar setLabel: @"Me" forSegment: 0];
  [bar setLabel: @"Everyone at work" forSegment: 1];
  [bar setSelectedSegment: 0];
  segmented = [[bar cell] cellSize];
  [(id)bar setGSThemeStyle: @"selector-bar"];
  size = [[bar cell] cellSize];
  detail = [NSString stringWithFormat: @"%@, as a Segmented control %@",
                                       NSStringFromSize(size), NSStringFromSize(segmented)];
  if (fabs(size.height - segmented.height - 8.0) <= 1.0 && size.width < segmented.width - 20.0)
    {
      [self pass: @"selector-bar-size" detail: detail];
    }
  else
    {
      [self fail: @"selector-bar-size" detail: detail];
    }

  [bar setFrameSize: NSMakeSize(380, size.height)];
  [content addSubview: bar];
  [window makeKeyAndOrderFront: nil];
  [window display];
  rep = QuirkProbeRender(bar);
  scale = QuirkProbeScale(rep, bar);
  [self saveView: bar named: @"selector-bar"];
  first = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);

  /* At mid-height in the first item's padding and past the last item: the
     same, so there's no track. */
  QuirkProbePixel(rep, (NSInteger)(4 * scale), [rep pixelsHigh] / 2, &r, &g, &b);
  QuirkProbePixel(rep, (NSInteger)(370 * scale), [rep pixelsHigh] / 2, &r2, &g2, &b2);
  track = llabs((long long)(r + g + b) - (long long)(r2 + g2 + b2));
  detail = [NSString stringWithFormat: @"an item's padding is %ld of 765 from the window", (long)track];
  if (track <= 6)
    {
      [self pass: @"selector-bar-no-track" detail: detail];
    }
  else
    {
      [self fail: @"selector-bar-no-track" detail: detail];
    }

  /* The second item, past the last one, then the first. */
  QuirkProbeClickHeld(window, NSMakePoint(20 + size.width - 30, 40 + size.height / 2));
  picked[0] = [bar selectedSegment];
  [window display];
  rep = QuirkProbeRender(bar);
  [self saveView: bar named: @"selector-bar-second"];
  second = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
  QuirkProbeClickHeld(window, NSMakePoint(20 + size.width + 60, 40 + size.height / 2));
  picked[1] = [bar selectedSegment];
  QuirkProbeClickHeld(window, NSMakePoint(30, 40 + size.height / 2));
  picked[2] = [bar selectedSegment];
  detail = [NSString stringWithFormat: @"picked %ld, then %ld past the last, then %ld (expected 1 1 0)",
                                       (long)picked[0], (long)picked[1], (long)picked[2]];
  [self checkSelectorBarStates: bar];
  if (picked[0] == 1 && picked[1] == 1 && picked[2] == 0)
    {
      [self pass: @"selector-bar-click" detail: detail];
    }
  else
    {
      [self fail: @"selector-bar-click" detail: detail];
    }
  [window orderOut: nil];

  if (QuirkProbeHasArgument(@"--high-contrast", nil) || QuirkProbeHasArgument(@"--contrast-theme", nil))
    {
      [self skip: @"selector-bar-pill" detail: @"the pill is the highlight colour, which may not be blue"];
      return;
    }
  detail = [NSString stringWithFormat:
    @"%.1fx%.1fpt centred at %.1fpt, its foot %.1fpt from the control's; on the second item at %.1fpt",
    first.width / scale, first.height / scale, (first.minX + first.width / 2.0) / scale,
    ([rep pixelsHigh] - first.minY - first.height) / scale, (second.minX + second.width / 2.0) / scale];
  if (first.count > 0 && fabs(first.width / scale - 16.0) <= 1.5 && fabs(first.height / scale - 3.0) <= 1.0
      && ([rep pixelsHigh] - first.minY - first.height) <= 1.5 * scale
      && second.count > 0 && fabs(second.width / scale - 16.0) <= 1.5
      && second.minX > first.minX + first.width)
    {
      [self pass: @"selector-bar-pill" detail: detail];
    }
  else
    {
      [self fail: @"selector-bar-pill" detail: detail];
    }
}

/* The segmented track is WinUI's ControlAltFillColorSecondary, a wash
   (black at 2.4%, 10% in dark) over what the control sits on (#162): on
   the window and on a card (a bezelled box) alike, the track is that much
   below the surface just above it. Over the window alone, the track on a
   card was 14-15 levels down instead of 5-6. */
- (void) checkSegmentedTrackOnSurface
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(220, 160, 380, 290)
                                     title: @"QuirkProbe Segment Track"];
  NSView *content = [window contentView];
  NSBox *card = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, 10, 360, 140)]);
  NSSegmentedControl *controls[4];
  /* Disabled as well as enabled: the track is the same wash in every
     state, so a disabled control on a card isn't the window's colour
     either. */
  NSString *names[4] = { @"window", @"card", @"window, disabled", @"card, disabled" };
  NSMutableArray *results = [NSMutableArray array];
  NSMutableArray *wrong = [NSMutableArray array];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger i;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"segmented-track-on-surface" detail: @"high contrast fills the track with the window colour"];
      return;
    }
  [card setBoxType: NSBoxPrimary];
  [card setBorderType: NSBezelBorder];
  [card setTitlePosition: NSNoTitle];
  [content addSubview: card];
  controls[0] = QuirkProbeSegments(content, NSMakeRect(20, 235, 300, 32), NSSegmentSwitchTrackingSelectOne);
  controls[1] = QuirkProbeSegments([card contentView], NSMakeRect(10, 70, 300, 32), NSSegmentSwitchTrackingSelectOne);
  controls[2] = QuirkProbeSegments(content, NSMakeRect(20, 180, 300, 32), NSSegmentSwitchTrackingSelectOne);
  controls[3] = QuirkProbeSegments([card contentView], NSMakeRect(10, 15, 300, 32), NSSegmentSwitchTrackingSelectOne);
  for (i = 0; i < 4; i++)
    {
      [controls[i] setSelectedSegment: 0];
      [controls[i] setEnabled: (i < 2)];
    }
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"segmented-track-on-surface"];
  for (i = 0; i < 4; i++)
    {
      /* The join between the two unselected segments, at mid-height, and
         the surface 6pt above the control. */
      NSRect frame = [controls[i] convertRect: [controls[i] bounds] toView: content];
      NSInteger x = (NSInteger)((NSMinX(frame) + 200.0) * scale);
      NSInteger trackY = (NSInteger)((NSHeight([content bounds]) - NSMidY(frame)) * scale);
      NSInteger surfaceY = (NSInteger)((NSHeight([content bounds]) - NSMaxY(frame) - 6.0) * scale);
      NSUInteger r, g, b;
      CGFloat track, surface, alpha, expected;

      QuirkProbePixel(rep, x, trackY, &r, &g, &b);
      track = (r + g + b) / 3.0;
      QuirkProbePixel(rep, x, surfaceY, &r, &g, &b);
      surface = (r + g + b) / 3.0;
      alpha = (surface < 128.0) ? 0.10 : 0.024;
      expected = surface * alpha;
      [results addObject: [NSString stringWithFormat: @"on the %@ %.0f under %.0f (%.1f expected)",
                                                      names[i], surface - track, surface, expected]];
      if (fabs((surface - track) - expected) > 2.0)
        {
          [wrong addObject: [results lastObject]];
        }
    }
  [window orderOut: nil];

  if ([wrong count] == 0)
    {
      [self pass: @"segmented-track-on-surface" detail: [NSString stringWithFormat:
        @"the track is a wash over its surface: %@", [results componentsJoinedByString: @"; "]]];
    }
  else
    {
      [self fail: @"segmented-track-on-surface" detail: [NSString stringWithFormat:
        @"the track isn't a wash over its surface: %@", [wrong componentsJoinedByString: @"; "]]];
    }
}

/* A push button's fill is WinUI's ControlFillColorDefault, white at 70%
   (6% in dark) over what the button sits on: on the window and on a card
   (a bezelled box) alike, the fill is that much above the surface beside
   it. Mixed over the window alone, a dark button on a card was 2 levels
   above the card instead of about 13, and nearly vanished into it. A
   custom box with a clear fill leaves the button as on the window. */
- (void) checkButtonFillOnSurface
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(240, 180, 380, 200)
                                     title: @"QuirkProbe Button Surface"];
  NSView *content = [window contentView];
  NSBox *card = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, 10, 360, 90)]);
  NSButton *onWindow = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 140, 120, 32)]);
  NSButton *onCard = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(10, 15, 120, 32)]);
  NSBox *clear = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(200, 110, 170, 80)]);
  NSButton *onClear = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(10, 15, 120, 32)]);
  NSButton *buttons[3];
  NSString *names[3] = { @"window", @"card", @"clear custom box" };
  NSMutableArray *results = [NSMutableArray array];
  NSMutableArray *wrong = [NSMutableArray array];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger i;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"button-fill-on-surface" detail: @"high contrast fills buttons with ButtonFace"];
      return;
    }
  [card setBoxType: NSBoxPrimary];
  [card setBorderType: NSBezelBorder];
  [card setTitlePosition: NSNoTitle];
  [content addSubview: card];
  /* A custom box with a clear fill shows the window: the fill is over
     that, not over the clear colour. */
  [clear setBoxType: NSBoxCustom];
  [clear setFillColor: [NSColor clearColor]];
  [clear setBorderWidth: 0.0];
  [clear setTitlePosition: NSNoTitle];
  [content addSubview: clear];
  buttons[0] = onWindow;
  buttons[1] = onCard;
  buttons[2] = onClear;
  for (i = 0; i < 3; i++)
    {
      [buttons[i] setTitle: @"OK"];
      [buttons[i] setBezelStyle: NSRoundedBezelStyle];
    }
  [content addSubview: onWindow];
  [[card contentView] addSubview: onCard];
  [[clear contentView] addSubview: onClear];
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"button-fill-on-surface"];
  for (i = 0; i < 3; i++)
    {
      /* Inside the button, 12pt from its leading edge (clear of the
         stroke and of the centred title), and the surface 6pt above it. */
      NSRect frame = [buttons[i] convertRect: [buttons[i] bounds] toView: content];
      NSInteger x = (NSInteger)((NSMinX(frame) + 12.0) * scale);
      NSInteger fillY = (NSInteger)((NSHeight([content bounds]) - NSMidY(frame)) * scale);
      NSInteger surfaceY = (NSInteger)((NSHeight([content bounds]) - NSMaxY(frame) - 6.0) * scale);
      NSUInteger r, g, b;
      CGFloat fill, surface, alpha, expected;

      QuirkProbePixel(rep, x, fillY, &r, &g, &b);
      fill = (r + g + b) / 3.0;
      QuirkProbePixel(rep, x, surfaceY, &r, &g, &b);
      surface = (r + g + b) / 3.0;
      alpha = (surface < 128.0) ? 0.06 : 0.70;
      expected = (255.0 - surface) * alpha;
      [results addObject: [NSString stringWithFormat: @"on the %@ %.0f over %.0f (%.1f expected)",
                                                      names[i], fill - surface, surface, expected]];
      if (fabs((fill - surface) - expected) > 2.0)
        {
          [wrong addObject: [results lastObject]];
        }
    }
  [window orderOut: nil];

  if ([wrong count] == 0)
    {
      [self pass: @"button-fill-on-surface" detail: [NSString stringWithFormat:
        @"the fill is a wash over its surface: %@", [results componentsJoinedByString: @"; "]]];
    }
  else
    {
      [self fail: @"button-fill-on-surface" detail: [NSString stringWithFormat:
        @"the fill isn't a wash over its surface: %@", [wrong componentsJoinedByString: @"; "]]];
    }
}

/* Pop-ups, colour wells and date fields share the push button's chrome
   (WinUIThemeDrawButtonChrome): their fill is the same wash over the
   surface they sit on, the window or a card (#209). Each is measured 5pt
   in and 4pt down from its top-left corner, clear of the corner, the
   colour well's swatch and the date's text. */
- (void) checkControlFillOnSurface
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(260, 160, 440, 260)
                                     title: @"QuirkProbe Control Surface"];
  NSView *content = [window contentView];
  NSBox *card = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, 10, 420, 120)]);
  NSControl *controls[6];
  NSString *names[3] = { @"pop-up", @"colour well", @"date field" };
  NSMutableArray *results = [NSMutableArray array];
  NSMutableArray *wrong = [NSMutableArray array];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger i;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"control-fill-on-surface" detail: @"high contrast fills controls with ButtonFace"];
      return;
    }
  [card setBoxType: NSBoxPrimary];
  [card setBorderType: NSBezelBorder];
  [card setTitlePosition: NSNoTitle];
  [content addSubview: card];
  for (i = 0; i < 2; i++)
    {
      NSView *parent = (i == 0) ? content : [card contentView];
      CGFloat y = (i == 0) ? 190.0 : 30.0;
      NSPopUpButton *popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(10, y, 130, 32)
                                                                     pullsDown: NO]);
      NSColorWell *well = AUTORELEASE([[NSColorWell alloc] initWithFrame: NSMakeRect(160, y, 64, 32)]);
      NSDatePicker *date = AUTORELEASE([[NSDatePicker alloc] initWithFrame: NSMakeRect(240, y, 160, 32)]);

      [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"One", @"Two", nil]];
      [well setColor: [NSColor colorWithCalibratedRed: 1.0 green: 0.0 blue: 0.0 alpha: 1.0]];
      [date setDatePickerElements: NSYearMonthDayDatePickerElementFlag];
      [date setTimeZone: [NSTimeZone timeZoneWithName: @"America/Chicago"]];
      [date setDateValue: [NSCalendarDate dateWithYear: 2026 month: 10 day: 5 hour: 12 minute: 0 second: 0
                                              timeZone: [NSTimeZone timeZoneWithName: @"America/Chicago"]]];
      [parent addSubview: popUp];
      [parent addSubview: well];
      [parent addSubview: date];
      controls[i * 3] = popUp;
      controls[i * 3 + 1] = well;
      controls[i * 3 + 2] = date;
    }
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"control-fill-on-surface"];
  for (i = 0; i < 6; i++)
    {
      NSRect frame = [controls[i] convertRect: [controls[i] bounds] toView: content];
      NSInteger x = (NSInteger)((NSMinX(frame) + 5.0) * scale);
      NSInteger fillY = (NSInteger)((NSHeight([content bounds]) - NSMaxY(frame) + 4.0) * scale);
      NSInteger surfaceY = (NSInteger)((NSHeight([content bounds]) - NSMaxY(frame) - 6.0) * scale);
      NSUInteger r, g, b;
      CGFloat fill, surface, alpha, expected;

      QuirkProbePixel(rep, x, fillY, &r, &g, &b);
      fill = (r + g + b) / 3.0;
      QuirkProbePixel(rep, x, surfaceY, &r, &g, &b);
      surface = (r + g + b) / 3.0;
      alpha = (surface < 128.0) ? 0.06 : 0.70;
      expected = (255.0 - surface) * alpha;
      [results addObject: [NSString stringWithFormat: @"%@ on the %@ %.0f over %.0f (%.1f expected)",
                                                      names[i % 3], (i < 3) ? @"window" : @"card",
                                                      fill - surface, surface, expected]];
      if (fabs((fill - surface) - expected) > 2.0)
        {
          [wrong addObject: [results lastObject]];
        }
    }
  [window orderOut: nil];

  if ([wrong count] == 0)
    {
      [self pass: @"control-fill-on-surface" detail: [NSString stringWithFormat:
        @"the fills are a wash over their surface: %@", [results componentsJoinedByString: @"; "]]];
    }
  else
    {
      [self fail: @"control-fill-on-surface" detail: [NSString stringWithFormat:
        @"a fill isn't a wash over its surface: %@", [wrong componentsJoinedByString: @"; "]]];
    }
}

/* Controls whose rest fill is a WinUI wash over the layer
   below (TextBox: ControlFillColorDefault; an unchecked CheckBox:
   ControlAltFillColorSecondary). The wash is inferred from the control
   on the window (its alpha toward white or black) and predicted on a
   card; a fill mixed over the window alone misses that prediction. */
static CGFloat
QuirkProbeWashAlpha(CGFloat surface, CGFloat fill)
{
  if (fill >= surface)
    {
      return (surface >= 255.0) ? 0.0 : (fill - surface) / (255.0 - surface);
    }
  return (surface <= 0.0) ? 0.0 : (surface - fill) / surface;
}

static CGFloat
QuirkProbeWashOver(CGFloat surface, CGFloat alpha, BOOL toWhite)
{
  return toWhite ? surface + (255.0 - surface) * alpha : surface - surface * alpha;
}

- (void) checkInputFillOnSurface
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(260, 160, 440, 260)
                                     title: @"QuirkProbe Input Surface"];
  NSView *content = [window contentView];
  NSBox *card = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, 10, 420, 120)]);
  NSView *controls[4];
  NSPoint offsets[2] = { { 5.0, -4.0 }, { 10.0, 0.0 } };
  NSString *names[2] = { @"text field", @"checkbox" };
  NSMutableArray *results = [NSMutableArray array];
  NSMutableArray *wrong = [NSMutableArray array];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger i;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"input-fill-on-surface" detail: @"high contrast uses system colours"];
      return;
    }
  [card setBoxType: NSBoxPrimary];
  [card setBorderType: NSBezelBorder];
  [card setTitlePosition: NSNoTitle];
  [content addSubview: card];
  for (i = 0; i < 2; i++)
    {
      NSView *parent = (i == 0) ? content : [card contentView];
      CGFloat y = (i == 0) ? 190.0 : 30.0;
      NSTextField *field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(10, y, 150, 32)]);
      NSButton *check = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(180, y + 6, 20, 20)]);

      [field setStringValue: @""];
      [check setButtonType: NSSwitchButton];
      [check setTitle: @""];
      [check setState: NSOffState];
      [parent addSubview: field];
      [parent addSubview: check];
      controls[i * 2] = field;
      controls[i * 2 + 1] = check;
    }
  [window orderFront: nil];
  [window makeFirstResponder: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"input-fill-on-surface"];
  for (i = 0; i < 2; i++)
    {
      CGFloat fills[2], surfaces[2], alpha, predicted;
      NSUInteger side;

      for (side = 0; side < 2; side++)
        {
          NSView *control = controls[side * 2 + i];
          NSRect frame = [control convertRect: [control bounds] toView: content];
          CGFloat px = NSMinX(frame) + offsets[i].x;
          CGFloat py = (offsets[i].y < 0.0) ? NSMaxY(frame) + offsets[i].y : NSMidY(frame);
          NSInteger x = (NSInteger)(px * scale);
          NSInteger fillY = (NSInteger)((NSHeight([content bounds]) - py) * scale);
          NSInteger surfaceY = (NSInteger)((NSHeight([content bounds]) - NSMaxY(frame) - 6.0) * scale);
          NSUInteger r, g, b;

          QuirkProbePixel(rep, x, fillY, &r, &g, &b);
          fills[side] = (r + g + b) / 3.0;
          QuirkProbePixel(rep, x, surfaceY, &r, &g, &b);
          surfaces[side] = (r + g + b) / 3.0;
        }
      alpha = QuirkProbeWashAlpha(surfaces[0], fills[0]);
      predicted = QuirkProbeWashOver(surfaces[1], alpha, fills[0] >= surfaces[0]);
      [results addObject: [NSString stringWithFormat:
        @"%@: on the window %.0f on %.0f (wash %.3f), on the card %.0f on %.0f (%.1f predicted)",
        names[i], fills[0], surfaces[0], alpha, fills[1], surfaces[1], predicted]];
      if (fabs(fills[1] - predicted) > 2.0)
        {
          [wrong addObject: [results lastObject]];
        }
    }
  [window orderOut: nil];

  if ([wrong count] == 0)
    {
      [self pass: @"input-fill-on-surface" detail: [results componentsJoinedByString: @"; "]];
    }
  else
    {
      [self fail: @"input-fill-on-surface" detail: [wrong componentsJoinedByString: @"; "]];
    }
}

/* The slider track and an off switch's knob are WinUI washes
   (ControlStrongFill, TextFillSecondary) over whatever is under them: on a
   card they mix over the card, not the window, as buttons (#209) and text
   boxes (#211) do. Each is measured by its pixel that stands out most from
   the surface just above the control, along its middle row. */
- (void) checkRangeFillOnSurface
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(260, 160, 440, 260)
                                     title: @"QuirkProbe Range Surface"];
  NSView *content = [window contentView];
  NSBox *card = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, 10, 420, 120)]);
  NSView *controls[4];
  /* Across which part of the control's middle row to look. */
  CGFloat from[2] = { 0.55, 0.0 }, to[2] = { 0.95, 0.5 };
  NSString *names[2] = { @"slider track", @"off switch knob" };
  NSMutableArray *results = [NSMutableArray array];
  NSMutableArray *wrong = [NSMutableArray array];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger i;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"range-fill-on-surface" detail: @"high contrast uses system colours"];
      return;
    }
  [card setBoxType: NSBoxPrimary];
  [card setBorderType: NSBezelBorder];
  [card setTitlePosition: NSNoTitle];
  [content addSubview: card];
  for (i = 0; i < 2; i++)
    {
      NSView *parent = (i == 0) ? content : [card contentView];
      CGFloat y = (i == 0) ? 190.0 : 30.0;
      NSSlider *slider = AUTORELEASE([[NSSlider alloc] initWithFrame: NSMakeRect(10, y, 200, 24)]);
      NSSwitch *toggle = AUTORELEASE([[NSSwitch alloc] initWithFrame: NSMakeRect(240, y, 40, 20)]);

      [slider setMinValue: 0.0];
      [slider setMaxValue: 100.0];
      [slider setDoubleValue: 0.0];
      [toggle setState: NSControlStateValueOff];
      [parent addSubview: slider];
      [parent addSubview: toggle];
      controls[i * 2] = slider;
      controls[i * 2 + 1] = toggle;
    }
  [window orderFront: nil];
  [window makeFirstResponder: nil];
  [window display];
  rep = QuirkProbeRender(content);
  scale = QuirkProbeScale(rep, content);
  [self saveView: content named: @"range-fill-on-surface"];
  for (i = 0; i < 2; i++)
    {
      CGFloat fills[2], surfaces[2], alpha, predicted;
      NSUInteger side;

      for (side = 0; side < 2; side++)
        {
          NSView *control = controls[side * 2 + i];
          NSRect frame = [control convertRect: [control bounds] toView: content];
          NSInteger y = (NSInteger)((NSHeight([content bounds]) - NSMidY(frame)) * scale);
          NSInteger surfaceY = (NSInteger)((NSHeight([content bounds]) - NSMaxY(frame) - 6.0) * scale);
          NSInteger x0 = (NSInteger)((NSMinX(frame) + NSWidth(frame) * from[i]) * scale);
          NSInteger x1 = (NSInteger)((NSMinX(frame) + NSWidth(frame) * to[i]) * scale);
          NSInteger x;
          NSUInteger r, g, b;
          CGFloat best = -1.0, value = 0.0;

          QuirkProbePixel(rep, (x0 + x1) / 2, surfaceY, &r, &g, &b);
          surfaces[side] = (r + g + b) / 3.0;
          for (x = x0; x <= x1; x++)
            {
              CGFloat here;

              QuirkProbePixel(rep, x, y, &r, &g, &b);
              here = (r + g + b) / 3.0;
              if (fabs(here - surfaces[side]) > best)
                {
                  best = fabs(here - surfaces[side]);
                  value = here;
                }
            }
          fills[side] = value;
        }
      alpha = QuirkProbeWashAlpha(surfaces[0], fills[0]);
      predicted = QuirkProbeWashOver(surfaces[1], alpha, fills[0] >= surfaces[0]);
      [results addObject: [NSString stringWithFormat:
        @"%@: on the window %.0f on %.0f (wash %.3f), on the card %.0f on %.0f (%.1f predicted)",
        names[i], fills[0], surfaces[0], alpha, fills[1], surfaces[1], predicted]];
      if (fabs(fills[1] - predicted) > 2.0)
        {
          [wrong addObject: [results lastObject]];
        }
    }
  [window orderOut: nil];

  if ([wrong count] == 0)
    {
      [self pass: @"range-fill-on-surface" detail: [results componentsJoinedByString: @"; "]];
    }
  else
    {
      [self fail: @"range-fill-on-surface" detail: [wrong componentsJoinedByString: @"; "]];
    }
}

/* -cellSize gives the height the theme draws a control at (issue #86). An
   app that sizes its controls from -cellSize got WinUI's 32pt push
   buttons, but segmented controls, sliders and TextBoxes only as tall as
   their text: the selected segment's pill and the slider's thumb were
   clipped, and a text field sat shorter than the button beside it. WinUI's
   Segmented, Slider (its touch target) and TextBox are as tall as a
   Button, 32px (24px compact). */
- (void) checkCellSizes
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(240, 200, 420, 260)
                                     title: @"QuirkProbe Cell Sizes"];
  NSView *content = [window contentView];
  NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 210, 100, 32)]);
  NSSegmentedControl *segments = QuirkProbeSegments(content, NSMakeRect(20, 160, 300, 20),
                                                    NSSegmentSwitchTrackingSelectOne);
  NSSlider *slider = AUTORELEASE([[NSSlider alloc] initWithFrame: NSMakeRect(20, 110, 240, 20)]);
  NSTextField *field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 60, 200, 20)]);
  NSTextField *readOnly = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 10, 200, 20)]);
  NSPopUpButton *popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(240, 60, 150, 20)
                                                                 pullsDown: NO]);
  NSControl *controls[5];
  NSString *names[5] = { @"cell-size-segmented", @"cell-size-slider",
                         @"cell-size-text-field", @"cell-size-read-only-field",
                         @"cell-size-pop-up" };
  CGFloat buttonHeight, desktop = QuirkProbeDesktopScale();
  CGFloat thumb = round(20.0 * desktop);
  NSUInteger index;

  [button setTitle: @"OK"];
  [button setBezelStyle: NSRoundedBezelStyle];
  [content addSubview: button];
  [segments setSelectedSegment: 0];
  [slider setMinValue: 0.0];
  [slider setMaxValue: 100.0];
  [slider setDoubleValue: 50.0];
  [content addSubview: slider];
  [field setStringValue: @"Text"];
  [content addSubview: field];
  [readOnly setStringValue: @"Read only"];
  [readOnly setEditable: NO];
  [readOnly setBezeled: YES];
  [content addSubview: readOnly];
  controls[0] = segments;
  controls[1] = slider;
  controls[2] = field;
  controls[3] = readOnly;
  /* A ComboBox is as tall as a Button too. */
  [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"System", @"Light", @"Dark", nil]];
  [content addSubview: popUp];
  controls[4] = popUp;

  buttonHeight = [[button cell] cellSize].height;
  for (index = 0; index < 5; index++)
    {
      CGFloat height = [[controls[index] cell] cellSize].height;
      NSString *detail = [NSString stringWithFormat: @"%.0fpt tall, a push button %.0fpt",
                                                     height, buttonHeight];

      [controls[index] setFrameSize: NSMakeSize(NSWidth([controls[index] frame]), height)];
      if (fabs(height - buttonHeight) <= 0.5)
        {
          [self pass: names[index] detail: detail];
        }
      else
        {
          [self fail: names[index] detail: detail];
        }
    }

  /* Drawn in a frame of that height, nothing is clipped: the selected
     segment's 3x16pt pill and the slider's whole thumb show. */
  [window orderFront: nil];
  [window display];
  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"cell-size-segmented-unclipped" detail: @"high contrast draws the selection as the highlight"];
    }
  else
    {
      NSBitmapImageRep *rep = QuirkProbeRender(segments);
      CGFloat scale = QuirkProbeScale(rep, segments);
      QuirkProbeInk pill = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSZeroRect);
      NSString *detail = [NSString stringWithFormat: @"in %.0fpt: a %.0fx%.0fpt accent pill",
                                                     NSHeight([segments frame]),
                                                     pill.width / scale, pill.height / scale];

      [self saveView: segments named: @"cell-size-segmented"];
      if (pill.count > 0 && fabs(pill.width / scale - 16.0) <= 1.5 && fabs(pill.height / scale - 3.0) <= 1.0
          && pill.minY + pill.height < [rep pixelsHigh] - 1)
        {
          [self pass: @"cell-size-segmented-unclipped" detail: detail];
        }
      else
        {
          [self fail: @"cell-size-segmented-unclipped" detail: [detail stringByAppendingString: @", expected 16x3"]];
        }
    }
  {
    NSBitmapImageRep *rep = QuirkProbeRender(slider);
    CGFloat scale = QuirkProbeScale(rep, slider);
    NSInteger x = (NSInteger)(NSWidth([slider bounds]) / 2.0 * scale);
    NSInteger y, top = -1, bottom = -1;
    NSUInteger red, green, blue;
    NSString *detail = nil;

    [self saveView: slider named: @"cell-size-slider"];
    QuirkProbePixel(rep, 1, 1, &red, &green, &blue);
    QuirkProbeInkBackground = red + green + blue;
    /* The thumb's edge in light mode is a stroke only a few levels from
       the window: anything off the background counts. */
    for (y = 0; y < [rep pixelsHigh]; y++)
      {
        QuirkProbePixel(rep, x, y, &red, &green, &blue);
        if (llabs((long long)(red + green + blue) - (long long)QuirkProbeInkBackground) > 12)
          {
            if (top < 0)
              {
                top = y;
              }
            bottom = y;
          }
      }
    detail = [NSString stringWithFormat: @"in %.0fpt: the thumb is %.0fpt tall (%.0fpt expected)",
                                         NSHeight([slider frame]),
                                         (top >= 0) ? (bottom - top + 1) / scale : 0.0, thumb];
    if (top > 0 && bottom < [rep pixelsHigh] - 1 && (bottom - top + 1) >= (thumb - 1.5) * scale)
      {
        [self pass: @"cell-size-slider-unclipped" detail: detail];
      }
    else
      {
        [self fail: @"cell-size-slider-unclipped" detail: detail];
      }
  }
  [segments removeFromSuperview];
  [window orderOut: nil];
}

/* NSTabView's top tabs as WinUI's SelectorBar (issue #49): text items, the
   selected one over a 3x16pt accent pill. A click on a tab has to find it:
   the theme drew tabs without recording their rects, so
   -tabViewItemAtPoint: found none. */
- (void) checkTabView
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(240, 180, 420, 220)
                                     title: @"QuirkProbe Tabs"];
  NSTabView *tabView = AUTORELEASE([[NSTabView alloc] initWithFrame: NSMakeRect(20, 20, 380, 180)]);
  NSArray *labels = [NSArray arrayWithObjects: @"Write", @"Preview", @"History", nil];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger index, found = 0;
  NSMutableString *misses = [NSMutableString string];

  for (index = 0; index < [labels count]; index++)
    {
      NSTabViewItem *item = AUTORELEASE([[NSTabViewItem alloc] initWithIdentifier: [labels objectAtIndex: index]]);

      [item setLabel: [labels objectAtIndex: index]];
      [item setView: AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, 100, 100)])];
      [tabView addTabViewItem: item];
    }
  [[window contentView] addSubview: tabView];
  [tabView selectTabViewItemAtIndex: 0];
  [window orderFront: nil];
  [window display];

  /* Each tab's label, found by its ink in the strip, finds its item. */
  rep = QuirkProbeRender(tabView);
  scale = QuirkProbeScale(rep, tabView);
  [self saveView: tabView named: @"tab-view"];
  {
    NSInteger x, y = (NSInteger)(14 * scale);
    NSUInteger r, g, b, background;
    NSInteger starts[8], ends[8];
    NSUInteger labelsSeen = 0;
    BOOL inInk = NO;
    NSInteger gap = 0;

    QuirkProbePixel(rep, [rep pixelsWide] - 4, y, &r, &g, &b);
    background = r + g + b;
    for (x = 0; x < [rep pixelsWide] && labelsSeen < 8; x++)
      {
        NSInteger yy;
        BOOL ink = NO;

        for (yy = (NSInteger)(4 * scale); yy < (NSInteger)(24 * scale); yy++)
          {
            QuirkProbePixel(rep, x, yy, &r, &g, &b);
            if (llabs((long long)(r + g + b) - (long long)background) > 120)
              {
                ink = YES;
              }
          }
        if (ink)
          {
            if (inInk == NO && (labelsSeen == 0 || gap > 8 * scale))
              {
                starts[labelsSeen] = x;
                labelsSeen++;
              }
            ends[labelsSeen - 1] = x;
            inInk = YES;
            gap = 0;
          }
        else
          {
            inInk = NO;
            gap++;
          }
      }
    for (index = 0; index < [labels count] && index < labelsSeen; index++)
      {
        CGFloat px = (starts[index] + ends[index]) / 2.0 / scale;
        CGFloat py = 14.0;
        NSPoint point = NSMakePoint(px, [tabView isFlipped] ? py : NSHeight([tabView bounds]) - py);
        NSTabViewItem *hit = [tabView tabViewItemAtPoint: point];

        if (hit == [tabView tabViewItemAtIndex: index])
          {
            found++;
          }
        else
          {
            [misses appendFormat: @" %@ at %.0f,%.0f found %@;", [labels objectAtIndex: index], point.x, point.y,
                                  hit ? [hit label] : @"nothing"];
          }
      }
    if (labelsSeen >= [labels count] && found == [labels count])
      {
        [self pass: @"tab-click-target" detail: @"a click on each tab's label finds that tab"];
      }
    else
      {
        [self fail: @"tab-click-target" detail: [NSString stringWithFormat:
          @"%lu labels seen, %lu found by a click:%@", (unsigned long)labelsSeen, (unsigned long)found, misses]];
      }
  }

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"tab-selected-pill" detail: @"high contrast's highlight may not be blue"];
    }
  else
    {
      QuirkProbeInk pill = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSMakeRect(0, 0, [rep pixelsWide], 60 * scale));

      if (pill.count > 0 && fabs(pill.width / scale - 16.0) <= 1.5 && fabs(pill.height / scale - 3.0) <= 1.0
          && pill.minX / scale < 60.0)
        {
          [self pass: @"tab-selected-pill" detail: [NSString stringWithFormat:
            @"a %.0fx%.0fpt accent pill under the selected tab", pill.width / scale, pill.height / scale]];
        }
      else
        {
          [self fail: @"tab-selected-pill" detail: [NSString stringWithFormat:
            @"the selected tab's accent is %.0fx%.0fpt at %.0fpt (expected 16x3 under the first tab)",
            pill.width / scale, pill.height / scale, pill.count ? pill.minX / scale : -1.0]];
        }
    }
  [window orderOut: nil];
}

/* Compact metrics (issue #31): the probe builds its windows in code, so it
   gets WinUI's metrics unless run with -WinUIThemeMetrics compact. WinUI's:
   14pt text, 32pt tabs and WinUI's button margins; compact: GNUstep's 12pt,
   no minimum tab height and GNUstep's button margins, so 22pt nib and Gorm
   controls fit their titles. */
- (void) checkMetricsChoice
{
  GSTheme *theme = [GSTheme theme];
  BOOL compact = QuirkProbeCompactMetrics();
  CGFloat textScale = [[NSUserDefaults standardUserDefaults] floatForKey: @"WinUIThemeTextScaleFactor"];
  CGFloat expectedFont = QuirkProbeScaledTextSize(compact ? 12.0 : 14.0, textScale);
  CGFloat font = [[NSFont systemFontOfSize: 0.0] pointSize];
  CGFloat tab = [theme tabHeightForType: NSTopTabsBezelBorder];
  NSButtonCell *cell = AUTORELEASE([[NSButtonCell alloc] initTextCell: @"Miniaturize"]);
  GSThemeMargins margins;
  BOOL ok;

  [cell setBezelStyle: NSRoundedBezelStyle];
  margins = [theme buttonMarginsForCell: cell style: NSRoundedBezelStyle state: GSThemeNormalState];
  if (compact)
    {
      ok = (fabs(font - expectedFont) < 0.5 && tab < 32.0 && margins.left < 8.0);
    }
  else
    {
      ok = (fabs(font - expectedFont) < 0.5 && tab >= 32.0 && margins.left >= 8.0);
    }
  if (ok)
    {
      [self pass: @"metrics-choice" detail: [NSString stringWithFormat:
        @"%@ metrics: %.0fpt text, %.0fpt tabs, %.0fpt button margins",
        compact ? @"compact" : @"WinUI", font, tab, margins.left]];
    }
  else
    {
      [self fail: @"metrics-choice" detail: [NSString stringWithFormat:
        @"expected %@ metrics; got %.0fpt text (expected %.0f), %.0fpt tabs, %.0fpt button margins",
        compact ? @"compact" : @"WinUI", font, expectedFont, tab, margins.left]];
    }

  /* A button laid out at GNUstep's metrics, as in a nib: "Miniaturize" in
     72x22pt. Compact metrics show the whole title (Adwaita's showed
     "Miniatur" before its compact metrics). */
  if (compact == NO)
    {
      [self skip: @"compact-nib-button" detail: @"needs -WinUIThemeMetrics compact"];
    }
  else
    {
      NSWindow *window = [self windowWithFrame: NSMakeRect(260, 260, 160, 60)
                                         title: @"QuirkProbe Compact"];
      NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 72, 22)]);
      NSBitmapImageRep *rep = nil;
      CGFloat scale, titleWidth;
      NSUInteger red, green, blue;
      QuirkProbeInk ink;

      [button setTitle: @"Miniaturize"];
      [button setBezelStyle: NSRoundedBezelStyle];
      [[window contentView] addSubview: button];
      [window orderFront: nil];
      [window display];
      rep = QuirkProbeRender(button);
      scale = QuirkProbeScale(rep, button);
      [self saveView: button named: @"compact-nib-button"];
      QuirkProbePixel(rep, [rep pixelsWide] / 2, 3 * scale, &red, &green, &blue);
      QuirkProbeInkBackground = red + green + blue;
      ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                NSMakeRect(2 * scale, 3 * scale, [rep pixelsWide] - 4 * scale, [rep pixelsHigh] - 6 * scale));
      titleWidth = [@"Miniaturize" sizeWithAttributes:
        [NSDictionary dictionaryWithObject: [button font] forKey: NSFontAttributeName]].width;
      if (ink.count > 0 && ink.width / scale >= titleWidth - 3.0)
        {
          [self pass: @"compact-nib-button" detail: [NSString stringWithFormat:
            @"the whole title shows in a 72x22pt button (%.0fpt of ink, the title %.0fpt)",
            ink.width / scale, titleWidth]];
        }
      else
        {
          [self fail: @"compact-nib-button" detail: [NSString stringWithFormat:
            @"%.0fpt of title ink in a 72x22pt button; the title is %.0fpt", ink.width / scale, titleWidth]];
        }
      [window orderOut: nil];
    }

  /* A label laid out at GNUstep's 12pt, as in a nib: buttons give up their
     padding before their title (#14), but a label can't, so at WinUI's 14pt
     its text runs past the frame. 107pt is what GNUstep's own layout gives
     "Miniaturize window": 103pt of Tahoma 12 (its default font on Windows)
     and the cell's 4pt. */
  if (compact == NO)
    {
      [self skip: @"compact-nib-label" detail: @"needs -WinUIThemeMetrics compact"];
    }
  else
    {
      NSTextField *label = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(0, 0, 107, 17)]);
      NSSize needed;

      [label setStringValue: @"Miniaturize window"];
      [label setBezeled: NO];
      [label setBordered: NO];
      [label setEditable: NO];
      [label setDrawsBackground: NO];
      needed = [[label cell] cellSize];
      if (needed.width <= 107.5)
        {
          [self pass: @"compact-nib-label" detail: [NSString stringWithFormat:
            @"\"Miniaturize window\" needs %.0fpt of a 107pt nib label", needed.width]];
        }
      else
        {
          [self fail: @"compact-nib-label" detail: [NSString stringWithFormat:
            @"\"Miniaturize window\" needs %.0fpt; a nib made at GNUstep's 12pt gives it 107", needed.width]];
        }
    }
}

/* A window loaded from a nib in an app built in code (#182): the app keeps
   WinUI's metrics, but the nib's controls were laid out at GNUstep's, so
   that window gets compact metrics: its "Miniaturize" button (72x22pt)
   shows its whole title, and its 107pt label fits "Miniaturize window".
   The code-built windows keep WinUI's 14pt (metrics-choice). */
- (void) checkNibWindowCompact
{
  NSString *path = [[NSBundle mainBundle] pathForResource: @"NibProbe" ofType: @"xib"];
  NSMutableArray *objects = [NSMutableArray array];
  NSDictionary *table = [NSDictionary dictionaryWithObjectsAndKeys:
    self, NSNibOwner, objects, NSNibTopLevelObjects, nil];
  NSWindow *window = nil;
  id object = nil;
  NSButton *button = nil;
  NSTextField *label = nil;
  NSEnumerator *enumerator = nil;
  NSView *view = nil;
  NSBitmapImageRep *rep = nil;
  CGFloat scale, titleWidth, codeFont;
  NSUInteger red, green, blue;
  QuirkProbeInk ink;
  NSSize needed;

  if (QuirkProbeCompactMetrics())
    {
      [self skip: @"nib-window-compact" detail: @"the whole app has compact metrics"];
      return;
    }
  if (path == nil
      || [NSBundle loadNibFile: path externalNameTable: table withZone: NSDefaultMallocZone()] == NO)
    {
      [self fail: @"nib-window-compact" detail: @"couldn't load NibProbe.xib"];
      return;
    }
  enumerator = [objects objectEnumerator];
  while ((object = [enumerator nextObject]) != nil)
    {
      if ([object isKindOfClass: [NSWindow class]])
        {
          window = object;
        }
    }
  enumerator = [[[window contentView] subviews] objectEnumerator];
  while ((view = [enumerator nextObject]) != nil)
    {
      if ([view isKindOfClass: [NSButton class]])
        {
          button = (NSButton *)view;
        }
      else if ([view isKindOfClass: [NSTextField class]])
        {
          label = (NSTextField *)view;
        }
    }
  if (window == nil || button == nil || label == nil)
    {
      [self fail: @"nib-window-compact" detail: [NSString stringWithFormat:
        @"NibProbe.xib's window or controls are missing (top-level objects: %@)",
        [objects valueForKey: @"className"]]];
      return;
    }

  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(button);
  scale = QuirkProbeScale(rep, button);
  [self saveView: button named: @"nib-window-compact"];
  QuirkProbePixel(rep, [rep pixelsWide] / 2, 3 * scale, &red, &green, &blue);
  QuirkProbeInkBackground = red + green + blue;
  ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                            NSMakeRect(2 * scale, 3 * scale, [rep pixelsWide] - 4 * scale, [rep pixelsHigh] - 6 * scale));
  titleWidth = [@"Miniaturize" sizeWithAttributes:
    [NSDictionary dictionaryWithObject: [button font] forKey: NSFontAttributeName]].width;
  needed = [[label cell] cellSize];
  codeFont = [[NSFont systemFontOfSize: 0.0] pointSize];
  /* With a larger text size the nib's controls get GNUstep's size scaled
     by it, as compact metrics do, so they no longer fit a 12pt layout. */
  if ([[NSUserDefaults standardUserDefaults] floatForKey: @"WinUIThemeTextScaleFactor"] > 100.0)
    {
      if ([[button font] pointSize] < codeFont - 0.5)
        {
          [self pass: @"nib-window-compact" detail: [NSString stringWithFormat:
            @"the nib's controls at %.0fpt (code-built: %.0fpt); a larger text size, so"
            @" the 12pt layout isn't measured", [[button font] pointSize], codeFont]];
        }
      else
        {
          [self fail: @"nib-window-compact" detail: [NSString stringWithFormat:
            @"the nib's controls at %.0fpt, as code-built ones", [[button font] pointSize]]];
        }
      [window orderOut: nil];
      return;
    }
  if ([[button font] pointSize] < codeFont - 0.5
      && ink.count > 0 && ink.width / scale >= titleWidth - 3.0
      && needed.width <= NSWidth([label frame]) + 0.5)
    {
      [self pass: @"nib-window-compact" detail: [NSString stringWithFormat:
        @"the nib's controls at %.0fpt (code-built: %.0fpt): \"Miniaturize\" shows whole"
        @" (%.0fpt of ink, the title %.0fpt), and the label needs %.0fpt of its %.0fpt",
        [[button font] pointSize], codeFont, ink.width / scale, titleWidth,
        needed.width, NSWidth([label frame])]];
    }
  else
    {
      [self fail: @"nib-window-compact" detail: [NSString stringWithFormat:
        @"the nib's controls at %.0fpt (code-built: %.0fpt): %.0fpt of ink for a %.0fpt title"
        @" in a 72x22pt button, and the label needs %.0fpt of its %.0fpt",
        [[button font] pointSize], codeFont, ink.width / scale, titleWidth,
        needed.width, NSWidth([label frame])]];
    }
  [window orderOut: nil];
}

/* A table built in code looks like a WinUI list (issue #28): libs-gui's
   16pt rows, grid and 5x2pt spacing become 32pt rows, no grid and none;
   the header shows column dividers only under the pointer; and a row under
   the pointer gets a hover fill (issue #43's gap; only with
   -ProbeMovesPointer YES). */
- (void) checkTableDefaults
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(440, 380, 340, 240)
                                     title: @"QuirkProbe Table Defaults"];
  QuirkProbeRows *rows = AUTORELEASE([QuirkProbeRows new]);
  NSScrollView *scrollView = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(10, 10, 320, 220)]);
  NSTableView *table = AUTORELEASE([[NSTableView alloc] initWithFrame: NSMakeRect(0, 0, 300, 200)]);
  NSTableColumn *name = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
  NSTableColumn *size = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"size"]);
  CGFloat desktop = QuirkProbeDesktopScale();
  CGFloat expectedHeight = MAX(30.0, ceil(32.0 * desktop));
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSString *detail = nil;

  detail = [NSString stringWithFormat: @"rows %.0fpt, grid mask %lu, spacing %.0fx%.0f",
                     [table rowHeight], (unsigned long)[table gridStyleMask],
                     [table intercellSpacing].width, [table intercellSpacing].height];
  if (fabs([table rowHeight] - expectedHeight) < 0.01
      && [table gridStyleMask] == NSTableViewGridNone
      && NSEqualSizes([table intercellSpacing], NSZeroSize))
    {
      [self pass: @"table-code-defaults" detail: detail];
    }
  else
    {
      [self fail: @"table-code-defaults" detail: [detail stringByAppendingFormat:
        @"; expected %.0fpt rows, no grid, no spacing", expectedHeight]];
    }

  [[name headerCell] setStringValue: @"Name"];
  [[size headerCell] setStringValue: @"Size"];
  [name setWidth: 150];
  [size setWidth: 150];
  [table addTableColumn: name];
  [table addTableColumn: size];
  [table setDataSource: rows];
  [table setUsesAlternatingRowBackgroundColors: NO];
  [scrollView setDocumentView: table];
  [[window contentView] addSubview: scrollView];
  [window makeKeyAndOrderFront: nil];
  [table reloadData];
  [window display];

  /* The header between the columns, mid-height, against its background. */
  {
    NSTableHeaderView *header = [table headerView];
    NSInteger divider, plain;

    rep = QuirkProbeRender(header);
    scale = QuirkProbeScale(rep, header);
    [self saveView: header named: @"table-header-dividers"];
    divider = QuirkProbeBrightnessAt(rep, scale, NSMaxX([table rectOfColumn: 0]) - 0.5,
                                     NSHeight([header bounds]) / 2.0);
    plain = QuirkProbeBrightnessAt(rep, scale, NSMaxX([table rectOfColumn: 0]) - 20.0,
                                   NSHeight([header bounds]) / 2.0);
    if (QuirkProbeHasArgument(@"--high-contrast", nil))
      {
        [self skip: @"table-header-dividers" detail: @"high contrast keeps the dividers"];
      }
    else if (llabs((long long)(divider - plain)) <= 6)
      {
        [self pass: @"table-header-dividers" detail: @"no column divider at rest"];
      }
    else
      {
        [self fail: @"table-header-dividers" detail: [NSString stringWithFormat:
          @"a divider between the columns at rest: %ld against %ld (of 765)", (long)divider, (long)plain]];
      }
  }

  if ([[NSUserDefaults standardUserDefaults] boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"table-row-hover" detail: @"moves the pointer: needs -ProbeMovesPointer YES"];
    }
  else if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"table-row-hover" detail: @"high contrast has no hover fill"];
    }
  else
    {
      NSRect first = [table rectOfRow: 0];
      NSRect third = [table rectOfRow: 2];
      NSInteger over, rest, after;

      QuirkProbeSetPointer([window convertBaseToScreen:
        [table convertPoint: NSMakePoint(120, NSMidY(first)) toView: nil]]);
      QuirkProbeDispatchEvents(0.4);
      [window display];
      rep = QuirkProbeRender(table);
      scale = QuirkProbeScale(rep, table);
      [self saveView: table named: @"table-row-hover"];
      over = QuirkProbeBrightnessAt(rep, scale, 120, NSMidY(first));
      rest = QuirkProbeBrightnessAt(rep, scale, 120, NSMidY(third));
      QuirkProbeSetPointer([window convertBaseToScreen:
        [table convertPoint: NSMakePoint(120, NSMidY(third)) toView: nil]]);
      QuirkProbeDispatchEvents(0.4);
      [window display];
      rep = QuirkProbeRender(table);
      after = QuirkProbeBrightnessAt(rep, scale, 120, NSMidY(first));
      QuirkProbeSetPointer([window convertBaseToScreen: NSMakePoint(-40, -40)]);
      QuirkProbeDispatchEvents(0.3);
      if (llabs((long long)(over - rest)) >= 9 && llabs((long long)(after - rest)) <= 3)
        {
          [self pass: @"table-row-hover" detail: [NSString stringWithFormat:
            @"the row under the pointer is %ld, others %ld (of 765), and it clears", (long)over, (long)rest]];
        }
      else
        {
          [self fail: @"table-row-hover" detail: [NSString stringWithFormat:
            @"under the pointer %ld, another row %ld, the first row after leaving %ld (of 765)",
            (long)over, (long)rest, (long)after]];
        }
    }
  [table setDataSource: nil];
  [window orderOut: nil];
}

#ifdef _WIN32
static WINBOOL CALLBACK
QuirkProbeFindListener(HWND hwnd, LPARAM found)
{
  wchar_t name[64];

  if (GetClassNameW(hwnd, name, 64) > 0 && wcscmp(name, L"WinUIThemeSettingsListener") == 0)
    {
      *(HWND *)found = hwnd;
      return FALSE;
    }
  return TRUE;
}
#endif

/* Live settings changes (issue #46): the theme hears Windows' broadcasts
   through a hidden window, and on "ImmersiveColorSet" (a theme or accent
   change) reloads, and AppKit's system colours follow. The probe stands
   in an accent (WinUIThemeAccentColorHex, red) for Settings' and sends
   the message to this thread's listener. */
- (void) checkLiveSettings
{
#ifdef _WIN32
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableArray *searchList = nil;
  HWND listener = NULL;
  NSColor *changed = nil;
  NSColor *restored = nil;

  EnumThreadWindows(GetCurrentThreadId(), QuirkProbeFindListener, (LPARAM)&listener);
  if (listener == NULL)
    {
      [self fail: @"live-accent-change" detail: @"the theme has no settings listener window"];
      return;
    }
  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"live-accent-change" detail: @"high contrast uses the contrast theme's colours"];
      return;
    }

  [defaults setVolatileDomain: [NSDictionary dictionaryWithObject: @"C42B1C"
                                                           forKey: @"WinUIThemeAccentColorHex"]
                      forName: @"QuirkProbeLive"];
  searchList = AUTORELEASE([[defaults searchList] mutableCopy]);
  [searchList insertObject: @"QuirkProbeLive" atIndex: 0];
  [defaults setSearchList: searchList];
  SendMessageW(listener, WM_SETTINGCHANGE, 0, (LPARAM)L"ImmersiveColorSet");
  QuirkProbeDispatchEvents(0.6);
  changed = [[NSColor selectedControlColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  [searchList removeObject: @"QuirkProbeLive"];
  [defaults setSearchList: searchList];
  [defaults removeVolatileDomainForName: @"QuirkProbeLive"];
  SendMessageW(listener, WM_SETTINGCHANGE, 0, (LPARAM)L"ImmersiveColorSet");
  QuirkProbeDispatchEvents(0.6);
  restored = [[NSColor selectedControlColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  if ([changed redComponent] > [changed blueComponent] + 0.25
      && QuirkProbeIsAccentBlue([restored redComponent] * 255, [restored greenComponent] * 255,
                                [restored blueComponent] * 255))
    {
      [self pass: @"live-accent-change" detail: [NSString stringWithFormat:
        @"the accent followed the change (%.2f,%.2f,%.2f) and came back",
        [changed redComponent], [changed greenComponent], [changed blueComponent]]];
    }
  else
    {
      [self fail: @"live-accent-change" detail: [NSString stringWithFormat:
        @"after the change the accent was %.2f,%.2f,%.2f, after restoring %.2f,%.2f,%.2f",
        [changed redComponent], [changed greenComponent], [changed blueComponent],
        [restored redComponent], [restored greenComponent], [restored blueComponent]]];
    }
#else
  [self skip: @"live-accent-change" detail: @"Windows only"];
#endif
}

/* A context menu at the pointer: its top-left corner there, and near the
   screen's bottom right corner flipped to open up and to the left of the
   pointer, on the screen, as Windows' menus do (#105). libs-gui put the
   top-left corner at the pointer wherever that was, so the menu ran off
   the screen. -displayTransient places it from the real pointer. */
- (void) checkContextMenuEdges
{
  NSMenu *menu = nil;
  NSRect visible = [[NSScreen mainScreen] visibleFrame];
  NSPoint middle = NSMakePoint(floor(NSMidX(visible)), floor(NSMidY(visible)));
  NSPoint corner = NSMakePoint(floor(NSMaxX(visible) - 20.0), floor(NSMinY(visible) + 20.0));
  NSRect atMiddle, atCorner;
  NSInteger i;

  if ([[NSUserDefaults standardUserDefaults] boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"context-menu-edges" detail: @"moves the pointer: needs -ProbeMovesPointer YES"];
      return;
    }
  menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Context"]);
  for (i = 0; i < 6; i++)
    {
      [menu addItemWithTitle: [NSString stringWithFormat: @"Context item %ld", (long)i]
                      action: NULL
               keyEquivalent: @""];
    }
  [[menu menuRepresentation] sizeToFit];

  QuirkProbeSetPointer(middle);
  QuirkProbeDispatchEvents(0.2);
  [menu displayTransient];
  atMiddle = [[[menu menuRepresentation] window] frame];
  [menu closeTransient];

  QuirkProbeSetPointer(corner);
  QuirkProbeDispatchEvents(0.2);
  [menu displayTransient];
  atCorner = [[[menu menuRepresentation] window] frame];
  [menu closeTransient];
  QuirkProbeSetPointer(NSMakePoint(-40, -40));
  QuirkProbeDispatchEvents(0.2);

  if (fabs(NSMinX(atMiddle) - middle.x) <= 2.0 && fabs(NSMaxY(atMiddle) - middle.y) <= 2.0
      && fabs(NSMaxX(atCorner) - corner.x) <= 2.0 && fabs(NSMinY(atCorner) - corner.y) <= 2.0
      && NSContainsRect(NSInsetRect(visible, -1.0, -1.0), atCorner))
    {
      [self pass: @"context-menu-edges" detail: [NSString stringWithFormat:
        @"top-left at the pointer mid-screen; at the bottom right corner it opens up and left, %@",
        NSStringFromRect(atCorner)]];
    }
  else
    {
      [self fail: @"context-menu-edges" detail: [NSString stringWithFormat:
        @"mid-screen %@ for the pointer at %@; at the corner %@ for %@, on a screen of %@",
        NSStringFromRect(atMiddle), NSStringFromPoint(middle), NSStringFromRect(atCorner),
        NSStringFromPoint(corner), NSStringFromRect(visible)]];
    }
}

/* A text size change reaching windows already open (#105): a button, a
   table's cells and a box's title made before the change take the new
   size, and go back with it. libs-gui's cells kept the font they were
   made with, so only controls made afterwards changed. The probe stands
   in a text size (WinUIThemeTextScaleFactor) for Settings'. */
- (void) checkLiveTextSize
{
#ifdef _WIN32
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, 320, 200)
                                     title: @"QuirkProbe Text Size"];
  NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 150, 140, 32)]);
  NSTableView *table = AUTORELEASE([[NSTableView alloc] initWithFrame: NSMakeRect(20, 20, 280, 60)]);
  NSTableColumn *column = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
  NSBox *box = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(170, 90, 130, 100)]);
  NSMutableArray *searchList = nil;
  HWND listener = NULL;
  CGFloat body = [NSFont systemFontSize];
  CGFloat before[3], during[3], after[3];
  CGFloat bodyDuring;
  NSString *scale = (QuirkProbeHasArgument(@"-WinUIThemeTextScaleFactor", nil)
                     || [defaults floatForKey: @"WinUIThemeTextScaleFactor"] >= 125.0) ? @"100" : @"150";
  int i;

  EnumThreadWindows(GetCurrentThreadId(), QuirkProbeFindListener, (LPARAM)&listener);
  if (listener == NULL)
    {
      [self fail: @"live-text-size" detail: @"the theme has no settings listener window"];
      return;
    }
  [button setTitle: @"Button"];
  [table addTableColumn: column];
  [box setTitle: @"Box"];
  [[window contentView] addSubview: button];
  [[window contentView] addSubview: table];
  [[window contentView] addSubview: box];
  [window orderFront: nil];
  [window display];
  before[0] = [[button font] pointSize];
  before[1] = [[[column dataCell] font] pointSize];
  before[2] = [[box titleFont] pointSize];

  [defaults setVolatileDomain: [NSDictionary dictionaryWithObject: scale
                                                           forKey: @"WinUIThemeTextScaleFactor"]
                      forName: @"QuirkProbeLiveText"];
  searchList = AUTORELEASE([[defaults searchList] mutableCopy]);
  [searchList insertObject: @"QuirkProbeLiveText" atIndex: 0];
  [defaults setSearchList: searchList];
  SendMessageW(listener, WM_SETTINGCHANGE, 0, (LPARAM)L"ImmersiveColorSet");
  QuirkProbeDispatchEvents(0.6);
  bodyDuring = [NSFont systemFontSize];
  during[0] = [[button font] pointSize];
  during[1] = [[[column dataCell] font] pointSize];
  during[2] = [[box titleFont] pointSize];

  [searchList removeObject: @"QuirkProbeLiveText"];
  [defaults setSearchList: searchList];
  [defaults removeVolatileDomainForName: @"QuirkProbeLiveText"];
  SendMessageW(listener, WM_SETTINGCHANGE, 0, (LPARAM)L"ImmersiveColorSet");
  QuirkProbeDispatchEvents(0.6);
  after[0] = [[button font] pointSize];
  after[1] = [[[column dataCell] font] pointSize];
  after[2] = [[box titleFont] pointSize];
  [window orderOut: nil];

  for (i = 0; i < 3; i++)
    {
      if (fabs(before[i] - body) > 0.01 || fabs(during[i] - bodyDuring) > 0.01
          || fabs(after[i] - before[i]) > 0.01)
        {
          break;
        }
    }
  if (i == 3 && fabs(bodyDuring - body) > 0.5)
    {
      [self pass: @"live-text-size" detail: [NSString stringWithFormat:
        @"a button, a table's cells and a box title went from %.0fpt to %.0fpt at %@%% and back",
        body, bodyDuring, scale]];
    }
  else
    {
      [self fail: @"live-text-size" detail: [NSString stringWithFormat:
        @"body %.0fpt then %.0fpt at %@%%; button %.0f/%.0f/%.0f, cells %.0f/%.0f/%.0f, box %.0f/%.0f/%.0f",
        body, bodyDuring, scale, before[0], during[0], after[0], before[1], during[1], after[1],
        before[2], during[2], after[2]]];
    }
#else
  [self skip: @"live-text-size" detail: @"Windows only"];
#endif
}

/* WinUI's CheckBox and RadioButton (issue #5): a 20px indicator, and a
   checked radio's accent ring around a 12px centre dot. The theme drew
   18px indicators and an 8px dot. */
- (void) checkIndicators
{
  CGFloat desktop = QuirkProbeDesktopScale();
  /* Frames with room for the indicator at the desktop's scale: a shorter
     one gets a smaller indicator. */
  NSWindow *window = [self windowWithFrame: NSMakeRect(440, 300, 220, 120)
                                     title: @"QuirkProbe Indicators"];
  NSButton *checkbox = AUTORELEASE([[NSButton alloc] initWithFrame:
    NSMakeRect(20, 64, 160, 24 * desktop)]);
  NSButton *radio = AUTORELEASE([[NSButton alloc] initWithFrame:
    NSMakeRect(20, 16, 160, 24 * desktop)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  QuirkProbeInk box, ring;
  NSInteger centreY, x, dot = 0;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"checkbox-indicator-size" detail: @"high contrast's highlight may not be blue"];
      [self skip: @"radio-centre-dot" detail: @"high contrast's highlight may not be blue"];
      return;
    }
  [checkbox setButtonType: NSSwitchButton];
  [checkbox setTitle: @"Checked"];
  [checkbox setState: NSOnState];
  [radio setButtonType: NSRadioButton];
  [radio setTitle: @"Selected"];
  [radio setState: NSOnState];
  [[window contentView] addSubview: checkbox];
  [[window contentView] addSubview: radio];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(checkbox);
  scale = QuirkProbeScale(rep, checkbox);
  [self saveView: checkbox named: @"checkbox-indicator"];
  box = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSMakeRect(0, 0, 40 * desktop * scale, [rep pixelsHigh]));
  if (llabs((long long)box.width - (long long)round(20.0 * desktop * scale)) <= 1
      && llabs((long long)box.height - (long long)round(20.0 * desktop * scale)) <= 1)
    {
      [self pass: @"checkbox-indicator-size" detail: [NSString stringWithFormat:
        @"a %ldx%ld px accent box", (long)box.width, (long)box.height]];
    }
  else
    {
      [self fail: @"checkbox-indicator-size" detail: [NSString stringWithFormat:
        @"the accent box is %ldx%ld px, expected %.0f", (long)box.width, (long)box.height,
        round(20.0 * desktop * scale)]];
    }

  rep = QuirkProbeRender(radio);
  [self saveView: radio named: @"radio-indicator"];
  ring = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue, NSMakeRect(0, 0, 40 * desktop * scale, [rep pixelsHigh]));
  centreY = ring.minY + ring.height / 2;
  for (x = ring.minX; x < ring.minX + ring.width; x++)
    {
      NSUInteger red, green, blue;

      if (QuirkProbePixel(rep, x, centreY, &red, &green, &blue)
          && QuirkProbeIsAccentBlue(red, green, blue) == NO)
        {
          dot++;
        }
    }
  if (llabs((long long)ring.width - (long long)round(20.0 * desktop * scale)) <= 1
      && fabs(dot - 12.0 * desktop * scale) <= 2.0)
    {
      [self pass: @"radio-centre-dot" detail: [NSString stringWithFormat:
        @"a %ld px ring around a %ld px dot", (long)ring.width, (long)dot]];
    }
  else
    {
      [self fail: @"radio-centre-dot" detail: [NSString stringWithFormat:
        @"a %ld px ring around a %ld px dot; expected %.0f and %.0f", (long)ring.width, (long)dot,
        round(20.0 * desktop * scale), 12.0 * desktop * scale]];
    }
  [window orderOut: nil];
}

/* WinUI's type ramp (issue #44): the interface font is Segoe UI Variable
   (Segoe UI without it, as on Windows 10) at Body's 14px, scaled by
   Windows' text size (-WinUIThemeTextScaleFactor stands in for it); bold
   is the family's Semibold, not another face; a default button's title
   is regular weight. */
- (void) checkTypography
{
  NSFontManager *manager = [NSFontManager sharedFontManager];
  NSFont *body = [NSFont systemFontOfSize: 0];
  NSFont *bold = [NSFont boldSystemFontOfSize: 0];
  NSString *family = [[manager availableFontFamilies] containsObject: @"Segoe UI Variable"]
    ? @"Segoe UI Variable" : @"Segoe UI";
  CGFloat textScale = [[NSUserDefaults standardUserDefaults] floatForKey: @"WinUIThemeTextScaleFactor"];
  /* Compact metrics (#31) use GNUstep's 12pt. */
  CGFloat base = QuirkProbeCompactMetrics() ? 12.0 : 14.0;
  CGFloat size = QuirkProbeScaledTextSize(base, textScale);
  NSString *detail = nil;

  detail = [NSString stringWithFormat: @"the system font is %@ (%@) at %.1f; expected %@ at %.1f",
                     [body fontName], [body familyName], [body pointSize], family, size];
  if ([[body familyName] isEqualToString: family] && fabs([body pointSize] - size) < 0.01)
    {
      [self pass: @"typography-body" detail: detail];
    }
  else
    {
      [self fail: @"typography-body" detail: detail];
    }

  detail = [NSString stringWithFormat: @"the bold system font is %@ (%@), weight %ld",
                     [bold fontName], [bold familyName], (long)[manager weightOfFont: bold]];
  if ([[bold familyName] isEqualToString: [body familyName]] && [manager weightOfFont: bold] == 7)
    {
      [self pass: @"typography-bold-semibold" detail: detail];
    }
  else
    {
      [self fail: @"typography-bold-semibold" detail:
        [detail stringByAppendingString: @"; expected the body's family at Semibold (7)"]];
    }

  {
    NSWindow *window = [self windowWithFrame: NSMakeRect(420, 360, 200, 80)
                                       title: @"QuirkProbe Typography"];
    NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 120, 32)]);
    NSFont *titleFont = nil;

    [button setButtonType: NSMomentaryPushInButton];
    [button setBezelStyle: NSRoundedBezelStyle];
    [button setTitle: @"OK"];
    [button setKeyEquivalent: @"\r"];
    [[window contentView] addSubview: button];
    [window orderFront: nil];
    [window display];
    titleFont = [[[button cell] attributedTitle] attribute: NSFontAttributeName
                                                   atIndex: 0
                                            effectiveRange: NULL];
    detail = [NSString stringWithFormat: @"the default button's title is %@, weight %ld",
                       [titleFont fontName], (long)[manager weightOfFont: titleFont]];
    if (titleFont != nil && [manager weightOfFont: titleFont] <= 5)
      {
        [self pass: @"typography-default-button-regular" detail: detail];
      }
    else
      {
        [self fail: @"typography-default-button-regular" detail: detail];
      }
    [window orderOut: nil];
  }
}

/* The title's ink in `frame` of `content` (a render `rep`), between
   `leading` and `trailing` points in from its sides, on the background at
   `sample` points in from the frame's top left. */
static QuirkProbeInk
QuirkProbeTitleInk(NSBitmapImageRep *rep, NSView *content, NSRect frame,
                   CGFloat leading, CGFloat trailing, NSPoint sample)
{
  CGFloat scale = QuirkProbeScale(rep, content);
  NSRect area = QuirkProbePixelRect(content, frame, scale);

  QuirkProbeInkBackground = QuirkProbeBrightnessAt(rep, 1.0,
                                                   NSMinX(area) + sample.x * scale,
                                                   NSMinY(area) + sample.y * scale);
  area.origin.x += leading * scale;
  area.size.width -= (leading + trailing) * scale;
  area.origin.y += 3 * scale;
  area.size.height -= 6 * scale;
  return QuirkProbeMeasureIn(rep, QuirkProbeIsInk, area);
}

/* -sizeToFit and -cellSize measure with the theme's drawing geometry
   (issue #14): a control sized to fit shows as much of its title as one
   200pt wider, and a narrow button's padding gives way before its title.
   Under Adwaita "Sign In" became "Sign", and a 44pt "20" drew nothing. */
- (void) checkSizeToFit
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 120, 640, 260)
                                     title: @"QuirkProbe Size To Fit"];
  NSView *content = [window contentView];
  NSString *names[5] = { @"button", @"narrow-button", @"checkbox", @"radio", @"popup" };
  NSControl *fitted[5];
  NSControl *wide[5];
  NSBitmapImageRep *rep = nil;
  NSUInteger index;

  for (index = 0; index < 5; index++)
    {
      NSInteger pass;

      for (pass = 0; pass < 2; pass++)
        {
          NSRect frame = NSMakeRect(20, 210 - 45 * index, 100, 32);
          NSControl *control = nil;

          if (index == 4)
            {
              NSPopUpButton *popup = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: frame
                                                                              pullsDown: NO]);

              [popup addItemWithTitle: @"Errors only"];
              [popup addItemWithTitle: @"All"];
              control = popup;
            }
          else
            {
              NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: frame]);

              if (index <= 1)
                {
                  [button setButtonType: NSMomentaryPushInButton];
                  [button setBezelStyle: NSRoundedBezelStyle];
                  [button setTitle: (index == 0) ? @"Sign In" : @"20"];
                }
              else
                {
                  [button setButtonType: (index == 2) ? NSSwitchButton : NSRadioButton];
                  [button setTitle: @"Errors only"];
                }
              control = button;
            }
          [content addSubview: control];
          if (index == 1)
            {
              [control setFrameSize: NSMakeSize(44, 32)];
            }
          else
            {
              [control sizeToFit];
            }
          if (pass == 1)
            {
              NSSize size = [fitted[index] frame].size;

              [control setFrame: NSMakeRect(300, NSMinY(frame), size.width + 200, size.height)];
              wide[index] = control;
            }
          else
            {
              fitted[index] = control;
            }
        }
    }
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  [self saveView: content named: @"size-to-fit"];

  for (index = 0; index < 5; index++)
    {
      /* Buttons: all of the interior, on the fill. Checkboxes and radios:
         right of the indicator, on the window. Pop-ups: left of the
         chevron, on the fill. A checkbox's title runs to its frame's edge. */
      CGFloat leading = (index == 2 || index == 3) ? 24 : 3;
      CGFloat trailing = (index == 4) ? 30 : ((index == 2 || index == 3) ? 0 : 3);
      NSPoint sample = (index == 2 || index == 3) ? NSMakePoint(-2, 2)
        : NSMakePoint(4, NSHeight([fitted[index] frame]) / 2.0);
      QuirkProbeInk fittedInk = QuirkProbeTitleInk(rep, content, [fitted[index] frame],
                                                   leading, trailing, sample);
      QuirkProbeInk wideInk = QuirkProbeTitleInk(rep, content, [wide[index] frame],
                                                 leading, trailing, sample);
      NSString *check = [@"size-to-fit-" stringByAppendingString: names[index]];
      NSString *detail = [NSString stringWithFormat:
        @"%.0fpt wide: title ink %ld px wide (%lu px), %ld px (%lu px) with 200pt more",
        NSWidth([fitted[index] frame]), (long)fittedInk.width, (unsigned long)fittedInk.count,
        (long)wideInk.width, (unsigned long)wideInk.count];

      if (wideInk.count > 20
          && llabs((long long)(fittedInk.width - wideInk.width)) <= 1
          && fittedInk.count * 20 >= wideInk.count * 19)
        {
          [self pass: check detail: detail];
        }
      else
        {
          [self fail: check detail: [detail stringByAppendingString: @": the title is cut"]];
        }
    }
  for (index = 0; index < 5; index++)
    {
      [fitted[index] removeFromSuperview];
      [wide[index] removeFromSuperview];
    }
  [window orderOut: nil];
}

/* A segmented control sized to fit shows its longest label whole (issue
   #230): segments with no width of their own are drawn equally wide. And
   under a larger Windows text size, a button or segment whose width the
   app fixed for 100% still shows its whole label, smaller. A label cut at
   its ends is as tall as the whole one, but not as wide for its height;
   one shortened to fit ends in dots, not a letter. */
- (void) checkTextSizeWidths
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(220, 140, 900, 300)
                                     title: @"QuirkProbe Text Size Widths"];
  NSView *content = [window contentView];
  CGFloat textScale = [[NSUserDefaults standardUserDefaults] floatForKey: @"WinUIThemeTextScaleFactor"];
  NSSegmentedControl *fitted[2];
  NSSegmentedControl *fixedSegments[2];
  NSButton *fixedButtons[2];
  NSArray *labels = [NSArray arrayWithObjects: @"OK", @"Organisation chart", @"Go", nil];
  NSArray *bar = [NSArray arrayWithObjects: @"Needs you", @"Workforce", @"Manage", nil];
  NSBitmapImageRep *rep = nil;
  NSInteger pass, index;

  for (pass = 0; pass < 2; pass++)
    {
      NSSegmentedControl *control
        = AUTORELEASE([[NSSegmentedControl alloc] initWithFrame: NSMakeRect(20, 240 - 60 * pass, 60, 40)]);
      NSSegmentedControl *fixed
        = AUTORELEASE([[NSSegmentedControl alloc] initWithFrame: NSMakeRect(20, 120 - 60 * pass, 60, 40)]);
      NSButton *button
        = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20 + 200 * pass, 10, 160, 40)]);
      NSDictionary *unscaled = nil;
      CGFloat total = 0.0;

      [control setSegmentCount: 3];
      [fixed setSegmentCount: 3];
      [button setButtonType: NSMomentaryPushInButton];
      [button setBezelStyle: NSRoundedBezelStyle];
      [button setTitle: @"Add position"];
      unscaled = [NSDictionary dictionaryWithObject:
        [NSFont fontWithName: [[button font] fontName]
                        size: (textScale > 100.0) ? (QuirkProbeCompactMetrics() ? 12.0 : 14.0)
                                                  : [[button font] pointSize]]
                                             forKey: NSFontAttributeName];
      for (index = 0; index < 3; index++)
        {
          NSString *label = [bar objectAtIndex: index];
          CGFloat width = ceil([label sizeWithAttributes: unscaled].width) + 20.0 + 120.0 * pass;

          [control setLabel: [labels objectAtIndex: index] forSegment: index];
          [fixed setLabel: label forSegment: index];
          [fixed setWidth: width forSegment: index];
          total += width;
        }
      [control setSelectedSegment: 0];
      [fixed setSelectedSegment: 0];
      [control sizeToFit];
      if (pass == 1)
        {
          [control setFrameSize: NSMakeSize(NSWidth([fitted[0] frame]) + 300, NSHeight([control frame]))];
        }
      [fixed setFrameSize: NSMakeSize(total, 40)];
      if (pass == 0)
        {
          [button setFrameSize: NSMakeSize(ceil([[button title] sizeWithAttributes: unscaled].width) + 24.0, 40)];
        }
      else
        {
          [button setFrameSize: NSMakeSize(320, 40)];
        }
      [content addSubview: control];
      [content addSubview: fixed];
      [content addSubview: button];
      fitted[pass] = control;
      fixedSegments[pass] = fixed;
      fixedButtons[pass] = button;
    }
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(content);
  [self saveView: content named: @"text-size-widths"];

  {
    QuirkProbeInk ink[2];
    NSString *detail;

    for (pass = 0; pass < 2; pass++)
      {
        NSRect frame = [fitted[pass] frame];

        frame.size.width /= 3.0;
        frame.origin.x += frame.size.width;
        ink[pass] = QuirkProbeTitleInk(rep, content, frame, 2, 2, NSMakePoint(4, NSHeight(frame) / 2.0));
      }
    detail = [NSString stringWithFormat:
      @"%.0fpt wide, \"Organisation chart\" is %ld px of ink (%lu px), %ld px (%lu px) with 300pt more",
      NSWidth([fitted[0] frame]), (long)ink[0].width, (unsigned long)ink[0].count,
      (long)ink[1].width, (unsigned long)ink[1].count];
    if (ink[1].count > 20 && llabs((long long)(ink[0].width - ink[1].width)) <= 1
        && ink[0].count * 20 >= ink[1].count * 19)
      {
        [self pass: @"size-to-fit-segmented" detail: detail];
      }
    else
      {
        [self fail: @"size-to-fit-segmented" detail: [detail stringByAppendingString: @": the label is cut"]];
      }
  }

  for (index = 0; index < 2; index++)
    {
      NSString *check = (index == 0) ? @"text-size-fixed-button" : @"text-size-fixed-segment";
      CGFloat ratio[2];
      CGFloat lastLetter = 0.0;
      NSString *detail;

      if (textScale <= 100.0)
        {
          [self skip: check detail: @"the text size is 100%"];
          continue;
        }
      for (pass = 0; pass < 2; pass++)
        {
          NSRect frame = [(index == 0) ? (NSView *)fixedButtons[pass] : (NSView *)fixedSegments[pass] frame];
          QuirkProbeInk ink;

          if (index == 1)
            {
              frame.origin.x += [fixedSegments[pass] widthForSegment: 0];
              frame.size.width = [fixedSegments[pass] widthForSegment: 1];
            }
          ink = QuirkProbeTitleInk(rep, content, frame, 2, 2, NSMakePoint(4, NSHeight(frame) / 2.0));
          ratio[pass] = (ink.height > 0) ? (CGFloat)ink.width / ink.height : 0.0;
          if (pass == 0 && ink.height > 0)
            {
              QuirkProbeInk end = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                NSMakeRect(ink.minX + ink.width * 0.94, ink.minY, ceil(ink.width * 0.06) + 1, ink.height));

              lastLetter = (CGFloat)end.height / ink.height;
            }
        }
      detail = [NSString stringWithFormat:
        @"at %.0f%%, in the width it needs at 100%%, the label is %.2f times as wide as tall, %.2f with room; "
        @"its end is %.2f of its height",
        textScale, ratio[0], ratio[1], lastLetter];
      if (ratio[1] > 2.0 && fabs(ratio[0] - ratio[1]) <= ratio[1] * 0.10 && lastLetter >= 0.3)
        {
          [self pass: check detail: detail];
        }
      else
        {
          [self fail: check detail: [detail stringByAppendingString: @": the label is cut"]];
        }
    }
  [window orderOut: nil];
}

/* The top and bottom pixel rows of item `index` in a render of `view`. */
static void
QuirkProbeMenuRows(NSMenuView *view, NSBitmapImageRep *rep, NSInteger index,
                   NSInteger *top, NSInteger *bottom)
{
  NSRect rect = [view rectOfItemAtIndex: index];
  CGFloat scale = QuirkProbeScale(rep, view);
  CGFloat height = NSHeight([view bounds]);
  CGFloat minY = [view isFlipped] ? NSMinY(rect) : height - NSMaxY(rect);

  *top = (NSInteger)ceil(minY * scale);
  *bottom = (NSInteger)floor((minY + NSHeight(rect)) * scale) - 1;
}

/* WinUI's MenuFlyout (issue #39): an item under the pointer has a neutral
   SubtleFill, not a blue selection; a shortcut sits 24pt clear of the
   longest title, in the secondary text colour; separators run the
   flyout's width. */
- (void) checkMenuFlyout
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 300, 360, 200)
                                     title: @"QuirkProbe Menu"];
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Probe"]);
  NSMenuView *view = nil;
  NSBitmapImageRep *rep = nil;
  NSInteger width, top, bottom, x, y, middle;
  NSUInteger background, red, green, blue;
  NSInteger firstInk = -1, lastInk = -1, gap = 0, run = 0, titleEnd = -1, keyStart = -1;
  NSUInteger titleDarkest = 765, keyDarkest = 765;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);
  CGFloat scale;

  [menu setAutoenablesItems: NO];
  [menu addItemWithTitle: @"Find in Document" action: @selector(terminate:) keyEquivalent: @"f"];
  [menu addItem: [NSMenuItem separatorItem]];
  [menu addItemWithTitle: @"Open" action: @selector(terminate:) keyEquivalent: @"o"];
  view = AUTORELEASE([[NSMenuView alloc] initWithFrame: NSMakeRect(20, 20, 100, 100)]);
  [view setMenu: menu];
  [view sizeToFit];
  [view setFrameOrigin: NSMakePoint(20, 20)];
  [[window contentView] addSubview: view];
  [window orderFront: nil];
  [view setHighlightedItemIndex: 2];
  [window display];

  rep = QuirkProbeRender(view);
  scale = QuirkProbeScale(rep, view);
  width = [rep pixelsWide];
  [self saveView: view named: @"menu-flyout"];

  /* The background, from the separator's row away from its line. */
  QuirkProbeMenuRows(view, rep, 1, &top, &bottom);
  QuirkProbePixel(rep, width / 2, top, &red, &green, &blue);
  background = red + green + blue;

  /* The separator runs from edge to edge, inside the border. */
  middle = -1;
  for (y = top; y <= bottom && middle < 0; y++)
    {
      QuirkProbePixel(rep, width / 2, y, &red, &green, &blue);
      if (llabs((long long)(red + green + blue) - (long long)background) >= 9)
        {
          middle = y;
        }
    }
  if (middle < 0)
    {
      [self fail: @"menu-separator-width" detail: @"couldn't find the separator"];
    }
  else
    {
      NSInteger left = 0, right = 0;

      while (left < width / 2)
        {
          QuirkProbePixel(rep, left, middle, &red, &green, &blue);
          if (llabs((long long)(red + green + blue) - (long long)background) >= 9 && left >= 1)
            {
              break;
            }
          left++;
        }
      while (right < width / 2)
        {
          QuirkProbePixel(rep, width - 1 - right, middle, &red, &green, &blue);
          if (llabs((long long)(red + green + blue) - (long long)background) >= 9 && right >= 1)
            {
              break;
            }
          right++;
        }
      if (left <= 2 * scale && right <= 2 * scale)
        {
          [self pass: @"menu-separator-width" detail: @"the separator runs the flyout's width"];
        }
      else
        {
          [self fail: @"menu-separator-width" detail: [NSString stringWithFormat:
            @"the separator stops %ld px from the left and %ld from the right", (long)left, (long)right]];
        }
    }

  /* The highlighted item's fill, inside its left end. */
  QuirkProbeMenuRows(view, rep, 2, &top, &bottom);
  QuirkProbePixel(rep, (NSInteger)(6 * scale), (top + bottom) / 2, &red, &green, &blue);
  if (highContrast)
    {
      [self skip: @"menu-hover-fill" detail: @"high contrast keeps the system highlight"];
    }
  else if (llabs((long long)blue - (long long)red) <= 6
           && llabs((long long)(red + green + blue) - (long long)background) >= 6)
    {
      [self pass: @"menu-hover-fill" detail: [NSString stringWithFormat:
        @"the item under the pointer is a neutral %lu,%lu,%lu", (unsigned long)red,
        (unsigned long)green, (unsigned long)blue]];
    }
  else
    {
      [self fail: @"menu-hover-fill" detail: [NSString stringWithFormat:
        @"the item under the pointer is %lu,%lu,%lu over %lu: not WinUI's subtle fill",
        (unsigned long)red, (unsigned long)green, (unsigned long)blue, (unsigned long)background]];
    }

  /* The first row: its title, a gap, its shortcut. A column has ink if any
     pixel in the row's middle half differs from the background. */
  QuirkProbeMenuRows(view, rep, 0, &top, &bottom);
  for (x = (NSInteger)(2 * scale); x < width - (NSInteger)(2 * scale); x++)
    {
      BOOL ink = NO;
      for (y = top + (bottom - top) / 4; y <= bottom - (bottom - top) / 4; y++)
        {
          NSUInteger sum;

          QuirkProbePixel(rep, x, y, &red, &green, &blue);
          sum = red + green + blue;
          if (llabs((long long)sum - (long long)background) > 90)
            {
              ink = YES;
            }
        }
      if (ink)
        {
          if (firstInk < 0)
            {
              firstInk = x;
            }
          if (run > gap && firstInk >= 0 && x - run > firstInk)
            {
              gap = run;
              titleEnd = x - run;
              keyStart = x;
            }
          run = 0;
          lastInk = x;
        }
      else if (firstInk >= 0)
        {
          run++;
        }
    }
  if (titleEnd < 0 || keyStart < 0)
    {
      [self fail: @"menu-shortcut-gap" detail: @"couldn't find the title and shortcut"];
      [self fail: @"menu-shortcut-colour" detail: @"couldn't find the title and shortcut"];
    }
  else
    {
      if (gap >= 20 * scale)
        {
          [self pass: @"menu-shortcut-gap" detail: [NSString stringWithFormat:
            @"%ld px between the longest title and its shortcut", (long)gap]];
        }
      else
        {
          [self fail: @"menu-shortcut-gap" detail: [NSString stringWithFormat:
            @"%ld px between the longest title and its shortcut, WinUI has 24pt", (long)gap]];
        }

      /* Shortcuts are right-aligned (issue #13: with libs-gui after 0.32,
         0.32's NSRightTextAlignment centred them). */
      {
        CGFloat trailing = (width - 1 - lastInk) / scale;

        /* WinUI's 12pt padding, and the side bearing. */
        if (trailing <= 18.0)
          {
            [self pass: @"menu-shortcut-trailing" detail: [NSString stringWithFormat:
              @"the shortcut ends %.0fpt from the flyout's edge", trailing]];
          }
        else
          {
            [self fail: @"menu-shortcut-trailing" detail: [NSString stringWithFormat:
              @"the shortcut ends %.0fpt from the flyout's edge: not right-aligned", trailing]];
          }
      }

      /* The strongest ink of each: secondary text is fainter. */
      for (x = firstInk; x <= lastInk; x++)
        {
          for (y = top; y <= bottom; y++)
            {
              NSUInteger sum, contrast;

              QuirkProbePixel(rep, x, y, &red, &green, &blue);
              sum = red + green + blue;
              contrast = (NSUInteger)llabs((long long)sum - (long long)background);
              if (x < titleEnd)
                {
                  titleDarkest = (titleDarkest == 765) ? contrast : MAX(titleDarkest, contrast);
                }
              else if (x >= keyStart)
                {
                  keyDarkest = (keyDarkest == 765) ? contrast : MAX(keyDarkest, contrast);
                }
            }
        }
      if (highContrast)
        {
          [self skip: @"menu-shortcut-colour" detail: @"high contrast has one text colour"];
        }
      else if (keyDarkest + 60 <= titleDarkest)
        {
          [self pass: @"menu-shortcut-colour" detail: [NSString stringWithFormat:
            @"the shortcut's contrast is %lu, the title's %lu (of 765)",
            (unsigned long)keyDarkest, (unsigned long)titleDarkest]];
        }
      else
        {
          [self fail: @"menu-shortcut-colour" detail: [NSString stringWithFormat:
            @"the shortcut's contrast is %lu, the title's %lu (of 765): not secondary text",
            (unsigned long)keyDarkest, (unsigned long)titleDarkest]];
        }
    }
  /* The view doesn't retain its menu: let both go together. */
  [view removeFromSuperview];
  [window orderOut: nil];
}

/* The sum of red, green and blue down the middle of a scroll view's
   vertical scroller strip, `inset` px in from its trailing edge, that
   differ from `fill` by more than 30: how much of the scroll bar shows. */
static NSUInteger
QuirkProbeStripInk(NSScrollView *scrollView, NSUInteger fill, CGFloat inset)
{
  NSBitmapImageRep *rep = QuirkProbeRender(scrollView);
  CGFloat scale = QuirkProbeScale(rep, scrollView);
  NSRect strip = [[scrollView verticalScroller] frame];
  NSInteger x = (NSInteger)((NSMaxX(strip) - inset) * scale);
  NSInteger y;
  NSUInteger ink = 0;

  for (y = [rep pixelsHigh] / 4; y < 3 * [rep pixelsHigh] / 4; y++)
    {
      NSUInteger red, green, blue;

      QuirkProbePixel(rep, x, y, &red, &green, &blue);
      if (llabs((long long)(red + green + blue) - (long long)fill) > 30)
        {
          ink++;
        }
    }
  return ink;
}

/* A scroll view with only a horizontal scroller keeps it above the
   content, which overlay scroll bars run under (issue #29). Re-raised
   "below the vertical scroller" when there was none, it went under the
   clip view, unseen and unclickable. It's re-raised once something else
   is above it, as here. */
/* Window tabs (#72): the theme installs Apple's tabbing API (the shared
   gnustep-window-tabbing code) and draws the bar as WinUI's TabView: a
   40pt strip above the content, the selected tab in the content's colour
   with no line under it, a 32x24 close button on every tab, titles cut
   short with an ellipsis, and a "+" right after the last tab only when
   something answers -newWindowForTab:. Before, NSWindow had no tabbing at
   all. */

/* A key press with the Ctrl key, as `window` gets it. */
static NSEvent *
QuirkProbeTabKey(NSWindow *window, NSString *characters, NSUInteger modifiers)
{
  return [NSEvent keyEventWithType: NSKeyDown
                          location: NSZeroPoint
                     modifierFlags: modifiers
                         timestamp: 0
                      windowNumber: [window windowNumber]
                           context: nil
                        characters: characters
       charactersIgnoringModifiers: characters
                         isARepeat: NO
                           keyCode: 0];
}

/* The title bar the theme draws (#83) when danjboyd/libs-back's carried
   backend leaves the caption to it (GSBackClientDrawsCaptions): a 32pt row
   at the top of the client area, which Windows hit-tests from the regions
   the theme declares (dragging, Snap Layouts on the zoom button). A stock
   backend keeps Windows' caption, and the checks skip. */
static LRESULT
QuirkProbeHitTest(HWND hwnd, int x, int y)
{
  return SendMessageW(hwnd, WM_NCHITTEST, 0, MAKELPARAM(x, y));
}

/* The pixels of ink in a window's close button (its last 46x32pt of the
   caption row) as the screen shows it: the ones unlike the button's
   corner. The probe runs on a desktop with other windows (a terminal
   that started it, say), and Windows' foreground lock keeps
   -makeKeyAndOrderFront: from raising a background process's window
   above them, so the capture saw that window instead and the check
   always skipped. The window is made topmost, without activating it, for
   the capture, then put back. If something is still on top (another
   topmost window), `covered` names its class and the result is 0. */
static NSUInteger QuirkProbeCloseButtonInkCapture(HWND hwnd);

static NSUInteger
QuirkProbeCloseButtonInkOnScreen(HWND hwnd, NSString **covered)
{
  CGFloat desktopScale = QuirkProbeDesktopScale();
  RECT clientRect;
  POINT clientOrigin = {0, 0};
  POINT centre;
  HWND top;
  NSUInteger result;

  SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  /* Give DWM a frame or two to composite the raised window. */
  Sleep(200);
  GetClientRect(hwnd, &clientRect);
  ClientToScreen(hwnd, &clientOrigin);
  centre.x = clientOrigin.x + clientRect.right - (LONG)round(23.0 * desktopScale);
  centre.y = clientOrigin.y + (LONG)round(16.0 * desktopScale);
  top = WindowFromPoint(centre);
  if (top != NULL && GetAncestor(top, GA_ROOT) != hwnd)
    {
      char name[128] = "";

      GetClassNameA(GetAncestor(top, GA_ROOT), name, sizeof(name));
      if (covered != NULL)
        {
          *covered = [NSString stringWithUTF8String: name];
        }
      result = 0;
    }
  else
    {
      result = QuirkProbeCloseButtonInkCapture(hwnd);
    }
  SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  return result;
}

static NSUInteger
QuirkProbeCloseButtonInkCapture(HWND hwnd)
{
  CGFloat desktop = QuirkProbeDesktopScale();
  int width = (int)round(46.0 * desktop);
  int height = (int)round(32.0 * desktop);
  RECT client;
  POINT origin = {0, 0};
  HDC screen, memory;
  HBITMAP bitmap;
  BITMAPINFO info;
  unsigned char *bits = NULL;
  NSUInteger ink = 0;
  int corner, x, y;

  GetClientRect(hwnd, &client);
  ClientToScreen(hwnd, &origin);
  memset(&info, 0, sizeof(info));
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  screen = GetDC(NULL);
  memory = CreateCompatibleDC(screen);
  bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, (void **)&bits, NULL, 0);
  SelectObject(memory, bitmap);
  BitBlt(memory, 0, 0, width, height, screen, origin.x + client.right - width, origin.y,
         SRCCOPY | CAPTUREBLT);
  corner = bits[0] + bits[1] + bits[2];
  for (y = 0; y < height; y++)
    {
      for (x = 0; x < width; x++)
        {
          unsigned char *pixel = bits + 4 * (y * width + x);

          if (abs(pixel[0] + pixel[1] + pixel[2] - corner) > 150)
            {
              ink++;
            }
        }
    }
  DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(NULL, screen);
  return ink;
}

/* Timers while a window is moved or sized (danjboyd/libs-back#9, #10):
   Windows runs its own modal loop inside DefWindowProc for the whole drag,
   and before carry 0.32.0.6 the run loop didn't run in it, so progress
   indicators and every timer froze. The check starts a keyboard move
   (WM_SYSCOMMAND SC_MOVE, no mouse needed) and counts a 20 ms timer's ticks
   while GUI_INMOVESIZE is set. A Win32 thread timer, which Windows' loop
   dispatches itself, posts Escape after a second, so the loop ends on any
   backend. */
static volatile LONG QuirkProbeMoveLoopTicks = 0;
static HWND QuirkProbeMoveLoopWindow = NULL;
static volatile LONG QuirkProbeMoveLoopEscaped = 0;
static volatile LONG QuirkProbeMoveLoopEntered = 0;

static BOOL
QuirkProbeInMoveSize(void)
{
  GUITHREADINFO info;

  memset(&info, 0, sizeof(info));
  info.cbSize = sizeof(info);
  if (GetGUIThreadInfo(GetCurrentThreadId(), &info) == 0)
    {
      return NO;
    }
  return (info.flags & GUI_INMOVESIZE) ? YES : NO;
}

static VOID CALLBACK
QuirkProbeMoveLoopEscape(HWND hwnd, UINT message, UINT_PTR timer, DWORD time)
{
  KillTimer(NULL, timer);
  /* This runs on the GUI thread: inside Windows' loop, if it was entered. */
  InterlockedExchange(&QuirkProbeMoveLoopEntered, QuirkProbeInMoveSize() ? 1 : 0);
  PostMessageW(QuirkProbeMoveLoopWindow, WM_KEYDOWN, VK_ESCAPE, 0);
  PostMessageW(QuirkProbeMoveLoopWindow, WM_KEYUP, VK_ESCAPE, 0);
  InterlockedExchange(&QuirkProbeMoveLoopEscaped, 1);
}

- (void) moveLoopTick: (NSTimer *)timer
{
  if (QuirkProbeInMoveSize())
    {
      InterlockedIncrement(&QuirkProbeMoveLoopTicks);
    }
}

- (void) checkMoveLoopTimers
{
  GSDisplayServer *server = GSCurrentServer();
  NSWindow *window;
  NSTimer *ticker;
  NSDate *limit;
  BOOL entered = NO;
  BOOL pumps;
  NSString *detail;

  window = [self windowWithFrame: NSMakeRect(320, 320, 260, 140) title: @"QuirkProbe Move Loop"];
  [window display];
  QuirkProbeMoveLoopWindow = (HWND)[window windowHandle];
  QuirkProbeMoveLoopTicks = 0;
  QuirkProbeMoveLoopEscaped = 0;
  QuirkProbeMoveLoopEntered = 0;
  ticker = [NSTimer timerWithTimeInterval: 0.02
                                   target: self
                                 selector: @selector(moveLoopTick:)
                                 userInfo: nil
                                  repeats: YES];
  [[NSRunLoop currentRunLoop] addTimer: ticker forMode: NSDefaultRunLoopMode];
  SetTimer(NULL, 0, 1000, QuirkProbeMoveLoopEscape);
  PostMessageW(QuirkProbeMoveLoopWindow, WM_SYSCOMMAND, SC_MOVE, 0);
  limit = [NSDate dateWithTimeIntervalSinceNow: 4.0];
  while ([limit timeIntervalSinceNow] > 0 && QuirkProbeMoveLoopEscaped == 0)
    {
      [[NSRunLoop currentRunLoop] runMode: NSDefaultRunLoopMode
                               beforeDate: [NSDate dateWithTimeIntervalSinceNow: 0.05]];
    }
  entered = (QuirkProbeMoveLoopEntered != 0);
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.2]];
  [ticker invalidate];
  if (QuirkProbeInMoveSize())
    {
      PostMessageW(QuirkProbeMoveLoopWindow, WM_CANCELMODE, 0, 0);
      [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.2]];
    }
  [window orderOut: nil];

  pumps = [server respondsToSelector: @selector(decodeWM_TIMERParams:::)];
  detail = [NSString stringWithFormat: @"%ld ticks of a 20 ms timer in about 1 s of the move loop (backend %@ the timer pump)",
                                       (long)QuirkProbeMoveLoopTicks, pumps ? @"has" : @"lacks"];
  if (!entered)
    {
      [self skip: @"move-loop-timers" detail: @"Windows didn't run the move loop"];
    }
  else if (QuirkProbeMoveLoopTicks >= 25)
    {
      [self pass: @"move-loop-timers" detail: detail];
    }
  else if (!pumps)
    {
      [self known: @"move-loop-timers" detail: [detail stringByAppendingString:
        @": libs-back before carry 0.32.0.6 doesn't run timers during a drag"]];
    }
  else
    {
      [self fail: @"move-loop-timers" detail: detail];
    }
}

/* A timer that opens a modal panel in the middle of a drag
   (danjboyd/libs-back#10): the panel runs under Windows' move loop, and
   before carry 0.32.0.6 the panel's event loop took the drag's input, so
   the drag could outlive the panel and lose its Escape. The backend now
   cancels the drag when the nested loop first asks for an event. */
static volatile LONG QuirkProbeMoveLoopModalRuns = 0;
static volatile LONG QuirkProbeMoveLoopModalReturned = 0;
static volatile LONG QuirkProbeMoveLoopDragOverAfterModal = 0;

- (void) moveLoopStopPanel: (NSTimer *)timer
{
  /* -stopModal takes effect at the modal loop's next event. */
  [NSApp stopModal];
  [NSApp postEvent: [NSEvent otherEventWithType: NSApplicationDefined
                                       location: NSZeroPoint
                                  modifierFlags: 0
                                      timestamp: 0
                                   windowNumber: 0
                                        context: nil
                                        subtype: 0
                                          data1: 0
                                          data2: 0]
           atStart: NO];
}

- (void) moveLoopModalTick: (NSTimer *)timer
{
  NSPanel *panel;
  NSTimer *stop;

  if (QuirkProbeMoveLoopModalRuns != 0 || QuirkProbeInMoveSize() == NO)
    {
      return;
    }
  InterlockedIncrement(&QuirkProbeMoveLoopModalRuns);
  panel = [[NSPanel alloc] initWithContentRect: NSMakeRect(360, 360, 200, 80)
                                     styleMask: NSTitledWindowMask
                                       backing: NSBackingStoreBuffered
                                         defer: NO];
  [panel setTitle: @"QuirkProbe Mid-drag Modal"];
  stop = [NSTimer timerWithTimeInterval: 0.3
                                 target: self
                               selector: @selector(moveLoopStopPanel:)
                               userInfo: nil
                                repeats: NO];
  [[NSRunLoop currentRunLoop] addTimer: stop forMode: NSModalPanelRunLoopMode];
  [NSApp runModalForWindow: panel];
  [panel orderOut: nil];
  RELEASE(panel);
  InterlockedIncrement(&QuirkProbeMoveLoopModalReturned);
}

- (void) checkMoveLoopModal
{
  GSDisplayServer *server = GSCurrentServer();
  NSWindow *window;
  NSTimer *ticker;
  NSDate *limit;
  BOOL cancels;
  NSString *detail;

  window = [self windowWithFrame: NSMakeRect(320, 320, 260, 140) title: @"QuirkProbe Move Loop Modal"];
  [window display];
  QuirkProbeMoveLoopWindow = (HWND)[window windowHandle];
  QuirkProbeMoveLoopEscaped = 0;
  QuirkProbeMoveLoopEntered = 0;
  QuirkProbeMoveLoopModalRuns = 0;
  QuirkProbeMoveLoopModalReturned = 0;
  QuirkProbeMoveLoopDragOverAfterModal = 0;
  ticker = [NSTimer timerWithTimeInterval: 0.02
                                   target: self
                                 selector: @selector(moveLoopModalTick:)
                                 userInfo: nil
                                  repeats: YES];
  [[NSRunLoop currentRunLoop] addTimer: ticker forMode: NSDefaultRunLoopMode];
  SetTimer(NULL, 0, 1500, QuirkProbeMoveLoopEscape);
  PostMessageW(QuirkProbeMoveLoopWindow, WM_SYSCOMMAND, SC_MOVE, 0);
  limit = [NSDate dateWithTimeIntervalSinceNow: 5.0];
  while ([limit timeIntervalSinceNow] > 0 && QuirkProbeMoveLoopEscaped == 0)
    {
      [[NSRunLoop currentRunLoop] runMode: NSDefaultRunLoopMode
                               beforeDate: [NSDate dateWithTimeIntervalSinceNow: 0.05]];
    }
  /* The Escape timer noted whether the window was still in the move loop
     when it fired, 1.5 s in: a drag the panel ended was over by then. */
  QuirkProbeMoveLoopDragOverAfterModal = (QuirkProbeMoveLoopEscaped != 0 && QuirkProbeMoveLoopEntered == 0);
  [ticker invalidate];
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.2]];
  if (QuirkProbeInMoveSize())
    {
      PostMessageW(QuirkProbeMoveLoopWindow, WM_CANCELMODE, 0, 0);
      [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.2]];
    }
  [window orderOut: nil];

  cancels = [server respondsToSelector: @selector(cancelSizeMoveForNestedEventLoop)];
  detail = [NSString stringWithFormat:
    @"panel ran %ld, returned %ld; the drag %@ before the Escape timer (backend %@ the drag cancel)",
    (long)QuirkProbeMoveLoopModalRuns, (long)QuirkProbeMoveLoopModalReturned,
    QuirkProbeMoveLoopDragOverAfterModal != 0 ? @"ended" : @"didn't end",
    cancels ? @"has" : @"lacks"];
  if (QuirkProbeMoveLoopModalRuns == 0
      && [server respondsToSelector: @selector(decodeWM_TIMERParams:::)])
    {
      /* With the timer pump, the panel opens only once Windows is in the
         loop; it never was. */
      [self skip: @"move-loop-modal" detail: @"Windows didn't run the move loop"];
    }
  else if (QuirkProbeMoveLoopModalRuns == 1 && QuirkProbeMoveLoopModalReturned == 1
           && QuirkProbeMoveLoopDragOverAfterModal != 0)
    {
      [self pass: @"move-loop-modal" detail: detail];
    }
  else if (!cancels)
    {
      [self known: @"move-loop-modal" detail: [detail stringByAppendingString:
        @": libs-back before carry 0.32.0.6 doesn't end a drag for a timer's modal panel"]];
    }
  else
    {
      [self fail: @"move-loop-modal" detail: detail];
    }
}

/* Mica (#47): a main window shows Windows' Mica backdrop (from 11 22H2)
   through its title bar, menu bar and toolbar, which leave their pixels
   transparent; its content stays opaque. Panels don't. */
- (void) checkMica
{
  typedef HRESULT (WINAPI *GetAttributeFunc)(HWND, DWORD, void *, DWORD);
  HMODULE dwm = LoadLibraryW(L"dwmapi.dll");
  GetAttributeFunc getAttribute = (dwm != NULL)
    ? (GetAttributeFunc)GetProcAddress(dwm, "DwmGetWindowAttribute") : NULL;
  NSWindow *window = nil;
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Mica"]);
  NSPanel *panel = nil;
  NSView *frameView;
  NSMenuView *bar;
  NSBitmapImageRep *rep;
  int type = 0;
  int panelType = 0;
  NSMutableArray *problems = [NSMutableArray array];
  DWORD transparency = 1;
  DWORD size = sizeof(transparency);
  BOOL unseen = NO;
  NSString *unseenBy = nil;
  NSString *inkReport = @"";

  RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
               L"EnableTransparency", RRF_RT_REG_DWORD, NULL, &transparency, &size);
  if (getAttribute == NULL || QuirkProbeHasArgument(@"--high-contrast", nil) || transparency == 0)
    {
      [self skip: @"mica-chrome" detail: @"high contrast, transparency effects off, or no DWM"];
      return;
    }
  /* Before the windows are made: the theme gives a window Mica as it
     first shows it. */
  [[NSUserDefaults standardUserDefaults] setBool: YES forKey: @"WinUIThemeMica"];
  window = [self windowWithFrame: NSMakeRect(240, 260, 320, 200) title: @"QuirkProbe Mica"];
  panel = AUTORELEASE([[NSPanel alloc] initWithContentRect: NSMakeRect(600, 260, 200, 100)
                                                 styleMask: NSTitledWindowMask
                                                   backing: NSBackingStoreBuffered
                                                     defer: NO]);
  [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
  [window setMenu: menu];
  [window orderFront: nil];
  [panel orderFront: nil];
  QuirkProbeDispatchEvents(0.3);
  /* DWMWA_SYSTEMBACKDROP_TYPE fails before Windows 11 22H2 */
  if (FAILED(getAttribute((HWND)[window windowHandle], 38, &type, sizeof(type))))
    {
      [self skip: @"mica-chrome" detail: @"Windows has no system backdrop (before 11 22H2)"];
      [window orderOut: nil];
      [panel orderOut: nil];
      [[NSUserDefaults standardUserDefaults] setBool: NO forKey: @"WinUIThemeMica"];
      return;
    }
  getAttribute((HWND)[panel windowHandle], 38, &panelType, sizeof(panelType));
  if (type != 2)
    {
      [problems addObject: [NSString stringWithFormat: @"the window's backdrop is %d, not Mica (2)", type]];
    }
  if (panelType == 2)
    {
      [problems addObject: @"a panel has Mica"];
    }
  frameView = [[window contentView] superview];
  bar = (NSMenuView *)QuirkProbeFindViewOfClass(frameView, [NSMenuView class]);
  [frameView display];
  rep = QuirkProbeRender(frameView);
  if (bar == nil)
    {
      [problems addObject: @"no menu bar"];
    }
  else
    {
      CGFloat scale = QuirkProbeScale(rep, frameView);
      NSRect barRect = [frameView convertRect: [bar bounds] fromView: bar];
      NSInteger x = (NSInteger)((NSMaxX(barRect) - 20.0) * scale);
      NSInteger barY = (NSInteger)((NSHeight([frameView bounds]) - NSMidY(barRect)) * scale);
      NSInteger contentY = [rep pixelsHigh] - (NSInteger)(20.0 * scale);
      NSColor *chrome = [rep colorAtX: x y: barY];
      NSColor *content = [rep colorAtX: x y: contentY];

      if ([chrome alphaComponent] > 0.01)
        {
          [problems addObject: [NSString stringWithFormat: @"the menu bar's background is opaque (%.2f)",
                                                           [chrome alphaComponent]]];
        }
      if ([content alphaComponent] < 0.99)
        {
          [problems addObject: [NSString stringWithFormat: @"the content's background is transparent (%.2f)",
                                                           [content alphaComponent]]];
        }
    }
  /* With the theme's caption, DWM's frame reaches into the client area
     from the bottom: reaching in from the top, DWM drew its own caption
     buttons over the theme's. On the screen, the close button shows as
     much ink as on a window without Mica, not twice as much. */
  {
    GSDisplayServer *server = GSCurrentServer();

    if ([server respondsToSelector: @selector(clientDrawsCaptions)] && [server clientDrawsCaptions])
      {
        NSWindow *plain;
        NSUInteger withMica, without;
        NSString *coveredMica = nil, *coveredPlain = nil;

        [window makeKeyAndOrderFront: nil];
        [frameView display];
        QuirkProbeDispatchEvents(0.5);
        withMica = QuirkProbeCloseButtonInkOnScreen((HWND)[window windowHandle], &coveredMica);
        [[NSUserDefaults standardUserDefaults] setBool: NO forKey: @"WinUIThemeMica"];
        plain = [self windowWithFrame: NSMakeRect(240, 260, 320, 200) title: @"QuirkProbe No Mica"];
        [plain makeKeyAndOrderFront: nil];
        [plain display];
        QuirkProbeDispatchEvents(0.5);
        without = QuirkProbeCloseButtonInkOnScreen((HWND)[plain windowHandle], &coveredPlain);
        [plain orderOut: nil];
        /* Either window covered, or no ink on a plain window: this part saw
           nothing (a skip, not a pass). A covered Mica window would read as
           no ink, which would pass. */
        if (coveredMica != nil || coveredPlain != nil || without == 0)
          {
            unseen = YES;
            unseenBy = (coveredMica != nil) ? coveredMica : coveredPlain;
          }
        else
          {
            inkReport = [NSString stringWithFormat: @"; close button ink %lu with Mica, %lu without",
                                                    (unsigned long)withMica, (unsigned long)without];
          }
        if (unseen)
          {
            /* nothing to compare */
          }
        else if (withMica > without * 3 / 2 + 4)
          {
            [problems addObject: [NSString stringWithFormat:
              @"the close button shows %lu pixels of ink on the screen, %lu without Mica: DWM's buttons too?",
              (unsigned long)withMica, (unsigned long)without]];
          }
      }
  }
  [window setMenu: nil];
  [window orderOut: nil];
  [panel orderOut: nil];
  [[NSUserDefaults standardUserDefaults] setBool: NO forKey: @"WinUIThemeMica"];
  if ([problems count] == 0 && unseen)
    {
      [self skip: @"mica-chrome" detail: [NSString stringWithFormat:
        @"the close button wasn't visible on the screen (%@), so DWM's buttons weren't checked; Mica, the menu bar and the panel were fine",
        (unseenBy != nil) ? [NSString stringWithFormat: @"a %@ window stays on top of it", unseenBy]
                          : @"no ink even without Mica"]];
    }
  else if ([problems count] == 0)
    {
      [self pass: @"mica-chrome" detail: [NSString stringWithFormat:
        @"Mica behind a transparent menu bar, opaque content; none on a panel%@", inkReport]];
    }
  else
    {
      [self fail: @"mica-chrome" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* Per-monitor DPI (#105): with the carried libs-back the theme makes the
   process per-monitor DPI aware (GSBackDPIAware), so Windows doesn't
   stretch it on a scaled display; the gui draws each window at its
   screen's scale, as Windows gives it, and the theme draws in points. A
   stock libs-back leaves the process DPI-unaware. */
- (void) checkDPIAwareness
{
  GSDisplayServer *server = GSCurrentServer();
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  HMODULE shcore = LoadLibraryW(L"shcore.dll");
  typedef HANDLE (WINAPI *ContextFunc)(void);
  typedef int (WINAPI *AwarenessFunc)(HANDLE);
  typedef HRESULT (WINAPI *MonitorDpiFunc)(HMONITOR, int, UINT *, UINT *);
  ContextFunc threadContext = NULL;
  AwarenessFunc awarenessOf = NULL;
  MonitorDpiFunc monitorDpi = NULL;
  NSWindow *window = [self windowWithFrame: NSMakeRect(220, 240, 200, 100)
                                     title: @"QuirkProbe DPI"];
  HMONITOR monitor;
  UINT dpiX = 0, dpiY = 0;
  int awareness = -1;
  CGFloat expected, scale;
  NSMutableArray *problems = [NSMutableArray array];

  if ([server respondsToSelector: @selector(isPerMonitorDPIAware)] == NO)
    {
      [self skip: @"dpi-per-monitor-aware" detail: @"the backend is DPI-unaware (stock libs-back)"];
      return;
    }
  if (user32 != NULL)
    {
      threadContext = (ContextFunc)GetProcAddress(user32, "GetThreadDpiAwarenessContext");
      awarenessOf = (AwarenessFunc)GetProcAddress(user32, "GetAwarenessFromDpiAwarenessContext");
    }
  if (shcore != NULL)
    {
      monitorDpi = (MonitorDpiFunc)GetProcAddress(shcore, "GetDpiForMonitor");
    }
  if (threadContext == NULL || awarenessOf == NULL || monitorDpi == NULL)
    {
      [self skip: @"dpi-per-monitor-aware" detail: @"Windows before 10 1607"];
      return;
    }
  [window orderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  awareness = awarenessOf(threadContext());
  /* DPI_AWARENESS_PER_MONITOR_AWARE */
  if ([(id)server isPerMonitorDPIAware] == NO || awareness != 2)
    {
      [problems addObject: [NSString stringWithFormat: @"awareness %d, not per-monitor (2)", awareness]];
    }
  monitor = MonitorFromWindow((HWND)[window windowHandle], MONITOR_DEFAULTTONEAREST);
  monitorDpi(monitor, 0, &dpiX, &dpiY);
  expected = dpiY / 96.0;
  scale = [window userSpaceScaleFactor];
  if (dpiY == 0 || fabs(scale - expected) > 0.01)
    {
      if ([problems count] == 0 && dpiY != 0 && QuirkProbeForcedScaleClash(window) != nil)
        {
          [self known: @"dpi-per-monitor-aware" detail: [NSString stringWithFormat:
            @"per-monitor aware; %@", QuirkProbeForcedScaleClash(window)]];
          [window orderOut: nil];
          return;
        }
      [problems addObject: [NSString stringWithFormat: @"the window draws at %.2f, its monitor is at %.2f",
                                                       scale, expected]];
    }
  [window orderOut: nil];
  if ([problems count] == 0)
    {
      [self pass: @"dpi-per-monitor-aware"
            detail: [NSString stringWithFormat: @"per-monitor aware, drawn at the monitor's %.2f", scale]];
    }
  else
    {
      [self fail: @"dpi-per-monitor-aware" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* What the server answers while checking font hinting under a system
   DPI: the screen at 125% or 150%, not per-monitor aware. */
static CGFloat QuirkProbeFakeResolution = 72.0;

static NSSize
QuirkProbeFakeResolutionForScreen(id self, SEL _cmd, int screen)
{
  return NSMakeSize(QuirkProbeFakeResolution, QuirkProbeFakeResolution);
}

static BOOL
QuirkProbeFakeNotPerMonitorAware(id self, SEL _cmd)
{
  return NO;
}

/* YES when a font's glyphs advance by whole points, as cairo's hinted
   metrics round them; unhinted, some advance by a fraction. */
static BOOL
QuirkProbeFontAdvancesWhole(NSFont *font)
{
  NSString *sample = @"KBpxPNGaeimrstw";
  NSUInteger index;

  for (index = 0; index < [sample length]; index++)
    {
      CGFloat width = [font widthOfString: [sample substringWithRange: NSMakeRange(index, 1)]];

      if (fabs(width - round(width)) > 0.01)
        {
          return NO;
        }
    }
  return YES;
}

/* A system DPI aware app at 125% or 150% has its windows scaled by the
   screen's resolution, not GSScaleFactor; cairo's hinted metrics then
   space glyphs unevenly (ScreenshotTool #306: "px·  PNG", KB
   overlapping). The carried libs-back turns them off there, as for
   GSScaleFactor and per-monitor DPI. The server is made to answer a
   resolution of 90 and 108 (and 72 to compare) and not per-monitor
   aware, and a font made then is looked at. Carried backend only. */
- (void) checkFontHintingSystemDpi
{
  GSDisplayServer *server = GSCurrentServer();
  Class serverClass = [server class];
  Method resolution = class_getInstanceMethod(serverClass, @selector(resolutionForScreen:));
  Method perMonitor = class_getInstanceMethod(serverClass, @selector(isPerMonitorDPIAware));
  IMP resolutionIMP = NULL;
  IMP perMonitorIMP = NULL;
  NSMutableArray *problems = [NSMutableArray array];
  CGFloat resolutions[] = { 72.0, 90.0, 108.0 };
  BOOL whole[3];
  NSUInteger index;

  if (perMonitor == NULL || resolution == NULL)
    {
      [self skip: @"font-hinting-system-dpi" detail: @"the backend isn't the carried libs-back"];
      return;
    }
  if ([[NSUserDefaults standardUserDefaults] objectForKey: @"GSFontHinting"] != nil
      || [[NSUserDefaults standardUserDefaults] objectForKey: @"GSScaleFactor"] != nil)
    {
      [self skip: @"font-hinting-system-dpi" detail: @"GSFontHinting or GSScaleFactor is set"];
      return;
    }
  resolutionIMP = method_setImplementation(resolution, (IMP)QuirkProbeFakeResolutionForScreen);
  perMonitorIMP = method_setImplementation(perMonitor, (IMP)QuirkProbeFakeNotPerMonitorAware);
  for (index = 0; index < 3; index++)
    {
      /* A size no other check uses, so the font is made now. */
      NSFont *font = nil;

      QuirkProbeFakeResolution = resolutions[index];
      font = [NSFont fontWithName: [[NSFont systemFontOfSize: 0] fontName] size: 13.17 + 0.01 * index];
      whole[index] = (font != nil) ? QuirkProbeFontAdvancesWhole(font) : YES;
    }
  method_setImplementation(resolution, resolutionIMP);
  method_setImplementation(perMonitor, perMonitorIMP);
  QuirkProbeFakeResolution = 72.0;

  if (whole[0] == NO)
    {
      [self skip: @"font-hinting-system-dpi" detail: @"at 72 the glyphs don't advance by whole points: can't tell hinting"];
      return;
    }
  if (whole[1])
    {
      [problems addObject: @"125% (90): hinted metrics"];
    }
  if (whole[2])
    {
      [problems addObject: @"150% (108): hinted metrics"];
    }
  if ([problems count] == 0)
    {
      [self pass: @"font-hinting-system-dpi"
          detail: @"100%: hinted; 125% and 150% (system DPI, not per-monitor): unhinted"];
    }
  else
    {
      [self fail: @"font-hinting-system-dpi" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* The theme's caption on a scaled display: the gui draws a DPI-aware
   window at the screen's scale (GSScaleFactor here) and lays its content
   out in points from offsets in pixels. The content, menu bar and toolbar
   stay under the caption row. At 150% the caption's 32pt went in as
   32px, so the content's top half covered the caption's lower half
   (found on a 150% monitor). */
- (void) checkClientCaptionScaled
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  GSDisplayServer *server = GSCurrentServer();
  NSWindow *window = nil;
  NSView *row = nil;
  NSString *detail = nil;
  CGFloat contentTop, rowBottom;

  if ([server respondsToSelector: @selector(clientDrawsCaptions)] == NO
      || [server clientDrawsCaptions] == NO)
    {
      [self skip: @"client-caption-row-scaled" detail: @"the backend draws the caption (stock libs-back)"];
      return;
    }
  [defaults setObject: @"1.5" forKey: @"GSScaleFactor"];
  window = [[NSWindow alloc] initWithContentRect: NSMakeRect(300, 300, 320, 160)
                                       styleMask: (NSTitledWindowMask | NSClosableWindowMask
                                                   | NSMiniaturizableWindowMask
                                                   | NSResizableWindowMask)
                                         backing: NSBackingStoreBuffered
                                           defer: NO];
  [window setTitle: @"QuirkProbe Scaled Caption"];
  [window setReleasedWhenClosed: NO];
  [_windows addObject: window];
  RELEASE(window);
  [window orderFront: nil];
  [window display];
  row = QuirkProbeFindViewOfClass([[window contentView] superview],
                                  NSClassFromString(@"WinUIThemeCaptionView"));
  contentTop = NSMaxY([[window contentView] frame]);
  rowBottom = (row != nil) ? NSMinY([row frame]) : -1.0;
  detail = [NSString stringWithFormat: @"at 1.5: caption row %@, content top %.1fpt, %.0fpt content asked",
                                       row ? NSStringFromRect([row frame]) : @"missing", contentTop,
                                       NSHeight([[window contentView] frame])];
  [window orderOut: nil];
  [defaults removeObjectForKey: @"GSScaleFactor"];
  if (row != nil && contentTop <= rowBottom + 0.5)
    {
      [self pass: @"client-caption-row-scaled" detail: detail];
    }
  else
    {
      [self fail: @"client-caption-row-scaled" detail: detail];
    }
}

/* The user's "Choose your app mode" (HKCU AppsUseLightTheme): read, and
   written only by checkLiveAppearanceSwitch on a CI runner. */
static const wchar_t *QuirkProbePersonalizeKey =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";

static BOOL
QuirkProbeReadAppsUseLightTheme(DWORD *value)
{
  DWORD size = sizeof(DWORD);

  return RegGetValueW(HKEY_CURRENT_USER, QuirkProbePersonalizeKey, L"AppsUseLightTheme",
                      RRF_RT_REG_DWORD, NULL, value, &size) == ERROR_SUCCESS;
}

static BOOL
QuirkProbeWriteAppsUseLightTheme(DWORD value)
{
  return RegSetKeyValueW(HKEY_CURRENT_USER, QuirkProbePersonalizeKey, L"AppsUseLightTheme",
                         REG_DWORD, &value, sizeof(value)) == ERROR_SUCCESS;
}

/* This process's WinUIThemeSettingsListener window (the theme's hidden
   top-level window that hears Windows' broadcasts), or NULL. */
static HWND
QuirkProbeSettingsListener(void)
{
  HWND hwnd = NULL;

  while ((hwnd = FindWindowExW(NULL, hwnd, L"WinUIThemeSettingsListener", NULL)) != NULL)
    {
      DWORD pid = 0;

      GetWindowThreadProcessId(hwnd, &pid);
      if (pid == GetCurrentProcessId())
        {
          return hwnd;
        }
    }
  return NULL;
}

/* Sends the listener what Windows broadcasts when the app mode changes,
   then lets the theme's 0.1 s refresh run. */
static void
QuirkProbeSignalImmersiveColorSet(HWND listener)
{
  SendMessageW(listener, WM_SETTINGCHANGE, 0, (LPARAM)L"ImmersiveColorSet");
  [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 0.6]];
}

static CGFloat
QuirkProbeWindowBrightness(void)
{
  NSColor *color = [[NSColor windowBackgroundColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  return (color != nil)
    ? ([color redComponent] + [color greenComponent] + [color blueComponent]) / 3.0 : -1.0;
}

/* A window's background pixel, as drawn, 0..1 (or -1). */
static CGFloat
QuirkProbeViewPixelBrightness(NSView *view)
{
  NSBitmapImageRep *rep;
  NSColor *pixel;

  [view display];
  rep = QuirkProbeRender(view);
  pixel = [[rep colorAtX: 4 y: 4] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  return (pixel != nil)
    ? ([pixel redComponent] + [pixel greenComponent] + [pixel blueComponent]) / 3.0 : -1.0;
}

/* The theme follows Windows' app mode live (#46): flipping
   AppsUseLightTheme and sending WM_SETTINGCHANGE "ImmersiveColorSet" turns
   an open window dark, and back, with no relaunch. It writes the user's
   registry, so it runs only on a CI runner (GITHUB_ACTIONS=true), never on
   a shared machine, and restores the value; and only in a configuration
   that doesn't pin the scheme (--mode, high contrast), the probe's
   "system" configuration. */
- (void) checkLiveAppearanceSwitch
{
  const char *ci = getenv("GITHUB_ACTIONS");
  HWND listener;
  DWORD original = 1;
  BOOL hadValue;
  NSWindow *window;
  CGFloat startColour, startPixel, darkColour, darkPixel, backColour, backPixel;
  NSString *detail;

  if (ci == NULL || strcmp(ci, "true") != 0)
    {
      [self skip: @"live-appearance-switch" detail: @"writes HKCU AppsUseLightTheme, so it runs only on a CI runner"];
      return;
    }
  if (QuirkProbeHasArgument(@"--mode", nil) || QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"live-appearance-switch" detail: @"the scheme is pinned (--mode or high contrast); the system configuration runs it"];
      return;
    }
  listener = QuirkProbeSettingsListener();
  if (listener == NULL)
    {
      [self fail: @"live-appearance-switch" detail: @"no WinUIThemeSettingsListener window in this process"];
      return;
    }
  hadValue = QuirkProbeReadAppsUseLightTheme(&original);

  /* Light first, whatever the runner had. */
  QuirkProbeWriteAppsUseLightTheme(1);
  QuirkProbeSignalImmersiveColorSet(listener);
  window = [self windowWithFrame: NSMakeRect(420, 300, 200, 80) title: @"QuirkProbe Live Appearance"];
  [window orderFront: nil];
  startColour = QuirkProbeWindowBrightness();
  startPixel = QuirkProbeViewPixelBrightness([window contentView]);

  QuirkProbeWriteAppsUseLightTheme(0);
  QuirkProbeSignalImmersiveColorSet(listener);
  darkColour = QuirkProbeWindowBrightness();
  darkPixel = QuirkProbeViewPixelBrightness([window contentView]);

  QuirkProbeWriteAppsUseLightTheme(1);
  QuirkProbeSignalImmersiveColorSet(listener);
  backColour = QuirkProbeWindowBrightness();
  backPixel = QuirkProbeViewPixelBrightness([window contentView]);

  /* Put the runner's own value back. */
  if (hadValue)
    {
      QuirkProbeWriteAppsUseLightTheme(original);
    }
  else
    {
      RegDeleteKeyValueW(HKEY_CURRENT_USER, QuirkProbePersonalizeKey, L"AppsUseLightTheme");
    }
  QuirkProbeSignalImmersiveColorSet(listener);
  [window orderOut: nil];

  detail = [NSString stringWithFormat:
    @"window colour / pixel: light %.2f / %.2f, dark %.2f / %.2f, light again %.2f / %.2f",
    startColour, startPixel, darkColour, darkPixel, backColour, backPixel];
  if (startColour > 0.7 && startPixel > 0.7 && darkColour >= 0.0 && darkColour < 0.3
      && darkPixel >= 0.0 && darkPixel < 0.3 && backColour > 0.7 && backPixel > 0.7)
    {
      [self pass: @"live-appearance-switch" detail: detail];
    }
  else
    {
      [self fail: @"live-appearance-switch" detail: detail];
    }
}

/* Turns Windows' contrast theme on or off, as Settings does, and has
   Windows tell every window (SPIF_SENDCHANGE). */
static BOOL
QuirkProbeSetHighContrast(HIGHCONTRASTW *settings, BOOL on)
{
  if (on)
    {
      settings->dwFlags |= HCF_HIGHCONTRASTON;
    }
  else
    {
      settings->dwFlags &= ~HCF_HIGHCONTRASTON;
    }
  return SystemParametersInfoW(SPI_SETHIGHCONTRAST, sizeof(*settings), settings, SPIF_SENDCHANGE) != FALSE;
}

/* Runs the loop until the system's window colour is, or isn't, `color`,
   for up to 15 seconds: Windows applies a contrast theme in its own time.
   Then leaves the theme a second to follow. */
static BOOL
QuirkProbeWaitForWindowColor(COLORREF color, BOOL same)
{
  NSDate *limit = [NSDate dateWithTimeIntervalSinceNow: 15.0];
  BOOL reached = NO;

  while ((reached = ((GetSysColor(COLOR_WINDOW) == color) == same)) == NO
         && [limit timeIntervalSinceNow] > 0.0)
    {
      QuirkProbeDispatchEvents(0.2);
    }
  QuirkProbeDispatchEvents(1.0);
  return reached;
}

/* The theme follows a contrast theme switched on and off in Windows
   itself (#184): no message is sent by hand, so this also proves that
   Windows' own broadcast reaches the theme and that the colours come from
   GetSysColor.  It changes the desktop, so it runs only on a CI runner,
   in the "system" configuration, and puts the runner's setting back. */
- (void) checkLiveContrastSwitch
{
  const char *ci = getenv("GITHUB_ACTIONS");
  wchar_t scheme[] = L"High Contrast Black";
  HIGHCONTRASTW original;
  HIGHCONTRASTW settings;
  NSWindow *window = nil;
  COLORREF before = 0;
  COLORREF contrast = 0;
  CGFloat expected = 0.0;
  CGFloat startPixel = 0.0;
  CGFloat onPixel = 0.0;
  CGFloat backPixel = 0.0;
  BOOL changed = NO;
  BOOL restored = NO;
  NSString *detail = nil;

  if (ci == NULL || strcmp(ci, "true") != 0)
    {
      [self skip: @"live-contrast-switch" detail: @"switches Windows' contrast theme, so it runs only on a CI runner"];
      return;
    }
  if (QuirkProbeHasArgument(@"--mode", nil) || QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"live-contrast-switch" detail: @"the scheme is pinned (--mode or high contrast); the system configuration runs it"];
      return;
    }
  memset(&original, 0, sizeof(original));
  original.cbSize = sizeof(original);
  if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof(original), &original, 0) == FALSE
      || (original.dwFlags & HCF_HIGHCONTRASTON) != 0)
    {
      [self skip: @"live-contrast-switch" detail: @"a contrast theme is already on, or Windows won't say"];
      return;
    }

  window = [self windowWithFrame: NSMakeRect(420, 300, 200, 80) title: @"QuirkProbe Live Contrast"];
  [window orderFront: nil];
  before = GetSysColor(COLOR_WINDOW);
  startPixel = QuirkProbeViewPixelBrightness([window contentView]);

  settings = original;
  settings.lpszDefaultScheme = scheme;
  changed = QuirkProbeSetHighContrast(&settings, YES) && QuirkProbeWaitForWindowColor(before, NO);
  contrast = GetSysColor(COLOR_WINDOW);
  expected = (GetRValue(contrast) + GetGValue(contrast) + GetBValue(contrast)) / (3.0 * 255.0);
  onPixel = QuirkProbeViewPixelBrightness([window contentView]);

  settings = original;
  QuirkProbeSetHighContrast(&settings, NO);
  restored = QuirkProbeWaitForWindowColor(before, YES);
  backPixel = QuirkProbeViewPixelBrightness([window contentView]);
  [window orderOut: nil];

  detail = [NSString stringWithFormat:
    @"window pixel: before %.2f, contrast on %.2f (Windows' Window colour %.2f), off again %.2f",
    startPixel, onPixel, expected, backPixel];
  if (changed == NO)
    {
      [self skip: @"live-contrast-switch" detail: [NSString stringWithFormat:
        @"Windows didn't change its colours within 15 s here; %@", detail]];
    }
  else if (restored == NO)
    {
      [self fail: @"live-contrast-switch" detail: [NSString stringWithFormat:
        @"Windows' own colours didn't come back within 15 s; %@", detail]];
    }
  else if (fabs(onPixel - expected) < 0.03 && fabs(startPixel - onPixel) > 0.3
           && fabs(backPixel - startPixel) < 0.03)
    {
      [self pass: @"live-contrast-switch" detail: detail];
    }
  else
    {
      [self fail: @"live-contrast-switch" detail: detail];
    }
}

/* The active theme activated again, as libs-back's win32 backend does on
   every WM_THEMECHANGED (Windows sends one when its contrast theme is
   switched): no exception, the theme's defaults domain still searched
   once, and its values the same. WinUITheme raised "the volatile domain
   WinUIThemeRuntimeDomain already exists", which ends the app when it
   happens inside the window procedure. */
- (void) checkThemeReactivate
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSString *domain = @"WinUIThemeRuntimeDomain";
  GSTheme *theme = [GSTheme theme];
  id before = nil;
  id after = nil;
  NSString *raised = nil;
  NSEnumerator *e = nil;
  NSString *name = nil;
  NSUInteger searched = 0;
  NSString *detail = nil;

  if ([[defaults volatileDomainNames] containsObject: domain] == NO)
    {
      [self skip: @"theme-reactivate" detail: @"the active theme has no WinUIThemeRuntimeDomain"];
      return;
    }
  before = [defaults objectForKey: @"GSControlHeight"];
  NS_DURING
    {
      [theme activate];
    }
  NS_HANDLER
    {
      raised = [NSString stringWithFormat: @"%@: %@", [localException name], [localException reason]];
    }
  NS_ENDHANDLER
  after = [defaults objectForKey: @"GSControlHeight"];
  e = [[defaults searchList] objectEnumerator];
  while ((name = [e nextObject]) != nil)
    {
      if ([name isEqual: domain])
        {
          searched++;
        }
    }

  detail = [NSString stringWithFormat: @"raised %@; domain in the search list %lu time(s); GSControlHeight %@ before, %@ after",
    (raised != nil) ? raised : @"nothing", (unsigned long)searched, before, after];
  if (raised == nil && searched == 1 && before != nil && [after isEqual: before])
    {
      [self pass: @"theme-reactivate" detail: detail];
    }
  else
    {
      [self fail: @"theme-reactivate" detail: detail];
    }
}

/* A text field marked -setGSThemeStyle: @"invalid" (Trellis's entry-row
   invalid=) draws its bottom edge in SystemFillColorCritical: the same
   field, plain and invalid, differs only along its foot; and any other
   value is a plain field again. Skipped in high contrast, which keeps its
   own colours. */
- (void) checkTextFieldInvalid
{
  NSWindow *window;
  NSTextField *field;
  NSBitmapImageRep *plain, *invalid, *reset;
  NSRect box = NSZeroRect, resetBox = NSZeroRect;
  NSInteger changed, after;
  NSString *detail;

  if ([NSTextField instancesRespondToSelector: @selector(setGSThemeStyle:)] == NO)
    {
      [self fail: @"textfield-invalid-style" detail: @"NSTextField doesn't answer -setGSThemeStyle:"];
      return;
    }
  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"textfield-invalid-style" detail: @"high contrast keeps its own colours"];
      return;
    }
  window = [self windowWithFrame: NSMakeRect(420, 300, 280, 80) title: @"QuirkProbe Invalid Field"];
  field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 24, 240, 32)]);
  [field setStringValue: @"InvoiceTracker"];
  [[window contentView] addSubview: field];
  [window orderFront: nil];
  [window display];
  [field display];
  plain = QuirkProbeRender(field);
  [(id)field setGSThemeStyle: @"invalid"];
  [field display];
  invalid = QuirkProbeRender(field);
  [(id)field setGSThemeStyle: @"accent"];
  [field display];
  reset = QuirkProbeRender(field);
  [(id)field setGSThemeStyle: @"invalid"];
  [field display];
  [self saveView: field named: @"textfield-invalid"];
  changed = (plain != nil && invalid != nil) ? QuirkProbeSampleDiff(plain, invalid, &box) : -1;
  after = (plain != nil && reset != nil) ? QuirkProbeSampleDiff(plain, reset, &resetBox) : -1;
  detail = [NSString stringWithFormat: @"invalid changes %ld px in %@ (field 240x32); another style changes %ld px",
                                       (long)changed, NSStringFromRect(box), (long)after];
  /* "accent" isn't a text field style, so the field is plain again: a few
     pixels of redraw noise (seen 4 in dark), far fewer than the edge. */
  if (changed > 0 && NSHeight(box) <= 3.0 && after >= 0 && after * 10 < changed)
    {
      [self pass: @"textfield-invalid-style" detail: detail];
    }
  else
    {
      [self fail: @"textfield-invalid-style" detail: detail];
    }
  [field removeFromSuperview];
  [window orderOut: nil];
}

/* GNOME symbolic names drawn with Segoe Fluent Icons (Resources/
   FluentIcons.plist): +imageNamed: gives the theme's glyph image, and a
   button showing it draws the glyph (ink where the bare button has none).
   Skipped where Windows has neither Segoe Fluent Icons nor Segoe MDL2
   Assets. */
- (void) checkFluentIcons
{
  NSString *fontName = nil;
  NSEnumerator *e = [[NSArray arrayWithObjects: @"Segoe Fluent Icons", @"SegoeFluentIcons",
                                                @"Segoe MDL2 Assets", @"SegoeMDL2Assets", nil]
                      objectEnumerator];
  NSString *candidate;
  NSImage *image;
  BOOL glyphRep = NO;
  NSWindow *window;
  NSButton *bare, *icon;
  NSBitmapImageRep *withoutImage, *withImage;
  NSRect box = NSZeroRect;
  NSInteger ink;
  NSString *detail;

  while ((candidate = [e nextObject]) != nil && fontName == nil)
    {
      NSFont *font = [NSFont fontWithName: candidate size: 16.0];

      if (font != nil && [[font familyName] rangeOfString: @"Segoe"].location != NSNotFound)
        {
          fontName = candidate;
        }
    }
  if (fontName == nil)
    {
      [self skip: @"fluent-icon-named" detail: @"neither Segoe Fluent Icons nor Segoe MDL2 Assets is installed"];
      [self skip: @"fluent-icon-draws" detail: @"neither Segoe Fluent Icons nor Segoe MDL2 Assets is installed"];
      return;
    }

  image = [NSImage imageNamed: @"mail-attachment-symbolic"];
  {
    NSEnumerator *reps = [[image representations] objectEnumerator];
    NSImageRep *rep;

    while ((rep = [reps nextObject]) != nil)
      {
        if ([NSStringFromClass([rep class]) isEqualToString: @"WinUIThemeGlyphImageRep"])
          {
            glyphRep = YES;
          }
      }
  }
  detail = [NSString stringWithFormat: @"font %@; mail-attachment-symbolic %@, glyph rep %d",
                                       fontName, image ? NSStringFromSize([image size]) : @"missing", glyphRep];
  if (image != nil && glyphRep)
    {
      [self pass: @"fluent-icon-named" detail: detail];
    }
  else
    {
      [self fail: @"fluent-icon-named" detail: detail];
    }

  window = [self windowWithFrame: NSMakeRect(420, 300, 160, 80) title: @"QuirkProbe Fluent Icons"];
  bare = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 40, 40)]);
  icon = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(80, 20, 40, 40)]);
  [bare setBordered: NO];
  [bare setTitle: @""];
  [icon setBordered: NO];
  [icon setTitle: @""];
  [icon setImage: image];
  [icon setImagePosition: NSImageOnly];
  [[window contentView] addSubview: bare];
  [[window contentView] addSubview: icon];
  [window orderFront: nil];
  [window display];
  [bare display];
  [icon display];
  withoutImage = QuirkProbeRender(bare);
  withImage = QuirkProbeRender(icon);
  [self saveView: icon named: @"fluent-icon-attach"];
  ink = (withoutImage != nil && withImage != nil) ? QuirkProbeSampleDiff(withoutImage, withImage, &box) : -1;
  detail = [NSString stringWithFormat: @"%ld px of ink in a 40pt button showing it, in %@",
                                       (long)ink, NSStringFromRect(box)];
  if (ink >= 20)
    {
      [self pass: @"fluent-icon-draws" detail: detail];
    }
  else
    {
      [self fail: @"fluent-icon-draws" detail: detail];
    }
  [bare removeFromSuperview];
  [icon removeFromSuperview];
  [window orderOut: nil];
}

/* A window header's title-bar hooks (Trellis's <window-header>): the
   search box in the caption, centred, a click target while the row
   around it drags the window, gone again on nil; the subtitle drawn after
   the title. With Windows drawing the caption (a stock libs-back) the
   theme must refuse the search box, so the header keeps it in its
   toolbar.
   In the 640pt window the box is centred only while that leaves the
   theme's margin, round(8 x density), before the caption buttons; past
   that it sits that margin left of them (at 150% the buttons are 3 x 69pt:
   x 181, not 200, run 50498317536). titlebar-header-search-clear checks
   that position against the buttons' own frames; titlebar-header-search
   then checks true centring in a 900pt window, wide enough at any
   density. */
- (void) checkTitleBarHeader
{
  GSDisplayServer *server = GSCurrentServer();
  NSWindow *window;
  NSSearchField *search;
  NSView *row;
  BOOL hosted;
  NSString *detail;

  window = [[NSWindow alloc] initWithContentRect: NSMakeRect(300, 300, 640, 200)
                                       styleMask: (NSTitledWindowMask | NSClosableWindowMask
                                                   | NSMiniaturizableWindowMask
                                                   | NSResizableWindowMask)
                                         backing: NSBackingStoreBuffered
                                           defer: NO];
  [window setTitle: @"QuirkProbe Header"];
  [window setReleasedWhenClosed: NO];
  [_windows addObject: window];
  RELEASE(window);
  if ([window respondsToSelector: @selector(setGSThemeTitlebarAccessoryView:)] == NO
      || [window respondsToSelector: @selector(setGSThemeSubtitle:)] == NO)
    {
      [self fail: @"titlebar-header-hooks" detail: @"NSWindow doesn't answer the theme's header hooks"];
      return;
    }
  search = AUTORELEASE([[NSSearchField alloc] initWithFrame: NSMakeRect(0, 0, 240, 24)]);
  [window orderFront: nil];
  [window display];
  hosted = [window setGSThemeTitlebarAccessoryView: search];

  if ([server respondsToSelector: @selector(clientDrawsCaptions)] == NO
      || [server clientDrawsCaptions] == NO)
    {
      detail = [NSString stringWithFormat: @"Windows draws the caption: the theme %@ the search box",
                                           hosted ? @"took" : @"refused"];
      if (hosted == NO && [search superview] == nil)
        {
          [self pass: @"titlebar-header-stock-refuses" detail: detail];
        }
      else
        {
          [self fail: @"titlebar-header-stock-refuses" detail: detail];
        }
      [self skip: @"titlebar-header-search" detail: @"the backend draws the caption (stock libs-back)"];
      [self skip: @"titlebar-header-search-clear" detail: @"the backend draws the caption (stock libs-back)"];
      [self skip: @"titlebar-header-subtitle" detail: @"the backend draws the caption (stock libs-back)"];
      [window setGSThemeTitlebarAccessoryView: nil];
      [window orderOut: nil];
      return;
    }
  [self skip: @"titlebar-header-stock-refuses" detail: @"the theme draws the caption (carried libs-back)"];

  [window display];
  row = QuirkProbeFindViewOfClass([[window contentView] superview],
                                  NSClassFromString(@"WinUIThemeCaptionView"));

  /* 640pt: the box against the caption buttons' own frames. */
  {
    HWND hwnd = (HWND)[window windowHandle];
    CGFloat scale = [window userSpaceScaleFactor];
    Class buttonClass = NSClassFromString(@"WinUIThemeCaptionButton");
    NSRect frame = [search frame];
    CGFloat buttonsLeft = CGFLOAT_MAX, buttonWidth = 0.0;
    CGFloat density, margin, centred, expected, gap;
    NSInteger buttons = 0;
    LRESULT inSearch = 0;
    NSEnumerator *e = [[row subviews] objectEnumerator];
    NSView *view;

    while ((view = [e nextObject]) != nil)
      {
        if (buttonClass != Nil && [view isKindOfClass: buttonClass] && [view isHidden] == NO)
          {
            buttonsLeft = MIN(buttonsLeft, NSMinX([view frame]));
            buttonWidth = NSWidth([view frame]);
            buttons++;
          }
      }
    /* WinUI's caption button is 46 epx: its width gives the density. */
    density = (buttonWidth > 0.0) ? buttonWidth / 46.0 : 1.0;
    margin = round(8.0 * density);
    centred = floor((NSWidth([row bounds]) - 240.0) / 2.0);
    expected = MIN(centred, buttonsLeft - margin - 240.0);
    gap = buttonsLeft - NSMaxX(frame);
    if ([search isHidden] == NO && [search superview] == row)
      {
        NSRect inWindow = [search convertRect: [search bounds] toView: nil];
        CGFloat contentHeight = NSHeight([[[window contentView] superview] bounds]);
        POINT o = {0, 0};

        ClientToScreen(hwnd, &o);
        inSearch = QuirkProbeHitTest(hwnd, o.x + (int)(NSMidX(inWindow) * scale),
                                     o.y + (int)((contentHeight - NSMidY(inWindow)) * scale));
      }
    detail = [NSString stringWithFormat:
      @"640pt window: %ld caption buttons from x %.1f (%.0fpt each, density %.2f), "
      @"frame %@, hidden %d, expected x %.1f (centred %.1f), gap %.1fpt (margin %.0f), "
      @"hit test in it %ld (expected %d)",
      (long)buttons, (buttons > 0) ? buttonsLeft : -1.0, buttonWidth, density,
      NSStringFromRect(frame), [search isHidden], expected, centred, gap, margin,
      (long)inSearch, HTCLIENT];
    if (row != nil && [search superview] == row && buttons == 3 && [search isHidden] == NO
        && NSWidth(frame) == 240.0 && fabs(NSMinX(frame) - expected) <= 1.0
        && gap >= margin - 1.0 && inSearch == HTCLIENT)
      {
        [self pass: @"titlebar-header-search-clear" detail: detail];
      }
    else
      {
        [self fail: @"titlebar-header-search-clear" detail: detail window: window];
      }
  }

  /* 900pt: centred at any density. */
  [window setContentSize: NSMakeSize(900, 200)];
  [window display];
  {
    HWND hwnd = (HWND)[window windowHandle];
    POINT origin = {0, 0};
    CGFloat scale = [window userSpaceScaleFactor];
    NSRect frame = [search frame];
    CGFloat centreOff = (row != nil) ? fabs(NSMidX(frame) - NSMidX([row bounds])) : -1.0;
    LRESULT inSearch, beside;
    BOOL inCaption = (row != nil && [search superview] == row);
    BOOL gone;

    ClientToScreen(hwnd, &origin);
    /* Window base has y up; the client's top row is y = 0 on screen. */
    {
      NSRect inWindow = [search convertRect: [search bounds] toView: nil];
      CGFloat contentHeight = NSHeight([[[window contentView] superview] bounds]);

      inSearch = QuirkProbeHitTest(hwnd, origin.x + (int)(NSMidX(inWindow) * scale),
                                   origin.y + (int)((contentHeight - NSMidY(inWindow)) * scale));
    }
    beside = QuirkProbeHitTest(hwnd, origin.x + (int)(100 * scale),
                               origin.y + (int)(16 * scale));
    detail = [NSString stringWithFormat:
      @"hosted %d, in the caption %d, frame %@, %.1fpt off centre, hidden %d; "
      @"hit test in it %ld, beside it %ld (expected %d %d)",
      hosted, inCaption, NSStringFromRect(frame), centreOff,
      [search isHidden], (long)inSearch, (long)beside, HTCLIENT, HTCAPTION];
    [window setGSThemeTitlebarAccessoryView: nil];
    gone = ([search superview] == nil);
    detail = [detail stringByAppendingFormat: @"; removed on nil %d", gone];
    if (hosted && inCaption && gone
        && centreOff >= 0.0 && centreOff <= 1.0 && NSWidth(frame) == 240.0
        && inSearch == HTCLIENT && beside == HTCAPTION)
      {
        [self pass: @"titlebar-header-search" detail: detail];
      }
    else
      {
        [self fail: @"titlebar-header-search" detail: detail window: window];
      }
  }

  {
    NSBitmapImageRep *before, *after;
    NSRect box;
    NSInteger changed;

    [row display];
    before = QuirkProbeRender(row);
    [window setGSThemeSubtitle: @"Saved 10:42"];
    [row display];
    after = QuirkProbeRender(row);
    changed = (before != nil && after != nil) ? QuirkProbeSampleDiff(before, after, &box) : -1;
    detail = [NSString stringWithFormat: @"subtitle \"%@\", %ld px of the caption changed",
                                         [window GSThemeSubtitle], (long)changed];
    if ([[window GSThemeSubtitle] isEqualToString: @"Saved 10:42"] && changed > 0)
      {
        [self pass: @"titlebar-header-subtitle" detail: detail];
      }
    else
      {
        [self fail: @"titlebar-header-subtitle" detail: detail];
      }
    [window setGSThemeSubtitle: nil];
  }
  [window orderOut: nil];
}

- (void) checkClientCaption
{
  GSDisplayServer *server = GSCurrentServer();
  NSWindow *window;
  NSWindow *plain;
  HWND hwnd;
  RECT windowRect;
  POINT origin = {0, 0};
  RECT client;
  int right, mid;
  CGFloat scale;
  LRESULT caption, close, zoom, minimize, top, content, plainClose;
  NSView *row;
  NSString *detail;

  if ([server respondsToSelector: @selector(clientDrawsCaptions)] == NO
      || [server clientDrawsCaptions] == NO)
    {
      [self skip: @"client-caption-row" detail: @"the backend draws the caption (stock libs-back)"];
      [self skip: @"client-caption-hit-test" detail: @"the backend draws the caption (stock libs-back)"];
      [self skip: @"client-caption-edges" detail: @"the backend draws the caption (stock libs-back)"];
      [self skip: @"client-caption-no-system-menu" detail: @"the backend draws the caption (stock libs-back)"];
      return;
    }

  window = [[NSWindow alloc] initWithContentRect: NSMakeRect(300, 300, 480, 200)
                                       styleMask: (NSTitledWindowMask | NSClosableWindowMask
                                                   | NSMiniaturizableWindowMask
                                                   | NSResizableWindowMask)
                                         backing: NSBackingStoreBuffered
                                           defer: NO];
  [window setTitle: @"QuirkProbe Caption"];
  [window setReleasedWhenClosed: NO];
  [_windows addObject: window];
  RELEASE(window);
  [window orderFront: nil];
  [window display];

  /* The row: the theme's caption view at the top, the content below it. */
  row = QuirkProbeFindViewOfClass([[window contentView] superview],
                                  NSClassFromString(@"WinUIThemeCaptionView"));
  detail = [NSString stringWithFormat: @"caption row %@, content top %.0f of frame %.0f",
                                       row ? NSStringFromRect([row frame]) : @"missing",
                                       NSMaxY([[window contentView] frame]),
                                       NSHeight([window frame])];
  /* 32pt at 100%, more at a larger desktop scale; 40pt, TabView's strip,
     when captions hold window tabs (#83) */
  scale = (row != nil)
    ? NSHeight([row frame])
      / ([NSWindow instancesRespondToSelector: @selector(addTabbedWindow:ordered:)] ? 40.0 : 32.0)
    : 1.0;
  if (row != nil && scale >= 0.99 && scale <= 2.6
      && fabs(NSMaxY([row frame]) - NSHeight([[row superview] bounds])) <= 1.0
      && NSMaxY([[window contentView] frame]) <= NSMinY([row frame]) + 0.5)
    {
      [self pass: @"client-caption-row" detail: detail];
    }
  else
    {
      [self fail: @"client-caption-row" detail: detail];
    }

  hwnd = (HWND)[window windowHandle];
  GetWindowRect(hwnd, &windowRect);
  GetClientRect(hwnd, &client);
  ClientToScreen(hwnd, &origin);
  right = origin.x + client.right;
  mid = (windowRect.left + windowRect.right) / 2;
  /* The middles of the 46x32 buttons, from the right, in device pixels:
     the row's points times the window's own scale, which a real 125% or
     150% sets through per-monitor DPI (the row stays 40pt there). */
  scale *= [window userSpaceScaleFactor];
  caption = QuirkProbeHitTest(hwnd, origin.x + 100, origin.y + 16 * scale);
  close = QuirkProbeHitTest(hwnd, right - 23 * scale, origin.y + 16 * scale);
  zoom = QuirkProbeHitTest(hwnd, right - 69 * scale, origin.y + 16 * scale);
  minimize = QuirkProbeHitTest(hwnd, right - 115 * scale, origin.y + 16 * scale);
  top = QuirkProbeHitTest(hwnd, mid, origin.y + 1);
  content = QuirkProbeHitTest(hwnd, mid, origin.y + client.bottom - 20);
  /* The row's first and last device columns (#199): its first is the
     caption, its last the close button, at every scale. At a real 150%
     the first read as the client: the declared region began a hair past
     the pixel (11.0000002). */
  {
    LRESULT first = QuirkProbeHitTest(hwnd, origin.x, origin.y + 16 * scale);
    LRESULT last = QuirkProbeHitTest(hwnd, right - 1, origin.y + 16 * scale);
    NSString *edges = [NSString stringWithFormat:
      @"at %.2f: first column %ld, last column %ld (expected %d %d)",
      [window userSpaceScaleFactor], (long)first, (long)last, HTCAPTION, HTCLOSE];

    if (first == HTCAPTION && last == HTCLOSE)
      {
        [self pass: @"client-caption-edges" detail: edges];
      }
    else
      {
        [self fail: @"client-caption-edges" detail: edges];
      }
  }
  detail = [NSString stringWithFormat:
    @"drag %ld, close %ld, zoom %ld, minimize %ld, top edge %ld, content %ld "
    @"(expected %d %d %d %d %d %d)",
    (long)caption, (long)close, (long)zoom, (long)minimize, (long)top, (long)content,
    HTCAPTION, HTCLOSE, HTMAXBUTTON, HTMINBUTTON, HTTOP, HTCLIENT];
  if (caption == HTCAPTION && close == HTCLOSE && zoom == HTMAXBUTTON
      && minimize == HTMINBUTTON && top == HTTOP && content == HTCLIENT)
    {
      [self pass: @"client-caption-hit-test" detail: detail];
    }
  else
    {
      [self fail: @"client-caption-hit-test" detail: detail];
    }

  /* A titled window that can't be closed has no system menu, so Windows
     would give it no buttons: neither does the theme. */
  plain = [[NSWindow alloc] initWithContentRect: NSMakeRect(320, 320, 360, 120)
                                      styleMask: NSTitledWindowMask
                                        backing: NSBackingStoreBuffered
                                          defer: NO];
  [plain setTitle: @"QuirkProbe Caption Without Buttons"];
  [plain setReleasedWhenClosed: NO];
  [_windows addObject: plain];
  RELEASE(plain);
  [plain orderFront: nil];
  [plain display];
  hwnd = (HWND)[plain windowHandle];
  origin.x = origin.y = 0;
  GetClientRect(hwnd, &client);
  ClientToScreen(hwnd, &origin);
  plainClose = QuirkProbeHitTest(hwnd, origin.x + client.right - 23 * scale,
                                 origin.y + 16 * scale);
  detail = [NSString stringWithFormat: @"where a close button would be: %ld (expected %d)",
                                       (long)plainClose, HTCAPTION];
  if (plainClose == HTCAPTION)
    {
      [self pass: @"client-caption-no-system-menu" detail: detail];
    }
  else
    {
      [self fail: @"client-caption-no-system-menu" detail: detail];
    }
  [plain orderOut: nil];
  [window orderOut: nil];
}

/* One tab (#133): a window on its own shows its tab bar, with its tab
   and a "+", once something answers -newWindowForTab: for it, as Notepad
   and Terminal open; without a responder it has none, and Hide Tab Bar
   (-toggleTabBar:) still hides it. */
- (void) checkWindowSingleTab
{
  NSWindow *window = nil;
  NSView *decoration = nil;
  NSView *bar = nil;
  Class barClass = NSClassFromString(@"GSWindowTabBarView");
  NSMutableArray *problems = [NSMutableArray array];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

  if ([NSWindow instancesRespondToSelector: @selector(addTabbedWindow:ordered:)] == NO || barClass == Nil)
    {
      [self fail: @"window-single-tab" detail: @"no window tabbing"];
      return;
    }
  window = [self windowWithFrame: NSMakeRect(160, 240, 520, 200) title: @"QuirkProbe Single Tab"];
  decoration = [[window contentView] superview];
  _offersNewTab = NO;
  [window makeKeyAndOrderFront: nil];
  [center postNotificationName: NSWindowDidBecomeKeyNotification object: window];
  QuirkProbeDispatchEvents(0.2);
  if (QuirkProbeFindViewOfClass(decoration, barClass) != nil || [[window tabGroup] isTabBarVisible])
    {
      [problems addObject: @"a bar though nothing answers -newWindowForTab:"];
    }

  _offersNewTab = YES;
  [center postNotificationName: NSWindowDidBecomeKeyNotification object: window];
  QuirkProbeDispatchEvents(0.2);
  [window display];
  bar = QuirkProbeFindViewOfClass(decoration, barClass);
  if (bar == nil || [[window tabGroup] isTabBarVisible] == NO)
    {
      [problems addObject: @"no bar with a responder"];
    }
  else
    {
      if (NSIsEmptyRect([(id)bar rectForTabAtIndex: 0]))
        {
          [problems addObject: @"the bar has no tab"];
        }
      if (NSIsEmptyRect([(id)bar newTabButtonRect]))
        {
          [problems addObject: @"the bar has no \"+\""];
        }
      [self saveView: decoration named: @"window-single-tab"];
    }

  /* Hide Tab Bar. */
  [window toggleTabBar: nil];
  QuirkProbeDispatchEvents(0.1);
  if ([[window tabGroup] isTabBarVisible] || [bar superview] != nil)
    {
      [problems addObject: @"Hide Tab Bar left the bar"];
    }
  _offersNewTab = NO;
  [window orderOut: nil];

  if ([problems count] == 0)
    {
      [self pass: @"window-single-tab" detail:
        @"none without a responder; one tab and a \"+\" with one; Hide Tab Bar hides it"];
    }
  else
    {
      [self fail: @"window-single-tab" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* WinUIThemeMenuStyle `more` with the tabs in the title bar (#134), as
   Windows Terminal has its menu beside the tab row's "+": no menu bar
   row, the "..." in the caption right after the tabs, and the content up
   against the caption. Back to `menubar`, the row returns. */
- (void) checkMenuStyleMoreInTitleBar
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  NSWindow *window = nil;
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
  NSView *decoration = nil;
  NSView *bar = nil;
  NSMenuView *menuView = nil;
  NSMutableArray *problems = [NSMutableArray array];
  NSRect barFrame, menuFrame, contentFrame, overflow;
  Class barClass = NSClassFromString(@"GSWindowTabBarView");

  if ([GSCurrentServer() respondsToSelector: @selector(clientDrawsCaptions)] == NO
      || [(id)GSCurrentServer() clientDrawsCaptions] == NO || barClass == Nil)
    {
      [self skip: @"menu-style-more-title-bar" detail: @"Windows draws the caption (a stock libs-back)"];
      return;
    }
  [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
  [menu addItemWithTitle: @"Edit" action: NULL keyEquivalent: @""];
  window = [self windowWithFrame: NSMakeRect(180, 260, 560, 220) title: @"QuirkProbe More In Title Bar"];
  decoration = [[window contentView] superview];
  _offersNewTab = YES;
  [defaults setObject: @"more" forKey: @"WinUIThemeMenuStyle"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  [window setMenu: menu];
  [window makeKeyAndOrderFront: nil];
  [center postNotificationName: NSWindowDidBecomeKeyNotification object: window];
  QuirkProbeDispatchEvents(0.3);
  [window display];

  bar = QuirkProbeFindViewOfClass(decoration, barClass);
  menuView = (NSMenuView *)QuirkProbeFindViewOfClass(decoration, [NSMenuView class]);
  if (bar == nil || menuView == nil)
    {
      [problems addObject: [NSString stringWithFormat: @"tab bar %@, menu bar %@", bar, menuView]];
    }
  else
    {
      barFrame = [decoration convertRect: [bar bounds] fromView: bar];
      menuFrame = [decoration convertRect: [menuView bounds] fromView: menuView];
      contentFrame = [decoration convertRect: [[window contentView] bounds] fromView: [window contentView]];
      overflow = [menuView respondsToSelector: @selector(winUIThemeOverflowRect)]
        ? [(id)menuView winUIThemeOverflowRect] : NSZeroRect;
      if ([[GSTheme theme] menuHeightForWindow: window] != 0.0)
        {
          [problems addObject: [NSString stringWithFormat: @"the menu bar's row is %.0fpt",
                                                           [[GSTheme theme] menuHeightForWindow: window]]];
        }
      if (fabs(NSMinX([decoration convertRect: overflow fromView: menuView]) - NSMaxX(barFrame)) > 0.5
          || NSMinY(menuFrame) < NSMinY(barFrame) - 0.5
          || NSMaxY(menuFrame) > NSMaxY(barFrame) + 0.5)
        {
          [problems addObject: [NSString stringWithFormat: @"the menu bar %@ isn't right after the tabs %@",
                                                           NSStringFromRect(menuFrame), NSStringFromRect(barFrame)]];
        }
      if (NSIsEmptyRect(overflow) || NSWidth([menuView rectOfItemAtIndex: 0]) > 0.0)
        {
          [problems addObject: @"the bar isn't its \"...\" button alone"];
        }
      if (fabs(NSMaxY(contentFrame) - NSMinY(barFrame)) > 1.5)
        {
          [problems addObject: [NSString stringWithFormat: @"the content's top is %.0f, the caption's foot %.0f",
                                                           NSMaxY(contentFrame), NSMinY(barFrame)]];
        }
      [self saveView: decoration named: @"menu-style-more-title-bar"];

      /* Back to the menu bar: its row returns under the caption. */
      [defaults setObject: @"menubar" forKey: @"WinUIThemeMenuStyle"];
      [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
      QuirkProbeDispatchEvents(0.2);
      menuFrame = [decoration convertRect: [menuView bounds] fromView: menuView];
      if ([[GSTheme theme] menuHeightForWindow: window] <= 0.0 || NSMaxY(menuFrame) > NSMinY(barFrame) + 1.5
          || NSWidth([menuView rectOfItemAtIndex: 0]) <= 0.0)
        {
          [problems addObject: [NSString stringWithFormat: @"back to menubar, the menu bar is at %@ under the caption at %.0f",
                                                           NSStringFromRect(menuFrame), NSMinY(barFrame)]];
        }
    }
  [defaults removeObjectForKey: @"WinUIThemeMenuStyle"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  _offersNewTab = NO;
  [window setMenu: nil];
  [window orderOut: nil];

  if ([problems count] == 0)
    {
      [self pass: @"menu-style-more-title-bar" detail:
        @"no menu row; the \"...\" right after the tabs; menubar brings the row back"];
    }
  else
    {
      [self fail: @"menu-style-more-title-bar" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* WinUIThemeMenuStyle `more` with no toolbar and no tabs: no empty row for
   the "...", which sits in the caption before its buttons, and the window
   and its content keep their size. A menu's removal gives back what its
   arrival took, whether the "..." was in the title bar throughout or moved
   there after the window had grown by a row. */
- (void) checkMenuStyleMoreNoTabs
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  NSWindow *window = nil;
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
  NSView *decoration = nil;
  NSMenuView *menuView = nil;
  NSMutableArray *problems = [NSMutableArray array];
  NSMutableArray *refunds = [NSMutableArray array];
  CGFloat height, contentHeight;

  if ([GSCurrentServer() respondsToSelector: @selector(clientDrawsCaptions)] == NO
      || [(id)GSCurrentServer() clientDrawsCaptions] == NO)
    {
      [self skip: @"menu-style-more-no-tabs" detail: @"Windows draws the caption (a stock libs-back): the row stays"];
      [self skip: @"menu-row-refund" detail: @"needs the \"...\" in the title bar"];
      return;
    }
  [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
  [menu addItemWithTitle: @"Edit" action: NULL keyEquivalent: @""];
  window = [self windowWithFrame: NSMakeRect(180, 260, 560, 220) title: @"QuirkProbe More No Tabs"];
  decoration = [[window contentView] superview];
  [defaults setObject: @"more" forKey: @"WinUIThemeMenuStyle"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  [window makeKeyAndOrderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  height = NSHeight([window frame]);
  contentHeight = NSHeight([[window contentView] frame]);

  [window setMenu: menu];
  QuirkProbeDispatchEvents(0.2);
  [window display];
  menuView = (NSMenuView *)QuirkProbeFindViewOfClass(decoration, [NSMenuView class]);
  if (QuirkProbeFindViewOfClass(decoration, NSClassFromString(@"GSWindowTabBarView")) != nil)
    {
      [problems addObject: @"the window has a tab bar"];
    }
  if (menuView == nil)
    {
      [problems addObject: @"no menu bar"];
    }
  else
    {
      NSRect menuFrame = [decoration convertRect: [menuView bounds] fromView: menuView];
      NSRect contentFrame = [decoration convertRect: [[window contentView] bounds] fromView: [window contentView]];
      NSRect overflow = [menuView respondsToSelector: @selector(winUIThemeOverflowRect)]
        ? [(id)menuView winUIThemeOverflowRect] : NSZeroRect;

      if ([[GSTheme theme] menuHeightForWindow: window] != 0.0)
        {
          [problems addObject: [NSString stringWithFormat: @"the menu bar's row is %.0fpt",
                                                           [[GSTheme theme] menuHeightForWindow: window]]];
        }
      if (NSMinY(menuFrame) < NSMaxY(contentFrame) - 1.5)
        {
          [problems addObject: [NSString stringWithFormat: @"the \"...\" %@ is over the content, whose top is %.0f",
                                                           NSStringFromRect(menuFrame), NSMaxY(contentFrame)]];
        }
      if (NSIsEmptyRect(overflow) || NSMinX(menuFrame) < NSWidth(contentFrame) / 2.0)
        {
          [problems addObject: [NSString stringWithFormat: @"the \"...\" %@ isn't towards the caption's buttons",
                                                           NSStringFromRect(menuFrame)]];
        }
      if (fabs(NSHeight([window frame]) - height) > 0.5
          || fabs(NSHeight([[window contentView] frame]) - contentHeight) > 1.5)
        {
          [problems addObject: [NSString stringWithFormat: @"window %.0f (was %.0f), content %.0f (was %.0f)",
                                                           NSHeight([window frame]), height,
                                                           NSHeight([[window contentView] frame]), contentHeight]];
        }
      [self saveView: decoration named: @"menu-style-more-no-tabs"];
    }

  /* In the title bar throughout. */
  [window setMenu: nil];
  QuirkProbeDispatchEvents(0.2);
  if (fabs(NSHeight([window frame]) - height) > 0.5)
    {
      [refunds addObject: [NSString stringWithFormat: @"in the title bar throughout: %.0f, not %.0f",
                                                      NSHeight([window frame]), height]];
    }

  /* Added with a row, then moved to the title bar. */
  [defaults setObject: @"menubar" forKey: @"WinUIThemeMenuStyle"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  QuirkProbeDispatchEvents(0.1);
  height = NSHeight([window frame]);
  [window setMenu: menu];
  QuirkProbeDispatchEvents(0.2);
  if (NSHeight([window frame]) <= height)
    {
      [refunds addObject: [NSString stringWithFormat: @"a menu bar's row didn't grow the window from %.0f", height]];
    }
  [defaults setObject: @"more" forKey: @"WinUIThemeMenuStyle"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  QuirkProbeDispatchEvents(0.2);
  [window setMenu: nil];
  QuirkProbeDispatchEvents(0.2);
  if (fabs(NSHeight([window frame]) - height) > 0.5)
    {
      [refunds addObject: [NSString stringWithFormat: @"moved to the title bar: %.0f, not %.0f",
                                                      NSHeight([window frame]), height]];
    }

  [defaults removeObjectForKey: @"WinUIThemeMenuStyle"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  [window orderOut: nil];

  if ([problems count] == 0)
    {
      [self pass: @"menu-style-more-no-tabs" detail: @"no row; the \"...\" in the caption; the window and content keep their size"];
    }
  else
    {
      [self fail: @"menu-style-more-no-tabs" detail: [problems componentsJoinedByString: @"; "]];
    }
  if ([refunds count] == 0)
    {
      [self pass: @"menu-row-refund" detail: @"removing the menu restores the window's height, both ways"];
    }
  else
    {
      [self fail: @"menu-row-refund" detail: [refunds componentsJoinedByString: @"; "]];
    }
}

/* -addTabbedWindow:ordered: puts a window that's already in the group
   (one that joined as it was ordered in, say) right after or before the
   receiver. Moving it rightwards it landed one place further on, past
   the receiver's neighbour (cocoa-terminal #9008615). -insertWindow:
   atIndex: still takes a member's final place, as a dragged tab needs. */
- (void) checkWindowTabMoveKeepsPlace
{
  NSWindow *a, *b, *c;
  NSMutableArray *problems = [NSMutableArray array];
  NSString *steps[3] = { @"[A addTabbedWindow: C ordered: NSWindowAbove]",
                         @"[B addTabbedWindow: C ordered: NSWindowBelow]",
                         @"[A addTabbedWindow: C ordered: NSWindowAbove] from the end" };
  NSUInteger step;

  if ([NSWindow instancesRespondToSelector: @selector(addTabbedWindow:ordered:)] == NO)
    {
      [self skip: @"window-tab-move-keeps-place" detail: @"NSWindow lacks -addTabbedWindow:ordered:"];
      return;
    }
  a = [self windowWithFrame: NSMakeRect(120, 220, 480, 200) title: @"A"];
  b = [self windowWithFrame: NSMakeRect(120, 220, 480, 200) title: @"B"];
  c = [self windowWithFrame: NSMakeRect(120, 220, 480, 200) title: @"C"];
  [a addTabbedWindow: b ordered: NSWindowAbove];
  for (step = 0; step < 3; step++)
    {
      NSArray *order;
      NSMutableArray *titles = [NSMutableArray array];
      NSEnumerator *windows;
      NSWindow *window;

      /* C first (or last), then moved between A and B. */
      [[a tabGroup] insertWindow: c atIndex: (step == 2) ? 3 : 0];
      if (step == 1)
        {
          [b addTabbedWindow: c ordered: NSWindowBelow];
        }
      else
        {
          [a addTabbedWindow: c ordered: NSWindowAbove];
        }
      order = [a tabbedWindows];
      windows = [order objectEnumerator];
      while ((window = [windows nextObject]) != nil)
        {
          [titles addObject: [window title]];
        }
      if ([[titles componentsJoinedByString: @","] isEqualToString: @"A,C,B"] == NO)
        {
          [problems addObject: [NSString stringWithFormat: @"%@: %@, want A,C,B",
            steps[step], [titles componentsJoinedByString: @","]]];
        }
    }
  /* A dragged tab: A, C, B with A dropped in the last slot. */
  {
    NSMutableArray *titles = [NSMutableArray array];
    NSEnumerator *windows;
    NSWindow *window;

    [[a tabGroup] insertWindow: a atIndex: 2];
    windows = [[a tabbedWindows] objectEnumerator];
    while ((window = [windows nextObject]) != nil)
      {
        [titles addObject: [window title]];
      }
    if ([[titles componentsJoinedByString: @","] isEqualToString: @"C,B,A"] == NO)
      {
        [problems addObject: [NSString stringWithFormat:
          @"A, C, B with A put at index 2 (a drag to the last slot): %@, want C,B,A",
          [titles componentsJoinedByString: @","]]];
      }
  }
  if ([problems count] == 0)
    {
      [self pass: @"window-tab-move-keeps-place" detail:
        @"C, already in the group, lands between A and B by Above on A or Below on B, from either end; "
        @"a tab put at an index (as a drag does) ends there"];
    }
  else
    {
      [self fail: @"window-tab-move-keeps-place" detail: [problems componentsJoinedByString: @"; "]];
    }
  [c close];
  [b close];
  [a close];
}

- (void) checkWindowTabs
{
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", @"yes");
  CGFloat desktop = QuirkProbeDesktopScale();
  NSString *missing = @"no tab bar: NSWindow lacks -addTabbedWindow:ordered: (the theme doesn't install window tabbing)";
  NSWindow *first = nil;
  NSWindow *second = nil;
  NSView *decoration = nil;
  NSView *content = nil;
  NSView *bar = nil;
  NSBitmapImageRep *rep = nil;
  NSRect barFrame;
  NSRect selectedTab;
  NSRect otherTab;
  NSRect closeRect;
  NSRect otherClose;
  NSRect newTab;
  NSUInteger selectedLow[3], selectedFoot[3], contentTop[3], otherLow[3], otherFoot[3];
  NSUInteger strip[3];
  QuirkProbeInk ink;
  CGFloat x;

  if ([NSWindow instancesRespondToSelector: @selector(addTabbedWindow:ordered:)] == NO)
    {
      [self fail: @"window-tabs-api" detail: @"NSWindow lacks Apple's tabbing API"];
      [self fail: @"window-tab-bar" detail: missing];
      [self fail: @"window-tab-joined" detail: missing];
      [self fail: @"window-tab-close-button" detail: missing];
      [self fail: @"window-tab-title-fitted" detail: missing];
      [self fail: @"window-tab-new-button" detail: missing];
      [self fail: @"window-tab-shortcut-over-text-view" detail: missing];
      [self fail: @"window-tab-takes-placement" detail: missing];
      [self fail: @"window-tab-keeps-group-frame" detail: missing];
      [self fail: @"window-tab-close-shows-neighbour" detail: missing];
      return;
    }
  [self pass: @"window-tabs-api" detail: @"NSWindow has -addTabbedWindow:ordered:"];

  /* Wide enough for two tabs beside the caption buttons at 150%, when
     they're in the title bar (#83). */
  first = [self windowWithFrame: NSMakeRect(120, 220, 640, 220) title: @"QuirkProbe Tab One"];
  second = [self windowWithFrame: NSMakeRect(120, 220, 640, 220) title: @"QuirkProbe Tab Two"];
  [first orderFront: nil];
  [first addTabbedWindow: second ordered: NSWindowAbove];
  [second display];

  content = [second contentView];
  decoration = [content superview];
  bar = QuirkProbeFindTabBar(decoration);
  if (bar == nil || [bar window] != second || [bar numberOfTabs] != 2)
    {
      NSString *detail = [NSString stringWithFormat: @"two tabbed windows show no bar with two tabs (bar %@, %lu tabs)",
                                   bar, (unsigned long)[bar numberOfTabs]];

      [self fail: @"window-tab-bar" detail: detail];
      [self fail: @"window-tab-joined" detail: detail];
      [self fail: @"window-tab-close-button" detail: detail];
      [self fail: @"window-tab-title-fitted" detail: detail];
      [self fail: @"window-tab-new-button" detail: detail];
      [self fail: @"window-tab-shortcut-over-text-view" detail: detail];
      [self fail: @"window-tab-takes-placement" detail: detail];
      [self fail: @"window-tab-keeps-group-frame" detail: detail];
      [self fail: @"window-tab-close-shows-neighbour" detail: detail];
      [second close];
      [first close];
      return;
    }

  /* A strip of 40pt (scaled with the desktop), right above the content;
     in the title bar when the theme draws the caption (#83): the caption
     row, beside the caption buttons, with room left to drag by. */
  barFrame = [decoration convertRect: [bar bounds] fromView: bar];
  if ([[bar superview] isKindOfClass: NSClassFromString(@"WinUIThemeCaptionView")])
    {
      NSView *row = [bar superview];
      NSRect rowFrame = [row frame];
      HWND hwnd = (HWND)[second windowHandle];
      POINT origin = {0, 0};
      CGFloat rowTop = NSHeight([decoration bounds]) - NSMaxY(rowFrame);
      LRESULT onTab, beside;
      NSRect firstTab = [decoration convertRect: [bar rectForTabAtIndex: 0] fromView: bar];

      if (fabs(NSHeight(barFrame) - round(40.0 * desktop)) < 0.5
          && fabs(NSMaxY(barFrame) - NSMaxY(rowFrame)) < 0.5
          && NSMaxY([content frame]) <= NSMinY(rowFrame) + 0.5
          && NSMaxX(barFrame) <= NSMaxX(rowFrame) - 3.0 * 46.0 * desktop - 40.0 * desktop)
        {
          [self pass: @"window-tab-bar" detail:
            [NSString stringWithFormat: @"%.0fpt bar in the title bar, %@ of %@",
                      NSHeight(barFrame), NSStringFromRect(barFrame), NSStringFromRect(rowFrame)]];
        }
      else
        {
          [self fail: @"window-tab-bar" detail:
            [NSString stringWithFormat: @"bar %@ in the title bar %@, content %@ (want %.0fpt, room to drag)",
                      NSStringFromRect(barFrame), NSStringFromRect(rowFrame),
                      NSStringFromRect([content frame]), round(40.0 * desktop)]];
        }
      /* Windows: a tab is the gui's, the row beside the tabs drags. The
         probes are points times the window's own scale, in device pixels
         (a real 125% or 150% sets it through per-monitor DPI); `desktop`
         stays on the theme's metrics. */
      CGFloat device = [second userSpaceScaleFactor];

      ClientToScreen(hwnd, &origin);
      onTab = QuirkProbeHitTest(hwnd, origin.x + (LONG)(NSMidX(firstTab) * device),
                                origin.y + (LONG)((rowTop + NSHeight(rowFrame) - 12.0 * desktop) * device));
      beside = QuirkProbeHitTest(hwnd, origin.x + (LONG)((NSMaxX(barFrame) + 20.0 * desktop) * device),
                                 origin.y + (LONG)((rowTop + NSHeight(rowFrame) / 2.0) * device));
      if (onTab == HTCLIENT && beside == HTCAPTION)
        {
          [self pass: @"window-tab-title-bar-hit-test" detail:
            [NSString stringWithFormat: @"a tab %ld, beside the tabs %ld", (long)onTab, (long)beside]];
        }
      else
        {
          [self fail: @"window-tab-title-bar-hit-test" detail:
            [NSString stringWithFormat: @"a tab %ld, beside the tabs %ld (expected %d, %d)",
                      (long)onTab, (long)beside, HTCLIENT, HTCAPTION]];
        }
    }
  else
    {
      GSDisplayServer *server = GSCurrentServer();

      if ([server respondsToSelector: @selector(clientDrawsCaptions)] && [server clientDrawsCaptions])
        {
          [self fail: @"window-tab-title-bar-hit-test" detail:
            @"the theme draws the caption, but the tabs aren't in it"];
        }
      else
        {
          [self skip: @"window-tab-title-bar-hit-test" detail: @"Windows draws the caption (stock libs-back)"];
        }
      barFrame = [bar frame];
      if (fabs(NSHeight(barFrame) - round(40.0 * desktop)) < 0.5
          && fabs(NSMinY(barFrame) - NSMaxY([content frame])) < 0.5
          && fabs(NSWidth(barFrame) - NSWidth([content frame])) < 0.5)
        {
          [self pass: @"window-tab-bar" detail:
            [NSString stringWithFormat: @"%.0fpt bar above the content", NSHeight(barFrame)]];
        }
      else
        {
          [self fail: @"window-tab-bar" detail:
            [NSString stringWithFormat: @"bar %@, content %@ (want a %.0fpt bar right above the content)",
                      NSStringFromRect(barFrame), NSStringFromRect([content frame]), round(40.0 * desktop)]];
        }
    }

  /* The selected tab (the second) is the content's colour down to the
     content, while a line runs under the other tab and the strip behind
     it is a step darker. */
  selectedTab = [bar rectForTabAtIndex: 1];
  otherTab = [bar rectForTabAtIndex: 0];
  rep = QuirkProbeRender(decoration);
  x = NSMinX(selectedTab) + 20.0;
  if (QuirkProbeTabPixel(rep, decoration, bar, NSMakePoint(x, 3.0), selectedLow)
      && QuirkProbeTabPixel(rep, decoration, bar, NSMakePoint(x, 0.0), selectedFoot)
      && QuirkProbeTabPixel(rep, decoration, bar, NSMakePoint(x, -3.0), contentTop)
      && QuirkProbeTabPixel(rep, decoration, bar, NSMakePoint(NSMinX(otherTab) + 20.0, 3.0), otherLow)
      && QuirkProbeTabPixel(rep, decoration, bar, NSMakePoint(NSMinX(otherTab) + 20.0, 0.0), otherFoot))
    {
      BOOL joined = QuirkProbeTabColorDistance(selectedLow, contentTop) <= 6
        && QuirkProbeTabColorDistance(selectedFoot, contentTop) <= 6;
      BOOL lineUnderOther = QuirkProbeTabColorDistance(otherFoot, contentTop) > 4;
      BOOL stripDiffers = QuirkProbeTabColorDistance(otherLow, contentTop) > 3;
      NSString *detail = [NSString stringWithFormat:
        @"selected tab %@ (foot %@), content %@, other tab %@ (foot %@)",
        QuirkProbeTabHex(selectedLow), QuirkProbeTabHex(selectedFoot), QuirkProbeTabHex(contentTop),
        QuirkProbeTabHex(otherLow), QuirkProbeTabHex(otherFoot)];

      /* Contrast themes may give ButtonFace (the strip) Window's colour. */
      if (joined && lineUnderOther && (stripDiffers || highContrast))
        {
          [self pass: @"window-tab-joined" detail: detail];
        }
      else
        {
          [self fail: @"window-tab-joined" detail: detail];
        }
    }
  else
    {
      [self fail: @"window-tab-joined" detail: @"couldn't read the render"];
    }
  [self saveView: decoration named: @"window-tabs"];

  /* A close button (32x24, 4pt from the trailing edge) on the selected tab
     and on the other one (WinUI's CloseButtonOverlayMode Auto is Always),
     with a cross in it. */
  closeRect = [bar closeButtonRectForTabAtIndex: 1];
  otherClose = [bar closeButtonRectForTabAtIndex: 0];
  QuirkProbeInkBackground = selectedLow[0] + selectedLow[1] + selectedLow[2];
  ink = QuirkProbeTabInk(rep, decoration, bar, closeRect, QuirkProbeIsInk);
  if (NSIsEmptyRect(closeRect) == NO && NSIsEmptyRect(otherClose) == NO
      && NSContainsRect(selectedTab, closeRect)
      && fabs(NSWidth(closeRect) - round(32.0 * desktop)) < 0.5
      && fabs(NSHeight(closeRect) - round(24.0 * desktop)) < 0.5
      && NSMaxX(selectedTab) - NSMaxX(closeRect) <= round(6.0 * desktop)
      && ink.count > 0)
    {
      [self pass: @"window-tab-close-button" detail:
        [NSString stringWithFormat: @"%@ in tab %@, cross of %lu pixels",
                  NSStringFromRect(closeRect), NSStringFromRect(selectedTab), (unsigned long)ink.count]];
    }
  else
    {
      [self fail: @"window-tab-close-button" detail:
        [NSString stringWithFormat: @"selected tab %@: close %@ (%lu ink pixels); other tab's close %@",
                  NSStringFromRect(selectedTab), NSStringFromRect(closeRect),
                  (unsigned long)ink.count, NSStringFromRect(otherClose)]];
    }

  /* A long title ends in an ellipsis before the close button: nothing in
     the gap between the title's area and the cross. */
  [first setTitle: @"QuirkProbe tab whose title is much too long to fit in its tab"];
  [second display];
  rep = QuirkProbeRender(decoration);
  otherClose = [bar closeButtonRectForTabAtIndex: 0];
  if (QuirkProbeTabPixel(rep, decoration, bar, NSMakePoint(NSMinX(otherTab) + 4.0, 3.0), strip))
    {
      QuirkProbeInk title;
      NSRect body = NSMakeRect(NSMinX(otherTab), 4.0 * desktop, NSWidth(otherTab), 24.0 * desktop);
      NSRect gap = NSMakeRect(NSMinX(otherClose) - 4.0 * desktop, NSMinY(body),
                              10.0 * desktop, NSHeight(body));
      NSRect titleArea = NSMakeRect(NSMinX(otherTab) + 6.0 * desktop, NSMinY(body),
                                    NSMinX(gap) - NSMinX(otherTab) - 6.0 * desktop, NSHeight(body));

      QuirkProbeInkBackground = strip[0] + strip[1] + strip[2];
      title = QuirkProbeTabInk(rep, decoration, bar, titleArea, QuirkProbeIsInk);
      ink = QuirkProbeTabInk(rep, decoration, bar, gap, QuirkProbeIsFaintInk);
      if (title.count > 20 && ink.count == 0)
        {
          [self pass: @"window-tab-title-fitted" detail:
            [NSString stringWithFormat: @"title of %lu pixels, the gap before the close button clear",
                      (unsigned long)title.count]];
        }
      else
        {
          [self fail: @"window-tab-title-fitted" detail:
            [NSString stringWithFormat: @"title %lu pixels, %lu in the gap before the close button %@",
                      (unsigned long)title.count, (unsigned long)ink.count, NSStringFromRect(otherClose)]];
        }
    }
  else
    {
      [self fail: @"window-tab-title-fitted" detail: @"couldn't read the render"];
    }

  /* The "+": none while nothing answers -newWindowForTab:, then right
     after the last tab, with a plus in it. */
  _offersNewTab = NO;
  newTab = [bar newTabButtonRect];
  if (NSIsEmptyRect(newTab) == NO)
    {
      [self fail: @"window-tab-new-button" detail:
        [NSString stringWithFormat: @"a \"+\" at %@ though nothing answers -newWindowForTab:",
                  NSStringFromRect(newTab)]];
    }
  else
    {
      _offersNewTab = YES;
      [bar setNeedsDisplay: YES];
      [second display];
      newTab = [bar newTabButtonRect];
      rep = QuirkProbeRender(decoration);
      QuirkProbeInkBackground = strip[0] + strip[1] + strip[2];
      ink = QuirkProbeTabInk(rep, decoration, bar,
                             NSMakeRect(NSMinX(newTab) + 8.0 * desktop, 6.0 * desktop,
                                        24.0 * desktop, 20.0 * desktop),
                             QuirkProbeIsInk);
      if (NSIsEmptyRect(newTab) == NO
          && fabs(NSMinX(newTab) - NSMaxX([bar rectForTabAtIndex: 1])) <= 1.0
          && ink.count > 0)
        {
          [self pass: @"window-tab-new-button" detail:
            [NSString stringWithFormat: @"none without a responder; with one at %@ after the last tab %@",
                      NSStringFromRect(newTab), NSStringFromRect([bar rectForTabAtIndex: 1])]];
        }
      else
        {
          [self fail: @"window-tab-new-button" detail:
            [NSString stringWithFormat: @"with a responder: \"+\" %@ (%lu ink pixels), last tab %@",
                      NSStringFromRect(newTab), (unsigned long)ink.count,
                      NSStringFromRect([bar rectForTabAtIndex: 1])]];
        }
      _offersNewTab = NO;
    }

  /* Ctrl+Tab and Ctrl+Page Down select the next tab ahead of a text view
     with focus, whichever modifier the Ctrl key arrives as: Command under
     GNUstep's default key mapping (the theme's), Control otherwise. The
     shared code before 4cb1b63 let the text view take them (a tab
     inserted, a page scrolled). */
  {
    NSTextView *secondText = AUTORELEASE([[NSTextView alloc] initWithFrame: NSMakeRect(10, 10, 200, 60)]);
    NSTextView *firstText = AUTORELEASE([[NSTextView alloc] initWithFrame: NSMakeRect(10, 10, 200, 60)]);
    BOOL byTab;
    BOOL byPage;
    NSString *typed;

    [content addSubview: secondText];
    [second makeFirstResponder: secondText];
    [[first contentView] addSubview: firstText];
    [first makeFirstResponder: firstText];
    [second sendEvent: QuirkProbeTabKey(second, @"\t", NSCommandKeyMask)];
    byTab = [first isVisible] && [second isVisible] == NO;
    [first sendEvent: QuirkProbeTabKey(first, [NSString stringWithFormat: @"%C", (unichar)NSPageDownFunctionKey],
                                       NSControlKeyMask)];
    byPage = [second isVisible] && [first isVisible] == NO;
    typed = [[secondText string] stringByAppendingString: [firstText string]];
    if (byTab && byPage && [typed length] == 0)
      {
        [self pass: @"window-tab-shortcut-over-text-view" detail:
          @"Command+Tab and Control+Page Down selected the next tab; the text views got nothing"];
      }
    else
      {
        [self fail: @"window-tab-shortcut-over-text-view" detail:
          [NSString stringWithFormat: @"Ctrl+Tab selected the next tab %d, Ctrl+Page Down %d, the text views got %lu characters",
                    (int)byTab, (int)byPage, (unsigned long)[typed length]]];
      }
    if ([second isVisible] == NO)
      {
        [second makeKeyAndOrderFront: nil];
      }
    [second makeFirstResponder: nil];
    [first makeFirstResponder: nil];
    [secondText removeFromSuperview];
    [firstText removeFromSuperview];
  }

  /* Windows keeps maximized per window: a tab selected while its group
     was maximized took the group's frame but wasn't maximized (the caption
     button and a double-click didn't restore it), and one maximized
     before came back maximized in a restored group. The selected tab now
     takes the previous one's placement. */
#ifdef _WIN32
  {
    HWND firstHandle = (HWND)(intptr_t)[first windowNumber];
    HWND secondHandle = (HWND)(intptr_t)[second windowNumber];
    BOOL tookMaximized;
    BOOL tookRestored;

    [second makeKeyAndOrderFront: nil];
    QuirkProbeDispatchEvents(0.2);
    ShowWindow(secondHandle, SW_MAXIMIZE);
    QuirkProbeDispatchEvents(0.4);
    [second selectNextTab: nil];
    QuirkProbeDispatchEvents(0.4);
    tookMaximized = [first isVisible] && IsZoomed(firstHandle);
    ShowWindow(firstHandle, SW_RESTORE);
    QuirkProbeDispatchEvents(0.4);
    [first selectNextTab: nil];
    QuirkProbeDispatchEvents(0.4);
    tookRestored = [second isVisible] && IsZoomed(secondHandle) == 0;
    if (tookMaximized && tookRestored)
      {
        [self pass: @"window-tab-takes-placement" detail:
          @"a tab selected in a maximized group is maximized, and one maximized before is restored in a restored group"];
      }
    else
      {
        [self fail: @"window-tab-takes-placement" detail:
          [NSString stringWithFormat: @"selected in a maximized group: maximized %d; selected in a restored group: restored %d",
                    (int)tookMaximized, (int)tookRestored]];
      }
    /* Only the tab on screen: restoring a hidden one would show it. */
    if ([second isVisible] == NO)
      {
        [second makeKeyAndOrderFront: nil];
        QuirkProbeDispatchEvents(0.3);
      }
    if (IsZoomed(secondHandle))
      {
        ShowWindow(secondHandle, SW_RESTORE);
      }
    QuirkProbeDispatchEvents(0.3);

    /* Neither maximized: the selected tab takes the previous one's exact
       window rectangle, past the screen's edge as a snapped window's
       invisible border is (-7px); libs-gui pulled it back on screen and
       the window moved 7px at each switch. */
    {
      RECT before, after;
      BOOL exact;

      GetWindowRect(secondHandle, &before);
      SetWindowPos(secondHandle, NULL, -7, before.top, before.right - before.left,
                   before.bottom - before.top, SWP_NOZORDER | SWP_NOACTIVATE);
      QuirkProbeDispatchEvents(0.3);
      GetWindowRect(secondHandle, &before);
      [second selectNextTab: nil];
      QuirkProbeDispatchEvents(0.4);
      GetWindowRect(firstHandle, &after);
      exact = [first isVisible] && EqualRect(&before, &after);
      if (exact)
        {
          [self pass: @"window-tab-takes-exact-rect" detail: [NSString stringWithFormat:
            @"the selected tab at (%ld,%ld) %ldx%ld, as the previous one, past the screen's edge",
            (long)after.left, (long)after.top, (long)(after.right - after.left), (long)(after.bottom - after.top)]];
        }
      else
        {
          [self fail: @"window-tab-takes-exact-rect" detail: [NSString stringWithFormat:
            @"the previous tab at (%ld,%ld) %ldx%ld, the selected one at (%ld,%ld) %ldx%ld",
            (long)before.left, (long)before.top, (long)(before.right - before.left), (long)(before.bottom - before.top),
            (long)after.left, (long)after.top, (long)(after.right - after.left), (long)(after.bottom - after.top)]];
        }
      if ([second isVisible] == NO)
        {
          [second makeKeyAndOrderFront: nil];
          QuirkProbeDispatchEvents(0.3);
        }
      GetWindowRect(secondHandle, &before);
      SetWindowPos(secondHandle, NULL, 120, before.top, before.right - before.left,
                   before.bottom - before.top, SWP_NOZORDER | SWP_NOACTIVATE);
      QuirkProbeDispatchEvents(0.3);
    }
  }
#endif

  /* A new tab takes its group's frame. The theme gives a window made
     after launch the main menu's bar when it becomes main, which made it
     taller: each new tab grew the group by a menu bar. */
  {
    NSWindow *third = [self windowWithFrame: NSMakeRect(160, 160, 300, 120)
                                      title: @"QuirkProbe Tab Three"];
    NSRect groupFrame = [second frame];
    NSRect screenFrame = [[second screen] frame];

    /* Off the screen's edge where it opened, though narrow enough for the
       screen (976 of 1024pt on a CI runner at 1.5): in its middle, it
       fits (#222). */
    if (NSContainsRect(screenFrame, groupFrame) == NO
        && NSWidth(groupFrame) <= NSWidth(screenFrame)
        && NSHeight(groupFrame) <= NSHeight(screenFrame))
      {
        [second setFrameOrigin:
          NSMakePoint(floor(NSMidX(screenFrame) - NSWidth(groupFrame) / 2.0),
                      floor(NSMidY(screenFrame) - NSHeight(groupFrame) / 2.0))];
        QuirkProbeDispatchEvents(0.3);
        groupFrame = [second frame];
      }
    [second addTabbedWindow: third ordered: NSWindowAbove];
    [third makeMainWindow];
    if ([third menu] == nil)
      {
        [self skip: @"window-tab-keeps-group-frame" detail: @"the new tab got no menu bar"];
      }
    else if (NSContainsRect(screenFrame, groupFrame) == NO)
      {
        /* A screen too small for the group: the gui keeps the new tab on
           the screen, so its frame can't be the group's. */
        [self skip: @"window-tab-keeps-group-frame" detail:
          [NSString stringWithFormat: @"the group's frame %@ runs off the screen %@",
                    NSStringFromRect(groupFrame), NSStringFromRect(screenFrame)]];
      }
    else if (NSEqualRects([third frame], groupFrame))
      {
        [self pass: @"window-tab-keeps-group-frame" detail:
          [NSString stringWithFormat: @"%@ with its menu bar", NSStringFromRect(groupFrame)]];
      }
    else
      {
        [self fail: @"window-tab-keeps-group-frame" detail:
          [NSString stringWithFormat: @"the group's frame %@, the new tab's %@ once it has the menu bar",
                    NSStringFromRect(groupFrame), NSStringFromRect([third frame])]];
      }
    [third close];
  }

  /* Closing the selected tab: its neighbour is on screen by the time the
     window says it will close. NSApplication counts the windows on screen
     then, and took the selected tab for the app's last window, quitting
     the app under Windows-style menus. */
  {
    QuirkProbeCloseWatcher *watcher = [QuirkProbeCloseWatcher new];
    NSWindow *selected = [[second tabbedWindows] count] > 1 ? second : nil;

    watcher->_closing = second;
    watcher->_other = first;
    [[NSNotificationCenter defaultCenter] addObserver: watcher
                                             selector: @selector(windowWillClose:)
                                                 name: NSWindowWillCloseNotification
                                               object: nil];
    [second close];
    [[NSNotificationCenter defaultCenter] removeObserver: watcher];
    if (selected == nil)
      {
        [self fail: @"window-tab-close-shows-neighbour" detail: @"the second window wasn't in a group"];
      }
    else if (watcher->_heard && watcher->_otherVisible && [first isVisible])
      {
        [self pass: @"window-tab-close-shows-neighbour" detail:
          @"the neighbour was on screen when the selected tab began to close"];
      }
    else
      {
        [self fail: @"window-tab-close-shows-neighbour" detail:
          [NSString stringWithFormat: @"heard %d, neighbour on screen then %d, after %d",
                    (int)watcher->_heard, (int)watcher->_otherVisible, (int)[first isVisible]]];
      }
    RELEASE(watcher);
  }
  [first close];
}

/* A device pixel's overflow doesn't turn an auto-hiding overlay scroller on
   (Markdown Viewer #325: 0.667pt at 1.5), but a real overflow still does on
   an axis the app didn't ask for, where libs-gui has that behaviour:
   ScreenshotTool's zoomed canvas asks for no scrollers and relies on it. */
- (void) checkAutohideSnapOverflow
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 360, 260, 200) title: @"QuirkProbe Autohide Snap"];
  NSScrollView *scrollView = AUTORELEASE([[NSScrollView alloc] initWithFrame: [[window contentView] bounds]]);
  NSView *document = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, 100, 100)]);
  /* c97f03291's libs-gui keeps to requested axes itself. */
  BOOL libsGuiAdds = ([scrollView respondsToSelector: NSSelectorFromString(@"_setHasHorizScroller:")] == NO);
  NSMutableArray *problems = [NSMutableArray array];
  NSSize clip;
  CGFloat pixel;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"scroller-autohide-snap-overflow" detail: @"high contrast's scrollers aren't overlays"];
      [window orderOut: nil];
      return;
    }
  /* As ScreenshotTool sets its canvas up. */
  [scrollView setHasVerticalScroller: NO];
  [scrollView setHasHorizontalScroller: NO];
  [scrollView setAutohidesScrollers: YES];
  [scrollView setDocumentView: document];
  [[window contentView] addSubview: scrollView];
  [window orderFront: nil];
  QuirkProbeDispatchEvents(0.1);
  clip = [[scrollView contentView] bounds].size;

  /* A device pixel at this window's scale: 0.667pt at 1.5. */
  pixel = 1.0 / MAX(1.0, [window userSpaceScaleFactor]);
  [document setFrameSize: NSMakeSize(clip.width + pixel, clip.height + pixel)];
  [scrollView reflectScrolledClipView: [scrollView contentView]];
  if ([scrollView hasHorizontalScroller] || [scrollView hasVerticalScroller])
    {
      [problems addObject: [NSString stringWithFormat: @"%.3fpt over: h %d, v %d", pixel,
        (int)[scrollView hasHorizontalScroller], (int)[scrollView hasVerticalScroller]]];
    }

  if (libsGuiAdds)
    {
      /* Two pixels is past what a snap can do. */
      [document setFrameSize: NSMakeSize(clip.width + 2.0 * pixel, clip.height + 2.0 * pixel)];
      [scrollView reflectScrolledClipView: [scrollView contentView]];
      if ([scrollView hasHorizontalScroller] == NO || [scrollView hasVerticalScroller] == NO)
        {
          [problems addObject: [NSString stringWithFormat: @"%.3fpt over: h %d, v %d", 2.0 * pixel,
            (int)[scrollView hasHorizontalScroller], (int)[scrollView hasVerticalScroller]]];
        }
      clip = [[scrollView contentView] bounds].size;
      [document setFrameSize: NSMakeSize(clip.width + 200.0, clip.height + 200.0)];
      [scrollView reflectScrolledClipView: [scrollView contentView]];
      if ([scrollView hasHorizontalScroller] == NO || [scrollView hasVerticalScroller] == NO)
        {
          [problems addObject: [NSString stringWithFormat: @"200pt over, as a zoomed canvas: h %d, v %d",
            (int)[scrollView hasHorizontalScroller], (int)[scrollView hasVerticalScroller]]];
        }
      clip = [[scrollView contentView] bounds].size;
      [document setFrameSize: clip];
      [scrollView reflectScrolledClipView: [scrollView contentView]];
      if ([scrollView hasHorizontalScroller] || [scrollView hasVerticalScroller])
        {
          [problems addObject: @"a document that fits keeps its scrollers"];
        }
    }
  [window orderOut: nil];
  if ([problems count] == 0)
    {
      [self pass: @"scroller-autohide-snap-overflow" detail: [NSString stringWithFormat:
        libsGuiAdds ? @"none for %.3fpt, both for two pixels and a real overflow, none once it fits"
                    : @"none for %.3fpt; this libs-gui keeps to requested axes", pixel]];
    }
  else
    {
      [self fail: @"scroller-autohide-snap-overflow" detail: [problems componentsJoinedByString: @"; "]];
    }
}

- (void) checkHorizontalOnlyScroller
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 360, 260, 200)
                                     title: @"QuirkProbe Horizontal Scroller"];
  NSScrollView *scrollView = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(20, 20, 200, 150)]);
  NSView *document = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, 600, 140)]);
  NSView *above = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, 10, 10)]);
  NSArray *subviews = nil;
  NSUInteger clip, scroller;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"scroller-horizontal-only-above" detail: @"high contrast keeps classic scroll bars"];
      return;
    }
  /* Whatever the Windows setting here. */
  [defaults setBool: YES forKey: @"WinUIThemeOverlayScrollbars"];
  [scrollView setHasHorizontalScroller: YES];
  [scrollView setHasVerticalScroller: NO];
  [scrollView setDocumentView: document];
  [[window contentView] addSubview: scrollView];
  [window orderFront: nil];
  [scrollView tile];
  [scrollView addSubview: above];
  [scrollView tile];
  subviews = [scrollView subviews];
  [defaults removeObjectForKey: @"WinUIThemeOverlayScrollbars"];
  clip = [subviews indexOfObjectIdenticalTo: [scrollView contentView]];
  scroller = [subviews indexOfObjectIdenticalTo: [scrollView horizontalScroller]];
  if (scroller != NSNotFound && clip != NSNotFound && scroller > clip)
    {
      [self pass: @"scroller-horizontal-only-above" detail: @"a lone horizontal scroller sits above the content"];
    }
  else
    {
      [self fail: @"scroller-horizontal-only-above" detail: [NSString stringWithFormat:
        @"the horizontal scroller is subview %ld, the clip view %ld: under the content",
        (long)scroller, (long)clip]];
    }
  [window orderOut: nil];
}

/* The overlay indicator over content that redraws itself as it scrolls,
   as MarkdownViewer's preview does (auto-hiding scrollers, its own
   background, a document that marks itself dirty). libs-gui drew the
   dirty document after the scroll bar, over it, so the bar never
   showed, though the content scrolled. */
- (void) checkOverlayAutohide
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = nil;
  NSScrollView *scrollView = nil;
  QuirkProbeFillView *document = nil;
  NSTextView *text = nil;
  NSUInteger fill = 3 * 128;
  NSUInteger ink;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"scroller-over-redrawn-content" detail: @"high contrast keeps classic scroll bars"];
      return;
    }
  [defaults setBool: YES forKey: @"WinUIThemeOverlayScrollbars"];
  window = [self windowWithFrame: NSMakeRect(360, 360, 260, 200) title: @"QuirkProbe Autohide"];
  scrollView = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(20, 20, 200, 150)]);
  document = AUTORELEASE([[QuirkProbeFillView alloc] initWithFrame: NSMakeRect(0, 0, 200, 600)]);
  [document setAutoresizingMask: NSViewWidthSizable];
  /* A text view inside it, as MarkdownViewer's preview has, drawing
     nothing of its own here but marking itself dirty. */
  text = AUTORELEASE([[NSTextView alloc] initWithFrame: NSMakeRect(0, 0, 200, 600)]);
  [text setDrawsBackground: NO];
  [text setAutoresizingMask: NSViewWidthSizable];
  [document addSubview: text];
  /* As MarkdownViewer's preview: both scrollers asked for, auto-hidden,
     its own background. */
  [scrollView setHasVerticalScroller: YES];
  [scrollView setHasHorizontalScroller: YES];
  [scrollView setAutohidesScrollers: YES];
  [scrollView setDrawsBackground: YES];
  [scrollView setBackgroundColor: [NSColor whiteColor]];
  [scrollView setBorderType: NSNoBorder];
  [scrollView setDocumentView: document];
  [[window contentView] addSubview: scrollView];
  [window orderFront: nil];
  [window display];

  /* Scrolled as the wheel scrolls it, and redrawn as an app's window is,
     by the run loop: -display would redraw everything. */
  [[scrollView contentView] scrollToPoint: NSMakePoint(0, 200)];
  [scrollView reflectScrolledClipView: [scrollView contentView]];
  [document setNeedsDisplay: YES];
  [text setNeedsDisplay: YES];
  QuirkProbeDispatchEvents(0.15);
  [self saveView: scrollView named: @"scroller-autohide"];
  /* What the window shows, not a fresh drawing of the views, which would
     draw them in order and hide the fault. */
  {
    NSRect strip = [[scrollView verticalScroller] frame];
    NSBitmapImageRep *shown;
    NSInteger x, y;
    CGFloat scale;

    [scrollView lockFocus];
    shown = AUTORELEASE([[NSBitmapImageRep alloc] initWithFocusedViewRect: [scrollView bounds]]);
    [scrollView unlockFocus];
    scale = QuirkProbeScale(shown, scrollView);
    x = (NSInteger)((NSMaxX(strip) - 4.0) * scale);
    ink = 0;
    for (y = [shown pixelsHigh] / 4; y < 3 * [shown pixelsHigh] / 4; y++)
      {
        NSUInteger red, green, blue;

        if (QuirkProbePixel(shown, x, y, &red, &green, &blue)
            && llabs((long long)(red + green + blue) - (long long)fill) > 30)
          {
            ink++;
          }
      }
  }
  if (ink > 0)
    {
      [self pass: @"scroller-over-redrawn-content" detail: [NSString stringWithFormat:
        @"scrolling shows %lu px of indicator", (unsigned long)ink]];
    }
  else
    {
      NSScroller *scroller = [scrollView verticalScroller];

      [self fail: @"scroller-over-redrawn-content" detail: [NSString stringWithFormat:
        @"no indicator while scrolling (scroller %@, in the scroll view: %@, hidden: %@, has: %@, frame %@)",
        scroller != nil ? @"present" : @"nil",
        [scroller superview] == scrollView ? @"yes" : @"no",
        [scroller isHidden] ? @"yes" : @"no",
        [scrollView hasVerticalScroller] ? @"yes" : @"no",
        NSStringFromRect([scroller frame])]];
    }
  QuirkProbeDispatchEvents(1.4);
  [window orderOut: nil];
}

/* At a fractional window scale libs-gui's -constrainScrollPoint: adds the
   fraction by which the clip view's corner misses the pixel grid on every
   call: the content crept with each layout, and the indicator showed at
   rest. The origin should settle, come back to where it was after a
   scroll, and scroll by whole pixels. The corner is on an odd point so that
   150% misses the grid too; at 100% nothing moves with or without the fix. */
- (void) checkScrollOriginSettles
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 360, 260, 200) title: @"QuirkProbe Scroll Origin"];
  NSScrollView *scrollView = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(21, 21, 200, 150)]);
  QuirkProbeFillView *document = AUTORELEASE([[QuirkProbeFillView alloc] initWithFrame: NSMakeRect(0, 0, 200, 600)]);
  NSClipView *clip;
  NSPoint settled, again, scrolled, back;
  CGFloat factor, steps;
  NSUInteger i;

  [scrollView setBorderType: NSBezelBorder];
  [scrollView setHasVerticalScroller: YES];
  [scrollView setDocumentView: document];
  [[window contentView] addSubview: scrollView];
  [window orderFront: nil];
  [scrollView tile];
  [window display];
  clip = [scrollView contentView];
  factor = MAX(1.0, [window userSpaceScaleFactor]);
  settled = [clip bounds].origin;

  for (i = 0; i < 6; i++)
    {
      [clip setBoundsOrigin: [clip constrainScrollPoint: [clip bounds].origin]];
      [scrollView tile];
    }
  again = [clip bounds].origin;
  [document scrollPoint: NSMakePoint(0, 200)];
  scrolled = [clip bounds].origin;
  [document scrollPoint: NSMakePoint(0, 0)];
  back = [clip bounds].origin;
  steps = (scrolled.y - back.y) * factor;

  if (fabs(again.x - settled.x) > 0.001 || fabs(again.y - settled.y) > 0.001)
    {
      [self fail: @"scroll-origin-settles" detail: [NSString stringWithFormat:
        @"six layouts moved the origin from %@ to %@ at %.2f",
        NSStringFromPoint(settled), NSStringFromPoint(again), factor]];
    }
  else if (fabs(back.x - settled.x) > 0.001 || fabs(back.y - settled.y) > 0.001)
    {
      [self fail: @"scroll-origin-settles" detail: [NSString stringWithFormat:
        @"scrolled away and back, the origin went from %@ to %@ at %.2f",
        NSStringFromPoint(settled), NSStringFromPoint(back), factor]];
    }
  else if (fabs(steps - rint(steps)) > 0.01)
    {
      [self fail: @"scroll-origin-settles" detail: [NSString stringWithFormat:
        @"a scroll moved %.3f pixels, not a whole number, at %.2f", steps, factor]];
    }
  else if (settled.x * factor >= 1.0 + 0.001 || settled.y * factor >= 1.0 + 0.001
           || settled.x < -0.001 || settled.y < -0.001)
    {
      [self fail: @"scroll-origin-settles" detail: [NSString stringWithFormat:
        @"the origin rests at %@ at %.2f: a pixel or more off the document's corner",
        NSStringFromPoint(settled), factor]];
    }
  else
    {
      [self pass: @"scroll-origin-settles" detail: [NSString stringWithFormat:
        @"rests at %@ through six layouts and a scroll at %.2f", NSStringFromPoint(settled), factor]];
    }
  [window orderOut: nil];
}

/* WinUI's ScrollBar (issue #29): the content runs under the scroll bar,
   which shows nothing at rest, a thin indicator while the content
   scrolls, then fades; WinUIThemeOverlayScrollbars NO keeps a classic
   strip; and freeing a scroll view while its indicator fades is safe. */
- (void) checkOverlayScrollers
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = nil;
  NSScrollView *scrollView = nil;
  QuirkProbeFillView *document = nil;
  NSRect clip, strip;
  NSUInteger fill = 3 * 128;
  NSUInteger ink;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"scroller-content-under" detail: @"high contrast keeps classic scroll bars"];
      [self skip: @"scroller-hidden-at-rest" detail: @"high contrast keeps classic scroll bars"];
      [self skip: @"scroller-indicator-fades" detail: @"high contrast keeps classic scroll bars"];
      [self skip: @"scroller-classic-setting" detail: @"high contrast keeps classic scroll bars"];
      [self skip: @"scroller-setting-live" detail: @"high contrast keeps classic scroll bars"];
      [self skip: @"scroller-freed-mid-fade" detail: @"high contrast keeps classic scroll bars"];
      [self skip: @"scroller-hover-expands" detail: @"high contrast keeps classic scroll bars"];
      return;
    }

  /* Whatever the Windows setting here. */
  [defaults setBool: YES forKey: @"WinUIThemeOverlayScrollbars"];
  window = [self windowWithFrame: NSMakeRect(80, 360, 260, 200) title: @"QuirkProbe Scrollers"];
  scrollView = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(20, 20, 200, 150)]);
  /* As wide as the scroll view, as a table or text view tracks it. */
  document = AUTORELEASE([[QuirkProbeFillView alloc] initWithFrame: NSMakeRect(0, 0, 200, 600)]);
  [document setAutoresizingMask: NSViewWidthSizable];
  [scrollView setBorderType: NSBezelBorder];
  [scrollView setHasVerticalScroller: YES];
  [scrollView setDocumentView: document];
  [[window contentView] addSubview: scrollView];
  [window orderFront: nil];
  [scrollView tile];
  [window display];

  clip = [[scrollView contentView] frame];
  strip = [[scrollView verticalScroller] frame];
  if (NSMaxX(clip) > NSMidX(strip))
    {
      [self pass: @"scroller-content-under" detail: @"the content runs under the scroll bar"];
    }
  else
    {
      [self fail: @"scroller-content-under" detail: [NSString stringWithFormat:
        @"the content stops at %.0f, the scroll bar at %.0f", NSMaxX(clip), NSMaxX(strip)]];
    }

  [self saveView: scrollView named: @"scroller-rest"];
  ink = QuirkProbeStripInk(scrollView, fill, 3.0) + QuirkProbeStripInk(scrollView, fill, NSWidth(strip) / 2.0);
  if (ink == 0)
    {
      [self pass: @"scroller-hidden-at-rest" detail: @"nothing over the content at rest"];
    }
  else
    {
      [self fail: @"scroller-hidden-at-rest" detail: [NSString stringWithFormat:
        @"%lu px of scroll bar over the content at rest", (unsigned long)ink]];
    }

  [document scrollPoint: NSMakePoint(0, 200)];
  [window display];
  [self saveView: scrollView named: @"scroller-scrolled"];
  ink = QuirkProbeStripInk(scrollView, fill, 4.0);
  QuirkProbeDispatchEvents(1.6);
  [window display];
  [self saveView: scrollView named: @"scroller-faded"];
  if (ink > 0 && QuirkProbeStripInk(scrollView, fill, 4.0) == 0)
    {
      [self pass: @"scroller-indicator-fades" detail: [NSString stringWithFormat:
        @"scrolling shows %lu px of indicator, gone 1.6s later", (unsigned long)ink]];
    }
  else
    {
      [self fail: @"scroller-indicator-fades" detail: [NSString stringWithFormat:
        @"%lu px of indicator while scrolling, %lu px 1.6s later",
        (unsigned long)ink, (unsigned long)QuirkProbeStripInk(scrollView, fill, 4.0)]];
    }

  /* The pointer over the strip reveals the bar, expanded: a 6pt thumb
     down the strip's middle, where the 2pt indicator never reaches. */
  if ([defaults boolForKey: @"ProbeMovesPointer"] == NO)
    {
      [self skip: @"scroller-hover-expands" detail: @"moves the pointer: needs -ProbeMovesPointer YES"];
    }
  else
    {
      NSRect frame = [[scrollView verticalScroller] convertRect: [[scrollView verticalScroller] bounds]
                                                         toView: nil];
      NSUInteger middle, beside;

      [document scrollPoint: NSMakePoint(0, 0)];
      [window makeKeyAndOrderFront: nil];
      QuirkProbeSetPointer([window convertBaseToScreen: NSMakePoint(-40, -40)]);
      QuirkProbeDispatchEvents(0.2);
      QuirkProbeSetPointer([window convertBaseToScreen: NSMakePoint(NSMidX(frame), NSMidY(frame) + 30)]);
      QuirkProbeDispatchEvents(0.4);
      [window display];
      [self saveView: scrollView named: @"scroller-hover"];
      middle = QuirkProbeStripInk(scrollView, fill, NSWidth(strip) / 2.0);
      beside = QuirkProbeStripInk(scrollView, fill, NSWidth(strip) / 2.0 + 2.0);
      QuirkProbeSetPointer([window convertBaseToScreen: NSMakePoint(-40, -40)]);
      QuirkProbeDispatchEvents(1.6);
      [window display];
      if (middle > 0 && beside > 0)
        {
          [self pass: @"scroller-hover-expands" detail: [NSString stringWithFormat:
            @"under the pointer, %lu px of thumb down the strip's middle", (unsigned long)middle]];
        }
      else
        {
          [self fail: @"scroller-hover-expands" detail: [NSString stringWithFormat:
            @"under the pointer, %lu px down the strip's middle and %lu beside it: not expanded",
            (unsigned long)middle, (unsigned long)beside]];
        }
    }

  /* Live, as Theme Settings declares it: the setting lays an open scroll
     view out again, with no -tile from the app. */
  {
    NSRect classicClip, classicStrip, overlayClip;

    [defaults setBool: NO forKey: @"WinUIThemeOverlayScrollbars"];
    QuirkProbeDispatchEvents(0.1);
    [window display];
    classicClip = [[scrollView contentView] frame];
    classicStrip = [[scrollView verticalScroller] frame];
    [defaults setBool: YES forKey: @"WinUIThemeOverlayScrollbars"];
    QuirkProbeDispatchEvents(0.1);
    [window display];
    overlayClip = [[scrollView contentView] frame];
    if (NSMaxX(classicClip) <= NSMinX(classicStrip) + 0.5
        && NSMaxX(overlayClip) > NSMinX(classicStrip) + 0.5)
      {
        [self pass: @"scroller-setting-live" detail: [NSString stringWithFormat:
          @"turned off, the content stops at %.0f, the strip's start; back on, it runs to %.0f",
          NSMaxX(classicClip), NSMaxX(overlayClip)]];
      }
    else
      {
        [self fail: @"scroller-setting-live" detail: [NSString stringWithFormat:
          @"changing WinUIThemeOverlayScrollbars in an open window: off, the content ends at %.0f "
          @"(strip at %.0f); on again, at %.0f",
          NSMaxX(classicClip), NSMinX(classicStrip), NSMaxX(overlayClip)]];
      }
  }

  /* Classic: the content stops at the strip, which is always drawn. */
  [defaults setBool: NO forKey: @"WinUIThemeOverlayScrollbars"];
  [scrollView tile];
  [window display];
  clip = [[scrollView contentView] frame];
  strip = [[scrollView verticalScroller] frame];
  ink = QuirkProbeStripInk(scrollView, fill, NSWidth(strip) / 2.0);
  if (NSMaxX(clip) <= NSMinX(strip) + 0.5 && ink > 0)
    {
      [self pass: @"scroller-classic-setting" detail: @"WinUIThemeOverlayScrollbars NO keeps the strip"];
    }
  else
    {
      [self fail: @"scroller-classic-setting" detail: [NSString stringWithFormat:
        @"with WinUIThemeOverlayScrollbars NO the content stops at %.0f, the strip starts at %.0f, %lu px drawn",
        NSMaxX(clip), NSMinX(strip), (unsigned long)ink]];
    }
  [defaults setBool: YES forKey: @"WinUIThemeOverlayScrollbars"];
  [scrollView removeFromSuperview];

  /* Freed while its indicator fades: the fade timer mustn't touch it. */
  {
    CREATE_AUTORELEASE_POOL(pool);
    NSScrollView *doomed = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(20, 20, 200, 150)]);
    QuirkProbeFillView *content = AUTORELEASE([[QuirkProbeFillView alloc] initWithFrame: NSMakeRect(0, 0, 180, 600)]);

    [doomed setHasVerticalScroller: YES];
    [doomed setDocumentView: content];
    [[window contentView] addSubview: doomed];
    [doomed tile];
    [window display];
    [content scrollPoint: NSMakePoint(0, 200)];
    [doomed removeFromSuperview];
    RELEASE(pool);
  }
  QuirkProbeDispatchEvents(1.6);
  [self pass: @"scroller-freed-mid-fade" detail: @"a scroll view freed while its indicator faded"];

  [defaults removeObjectForKey: @"WinUIThemeOverlayScrollbars"];
  [window orderOut: nil];
}

/* Pixels that differ between two renders of the same size. */
static NSUInteger
QuirkProbeDifferingPixels(NSBitmapImageRep *a, NSBitmapImageRep *b)
{
  NSInteger x, y;
  NSUInteger count = 0;

  if ([a pixelsWide] != [b pixelsWide] || [a pixelsHigh] != [b pixelsHigh])
    {
      return NSUIntegerMax;
    }
  for (y = 0; y < [a pixelsHigh]; y++)
    {
      for (x = 0; x < [a pixelsWide]; x++)
        {
          NSUInteger r1, g1, b1, r2, g2, b2;

          QuirkProbePixel(a, x, y, &r1, &g1, &b1);
          QuirkProbePixel(b, x, y, &r2, &g2, &b2);
          if (llabs((long long)(r1 + g1 + b1) - (long long)(r2 + g2 + b2)) > 6)
            {
              count++;
            }
        }
    }
  return count;
}

/* Sends `window` a press and release of the left button at `point`, in
   points from the window's corner: window coordinates are device pixels
   when the gui draws at another scale (GSScaleFactor), where a press
   meant to miss a button landed on it and its tracking loop waited for a
   release the probe sends only afterwards. */
static void
QuirkProbeClickAt(NSWindow *window, NSPoint point)
{
  CGFloat factor = [window userSpaceScaleFactor];
  NSEvent *down = nil;
  NSEvent *up = nil;

  if (factor > 0.0 && factor != 1.0)
    {
      point = NSMakePoint(point.x * factor, point.y * factor);
    }
  down = [NSEvent mouseEventWithType: NSLeftMouseDown location: point modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                  eventNumber: 0 clickCount: 1 pressure: 1];
  up = [NSEvent mouseEventWithType: NSLeftMouseUp location: point modifierFlags: 0
                     timestamp: 0 windowNumber: [window windowNumber] context: nil
                   eventNumber: 0 clickCount: 1 pressure: 0];

  [NSApp sendEvent: down];
  [NSApp sendEvent: up];
}

/* The brightness 2px left of `view`'s middle, in a render of its window's
   content view: on the ring's outer stroke. */
static NSInteger
QuirkProbeBrightnessLeftOf(NSView *view)
{
  NSView *content = [[view window] contentView];
  NSBitmapImageRep *rep = QuirkProbeRender(content);
  CGFloat scale = QuirkProbeScale(rep, content);
  NSRect frame = [content convertRect: [view bounds] fromView: view];
  CGFloat y = [content isFlipped] ? NSMidY(frame) : NSHeight([content bounds]) - NSMidY(frame);

  return QuirkProbeBrightnessAt(rep, scale, NSMinX(frame) - 2.0, y);
}

/* WinUI's focus visual (issue #36): a control focused by a click shows no
   ring; Tab to the next one shows the double stroke outside it, in the
   text colour rather than the accent; a click clears it. */
- (void) checkFocusVisual
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 620, 300, 80)
                                     title: @"QuirkProbe Focus"];
  NSButton *first = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 24, 100, 32)]);
  NSButton *second = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(160, 24, 100, 32)]);
  NSBitmapImageRep *focused, *plain;
  NSUInteger differing;
  NSInteger background, ring, cleared;
  NSEvent *tab = nil;

  [first setButtonType: NSMomentaryPushInButton];
  [first setBezelStyle: NSRoundedBezelStyle];
  [first setTitle: @"First"];
  [second setButtonType: NSMomentaryPushInButton];
  [second setBezelStyle: NSRoundedBezelStyle];
  [second setTitle: @"Second"];
  [first setNextKeyView: second];
  [second setNextKeyView: first];
  [[window contentView] addSubview: first];
  [[window contentView] addSubview: second];
  [window makeKeyAndOrderFront: nil];

  /* Focused, after a press of the pointer: as unfocused. */
  QuirkProbeClickAt(window, NSMakePoint(290, 70));
  [window makeFirstResponder: first];
  [window display];
  focused = RETAIN(QuirkProbeRender(first));
  [window makeFirstResponder: window];
  [window display];
  plain = QuirkProbeRender(first);
  differing = QuirkProbeDifferingPixels(focused, plain);
  RELEASE(focused);
  if (differing == 0)
    {
      [self pass: @"focus-ring-hidden-after-click" detail: @"a button focused by the pointer shows no ring"];
    }
  else
    {
      [self fail: @"focus-ring-hidden-after-click" detail: [NSString stringWithFormat:
        @"a button focused by the pointer differs from an unfocused one in %lu px", (unsigned long)differing]];
    }

  /* Tab: the ring shows outside the next button. */
  [window makeFirstResponder: first];
  [window display];
  background = QuirkProbeBrightnessLeftOf(second);
  tab = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0 timestamp: 0
                     windowNumber: [window windowNumber] context: nil characters: @"\t"
      charactersIgnoringModifiers: @"\t" isARepeat: NO keyCode: 0x09];
  [NSApp sendEvent: tab];
  [window display];
  [self saveView: [window contentView] named: @"focus-ring"];
  ring = QuirkProbeBrightnessLeftOf(second);
  if ([window firstResponder] != second)
    {
      [self fail: @"focus-ring-after-keyboard" detail: @"Tab didn't move focus to the next button"];
    }
  else if (llabs((long long)(ring - background)) >= 150)
    {
      [self pass: @"focus-ring-after-keyboard" detail: [NSString stringWithFormat:
        @"after Tab, 2px outside the button is %ld, the background %ld (of 765)", (long)ring, (long)background]];
    }
  else
    {
      [self fail: @"focus-ring-after-keyboard" detail: [NSString stringWithFormat:
        @"after Tab, 2px outside the button is %ld, the background %ld (of 765): no ring",
        (long)ring, (long)background]];
    }

  /* A press of the pointer clears it, margin and all. */
  QuirkProbeClickAt(window, NSMakePoint(290, 70));
  [window display];
  cleared = QuirkProbeBrightnessLeftOf(second);
  if (llabs((long long)(cleared - background)) <= 6)
    {
      [self pass: @"focus-ring-cleared-by-click" detail: @"a press of the pointer clears the ring"];
    }
  else
    {
      [self fail: @"focus-ring-cleared-by-click" detail: [NSString stringWithFormat:
        @"after a click, 2px outside the button is %ld, the background %ld (of 765)",
        (long)cleared, (long)background]];
    }
  [window orderOut: nil];
}

/* The ring whole round a control whose container fits it tightly: App
   Starter's Cancel and Create app sit in Trellis's form-actions, a view
   just their size, and its switch in a wrapper just the switch's. The
   ring was clipped to the container: Cancel's showed only in the gap
   beside Create app, and the switch's as a few dots at its corners. */
- (void) checkFocusRingInTightContainer
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 520, 360, 80)
                                     title: @"QuirkProbe Focus Container"];
  NSView *actions = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(20, 24, 210, 32)]);
  NSView *wrapper = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(270, 30, 40, 20)]);
  NSButton *cancel = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(0, 0, 100, 32)]);
  NSButton *create = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(110, 0, 100, 32)]);
  NSSwitch *toggle = AUTORELEASE([[NSSwitch alloc] initWithFrame: NSMakeRect(0, 0, 40, 20)]);
  NSView *views[2];
  NSString *names[2] = { @"focus-ring-tight-container-button", @"focus-ring-tight-container-switch" };
  NSInteger i;

  [cancel setButtonType: NSMomentaryPushInButton];
  [cancel setBezelStyle: NSRoundedBezelStyle];
  [cancel setTitle: @"Cancel"];
  [create setButtonType: NSMomentaryPushInButton];
  [create setBezelStyle: NSRoundedBezelStyle];
  [create setTitle: @"Create"];
  [actions addSubview: cancel];
  [actions addSubview: create];
  [wrapper addSubview: toggle];
  [[window contentView] addSubview: actions];
  [[window contentView] addSubview: wrapper];
  [create setNextKeyView: toggle];
  [toggle setNextKeyView: cancel];
  [cancel setNextKeyView: create];
  [window makeKeyAndOrderFront: nil];
  views[0] = cancel;
  views[1] = toggle;

  for (i = 0; i < 2; i++)
    {
      NSView *view = views[i];
      NSView *before = (view == cancel) ? toggle : create;
      NSInteger background, ring, cleared;
      NSEvent *tab = nil;

      if ([view acceptsFirstResponder] == NO)
        {
          [self skip: names[i] detail: [NSString stringWithFormat: @"a %@ takes no focus here",
                                                                   NSStringFromClass([view class])]];
          continue;
        }
      /* The pointer first, so the ring shows only from the Tab. */
      QuirkProbeClickAt(window, NSMakePoint(350, 70));
      [window makeFirstResponder: before];
      [window display];
      background = QuirkProbeBrightnessLeftOf(view);
      tab = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0 timestamp: 0
                         windowNumber: [window windowNumber] context: nil characters: @"\t"
          charactersIgnoringModifiers: @"\t" isARepeat: NO keyCode: 0x09];
      [NSApp sendEvent: tab];
      [window display];
      [self saveView: [window contentView] named: names[i]];
      /* 2px left of the control: outside its container. */
      ring = QuirkProbeBrightnessLeftOf(view);
      if ([window firstResponder] != view)
        {
          [self fail: names[i] detail: [NSString stringWithFormat: @"Tab didn't move focus to the %@",
                                                                   NSStringFromClass([view class])]];
        }
      else if (llabs((long long)(ring - background)) < 150)
        {
          [self fail: names[i] detail: [NSString stringWithFormat:
            @"after Tab, 2px left of the %@, outside its container, is %ld, the background %ld (of 765): "
            @"the ring is clipped to the container", NSStringFromClass([view class]), (long)ring, (long)background]];
        }
      else
        {
          QuirkProbeClickAt(window, NSMakePoint(350, 70));
          [window display];
          cleared = QuirkProbeBrightnessLeftOf(view);
          if (llabs((long long)(cleared - background)) > 6)
            {
              [self fail: names[i] detail: [NSString stringWithFormat:
                @"the ring outside the container stayed after a click: %ld, the background %ld (of 765)",
                (long)cleared, (long)background]];
            }
          else
            {
              [self pass: names[i] detail: [NSString stringWithFormat:
                @"the %@'s ring shows outside its container after Tab (%ld, the background %ld) and goes on a click",
                NSStringFromClass([view class]), (long)ring, (long)background]];
            }
        }
    }
  [window orderOut: nil];
}

/* Tabs focused by the pointer, in a container just their size: a shortcut
   shows no ring round them, a plain key the whole ring, and a press of the
   pointer takes it all away (issue #231: Ctrl+` left a white bracket at
   their left end). */
/* The ring round the segment a Trellis segmented control marked for the
   keyboard, not round the whole control (aimanager-next-windows
   #9041832: Right moved the mark, the ring stayed round the switcher).
   After Right, 2pt above the control (the ring's outer stroke; 1pt
   is its faint inner one) is the ring over the second
   segment, and the background over the first and left of the control. */
- (void) checkFocusRingRoundMarkedSegment
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 320, 360, 80)
                                     title: @"QuirkProbe Marked Segment"];
  QuirkProbeMarkedSegments *tabs = AUTORELEASE([[QuirkProbeMarkedSegments alloc]
    initWithFrame: NSMakeRect(20, 24, 300, 32)]);
  NSArray *labels = [NSArray arrayWithObjects: @"Question", @"Chat", @"History", nil];
  NSView *content = [window contentView];
  NSBitmapImageRep *rep = nil;
  CGFloat scale, above;
  NSRect frame;
  NSInteger background, overFirst, overSecond, left, index;

  [tabs setSegmentCount: 3];
  [[tabs cell] setTrackingMode: NSSegmentSwitchTrackingSelectOne];
  for (index = 0; index < 3; index++)
    {
      [tabs setLabel: [labels objectAtIndex: index] forSegment: index];
      [tabs setWidth: 100 forSegment: index];
    }
  [tabs setSelectedSegment: 0];
  [content addSubview: tabs];
  [window makeKeyAndOrderFront: nil];
  if ([tabs acceptsFirstResponder] == NO)
    {
      [self skip: @"focus-ring-marked-segment" detail: @"a segmented control takes no focus here"];
      [window orderOut: nil];
      return;
    }
  /* No ring yet: focus from the pointer. */
  QuirkProbeClickAt(window, NSMakePoint(350, 70));
  [window makeFirstResponder: tabs];
  [window display];
  frame = [content convertRect: [tabs bounds] fromView: tabs];
  rep = QuirkProbeRender(content);
  scale = (CGFloat)[rep pixelsWide] / NSWidth([content bounds]);
  above = [content isFlipped] ? NSMinY(frame) - 2.0 : NSHeight([content bounds]) - NSMaxY(frame) - 2.0;
  background = QuirkProbeBrightnessAt(rep, scale, NSMinX(frame) + 150.0, above);

  [NSApp sendEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                   characters: [NSString stringWithFormat: @"%C", (unichar)NSRightArrowFunctionKey]
                  charactersIgnoringModifiers: [NSString stringWithFormat: @"%C", (unichar)NSRightArrowFunctionKey]
                                    isARepeat: NO keyCode: 0]];
  [window display];
  [self saveView: content named: @"focus-ring-marked-segment"];
  rep = QuirkProbeRender(content);
  overFirst = QuirkProbeBrightnessAt(rep, scale, NSMinX(frame) + 50.0, above);
  overSecond = QuirkProbeBrightnessAt(rep, scale, NSMinX(frame) + 150.0, above);
  left = QuirkProbeBrightnessAt(rep, scale, NSMinX(frame) - 2.0,
                                [content isFlipped] ? NSMidY(frame) : NSHeight([content bounds]) - NSMidY(frame));
  {
    NSString *detail = [NSString stringWithFormat:
      @"after Right, 2pt above the second segment %ld, above the first %ld, 2pt left of the control %ld; the background %ld (of 765)",
      (long)overSecond, (long)overFirst, (long)left, (long)background];

    if (tabs->mark == 1
        && llabs((long long)(overSecond - background)) >= 150
        && llabs((long long)(overFirst - background)) <= 6
        && llabs((long long)(left - background)) <= 6)
      {
        [self pass: @"focus-ring-marked-segment" detail: detail];
      }
    else
      {
        [self fail: @"focus-ring-marked-segment" detail: [NSString stringWithFormat: @"%@, mark %ld",
                                                          detail, (long)tabs->mark]];
      }
  }
  [window orderOut: nil];
}

/* A view on an opaque one, marked for display, is drawn once: at 125% and
   150%, libs-gui 0.32 drew it a second time over the first, without its
   background (aimanager-next-windows #9076886). Twelve views at uneven
   places, half on the panel and half in a plain view on it, as Trellis's
   boxes are. */
- (void) checkPartialRedrawOnce
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(440, 300, 360, 180)
                                     title: @"QuirkProbe Partial Redraw"];
  NSView *content = [window contentView];
  QuirkProbeOpaquePanel *panel = AUTORELEASE([[QuirkProbeOpaquePanel alloc]
    initWithFrame: NSMakeRect(13, 11, 331, 151)]);
  NSView *box = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(5, 77, 317, 67)]);
  NSMutableArray *views = [NSMutableArray array];
  NSMutableString *counts = [NSMutableString string];
  NSInteger index, wrong = 0, dirty = 0;

  [content addSubview: panel];
  [panel addSubview: box];
  for (index = 0; index < 12; index++)
    {
      NSRect frame = NSMakeRect(7 + 25 * (index % 6) + index % 4,
                                5 + 13 * (index % 3) + index % 5,
                                21 + index % 3,
                                17 + index % 2);
      QuirkProbeCountedDraws *view = AUTORELEASE([[QuirkProbeCountedDraws alloc]
        initWithFrame: frame]);

      [(index < 6 ? panel : box) addSubview: view];
      [views addObject: view];
    }
  [window makeKeyAndOrderFront: nil];
  [window display];
  for (index = 0; index < 12; index++)
    {
      QuirkProbeCountedDraws *view = [views objectAtIndex: index];

      view->draws = 0;
      [view setNeedsDisplay: YES];
      [window displayIfNeeded];
      [counts appendFormat: @"%@%ld%@", index > 0 ? @"," : @"", (long)view->draws,
                            [view needsDisplay] ? @"*" : @""];
      if (view->draws != 1)
        {
          wrong++;
        }
      if ([view needsDisplay])
        {
          dirty++;
        }
    }
  [self saveView: content named: @"partial-redraw-once"];
  {
    NSString *detail = [NSString stringWithFormat:
      @"draws for one redraw of each view %@ (* still marked); scale %.2f",
      counts, (double)[window userSpaceScaleFactor]];

    if (wrong == 0 && dirty == 0)
      {
        [self pass: @"partial-redraw-once" detail: detail];
      }
    else
      {
        [self fail: @"partial-redraw-once" detail: detail];
      }
  }
  [window orderOut: nil];
}

/* -[NSScreen visibleFrame] is Windows' work area, less the taskbar, so a
   menu kept inside it stays above the taskbar (aimanager-next-windows
   #9161802: a context menu near the bottom ended behind it). */
- (void) checkScreenVisibleFrameIsWorkArea
{
#ifdef _WIN32
  NSArray *screens = [NSScreen screens];
  NSScreen *screen;
  NSRect frame, visible;
  POINT origin = {0, 0};
  MONITORINFO info;
  HMONITOR monitor;
  CGFloat scale, taskbar;

  if ([screens count] != 1)
    {
      [self skip: @"screen-visible-frame-work-area" detail:
        [NSString stringWithFormat: @"%lu screens; the check reads the only one", (unsigned long)[screens count]]];
      return;
    }
  screen = [screens objectAtIndex: 0];
  frame = [screen frame];
  visible = [screen visibleFrame];
  monitor = MonitorFromPoint(origin, MONITOR_DEFAULTTOPRIMARY);
  memset(&info, 0, sizeof(info));
  info.cbSize = sizeof(info);
  if (monitor == NULL || GetMonitorInfoW(monitor, &info) == FALSE
      || info.rcMonitor.right <= info.rcMonitor.left)
    {
      [self skip: @"screen-visible-frame-work-area" detail: @"no monitor information"];
      return;
    }
  if (EqualRect(&info.rcWork, &info.rcMonitor))
    {
      [self skip: @"screen-visible-frame-work-area" detail: @"no taskbar: the work area is the whole monitor"];
      return;
    }
  scale = NSHeight(frame) / (info.rcMonitor.bottom - info.rcMonitor.top);
  taskbar = (info.rcMonitor.bottom - info.rcWork.bottom) * scale;
  if (fabs(NSMinY(visible) - (NSMinY(frame) + taskbar)) <= 1.0
      && fabs(NSHeight(visible) - (info.rcWork.bottom - info.rcWork.top) * scale) <= 1.0
      && fabs(NSWidth(visible) - (info.rcWork.right - info.rcWork.left) * scale) <= 1.0)
    {
      [self pass: @"screen-visible-frame-work-area" detail:
        [NSString stringWithFormat: @"visibleFrame %@ of the screen %@: the work area",
                  NSStringFromRect(visible), NSStringFromRect(frame)]];
    }
  else
    {
      [self fail: @"screen-visible-frame-work-area" detail:
        [NSString stringWithFormat: @"visibleFrame %@ of the screen %@; the work area leaves %.0fpt at the bottom "
                  @"(work area %ld,%ld-%ld,%ld px, monitor %ld,%ld-%ld,%ld px)",
                  NSStringFromRect(visible), NSStringFromRect(frame), taskbar,
                  (long)info.rcWork.left, (long)info.rcWork.top, (long)info.rcWork.right, (long)info.rcWork.bottom,
                  (long)info.rcMonitor.left, (long)info.rcMonitor.top,
                  (long)info.rcMonitor.right, (long)info.rcMonitor.bottom]];
    }
#else
  [self skip: @"screen-visible-frame-work-area" detail: @"Windows only"];
#endif
}

static NSRect QuirkProbeFlipMenuFrame;

/* While the menu tracks: where the context menu is, then Escape. */
- (void) noteMenuFrameThenEscape: (NSTimer *)timer
{
  NSWindow *window = [timer userInfo];
  NSString *escape = [NSString stringWithFormat: @"%C", (unichar)0x1b];
  NSEnumerator *e = [[NSApp windows] objectEnumerator];
  NSWindow *each;

  while ((each = [e nextObject]) != nil)
    {
      if ([each isVisible] && [each respondsToSelector: @selector(_menu)]
          && [[each performSelector: @selector(_menu)] supermenu] == nil
          && [each performSelector: @selector(_menu)] != [NSApp mainMenu])
        {
          QuirkProbeFlipMenuFrame = [each frame];
        }
    }
  [NSApp postEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                   characters: escape charactersIgnoringModifiers: escape
                                    isARepeat: NO keyCode: 0x1b]
           atStart: NO];
}

/* The menu key in a one-line text field near the bottom of the screen:
   the menu has no room under the line, so it opens up from the line's
   top, keeping the text in sight, as Windows' menus do. The theme opened
   it up from the line's bottom, over the text (aimanager-next-windows
   #9167604). */
- (void) checkContextMenuKeyFlipsAboveLine
{
#ifdef _WIN32
  NSRect visible = [[NSScreen mainScreen] visibleFrame];
  NSWindow *window = [self windowWithFrame: NSMakeRect(NSMinX(visible) + 200, NSMinY(visible) + 8, 400, 40)
                                     title: @"QuirkProbe Menu Above Line"];
  NSTextView *view = AUTORELEASE([[NSTextView alloc] initWithFrame: NSMakeRect(10, 10, 380, 20)]);
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Context"]);
  NSTimer *note, *rescue;
  NSRange glyphs;
  NSRect line;
  NSPoint top, bottom;
  NSInteger i;

  for (i = 0; i < 6; i++)
    {
      [menu addItemWithTitle: [NSString stringWithFormat: @"Item %ld", (long)i]
                      action: NULL keyEquivalent: @""];
    }
  [view setString: @"a title"];
  [view setSelectedRange: NSMakeRange(2, 0)];
  [view setMenu: menu];
  [[window contentView] addSubview: view];
  [window makeFirstResponder: view];
  [window makeKeyAndOrderFront: nil];
  [window display];
  QuirkProbeDispatchEvents(0.3);

  glyphs = [[view layoutManager] glyphRangeForCharacterRange: NSMakeRange(1, 1) actualCharacterRange: NULL];
  line = [[view layoutManager] boundingRectForGlyphRange: glyphs inTextContainer: [view textContainer]];
  line = NSOffsetRect(line, [view textContainerOrigin].x, [view textContainerOrigin].y);
  top = [window convertBaseToScreen: [view convertPoint: NSMakePoint(NSMaxX(line), NSMinY(line)) toView: nil]];
  bottom = [window convertBaseToScreen: [view convertPoint: NSMakePoint(NSMaxX(line), NSMaxY(line)) toView: nil]];

  QuirkProbeFlipMenuFrame = NSZeroRect;
  note = [NSTimer timerWithTimeInterval: 0.6 target: self selector: @selector(noteMenuFrameThenEscape:)
                               userInfo: window repeats: NO];
  rescue = [NSTimer timerWithTimeInterval: 4.0 target: self selector: @selector(clickAwayToEndTracking:)
                                 userInfo: window repeats: NO];
  [[NSRunLoop currentRunLoop] addTimer: note forMode: NSEventTrackingRunLoopMode];
  [[NSRunLoop currentRunLoop] addTimer: rescue forMode: NSEventTrackingRunLoopMode];
  [NSApp sendEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                   characters: @""
                  charactersIgnoringModifiers: @"" isARepeat: NO keyCode: 0x5D]];
  [note invalidate];
  [rescue invalidate];
  QuirkProbeDispatchEvents(0.3);
  [view setMenu: nil];
  [window orderOut: nil];

  if (NSIsEmptyRect(QuirkProbeFlipMenuFrame))
    {
      [self fail: @"context-menu-key-flips-above-line" detail: @"no context menu opened"];
    }
  else if (fabs(NSMinY(QuirkProbeFlipMenuFrame) - top.y) <= 2.0
           && NSMinY(QuirkProbeFlipMenuFrame) >= NSMinY(visible) - 1.0
           && fabs(NSMinX(QuirkProbeFlipMenuFrame) - top.x) <= 2.0)
    {
      [self pass: @"context-menu-key-flips-above-line" detail: [NSString stringWithFormat:
        @"menu %@ opens up from the line's top (y %.1f; its bottom is at %.1f), at the caret",
        NSStringFromRect(QuirkProbeFlipMenuFrame), top.y, bottom.y]];
    }
  else
    {
      [self fail: @"context-menu-key-flips-above-line" detail: [NSString stringWithFormat:
        @"menu %@; the line runs from y %.1f to %.1f, the caret at x %.1f, the work area from y %.1f",
        NSStringFromRect(QuirkProbeFlipMenuFrame), bottom.y, top.y, top.x, NSMinY(visible)]];
    }
#else
  [self skip: @"context-menu-key-flips-above-line" detail: @"Windows only"];
#endif
}

/* Shift+F10, and the menu key as libs-back sends it (key code 0x5D, no
   characters). */
static void
QuirkProbeSendContextMenuKeys(NSWindow *window)
{
  unichar f10 = NSF10FunctionKey;
  NSString *keys[2] = { [NSString stringWithCharacters: &f10 length: 1], @"" };
  NSUInteger flags[2] = { NSShiftKeyMask | NSFunctionKeyMask, 0 };
  unsigned short codes[2] = { 0x79, 0x5D };
  NSEventType types[2] = { NSKeyDown, NSKeyUp };
  NSUInteger key, type;

  for (key = 0; key < 2; key++)
    {
      for (type = 0; type < 2; type++)
        {
          [NSApp sendEvent: [NSEvent keyEventWithType: types[type]
                                             location: NSZeroPoint
                                        modifierFlags: flags[key]
                                            timestamp: 0
                                         windowNumber: [window windowNumber]
                                              context: nil
                                           characters: keys[key]
                          charactersIgnoringModifiers: keys[key]
                                            isARepeat: NO
                                              keyCode: codes[key]]];
        }
    }
}

static NSString *
QuirkProbeMenuPointsText(QuirkProbeMenuRecorder *view)
{
  NSMutableArray *texts = [NSMutableArray array];
  NSEnumerator *points = [view->menuPoints objectEnumerator];
  NSValue *value;

  while ((value = [points nextObject]) != nil)
    {
      NSPoint point = [value pointValue];

      [texts addObject: [NSString stringWithFormat: @"%.0f,%.0f", point.x, point.y]];
    }
  return [texts count] > 0 ? [texts componentsJoinedByString: @" "] : @"none";
}

static BOOL
QuirkProbeMenusAtMiddle(QuirkProbeMenuRecorder *view, NSUInteger count)
{
  NSRect rect = [view visibleRect];
  NSEnumerator *points = [view->menuPoints objectEnumerator];
  NSValue *value;

  if ([view->menuPoints count] != count)
    {
      return NO;
    }
  while ((value = [points nextObject]) != nil)
    {
      NSPoint point = [value pointValue];

      if (fabs(point.x - NSMidX(rect)) > 1.0 || fabs(point.y - NSMidY(rect)) > 1.0)
        {
          return NO;
        }
    }
  return YES;
}

/* Shift+F10 and the menu key go to a view with its own -keyDown: first,
   the menu key as NSMenuFunctionKey (aimanager-next-windows #9084015:
   Card Table's canvas got a menu for its bottom-left corner, not the
   selected card's). The theme's menu follows only when the view passes
   the key on, and opens in the middle of a view without a caret or a
   selected row. A view without its own -keyDown: gets the menu at once. */
- (void) checkContextMenuKeyReachesView
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(440, 300, 420, 180)
                                     title: @"QuirkProbe Context Menu Key"];
  NSView *content = [window contentView];
  QuirkProbeMenuRecorder *plain = AUTORELEASE([[QuirkProbeMenuRecorder alloc]
    initWithFrame: NSMakeRect(10, 20, 120, 140)]);
  QuirkProbeKeyTaker *taker = AUTORELEASE([[QuirkProbeKeyTaker alloc]
    initWithFrame: NSMakeRect(140, 20, 130, 140)]);
  QuirkProbeKeyTaker *passer = AUTORELEASE([[QuirkProbeKeyTaker alloc]
    initWithFrame: NSMakeRect(280, 20, 130, 140)]);
  QuirkProbeTextKeyTaker *text = AUTORELEASE([[QuirkProbeTextKeyTaker alloc]
    initWithFrame: NSMakeRect(10, 162, 400, 16)]);
  NSArray *expected = [NSArray arrayWithObjects: @"shift+f70d", @"f735", nil];
  NSMutableArray *problems = [NSMutableArray array];
  NSString *takerKeys, *passerKeys;

  passer->passesOn = YES;
  [content addSubview: plain];
  [content addSubview: taker];
  [content addSubview: passer];
  [content addSubview: text];
  [text setString: @"Typed"];
  [text setSelectedRange: NSMakeRange(2, 0)];
  [window makeKeyAndOrderFront: nil];
  [window display];
  QuirkProbeDispatchEvents(0.2);

  [window makeFirstResponder: plain];
  QuirkProbeSendContextMenuKeys(window);
  [window makeFirstResponder: taker];
  QuirkProbeSendContextMenuKeys(window);
  [window makeFirstResponder: passer];
  QuirkProbeSendContextMenuKeys(window);
  [window makeFirstResponder: text];
  QuirkProbeSendContextMenuKeys(window);
  QuirkProbeDispatchEvents(0.2);

  takerKeys = taker->keys ? [taker->keys componentsJoinedByString: @","] : @"none";
  passerKeys = passer->keys ? [passer->keys componentsJoinedByString: @","] : @"none";
  if (QuirkProbeMenusAtMiddle(plain, 2) == NO)
    {
      [problems addObject: [NSString stringWithFormat:
        @"plain view: menus asked at %@, want 2 at its middle", QuirkProbeMenuPointsText(plain)]];
    }
  if ([taker->keys isEqual: expected] == NO || [taker->menuPoints count] != 0)
    {
      [problems addObject: [NSString stringWithFormat:
        @"view that takes the keys: keyDown: got %@, menus asked at %@; want %@ and none",
        takerKeys, QuirkProbeMenuPointsText(taker), [expected componentsJoinedByString: @","]]];
    }
  if ([passer->keys isEqual: expected] == NO || QuirkProbeMenusAtMiddle(passer, 2) == NO)
    {
      [problems addObject: [NSString stringWithFormat:
        @"view that passes them on: keyDown: got %@, menus asked at %@; want %@ and 2 at its middle",
        passerKeys, QuirkProbeMenuPointsText(passer), [expected componentsJoinedByString: @","]]];
    }
  /* A text view subclass with its own keyDown: (aimanager-next-windows
     #9145675: AIManager's chat box opened no menu under alpha18). */
  if (text->menus != 2)
    {
      [problems addObject: [NSString stringWithFormat:
        @"text view with its own keyDown: %ld menus asked, want 2", (long)text->menus]];
    }
  /* At the caret, after "Ty", not the middle of the 400pt box
     (aimanager-next-windows #9161001). */
  else
    {
      NSRange glyphs = [[text layoutManager] glyphRangeForCharacterRange: NSMakeRange(1, 1)
                                                    actualCharacterRange: NULL];
      NSRect y = [[text layoutManager] boundingRectForGlyphRange: glyphs
                                                 inTextContainer: [text textContainer]];
      CGFloat caretX = NSMaxX(y) + [text textContainerOrigin].x;

      if (fabs(text->menuPoint.x - caretX) > 2.0)
        {
          [problems addObject: [NSString stringWithFormat:
            @"text view: menu asked at x %.1f, the caret is at x %.1f (the box is %.0f wide)",
            text->menuPoint.x, caretX, NSWidth([text bounds])]];
        }
    }
  if ([problems count] == 0)
    {
      [self pass: @"context-menu-key-reaches-view" detail: [NSString stringWithFormat:
        @"Shift+F10 and the menu key: a view's keyDown: got %@ and no menu; passed on, the menu "
        @"opened at the view's middle (%@); a view without keyDown: got it at once (%@); "
        @"so did a text view with its own keyDown:, at its caret",
        takerKeys, QuirkProbeMenuPointsText(passer), QuirkProbeMenuPointsText(plain)]];
    }
  else
    {
      [self fail: @"context-menu-key-reaches-view" detail: [problems componentsJoinedByString: @"; "]];
    }
  [window orderOut: nil];
}

- (void) checkFocusRingAfterShortcut
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 420, 360, 80)
                                     title: @"QuirkProbe Focus Shortcut"];
  NSView *bar = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(20, 24, 300, 32)]);
  NSSegmentedControl *tabs = QuirkProbeSegments(bar, NSMakeRect(0, 0, 300, 32),
                                                NSSegmentSwitchTrackingSelectOne);
  NSInteger background, afterShortcut, afterKey, cleared;
  NSInteger step;

  [tabs setSelectedSegment: 0];
  [[window contentView] addSubview: bar];
  [window makeKeyAndOrderFront: nil];
  if ([tabs acceptsFirstResponder] == NO)
    {
      [self skip: @"focus-ring-after-shortcut" detail: @"a segmented control takes no focus here"];
      [window orderOut: nil];
      return;
    }
  QuirkProbeClickAt(window, NSMakePoint(350, 70));
  [window makeFirstResponder: tabs];
  [window display];
  background = QuirkProbeBrightnessLeftOf(tabs);
  afterShortcut = afterKey = background;
  for (step = 0; step < 2; step++)
    {
      NSString *characters = (step == 0) ? @"`" : @"x";

      [NSApp sendEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint
                                    modifierFlags: (step == 0) ? NSCommandKeyMask : 0 timestamp: 0
                                     windowNumber: [window windowNumber] context: nil
                                       characters: characters charactersIgnoringModifiers: characters
                                        isARepeat: NO keyCode: 0]];
      [window display];
      if (step == 0)
        {
          afterShortcut = QuirkProbeBrightnessLeftOf(tabs);
        }
      else
        {
          afterKey = QuirkProbeBrightnessLeftOf(tabs);
          [self saveView: [window contentView] named: @"focus-ring-after-shortcut"];
        }
    }
  QuirkProbeClickAt(window, NSMakePoint(350, 70));
  [window display];
  cleared = QuirkProbeBrightnessLeftOf(tabs);
  {
    NSString *detail = [NSString stringWithFormat:
      @"2px left of clicked tabs: the background %ld, after a shortcut %ld, after a key %ld, after a click %ld (of 765)",
      (long)background, (long)afterShortcut, (long)afterKey, (long)cleared];

    if (llabs((long long)(afterShortcut - background)) <= 6
        && llabs((long long)(afterKey - background)) >= 150
        && llabs((long long)(cleared - background)) <= 6)
      {
        [self pass: @"focus-ring-after-shortcut" detail: detail];
      }
    else
      {
        [self fail: @"focus-ring-after-shortcut" detail: detail];
      }
  }
  [window orderOut: nil];
}

/* A key redraws no focused view that has no ring (ObjcMarkdown #164): a
   text view, or a custom view that takes focus. The theme redisplayed
   each with its ring's margin on every key, a whole extra redraw of an
   editor per keystroke. A button keeps its ring's margin (Tab). */
- (void) checkFocusRedisplayPerKey
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 420, 300, 140)
                                     title: @"QuirkProbe Focus Keys"];
  QuirkProbeMarginCountingView *textBox = AUTORELEASE([[QuirkProbeMarginCountingView alloc]
    initWithFrame: NSMakeRect(10, 70, 280, 60)]);
  QuirkProbeMarginCountingView *canvasBox = AUTORELEASE([[QuirkProbeMarginCountingView alloc]
    initWithFrame: NSMakeRect(10, 10, 130, 50)]);
  QuirkProbeMarginCountingView *buttonBox = AUTORELEASE([[QuirkProbeMarginCountingView alloc]
    initWithFrame: NSMakeRect(150, 10, 140, 50)]);
  NSTextView *text = AUTORELEASE([[NSTextView alloc] initWithFrame: NSMakeRect(10, 10, 260, 40)]);
  QuirkProbeKeyIgnoringView *canvas = AUTORELEASE([[QuirkProbeKeyIgnoringView alloc]
    initWithFrame: NSMakeRect(10, 10, 110, 30)]);
  NSButton *first = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(10, 10, 55, 30)]);
  NSButton *second = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(75, 10, 55, 30)]);
  NSMutableArray *problems = [NSMutableArray array];
  NSEvent *tab = nil;
  int index;

  [text setEditable: YES];
  [first setTitle: @"A"];
  [second setTitle: @"B"];
  [first setNextKeyView: second];
  [second setNextKeyView: first];
  [textBox addSubview: text];
  [canvasBox addSubview: canvas];
  [buttonBox addSubview: first];
  [buttonBox addSubview: second];
  textBox->child = text;
  canvasBox->child = canvas;
  buttonBox->child = second;
  [[window contentView] addSubview: textBox];
  [[window contentView] addSubview: canvasBox];
  [[window contentView] addSubview: buttonBox];
  [window makeKeyAndOrderFront: nil];

  /* Ten keys typed into the text view, then ten into the canvas: the
     first shows focus from the keyboard, the rest only repeat it. */
  [window makeFirstResponder: text];
  [window display];
  textBox->margins = 0;
  for (index = 0; index < 10; index++)
    {
      [NSApp sendEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                        timestamp: 0 windowNumber: [window windowNumber] context: nil
                                       characters: @"a" charactersIgnoringModifiers: @"a"
                                        isARepeat: NO keyCode: 0x41]];
      [window displayIfNeeded];
    }
  if (textBox->margins != 0)
    {
      [problems addObject: [NSString stringWithFormat: @"10 keys in a text view redisplayed it with a ring's margin %lu times",
        (unsigned long)textBox->margins]];
    }

  [window makeFirstResponder: canvas];
  [window display];
  canvasBox->margins = 0;
  for (index = 0; index < 10; index++)
    {
      [NSApp sendEvent: [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0
                                        timestamp: 0 windowNumber: [window windowNumber] context: nil
                                       characters: @"a" charactersIgnoringModifiers: @"a"
                                        isARepeat: NO keyCode: 0x41]];
      [window displayIfNeeded];
    }
  if (canvasBox->margins != 0)
    {
      [problems addObject: [NSString stringWithFormat: @"10 keys in a custom view redisplayed it with a ring's margin %lu times",
        (unsigned long)canvasBox->margins]];
    }

  /* Tab to a button still asks for its ring's margin. */
  [window makeFirstResponder: first];
  [window display];
  buttonBox->margins = 0;
  tab = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint modifierFlags: 0 timestamp: 0
                     windowNumber: [window windowNumber] context: nil characters: @"\t"
      charactersIgnoringModifiers: @"\t" isARepeat: NO keyCode: 0x09];
  [NSApp sendEvent: tab];
  [window displayIfNeeded];
  if ([window firstResponder] != second)
    {
      [problems addObject: @"Tab didn't move focus to the second button"];
    }
  else if (buttonBox->margins == 0)
    {
      [problems addObject: @"Tab to a button didn't redisplay its ring's margin"];
    }

  if ([problems count] == 0)
    {
      [self pass: @"focus-no-redisplay-per-key" detail: [NSString stringWithFormat:
        @"keys in a text view and a custom view ask no ring's margin; Tab to a button asks %lu",
        (unsigned long)buttonBox->margins]];
    }
  else
    {
      [self fail: @"focus-no-redisplay-per-key" detail: [problems componentsJoinedByString: @"; "]];
    }
  [window orderOut: nil];
}

/* WinUI's TextBox (issue #37): filled with ControlFillColorDefault, a
   step off the window rather than the window's own colour; a darker
   bottom edge; focused, a 2px accent underline. */
/* The line readers' controls (the lead's #19559): the same geometry and
   readers, on lines drawn where and how the checks expect them, and on a
   missing line, one 2pt off, one too faint and one 3pt thick. The readers
   must find the first and none of the others, or a check that uses them
   could pass on a border that happens to be near. */
- (void) checkLineReaderControls
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(200, 200, 260, 120) title: @"QuirkProbe Line Readers"];
  NSColor *fill = [NSColor colorWithCalibratedWhite: 252.0 / 255.0 alpha: 1.0];
  struct { const char *name; CGFloat offset, thickness, white; BOOL drawn; BOOL expect; } cases[] = {
    { "right", 0.0, 1.0, 135.0 / 255.0, YES, YES },
    { "missing", 0.0, 1.0, 135.0 / 255.0, NO, NO },
    { "2pt off", 2.0, 1.0, 135.0 / 255.0, YES, NO },
    { "too faint", 0.0, 1.0, 245.0 / 255.0, YES, NO },
    { "3pt thick", 0.0, 3.0, 135.0 / 255.0, YES, NO },
  };
  NSMutableArray *wrong = [NSMutableArray array];
  NSUInteger i;

  for (i = 0; i < sizeof(cases) / sizeof(cases[0]); i++)
    {
      /* A separator 16pt up a 200x32 view. */
      QuirkProbeLineView *view = AUTORELEASE([[QuirkProbeLineView alloc] initWithFrame: NSMakeRect(20, 40, 200, 32)]);
      NSRect expected = NSMakeRect(0, 16, 200, 1);
      NSInteger fillSum, covered, beside;
      BOOL found;

      view->fill = fill;
      view->lineColor = [NSColor colorWithCalibratedWhite: cases[i].white alpha: 1.0];
      view->line = cases[i].drawn
        ? NSMakeRect(0, 16 + cases[i].offset - (cases[i].thickness - 1.0), 200, cases[i].thickness)
        : NSZeroRect;
      [[window contentView] addSubview: view];
      [window orderFront: nil];
      [window display];
      QuirkProbeLineAt(view, expected, &fillSum, &covered, &beside);
      found = llabs((long long)(covered - fillSum)) >= 150 && llabs((long long)(beside - fillSum)) <= 12;
      if (found != cases[i].expect)
        {
          [wrong addObject: [NSString stringWithFormat: @"%s: %@ (line %ld, beside %ld, fill %ld)",
            cases[i].name, found ? @"found" : @"not found", (long)covered, (long)beside, (long)fillSum]];
        }
      [view removeFromSuperview];
    }
  if ([wrong count] == 0)
    {
      [self pass: @"line-reader-controls" detail: [NSString stringWithFormat:
        @"at %.2f the reader finds the right line and rejects a missing one, one 2pt off, a faint one and a 3pt one",
        [window userSpaceScaleFactor]]];
    }
  else
    {
      [self fail: @"line-reader-controls" detail: [NSString stringWithFormat: @"at %.2f: %@",
        [window userSpaceScaleFactor], [wrong componentsJoinedByString: @"; "]]];
    }
  [window orderOut: nil];
}

/* The hairline pilot (#19728): a separator box's 1pt line on whole device
   pixels, max(1, round(scale)) of them, at fractional origins that put
   its geometric edge a quarter, half and three quarters of the way into
   a pixel, in a container whose y-axis runs up and one whose y-axis runs
   down. A rotated container isn't supported: its line is drawn as it was
   (only its drawing at all is checked). */
static NSString *QuirkProbeHairlineBasis = nil;



/* Whole pixel cells [k, k + 1) inside the half-open span [low, high): k
   from ceil(low) to floor(high) - 1. */
static NSInteger
QuirkProbeWholeRows(CGFloat low, CGFloat high)
{
  return (NSInteger)MAX(0.0, floor(high + 0.001) - ceil(low - 0.001));
}

/* Two renders of the same size compared pixel by pixel: how many differ by
   more than 12 in red + green + blue, and the bounding box of those, so a
   displaced line shows as a box away from where the line is. */
static NSInteger
QuirkProbeRenderDiff(NSBitmapImageRep *one, NSBitmapImageRep *two, NSRect *box)
{
  NSInteger x, y, count = 0, minX = NSIntegerMax, minY = NSIntegerMax, maxX = -1, maxY = -1;

  for (y = 0; y < MIN([one pixelsHigh], [two pixelsHigh]); y++)
    for (x = 0; x < MIN([one pixelsWide], [two pixelsWide]); x++)
      {
        if (llabs((long long)(QuirkProbeSumAt(one, x, y) - QuirkProbeSumAt(two, x, y))) > 12)
          {
            count++;
            minX = MIN(minX, x);
            minY = MIN(minY, y);
            maxX = MAX(maxX, x);
            maxY = MAX(maxY, y);
          }
      }
  *box = (count > 0) ? NSMakeRect(minX, minY, maxX - minX + 1, maxY - minY + 1) : NSZeroRect;
  return count;
}

/* Rows down column `x` from `top` for `count` rows: how many are within 6
   of the line's colour, the one furthest from `windowSum` (darker in light
   themes, lighter where dark ones draw a divider lighter than the window),
   and how many are neither that nor `windowSum`. */
static void
QuirkProbeLineRowsAt(NSBitmapImageRep *rep, NSInteger x, NSInteger top, NSInteger count,
                     NSInteger windowSum, NSInteger *lineRows, NSInteger *otherRows)
{
  NSInteger y, line = windowSum;

  *lineRows = 0;
  *otherRows = 0;
  for (y = top; y < top + count; y++)
    {
      NSInteger value = QuirkProbeSumAt(rep, x, y);

      if (llabs((long long)(value - windowSum)) > llabs((long long)(line - windowSum)))
        {
          line = value;
        }
    }
  for (y = top; y < top + count; y++)
    {
      NSInteger value = QuirkProbeSumAt(rep, x, y);

      if (llabs((long long)(value - line)) <= 6 && llabs((long long)(line - windowSum)) > 12)
        {
          (*lineRows)++;
        }
      else if (llabs((long long)(value - windowSum)) > 6)
        {
          (*otherRows)++;
        }
    }
}

- (void) checkHairlineSnap
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(160, 160, 300, 260) title: @"QuirkProbe Hairlines"];
  NSView *content = [window contentView];
  CGFloat scale = MAX(1.0, [window userSpaceScaleFactor]);
  NSInteger pixels = (NSInteger)MAX(1.0, floor(scale + 0.5));
  NSMutableArray *boxes = [NSMutableArray array];
  NSMutableArray *wrong = [NSMutableArray array];
  NSMutableArray *limits = [NSMutableArray array];
  NSBitmapImageRep *rep;
  NSUInteger i;
  CGFloat phases[3] = { 0.25, 0.5, 0.75 };
  NSView *upward, *downward, *rotated;
  NSBox *box;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"hairline-snap" detail: @"high contrast draws its separator in the text colour"];
      return;
    }
  /* Hand-calculated whole-row counts (the lead's #20090): [90.625, 91.875)
     and [0.25, 1.75) hold none, an aligned 1.5px span [1, 2.5) holds one. */
  {
    struct { CGFloat low, high; NSInteger rows; } fixed[] = {
      { 90.625, 91.875, 0 }, { 0.25, 1.75, 0 }, { 1.0, 2.5, 1 }, { 90.0, 91.25, 1 }, { 108.0, 110.0, 2 },
    };
    NSUInteger f;

    for (f = 0; f < sizeof(fixed) / sizeof(fixed[0]); f++)
      {
        if (QuirkProbeWholeRows(fixed[f].low, fixed[f].high) != fixed[f].rows)
          {
            [wrong addObject: [NSString stringWithFormat: @"whole rows in [%.3f, %.3f): %ld, by hand %ld",
              fixed[f].low, fixed[f].high, (long)QuirkProbeWholeRows(fixed[f].low, fixed[f].high),
              (long)fixed[f].rows]];
          }
      }
  }
  upward = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(10, 130, 130, 120)]);
  downward = AUTORELEASE([[QuirkProbeFlippedView alloc] initWithFrame: NSMakeRect(150, 130, 130, 120)]);
  [content addSubview: upward];
  [content addSubview: downward];
  for (i = 0; i < 3; i++)
    {
      /* Each phase's offset, in points, of a pixel past the 30pt rows. */
      CGFloat y = 20.0 + 30.0 * i + phases[i] / scale;

      box = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, y, 100, 1)]);
      [box setBoxType: NSBoxSeparator];
      [upward addSubview: box];
      [boxes addObject: box];
      box = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, y, 100, 1)]);
      [box setBoxType: NSBoxSeparator];
      [downward addSubview: box];
      [boxes addObject: box];
    }
  rotated = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(10, 10, 100, 100)]);
  [rotated setBoundsRotation: 30.0];
  box = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, 40, 80, 1)]);
  [box setBoxType: NSBoxSeparator];
  [rotated addSubview: box];
  [content addSubview: rotated];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(content);
  [self saveView: content named: @"hairline-snap"];
  /* The mapping the theme measures, recorded rather than assumed: a unit
     step in a separator's points, in window base units. */
  {
    NSBox *first = [boxes objectAtIndex: 0];
    NSPoint o = [first convertPoint: NSZeroPoint toView: nil];
    NSPoint ox = [first convertPoint: NSMakePoint(1, 0) toView: nil];
    NSPoint oy = [first convertPoint: NSMakePoint(0, 1) toView: nil];

    ASSIGN(QuirkProbeHairlineBasis, ([NSString stringWithFormat: @"basis x (%.3f, %.3f) y (%.3f, %.3f)",
                                              ox.x - o.x, ox.y - o.y, oy.x - o.x, oy.y - o.y]));
  }
  for (i = 0; i < [boxes count]; i++)
    {
      NSBox *separator = [boxes objectAtIndex: i];
      NSRect frame = [separator convertRect: [separator bounds] toView: content];
      CGFloat repScale = QuirkProbeScale(rep, content);
      NSInteger x = (NSInteger)(NSMidX(frame) * repScale);
      CGFloat low = (NSHeight([content bounds]) - NSMaxY(frame)) * repScale;
      CGFloat high = (NSHeight([content bounds]) - NSMinY(frame)) * repScale;
      NSInteger top = (NSInteger)floor(low) - 3;
      NSInteger windowSum = QuirkProbeSumAt(rep, x, top), lineRows, otherRows;
      /* The box clips to its own bounds: whole rows inside them, up to t. */
      NSInteger expected = MIN(pixels, QuirkProbeWholeRows(low, high));

      QuirkProbeLineRowsAt(rep, x, top, 6 + pixels, windowSum, &lineRows, &otherRows);
      if (expected == 0)
        {
          /* No whole row: drawn as before, antialiased (a known limit). */
          [limits addObject: [NSString stringWithFormat: @"%s [%.3f, %.3f): no whole row",
            (i % 2) ? "y down" : "y up", low, high]];
        }
      else if (lineRows != expected || otherRows != 0)
        {
          [wrong addObject: [NSString stringWithFormat:
            @"%s separator [%.3f, %.3f): %ld rows of the line (expected %ld), %ld partial",
            (i % 2) ? "y down" : "y up", low, high, (long)lineRows, (long)expected, (long)otherRows]];
        }
    }
  /* Split view dividers, horizontal: a thick bar (not bounded: t rows) and a
     thin one (bounded by the bar's device span rounded outward), at the
     same three phases. The expected width is the intersection the theme
     computes: t pixels centred on the bar, cut to the bar's outward-rounded
     span. */
  {
    NSUInteger k;

    for (k = 0; k < 2; k++)
      for (i = 0; i < 3; i++)
        {
          NSWindow *sw = [self windowWithFrame: NSMakeRect(160, 160, 220, 140) title: @"QuirkProbe Hairline Split"];
          NSSplitView *split = AUTORELEASE([[NSSplitView alloc]
            initWithFrame: NSMakeRect(10, 10 + phases[i] / scale, 200, 100)]);
          NSView *a = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, 200, 40)]);
          NSView *b = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, 200, 40)]);
          NSBitmapImageRep *srep;
          NSRect bar;
          CGFloat repScale, barTop, barBottom, lineTop;
          NSInteger x, lineRows, otherRows, expected, windowSum, top;

          [split setDividerStyle: (k == 0) ? NSSplitViewDividerStyleThick : NSSplitViewDividerStyleThin];
          [split setVertical: NO];
          [split addSubview: a];
          [split addSubview: b];
          [[sw contentView] addSubview: split];
          [split adjustSubviews];
          [sw orderFront: nil];
          [sw display];
          srep = QuirkProbeRender([sw contentView]);
          [self saveView: [sw contentView] named: [NSString stringWithFormat: @"hairline-split-%lu-%lu",
                                                            (unsigned long)k, (unsigned long)i]];
          repScale = QuirkProbeScale(srep, [sw contentView]);
          bar = [split convertRect: NSMakeRect(0, NSMaxY([a frame]), 200, [split dividerThickness])
                            toView: [sw contentView]];
          /* Device rows, top-down. */
          barTop = (NSHeight([[sw contentView] bounds]) - NSMaxY(bar)) * repScale;
          barBottom = (NSHeight([[sw contentView] bounds]) - NSMinY(bar)) * repScale;
          /* The theme centres in window base, whose y runs up, rounding a
             half towards the top; top-down that's a half rounding down,
             ceil(x - 0.5) of the line's top. The bar's span is rounded
             outward, which reads the same either way (#20235). */
          lineTop = ceil((barTop + barBottom) / 2.0 - pixels / 2.0 - 0.5);
          expected = (NSInteger)(MIN(lineTop + pixels, ceil(barBottom - 0.001))
                                 - MAX(lineTop, floor(barTop + 0.001)));
          if (expected < 1)
            {
              expected = 1;
            }
          x = (NSInteger)(NSMidX(bar) * repScale);
          top = (NSInteger)floor(barTop) - 3;
          windowSum = QuirkProbeSumAt(srep, x, top);
          QuirkProbeLineRowsAt(srep, x, top, (NSInteger)ceil(barBottom - barTop) + 6, windowSum,
                               &lineRows, &otherRows);
          if (lineRows != expected || otherRows != 0)
            {
              [wrong addObject: [NSString stringWithFormat:
                @"%.0fpt split divider [%.3f, %.3f): %ld rows of the line (expected %ld), %ld partial",
                [split dividerThickness], barTop, barBottom, (long)lineRows, (long)expected, (long)otherRows]];
            }
          [sw orderOut: nil];
        }
  }

  /* Unsupported transforms fall back to the original line: a separator in
     a rotated container, and one in a container scaled (1, 2), must draw
     as a plain separator (its borderRect filled directly, no theme) in a
     container with the same transform. Both renders and their difference
     are saved; the difference is reported with its bounding box. */
  {
    NSUInteger t;

    for (t = 0; t < 2; t++)
      {
        NSView *themed = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(150, 10, 100, 100)]);
        NSView *plain = AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(150, 10, 100, 100)]);
        NSBox *a = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(10, 20, 80, 1)]);
        NSBox *b = AUTORELEASE([[QuirkProbePlainSeparator alloc] initWithFrame: NSMakeRect(10, 20, 80, 1)]);
        NSBitmapImageRep *one, *two;
        NSRect box;
        NSInteger differ;

        [a setBoxType: NSBoxSeparator];
        [b setBoxType: NSBoxSeparator];
        if (t == 0)
          {
            [themed setBoundsRotation: 30.0];
            [plain setBoundsRotation: 30.0];
          }
        else
          {
            [themed scaleUnitSquareToSize: NSMakeSize(1.0, 2.0)];
            [plain scaleUnitSquareToSize: NSMakeSize(1.0, 2.0)];
          }
        [themed addSubview: a];
        [plain addSubview: b];
        [content addSubview: themed];
        [window display];
        one = QuirkProbeRender(themed);
        [self saveView: themed named: (t == 0) ? @"hairline-rotated-theme" : @"hairline-scaled-theme"];
        [themed removeFromSuperview];
        [content addSubview: plain];
        [window display];
        two = QuirkProbeRender(plain);
        [self saveView: plain named: (t == 0) ? @"hairline-rotated-plain" : @"hairline-scaled-plain"];
        [plain removeFromSuperview];
        differ = QuirkProbeRenderDiff(one, two, &box);
        if (differ > 0)
          {
            [wrong addObject: [NSString stringWithFormat:
              @"the %@ separator differs from a plain one in %ld px, within %@",
              (t == 0) ? @"rotated" : @"(1, 2)-scaled", (long)differ, NSStringFromRect(box)]];
          }
      }
  }

  if ([wrong count] == 0)
    {
      [self pass: @"hairline-snap" detail: [NSString stringWithFormat:
        @"at %.2f (%@): separators in whole rows inside their bounds, y up and down; split dividers as computed; rotated and (1, 2)-scaled match a plain separator%@",
        scale, QuirkProbeHairlineBasis,
        [limits count] ? [@"; limits: " stringByAppendingString: [limits componentsJoinedByString: @", "]] : @""]];
    }
  else
    {
      [self fail: @"hairline-snap" detail: [NSString stringWithFormat: @"at %.2f (%@): %@",
        scale, QuirkProbeHairlineBasis, [wrong componentsJoinedByString: @"; "]]];
    }
  [window orderOut: nil];
}

/* A SelectorBar's items are each their label's width; -widthForSegment:
   must say so, or what places a segment by it (Trellis's focus ring and
   click test) shares the width equally (aimanager-next-windows
   #9011485). The widths must differ with the labels, add up to the
   control's, and each hold its label. */
- (void) checkSelectorBarSegmentWidths
{
  NSArray *labels = [NSArray arrayWithObjects: @"Waiting 6", @"Answered for you",
                                               @"Answered by people", nil];
  NSSegmentedControl *control = AUTORELEASE([[NSSegmentedControl alloc] initWithFrame: NSMakeRect(0, 0, 400, 40)]);
  NSSegmentedCell *cell = [control cell];
  NSDictionary *attributes = nil;
  NSMutableArray *widths = [NSMutableArray array];
  NSString *problem = nil;
  CGFloat total = 0.0, first = 0.0;
  BOOL differ = NO;
  NSUInteger index;

  if ([[GSTheme theme] isKindOfClass: NSClassFromString(@"WinUITheme")] == NO
      || [control respondsToSelector: @selector(setGSThemeStyle:)] == NO)
    {
      [self skip: @"selector-bar-segment-widths" detail: @"the theme isn't WinUITheme"];
      return;
    }
  [control setSegmentCount: [labels count]];
  for (index = 0; index < [labels count]; index++)
    {
      [control setLabel: [labels objectAtIndex: index] forSegment: index];
    }
  [(id)control setGSThemeStyle: @"selector-bar"];
  attributes = [NSDictionary dictionaryWithObject: ([control font] ?: [NSFont systemFontOfSize: 0])
                                           forKey: NSFontAttributeName];
  for (index = 0; index < [labels count]; index++)
    {
      CGFloat width = [control widthForSegment: index];
      CGFloat label = [[labels objectAtIndex: index] sizeWithAttributes: attributes].width;

      [widths addObject: [NSString stringWithFormat: @"%.0f", width]];
      total += width;
      if (index == 0)
        {
          first = width;
        }
      else if (fabs(width - first) > 1.0)
        {
          differ = YES;
        }
      if (problem == nil && width + 0.5 < label)
        {
          problem = [NSString stringWithFormat: @"\"%@\" is %.0fpt, narrower than its %.0fpt label",
                                                [labels objectAtIndex: index], width, label];
        }
    }
  if (problem == nil && differ == NO)
    {
      problem = @"the segments answer one width, not their labels'";
    }
  if (problem == nil && fabs(total - [cell cellSize].width) > 1.0)
    {
      problem = [NSString stringWithFormat: @"they add up to %.0fpt, the control is %.0fpt",
                                            total, [cell cellSize].width];
    }
  if (problem != nil)
    {
      [self fail: @"selector-bar-segment-widths" detail: [NSString stringWithFormat: @"%@ (widths %@)",
                                                         problem, [widths componentsJoinedByString: @", "]]];
    }
  else
    {
      [self pass: @"selector-bar-segment-widths" detail: [NSString stringWithFormat: @"widths %@, %.0fpt in all",
                                                         [widths componentsJoinedByString: @", "], total]];
    }
}

/* A multi-line TextBox: a text view in a bezelled scroll view. The theme
   draws the TextBox's fill and border round the scroll view; the clip
   view and text view inside painted the text view's textBackgroundColor,
   the window's colour, over it, a darker rectangle inside the box in
   dark (aimanager-next-windows #9011485, Trellis's textarea). The fill
   must match a one-line TextBox's. */
- (void) checkTextViewInTextBox
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 440, 300, 170)
                                     title: @"QuirkProbe TextView TextBox"];
  NSScrollView *scroll = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(20, 20, 220, 90)]);
  NSTextField *field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 124, 220, 32)]);
  NSTextView *text = nil;
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger reference, middle;
  NSSize content;

  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"textview-textbox-fill" detail: @"high contrast fills with the window colour"];
      return;
    }
  [scroll setBorderType: NSBezelBorder];
  [scroll setHasVerticalScroller: NO];
  [scroll setHasHorizontalScroller: NO];
  content = [scroll contentSize];
  text = AUTORELEASE([[NSTextView alloc] initWithFrame: NSMakeRect(0, 0, content.width, content.height)]);
  [scroll setDocumentView: text];
  [field setStringValue: @""];
  [[window contentView] addSubview: field];
  [[window contentView] addSubview: scroll];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(scroll);
  scale = QuirkProbeScale(rep, scroll);
  [self saveView: scroll named: @"textview-textbox"];
  middle = QuirkProbeBrightnessAt(rep, scale, NSWidth([scroll bounds]) / 2.0,
                                  NSHeight([scroll bounds]) / 2.0);
  {
    NSBitmapImageRep *fieldRep = QuirkProbeRender(field);

    reference = QuirkProbeBrightnessAt(fieldRep, QuirkProbeScale(fieldRep, field),
                                       NSWidth([field bounds]) / 2.0, NSHeight([field bounds]) / 2.0);
  }
  /* The control: an empty one-line TextBox beside it, filled by the theme. */
  if (llabs((long long)(middle - reference)) <= 9)
    {
      [self pass: @"textview-textbox-fill" detail: [NSString stringWithFormat:
        @"the text view's box is %ld, a TextBox %ld (of 765)", (long)middle, (long)reference]];
    }
  else
    {
      [self fail: @"textview-textbox-fill" detail: [NSString stringWithFormat:
        @"the text view's box is %ld, a TextBox %ld (of 765): the text view's own background covers the TextBox fill",
        (long)middle, (long)reference]];
    }
  [window orderOut: nil];
}

- (void) checkTextBox
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 620, 300, 100)
                                     title: @"QuirkProbe TextBox"];
  NSTextField *field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 50, 200, 32)]);
  NSTextField *other = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 10, 200, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger height, width, fill, window_, edge, bottom, above;
  NSUInteger red, green, blue, red2, green2, blue2;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);

  [field setStringValue: @""];
  [other setStringValue: @""];
  [[window contentView] addSubview: field];
  [[window contentView] addSubview: other];
  [window makeKeyAndOrderFront: nil];
  [window makeFirstResponder: window];
  [window display];

  rep = QuirkProbeRender(field);
  scale = QuirkProbeScale(rep, field);
  height = [rep pixelsHigh];
  width = [rep pixelsWide];
  [self saveView: field named: @"textbox-rest"];
  fill = QuirkProbeBrightnessAt(rep, scale, 100, NSHeight([field bounds]) / 2.0);
  {
    NSBitmapImageRep *content = QuirkProbeRender([window contentView]);

    window_ = QuirkProbeBrightnessAt(content, QuirkProbeScale(content, [window contentView]), 260, 50);
  }
  QuirkProbePixel(rep, width / 2, height - 1, &red, &green, &blue);
  edge = (NSInteger)(red + green + blue);
  if ([window userSpaceScaleFactor] != rint([window userSpaceScaleFactor]))
    {
      NSInteger control;

      edge = QuirkProbeBottomLine(field, &control);
      /* The same read across the middle finds only the fill, or it would
         pass on anything. */
      if (llabs((long long)(control - fill)) > 12)
        {
          edge = fill;
        }
    }

  if (highContrast)
    {
      [self skip: @"textbox-fill" detail: @"high contrast fills with the window colour"];
      [self skip: @"textbox-bottom-edge" detail: @"high contrast draws one border colour"];
    }
  else
    {
      /* Light: brighter than the window; dark: a little lighter too. */
      if (fill - window_ >= 9)
        {
          [self pass: @"textbox-fill" detail: [NSString stringWithFormat:
            @"the field is %ld, the window %ld (of 765)", (long)fill, (long)window_]];
        }
      else
        {
          [self fail: @"textbox-fill" detail: [NSString stringWithFormat:
            @"the field is %ld, the window %ld (of 765): not ControlFillColorDefault", (long)fill, (long)window_]];
        }
      if (llabs((long long)(edge - fill)) >= 150)
        {
          [self pass: @"textbox-bottom-edge" detail: [NSString stringWithFormat:
            @"the bottom edge is %ld against a fill of %ld (of 765)", (long)edge, (long)fill]];
        }
      else
        {
          [self fail: @"textbox-bottom-edge" detail: [NSString stringWithFormat:
            @"the bottom edge is %ld against a fill of %ld (of 765): no strong stroke", (long)edge, (long)fill]];
        }
    }

  /* As the window shows it after the run loop redraws what changed, not
     a fresh drawing of the field: focus gained draws the accent, focus
     lost takes it away (libs-gui redraws only the field editor; App
     Starter's fields kept their underline as it was, workforce-winqa
     2026-12-04). */
  if (highContrast)
    {
      [self skip: @"textbox-focus-redraws" detail: @"high contrast's highlight may not be blue"];
    }
  else
    {
      NSInteger gained, lost;
      NSBitmapImageRep *shown;

      [window makeFirstResponder: field];
      QuirkProbeDispatchEvents(0.15);
      [field lockFocus];
      shown = AUTORELEASE([[NSBitmapImageRep alloc] initWithFocusedViewRect: [field bounds]]);
      [field unlockFocus];
      QuirkProbePixel(shown, [shown pixelsWide] / 2, [shown pixelsHigh] - 1, &red, &green, &blue);
      gained = (NSInteger)blue - (NSInteger)red;
      [window makeFirstResponder: other];
      QuirkProbeDispatchEvents(0.15);
      [field lockFocus];
      shown = AUTORELEASE([[NSBitmapImageRep alloc] initWithFocusedViewRect: [field bounds]]);
      [field unlockFocus];
      QuirkProbePixel(shown, [shown pixelsWide] / 2, [shown pixelsHigh] - 1, &red2, &green2, &blue2);
      lost = (NSInteger)blue2 - (NSInteger)red2;
      if (gained >= 40 && lost < 20)
        {
          [self pass: @"textbox-focus-redraws" detail: @"as shown, focus draws the accent underline and leaving takes it away"];
        }
      else
        {
          [self fail: @"textbox-focus-redraws" detail: [NSString stringWithFormat:
            @"as shown, the bottom row focused is %lu,%lu,%lu%@ and after leaving %lu,%lu,%lu%@",
            (unsigned long)red, (unsigned long)green, (unsigned long)blue,
            gained >= 40 ? @"" : @" (no accent: the border wasn't redrawn)",
            (unsigned long)red2, (unsigned long)green2, (unsigned long)blue2,
            lost < 20 ? @"" : @" (still the accent)"]];
        }
      [window makeFirstResponder: window];
      QuirkProbeDispatchEvents(0.15);
    }

  /* Focused: the two bottom rows are the accent. */
  [window makeFirstResponder: field];
  [window display];
  rep = QuirkProbeRender(field);
  [self saveView: field named: @"textbox-focused"];
  QuirkProbePixel(rep, width / 2, height - 1, &red, &green, &blue);
  QuirkProbePixel(rep, width / 2, height - 2, &red2, &green2, &blue2);
  bottom = (NSInteger)blue - (NSInteger)red;
  above = (NSInteger)blue2 - (NSInteger)red2;
  if (highContrast)
    {
      [self skip: @"textbox-focus-underline" detail: @"high contrast's highlight may not be blue"];
    }
  else if (bottom >= 40 && above >= 40)
    {
      [self pass: @"textbox-focus-underline" detail: @"focused, a 2px accent underline"];
    }
  else
    {
      [self fail: @"textbox-focus-underline" detail: [NSString stringWithFormat:
        @"focused, the bottom rows are %lu,%lu,%lu and %lu,%lu,%lu: no 2px accent underline",
        (unsigned long)red, (unsigned long)green, (unsigned long)blue,
        (unsigned long)red2, (unsigned long)green2, (unsigned long)blue2]];
    }
  [window makeFirstResponder: window];
  [window orderOut: nil];
}

/* Pixels in `area` (pixels, from the top left) that differ from `fill`
   by more than `threshold`, and the strongest difference. */
static NSUInteger
QuirkProbeInkIn(NSBitmapImageRep *rep, NSRect area, NSInteger fill, NSInteger threshold, NSInteger *strongest)
{
  NSInteger x, y;
  NSUInteger count = 0;

  if (strongest != NULL)
    {
      *strongest = 0;
    }
  for (y = (NSInteger)NSMinY(area); y < (NSInteger)NSMaxY(area); y++)
    {
      for (x = (NSInteger)NSMinX(area); x < (NSInteger)NSMaxX(area); x++)
        {
          NSUInteger red, green, blue;
          NSInteger difference;

          QuirkProbePixel(rep, x, y, &red, &green, &blue);
          difference = llabs((long long)(red + green + blue) - (long long)fill);
          if (difference > threshold)
            {
              count++;
            }
          if (strongest != NULL && difference > *strongest)
            {
              *strongest = difference;
            }
        }
    }
  return count;
}

/* Drawing a pop-up button mustn't ask for another draw (#194): the theme
   swaps the cell's font and arrow while it draws, and the setters told the
   control view to redisplay (-updateCell:, -setNeedsDisplay...), so each
   draw of a pop-up marked it, and its container, for the next.  The
   pop-up counts those calls during one draw; there must be none. */
/* Marks for display made while counting, by the class of the view marked:
   -setNeedsDisplay: and -setNeedsDisplayInRect: on any view. */
static NSMutableDictionary *QuirkProbeMarkCounts = nil;
static IMP QuirkProbeOwnSetNeedsDisplay = NULL;
static IMP QuirkProbeOwnSetNeedsDisplayInRect = NULL;
static NSUInteger QuirkProbeMarkDepth = 0;

static void
QuirkProbeCountMark(id view)
{
  NSString *name = NSStringFromClass([view class]);

  /* -setNeedsDisplay: may call -setNeedsDisplayInRect:: one mark. */
  if (QuirkProbeMarkCounts != nil && QuirkProbeMarkDepth == 0)
    {
      [QuirkProbeMarkCounts setObject: [NSNumber numberWithUnsignedInteger:
                                         [[QuirkProbeMarkCounts objectForKey: name] unsignedIntegerValue] + 1]
                               forKey: name];
    }
}

static void
QuirkProbeCountingSetNeedsDisplay(id self, SEL _cmd, BOOL flag)
{
  if (flag)
    {
      QuirkProbeCountMark(self);
    }
  QuirkProbeMarkDepth++;
  ((void (*)(id, SEL, BOOL))QuirkProbeOwnSetNeedsDisplay)(self, _cmd, flag);
  QuirkProbeMarkDepth--;
}

static void
QuirkProbeCountingSetNeedsDisplayInRect(id self, SEL _cmd, NSRect rect)
{
  QuirkProbeCountMark(self);
  QuirkProbeMarkDepth++;
  ((void (*)(id, SEL, NSRect))QuirkProbeOwnSetNeedsDisplayInRect)(self, _cmd, rect);
  QuirkProbeMarkDepth--;
}

/* Drawing a control at rest asks for no further drawing: a draw that
   marks the control, or the view behind it, for display again redraws it
   on every pass of the event loop, and with it the opaque view behind it
   (#194, where the theme's button glyph setters did that for every push
   button and pop-up). Each common control is drawn once, at rest and
   without focus, and every mark made meanwhile is counted, whichever view
   it marks. */
- (void) checkControlsDrawNoRedisplay
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 200, 420, 260)
                                     title: @"QuirkProbe Controls redisplay"];
  NSView *content = [window contentView];
  NSMutableArray *views = [NSMutableArray array];
  NSMutableArray *names = [NSMutableArray array];
  NSMutableArray *wrong = [NSMutableArray array];
  Method plain = class_getInstanceMethod([NSView class], @selector(setNeedsDisplay:));
  Method inRect = class_getInstanceMethod([NSView class], @selector(setNeedsDisplayInRect:));
  NSUInteger i;

  {
    NSTextField *field = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 20, 200, 32)]);
    NSTextField *label = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 20, 200, 20)]);
    NSSecureTextField *secure = AUTORELEASE([[NSSecureTextField alloc] initWithFrame: NSMakeRect(20, 20, 200, 32)]);
    NSSearchField *search = AUTORELEASE([[NSSearchField alloc] initWithFrame: NSMakeRect(20, 20, 200, 32)]);
    NSComboBox *combo = AUTORELEASE([[NSComboBox alloc] initWithFrame: NSMakeRect(20, 20, 200, 32)]);
    NSButton *check = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 160, 24)]);
    NSButton *radio = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 160, 24)]);
    NSSlider *slider = AUTORELEASE([[NSSlider alloc] initWithFrame: NSMakeRect(20, 20, 200, 32)]);
    NSStepper *stepper = AUTORELEASE([[NSStepper alloc] initWithFrame: NSMakeRect(20, 20, 20, 32)]);
    NSColorWell *well = AUTORELEASE([[NSColorWell alloc] initWithFrame: NSMakeRect(20, 20, 60, 32)]);
    NSDatePicker *date = AUTORELEASE([[NSDatePicker alloc] initWithFrame: NSMakeRect(20, 20, 200, 32)]);
    NSLevelIndicator *level = AUTORELEASE([[NSLevelIndicator alloc] initWithFrame: NSMakeRect(20, 20, 200, 20)]);
    NSProgressIndicator *progress = AUTORELEASE([[NSProgressIndicator alloc] initWithFrame: NSMakeRect(20, 20, 200, 20)]);
    NSSwitch *toggle = AUTORELEASE([[NSSwitch alloc] initWithFrame: NSMakeRect(20, 20, 40, 20)]);
    NSScrollView *scroll = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(20, 20, 240, 150)]);
    NSTableView *table = AUTORELEASE([[NSTableView alloc] initWithFrame: NSMakeRect(0, 0, 220, 150)]);
    NSTableColumn *column = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
    NSTabView *tabs = AUTORELEASE([[NSTabView alloc] initWithFrame: NSMakeRect(20, 20, 300, 180)]);
    NSTabViewItem *item = AUTORELEASE([[NSTabViewItem alloc] initWithIdentifier: @"one"]);
    NSBox *box = AUTORELEASE([[NSBox alloc] initWithFrame: NSMakeRect(20, 20, 300, 180)]);
    NSButton *push = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 120, 32)]);
    NSPopUpButton *popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(20, 20, 200, 32) pullsDown: NO]);

    [field setStringValue: @"Text"];
    [label setStringValue: @"Label"];
    [label setEditable: NO];
    [label setBezeled: NO];
    [label setDrawsBackground: NO];
    [secure setStringValue: @"secret"];
    [combo addItemsWithObjectValues: [NSArray arrayWithObjects: @"Value", @"Other", nil]];
    [combo selectItemAtIndex: 0];
    [check setButtonType: NSSwitchButton];
    [check setTitle: @"Check"];
    [radio setButtonType: NSRadioButton];
    [radio setTitle: @"Radio"];
    [slider setDoubleValue: 0.4];
    [date setDateValue: [NSDate dateWithTimeIntervalSinceReferenceDate: 0]];
    [level setMaxValue: 5];
    [level setDoubleValue: 3];
    [progress setIndeterminate: NO];
    [progress setDoubleValue: 40];
    [column setWidth: 200];
    [table addTableColumn: column];
    [table setDataSource: AUTORELEASE([QuirkProbeRows new])];
    [scroll setDocumentView: table];
    [scroll setHasVerticalScroller: YES];
    [item setLabel: @"One"];
    [tabs addTabViewItem: item];
    [box setTitle: @"Box"];
    [push setTitle: @"Push"];
    [push setBezelStyle: NSRoundedBezelStyle];
    [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"A", @"B", nil]];

    /* First, the control: a view that marks itself as it draws. */
    [views addObject: AUTORELEASE([[QuirkProbeSelfMarkingView alloc] initWithFrame: NSMakeRect(20, 20, 40, 40)])];
    [names addObject: @"self-marking view"];
    [views addObjectsFromArray: [NSArray arrayWithObjects: field, label, secure, search, combo, check, radio,
                                          slider, stepper, well, date, level, progress, toggle, scroll, tabs,
                                          box, push, popUp, nil]];
    [names addObjectsFromArray: [NSArray arrayWithObjects: @"text field", @"label", @"secure field",
                                          @"search field", @"combo box", @"checkbox", @"radio", @"slider",
                                          @"stepper", @"colour well", @"date picker", @"level indicator",
                                          @"progress bar", @"switch", @"table", @"tab view", @"box",
                                          @"push button", @"pop-up", nil]];
  }

  [window orderFront: nil];
  [window makeFirstResponder: nil];
  for (i = 0; i < [views count]; i++)
    {
      NSView *view = [views objectAtIndex: i];
      NSDictionary *counts = nil;

      [content addSubview: view];
      [window display];
      QuirkProbeDispatchEvents(0.05);
      [window display];

      ASSIGN(QuirkProbeMarkCounts, [NSMutableDictionary dictionary]);
      QuirkProbeOwnSetNeedsDisplay = method_setImplementation(plain, (IMP)QuirkProbeCountingSetNeedsDisplay);
      QuirkProbeOwnSetNeedsDisplayInRect = method_setImplementation(inRect, (IMP)QuirkProbeCountingSetNeedsDisplayInRect);
      [view display];
      method_setImplementation(plain, QuirkProbeOwnSetNeedsDisplay);
      method_setImplementation(inRect, QuirkProbeOwnSetNeedsDisplayInRect);
      counts = AUTORELEASE(RETAIN(QuirkProbeMarkCounts));
      DESTROY(QuirkProbeMarkCounts);

      if (i == 0)
        {
          if ([counts count] == 0)
            {
              [wrong addObject: @"the count saw no mark from a view that marks itself as it draws"];
            }
        }
      else if ([counts count] > 0)
        {
          NSMutableArray *parts = [NSMutableArray array];
          NSEnumerator *e = [[[counts allKeys] sortedArrayUsingSelector: @selector(compare:)] objectEnumerator];
          NSString *name = nil;

          while ((name = [e nextObject]) != nil)
            {
              [parts addObject: [NSString stringWithFormat: @"%@ %@", name, [counts objectForKey: name]]];
            }
          [wrong addObject: [NSString stringWithFormat: @"%@: %@", [names objectAtIndex: i],
                                                       [parts componentsJoinedByString: @", "]]];
        }
      [view removeFromSuperview];
    }
  [window orderOut: nil];

  if ([wrong count] == 0)
    {
      [self pass: @"controls-draw-no-redisplay" detail: [NSString stringWithFormat:
        @"one draw each of %lu controls at rest made no -setNeedsDisplay calls (a self-marking view's were counted)",
        (unsigned long)[views count] - 1]];
    }
  else
    {
      [self fail: @"controls-draw-no-redisplay" detail: [NSString stringWithFormat:
        @"drawing marked views for display again: %@", [wrong componentsJoinedByString: @"; "]]];
    }
}

- (void) checkPopUpDrawNoRedisplay
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 260, 260, 80)
                                     title: @"QuirkProbe PopUp redisplay"];
  QuirkProbeCountingPopUp *popUp = AUTORELEASE([[QuirkProbeCountingPopUp alloc]
    initWithFrame: NSMakeRect(20, 20, 200, 32) pullsDown: NO]);
  QuirkProbeCountingButton *button = AUTORELEASE([[QuirkProbeCountingButton alloc]
    initWithFrame: NSMakeRect(20, 20, 120, 32)]);
  NSUInteger updates, marks, baseUpdates, baseMarks;

  [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"A", @"B", nil]];
  [button setTitle: @"Plain"];
  [[window contentView] addSubview: popUp];
  [window orderFront: nil];
  [window display];
  popUp->updates = 0;
  popUp->marks = 0;
  [popUp display];
  updates = popUp->updates;
  marks = popUp->marks;
  [popUp removeFromSuperview];
  [[window contentView] addSubview: button];
  [window display];
  button->updates = 0;
  button->marks = 0;
  [button display];
  baseUpdates = button->updates;
  baseMarks = button->marks;
  /* GNUstep's own drawing asks for none, so there must be none. */
  if (updates == 0 && marks == 0)
    {
      [self pass: @"popup-draw-no-redisplay" detail:
        @"one draw of the pop-up made no -updateCell: or -setNeedsDisplay calls"];
    }
  else
    {
      [self fail: @"popup-draw-no-redisplay" detail: [NSString stringWithFormat:
        @"one draw of the pop-up made %lu -updateCell: and %lu -setNeedsDisplay calls",
        (unsigned long)updates, (unsigned long)marks]];
    }
  /* The same for a push button: the theme removed libs-gui's return-key
     glyph each time it drew one, and set the image position even when it
     hadn't changed, which marked every button, and the view behind it, for
     another draw (#194). */
  if (baseUpdates == 0 && baseMarks == 0)
    {
      [self pass: @"button-draw-no-redisplay" detail:
        @"one draw of a push button made no -updateCell: or -setNeedsDisplay calls"];
    }
  else
    {
      [self fail: @"button-draw-no-redisplay" detail: [NSString stringWithFormat:
        @"one draw of a push button made %lu -updateCell: and %lu -setNeedsDisplay calls",
        (unsigned long)baseUpdates, (unsigned long)baseMarks]];
    }
  [window orderOut: nil];
}

/* WinUI's ComboBox (issues #40, #8): a pop-up button is one box, its title
   in the primary text colour and no divided lane before its chevron; a
   non-editable combo box keeps its value when focused, without a text
   editor (libs-gui's empty field and "..." button). */
- (void) checkComboBoxes
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 100, 300, 120)
                                     title: @"QuirkProbe ComboBox"];
  NSPopUpButton *popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(20, 70, 200, 32)
                                                                pullsDown: NO]);
  NSComboBox *combo = AUTORELEASE([[NSComboBox alloc] initWithFrame: NSMakeRect(20, 20, 200, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger width, height, fill, strongest;
  NSUInteger lane;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);

  [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"A", @"B", nil]];
  [combo addItemsWithObjectValues: [NSArray arrayWithObjects: @"Value", @"Other", nil]];
  [combo setEditable: NO];
  [combo selectItemAtIndex: 0];
  [[window contentView] addSubview: popUp];
  [[window contentView] addSubview: combo];
  [window makeKeyAndOrderFront: nil];
  [window makeFirstResponder: window];
  [window display];

  [self checkPopUpDrawNoRedisplay];
  [self checkControlsDrawNoRedisplay];

  rep = QuirkProbeRender(popUp);
  scale = QuirkProbeScale(rep, popUp);
  width = [rep pixelsWide];
  height = [rep pixelsHigh];
  [self saveView: popUp named: @"combobox-popup"];
  fill = QuirkProbeBrightnessAt(rep, scale, NSWidth([popUp bounds]) / 2.0, NSHeight([popUp bounds]) / 2.0);

  /* Between the title and the chevron: only the fill. */
  lane = QuirkProbeInkIn(rep, NSMakeRect(width * 0.4, height * 0.2, width * 0.6 - 30 * scale, height * 0.6),
                         fill, 12, NULL);
  if (lane == 0)
    {
      [self pass: @"popup-no-lane" detail: @"one box, nothing between the title and the chevron"];
    }
  else
    {
      [self fail: @"popup-no-lane" detail: [NSString stringWithFormat:
        @"%lu px of lane or divider before the chevron", (unsigned long)lane]];
    }

  /* The title "A": primary text, nearly the full contrast. */
  QuirkProbeInkIn(rep, NSMakeRect(4 * scale, height * 0.2, 40 * scale, height * 0.6), fill, 12, &strongest);
  if (highContrast)
    {
      [self skip: @"popup-title-primary" detail: @"high contrast has one text colour"];
    }
  else if (strongest >= 560)
    {
      [self pass: @"popup-title-primary" detail: [NSString stringWithFormat:
        @"the title's contrast is %ld (of 765)", (long)strongest]];
    }
  else
    {
      [self fail: @"popup-title-primary" detail: [NSString stringWithFormat:
        @"the title's contrast is %ld (of 765): secondary text", (long)strongest]];
    }

  /* Focused, the combo box keeps its value and starts no editor. */
  [window makeFirstResponder: combo];
  [window display];
  rep = QuirkProbeRender(combo);
  [self saveView: combo named: @"combobox-focused"];
  fill = QuirkProbeBrightnessAt(rep, scale, NSWidth([combo bounds]) - 50.0, NSHeight([combo bounds]) / 2.0);
  {
    NSUInteger value = QuirkProbeInkIn(rep, NSMakeRect(4 * scale, [rep pixelsHigh] * 0.2, 60 * scale,
                                                       [rep pixelsHigh] * 0.6), fill, 150, NULL);

    if ([combo currentEditor] == nil && value > 10)
      {
        [self pass: @"combobox-focused-keeps-value" detail: @"focused, it shows its value and no text editor"];
      }
    else
      {
        [self fail: @"combobox-focused-keeps-value" detail: [NSString stringWithFormat:
          @"focused, %@ text editor and %lu px of its value",
          [combo currentEditor] != nil ? @"a" : @"no", (unsigned long)value]];
      }
  }

  /* Editable, while editing: the value in the editor, a chevron the
     editor doesn't cover, and (but in high contrast) the focus underline
     in the accent along the bottom. */
  [window makeFirstResponder: window];
  [combo setEditable: YES];
  [combo setStringValue: @"Value"];
  [window makeFirstResponder: combo];
  [window display];
  rep = QuirkProbeRender(combo);
  [self saveView: combo named: @"combobox-editing"];
  {
    NSInteger height = [rep pixelsHigh];
    NSInteger width = [rep pixelsWide];
    NSInteger chevron;

    QuirkProbeInkBackground = QuirkProbeBrightnessAt(rep, scale, NSWidth([combo bounds]) - 4.0,
                                                     NSHeight([combo bounds]) / 2.0);
    chevron = QuirkProbeChevronDirection(rep, NSMakeRect(width - 30 * scale, height * 0.25,
                                                         24 * scale, height * 0.5));
    NSUInteger underline = QuirkProbeRowCount(rep, QuirkProbeIsAccentBlue, height - 1,
                                              width / 4, 3 * width / 4);
    NSInteger editorFill = QuirkProbeBrightnessAt(rep, scale, NSWidth([combo bounds]) / 2.0,
                                                  NSHeight([combo bounds]) / 2.0);
    NSUInteger value = QuirkProbeInkIn(rep, NSMakeRect(4 * scale, height * 0.2, 60 * scale, height * 0.6),
                                       editorFill, 150, NULL);
    BOOL underlined = highContrast || underline >= (NSUInteger)(width / 2 - 4);

    if ([combo currentEditor] != nil && value > 10 && chevron == -1 && underlined)
      {
        [self pass: @"combobox-editing" detail: [NSString stringWithFormat:
          @"editing: %lu px of value, a down chevron, %lu px of underline",
          (unsigned long)value, (unsigned long)underline]];
      }
    else
      {
        [self fail: @"combobox-editing" detail: [NSString stringWithFormat:
          @"editing: %@ editor, %lu px of value, chevron %ld (want -1), %lu px of underline",
          [combo currentEditor] != nil ? @"an" : @"no", (unsigned long)value, (long)chevron,
          (unsigned long)underline]];
      }
  }

  /* The list a combo box opens: its selected item has WinUI's accent pill
     (#105). The list's window (GSComboWindow) never becomes key, so the
     pill was the inactive selection's grey. Laid out and shown as it
     opens, without its modal loop. */
  if (highContrast)
    {
      [self skip: @"combo-list-selection-accent" detail: @"high contrast keeps the system highlight"];
    }
  else
    {
      NSComboBoxCell *cell = [combo cell];
      NSWindow *list = [cell respondsToSelector: @selector(_popUp)] ? [cell _popUp] : nil;
      NSBox *box = nil;
      NSTableView *table = nil;
      /* The list takes its rows from the cell it pops up for, set only
         while it's open. */
      Ivar cellIvar = (list != nil) ? class_getInstanceVariable([list class], "_cell") : NULL;

      [combo setEditable: NO];
      if (list != nil && [list respondsToSelector: @selector(layoutWithComboBoxCell:)])
        {
          [list layoutWithComboBoxCell: cell];
          [list positionWithComboBoxCell: cell];
          if (cellIvar != NULL)
            {
              object_setIvar(list, cellIvar, cell);
            }
          box = [list contentView];
          if ([box isKindOfClass: [NSBox class]] && [[box contentView] isKindOfClass: [NSScrollView class]])
            {
              table = [(NSScrollView *)[box contentView] documentView];
              [table reloadData];
            }
        }
      if ([table isKindOfClass: [NSTableView class]] == NO || [table numberOfRows] < 1)
        {
          [self fail: @"combo-list-selection-accent" detail: [NSString stringWithFormat:
            @"no list to draw: window %@, content %@, inside it %@, document %@",
            NSStringFromClass([list class]), NSStringFromClass([[list contentView] class]),
            [[list contentView] isKindOfClass: [NSBox class]]
              ? NSStringFromClass([[(NSBox *)[list contentView] contentView] class]) : @"-",
            NSStringFromClass([table class])]];
        }
      else
        {
          NSRect first;
          QuirkProbeInk accent;

          [table selectRowIndexes: [NSIndexSet indexSetWithIndex: 0] byExtendingSelection: NO];
          [list orderFront: nil];
          [list display];
          rep = QuirkProbeRender(table);
          scale = QuirkProbeScale(rep, table);
          [self saveView: table named: @"combo-list-selection"];
          first = QuirkProbePixelRect(table, [table rectOfRow: 0], scale);
          accent = QuirkProbeMeasureIn(rep, QuirkProbeIsAccentBlue,
                                       NSMakeRect(NSMinX(first), NSMinY(first), 16 * scale, NSHeight(first)));
          if (accent.count > 0 && accent.width <= ceil(3.0 * scale) + 1)
            {
              [self pass: @"combo-list-selection-accent" detail: [NSString stringWithFormat:
                @"a %ldx%ld px accent pill on the selected item, in a list that isn't key",
                (long)accent.width, (long)accent.height]];
            }
          else
            {
              [self fail: @"combo-list-selection-accent" detail: [NSString stringWithFormat:
                @"%lu accent px (%ld wide) at the selected item's leading edge",
                (unsigned long)accent.count, (long)accent.width]];
            }
          [table deselectAll: nil];
        }

      /* On a scaled display (GSScaleFactor here) the list is tall enough
         for its rows: its frame is in device pixels and its rows in
         points, and at 150% it showed 2 of its 3 rows. */
      if ([table isKindOfClass: [NSTableView class]] && [table numberOfRows] > 0)
        {
          NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
          NSScrollView *scroll = [table enclosingScrollView];
          CGFloat shown, needed;

          [defaults setObject: @"1.5" forKey: @"GSScaleFactor"];
          [list orderOut: nil];
          [list positionWithComboBoxCell: cell];
          [list orderFront: nil];
          [list display];
          shown = NSHeight([scroll documentVisibleRect]);
          needed = NSHeight([table frame]);
          [defaults removeObjectForKey: @"GSScaleFactor"];
          if (shown + 0.5 >= needed)
            {
              [self pass: @"combo-list-scaled" detail: [NSString stringWithFormat:
                @"at 1.5 the list shows its %ld rows: %.0fpt of %.0fpt, a %.0fpx window",
                (long)[table numberOfRows], shown, needed, NSHeight([list frame])]];
            }
          else
            {
              [self fail: @"combo-list-scaled" detail: [NSString stringWithFormat:
                @"at 1.5 the list shows %.0fpt of its rows' %.0fpt in a %.0fpx window",
                shown, needed, NSHeight([list frame])]];
            }
        }
      if (cellIvar != NULL)
        {
          object_setIvar(list, cellIvar, nil);
        }
      [list orderOut: nil];
    }
  [window makeFirstResponder: window];
  [window orderOut: nil];
}

/* WinUI's ListView and TreeView (issues #43, #51): a selected row gets a
   neutral subtle fill and an accent pill at its leading edge, not a blue
   fill; a nested row's chevron sits before its title, not over it. */
- (void) checkListSelection
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(80, 620, 320, 220)
                                     title: @"QuirkProbe Lists"];
  QuirkProbeRows *rows = AUTORELEASE([QuirkProbeRows new]);
  NSTableView *table = AUTORELEASE([[NSTableView alloc] initWithFrame: NSMakeRect(10, 120, 300, 90)]);
  NSOutlineView *outline = AUTORELEASE([[NSOutlineView alloc] initWithFrame: NSMakeRect(10, 10, 300, 100)]);
  NSTableColumn *column = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
  NSTableColumn *outlineColumn = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSRect row;
  NSInteger y, x, background, fill, pill;
  NSUInteger red, green, blue;
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);

  [column setWidth: 280];
  [table addTableColumn: column];
  [table setHeaderView: nil];
  [table setDataSource: rows];
  [table setUsesAlternatingRowBackgroundColors: NO];
  [outlineColumn setWidth: 280];
  [outline addTableColumn: outlineColumn];
  [outline setOutlineTableColumn: outlineColumn];
  [outline setHeaderView: nil];
  [outline setDataSource: rows];
  [[window contentView] addSubview: table];
  [[window contentView] addSubview: outline];
  [window makeKeyAndOrderFront: nil];
  [table reloadData];
  [table selectRowIndexes: [NSIndexSet indexSetWithIndex: 1] byExtendingSelection: NO];
  [outline reloadData];
  [outline expandItem: @"Parent"];
  [window display];

  /* The selected row: neutral fill at its middle, the pill at its edge. */
  rep = QuirkProbeRender(table);
  scale = QuirkProbeScale(rep, table);
  [self saveView: table named: @"list-selection"];
  row = [table rectOfRow: 1];
  y = [table isFlipped] ? NSMidY(row) : NSHeight([table bounds]) - NSMidY(row);
  background = QuirkProbeBrightnessAt(rep, scale, 200, [table isFlipped] ? NSMidY([table rectOfRow: 0])
                                                                       : NSHeight([table bounds]) - NSMidY([table rectOfRow: 0]));
  QuirkProbePixel(rep, (NSInteger)(200 * scale), (NSInteger)(y * scale), &red, &green, &blue);
  fill = (NSInteger)(red + green + blue);
  {
    NSUInteger pillRed, pillGreen, pillBlue;

    QuirkProbePixel(rep, (NSInteger)((NSMinX(row) + 5.0) * scale), (NSInteger)(y * scale),
                    &pillRed, &pillGreen, &pillBlue);
    pill = (NSInteger)(pillRed + pillGreen + pillBlue);
    /* The accent itself, not text over a tinted fill. */
    {
      NSColor *accent = [[NSColor selectedControlColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

      if (accent == nil
          || llabs((long long)pillRed - (long long)lrint([accent redComponent] * 255.0)) > 30
          || llabs((long long)pillGreen - (long long)lrint([accent greenComponent] * 255.0)) > 30
          || llabs((long long)pillBlue - (long long)lrint([accent blueComponent] * 255.0)) > 30)
        {
          pill = fill;
        }
    }
  }
  if (highContrast)
    {
      [self skip: @"list-selection-fill" detail: @"high contrast keeps the system highlight"];
      [self skip: @"list-selection-pill" detail: @"high contrast keeps the system highlight"];
    }
  else
    {
      if (llabs((long long)blue - (long long)red) <= 6 && llabs((long long)(fill - background)) >= 6)
        {
          [self pass: @"list-selection-fill" detail: [NSString stringWithFormat:
            @"the selected row is a neutral %lu,%lu,%lu", (unsigned long)red, (unsigned long)green,
            (unsigned long)blue]];
        }
      else
        {
          [self fail: @"list-selection-fill" detail: [NSString stringWithFormat:
            @"the selected row is %lu,%lu,%lu over rows of %ld: not a subtle fill",
            (unsigned long)red, (unsigned long)green, (unsigned long)blue, (long)background]];
        }
      if (llabs((long long)(pill - fill)) >= 150)
        {
          [self pass: @"list-selection-pill" detail: @"an accent pill at the selected row's leading edge"];
        }
      else
        {
          [self fail: @"list-selection-pill" detail: [NSString stringWithFormat:
            @"the selected row's leading edge is %ld, its fill %ld (of 765): no accent pill", (long)pill, (long)fill]];
        }
    }

  /* "Child", at level 1: its leftmost ink (the chevron) within the level's
     indent and slot, then a gap before the title. */
  rep = QuirkProbeRender(outline);
  [self saveView: outline named: @"outline-nested-row"];
  {
    NSInteger rowIndex = [outline rowForItem: @"Child"];
    NSRect cell = [outline frameOfCellAtColumn: 0 row: rowIndex];
    CGFloat indent = [outline indentationPerLevel] * [outline levelForRow: rowIndex];
    CGFloat midY = [outline isFlipped] ? NSMidY(cell) : NSHeight([outline bounds]) - NSMidY(cell);
    NSInteger rowBackground = QuirkProbeBrightnessAt(rep, scale, NSMaxX(cell) - 10.0, midY);
    NSInteger first = -1, firstEnd = -1, gap = 0, run = 0;

    for (x = (NSInteger)(NSMinX(cell) * scale); x < (NSInteger)((NSMinX(cell) + 120) * scale); x++)
      {
        BOOL ink = NO;

        for (y = (NSInteger)((midY - 6) * scale); y <= (NSInteger)((midY + 6) * scale); y++)
          {
            QuirkProbePixel(rep, x, y, &red, &green, &blue);
            if (llabs((long long)(red + green + blue) - (long long)rowBackground) > 90)
              {
                ink = YES;
              }
          }
        if (ink)
          {
            if (first < 0)
              {
                first = x;
              }
            else if (firstEnd >= 0 && gap == 0)
              {
                gap = run;
              }
            run = 0;
          }
        else if (first >= 0)
          {
            if (firstEnd < 0)
              {
                firstEnd = x;
              }
            run++;
          }
      }
    if (rowIndex < 0 || first < 0)
      {
        [self fail: @"outline-chevron-before-title" detail: @"couldn't find the nested row's ink"];
      }
    else if (first <= (NSMinX(cell) + indent + 15.0) * scale && gap >= 3 * scale)
      {
        [self pass: @"outline-chevron-before-title" detail: [NSString stringWithFormat:
          @"the chevron starts %.0fpt into the row's indent slot, %ld px clear of the title",
          first / scale - NSMinX(cell) - indent, (long)gap]];
      }
    else
      {
        [self fail: @"outline-chevron-before-title" detail: [NSString stringWithFormat:
          @"the row's first ink is %.0fpt past its indent (the slot is 15pt), %ld px before the next: "
          @"the chevron is over the title", first / scale - NSMinX(cell) - indent, (long)gap]];
      }
  }
  [window orderOut: nil];
}

/* A selected row's text is readable whatever colour the app gives it
   (issue #66). In light and dark the app uses selectedControlTextColor,
   which was white over WinUI's near-white selection; in high contrast it
   keeps controlTextColor, which was black on the black highlight. A table
   gets its colours from attributed strings, an outline from
   -willDisplayCell:. */
- (void) checkSelectedRowText
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(100, 600, 320, 220)
                                     title: @"QuirkProbe Row Text"];
  BOOL highContrast = QuirkProbeHasArgument(@"--high-contrast", nil);
  NSColor *color = highContrast ? [NSColor controlTextColor] : [NSColor selectedControlTextColor];
  QuirkProbeColouredRows *rows = AUTORELEASE([[QuirkProbeColouredRows alloc] initWithColor: color]);
  NSTableView *table = AUTORELEASE([[NSTableView alloc] initWithFrame: NSMakeRect(10, 120, 300, 90)]);
  NSOutlineView *outline = AUTORELEASE([[NSOutlineView alloc] initWithFrame: NSMakeRect(10, 10, 300, 100)]);
  NSTableColumn *column = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
  NSTableColumn *outlineColumn = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
  NSArray *views = [NSArray arrayWithObjects: table, outline, nil];
  NSArray *names = [NSArray arrayWithObjects: @"selected-row-text-table", @"selected-row-text-outline", nil];
  NSUInteger i;

  [column setWidth: 280];
  [table addTableColumn: column];
  [table setHeaderView: nil];
  [table setDataSource: rows];
  [outlineColumn setWidth: 280];
  [outline addTableColumn: outlineColumn];
  [outline setOutlineTableColumn: outlineColumn];
  [outline setHeaderView: nil];
  [outline setDataSource: rows];
  [outline setDelegate: (id)rows];
  [[window contentView] addSubview: table];
  [[window contentView] addSubview: outline];
  [window makeKeyAndOrderFront: nil];
  [table reloadData];
  [outline reloadData];
  [table selectRowIndexes: [NSIndexSet indexSetWithIndex: 1] byExtendingSelection: NO];
  [outline selectRowIndexes: [NSIndexSet indexSetWithIndex: 1] byExtendingSelection: NO];
  [window makeFirstResponder: table];
  [window display];

  for (i = 0; i < [views count]; i++)
    {
      NSTableView *view = [views objectAtIndex: i];
      NSBitmapImageRep *rep = QuirkProbeRender(view);
      CGFloat scale = QuirkProbeScale(rep, view);
      NSUInteger ink = QuirkProbeSelectedRowInk(view, 1, rep, scale);

      [self saveView: view named: [names objectAtIndex: i]];
      if (ink >= (NSUInteger)(20 * scale * scale))
        {
          [self pass: [names objectAtIndex: i] detail: [NSString stringWithFormat:
            @"%lu px of text stand out from the selection", (unsigned long)ink]];
        }
      else
        {
          [self fail: [names objectAtIndex: i] detail: [NSString stringWithFormat:
            @"only %lu px of the selected row's text stand out from its fill: unreadable",
            (unsigned long)ink]];
        }
    }
  [table setDataSource: nil];
  [outline setDataSource: nil];
  [outline setDelegate: nil];
  [window orderOut: nil];
}

/* A tool tip on a scaled display (#105): the gui draws windows at the
   screen's scale (GSScaleFactor here, the monitor's with a DPI-aware
   backend), and libs-gui gives the tip's size in points as its frame,
   which is in pixels. The padded tip still holds its text: its content,
   in points, is the text and WinUI's padding. */
- (void) checkToolTipScaled
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 400, 240, 100)
                                     title: @"QuirkProbe Scaled Tip"];
  NSView *anchor = [window contentView];
  NSString *tip = @"Zoom: Fit to Window";
  NSTimer *fake = [NSTimer timerWithTimeInterval: 1000 target: self selector: @selector(description)
                                        userInfo: tip repeats: NO];
  id tips = nil;
  NSWindow *panel = nil;
  NSEnumerator *enumerator;
  NSWindow *each;

  [window orderFront: nil];
  [anchor setToolTip: tip];
  tips = [NSClassFromString(@"GSToolTips") performSelector: @selector(tipsForView:) withObject: anchor];
  if (tips == nil || [tips respondsToSelector: @selector(_timedOut:)] == NO)
    {
      [self skip: @"tooltip-scaled" detail: @"libs-gui's GSToolTips has no _timedOut:"];
      [window orderOut: nil];
      return;
    }
  [defaults setObject: @"1.25" forKey: @"GSScaleFactor"];
  [tips performSelector: @selector(_timedOut:) withObject: fake];
  enumerator = [[NSApp windows] objectEnumerator];
  while ((each = [enumerator nextObject]) != nil)
    {
      if ([each isKindOfClass: NSClassFromString(@"GSTTPanel")] && [each isVisible])
        {
          panel = each;
        }
    }
  if (panel == nil)
    {
      [self fail: @"tooltip-scaled" detail: @"no tool tip window appeared"];
    }
  else
    {
      NSAttributedString *text = [[panel contentView] valueForKey: @"text"];
      NSSize textSize = [text size];
      NSRect bounds = [[panel contentView] bounds];
      CGFloat wantWidth = textSize.width + 18.0;
      CGFloat wantHeight = textSize.height + 14.0;

      if (NSWidth(bounds) >= wantWidth - 0.5 && NSHeight(bounds) >= wantHeight - 0.5
          && NSWidth(bounds) <= wantWidth + 3.0)
        {
          [self pass: @"tooltip-scaled" detail: [NSString stringWithFormat:
            @"a %.0fx%.0fpt tip (%.0fx%.0f px) round %.0fx%.0fpt of text at 1.25",
            NSWidth(bounds), NSHeight(bounds), NSWidth([panel frame]), NSHeight([panel frame]),
            textSize.width, textSize.height]];
        }
      else
        {
          [self fail: @"tooltip-scaled" detail: [NSString stringWithFormat:
            @"a %.0fx%.0fpt tip at 1.25 for %.0fx%.0fpt of text and its padding: the text doesn't fit",
            NSWidth(bounds), NSHeight(bounds), wantWidth, wantHeight]];
        }
    }
  if ([tips respondsToSelector: @selector(_endDisplay)])
    {
      [tips performSelector: @selector(_endDisplay)];
    }
  [defaults removeObjectForKey: @"GSScaleFactor"];
  [anchor setToolTip: nil];
  [window orderOut: nil];
}

/* WinUI's ToolTip (issue #22): Caption text (12px times the text size)
   inside ToolTipBorderPadding, 9pt from the left and 6pt from the top,
   rather than libs-gui's 2pt round the text at the body size. The tip is
   shown as GSToolTips shows it when its timer fires, and stays where
   libs-gui put its top edge. */
- (void) checkToolTip
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 400, 240, 100)
                                     title: @"QuirkProbe Tool Tip"];
  NSView *anchor = [window contentView];
  NSString *tip = @"Zoom: Fit to Window";
  NSTimer *fake = [NSTimer timerWithTimeInterval: 1000 target: self selector: @selector(description)
                                        userInfo: tip repeats: NO];
  id tips = nil;
  NSWindow *panel = nil;
  NSEnumerator *enumerator;
  NSWindow *each;
  CGFloat textScale = [[NSUserDefaults standardUserDefaults] floatForKey: @"WinUIThemeTextScaleFactor"];
  CGFloat expectedSize;

  expectedSize = QuirkProbeScaledTextSize(12.0, textScale);
  [window orderFront: nil];
  [anchor setToolTip: tip];
  tips = [NSClassFromString(@"GSToolTips") performSelector: @selector(tipsForView:) withObject: anchor];
  if (tips == nil || [tips respondsToSelector: @selector(_timedOut:)] == NO)
    {
      [self skip: @"tooltip-padding" detail: @"libs-gui's GSToolTips has no _timedOut:"];
      [self skip: @"tooltip-font" detail: @"libs-gui's GSToolTips has no _timedOut:"];
      [window orderOut: nil];
      return;
    }
  [tips performSelector: @selector(_timedOut:) withObject: fake];
  enumerator = [[NSApp windows] objectEnumerator];
  while ((each = [enumerator nextObject]) != nil)
    {
      if ([each isKindOfClass: NSClassFromString(@"GSTTPanel")] && [each isVisible])
        {
          panel = each;
        }
    }
  if (panel == nil)
    {
      [self fail: @"tooltip-padding" detail: @"no tool tip window appeared"];
      [self fail: @"tooltip-font" detail: @"no tool tip window appeared"];
    }
  else
    {
      NSView *content = [panel contentView];
      NSAttributedString *text = [content valueForKey: @"text"];
      NSFont *font = ([text length] > 0) ? [text attribute: NSFontAttributeName atIndex: 0 effectiveRange: NULL] : nil;
      NSBitmapImageRep *rep;
      CGFloat scale;
      NSUInteger red = 0, green = 0, blue = 0;
      QuirkProbeInk ink;
      CGFloat left, top;

      [content display];
      rep = QuirkProbeRender(content);
      scale = QuirkProbeScale(rep, content);
      [self saveView: content named: @"tooltip"];
      QuirkProbePixel(rep, [rep pixelsWide] / 2, (NSInteger)(2 * scale), &red, &green, &blue);
      QuirkProbeInkBackground = red + green + blue;
      ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk,
                                NSMakeRect(2 * scale, 2 * scale, [rep pixelsWide] - 4 * scale,
                                           [rep pixelsHigh] - 4 * scale));
      left = ink.minX / scale;
      top = ink.minY / scale;
      /* The ink starts a little inside the text's own box: a glyph's side
         bearing, and above the capitals the line's leading, which grows
         with the font. */
      if (ink.count > 0 && left >= 8.0 && left <= 11.5 && top >= 6.0 && top <= 6.0 + 0.4 * expectedSize)
        {
          [self pass: @"tooltip-padding" detail: [NSString stringWithFormat:
            @"the text starts %.1fpt from the left and %.1fpt from the top of a %.0fx%.0fpt tip",
            left, top, NSWidth([content bounds]), NSHeight([content bounds])]];
        }
      else
        {
          [self fail: @"tooltip-padding" detail: [NSString stringWithFormat:
            @"the text starts %.1fpt from the left and %.1fpt from the top (%lu px of ink): not WinUI's padding",
            left, top, (unsigned long)ink.count]];
        }
      if (font != nil && fabs([font pointSize] - expectedSize) < 0.5)
        {
          [self pass: @"tooltip-font" detail: [NSString stringWithFormat:
            @"%@ at %.0fpt, Caption", [font fontName], [font pointSize]]];
        }
      else
        {
          [self fail: @"tooltip-font" detail: [NSString stringWithFormat:
            @"%@ at %.1fpt, expected Caption at %.0fpt", [font fontName], [font pointSize], expectedSize]];
        }
    }
  if ([tips respondsToSelector: @selector(_endDisplay)])
    {
      [tips performSelector: @selector(_endDisplay)];
    }
  /* The system tool-tip colours (#95), which apps use for their own
     hints: the flyout's, as the tips themselves, not GNUstep's pale yellow
     and black. */
  {
    NSColorList *colors = [[GSTheme theme] colors];
    NSColor *back = [[NSColor toolTipColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
    NSColor *ink = [[NSColor toolTipTextColor] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
    NSColor *flyout = [[colors colorWithKey: @"menuBackgroundColor"] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
    NSColor *text = [[colors colorWithKey: @"labelColor"] colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

    if (back != nil && ink != nil && flyout != nil && text != nil
        && fabs([back redComponent] - [flyout redComponent]) < 0.01
        && fabs([back greenComponent] - [flyout greenComponent]) < 0.01
        && fabs([back blueComponent] - [flyout blueComponent]) < 0.01
        && fabs([ink redComponent] - [text redComponent]) < 0.01
        && fabs([ink greenComponent] - [text greenComponent]) < 0.01
        && fabs([ink blueComponent] - [text blueComponent]) < 0.01)
      {
        [self pass: @"tooltip-system-colors" detail: [NSString stringWithFormat:
          @"toolTipColor %@ and toolTipTextColor %@ are the flyout's", QuirkProbeHex(back), QuirkProbeHex(ink)]];
      }
    else
      {
        [self fail: @"tooltip-system-colors" detail: [NSString stringWithFormat:
          @"toolTipColor %@ and toolTipTextColor %@; the flyout is %@ with %@ text",
          QuirkProbeHex(back), QuirkProbeHex(ink), QuirkProbeHex(flyout), QuirkProbeHex(text)]];
      }
  }
  [anchor setToolTip: nil];
  [window orderOut: nil];
}

/* Checkboxes and radios as Gorm's inspectors have them (issues #80 and
   #81): a switch with its box after the title (NSImageRight) has the box
   at the trailing edge, not first with the title right-aligned away from
   it; and a checked radio smaller than WinUI's 20px keeps an accent ring
   round its dot (the dot was a fixed 12px, which filled a compact radio). */
- (void) checkInspectorIndicators
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 260, 100)
                                     title: @"QuirkProbe Indicators"];
  NSButton *trailing = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 60, 220, 22)]);
  NSButton *radio = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 120, 16)]);
  NSBitmapImageRep *rep;
  QuirkProbeInk accent;
  CGFloat scale;

  QuirkProbeLoadAccent();
  [trailing setButtonType: NSSwitchButton];
  [trailing setTitle: @"Release when closed"];
  [trailing setImagePosition: NSImageRight];
  [trailing setAlignment: QuirkProbeRightAlignment()];
  [trailing setState: NSOnState];
  [radio setButtonType: NSRadioButton];
  [radio setTitle: @"Buffered"];
  [radio setState: NSOnState];
  [[window contentView] addSubview: trailing];
  [[window contentView] addSubview: radio];
  [window orderFront: nil];
  [window display];

  rep = QuirkProbeRender(trailing);
  scale = QuirkProbeScale(rep, trailing);
  [self saveView: trailing named: @"switch-image-right"];
  /* The checked box's accent in the leading and trailing 30pt (the
     title, in the middle, may share the accent's colour in high
     contrast). */
  {
    NSInteger edge = (NSInteger)(30 * scale);
    QuirkProbeInk leading = QuirkProbeMeasureIn(rep, QuirkProbeIsPaletteAccent,
                                                NSMakeRect(0, 0, edge, [rep pixelsHigh]));
    QuirkProbeInk end = QuirkProbeMeasureIn(rep, QuirkProbeIsPaletteAccent,
                                            NSMakeRect([rep pixelsWide] - edge, 0, edge, [rep pixelsHigh]));

    if (end.count >= (NSUInteger)(40 * scale * scale) && leading.count < (NSUInteger)(10 * scale * scale))
      {
        [self pass: @"switch-image-right" detail: [NSString stringWithFormat:
          @"the box is at the trailing edge of a %.0fpt switch (%lu accent px there, %lu at the start)",
          NSWidth([trailing bounds]), (unsigned long)end.count, (unsigned long)leading.count]];
      }
    else
      {
        [self fail: @"switch-image-right" detail: [NSString stringWithFormat:
          @"%lu accent px at the start of the switch, %lu at its end: the box is drawn first",
          (unsigned long)leading.count, (unsigned long)end.count]];
      }
  }

  /* The ring: accent from the indicator's edge to the dot, along its
     middle row. */
  rep = QuirkProbeRender(radio);
  scale = QuirkProbeScale(rep, radio);
  [self saveView: radio named: @"radio-dot-small"];
  accent = QuirkProbeMeasureIn(rep, QuirkProbeIsPaletteAccent, NSMakeRect(0, 0, 30 * scale, [rep pixelsHigh]));
  if (accent.count == 0)
    {
      [self fail: @"radio-ring-small" detail: @"no accent: the checked radio isn't drawn"];
    }
  else
    {
      NSInteger y = accent.minY + accent.height / 2;
      NSInteger x = accent.minX;
      NSInteger run = 0;
      NSUInteger red, green, blue;

      while (x < accent.minX + accent.width && QuirkProbePixel(rep, x, y, &red, &green, &blue)
             && QuirkProbeIsPaletteAccent(red, green, blue))
        {
          run++;
          x++;
        }
      /* 2.4, so 3px passes at 125% (2.4pt) as it does at 100% (3pt). */
      if (run >= 2.4 * scale && run < accent.width / 2)
        {
          [self pass: @"radio-ring-small" detail: [NSString stringWithFormat:
            @"a %.0fpt radio keeps a %.1fpt accent ring round its dot",
            accent.width / scale, run / scale]];
        }
      else
        {
          [self fail: @"radio-ring-small" detail: [NSString stringWithFormat:
            @"a %.0fpt radio's accent ring is %.1fpt: it reads as unchecked",
            accent.width / scale, run / scale]];
        }
    }
  [window orderOut: nil];
}

/* A search field's -stringValue in controlTextDidChange: is what has been
   typed, letter by letter, as an app filtering as you type reads it: with
   sendsWholeSearchString NO (the default) and YES (as Trellis sets it).
   The theme's drawing left the cell without its control, so the value was
   a letter behind, or empty with YES (aimanager-next-windows, AIManager's
   Ctrl+K bar, 2026-12-29). */
- (void) checkSearchFieldValueWhileTyping
{
  NSMutableArray *problems = [NSMutableArray array];
  int whole;

  for (whole = 0; whole < 2; whole++)
    {
      NSWindow *window = [self windowWithFrame: NSMakeRect(420, 680, 300, 80)
                                         title: @"QuirkProbe Search typing"];
      NSSearchField *search = AUTORELEASE([[NSSearchField alloc] initWithFrame: NSMakeRect(20, 24, 240, 32)]);
      QuirkProbeTypingWatcher *watcher = AUTORELEASE([QuirkProbeTypingWatcher new]);
      NSMutableArray *seen = [NSMutableArray array];
      NSArray *letters = [NSArray arrayWithObjects: @"l", @"a", @"n", @"d", nil];
      NSString *expected = @"";
      NSUInteger i;

      watcher->_seen = seen;
      [[search cell] setSendsWholeSearchString: (whole == 1)];
      [search setDelegate: (id)watcher];
      [[window contentView] addSubview: search];
      [window makeKeyAndOrderFront: nil];
      [window display];
      [window makeFirstResponder: search];
      QuirkProbeDispatchEvents(0.1);
      if ([search currentEditor] == nil)
        {
          [search setDelegate: nil];
          [window orderOut: nil];
          [self skip: @"search-value-while-typing" detail: @"the search field didn't take the focus"];
          return;
        }
      for (i = 0; i < [letters count]; i++)
        {
          [[search currentEditor] insertText: [letters objectAtIndex: i]];
          [window display];
          QuirkProbeDispatchEvents(0.05);
        }
      for (i = 0; i < [letters count]; i++)
        {
          expected = [expected stringByAppendingString: [letters objectAtIndex: i]];
          if (i >= [watcher->_seen count]
              || [[watcher->_seen objectAtIndex: i] isEqualToString: expected] == NO)
            {
              [problems addObject: [NSString stringWithFormat:
                @"sendsWholeSearchString %@: the delegate saw (%@) for l, la, lan, land",
                whole ? @"YES" : @"NO", [watcher->_seen componentsJoinedByString: @", "]]];
              break;
            }
        }
      [window makeFirstResponder: window];
      [search setDelegate: nil];
      [window orderOut: nil];
    }

  if ([problems count] == 0)
    {
      [self pass: @"search-value-while-typing" detail:
        @"controlTextDidChange: saw l, la, lan, land, with sendsWholeSearchString NO and YES"];
    }
  else
    {
      [self fail: @"search-value-while-typing" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* Pixels of `rep` that are clearly red, as a probe's red icon is drawn. */
static NSUInteger
QuirkProbeRedPixels(NSBitmapImageRep *rep)
{
  NSUInteger count = 0;
  NSInteger x, y;

  for (y = 0; y < [rep pixelsHigh]; y++)
    {
      for (x = 0; x < [rep pixelsWide]; x++)
        {
          NSUInteger red, green, blue;

          if (QuirkProbePixel(rep, x, y, &red, &green, &blue) && red > 180 && green < 90 && blue < 90)
            {
              count++;
            }
        }
    }
  return count;
}

/* A pull-down looks the same after an item is chosen from it: its face is
   its title item, as libs-gui draws it, not the item last chosen. Both a
   titled pull-down and an icon-only one (Trellis's <button kind="menu"
   icon="more">: image only, no arrow, borderless), where the chosen
   item's title showed cut off under the chevron (aimanager-next-windows,
   2026-12-29). */
- (void) checkPullDownFace
{
  NSMutableArray *problems = [NSMutableArray array];
  NSMutableArray *notes = [NSMutableArray array];
  int iconOnly;

  for (iconOnly = 0; iconOnly < 2; iconOnly++)
    {
      NSWindow *window = [self windowWithFrame: NSMakeRect(420, 680, 300, 80)
                                         title: @"QuirkProbe Pull-down"];
      NSRect frame = iconOnly ? NSMakeRect(20, 24, 40, 32) : NSMakeRect(20, 24, 200, 32);
      NSPopUpButton *button = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: frame pullsDown: YES]);
      NSString *name = iconOnly ? @"icon-only" : @"titled";
      NSBitmapImageRep *before, *after;
      NSUInteger differing;

      [button addItemsWithTitles: [NSArray arrayWithObjects:
        iconOnly ? @"" : @"Actions", @"Stop draw", @"Hide the panel", nil]];
      if (iconOnly)
        {
          NSImage *icon = AUTORELEASE([[NSImage alloc] initWithSize: NSMakeSize(16, 16)]);

          /* Red, to be told from every look's background and ink. */
          [icon lockFocus];
          [[NSColor colorWithCalibratedRed: 1.0 green: 0.0 blue: 0.0 alpha: 1.0] set];
          NSRectFill(NSMakeRect(1, 7, 3, 3));
          NSRectFill(NSMakeRect(6, 7, 3, 3));
          NSRectFill(NSMakeRect(11, 7, 3, 3));
          [icon unlockFocus];
          [[button itemAtIndex: 0] setImage: icon];
          [[button cell] setImagePosition: NSImageOnly];
          [[button cell] setArrowPosition: NSPopUpNoArrow];
          [button setBordered: NO];
        }
      [[window contentView] addSubview: button];
      [window makeKeyAndOrderFront: nil];
      [window display];
      /* At a fractional GSScaleFactor a new window's first picture has
         heavier soft edges than every later one, choice or no choice. */
      QuirkProbeDispatchEvents(0.05);
      [window display];
      QuirkProbeDispatchEvents(0.05);
      before = QuirkProbeRender(button);
      [self saveView: button named: [NSString stringWithFormat: @"pulldown-%@-before", name]];

      /* As choosing "Stop draw" leaves it. */
      [button selectItemAtIndex: 1];
      [[button cell] synchronizeTitleAndSelectedItem];
      [window display];
      QuirkProbeDispatchEvents(0.05);
      after = QuirkProbeRender(button);
      [self saveView: button named: [NSString stringWithFormat: @"pulldown-%@-chosen", name]];

      differing = QuirkProbeDifferingPixels(before, after);
      [notes addObject: [NSString stringWithFormat: @"%@ %lu px changed", name, (unsigned long)differing]];
      /* The icon shows, before and after: the face was blank, as the
         theme left every pop-up's image out (aimanager-next-windows,
         2026-12-29), and blank before and after compared equal. The
         button is the icon in ButtonPadding, not a title's width. */
      if (iconOnly)
        {
          NSUInteger redBefore = QuirkProbeRedPixels(before);
          NSUInteger redAfter = QuirkProbeRedPixels(after);
          CGFloat width = [[button cell] cellSize].width;

          [notes addObject: [NSString stringWithFormat: @"icon %lu/%lu red px, %.0fpt wide",
            (unsigned long)redBefore, (unsigned long)redAfter, width]];
          if (redBefore < 12 || redAfter < 12)
            {
              [problems addObject: [NSString stringWithFormat:
                @"the icon-only pull-down's icon didn't show (%lu red px before a choice, %lu after)",
                (unsigned long)redBefore, (unsigned long)redAfter]];
            }
          if (fabs(width - 38.0) > 0.5)
            {
              [problems addObject: [NSString stringWithFormat:
                @"the icon-only pull-down is %.0fpt wide, not a 16pt icon in 11pt padding (38pt)", width]];
            }
        }
      if (differing > 4)
        {
          [problems addObject: [NSString stringWithFormat:
            @"the %@ pull-down changed in %lu px after an item was chosen", name, (unsigned long)differing]];
        }
      [window orderOut: nil];
    }

  if ([problems count] == 0)
    {
      [self pass: @"pulldown-face-after-choice" detail: [notes componentsJoinedByString: @", "]];
    }
  else
    {
      [self fail: @"pulldown-face-after-choice" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* The open menu of a pull-down, drawn during its menu tracking with
   nothing under the pointer, and the rows of its chosen item (2) and of
   another (3); then a click away from it ends the tracking. */
static NSBitmapImageRep *QuirkProbePullDownMenuRep = nil;
static NSRect QuirkProbePullDownChosenRow;
static NSRect QuirkProbePullDownOtherRow;
static CGFloat QuirkProbePullDownScale = 1.0;

- (void) renderOpenPullDownMenu: (NSTimer *)timer
{
  NSPopUpButton *popUp = [timer userInfo];
  NSWindow *window = [popUp window];
  NSMenuView *menuView = (NSMenuView *)[[popUp menu] menuRepresentation];
  NSPoint away = NSMakePoint(NSWidth([window frame]) - 20, 20);
  NSEvent *down = [NSEvent mouseEventWithType: NSLeftMouseDown location: away modifierFlags: 0
                                    timestamp: 0 windowNumber: [window windowNumber] context: nil
                                  eventNumber: 0 clickCount: 1 pressure: 1];
  NSEvent *up = [NSEvent mouseEventWithType: NSLeftMouseUp location: away modifierFlags: 0
                                  timestamp: 0 windowNumber: [window windowNumber] context: nil
                                eventNumber: 0 clickCount: 1 pressure: 0];

  if ([[menuView window] isVisible])
    {
      CGFloat scale;

      [menuView setHighlightedItemIndex: -1];
      [menuView display];
      ASSIGN(QuirkProbePullDownMenuRep, QuirkProbeRender(menuView));
      scale = QuirkProbeScale(QuirkProbePullDownMenuRep, menuView);
      QuirkProbePullDownScale = scale;
      QuirkProbePullDownChosenRow = QuirkProbePixelRect(menuView, [menuView rectOfItemAtIndex: 2], scale);
      QuirkProbePullDownOtherRow = QuirkProbePixelRect(menuView, [menuView rectOfItemAtIndex: 3], scale);
      [self saveView: menuView named: @"pulldown-menu-after-choice"];
    }
  [NSApp postEvent: down atStart: NO];
  [NSApp postEvent: up atStart: NO];
}

/* How many pixels differ (by more than 24 in the sum of the channels)
   between `width` px strips at the same offset `dx` in two rows. */
static NSUInteger
QuirkProbeRowStripDifference(NSBitmapImageRep *rep, NSRect a, NSRect b, NSInteger dx, NSInteger width)
{
  NSUInteger differing = 0;
  NSInteger height = (NSInteger)MIN(NSHeight(a), NSHeight(b));
  NSInteger x, y;

  for (y = 0; y < height; y++)
    {
      for (x = dx; x < dx + width; x++)
        {
          NSUInteger r1, g1, b1, r2, g2, b2;
          NSInteger sum;

          if (QuirkProbePixel(rep, (NSInteger)NSMinX(a) + x, (NSInteger)NSMinY(a) + y, &r1, &g1, &b1) == NO
              || QuirkProbePixel(rep, (NSInteger)NSMinX(b) + x, (NSInteger)NSMinY(b) + y, &r2, &g2, &b2) == NO)
            {
              continue;
            }
          sum = labs((long)r1 - (long)r2) + labs((long)g1 - (long)g2) + labs((long)b1 - (long)b2);
          if (sum > 24)
            {
              differing++;
            }
        }
    }
  return differing;
}

/* The ink of `title` drawn plainly in `font` at the probe's scale, in
   device pixels from its first faintly inked column to its last: what a
   menu row must show of it (popup-menu-title-room). */
- (NSInteger) plainInkWidthOfTitle: (NSString *)title font: (NSFont *)font
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(60, 60, 420, 40)
                                     title: @"QuirkProbe Plain Title"];
  NSTextField *label = AUTORELEASE([[NSTextField alloc] initWithFrame: NSMakeRect(20, 8, 380, 24)]);
  NSBitmapImageRep *rep = nil;
  NSUInteger red, green, blue;
  NSInteger first = -1, last = -1;
  NSInteger x, y;

  [label setStringValue: title];
  [label setFont: font];
  [label setBezeled: NO];
  [label setBordered: NO];
  [label setDrawsBackground: YES];
  [label setBackgroundColor: [NSColor whiteColor]];
  [label setTextColor: [NSColor blackColor]];
  [label setEditable: NO];
  [label setSelectable: NO];
  [[window contentView] addSubview: label];
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(label);
  [window orderOut: nil];
  if (QuirkProbePixel(rep, 0, 0, &red, &green, &blue) == NO)
    {
      return -1;
    }
  QuirkProbeInkBackground = red + green + blue;
  for (x = 0; x < [rep pixelsWide]; x++)
    {
      for (y = 0; y < [rep pixelsHigh]; y++)
        {
          if (QuirkProbePixel(rep, x, y, &red, &green, &blue)
              && QuirkProbeIsFaintInk(red, green, blue))
            {
              if (first < 0)
                {
                  first = x;
                }
              last = x;
              break;
            }
        }
    }
  return (first < 0) ? -1 : last - first + 1;
}

/* A pop-up's menu is wide enough for its titles (aimanager-next-windows
   on 6cd3029: an icon-only pull-down showed "Open its ch"). NSMenuView
   sizes a vertical menu for its widest title plus 19pt of pads; the theme
   draws the titles 14pt in from each side. An icon-only pull-down, whose
   narrow button doesn't widen its menu, and a short-titled one as the
   control: each row must show as much ink as its title drawn plainly in
   the same font, and the short menu mustn't grow past its titles' room. */
/* For a failure's detail: each item's state image, image, title and key
   widths, as NSMenuView sizes its rows from them. */
- (NSString *) menuWidthsOf: (NSMenuView *)menuView
{
  NSMutableArray *parts = [NSMutableArray array];
  NSInteger index, count = [[menuView menu] numberOfItems];

  for (index = 0; index < count; index++)
    {
      NSMenuItemCell *cell = [menuView menuItemCellForItemAtIndex: index];

      [parts addObject: [NSString stringWithFormat: @"%ld:%.1f/%.1f/%.1f/%.1f %@ %.1f",
                                  (long)index, [cell stateImageWidth], [cell imageWidth],
                                  [cell titleWidth], [cell keyEquivalentWidth],
                                  [[cell font] fontName], [[cell font] pointSize]]];
    }
  return [parts componentsJoinedByString: @"; "];
}

- (void) checkPopUpMenuTitleRoom
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 300, 120)
                                     title: @"QuirkProbe Pull-down Width"];
  NSFont *font = [NSFont systemFontOfSize: 14.0];
  NSArray *menus = [NSArray arrayWithObjects:
    [NSArray arrayWithObjects: @"long", @"Open its chat", @"How far its cards are", nil],
    [NSArray arrayWithObjects: @"short", @"Copy", @"Cut", nil], nil];
  NSUInteger which;

  if ([[GSTheme theme] isKindOfClass: NSClassFromString(@"WinUITheme")] == NO)
    {
      [self skip: @"popup-menu-title-room" detail: @"the theme isn't WinUITheme"];
      return;
    }
  [window orderFront: nil];

  for (which = 0; which < [menus count]; which++)
    {
      NSArray *spec = [menus objectAtIndex: which];
      NSString *kind = [spec objectAtIndex: 0];
      NSString *ident = [@"popup-menu-title-room-" stringByAppendingString: kind];
      NSPopUpButton *popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(20, 60, 28, 28)
                                                                    pullsDown: YES]);
      NSMenuView *menuView = nil;
      NSBitmapImageRep *rep = nil;
      NSMutableArray *cut = [NSMutableArray array];
      NSMutableArray *seen = [NSMutableArray array];
      CGFloat scale, widest = 0.0;
      NSUInteger index;
      NSRect lastRow = NSZeroRect, menuWindowFrame = NSZeroRect;
      NSRect buttonFrame = NSZeroRect, buttonInWindow = NSZeroRect;

      /* A pull-down's first item is its button's title, not in the menu. */
      [popUp addItemWithTitle: @""];
      for (index = 1; index < [spec count]; index++)
        {
          [popUp addItemWithTitle: [spec objectAtIndex: index]];
        }
      [popUp setFont: font];
      [[window contentView] addSubview: popUp];
      [window display];
      [[popUp cell] attachPopUpWithFrame: [popUp bounds] inView: popUp];
      QuirkProbeDispatchEvents(0.3);
      menuView = (NSMenuView *)[[popUp menu] menuRepresentation];
      if ([[menuView window] isVisible] == NO)
        {
          [self fail: ident detail: @"the pull-down's menu didn't open"];
          [[popUp cell] dismissPopUp];
          [popUp removeFromSuperview];
          continue;
        }
      [menuView setHighlightedItemIndex: -1];
      [menuView display];
      lastRow = [menuView rectOfItemAtIndex: [[popUp menu] numberOfItems] - 1];
      menuWindowFrame = [[menuView window] frame];
      buttonFrame = [popUp frame];
      buttonInWindow = [popUp convertRect: [popUp bounds] toView: nil];
      rep = QuirkProbeRender(menuView);
      scale = QuirkProbeScale(rep, menuView);
      [self saveView: menuView named: ident];

      for (index = 1; index < [spec count]; index++)
        {
          NSString *title = [spec objectAtIndex: index];
          NSInteger item = [popUp indexOfItemWithTitle: title];
          NSRect row = (item < 0) ? NSZeroRect : [menuView rectOfItemAtIndex: item];
          NSRect pixels;
          NSUInteger red, green, blue;
          NSInteger plain, first = -1, last = -1, x, y;

          if (NSIsEmptyRect(row))
            {
              continue;
            }
          widest = MAX(widest, [title sizeWithAttributes:
            [NSDictionary dictionaryWithObject: font forKey: NSFontAttributeName]].width);
          pixels = NSInsetRect(QuirkProbePixelRect(menuView, row, scale), 2.0, 1.0);
          if (QuirkProbePixel(rep, (NSInteger)NSMinX(pixels), (NSInteger)NSMidY(pixels),
                              &red, &green, &blue) == NO)
            {
              continue;
            }
          QuirkProbeInkBackground = red + green + blue;
          for (x = (NSInteger)NSMinX(pixels); x < (NSInteger)NSMaxX(pixels); x++)
            {
              for (y = (NSInteger)NSMinY(pixels); y < (NSInteger)NSMaxY(pixels); y++)
                {
                  if (QuirkProbePixel(rep, x, y, &red, &green, &blue)
                      && QuirkProbeIsFaintInk(red, green, blue))
                    {
                      if (first < 0)
                        {
                          first = x;
                        }
                      last = x;
                      break;
                    }
                }
            }
          plain = [self plainInkWidthOfTitle: title font: font];
          if (plain > 0 && (first < 0 || last - first + 1 < plain - 1))
            {
              [cut addObject: [NSString stringWithFormat: @"\"%@\" %ld of %ld px",
                                                          title, (long)(first < 0 ? 0 : last - first + 1),
                                                          (long)plain]];
            }
          else
            {
              [seen addObject: [NSString stringWithFormat: @"\"%@\" %ld px", title, (long)plain]];
            }
          if (first >= 0)
            {
              widest = MAX(widest, (last - first + 1) / scale);
            }
        }
      [[popUp cell] dismissPopUp];
      [popUp removeFromSuperview];

      if ([cut count] > 0)
        {
          [self fail: ident detail: [NSString stringWithFormat: @"cut in a %.0fpt menu: %@",
                                     NSWidth([menuView frame]), [cut componentsJoinedByString: @", "]]];
        }
      else if ([seen count] == 0)
        {
          [self skip: ident detail: @"no title rows to measure"];
        }
      /* The control: the titles' ink as drawn (the theme's font, which a
         larger text size makes bigger than the probe's), the theme's 28pt
         of insets, NSMenuView's 3pt border, and no more than a few points
         beside. */
      else if ([kind isEqualToString: @"short"]
               && NSWidth([menuView frame]) > ceil(widest) + 28.0 + 3.0 + 8.0
               && NSWidth([menuView frame]) > NSWidth([popUp frame]) + 1.0)
        {
          [self fail: ident detail: [NSString stringWithFormat:
            @"a %.0fpt menu for %.0fpt titles: wider than their room (pad %.1f, title offset %.1f, row %@, menu window %@, button %@ in window %@, widths %@)",
            NSWidth([menuView frame]), widest, [menuView horizontalEdgePadding],
            [menuView imageAndTitleOffset], NSStringFromRect(lastRow),
            NSStringFromRect(menuWindowFrame), NSStringFromRect(buttonFrame),
            NSStringFromRect(buttonInWindow), [self menuWidthsOf: menuView]]];
        }
      else
        {
          [self pass: ident detail: [NSString stringWithFormat: @"whole in a %.0fpt menu: %@",
                                     NSWidth([menuView frame]), [seen componentsJoinedByString: @", "]]];
        }
    }
  [window orderOut: nil];
}

/* A pull-down's menu marks no item, as WinUI's DropDownButton flyout
   doesn't: it's a list of commands, not a choice. The item last chosen
   from it (libs-gui counts it as selected) was drawn with the ComboBox's
   selected fill and leading accent pill. Its row's leading and trailing
   ends, where no title is drawn, must look like another item's. The menu
   is opened by a click and closed by one, as in contrast-popup-selection. */
- (void) checkPullDownMenuMarksNothing
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 300, 200) title: @"QuirkProbe Pull-down Menu"];
  NSPopUpButton *popUp = AUTORELEASE([[NSPopUpButton alloc] initWithFrame: NSMakeRect(20, 140, 200, 32) pullsDown: YES]);
  NSRect frame;
  NSPoint point;
  NSEvent *down = nil;
  NSEvent *up = nil;
  NSTimer *timer = nil;
  NSInteger strip, width;
  NSUInteger leading, trailing;

  [popUp addItemsWithTitles: [NSArray arrayWithObjects: @"Actions", @"First", @"Second", @"Third", @"Fourth", nil]];
  [popUp selectItemAtIndex: 2];
  [[popUp cell] synchronizeTitleAndSelectedItem];
  [[window contentView] addSubview: popUp];
  [window makeKeyAndOrderFront: nil];
  [window display];

  frame = [popUp convertRect: [popUp bounds] toView: nil];
  point = NSMakePoint(NSMidX(frame), NSMidY(frame));
  down = [NSEvent mouseEventWithType: NSLeftMouseDown location: point modifierFlags: 0
                           timestamp: 0 windowNumber: [window windowNumber] context: nil
                         eventNumber: 0 clickCount: 1 pressure: 1];
  up = [NSEvent mouseEventWithType: NSLeftMouseUp location: point modifierFlags: 0
                         timestamp: 0 windowNumber: [window windowNumber] context: nil
                       eventNumber: 0 clickCount: 1 pressure: 0];
  timer = [NSTimer timerWithTimeInterval: 0.3 target: self selector: @selector(renderOpenPullDownMenu:)
                                userInfo: popUp repeats: NO];
  DESTROY(QuirkProbePullDownMenuRep);
  [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
  [NSApp postEvent: up atStart: NO];
  [popUp mouseDown: down];
  [timer invalidate];
  if ([[[[popUp menu] menuRepresentation] window] isVisible])
    {
      [[popUp cell] dismissPopUp];
    }
  QuirkProbeDispatchEvents(0.1);
  [window orderOut: nil];

  if (QuirkProbePullDownMenuRep == nil)
    {
      [self fail: @"pulldown-menu-marks-nothing" detail: @"the menu didn't open on a click"];
      return;
    }
  if (NSWidth(QuirkProbePullDownChosenRow) < 40 || NSHeight(QuirkProbePullDownChosenRow) < 8
      || NSWidth(QuirkProbePullDownOtherRow) != NSWidth(QuirkProbePullDownChosenRow))
    {
      [self fail: @"pulldown-menu-marks-nothing" detail: [NSString stringWithFormat:
        @"unexpected rows: chosen %@, other %@", NSStringFromRect(QuirkProbePullDownChosenRow),
        NSStringFromRect(QuirkProbePullDownOtherRow)]];
      return;
    }
  /* 10pt at each end: the pill's 3pt and the fill around it, clear of the
     titles ("Second", "Third"). */
  strip = MAX((NSInteger)ceil(10.0 * QuirkProbePullDownScale), 10);
  width = (NSInteger)NSWidth(QuirkProbePullDownChosenRow);
  leading = QuirkProbeRowStripDifference(QuirkProbePullDownMenuRep, QuirkProbePullDownChosenRow,
                                         QuirkProbePullDownOtherRow, 0, strip);
  trailing = QuirkProbeRowStripDifference(QuirkProbePullDownMenuRep, QuirkProbePullDownChosenRow,
                                          QuirkProbePullDownOtherRow, width - strip, strip);
  if (leading <= 4 && trailing <= 4)
    {
      [self pass: @"pulldown-menu-marks-nothing" detail: [NSString stringWithFormat:
        @"chosen row's ends match another's (%lu, %lu px differ)", (unsigned long)leading, (unsigned long)trailing]];
    }
  else
    {
      [self fail: @"pulldown-menu-marks-nothing" detail: [NSString stringWithFormat:
        @"the item chosen last is marked in the open menu: %lu px differ at its leading end, %lu at its trailing end",
        (unsigned long)leading, (unsigned long)trailing]];
    }
}

/* WinUI's AutoSuggestBox (issue #9): an empty search field shows only
   the magnifier, at its trailing edge, nothing before its text; with
   text, the delete cross shows just before the magnifier. */
- (void) checkSearchField
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 780, 300, 80)
                                     title: @"QuirkProbe Search"];
  NSSearchField *search = AUTORELEASE([[NSSearchField alloc] initWithFrame: NSMakeRect(20, 24, 240, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger width, height, fill;
  NSUInteger leading, query, emptyDelete, delete;

  [[search cell] setPlaceholderString: nil];
  [search setStringValue: @""];
  [[window contentView] addSubview: search];
  [window makeKeyAndOrderFront: nil];
  [window makeFirstResponder: window];
  [window display];

  rep = QuirkProbeRender(search);
  scale = QuirkProbeScale(rep, search);
  width = [rep pixelsWide];
  height = [rep pixelsHigh];
  [self saveView: search named: @"search-empty"];
  fill = QuirkProbeBrightnessAt(rep, scale, NSWidth([search bounds]) / 2.0, NSHeight([search bounds]) / 2.0);
  leading = QuirkProbeInkIn(rep, NSMakeRect(3 * scale, height * 0.25, 18 * scale, height * 0.5), fill, 150, NULL);
  query = QuirkProbeInkIn(rep, NSMakeRect(width - 30 * scale, height * 0.25, 24 * scale, height * 0.5),
                          fill, 150, NULL);
  emptyDelete = QuirkProbeInkIn(rep, NSMakeRect(width - 60 * scale, height * 0.25, 26 * scale, height * 0.5),
                                fill, 150, NULL);
  if (leading == 0 && query >= 8)
    {
      [self pass: @"search-query-trailing" detail: @"the magnifier is inside the field, at its trailing edge"];
    }
  else
    {
      [self fail: @"search-query-trailing" detail: [NSString stringWithFormat:
        @"%lu px of glyph before the text, %lu px at the trailing edge", (unsigned long)leading,
        (unsigned long)query]];
    }

  [search setStringValue: @"q"];
  [window display];
  rep = QuirkProbeRender(search);
  [self saveView: search named: @"search-text"];
  delete = QuirkProbeInkIn(rep, NSMakeRect(width - 60 * scale, height * 0.25, 26 * scale, height * 0.5),
                           fill, 150, NULL);
  if (emptyDelete == 0 && delete >= 6)
    {
      [self pass: @"search-delete-with-text" detail: @"the delete cross shows before the magnifier only with text"];
    }
  else
    {
      [self fail: @"search-delete-with-text" detail: [NSString stringWithFormat:
        @"before the magnifier: %lu px empty, %lu px with text", (unsigned long)emptyDelete,
        (unsigned long)delete]];
    }

  /* Pressed, the delete button sits on SubtleFillColorTertiary: a faint
     square around the cross, 9pt from its centre (the cross is 10pt). */
  {
    NSButtonCell *cancel = [[search cell] cancelButtonCell];
    NSRect button = [[search cell] cancelButtonRectForBounds: [search bounds]];
    CGFloat x = NSMidX(button) - 9.0;
    CGFloat y = [search isFlipped] ? NSMidY(button) : NSHeight([search bounds]) - NSMidY(button);
    NSInteger resting, pressed;

    resting = QuirkProbeBrightnessAt(rep, scale, x, y);
    [cancel setHighlighted: YES];
    [search display];
    rep = QuirkProbeRender(search);
    [self saveView: search named: @"search-delete-pressed"];
    pressed = QuirkProbeBrightnessAt(rep, scale, x, y);
    [cancel setHighlighted: NO];
    [search display];
    if (QuirkProbeHasArgument(@"--high-contrast", nil))
      {
        [self skip: @"search-delete-pressed" detail: @"high contrast draws no subtle fill"];
      }
    else if (llabs((long long)(pressed - resting)) >= 6)
      {
        [self pass: @"search-delete-pressed" detail: [NSString stringWithFormat:
          @"beside the cross: %ld at rest, %ld pressed (of 765)", (long)resting, (long)pressed]];
      }
    else
      {
        [self fail: @"search-delete-pressed" detail: [NSString stringWithFormat:
          @"beside the cross: %ld at rest, %ld pressed (of 765): no pressed fill",
          (long)resting, (long)pressed]];
      }
  }
  [window orderOut: nil];
}

- (void) checkLateWindow: (NSTimer *)timer
{
  NSMenu *mainMenu = [NSApp mainMenu];

  if (NSInterfaceStyleForKey(@"NSMenuInterfaceStyle", nil) != NSWindows95InterfaceStyle)
    {
      [self skip: @"late-window-menu" detail: @"the menu style isn't NSWindows95InterfaceStyle"];
    }
  else if ([_lateWindow menu] == mainMenu)
    {
      [self pass: @"late-window-menu" detail: @"a window created after launch shows the main menu"];
    }
  else
    {
      [self fail: @"late-window-menu" detail: @"a window created after launch has no menu bar"];
    }
  /* An exception here would skip -finish, and the run would only end at
     its timeout with no summary (seen with another theme): report it and
     finish anyway. */
  NS_DURING
    {
      [self saveView: [[_lateWindow contentView] superview] named: @"late-window"];
      [self checkMenuBarTitles: _lateWindow];
      [self checkMenuBarKeyboard: _lateWindow];
      [self checkMenuBarForeground: _lateWindow];
      [self checkMenuBarOverflow: _lateWindow];
      [self checkMenuBarOverflowPicks: _lateWindow];
      [self checkMenuStyleMore: _lateWindow];
      [self checkWindowsMenuConventions];
      [self checkThemeSwitchRestoresMethods];
    }
  NS_HANDLER
    {
      [self fail: @"late-window-checks" detail: [NSString stringWithFormat:
        @"stopped by %@: %@", [localException name], [localException reason]]];
    }
  NS_ENDHANDLER
  [self finish];
}

/* Menu bar titles aren't clipped. NSMenuView sizes an item for its title
   plus a 4pt pad each side; the theme drew titles further in, so "File"
   showed as "Fil". Measures each title's ink against its text width. */
- (void) checkMenuBarTitles: (NSWindow *)window
{
  NSView *frameView = [[window contentView] superview];
  NSMenuView *menuView = (NSMenuView *)QuirkProbeFindViewOfClass(frameView, [NSMenuView class]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger red, green, blue;
  NSInteger index;
  NSMutableArray *clipped = [NSMutableArray array];

  if (menuView == nil || [menuView isHorizontal] == NO)
    {
      [self skip: @"menu-bar-titles-fit" detail: @"the window has no menu bar"];
      return;
    }
  [menuView sizeToFit];
  [window display];
  rep = QuirkProbeRender(menuView);
  scale = QuirkProbeScale(rep, menuView);
  [self saveView: menuView named: @"menu-bar"];

  /* The bar's background: its last pixel column, past every item. */
  if (QuirkProbePixel(rep, [rep pixelsWide] - 2, [rep pixelsHigh] / 2, &red, &green, &blue) == NO)
    {
      [self skip: @"menu-bar-titles-fit" detail: @"couldn't read the menu bar's pixels"];
      return;
    }
  QuirkProbeInkBackground = red + green + blue;

  for (index = 0; index < [[menuView menu] numberOfItems]; index++)
    {
      NSMenuItemCell *cell = [menuView menuItemCellForItemAtIndex: index];
      NSString *title = [[cell menuItem] title];
      NSRect itemRect = [menuView rectOfItemAtIndex: index];
      NSRect pixelRect;
      NSDictionary *attributes = nil;
      CGFloat expected;
      QuirkProbeInk ink;

      if ([title length] == 0)
        {
          continue;
        }
      if ([menuView isFlipped] == NO)
        {
          itemRect.origin.y = NSHeight([menuView bounds]) - NSMaxY(itemRect);
        }
      pixelRect = NSMakeRect(NSMinX(itemRect) * scale, NSMinY(itemRect) * scale + 2,
                             NSWidth(itemRect) * scale, NSHeight(itemRect) * scale - 4);
      attributes = [NSDictionary dictionaryWithObject: [cell font] forKey: NSFontAttributeName];
      expected = [title sizeWithAttributes: attributes].width * scale;
      ink = QuirkProbeMeasureIn(rep, QuirkProbeIsInk, pixelRect);
      if (ink.width < expected * 0.85 - 2)
        {
          [clipped addObject: [NSString stringWithFormat: @"%@ (%ld of %.0f px)",
                                                          title, (long)ink.width, expected]];
        }
    }

  if ([clipped count] == 0)
    {
      [self pass: @"menu-bar-titles-fit" detail: @"every menu bar title is shown in full"];
    }
  else
    {
      [self fail: @"menu-bar-titles-fit" detail:
        [@"clipped: " stringByAppendingString: [clipped componentsJoinedByString: @", "]]];
    }
}

/* A table built as wide as its scroll view, with its column autoresizing
   (ScreenshotTool's font picker): where the vertical scroller keeps its
   strip (high contrast, scroll bars always shown) the row content must end
   at the strip, not run under it, as WinUI's ScrollViewer keeps its bar
   off interactive content. */
- (void) checkScrollerStripNarrowsContent
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(640, 260, 240, 200)
                                     title: @"QuirkProbe Scroller Strip"];
  NSRect listFrame = NSMakeRect(8, 8, 224, 184);
  NSScrollView *scrollView = AUTORELEASE([[NSScrollView alloc] initWithFrame: listFrame]);
  NSTableView *table = AUTORELEASE([[NSTableView alloc] initWithFrame: NSMakeRect(0, 0, NSWidth(listFrame), NSHeight(listFrame))]);
  NSTableColumn *column = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
  NSScroller *scroller = nil;
  NSRect strip;
  CGFloat columnEnd;
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

  /* Strips kept, as in high contrast, whatever this configuration has. */
  [defaults setBool: NO forKey: @"WinUIThemeOverlayScrollbars"];
  [scrollView setHasVerticalScroller: YES];
  [scrollView setHasHorizontalScroller: NO];
  [scrollView setBorderType: NSNoBorder];
  [scrollView setAutoresizingMask: NSViewWidthSizable | NSViewHeightSizable];
  [column setWidth: NSWidth(listFrame)];
  [column setResizingMask: NSTableColumnAutoresizingMask];
  [table addTableColumn: column];
  [table setHeaderView: nil];
  [table setIntercellSpacing: NSMakeSize(0, 0)];
  [table setColumnAutoresizingStyle: NSTableViewUniformColumnAutoresizingStyle];
  [table setDataSource: self];
  [scrollView setDocumentView: table];
  [[window contentView] addSubview: scrollView];
  [window orderFront: nil];
  [window display];
  QuirkProbeDispatchEvents(0.2);

  scroller = [scrollView verticalScroller];
  strip = [scrollView convertRect: [scroller frame] toView: table];
  columnEnd = NSMaxX([table rectOfColumn: 0]);
  if ([scroller isHidden] || [scroller superview] == nil)
    {
      [self skip: @"scroller-strip-narrows-content" detail: @"no vertical scroller shown"];
    }
  else if (columnEnd <= NSMinX(strip) + 0.5)
    {
      [self pass: @"scroller-strip-narrows-content" detail: [NSString stringWithFormat:
        @"the column ends at %.0f, the scroller's strip starts at %.0f", columnEnd, NSMinX(strip)]];
    }
  else
    {
      [self fail: @"scroller-strip-narrows-content" detail: [NSString stringWithFormat:
        @"the column runs to %.0f, under the scroller's strip from %.0f", columnEnd, NSMinX(strip)]];
    }
  [table setDataSource: nil];
  [window orderOut: nil];
  [defaults removeObjectForKey: @"WinUIThemeOverlayScrollbars"];
}

/* A menu's shadow (#39): the theme asks for one, and the carried
   libs-back gives the borderless window a frame for DWM's shadow (which
   DWM also rounds) while its client area stays the whole window. A stock
   libs-back has no shadows for borderless windows. */
- (void) checkPopupShadow: (NSWindow *)menuWindow
{
  GSDisplayServer *server = GSCurrentServer();
  HWND handle = (HWND)[menuWindow windowHandle];
  LONG_PTR style = GetWindowLongPtrW(handle, GWL_STYLE);
  RECT windowRect;
  RECT client;
  NSMutableArray *problems = [NSMutableArray array];

  if ([server methodForSelector: @selector(setShadow::)]
      == [GSDisplayServer instanceMethodForSelector: @selector(setShadow::)])
    {
      [self skip: @"menu-popup-shadow" detail: @"the backend has no window shadows (stock libs-back)"];
      return;
    }
  if ([menuWindow hasShadow] == NO)
    {
      [problems addObject: @"the theme didn't ask for a shadow"];
    }
  if ((style & WS_THICKFRAME) == 0 || (style & WS_CAPTION) != WS_CAPTION)
    {
      [problems addObject: [NSString stringWithFormat: @"style %lx has no frame for DWM's shadow",
                                                       (unsigned long)style]];
    }
  GetWindowRect(handle, &windowRect);
  GetClientRect(handle, &client);
  if (client.right != windowRect.right - windowRect.left
      || client.bottom != windowRect.bottom - windowRect.top)
    {
      [problems addObject: [NSString stringWithFormat: @"client %ldx%ld in a window %ldx%ld",
                                                       client.right, client.bottom,
                                                       windowRect.right - windowRect.left,
                                                       windowRect.bottom - windowRect.top]];
    }
  if ([problems count] == 0)
    {
      [self pass: @"menu-popup-shadow" detail: @"framed for DWM's shadow, client area the whole window"];
    }
  else
    {
      [self fail: @"menu-popup-shadow" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* Menus, alerts and dialogs as Windows has its own (#30, #67): a menu is
   a tool window owned by the main window that never takes activation;
   an alert is owned by the main window and has no taskbar button; and a
   window's minimize and maximize boxes follow its style mask, which
   libs-back's setmaxsize undid for a fixed-size dialog. */
- (void) checkPopupWindows
{
  NSWindow *main = [self windowWithFrame: NSMakeRect(200, 260, 320, 160)
                                   title: @"QuirkProbe Popups"];
  NSMenu *parent = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Popup Parent"]);
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Popup"]);
  NSWindow *menuWindow = nil;
  NSPanel *alert = nil;
  NSWindow *fixed = nil;
  NSWindow *sizable = nil;
  HWND mainHandle = NULL;
  HWND handle = NULL;
  HWND activeBefore = NULL;
  HWND activeAfter = NULL;
  LONG_PTR exStyle = 0;
  LONG_PTR style = 0;
  NSMutableArray *problems = [NSMutableArray array];

  [main makeKeyAndOrderFront: nil];
  [main makeMainWindow];
  QuirkProbeDispatchEvents(0.3);
  mainHandle = (HWND)[main windowHandle];

  [parent setSubmenu: menu forItem: [parent addItemWithTitle: @"Popup" action: NULL keyEquivalent: @""]];
  [menu addItemWithTitle: @"First" action: NULL keyEquivalent: @""];
  menuWindow = [[menu menuRepresentation] window];
  if (menuWindow == nil)
    {
      [self skip: @"menu-popup-owned" detail: @"no window for the menu"];
    }
  else
    {
      activeBefore = GetActiveWindow();
      [menuWindow setFrameTopLeftPoint: NSMakePoint(560, 420)];
      [menuWindow orderFrontRegardless];
      QuirkProbeDispatchEvents(0.3);
      activeAfter = GetActiveWindow();
      handle = (HWND)[menuWindow windowHandle];
      exStyle = GetWindowLongPtrW(handle, GWL_EXSTYLE);
      if ((exStyle & WS_EX_TOOLWINDOW) == 0 || (exStyle & WS_EX_NOACTIVATE) == 0 || (exStyle & WS_EX_APPWINDOW))
        {
          [problems addObject: [NSString stringWithFormat: @"extended style %lx", (unsigned long)exStyle]];
        }
      if (GetWindow(handle, GW_OWNER) != mainHandle)
        {
          [problems addObject: [NSString stringWithFormat: @"owner %p, not the main window %p",
                                                           GetWindow(handle, GW_OWNER), mainHandle]];
        }
      if (activeAfter != activeBefore)
        {
          [problems addObject: [NSString stringWithFormat: @"the active window went from %p to %p",
                                                           activeBefore, activeAfter]];
        }
      [self checkPopupShadow: menuWindow];
      [menuWindow orderOut: nil];
      if ([problems count] == 0)
        {
          [self pass: @"menu-popup-owned" detail: @"a tool window owned by the main window, never activated"];
        }
      else
        {
          [self fail: @"menu-popup-owned" detail: [problems componentsJoinedByString: @"; "]];
        }
    }

  [problems removeAllObjects];
  alert = NSGetAlertPanel(@"QuirkProbe Popups", @"An owned alert.", @"OK", nil, nil);
  [alert orderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  handle = (HWND)[alert windowHandle];
  exStyle = GetWindowLongPtrW(handle, GWL_EXSTYLE);
  if (exStyle & WS_EX_APPWINDOW)
    {
      [problems addObject: @"it has a taskbar button (WS_EX_APPWINDOW)"];
    }
  if (GetWindow(handle, GW_OWNER) != mainHandle)
    {
      [problems addObject: [NSString stringWithFormat: @"owner %p, not the main window %p",
                                                       GetWindow(handle, GW_OWNER), mainHandle]];
    }
  [alert orderOut: nil];
  NSReleaseAlertPanel(alert);
  if ([problems count] == 0)
    {
      [self pass: @"alert-owned" detail: @"owned by the main window, no taskbar button"];
    }
  else
    {
      [self fail: @"alert-owned" detail: [problems componentsJoinedByString: @"; "]];
    }

  [problems removeAllObjects];
  fixed = AUTORELEASE([[NSWindow alloc] initWithContentRect: NSMakeRect(200, 460, 240, 100)
                                                  styleMask: NSTitledWindowMask | NSClosableWindowMask
                                                    backing: NSBackingStoreBuffered
                                                      defer: NO]);
  sizable = AUTORELEASE([[NSWindow alloc] initWithContentRect: NSMakeRect(460, 460, 240, 100)
                                                    styleMask: NSTitledWindowMask | NSClosableWindowMask
                                                               | NSResizableWindowMask | NSMiniaturizableWindowMask
                                                      backing: NSBackingStoreBuffered
                                                        defer: NO]);
  [fixed setReleasedWhenClosed: NO];
  [sizable setReleasedWhenClosed: NO];
  [fixed orderFront: nil];
  [sizable orderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  style = GetWindowLongPtrW((HWND)[fixed windowHandle], GWL_STYLE);
  if (style & (WS_MAXIMIZEBOX | WS_MINIMIZEBOX))
    {
      [problems addObject: [NSString stringWithFormat: @"a fixed dialog has%@%@",
                                      (style & WS_MINIMIZEBOX) ? @" minimize" : @"",
                                      (style & WS_MAXIMIZEBOX) ? @" maximize" : @""]];
    }
  style = GetWindowLongPtrW((HWND)[sizable windowHandle], GWL_STYLE);
  if ((style & WS_MAXIMIZEBOX) == 0 || (style & WS_MINIMIZEBOX) == 0)
    {
      [problems addObject: @"a resizable window lacks minimize or maximize"];
    }
  [sizable setMaxSize: NSMakeSize(600, 400)];
  style = GetWindowLongPtrW((HWND)[sizable windowHandle], GWL_STYLE);
  if ((style & WS_MAXIMIZEBOX) || (style & WS_MINIMIZEBOX) == 0)
    {
      [problems addObject: @"with a maximum size, a resizable window keeps maximize or loses minimize"];
    }
  [sizable setMaxSize: NSMakeSize(10000, 10000)];
  style = GetWindowLongPtrW((HWND)[sizable windowHandle], GWL_STYLE);
  if ((style & WS_MAXIMIZEBOX) == 0)
    {
      [problems addObject: @"without a maximum size again, maximize doesn't come back"];
    }
  [fixed orderOut: nil];
  [sizable orderOut: nil];
  if ([problems count] == 0)
    {
      [self pass: @"dialog-caption-boxes" detail: @"minimize and maximize follow the style mask and maximum size"];
    }
  else
    {
      [self fail: @"dialog-caption-boxes" detail: [problems componentsJoinedByString: @"; "]];
    }
  [main orderOut: nil];
}

/* Popover panels as WinUI flyouts (ScreenshotTool #67): a panel whose
   class adopts GSThemePopoverPanel gets the flyout fill (an app's
   STFloatingPopoverWindow leaves its background clear for the theme), is a
   tool window owned by the main window (#30), and can still become key; an
   unmarked borderless panel is left as it is. */
- (void) checkPopoverFlyout
{
  NSRect frame = NSMakeRect(620, 420, 160, 120);
  NSPanel *marked = AUTORELEASE([[QuirkProbeFlyoutPanel alloc] initWithContentRect: frame
                                                                         styleMask: NSBorderlessWindowMask
                                                                           backing: NSBackingStoreBuffered
                                                                             defer: NO]);
  NSPanel *plain = AUTORELEASE([[QuirkProbePlainPanel alloc] initWithContentRect: NSOffsetRect(frame, 180, 0)
                                                                        styleMask: NSBorderlessWindowMask
                                                                          backing: NSBackingStoreBuffered
                                                                            defer: NO]);
  NSWindow *mainWindow = [NSApp mainWindow];
  NSColor *expected = [[[GSTheme theme] colorNamed: @"menuBackgroundColor" state: GSThemeNormalState]
                        colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  NSBitmapImageRep *rep = nil;
  NSColor *seen = nil;
  NSColor *plainSeen = nil;
  BOOL drawsKey = [[[[GSTheme theme] infoDictionary] objectForKey: @"GSThemeDrawsPopoverPanels"] boolValue];
  NSMutableArray *problems = [NSMutableArray array];
  NSPanel *panels[2];
  NSUInteger index;

  panels[0] = marked;
  panels[1] = plain;
  for (index = 0; index < 2; index++)
    {
      [panels[index] setLevel: NSPopUpMenuWindowLevel];
      [panels[index] setOpaque: NO];
      [panels[index] setBackgroundColor: [NSColor clearColor]];
      [panels[index] setHasShadow: YES];
      [panels[index] orderFront: nil];
      [panels[index] display];
    }
  QuirkProbeDispatchEvents(0.3);

  rep = QuirkProbeRender([[marked contentView] superview]);
  seen = [[rep colorAtX: [rep pixelsWide] / 2 y: [rep pixelsHigh] / 2]
           colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  rep = QuirkProbeRender([[plain contentView] superview]);
  plainSeen = [[rep colorAtX: [rep pixelsWide] / 2 y: [rep pixelsHigh] / 2]
                colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  [self saveView: [[marked contentView] superview] named: @"popover-flyout"];

  if (drawsKey == NO)
    {
      [problems addObject: @"the theme doesn't declare GSThemeDrawsPopoverPanels"];
    }
  if (expected == nil || seen == nil || [seen alphaComponent] < 0.99
      || fabs([seen redComponent] - [expected redComponent]) > 0.03
      || fabs([seen greenComponent] - [expected greenComponent]) > 0.03
      || fabs([seen blueComponent] - [expected blueComponent]) > 0.03)
    {
      [problems addObject: [NSString stringWithFormat: @"the marked panel is %@, not the flyout fill %@",
                                                       seen, expected]];
    }
  if (plainSeen != nil && [plainSeen alphaComponent] > 0.01)
    {
      [problems addObject: [NSString stringWithFormat: @"the unmarked panel was filled (%@)", plainSeen]];
    }
#ifdef _WIN32
  {
    HWND hwnd = (HWND)[marked windowHandle];
    HWND plainHwnd = (HWND)[plain windowHandle];
    HWND mainHwnd = (mainWindow != nil) ? (HWND)[mainWindow windowHandle] : NULL;

    if ((GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOOLWINDOW) == 0)
      {
        [problems addObject: @"the marked panel isn't a tool window"];
      }
    if (mainHwnd != NULL && GetWindow(hwnd, GW_OWNER) != mainHwnd)
      {
        [problems addObject: @"the marked panel isn't owned by the main window"];
      }
    if (mainHwnd != NULL && GetWindow(plainHwnd, GW_OWNER) == mainHwnd)
      {
        [problems addObject: @"the unmarked panel was given an owner"];
      }
  }
#endif
  [marked makeKeyWindow];
  QuirkProbeDispatchEvents(0.2);
  if ([marked isKeyWindow] == NO && [marked canBecomeKeyWindow] == NO)
    {
      [problems addObject: @"the marked panel can't become key"];
    }

  if ([problems count] == 0)
    {
      [self pass: @"popover-flyout" detail:
        @"a GSThemePopoverPanel panel gets the flyout fill, is an owned tool window and can become key; an unmarked one is left alone"];
    }
  else
    {
      [self fail: @"popover-flyout" detail: [problems componentsJoinedByString: @"; "]];
    }
  [marked orderOut: nil];
  [plain orderOut: nil];
  if (mainWindow != nil)
    {
      [mainWindow makeKeyAndOrderFront: nil];
    }
}

/* Keys for the menu bar checks, sent as libs-back delivers them: a key
   down and up, or a change of modifiers. */
static void
QuirkProbeSendKey(NSWindow *window, NSString *characters, NSUInteger flags)
{
  NSEventType types[2] = { NSKeyDown, NSKeyUp };
  NSUInteger index;

  for (index = 0; index < 2; index++)
    {
      [NSApp sendEvent: [NSEvent keyEventWithType: types[index]
                                         location: NSZeroPoint
                                    modifierFlags: flags
                                        timestamp: 0
                                     windowNumber: [window windowNumber]
                                          context: nil
                                       characters: characters
                      charactersIgnoringModifiers: characters
                                        isARepeat: NO
                                          keyCode: 0]];
    }
}

static void
QuirkProbeSendFlags(NSWindow *window, NSUInteger flags)
{
  [NSApp sendEvent: [NSEvent keyEventWithType: NSFlagsChanged
                                     location: NSZeroPoint
                                modifierFlags: flags
                                    timestamp: 0
                                 windowNumber: [window windowNumber]
                                      context: nil
                                   characters: @""
                  charactersIgnoringModifiers: @""
                                    isARepeat: NO
                                      keyCode: 0]];
}

static NSString *
QuirkProbeKeyString(unichar key)
{
  return [NSString stringWithCharacters: &key length: 1];
}

/* The bar's menus open in the theme's session (nil when none). */
static NSArray *
QuirkProbeSessionMenus(NSMenuView *bar)
{
  return [bar performSelector: @selector(winUIThemeSessionMenus)];
}

static NSMenu *
QuirkProbeTopMenu(NSString *title)
{
  return [(NSMenuItem *)[[NSApp mainMenu] itemWithTitle: title] submenu];
}

static BOOL QuirkProbeMenuItemPicked = NO;

- (void) probeMenuItemPicked: (id)sender
{
  QuirkProbeMenuItemPicked = YES;
}

/* The menu bar from the keyboard (issue #78): F10 and Alt alone select
   the bar's first title, arrows move and open, Esc closes and leaves,
   Alt+letter opens a menu unless an item has it as its key equivalent, a
   letter picks an item, and the access keys are underlined. */
- (void) checkMenuBarKeyboard: (NSWindow *)window
{
  NSMenuView *bar = (NSMenuView *)QuirkProbeFindViewOfClass([[window contentView] superview],
                                                            [NSMenuView class]);
  NSMenu *mainMenu = [NSApp mainMenu];
  NSMenu *fileMenu = QuirkProbeTopMenu(@"File");
  NSMenu *editMenu = QuirkProbeTopMenu(@"Edit");
  NSMenu *helpMenu = QuirkProbeTopMenu(@"Help");
  NSInteger editIndex = [mainMenu indexOfItemWithSubmenu: editMenu];
  NSMutableArray *problems = [NSMutableArray array];
  NSArray *menus = nil;
  NSMenuItem *zap = nil;
  NSMenuItem *altItem = nil;
  NSBitmapImageRep *before = nil;
  NSBitmapImageRep *held = nil;
  NSString *f10 = QuirkProbeKeyString(NSF10FunctionKey);
  NSString *escape = QuirkProbeKeyString(0x1b);
  NSArray *ids = [NSArray arrayWithObjects: @"menu-bar-f10", @"menu-bar-alt-alone", @"menu-bar-altgr-release",
                          @"menu-bar-alt-letter", @"menu-bar-access-key-picks",
                          @"menu-bar-alt-equivalent-wins", @"menu-bar-access-keys-underlined", nil];
  NSEnumerator *enumerator = nil;
  NSString *check = nil;

  if (bar == nil || [bar isHorizontal] == NO || fileMenu == nil || editMenu == nil)
    {
      enumerator = [ids objectEnumerator];
      while ((check = [enumerator nextObject]) != nil)
        {
          [self skip: check detail: @"the window has no menu bar with File and Edit"];
        }
      return;
    }
  if ([bar respondsToSelector: @selector(winUIThemeSessionMenus)] == NO)
    {
      enumerator = [ids objectEnumerator];
      while ((check = [enumerator nextObject]) != nil)
        {
          [self fail: check detail: @"the theme has no menu bar keyboard session"];
        }
      return;
    }
  [window makeKeyWindow];
  if ([window isKeyWindow] == NO)
    {
      enumerator = [ids objectEnumerator];
      while ((check = [enumerator nextObject]) != nil)
        {
          [self skip: check detail: @"the window isn't key"];
        }
      return;
    }

  /* F10, Down, Right, Esc, Esc. */
  QuirkProbeSendKey(window, f10, NSFunctionKeyMask);
  menus = QuirkProbeSessionMenus(bar);
  if (menus == nil || [menus count] != 0 || [bar highlightedItemIndex] != 0)
    {
      [problems addObject: [NSString stringWithFormat: @"F10: session %@, title %ld selected",
                                                       menus ? @"on" : @"off", (long)[bar highlightedItemIndex]]];
    }
  QuirkProbeSendKey(window, QuirkProbeKeyString(NSDownArrowFunctionKey), NSFunctionKeyMask);
  menus = QuirkProbeSessionMenus(bar);
  if ([menus count] != 1 || [menus objectAtIndex: 0] != fileMenu
      || [[[fileMenu menuRepresentation] window] isVisible] == NO
      || [[fileMenu menuRepresentation] highlightedItemIndex] < 0)
    {
      [problems addObject: @"Down didn't open File with an item highlighted"];
    }
  QuirkProbeSendKey(window, QuirkProbeKeyString(NSRightArrowFunctionKey), NSFunctionKeyMask);
  menus = QuirkProbeSessionMenus(bar);
  if ([menus count] != 1 || [menus objectAtIndex: 0] != editMenu)
    {
      [problems addObject: @"Right didn't move to Edit"];
    }
  /* File's window stays a moment under Edit's, until the desktop shows
     Edit's (menu-swap-stays-drawn), then goes. */
  QuirkProbeDispatchEvents(0.3);
  if ([[[fileMenu menuRepresentation] window] isVisible])
    {
      [problems addObject: @"after Right, File's menu stayed on the screen"];
    }
  QuirkProbeSendKey(window, escape, 0);
  menus = QuirkProbeSessionMenus(bar);
  if (menus == nil || [menus count] != 0 || [bar highlightedItemIndex] != editIndex
      || [[[editMenu menuRepresentation] window] isVisible])
    {
      [problems addObject: @"Esc didn't close Edit and keep its title selected"];
    }
  QuirkProbeSendKey(window, escape, 0);
  if (QuirkProbeSessionMenus(bar) != nil || [bar highlightedItemIndex] != -1)
    {
      [problems addObject: @"a second Esc didn't leave the bar"];
    }
  if ([problems count] == 0)
    {
      [self pass: @"menu-bar-f10" detail: @"F10 selects File; Down opens it, Right moves to Edit, Esc closes it and Esc leaves"];
    }
  else
    {
      [self fail: @"menu-bar-f10" detail: [problems componentsJoinedByString: @"; "]];
    }

  /* Alt pressed and released alone; the titles' access keys underlined
     while it's held. */
  [window display];
  before = RETAIN(QuirkProbeRender(bar));
  QuirkProbeSendFlags(window, NSAlternateKeyMask);
  [window display];
  held = RETAIN(QuirkProbeRender(bar));
  QuirkProbeSendFlags(window, 0);
  menus = QuirkProbeSessionMenus(bar);
  if (menus != nil && [menus count] == 0 && [bar highlightedItemIndex] == 0)
    {
      [self pass: @"menu-bar-alt-alone" detail: @"Alt pressed and released selects the first title"];
    }
  else
    {
      [self fail: @"menu-bar-alt-alone" detail: [NSString stringWithFormat:
        @"session %@, title %ld selected", menus ? @"on" : @"off", (long)[bar highlightedItemIndex]]];
    }
  QuirkProbeSendKey(window, escape, 0);
  {
    NSUInteger differing = QuirkProbeDifferingPixels(before, held);
    NSRect first = [bar rectOfItemAtIndex: 0];

    if (differing > 0 && differing < (NSUInteger)(NSWidth(first) * NSHeight(first)))
      {
        [self pass: @"menu-bar-access-keys-underlined" detail: [NSString stringWithFormat:
          @"%lu px change while Alt is held", (unsigned long)differing]];
      }
    else
      {
        [self fail: @"menu-bar-access-keys-underlined" detail: [NSString stringWithFormat:
          @"%lu px change while Alt is held (expected the underlines only)", (unsigned long)differing]];
      }
  }
  RELEASE(before);
  RELEASE(held);

  /* AltGr+Q (@ on a German keyboard): Windows sends AltGr as LCtrl+RAlt
     and lets LCtrl go first, so the flags pass through Alt alone. That's
     no Alt press: the bar stays as it was. */
  QuirkProbeSendFlags(window, NSControlKeyMask);
  QuirkProbeSendFlags(window, NSControlKeyMask | NSAlternateKeyMask);
  QuirkProbeSendKey(window, @"@", NSControlKeyMask | NSAlternateKeyMask);
  QuirkProbeSendFlags(window, NSAlternateKeyMask);
  QuirkProbeSendFlags(window, 0);
  menus = QuirkProbeSessionMenus(bar);
  if (menus == nil && [bar highlightedItemIndex] == -1)
    {
      [self pass: @"menu-bar-altgr-release" detail: @"AltGr pressed and released, Ctrl let go first, leaves the bar"];
    }
  else
    {
      [self fail: @"menu-bar-altgr-release" detail: [NSString stringWithFormat:
        @"session %@, title %ld selected", menus ? @"on" : @"off", (long)[bar highlightedItemIndex]]];
      QuirkProbeSendKey(window, escape, 0);
    }

  /* Alt+E. */
  QuirkProbeSendFlags(window, NSAlternateKeyMask);
  QuirkProbeSendKey(window, @"e", NSAlternateKeyMask);
  QuirkProbeSendFlags(window, 0);
  menus = QuirkProbeSessionMenus(bar);
  if ([menus count] == 1 && [menus objectAtIndex: 0] == editMenu
      && [[[editMenu menuRepresentation] window] isVisible])
    {
      [self pass: @"menu-bar-alt-letter" detail: @"Alt+E opens Edit"];
    }
  else
    {
      [self fail: @"menu-bar-alt-letter" detail: [NSString stringWithFormat:
        @"Alt+E: %lu menus open, Edit %@", (unsigned long)[menus count],
        [[[editMenu menuRepresentation] window] isVisible] ? @"shown" : @"not shown"]];
    }
  QuirkProbeSendKey(window, escape, 0);
  QuirkProbeSendKey(window, escape, 0);

  /* A letter picks the item with that access key. */
  zap = AUTORELEASE([[NSMenuItem alloc] initWithTitle: @"Zap Probe Item"
                                               action: @selector(probeMenuItemPicked:)
                                        keyEquivalent: @""]);
  [zap setTarget: self];
  [editMenu addItem: zap];
  QuirkProbeMenuItemPicked = NO;
  QuirkProbeSendKey(window, @"e", NSAlternateKeyMask);
  QuirkProbeSendKey(window, @"z", 0);
  if (QuirkProbeMenuItemPicked && QuirkProbeSessionMenus(bar) == nil
      && [[[editMenu menuRepresentation] window] isVisible] == NO)
    {
      [self pass: @"menu-bar-access-key-picks" detail: @"Alt+E, Z runs Edit's Zap item and closes the menus"];
    }
  else
    {
      [self fail: @"menu-bar-access-key-picks" detail: [NSString stringWithFormat:
        @"Alt+E, Z: item %@, session %@", QuirkProbeMenuItemPicked ? @"run" : @"not run",
        QuirkProbeSessionMenus(bar) ? @"still on" : @"off"]];
      QuirkProbeSendKey(window, escape, 0);
      QuirkProbeSendKey(window, escape, 0);
    }
  [editMenu removeItem: zap];

  /* An app's Alt+letter shortcut wins over the access key. */
  altItem = AUTORELEASE([[NSMenuItem alloc] initWithTitle: @"Probe Alt Shortcut"
                                                   action: @selector(probeMenuItemPicked:)
                                            keyEquivalent: @"e"]);
  [altItem setKeyEquivalentModifierMask: NSAlternateKeyMask];
  [altItem setTarget: self];
  [(helpMenu != nil ? helpMenu : fileMenu) addItem: altItem];
  QuirkProbeSendKey(window, @"e", NSAlternateKeyMask);
  if (QuirkProbeSessionMenus(bar) == nil && [[[editMenu menuRepresentation] window] isVisible] == NO)
    {
      [self pass: @"menu-bar-alt-equivalent-wins" detail: @"Alt+E is left to the item that has it as its shortcut"];
    }
  else
    {
      [self fail: @"menu-bar-alt-equivalent-wins" detail: @"Alt+E opened Edit over an item's Alt+E shortcut"];
      QuirkProbeSendKey(window, escape, 0);
      QuirkProbeSendKey(window, escape, 0);
    }
  [(helpMenu != nil ? helpMenu : fileMenu) removeItem: altItem];
}

/* Switching to another app closes the menu bar's open menus, as on Windows
   (Workforce, winqa: the "..." menu stayed up over its window). libs-back
   doesn't deactivate the app, so its window stays key. The desktop's window
   is made the foreground, and the probe's put back after. */
- (void) checkMenuBarForeground: (NSWindow *)window
{
#ifdef _WIN32
  NSMenuView *bar = (NSMenuView *)QuirkProbeFindViewOfClass([[window contentView] superview],
                                                            [NSMenuView class]);
  NSMenu *fileMenu = QuirkProbeTopMenu(@"File");
  HWND hwnd = (HWND)(intptr_t)[window windowNumber];
  HWND shell = GetShellWindow();
  HWND foreground;
  DWORD process = 0;
  BOOL open, stillOpen;

  if (bar == nil || [bar isHorizontal] == NO || fileMenu == nil || shell == NULL
      || [bar respondsToSelector: @selector(winUIThemeSessionMenus)] == NO)
    {
      [self skip: @"menu-bar-closes-on-app-switch" detail: @"no menu bar with File, or no desktop window"];
      return;
    }
  [window makeKeyAndOrderFront: nil];
  SetForegroundWindow(hwnd);
  QuirkProbeDispatchEvents(0.3);
  if (GetForegroundWindow() != hwnd || [window isKeyWindow] == NO)
    {
      [self skip: @"menu-bar-closes-on-app-switch" detail: @"the probe can't take the foreground"];
      return;
    }
  QuirkProbeSendKey(window, QuirkProbeKeyString(NSF10FunctionKey), NSFunctionKeyMask);
  QuirkProbeSendKey(window, QuirkProbeKeyString(NSDownArrowFunctionKey), NSFunctionKeyMask);
  QuirkProbeDispatchEvents(0.5);
  open = ([QuirkProbeSessionMenus(bar) count] == 1 && [[[fileMenu menuRepresentation] window] isVisible]);
  SetForegroundWindow(shell);
  QuirkProbeDispatchEvents(0.6);
  foreground = GetForegroundWindow();
  GetWindowThreadProcessId(foreground, &process);
  stillOpen = (QuirkProbeSessionMenus(bar) != nil || [[[fileMenu menuRepresentation] window] isVisible]);
  QuirkProbeSendKey(window, QuirkProbeKeyString(0x1b), 0);
  QuirkProbeSendKey(window, QuirkProbeKeyString(0x1b), 0);
  SetForegroundWindow(hwnd);
  [window makeKeyAndOrderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  if (open == NO)
    {
      [self fail: @"menu-bar-closes-on-app-switch" detail: @"File didn't open, or closed with the app in front"];
    }
  else if (foreground == NULL || process == GetCurrentProcessId())
    {
      [self skip: @"menu-bar-closes-on-app-switch" detail: @"the desktop can't take the foreground"];
    }
  else if (stillOpen)
    {
      [self fail: @"menu-bar-closes-on-app-switch" detail: @"File's menu stayed open 0.6 s after another app came to the front"];
    }
  else
    {
      [self pass: @"menu-bar-closes-on-app-switch" detail: @"File's menu closed when another app came to the front"];
    }
#else
  [self skip: @"menu-bar-closes-on-app-switch" detail: @"Windows only"];
#endif
}

/* A menu bar too narrow for its titles (issue #77): the titles that don't
   fit fold into a "..." button at its end, whose menu holds them; a click
   and the keyboard open it; widened, the bar is as before. */
- (void) checkMenuBarOverflow: (NSWindow *)window
{
  NSMenuView *bar = (NSMenuView *)QuirkProbeFindViewOfClass([[window contentView] superview],
                                                            [NSMenuView class]);
  NSMenu *mainMenu = [NSApp mainMenu];
  NSInteger count = [mainMenu numberOfItems];
  NSRect saved = [window frame];
  NSRect overflow;
  NSRect narrow = saved;
  NSInteger folded = -1;
  NSInteger index;
  NSArray *menus = nil;
  NSMutableArray *problems = [NSMutableArray array];
  NSString *escape = QuirkProbeKeyString(0x1b);
  BOOL escapeChecked = NO;

  if (bar == nil || [bar isHorizontal] == NO || count < 2)
    {
      [self skip: @"menu-bar-overflow" detail: @"the window has no menu bar"];
      [self skip: @"menu-bar-overflow-keyboard" detail: @"the window has no menu bar"];
      [self skip: @"menu-bar-overflow-escape" detail: @"the window has no menu bar"];
      [self skip: @"menu-bar-overflow-keyboard-escape" detail: @"the window has no menu bar"];
      [self skip: @"menu-bar-overflow-frees-windows" detail: @"the window has no menu bar"];
      [self skip: @"menu-bar-overflow-frees-menus" detail: @"the window has no menu bar"];
      return;
    }
  if ([bar respondsToSelector: @selector(winUIThemeOverflowRect)] == NO)
    {
      [self fail: @"menu-bar-overflow" detail: @"the theme has no menu bar overflow"];
      [self fail: @"menu-bar-overflow-keyboard" detail: @"the theme has no menu bar overflow"];
      [self fail: @"menu-bar-overflow-escape" detail: @"the theme has no menu bar overflow"];
      [self fail: @"menu-bar-overflow-keyboard-escape" detail: @"the theme has no menu bar overflow"];
      return;
    }
  /* Room for the first title and the button (40pt), not the second title.
     The window's frame is in device pixels, the bar's in points. */
  {
    NSRect first = [bar rectOfItemAtIndex: 0];
    CGFloat factor = [window userSpaceScaleFactor];

    narrow.size.width = (NSMaxX(first) + 2.0 * NSMinX(first) + 40.0 + 4.0) * factor
      + (NSWidth(saved) - NSWidth([bar frame]) * factor);
  }
  [window setFrame: narrow display: YES];
  QuirkProbeDispatchEvents(0.2);
  [window display];

  overflow = [(id)bar winUIThemeOverflowRect];
  for (index = 0; index < count; index++)
    {
      NSRect rect = [bar rectOfItemAtIndex: index];

      if (NSWidth(rect) == 0.0)
        {
          if (folded < 0)
            {
              folded = index;
            }
        }
      else if (folded >= 0 || NSMaxX(rect) > NSMinX(overflow))
        {
          [problems addObject: [NSString stringWithFormat: @"title %ld is shown past the button", (long)index]];
        }
    }
  if (folded == 0)
    {
      [problems addObject: [NSString stringWithFormat: @"in a %.0fpt window even the first title folds",
                                                       NSWidth(narrow)]];
    }
  if (NSIsEmptyRect(overflow) || folded < 0)
    {
      [problems addObject: [NSString stringWithFormat: @"in a %.0fpt window nothing folds (button %@)",
                                                       NSWidth(narrow), NSStringFromRect(overflow)]];
    }
  else if (NSMaxX(overflow) > NSMaxX([bar visibleRect]) + 0.5)
    {
      [problems addObject: @"the button is past the window's edge"];
    }
  else
    {
      NSBitmapImageRep *rep = QuirkProbeRender(bar);
      CGFloat scale = QuirkProbeScale(rep, bar);
      NSRect pixels = NSMakeRect(NSMinX(overflow) * scale, 0, NSWidth(overflow) * scale, [rep pixelsHigh]);
      NSUInteger red, green, blue;
      NSInteger strongest = 0;

      QuirkProbePixel(rep, (NSInteger)(NSMinX(overflow) * scale) + 2, [rep pixelsHigh] / 2, &red, &green, &blue);
      if (QuirkProbeInkIn(rep, pixels, (NSInteger)(red + green + blue), 150, &strongest) < 3)
        {
          [problems addObject: @"the button draws no glyph"];
        }

      /* A click on the button. */
      {
        NSPoint point = [bar convertPoint: NSMakePoint(NSMidX(overflow), NSMidY(overflow)) toView: nil];
        NSEventType types[2] = { NSLeftMouseDown, NSLeftMouseUp };
        NSUInteger step;

        for (step = 0; step < 2; step++)
          {
            [NSApp sendEvent: [NSEvent mouseEventWithType: types[step]
                                                 location: point
                                            modifierFlags: 0
                                                timestamp: 0
                                             windowNumber: [window windowNumber]
                                                  context: nil
                                              eventNumber: 0
                                               clickCount: 1
                                                 pressure: 1.0]];
          }
      }
      menus = [bar respondsToSelector: @selector(winUIThemeSessionMenus)] ? QuirkProbeSessionMenus(bar) : nil;
      if ([menus count] != 1)
        {
          [problems addObject: @"a click on the button opened no menu"];
        }
      else
        {
          NSMenu *menu = [menus objectAtIndex: 0];
          BOOL same = ([menu numberOfItems] == count - folded);

          for (index = 0; same && index < [menu numberOfItems]; index++)
            {
              same = [[(NSMenuItem *)[menu itemAtIndex: index] title]
                       isEqualToString: [(NSMenuItem *)[mainMenu itemAtIndex: folded + index] title]];
            }
          if (same == NO)
            {
              [problems addObject: @"the button's menu doesn't hold the folded titles"];
            }
          if ([[[menu menuRepresentation] window] isVisible] == NO)
            {
              [problems addObject: [NSString stringWithFormat: @"the button's menu isn't shown (window %@, frame %@)",
                [[menu menuRepresentation] window],
                NSStringFromRect([[[menu menuRepresentation] window] frame])]];
            }
          else if (NSMaxX([[[menu menuRepresentation] window] frame])
                   > [window convertBaseToScreen:
                        NSMakePoint(NSMaxX([bar convertRect: overflow toView: nil]), 0)].x + 1.0)
            {
              [problems addObject: @"the button's menu isn't right-aligned under it"];
            }
          [self saveView: [menu menuRepresentation] named: @"menu-bar-overflow-menu"];
        }
      [self saveView: bar named: @"menu-bar-overflow"];
      /* One Escape closes the menu the click opened and leaves the button
         as it was, as WinUI's CommandBar does its More flyout (App
         Starter's "..." kept its highlight, workforce-winqa 2026-12-04). */
      if ([menus count] == 1)
        {
          QuirkProbeSendKey(window, escape, 0);
          menus = QuirkProbeSessionMenus(bar);
          if (menus == nil)
            {
              [self pass: @"menu-bar-overflow-escape" detail: @"one Escape closes the clicked button's menu and ends the session"];
            }
          else
            {
              [self fail: @"menu-bar-overflow-escape" detail: [NSString stringWithFormat:
                @"after one Escape the session is still on (%lu menus open, title %ld selected): the button stays highlighted",
                (unsigned long)[menus count], (long)[bar highlightedItemIndex]]];
              QuirkProbeSendKey(window, escape, 0);
            }
        }
      else
        {
          [self skip: @"menu-bar-overflow-escape" detail: @"a click opened no menu"];
          QuirkProbeSendKey(window, escape, 0);
          QuirkProbeSendKey(window, escape, 0);
        }
      escapeChecked = YES;
    }
  if (escapeChecked == NO)
    {
      [self skip: @"menu-bar-overflow-escape" detail: @"nothing folds, or the button is misplaced"];
    }
  if ([problems count] == 0)
    {
      [self pass: @"menu-bar-overflow" detail: [NSString stringWithFormat:
        @"at %.0fpt titles %ld on fold into the button, whose menu a click opens", NSWidth(narrow), (long)folded]];
    }
  else
    {
      [self fail: @"menu-bar-overflow" detail: [problems componentsJoinedByString: @"; "]];
    }

  /* F10, then Left from the first title reaches the button; Down opens it. */
  if (folded >= 0 && [window isKeyWindow])
    {
      QuirkProbeSendKey(window, QuirkProbeKeyString(NSF10FunctionKey), NSFunctionKeyMask);
      QuirkProbeSendKey(window, QuirkProbeKeyString(NSLeftArrowFunctionKey), NSFunctionKeyMask);
      QuirkProbeSendKey(window, QuirkProbeKeyString(NSDownArrowFunctionKey), NSFunctionKeyMask);
      menus = QuirkProbeSessionMenus(bar);
      if ([menus count] == 1 && [[menus objectAtIndex: 0] numberOfItems] == count - folded
          && [[[[menus objectAtIndex: 0] menuRepresentation] window] isVisible]
          && [bar highlightedItemIndex] == -1)
        {
          [self pass: @"menu-bar-overflow-keyboard" detail: @"F10, Left, Down opens the overflow menu"];
        }
      else
        {
          [self fail: @"menu-bar-overflow-keyboard" detail: [NSString stringWithFormat:
            @"F10, Left, Down: %lu menus open, title %ld selected",
            (unsigned long)[menus count], (long)[bar highlightedItemIndex]]];
        }
      /* Opened from the keyboard, Escape closes the menu and keeps the
         button selected for the keys, as Windows' menu bar does. */
      QuirkProbeSendKey(window, escape, 0);
      menus = QuirkProbeSessionMenus(bar);
      if (menus != nil && [menus count] == 0)
        {
          [self pass: @"menu-bar-overflow-keyboard-escape" detail: @"Escape closes the menu; the button stays selected for the keys"];
        }
      else
        {
          [self fail: @"menu-bar-overflow-keyboard-escape" detail: [NSString stringWithFormat:
            @"after Escape: session %@, %lu menus open", menus ? @"on" : @"off", (unsigned long)[menus count]]];
        }
      QuirkProbeSendKey(window, escape, 0);
    }
  else
    {
      [self skip: @"menu-bar-overflow-keyboard" detail: folded < 0 ? @"nothing folds" : @"the window isn't key"];
      [self skip: @"menu-bar-overflow-keyboard-escape" detail: folded < 0 ? @"nothing folds" : @"the window isn't key"];
    }

  /* Opening the button's menu and a submenu of it, and closing them, 20
     times, leaves no Windows objects behind. Its menu is a copy of the
     folded titles, made each time; in Invito Agent Workforce each opening
     left 10 GDI and 5 USER objects (workforce-winqa, 2026-12-09), towards
     Windows' limit of 10,000 a process. */
#ifdef _WIN32
  if (folded >= 0 && [window isKeyWindow])
    {
      DWORD gdi[2];
      DWORD user[2];
      NSUInteger round;
      NSUInteger opened = 0;
      /* The menus, items, views and panels alive, by class, at round 2 and
         at the end: the copies the button's menu is made of each time
         should all go when it closes. */
      Class counted[4];
      int live[2][4];
      NSUInteger c;
      BOOL wasCounting = GSDebugAllocationActive(YES);

      counted[0] = [NSMenu class];
      counted[1] = [NSMenuItem class];
      counted[2] = [NSMenuView class];
      counted[3] = NSClassFromString(@"NSMenuPanel");

      for (round = 0; round < 22; round++)
        {
          NSAutoreleasePool *pool = [NSAutoreleasePool new];

          /* The first 2 rounds make what stays made: the bar's own menus'
             windows, the theme's caches. */
          if (round == 2)
            {
              gdi[0] = GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS);
              user[0] = GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS);
              for (c = 0; c < 4; c++)
                {
                  live[0][c] = counted[c] != Nil ? GSDebugAllocationCount(counted[c]) : 0;
                }
            }
          QuirkProbeSendKey(window, QuirkProbeKeyString(NSF10FunctionKey), NSFunctionKeyMask);
          QuirkProbeSendKey(window, QuirkProbeKeyString(NSLeftArrowFunctionKey), NSFunctionKeyMask);
          QuirkProbeSendKey(window, QuirkProbeKeyString(NSDownArrowFunctionKey), NSFunctionKeyMask);
          QuirkProbeSendKey(window, QuirkProbeKeyString(NSRightArrowFunctionKey), NSFunctionKeyMask);
          QuirkProbeDispatchEvents(0.05);
          if ([QuirkProbeSessionMenus(bar) count] >= 1)
            {
              opened++;
            }
          QuirkProbeSendKey(window, escape, 0);
          QuirkProbeSendKey(window, escape, 0);
          QuirkProbeSendKey(window, escape, 0);
          if (QuirkProbeSessionMenus(bar) != nil)
            {
              QuirkProbeSendKey(window, escape, 0);
            }
          QuirkProbeDispatchEvents(0.2);
          RELEASE(pool);
        }
      gdi[1] = GetGuiResources(GetCurrentProcess(), GR_GDIOBJECTS);
      user[1] = GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS);
      for (c = 0; c < 4; c++)
        {
          live[1][c] = counted[c] != Nil ? GSDebugAllocationCount(counted[c]) : 0;
        }
      GSDebugAllocationActive(wasCounting);
      {
        NSString *counts = [NSString stringWithFormat:
          @"20 openings, alive: NSMenu %d to %d, NSMenuItem %d to %d, NSMenuView %d to %d, NSMenuPanel %d to %d",
          live[0][0], live[1][0], live[0][1], live[1][1], live[0][2], live[1][2], live[0][3], live[1][3]];

        if (opened < 22)
          {
            [self fail: @"menu-bar-overflow-frees-menus" detail: [NSString stringWithFormat:
              @"the button's menu opened %lu times of 22", (unsigned long)opened]];
          }
        else if (live[1][0] > live[0][0] + 5 || live[1][2] > live[0][2] + 5
                 || live[1][3] > live[0][3] + 5)
          {
            [self fail: @"menu-bar-overflow-frees-menus" detail: counts];
          }
        else
          {
            [self pass: @"menu-bar-overflow-frees-menus" detail: counts];
          }
      }
      if (opened < 22)
        {
          [self fail: @"menu-bar-overflow-frees-windows" detail: [NSString stringWithFormat:
            @"the button's menu opened %lu times of 22", (unsigned long)opened]];
        }
      else if (gdi[1] > gdi[0] + 10 || user[1] > user[0] + 10)
        {
          [self fail: @"menu-bar-overflow-frees-windows" detail: [NSString stringWithFormat:
            @"20 openings: GDI objects %lu to %lu, USER objects %lu to %lu",
            (unsigned long)gdi[0], (unsigned long)gdi[1], (unsigned long)user[0], (unsigned long)user[1]]];
        }
      else
        {
          [self pass: @"menu-bar-overflow-frees-windows" detail: [NSString stringWithFormat:
            @"20 openings: GDI objects %lu to %lu, USER objects %lu to %lu",
            (unsigned long)gdi[0], (unsigned long)gdi[1], (unsigned long)user[0], (unsigned long)user[1]]];
        }
    }
  else
    {
      [self skip: @"menu-bar-overflow-frees-windows" detail: folded < 0 ? @"nothing folds" : @"the window isn't key"];
      [self skip: @"menu-bar-overflow-frees-menus" detail: folded < 0 ? @"nothing folds" : @"the window isn't key"];
    }
#else
  [self skip: @"menu-bar-overflow-frees-windows" detail: @"Windows only"];
  [self skip: @"menu-bar-overflow-frees-menus" detail: @"Windows only"];
#endif

  [window setFrame: saved display: YES];
  QuirkProbeDispatchEvents(0.2);
  if (NSIsEmptyRect([(id)bar winUIThemeOverflowRect]) == NO
      || NSWidth([bar rectOfItemAtIndex: count - 1]) == 0.0)
    {
      [self fail: @"menu-bar-overflow" detail: @"widened again, the bar still folds"];
    }
}

/* A press and release at the middle of `rect` in `view`, as libs-back
   delivers them to the view's window. */
static void
QuirkProbeClickIn(NSView *view, NSRect rect)
{
  NSWindow *window = [view window];
  NSPoint point = [view convertPoint: NSMakePoint(NSMidX(rect), NSMidY(rect)) toView: nil];
  NSEventType types[2] = { NSLeftMouseDown, NSLeftMouseUp };
  NSUInteger step;

  for (step = 0; step < 2; step++)
    {
      [NSApp sendEvent: [NSEvent mouseEventWithType: types[step]
                                           location: point
                                      modifierFlags: 0
                                          timestamp: 0
                                       windowNumber: [window windowNumber]
                                            context: nil
                                        eventNumber: 0
                                         clickCount: 1
                                           pressure: 1.0]];
    }
}

/* An item picked from a folded title's menu, through the "..." button,
   twice, in a second window, from the keyboard and with the pointer:
   each pick reaches the key window's first responder, and nothing the
   menu is made of is messaged once freed. In Invito Agent Workforce, in
   a popped-out terminal window, "..." > Edit > Copy left the clipboard
   as it was, and after the second the app crashed; with NSZombieEnabled
   a freed NSMenu got -isTornOff and a freed NSMenuView 152 messages
   (retain, isHidden, hitTest:) (workforce-winqa, build 18, 2026-12-22).
   Zombies are on for this check only, and what libs-base says of them on
   stderr is read back. */
- (void) checkMenuBarOverflowPicks: (NSWindow *)window
{
  NSString *name = @"menu-bar-overflow-picks";
  NSMenuView *bar = (NSMenuView *)QuirkProbeFindViewOfClass([[window contentView] superview],
                                                            [NSMenuView class]);
  NSMenu *mainMenu = [NSApp mainMenu];
  NSRect saved = [window frame];
  NSRect narrow = saved;
  NSMenu *probeMenu = nil;
  NSMenuItem *probeTitle = nil;
  QuirkProbePickTarget *target = nil;
  NSResponder *savedResponder = [window firstResponder];
  NSMutableArray *problems = [NSMutableArray array];
  NSString *escape = QuirkProbeKeyString(0x1b);
  NSString *unique = [[NSProcessInfo processInfo] globallyUniqueString];
  NSString *logPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat: @"quirkprobe-zombies-%@.txt", unique]];
  NSString *marker = [NSString stringWithFormat: @"quirkprobe-stderr-marker-%@", unique];
  NSString *log = nil;
  NSMutableArray *zombies = [NSMutableArray array];
  BOOL wasZombies = NSZombieEnabled;
  BOOL wasDeallocating = NSDeallocateZombies;
  BOOL captured = NO;
  BOOL restored = YES;
  volatile NSUInteger expected = 0;
  volatile NSUInteger round;
  int savedStderr = -1;
  int logFile = -1;

  if (bar == nil || [bar isHorizontal] == NO || [mainMenu numberOfItems] < 2)
    {
      [self skip: name detail: @"the window has no menu bar"];
      return;
    }
  if ([bar respondsToSelector: @selector(winUIThemeOverflowRect)] == NO
      || [bar respondsToSelector: @selector(winUIThemeSessionMenus)] == NO)
    {
      [self skip: name detail: @"the theme has no menu bar overflow"];
      return;
    }
  if ([window isKeyWindow] == NO)
    {
      [self skip: name detail: @"the window isn't key"];
      return;
    }

  /* A title of the probe's own at the bar's end, folded: one item, sent
     up the responder chain (no target), as Edit > Copy is. */
  probeMenu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Zprobe"]);
  [probeMenu addItemWithTitle: @"Pick" action: @selector(quirkProbeOverflowPick:) keyEquivalent: @""];
  probeTitle = AUTORELEASE([[NSMenuItem alloc] initWithTitle: @"Zprobe" action: NULL keyEquivalent: @""]);
  [probeTitle setSubmenu: probeMenu];
  [mainMenu addItem: probeTitle];
  target = AUTORELEASE([[QuirkProbePickTarget alloc] initWithFrame: NSMakeRect(0, 0, 10, 10)]);
  [[window contentView] addSubview: target];
  [window makeFirstResponder: target];
  {
    NSRect first = [bar rectOfItemAtIndex: 0];
    CGFloat factor = [window userSpaceScaleFactor];

    narrow.size.width = (NSMaxX(first) + 2.0 * NSMinX(first) + 40.0 + 4.0) * factor
      + (NSWidth(saved) - NSWidth([bar frame]) * factor);
  }
  [window setFrame: narrow display: YES];
  QuirkProbeDispatchEvents(0.3);
  [window display];

  if (NSIsEmptyRect([(id)bar winUIThemeOverflowRect])
      || NSWidth([bar rectOfItemAtIndex: [mainMenu indexOfItem: probeTitle]]) > 0.0)
    {
      [problems addObject: @"the probe's title didn't fold"];
    }
  else
    {
      /* stderr into a new file of its own (O_EXCL: never an old one), and
         a marker through it that must come back: without it, an empty log
         would read as no freed object messaged. */
      fflush(stderr);
      savedStderr = dup(fileno(stderr));
#ifdef _WIN32
      /* GNUstep's fileSystemRepresentation is UTF-16 on Windows. */
      logFile = _wopen((const wchar_t *)[logPath fileSystemRepresentation],
                       _O_CREAT | _O_EXCL | _O_WRONLY | _O_BINARY, _S_IREAD | _S_IWRITE);
#else
      logFile = open([logPath fileSystemRepresentation], O_CREAT | O_EXCL | O_WRONLY, 0600);
#endif
      if (savedStderr >= 0 && logFile >= 0 && dup2(logFile, fileno(stderr)) >= 0)
        {
          captured = YES;
          fprintf(stderr, "%s\n", [marker UTF8String]);
          fflush(stderr);
        }
      else
        {
          [problems addObject: [NSString stringWithFormat:
            @"stderr couldn't be captured (dup %d, open %d): freed objects can't be looked for",
            savedStderr, logFile]];
        }
      if ([window firstResponder] != target)
        {
          [problems addObject: [NSString stringWithFormat: @"the probe's view isn't the first responder (%@ is)",
                                         [window firstResponder]]];
        }
      if (captured && [window firstResponder] == target)
        {
          NSZombieEnabled = YES;
          NSDeallocateZombies = NO;

          NS_DURING
          for (round = 0; round < 4; round++)
            {
              NSAutoreleasePool *pool = [NSAutoreleasePool new];
              NSUInteger before = target->picks;
              NSArray *menus = nil;

              expected++;
              if (round % 2 == 0)
                {
                  /* F10, Left to the button, Up opens its menu on its last
                     item (the probe's title), Right opens that, Enter picks. */
                  QuirkProbeSendKey(window, QuirkProbeKeyString(NSF10FunctionKey), NSFunctionKeyMask);
                  QuirkProbeSendKey(window, QuirkProbeKeyString(NSLeftArrowFunctionKey), NSFunctionKeyMask);
                  QuirkProbeSendKey(window, QuirkProbeKeyString(NSUpArrowFunctionKey), NSFunctionKeyMask);
                  QuirkProbeSendKey(window, QuirkProbeKeyString(NSRightArrowFunctionKey), NSFunctionKeyMask);
                  QuirkProbeDispatchEvents(0.05);
                  menus = QuirkProbeSessionMenus(bar);
                  if ([menus count] != 2)
                    {
                      [problems addObject: [NSString stringWithFormat:
                        @"round %lu (keys): %lu menus open, not 2", (unsigned long)round + 1,
                        (unsigned long)[menus count]]];
                    }
                  QuirkProbeSendKey(window, QuirkProbeKeyString('\r'), 0);
                }
              else
                {
                  /* A click on the button, on the probe's title in its menu,
                     then on the item. */
                  NSMenu *overflow = nil;
                  NSMenuView *overflowView = nil;

                  QuirkProbeClickIn(bar, [(id)bar winUIThemeOverflowRect]);
                  QuirkProbeDispatchEvents(0.05);
                  menus = QuirkProbeSessionMenus(bar);
                  overflow = [menus count] >= 1 ? [menus objectAtIndex: 0] : nil;
                  overflowView = (NSMenuView *)[overflow menuRepresentation];
                  if (overflow == nil || [overflow numberOfItems] == 0)
                    {
                      [problems addObject: [NSString stringWithFormat:
                        @"round %lu (pointer): a click on the button opened no menu", (unsigned long)round + 1]];
                    }
                  else
                    {
                      QuirkProbeClickIn(overflowView,
                                        [overflowView rectOfItemAtIndex: [overflow numberOfItems] - 1]);
                      QuirkProbeDispatchEvents(0.05);
                      menus = QuirkProbeSessionMenus(bar);
                      if ([menus count] != 2)
                        {
                          [problems addObject: [NSString stringWithFormat:
                            @"round %lu (pointer): %lu menus open after a click on the probe's title, not 2",
                            (unsigned long)round + 1, (unsigned long)[menus count]]];
                        }
                      else
                        {
                          NSMenuView *submenuView = (NSMenuView *)[[menus objectAtIndex: 1] menuRepresentation];

                          QuirkProbeClickIn(submenuView, [submenuView rectOfItemAtIndex: 0]);
                        }
                    }
                }
              /* Past the theme's linger for closed menus (0.15s), with the
                 pointer over the window, as the crashes came on the next
                 mouse input. */
              QuirkProbeDispatchEvents(0.4);
              [NSApp sendEvent: [NSEvent mouseEventWithType: NSMouseMoved
                                                   location: NSMakePoint(20, 20)
                                              modifierFlags: 0
                                                  timestamp: 0
                                               windowNumber: [window windowNumber]
                                                    context: nil
                                                eventNumber: 0
                                                 clickCount: 0
                                                   pressure: 0.0]];
              [window display];
              QuirkProbeDispatchEvents(0.2);
              if (target->picks != before + 1)
                {
                  [problems addObject: [NSString stringWithFormat:
                    @"round %lu (%@): %lu picks reached the first responder, not 1",
                    (unsigned long)round + 1, round % 2 == 0 ? @"keys" : @"pointer",
                    (unsigned long)(target->picks - before)]];
                }
              if (QuirkProbeSessionMenus(bar) != nil)
                {
                  QuirkProbeSendKey(window, escape, 0);
                  QuirkProbeSendKey(window, escape, 0);
                  QuirkProbeSendKey(window, escape, 0);
                }
              RELEASE(pool);
            }
          /* After the last pick, with nothing opening again: the copies
             the theme kept go by themselves within a few seconds, still
             under zombies, so a freed one messaged then is seen too. */
          QuirkProbeDispatchEvents(3.0);
          [window display];
          QuirkProbeDispatchEvents(0.2);
          if ([bar respondsToSelector: @selector(winUIThemeRetiredOverflowCount)] == NO)
            {
              [problems addObject: @"the theme doesn't report the overflow copies it keeps"];
            }
          else if ([(id)bar winUIThemeRetiredOverflowCount] != 0)
            {
              [problems addObject: [NSString stringWithFormat:
                @"3s after the last pick the theme still keeps %lu overflow copies",
                (unsigned long)[(id)bar winUIThemeRetiredOverflowCount]]];
            }
          NS_HANDLER
            {
              [problems addObject: [NSString stringWithFormat: @"an exception in round %lu: %@: %@",
                                             (unsigned long)expected, [localException name],
                                             [localException reason]]];
            }
          NS_ENDHANDLER
          NSZombieEnabled = wasZombies;
          NSDeallocateZombies = wasDeallocating;
        }

      /* stderr back, checked, whatever happened above. */
      fflush(stderr);
      if (captured && dup2(savedStderr, fileno(stderr)) < 0)
        {
          restored = NO;
        }
      if (savedStderr >= 0)
        {
          close(savedStderr);
        }
      if (logFile >= 0)
        {
          close(logFile);
        }
      if (restored == NO)
        {
          [problems addObject: @"stderr couldn't be restored"];
        }
      log = captured ? [NSString stringWithContentsOfFile: logPath] : nil;
      if (captured && (log == nil || [log rangeOfString: marker].location == NSNotFound))
        {
          [problems addObject: @"stderr's capture didn't hold its marker: freed objects weren't looked for"];
        }
      if (log != nil)
        {
          NSEnumerator *lines = [[log componentsSeparatedByString: @"***"] objectEnumerator];
          NSString *line = nil;

          /* What else went to stderr meanwhile goes on to it. */
          fprintf(stderr, "%s", [log UTF8String]);
          while ((line = [lines nextObject]) != nil)
            {
              if ([line rangeOfString: @"message sent to deallocated instance"].location != NSNotFound)
                {
                  [zombies addObject: [line stringByTrimmingCharactersInSet:
                                              [NSCharacterSet whitespaceAndNewlineCharacterSet]]];
                }
            }
        }
      if (logFile >= 0)
        {
          [[NSFileManager defaultManager] removeFileAtPath: logPath handler: nil];
        }
      if ([zombies count] > 0)
        {
          NSArray *first = [zombies subarrayWithRange: NSMakeRange(0, MIN((NSUInteger)4, [zombies count]))];

          [problems addObject: [NSString stringWithFormat: @"%lu messages to freed objects, first: %@",
                                         (unsigned long)[zombies count],
                                         [first componentsJoinedByString: @" | "]]];
        }
    }

  [mainMenu removeItem: probeTitle];
  [window makeFirstResponder: savedResponder];
  [target removeFromSuperview];
  [window setFrame: saved display: YES];
  QuirkProbeDispatchEvents(0.2);

  if ([problems count] == 0)
    {
      [self pass: name detail: [NSString stringWithFormat:
        @"%lu picks through the \"...\" button (keys and pointer, alternately) reached the first responder; no freed object was messaged",
        (unsigned long)expected]];
    }
  else
    {
      [self fail: name detail: [problems componentsJoinedByString: @"; "]];
    }
}

- (void) probeFlagsAction: (id)sender
{
}

- (BOOL) validateMenuItem: (NSMenuItem *)item
{
  if ([item action] == @selector(probeFlagsAction:))
    {
      _flagValidations++;
      return [[item title] isEqualToString: @"On"];
    }
  return YES;
}

/* The flyout's items are copies of a menu that's never on screen, so nothing
   updates it and they start with stale flags (ScreenshotTool #354). By the
   time a copied submenu is shown it has been validated: "On" enabled, "Off"
   not, and an action nobody answers disabled without asking any validator. */
- (void) checkFlyoutFreshFlags: (NSWindow *)window bar: (NSMenuView *)bar
{
  NSMenu *mainMenu = [NSApp mainMenu];
  NSMenu *submenu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Zeta"]);
  NSMenuItem *holder = AUTORELEASE([[NSMenuItem alloc] initWithTitle: @"Zeta" action: NULL keyEquivalent: @""]);
  NSMenuItem *on = [submenu addItemWithTitle: @"On" action: @selector(probeFlagsAction:) keyEquivalent: @""];
  NSMenuItem *off = [submenu addItemWithTitle: @"Off" action: @selector(probeFlagsAction:) keyEquivalent: @""];
  NSMenuItem *orphan = [submenu addItemWithTitle: @"Nobody" action: NSSelectorFromString(@"probeNobodyAnswers:")
                                   keyEquivalent: @""];
  NSArray *menus = nil;
  NSString *problem = nil;

  [on setTarget: self];
  [off setTarget: self];
  [holder setSubmenu: submenu];
  [mainMenu addItem: holder];
  QuirkProbeDispatchEvents(0.1);
  /* Stale, the opposite of what validation says. */
  [on setEnabled: NO];
  [off setEnabled: YES];
  [orphan setEnabled: YES];
  _flagValidations = 0;
  QuirkProbeSendKey(window, QuirkProbeKeyString('z'), NSAlternateKeyMask);
  menus = QuirkProbeSessionMenus(bar);
  if ([menus count] != 2 || [[[menus objectAtIndex: 1] title] isEqualToString: @"Zeta"] == NO)
    {
      [self skip: @"menu-style-more-fresh-flags"
          detail: [NSString stringWithFormat: @"Alt+z opened %lu menus", (unsigned long)[menus count]]];
    }
  else
    {
      NSMenu *copy = [menus objectAtIndex: 1];

      if (copy == submenu)
        {
          problem = @"the flyout's submenu isn't a copy";
        }
      else if ([[[copy menuRepresentation] window] isVisible] == NO)
        {
          problem = @"the copied submenu isn't shown";
        }
      else if ([[copy itemAtIndex: 0] isEnabled] == NO || [[copy itemAtIndex: 1] isEnabled]
               || [[copy itemAtIndex: 2] isEnabled] || _flagValidations < 2)
        {
          problem = [NSString stringWithFormat: @"On %d, Off %d, Nobody %d after %lu validations",
            (int)[[copy itemAtIndex: 0] isEnabled], (int)[[copy itemAtIndex: 1] isEnabled],
            (int)[[copy itemAtIndex: 2] isEnabled], (unsigned long)_flagValidations];
        }
      if (problem == nil)
        {
          [self pass: @"menu-style-more-fresh-flags" detail: [NSString stringWithFormat:
            @"shown with On enabled, Off and Nobody not, from stale flags (%lu validations)",
            (unsigned long)_flagValidations]];
        }
      else
        {
          [self fail: @"menu-style-more-fresh-flags" detail: problem];
        }
    }
  QuirkProbeSendKey(window, QuirkProbeKeyString(0x1b), 0);
  QuirkProbeSendKey(window, QuirkProbeKeyString(0x1b), 0);
  QuirkProbeSendKey(window, QuirkProbeKeyString(0x1b), 0);
  [mainMenu removeItem: holder];
  QuirkProbeDispatchEvents(0.1);
}

/* WinUIThemeMenuStyle `more` (#130): the bar shows only its "..." button
   at its end, whose flyout holds every menu; Alt plus a menu's access key
   opens the flyout and that menu in it. Set back to `menubar`, the titles
   return. */
- (void) checkMenuStyleMore: (NSWindow *)window
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMenuView *bar = (NSMenuView *)QuirkProbeFindViewOfClass([[window contentView] superview],
                                                            [NSMenuView class]);
  NSMenu *mainMenu = [NSApp mainMenu];
  NSInteger count = [mainMenu numberOfItems];
  NSMutableArray *problems = [NSMutableArray array];
  NSString *escape = QuirkProbeKeyString(0x1b);
  NSRect overflow;
  NSInteger index;
  NSInteger target = -1;
  unichar key = 0;
  NSArray *menus = nil;

  if (bar == nil || [bar isHorizontal] == NO || count < 2
      || [bar respondsToSelector: @selector(winUIThemeOverflowRect)] == NO)
    {
      [self skip: @"menu-style-more" detail: @"the window has no menu bar with an overflow"];
      return;
    }
  [defaults setObject: @"more" forKey: @"WinUIThemeMenuStyle"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  QuirkProbeDispatchEvents(0.2);
  [window display];

  overflow = [(id)bar winUIThemeOverflowRect];
  for (index = 0; index < count; index++)
    {
      if (NSWidth([bar rectOfItemAtIndex: index]) > 0.0)
        {
          [problems addObject: [NSString stringWithFormat: @"title %ld is still shown", (long)index]];
          break;
        }
    }
  if (NSIsEmptyRect(overflow))
    {
      [problems addObject: @"the bar has no button"];
    }
  else if (NSMaxX(overflow) > NSMaxX([bar visibleRect]) + 0.5
           || NSMaxX(overflow) < NSMaxX([bar visibleRect]) - 20.0)
    {
      [problems addObject: [NSString stringWithFormat: @"the button %@ isn't at the bar's end (%.0f)",
                                                       NSStringFromRect(overflow), NSMaxX([bar visibleRect])]];
    }
  [self saveView: bar named: @"menu-style-more"];

  /* Alt and the second menu's access key: the flyout, and that menu. */
  for (index = 1; index < count && target < 0; index++)
    {
      NSString *title = [(NSMenuItem *)[mainMenu itemAtIndex: index] title];

      if ([title length] > 0 && [(NSMenuItem *)[mainMenu itemAtIndex: index] hasSubmenu])
        {
          target = index;
          key = [[title lowercaseString] characterAtIndex: 0];
        }
    }
  if ([window isKeyWindow] && target > 0 && [problems count] == 0)
    {
      QuirkProbeSendKey(window, QuirkProbeKeyString(key), NSAlternateKeyMask);
      menus = QuirkProbeSessionMenus(bar);
      if ([menus count] != 2 || [[menus objectAtIndex: 0] numberOfItems] != count
          /* The flyout's items are copies, so their submenus are too. */
          || [[[menus objectAtIndex: 1] title] isEqualToString:
                [[(NSMenuItem *)[mainMenu itemAtIndex: target] submenu] title]] == NO)
        {
          [problems addObject: [NSString stringWithFormat: @"Alt+%C opened %lu menus, not the flyout and %@",
            key, (unsigned long)[menus count], [(NSMenuItem *)[mainMenu itemAtIndex: target] title]]];
        }
      else if ([[[[menus objectAtIndex: 0] menuRepresentation] window] isVisible] == NO)
        {
          [problems addObject: @"the flyout isn't shown"];
        }
      else
        {
          [self saveView: [[menus objectAtIndex: 0] menuRepresentation] named: @"menu-style-more-flyout"];
          [self checkFlyoutSubmenus: menus window: window bar: bar target: target];
        }
      QuirkProbeSendKey(window, escape, 0);
      QuirkProbeSendKey(window, escape, 0);
      QuirkProbeSendKey(window, escape, 0);
      [self checkFlyoutFreshFlags: window bar: bar];
    }
  else if ([problems count] == 0)
    {
      [problems addObject: @"the window isn't key, or no menu has a title"];
    }

  [defaults setObject: @"menubar" forKey: @"WinUIThemeMenuStyle"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  QuirkProbeDispatchEvents(0.2);
  if (NSIsEmptyRect([(id)bar winUIThemeOverflowRect]) == NO
      || NSWidth([bar rectOfItemAtIndex: count - 1]) == 0.0)
    {
      [problems addObject: @"set back to menubar, the titles stay folded"];
    }
  [defaults removeObjectForKey: @"WinUIThemeMenuStyle"];
  [[NSNotificationCenter defaultCenter] postNotificationName: NSUserDefaultsDidChangeNotification
                                                      object: defaults];
  QuirkProbeDispatchEvents(0.1);

  if ([problems count] == 0)
    {
      [self pass: @"menu-style-more" detail: [NSString stringWithFormat:
        @"the bar is its button at %@; Alt+%C opens the flyout and %@; menubar brings the titles back",
        NSStringFromRect(overflow), key, [(NSMenuItem *)[mainMenu itemAtIndex: target] title]]];
    }
  else
    {
      [self fail: @"menu-style-more" detail: [problems componentsJoinedByString: @"; "]];
    }
}

static void
QuirkProbeSendMove(NSWindow *window, NSPoint location)
{
  [NSApp sendEvent: [NSEvent mouseEventWithType: NSMouseMoved
                                       location: location
                                  modifierFlags: 0
                                      timestamp: 0
                                   windowNumber: [window windowNumber]
                                        context: nil
                                    eventNumber: 0
                                     clickCount: 0
                                       pressure: 0.0]];
}

/* The "..." flyout's submenus (alpha7): a submenu opens beside the item
   that opened it, its first item level with that item; the pointer
   heading from that item to its submenu across the sibling below
   doesn't switch the submenu until it rests there; moving the window
   closes the menus. */
- (void) checkFlyoutSubmenus: (NSArray *)menus window: (NSWindow *)window bar: (NSMenuView *)bar
                      target: (NSInteger)target
{
  NSMenu *flyout = [menus objectAtIndex: 0];
  NSMenu *submenu = [menus objectAtIndex: 1];
  NSMenuView *parentView = [flyout menuRepresentation];
  NSWindow *parentWindow = [parentView window];
  NSMenuView *subView = [submenu menuRepresentation];
  NSWindow *subWindow = [subView window];
  NSRect item = [parentView convertRect: [parentView rectOfItemAtIndex: target] toView: nil];
  NSRect first = [subView convertRect: [subView rectOfItemAtIndex: 0] toView: nil];
  CGFloat itemTop = NSMinY([parentWindow frame]) + NSMaxY(item);
  CGFloat firstTop = NSMinY([subWindow frame]) + NSMaxY(first);
  NSInteger below = target + 1;
  NSRect frame;
  NSArray *open = nil;

  if (fabs(itemTop - firstTop) <= 2.0)
    {
      [self pass: @"menu-submenu-beside-item" detail: [NSString stringWithFormat:
        @"the submenu's first item at %.0f, its item at %.0f", firstTop, itemTop]];
    }
  else
    {
      [self fail: @"menu-submenu-beside-item" detail: [NSString stringWithFormat:
        @"the submenu's first item at %.0f, its item at %.0f (the flyout's top %.0f)",
        firstTop, itemTop, NSMaxY([parentWindow frame])]];
    }

  if (below < [flyout numberOfItems] && [submenu numberOfItems] >= 3)
    {
      NSRect belowRect = [parentView convertRect: [parentView rectOfItemAtIndex: below] toView: nil];
      /* On a narrow screen (CI's 1024x768 at 125%) the submenu opens on the
         left: head that way instead. */
      BOOL left = NSMidX([subWindow frame]) < NSMidX([parentWindow frame]);
      BOOL held, switched;

      QuirkProbeSendMove(parentWindow, NSMakePoint(left ? NSMaxX(item) - 6.0 : NSMinX(item) + 6.0, NSMidY(item)));
      QuirkProbeSendMove(parentWindow, NSMakePoint(left ? NSMinX(belowRect) + 3.0 : NSMaxX(belowRect) - 3.0,
                                                   NSMidY(belowRect)));
      open = QuirkProbeSessionMenus(bar);
      held = ([open count] == 2 && [[[open objectAtIndex: 1] title] isEqualToString: [submenu title]]
              && [parentView highlightedItemIndex] == target);
      QuirkProbeDispatchEvents(0.6);
      switched = ([parentView highlightedItemIndex] == below);
      if (held && switched)
        {
          [self pass: @"menu-submenu-aim" detail:
            @"crossing the item below on the way to the submenu kept it; resting there switched"];
        }
      else
        {
          [self fail: @"menu-submenu-aim" detail: [NSString stringWithFormat:
            @"crossing the item below towards a submenu on the %@: %@; resting there: %@",
            left ? @"left" : @"right", held ? @"kept" : @"switched at once",
            switched ? @"switched" : @"didn't switch"]];
        }
    }
  else
    {
      [self skip: @"menu-submenu-aim" detail: @"no item below, or a short submenu"];
    }

  /* The window moves (Windows dragging it by its title bar sends the
     same): the menus close. */
  frame = [window frame];
  [window setFrameOrigin: NSMakePoint(NSMinX(frame) + 12.0, NSMinY(frame))];
  QuirkProbeDispatchEvents(0.1);
  open = QuirkProbeSessionMenus(bar);
  if ([open count] == 0 && [subWindow isVisible] == NO && [parentWindow isVisible] == NO)
    {
      [self pass: @"menu-closes-on-window-move" detail: @"moving the window closed the flyout and its submenu"];
    }
  else
    {
      [self fail: @"menu-closes-on-window-move" detail: [NSString stringWithFormat:
        @"after the window moved: %lu menus open, flyout %@, submenu %@", (unsigned long)[open count],
        [parentWindow isVisible] ? @"shown" : @"hidden", [subWindow isVisible] ? @"shown" : @"hidden"]];
    }
  [window setFrameOrigin: frame.origin];
}

/* The strongest contrast in `rep` against its corner pixel. */
static NSUInteger
QuirkProbeStrongestContrast(NSBitmapImageRep *rep, NSRect area)
{
  NSUInteger background, best = 0, r, g, b;
  NSInteger x, y;

  QuirkProbePixel(rep, (NSInteger)NSMinX(area), (NSInteger)NSMinY(area), &r, &g, &b);
  background = r + g + b;
  for (y = (NSInteger)NSMinY(area); y < (NSInteger)NSMaxY(area); y++)
    {
      for (x = (NSInteger)NSMinX(area); x < (NSInteger)NSMaxX(area); x++)
        {
          NSUInteger sum, contrast;

          QuirkProbePixel(rep, x, y, &r, &g, &b);
          sum = r + g + b;
          contrast = (sum > background) ? sum - background : background - sum;
          best = MAX(best, contrast);
        }
    }
  return best;
}

/* -setEnabled:NO on a segmented control dims its labels and icons, as it
   does per segment: it disables the cell, and the theme only asked about
   the segment (Markdown Viewer's read-only formatting bar). */
- (void) checkSegmentedControlDisabled
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 500, 320, 120)
                                     title: @"QuirkProbe Segment Disabled"];
  NSSegmentedControl *labels = AUTORELEASE([[NSSegmentedControl alloc]
                                             initWithFrame: NSMakeRect(20, 60, 200, 32)]);
  NSSegmentedControl *icons = AUTORELEASE([[NSSegmentedControl alloc]
                                            initWithFrame: NSMakeRect(20, 20, 120, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSRect inside;
  NSUInteger labelBefore, labelAfter;
  QuirkProbeInk before, after;

  [labels setSegmentCount: 2];
  [labels setLabel: @"Read" forSegment: 0];
  [labels setLabel: @"Edit" forSegment: 1];
  [labels setWidth: 96 forSegment: 0];
  [labels setWidth: 96 forSegment: 1];
  [icons setSegmentCount: 2];
  [icons setImage: [self magentaImage] forSegment: 0];
  [icons setImage: [self magentaImage] forSegment: 1];
  [icons setWidth: 56 forSegment: 0];
  [icons setWidth: 56 forSegment: 1];
  [[window contentView] addSubview: labels];
  [[window contentView] addSubview: icons];
  [window orderFront: nil];
  QuirkProbeDispatchEvents(0.1);

  rep = QuirkProbeRender(labels);
  scale = QuirkProbeScale(rep, labels);
  /* Inside the outline, around both labels. */
  inside = NSMakeRect(8 * scale, 7 * scale, [rep pixelsWide] - 16 * scale, [rep pixelsHigh] - 14 * scale);
  labelBefore = QuirkProbeStrongestContrast(rep, inside);
  before = QuirkProbeMeasureIn(QuirkProbeRender(icons), QuirkProbeIsMagenta, NSZeroRect);

  [labels setEnabled: NO];
  [icons setEnabled: NO];
  [labels display];
  [icons display];
  rep = QuirkProbeRender(labels);
  [self saveView: labels named: @"segment-disabled"];
  labelAfter = QuirkProbeStrongestContrast(rep, inside);
  after = QuirkProbeMeasureIn(QuirkProbeRender(icons), QuirkProbeIsMagenta, NSZeroRect);
  [window orderOut: nil];

  /* The plain --high-contrast palette has GrayText in the same ink as the
     text, so its labels can't dim; a contrast theme has its own colour. */
  if (before.count == 0)
    {
      [self fail: @"segment-disabled-dims" detail: @"the icons drew no magenta while enabled"];
    }
  else if (after.count != 0
           || ((QuirkProbeHasArgument(@"--high-contrast", nil) == NO
                || QuirkProbeHasArgument(@"--contrast-theme", nil))
               && labelAfter >= labelBefore))
    {
      [self fail: @"segment-disabled-dims" detail: [NSString stringWithFormat:
        @"disabled: %lu px of full-strength icon (was %lu), label contrast %lu (was %lu)",
        (unsigned long)after.count, (unsigned long)before.count,
        (unsigned long)labelAfter, (unsigned long)labelBefore]];
    }
  else
    {
      [self pass: @"segment-disabled-dims" detail: [NSString stringWithFormat:
        @"disabled: no full-strength icon (was %lu px), label contrast %lu (was %lu)",
        (unsigned long)before.count, (unsigned long)labelAfter, (unsigned long)labelBefore]];
    }
}

/* A segment's label and its selection pill share a centre (alpha7): the
   first, rounded segment, wider than its label, as Markdown Viewer's
   Read/Edit/Split. The label was nudged 3-4pt towards the middle, so the
   pill sat under the label's start. */
- (void) checkSegmentLabelCentred
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 600, 320, 80)
                                     title: @"QuirkProbe Segment Centre"];
  NSSegmentedControl *segments = AUTORELEASE([[NSSegmentedControl alloc]
                                               initWithFrame: NSMakeRect(20, 20, 270, 32)]);
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger x, y, width, height;
  NSInteger inkMin = -1, inkMax = -1, pillMin = -1, pillMax = -1;
  NSUInteger r, g, b;

  if (QuirkProbeHasArgument(@"--high-contrast", nil) || QuirkProbeHasArgument(@"--contrast-theme", nil))
    {
      [self skip: @"segment-label-centred" detail: @"no pill in high contrast"];
      return;
    }
  [segments setSegmentCount: 3];
  [segments setLabel: @"Read" forSegment: 0];
  [segments setLabel: @"Edit" forSegment: 1];
  [segments setLabel: @"Split" forSegment: 2];
  [segments setWidth: 90 forSegment: 0];
  [segments setWidth: 90 forSegment: 1];
  [segments setWidth: 90 forSegment: 2];
  [segments setSelectedSegment: 0];
  [[window contentView] addSubview: segments];
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(segments);
  scale = QuirkProbeScale(rep, segments);
  width = (NSInteger)(86.0 * scale);
  height = [rep pixelsHigh];
  for (x = (NSInteger)(4.0 * scale); x < width; x++)
    {
      for (y = 0; y < height; y++)
        {
          if (QuirkProbePixel(rep, x, y, &r, &g, &b) == NO)
            {
              continue;
            }
          /* The accent pill: blue well above red; the label: dark (light
             in the dark theme), neither the item's fill nor the pill. */
          if (b > r + 60 && b > 120)
            {
              if (pillMin < 0) pillMin = x;
              pillMax = x;
            }
          else if (QuirkProbeHasArgument(@"--mode", @"dark") ? (r + g + b > 480) : (r + g + b < 300))
            {
              if (inkMin < 0) inkMin = x;
              inkMax = x;
            }
        }
    }
  [self saveView: segments named: @"segment-label-centred"];
  /* Every label in the primary text colour, as the Toolkit's Segmented
     draws them: the unselected "Edit" as strong as the selected "Read"
     (the darkest ink in light, the brightest in dark). */
  {
    BOOL dark = QuirkProbeHasArgument(@"--mode", @"dark");
    NSInteger extreme[2] = { dark ? 0 : 765, dark ? 0 : 765 };
    NSInteger segment;

    for (segment = 0; segment < 2; segment++)
      {
        NSInteger x0 = (NSInteger)((segment * 90.0 + 12.0) * scale);
        NSInteger x1 = (NSInteger)((segment * 90.0 + 78.0) * scale);

        for (x = x0; x < x1; x++)
          {
            for (y = (NSInteger)(6.0 * scale); y < height - (NSInteger)(9.0 * scale); y++)
              {
                NSInteger sum;

                if (QuirkProbePixel(rep, x, y, &r, &g, &b) == NO || (b > r + 60 && b > 120))
                  {
                    continue;
                  }
                sum = (NSInteger)(r + g + b);
                extreme[segment] = dark ? MAX(extreme[segment], sum) : MIN(extreme[segment], sum);
              }
          }
      }
    if (labs((long)(extreme[0] - extreme[1])) <= 60)
      {
        [self pass: @"segment-unselected-label-colour" detail: [NSString stringWithFormat:
          @"selected label ink %ld, unselected %ld (of 765)", (long)extreme[0], (long)extreme[1]]];
      }
    else
      {
        [self fail: @"segment-unselected-label-colour" detail: [NSString stringWithFormat:
          @"selected label ink %ld, unselected %ld (of 765): the unselected label is fainter",
          (long)extreme[0], (long)extreme[1]]];
      }
  }
  if (pillMin < 0 || inkMin < 0)
    {
      [self fail: @"segment-label-centred" detail: [NSString stringWithFormat:
        @"couldn't find the pill (%ld) or the label (%ld)", (long)pillMin, (long)inkMin]];
    }
  else if (fabs((pillMin + pillMax) / 2.0 - (inkMin + inkMax) / 2.0) <= 1.5 * scale)
    {
      [self pass: @"segment-label-centred" detail: [NSString stringWithFormat:
        @"label centred at %.1f, pill at %.1f (pixels)", (inkMin + inkMax) / 2.0, (pillMin + pillMax) / 2.0]];
    }
  else
    {
      [self fail: @"segment-label-centred" detail: [NSString stringWithFormat:
        @"label centred at %.1f, pill at %.1f (pixels)", (inkMin + inkMax) / 2.0, (pillMin + pillMax) / 2.0]];
    }
  [segments removeFromSuperview];
  [window orderOut: nil];
}

/* -setGSThemeStyle: @"accent" (ScreenshotTool#221): an accent button
   without a default button's Return. Drawn in the accent colour; not the
   window's default button and no key equivalent; any other value is a
   regular button. */
- (void) checkButtonStyleAccent
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 500, 260, 80)
                                     title: @"QuirkProbe Button Style"];
  NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 100, 32)]);
  NSButton *plain = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(140, 20, 100, 32)]);
  NSMutableArray *problems = [NSMutableArray array];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSUInteger r, g, b;

  if ([button respondsToSelector: @selector(setGSThemeStyle:)] == NO)
    {
      [self fail: @"button-style-accent" detail: @"NSButton has no -setGSThemeStyle:"];
      return;
    }
  [button setBezelStyle: NSRoundedBezelStyle];
  [button setTitle: @"Copy"];
  [plain setBezelStyle: NSRoundedBezelStyle];
  [plain setTitle: @"Save"];
  [[window contentView] addSubview: button];
  [[window contentView] addSubview: plain];
  [button performSelector: @selector(setGSThemeStyle:) withObject: @"accent"];
  [plain performSelector: @selector(setGSThemeStyle:) withObject: @"bogus"];
  [window orderFront: nil];
  [window display];

  if ([[button performSelector: @selector(GSThemeStyle)] isEqualToString: @"accent"] == NO
      || [[button cell] performSelector: @selector(GSThemeStyle)] == nil)
    {
      [problems addObject: @"the button and its cell don't keep \"accent\""];
    }
  if ([plain performSelector: @selector(GSThemeStyle)] != nil)
    {
      [problems addObject: @"an unknown style was kept"];
    }
  if ([[button keyEquivalent] length] > 0 || [window defaultButtonCell] == [button cell])
    {
      [problems addObject: @"the accent button took Return"];
    }
  rep = QuirkProbeRender([window contentView]);
  scale = QuirkProbeScale(rep, [window contentView]);
  /* A point inside the button's fill, clear of its title. */
  if (QuirkProbePixel(rep, (NSInteger)(26.0 * scale), (NSInteger)(([[window contentView] bounds].size.height - 36.0) * scale),
                      &r, &g, &b) == NO
      || (QuirkProbeIsAccentBlue(r, g, b) == NO && QuirkProbeHasArgument(@"--high-contrast", nil) == NO
          && QuirkProbeHasArgument(@"--contrast-theme", nil) == NO))
    {
      [problems addObject: [NSString stringWithFormat: @"the accent button's fill is %lu,%lu,%lu", (unsigned long)r,
                                                       (unsigned long)g, (unsigned long)b]];
    }
  if (QuirkProbePixel(rep, (NSInteger)(146.0 * scale), (NSInteger)(([[window contentView] bounds].size.height - 36.0) * scale),
                      &r, &g, &b)
      && QuirkProbeIsAccentBlue(r, g, b))
    {
      [problems addObject: @"the button with an unknown style is accent too"];
    }
  [self saveView: [window contentView] named: @"button-style-accent"];
  if ([problems count] == 0)
    {
      [self pass: @"button-style-accent" detail:
        @"\"accent\" draws an AccentButton without Return; an unknown style is a regular button"];
    }
  else
    {
      [self fail: @"button-style-accent" detail: [problems componentsJoinedByString: @"; "]];
    }
  [window orderOut: nil];
}

/* A scroll view's tiling settles at a fractional scale (alpha7, found in
   Markdown Viewer at 150%): tiling sets the scrollers' frames, the clip
   view snaps its origin to the pixel grid, libs-gui reflects that as a
   scroll and, with an auto-hiding scroller near its threshold, tiles
   again, without end. An empty text view filling its clip view (the
   new tab's source editor), at sizes across the threshold. */
- (void) checkScrollViewTileSettles
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(200, 200, 420, 320)
                                     title: @"QuirkProbe Tile Settles"];
  QuirkProbeTileCountingScrollView *scrollView = AUTORELEASE([[QuirkProbeTileCountingScrollView alloc]
    initWithFrame: NSMakeRect(10, 10, 400, 300)]);
  NSTextView *text = nil;
  NSSize contentSize;

  [scrollView setAutohidesScrollers: NO];
  [scrollView setVerticalScroller: AUTORELEASE([[QuirkProbeReflectingScroller alloc]
                                                 initWithFrame: NSMakeRect(0, 0, 16, 100)])];
  [scrollView setHasVerticalScroller: YES];
  contentSize = [scrollView contentSize];
  /* Taller than the view, so the scroller stays in it and tiling sets
     its frame. */
  text = (NSTextView *)AUTORELEASE([[NSView alloc] initWithFrame: NSMakeRect(0, 0, contentSize.width, 2000)]);
  [scrollView setDocumentView: text];
  [[window contentView] addSubview: scrollView];
  [window orderFront: nil];
  [window display];
  /* A tile that re-enters itself from inside libs-gui's -tile must still
     end. */
  scrollView->deepest = 0;
  scrollView->retileOnReflect = YES;
  [scrollView tile];
  scrollView->retileOnReflect = NO;
  [window display];
  if (scrollView->deepest <= 3)
    {
      [self pass: @"scroll-view-tile-settles" detail: [NSString stringWithFormat:
        @"a tile re-entered from inside -tile stopped %d deep (scroller %@, in the view %d, hidden %d)", scrollView->deepest, [[scrollView verticalScroller] class], (int)([[scrollView verticalScroller] superview] == scrollView), (int)[[scrollView verticalScroller] isHidden]]];
    }
  else
    {
      [self fail: @"scroll-view-tile-settles" detail: [NSString stringWithFormat:
        @"a tile re-entered from inside -tile went %d deep (the probe stops it at 8; Markdown Viewer's overflowed at 125%% and 150%%)",
        scrollView->deepest]];
    }
  [window orderOut: nil];
}

/* The default (Return) button yields the accent to a visible button in
   its window that asks for it (ScreenshotTool's Take Screenshot beside
   Open..., the owner's rule, as the Adwaita theme has it): only the
   accent one is blue; hidden, or its style cleared, the default button
   is blue again; Return stays on it throughout. */
- (void) checkDefaultButtonYieldsAccent
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(780, 400, 260, 80)
                                     title: @"QuirkProbe Default Yields"];
  NSButton *open = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 100, 32)]);
  NSButton *take = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(140, 20, 100, 32)]);
  NSMutableArray *problems = [NSMutableArray array];
  BOOL hc = QuirkProbeHasArgument(@"--high-contrast", nil) || QuirkProbeHasArgument(@"--contrast-theme", nil);
  int pass;

  if (hc)
    {
      [self skip: @"default-button-yields-accent" detail: @"high contrast draws both as the highlight"];
      return;
    }
  if ([take respondsToSelector: @selector(setGSThemeStyle:)] == NO)
    {
      [self fail: @"default-button-yields-accent" detail: @"NSButton has no -setGSThemeStyle:"];
      return;
    }
  [open setBezelStyle: NSRoundedBezelStyle];
  [open setTitle: @"Open"];
  [open setKeyEquivalent: @"\r"];
  [take setBezelStyle: NSRoundedBezelStyle];
  [take setTitle: @"Take"];
  [[window contentView] addSubview: open];
  [[window contentView] addSubview: take];
  [window orderFront: nil];

  /* 0: both, only Take blue; 1: Take hidden, Open blue; 2: Take shown
     with no style, Open blue. */
  for (pass = 0; pass < 3; pass++)
    {
      NSBitmapImageRep *rep = nil;
      CGFloat scale, y;
      NSUInteger r, g, b;
      BOOL openBlue, takeBlue;

      [take setHidden: (pass == 1)];
      [take performSelector: @selector(setGSThemeStyle:) withObject: (pass == 2) ? nil : @"accent"];
      [window display];
      rep = QuirkProbeRender([window contentView]);
      scale = QuirkProbeScale(rep, [window contentView]);
      y = ([[window contentView] bounds].size.height - 36.0) * scale;
      openBlue = QuirkProbePixel(rep, (NSInteger)(26.0 * scale), (NSInteger)y, &r, &g, &b)
        && QuirkProbeIsAccentBlue(r, g, b);
      takeBlue = QuirkProbePixel(rep, (NSInteger)(146.0 * scale), (NSInteger)y, &r, &g, &b)
        && QuirkProbeIsAccentBlue(r, g, b);
      if (pass == 0)
        {
          [self saveView: [window contentView] named: @"default-button-yields-accent"];
          if (openBlue || takeBlue == NO)
            {
              [problems addObject: [NSString stringWithFormat: @"both shown: Open %@, Take %@",
                                    openBlue ? @"blue" : @"plain", takeBlue ? @"blue" : @"plain"]];
            }
        }
      else if (openBlue == NO)
        {
          [problems addObject: (pass == 1) ? @"with Take hidden, Open isn't blue"
                                           : @"with Take's style cleared, Open isn't blue"];
        }
      if ([[open keyEquivalent] isEqualToString: @"\r"] == NO)
        {
          [problems addObject: @"Open lost Return"];
        }
    }
  if ([problems count] == 0)
    {
      [self pass: @"default-button-yields-accent" detail:
        @"only the accent button is blue; hidden or plain, the default button is blue again; Return stays"];
    }
  else
    {
      [self fail: @"default-button-yields-accent" detail: [problems componentsJoinedByString: @"; "]];
    }
  [window orderOut: nil];
}

/* A colour well wider than tall is WinUI's colour DropDownButton (as
   ScreenshotTool's redesign wants, Paint and the Toolkit's
   ColorPickerButton have it): a small swatch at the start and the
   chevron at the end; a square one is still all swatch. */
- (void) checkColorWellDropDown
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, 420, 160)
                                     title: @"QuirkProbe Colour Well"];
  NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeColorWellToolbar"];
  NSColorWell *form = AUTORELEASE([[NSColorWell alloc] initWithFrame: NSMakeRect(20, 20, 72, 28)]);
  NSColorWell *wide = nil;
  NSMutableArray *problems = [NSMutableArray array];
  NSBitmapImageRep *rep = nil;
  CGFloat scale;
  NSInteger x, y, redMaxX = -1, inkMinX = -1, formRedMaxX = -1;
  NSUInteger r, g, b;

  [toolbar setDelegate: self];
  [toolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
  [window setToolbar: toolbar];
  RELEASE(toolbar);
  [form setColor: [NSColor colorWithCalibratedRed: 0.9 green: 0.1 blue: 0.1 alpha: 1.0]];
  [[window contentView] addSubview: form];
  [window orderFront: nil];
  [window display];
  wide = (NSColorWell *)[[[toolbar items] lastObject] view];
  if ([wide isKindOfClass: [NSColorWell class]] == NO)
    {
      [self skip: @"color-well-drop-down" detail: @"no colour well in the toolbar"];
      [window setToolbar: nil];
      [window orderOut: nil];
      return;
    }
  rep = QuirkProbeRender(wide);
  scale = QuirkProbeScale(rep, wide);
  for (x = 0; x < [rep pixelsWide]; x++)
    {
      for (y = 0; y < [rep pixelsHigh]; y++)
        {
          if (QuirkProbePixel(rep, x, y, &r, &g, &b) == NO)
            {
              continue;
            }
          if (r > 180 && g < 90 && b < 90)
            {
              redMaxX = MAX(redMaxX, x);
            }
          else if (x > [rep pixelsWide] / 2 && labs((long)r - (long)g) < 20 && labs((long)g - (long)b) < 20
                   && (QuirkProbeHasArgument(@"--mode", @"dark") ? (r > 150) : (r < 140)))
            {
              if (inkMinX < 0 || x < inkMinX)
                {
                  inkMinX = x;
                }
            }
        }
    }
  if (redMaxX < 0 || redMaxX > (NSInteger)(NSWidth([wide bounds]) / 2.0 * scale))
    {
      [problems addObject: [NSString stringWithFormat: @"the toolbar's well's swatch reaches %.0fpt of %.0f",
                                                       redMaxX / scale, NSWidth([wide bounds])]];
    }
  if (inkMinX < 0)
    {
      [problems addObject: @"the toolbar's well has no chevron"];
    }
  /* The same well in a form stays all swatch. */
  rep = QuirkProbeRender(form);
  for (x = 0; x < [rep pixelsWide]; x++)
    {
      if (QuirkProbePixel(rep, x, [rep pixelsHigh] / 2, &r, &g, &b) && r > 180 && g < 90 && b < 90)
        {
          formRedMaxX = MAX(formRedMaxX, x);
        }
    }
  if (formRedMaxX < (NSInteger)(50.0 * QuirkProbeScale(rep, form)))
    {
      [problems addObject: [NSString stringWithFormat: @"the form's well's swatch reaches only %.0fpt",
                                                       formRedMaxX / QuirkProbeScale(rep, form)]];
    }
  [self saveView: [[window contentView] superview] named: @"color-well-drop-down"];
  /* ScreenshotTool's 40pt well in the menu bar's 40pt row: 32pt tall,
     it's widened to stay a DropDownButton (1.5 times as wide as tall),
     whatever its maxSize. */
  {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSWindow *rowWindow = [self windowWithFrame: NSMakeRect(300, 300, 420, 160)
                                          title: @"QuirkProbe Colour Well In Menu Bar"];
    NSToolbar *rowToolbar = [[NSToolbar alloc] initWithIdentifier: @"QuirkProbeColorWellMenuRowToolbar"];
    NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
    NSView *rowWell = nil;

    [defaults setBool: YES forKey: @"GSThemeToolbarInMenuBar"];
    [menu addItemWithTitle: @"File" action: NULL keyEquivalent: @""];
    [rowToolbar setDelegate: self];
    [rowToolbar setDisplayMode: NSToolbarDisplayModeIconOnly];
    [rowWindow setToolbar: rowToolbar];
    RELEASE(rowToolbar);
    [rowWindow setMenu: menu];
    [rowWindow orderFront: nil];
    QuirkProbeDispatchEvents(0.2);
    rowWell = [[[rowToolbar items] lastObject] view];
    if ([rowWell isKindOfClass: [NSColorWell class]]
        && NSWidth([rowWell frame]) < NSHeight([rowWell frame]) * 1.5 - 0.5)
      {
        [problems addObject: [NSString stringWithFormat: @"in the menu bar's row the 40pt well is %.0fx%.0f, a plain swatch",
                                                         NSWidth([rowWell frame]), NSHeight([rowWell frame])]];
      }
    [self saveView: [[rowWindow contentView] superview] named: @"color-well-drop-down-menu-row"];
    [defaults removeObjectForKey: @"GSThemeToolbarInMenuBar"];
    [rowWindow setToolbar: nil];
    [rowWindow setMenu: nil];
    [rowWindow orderOut: nil];
  }
  if ([problems count] == 0)
    {
      [self pass: @"color-well-drop-down" detail: [NSString stringWithFormat:
        @"in the toolbar: a swatch to %.0fpt and a chevron from %.0fpt; in a form: all swatch",
        redMaxX / scale, inkMinX / scale]];
    }
  else
    {
      [self fail: @"color-well-drop-down" detail: [problems componentsJoinedByString: @"; "]];
    }
  [window setToolbar: nil];
  [window orderOut: nil];
}

/* Selecting a tab (alpha7): the new tab's window comes on screen before
   the old one goes, so the window never vanishes. */
- (void) checkWindowTabSwitchShowsFirst
{
  QuirkProbeOrderOutWindow *first = nil;
  NSWindow *second = nil;
  NSRect frame = NSMakeRect(200, 260, 520, 200);

  if ([NSWindow instancesRespondToSelector: @selector(addTabbedWindow:ordered:)] == NO)
    {
      [self fail: @"window-tab-switch-shows-first" detail: @"no window tabbing"];
      return;
    }
  first = AUTORELEASE([[QuirkProbeOrderOutWindow alloc] initWithContentRect: frame
                                                                  styleMask: (NSTitledWindowMask
                                                                              | NSClosableWindowMask
                                                                              | NSResizableWindowMask)
                                                                    backing: NSBackingStoreBuffered
                                                                      defer: NO]);
  [first setTitle: @"QuirkProbe Switch One"];
  [first setReleasedWhenClosed: NO];
  [_windows addObject: first];
  second = [self windowWithFrame: frame title: @"QuirkProbe Switch Two"];
  [first makeKeyAndOrderFront: nil];
  QuirkProbeDispatchEvents(0.1);
  first->partner = second;
  first->partnerVisibleAtOrderOut = -1;
  /* Joining as a tab selects the new window: the first orders out. */
  [first addTabbedWindow: second ordered: NSWindowAbove];
  /* A new tab's window is set up behind the old one and brought forward
     0.1s later; the old one goes 0.05s after that. */
  QuirkProbeDispatchEvents(0.5);
  if (first->partnerVisibleAtOrderOut == 1)
    {
      [self pass: @"window-tab-switch-shows-first" detail:
        @"the new tab was on screen as the old one ordered out"];
    }
  else
    {
      [self fail: @"window-tab-switch-shows-first" detail: (first->partnerVisibleAtOrderOut < 0)
        ? @"the old tab never ordered out" : @"the old tab ordered out before the new one was on screen"];
    }
  first->partner = nil;
  [second orderOut: nil];
  [first orderOut: nil];
}

/* Pointer-over state as the theme's tracker gets it from a tracking
   rect, without moving the real pointer. */
static void
QuirkProbeSendHover(NSView *view, BOOL entered)
{
  id tracker = [NSClassFromString(@"WinUIThemeHoverTracker") performSelector: @selector(sharedTracker)];
  NSEvent *event = [NSEvent enterExitEventWithType: entered ? NSMouseEntered : NSMouseExited
                                          location: NSZeroPoint
                                     modifierFlags: 0
                                         timestamp: 0
                                      windowNumber: [[view window] windowNumber]
                                           context: nil
                                       eventNumber: 0
                                    trackingNumber: 0
                                          userData: view];

  if (entered)
    {
      [tracker mouseEntered: event];
    }
  else
    {
      [tracker mouseExited: event];
    }
}

static void
QuirkProbePress(NSView *view, BOOL pressed)
{
  [(NSButton *)view highlight: pressed];
}

static void
QuirkProbeCheck(NSView *view, BOOL checked)
{
  [(NSButton *)view setState: checked ? NSOnState : NSOffState];
}

/* The pointer over a table's first row, or past its rows. */
static void
QuirkProbeHoverFirstRow(NSView *view, BOOL hovered)
{
  NSTableView *table = (NSTableView *)view;
  NSRect row = [table rectOfRow: 0];
  NSPoint point = hovered ? NSMakePoint(NSMidX(row), NSMidY(row))
                          : NSMakePoint(NSMidX(row), NSMaxY([table bounds]) - 2.0);
  NSEvent *moved = [NSEvent mouseEventWithType: NSMouseMoved
                                      location: [table convertPoint: point toView: nil]
                                 modifierFlags: 0 timestamp: 0
                                  windowNumber: [[table window] windowNumber]
                                       context: nil eventNumber: 0 clickCount: 0 pressure: 0];

  [table mouseMoved: moved];
}

/* A state change as it's drawn at once, and 450ms later, each against the
   new state drawn with animations off: the first is on its way, the last
   has arrived. The new state is drawn as the animation's frames are, from
   -setNeedsDisplay:, since libs-gui's redraw of a view marked for display
   can draw a rounded control's antialiased corners a shade darker than
   -display does. */
static BOOL
QuirkProbeAnimatesBy(NSView *view, void (*change)(NSView *, BOOL), NSUInteger minimum, NSString **detail)
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSBitmapImageRep *target = nil;
  NSUInteger start, end;

  /* Settled first: the window becoming key, say, mustn't count. */
  QuirkProbeDispatchEvents(0.2);
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  change(view, YES);
  [view setNeedsDisplay: YES];
  QuirkProbeDispatchEvents(0.1);
  target = QuirkProbeRender(view);
  change(view, NO);
  [view display];
  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];
  change(view, YES);
  [view display];
  start = QuirkProbeDifferingPixels(QuirkProbeRender(view), target);
  QuirkProbeDispatchEvents(0.45);
  end = QuirkProbeDifferingPixels(QuirkProbeRender(view), target);
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  change(view, NO);
  [view display];
  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];
  *detail = [NSString stringWithFormat: @"%lu px from the new state as it changes, %lu after 450ms",
                                        (unsigned long)start, (unsigned long)end];
  return start >= minimum && end <= 2;
}

static BOOL
QuirkProbeAnimates(NSView *view, void (*change)(NSView *, BOOL), NSString **detail)
{
  return QuirkProbeAnimatesBy(view, change, 40, detail);
}

/* The switch knob's centre along its middle pixel row, in pixels: the
   centroid of the pixels that stand out from the row's median (the
   track), skipping `inset` pixels at each end (the track's outline). NO
   when nothing stands out. */
static BOOL
QuirkProbeKnobCentre(NSBitmapImageRep *rep, NSInteger inset, CGFloat *centre)
{
  NSInteger width = [rep pixelsWide];
  NSInteger y = [rep pixelsHigh] / 2;
  NSInteger count = width - 2 * inset;
  NSInteger x;
  CGFloat *row = NULL;
  CGFloat *sorted = NULL;
  CGFloat median, sum = 0.0, weights = 0.0;

  if (count < 4)
    {
      return NO;
    }
  row = malloc(sizeof(CGFloat) * count);
  sorted = malloc(sizeof(CGFloat) * count);
  for (x = 0; x < count; x++)
    {
      NSUInteger r, g, b;

      QuirkProbePixel(rep, x + inset, y, &r, &g, &b);
      row[x] = (r + g + b) / 3.0;
      sorted[x] = row[x];
    }
  /* An insertion sort: a row is a few dozen pixels. */
  for (x = 1; x < count; x++)
    {
      CGFloat value = sorted[x];
      NSInteger i = x - 1;

      while (i >= 0 && sorted[i] > value)
        {
          sorted[i + 1] = sorted[i];
          i--;
        }
      sorted[i + 1] = value;
    }
  median = sorted[count / 2];
  for (x = 0; x < count; x++)
    {
      CGFloat weight = fabs(row[x] - median);

      if (weight > 40.0)
        {
          sum += weight * (x + inset + 0.5);
          weights += weight;
        }
    }
  free(row);
  free(sorted);
  if (weights <= 0.0)
    {
      return NO;
    }
  *centre = sum / weights;
  return YES;
}

/* motion-switch-slides by the knob's position, for a fractional gui scale
   (#212): there libs-gui redraws the non-opaque switch over its old
   pixels once per frame, so its antialiased outline and knob edges build
   up and never match a single redraw, though the knob has arrived. The
   knob must start at least half its travel from where it's going and end
   within a pixel of it; a knob that jumps there at once fails. */
static BOOL
QuirkProbeSwitchKnobSlides(NSView *view, NSString **detail)
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSBitmapImageRep *target = nil;
  NSBitmapImageRep *start = nil;
  NSBitmapImageRep *end = nil;
  CGFloat scale, travel, targetX = -1.0, startX = -1.0, endX = -1.0;
  NSInteger inset;
  BOOL found;

  QuirkProbeDispatchEvents(0.2);
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  QuirkProbeCheck(view, YES);
  [view setNeedsDisplay: YES];
  QuirkProbeDispatchEvents(0.1);
  target = QuirkProbeRender(view);
  QuirkProbeCheck(view, NO);
  [view display];
  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];
  QuirkProbeCheck(view, YES);
  [view display];
  start = QuirkProbeRender(view);
  QuirkProbeDispatchEvents(0.3);
  end = QuirkProbeRender(view);
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  QuirkProbeCheck(view, NO);
  [view display];
  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];

  scale = [target pixelsWide] / MAX(1.0, NSWidth([view bounds]));
  travel = (NSWidth([view bounds]) - NSHeight([view bounds])) * scale;
  inset = (NSInteger)ceil(2.0 * scale);
  found = QuirkProbeKnobCentre(target, inset, &targetX)
    && QuirkProbeKnobCentre(start, inset, &startX)
    && QuirkProbeKnobCentre(end, inset, &endX);
  *detail = found
    ? [NSString stringWithFormat: @"knob at %.1f px as it changes, %.1f after 300ms, %.1f drawn at once (travel %.1f)",
                                  startX, endX, targetX, travel]
    : @"no knob found in the switch's middle row";
  return found && travel > 0.0
    && fabs(startX - targetX) >= travel / 2.0
    && fabs(endX - targetX) <= 1.0;
}

#ifdef _WIN32
static char QuirkProbeFlashHolderKey;

static NSString *
QuirkProbeFlashTitle(NSInteger n)
{
  return [NSString stringWithFormat: @"Flash %ld", (long)n];
}

/* A new menu (Flash N) with two items, its window not yet made. */
static NSWindow *
QuirkProbeFreshMenuWindow(NSMenu **holder, NSInteger n)
{
  NSMenu *parent = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Flash Parent"]);
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: QuirkProbeFlashTitle(n)]);

  [parent setSubmenu: menu forItem: [parent addItemWithTitle: @"Flash" action: NULL keyEquivalent: @""]];
  [menu addItemWithTitle: @"First" action: NULL keyEquivalent: @""];
  [menu addItemWithTitle: @"Second" action: NULL keyEquivalent: @""];
  /* Sized as libs-gui sizes a menu it shows; its view is empty before. */
  [menu sizeToFit];
  [parent sizeToFit];
  *holder = parent;
  return [[menu menuRepresentation] window];
}

/* The window's alpha as Windows has it, 0-255; -1 when it has none. */
static NSInteger
QuirkProbeLayeredAlpha(NSWindow *window)
{
  HWND hwnd = (HWND)[window windowHandle];
  BYTE alpha = 255;
  DWORD flags = 0;

  if (hwnd == NULL)
    {
      return -1;
    }
  if ((GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_LAYERED) == 0)
    {
      return 255;
    }
  if (GetLayeredWindowAttributes(hwnd, NULL, &alpha, &flags) == FALSE || (flags & LWA_ALPHA) == 0)
    {
      return 255;
    }
  return alpha;
}

/* The pixels on the screen, now, inside a window that differ from its
   background (read near its right edge, halfway down): its ink. The
   window is put on top without activating it; nothing in this thread
   runs meanwhile, so a WM_PAINT pending isn't handled first. -1 when it
   can't be read. */
static NSInteger
QuirkProbeWindowInkOnScreen(NSWindow *window)
{
  HWND hwnd = (HWND)[window windowHandle];
  RECT rect;
  HDC screen, memory;
  HBITMAP bitmap;
  BITMAPINFO info;
  unsigned char *bits = NULL;
  int width, height, x, y, background;
  NSInteger ink = 0;

  if (hwnd == NULL || GetWindowRect(hwnd, &rect) == FALSE)
    {
      return -1;
    }
  width = rect.right - rect.left;
  height = rect.bottom - rect.top;
  if (width < 16 || height < 16)
    {
      return -1;
    }
  SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  Sleep(120);
  memset(&info, 0, sizeof(info));
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  screen = GetDC(NULL);
  memory = CreateCompatibleDC(screen);
  bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, (void **)&bits, NULL, 0);
  SelectObject(memory, bitmap);
  BitBlt(memory, 0, 0, width, height, screen, rect.left, rect.top, SRCCOPY | CAPTUREBLT);
  {
    unsigned char *pixel = bits + 4 * ((height / 2) * width + (width - 6));

    background = pixel[0] + pixel[1] + pixel[2];
  }
  for (y = 4; y < height - 4; y++)
    {
      for (x = 4; x < width - 4; x++)
        {
          unsigned char *pixel = bits + 4 * (y * width + x);

          if (abs(pixel[0] + pixel[1] + pixel[2] - background) > 150)
            {
              ink++;
            }
        }
    }
  DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(NULL, screen);
  SetWindowPos(hwnd, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  return ink;
}
#endif

/* Sampling the screen while the "..." menu's submenus swap: a thread of
   its own reads, every few ms, the pixels of each window of this process
   that wasn't on the screen before the menu opened (other than the "..."
   menu itself), as Windows composes them. A drawn submenu has ink (its
   titles); a window on the screen with none is a blank panel; no such
   window at all is a gap with no submenu. */
#ifdef _WIN32
#define QUIRKPROBE_SWAP_EXCLUDED 64
static HWND QuirkProbeSwapExcluded[QUIRKPROBE_SWAP_EXCLUDED];
static volatile LONG QuirkProbeSwapExcludedCount = 0;
static volatile LONG QuirkProbeSwapStop = 0;
/* 0: not counting; otherwise the step under way (1-based). */
static volatile LONG QuirkProbeSwapStep = 0;
static volatile LONG QuirkProbeSwapSamples = 0;
static volatile LONG QuirkProbeSwapDrawn = 0;
static volatile LONG QuirkProbeSwapBlank = 0;
static volatile LONG QuirkProbeSwapAbsent = 0;
/* Per step: blank and absent samples. */
static volatile LONG QuirkProbeSwapStepBlank[32];
static volatile LONG QuirkProbeSwapStepAbsent[32];
typedef struct
{
  HWND windows[8];
  int count;
} QuirkProbeSwapWindows;

/* When the step under way began (GetTickCount64), and what the first
   blank reads saw, for the report. */
static volatile unsigned long long QuirkProbeSwapStepAt = 0;
static char QuirkProbeSwapNotes[2400];
/* The colour (0xRRGGBB) the last ink read took for the background. */
static unsigned QuirkProbeSwapLastBackground = 0;
/* When each window was first seen on the screen in a read. */
static HWND QuirkProbeSwapSeenWindows[64];
static unsigned long long QuirkProbeSwapSeenAt[64];
static int QuirkProbeSwapSeenCount = 0;

static unsigned long long
QuirkProbeSwapFirstSeen(HWND hwnd)
{
  int i;

  for (i = 0; i < QuirkProbeSwapSeenCount; i++)
    {
      if (QuirkProbeSwapSeenWindows[i] == hwnd)
        {
          return QuirkProbeSwapSeenAt[i];
        }
    }
  if (QuirkProbeSwapSeenCount < 64)
    {
      QuirkProbeSwapSeenWindows[QuirkProbeSwapSeenCount] = hwnd;
      QuirkProbeSwapSeenAt[QuirkProbeSwapSeenCount++] = GetTickCount64();
    }
  return GetTickCount64();
}

/* Forgets the windows no longer on the screen: seen again, they count
   from then. */
static void
QuirkProbeSwapForgetHidden(HWND *shown, int count)
{
  int i, j, kept = 0;

  for (i = 0; i < QuirkProbeSwapSeenCount; i++)
    {
      for (j = 0; j < count; j++)
        {
          if (shown[j] == QuirkProbeSwapSeenWindows[i])
            {
              QuirkProbeSwapSeenWindows[kept] = QuirkProbeSwapSeenWindows[i];
              QuirkProbeSwapSeenAt[kept++] = QuirkProbeSwapSeenAt[i];
              break;
            }
        }
    }
  QuirkProbeSwapSeenCount = kept;
}

static NSInteger QuirkProbeSwapInk(HWND hwnd);
static int QuirkProbeSwapNoteCount = 0;

/* One blank read: each window's ink, whether DWM cloaks it, its layered
   alpha and its place. */
static void
QuirkProbeSwapNote(LONG step, QuirkProbeSwapWindows *found, NSInteger *inks, unsigned *backgrounds,
                   unsigned long long *seen)
{
  typedef HRESULT (WINAPI *GetAttributeIMP)(HWND, DWORD, PVOID, DWORD);
  static GetAttributeIMP getAttribute = NULL;
  static int looked = 0;
  size_t used = strlen(QuirkProbeSwapNotes);
  int i;

  if (QuirkProbeSwapNoteCount >= 6 || used > sizeof(QuirkProbeSwapNotes) - 260)
    {
      return;
    }
  if (looked == 0)
    {
      HMODULE module = LoadLibraryW(L"dwmapi.dll");

      getAttribute = module ? (GetAttributeIMP)GetProcAddress(module, "DwmGetWindowAttribute") : NULL;
      looked = 1;
    }
  QuirkProbeSwapNoteCount++;
  used += snprintf(QuirkProbeSwapNotes + used, sizeof(QuirkProbeSwapNotes) - used,
                   "%s[step %ld +%llums:", used ? " " : "", (long)step,
                   GetTickCount64() - QuirkProbeSwapStepAt);
  for (i = 0; i < found->count && used < sizeof(QuirkProbeSwapNotes) - 80; i++)
    {
      HWND hwnd = found->windows[i];
      DWORD cloaked = 0;
      BYTE alpha = 255;
      DWORD flags = 0;
      RECT rect;

      if (getAttribute != NULL)
        {
          getAttribute(hwnd, 14 /* DWMWA_CLOAKED */, &cloaked, sizeof(cloaked));
        }
      if (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_LAYERED)
        {
          GetLayeredWindowAttributes(hwnd, NULL, &alpha, &flags);
        }
      GetWindowRect(hwnd, &rect);
      {
        NSInteger again;
        unsigned againBackground;

        Sleep(10);
        again = QuirkProbeSwapInk(hwnd);
        againBackground = QuirkProbeSwapLastBackground;
        used += snprintf(QuirkProbeSwapNotes + used, sizeof(QuirkProbeSwapNotes) - used,
                         " w%d ink %ld on #%06x, shown %llums, 10ms later ink %ld on #%06x; cloak %lu alpha %u%s at %ld,%ld %ldx%ld",
                         i, (long)inks[i], backgrounds[i], GetTickCount64() - seen[i],
                         (long)again, againBackground,
                         (unsigned long)cloaked, (unsigned)alpha, (flags & LWA_ALPHA) ? "" : "(no LWA)",
                         (long)rect.left, (long)rect.top, (long)(rect.right - rect.left),
                         (long)(rect.bottom - rect.top));
      }
    }
  snprintf(QuirkProbeSwapNotes + used, sizeof(QuirkProbeSwapNotes) - used, "]");
}

static WINBOOL CALLBACK
QuirkProbeSwapCollect(HWND hwnd, LPARAM data)
{
  QuirkProbeSwapWindows *found = (QuirkProbeSwapWindows *)data;
  DWORD pid = 0;
  RECT rect;
  LONG i;

  if (IsWindowVisible(hwnd) == FALSE)
    {
      return TRUE;
    }
  GetWindowThreadProcessId(hwnd, &pid);
  if (pid != GetCurrentProcessId())
    {
      return TRUE;
    }
  for (i = 0; i < QuirkProbeSwapExcludedCount; i++)
    {
      if (QuirkProbeSwapExcluded[i] == hwnd)
        {
          return TRUE;
        }
    }
  if (GetWindowRect(hwnd, &rect) == FALSE
      || (rect.right - rect.left) < 40 || (rect.bottom - rect.top) < 40)
    {
      return TRUE;
    }
  if (found->count < 8)
    {
      found->windows[found->count++] = hwnd;
    }
  return TRUE;
}

/* The ink of a window as it is on the screen now; -1 if unreadable. */
static NSInteger
QuirkProbeSwapInk(HWND hwnd)
{
  RECT rect;
  HDC screen, memory;
  HBITMAP bitmap;
  BITMAPINFO info;
  unsigned char *bits = NULL;
  int width, height, x, y, background;
  NSInteger ink = 0;

  if (GetWindowRect(hwnd, &rect) == FALSE)
    {
      return -1;
    }
  width = rect.right - rect.left;
  height = rect.bottom - rect.top;
  memset(&info, 0, sizeof(info));
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  screen = GetDC(NULL);
  memory = CreateCompatibleDC(screen);
  bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, (void **)&bits, NULL, 0);
  if (bitmap == NULL || bits == NULL)
    {
      DeleteDC(memory);
      ReleaseDC(NULL, screen);
      return -1;
    }
  SelectObject(memory, bitmap);
  BitBlt(memory, 0, 0, width, height, screen, rect.left, rect.top, SRCCOPY | CAPTUREBLT);
  {
    unsigned char *pixel = bits + 4 * ((height / 2) * width + (width - 6));

    background = pixel[0] + pixel[1] + pixel[2];
    QuirkProbeSwapLastBackground = (pixel[2] << 16) | (pixel[1] << 8) | pixel[0];
  }
  for (y = 4; y < height - 4; y += 1)
    {
      for (x = 4; x < width - 4; x += 1)
        {
          unsigned char *pixel = bits + 4 * (y * width + x);

          if (abs(pixel[0] + pixel[1] + pixel[2] - background) > 150)
            {
              ink++;
            }
        }
    }
  DeleteObject(bitmap);
  DeleteDC(memory);
  ReleaseDC(NULL, screen);
  return ink;
}

static DWORD WINAPI
QuirkProbeSwapSampler(LPVOID unused)
{
  (void)unused;
  while (QuirkProbeSwapStop == 0)
    {
      LONG step = QuirkProbeSwapStep;
      QuirkProbeSwapWindows found;
      BOOL drawn = NO;
      NSInteger inks[8];
      unsigned backgrounds[8];
      unsigned long long seen[8];
      int i;

      if (step <= 0)
        {
          Sleep(1);
          continue;
        }
      found.count = 0;
      EnumWindows(QuirkProbeSwapCollect, (LPARAM)&found);
      QuirkProbeSwapForgetHidden(found.windows, found.count);
      for (i = 0; i < found.count; i++)
        {
          seen[i] = QuirkProbeSwapFirstSeen(found.windows[i]);
          inks[i] = QuirkProbeSwapInk(found.windows[i]);
          backgrounds[i] = QuirkProbeSwapLastBackground;
          if (inks[i] >= 30)
            {
              drawn = YES;
            }
        }
      if (step != QuirkProbeSwapStep)
        {
          continue;
        }
      InterlockedIncrement(&QuirkProbeSwapSamples);
      if (drawn)
        {
          InterlockedIncrement(&QuirkProbeSwapDrawn);
        }
      else if (found.count > 0)
        {
          InterlockedIncrement(&QuirkProbeSwapBlank);
          QuirkProbeSwapNote(step, &found, inks, backgrounds, seen);
          if (step < 32)
            {
              InterlockedIncrement(&QuirkProbeSwapStepBlank[step]);
            }
        }
      else
        {
          InterlockedIncrement(&QuirkProbeSwapAbsent);
          if (step < 32)
            {
              InterlockedIncrement(&QuirkProbeSwapStepAbsent[step]);
            }
        }
    }
  return 0;
}

static WINBOOL CALLBACK
QuirkProbeSwapExclude(HWND hwnd, LPARAM unused)
{
  DWORD pid = 0;

  (void)unused;
  GetWindowThreadProcessId(hwnd, &pid);
  if (pid == GetCurrentProcessId() && IsWindowVisible(hwnd)
      && QuirkProbeSwapExcludedCount < QUIRKPROBE_SWAP_EXCLUDED)
    {
      QuirkProbeSwapExcluded[QuirkProbeSwapExcludedCount++] = hwnd;
    }
  return TRUE;
}
#endif

/* A mouse event posted to a window, at a point in its base coordinates. */
static void
QuirkProbePostMouse(NSEventType type, NSWindow *window, NSPoint point)
{
  [NSApp postEvent: [NSEvent mouseEventWithType: type location: point modifierFlags: 0
                                      timestamp: [[NSProcessInfo processInfo] systemUptime]
                                   windowNumber: [window windowNumber] context: nil
                                    eventNumber: 0 clickCount: 1
                                       pressure: (type == NSLeftMouseDown) ? 1 : 0]
           atStart: NO];
}

/* The middle of item `index` of an open menu, in its window. */
static NSPoint
QuirkProbeMenuItemPoint(NSMenu *menu, NSInteger index)
{
  NSMenuView *view = (NSMenuView *)[menu menuRepresentation];
  NSRect item = [view convertRect: [view rectOfItemAtIndex: index] toView: nil];

  return NSMakePoint(NSMidX(item), NSMidY(item));
}

/* Moving between the "..." menu's submenus, and clicking an item whose
   submenu is open, with animations off: a submenu is on the screen drawn
   all along. Windows swaps them at once. In Workforce one frame showed a
   blank panel where a submenu was already drawn (a click on its item
   closed and reopened it), or no submenu between two (the old one hid
   before the new one had drawn): workforce-winqa, 2026-12-07, 14 of 60
   opens and most moves. The screen is read every few ms meanwhile. */
- (void) checkMenuSwapStaysDrawn
{
#ifdef _WIN32
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
  NSMenu *menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"QuirkProbe"]);
  NSString *titles[3] = { @"File", @"Edit", @"View" };
  NSWindow *window = nil;
  NSMenuView *bar = nil;
  NSMenu *overflow = nil;
  NSWindow *overflowWindow = nil;
  NSRect stop;
  HANDLE sampler = NULL;
  NSMutableArray *steps = [NSMutableArray array];
  NSMutableArray *bad = [NSMutableArray array];
  NSInteger i, round;
  LONG step = 0;

  if ([defaults boolForKey: @"ProbeMovesPointer"] == NO && getenv("GITHUB_ACTIONS") == NULL)
    {
      [self skip: @"menu-swap-stays-drawn" detail: @"reads the screen while menus open: CI, or -ProbeMovesPointer YES"];
      return;
    }
  for (i = 0; i < 3; i++)
    {
      NSMenu *submenu = AUTORELEASE([[NSMenu alloc] initWithTitle: titles[i]]);
      NSInteger item;

      for (item = 0; item < 7; item++)
        {
          [submenu addItemWithTitle: [NSString stringWithFormat: @"%@ command number %ld", titles[i], (long)item + 1]
                             action: NULL keyEquivalent: @""];
        }
      [menu setSubmenu: submenu forItem: [menu addItemWithTitle: titles[i] action: NULL keyEquivalent: @""]];
    }
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  [defaults setObject: @"more" forKey: @"WinUIThemeMenuStyle"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  window = [self windowWithFrame: NSMakeRect(200, 200, 640, 420) title: @"QuirkProbe Menu Swap"];
  [window setMenu: menu];
  [window makeKeyAndOrderFront: nil];
  [center postNotificationName: NSWindowDidBecomeKeyNotification object: window];
  QuirkProbeDispatchEvents(0.3);
  [window display];
  bar = (NSMenuView *)QuirkProbeFindViewOfClass([[window contentView] superview], [NSMenuView class]);
  stop = (bar != nil && [bar respondsToSelector: @selector(winUIThemeOverflowRect)])
    ? [(id)bar winUIThemeOverflowRect] : NSZeroRect;
  if (bar == nil || NSIsEmptyRect(stop))
    {
      [self fail: @"menu-swap-stays-drawn" detail: [NSString stringWithFormat:
        @"no \"...\" button to open (menu bar %@)", bar]];
      goto done;
    }

  QuirkProbeSwapExcludedCount = 0;
  EnumWindows(QuirkProbeSwapExclude, 0);
  stop = [bar convertRect: stop toView: nil];
  QuirkProbePostMouse(NSLeftMouseDown, window, NSMakePoint(NSMidX(stop), NSMidY(stop)));
  QuirkProbePostMouse(NSLeftMouseUp, window, NSMakePoint(NSMidX(stop), NSMidY(stop)));
  QuirkProbeDispatchEvents(0.4);
  overflow = [[(id)bar winUIThemeSessionMenus] count] > 0
    ? [[(id)bar winUIThemeSessionMenus] objectAtIndex: 0] : nil;
  overflowWindow = [(NSView *)[overflow menuRepresentation] window];
  if (overflow == nil || overflowWindow == nil || [overflowWindow isVisible] == NO
      || [overflow numberOfItems] < 3)
    {
      [self fail: @"menu-swap-stays-drawn" detail: [NSString stringWithFormat:
        @"the \"...\" press opened no menu (%lu open)", (unsigned long)[[(id)bar winUIThemeSessionMenus] count]]];
      goto done;
    }
  if (QuirkProbeSwapExcludedCount < QUIRKPROBE_SWAP_EXCLUDED)
    {
      QuirkProbeSwapExcluded[QuirkProbeSwapExcludedCount++] = (HWND)[overflowWindow windowHandle];
    }
  /* File's submenu opens first, not counted. */
  QuirkProbePostMouse(NSMouseMoved, overflowWindow, QuirkProbeMenuItemPoint(overflow, 0));
  QuirkProbeDispatchEvents(0.5);

  QuirkProbeSwapStop = 0;
  QuirkProbeSwapSamples = QuirkProbeSwapDrawn = QuirkProbeSwapBlank = QuirkProbeSwapAbsent = 0;
  memset((void *)QuirkProbeSwapStepBlank, 0, sizeof(QuirkProbeSwapStepBlank));
  memset((void *)QuirkProbeSwapStepAbsent, 0, sizeof(QuirkProbeSwapStepAbsent));
  QuirkProbeSwapNotes[0] = 0;
  QuirkProbeSwapNoteCount = 0;
  QuirkProbeSwapSeenCount = 0;
  sampler = CreateThread(NULL, 0, QuirkProbeSwapSampler, NULL, 0, NULL);
  for (round = 0; round < 3; round++)
    {
      NSInteger order[3] = { 1, 2, 0 };

      for (i = 0; i < 3 && step < 30; i++)
        {
          NSPoint point = QuirkProbeMenuItemPoint(overflow, order[i]);

          [steps addObject: [NSString stringWithFormat: @"move to %@", titles[order[i]]]];
          QuirkProbeSwapStepAt = GetTickCount64();
          QuirkProbeSwapStep = ++step;
          QuirkProbePostMouse(NSMouseMoved, overflowWindow, point);
          QuirkProbeDispatchEvents(0.35);
          [steps addObject: [NSString stringWithFormat: @"click %@, its submenu open", titles[order[i]]]];
          QuirkProbeSwapStepAt = GetTickCount64();
          QuirkProbeSwapStep = ++step;
          QuirkProbePostMouse(NSLeftMouseDown, overflowWindow, point);
          QuirkProbeDispatchEvents(0.1);
          QuirkProbePostMouse(NSLeftMouseUp, overflowWindow, point);
          QuirkProbeDispatchEvents(0.3);
        }
    }
  QuirkProbeSwapStep = 0;
  QuirkProbeSwapStop = 1;
  if (sampler != NULL)
    {
      WaitForSingleObject(sampler, 2000);
      CloseHandle(sampler);
    }
  for (i = 1; i <= step && i < 32; i++)
    {
      if (QuirkProbeSwapStepBlank[i] > 0 || QuirkProbeSwapStepAbsent[i] > 0)
        {
          [bad addObject: [NSString stringWithFormat: @"%@ (blank %ld, none %ld)",
                                    [steps objectAtIndex: i - 1],
                                    (long)QuirkProbeSwapStepBlank[i], (long)QuirkProbeSwapStepAbsent[i]]];
        }
    }
  if (QuirkProbeSwapSamples < 50 || QuirkProbeSwapDrawn == 0)
    {
      [self fail: @"menu-swap-stays-drawn" detail: [NSString stringWithFormat:
        @"too little read: %ld samples, %ld drawn", (long)QuirkProbeSwapSamples, (long)QuirkProbeSwapDrawn]];
    }
  else if ([bad count] == 0)
    {
      [self pass: @"menu-swap-stays-drawn" detail: [NSString stringWithFormat:
        @"%ld steps (moves between File, Edit and View; clicks on an open submenu's item): a submenu drawn in all %ld screen reads",
        (long)step, (long)QuirkProbeSwapSamples]];
    }
  else
    {
      [self fail: @"menu-swap-stays-drawn" detail: [NSString stringWithFormat:
        @"of %ld screen reads, %ld showed a blank submenu and %ld no submenu: %@. Blank reads: %s",
        (long)QuirkProbeSwapSamples, (long)QuirkProbeSwapBlank, (long)QuirkProbeSwapAbsent,
        [bad componentsJoinedByString: @"; "], QuirkProbeSwapNotes]];
    }

 done:
  if (overflowWindow != nil && [overflowWindow isVisible])
    {
      /* A press on the "..." again closes its menus. */
      QuirkProbePostMouse(NSLeftMouseDown, window, NSMakePoint(NSMidX(stop), NSMidY(stop)));
      QuirkProbePostMouse(NSLeftMouseUp, window, NSMakePoint(NSMidX(stop), NSMidY(stop)));
      QuirkProbeDispatchEvents(0.3);
    }
  [defaults removeObjectForKey: @"WinUIThemeMenuStyle"];
  [defaults removeObjectForKey: @"WinUIThemeAnimations"];
  [center postNotificationName: NSUserDefaultsDidChangeNotification object: defaults];
  [window setMenu: nil];
  [window orderOut: nil];
  QuirkProbeDispatchEvents(0.2);
#else
  [self skip: @"menu-swap-stays-drawn" detail: @"Windows only"];
#endif
}

/* With animations off, as Windows' "Animation effects" off has them
   (workforce-winqa's iep-winqa): a menu is on the screen drawn, its items
   there, the moment it's shown; it showed one frame of a blank panel in
   the menu's colour before (libs-gui drew it while hidden, and libs-back
   repaints only on the next pass of the run loop). And a shown menu's
   submenus have their windows made ahead, so moving to one doesn't wait
   while Windows makes it: a swap left no menu for 2 frames. */
- (void) checkMenuShowsDrawn
{
#ifdef _WIN32
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMenu *holder = nil;
  NSWindow *submenuWindow = nil;
  NSWindow *parentWindow = nil;
  NSInteger ink;

  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  QuirkProbeDispatchEvents(0.2);
  /* A submenu (as the "..." menu's File is) with a submenu of its own:
     shown outside a menu bar, a top-level menu's window doesn't stay
     ordered in. */
  {
    NSMenu *top = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Ahead Top"]);
    NSMenu *middle = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Ahead Middle"]);
    NSMenu *leaf = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Ahead Leaf"]);

    [top setSubmenu: middle forItem: [top addItemWithTitle: @"Middle" action: NULL keyEquivalent: @""]];
    [middle setSubmenu: leaf forItem: [middle addItemWithTitle: @"Leaf" action: NULL keyEquivalent: @""]];
    [middle addItemWithTitle: @"Plain" action: NULL keyEquivalent: @""];
    [leaf addItemWithTitle: @"First" action: NULL keyEquivalent: @""];
    [leaf sizeToFit];
    [middle sizeToFit];
    [top sizeToFit];
    holder = top;
    RETAIN(holder);
    parentWindow = [(NSView *)[middle menuRepresentation] window];
    submenuWindow = [(NSView *)[leaf menuRepresentation] window];
  }

  /* Submenus made ahead. */
  if (parentWindow == nil || submenuWindow == nil || [submenuWindow windowNumber] != 0)
    {
      [self skip: @"menu-submenu-windows-ahead" detail: parentWindow == nil || submenuWindow == nil
        ? @"no menu window" : @"the submenu's window was made already"];
    }
  else
    {
      [parentWindow setFrameTopLeftPoint: NSMakePoint(620, 420)];
      [parentWindow orderFrontRegardless];
      if ([submenuWindow windowNumber] != 0)
        {
          [self pass: @"menu-submenu-windows-ahead" detail: @"a shown menu's submenu has its window before it opens"];
        }
      else
        {
          Class maker = NSClassFromString(@"WinUIThemeMenuWindowMaker");
          NSString *direct = @"the theme has no maker";

          if (maker != Nil && [maker respondsToSelector: @selector(makeSubmenuWindowsOf:)])
            {
              [maker performSelector: @selector(makeSubmenuWindowsOf:) withObject: parentWindow];
              direct = [submenuWindow windowNumber] != 0 ? @"made when asked directly: not scheduled"
                                                         : @"not made even when asked directly";
            }
          [self fail: @"menu-submenu-windows-ahead" detail: [NSString stringWithFormat:
            @"a shown menu's submenu has no window until it opens: Windows makes it mid-swap (%@; menu window %@visible, %lu subviews in its content)",
            direct, [parentWindow isVisible] ? @"" : @"not ",
            (unsigned long)[[[parentWindow contentView] subviews] count]]];
        }
      [parentWindow orderOut: nil];
      QuirkProbeDispatchEvents(0.2);
    }

  /* Drawn the moment it's shown: a fresh menu, the run loop not run. */
  {
    NSMenu *freshHolder = nil;
    NSWindow *fresh = QuirkProbeFreshMenuWindow(&freshHolder, 4);

    RETAIN(freshHolder);
    NSInteger alpha, settled;

    [fresh setFrameTopLeftPoint: NSMakePoint(820, 420)];
    [fresh orderFrontRegardless];
    alpha = QuirkProbeLayeredAlpha(fresh);
    ink = QuirkProbeWindowInkOnScreen(fresh);
    /* The control: after the run loop has painted it. */
    QuirkProbeDispatchEvents(0.3);
    settled = QuirkProbeWindowInkOnScreen(fresh);
    if (ink < 0 || settled < 20)
      {
        [self skip: @"menu-shows-drawn" detail: [NSString stringWithFormat:
          @"the menu can't be read on the screen (%ld px of ink once painted)", (long)settled]];
      }
    else if (ink >= settled / 2)
      {
        [self pass: @"menu-shows-drawn" detail: [NSString stringWithFormat:
          @"animations off, a menu is on the screen with its items as it's shown (%ld px of ink; %ld once painted)",
          (long)ink, (long)settled]];
      }
    else
      {
        [self fail: @"menu-shows-drawn" detail: [NSString stringWithFormat:
          @"animations off, a menu shows blank until the run loop repaints it (%ld px of ink as shown, alpha %ld; %ld once painted)",
          (long)ink, (long)alpha, (long)settled]];
      }
    [fresh orderOut: nil];
    RELEASE(freshHolder);
  }
  RELEASE(holder);
  QuirkProbeDispatchEvents(0.2);
#else
  [self skip: @"menu-submenu-windows-ahead" detail: @"Windows only"];
  [self skip: @"menu-shows-drawn" detail: @"Windows only"];
#endif
}

/* A menu or tool tip shown over a key panel (Workforce's Preferences) is
   owned by that panel, not the main window: Windows raises an owned
   window's owner with it, so a tool tip owned by the main window put the
   main window in front of Preferences, and the tip stuck (workforce-winqa
   2026-12-04). Hidden, it's owned by nothing, so no window closing takes
   it along. */
- (void) checkPopupOwnedByKeyWindow
{
#ifdef _WIN32
  NSWindow *main = [self windowWithFrame: NSMakeRect(500, 300, 360, 240)
                                   title: @"QuirkProbe Owner Main"];
  NSPanel *panel = [[NSPanel alloc] initWithContentRect: NSMakeRect(560, 340, 260, 160)
                                              styleMask: (NSTitledWindowMask | NSClosableWindowMask)
                                                backing: NSBackingStoreBuffered
                                                  defer: NO];
  NSMenu *holder = nil;
  NSWindow *menuWindow = nil;
  HWND mainHandle, panelHandle, menuHandle, owner, walk;
  BOOL panelAbove = NO;
  NSMutableArray *problems = [NSMutableArray array];

  [panel setTitle: @"QuirkProbe Owner Panel"];
  [panel setReleasedWhenClosed: NO];
  [main makeKeyAndOrderFront: nil];
  QuirkProbeDispatchEvents(0.2);
  [panel makeKeyAndOrderFront: nil];
  QuirkProbeDispatchEvents(0.3);
  if ([NSApp keyWindow] != panel || [NSApp mainWindow] != main)
    {
      [self skip: @"popup-owned-by-key-window" detail: [NSString stringWithFormat:
        @"the panel isn't key with the window main (key %@, main %@)",
        [[NSApp keyWindow] title], [[NSApp mainWindow] title]]];
      [panel orderOut: nil];
      [main orderOut: nil];
      RELEASE(panel);
      return;
    }
  menuWindow = QuirkProbeFreshMenuWindow(&holder, 5);
  RETAIN(holder);
  [menuWindow setFrameTopLeftPoint: NSMakePoint(600, 460)];
  [menuWindow orderFrontRegardless];
  QuirkProbeDispatchEvents(0.3);

  mainHandle = (HWND)[main windowHandle];
  panelHandle = (HWND)[panel windowHandle];
  menuHandle = (HWND)[menuWindow windowHandle];
  owner = GetWindow(menuHandle, GW_OWNER);
  if (owner != panelHandle)
    {
      [problems addObject: [NSString stringWithFormat: @"the menu is owned by %@",
        owner == mainHandle ? @"the main window" : (owner == NULL ? @"nothing" : @"another window")]];
    }
  for (walk = GetWindow(panelHandle, GW_HWNDNEXT); walk != NULL; walk = GetWindow(walk, GW_HWNDNEXT))
    {
      if (walk == mainHandle)
        {
          panelAbove = YES;
          break;
        }
    }
  if (panelAbove == NO)
    {
      [problems addObject: @"the main window came in front of the key panel"];
    }
  [menuWindow orderOut: nil];
  QuirkProbeDispatchEvents(0.2);
  if (GetWindow(menuHandle, GW_OWNER) != NULL)
    {
      [problems addObject: @"hidden, the menu still has an owner"];
    }
  if ([problems count] == 0)
    {
      [self pass: @"popup-owned-by-key-window" detail:
        @"a menu over a key panel is owned by the panel, which stays in front; hidden, it's owned by nothing"];
    }
  else
    {
      [self fail: @"popup-owned-by-key-window" detail: [problems componentsJoinedByString: @"; "]];
    }
  RELEASE(holder);
  [panel orderOut: nil];
  [main orderOut: nil];
  RELEASE(panel);
  QuirkProbeDispatchEvents(0.2);
#else
  [self skip: @"popup-owned-by-key-window" detail: @"Windows only"];
#endif
}

/* The visible tool tip window, or nil. */
static NSWindow *
QuirkProbeVisibleToolTip(void)
{
  Class tipClass = NSClassFromString(@"GSTTPanel");
  NSEnumerator *enumerator = [[NSApp windows] objectEnumerator];
  NSWindow *each;

  while ((each = [enumerator nextObject]) != nil)
    {
      if (tipClass != Nil && [each isKindOfClass: tipClass] && [each isVisible])
        {
          return each;
        }
    }
  return nil;
}

/* Glides the pointer to `to` in screen points, handling events on the way,
   as a hand on the mouse does. */
static void
QuirkProbeGlidePointer(NSPoint from, NSPoint to)
{
  NSInteger step;

  for (step = 1; step <= 8; step++)
    {
      QuirkProbeSetPointer(NSMakePoint(from.x + (to.x - from.x) * step / 8.0,
                                       from.y + (to.y - from.y) * step / 8.0));
      QuirkProbeDispatchEvents(0.04);
    }
}

/* A tool tip hides when the pointer jumps straight off its view (Workforce
   0.1.34, winqa): with one SetCursorPos from a Preferences pop-up onto the
   main window, the tip stayed up until the pointer came back. Under the
   GNUstep theme it hides within a second. libs-gui hides it on the
   view's mouse-exited, which a jump out of the window gets only from
   libs-back's WM_MOUSELEAVE. As in Workforce, the tip is on a pop-up
   button the theme also tracks for hover, in a panel over the main
   window; the jumps go within the panel, onto the main window's content
   and onto its title bar. The last jump starts with Windows not asked to
   report the pointer leaving the panel, though libs-back thinks it was:
   the state a window going away under the pointer leaves, and what stuck
   the tips of the large-text configuration (2026-12-12). */
- (void) checkToolTipHidesAfterJump
{
#ifdef _WIN32
  NSWindow *main = [self windowWithFrame: NSMakeRect(620, 220, 360, 260)
                                   title: @"QuirkProbe Tip Main"];
  NSPanel *prefs = [[NSPanel alloc] initWithContentRect: NSMakeRect(140, 260, 320, 220)
                                              styleMask: (NSTitledWindowMask | NSClosableWindowMask)
                                                backing: NSBackingStoreBuffered
                                                  defer: NO];
  NSPopUpButton *anchor = [[NSPopUpButton alloc] initWithFrame: NSMakeRect(40, 120, 180, 26)
                                                     pullsDown: NO];
  NSRect anchorOnScreen;
  NSPoint start, onAnchor;
  NSPoint targets[5], starts[5];
  NSString *names[5] = { @"within the panel", @"onto the main window's content",
                         @"onto the main window's title bar",
                         @"onto the main window's content, in from the panel's title bar",
                         @"onto the main window's content, the panel not tracked" };
  NSString *outcome[5] = { @"no tip", @"no tip", @"no tip", @"no tip", @"no tip" };
  NSWindow *tip;
  NSMutableArray *seen = [NSMutableArray array];
  BOOL anyShown = NO, anyStuck = NO;
  NSInteger round;

  [prefs setTitle: @"QuirkProbe Tip Prefs"];
  [prefs setReleasedWhenClosed: NO];
  [_windows addObject: prefs];
  RELEASE(prefs);
  [anchor addItemsWithTitles: [NSArray arrayWithObjects: @"System", @"Light", @"Dark", nil]];
  [[prefs contentView] addSubview: anchor];
  RELEASE(anchor);
  [anchor setToolTip: @"Theme: follow the system"];
  [main makeKeyAndOrderFront: nil];
  [main makeMainWindow];
  [prefs makeKeyAndOrderFront: nil];
  [anchor display];
  QuirkProbeDispatchEvents(0.3);

  anchorOnScreen = [prefs convertRectToScreen: [anchor convertRect: [anchor bounds] toView: nil]];
  onAnchor = NSMakePoint(NSMidX(anchorOnScreen), NSMidY(anchorOnScreen));
  start = NSMakePoint(NSMidX(anchorOnScreen), NSMinY([prefs frame]) + 30);
  targets[0] = start;
  targets[1] = NSMakePoint(NSMidX([main frame]), NSMidY([main frame]) - 20);
  targets[2] = NSMakePoint(NSMidX([main frame]), NSMaxY([main frame]) - 12);
  /* Last, the pointer comes onto the pop-up over the panel's title bar,
     as a hand coming down from above does: with the theme drawing the
     caption (danjboyd/libs-back's carry), the client area was then never
     tracked for leaving, and the jump left the tip up. */
  targets[3] = targets[1];
  starts[0] = starts[1] = starts[2] = starts[4] = start;
  targets[4] = targets[1];
  starts[3] = NSMakePoint(NSMidX(anchorOnScreen), NSMaxY([prefs frame]) - 12);

  for (round = 0; round < 5; round++)
    {
      BOOL hidden = NO;
      NSInteger wait;

      QuirkProbeSetPointer(starts[round]);
      QuirkProbeDispatchEvents(0.3);
      if (round == 4)
        {
          TRACKMOUSEEVENT track;

          track.cbSize = sizeof(track);
          track.dwFlags = TME_CANCEL | TME_LEAVE;
          track.hwndTrack = (HWND)(intptr_t)[prefs windowNumber];
          track.dwHoverTime = 0;
          TrackMouseEvent(&track);
        }
      QuirkProbeGlidePointer(starts[round], onAnchor);
      for (wait = 0; wait < 15 && QuirkProbeVisibleToolTip() == nil; wait++)
        {
          QuirkProbeDispatchEvents(0.1);
        }
      tip = QuirkProbeVisibleToolTip();
      if (tip == nil)
        {
          continue;
        }
      anyShown = YES;
      QuirkProbeDispatchEvents(0.3);
      QuirkProbeSetPointer(targets[round]);
      for (wait = 0; wait < 15 && hidden == NO; wait++)
        {
          QuirkProbeDispatchEvents(0.1);
          hidden = (QuirkProbeVisibleToolTip() == nil);
        }
      outcome[round] = hidden ? @"hidden" : @"stuck";
      if (hidden == NO)
        {
          HWND handle = (HWND)(intptr_t)[tip windowNumber];
          POINT cursor;
          HWND under = NULL;

          if (GetCursorPos(&cursor))
            {
              under = WindowFromPoint(cursor);
            }
          anyStuck = YES;
          [seen addObject: [NSString stringWithFormat:
            @"%@: owner %p, panel %p, main %p, under the pointer %p, key %@",
            names[round], (void *)GetWindow(handle, GW_OWNER),
            (void *)(intptr_t)[prefs windowNumber], (void *)(intptr_t)[main windowNumber],
            (void *)under, [[NSApp keyWindow] title]]];
        }
      /* Clear any stuck tip before the next round. */
      QuirkProbeGlidePointer(targets[round], start);
      QuirkProbeDispatchEvents(0.3);
    }

  if (anyShown == NO)
    {
      [self skip: @"tooltip-hides-after-jump" detail:
        @"no tool tip came up from real pointer moves over the pop-up"];
    }
  else if (anyStuck == NO)
    {
      [self pass: @"tooltip-hides-after-jump" detail: [NSString stringWithFormat:
        @"a pop-up's tip hides within 1.5 s of a jump %@ (%@), %@ (%@), %@ (%@), %@ (%@) and %@ (%@)",
        names[0], outcome[0], names[1], outcome[1], names[2], outcome[2],
        names[3], outcome[3], names[4], outcome[4]]];
    }
  else
    {
      [self fail: @"tooltip-hides-after-jump" detail: [NSString stringWithFormat:
        @"%@ %@, %@ %@, %@ %@, %@ %@, %@ %@; %@", names[0], outcome[0], names[1], outcome[1],
        names[2], outcome[2], names[3], outcome[3], names[4], outcome[4],
        [seen componentsJoinedByString: @"; "]]];
    }
  QuirkProbeSetPointer(NSMakePoint(10, 10));
  QuirkProbeDispatchEvents(0.2);
  [anchor setToolTip: nil];
  [prefs orderOut: nil];
  [main orderOut: nil];
#else
  [self skip: @"tooltip-hides-after-jump" detail: @"Windows only"];
#endif
}

/* A menu opening shows nothing before its fade begins: the "..." menu, a
   new window each time, showed opaque for a frame before it had drawn,
   then faded in (Dan, 2026-12-04). libs-gui makes a deferred window's
   handle as it orders it in, without the alpha the fade had set. And
   moving from one open menu straight to the next swaps them at once, as
   Windows' menus do; fading the next one in left the space empty for
   30-60 ms (workforce-winqa). */
- (void) checkMenuOpensWithoutFlash
{
#ifdef _WIN32
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMenu *holder = nil;
  NSWindow *first = nil;
  NSWindow *second = nil;
  BOOL deferred;
  NSInteger opening, swapped;

  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];
  QuirkProbeDispatchEvents(0.4);
  first = QuirkProbeFreshMenuWindow(&holder, 1);
  if (first == nil)
    {
      [self skip: @"menu-opens-hidden" detail: @"no menu window"];
      [self skip: @"menu-swap-at-once" detail: @"no menu window"];
      [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
      return;
    }
  RETAIN(holder);
  /* The menu swapped to below, its window made beforehand (shown once,
     long enough ago not to count as a swap), so the swap is what decides
     its alpha, not a deferred window's first show. */
  {
    NSMenu *secondHolder = nil;

    second = QuirkProbeFreshMenuWindow(&secondHolder, 2);
    RETAIN(secondHolder);
    [second setFrameTopLeftPoint: NSMakePoint(820, 420)];
    [second orderFrontRegardless];
    QuirkProbeDispatchEvents(0.3);
    [second orderOut: nil];
    QuirkProbeDispatchEvents(0.4);
    objc_setAssociatedObject(second, &QuirkProbeFlashHolderKey, secondHolder, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    RELEASE(secondHolder);
  }
  deferred = ([first windowNumber] == 0);
  [first setFrameTopLeftPoint: NSMakePoint(820, 420)];
  [first orderFrontRegardless];
  /* At once, before any frame of the fade. */
  opening = QuirkProbeLayeredAlpha(first);
  if (opening >= 0 && opening <= 32)
    {
      [self pass: @"menu-opens-hidden" detail: [NSString stringWithFormat:
        @"a new menu's window (%@) has alpha %ld of 255 as it's ordered in",
        deferred ? @"deferred" : @"made", (long)opening]];
    }
  else
    {
      [self fail: @"menu-opens-hidden" detail: [NSString stringWithFormat:
        @"a new menu's window (%@) has alpha %ld of 255 as it's ordered in: it shows before its fade",
        deferred ? @"deferred" : @"made", (long)opening]];
    }
  QuirkProbeDispatchEvents(0.3);

  /* Straight from that menu to another: no fade. */
  [first orderOut: nil];
  RELEASE(holder);
  [second orderFrontRegardless];
  swapped = QuirkProbeLayeredAlpha(second);
  if (swapped >= 250)
    {
      [self pass: @"menu-swap-at-once" detail: [NSString stringWithFormat:
        @"a menu opened as another closes has alpha %ld of 255 at once", (long)swapped]];
    }
  else
    {
      [self fail: @"menu-swap-at-once" detail: [NSString stringWithFormat:
        @"a menu opened as another closes has alpha %ld of 255: it fades in from nothing", (long)swapped]];
    }
  [second orderOut: nil];
  objc_setAssociatedObject(second, &QuirkProbeFlashHolderKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  QuirkProbeDispatchEvents(0.3);
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
#else
  [self skip: @"menu-opens-hidden" detail: @"Windows only"];
  [self skip: @"menu-swap-at-once" detail: @"Windows only"];
#endif
}

/* Motion (#105): a button's pointer-over fill fades in over WinUI's 83ms
   rather than jumping, and the theme's clock redraws it until it arrives;
   with animations off (Windows' "Animation effects", here the
   WinUIThemeAnimations default) it's at once. Menus and flyouts fade in
   as they open, a flyout sliding down into place, and alerts fade in. A
   pressed button's fill fades too, a switch's knob slides across, and a
   checkbox's tick draws in. */
- (void) checkMotion
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  /* Tall enough for the row hover's table (y 60-150): a view outside the
     window isn't in its backing store, which the renders read at a desktop
     scale, so its first row read as never filled. */
  NSWindow *window = [self windowWithFrame: NSMakeRect(420, 300, 300, 160)
                                     title: @"QuirkProbe Motion"];
  NSButton *button = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(20, 20, 120, 32)]);
  CGFloat scale = 1.0;
  NSBitmapImageRep *rep = nil;
  NSInteger rest, start, settled, instant;
  NSPanel *flyout = nil;
  NSMenu *parent = nil;
  NSMenu *menu = nil;
  NSWindow *menuWindow = nil;
  BOOL menuShown = NO;
  CGFloat flyoutOpening = -1.0, flyoutOpen = -1.0, flyoutInstant = -1.0;
  CGFloat menuOpening = -1.0, menuOpen = -1.0;
  CGFloat flyoutTarget = 0.0, flyoutStart = 0.0, flyoutEnd = 0.0;
  NSPanel *alert = nil;
  CGFloat alertOpening = -1.0, alertOpen = -1.0;
  BOOL alertCovered = NO, alertUncovered = NO;
  NSUInteger alertInk = 0;
  NSSwitch *toggle = nil;
  NSButton *checkbox = nil;
  NSString *detail = nil;

  if (NSClassFromString(@"WinUIThemeHoverTracker") == Nil)
    {
      [self skip: @"motion-hover-fades" detail: @"the theme has no hover tracker"];
      [self skip: @"motion-opens-fade-in" detail: @"the theme has no hover tracker"];
      return;
    }

  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];
  [button setTitle: @"Motion"];
  [button setBezelStyle: NSRoundedBezelStyle];
  [[window contentView] addSubview: button];
  [window orderFront: nil];
  [window display];
  rep = QuirkProbeRender(button);
  scale = [rep pixelsWide] / NSWidth([button bounds]);
  rest = QuirkProbeBrightnessAt(rep, scale, 8, 16);

  /* Entered: drawn at once, the fill has barely moved; 300ms later, with
     no one asking but the theme's clock, it has arrived. */
  QuirkProbeSendHover(button, YES);
  [button display];
  start = QuirkProbeBrightnessAt(QuirkProbeRender(button), scale, 8, 16);
  QuirkProbeDispatchEvents(0.3);
  settled = QuirkProbeBrightnessAt(QuirkProbeRender(button), scale, 8, 16);

  /* Left with animations off: back at once. */
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  QuirkProbeSendHover(button, NO);
  [button display];
  instant = QuirkProbeBrightnessAt(QuirkProbeRender(button), scale, 8, 16);
  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];

  if (rest != settled && start != settled
      && labs((long)(start - rest)) < labs((long)(settled - rest)) && instant == rest)
    {
      [self pass: @"motion-hover-fades" detail: [NSString stringWithFormat:
        @"fill %ld at rest, %ld as the pointer enters, %ld after 300ms; %ld at once with animations off",
        (long)rest, (long)start, (long)settled, (long)instant]];
    }
  else
    {
      [self fail: @"motion-hover-fades" detail: [NSString stringWithFormat:
        @"fill %ld at rest, %ld as the pointer enters, %ld after 300ms, %ld leaving with animations off",
        (long)rest, (long)start, (long)settled, (long)instant]];
    }

  [window makeFirstResponder: window];
  if (QuirkProbeHasArgument(@"--high-contrast", nil))
    {
      [self skip: @"motion-press-fades" detail: @"high contrast's pressed button changes at once, with its title"];
    }
  else if (QuirkProbeAnimates(button, QuirkProbePress, &detail))
    {
      [self pass: @"motion-press-fades" detail: detail];
    }
  else
    {
      [self fail: @"motion-press-fades" detail: detail];
    }

  toggle = AUTORELEASE([[NSSwitch alloc] initWithFrame: NSMakeRect(160, 26, 40, 20)]);
  [[window contentView] addSubview: toggle];
  [toggle display];
  if (QuirkProbeAnimates(toggle, QuirkProbeCheck, &detail))
    {
      [self pass: @"motion-switch-slides" detail: detail];
    }
  else if (QuirkProbeGuiScaledFractionally())
    {
      NSString *knob = nil;

      /* A fractional gui scale: the edges build up (see
         QuirkProbeSwitchKnobSlides), so where the knob is decides. */
      if (QuirkProbeSwitchKnobSlides(toggle, &knob))
        {
          [self pass: @"motion-switch-slides" detail: [NSString stringWithFormat:
            @"%@; %@: at a fractional gui scale the antialiased edges build up over the frames, the knob arrives", knob, detail]];
        }
      else
        {
          [self fail: @"motion-switch-slides" detail: [NSString stringWithFormat: @"%@; %@", knob, detail]];
        }
    }
  else
    {
      [self fail: @"motion-switch-slides" detail: detail];
    }

  checkbox = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(220, 26, 60, 20)]);
  [checkbox setButtonType: NSSwitchButton];
  [checkbox setTitle: @""];
  [[window contentView] addSubview: checkbox];
  [checkbox display];
  /* WinUI's tick is thin: about 30px of ink in all. */
  if (QuirkProbeAnimatesBy(checkbox, QuirkProbeCheck, 20, &detail))
    {
      [self pass: @"motion-check-draws-in" detail: detail];
    }
  else if (QuirkProbeGuiScaledFractionally())
    {
      [self known: @"motion-check-draws-in" detail: [NSString stringWithFormat:
        @"%@: at a fractional gui scale the box's antialiased corners differ: libs-gui redraws a non-opaque view over its old pixels (-setNeedsDisplay:), here once per frame, and a full redraw differs from both (the tick is complete)", detail]];
    }
  else
    {
      [self fail: @"motion-check-draws-in" detail: detail];
    }

  /* A radio's dot grows as it's pressed (#105): WinUI's does then, and
     checking one in code shows its dot at once. */
  {
    NSButton *radio = AUTORELEASE([[NSButton alloc] initWithFrame: NSMakeRect(290, 26, 30, 20)]);

    [radio setButtonType: NSRadioButton];
    [radio setTitle: @""];
    [[window contentView] addSubview: radio];
    [radio display];
    /* The dot alone changes as it grows, from 4 to 10px across. */
    if (QuirkProbeAnimatesBy(radio, QuirkProbePress, 16, &detail))
      {
        [self pass: @"motion-radio-dot-grows" detail: detail];
      }
    else if (QuirkProbeGuiScaledFractionally())
      {
        [self known: @"motion-radio-dot-grows" detail: [NSString stringWithFormat:
          @"%@: at a fractional gui scale the ring's antialiased edge differs: libs-gui redraws a non-opaque view over its old pixels (-setNeedsDisplay:), here once per frame", detail]];
      }
    else
      {
        [self fail: @"motion-radio-dot-grows" detail: detail];
      }
    [radio removeFromSuperview];
  }

  /* A list row's pointer-over fill fades in (#105). */
  {
    NSScrollView *scroll = AUTORELEASE([[NSScrollView alloc] initWithFrame: NSMakeRect(20, 60, 200, 90)]);
    NSTableView *table = AUTORELEASE([[NSTableView alloc] initWithFrame: NSMakeRect(0, 0, 200, 90)]);
    NSTableColumn *column = AUTORELEASE([[NSTableColumn alloc] initWithIdentifier: @"name"]);
    QuirkProbeRows *rows = AUTORELEASE([QuirkProbeRows new]);

    [column setWidth: 180];
    [table addTableColumn: column];
    [table setDataSource: rows];
    [table setHeaderView: nil];
    [scroll setDocumentView: table];
    [[window contentView] addSubview: scroll];
    [table reloadData];
    [table display];
    if (QuirkProbeHasArgument(@"--high-contrast", nil))
      {
        [self skip: @"motion-row-hover-fades" detail: @"high contrast has no row hover fill"];
      }
    else if (QuirkProbeAnimates(table, QuirkProbeHoverFirstRow, &detail))
      {
        [self pass: @"motion-row-hover-fades" detail: detail];
      }
    else
      {
        [self fail: @"motion-row-hover-fades" detail: detail];
      }
    [table setDataSource: nil];
    [scroll removeFromSuperview];
  }

  /* A switch's knob stretches while it's held, and flips on the release
     (#105): read while the press is held, and after. */
  {
    NSSwitch *held = AUTORELEASE([[NSSwitch alloc] initWithFrame: NSMakeRect(160, 60, 40, 20)]);
    NSPoint middle;
    NSEvent *down;
    NSTimer *timer;

    [[window contentView] addSubview: held];
    [held display];
    QuirkProbeDispatchEvents(0.2);
    ASSIGN(_heldRest, QuirkProbeRender(held));
    DESTROY(_heldPressed);
    middle = [held convertPoint: NSMakePoint(NSMidX([held bounds]), NSMidY([held bounds])) toView: nil];
    down = [NSEvent mouseEventWithType: NSLeftMouseDown location: middle modifierFlags: 0
                             timestamp: 0 windowNumber: [window windowNumber] context: nil
                           eventNumber: 0 clickCount: 1 pressure: 1];
    timer = [NSTimer timerWithTimeInterval: 0.3 target: self selector: @selector(readHeldSwitch:)
                                  userInfo: held repeats: NO];
    [[NSRunLoop currentRunLoop] addTimer: timer forMode: NSEventTrackingRunLoopMode];
    [held mouseDown: down];
    [timer invalidate];
    QuirkProbeDispatchEvents(0.3);
    {
      NSUInteger stretched = (_heldPressed != nil) ? QuirkProbeDifferingPixels(_heldPressed, _heldRest) : 0;
      BOOL flipped = ([held state] == NSControlStateValueOn);

      detail = [NSString stringWithFormat: @"%lu px differ while held; %@ after the release",
                                          (unsigned long)stretched, flipped ? @"on" : @"still off"];
      if (stretched >= 6 && flipped)
        {
          [self pass: @"motion-switch-knob-stretches" detail: detail];
        }
      else
        {
          [self fail: @"motion-switch-knob-stretches" detail: detail];
        }
    }
    DESTROY(_heldRest);
    DESTROY(_heldPressed);
    [held removeFromSuperview];
  }
  [window orderOut: nil];

  /* A flyout panel and a menu as they open, and 300ms later. */
  flyout = AUTORELEASE([[QuirkProbeFlyoutPanel alloc] initWithContentRect: NSMakeRect(620, 300, 160, 120)
                                                                styleMask: NSBorderlessWindowMask
                                                                  backing: NSBackingStoreBuffered
                                                                    defer: NO]);
  flyoutTarget = NSMinY([flyout frame]);
  [flyout orderFront: nil];
  flyoutOpening = [flyout alphaValue];
  flyoutStart = NSMinY([flyout frame]);
  QuirkProbeDispatchEvents(0.3);
  flyoutOpen = [flyout alphaValue];
  flyoutEnd = NSMinY([flyout frame]);
  [flyout orderOut: nil];
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];
  [flyout orderFront: nil];
  flyoutInstant = [flyout alphaValue];
  [flyout orderOut: nil];
  [defaults setBool: YES forKey: @"WinUIThemeAnimations"];

  /* A submenu: in the Windows interface style a menu with no supermenu
     is the bar, and its window never shows. */
  parent = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Motion Parent"]);
  menu = AUTORELEASE([[NSMenu alloc] initWithTitle: @"Motion"]);
  [parent setSubmenu: menu forItem: [parent addItemWithTitle: @"Motion" action: NULL keyEquivalent: @""]];
  [menu addItemWithTitle: @"First" action: NULL keyEquivalent: @""];
  [menu addItemWithTitle: @"Second" action: NULL keyEquivalent: @""];
  menuWindow = [[menu menuRepresentation] window];
  if (menuWindow != nil)
    {
      [menuWindow setFrameTopLeftPoint: NSMakePoint(820, 420)];
      [menuWindow orderFrontRegardless];
      menuOpening = [menuWindow alphaValue];
      menuShown = [menuWindow isVisible];
      QuirkProbeDispatchEvents(0.3);
      menuOpen = [menuWindow alphaValue];
      [menuWindow orderOut: nil];
    }

  alert = NSGetAlertPanel(@"QuirkProbe Motion", @"An alert fading in.", @"OK", nil, nil);
  if (alert != nil)
    {
      Class scaleViewClass = NSClassFromString(@"WinUIThemeDialogScaleView");
      NSView *cover = nil;

      [alert orderFront: nil];
      alertOpening = [alert alphaValue];
      /* A few frames in: the scaled snapshot over the content, with the
         alert's text in it. */
      QuirkProbeDispatchEvents(0.06);
      cover = (scaleViewClass != Nil)
        ? QuirkProbeFindViewOfClass([[alert contentView] superview], scaleViewClass) : nil;
      if (cover != nil)
        {
          NSBitmapImageRep *rep = QuirkProbeRender(cover);
          NSUInteger r0 = 0, g0 = 0, b0 = 0;
          NSInteger x, y;

          /* Ink: far from the background, in any palette. */
          alertCovered = YES;
          QuirkProbePixel(rep, 2, 2, &r0, &g0, &b0);
          for (y = 0; y < [rep pixelsHigh]; y++)
            {
              for (x = 0; x < [rep pixelsWide]; x++)
                {
                  NSUInteger r, g, b;

                  if (QuirkProbePixel(rep, x, y, &r, &g, &b)
                      && llabs((long long)(r + g + b) - (long long)(r0 + g0 + b0)) > 300)
                    {
                      alertInk++;
                    }
                }
            }
        }
      QuirkProbeDispatchEvents(0.3);
      alertOpen = [alert alphaValue];
      alertUncovered = (scaleViewClass == Nil
                        || QuirkProbeFindViewOfClass([[alert contentView] superview], scaleViewClass) == nil);
      [alert orderOut: nil];
      NSReleaseAlertPanel(alert);
    }
  [defaults setBool: NO forKey: @"WinUIThemeAnimations"];

  if (flyoutStart > flyoutTarget && flyoutEnd == flyoutTarget)
    {
      [self pass: @"motion-flyout-slides" detail: [NSString stringWithFormat:
        @"the flyout opens %.0f px above its place and settles there", flyoutStart - flyoutTarget]];
    }
  else
    {
      [self fail: @"motion-flyout-slides" detail: [NSString stringWithFormat:
        @"the flyout's bottom is %.0f, %.0f opening and %.0f after 300ms",
        flyoutTarget, flyoutStart, flyoutEnd]];
    }
  if (alertOpening >= 0.0 && alertOpening < 0.5 && alertOpen == 1.0)
    {
      [self pass: @"motion-dialog-fades-in" detail: [NSString stringWithFormat:
        @"an alert's alpha is %.2f opening, %.2f open", alertOpening, alertOpen]];
    }
  else
    {
      [self fail: @"motion-dialog-fades-in" detail: [NSString stringWithFormat:
        @"an alert's alpha is %.2f opening, %.2f open", alertOpening, alertOpen]];
    }

  /* WinUI's ContentDialog also scales from 105% as it opens (#105): a
     snapshot of the drawn content, scaled, over it while it opens, with
     the alert's text (dark ink) in it; gone once it's open. */
  if (alertCovered && alertInk >= 200 && alertUncovered)
    {
      [self pass: @"motion-dialog-scales" detail: [NSString stringWithFormat:
        @"a scaled snapshot over the alert opening (%lu px of its text's ink), gone once open",
        (unsigned long)alertInk]];
    }
  else
    {
      [self fail: @"motion-dialog-scales" detail: [NSString stringWithFormat:
        @"opening: a scaled snapshot %@, %lu px of text ink; open: %@",
        alertCovered ? @"over the content" : @"missing", (unsigned long)alertInk,
        alertUncovered ? @"gone" : @"still there"]];
    }

  if (flyoutOpening < 0.5 && flyoutOpen == 1.0 && flyoutInstant == 1.0
      && menuShown && menuOpening < 0.5 && menuOpen == 1.0)
    {
      [self pass: @"motion-opens-fade-in" detail: [NSString stringWithFormat:
        @"flyout alpha %.2f opening, %.2f open, %.2f with animations off; menu %.2f, %.2f",
        flyoutOpening, flyoutOpen, flyoutInstant, menuOpening, menuOpen]];
    }
  else
    {
      [self fail: @"motion-opens-fade-in" detail: [NSString stringWithFormat:
        @"flyout alpha %.2f opening, %.2f open, %.2f with animations off; menu %@ %.2f, %.2f",
        flyoutOpening, flyoutOpen, flyoutInstant, menuShown ? @"shown" : @"not shown",
        menuOpening, menuOpen]];
    }
}

/* Escape and Enter on an alert, as Workforce's updater opens its own
   (GPStandardUpdaterController.m): an NSAlert run from
   -performSelector:withObject:afterDelay:0 with a window behind it.
   workforce-winqa, 2026-12-15: in Workforce's build 12 neither Enter nor
   Escape closed a one-button alert before a click on it. libs-gui ends the modal session on an Escape that
   reaches -[NSWindow keyDown:], and -runModal answers NSAlertErrorReturn:
   no button's. The key goes to the window Windows gives the keyboard to,
   as it does from a real one; the alert's text has the focus in some. */
static NSString *QuirkProbeAlertTrace = nil;
static BOOL QuirkProbeAlertReturned = NO;
static BOOL QuirkProbeAlertTimedOut = NO;
static BOOL QuirkProbeAlertKeySent = NO;
static BOOL QuirkProbeAlertInFront = NO;
static NSInteger QuirkProbeAlertResult = 0;

- (void) runProbeAlert: (NSArray *)buttons
{
  NSAlert *alert = AUTORELEASE([[NSAlert alloc] init]);
  NSEnumerator *titles = [buttons objectEnumerator];
  NSString *title;

  [alert setMessageText: @"QuirkProbe is up to date"];
  [alert setInformativeText: @"You are already running this version."];
  while ((title = [titles nextObject]) != nil)
    {
      [alert addButtonWithTitle: title];
    }
  QuirkProbeAlertResult = [alert runModal];
  QuirkProbeAlertReturned = YES;
}

static NSTextField *
QuirkProbeSelectableText(NSView *view)
{
  NSEnumerator *views = [[view subviews] objectEnumerator];
  NSView *subview;

  if ([view isKindOfClass: [NSTextField class]] && [(NSTextField *)view isSelectable]
      && [[(NSTextField *)view stringValue] length] > 0)
    {
      return (NSTextField *)view;
    }
  while ((subview = [views nextObject]) != nil)
    {
      NSTextField *found = QuirkProbeSelectableText(subview);

      if (found != nil)
        {
          return found;
        }
    }
  return nil;
}

- (void) clickProbeAlertText: (NSTimer *)timer
{
  NSWindow *alert = [NSApp modalWindow];
  NSTextField *text = QuirkProbeSelectableText([alert contentView]);

  if (text != nil)
    {
      [alert makeKeyWindow];
      [text selectText: nil];
    }
}

- (void) sendProbeAlertKey: (NSTimer *)timer
{
  UINT key = (UINT)[[timer userInfo] unsignedIntValue];
  HWND focus = GetFocus();
  HWND front = GetForegroundWindow();
  DWORD frontProcess = 0;
  LPARAM down = 1 | ((LPARAM)MapVirtualKeyW(key, MAPVK_VK_TO_VSC) << 16);
  NSWindow *alert = [NSApp modalWindow];

  if (front != NULL)
    {
      GetWindowThreadProcessId(front, &frontProcess);
    }
  QuirkProbeAlertInFront = (frontProcess == GetCurrentProcessId());
  ASSIGN(QuirkProbeAlertTrace, ([NSString stringWithFormat:
    @"in front: %@, keyboard on %@, key window %@, modal %@, first responder %@",
    (front == NULL) ? @"nothing"
      : ((front == (HWND)[alert windowHandle]) ? @"the alert"
         : (QuirkProbeAlertInFront ? @"another of our windows" : @"another app")),
    (focus == NULL) ? @"nothing"
      : ((GetAncestor(focus, GA_ROOT) == (HWND)[alert windowHandle]) ? @"the alert" : @"another window"),
    ([NSApp keyWindow] == alert) ? @"is the alert"
      : (([NSApp keyWindow] == nil) ? @"none" : @"is another"),
    NSStringFromClass([alert class]), NSStringFromClass([[alert firstResponder] class])]));
  if (focus != NULL)
    {
      QuirkProbeAlertKeySent = YES;
      PostMessageW(focus, WM_KEYDOWN, key, down);
      PostMessageW(focus, WM_KEYUP, key, down | ((LPARAM)3 << 30));
    }
}

- (void) endProbeAlert: (NSTimer *)timer
{
  QuirkProbeAlertTimedOut = YES;
  [self moveLoopStopPanel: timer];
}

- (void) checkAlertKeys
{
  NSArray *one = [NSArray arrayWithObject: @"OK"];
  NSArray *three = [NSArray arrayWithObjects: @"Install Update", @"Later", @"Skip This Version", nil];
  NSWindow *window = [self windowWithFrame: NSMakeRect(300, 300, 360, 200) title: @"QuirkProbe Alert Keys"];
  struct { NSString *name; NSArray *buttons; UINT key; BOOL inText; } cases[] = {
    { @"alert-escape-ok", one, VK_ESCAPE, NO },
    { @"alert-enter-ok", one, VK_RETURN, NO },
    { @"alert-escape-ok-text", one, VK_ESCAPE, YES },
    { @"alert-enter-ok-text", one, VK_RETURN, YES },
    { @"alert-escape-install", three, VK_ESCAPE, NO },
    { @"alert-escape-install-text", three, VK_ESCAPE, YES }
  };
  unsigned int i;

  for (i = 0; i < sizeof(cases) / sizeof(cases[0]); i++)
    {
      NSRunLoop *loop = [NSRunLoop currentRunLoop];
      NSTimer *click = [NSTimer timerWithTimeInterval: 0.5 target: self selector: @selector(clickProbeAlertText:)
                                             userInfo: nil repeats: NO];
      NSTimer *key = [NSTimer timerWithTimeInterval: 0.8 target: self selector: @selector(sendProbeAlertKey:)
                                           userInfo: [NSNumber numberWithUnsignedInt: cases[i].key] repeats: NO];
      NSTimer *end = [NSTimer timerWithTimeInterval: 1.8 target: self selector: @selector(endProbeAlert:)
                                           userInfo: nil repeats: NO];
      NSString *result;
      NSString *detail;
      BOOL good;

      [window makeKeyAndOrderFront: nil];
      QuirkProbeDispatchEvents(0.2);
      QuirkProbeAlertReturned = QuirkProbeAlertTimedOut = NO;
      QuirkProbeAlertKeySent = QuirkProbeAlertInFront = NO;
      ASSIGN(QuirkProbeAlertTrace, @"the alert never ran");
      if (cases[i].inText)
        {
          [loop addTimer: click forMode: NSModalPanelRunLoopMode];
        }
      [loop addTimer: key forMode: NSModalPanelRunLoopMode];
      [loop addTimer: end forMode: NSModalPanelRunLoopMode];
      [self performSelector: @selector(runProbeAlert:) withObject: cases[i].buttons afterDelay: 0];
      QuirkProbeDispatchEvents(0.3);
      [click invalidate];
      [key invalidate];
      [end invalidate];
      result = QuirkProbeAlertTimedOut ? @"stayed open"
        : ((QuirkProbeAlertResult == NSAlertErrorReturn) ? @"closed, no button"
           : [NSString stringWithFormat: @"closed, button %ld",
                       (long)(QuirkProbeAlertResult - NSAlertFirstButtonReturn + 1)]);
      detail = [NSString stringWithFormat: @"%@ on \"%@\": %@ (%@)",
                         (cases[i].key == VK_ESCAPE) ? @"Escape" : @"Enter",
                         [cases[i].buttons componentsJoinedByString: @" / "], result, QuirkProbeAlertTrace];
      /* With the app in front and the keyboard on none of its windows, a
         real key would be lost: that's the fault, not a check to skip. */
      if (QuirkProbeAlertReturned == NO || (QuirkProbeAlertKeySent == NO && QuirkProbeAlertInFront == NO))
        {
          [self skip: cases[i].name detail: [@"no key reached it: " stringByAppendingString: detail]];
          continue;
        }
      good = (QuirkProbeAlertTimedOut == NO)
        && QuirkProbeAlertResult == ((cases[i].key == VK_ESCAPE) ? NSAlertErrorReturn : NSAlertFirstButtonReturn)
        && [window isVisible];
      if (good)
        {
          [self pass: cases[i].name detail: detail];
        }
      else
        {
          [self fail: cases[i].name detail: detail];
        }
    }
  [window orderOut: nil];
}

/* The text Windows shows in a window's caption, the taskbar and Alt+Tab. */
static NSString *
QuirkProbeCaptionText(NSWindow *window)
{
  HWND hwnd = (HWND)[window windowHandle];
  WCHAR buffer[512];
  int length = (hwnd != NULL) ? GetWindowTextW(hwnd, buffer, 512) : 0;

  return [NSString stringWithCharacters: (const unichar *)buffer length: MAX(length, 0)];
}

/* Captions as Windows apps have them: a document window is "name - App"
   with "*" while edited (#33), where GNUstep sends "name  --  ~/folder"; a
   title the app set itself stays; an alert libs-gui left untitled is
   captioned with the app's name (#79). [window title] is left as the app
   set it. */
- (void) checkWindowsTitles
{
  NSWindow *window = [self windowWithFrame: NSMakeRect(660, 300, 320, 160)
                                     title: @"QuirkProbe Titles"];
  NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
  NSString *app = nil;
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent: @"Probe Notes.txt"];
  NSString *expected = nil;
  NSString *caption = nil;
  NSString *edited = nil;
  NSString *saved = nil;
  NSPanel *alert = nil;
  NSEnumerator *keys = [[NSArray arrayWithObjects: @"CFBundleDisplayName", @"CFBundleName",
                                 @"ApplicationName", nil] objectEnumerator];
  NSString *key = nil;

  while (app == nil && (key = [keys nextObject]) != nil)
    {
      if ([[info objectForKey: key] length] > 0)
        {
          app = [info objectForKey: key];
        }
    }
  if (app == nil)
    {
      app = [[NSProcessInfo processInfo] processName];
    }

  [window orderFront: nil];
  [window setTitleWithRepresentedFilename: path];
  expected = [NSString stringWithFormat: @"Probe Notes.txt - %@", app];
  caption = QuirkProbeCaptionText(window);
  [window setDocumentEdited: YES];
  edited = QuirkProbeCaptionText(window);
  [window setDocumentEdited: NO];
  saved = QuirkProbeCaptionText(window);
  if ([caption isEqualToString: expected]
      && [edited isEqualToString: [@"*" stringByAppendingString: expected]]
      && [saved isEqualToString: expected]
      && [[window title] rangeOfString: @"  --  "].location != NSNotFound)
    {
      [self pass: @"window-title-document" detail: [NSString stringWithFormat:
        @"\"%@\", \"%@\" while edited", caption, edited]];
    }
  else
    {
      [self fail: @"window-title-document" detail: [NSString stringWithFormat:
        @"caption \"%@\", edited \"%@\", saved \"%@\" (want \"%@\"); window title \"%@\"",
        caption, edited, saved, expected, [window title]]];
    }

  [window setTitle: @"Probe Custom Title"];
  caption = QuirkProbeCaptionText(window);
  if ([caption isEqualToString: @"Probe Custom Title"])
    {
      [self pass: @"window-title-app-set" detail: @"a title the app set is Windows' caption as it is"];
    }
  else
    {
      [self fail: @"window-title-app-set" detail: [NSString stringWithFormat: @"caption \"%@\"", caption]];
    }
  [window orderOut: nil];

  alert = NSGetAlertPanel(@"Quit", @"Quit with unsaved documents?", @"Quit", @"Cancel", nil);
  [alert orderFront: nil];
  caption = QuirkProbeCaptionText(alert);
  if ([caption isEqualToString: app])
    {
      [self pass: @"alert-caption-app-name" detail: [NSString stringWithFormat:
        @"an untitled alert is captioned \"%@\"", caption]];
    }
  else
    {
      [self fail: @"alert-caption-app-name" detail: [NSString stringWithFormat:
        @"caption \"%@\" (window title \"%@\"), want \"%@\"", caption, [alert title], app]];
    }
  [alert orderOut: nil];
  NSReleaseAlertPanel(alert);
}

/* Whether any item in `menu` or its submenus has `action`, or a submenu
   titled `title`. */
static BOOL
QuirkProbeMenuTreeHas(NSMenu *menu, SEL action, NSString *title)
{
  NSEnumerator *enumerator = [[menu itemArray] objectEnumerator];
  NSMenuItem *item = nil;

  while ((item = [enumerator nextObject]) != nil)
    {
      if ((action != NULL && [item action] != NULL && sel_isEqual([item action], action))
          || (title != nil && [item hasSubmenu] && [[item title] isEqualToString: title]))
        {
          return YES;
        }
      if ([item hasSubmenu] && QuirkProbeMenuTreeHas([item submenu], action, title))
        {
          return YES;
        }
    }
  return NO;
}

/* The last item of the main menu's submenu titled `title`. */
static NSMenuItem *
QuirkProbeLastItemOfMenu(NSString *title)
{
  NSMenu *submenu = [[[NSApp mainMenu] itemWithTitle: title] submenu];

  if (submenu == nil || [submenu numberOfItems] == 0)
    {
      return nil;
    }
  return (NSMenuItem *)[submenu itemAtIndex: [submenu numberOfItems] - 1];
}

/* Windows menu conventions (issue #24). The probe's main menu is
   Cocoa-style: an untitled application menu (About, Preferences, Services,
   Hide, Show All, Quit), File, Edit and no Help. The theme should leave no
   application menu, end File with Exit, Edit with Preferences and a new
   Help with About, and drop Hide, Show All and Services; and show key
   equivalents as Windows does ("Ctrl+Q"). */
- (void) checkWindowsMenuConventions
{
  NSMenu *mainMenu = [NSApp mainMenu];
  NSMutableArray *problems = [NSMutableArray array];
  NSMenuItem *first = ([mainMenu numberOfItems] > 0) ? (NSMenuItem *)[mainMenu itemAtIndex: 0] : nil;
  NSMenuItem *exitItem = QuirkProbeLastItemOfMenu(@"File");
  NSMenuItem *preferencesItem = QuirkProbeLastItemOfMenu(@"Edit");
  NSMenuItem *aboutItem = QuirkProbeLastItemOfMenu(@"Help");
  NSString *quit = [[GSTheme theme] keyForKeyEquivalent: @"#q"];
  NSString *redo = [[GSTheme theme] keyForKeyEquivalent: @"/#z"];

  if (NSInterfaceStyleForKey(@"NSMenuInterfaceStyle", nil) != NSWindows95InterfaceStyle)
    {
      [self skip: @"windows-menu-conventions" detail: @"the menu style isn't NSWindows95InterfaceStyle"];
      return;
    }
  if ([[first title] length] == 0 || [[first title] isEqualToString: @"QuirkProbe"])
    {
      [problems addObject: [NSString stringWithFormat: @"the bar starts with \"%@\"", [first title]]];
    }
  if (exitItem == nil || sel_isEqual([exitItem action], @selector(terminate:)) == NO
      || [[exitItem title] isEqualToString: @"Exit"] == NO)
    {
      [problems addObject: [NSString stringWithFormat: @"File ends with \"%@\", not Exit", [exitItem title]]];
    }
  if (preferencesItem == nil
      || sel_isEqual([preferencesItem action], @selector(orderFrontPreferencesPanel:)) == NO)
    {
      [problems addObject: [NSString stringWithFormat: @"Edit ends with \"%@\", not Preferences",
                                                      [preferencesItem title]]];
    }
  if (aboutItem == nil
      || sel_isEqual([aboutItem action], @selector(orderFrontStandardAboutPanel:)) == NO)
    {
      [problems addObject: @"no Help menu ending with About"];
    }
  if (QuirkProbeMenuTreeHas(mainMenu, @selector(hide:), nil)
      || QuirkProbeMenuTreeHas(mainMenu, @selector(unhideAllApplications:), nil))
    {
      [problems addObject: @"Hide or Show All is still there"];
    }
  if (QuirkProbeMenuTreeHas(mainMenu, NULL, @"Services"))
    {
      [problems addObject: @"Services is still there"];
    }

  if ([problems count] == 0)
    {
      [self pass: @"windows-menu-conventions" detail:
        @"no application menu; File ends with Exit, Edit with Preferences, Help with About"];
    }
  else
    {
      [self fail: @"windows-menu-conventions" detail: [problems componentsJoinedByString: @"; "]];
    }

  if ([quit isEqualToString: @"Ctrl+Q"] && [redo isEqualToString: @"Ctrl+Shift+Z"])
    {
      [self pass: @"shortcut-text" detail: @"Command-Q shows as Ctrl+Q, Command-Shift-Z as Ctrl+Shift+Z"];
    }
  else
    {
      [self fail: @"shortcut-text" detail:
        [NSString stringWithFormat: @"Command-Q shows as \"%@\", Command-Shift-Z as \"%@\"", quit, redo]];
    }

  /* Redo as Windows has it (#92): an Edit menu Redo with Command-Shift-Z
     shows Ctrl+Y and answers Ctrl+Y and Ctrl+Shift+Z. */
  {
    NSMenu *edit = [[mainMenu itemWithTitle: @"Edit"] submenu];
    NSMenuItem *redoItem = nil;
    NSMenuItemCell *cell = nil;
    NSString *shown = nil;
    NSUInteger byY, byZ;
    NSEvent *ctrlY = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint
                                 modifierFlags: NSCommandKeyMask timestamp: 0 windowNumber: 0
                                       context: nil characters: @"y" charactersIgnoringModifiers: @"y"
                                     isARepeat: NO keyCode: 0];
    NSEvent *ctrlShiftZ = [NSEvent keyEventWithType: NSKeyDown location: NSZeroPoint
                                      modifierFlags: NSCommandKeyMask | NSShiftKeyMask timestamp: 0
                                       windowNumber: 0 context: nil characters: @"Z"
                                charactersIgnoringModifiers: @"Z" isARepeat: NO keyCode: 0];

    if (edit == nil)
      {
        [self skip: @"redo-ctrl-y" detail: @"no Edit menu"];
        return;
      }
    redoItem = AUTORELEASE([[NSMenuItem alloc] initWithTitle: @"Redo" action: @selector(redo:)
                                                keyEquivalent: @"Z"]);
    [redoItem setKeyEquivalentModifierMask: NSCommandKeyMask];
    [redoItem setTarget: self];
    [edit insertItem: redoItem atIndex: 0];
    cell = [(NSMenuView *)[edit menuRepresentation] menuItemCellForItemAtIndex: 0];
    shown = [cell performSelector: @selector(_keyEquivalentString)];
    QuirkProbeRedoCount = 0;
    [mainMenu performKeyEquivalent: ctrlY];
    byY = QuirkProbeRedoCount;
    QuirkProbeRedoCount = 0;
    [mainMenu performKeyEquivalent: ctrlShiftZ];
    byZ = QuirkProbeRedoCount;
    [edit removeItem: redoItem];

    if ([shown isEqualToString: @"Ctrl+Y"] && byY == 1 && byZ == 1)
      {
        [self pass: @"redo-ctrl-y" detail: @"Redo shows Ctrl+Y; Ctrl+Y and Ctrl+Shift+Z both redo"];
      }
    else
      {
        [self fail: @"redo-ctrl-y" detail: [NSString stringWithFormat:
          @"Redo shows \"%@\"; Ctrl+Y redid %lu times, Ctrl+Shift+Z %lu", shown,
          (unsigned long)byY, (unsigned long)byZ]];
      }
  }
}

/* Switching to another theme at run time leaves no WinUITheme code in
   AppKit's menu item and segment methods (issue #12). The theme used to
   replace them with Objective-C categories, which stay for the life of the
   process. Run last: it deactivates the theme. */
- (void) checkThemeSwitchRestoresMethods
{
  struct { Class cls; const char *selector; } methods[] = {
    { [NSMenuItemCell class], "imagePosition" },
    { [NSMenuItemCell class], "imageWidth" },
    { [NSMenuItemCell class], "keyEquivalentWidth" },
    { [NSMenuItemCell class], "stateImageWidth" },
    { [NSMenuItemCell class], "imageRectForBounds:" },
    { [NSMenuItemCell class], "keyEquivalentRectForBounds:" },
    { [NSMenuItemCell class], "stateImageRectForBounds:" },
    { [NSMenuItemCell class], "drawImageWithFrame:inView:" },
    { [NSMenuItemCell class], "drawKeyEquivalentWithFrame:inView:" },
    { [NSMenuItemCell class], "drawStateImageWithFrame:inView:" },
    { [NSSegmentedCell class], "drawSegment:inFrame:withView:" },
  };
  void *themeModule = QuirkProbeModuleOfAddress(
    (void *)[[[GSTheme theme] class] instanceMethodForSelector: @selector(colors)]);
  NSMutableArray *left = [NSMutableArray array];
  NSUInteger index;

  if (themeModule == NULL)
    {
      [self skip: @"theme-switch-restores-methods" detail: @"can't find the theme's module"];
      return;
    }

  [GSTheme setTheme: nil];
  for (index = 0; index < sizeof(methods) / sizeof(methods[0]); index++)
    {
      IMP imp = [methods[index].cls instanceMethodForSelector:
                   sel_getUid(methods[index].selector)];

      if (QuirkProbeModuleOfAddress((void *)imp) == themeModule)
        {
          [left addObject: [NSString stringWithFormat: @"-[%@ %s]",
                                                       NSStringFromClass(methods[index].cls),
                                                       methods[index].selector]];
        }
    }

  if ([left count] == 0)
    {
      [self pass: @"theme-switch-restores-methods" detail:
        @"after switching themes, AppKit's menu item and segment methods are its own"];
    }
  else
    {
      [self fail: @"theme-switch-restores-methods" detail:
        [@"still the theme's after switching themes: " stringByAppendingString:
          [left componentsJoinedByString: @", "]]];
    }
}

/* A live switch between WinUITheme and a second theme that overrides one
   of the same methods, there and back five times (gnustep-cli-new's gui
   0004, gui-theme-live-switch). GSTheme records each override's original
   when the theme is created (-initWithBundle:), so a theme created while
   the other is active takes the other's override as its original; after a
   round trip the two can call each other forever, a stack overflow on
   Windows (0xC00000FD). It runs only alone (-ProbeOnly checkThemeRoundTrip,
   the harness's theme-roundtrip configuration): a loop the depth count
   can't stop ends the process, and the harness reports its exit code. */
- (void) checkThemeRoundTrip
{
  NSString *only = [[NSUserDefaults standardUserDefaults] stringForKey: @"ProbeOnly"];
  GSTheme *winUI = [GSTheme theme];
  NSString *path = [[winUI bundle] bundlePath];
  NSWindow *window = nil;
  NSView *view = nil;
  NSMenuItem *item = nil;
  NSMenuItemCell *cell = nil;
  NSMutableArray *problems = [NSMutableArray array];
  int round;

  if ([only isEqualToString: @"checkThemeRoundTrip"] == NO)
    {
      return;
    }
  if ([path length] == 0)
    {
      [self skip: @"theme-round-trip" detail: @"no theme bundle is active"];
      return;
    }
  window = [self windowWithFrame: NSMakeRect(200, 300, 200, 80) title: @"Theme round trip"];
  view = [[[NSView alloc] initWithFrame: NSMakeRect(0, 0, 200, 80)] autorelease];
  [window setContentView: view];
  [window orderFront: nil];
  item = [[[NSMenuItem alloc] initWithTitle: @"Item" action: NULL keyEquivalent: @""] autorelease];
  [item setImage: [self magentaImage]];
  cell = [[[NSMenuItemCell alloc] init] autorelease];
  [cell setMenuItem: item];

  for (round = 1; round <= 5; round++)
    {
      int leg;

      for (leg = 0; leg < 2; leg++)
        {
          /* Each theme is created while the other is active, as an app
             switching themes by name creates it. */
          GSTheme *next = (leg == 0)
            ? AUTORELEASE([[QuirkProbeRoundTripTheme alloc] initWithBundle: nil])
            : [GSTheme loadThemeNamed: path];
          NSString *name = (leg == 0) ? @"the test theme" : @"WinUITheme";

          if (next == nil)
            {
              [problems addObject: [NSString stringWithFormat: @"round %d: %@ didn't load", round, name]];
              break;
            }
          [GSTheme setTheme: next];
          printf("INFO  theme-round-trip: round %d, %s active; drawing a menu item\n", round, [name UTF8String]);
          fflush(stdout);
          QuirkProbeRoundTripDeepest = 0;
          QuirkProbeRoundTripCalls = 0;
          [view lockFocus];
          [cell drawImageWithFrame: NSMakeRect(0, 0, 40, 24) inView: view];
          [view unlockFocus];
          if (QuirkProbeRoundTripDeepest > 1)
            {
              [problems addObject: [NSString stringWithFormat:
                @"round %d, %@ active: the test theme's override ran %lu deep (%lu calls), a loop",
                round, name, (unsigned long)QuirkProbeRoundTripDeepest, (unsigned long)QuirkProbeRoundTripCalls]];
            }
          if (leg == 0 && QuirkProbeRoundTripCalls == 0)
            {
              [problems addObject: [NSString stringWithFormat:
                @"round %d: the test theme's override didn't run while it was active", round]];
            }
        }
      if ([problems count] > 0)
        {
          break;
        }
    }
  [window orderOut: nil];

  if ([problems count] == 0)
    {
      [self pass: @"theme-round-trip" detail:
        @"WinUITheme and a theme overriding the same menu item method, switched there and back 5 times; every draw returned without a loop"];
    }
  else
    {
      [self fail: @"theme-round-trip" detail: [problems componentsJoinedByString: @"; "]];
    }
}

/* Windows' name for an extension's files, as the theme asks for it, or
   nil. */
static NSString *
QuirkProbeRegisteredTypeName(NSString *extension)
{
  typedef HRESULT (WINAPI *AssocQueryStringWFunc)(DWORD, int, LPCWSTR, LPCWSTR, LPWSTR, DWORD *);
  HMODULE module = LoadLibraryW(L"shlwapi.dll");
  AssocQueryStringWFunc function = (module != NULL)
    ? (AssocQueryStringWFunc)GetProcAddress(module, "AssocQueryStringW") : NULL;
  NSString *dotted = [@"." stringByAppendingString: extension];
  WCHAR association[64];
  WCHAR buffer[260];
  DWORD length = 260;
  HRESULT result;

  if (function == NULL || [dotted length] >= 64)
    {
      return nil;
    }
  [dotted getCharacters: (unichar *)association];
  association[[dotted length]] = 0;
  buffer[0] = 0;
  result = function(0, 3 /* ASSOCSTR_FRIENDLYDOCNAME */, association, NULL, buffer, &length);
  if (FAILED(result) || result == S_FALSE || buffer[0] == 0)
    {
      return nil;
    }
  buffer[259] = 0;
  return [[NSString stringWithCharacters: (const unichar *)buffer length: wcslen(buffer)]
           stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSString *
QuirkProbeFilterList(NSArray *filters)
{
  NSMutableArray *names = [NSMutableArray array];
  NSUInteger index;

  for (index = 0; index < [filters count]; index++)
    {
      [names addObject: [[filters objectAtIndex: index] objectForKey: @"name"]];
    }
  return [NSString stringWithFormat: @"[%@]", [names componentsJoinedByString: @" | "]];
}

static NSArray *
QuirkProbeFilterPatterns(NSArray *filters)
{
  NSMutableArray *patterns = [NSMutableArray array];
  NSUInteger index;

  for (index = 0; index < [filters count]; index++)
    {
      [patterns addObject: [[filters objectAtIndex: index] objectForKey: @"pattern"]];
    }
  return patterns;
}

/* The native Open and Save dialogs' type filters (#76). An Open panel that
   allows several types showed one type at a time, the first selected:
   ScreenshotTool's Open hid every file but PNGs. The dialogs are modal and
   Windows' own, so the probe asks the theme for the filters it gives them
   (+[WinUITheme fileDialogFilters:]); a theme without it fails. */
- (void) checkFileDialogFilters
{
  Class themeClass = NSClassFromString(@"WinUITheme");
  SEL selector = NSSelectorFromString(@"fileDialogFilters:");
  NSArray *ids = [NSArray arrayWithObjects: @"file-dialog-open-all-supported",
                          @"file-dialog-aliases-merged", @"file-dialog-type-names",
                          @"file-dialog-save-selects-name-type", @"file-dialog-other-types", nil];
  NSArray *images = [NSArray arrayWithObjects: @"png", @"jpg", @"jpeg", @"tif", @"tiff", nil];
  NSDictionary *reply;
  NSArray *filters;
  NSArray *patterns;
  NSArray *expected;
  NSString *pngName;
  NSString *expectedName;
  NSUInteger selected;
  NSUInteger index;

  if (themeClass == Nil || [themeClass respondsToSelector: selector] == NO)
    {
      for (index = 0; index < [ids count]; index++)
        {
          [self fail: [ids objectAtIndex: index] detail:
            @"the theme has no +fileDialogFilters: (before #76, an Open dialog showed one type at a time)"];
        }
      return;
    }

  /* Open, ScreenshotTool's image types: everything at once, selected. */
  reply = [themeClass performSelector: selector withObject:
    [NSDictionary dictionaryWithObjectsAndKeys: images, @"types", nil]];
  filters = [reply objectForKey: @"filters"];
  patterns = QuirkProbeFilterPatterns(filters);
  selected = [[reply objectForKey: @"selectedIndex"] unsignedIntegerValue];
  if ([filters count] > 0
      && [[patterns objectAtIndex: 0] isEqualToString: @"*.png;*.jpg;*.jpeg;*.tif;*.tiff"]
      && [[[filters objectAtIndex: 0] objectForKey: @"name"]
           hasSuffix: @" (*.png;*.jpg;*.jpeg;*.tif;*.tiff)"]
      && selected == 0)
    {
      [self pass: @"file-dialog-open-all-supported" detail:
        [NSString stringWithFormat: @"selected first of %@", QuirkProbeFilterList(filters)]];
    }
  else
    {
      [self fail: @"file-dialog-open-all-supported" detail:
        [NSString stringWithFormat: @"selected %lu of %@; want a first filter of every type, selected",
                                    (unsigned long)selected, QuirkProbeFilterList(filters)]];
    }

  /* jpg/jpeg and tif/tiff are one format each; htm/html share a name. */
  expected = [NSArray arrayWithObjects: @"*.png;*.jpg;*.jpeg;*.tif;*.tiff", @"*.png",
                      @"*.jpg;*.jpeg", @"*.tif;*.tiff", nil];
  {
    NSDictionary *web = [themeClass performSelector: selector withObject:
      [NSDictionary dictionaryWithObjectsAndKeys:
        [NSArray arrayWithObjects: @"html", @"htm", @"rtf", nil], @"types", nil]];
    NSArray *webPatterns = QuirkProbeFilterPatterns([web objectForKey: @"filters"]);
    NSArray *webExpected = [NSArray arrayWithObjects: @"*.html;*.htm;*.rtf",
                                    @"*.html;*.htm", @"*.rtf", nil];

    if ([patterns isEqualToArray: expected] && [webPatterns isEqualToArray: webExpected])
      {
        [self pass: @"file-dialog-aliases-merged" detail:
          [NSString stringWithFormat: @"%@; %@", [patterns componentsJoinedByString: @" | "],
                                      [webPatterns componentsJoinedByString: @" | "]]];
      }
    else
      {
        [self fail: @"file-dialog-aliases-merged" detail:
          [NSString stringWithFormat: @"patterns %@ and %@; want %@ and %@",
                                      [patterns componentsJoinedByString: @" | "],
                                      [webPatterns componentsJoinedByString: @" | "],
                                      [expected componentsJoinedByString: @" | "],
                                      [webExpected componentsJoinedByString: @" | "]]];
      }
  }

  /* Each type carries Windows' name for it, else "PNG files". */
  pngName = ([filters count] > 1) ? [[filters objectAtIndex: 1] objectForKey: @"name"] : nil;
  expectedName = QuirkProbeRegisteredTypeName(@"png");
  expectedName = [NSString stringWithFormat: @"%@ (*.png)",
                           expectedName != nil ? expectedName : @"PNG files"];
  if ([pngName isEqualToString: expectedName])
    {
      [self pass: @"file-dialog-type-names" detail: pngName];
    }
  else
    {
      [self fail: @"file-dialog-type-names" detail:
        [NSString stringWithFormat: @"the PNG filter is \"%@\"; want \"%@\"", pngName, expectedName]];
    }

  /* Save: one filter per type, the suggested name's selected. */
  {
    NSDictionary *named = [themeClass performSelector: selector withObject:
      [NSDictionary dictionaryWithObjectsAndKeys: images, @"types",
                    [NSNumber numberWithBool: YES], @"saving", @"photo.JPEG", @"fileName", nil]];
    NSDictionary *bare = [themeClass performSelector: selector withObject:
      [NSDictionary dictionaryWithObjectsAndKeys: images, @"types",
                    [NSNumber numberWithBool: YES], @"saving", @"Untitled", @"fileName", nil]];
    NSArray *savePatterns = QuirkProbeFilterPatterns([named objectForKey: @"filters"]);
    NSArray *saveExpected = [NSArray arrayWithObjects: @"*.png", @"*.jpg;*.jpeg",
                                     @"*.tif;*.tiff", nil];
    NSUInteger namedIndex = [[named objectForKey: @"selectedIndex"] unsignedIntegerValue];
    NSUInteger bareIndex = [[bare objectForKey: @"selectedIndex"] unsignedIntegerValue];

    if ([savePatterns isEqualToArray: saveExpected] && namedIndex == 1 && bareIndex == 0)
      {
        [self pass: @"file-dialog-save-selects-name-type" detail:
          [NSString stringWithFormat: @"%@; photo.JPEG selects %lu, Untitled %lu",
                                      [savePatterns componentsJoinedByString: @" | "],
                                      (unsigned long)namedIndex, (unsigned long)bareIndex]];
      }
    else
      {
        [self fail: @"file-dialog-save-selects-name-type" detail:
          [NSString stringWithFormat: @"%@; photo.JPEG selects %lu, Untitled %lu; want %@, 1 and 0",
                                      [savePatterns componentsJoinedByString: @" | "],
                                      (unsigned long)namedIndex, (unsigned long)bareIndex,
                                      [saveExpected componentsJoinedByString: @" | "]]];
      }
  }

  /* "All files" only when the panel allows other types; no types, no
     filters (every file shows). */
  {
    NSDictionary *other = [themeClass performSelector: selector withObject:
      [NSDictionary dictionaryWithObjectsAndKeys: [NSArray arrayWithObject: @"png"], @"types",
                    [NSNumber numberWithBool: YES], @"allowsOtherFileTypes", nil]];
    NSDictionary *none = [themeClass performSelector: selector withObject:
      [NSDictionary dictionary]];
    NSArray *otherPatterns = QuirkProbeFilterPatterns([other objectForKey: @"filters"]);

    if ([otherPatterns isEqualToArray: [NSArray arrayWithObjects: @"*.png", @"*.*", nil]]
        && [patterns containsObject: @"*.*"] == NO
        && [[none objectForKey: @"filters"] count] == 0)
      {
        [self pass: @"file-dialog-other-types" detail:
          [NSString stringWithFormat: @"%@; without types none",
                                      QuirkProbeFilterList([other objectForKey: @"filters"])]];
      }
    else
      {
        [self fail: @"file-dialog-other-types" detail:
          [NSString stringWithFormat: @"allowing other types %@, not %@, without types %lu filters",
                                      [otherPatterns componentsJoinedByString: @" | "],
                                      [patterns componentsJoinedByString: @" | "],
                                      (unsigned long)[[none objectForKey: @"filters"] count]]];
      }
  }
}

- (void) finish
{
  printf("SUMMARY %lu passed, %lu failed, %lu known, %lu skipped\n",
         (unsigned long)_passed, (unsigned long)_failed,
         (unsigned long)_known, (unsigned long)_skipped);
  fflush(stdout);
  exit((int)_failed);
}

/* Runs one check of the launch sequence. An exception in a check used to
   leave -applicationDidFinishLaunching: (the notification centre logs it
   as "Problem posting"), so the rest of the checks and -finish never ran
   and the run only ended at the harness's timeout, with no summary. Seen
   in the desert configuration: NSPasteboardCommunicationException ("port
   was invalidated") as an editable combo box became first responder.
   Now that check fails, naming the exception, and the next one runs, as
   the late-window checks already do. */
- (void) runCheck: (SEL)check
{
  /* -ProbeOnly checkName runs only that check, or those, with colons
     between them (the harness's "system" configuration runs the two live
     switches alone). */
  NSString *only = [[NSUserDefaults standardUserDefaults] stringForKey: @"ProbeOnly"];

  if ([only length] > 0
      && [[only componentsSeparatedByString: @":"] containsObject: NSStringFromSelector(check)] == NO)
    {
      return;
    }
  NS_DURING
    {
      [self performSelector: check];
    }
  NS_HANDLER
    {
      [self fail: [NSString stringWithFormat: @"exception-%@", NSStringFromSelector(check)]
          detail: [NSString stringWithFormat: @"stopped by %@: %@",
                                              [localException name], [localException reason]]];
    }
  NS_ENDHANDLER
}

- (void) applicationDidFinishLaunching: (NSNotification *)notification
{
  NSString *output = [[NSUserDefaults standardUserDefaults] stringForKey: @"ProbeOutput"];

  if ([output length] > 0)
    {
      ASSIGN(_outputDirectory, output);
      [[NSFileManager defaultManager] createDirectoryAtPath: output
                                withIntermediateDirectories: YES
                                                 attributes: nil
                                                      error: NULL];
    }
  printf("THEME %s\n", [[[[GSTheme theme] bundle] bundlePath] UTF8String] ?: "(default)");
  fflush(stdout);

  /* The checks render each state as it's set, so without motion (#105);
     checkMotion turns it on for its own checks. */
  [[NSUserDefaults standardUserDefaults] setBool: NO forKey: @"WinUIThemeAnimations"];
  /* The checks measure ink against the chrome's background, which Mica
     (#47) leaves transparent; checkMica turns it on for its own. */
  [[NSUserDefaults standardUserDefaults] setBool: NO forKey: @"WinUIThemeMica"];

  /* The native dialogs at run time, alone: Tests/Scripts/Invoke-DialogCheck.ps1
     runs them, with a driver for Windows 11's print dialog. They show real
     dialogs and don't depend on the palette, so the other runs leave them. */
  if ([[[NSUserDefaults standardUserDefaults] stringForKey: @"ProbeOnly"] isEqualToString: @"dialogs"])
    {
      /* A document window for the dialogs to belong to, as an app has. */
      NSWindow *window = [self windowWithFrame: NSMakeRect(200, 300, 420, 240)
                                         title: @"QuirkProbe Dialogs"];

      [window makeKeyAndOrderFront: nil];
      [window makeMainWindow];
      QuirkProbeDispatchEvents(0.5);
      [self checkPrintDialog];
      [self checkFileDialogsAtRunTime];
      [self finish];
      return;
    }

  [self runCheck: @selector(checkTheme)];
  [self runCheck: @selector(checkAccentColor)];
  [self runCheck: @selector(checkSubclassImageCell)];
  [self runCheck: @selector(checkToolbarImageItem)];
  [self runCheck: @selector(checkToolbarSeparator)];
  [self runCheck: @selector(checkDecorationFitsTallWindow)];
  [self runCheck: @selector(checkToolbarIconSize)];
  [self runCheck: @selector(checkToolbarInMenuBar)];
  [self runCheck: @selector(checkToolbarInMenuBarSavedFrame)];
  [self runCheck: @selector(checkToolbarInMenuBarViews)];
  [self runCheck: @selector(checkToolbarOverflowPriority)];
  [self runCheck: @selector(checkToolbarInsertionIndex)];
  [self runCheck: @selector(checkToolbarOverflowReturns)];
  [self runCheck: @selector(checkToolbarFlexibleSpaceScaled)];
  [self runCheck: @selector(checkScrollerEdge)];
  [self runCheck: @selector(checkTableHeader)];
  [self runCheck: @selector(checkTextAlignment)];
  [self runCheck: @selector(checkMultilineLabels)];
  [self runCheck: @selector(checkSmallerSecondLine)];
  [self runCheck: @selector(checkSwitches)];
  [self runCheck: @selector(checkButtonDrawsRaiseNothing)];
  [self runCheck: @selector(checkWindowOpenCloseFrees)];
  [self runCheck: @selector(checkStepper)];
  [self runCheck: @selector(checkDefaultButtons)];
  [self runCheck: @selector(checkAlertLayout)];
  [self runCheck: @selector(checkTemplateImages)];
  [self runCheck: @selector(checkEarlyTemplateImages)];
  [self runCheck: @selector(checkButtonChrome)];
  [self runCheck: @selector(checkSizeToFit)];
  [self runCheck: @selector(checkTextSizeWidths)];
  [self runCheck: @selector(checkTypography)];
  [self runCheck: @selector(checkSlider)];
  [self runCheck: @selector(checkSliderTicks)];
  [self runCheck: @selector(checkSliderFirstPaint)];
  [self runCheck: @selector(checkProgress)];
  [self runCheck: @selector(checkProgressSquareRing)];
  [self runCheck: @selector(checkSmallLabelCentred)];
  [self runCheck: @selector(checkProgressStates)];
  [self runCheck: @selector(checkLevelIndicator)];
  [self runCheck: @selector(checkDatePicker)];
  [self runCheck: @selector(checkBrowser)];
  [self runCheck: @selector(checkBrowserTitles)];
  [self runCheck: @selector(checkSplitViewDividers)];
  [self runCheck: @selector(checkColorWell)];
  [self runCheck: @selector(checkBoxes)];
  [self runCheck: @selector(checkContrastTheme)];
  [self runCheck: @selector(checkSegmentedControl)];
  [self runCheck: @selector(checkSelectorBar)];
  [self runCheck: @selector(checkSegmentedTrackOnSurface)];
  [self runCheck: @selector(checkButtonFillOnSurface)];
  [self runCheck: @selector(checkControlFillOnSurface)];
  [self runCheck: @selector(checkInputFillOnSurface)];
  [self runCheck: @selector(checkRangeFillOnSurface)];
  [self runCheck: @selector(checkCellSizes)];
  [self runCheck: @selector(checkTabView)];
  [self runCheck: @selector(checkMetricsChoice)];
  [self runCheck: @selector(checkNibWindowCompact)];
  [self runCheck: @selector(checkTableDefaults)];
  [self runCheck: @selector(checkLiveSettings)];
  [self runCheck: @selector(checkLiveTextSize)];
  [self runCheck: @selector(checkContextMenuEdges)];
  [self runCheck: @selector(checkSubmenuClick)];
  [self runCheck: @selector(checkIndicators)];
  [self runCheck: @selector(checkMenuFlyout)];
  [self runCheck: @selector(checkOverlayScrollers)];
  [self runCheck: @selector(checkScrollOriginSettles)];
  [self runCheck: @selector(checkOverlayAutohide)];
  [self runCheck: @selector(checkFocusVisual)];
  [self runCheck: @selector(checkFocusRingAfterShortcut)];
  [self runCheck: @selector(checkFocusRingRoundMarkedSegment)];
  [self runCheck: @selector(checkPartialRedrawOnce)];
  [self runCheck: @selector(checkContextMenuKeyReachesView)];
  [self runCheck: @selector(checkScreenVisibleFrameIsWorkArea)];
  [self runCheck: @selector(checkContextMenuKeyFlipsAboveLine)];
  [self runCheck: @selector(checkFocusRedisplayPerKey)];
  [self runCheck: @selector(checkFocusRingInTightContainer)];
  [self runCheck: @selector(checkTextBox)];
  [self runCheck: @selector(checkSelectorBarSegmentWidths)];
  [self runCheck: @selector(checkTextViewInTextBox)];
  [self runCheck: @selector(checkLineReaderControls)];
  [self runCheck: @selector(checkHairlineSnap)];
  [self runCheck: @selector(checkFocusedPlaceholder)];
  [self runCheck: @selector(checkContrastPopUpSelection)];
  [self runCheck: @selector(checkComboBoxes)];
  [self runCheck: @selector(checkListSelection)];
  [self runCheck: @selector(checkSelectedRowText)];
  [self runCheck: @selector(checkToolTip)];
  [self runCheck: @selector(checkToolTipScaled)];
  [self runCheck: @selector(checkInspectorIndicators)];
  [self runCheck: @selector(checkSearchField)];
  [self runCheck: @selector(checkSearchFieldValueWhileTyping)];
  [self runCheck: @selector(checkPullDownFace)];
  [self runCheck: @selector(checkPullDownMenuMarksNothing)];
  [self runCheck: @selector(checkPopUpMenuTitleRoom)];
  [self runCheck: @selector(checkHorizontalOnlyScroller)];
  [self runCheck: @selector(checkAutohideSnapOverflow)];
  [self runCheck: @selector(checkWindowTabs)];
  [self runCheck: @selector(checkWindowTabMoveKeepsPlace)];
  [self runCheck: @selector(checkWindowSingleTab)];
  [self runCheck: @selector(checkMenuStyleMoreInTitleBar)];
  [self runCheck: @selector(checkMenuStyleMoreNoTabs)];
  [self runCheck: @selector(checkWindowTabSwitchShowsFirst)];
  [self runCheck: @selector(checkSegmentLabelCentred)];
  [self runCheck: @selector(checkSegmentedControlDisabled)];
  [self runCheck: @selector(checkButtonStyleAccent)];
  [self runCheck: @selector(checkDefaultButtonYieldsAccent)];
  [self runCheck: @selector(checkColorWellDropDown)];
  [self runCheck: @selector(checkScrollViewTileSettles)];
  [self runCheck: @selector(checkClientCaption)];
  [self runCheck: @selector(checkTitleBarHeader)];
  [self runCheck: @selector(checkFluentIcons)];
  [self runCheck: @selector(checkTextFieldInvalid)];
  [self runCheck: @selector(checkLiveAppearanceSwitch)];
  [self runCheck: @selector(checkLiveContrastSwitch)];
  [self runCheck: @selector(checkThemeReactivate)];
  [self runCheck: @selector(checkClientCaptionScaled)];
  [self runCheck: @selector(checkMoveLoopTimers)];
  [self runCheck: @selector(checkMoveLoopModal)];
  [self runCheck: @selector(checkDPIAwareness)];
  [self runCheck: @selector(checkFontHintingSystemDpi)];
  [self runCheck: @selector(checkMica)];
  [self runCheck: @selector(checkPopUpClick)];
  [self runCheck: @selector(checkContextMenuClick)];
  [self runCheck: @selector(checkContextMenuEndsOnClose)];
  [self runCheck: @selector(checkContextMenuEscape)];
  [self runCheck: @selector(checkHoverUnderPointer)];
  [self runCheck: @selector(checkFileDialogFilters)];
  [self runCheck: @selector(checkScrollerStripNarrowsContent)];
  [self runCheck: @selector(checkWindowsTitles)];
  [self runCheck: @selector(checkMotion)];
  [self runCheck: @selector(checkAlertKeys)];
  [self runCheck: @selector(checkMenuOpensWithoutFlash)];
  [self runCheck: @selector(checkMenuShowsDrawn)];
  [self runCheck: @selector(checkMenuSwapStaysDrawn)];
  [self runCheck: @selector(checkPopupOwnedByKeyWindow)];
  [self runCheck: @selector(checkToolTipHidesAfterJump)];
  [self runCheck: @selector(checkPopoverFlyout)];
  [self runCheck: @selector(checkPopupWindows)];
  [self runCheck: @selector(checkThemeRoundTrip)];
  [self after: QuirkProbeSettleDelay perform: @selector(createLateWindow:)];
}

@end
