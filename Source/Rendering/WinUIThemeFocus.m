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
#import "WinUIThemeNibWindows.h"
#import "../Settings/WinUIThemeSettings.h"

#import <AppKit/AppKit.h>
#import <AppKit/PSOperators.h>
#import <GNUstepGUI/GSTheme.h>

/* Trellis's segmented controls (0.14 and later) mark a segment for the
   keyboard (Left and Right move it, Space presses it) and say where the
   focus ring goes: round the marked segment, else the control. */
@protocol WinUIThemeTrellisSegmentFocus
- (NSInteger) trellisFocusedSegment;
- (NSRect) trellisFocusRingRect;
@end

static BOOL
WinUIThemeHasSegmentFocus(NSView *view)
{
  return [view respondsToSelector: @selector(trellisFocusedSegment)]
    && [view respondsToSelector: @selector(trellisFocusRingRect)];
}

/* WinUI's focus visual (#36): a 2px outer stroke in the primary text
   colour and a 1px inner one in the background colour, 3px outside the
   control and following its corners. Shown only when focus came from the
   keyboard (FocusState.Keyboard): a key press shows it (not a shortcut, see
   WinUIThemeKeyShowsFocus), a pointer press hides it, as the Adwaita
   theme's focus-visible. Text inputs have no ring: they show an accent
   underline instead.

   The ring is outside the control, which libs-gui clips its drawing to, so
   it's drawn with the clip widened to the visible part of the nearest
   ancestor with room for it (WinUIThemeRingHolder), and that ancestor
   redraws the margin when the ring goes. */

static BOOL WinUIThemeFocusVisible = NO;
/* The view the ring was last drawn around, and its frame then. */
static NSView *WinUIThemeRingView = nil;
static NSRect WinUIThemeRingFrame;

static const CGFloat WinUIThemeFocusMargin = 3.0;

BOOL
WinUIThemeKeyboardFocusVisible(void)
{
  return WinUIThemeFocusVisible;
}

/* The view the ring's margin is drawn in: the nearest ancestor whose
   visible part holds the whole ring. A container that fits its controls
   tightly (Trellis's form-actions, a switch's wrapper) has no room for it,
   and the ring clipped to that showed only between two buttons (App
   Starter on Windows, 2026-12-04). `frame` is the view's frame in its
   superview. Without one that holds it all, the outermost: the ring is
   clipped only where the window ends. */
static NSView *
WinUIThemeRingHolder(NSView *view, NSRect frame, NSRect *ring)
{
  NSView *holder = [view superview];
  NSRect rect = NSInsetRect(frame, -(WinUIThemeFocusMargin + 1.0), -(WinUIThemeFocusMargin + 1.0));

  while (holder != nil)
    {
      NSView *above = [holder superview];

      if (NSContainsRect([holder visibleRect], rect) || above == nil)
        {
          break;
        }
      rect = [holder convertRect: rect toView: above];
      holder = above;
    }
  if (ring != NULL)
    {
      *ring = rect;
    }
  return holder;
}

/* The view, and the ring's margin around it. */
static void
WinUIThemeRedisplayWithMargin(NSView *view, NSRect frame)
{
  NSRect ring;
  NSView *holder = WinUIThemeRingHolder(view, frame, &ring);

  [view setNeedsDisplay: YES];
  if (holder != nil)
    {
      [holder setNeedsDisplayInRect: ring];
    }
}

/* Each window's focused view: an editing field's first responder is its
   field editor. */
static NSView *
WinUIThemeFocusedView(NSWindow *window)
{
  id responder = [window firstResponder];

  if ([responder isKindOfClass: [NSText class]]
      && [[responder delegate] isKindOfClass: [NSView class]])
    {
      responder = [responder delegate];
    }
  return [responder isKindOfClass: [NSView class]] ? responder : nil;
}

/* Text inputs show an underline, not a ring. */
static BOOL
WinUIThemeViewTakesFocusRing(NSView *view)
{
  return view != nil
    && [view isKindOfClass: [NSTextField class]] == NO
    && [view isKindOfClass: [NSText class]] == NO;
}

/* The views that draw the ring: enabled controls, not text inputs. Only
   these are redisplayed as it comes and goes; any other focused view, a
   text view above all, would be redrawn whole on every key for nothing
   (ObjcMarkdown #164). */
static BOOL
WinUIThemeViewDrawsFocusRing(NSView *view)
{
  return WinUIThemeViewTakesFocusRing(view)
    && [view isKindOfClass: [NSControl class]]
    && [(NSControl *)view isEnabled];
}

