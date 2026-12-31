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
#import "../WinUITheme.h"
#import "../Native/WinUIThemeWindowIntegration.h"

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSTheme.h>
#import <GNUstepGUI/GSDisplayServer.h>
#import <objc/runtime.h>

#ifdef _WIN32
#include <windows.h>
#endif

/* Motion (#105). WinUI eases between visual states rather than jumping:
   a button's fills cross-fade when the pointer comes and goes and when
   it's pressed (BrushTransition, 83ms); a toggle switch's knob slides and
   a checkbox's tick draws in; flyouts and menus fade in as they open,
   sliding into place, and dialogs fade in. Accent fills, check boxes and
   radio buttons change at once, as WinUI's do. The durations and curves
   are those of WinUI's control templates (generic.xaml); the tick's and
   the knob's, which are built into WinUI, were measured from it
   (Tests/Scripts/Record-Motion.ps1).

   One clock drives it all. A drawing function asks for an animated value
   (WinUIThemeAnimatedValue) with the state it wants to show; while a
   value is on its way, the view is in the clock's set, and each tick marks
   it for display until its values arrive. The clock runs in the modes
   where libs-gui tracks the pointer and runs panels, so menus and button
   presses animate too. A view's first value is shown at once: windows
   open in their final state, not fading from nothing.

   Windows' "Animation effects" setting (SPI_GETCLIENTAREAANIMATION) turns
   it off, as it does WinUI's. The WinUIThemeAnimations default (YES or NO)
   overrides the setting; the probe uses it. */

static const NSTimeInterval WinUIThemeMotionTick = 1.0 / 60.0;

@interface WinUIThemeTransition : NSObject
{
@public
  CGFloat from;
  CGFloat to;
  NSTimeInterval start;
  NSTimeInterval duration;
  WinUIThemeCurve curve;
}
@end

@implementation WinUIThemeTransition
@end

@interface WinUIThemeMotionClock : NSObject
{
  NSMutableDictionary *_ends;
  NSTimer *_timer;
}
+ (WinUIThemeMotionClock *) sharedClock;
- (void) animate: (NSView *)view until: (NSTimeInterval)end;
@end

static NSTimeInterval
WinUIThemeMotionNow(void)
{
  return [NSDate timeIntervalSinceReferenceDate];
}

@implementation WinUIThemeMotionClock

+ (WinUIThemeMotionClock *) sharedClock
{
  static WinUIThemeMotionClock *clock = nil;

  if (clock == nil)
    {
      clock = [WinUIThemeMotionClock new];
    }
  return clock;
}

- (id) init
{
  if ((self = [super init]) != nil)
    {
      _ends = [NSMutableDictionary new];
    }
  return self;
}

/* Views are keyed by pointer and retained until their values arrive. */
- (void) animate: (NSView *)view until: (NSTimeInterval)end
{
  NSValue *key = [NSValue valueWithNonretainedObject: view];
  NSArray *entry = [_ends objectForKey: key];

  if (entry != nil && [[entry objectAtIndex: 1] doubleValue] >= end)
    {
      return;
    }
  [_ends setObject: [NSArray arrayWithObjects: view, [NSNumber numberWithDouble: end], nil]
            forKey: key];
  if (_timer == nil)
    {
      NSRunLoop *loop = [NSRunLoop currentRunLoop];

      _timer = [NSTimer timerWithTimeInterval: WinUIThemeMotionTick
                                       target: self
                                     selector: @selector(tick:)
                                     userInfo: nil
                                      repeats: YES];
      [loop addTimer: _timer forMode: NSDefaultRunLoopMode];
      [loop addTimer: _timer forMode: NSEventTrackingRunLoopMode];
      [loop addTimer: _timer forMode: NSModalPanelRunLoopMode];
      [loop addTimer: _timer forMode: NSRunLoopCommonModes];
    }
}

- (void) tick: (NSTimer *)timer
{
  NSTimeInterval now = WinUIThemeMotionNow();
  NSEnumerator *enumerator = [[_ends allKeys] objectEnumerator];
  NSValue *key = nil;

  while ((key = [enumerator nextObject]) != nil)
    {
      NSArray *entry = [_ends objectForKey: key];
      NSView *view = [entry objectAtIndex: 0];

      [view setNeedsDisplay: YES];
      /* One last frame at the end value, then let the view go. */
      if (now > [[entry objectAtIndex: 1] doubleValue])
        {
          [_ends removeObjectForKey: key];
        }
    }
  if ([_ends count] == 0)
    {
      [_timer invalidate];
      _timer = nil;
    }
}

@end

BOOL
WinUIThemeAnimationsEnabled(void)
{
  id setting = [[NSUserDefaults standardUserDefaults] objectForKey: @"WinUIThemeAnimations"];
#ifdef _WIN32
  /* Win32's 4-byte BOOL: SystemParametersInfoW writes all of it, and
     Objective-C's 1-byte BOOL here had it overrun the stack. */
  WINBOOL enabled = TRUE;
#endif

  if (setting != nil && [setting respondsToSelector: @selector(boolValue)])
    {
      return [setting boolValue];
    }
#ifdef _WIN32
  if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0) == FALSE)
    {
      return YES;
    }
  return enabled ? YES : NO;
#else
  return YES;
#endif
}

/* WinUI's decelerating curve for things settling into place
   (ControlFastOutSlowInKeySpline, 0,0,0,1, approximated). */
static CGFloat
WinUIThemeEaseOut(CGFloat t)
{
  CGFloat inverse = 1.0 - t;

  return 1.0 - (inverse * inverse * inverse);
}

/* A cubic Bezier easing from (0,0) to (1,1), as a XAML KeySpline or a
   composition easing function gives it: how far along at time t. */
static CGFloat
WinUIThemeBezier(CGFloat x1, CGFloat y1, CGFloat x2, CGFloat y2, CGFloat t)
{
  CGFloat low = 0.0, high = 1.0, s = t;
  int step;

  if (t <= 0.0 || t >= 1.0)
    {
      return t <= 0.0 ? 0.0 : 1.0;
    }
  for (step = 0; step < 24; step++)
    {
      CGFloat u = 1.0 - s;

      if (3.0 * u * u * s * x1 + 3.0 * u * s * s * x2 + s * s * s < t)
        {
          low = s;
        }
      else
        {
          high = s;
        }
      s = (low + high) / 2.0;
    }
  return 3.0 * (1.0 - s) * (1.0 - s) * s * y1 + 3.0 * (1.0 - s) * s * s * y2 + s * s * s;
}