static void
WinUIThemeRedisplayFocusedViews(void)
{
  NSEnumerator *enumerator = [[NSApp windows] objectEnumerator];
  NSWindow *window = nil;

  while ((window = [enumerator nextObject]) != nil)
    {
      NSView *view = nil;

      if ([window isVisible] == NO)
        {
          continue;
        }
      view = WinUIThemeFocusedView(window);
      if (WinUIThemeViewDrawsFocusRing(view))
        {
          WinUIThemeRedisplayWithMargin(view, [view frame]);
        }
    }
}

/* The ring went (focus moved, or the pointer was pressed): the margin it
   drew in is the superview's to redraw. */
static void
WinUIThemeForgetStaleRing(void)
{
  NSView *view = WinUIThemeRingView;

  if (view == nil)
    {
      return;
    }
  if (WinUIThemeFocusVisible && [view window] != nil
      && WinUIThemeFocusedView([view window]) == view
      && NSEqualRects([view frame], WinUIThemeRingFrame))
    {
      return;
    }
  WinUIThemeRedisplayWithMargin(view, WinUIThemeRingFrame);
  DESTROY(WinUIThemeRingView);
}

/* The ring round `view`, if it has focus from the keyboard. */
static void
WinUIThemeDrawFocusRing(NSView *view)
{
  GSTheme *current = [GSTheme theme];
  WinUITheme *theme = [current isKindOfClass: [WinUITheme class]] ? (WinUITheme *)current : nil;
  NSGraphicsContext *context = [NSGraphicsContext currentContext];
  NSView *holder = nil;
  NSRect control = [view bounds];
  NSRect allowed;
  CGFloat radius;
  BOOL dark, highContrast;
  NSColor *outer = nil;
  NSColor *inner = nil;
  NSBezierPath *path = nil;

  if (theme == nil || WinUIThemeFocusVisible == NO || WinUIThemeViewDrawsFocusRing(view) == NO
      || [view window] == nil || WinUIThemeFocusedView([view window]) != view)
    {
      return;
    }

  /* Round the segment Trellis marked, not the whole control: the ring
     showed nobody using the keyboard which segment Space would press
     (aimanager-next-windows #9041832). */
  if (WinUIThemeHasSegmentFocus(view))
    {
      NSRect marked = [(id<WinUIThemeTrellisSegmentFocus>)view trellisFocusRingRect];

      marked = NSIntersectionRect(marked, [view bounds]);
      if (NSWidth(marked) > 0 && NSHeight(marked) > 0)
        {
          control = marked;
        }
    }

  dark = [[theme settings] prefersDarkAppearance];
  highContrast = [[theme settings] highContrastEnabled];
  radius = WinUIThemeControlCornerRadius(theme);
  /* FocusStrokeColorOuter is the primary text colour; FocusStrokeColorInner
     white at 70% (light) or black at 70% (dark). */
  outer = WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor]);
  inner = highContrast
    ? WinUIThemeColorFromTheme(theme, @"windowBackgroundColor", [NSColor windowBackgroundColor])
    : WinUIThemeColorWithAlpha(dark ? [NSColor blackColor] : [NSColor whiteColor], 0.70);

  holder = WinUIThemeRingHolder(view, [view frame], NULL);
  allowed = (holder != nil)
    ? [view convertRect: [holder visibleRect] fromView: holder]
    : [view bounds];

  [context saveGraphicsState];
  DPSinitclip(GSCurrentContext());
  [[NSBezierPath bezierPathWithRect: allowed] addClip];

  path = WinUIThemeRoundedPath(NSInsetRect(control, -2.0, -2.0), radius + 2.0);
  [path setLineWidth: 2.0];
  [outer set];
  [path stroke];
  path = WinUIThemeRoundedPath(NSInsetRect(control, -0.5, -0.5), radius + 0.5);
  [path setLineWidth: 1.0];
  [inner set];
  [path stroke];

  [context restoreGraphicsState];

  if (view != WinUIThemeRingView)
    {
      ASSIGN(WinUIThemeRingView, view);
    }
  WinUIThemeRingFrame = [view frame];
}

/* Whether a key press makes the ring show. A shortcut doesn't: Ctrl+` in
   a window whose tabs were clicked put a ring round the tabs (#231).
   Browsers' :focus-visible leaves shortcuts out too. Ctrl+Tab and
   the arrows move focus, so they count with any modifier. */
static BOOL
WinUIThemeKeyShowsFocus(NSEvent *event)
{
  NSString *characters = [event charactersIgnoringModifiers];
  unichar key = [characters length] > 0 ? [characters characterAtIndex: 0] : 0;

  if (([event modifierFlags] & (NSCommandKeyMask | NSControlKeyMask | NSAlternateKeyMask)) == 0)
    {
      return YES;
    }
  return key == NSTabCharacter || key == NSBackTabCharacter
    || (key >= NSUpArrowFunctionKey && key <= NSRightArrowFunctionKey);
}