static CGFloat
WinUIThemeEase(WinUIThemeCurve curve, CGFloat t)
{
  switch (curve)
    {
      case WinUIThemeCurveLinear:
        return MIN(1.0, MAX(0.0, t));
      case WinUIThemeCurveReposition:
        return WinUIThemeBezier(0.1, 0.9, 0.2, 1.0, t);
      case WinUIThemeCurveTick:
        return WinUIThemeBezier(0.55, 0.0, 0.0, 1.0, t);
      case WinUIThemeCurveSettle:
      default:
        /* ControlFastOutSlowInKeySpline. */
        return WinUIThemeBezier(0.0, 0.0, 0.0, 1.0, t);
    }
}

CGFloat
WinUIThemeAnimatedValue(NSView *view, const void *key, CGFloat target, NSTimeInterval duration,
                        WinUIThemeCurve curve)
{
  WinUIThemeTransition *transition = nil;
  NSTimeInterval now;
  CGFloat t;

  if (view == nil || key == NULL)
    {
      return target;
    }
  transition = objc_getAssociatedObject(view, key);
  if (transition == nil)
    {
      transition = [WinUIThemeTransition new];
      transition->from = target;
      transition->to = target;
      transition->start = 0.0;
      transition->duration = 0.0;
      objc_setAssociatedObject(view, key, transition, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      RELEASE(transition);
      return target;
    }

  now = WinUIThemeMotionNow();
  if (transition->to != target)
    {
      CGFloat current = WinUIThemeAnimatedValue(view, key, transition->to, 0.0, transition->curve);

      if (WinUIThemeAnimationsEnabled() == NO || duration <= 0.0 || [view window] == nil)
        {
          transition->from = target;
          transition->duration = 0.0;
        }
      else
        {
          /* Turning back part way runs from where the value is now. */
          transition->from = current;
          transition->duration = duration;
          transition->curve = curve;
          [[WinUIThemeMotionClock sharedClock] animate: view until: now + duration];
        }
      transition->to = target;
      transition->start = now;
    }

  if (transition->duration <= 0.0)
    {
      return transition->to;
    }
  t = (now - transition->start) / transition->duration;
  if (t >= 1.0)
    {
      transition->duration = 0.0;
      transition->from = transition->to;
      return transition->to;
    }
  return transition->from + (transition->to - transition->from) * WinUIThemeEase(transition->curve, t);
}

/* WinUI's ControlFasterAnimationDuration, the brush transitions of a
   control's PointerOver and Pressed states. */
static const NSTimeInterval WinUIThemeStateFadeDuration = 0.083;

static char WinUIThemeHoverAmountKey;
static char WinUIThemePressAmountKey;

CGFloat
WinUIThemeHoverAmount(NSView *view, BOOL hovered)
{
  return WinUIThemeAnimatedValue(view, &WinUIThemeHoverAmountKey, hovered ? 1.0 : 0.0,
                                 WinUIThemeStateFadeDuration, WinUIThemeCurveLinear);
}

CGFloat
WinUIThemePressAmount(NSView *view, BOOL pressed)
{
  return WinUIThemeAnimatedValue(view, &WinUIThemePressAmountKey, pressed ? 1.0 : 0.0,
                                 WinUIThemeStateFadeDuration, WinUIThemeCurveLinear);
}

/* A toggle switch's knob crossing: RepositionThemeAnimation. */
static const NSTimeInterval WinUIThemeRepositionDuration = 0.367;
/* A checkbox's tick drawing in: WinUI's AnimatedAcceptVisualSource. */
static const NSTimeInterval WinUIThemeTickDuration = 0.317;

static char WinUIThemeToggleAmountKey;
static char WinUIThemeToggleColorKey;
static char WinUIThemeCheckAmountKey;

CGFloat
WinUIThemeToggleAmount(NSView *view, BOOL on)
{
  return WinUIThemeAnimatedValue(view, &WinUIThemeToggleAmountKey, on ? 1.0 : 0.0,
                                 WinUIThemeRepositionDuration, WinUIThemeCurveReposition);
}

/* The switch's colours: turning on, the accent track fades in over the off
   one; turning off, the off track is there at once. */
CGFloat
WinUIThemeToggleColorAmount(NSView *view, BOOL on)
{
  return WinUIThemeAnimatedValue(view, &WinUIThemeToggleColorKey, on ? 1.0 : 0.0,
                                 on ? WinUIThemeStateFadeDuration : 0.0, WinUIThemeCurveLinear);
}

/* Checking draws the tick in; unchecking takes it away at once. */
CGFloat
WinUIThemeCheckAmount(NSView *view, BOOL checked)
{
  return WinUIThemeAnimatedValue(view, &WinUIThemeCheckAmountKey, checked ? 1.0 : 0.0,
                                 checked ? WinUIThemeTickDuration : 0.0, WinUIThemeCurveTick);
}

/* Fading a window in as it opens: menus and flyouts (WinUI's popup
   theme transition, about 167ms), tool tips and dialogs. The window's
   alpha goes from 0 to 1; libs-back's windows are layered, so this is
   SetLayeredWindowAttributes. Menus and flyouts also slide down into
   place. If the app moves the window meanwhile, the slide gives way.
   A dialog also scales, as WinUI's ContentDialog does: its content from
   105% to 100% about its centre over 250ms, while it's opaque after the
   first third (83ms). The layered window's alpha can't scale the window,
   and the content's own views are left alone: a snapshot of the drawn
   content is shown over it, scaled, and taken away at the end. */
@interface WinUIThemeDialogScaleView : NSView
{
  NSImage *_snapshot;
  NSColor *_background;
  CGFloat _scale;
  CGFloat _offset;
}
- (id) initWithFrame: (NSRect)frame snapshot: (NSImage *)snapshot background: (NSColor *)background;
- (void) setScale: (CGFloat)scale;
- (void) setOffset: (CGFloat)offset;
- (void) setSnapshot: (NSImage *)snapshot;
@end

@implementation WinUIThemeDialogScaleView

- (id) initWithFrame: (NSRect)frame snapshot: (NSImage *)snapshot background: (NSColor *)background
{
  if ((self = [super initWithFrame: frame]) != nil)
    {
      ASSIGN(_snapshot, snapshot);
      ASSIGN(_background, background);
      _scale = 1.0;
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_snapshot);
  RELEASE(_background);
  [super dealloc];
}

- (BOOL) isOpaque
{
  return YES;
}

/* Clicks go to the dialog's own controls. */
- (NSView *) hitTest: (NSPoint)point
{
  return nil;
}

- (void) setScale: (CGFloat)scale
{
  _scale = scale;
  [self setNeedsDisplay: YES];
}

/* How far up from its place the content is drawn. */
- (void) setOffset: (CGFloat)offset
{
  _offset = offset;
  [self setNeedsDisplay: YES];
}

- (void) setSnapshot: (NSImage *)snapshot
{
  ASSIGN(_snapshot, snapshot);
  [self setNeedsDisplay: YES];
}

- (void) drawRect: (NSRect)rect
{
  NSRect bounds = [self bounds];
  NSSize size = NSMakeSize(NSWidth(bounds) * _scale, NSHeight(bounds) * _scale);

  [_background set];
  NSRectFill(rect);
  [_snapshot drawInRect: NSMakeRect(NSMidX(bounds) - size.width / 2.0,
                                    NSMidY(bounds) - size.height / 2.0 + _offset,
                                    size.width, size.height)
               fromRect: NSZeroRect
              operation: NSCompositeSourceOver
               fraction: 1.0];
}

@end

@interface WinUIThemeWindowFade : NSObject
{
  NSWindow *_window;
  NSTimeInterval _start;
  NSTimeInterval _duration;
  NSTimer *_timer;
  NSSize _slide;
  NSPoint _target;
  NSPoint _last;
  CGFloat _scaleFrom;
  WinUIThemeDialogScaleView *_scaled;
  BOOL _reveals;
  CGFloat _revealFrom;
  CGFloat _dropFrom;
  BOOL _contentChanged;
}
- (id) initWithWindow: (NSWindow *)window
             duration: (NSTimeInterval)duration
                slide: (NSSize)slide;
- (void) scaleContentFrom: (CGFloat)scale;
- (void) revealFrom: (CGFloat)height;
- (void) dropContentFrom: (CGFloat)offset;
- (void) contentChanged;
- (void) scaleTo: (CGFloat)eased;
- (void) finish;
@end

static NSMapTable *WinUIThemeWindowFades = nil;

@implementation WinUIThemeWindowFade

- (id) initWithWindow: (NSWindow *)window
             duration: (NSTimeInterval)duration
                slide: (NSSize)slide
{
  if ((self = [super init]) != nil)
    {
      NSRunLoop *loop = [NSRunLoop currentRunLoop];

      _window = RETAIN(window);
      _start = WinUIThemeMotionNow();
      _duration = duration;
      _timer = [NSTimer timerWithTimeInterval: WinUIThemeMotionTick
                                       target: self
                                     selector: @selector(tick:)
                                     userInfo: nil
                                      repeats: YES];
      [loop addTimer: _timer forMode: NSDefaultRunLoopMode];
      [loop addTimer: _timer forMode: NSEventTrackingRunLoopMode];
      [loop addTimer: _timer forMode: NSModalPanelRunLoopMode];
      [loop addTimer: _timer forMode: NSRunLoopCommonModes];
      [_window setAlphaValue: 0.0];
      if (slide.width != 0.0 || slide.height != 0.0)
        {
          _slide = slide;
          _target = [_window frame].origin;
          _last = NSMakePoint(_target.x + slide.width, _target.y + slide.height);
          [_window setFrameOrigin: _last];
        }
    }
  return self;
}

/* A dialog's content starts at `scale` and settles at its own size. */
- (void) scaleContentFrom: (CGFloat)scale
{
  if (scale > 1.0)
    {
      _scaleFrom = scale;
    }
}

/* The window grows both ways from `height`, in points up from its foot. */
- (void) revealFrom: (CGFloat)height
{
  _revealFrom = height;
  _reveals = WinUIThemeWindowIntegrationReveal(_window, height - 0.5, height + 0.5);
}

/* The content slides into the window from `offset` above its place (below,
   when negative), cut off at the edge it comes from. The window stays
   put: one that moved had its items pass under a still pointer. */
- (void) dropContentFrom: (CGFloat)offset
{
  _dropFrom = offset;
}

/* What the menu shows changed while its snapshot is over it. */
- (void) contentChanged
{
  _contentChanged = YES;
  [_scaled setNeedsDisplay: YES];
}

- (NSImage *) contentSnapshot
{
  NSView *content = [_window contentView];
  NSBitmapImageRep *rep = [content bitmapImageRepForCachingDisplayInRect: [content bounds]];
  NSImage *snapshot = nil;

  if (rep == nil)
    {
      return nil;
    }
  [content cacheDisplayInRect: [content bounds] toBitmapImageRep: rep];
  snapshot = AUTORELEASE([[NSImage alloc] initWithSize: [content bounds].size]);
  [snapshot addRepresentation: rep];
  return snapshot;
}

/* The snapshot over the content, once the window has drawn it: on the
   first frame, as the window is shown after the fade begins. */
- (void) coverContent
{
  NSView *content = [_window contentView];
  NSView *frameView = [content superview];
  NSImage *snapshot = nil;

  if (_scaled != nil || (_scaleFrom <= 1.0 && _dropFrom == 0.0) || content == nil || frameView == nil
      || [_window isVisible] == NO)
    {
      return;
    }
  [_window displayIfNeeded];
  snapshot = [self contentSnapshot];
  if (snapshot == nil)
    {
      _scaleFrom = 0.0;
      _dropFrom = 0.0;
      return;
    }
  _scaled = [[WinUIThemeDialogScaleView alloc] initWithFrame: [content frame]
                                                    snapshot: snapshot
                                                  background: [_window backgroundColor]];
  [frameView addSubview: _scaled positioned: NSWindowAbove relativeTo: content];
}

/* The snapshot at the scale `eased` of the way from the start to the
   content's own size; at the end, the content itself. */
- (void) scaleTo: (CGFloat)eased
{
  if (_scaled == nil)
    {
      return;
    }
  if (eased >= 1.0 || NSEqualRects([_scaled frame], [[_window contentView] frame]) == NO)
    {
      [_scaled removeFromSuperview];
      DESTROY(_scaled);
      _scaleFrom = 0.0;
      [[_window contentView] setNeedsDisplay: YES];
      return;
    }
  [_scaled setScale: _scaleFrom + (1.0 - _scaleFrom) * eased];
}

/* The content `eased` of the way to its place, and the part of the window
   it has reached. */
- (void) dropTo: (CGFloat)eased
{
  CGFloat height = NSHeight([_window frame]);
  CGFloat offset = round(_dropFrom * (1.0 - eased));

  if (_scaled == nil || NSEqualRects([_scaled frame], [[_window contentView] frame]) == NO)
    {
      return;
    }
  if (_contentChanged)
    {
      NSImage *snapshot = [self contentSnapshot];

      if (snapshot != nil)
        {
          [_scaled setSnapshot: snapshot];
        }
    }
  [_scaled setOffset: offset];
  [_window displayIfNeeded];
  WinUIThemeWindowIntegrationReveal(_window, MAX(0.0, offset), height - MAX(0.0, -offset));
}

/* Where the slide has the window at `eased`, unless the app moved it. */
- (void) slideTo: (CGFloat)eased
{
  if (_slide.width == 0.0 && _slide.height == 0.0)
    {
      return;
    }
  if (NSEqualPoints([_window frame].origin, _last) == NO)
    {
      _slide = NSZeroSize;
      return;
    }
  _last = NSMakePoint(round(_target.x + _slide.width * (1.0 - eased)),
                      round(_target.y + _slide.height * (1.0 - eased)));
  [_window setFrameOrigin: _last];
}

- (void) tick: (NSTimer *)timer
{
  CGFloat t = (WinUIThemeMotionNow() - _start) / _duration;

  if (t >= 1.0 || [_window isVisible] == NO)
    {
      [self finish];
      return;
    }
  if (_reveals)
    {
      CGFloat eased = WinUIThemeEase(WinUIThemeCurveReposition, MAX(0.0, t));

      WinUIThemeWindowIntegrationReveal(_window, _revealFrom * (1.0 - eased) - 0.5 * (1.0 - eased),
        _revealFrom + (NSHeight([_window frame]) - _revealFrom) * eased + 0.5 * (1.0 - eased));
      if ([_window alphaValue] < 1.0)
        {
          [_window setAlphaValue: 1.0];
        }
      return;
    }
  if (_dropFrom != 0.0)
    {
      [self coverContent];
      [self dropTo: WinUIThemeEase(WinUIThemeCurveSettle, MAX(0.0, t))];
      if ([_window alphaValue] < 1.0)
        {
          [_window setAlphaValue: 1.0];
        }
      return;
    }
  if (_scaleFrom > 1.0)
    {
      [self coverContent];
      [_window setAlphaValue: MIN(1.0, MAX(0.0, t) * 3.0)];
      [self scaleTo: WinUIThemeEase(WinUIThemeCurveSettle, t)];
      return;
    }
  [_window setAlphaValue: WinUIThemeEaseOut(MAX(0.0, t))];
  [self slideTo: WinUIThemeEaseOut(MAX(0.0, t))];
}

- (void) finish
{
  NSWindow *window = _window;

  [_timer invalidate];
  _timer = nil;
  if (window != nil)
    {
      [self slideTo: 1.0];
      [self scaleTo: 1.0];
      if (_reveals || _dropFrom != 0.0)
        {
          WinUIThemeWindowIntegrationReveal(window, 0.0, NSHeight([window frame]));
        }
      _window = nil;
      [window setAlphaValue: 1.0];
      NSMapRemove(WinUIThemeWindowFades, window);
      RELEASE(window);
    }
}

@end

static WinUIThemeWindowFade *
WinUIThemeOpenWindow(NSWindow *window, NSTimeInterval duration, NSSize slide)
{
  WinUIThemeWindowFade *fade = nil;

  if (window == nil || WinUIThemeAnimationsEnabled() == NO || duration <= 0.0)
    {
      return nil;
    }
  if (WinUIThemeWindowFades == nil)
    {
      WinUIThemeWindowFades = NSCreateMapTable(NSNonOwnedPointerMapKeyCallBacks,
                                               NSObjectMapValueCallBacks, 8);
    }
  if (NSMapGet(WinUIThemeWindowFades, window) != NULL)
    {
      return nil;
    }
  fade = [[WinUIThemeWindowFade alloc] initWithWindow: window duration: duration slide: slide];
  NSMapInsert(WinUIThemeWindowFades, window, fade);
  RELEASE(fade);
  return fade;
}

void
WinUIThemeFadeInWindow(NSWindow *window, NSTimeInterval duration)
{
  WinUIThemeOpenWindow(window, duration, NSZeroSize);
}

void
WinUIThemeOpeningContentChanged(NSWindow *window)
{
  if (window != nil && WinUIThemeWindowFades != nil)
    {
      [(WinUIThemeWindowFade *)NSMapGet(WinUIThemeWindowFades, window) contentChanged];
    }
}

BOOL
WinUIThemeWindowIsFadingIn(NSWindow *window)
{
  return window != nil && WinUIThemeWindowFades != nil
    && NSMapGet(WinUIThemeWindowFades, window) != NULL;
}

/* A combo box's list (libs-gui's GSComboWindow), which opens as a
   flyout. */
static BOOL
WinUIThemeWindowIsComboListPanel(NSWindow *window)
{
  static Class comboWindowClass = Nil;

  if (comboWindowClass == Nil)
    {
      comboWindowClass = NSClassFromString(@"GSComboWindow");
    }
  return comboWindowClass != Nil && [window isKindOfClass: comboWindowClass];
}

/* The windows that fade in as they open: menus (MenuFlyout), tool tips
   (ToolTip) and the popover panels drawn as flyouts. */
BOOL
WinUIThemeWindowFadesInWhenShown(NSWindow *window)
{
  static Class menuPanelClass = Nil;
  static Class toolTipPanelClass = Nil;

  if (menuPanelClass == Nil)
    {
      menuPanelClass = NSClassFromString(@"NSMenuPanel");
      toolTipPanelClass = NSClassFromString(@"GSTTPanel");
    }
  return (menuPanelClass != Nil && [window isKindOfClass: menuPanelClass])
    || (toolTipPanelClass != Nil && [window isKindOfClass: toolTipPanelClass])
    || WinUIThemeWindowIsFlyout(window) || WinUIThemeWindowIsComboListPanel(window);
}

/* Menus that slide as they open: a menu bar's menus, context menus,
   pop-up lists and flyouts. A submenu doesn't, so it opens beside its
   menu where that menu will stay, even if it's still sliding. */
/* WinUI's popup theme transition, about 167ms, and its distance. */
static const NSTimeInterval WinUIThemeOpenFadeDuration = 0.167;
static const CGFloat WinUIThemeOpenSlideDistance = 8.0;
/* WinUI's MenuFlyout, as recorded: opaque at once, its content slides from
   half its height over 250ms, cut off at the edge it opens from. */
static const NSTimeInterval WinUIThemeMenuOpenDuration = 0.25;
static const CGFloat WinUIThemeMenuClosedRatio = 0.5;
/* WinUI's ContentDialog opening: 250ms, from 105%. */
static const NSTimeInterval WinUIThemeDialogOpenDuration = 0.25;
static const CGFloat WinUIThemeDialogOpenScale = 1.05;

/* Where a window opening slides in from (#105), as WinUI's popup theme
   transition has it: from the side it opens on, 8pt. A menu from the
   menu bar, or one hanging below the pointer, slides down into place; one
   that opens above the pointer (a context menu or pop-up list near the
   screen's foot) slides up; a submenu slides in from the menu it opens
   beside; a flyout slides down. Tool tips and alerts don't slide. */
static NSSize
WinUIThemeWindowSlideOffset(NSWindow *window)
{
  NSMenu *menu = nil;
  NSMenu *supermenu = nil;
  NSRect frame = [window frame];
  NSPoint pointer = [NSEvent mouseLocation];
  CGFloat distance = WinUIThemeOpenSlideDistance;

  /* A flyout: the pointer doesn't say what it opened from. */
  if (WinUIThemeWindowIsFlyout(window))
    {
      return NSMakeSize(0.0, distance);
    }
  if ([window respondsToSelector: @selector(_menu)] == NO
      && WinUIThemeWindowIsComboListPanel(window) == NO)
    {
      return NSZeroSize;
    }
  menu = [window respondsToSelector: @selector(_menu)] ? [window performSelector: @selector(_menu)] : nil;
  supermenu = [menu supermenu];
  if (supermenu == [NSApp mainMenu] || [[supermenu menuRepresentation] isHorizontal])
    {
      return NSMakeSize(0.0, distance);
    }
  if (supermenu != nil)
    {
      NSWindow *parent = [[supermenu menuRepresentation] window];

      if (parent == nil)
        {
          return NSZeroSize;
        }
      return NSMakeSize(NSMidX(frame) >= NSMidX([parent frame]) ? -distance : distance, 0.0);
    }
  /* Above the pointer, and over it: opened upwards from where it was
     asked for. */
  if (NSMinY(frame) >= pointer.y - 4.0
      && pointer.x >= NSMinX(frame) - 4.0 && pointer.x <= NSMaxX(frame) + 4.0)
    {
      return NSMakeSize(0.0, -distance);
    }
  return NSMakeSize(0.0, distance);
}

/* A context menu opens with its top-left corner at the pointer
   (-[NSMenu displayTransient]), wherever that puts it. As Windows' menus
   and WinUI's MenuFlyout do, one that would run off the screen's right
   edge opens to the left of the pointer, and one that would run off its
   foot opens upwards from it; it then stays on the screen. A context menu
   is a menu panel with no supermenu whose top-left corner is at the
   pointer: pop-up lists and the menu bar's menus are placed elsewhere. */
/* WinUI's SplitOpenThemeAnimation, as recorded: a ComboBox's list grows
   from the middle of the control, and its shadow comes after. */
static const NSTimeInterval WinUIThemeDropDownOpenDuration = 0.25;
static NSMenuView *WinUIThemeDropDownMenuView = nil;
static NSInteger WinUIThemeDropDownIndex = -1;
static NSRect WinUIThemeDropDownCell;

void
WinUIThemeSetDropDownList(NSMenuView *menuView, NSInteger index, NSRect cell)
{
  WinUIThemeDropDownMenuView = menuView;
  WinUIThemeDropDownIndex = index;
  WinUIThemeDropDownCell = cell;
}

/* Puts the list over its control, the selected item on it, on the screen.
   Answers where the control's middle is, up from the list's foot; -1 for
   another window. */
static CGFloat
WinUIThemePlaceDropDownList(NSWindow *window)
{
  NSMenuView *view = WinUIThemeDropDownMenuView;
  NSRect frame = [window frame];
  NSRect visible = [[window screen] visibleFrame];
  NSRect item;
  CGFloat middle = NSMidY(WinUIThemeDropDownCell);

  if (view == nil || [view window] != window || WinUIThemeDropDownIndex >= [[view menu] numberOfItems])
    {
      return -1.0;
    }
  item = [view convertRect: [view rectOfItemAtIndex: WinUIThemeDropDownIndex] toView: nil];
  frame.origin.y = round(middle - NSMidY(item));
  if (NSIsEmptyRect(visible) == NO)
    {
      frame.origin.y = MAX(NSMinY(visible), MIN(NSMinY(frame), NSMaxY(visible) - NSHeight(frame)));
    }
  [window setFrameOrigin: frame.origin];
  return MIN(NSHeight(frame), MAX(0.0, middle - NSMinY(frame)));
}

static BOOL WinUIThemeWindowIsDialog(NSWindow *window);

static BOOL WinUIThemeContextMenuAnchored = NO;
static NSPoint WinUIThemeContextMenuAnchor;
static CGFloat WinUIThemeContextMenuFlipY;

/* A context menu asked for from the keyboard opens at its view, not at
   the pointer: its top-left corner at point, under the caret's line or
   the selected row. Without room below, it opens up from flipY, that
   line's top, so it doesn't cover the line (aimanager-next-windows
   #9167604). */
void
WinUIThemeSetContextMenuAnchor(NSPoint point, CGFloat flipY)
{
  WinUIThemeContextMenuAnchored = YES;
  WinUIThemeContextMenuAnchor = point;
  WinUIThemeContextMenuFlipY = MAX(point.y, flipY);
}

void
WinUIThemeClearContextMenuAnchor(void)
{
  WinUIThemeContextMenuAnchored = NO;
}

static void
WinUIThemeFlipContextMenu(NSWindow *window)
{
  static Class menuPanelClass = Nil;
  NSMenu *menu = nil;
  NSRect frame = [window frame];
  NSPoint pointer = [NSEvent mouseLocation];
  NSRect visible;
  NSPoint origin;
  CGFloat flipY;

  if (menuPanelClass == Nil)
    {
      menuPanelClass = NSClassFromString(@"NSMenuPanel");
    }
  if (menuPanelClass == Nil || [window isKindOfClass: menuPanelClass] == NO
      || [window respondsToSelector: @selector(_menu)] == NO)
    {
      return;
    }
  menu = [window performSelector: @selector(_menu)];
  flipY = pointer.y;
  if (WinUIThemeContextMenuAnchored && menu != nil && [menu supermenu] == nil && [menu isTransient])
    {
      WinUIThemeContextMenuAnchored = NO;
      pointer = WinUIThemeContextMenuAnchor;
      flipY = WinUIThemeContextMenuFlipY;
      [window setFrameTopLeftPoint: pointer];
      frame = [window frame];
    }
  if (menu == nil || [menu supermenu] != nil || menu == [NSApp mainMenu]
      || fabs(NSMinX(frame) - pointer.x) > 2.0 || fabs(NSMaxY(frame) - pointer.y) > 2.0)
    {
      return;
    }
  visible = [[window screen] visibleFrame];
  if (NSIsEmptyRect(visible))
    {
      visible = [[NSScreen mainScreen] visibleFrame];
    }
  if (NSIsEmptyRect(visible))
    {
      return;
    }
  origin = frame.origin;
  if (NSMaxX(frame) > NSMaxX(visible))
    {
      origin.x = pointer.x - NSWidth(frame);
    }
  if (NSMinY(frame) < NSMinY(visible))
    {
      origin.y = flipY;
    }
  origin.x = MAX(NSMinX(visible), MIN(origin.x, NSMaxX(visible) - NSWidth(frame)));
  origin.y = MAX(NSMinY(visible), MIN(origin.y, NSMaxY(visible) - NSHeight(frame)));
  if (NSEqualPoints(origin, frame.origin) == NO)
    {
      [window setFrameOrigin: origin];
    }
}

BOOL
WinUIThemeWindowIsAlert(NSWindow *window)
{
  return WinUIThemeWindowIsDialog(window);
}

/* A dialog: an alert, as WinUI's ContentDialog fades in. */
static BOOL
WinUIThemeWindowIsDialog(NSWindow *window)
{
  static Class alertPanelClass = Nil;

  if (alertPanelClass == Nil)
    {
      alertPanelClass = NSClassFromString(@"GSAlertPanel");
    }
  return alertPanelClass != Nil && [window isKindOfClass: alertPanelClass];
}


/* A menu panel (NSMenuPanel). */
static BOOL
WinUIThemeWindowIsMenuPanel(NSWindow *window)
{
  static Class menuPanelClass = Nil;

  if (menuPanelClass == Nil)
    {
      menuPanelClass = NSClassFromString(@"NSMenuPanel");
    }
  return menuPanelClass != Nil && [window isKindOfClass: menuPanelClass];
}

/* When a menu last closed. Moving from one open menu to the next (File to
   Edit along a bar, or between submenus), Windows swaps them at once: only
   a menu opening from nothing fades and slides in. Fading each one in left
   the space empty for the first frames, 30-60 ms on a slow display
   (workforce-winqa, 2026-12-04). */
static NSTimeInterval WinUIThemeLastMenuClosed = 0.0;
static const NSTimeInterval WinUIThemeMenuSwapWindow = 0.25;

/* While menus swap (WinUIThemeBeginMenuSwap): the menu windows closed,
   still on the screen, under the new one, until it is there too. Hidden
   first, the old submenu left the space empty while the next one drew (a
   frame with no submenu on most moves between File, Edit and View); and
   a click on an open submenu's item, which closes and reopens it, showed
   it blank for a frame (workforce-winqa, 2026-12-07). Hidden as the swap
   ended, it still left the desktop empty for a frame: the desktop shows a
   window 50-80 ms after it is shown, on CI's VM, and hides one sooner
   (QuirkProbe menu-swap-stays-drawn). So the old one goes a little later,
   or as soon as any menu closes otherwise. */
static NSUInteger WinUIThemeMenuSwapDepth = 0;
static NSUInteger WinUIThemeMenuHidingDepth = 0;
static NSMutableArray *WinUIThemeMenuSwapClosed = nil;
static const NSTimeInterval WinUIThemeMenuSwapLinger = 0.15;

static void
WinUIThemeHideClosedMenus(void)
{
  NSArray *closed = WinUIThemeMenuSwapClosed;
  NSEnumerator *enumerator = nil;
  NSWindow *window = nil;

  if (closed == nil || WinUIThemeMenuSwapDepth > 0)
    {
      return;
    }
  WinUIThemeMenuSwapClosed = nil;
  enumerator = [closed objectEnumerator];
  while ((window = [enumerator nextObject]) != nil)
    {
      [window orderOut: nil];
    }
  RELEASE(closed);
}

@interface WinUIThemeMenuSwapHider : NSObject
+ (void) hideClosedMenus: (id)unused;
@end

@implementation WinUIThemeMenuSwapHider
+ (void) hideClosedMenus: (id)unused
{
  WinUIThemeHideClosedMenus();
}
@end

BOOL
WinUIThemeMenuWindowIsHiding(void)
{
  return WinUIThemeMenuHidingDepth > 0;
}

void
WinUIThemeBeginMenuSwap(void)
{
  WinUIThemeMenuSwapDepth++;
}

void
WinUIThemeEndMenuSwap(void)
{
  Class hider = [WinUIThemeMenuSwapHider class];

  if (WinUIThemeMenuSwapDepth == 0 || --WinUIThemeMenuSwapDepth > 0
      || [WinUIThemeMenuSwapClosed count] == 0)
    {
      return;
    }
  [NSObject cancelPreviousPerformRequestsWithTarget: hider
                                           selector: @selector(hideClosedMenus:)
                                             object: nil];
  [hider performSelector: @selector(hideClosedMenus:)
              withObject: nil
              afterDelay: WinUIThemeMenuSwapLinger
                 inModes: [NSArray arrayWithObjects: NSDefaultRunLoopMode,
                                   NSEventTrackingRunLoopMode, NSModalPanelRunLoopMode, nil]];
}

/* The windows of a shown menu's submenus, made ahead (deferred, they'd be
   made as each opens): moving from one to the next (File to Edit) then
   shows a window that exists, not one Windows makes mid-swap, which on a
   slow display left no menu at all for 2 frames (workforce-winqa
   2026-12-04). */
@interface WinUIThemeMenuWindowMaker : NSObject
+ (void) makeSubmenuWindowsOf: (NSWindow *)window;
@end

@implementation WinUIThemeMenuWindowMaker
/* The menu view in a menu's window: libs-gui adds it to the content view. */
+ (NSMenuView *) menuViewIn: (NSView *)view
{
  NSEnumerator *enumerator = nil;
  NSView *subview = nil;

  if ([view isKindOfClass: [NSMenuView class]])
    {
      return (NSMenuView *)view;
    }
  enumerator = [[view subviews] objectEnumerator];
  while ((subview = [enumerator nextObject]) != nil)
    {
      NSMenuView *found = [self menuViewIn: subview];

      if (found != nil)
        {
          return found;
        }
    }
  return nil;
}

+ (void) makeSubmenuWindowsOf: (NSWindow *)window
{
  NSMenuView *view = [self menuViewIn: [window contentView]];
  NSMenu *menu = nil;
  NSEnumerator *enumerator = nil;
  NSMenuItem *item = nil;

  if ([window isVisible] == NO || view == nil)
    {
      return;
    }
  menu = [view menu];
  enumerator = [[menu itemArray] objectEnumerator];
  while ((item = [enumerator nextObject]) != nil)
    {
      NSWindow *submenuWindow = nil;

      if ([item hasSubmenu] == NO)
        {
          continue;
        }
      submenuWindow = [(NSView *)[[item submenu] menuRepresentation] window];
      if (submenuWindow != nil && [submenuWindow windowNumber] == 0
          && [submenuWindow respondsToSelector: @selector(_initBackendWindow)])
        {
          [submenuWindow performSelector: @selector(_initBackendWindow)];
        }
    }
}
@end

@implementation WinUITheme (Motion)

typedef void (*OrderWindowIMP)(id, SEL, NSWindowOrderingMode, NSInteger);

/* Panels as they're shown: menus, tool tips, flyouts and alerts open as
   WinUI's do, and menus, tool tips and alerts get the owner and window
   styles Windows' own have (#30). */
- (void) _overrideNSPanelMethod_orderWindow: (NSWindowOrderingMode)place
                                 relativeTo: (NSInteger)otherWin
{
  OrderWindowIMP originalIMP = (OrderWindowIMP)WinUIThemeOriginalMethod(_cmd, self, [NSPanel class]);
  NSWindow *window = (NSWindow *)self;
  BOOL themed = (place != NSWindowOut && [[GSTheme theme] isKindOfClass: [WinUITheme class]]);
  BOOL popup = themed && WinUIThemeWindowFadesInWhenShown(window) && WinUIThemeWindowIsFlyout(window) == NO
    && WinUIThemeWindowIsComboListPanel(window) == NO;
  BOOL dialog = themed && WinUIThemeWindowIsDialog(window);
  BOOL shown = NO;
  BOOL hold = NO;
  BOOL cloaked = NO;
  CGFloat dropDown = -1.0;

  if (place == NSWindowOut && [window isVisible] && WinUIThemeWindowIsMenuPanel(window))
    {
      WinUIThemeLastMenuClosed = WinUIThemeMotionNow();
      if (WinUIThemeMenuSwapDepth > 0)
        {
          if (WinUIThemeMenuSwapClosed == nil)
            {
              WinUIThemeMenuSwapClosed = [[NSMutableArray alloc] init];
            }
          if ([WinUIThemeMenuSwapClosed indexOfObjectIdenticalTo: window] == NSNotFound)
            {
              [WinUIThemeMenuSwapClosed addObject: window];
            }
          return;
        }
      /* A menu closing otherwise (the menus closing, a move onto an item
         with no submenu): the ones left from a swap go now too. */
      if (WinUIThemeMenuSwapClosed != nil)
        {
          [WinUIThemeMenuSwapClosed removeObjectIdenticalTo: window];
          WinUIThemeHideClosedMenus();
        }
    }
  if (place != NSWindowOut && WinUIThemeMenuSwapClosed != nil)
    {
      /* Opened again in the swap: it stays. */
      [WinUIThemeMenuSwapClosed removeObjectIdenticalTo: window];
    }
  if (place != NSWindowOut && [window isVisible] == NO
      && [[GSTheme theme] isKindOfClass: [WinUITheme class]])
    {
      BOOL swap = WinUIThemeWindowIsMenuPanel(window)
        && WinUIThemeMotionNow() - WinUIThemeLastMenuClosed < WinUIThemeMenuSwapWindow;

      shown = (popup || dialog);

      /* A deferred window (each "..." menu is a new one) gets its handle
         only as libs-gui orders it in, and the alpha the fade starts at
         isn't passed on then: it showed opaque for a frame, before it had
         drawn, and then faded in (the "rectangle" before the "..." menu,
         Dan, 2026-12-04). Made now, it starts hidden and drawn, and is a
         popup before it shows. */
      if ((popup || dialog) && [window windowNumber] == 0
          && [window respondsToSelector: @selector(_initBackendWindow)])
        {
          [window performSelector: @selector(_initBackendWindow)];
          [window display];
        }
      /* Before the slide, which comes from the side it opens on. */
      WinUIThemeFlipContextMenu(window);
      dropDown = WinUIThemePlaceDropDownList(window);
      if (swap)
        {
          hold = popup && WinUIThemeWindowIsFadingIn(window) == NO;
        }
      else if (WinUIThemeWindowFadesInWhenShown(window))
        {
          NSSize slide = WinUIThemeWindowSlideOffset(window);
          /* A submenu comes from its menu's side and keeps the fade. */
          BOOL drops = dropDown < 0.0 && WinUIThemeWindowIsMenuPanel(window) && slide.height != 0.0;
          WinUIThemeWindowFade *fade = nil;

          if (dropDown >= 0.0)
            {
              fade = WinUIThemeOpenWindow(window, WinUIThemeDropDownOpenDuration, NSZeroSize);
            }
          else if (drops)
            {
              fade = WinUIThemeOpenWindow(window, WinUIThemeMenuOpenDuration, NSZeroSize);
              [fade dropContentFrom: (slide.height > 0.0 ? 1.0 : -1.0)
                * ceil(NSHeight([window frame]) * WinUIThemeMenuClosedRatio)];
            }
          else
            {
              fade = WinUIThemeOpenWindow(window, WinUIThemeOpenFadeDuration, slide);
            }

          /* Animations off: no fade to hide the first frame. */
          if (fade == nil)
            {
              hold = popup && WinUIThemeWindowIsFadingIn(window) == NO;
            }
          else if (dropDown >= 0.0)
            {
              [fade revealFrom: dropDown];
            }
        }
      else if (WinUIThemeWindowIsDialog(window))
        {
          [WinUIThemeOpenWindow(window, WinUIThemeDialogOpenDuration, NSZeroSize)
            scaleContentFrom: WinUIThemeDialogOpenScale];
        }
    }
  /* Before it shows, so it's never activated; and after, for a deferred
     window, which has no handle until it's first shown. */
  if (popup)
    {
      WinUIThemeWindowIntegrationMakePopup(window);
    }
  else if (dialog)
    {
      WinUIThemeWindowIntegrationOwnDialog(window);
    }
  /* Held out of sight until it has drawn on the screen: cloaked, so the
     desktop shows nothing of it. Transparent instead (where it can't be
     cloaked), it still showed for a frame as a faint blank panel, in a
     move between submenus (QuirkProbe menu-swap-stays-drawn). */
  if (hold && [window windowNumber] != 0)
    {
      cloaked = WinUIThemeWindowIntegrationCloak(window, YES);
      [window setAlphaValue: cloaked ? 1.0 : 0.0];
    }
  if (originalIMP != NULL && place == NSWindowOut && WinUIThemeWindowIsMenuPanel(window))
    {
      WinUIThemeMenuHidingDepth++;
      NS_DURING
        {
          originalIMP(self, _cmd, place, otherWin);
        }
      NS_HANDLER
        {
          WinUIThemeMenuHidingDepth--;
          [localException raise];
        }
      NS_ENDHANDLER
      WinUIThemeMenuHidingDepth--;
    }
  else if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, place, otherWin);
    }
  if (place == NSWindowOut && WinUIThemeWindowFadesInWhenShown(window)
      && [[GSTheme theme] isKindOfClass: [WinUITheme class]])
    {
      WinUIThemeWindowIntegrationDisownPopup(window);
    }
  if (popup)
    {
      WinUIThemeWindowIntegrationMakePopup(window);
    }
  else if (dialog)
    {
      WinUIThemeWindowIntegrationOwnDialog(window);
    }
  /* What libs-gui drew before showing went to a hidden window, and
     libs-back's WM_PAINT only marks it for the next pass of the run loop:
     the window showed blank, in the menu's colour, for a frame
     (workforce-winqa 2026-12-04). Drawn again now it's on the screen. */
  if (shown && [window isVisible])
    {
      [window display];
      [window flushWindow];
    }
  if (dialog && [window isVisible])
    {
      WinUIThemeFocusAlert(window);
    }
  if (cloaked)
    {
      WinUIThemeWindowIntegrationCloak(window, NO);
    }
  else if (hold)
    {
      [window setAlphaValue: 1.0];
    }
  /* Once it's on the screen, drawn: the time it takes to make its
     submenus' windows comes after the menu shows, not in a swap. */
  if (shown && popup && WinUIThemeWindowIsMenuPanel(window))
    {
      [WinUIThemeMenuWindowMaker makeSubmenuWindowsOf: window];
    }
}