@implementation WinUITheme (Focus)

- (void) _overrideNSApplicationMethod_sendEvent: (NSEvent *)event
{
  typedef void (*SendEventIMP)(id, SEL, NSEvent *);
  SendEventIMP originalIMP = (SendEventIMP)WinUIThemeOriginalMethod(_cmd, self, [NSApplication class]);
  NSEventType type = [event type];
  BOOL wasVisible = WinUIThemeFocusVisible;
  BOOL visible = wasVisible;
  BOOL watch = NO;

  /* Alt, F10 and the menus they open (#78). */
  if (WinUIThemeMenuBarHandleEvent(event))
    {
      return;
    }
  switch (type)
    {
      case NSKeyDown:
        visible = visible || WinUIThemeKeyShowsFocus(event);
        watch = YES;
        break;
      case NSLeftMouseDown:
      case NSRightMouseDown:
      case NSOtherMouseDown:
        visible = NO;
        watch = YES;
        break;
      default:
        break;
    }
  /* Before dispatch, so a click that moves focus also clears the ring of
     the view losing it. */
  if (visible != WinUIThemeFocusVisible)
    {
      WinUIThemeFocusVisible = visible;
      WinUIThemeRedisplayFocusedViews();
    }
  if (type == NSKeyDown && WinUIThemeControlHandleKey(event, wasVisible))
    {
      /* A control's own key (#105). */
    }
  else if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, event);
    }
  /* A key may have moved focus (Tab): the new view draws the ring, the old
     one's margin is redrawn. */
  if (watch)
    {
      WinUIThemeForgetStaleRing();
      if (WinUIThemeFocusVisible && [NSApp keyWindow] != nil)
        {
          NSView *view = WinUIThemeFocusedView([NSApp keyWindow]);

          /* A Trellis segmented control moves its mark on Left and
             Right without redrawing itself: redraw it so the ring
             follows the mark. */
          if (WinUIThemeViewDrawsFocusRing(view)
              && (view != WinUIThemeRingView
                  || (type == NSKeyDown && WinUIThemeHasSegmentFocus(view))))
            {
              WinUIThemeRedisplayWithMargin(view, [view frame]);
            }
        }
    }
}

/* libs-gui's ring goes round a cell's interior, and only for cells that
   ask for it; the theme draws its own round whole controls instead. */
- (void) drawFocusFrame: (NSRect)frame view: (NSView *)view
{
  (void)frame;
  (void)view;
}

- (void) _overrideNSControlMethod_drawRect: (NSRect)rect
{
  typedef void (*DrawRectIMP)(id, SEL, NSRect);
  DrawRectIMP originalIMP = (DrawRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSControl class]);

  /* A control in a window from a nib draws at compact metrics (#182). */
  WinUIThemeBeginDrawingInView((NSView *)self);
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, rect);
    }
  WinUIThemeDrawFocusRing((NSView *)self);
  WinUIThemeEndDrawingInView((NSView *)self);
}

/* Trellis (cf36d7c3 and later) asks before drawing its own ring, a 2px
   accent ring just inside the control's edge, over the theme's own: two
   rings on every button, Trellis's lost on an accent fill (aimanager-
   next-windows #8665093). YES means Trellis draws none. It's YES only
   where the theme's ring really is drawn: an enabled control that isn't
   a text input, whose -drawRect: is still NSControl's or NSSwitch's (the
   theme's overrides). A control drawing itself without super (NSMatrix,
   NSColorWell, an app's own), Trellis's tables and its focusable rows get
   NO and keep Trellis's ring. The theme's ring shows after a key press
   only, as WinUI's does; Trellis's showed after a click too. Older
   Trellis never asks. */
- (BOOL) drawTrellisFocusRingForView: (NSView *)target
                             inFrame: (NSRect)frame
                                view: (NSView *)ringView
{
  SEL drawRect = @selector(drawRect:);
  IMP own = NULL;
  Class switchClass = Nil;

  (void)frame;
  (void)ringView;
  if (target == nil || WinUIThemeViewDrawsFocusRing(target) == NO)
    {
      return NO;
    }
  own = [target methodForSelector: drawRect];
  if (own == [NSControl instanceMethodForSelector: drawRect])
    {
      return YES;
    }
  switchClass = NSClassFromString(@"NSSwitch");
  return (switchClass != Nil && [target isKindOfClass: switchClass]
          && own == [switchClass instanceMethodForSelector: drawRect]);
}

- (void) _overrideNSSwitchMethod_drawRect: (NSRect)rect
{
  typedef void (*DrawRectIMP)(id, SEL, NSRect);
  DrawRectIMP originalIMP = (DrawRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSwitch class]);

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, rect);
    }
  WinUIThemeDrawFocusRing((NSView *)self);
}

@end