typedef void (*SetMaxSizeIMP)(id, SEL, NSSize);

/* libs-back's setmaxsize toggles a window's maximize box (#67). */
- (void) _overrideNSWindowMethod_setMaxSize: (NSSize)size
{
  SetMaxSizeIMP originalIMP = (SetMaxSizeIMP)WinUIThemeOriginalMethod(_cmd, self, [NSWindow class]);

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, size);
    }
  if ([[GSTheme theme] isKindOfClass: [WinUITheme class]])
    {
      WinUIThemeWindowIntegrationFixCaptionBoxes((NSWindow *)self);
    }
}

@end

#ifdef _WIN32
/* libs-back's Windows server (0.33, and the carried 0.32): the monitor an
   NSScreen stands for. */
@interface NSObject (WinUIThemeMonitors)
- (HMONITOR) monitorHandleForScreen: (int)screen;
@end
#endif

typedef NSRect (*WinUIThemeVisibleFrameIMP)(id, SEL);

@implementation WinUITheme (WorkArea)

/* The screen less the taskbar and any docked app bar, as Windows'
   work area: libs-gui takes off only a Mac-style menu bar, so menus,
   submenus and tool tips kept inside -visibleFrame ran under the
   taskbar (aimanager-next-windows #9161802). */
- (NSRect) _overrideNSScreenMethod_visibleFrame
{
  WinUIThemeVisibleFrameIMP originalIMP
    = (WinUIThemeVisibleFrameIMP)WinUIThemeOriginalMethod(_cmd, self, [NSScreen class]);
  NSScreen *screen = (NSScreen *)self;
  NSRect visible = (originalIMP != NULL) ? originalIMP(self, _cmd) : [screen frame];
#ifdef _WIN32
  id server = GSCurrentServer();
  NSRect frame = [screen frame];
  HMONITOR monitor = NULL;
  MONITORINFO info;
  LONG width, height;
  CGFloat scaleX, scaleY;
  NSRect work;

  if ([server respondsToSelector: @selector(monitorHandleForScreen:)])
    {
      monitor = [server monitorHandleForScreen: [screen screenNumber]];
    }
  memset(&info, 0, sizeof(info));
  info.cbSize = sizeof(info);
  if (monitor == NULL || GetMonitorInfoW(monitor, &info) == FALSE)
    {
      return visible;
    }
  width = info.rcMonitor.right - info.rcMonitor.left;
  height = info.rcMonitor.bottom - info.rcMonitor.top;
  if (width <= 0 || height <= 0 || NSIsEmptyRect(frame))
    {
      return visible;
    }
  /* The screen's frame is in points, the monitor's rectangles in pixels,
     top down. */
  scaleX = NSWidth(frame) / width;
  scaleY = NSHeight(frame) / height;
  work = NSMakeRect(NSMinX(frame) + (info.rcWork.left - info.rcMonitor.left) * scaleX,
                    NSMinY(frame) + (info.rcMonitor.bottom - info.rcWork.bottom) * scaleY,
                    (info.rcWork.right - info.rcWork.left) * scaleX,
                    (info.rcWork.bottom - info.rcWork.top) * scaleY);
  work = NSIntersectionRect(visible, work);
  if (NSIsEmptyRect(work) == NO)
    {
      return work;
    }
#endif
  return visible;
}

@end
