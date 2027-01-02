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

#import "../Settings/WinUIThemeMetrics.h"
#import "../Settings/WinUIThemeSettings.h"

#import <objc/runtime.h>

@interface NSCell (WinUIThemeTextDrawingPrivate)
- (NSDictionary *) _nonAutoreleasedTypingAttributes;
- (BOOL) _shouldShortenStringForRect: (NSRect)titleRect
                                size: (NSSize)titleSize
                              length: (NSUInteger)length;
- (void) _drawAttributedText: (NSAttributedString *)attrstring
                     inFrame: (NSRect)cellFrame;
- (void) _drawText: (NSString *)aString
           inFrame: (NSRect)cellFrame;
@end

/* A mutable copy of a cell's typing attributes, which the caller releases.
   libs-gui's -_nonAutoreleasedTypingAttributes returns a retained
   dictionary, so it's released here. */
static NSMutableDictionary *
WinUIThemeMutableTypingAttributes(NSCell *cell)
{
  NSDictionary *typing = [cell _nonAutoreleasedTypingAttributes];
  NSMutableDictionary *attributes = [typing mutableCopy];

  RELEASE(typing);
  return attributes;
}

static inline WinUITheme *
WinUIThemeActiveTheme(void)
{
  GSTheme *theme = [GSTheme theme];

  if ([theme isKindOfClass: [WinUITheme class]] == NO)
    {
      return nil;
    }

  return (WinUITheme *)theme;
}

/* A bezelled or bordered field with libs-gui's default background: the
   TextBox chrome fills it. */
static BOOL
WinUIThemeTextFieldUsesChromeFill(NSTextFieldCell *cell)
{
  NSColor *background = [cell backgroundColor];

  return ([cell isBezeled] || [cell isBordered])
    && [cell isKindOfClass: [NSTableHeaderCell class]] == NO
    && (background == nil || [background isEqual: [NSColor textBackgroundColor]]);
}

/* WinUI's Button and AccentButton (#38): ControlFillColorDefault, with
   Secondary under the pointer and Tertiary pressed; the elevation border,
   ControlStrokeColorDefault with a darker ControlStrokeColorSecondary along
   the bottom; 4pt corners (#35); no gloss (#10). An accent button fills
   with the accent, at 90% under the pointer and 80% pressed. Fluent's
   colours are white or black at an opacity over the layer; these blend
   them over the surface the button sits on: the window, or a card behind
   it (WinUIThemeSurfaceColorBehindView). The border lies over that, not
   the fill (BackgroundSizing InnerBorderEdge), and in dark mode its
   lighter Secondary is the top. Pop-ups and combo boxes (#40) use it
   too. `hover` runs from 0 to 1 as the pointer-over state fades in
   (WinUIThemeHoverAmount, #105), and the pressed fill fades in and out
   as well (WinUIThemePressAmount). Returns the title colour. */
NSColor *
WinUIThemeDrawButtonChrome(WinUITheme *theme, NSRect frame, NSView *view, BOOL enabled,
                           BOOL defaultButton, BOOL pressed, CGFloat hover)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  BOOL highContrast = [[theme settings] highContrastEnabled];
  NSColor *accent = WinUIThemeColorFromTheme(theme, @"accentColor", [NSColor selectedControlColor]);
  NSColor *window = WinUIThemeColorFromTheme(theme, @"windowBackgroundColor",
                                             [NSColor windowBackgroundColor]);
  NSColor *surface = (view != nil && highContrast == NO)
    ? WinUIThemeSurfaceColorBehindView(theme, view) : window;
  NSColor *text = WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor]);
  NSColor *fillColor = nil;
  NSColor *strokeColor = nil;
  NSColor *bottomStrokeColor = nil;
  NSColor *titleColor = nil;
  NSRect drawRect = NSInsetRect(NSIntegralRect(frame), 0.5, 0.5);
  NSBezierPath *buttonPath = nil;
  CGFloat press = (view != nil) ? WinUIThemePressAmount(view, enabled && pressed)
                                : ((enabled && pressed) ? 1.0 : 0.0);

  /* A combo box's fills change at once, as WinUI's do. */
  if ([view isKindOfClass: [NSPopUpButton class]] || [view isKindOfClass: [NSComboBox class]])
    {
      hover = (enabled && WinUIThemeViewIsHovered(view)) ? 1.0 : 0.0;
      press = (enabled && pressed) ? 1.0 : 0.0;
    }

  /* High contrast (#45): ButtonFace with ButtonText at rest, the
     highlight when default, hovered or pressed, GrayText disabled. */
  if (highContrast)
    {
      BOOL highlighted = enabled && (defaultButton || pressed || hover >= 0.5);

      fillColor = highlighted ? accent
        : WinUIThemeColorFromTheme(theme, @"controlColor", window);
      strokeColor = enabled ? WinUIThemeColorFromTheme(theme, @"buttonTextColor", text)
        : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);
      bottomStrokeColor = strokeColor;
      titleColor = highlighted
        ? WinUIThemeColorFromTheme(theme, @"accentTextColor", [NSColor selectedControlTextColor])
        : strokeColor;
    }
  else if (defaultButton && enabled == NO)
    {
      /* AccentFillColorDisabled, with no border. */
      fillColor = WinUIThemeBlendColor(surface, dark ? [NSColor whiteColor] : [NSColor blackColor],
                                       dark ? 0.16 : 0.217);
      strokeColor = fillColor;
      bottomStrokeColor = fillColor;
      titleColor = WinUIThemeDisabledOnAccentTextColor(theme);
    }
  else if (defaultButton)
    {
      NSColor *onAccent = WinUIThemeColorFromTheme(theme, @"accentTextColor",
                                                   [NSColor selectedControlTextColor]);

      /* Accent fills change at once, where the plain button's fade. */
      BOOL over = (view != nil) ? WinUIThemeViewIsHovered(view) : (hover >= 0.5);

      press = pressed ? 1.0 : 0.0;
      fillColor = WinUIThemeBlendColor(surface, accent, pressed ? 0.80 : (over ? 0.90 : 1.0));
      /* ControlStrokeColorOnAccentDefault and ...Secondary. */
      strokeColor = WinUIThemeBlendColor(fillColor, [NSColor whiteColor], 0.08);
      bottomStrokeColor = WinUIThemeBlendColor(WinUIThemeBlendColor(fillColor, [NSColor blackColor],
                                                                    dark ? 0.14 : 0.40),
                                               strokeColor, press);
      /* TextOnAccentFillColorSecondary while pressed. */
      titleColor = pressed ? WinUIThemeBlendColor(fillColor, onAccent, dark ? 0.50 : 0.70) : onAccent;
    }
  else if (enabled == NO)
    {
      /* ControlFillColorDisabled and TextFillColorDisabled. */
      fillColor = WinUIThemeBlendColor(surface, [NSColor whiteColor], dark ? 0.04 : 0.30);
      strokeColor = WinUIThemeBlendColor(surface, dark ? [NSColor whiteColor] : [NSColor blackColor],
                                         dark ? 0.07 : 0.058);
      bottomStrokeColor = strokeColor;
      titleColor = WinUIThemeColorFromTheme(theme, @"disabledControlTextColor",
                                            [NSColor disabledControlTextColor]);
    }
  else
    {
      CGFloat rest = dark ? 0.06 : 0.70;
      CGFloat over = dark ? 0.08 : 0.50;
      CGFloat lifted = rest + (over - rest) * hover;
      CGFloat fill = lifted + ((dark ? 0.03 : 0.30) - lifted) * press;
      NSColor *ink = dark ? [NSColor whiteColor] : [NSColor blackColor];
      /* ControlStrokeColorDefault and ...Secondary; pressed, Default all
         round. */
      NSColor *strokeDefault = WinUIThemeBlendColor(surface, ink, dark ? 0.07 : 0.058);
      NSColor *strokeSecondary = WinUIThemeBlendColor(surface, ink, dark ? 0.094 : 0.16);

      fillColor = WinUIThemeBlendColor(surface, [NSColor whiteColor], fill);
      strokeColor = dark ? WinUIThemeBlendColor(strokeSecondary, strokeDefault, press) : strokeDefault;
      bottomStrokeColor = dark ? strokeDefault
        : WinUIThemeBlendColor(strokeSecondary, strokeDefault, press);
      /* TextFillColorSecondary while pressed. */
      titleColor = pressed ? WinUIThemeColorFromTheme(theme, @"secondaryLabelColor", text) : text;
    }

  buttonPath = WinUIThemeRoundedPath(drawRect, WinUIThemeControlCornerRadius(theme));
  [fillColor set];
  [buttonPath fill];
  [buttonPath setLineWidth: 1.0];
  [strokeColor set];
  [buttonPath stroke];

  /* The elevation border's darker bottom: its last 3px. */
  if (bottomStrokeColor != nil && [bottomStrokeColor isEqual: strokeColor] == NO)
    {
      NSGraphicsContext *context = [NSGraphicsContext currentContext];
      BOOL flipped = (view != nil && [view isFlipped]);
      NSRect bottom = NSMakeRect(NSMinX(drawRect) - 1.0,
                                 flipped ? NSMaxY(drawRect) - 2.5 : NSMinY(drawRect) - 1.0,
                                 NSWidth(drawRect) + 2.0, 3.5);

      [context saveGraphicsState];
      [[NSBezierPath bezierPathWithRect: bottom] addClip];
      [bottomStrokeColor set];
      [buttonPath stroke];
      [context restoreGraphicsState];
    }
  return titleColor;
}

static BOOL
WinUIThemeButtonImageLooksLikeSwitch(NSImage *image)
{
  NSString *name = [image name];

  return (image != nil
          && (image == [NSImage imageNamed: @"NSSwitch"]
          || image == [NSImage imageNamed: @"NSHighlightedSwitch"]
          || image == [NSImage imageNamed: @"GSSwitch"]
          || image == [NSImage imageNamed: @"GSSwitchSelected"]
          || (name != nil
              && [name rangeOfString: @"switch"
                              options: NSCaseInsensitiveSearch].location != NSNotFound)));
}

static BOOL
WinUIThemeButtonImageLooksLikeRadio(NSImage *image)
{
  NSString *name = [image name];

  return (image != nil
          && (image == [NSImage imageNamed: @"NSRadioButton"]
          || image == [NSImage imageNamed: @"NSHighlightedRadioButton"]
          || image == [NSImage imageNamed: @"GSRadio"]
          || image == [NSImage imageNamed: @"GSRadioSelected"]
          || (name != nil
              && [name rangeOfString: @"radio"
                              options: NSCaseInsensitiveSearch].location != NSNotFound)));
}

/* A checkbox or radio: its indicator 1pt in, then an 8pt gap before the
   title. -cellSize measures with these (#14). */
static const CGFloat WinUIThemeIndicatorLeading = 1.0;
static const CGFloat WinUIThemeIndicatorLabelGap = 8.0;

/* WinUI's 20px indicator, scaled with the desktop, or smaller in a frame
   too short for it. */
static CGFloat
WinUIThemeIndicatorSizeForHeight(WinUITheme *theme, CGFloat height)
{
  CGFloat full = round(20.0 * MAX(1.0, [[theme settings] desktopScaleFactor]));

  return MIN(full, MAX(12.0, floor(height - 2.0)));
}

/* How much narrower a cell's -drawingRectForBounds: is than its bounds. */
static CGFloat
WinUIThemeCellHorizontalMargins(NSCell *cell)
{
  NSRect bounds = NSMakeRect(0.0, 0.0, 1000.0, 1000.0);

  return NSWidth(bounds) - NSWidth([cell drawingRectForBounds: bounds]);
}

/* WinUI's CheckBox and RadioButton (#5): a 20px indicator (4pt corners on
   a box), scaled with the desktop. Fluent's colours are white or black at
   an opacity, blended over the window:
   - unchecked: ControlAltFillColorSecondary, Tertiary under the pointer,
     Quarternary pressed, inside a ControlStrongStrokeColorDefault border;
   - checked or mixed: the accent, at 90% under the pointer and 80%
     pressed, with a check or dash in TextOnAccentFillColorPrimary;
   - a checked radio: the accent ring around a centre dot of 12px, 14px
     under the pointer, 10px pressed;
   - disabled: ControlStrongStrokeColorDisabled outlines and
     AccentFillColorDisabled fills.
   High contrast: the highlight for checked, the text colour for borders. */
/* A radio's dot growing in as it's checked and shrinking away as it's
   unchecked (#105), over WinUI's ControlFastAnimationDuration. */
static char WinUIThemeRadioDotKey;

static void
WinUIThemeDrawCheckboxOrRadioIndicator(WinUITheme *theme,
                                       NSButtonCell *cell,
                                       NSRect indicatorFrame,
                                       NSView *controlView,
                                       BOOL radio)
{
  BOOL enabled = [cell isEnabled];
  BOOL pressed = enabled && [cell isHighlighted];
  CGFloat hover = 0.0;
  CGFloat press = pressed ? 1.0 : 0.0;
  CGFloat check = ([cell state] == NSOnState) ? 1.0 : 0.0;
  /* The radio's dot, as a share of the indicator: WinUI's is 12 of its
     20px, 14 under the pointer and 10 pressed. Pressing an unchecked one
     shows it too, growing from 4. */
  CGFloat dotRest = ([cell state] == NSOnState) ? 0.6 : 0.2;
  CGFloat dotShare = pressed ? 0.5 : dotRest;
  BOOL dotMoving = NO;
  BOOL dark = [[theme settings] prefersDarkAppearance];
  BOOL highContrast = [[theme settings] highContrastEnabled];
  NSInteger state = [cell state];
  BOOL on = (state == NSOnState || state == NSMixedState);
  CGFloat scale = MAX(1.0, [[theme settings] desktopScaleFactor]);
  CGFloat indicatorSize = WinUIThemeIndicatorSizeForHeight(theme, MIN(NSWidth(indicatorFrame),
                                                                      NSHeight(indicatorFrame)) + 2.0);
  NSRect indicatorRect = NSMakeRect(floor(NSMidX(indicatorFrame) - (indicatorSize / 2.0)),
                                    floor(NSMidY(indicatorFrame) - (indicatorSize / 2.0)),
                                    indicatorSize,
                                    indicatorSize);
  NSColor *window = WinUIThemeColorFromTheme(theme, @"windowBackgroundColor",
                                             [NSColor windowBackgroundColor]);
  /* Fluent's fills are washes over the layer below: the card the box
     sits on, or the window (#211). */
  NSColor *surface = (controlView != nil && highContrast == NO)
    ? WinUIThemeSurfaceColorBehindView(theme, controlView) : window;
  NSColor *ink = dark ? [NSColor whiteColor] : [NSColor blackColor];
  NSColor *accent = WinUIThemeColorFromTheme(theme, @"accentColor", [NSColor selectedControlColor]);
  NSColor *onAccent = WinUIThemeColorFromTheme(theme, @"accentTextColor",
                                               [NSColor selectedControlTextColor]);
  NSColor *fillColor = nil;
  NSColor *borderColor = nil;
  NSColor *markColor = nil;
  NSBezierPath *path = nil;

  if ([controlView isKindOfClass: [NSButton class]])
    {
      WinUIThemeTrackHover(controlView);
      /* The fills change at once, as WinUI's do here; the tick and the dot
         are what move. */
      hover = (enabled && WinUIThemeViewIsHovered(controlView)) ? 1.0 : 0.0;
      check = WinUIThemeCheckAmount(controlView, [cell state] == NSOnState);
      if (radio)
        {
          BOOL checked = ([cell state] == NSOnState);
          NSTimeInterval duration = 0.0;

          if (pressed)
            {
              duration = checked ? 0.25 : 0.167;
            }
          else if (checked && hover > 0.0)
            {
              dotShare = 0.7;
              duration = 0.25;
            }
          dotRest = dotShare;
          dotShare = WinUIThemeAnimatedValue(controlView, &WinUIThemeRadioDotKey, dotShare,
                                             duration, WinUIThemeCurveSettle);
          dotMoving = (fabs(dotShare - dotRest) > 0.005);
        }
    }

  if (highContrast)
    {
      NSColor *text = WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor]);
      NSColor *disabled = WinUIThemeColorFromTheme(theme, @"disabledControlTextColor",
                                                   [NSColor disabledControlTextColor]);

      fillColor = (on && enabled) ? accent : window;
      borderColor = enabled ? (on ? accent : text) : disabled;
      markColor = enabled ? onAccent : disabled;
    }
  else if (on)
    {
      fillColor = enabled
        ? WinUIThemeBlendColor(surface, accent, (1.0 - 0.10 * hover) + (0.80 - (1.0 - 0.10 * hover)) * press)
        : WinUIThemeBlendColor(surface, ink, dark ? 0.16 : 0.22);
      borderColor = fillColor;
      markColor = enabled ? onAccent
        : (dark ? WinUIThemeBlendColor(fillColor, [NSColor whiteColor], 0.53) : [NSColor whiteColor]);
    }
  else
    {
      /* Dark's ControlAltFillColorSecondary is black at 10%. */
      NSColor *rest = dark ? WinUIThemeBlendColor(surface, [NSColor blackColor], 0.10)
                           : WinUIThemeBlendColor(surface, ink, 0.024);
      NSColor *over = WinUIThemeBlendColor(surface, ink, dark ? 0.04 : 0.06);

      fillColor = WinUIThemeBlendColor(WinUIThemeBlendColor(rest, over, hover),
                                       WinUIThemeBlendColor(surface, ink, dark ? 0.07 : 0.09), press);
      /* Pressed, the outline is ControlStrongStrokeColorDisabled too, and
         the dot a press shows is the checked one's colour. */
      borderColor = (enabled && pressed == NO)
        ? WinUIThemeBlendColor(surface, ink, dark ? 0.54 : 0.45)
        : WinUIThemeBlendColor(surface, ink, dark ? 0.16 : 0.22);
      markColor = onAccent;
      if (enabled == NO)
        {
          fillColor = surface;
        }
    }

  path = radio
    ? [NSBezierPath bezierPathWithOvalInRect: NSInsetRect(indicatorRect, 0.5, 0.5)]
    : WinUIThemeRoundedPath(NSInsetRect(indicatorRect, 0.5, 0.5), round(4.0 * scale));
  [fillColor set];
  [path fill];
  [borderColor set];
  [path setLineWidth: 1.0];
  [path stroke];

  if (radio && (state == NSOnState || (pressed && state == NSOffState)))
    {
      /* A share of the indicator, so the accent ring stays at compact
         metrics' smaller size (#81). A whole size at rest, whatever the
         indicator's; anything between on the way. */
      CGFloat dot = indicatorSize * dotShare;

      if (dotMoving == NO)
        {
          dot = round(dot);
        }
      if (dot >= 1.0)
        {
          WinUIThemeDrawRadioDot(WinUIThemeCenteredRect(indicatorRect, dot, dot),
                                 (highContrast && state == NSOffState) ? borderColor : markColor);
        }
    }
  else if (radio == NO && state == NSOnState)
    {
      WinUIThemeDrawCheckmarkDrawnIn(indicatorRect, markColor, check);
    }
  else if (radio == NO && state == NSMixedState)
    {
      NSRect dashRect = WinUIThemeCenteredRect(indicatorRect, round(8.0 * scale), MAX(1.5, round(1.5 * scale)));

      [markColor set];
      NSRectFill(NSIntegralRect(dashRect));
    }
}

/* Where a check box or radio draws its indicator and its title: the 20px
   indicator 1pt in, centred on the frame, and the title WinUI's 8px after
   it. The box goes after the title (NSImageRight), as Gorm's inspectors
   lay out their switches in a column (#80): the title first, in the
   cell's alignment, then the gap and the box at the trailing edge. */
static NSRect
WinUIThemeIndicatorTitleRect(WinUITheme *theme,
                             NSButtonCell *cell,
                             NSRect cellFrame,
                             NSRect *indicatorRectOut)
{
  NSRect contentRect = [cell drawingRectForBounds: cellFrame];
  CGFloat indicatorSize = WinUIThemeIndicatorSizeForHeight(theme, contentRect.size.height);
  BOOL trailing = ([cell imagePosition] == NSImageRight);
  NSRect indicatorRect = NSMakeRect(trailing ? NSMaxX(contentRect) - WinUIThemeIndicatorLeading - indicatorSize
                                             : contentRect.origin.x + WinUIThemeIndicatorLeading,
                                    floor(NSMidY(contentRect) - (indicatorSize / 2.0)),
                                    indicatorSize,
                                    indicatorSize);
  NSRect titleRect = contentRect;

  if (trailing)
    {
      titleRect.size.width = MAX(0.0, NSMinX(indicatorRect) - WinUIThemeIndicatorLabelGap - NSMinX(contentRect));
    }
  else
    {
      titleRect.origin.x = NSMaxX(indicatorRect) + WinUIThemeIndicatorLabelGap;
      titleRect.size.width = MAX(0.0, NSMaxX(contentRect) - titleRect.origin.x);
    }
  if (indicatorRectOut != NULL)
    {
      *indicatorRectOut = indicatorRect;
    }
  return titleRect;
}

static BOOL
WinUIThemeDrawCheckboxOrRadioCell(NSButtonCell *cell,
                                  NSRect cellFrame,
                                  NSView *controlView)
{
  WinUITheme *theme = WinUIThemeActiveTheme();
  BOOL checkbox = WinUIThemeButtonCellIsCheckbox(cell);
  BOOL radio = WinUIThemeButtonCellIsRadio(cell);

  if (theme == nil || (checkbox == NO && radio == NO))
    {
      return NO;
    }

  {
    BOOL enabled = [cell isEnabled];
    NSRect indicatorRect = NSZeroRect;
    NSRect titleRect = WinUIThemeIndicatorTitleRect(theme, cell, cellFrame, &indicatorRect);

    WinUIThemeDrawCheckboxOrRadioIndicator(theme, cell, indicatorRect, controlView, radio);

    WinUIThemeDrawIndicatorLabel(cell, titleRect, controlView, enabled);
  }

  return YES;
}

static void
WinUIThemeUpdateSegmentFrame(NSSegmentedCell *cell,
                             NSInteger segmentIndex,
                             NSRect frame)
{
  NSArray *items = nil;
  id item = nil;

  if (cell == nil)
    {
      return;
    }

  @try
    {
      items = [cell valueForKey: @"_items"];
    }
  @catch (id exception)
    {
      items = nil;
    }

  if ([items respondsToSelector: @selector(objectAtIndex:)] == NO
      || segmentIndex < 0
      || segmentIndex >= (NSInteger)[items count])
    {
      return;
    }

  item = [items objectAtIndex: segmentIndex];
  if ([item respondsToSelector: @selector(setFrame:)])
    {
      [item setFrame: frame];
    }
}

static NSDictionary *
WinUIThemeSegmentedLabelAttributes(NSSegmentedCell *cell,
                                   WinUITheme *theme,
                                   BOOL selected,
                                   BOOL enabled)
{
  NSMutableDictionary *attributes = nil;
  NSFont *font = nil;
  NSColor *color = nil;
  NSMutableParagraphStyle *paragraphStyle = nil;

  if (cell == nil || theme == nil)
    {
      return nil;
    }

  attributes = WinUIThemeMutableTypingAttributes(cell);
  /* Regular in every state, as WinUI's segments: a semibold selection
     would change the label's width. */
  font = WinUIThemePreferredControlFont(theme,
                                        [attributes objectForKey: NSFontAttributeName],
                                        NO);
  if (font != nil)
    {
      [attributes setObject: font forKey: NSFontAttributeName];
    }

  /* Every segment's label in the primary text colour, as the Toolkit's
     Segmented draws them (TextFillColorPrimary) and as the segments'
     template icons are; the selection is the raised item and its pill.
     Unselected labels were the secondary colour. In high contrast the
     selected segment is the highlight: its text colour. Disabled, the
     disabled text colour, as the segment's icon is. */
  color = (enabled == NO)
    ? WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor])
    : WinUIThemeColorFromTheme(theme,
                               (selected && [[theme settings] highContrastEnabled])
                                 ? @"accentTextColor" : @"labelColor",
                               [NSColor controlTextColor]);
  if (color != nil)
    {
      [attributes setObject: color forKey: NSForegroundColorAttributeName];
    }

  paragraphStyle = [[[NSMutableParagraphStyle alloc] init] autorelease];
  [paragraphStyle setAlignment: WinUIThemeCenterTextAlignment()];
  [paragraphStyle setLineBreakMode: NSLineBreakByTruncatingTail];
  [attributes setObject: paragraphStyle forKey: NSParagraphStyleAttributeName];

  return attributes;
}

static void
WinUIThemeDrawSegmentedLabel(NSSegmentedCell *cell,
                             WinUITheme *theme,
                             NSString *label,
                             NSRect frame,
                             BOOL selected,
                             BOOL enabled,
                             BOOL roundedLeft,
                             BOOL roundedRight)
{
  NSDictionary *attributes = nil;
  NSSize titleSize = NSZeroSize;
  NSRect textFrame = frame;
  CGFloat leftInset = 6.0;
  CGFloat rightInset = 6.0;
  NSAttributedString *attrstring = nil;

  if (cell == nil || theme == nil || [label length] == 0)
    {
      return;
    }

  attributes = WinUIThemeSegmentedLabelAttributes(cell, theme, selected, enabled);
  titleSize = [label sizeWithAttributes: attributes];

  /* In a segment the app fixed the width of, a label that Windows' text
     size made too wide: its padding gives way to 2pt, then its size
     (#230). */
  {
    CGFloat ends = (roundedLeft ? 3.0 : 1.0) + (roundedRight ? 3.0 : 1.0);
    NSFont *font = [attributes objectForKey: NSFontAttributeName];
    NSFont *fitted = WinUIThemeFontForRoom(theme, font, label,
                                           NSWidth(frame) - ends - 4.0);

    if (fitted != font)
      {
        NSMutableDictionary *smaller = [attributes mutableCopy];

        [smaller setObject: fitted forKey: NSFontAttributeName];
        RELEASE(attributes);
        attributes = smaller;
        titleSize = [label sizeWithAttributes: attributes];
      }
    if (ceil(titleSize.width) > NSWidth(frame) - ends - leftInset - rightInset)
      {
        leftInset = rightInset = MAX(2.0, floor((NSWidth(frame) - ends - ceil(titleSize.width)) / 2.0));
      }
  }

  if ([cell _shouldShortenStringForRect: frame
                                   size: titleSize
                                 length: [label length]])
    {
      NSAttributedString *attrstring = AUTORELEASE([[NSAttributedString alloc]
        initWithString: label
            attributes: attributes]);

      [cell _drawAttributedText: attrstring inFrame: frame];
      RELEASE(attributes);
      return;
    }

  /* Centred on the segment's item, as the selected item's pill is
     (drawSegmentedControlSegment:): the item is 3pt inside a rounded end
     and 1pt inside a joint. The label and the pill shared no centre in
     an end segment before, the label nudged 3-4pt towards the middle. */
  leftInset += roundedLeft ? 3.0 : 1.0;
  rightInset += roundedRight ? 3.0 : 1.0;

  attrstring = AUTORELEASE([[NSAttributedString alloc] initWithString: label
                                                           attributes: attributes]);
  textFrame.origin.x += leftInset;
  textFrame.size.width = MAX(0.0, textFrame.size.width - (leftInset + rightInset));
  /* 2pt above the middle, clear of the selected segment's pill. */
  textFrame.origin.y = floor(NSMidY(frame) - (titleSize.height / 2.0))
    + ([[cell controlView] isFlipped] ? -2.0 : 2.0);
  textFrame.size.height = ceil(titleSize.height);
  [cell _drawAttributedText: attrstring inFrame: textFrame];
  RELEASE(attributes);
}

/* Whether `view` is a toolbar item's view (GSToolbarView holds it). */
static BOOL
WinUIThemeViewIsInToolbar(NSView *view)
{
  static Class toolbarViewClass = Nil;

  if (toolbarViewClass == Nil)
    {
      toolbarViewClass = NSClassFromString(@"GSToolbarView");
    }
  for (; view != nil && toolbarViewClass != Nil; view = [view superview])
    {
      if ([view isKindOfClass: toolbarViewClass])
        {
          return YES;
        }
    }
  return NO;
}

/* A template image is drawn in `color`, or nil for the segment's own. */
static void
WinUIThemeDrawSegmentedImage(NSImage *image,
                             NSRect frame,
                             NSView *view,
                             BOOL enabled,
                             NSColor *color)
{
  NSSize imageSize = NSZeroSize;
  CGFloat maxIconSize = 18.0;
  CGFloat scale = 1.0;
  NSRect destinationRect = NSZeroRect;
  CGFloat fraction = enabled ? 1.0 : 0.45;
  WinUITheme *theme = WinUIThemeActiveTheme();

  if (image == nil || NSIsEmptyRect(frame))
    {
      return;
    }
  /* Template images in the segment's text colour (#25). */
  if (theme != nil && WinUIThemeImageIsTemplate(image))
    {
      if (color == nil)
        {
          color = enabled
            ? WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor])
            : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);
        }
      image = WinUIThemeTintedImage(image, color);
      fraction = 1.0;
    }

  imageSize = [image size];
  if (imageSize.width <= 0.0 || imageSize.height <= 0.0)
    {
      return;
    }

  maxIconSize = MAX(10.0, MIN(22.0, MIN(frame.size.width - 8.0, frame.size.height - 6.0)));
  /* A compact (24pt) control's icons are 16pt, as a compact CommandBar's
     are, beside the toolbar's own in the menu bar's row. */
  if (frame.size.height <= 26.0)
    {
      maxIconSize = MIN(maxIconSize, 16.0);
    }
  /* In a toolbar, the toolbar's own 20pt icons beside it. */
  else if (WinUIThemeViewIsInToolbar(view))
    {
      maxIconSize = MIN(maxIconSize, 20.0);
    }
  scale = MIN(1.0, MIN(maxIconSize / imageSize.width, maxIconSize / imageSize.height));
  imageSize.width = floor(imageSize.width * scale);
  imageSize.height = floor(imageSize.height * scale);

  destinationRect = NSMakeRect(floor(NSMidX(frame) - (imageSize.width / 2.0)),
                               floor(NSMidY(frame) - (imageSize.height / 2.0)),
                               imageSize.width,
                               imageSize.height);

  if (view != nil)
    {
      destinationRect = [view centerScanRect: destinationRect];
    }

  [image drawInRect: destinationRect
           fromRect: NSZeroRect
          operation: NSCompositeSourceOver
           fraction: fraction];
}

/* The item a SelectorBar's press is on, while it's held. */
static char WinUIThemeSelectorBarPressedKey;
static char WinUIThemeSelectorBarSelectedKey;
static char WinUIThemeSelectorBarPillKey;

/* The label and icon of an item the pointer is over or pressing
   (SelectorBar.xaml's CombinedStates): TextFillColorSecondary, and
   TextFillColorTertiary while an unselected one is pressed; the grey text
   colour in high contrast. They change at once. nil at rest. */
static NSColor *
WinUIThemeSelectorBarStateColor(WinUITheme *theme, NSSegmentedCell *cell, NSInteger index,
                                NSRect bounds, NSView *view, BOOL selected)
{
  NSNumber *pressed = objc_getAssociatedObject(cell, &WinUIThemeSelectorBarPressedKey);
  NSInteger count = [cell segmentCount];
  NSMutableArray *rects = [NSMutableArray arrayWithCapacity: count];
  NSInteger over, i;

  for (i = 0; i < count; i++)
    {
      [rects addObject: [NSValue valueWithRect: WinUIThemeSelectorBarItemRect(cell, bounds, i)]];
    }
  over = WinUIThemeHoveredItem(view, rects);
  if (pressed != nil)
    {
      /* A held press is the only item's that shows. */
      over = [pressed integerValue];
    }
  if (over != index)
    {
      return nil;
    }
  if ([[theme settings] highContrastEnabled])
    {
      return WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);
    }
  if (pressed != nil && selected == NO)
    {
      BOOL dark = [[theme settings] prefersDarkAppearance];

      return WinUIThemeBlendColor(WinUIThemeSurfaceColorBehindView(theme, view),
                                  dark ? [NSColor whiteColor] : [NSColor blackColor],
                                  dark ? 0.544 : 0.446);
    }
  return WinUIThemeColorFromTheme(theme, @"secondaryLabelColor", [NSColor controlTextColor]);
}

/* How far the selected item's pill has grown, 0 to 1: over 167ms when the
   selection moves to it. The one it left goes at once, and the first
   selection drawn is there from the start. */
static CGFloat
WinUIThemeSelectorBarPillAmount(NSSegmentedCell *cell, NSInteger index, NSView *view)
{
  NSNumber *shown = nil;

  if (view == nil || [cell trackingMode] != NSSegmentSwitchTrackingSelectOne)
    {
      return 1.0;
    }
  shown = objc_getAssociatedObject(view, &WinUIThemeSelectorBarSelectedKey);
  if (shown == nil || [shown integerValue] != index)
    {
      objc_setAssociatedObject(view, &WinUIThemeSelectorBarSelectedKey,
                               [NSNumber numberWithInteger: index], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      if (shown != nil)
        {
          WinUIThemeAnimatedValue(view, &WinUIThemeSelectorBarPillKey, 0.0, 0.0, WinUIThemeCurveSettle);
        }
    }
  return WinUIThemeAnimatedValue(view, &WinUIThemeSelectorBarPillKey, 1.0, 0.167, WinUIThemeCurveSettle);
}

/* One item of a SelectorBar (SelectorBar_themeresources.xaml): no track
   and no fill, the label in TextFillColorPrimary whether selected or not
   (WinUIThemeSelectorBarStateColor under the pointer), and under the
   selected one a 16x3pt pill in the accent colour
   (AccentFillColorDisabled when disabled, the highlight in high contrast)
   along the item's foot. An item is 40pt tall with the label in its
   middle; in a taller control the items keep that, centred. */
static void
WinUIThemeDrawSelectorBarItem(WinUITheme *theme,
                              NSSegmentedCell *cell,
                              NSInteger index,
                              NSRect cellFrame,
                              NSView *view,
                              BOOL selected,
                              BOOL enabled)
{
  NSRect item = WinUIThemeSelectorBarItemRect(cell, cellFrame, index);
  NSString *label = [cell labelForSegment: index];
  NSImage *image = [cell imageForSegment: index];
  NSDictionary *attributes = WinUIThemeSegmentedLabelAttributes(cell, theme, NO, enabled);
  NSColor *stateColor = WinUIThemeSelectorBarStateColor(theme, cell, index, cellFrame, view, selected);
  NSSize text = ([label length] > 0) ? [label sizeWithAttributes: attributes] : NSZeroSize;
  /* As tall as -cellSize makes the control, so the pill is at its foot:
     at 150% a button's margins are larger than the label's 20pt here. */
  CGFloat natural = MAX(ceil(text.height) + 20.0,
                        WinUIThemeButtonHeightForFont(theme, [(NSCell *)cell font]) + 8.0);
  CGFloat iconWidth = (image != nil) ? MIN(16.0, [image size].width) : 0.0;
  CGFloat gap = (iconWidth > 0.0 && text.width > 0.0) ? 8.0 : 0.0;
  CGFloat content, x;

  if (enabled == NO)
    {
      stateColor = nil;
    }
  if (stateColor != nil)
    {
      NSMutableDictionary *coloured = [attributes mutableCopy];

      [coloured setObject: stateColor forKey: NSForegroundColorAttributeName];
      RELEASE(attributes);
      attributes = coloured;
    }
  WinUIThemeUpdateSegmentFrame(cell, index, item);
  if (NSHeight(item) > natural)
    {
      item.origin.y = floor(NSMidY(item) - natural / 2.0);
      item.size.height = natural;
    }
  content = MIN(iconWidth + gap + ceil(text.width), MAX(0.0, NSWidth(item) - 4.0));
  x = floor(NSMidX(item) - content / 2.0);

  if (iconWidth > 0.0)
    {
      WinUIThemeDrawSegmentedImage(image,
                                   NSMakeRect(x - 4.0, NSMinY(item), iconWidth + 8.0, NSHeight(item)),
                                   view, enabled, stateColor);
    }
  if (text.width > 0.0)
    {
      NSAttributedString *string = AUTORELEASE([[NSAttributedString alloc] initWithString: label
                                                                               attributes: attributes]);

      [cell _drawAttributedText: string
                        inFrame: NSMakeRect(x + iconWidth + gap,
                                            floor(NSMidY(item) - text.height / 2.0),
                                            MAX(0.0, content - iconWidth - gap),
                                            ceil(text.height))];
    }
  RELEASE(attributes);

  if (selected)
    {
      BOOL dark = [[theme settings] prefersDarkAppearance];
      BOOL highContrast = [[theme settings] highContrastEnabled];
      CGFloat grown = WinUIThemeSelectorBarPillAmount(cell, index, view);
      /* PillTransform: 4pt wide, scaled to four times that as it fades in. */
      CGFloat width = MIN(4.0 + 12.0 * grown, NSWidth(item));
      NSRect pill = NSMakeRect((grown < 1.0) ? floor(NSMidX(item) - 8.0) + (16.0 - width) / 2.0
                                             : floor(NSMidX(item) - width / 2.0),
                               [view isFlipped] ? NSMaxY(item) - 3.0 : NSMinY(item),
                               width, 3.0);
      NSColor *color = nil;

      if (highContrast)
        {
          color = enabled
            ? WinUIThemeColorFromTheme(theme, @"selectedControlColor", [NSColor selectedControlColor])
            : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);
        }
      else if (enabled)
        {
          color = WinUIThemeColorFromTheme(theme, @"accentColor", [NSColor selectedControlColor]);
        }
      else
        {
          color = WinUIThemeBlendColor(WinUIThemeSurfaceColorBehindView(theme, view),
                                       dark ? [NSColor whiteColor] : [NSColor blackColor],
                                       dark ? 0.158 : 0.217);
        }
      if (grown < 1.0)
        {
          color = [color colorWithAlphaComponent: [color alphaComponent] * grown];
        }
      [color set];
      [WinUIThemeRoundedPath(pill, 1.5) fill];
    }
}

/* A pop-up's title runs from 12pt in to 33pt short of its right side,
   clear of the chevron. -cellSize measures with these (#14). */
static const CGFloat WinUIThemePopupTitleLeading = 12.0;
#define WinUIThemePopupTitleTrailing (WinUIThemeComboBoxGlyphInset + 13.0)

static NSString *
WinUIThemePopupDisplayString(NSPopUpButtonCell *cell)
{
  NSString *title = nil;
  NSInteger selectedIndex = -1;
  id item = nil;

  if (cell == nil)
    {
      return @"";
    }

  /* A pull-down shows its title item (item 0, which libs-gui keeps as the
     cell's menu item) whatever was chosen from it, as libs-gui draws it.
     The item last chosen was shown in its place, cut off under the
     chevron: an icon-only "more" button read "Stop draw" after Draw
     (aimanager-next-windows, 2026-12-29). */
  if ([cell pullsDown])
    {
      item = [cell menuItem];
      if (item == nil && [cell numberOfItems] > 0)
        {
          item = [cell itemAtIndex: 0];
        }
      title = [item title];
      return (title != nil) ? title : @"";
    }

  if ([cell respondsToSelector: @selector(selectedItem)])
    {
      item = [(id)cell selectedItem];
      if ([item respondsToSelector: @selector(title)])
        {
          title = [item title];
        }
    }
  if ([title length] == 0
      && [cell respondsToSelector: @selector(indexOfSelectedItem)]
      && [cell respondsToSelector: @selector(itemAtIndex:)])
    {
      selectedIndex = [(id)cell indexOfSelectedItem];
      if (selectedIndex >= 0)
        {
          item = [(id)cell itemAtIndex: selectedIndex];
          if ([item respondsToSelector: @selector(title)])
            {
              title = [item title];
            }
        }
    }
  if ([title length] == 0 && [cell respondsToSelector: @selector(titleOfSelectedItem)])
    {
      title = [(id)cell titleOfSelectedItem];
    }
  if ([title length] == 0)
    {
      title = [cell title];
    }
  if ([title length] == 0 && [cell respondsToSelector: @selector(menuItem)])
    {
      item = [(id)cell menuItem];
      if ([item respondsToSelector: @selector(title)])
        {
          title = [item title];
        }
    }

  return (title != nil) ? title : @"";
}

/* Slider and progress colours (#41, #42). Fluent's are white or black at
   an opacity, blended over the window here:
   - track: ControlStrongFillColorDefault (ControlStrongStroke, the
     progress track line, has the same values), or ...Disabled;
   - value: the accent, or AccentFillColorDisabled over the track;
   - the thumb: ControlSolidFillColorDefault, its border
     ControlStrokeColorDefault, darker (...Secondary) along its bottom.
   High contrast: text-colour track, highlight value, window-coloured
   thumb. Any argument may be NULL. */
void
WinUIThemeRangeColors(WinUITheme *theme, BOOL enabled,
                      NSColor **trackOut, NSColor **valueOut,
                      NSColor **thumbOut, NSColor **borderOut, NSColor **bottomOut)
{
  WinUIThemeRangeColorsOver(theme, nil, enabled, trackOut, valueOut, thumbOut, borderOut, bottomOut);
}

NSColor *
WinUIThemeRangeSurface(WinUITheme *theme, NSView *view)
{
  if (view == nil || [[theme settings] highContrastEnabled])
    {
      return nil;
    }
  return WinUIThemeSurfaceColorBehindView(theme, view);
}

void
WinUIThemeRangeColorsOver(WinUITheme *theme, NSColor *surface, BOOL enabled,
                          NSColor **trackOut, NSColor **valueOut,
                          NSColor **thumbOut, NSColor **borderOut, NSColor **bottomOut)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSColor *window = WinUIThemeColorFromTheme(theme, @"windowBackgroundColor",
                                             [NSColor windowBackgroundColor]);
  /* The track's washes over the card under it (#209, #211). */
  NSColor *under = (surface != nil) ? surface : window;
  NSColor *ink = dark ? [NSColor whiteColor] : [NSColor blackColor];
  NSColor *accent = WinUIThemeColorFromTheme(theme, @"accentColor", [NSColor selectedControlColor]);
  NSColor *track = nil, *value = nil, *thumb = nil, *border = nil, *bottom = nil;

  if ([[theme settings] highContrastEnabled])
    {
      NSColor *text = WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor]);
      NSColor *disabled = WinUIThemeColorFromTheme(theme, @"disabledControlTextColor",
                                                   [NSColor disabledControlTextColor]);

      track = enabled ? text : disabled;
      value = enabled ? accent : disabled;
      thumb = window;
      border = bottom = enabled ? text : disabled;
    }
  else
    {
      track = WinUIThemeBlendColor(under, ink, enabled ? (dark ? 0.54 : 0.45) : (dark ? 0.25 : 0.317));
      /* The disabled value is a wash too, over the track it lies on. */
      value = enabled ? accent : WinUIThemeBlendColor(track, ink, dark ? 0.16 : 0.22);
      thumb = dark ? [NSColor colorWithCalibratedWhite: 0x45 / 255.0 alpha: 1.0]
                   : [NSColor whiteColor];
      border = WinUIThemeBlendColor(thumb, ink, dark ? 0.07 : 0.06);
      bottom = WinUIThemeBlendColor(thumb, ink, dark ? 0.09 : 0.16);
    }

  if (trackOut != NULL) *trackOut = track;
  if (valueOut != NULL) *valueOut = value;
  if (thumbOut != NULL) *thumbOut = thumb;
  if (borderOut != NULL) *borderOut = border;
  if (bottomOut != NULL) *bottomOut = bottom;
}

/* WinUI's Slider thumb, 22px with its border as WinUI 3 draws it,
   scaled with the desktop. */
static CGFloat
WinUIThemeSliderThumbSize(WinUITheme *theme)
{
  return round(22.0 * MAX(1.0, [[theme settings] desktopScaleFactor]));
}

/* WinUI's ProgressRing: an accent arc, its stroke an eighth of the ring's
   size (4px at the default 32px), on no track. Indeterminate, it spins
   once every 2s while its length swings between 10 and 270 degrees;
   determinate, it runs clockwise from the top for the fraction. */
static void
WinUIThemeDrawProgressRing(WinUITheme *theme, NSRect bounds, NSColor *color,
                           BOOL indeterminate, double fraction)
{
  CGFloat size = floor(MIN(NSWidth(bounds), NSHeight(bounds)));
  CGFloat stroke = MAX(2.0, round(size / 8.0));
  CGFloat radius = (size - stroke) / 2.0;
  NSPoint centre = NSMakePoint(NSMidX(bounds), NSMidY(bounds));
  BOOL flipped = [[NSView focusView] isFlipped];
  NSBezierPath *arc = [NSBezierPath bezierPath];
  CGFloat start, sweep;

  (void)theme;
  if (radius <= 0.0)
    {
      return;
    }
  if (indeterminate)
    {
      double t = [NSDate timeIntervalSinceReferenceDate];
      double phase = fmod(t, 2.0) / 2.0;

      sweep = 10.0 + 260.0 * (0.5 - 0.5 * cos(phase * 2.0 * M_PI));
      start = 90.0 - fmod(t * 180.0, 360.0);
    }
  else
    {
      if (fraction <= 0.0)
        {
          return;
        }
      sweep = 360.0 * MIN(1.0, fraction);
      start = 90.0;
    }

  /* Clockwise as the user sees it: in a flipped view, angles run the
     other way, and the top is -90 degrees. */
  if (flipped)
    {
      [arc appendBezierPathWithArcWithCenter: centre radius: radius
                                  startAngle: -start endAngle: -start + sweep clockwise: NO];
    }
  else
    {
      [arc appendBezierPathWithArcWithCenter: centre radius: radius
                                  startAngle: start endAngle: start - sweep clockwise: YES];
    }
  [arc setLineWidth: stroke];
  [arc setLineCapStyle: NSRoundLineCapStyle];
  [color set];
  [arc stroke];
}

/* Paused and error progress (#105), WinUI's ProgressBar ShowPaused and
   ShowError, which NSProgressIndicator lacks. An app sets them with
   -setGSThemeState: (@"paused", @"error" or nil), a theme-neutral name
   any theme may implement; apps ask -respondsToSelector: first, as other
   themes and AppKit don't have it. Kept with the indicator. */
static char WinUIThemeProgressStateKey;

@implementation NSProgressIndicator (WinUIThemeProgressState)

- (void) setGSThemeState: (NSString *)state
{
  if ([state isEqualToString: @"paused"] == NO && [state isEqualToString: @"error"] == NO)
    {
      state = nil;
    }
  objc_setAssociatedObject(self, &WinUIThemeProgressStateKey, state, OBJC_ASSOCIATION_COPY_NONATOMIC);
  [self setNeedsDisplay: YES];
}

- (NSString *) GSThemeState
{
  return objc_getAssociatedObject(self, &WinUIThemeProgressStateKey);
}

@end

/* A text field marked invalid: -setGSThemeStyle: @"invalid" (Trellis's
   entry-row invalid=, a theme-neutral name like the buttons' "accent"),
   drawn with SystemFillColorCritical along its bottom edge
   (WinUIThemeDrawTextBoxChromeInState). Any other value, nil included,
   is a plain field. */
static char WinUIThemeTextFieldStyleKey;

@implementation NSTextField (WinUIThemeTextFieldStyle)

- (void) setGSThemeStyle: (NSString *)style
{
  if ([style isKindOfClass: [NSString class]] == NO || [style isEqualToString: @"invalid"] == NO)
    {
      style = nil;
    }
  objc_setAssociatedObject(self, &WinUIThemeTextFieldStyleKey, style, OBJC_ASSOCIATION_COPY_NONATOMIC);
  [self setNeedsDisplay: YES];
}

- (NSString *) GSThemeStyle
{
  return objc_getAssociatedObject(self, &WinUIThemeTextFieldStyleKey);
}

@end

/* The same for a multi-line TextBox: a text view (Trellis's <textarea>). */
@implementation NSTextView (WinUIThemeTextFieldStyle)

- (void) setGSThemeStyle: (NSString *)style
{
  if ([style isKindOfClass: [NSString class]] == NO || [style isEqualToString: @"invalid"] == NO)
    {
      style = nil;
    }
  objc_setAssociatedObject(self, &WinUIThemeTextFieldStyleKey, style, OBJC_ASSOCIATION_COPY_NONATOMIC);
  [self setNeedsDisplay: YES];
  [[self enclosingScrollView] setNeedsDisplay: YES];
}

- (NSString *) GSThemeStyle
{
  return objc_getAssociatedObject(self, &WinUIThemeTextFieldStyleKey);
}

@end

BOOL
WinUIThemeTextFieldIsInvalid(NSView *view)
{
  if ([view isKindOfClass: [NSScrollView class]])
    {
      view = [(NSScrollView *)view documentView];
    }
  return ([view isKindOfClass: [NSTextField class]] || [view isKindOfClass: [NSTextView class]])
    && [objc_getAssociatedObject(view, &WinUIThemeTextFieldStyleKey) isEqualToString: @"invalid"];
}

/* An accent button without a default button's Return (ScreenshotTool's
   Copy, ScreenshotTool#221): -setGSThemeStyle: @"accent" on a button or
   its cell, a theme-neutral name the Adwaita theme also implements (its
   suggested-action). Any other value, nil included, is a regular button.
   Apps ask -respondsToSelector: first. The value is kept with the cell;
   the button forwards to it. The button is drawn as an AccentButton
   (WinUIThemeButtonIsDefault) and doesn't become the window's default
   button: Return is left alone. */
static char WinUIThemeButtonStyleKey;

@implementation NSButtonCell (WinUIThemeButtonStyle)

- (void) setGSThemeStyle: (NSString *)style
{
  if ([style isKindOfClass: [NSString class]] == NO || [style isEqualToString: @"accent"] == NO)
    {
      style = nil;
    }
  objc_setAssociatedObject(self, &WinUIThemeButtonStyleKey, style, OBJC_ASSOCIATION_COPY_NONATOMIC);
  [[self controlView] setNeedsDisplay: YES];
  /* The window's default button gives up or takes back the accent. */
  [[[[[self controlView] window] defaultButtonCell] controlView] setNeedsDisplay: YES];
}

- (NSString *) GSThemeStyle
{
  return objc_getAssociatedObject(self, &WinUIThemeButtonStyleKey);
}

@end

@implementation NSButton (WinUIThemeButtonStyle)

- (void) setGSThemeStyle: (NSString *)style
{
  id cell = [self cell];

  if ([cell respondsToSelector: @selector(setGSThemeStyle:)])
    {
      [cell setGSThemeStyle: style];
    }
  [self setNeedsDisplay: YES];
}

- (NSString *) GSThemeStyle
{
  id cell = [self cell];

  return [cell respondsToSelector: @selector(GSThemeStyle)] ? [cell GSThemeStyle] : nil;
}

@end

/* A segmented control that switches what a page shows (Trellis's
   <view-switcher kind="scope">, Mine | Everyone), as WinUI's SelectorBar:
   -setGSThemeStyle: @"selector-bar" on the control or its cell. Any other
   value, nil included, is the Segmented control. The look only: the
   selection, keys and action are the segmented control's own. */
static char WinUIThemeSegmentedStyleKey;

/* A SelectorBar's items are each their own label's width
   (WinUIThemeSelectorBarItemRect), but a segment the app left at 0 still
   answered 0, and Trellis places its focus ring and finds the segment
   under a click from -widthForSegment:, sharing the width equally: the
   ring sat partly over the next item ("Answered by people", aimanager-
   next-windows #9011485). Such a segment answers the width the theme
   lays it out at. While the theme measures, the app's own answer. */
static BOOL WinUIThemeMeasuringSelectorBar = NO;

@implementation WinUITheme (WinUIThemeSelectorBarWidths)

- (CGFloat) _overrideNSSegmentedCellMethod_widthForSegment: (NSInteger)segment
{
  typedef CGFloat (*WidthIMP)(id, SEL, NSInteger);
  WidthIMP originalIMP = (WidthIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSegmentedCell class]);
  CGFloat width = (originalIMP != NULL) ? originalIMP(self, _cmd, segment) : 0.0;
  NSRect item;

  if (width > 0.0 || WinUIThemeMeasuringSelectorBar || WinUIThemeActiveTheme() == nil
      || segment < 0 || segment >= [(NSSegmentedCell *)self segmentCount]
      || WinUIThemeSegmentedIsSelectorBar((NSCell *)self) == NO)
    {
      return width;
    }
  WinUIThemeMeasuringSelectorBar = YES;
  item = WinUIThemeSelectorBarItemRect((NSSegmentedCell *)self, NSMakeRect(0.0, 0.0, 1.0e6, 1.0), segment);
  WinUIThemeMeasuringSelectorBar = NO;
  return NSWidth(item);
}

@end

@implementation NSSegmentedCell (WinUIThemeSegmentedStyle)

- (void) setGSThemeStyle: (NSString *)style
{
  if ([style isKindOfClass: [NSString class]] == NO || [style isEqualToString: @"selector-bar"] == NO)
    {
      style = nil;
    }
  objc_setAssociatedObject(self, &WinUIThemeSegmentedStyleKey, style, OBJC_ASSOCIATION_COPY_NONATOMIC);
  [[self controlView] setNeedsDisplay: YES];
}

- (NSString *) GSThemeStyle
{
  return objc_getAssociatedObject(self, &WinUIThemeSegmentedStyleKey);
}

@end

@implementation NSSegmentedControl (WinUIThemeSegmentedStyle)

- (void) setGSThemeStyle: (NSString *)style
{
  id cell = [self cell];

  if ([cell respondsToSelector: @selector(setGSThemeStyle:)])
    {
      [cell setGSThemeStyle: style];
    }
  [self setNeedsDisplay: YES];
}

- (NSString *) GSThemeStyle
{
  id cell = [self cell];

  return [cell respondsToSelector: @selector(GSThemeStyle)] ? [cell GSThemeStyle] : nil;
}

@end

@implementation WinUITheme (Controls)

- (void) setKeyEquivalent: (NSString *)key
            forButtonCell: (NSButtonCell *)cell
{
  if ([key isEqualToString: @"\r"] || [key isEqualToString: @"\n"])
    {
      WinUIThemeRemoveDefaultButtonGlyph(cell);
      return;
    }

  [super setKeyEquivalent: key forButtonCell: cell];
}

/* WinUI's Button and AccentButton (#38): ControlFillColorDefault, with
   Secondary under the pointer and Tertiary pressed; the elevation border,
   ControlStrokeColorDefault with a darker ControlStrokeColorSecondary along
   the bottom; 4pt corners (#35); no gloss (#10). An accent button fills
   with the accent, at 90% under the pointer and 80% pressed. Fluent's
   colours are white or black at an opacity over the layer; these blend
   them over the window background. */
/* Whether the pop-up libs-gui is drawing had an arrow before the
   interior override turned it off (only ever touched on the main
   thread, while one pop-up draws). */
static BOOL WinUIThemePopUpDrawsChevron = YES;

- (void) drawButton: (NSRect)frame
                 in: (NSCell *)cell
               view: (NSView *)view
              style: (int)style
              state: (GSThemeControlState)state
{
  BOOL popupButton = [cell isKindOfClass: [NSPopUpButtonCell class]];
  BOOL popupOpen = (popupButton && WinUIThemePopupButtonMenuVisible(cell));
  BOOL enabled = (state != GSThemeDisabledState);
  BOOL defaultButton = popupButton == NO && WinUIThemeButtonIsDefault(cell);
  BOOL pressed = WinUIThemeStateIsHighlighted(state) || popupOpen;
  CGFloat hover = 0.0;
  NSColor *titleColor = nil;

  /* gui draws a toggle turned on in the highlighted state, as if pressed:
     the lighter pressed accent, with the pressed title. WinUI's checked
     ToggleButton rests on the accent, and is pressed only under the
     mouse. */
  if (WinUIThemeButtonIsCheckedToggle(cell))
    {
      pressed = [cell isHighlighted];
    }

  /* A pop-up button is WinUI's ComboBox: a button with a chevron (#40). */
  if (popupButton == NO && WinUIThemeUsesModernPushButton(style) == NO)
    {
      [super drawButton: frame in: cell view: view style: style state: state];
      return;
    }

  if ([cell isKindOfClass: [NSButtonCell class]])
    {
      WinUIThemeRemoveDefaultButtonGlyph((NSButtonCell *)cell);
    }
  if ([view isKindOfClass: [NSButton class]])
    {
      WinUIThemeTrackHover(view);
      hover = WinUIThemeHoverAmount(view, enabled && WinUIThemeViewIsHovered(view));
    }

  /* A borderless pop-up is an icon menu button (Trellis's kind="menu"
     with an icon), WinUI's subtle AppBarButton: no border or fill at
     rest, SubtleFillColorSecondary under the pointer and Tertiary while
     pressed or open. libs-gui's NSPopUpButtonCell asks for the button
     whether or not it's bordered, so it was drawn as an empty drop-down. */
  if (popupButton && [cell isBordered] == NO)
    {
      BOOL dark = [[self settings] prefersDarkAppearance];
      CGFloat alpha = 0.0;

      if (enabled && pressed)
        {
          alpha = dark ? 0.0419 : 0.0241;
        }
      else if (enabled && hover > 0.0)
        {
          alpha = (dark ? 0.0605 : 0.0373) * hover;
        }
      if (alpha > 0.0 && [[self settings] highContrastEnabled] == NO)
        {
          [WinUIThemeColorWithAlpha(dark ? [NSColor whiteColor] : [NSColor blackColor], alpha) set];
          [WinUIThemeRoundedPath(NSInsetRect(frame, 1.0, 1.0), WinUIThemeControlCornerRadius(self)) fill];
        }
      else if ([[self settings] highContrastEnabled] && enabled && (pressed || hover > 0.0))
        {
          [WinUIThemeColorFromTheme(self, @"selectedMenuItemColor", [NSColor selectedMenuItemColor]) set];
          NSFrameRectWithWidth(NSInsetRect(frame, 1.0, 1.0), 1.0);
        }
      return;
    }

  titleColor = WinUIThemeDrawButtonChrome(self, frame, view, enabled, defaultButton, pressed, hover);
  if (popupButton == NO && [cell isKindOfClass: [NSButtonCell class]] && titleColor != nil)
    {
      WinUIThemeApplyButtonTitleAttributes(self, (NSButtonCell *)cell, titleColor, NO);
    }
}

/* WinUI's buttons don't move their contents when pressed (#38). gui after
   0.32 asks the theme; 0.32 displaces them a pixel, which the interior
   override undoes. */
- (NSSize) buttonPushInOffsetForCell: (NSCell *)cell
{
  return NSZeroSize;
}

- (GSThemeMargins) buttonMarginsForCell: (NSCell *)cell
                                  style: (int)style
                                  state: (GSThemeControlState)state
{
  GSThemeMargins margins;
  /* Compact metrics, for the app or for the cell's window from a nib (#182). */
  BOOL compact = WinUIThemeCompactMetricsInEffect(self)
    || WinUIThemeWindowUsesCompactMetrics([[cell controlView] window]);

  if ([cell isKindOfClass: [NSPopUpButtonCell class]])
    {
      CGFloat verticalInset = MAX(5.0, ceil([[self metrics] buttonVerticalPadding]));

      /* Compact (#31): the title from 8pt in, clear of the chevron 20pt
         from the trailing edge, and no more height than GNUstep's. */
      if (compact)
        {
          margins.left = 8.0;
          margins.right = WinUIThemeComboBoxGlyphInset + 8.0;
          margins.top = 2.0;
          margins.bottom = 2.0;
          return margins;
        }
      margins.left = 12.0;
      margins.right = 42.0;
      margins.top = verticalInset + 1.0;
      margins.bottom = MAX(4.0, verticalInset - 1.0);
      return margins;
    }

  /* Compact (#31): GNUstep's own margins, which nib and Gorm layouts were
     made with. */
  if (WinUIThemeUsesModernPushButton(style) == NO || compact)
    {
      return [super buttonMarginsForCell: cell style: style state: state];
    }

  margins.left = MAX(8.0, ceil([[self metrics] buttonHorizontalPadding] * 0.78));
  margins.right = margins.left;
  /* More below the title than above, as WinUI's padding (5 and 6) and
     its line's descent leave it, so the title's ink sits in the middle.
     The top had 2pt more, and the title sat 2px low. */
  margins.top = MAX(5.0, ceil([[self metrics] buttonVerticalPadding])) - 1.0;
  margins.bottom = margins.top + 2.0;

  (void)state;
  return margins;
}

- (void) drawBorderType: (NSBorderType)aType
                  frame: (NSRect)frame
                   view: (NSView *)view
{
  if ([view isKindOfClass: [NSComboBox class]] && [(NSComboBox *)view isEditable] == NO
      && (aType == NSBezelBorder || aType == NSLineBorder))
    {
      BOOL enabled = WinUIThemeControlEnabled(view);
      NSCell *cell = [(NSControl *)view cell];

      WinUIThemeTrackHover(view);
      WinUIThemeDrawButtonChrome(self, frame, view, enabled, NO,
                                 [cell isHighlighted],
                                 WinUIThemeHoverAmount(view, enabled && WinUIThemeViewIsHovered(view)));
      return;
    }
  if (WinUIThemeUsesInputBorder(aType, view))
    {
      WinUIThemeDrawTextBoxChrome(self, frame, view, WinUIThemeControlEnabled(view));
      return;
    }
  if (aType != NSNoBorder && WinUIThemeIsBrowserColumn(view))
    {
      WinUIThemeDrawBrowserColumnCard(self, frame);
      return;
    }
  /* Line and groove borders (#27): a DividerStrokeColorDefault hairline,
     not libs-gui's dark line or NeXT's groove. */
  if (aType == NSLineBorder || aType == NSGrooveBorder)
    {
      [WinUIThemeDividerColor(self) set];
      NSFrameRectWithWidth(NSIntegralRect(frame), 1.0);
      return;
    }

  [super drawBorderType: aType frame: frame view: view];
}

- (void) drawPopUpButtonCellInteriorWithFrame: (NSRect)cellFrame
                                     withCell: (NSCell *)cell
                                       inView: (NSView *)controlView
{
  (void)controlView;
  /* No chevron when the app asked for no arrow (an icon menu button):
     the interior override turns the cell's arrow off while libs-gui
     draws, so it notes what the app had set. */
  if (WinUIThemePopUpDrawsChevron == NO)
    {
      return;
    }
  WinUIThemeDrawComboBoxGlyph(self, cellFrame, WinUIThemeControlEnabled(cell));
}

- (void) drawSegmentedControlSegment: (NSCell *)cell
                           withFrame: (NSRect)cellFrame
                              inView: (NSView *)controlView
                               style: (NSSegmentStyle)style
                               state: (GSThemeControlState)state
                         roundedLeft: (BOOL)roundedLeft
                        roundedRight: (BOOL)roundedRight
{
  BOOL enabled = (state != GSThemeDisabledState);
  BOOL selected = WinUIThemeStateIsHighlighted(state);
  BOOL dark = [[self settings] prefersDarkAppearance];
  BOOL highContrast = [[self settings] highContrastEnabled];
  BOOL flipped = [controlView isFlipped];
  NSColor *window = WinUIThemeColorFromTheme(self, @"windowBackgroundColor", [NSColor windowBackgroundColor]);
  NSColor *ink = dark ? [NSColor whiteColor] : [NSColor blackColor];
  NSColor *containerFill = nil;
  NSColor *containerStroke = nil;
  CGFloat radius = WinUIThemeControlCornerRadius(self);
  NSRect frame = NSIntegralRect(cellFrame);
  NSRect outline = frame;
  NSGraphicsContext *context = [NSGraphicsContext currentContext];

  (void)cell;
  (void)style;

  /* WinUI's Segmented control (#48): one rounded container,
     ControlAltFillColorSecondary inside ControlStrokeColorDefault, with no
     dividers between segments. Each segment draws its share; at a join the
     outline runs past the segment's edge, so no line is drawn there. The
     fill is a wash (black at 2.4%, 10% dark) over the surface the control
     sits on, a card or the window, as the Toolkit's is: over the window
     alone it was 14-15 levels below a card instead of 5-6 (#162). It's
     blended here, not drawn translucent, so a redraw over the control's
     old pixels doesn't darken it. */
  if (highContrast)
    {
      containerFill = window;
      containerStroke = enabled ? WinUIThemeColorFromTheme(self, @"labelColor", [NSColor controlTextColor])
                                : WinUIThemeColorFromTheme(self, @"disabledControlTextColor",
                                                           [NSColor disabledControlTextColor]);
    }
  else
    {
      containerFill = WinUIThemeBlendColor(WinUIThemeSurfaceColorBehindView(self, controlView),
                                           [NSColor blackColor], dark ? 0.10 : 0.024);
      containerStroke = WinUIThemeBlendColor(containerFill, ink, dark ? 0.08 : 0.07);
    }
  if (roundedLeft == NO)
    {
      outline.origin.x -= 2.0;
      outline.size.width += 2.0;
    }
  if (roundedRight == NO)
    {
      outline.size.width += 2.0;
    }
  [context saveGraphicsState];
  NSRectClip(frame);
  {
    NSBezierPath *path = WinUIThemeSegmentedControlPath(NSInsetRect(outline, 0.5, 0.5), radius,
                                                        roundedLeft, roundedRight);

    [containerFill set];
    [path fill];
    [containerStroke set];
    [path setLineWidth: 1.0];
    [path stroke];
  }
  [context restoreGraphicsState];

  if (selected == NO)
    {
      return;
    }

  /* The selected segment: a raised item 2pt inside the container (the
     theme's button chrome: ControlFillColorDefault and its elevation
     border), with a 3x16pt accent pill under the label. High contrast:
     the highlight. */
  {
    NSRect item = NSInsetRect(frame, roundedLeft ? 3.0 : 1.0, 3.0);

    if (roundedRight)
      {
        item.size.width -= 2.0;
      }
    if (highContrast)
      {
        WinUIThemeFillAndStrokeRoundedRect(item, MAX(0.0, radius - 1.0),
                                           WinUIThemeColorFromTheme(self, @"selectedControlColor",
                                                                    [NSColor selectedControlColor]),
                                           nil, 0.0);
        return;
      }
    WinUIThemeDrawButtonChrome(self, item, controlView, enabled, NO, NO, NO);
    if (enabled)
      {
        CGFloat pillWidth = MIN(16.0, NSWidth(item) - 8.0);
        NSRect pill = NSMakeRect(floor(NSMidX(item) - pillWidth / 2.0),
                                 flipped ? NSMaxY(item) - 3.0 : NSMinY(item),
                                 pillWidth, 3.0);

        [WinUIThemeColorFromTheme(self, @"accentColor", [NSColor selectedControlColor]) set];
        [WinUIThemeRoundedPath(pill, 1.5) fill];
      }
  }
}

- (void) drawStepperCell: (NSCell *)cell
               withFrame: (NSRect)cellFrame
                  inView: (NSView *)controlView
             highlightUp: (BOOL)highlightUp
           highlightDown: (BOOL)highlightDown
{
  BOOL enabled = WinUIThemeControlEnabled(cell);
  BOOL dark = [[self settings] prefersDarkAppearance];
  NSColor *surface = WinUIThemeColorFromTheme(self,
                                              @"fieldBackgroundColor",
                                              [NSColor controlBackgroundColor]);
  NSColor *separator = WinUIThemeColorFromTheme(self,
                                                @"separatorColor",
                                                [NSColor controlShadowColor]);
  NSColor *accent = WinUIThemeColorFromTheme(self,
                                             @"accentColor",
                                             [NSColor selectedControlColor]);
  NSColor *labelColor = WinUIThemeColorFromTheme(self,
                                                 @"secondaryLabelColor",
                                                 [NSColor controlTextColor]);
  NSColor *disabledColor = WinUIThemeColorFromTheme(self,
                                                    @"disabledControlTextColor",
                                                    [NSColor disabledControlTextColor]);
  NSRect drawRect = NSInsetRect(NSIntegralRect(cellFrame), 0.5, 0.5);
  NSRect upRect = [self stepperUpButtonRectWithFrame: drawRect];
  NSRect downRect = [self stepperDownButtonRectWithFrame: drawRect];
  NSBezierPath *outerPath = WinUIThemeRoundedPath(drawRect, WinUIThemeControlCornerRadius(self));
  NSColor *arrowColor = enabled ? labelColor : disabledColor;

  [surface set];
  [outerPath fill];

  [WinUIThemeBlendColor(separator,
                        dark ? [NSColor whiteColor] : labelColor,
                        dark ? 0.16 : 0.10) set];
  [outerPath setLineWidth: 1.0];
  [outerPath stroke];

  if (highlightUp)
    {
      NSGraphicsContext *context = [NSGraphicsContext currentContext];

      [context saveGraphicsState];
      [outerPath addClip];
      [WinUIThemeBlendColor(surface, accent, dark ? 0.26 : 0.10) set];
      NSRectFill(upRect);
      [context restoreGraphicsState];
      arrowColor = accent;
    }

  if (highlightDown)
    {
      NSGraphicsContext *context = [NSGraphicsContext currentContext];

      [context saveGraphicsState];
      [outerPath addClip];
      [WinUIThemeBlendColor(surface, accent, dark ? 0.26 : 0.10) set];
      NSRectFill(downRect);
      [context restoreGraphicsState];
      arrowColor = accent;
    }

  [WinUIThemeColorWithAlpha(separator, dark ? 0.82 : 1.0) set];
  NSRectFill(NSMakeRect(drawRect.origin.x + 1.0,
                        NSMaxY(downRect) - 0.5,
                        drawRect.size.width - 2.0,
                        1.0));

  WinUIThemeDrawChevron(NSMakePoint(NSMidX(upRect), NSMidY(upRect)), YES, arrowColor);
  WinUIThemeDrawChevron(NSMakePoint(NSMidX(downRect), NSMidY(downRect)), NO, arrowColor);

  (void)controlView;
}

/* WinUI ToggleSwitch colours. Off: a strong-stroke outline round a faint
   track and a knob in the secondary text colour. On: an accent track and a
   knob in the text-on-accent colour. Disabled keeps the on/off difference
   in the disabled colours. Fluent's colours are white or black at an
   opacity; these blend it over the window background. */
static void
WinUIThemeSwitchColors(WinUITheme *theme,
                       NSColor *surface,
                       BOOL on,
                       BOOL enabled,
                       NSColor **fillOut,
                       NSColor **strokeOut,
                       NSColor **knobOut)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  /* Fluent's inks are pure white and black, not the text colour. */
  NSColor *ink = [[theme settings] highContrastEnabled]
    ? WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor])
    : (dark ? [NSColor whiteColor] : [NSColor blackColor]);
  /* Over the card under the switch, if any (WinUIThemeRangeSurface). */
  NSColor *window = (surface != nil)
    ? surface
    : WinUIThemeColorFromTheme(theme, @"windowBackgroundColor", [NSColor windowBackgroundColor]);
  NSColor *accent = WinUIThemeColorFromTheme(theme,
                                             @"accentColor",
                                             [NSColor selectedControlColor]);
  NSColor *onAccent = dark ? [NSColor blackColor] : [NSColor whiteColor];

  if (on && enabled)
    {
      *fillOut = accent;
      *strokeOut = nil;
      *knobOut = onAccent;
    }
  else if (on)
    {
      *fillOut = WinUIThemeBlendColor(window, ink, dark ? 0.16 : 0.22);
      *strokeOut = nil;
      *knobOut = dark ? WinUIThemeBlendColor(window, [NSColor whiteColor], 0.53)
                      : [NSColor whiteColor];
    }
  else if (enabled)
    {
      /* ControlAltFillColorSecondary, as an unchecked box has. */
      *fillOut = [[theme settings] highContrastEnabled] ? nil
        : WinUIThemeBlendColor(window, [NSColor blackColor], dark ? 0.10 : 0.024);
      *strokeOut = WinUIThemeBlendColor(window, ink, dark ? 0.54 : 0.45);
      *knobOut = WinUIThemeBlendColor(window, ink, dark ? 0.773 : 0.62);
    }
  else
    {
      *fillOut = nil;
      *strokeOut = WinUIThemeBlendColor(window, ink, dark ? 0.16 : 0.22);
      *knobOut = WinUIThemeBlendColor(window, ink, 0.36);
    }
}

/* A switch held down by the mouse (WinUIThemeSwitchTrack): its knob
   stretches until the release flips it. */
static char WinUIThemeSwitchPressedKey;

static BOOL
WinUIThemeSwitchIsPressed(NSView *view)
{
  return objc_getAssociatedObject(view, &WinUIThemeSwitchPressedKey) != nil;
}

/* How far a switch is on, 0 to 1: it eases across as it's flipped
   (WinUIThemeToggleAmount, #105). The switch being drawn is the focus
   view; GSTheme's switch methods aren't given it. */
static CGFloat
WinUIThemeSwitchOnAmount(NSControlStateValue value)
{
  NSView *view = [NSView focusView];
  BOOL on = (value == NSControlStateValueOn);

  if ([view isKindOfClass: [NSControl class]] == NO)
    {
      return on ? 1.0 : 0.0;
    }
  return WinUIThemeToggleAmount(view, on);
}

/* And its colours, which fade faster than the knob slides. */
static CGFloat
WinUIThemeSwitchColorAmount(NSControlStateValue value)
{
  NSView *view = [NSView focusView];
  BOOL on = (value == NSControlStateValueOn);

  if ([view isKindOfClass: [NSControl class]] == NO)
    {
      return on ? 1.0 : 0.0;
    }
  return WinUIThemeToggleColorAmount(view, on);
}

static char WinUIThemeSwitchOverFillKey;
static char WinUIThemeSwitchPressFillKey;
static char WinUIThemeSwitchKnobHeightKey;
static char WinUIThemeSwitchKnobStretchKey;

/* The tracks under the pointer and pressed. Off, ControlAltFillColor-
   Tertiary and ...Quarternary, fading over 83ms, but back to rest at once;
   on, the accent at 90% and 80%, at once. */
static void
WinUIThemeSwitchPointerFills(WinUITheme *theme, NSView *view, NSColor *surface,
                             NSColor **onFill, NSColor **offFill)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  BOOL hovered = WinUIThemeViewIsHovered(view);
  BOOL pressed = WinUIThemeSwitchIsPressed(view);
  NSTimeInterval duration = (hovered || pressed) ? 0.083 : 0.0;
  CGFloat over = WinUIThemeAnimatedValue(view, &WinUIThemeSwitchOverFillKey,
                                         (hovered || pressed) ? 1.0 : 0.0, duration,
                                         WinUIThemeCurveLinear);
  CGFloat press = WinUIThemeAnimatedValue(view, &WinUIThemeSwitchPressFillKey,
                                          pressed ? 1.0 : 0.0, duration, WinUIThemeCurveLinear);
  NSColor *window = (surface != nil)
    ? surface
    : WinUIThemeColorFromTheme(theme, @"windowBackgroundColor", [NSColor windowBackgroundColor]);
  NSColor *ink = dark ? [NSColor whiteColor] : [NSColor blackColor];

  if (hovered || pressed)
    {
      *onFill = WinUIThemeBlendColor(window, *onFill, pressed ? 0.80 : 0.90);
    }
  *offFill = WinUIThemeBlendColor(*offFill, WinUIThemeBlendColor(window, ink, dark ? 0.043 : 0.059), over);
  *offFill = WinUIThemeBlendColor(*offFill, WinUIThemeBlendColor(window, ink, dark ? 0.07 : 0.094), press);
}

- (void) drawSwitchBezel: (NSRect)frame
                forState: (NSControlStateValue)value
                 enabled: (BOOL)enabled
{
  NSRect trackRect = WinUIThemeSwitchTrackRect(frame);
  CGFloat on = WinUIThemeSwitchColorAmount(value);
  NSColor *onFill = nil, *onStroke = nil, *onKnob = nil;
  NSColor *offFill = nil, *offStroke = nil, *offKnob = nil;
  NSBezierPath *trackPath = nil;

  if (NSHeight(trackRect) < 2.0)
    {
      return;
    }

  WinUIThemeSwitchColors(self, WinUIThemeRangeSurface(self, [NSView focusView]), YES, enabled,
                         &onFill, &onStroke, &onKnob);
  WinUIThemeSwitchColors(self, WinUIThemeRangeSurface(self, [NSView focusView]), NO, enabled,
                         &offFill, &offStroke, &offKnob);
  if (enabled && [[self settings] highContrastEnabled] == NO
      && [[NSView focusView] isKindOfClass: [NSControl class]])
    {
      WinUIThemeSwitchPointerFills(self, [NSView focusView],
                                   WinUIThemeRangeSurface(self, [NSView focusView]), &onFill, &offFill);
    }
  /* Off's outline fades out as on's fill fades in. */
  if (offStroke != nil && on < 1.0)
    {
      NSRect strokeRect = NSInsetRect(trackRect, 0.5, 0.5);

      trackPath = WinUIThemeRoundedPath(strokeRect, NSHeight(strokeRect) / 2.0);
      if (offFill != nil)
        {
          [WinUIThemeColorWithAlpha(offFill, 1.0 - on) set];
          [trackPath fill];
        }
      [WinUIThemeColorWithAlpha(offStroke, 1.0 - on) set];
      [trackPath setLineWidth: 1.0];
      [trackPath stroke];
    }
  if (onFill != nil && on > 0.0)
    {
      trackPath = WinUIThemeRoundedPath(trackRect, NSHeight(trackRect) / 2.0);
      [WinUIThemeColorWithAlpha(onFill, on) set];
      [trackPath fill];
    }
}

- (void) drawSwitchKnob: (NSRect)frame
               forState: (NSControlStateValue)value
                enabled: (BOOL)enabled
{
  NSRect trackRect = WinUIThemeSwitchTrackRect(frame);
  CGFloat on = WinUIThemeSwitchOnAmount(value);
  CGFloat radius = NSHeight(trackRect) / 2.0;
  NSView *view = [NSView focusView];
  CGFloat color = WinUIThemeSwitchColorAmount(value);
  CGFloat share = 0.6;
  CGFloat stretch = 0.0;
  CGFloat height;
  CGFloat width;
  CGFloat offX = NSMinX(trackRect) + radius;
  CGFloat centerX = offX + (NSMaxX(trackRect) - radius - offX) * on;
  NSColor *fillColor = nil;
  NSColor *strokeColor = nil;
  NSColor *onKnob = nil;
  NSColor *offKnob = nil;

  if (NSHeight(trackRect) < 2.0)
    {
      return;
    }
  /* WinUI's knob: 12px in the 20px track, 14px under the pointer, and
     17x14 pressed, stretching towards the side it will go (#105), all
     easing over 83ms. */
  if (enabled && [view isKindOfClass: [NSControl class]])
    {
      WinUIThemeTrackHover(view);
      share = WinUIThemeAnimatedValue(view, &WinUIThemeSwitchKnobHeightKey,
                                      (WinUIThemeViewIsHovered(view) || WinUIThemeSwitchIsPressed(view))
                                        ? 0.7 : 0.6,
                                      0.083, WinUIThemeCurveSettle);
      stretch = WinUIThemeAnimatedValue(view, &WinUIThemeSwitchKnobStretchKey,
                                        WinUIThemeSwitchIsPressed(view) ? 0.15 : 0.0,
                                        0.083, WinUIThemeCurveSettle);
    }
  height = NSHeight(trackRect) * share;
  width = height + NSHeight(trackRect) * stretch;
  centerX += (width - height) / 2.0 * (1.0 - 2.0 * on);

  WinUIThemeSwitchColors(self, WinUIThemeRangeSurface(self, view), YES, enabled,
                         &fillColor, &strokeColor, &onKnob);
  WinUIThemeSwitchColors(self, WinUIThemeRangeSurface(self, view), NO, enabled,
                         &fillColor, &strokeColor, &offKnob);
  [WinUIThemeBlendColor(offKnob, onKnob, color) set];
  [[NSBezierPath bezierPathWithRoundedRect:
     NSMakeRect(centerX - width / 2.0, NSMidY(trackRect) - height / 2.0, width, height)
                                  xRadius: height / 2.0
                                  yRadius: height / 2.0] fill];
}

- (void) drawSwitchInRect: (NSRect)rect
                 forState: (NSControlStateValue)state
                  enabled: (BOOL)enabled
{
  [self drawSwitchBezel: rect forState: state enabled: enabled];
  [self drawSwitchKnob: rect forState: state enabled: enabled];
}

/* WinUI's ProgressBar (#42): a 1px track line in ControlStrongStroke under
   a 3px rounded accent bar, without the bezel. Indeterminate, two accent
   segments slide across, timed by the clock rather than the redraw count
   so they move evenly. The spinning style is a ProgressRing. Paused,
   the bar is SystemFillColorCaution, in error SystemFillColorCritical;
   an indeterminate bar then stops and fills the track, as WinUI's
   IndeterminatePaused and IndeterminateError states do. A ProgressRing
   has neither state. */
- (void) drawProgressIndicator: (NSProgressIndicator *)progress
                    withBounds: (NSRect)bounds
                      withClip: (NSRect)rect
                       atCount: (int)count
                      forValue: (double)val
{
  BOOL enabled = WinUIThemeControlEnabled(progress);
  BOOL vertical = [progress isVertical];
  double fraction = WinUIThemeClamp(val, 0.0, 1.0);
  NSColor *track = nil;
  NSColor *bar = nil;
  NSRect barArea = NSIntegralRect(bounds);
  CGFloat thickness = MIN(3.0, vertical ? NSWidth(barArea) : NSHeight(barArea));
  NSRect trackLine;
  NSString *state = [progress GSThemeState];
  BOOL indeterminate = [progress isIndeterminate];

  (void)rect;
  (void)count;
  WinUIThemeRangeColorsOver(self, WinUIThemeRangeSurface(self, progress), enabled,
                            &track, &bar, NULL, NULL, NULL);

  /* An indeterminate bar as tall as it's wide has no room to be a bar:
     it's a ProgressRing too. A toolkit whose progress element is always a
     bar (Trellis's <progress indeterminate="yes"/>) gets WinUI's loading
     ring by giving it a square size. */
  if ([progress style] == NSProgressIndicatorSpinningStyle
      || (indeterminate && NSHeight(bounds) >= 16.0
          && NSWidth(bounds) <= NSHeight(bounds) * 1.25))
    {
      WinUIThemeDrawProgressRing(self, bounds, bar, indeterminate, fraction);
      return;
    }
  if (state != nil)
    {
      bar = WinUIThemeStatusColor(self, [state isEqualToString: @"error"], enabled, bar);
      if (indeterminate)
        {
          indeterminate = NO;
          fraction = 1.0;
        }
    }

  /* The bar, centred across the control; the track line through its middle. */
  if (vertical)
    {
      barArea = NSMakeRect(floor(NSMidX(barArea) - thickness / 2.0), NSMinY(barArea),
                           thickness, NSHeight(barArea));
      trackLine = NSMakeRect(floor(NSMidX(barArea) - 0.5), NSMinY(barArea), 1.0, NSHeight(barArea));
    }
  else
    {
      barArea = NSMakeRect(NSMinX(barArea), floor(NSMidY(barArea) - thickness / 2.0),
                           NSWidth(barArea), thickness);
      trackLine = NSMakeRect(NSMinX(barArea), floor(NSMidY(barArea) - 0.5), NSWidth(barArea), 1.0);
    }
  [track set];
  NSRectFill(trackLine);

  if (indeterminate)
    {
      double t = fmod([NSDate timeIntervalSinceReferenceDate], 2.0) / 2.0;
      CGFloat length = vertical ? NSHeight(barArea) : NSWidth(barArea);
      /* The first segment, 40% long, crosses in the first three quarters
         of a 2s cycle; the second, 25%, in the last half. */
      CGFloat starts[2] = { -0.4 + 1.4 * MIN(1.0, t / 0.75), -0.25 + 1.25 * MAX(0.0, (t - 0.5) / 0.5) };
      CGFloat sizes[2] = { 0.4, 0.25 };
      BOOL shown[2] = { t < 0.75, t >= 0.5 };
      NSUInteger index;

      [NSGraphicsContext saveGraphicsState];
      NSRectClip(barArea);
      for (index = 0; index < 2; index++)
        {
          NSRect segment = barArea;

          if (shown[index] == NO)
            {
              continue;
            }
          if (vertical)
            {
              segment.origin.y += floor(starts[index] * length);
              segment.size.height = floor(sizes[index] * length);
            }
          else
            {
              segment.origin.x += floor(starts[index] * length);
              segment.size.width = floor(sizes[index] * length);
            }
          WinUIThemeFillAndStrokeRoundedRect(segment, thickness / 2.0, bar, nil, 0.0);
        }
      [NSGraphicsContext restoreGraphicsState];
      return;
    }

  if (vertical)
    {
      CGFloat fillHeight = floor(NSHeight(barArea) * fraction);

      barArea.origin.y = [progress isFlipped] ? NSMaxY(barArea) - fillHeight : NSMinY(barArea);
      barArea.size.height = fillHeight;
    }
  else
    {
      barArea.size.width = floor(NSWidth(barArea) * fraction);
    }
  if (NSWidth(barArea) > 0.0 && NSHeight(barArea) > 0.0)
    {
      WinUIThemeFillAndStrokeRoundedRect(barArea, thickness / 2.0, bar, nil, 0.0);
    }
}

/* Tick marks (#105), which libs-gui keeps (-setNumberOfTickMarks:,
   -setTickMarkPosition:) but never draws: WinUI's TickBar, 1px marks
   4px long in SliderTickBarFill (the track's colour), 4px out from the
   track on the side the slider gives, where the thumb's centre is at each
   tick's value. The thumb, drawn after, covers the one under it. */
static void
WinUIThemeDrawSliderTicks(WinUITheme *theme, NSSliderCell *cell, NSRect rect,
                          NSRect trackRect, BOOL horizontal, BOOL flipped)
{
  NSInteger count = [cell numberOfTickMarks];
  CGFloat scale = MAX(1.0, [[theme settings] desktopScaleFactor]);
  CGFloat length = round(4.0 * scale);
  CGFloat gap = round(4.0 * scale);
  CGFloat knob = [cell knobThickness];
  double minValue = [cell minValue];
  double range = [cell maxValue] - minValue;
  /* Below, or right of a vertical slider; above, or left. */
  BOOL after = ([cell tickMarkPosition] == NSTickMarkBelow);
  NSColor *color = nil;
  NSInteger index;

  if (count <= 0 || range <= 0.0)
    {
      return;
    }
  WinUIThemeRangeColorsOver(theme, WinUIThemeRangeSurface(theme, [cell controlView]),
                            WinUIThemeControlEnabled(cell), &color, NULL, NULL, NULL, NULL);
  [color set];
  for (index = 0; index < count; index++)
    {
      double fraction = ([cell tickMarkValueAtIndex: index] - minValue) / range;
      NSRect mark;

      if (horizontal)
        {
          CGFloat x = floor(NSMinX(rect) + knob / 2.0 + (NSWidth(rect) - knob) * fraction);
          /* Below is down the screen: up the y axis when flipped. */
          BOOL down = (after != flipped);
          CGFloat y = down ? NSMinY(trackRect) - gap - length : NSMaxY(trackRect) + gap;

          mark = NSMakeRect(x, y, 1.0, length);
        }
      else
        {
          CGFloat y;

          /* The knob runs the other way in a flipped view (-knobRectFlipped:). */
          if (flipped)
            {
              fraction = 1.0 - fraction;
            }
          y = floor(NSMinY(rect) + knob / 2.0 + (NSHeight(rect) - knob) * fraction);
          mark = NSMakeRect(after ? NSMaxX(trackRect) + gap : NSMinX(trackRect) - gap - length,
                            y, length, 1.0);
        }
      NSRectFill(mark);
    }
}

/* WinUI's Slider (#41): a 4px track in ControlStrongFill, the value part
   in the accent, under the thumb. */
- (void) drawSliderBorderAndBackground: (NSBorderType)aType
                                 frame: (NSRect)cellFrame
                                inCell: (NSCell *)cell
                          isHorizontal: (BOOL)horizontal
{
  NSSliderCell *sliderCell = (NSSliderCell *)cell;
  NSRect trackRect;
  NSColor *track = nil;

  if ([sliderCell sliderType] != NSLinearSlider)
    {
      [super drawSliderBorderAndBackground: aType
                                     frame: cellFrame
                                    inCell: cell
                              isHorizontal: horizontal];
      return;
    }

  /* Orientation from the frame, as -drawBarInside:... and NSSliderCell's
     -drawInteriorWithFrame:inView: work it out. The cell passes
     ![self isVertical], but _isVertical is -1 until the first interior
     draw, which comes after this one, so a new horizontal slider's first
     paint would get a vertical track. */
  horizontal = (NSWidth(cellFrame) >= NSHeight(cellFrame));
  trackRect = NSIntegralRect(WinUIThemeSliderTrackRect(self, cellFrame, horizontal));

  WinUIThemeRangeColorsOver(self, WinUIThemeRangeSurface(self, [cell controlView]),
                            WinUIThemeControlEnabled(cell), &track, NULL, NULL, NULL, NULL);
  WinUIThemeFillAndStrokeRoundedRect(trackRect, 2.0, track, nil, 0.0);
}

- (void) drawBarInside: (NSRect)rect inCell: (NSCell *)cell flipped: (BOOL)flipped
{
  NSSliderCell *sliderCell = (NSSliderCell *)cell;
  CGFloat thumb = WinUIThemeSliderThumbSize(self);
  NSRect knobRect;
  BOOL horizontal = (rect.size.width >= rect.size.height);
  NSRect trackRect = WinUIThemeSliderTrackRect(self, rect, horizontal);
  NSRect activeRect = trackRect;
  NSColor *value = nil;

  if ([sliderCell sliderType] != NSLinearSlider)
    {
      [super drawBarInside: rect inCell: cell flipped: flipped];
      return;
    }

  /* The thumb's travel: the theme's knob image is 20pt; at a larger
     desktop scale the thumb is larger. */
  if ([sliderCell knobThickness] > 0.0 && fabs([sliderCell knobThickness] - thumb) > 0.5)
    {
      [sliderCell setKnobThickness: thumb];
    }
  knobRect = [sliderCell knobRectFlipped: flipped];
  /* From the track as it's drawn (-drawSliderBorderAndBackground:...). */
  WinUIThemeDrawSliderTicks(self, sliderCell, rect, NSIntegralRect(trackRect), horizontal, flipped);

  if (horizontal)
    {
      activeRect.size.width = MAX(0.0, MIN(trackRect.size.width, NSMidX(knobRect) - trackRect.origin.x));
    }
  else if (flipped)
    {
      activeRect.size.height = MAX(0.0, MIN(trackRect.size.height, NSMaxY(trackRect) - NSMidY(knobRect)));
      activeRect.origin.y = NSMaxY(trackRect) - activeRect.size.height;
    }
  else
    {
      activeRect.size.height = MAX(0.0, MIN(trackRect.size.height, NSMidY(knobRect) - trackRect.origin.y));
    }

  if (NSWidth(activeRect) <= 0.0 || NSHeight(activeRect) <= 0.0)
    {
      return;
    }

  WinUIThemeRangeColorsOver(self, WinUIThemeRangeSurface(self, [cell controlView]),
                            WinUIThemeControlEnabled(cell), NULL, &value, NULL, NULL, NULL);
  WinUIThemeFillAndStrokeRoundedRect(NSIntegralRect(activeRect), 2.0, value, nil, 0.0);
}

/* The thumb: a 22px circle in ControlSolidFill with the elevation border,
   centred on the track, around an accent dot of 10px, 14px under the
   pointer or disabled, and 8px pressed (the inner ellipse's 12px at
   WinUI's 0.86, 1.167 and 0.71 scales). */
- (void) drawKnobInCell: (NSCell *)cell
{
  NSSliderCell *sliderCell = (NSSliderCell *)cell;
  NSView *controlView = [cell controlView];
  BOOL enabled = WinUIThemeControlEnabled(cell);
  CGFloat scale = [[self settings] desktopScaleFactor];
  CGFloat thumb = WinUIThemeSliderThumbSize(self);
  NSRect knobRect;
  NSRect circleRect;
  NSColor *fill = nil;
  NSColor *border = nil;
  NSColor *bottom = nil;
  NSColor *dot = nil;
  CGFloat dotSize = 10.0;
  CGFloat track = round(4.0 * MAX(1.0, scale));
  BOOL vertical = ([sliderCell isVertical] == 1);
  NSBezierPath *path = nil;

  if ([sliderCell sliderType] != NSLinearSlider)
    {
      [super drawKnobInCell: cell];
      return;
    }

  knobRect = [sliderCell knobRectFlipped: [controlView isFlipped]];
  /* Across the track, on the track's centre as -drawBarInside:... puts
     it (WinUIThemeSliderTrackRect); along it, on the knob's. */
  if (vertical)
    {
      circleRect = NSMakeRect(floor(NSMidX(knobRect) - track / 2.0) + track / 2.0 - thumb / 2.0 + 0.5,
                              floor(NSMidY(knobRect) - thumb / 2.0) + 0.5,
                              thumb - 1.0, thumb - 1.0);
    }
  else
    {
      circleRect = NSMakeRect(floor(NSMidX(knobRect) - thumb / 2.0) + 0.5,
                              floor(NSMidY(knobRect) - track / 2.0) + track / 2.0 - thumb / 2.0 + 0.5,
                              thumb - 1.0, thumb - 1.0);
    }
  WinUIThemeRangeColorsOver(self, WinUIThemeRangeSurface(self, controlView), enabled,
                            NULL, &dot, &fill, &border, &bottom);

  if ([controlView isKindOfClass: [NSView class]])
    {
      WinUIThemeTrackHover(controlView);
    }
  if (enabled == NO)
    {
      dotSize = 14.0;
      /* AccentFillColorDisabled over the thumb, not the track. */
      if ([[self settings] highContrastEnabled] == NO)
        {
          BOOL dark = [[self settings] prefersDarkAppearance];

          dot = WinUIThemeBlendColor(fill, dark ? [NSColor whiteColor] : [NSColor blackColor],
                                     dark ? 0.16 : 0.22);
        }
    }
  else if ([cell isHighlighted])
    {
      dotSize = 8.0;
    }
  else if (controlView != nil && WinUIThemeViewIsHovered(controlView))
    {
      dotSize = 14.0;
    }
  dotSize = round(dotSize * MAX(1.0, scale));

  path = [NSBezierPath bezierPathWithOvalInRect: circleRect];
  [fill set];
  [path fill];
  [path setLineWidth: 1.0];
  [border set];
  [path stroke];
  /* The elevation border's darker lower half. */
  if ([bottom isEqual: border] == NO)
    {
      NSRect lower = circleRect;

      lower.size.height = NSHeight(circleRect) / 2.0;
      if ([controlView isFlipped])
        {
          lower.origin.y = NSMidY(circleRect);
        }
      lower = NSInsetRect(lower, -1.0, -1.0);
      [NSGraphicsContext saveGraphicsState];
      NSRectClip(lower);
      [bottom set];
      [path stroke];
      [NSGraphicsContext restoreGraphicsState];
    }

  [dot set];
  [[NSBezierPath bezierPathWithOvalInRect:
     NSMakeRect(NSMidX(circleRect) - dotSize / 2.0, NSMidY(circleRect) - dotSize / 2.0,
                dotSize, dotSize)] fill];
}

@end

/* Holds a press on a SelectorBar's item until the button comes up; YES if
   that's over the same item. A release that never arrives (another window
   took it) picks nothing. */
static BOOL
WinUIThemeTrackSelectorBarPress(NSSegmentedCell *cell, NSRect cellFrame, NSView *view, NSInteger index)
{
  BOOL inside = YES;
  NSEvent *next = nil;

  RETAIN(cell);
  do
    {
      objc_setAssociatedObject(cell, &WinUIThemeSelectorBarPressedKey,
                               [NSNumber numberWithInteger: inside ? index : NSNotFound],
                               OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      [view setNeedsDisplay: YES];
      [[view window] displayIfNeeded];
      next = [NSApp nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask
                                untilDate: [NSDate dateWithTimeIntervalSinceNow: 10.0]
                                   inMode: NSEventTrackingRunLoopMode
                                  dequeue: YES];
      if (next != nil)
        {
          NSPoint point = [view convertPoint: [next locationInWindow] fromView: nil];

          inside = (WinUIThemeSegmentIndexAtPoint(cell, cellFrame, point) == index);
        }
      else if (WinUIThemePointerButtonIsDown() == NO)
        {
          inside = NO;
          break;
        }
    }
  while ([next type] != NSLeftMouseUp);
  objc_setAssociatedObject(cell, &WinUIThemeSelectorBarPressedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [view setNeedsDisplay: YES];
  RELEASE(cell);
  return inside;
}

@implementation WinUITheme (Overrides)

/* A press on a switch (#105): libs-gui flips it as the button goes down;
   WinUI's ToggleSwitch stretches its knob while it's held and flips on a
   release over it. A release elsewhere leaves it as it was. */
- (void) _overrideNSSwitchMethod_mouseDown: (NSEvent *)event
{
  typedef void (*MouseIMP)(id, SEL, NSEvent *);
  MouseIMP originalIMP = (MouseIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"NSSwitch"));
  NSControl *control = (NSControl *)self;
  NSEvent *next = nil;
  BOOL inside = YES;

  if ([control isEnabled] == NO || WinUIThemeActiveTheme() == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, event);
        }
      return;
    }
  objc_setAssociatedObject(control, &WinUIThemeSwitchPressedKey, @"pressed",
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [control setNeedsDisplay: YES];
  [[control window] displayIfNeeded];
  do
    {
      next = [NSApp nextEventMatchingMask: NSLeftMouseUpMask | NSLeftMouseDraggedMask
                                untilDate: [NSDate dateWithTimeIntervalSinceNow: 10.0]
                                   inMode: NSEventTrackingRunLoopMode
                                  dequeue: YES];
      if (next != nil)
        {
          inside = NSMouseInRect([control convertPoint: [next locationInWindow] fromView: nil],
                                 [control bounds], [control isFlipped]);
        }
    }
  while (next != nil && [next type] != NSLeftMouseUp);
  objc_setAssociatedObject(control, &WinUIThemeSwitchPressedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (inside && originalIMP != NULL)
    {
      originalIMP(self, _cmd, event);
    }
  [control setNeedsDisplay: YES];
}

- (NSRect) _overrideNSTextFieldCellMethod_titleRectForBounds: (NSRect)aRect
{
  typedef NSRect (*TitleRectIMP)(id, SEL, NSRect);
  TitleRectIMP originalIMP = (TitleRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextFieldCell class]);
  NSTextFieldCell *cell = (NSTextFieldCell *)self;
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSRect titleRect = (originalIMP != NULL) ? originalIMP(self, _cmd, aRect) : aRect;
  NSFont *font = WinUIThemeResolvedEditorFont(theme, cell);
  NSDictionary *attributes = [NSDictionary dictionaryWithObject: font
                                                         forKey: NSFontAttributeName];
  NSSize titleSize = [@"Ag" sizeWithAttributes: attributes];

  /* Labels (text fields without a bezel or border) whose text needs more
     than one line (line breaks, or a wrapping cell too narrow for it) keep
     the full rect; centring them on one line showed only their first line,
     e.g. an NSAlert's informative text. Only when the frame has room for a
     second line: a one-line label that's too long stays centred. Cells drawn
     by table and header views stay single-line. A line is measured in the
     label's own font: the editor font's was taller than a smaller label's
     (a 12pt description wrapped to 2 x 17 = 34pt failed a 2 x 19 test),
     so the label was centred and drew only its first line. */
  if ([cell isBezeled] == NO && [cell isBordered] == NO
      && [[cell controlView] isKindOfClass: [NSTextField class]])
    {
      NSString *string = [cell stringValue];
      NSFont *labelFont = [cell font];
      CGFloat lineHeight = (labelFont != nil)
        ? [@"Ag" sizeWithAttributes: [NSDictionary dictionaryWithObject: labelFont
                                                                  forKey: NSFontAttributeName]].height
        : titleSize.height;
      BOOL hasBreaks = ([string rangeOfCharacterFromSet:
                          [NSCharacterSet newlineCharacterSet]].location != NSNotFound);
      BOOL overflows = ([cell wraps]
                        && [[cell attributedStringValue] size].width > NSWidth(titleRect));

      if ((hasBreaks || overflows) && NSHeight(aRect) >= 2.0 * lineHeight - 1.0)
        {
          return titleRect;
        }
      /* Lines in a smaller font are lower than the label's own: AIManager's
         "Also set on the command:" with its JSON in a 0.95 monospaced font
         wrapped to 32.6pt in a 33pt label, under two 13pt lines (34.6), so
         it was centred and lost the line naming the sandbox bypass. Such a
         label keeps the full rect when the text's own height fits. */
      if (hasBreaks || overflows)
        {
          CGFloat textHeight = [[cell attributedStringValue]
            boundingRectWithSize: NSMakeSize(NSWidth(titleRect), 1e6)
                         options: NSStringDrawingUsesLineFragmentOrigin].size.height;

          if (textHeight > 1.3 * lineHeight && NSHeight(aRect) >= textHeight - 1.0)
            {
              return titleRect;
            }
        }
    }

  /* A label is drawn in its own font, so it's centred by that font's line
     too. The editor font is at least 13pt: smaller text (a caption, a
     badge's count) sat 1 to 3pt high, and a 9pt glyph in a label its own
     size lost its top. The line is measured with the label's own text: an
     icon font has no letters, and "Ag" took another font's taller line. */
  if ([cell isBezeled] == NO && [cell isBordered] == NO && [cell isEditable] == NO
      && [cell font] != nil && [[cell font] pointSize] < [font pointSize])
    {
      NSString *line = [cell stringValue];

      if ([line length] == 0 || [line rangeOfCharacterFromSet:
            [NSCharacterSet newlineCharacterSet]].location != NSNotFound)
        {
          line = @"Ag";
        }
      titleSize = [line sizeWithAttributes: [NSDictionary dictionaryWithObject: [cell font]
                                                                        forKey: NSFontAttributeName]];
    }

  /* Header cells call themselves bezeled, but -tableHeaderCellDrawingRectForBounds:
     already insets their titles; the read-only field's inset would double it. */
  if (([cell isBezeled] || [cell isBordered])
      && [cell isKindOfClass: [NSTableHeaderCell class]] == NO)
    {
      BOOL readonlyField = ([cell isEditable] == NO && [cell isSelectable] == NO);
      CGFloat horizontalInset = readonlyField ? 12.0 : 7.0;

      titleRect.origin.x += horizontalInset;
      titleRect.size.width -= (horizontalInset * 2.0);
    }

  /* Table and outline rows: text 12pt in from the column's edge, as the
     headers' titles, clear of the selection pill (#43). The cell starts
     half the intercell spacing in, none in a table built in code (#28). */
  if ([cell isBezeled] == NO && [cell isBordered] == NO
      && [[cell controlView] isKindOfClass: [NSTableView class]])
    {
      CGFloat inset = MAX(0.0, 12.0 - [(NSTableView *)[cell controlView] intercellSpacing].width / 2.0);

      titleRect.origin.x += inset;
      titleRect.size.width = MAX(0.0, titleRect.size.width - inset);
    }

  titleRect.origin.y = aRect.origin.y + floor((aRect.size.height - titleSize.height) / 2.0);
  titleRect.size.height = ceil(titleSize.height);

  /* A TextBox keeps its text, and the field editor's background, off its
     border and focus underline, however large Windows' text size makes the
     font (#44). */
  if (([cell isBezeled] || [cell isBordered])
      && [cell isKindOfClass: [NSTableHeaderCell class]] == NO
      && NSHeight(titleRect) > NSHeight(aRect) - 4.0)
    {
      titleRect.origin.y = aRect.origin.y + 2.0;
      titleRect.size.height = MAX(0.0, NSHeight(aRect) - 4.0);
    }

  return titleRect;
}

/* An edited field with a placeholder is drawn again as its text changes,
   so the placeholder under the editor goes with the first character and
   comes back when the text is deleted (#102). */
- (void) _overrideNSTextFieldMethod_textDidChange: (NSNotification *)notification
{
  typedef void (*TextDidChangeIMP)(id, SEL, NSNotification *);
  TextDidChangeIMP originalIMP = (TextDidChangeIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextField class]);
  NSTextField *field = (NSTextField *)self;
  id cell = [field cell];

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, notification);
    }
  if (WinUIThemeActiveTheme() != nil && [cell isKindOfClass: [NSTextFieldCell class]]
      && ([cell placeholderString] != nil || [cell placeholderAttributedString] != nil))
    {
      [field setNeedsDisplay: YES];
    }
}

/* Focus coming and going redraws the whole TextBox, its focused fill and
   accent underline: libs-gui redraws only the field editor it adds, so
   the border stayed as it was before focus came. A field focused from
   the window's first responder or by Tab kept a grey underline (App
   Starter, workforce-winqa 2026-12-04); one left kept its accent. */
- (void) _overrideNSTextFieldMethod_selectText: (id)sender
{
  typedef void (*SelectTextIMP)(id, SEL, id);
  SelectTextIMP originalIMP = (SelectTextIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextField class]);

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, sender);
    }
  if (WinUIThemeActiveTheme() != nil)
    {
      [(NSView *)self setNeedsDisplay: YES];
    }
}

- (void) _overrideNSTextFieldMethod_textDidEndEditing: (NSNotification *)notification
{
  typedef void (*TextDidEndEditingIMP)(id, SEL, NSNotification *);
  TextDidEndEditingIMP originalIMP
    = (TextDidEndEditingIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextField class]);

  if (WinUIThemeActiveTheme() != nil)
    {
      [(NSView *)self setNeedsDisplay: YES];
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, notification);
    }
}

- (NSText *) _overrideNSTextFieldCellMethod_setUpFieldEditorAttributes: (NSText *)textObject
{
  typedef NSText *(*SetUpFieldEditorAttributesIMP)(id, SEL, NSText *);
  SetUpFieldEditorAttributesIMP originalIMP
    = (SetUpFieldEditorAttributesIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextFieldCell class]);
  NSTextFieldCell *cell = (NSTextFieldCell *)self;
  NSText *editor = textObject;
  WinUITheme *theme = WinUIThemeActiveTheme();

  if (originalIMP != NULL)
    {
      editor = originalIMP(self, _cmd, textObject);
    }

  if (theme != nil)
    {
      WinUIThemeApplyEditorFont(theme, cell, editor);
      if (WinUIThemeTextFieldUsesChromeFill(cell))
        {
          [editor setBackgroundColor: WinUIThemeTextBoxFillColorOver(theme,
                                       WinUIThemeTextBoxSurface(theme, [cell controlView]), YES, NO, YES)];
          /* The chrome's focused fill shows through, and the placeholder
             the cell draws under an empty editor (#102). */
          if ([cell placeholderString] != nil || [cell placeholderAttributedString] != nil)
            {
              [editor setDrawsBackground: NO];
            }
        }
    }
  return editor;
}

/* A multi-line TextBox, a text view in a bezelled scroll view: the
   theme draws the TextBox's fill and border round the scroll view, and
   the text view and its clip view painted their own background, the
   window's textBackgroundColor, over the fill: a darker rectangle inside
   the box in dark, a greyer one in light (Trellis's textarea, aimanager-
   next-windows #9011485; QuirkProbe textview-textbox-fill). They paint
   the TextBox's fill instead, unless the app chose a colour. nil when
   the view keeps its own. */
static NSColor *
WinUIThemeTextViewBoxFill(NSView *view, NSColor *own)
{
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSScrollView *scrollView = nil;

  if (theme == nil || (own != nil && [own isEqual: [NSColor textBackgroundColor]] == NO))
    {
      return nil;
    }
  if ([view isKindOfClass: [NSClipView class]])
    {
      if ([[view superview] isKindOfClass: [NSScrollView class]]
          && [(NSScrollView *)[view superview] contentView] == (NSClipView *)view)
        {
          scrollView = (NSScrollView *)[view superview];
        }
    }
  else
    {
      scrollView = [view enclosingScrollView];
      if ([scrollView documentView] != view)
        {
          scrollView = nil;
        }
    }
  if (scrollView == nil || WinUIThemeUsesInputBorder([scrollView borderType], scrollView) == NO)
    {
      return nil;
    }
  return WinUIThemeTextBoxFillForScrollView(theme, scrollView);
}

- (void) _overrideNSTextViewMethod_drawViewBackgroundInRect: (NSRect)rect
{
  typedef void (*DrawBackgroundIMP)(id, SEL, NSRect);
  DrawBackgroundIMP originalIMP = (DrawBackgroundIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextView class]);
  NSTextView *textView = (NSTextView *)self;
  NSColor *fill = [textView drawsBackground]
    ? WinUIThemeTextViewBoxFill(textView, [textView backgroundColor]) : nil;

  if (fill != nil)
    {
      [fill set];
      NSRectFill(rect);
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, rect);
    }
}

/* The caret blinking off fills its place with the background colour. */
- (void) _overrideNSTextViewMethod_drawInsertionPointInRect: (NSRect)rect
                                                      color: (NSColor *)color
                                                   turnedOn: (BOOL)flag
{
  typedef void (*InsertionIMP)(id, SEL, NSRect, NSColor *, BOOL);
  InsertionIMP originalIMP = (InsertionIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextView class]);
  NSTextView *textView = (NSTextView *)self;
  NSColor *fill = (flag == NO && [textView window] != nil)
    ? WinUIThemeTextViewBoxFill(textView, [textView backgroundColor]) : nil;

  if (fill != nil)
    {
      [fill set];
      NSRectFill(rect);
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, rect, color, flag);
    }
}

- (void) _overrideNSClipViewMethod_drawRect: (NSRect)rect
{
  typedef void (*DrawRectIMP)(id, SEL, NSRect);
  DrawRectIMP originalIMP = (DrawRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSClipView class]);
  NSClipView *clip = (NSClipView *)self;
  NSColor *fill = [clip drawsBackground]
    ? WinUIThemeTextViewBoxFill(clip, [clip backgroundColor]) : nil;

  if (fill != nil)
    {
      [fill set];
      NSRectFill(rect);
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, rect);
    }
}

/* A bezelled field's own background (textBackgroundColor, the window's)
   would cover the TextBox fill: the chrome's fill shows instead, unless
   the app chose a colour. */
- (void) _overrideNSTextFieldCellMethod__drawBackgroundWithFrame: (NSRect)cellFrame
                                                          inView: (NSView *)controlView
{
  typedef void (*DrawBackgroundIMP)(id, SEL, NSRect, NSView *);
  DrawBackgroundIMP originalIMP = (DrawBackgroundIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTextFieldCell class]);

  if (WinUIThemeActiveTheme() != nil && WinUIThemeTextFieldUsesChromeFill((NSTextFieldCell *)self))
    {
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, cellFrame, controlView);
    }
}

- (void) _overrideNSTextFieldCellMethod_drawInteriorWithFrame: (NSRect)cellFrame
                                                       inView: (NSView *)controlView
{
  NSTextFieldCell *cell = (NSTextFieldCell *)self;

  if ([cell _inEditing])
    {
      /* WinUI's TextBox keeps its placeholder behind the caret until the
         first character (#102); GNUstep drew none while editing. */
      NSText *editor = [controlView isKindOfClass: [NSControl class]]
        ? [(NSControl *)controlView currentEditor] : nil;
      NSAttributedString *placeholder = [cell placeholderAttributedString];

      if ([placeholder length] == 0 && [[cell placeholderString] length] > 0)
        {
          NSMutableDictionary *attributes = [NSMutableDictionary dictionary];

          if ([cell font] != nil)
            {
              [attributes setObject: [cell font] forKey: NSFontAttributeName];
            }
          [attributes setObject: WinUIThemePlaceholderTextColor(WinUIThemeActiveTheme())
                         forKey: NSForegroundColorAttributeName];
          placeholder = AUTORELEASE([[NSAttributedString alloc] initWithString: [cell placeholderString]
                                                                    attributes: attributes]);
        }
      if (editor != nil && [[editor string] length] == 0 && [placeholder length] > 0
          && WinUIThemeActiveTheme() != nil && WinUIThemeTextFieldUsesChromeFill(cell))
        {
          /* libs-gui wraps a scrolling field's editor in a clip view,
             which would cover it too. */
          if ([[editor superview] isKindOfClass: [NSClipView class]]
              && [(NSClipView *)[editor superview] drawsBackground])
            {
              [(NSClipView *)[editor superview] setDrawsBackground: NO];
            }
          WinUIThemeDrawAttributedStringWithEditorLayout(cell, placeholder,
                                                         [cell titleRectForBounds: cellFrame],
                                                         controlView);
        }
      [cell _drawEditorWithFrame: cellFrame inView: controlView];
      return;
    }

  {
    NSAttributedString *string = [cell _drawAttributedString];
    NSColor *rowColor = WinUIThemeSelectedRowTextColor(controlView);

    /* An empty field's placeholder: libs-gui draws it in the disabled
       text colour, which is fainter than WinUI's. An attributed
       placeholder keeps the app's own colours. */
    if ([cell isEnabled] && [string length] > 0 && [[cell stringValue] length] == 0
        && [[cell placeholderAttributedString] length] == 0
        && [[cell placeholderString] isEqualToString: [string string]])
      {
        NSMutableAttributedString *recoloured = AUTORELEASE([string mutableCopy]);

        [recoloured addAttribute: NSForegroundColorAttributeName
                           value: WinUIThemePlaceholderTextColor(WinUIThemeActiveTheme())
                           range: NSMakeRange(0, [recoloured length])];
        string = recoloured;
      }

    /* A selected row in high contrast: its text in HighlightText (#66). */
    if (rowColor != nil && [string length] > 0)
      {
        NSMutableAttributedString *recoloured = AUTORELEASE([string mutableCopy]);

        [recoloured addAttribute: NSForegroundColorAttributeName value: rowColor
                           range: NSMakeRange(0, [recoloured length])];
        string = recoloured;
      }
    WinUIThemeDrawAttributedStringWithEditorLayout(cell, string,
                                                   [cell titleRectForBounds: cellFrame],
                                                   controlView);
  }
}

- (void) _overrideNSSegmentedCellMethod_drawSegment: (NSInteger)segmentIndex
                                            inFrame: (NSRect)frame
                                           withView: (NSView *)view
{
  typedef void (*DrawSegmentIMP)(id, SEL, NSInteger, NSRect, NSView *);
  DrawSegmentIMP originalIMP = (DrawSegmentIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSegmentedCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSSegmentedCell *cell = (NSSegmentedCell *)self;
  NSString *label = [cell labelForSegment: segmentIndex];
  NSImage *segmentImage = [cell imageForSegment: segmentIndex];
  BOOL selected = NO;
  GSThemeControlState state;
  BOOL roundedLeft = (segmentIndex == 0);
  BOOL roundedRight = (segmentIndex == ([cell segmentCount] - 1));
  NSView *controlView = [cell controlView];
  /* -setEnabled: on the control disables the cell, not its segments. */
  BOOL enabled = ([cell isEnabled] && [cell isEnabledForSegment: segmentIndex]);

  if ([cell trackingMode] == NSSegmentSwitchTrackingSelectOne)
    {
      selected = ([cell selectedSegment] == segmentIndex);
    }
  else
    {
      selected = [cell isSelectedForSegment: segmentIndex];
    }

  if (theme != nil && WinUIThemeSegmentedIsSelectorBar(cell))
    {
      NSView *bar = (controlView != nil) ? controlView : view;

      WinUIThemeDrawSelectorBarItem(theme, cell, segmentIndex, [bar bounds], bar, selected, enabled);
      return;
    }

  WinUIThemeUpdateSegmentFrame(cell, segmentIndex, frame);
  if (enabled == NO)
    {
      state = GSThemeDisabledState;
    }
  else
    {
      state = selected ? GSThemeSelectedState : GSThemeNormalState;
    }

  if (theme == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, segmentIndex, frame, view);
        }
      return;
    }

  [theme drawSegmentedControlSegment: cell
                           withFrame: frame
                              inView: (controlView != nil) ? controlView : view
                               style: [cell segmentStyle]
                               state: state
                         roundedLeft: roundedLeft
                        roundedRight: roundedRight];

  if ([label length] > 0)
    {
      WinUIThemeDrawSegmentedLabel(cell,
                                   theme,
                                   label,
                                   frame,
                                   selected,
                                   enabled,
                                   roundedLeft,
                                   roundedRight);
    }

  WinUIThemeDrawSegmentedImage(segmentImage,
                               frame,
                               (controlView != nil) ? controlView : view,
                               enabled, nil);
}

/* An icon menu button: a pull-down with no arrow whose title item is an
   image and no text (Trellis's kind="menu" with only an icon). The theme
   lays out every other pop-up as a title and a chevron, with -imagePosition
   answering NSNoImage for its cell, so this doesn't ask it. */
BOOL
WinUIThemeIsIconMenuButton(NSPopUpButtonCell *cell)
{
  return [cell pullsDown] && [cell arrowPosition] == NSPopUpNoArrow
    && [[cell menuItem] image] != nil && [[[cell menuItem] title] length] == 0;
}

- (void) _overrideNSPopUpButtonCellMethod_drawInteriorWithFrame: (NSRect)cellFrame
                                                         inView: (NSView *)controlView
{
  typedef void (*DrawInteriorIMP)(id, SEL, NSRect, NSView *);
  DrawInteriorIMP originalIMP = (DrawInteriorIMP)WinUIThemeOriginalMethod(_cmd, self, [NSPopUpButtonCell class]);
  NSPopUpButtonCell *cell = (NSPopUpButtonCell *)self;
  WinUITheme *theme = WinUIThemeActiveTheme();
  id menuItem = nil;
  NSImage *arrowImage = nil;
  NSImage *savedArrowImage = nil;
  NSFont *originalFont = [cell font];
  NSFont *popupFont = nil;
  NSView *savedControlView = nil;
  NSPopUpArrowPosition originalArrowPosition = NSPopUpNoArrow;
  BOOL restoreArrowPosition = NO;

  if (theme == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, cellFrame, controlView);
        }
      return;
    }

  if (WinUIThemeIsIconMenuButton(cell))
    {
      NSImage *icon = [[cell menuItem] image];
      NSSize size = [icon size];

      [icon drawInRect: NSMakeRect(floor(NSMidX(cellFrame) - size.width / 2.0),
                                   floor(NSMidY(cellFrame) - size.height / 2.0),
                                   size.width, size.height)
              fromRect: NSZeroRect
             operation: NSCompositeSourceOver
              fraction: [cell isEnabled] ? 1.0 : 0.36 /* TextFillColorDisabled's alpha */
        respectFlipped: YES
                 hints: nil];
      return;
    }

  popupFont = WinUIThemePreferredControlFont(theme, originalFont, NO);

  /* The swaps below are undone after the draw, but -setFont: and the other
     setters tell the control view to redisplay (-updateCell:), which marked
     the pop-up and its container for another draw every time it drew
     (#194).  Detach the cell from its view while it swaps and restores. */
  savedControlView = [cell controlView];
  [cell setControlView: nil];

  if ([cell respondsToSelector: @selector(menuItem)])
    {
      menuItem = [(id)cell menuItem];
    }
  if ([cell respondsToSelector: NSSelectorFromString(@"_currentArrowImage")])
    {
      arrowImage = [(id)cell performSelector: NSSelectorFromString(@"_currentArrowImage")];
    }
  if ([cell respondsToSelector: @selector(arrowPosition)])
    {
      originalArrowPosition = [cell arrowPosition];
      restoreArrowPosition = YES;
      [cell setArrowPosition: NSPopUpNoArrow];
    }
  WinUIThemePopUpDrawsChevron = (restoreArrowPosition == NO || originalArrowPosition != NSPopUpNoArrow);
  /* libs-gui's arrow is drawn as the item's image; the theme draws its
     own chevron. An item with an image of its own (an icon menu button's
     "more") keeps it. It used to be hidden, leaving the button empty. */
  if ([cell respondsToSelector: @selector(setImagePosition:)]
      && (menuItem == nil || [menuItem image] == nil || [menuItem image] == arrowImage))
    {
      [(id)cell setImagePosition: NSNoImage];
    }
  if (menuItem != nil
      && [menuItem respondsToSelector: @selector(image)]
      && [menuItem respondsToSelector: @selector(setImage:)]
      && [menuItem image] == arrowImage)
    {
      savedArrowImage = RETAIN([menuItem image]);
      [menuItem setImage: nil];
    }
  if (popupFont != nil)
    {
      [cell setFont: popupFont];
    }

  [cell setControlView: savedControlView];
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, cellFrame, controlView);
    }
  [cell setControlView: nil];

  if (savedArrowImage != nil)
    {
      [menuItem setImage: savedArrowImage];
      RELEASE(savedArrowImage);
    }
  if (restoreArrowPosition)
    {
      [cell setArrowPosition: originalArrowPosition];
    }
  WinUIThemePopUpDrawsChevron = YES;
  if (popupFont != nil)
    {
      [cell setFont: originalFont];
    }
  [cell setControlView: savedControlView];
}

- (NSRect) _overrideNSPopUpButtonCellMethod_titleRectForBounds: (NSRect)aRect
{
  typedef NSRect (*TitleRectIMP)(id, SEL, NSRect);
  TitleRectIMP originalIMP = (TitleRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSPopUpButtonCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSRect rect = (originalIMP != NULL) ? originalIMP(self, _cmd, aRect) : aRect;

  if (theme == nil)
    {
      return rect;
    }

  {
    CGFloat leftInset = MAX(12.0, rect.origin.x - aRect.origin.x);
    CGFloat rightInset = WinUIThemeComboBoxGlyphInset + 12.0;
    CGFloat rightEdge = NSMaxX(aRect) - rightInset;

    rect.origin.x = aRect.origin.x + leftInset;
    rect.size.width = MAX(0.0, rightEdge - rect.origin.x);
  }

  return rect;
}

- (void) _overrideNSPopUpButtonCellMethod_drawTitleWithFrame: (NSRect)cellFrame
                                                      inView: (NSView *)controlView
{
  typedef void (*DrawTitleIMP)(id, SEL, NSRect, NSView *);
  DrawTitleIMP originalIMP = (DrawTitleIMP)WinUIThemeOriginalMethod(_cmd, self, [NSPopUpButtonCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSPopUpButtonCell *cell = (NSPopUpButtonCell *)self;
  NSString *title = nil;
  NSMutableDictionary *attributes = nil;
  NSFont *font = nil;
  NSAttributedString *attributedTitle = nil;
  NSRect drawRect = NSZeroRect;
  NSRect titleRect = NSZeroRect;
  NSSize titleSize = NSZeroSize;
  BOOL enabled = [(NSCell *)self isEnabled];
  NSColor *textColor = nil;

  if (theme == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, cellFrame, controlView);
        }
      return;
    }

  /* Image only, with an image to show (an icon menu button): no title, as
     libs-gui's menu item cell draws none. */
  if ([cell imagePosition] == NSImageOnly && [[cell menuItem] image] != nil)
    {
      return;
    }
  title = WinUIThemePopupDisplayString(cell);
  if ([title length] == 0)
    {
      return;
    }

  attributes = WinUIThemeMutableTypingAttributes(cell);
  font = WinUIThemePreferredControlFont(theme,
                                        [attributes objectForKey: NSFontAttributeName],
                                        NO);
  if (font != nil)
    {
      [attributes setObject: font forKey: NSFontAttributeName];
    }

  textColor = enabled
    ? WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor])
    : WinUIThemeColorFromTheme(theme,
                               @"disabledControlTextColor",
                               [NSColor disabledControlTextColor]);
  [attributes setObject: textColor forKey: NSForegroundColorAttributeName];

  drawRect = NSInsetRect(NSIntegralRect(cellFrame), 1.0, 1.0);
  titleRect = NSIntegralRect(cellFrame);
  titleRect.origin.x += WinUIThemePopupTitleLeading;
  titleRect.size.width = MAX(0.0, titleRect.size.width
                                    - WinUIThemePopupTitleLeading - WinUIThemePopupTitleTrailing);
  titleSize = [title sizeWithAttributes: attributes];
  titleRect.origin.y = floor(NSMidY(drawRect) - (titleSize.height / 2.0));
  titleRect.size.height = ceil(titleSize.height) + 1.0;
  attributedTitle = AUTORELEASE([[NSAttributedString alloc] initWithString: title
                                                                attributes: attributes]);

  if ([cell _shouldShortenStringForRect: titleRect
                                   size: titleSize
                                 length: [title length]])
    {
      [cell _drawAttributedText: attributedTitle inFrame: titleRect];
    }
  else
    {
      [attributedTitle drawAtPoint: titleRect.origin];
    }

  RELEASE(attributes);
}

/* As wide as -drawTitleWithFrame:inView: needs for the longest item (#14).
   libs-gui leaves room for its arrow image, which the theme replaces with
   a wider chevron, so a pop-up sized to fit cut its title. */
- (NSSize) _overrideNSPopUpButtonCellMethod_cellSize
{
  typedef NSSize (*CellSizeIMP)(id, SEL);
  CellSizeIMP originalIMP = (CellSizeIMP)WinUIThemeOriginalMethod(_cmd, self, [NSPopUpButtonCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSPopUpButtonCell *cell = (NSPopUpButtonCell *)self;
  NSSize size = (originalIMP != NULL) ? originalIMP(self, _cmd) : NSZeroSize;
  NSMutableDictionary *attributes = nil;
  NSFont *font = nil;
  NSArray *titles = nil;
  NSEnumerator *enumerator = nil;
  NSString *title = nil;
  CGFloat widest = 0.0;

  if (theme == nil)
    {
      return size;
    }
  /* The icon in WinUI's ButtonPadding (11,5,11,6), not room for the
     longest item and a chevron. */
  if (WinUIThemeIsIconMenuButton(cell))
    {
      NSSize icon = [[[cell menuItem] image] size];

      return NSMakeSize(icon.width + 22.0, MAX(size.height, icon.height + 11.0));
    }

  attributes = WinUIThemeMutableTypingAttributes(cell);
  font = WinUIThemePreferredControlFont(theme, [attributes objectForKey: NSFontAttributeName], NO);
  if (font != nil)
    {
      [attributes setObject: font forKey: NSFontAttributeName];
    }
  titles = ([cell numberOfItems] > 0) ? [cell itemTitles]
    : [NSArray arrayWithObject: ([cell title] != nil ? [cell title] : @"")];
  enumerator = [titles objectEnumerator];
  while ((title = [enumerator nextObject]) != nil)
    {
      widest = MAX(widest, [title sizeWithAttributes: attributes].width);
    }
  RELEASE(attributes);

  size.width = ceil(widest) + WinUIThemePopupTitleLeading + WinUIThemePopupTitleTrailing
    + WinUIThemeCellHorizontalMargins(cell);
  /* As tall as a Button (#86): WinUI's ComboBox and DropDownButton are
     32px at standard density, but libs-gui measured the text, so a pop-up
     laid out from -cellSize stood 26px beside 32px buttons and fields
     (the Trellis pack check's settings screen). */
  if ([cell isBordered])
    {
      size.height = MAX(size.height, WinUIThemeButtonHeightForFont(theme, font));
    }
  return size;
}

- (NSImage *) _overrideNSPopUpButtonCellMethod__currentArrowImage
{
  WinUITheme *theme = WinUIThemeActiveTheme();

  if (theme != nil)
    {
      return nil;
    }

  {
    typedef id (*CurrentArrowImageIMP)(id, SEL);
    CurrentArrowImageIMP originalIMP = (CurrentArrowImageIMP)WinUIThemeOriginalMethod(_cmd, self, [NSPopUpButtonCell class]);

    if (originalIMP != NULL)
      {
        return originalIMP(self, _cmd);
      }
  }

  return nil;
}

- (void) _overrideNSPopUpButtonCellMethod_drawImageWithFrame: (NSRect)imageFrame
                                                      inView: (NSView *)controlView
{
  typedef void (*DrawImageIMP)(id, SEL, NSRect, NSView *);
  DrawImageIMP originalIMP = (DrawImageIMP)WinUIThemeOriginalMethod(_cmd, self, [NSPopUpButtonCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();

  if (theme != nil
      && [self respondsToSelector: @selector(imagePosition)]
      && [(id)self imagePosition] == NSImageRight)
    {
      return;
    }

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, imageFrame, controlView);
    }
}

/* WinUI's AutoSuggestBox (#9): one TextBox, the text, then the delete
   button (only with text), then the query button at the trailing edge.
   libs-gui put the search button before the field and drew the bezel
   round the text alone, leaving both buttons outside it. */
static const CGFloat WinUIThemeSearchQueryWidth = 32.0;
static const CGFloat WinUIThemeSearchDeleteWidth = 28.0;

- (NSRect) _overrideNSSearchFieldCellMethod_searchButtonRectForBounds: (NSRect)rect
{
  typedef NSRect (*RectIMP)(id, SEL, NSRect);
  RectIMP originalIMP = (RectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSearchFieldCell class]);

  if (WinUIThemeActiveTheme() == nil)
    {
      return originalIMP != NULL ? originalIMP(self, _cmd, rect) : rect;
    }
  return NSMakeRect(NSMaxX(rect) - WinUIThemeSearchQueryWidth, NSMinY(rect),
                    MIN(WinUIThemeSearchQueryWidth, NSWidth(rect)), NSHeight(rect));
}

- (NSRect) _overrideNSSearchFieldCellMethod_cancelButtonRectForBounds: (NSRect)rect
{
  typedef NSRect (*RectIMP)(id, SEL, NSRect);
  RectIMP originalIMP = (RectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSearchFieldCell class]);

  if (WinUIThemeActiveTheme() == nil)
    {
      return originalIMP != NULL ? originalIMP(self, _cmd, rect) : rect;
    }
  return NSMakeRect(NSMaxX(rect) - WinUIThemeSearchQueryWidth - WinUIThemeSearchDeleteWidth,
                    NSMinY(rect), WinUIThemeSearchDeleteWidth, NSHeight(rect));
}

- (NSRect) _overrideNSSearchFieldCellMethod_searchTextRectForBounds: (NSRect)rect
{
  typedef NSRect (*RectIMP)(id, SEL, NSRect);
  RectIMP originalIMP = (RectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSearchFieldCell class]);

  if (WinUIThemeActiveTheme() == nil)
    {
      return originalIMP != NULL ? originalIMP(self, _cmd, rect) : rect;
    }
  rect.size.width = MAX(0.0, NSWidth(rect) - WinUIThemeSearchQueryWidth - WinUIThemeSearchDeleteWidth);
  return rect;
}

/* The delete button while typing: libs-gui empties the cell's string but
   not the field editor's, so the text stayed. */
- (void) _overrideNSSearchFieldCellMethod_clearSearch: (id)sender
{
  typedef void (*ClearIMP)(id, SEL, id);
  ClearIMP originalIMP = (ClearIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSearchFieldCell class]);
  NSText *editor = [[NSApp keyWindow] fieldEditor: NO forObject: nil];

  /* Only the editor editing this field. */
  if ([[editor delegate] isKindOfClass: [NSControl class]] == NO
      || [(NSControl *)[editor delegate] cell] != self)
    {
      editor = nil;
    }

  if (editor != nil && WinUIThemeActiveTheme() != nil)
    {
      [editor setString: @""];
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, sender);
    }
}

- (void) _overrideNSSearchFieldCellMethod_drawWithFrame: (NSRect)cellFrame
                                                 inView: (NSView *)controlView
{
  typedef void (*DrawIMP)(id, SEL, NSRect, NSView *);
  DrawIMP originalIMP = (DrawIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSearchFieldCell class]);
  NSSearchFieldCell *cell = (NSSearchFieldCell *)self;
  WinUITheme *theme = WinUIThemeActiveTheme();

  if (theme == nil || NSIsEmptyRect(cellFrame))
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, cellFrame, controlView);
        }
      return;
    }

  /* The cell records its control as NSActionCell's -drawWithFrame:inView:
     does, which this drawing replaces. Without it, -stringValue never asks
     the control to take the field editor's text, so in
     controlTextDidChange: it was a letter behind what was typed, and empty
     with sendsWholeSearchString, as Trellis sets it: AIManager's Ctrl+K
     list never narrowed (aimanager-next-windows, 2026-12-29). */
  if ([cell controlView] != controlView)
    {
      [cell setControlView: controlView];
    }
  if ([cell isBezeled] || [cell isBordered])
    {
      WinUIThemeDrawTextBoxChrome(theme, cellFrame, controlView, [cell isEnabled]);
    }
  [cell drawInteriorWithFrame: [cell searchTextRectForBounds: cellFrame] inView: controlView];
  if ([[cell stringValue] length] > 0 || ([controlView isKindOfClass: [NSControl class]]
                                          && [[[(NSControl *)controlView currentEditor] string] length] > 0))
    {
      [[cell cancelButtonCell] drawWithFrame: [cell cancelButtonRectForBounds: cellFrame] inView: controlView];
    }
  [[cell searchButtonCell] drawWithFrame: [cell searchButtonRectForBounds: cellFrame] inView: controlView];
}

- (void) _overrideNSComboBoxCellMethod_drawInteriorWithFrame: (NSRect)cellFrame
                                                      inView: (NSView *)controlView
{
  typedef void (*DrawInteriorIMP)(id, SEL, NSRect, NSView *);
  DrawInteriorIMP originalIMP = (DrawInteriorIMP)WinUIThemeOriginalMethod(_cmd, self, [NSComboBoxCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSComboBoxCell *cell = (NSComboBoxCell *)self;
  NSRect textRect = WinUIThemeComboBoxTextRect(cell, cellFrame);
  BOOL enabled = [(NSCell *)self isEnabled];
  NSString *displayString = WinUIThemeComboBoxDisplayString(cell);
  NSMutableDictionary *attributes = nil;
  NSSize textSize = NSZeroSize;
  NSFont *font = nil;

  if (theme == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, cellFrame, controlView);
        }
      return;
    }

  /* Where libs-gui's list window opens. */
  [cell setValue: [NSValue valueWithRect: cellFrame] forKey: @"_lastValidFrame"];

  if ([cell _inEditing])
    {
      NSRect editorFrame = cellFrame;

      editorFrame.size.width = MAX(0.0, NSWidth(cellFrame) - WinUIThemeComboBoxGlyphInset - 12.0);
      [cell _drawEditorWithFrame: editorFrame inView: controlView];
      WinUIThemeDrawComboBoxGlyph(theme, cellFrame, enabled);
      return;
    }

  if ([displayString length] > 0)
    {
      attributes = WinUIThemeMutableTypingAttributes(cell);
      font = WinUIThemePreferredControlFont(theme,
                                            [attributes objectForKey: NSFontAttributeName],
                                            NO);
      if (font != nil)
        {
          [attributes setObject: font forKey: NSFontAttributeName];
        }
      [attributes setObject: enabled
                                ? WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor])
                                : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor])
                     forKey: NSForegroundColorAttributeName];

      textSize = [displayString sizeWithAttributes: attributes];
      textRect.origin.y = floor(NSMidY(cellFrame) - (textSize.height / 2.0));
      textRect.size.height = ceil(textSize.height) + 1.0;
      {
        NSAttributedString *attributedString = AUTORELEASE([[NSAttributedString alloc]
          initWithString: displayString
              attributes: attributes]);

        if ([cell _shouldShortenStringForRect: textRect
                                         size: textSize
                                       length: [displayString length]])
          {
            [cell _drawAttributedText: attributedString inFrame: textRect];
          }
        else
          {
            [attributedString drawAtPoint: textRect.origin];
          }
      }
      RELEASE(attributes);
    }

  WinUIThemeDrawComboBoxGlyph(theme, cellFrame, enabled);
}

/* A non-editable combo box is WinUI's ComboBox: no text editor (libs-gui
   started one on focus, drawing an empty field and its "..." button). */
- (void) _overrideNSComboBoxCellMethod_selectWithFrame: (NSRect)aRect
                                                inView: (NSView *)controlView
                                                editor: (NSText *)textObj
                                              delegate: (id)anObject
                                                 start: (NSInteger)selStart
                                                length: (NSInteger)selLength
{
  typedef void (*SelectIMP)(id, SEL, NSRect, NSView *, NSText *, id, NSInteger, NSInteger);
  SelectIMP originalIMP = (SelectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSComboBoxCell class]);

  if (WinUIThemeActiveTheme() != nil && [(NSCell *)self isEditable] == NO)
    {
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, aRect, controlView, textObj, anObject, selStart, selLength);
    }
}

- (void) _overrideNSComboBoxCellMethod_editWithFrame: (NSRect)aRect
                                              inView: (NSView *)controlView
                                              editor: (NSText *)textObj
                                            delegate: (id)anObject
                                               event: (NSEvent *)theEvent
{
  typedef void (*EditIMP)(id, SEL, NSRect, NSView *, NSText *, id, NSEvent *);
  EditIMP originalIMP = (EditIMP)WinUIThemeOriginalMethod(_cmd, self, [NSComboBoxCell class]);

  if (WinUIThemeActiveTheme() != nil && [(NSCell *)self isEditable] == NO)
    {
      return;
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, aRect, controlView, textObj, anObject, theEvent);
    }
}

- (BOOL) _overrideNSComboBoxCellMethod_trackMouse: (NSEvent *)theEvent
                                           inRect: (NSRect)cellFrame
                                           ofView: (NSView *)controlView
                                     untilMouseUp: (BOOL)flag
{
  typedef BOOL (*TrackMouseIMP)(id, SEL, NSEvent *, NSRect, NSView *, BOOL);
  TrackMouseIMP originalIMP = (TrackMouseIMP)WinUIThemeOriginalMethod(_cmd, self, [NSComboBoxCell class]);
  NSPoint point = [controlView convertPoint: [theEvent locationInWindow] fromView: nil];
  BOOL nonEditableCombo = ([controlView isKindOfClass: [NSComboBox class]]
                           && [(NSComboBox *)controlView isEditable] == NO);
  NSRect themedButtonRect = WinUIThemeComboBoxButtonRect(cellFrame);
  NSComboBoxCell *cell = (NSComboBoxCell *)self;

  if ((nonEditableCombo && NSMouseInRect(point, cellFrame, [controlView isFlipped]))
      || NSMouseInRect(point, themedButtonRect, [controlView isFlipped]))
    {
      if ([(NSCell *)self isEnabled])
        {
          id buttonCell = [cell valueForKey: @"_buttonCell"];

          [cell _didClickWithinButton: cell];
          [(NSCell *)cell setHighlighted: NO];
          if ([buttonCell respondsToSelector: @selector(setHighlighted:)])
            {
              [buttonCell setHighlighted: NO];
            }
          [controlView setNeedsDisplay: YES];
          [controlView displayIfNeededIgnoringOpacity];
          return YES;
        }
    }

  if (originalIMP != NULL)
    {
      return originalIMP(self, _cmd, theEvent, cellFrame, controlView, flag);
    }

  return NO;
}

- (void) _overrideNSComboBoxCellMethod_highlight: (BOOL)flag
                                       withFrame: (NSRect)cellFrame
                                          inView: (NSView *)controlView
{
  NSComboBoxCell *cell = (NSComboBoxCell *)self;

  if ([(NSCell *)cell isHighlighted] != flag)
    {
      [(NSCell *)cell setHighlighted: flag];
      [cell drawWithFrame: cellFrame inView: controlView];
    }
}

- (BOOL) _overrideNSSegmentedCellMethod_trackMouse: (NSEvent *)theEvent
                                            inRect: (NSRect)cellFrame
                                            ofView: (NSView *)controlView
                                      untilMouseUp: (BOOL)flag
{
  typedef BOOL (*TrackMouseIMP)(id, SEL, NSEvent *, NSRect, NSView *, BOOL);
  TrackMouseIMP originalIMP = (TrackMouseIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSegmentedCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSSegmentedCell *cell = (NSSegmentedCell *)self;
  NSPoint point = [controlView convertPoint: [theEvent locationInWindow] fromView: nil];
  NSInteger hitIndex = NSNotFound;

  if (theme == nil || [cell trackingMode] != NSSegmentSwitchTrackingSelectOne)
    {
      if (originalIMP != NULL)
        {
          return originalIMP(self, _cmd, theEvent, cellFrame, controlView, flag);
        }
      return NO;
    }

  hitIndex = WinUIThemeSegmentIndexAtPoint(cell, cellFrame, point);
  if (hitIndex == NSNotFound || [cell isEnabledForSegment: hitIndex] == NO)
    {
      if (originalIMP != NULL)
        {
          return originalIMP(self, _cmd, theEvent, cellFrame, controlView, flag);
        }
      return NO;
    }

  /* A SelectorBar's item shows the press while it's held and is picked on
     a release over it, as WinUI's is and as a button; a release elsewhere
     leaves the selection. A Segmented control still picks as the button
     goes down. */
  if (WinUIThemeSegmentedIsSelectorBar(cell)
      && WinUIThemeTrackSelectorBarPress(cell, cellFrame, controlView, hitIndex) == NO)
    {
      return YES;
    }

  if ([controlView respondsToSelector: @selector(setSelectedSegment:)])
    {
      [(id)controlView setSelectedSegment: hitIndex];
    }
  else
    {
      [cell setSelectedSegment: hitIndex];
    }

  [controlView setNeedsDisplayInRect: cellFrame];

  if ([controlView isKindOfClass: [NSControl class]])
    {
      [(NSControl *)controlView sendAction: [cell action] to: [cell target]];
    }
  else
    {
      [NSApp sendAction: [cell action] to: [cell target] from: controlView];
    }

  return YES;
}

/* libs-gui 0.32's NSSwitch has no -initWithFrame:, so its _enabled ivar
   starts as NO and every switch made in code is disabled until the app
   calls -setEnabled: YES (later libs-gui sets it in -initWithFrame:). A
   control made with -initWithFrame: is enabled, as in Cocoa; switches
   decoded from a nib keep their archived NSEnabled. */
- (id) _overrideNSSwitchMethod_initWithFrame: (NSRect)frameRect
{
  typedef id (*InitWithFrameIMP)(id, SEL, NSRect);
  InitWithFrameIMP originalIMP
    = (InitWithFrameIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSwitch class]);
  id control = (originalIMP != NULL) ? originalIMP(self, _cmd, frameRect) : self;

  [control setEnabled: YES];
  return control;
}

/* Its -initWithCoder: leaves _enabled NO as well, unless a keyed archive
   holds NSEnabled, and a .gorm file never does: a switch laid out in Gorm
   (the WinUI palette's ToggleSwitch, #32) came up disabled. A decoded
   switch is enabled unless its archive says otherwise, as later libs-gui
   does. */
- (id) _overrideNSSwitchMethod_initWithCoder: (NSCoder *)coder
{
  typedef id (*InitWithCoderIMP)(id, SEL, NSCoder *);
  InitWithCoderIMP originalIMP
    = (InitWithCoderIMP)WinUIThemeOriginalMethod(_cmd, self, [NSSwitch class]);
  BOOL archivesEnabled = ([coder allowsKeyedCoding]
                          && [coder containsValueForKey: @"NSEnabled"]);
  id control = (originalIMP != NULL) ? originalIMP(self, _cmd, coder) : self;

  if (control != nil && !archivesEnabled)
    {
      [control setEnabled: YES];
    }
  return control;
}

- (void) _overrideNSButtonCellMethod_drawWithFrame: (NSRect)cellFrame
                                            inView: (NSView *)controlView
{
  typedef void (*DrawWithFrameIMP)(id, SEL, NSRect, NSView *);
  DrawWithFrameIMP originalIMP = (DrawWithFrameIMP)WinUIThemeOriginalMethod(_cmd, self, [NSButtonCell class]);
  NSButtonCell *cell = (NSButtonCell *)self;

  /* A check box or radio is all interior: no bezel. Sent through
     -drawInteriorWithFrame:inView: rather than drawn here, so a subclass
     that draws its own title (Trellis's wrapping check box draws the mark
     through the theme and the wrapped title itself) gets its say. */
  if (WinUIThemeActiveTheme() != nil
      && (WinUIThemeButtonCellIsCheckbox(cell) || WinUIThemeButtonCellIsRadio(cell)))
    {
      [cell drawInteriorWithFrame: cellFrame inView: controlView];
      return;
    }

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, cellFrame, controlView);
    }
}

/* libs-gui's toolbar separator image, at its size or a sized copy of it. */
static BOOL
WinUIThemeImageIsToolbarSeparator(NSImage *image)
{
  return [[image name] isEqualToString: @"common_ToolbarSeparatorItem"]
    || [[WinUIThemeSizedImageSource(image) name] isEqualToString: @"common_ToolbarSeparatorItem"];
}

/* libs-gui's ">>" for a toolbar's clipped items: a dark grey image that
   barely shows on a dark toolbar. */
static BOOL
WinUIThemeImageIsToolbarClippedItemsMark(NSImage *image)
{
  return [[image name] isEqualToString: @"common_ToolbarClippedItemsMark"]
    || [[WinUIThemeSizedImageSource(image) name] isEqualToString: @"common_ToolbarClippedItemsMark"];
}

- (void) _overrideNSButtonCellMethod_drawImage: (NSImage *)imageToDisplay
                                      withFrame: (NSRect)imageFrame
                                         inView: (NSView *)controlView
{
  typedef void (*DrawImageIMP)(id, SEL, NSImage *, NSRect, NSView *);
  DrawImageIMP originalIMP = (DrawImageIMP)WinUIThemeOriginalMethod(_cmd, self, [NSButtonCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  BOOL radio = (WinUIThemeButtonCellIsRadio((NSButtonCell *)self)
                || WinUIThemeButtonImageLooksLikeRadio(imageToDisplay));
  BOOL checkbox = (WinUIThemeButtonCellIsCheckbox((NSButtonCell *)self)
                   || WinUIThemeButtonImageLooksLikeSwitch(imageToDisplay));

  if (theme != nil && (checkbox || radio))
    {
      WinUIThemeDrawCheckboxOrRadioIndicator(theme,
                                             (NSButtonCell *)self,
                                             imageFrame,
                                             controlView,
                                             radio);
      return;
    }

  /* A toolbar separator as WinUI's AppBarSeparator: a 1px line in
     DividerStrokeColorDefault (the text colour in high contrast), 8px
     short of the item's top and foot. libs-gui drew a dashed image. */
  if (theme != nil && WinUIThemeImageIsToolbarSeparator(imageToDisplay))
    {
      NSRect span = (controlView != nil) ? [controlView bounds] : imageFrame;
      CGFloat margin = MIN(8.0, floor(NSHeight(span) / 4.0));

      [WinUIThemeDividerColor(theme) set];
      NSRectFill(NSMakeRect(floor(NSMidX(imageFrame)), NSMinY(span) + margin,
                            1.0, MAX(0.0, NSHeight(span) - 2.0 * margin)));
      return;
    }

  /* Template images in the colour of the title (#25), and the toolbar's
     ">>" as WinUI's CommandBar draws its overflow glyph:
     TextFillColorPrimary, so it reads in dark mode too. */
  if (theme != nil && (WinUIThemeImageIsTemplate(imageToDisplay)
                       || WinUIThemeImageIsToolbarClippedItemsMark(imageToDisplay)))
    {
      imageToDisplay = WinUIThemeTintedImage(imageToDisplay,
                                             WinUIThemeTemplateImageColor(theme,
                                                                          (NSButtonCell *)self,
                                                                          controlView));
    }

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, imageToDisplay, imageFrame, controlView);
    }
}

- (void) _overrideNSButtonCellMethod_drawInteriorWithFrame: (NSRect)cellFrame
                                                    inView: (NSView *)controlView
{
  typedef void (*DrawInteriorIMP)(id, SEL, NSRect, NSView *);
  DrawInteriorIMP originalIMP = (DrawInteriorIMP)WinUIThemeOriginalMethod(_cmd, self, [NSButtonCell class]);
  NSButtonCell *cell = (NSButtonCell *)self;
  WinUITheme *theme = WinUIThemeActiveTheme();

  if (theme == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, cellFrame, controlView);
        }
      return;
    }

  /* gui 0.32 displaces a pushed-in button's contents by a pixel, without
     asking the theme. */
  if ([GSTheme instancesRespondToSelector: @selector(buttonPushInOffsetForCell:)] == NO
      && [cell isHighlighted] && [cell isBordered])
    {
      NSInteger mask = [cell highlightsBy];

      if ([cell state] != NSOffState)
        {
          mask &= ~[cell showsStateBy];
        }
      if (mask & NSPushInCellMask)
        {
          cellFrame = NSOffsetRect(cellFrame, -1.0, [controlView isFlipped] ? -1.0 : 1.0);
        }
    }

  if (WinUIThemeDrawCheckboxOrRadioCell(cell, cellFrame, controlView) == NO)
    {
      BOOL defaultButton = NO;
      BOOL hasLegacyReturnImage = WinUIThemeButtonCellUsesLegacyReturnImage(cell);
      BOOL searchButton = WinUIThemeButtonCellUsesSearchImage(cell);
      BOOL cancelButton = WinUIThemeButtonCellUsesCancelImage(cell);
      BOOL hasCustomImage = ([cell image] != nil && hasLegacyReturnImage == NO);
      BOOL hasCustomAlternateImage = ([cell alternateImage] != nil
                                      && [cell alternateImage] != [NSImage imageNamed: @"common_retH"]);
      BOOL enabled = [cell isEnabled];
      /* High contrast's buttons are ButtonFace with ButtonText (#45). */
      BOOL contrastButton = ([[theme settings] highContrastEnabled] && [cell isBordered]);
      NSColor *textColor = enabled
        ? WinUIThemeColorFromTheme(theme, contrastButton ? @"buttonTextColor" : @"labelColor",
                                   [NSColor controlTextColor])
        : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);
      NSRect titleRect = WinUIThemeButtonTitleRect(cell, cellFrame);

      if (searchButton || cancelButton)
        {
          NSColor *glyphColor = enabled
            ? WinUIThemeColorFromTheme(theme, @"secondaryLabelColor", [NSColor controlTextColor])
            : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);

          /* Pressed: SubtleFillColorTertiary behind the glyph. */
          if ([cell isHighlighted] && enabled)
            {
              BOOL dark = [[theme settings] prefersDarkAppearance];
              NSRect pressedRect = WinUIThemeCenteredRect(cellFrame,
                                                          MIN(NSWidth(cellFrame) - 4.0, 24.0),
                                                          MIN(NSHeight(cellFrame) - 6.0, 24.0));

              [WinUIThemeColorWithAlpha(dark ? [NSColor whiteColor] : [NSColor blackColor],
                                        dark ? 0.04 : 0.024) set];
              [WinUIThemeRoundedPath(pressedRect, WinUIThemeControlCornerRadius(theme)) fill];
            }
          if (searchButton)
            {
              WinUIThemeDrawSearchGlyph(WinUIThemeCenteredRect(cellFrame, 18.0, 18.0), glyphColor);
            }
          else
            {
              WinUIThemeDrawCrossGlyph(WinUIThemeCenteredRect(cellFrame, 10.0, 10.0), glyphColor);
            }
          return;
        }

      if (hasCustomImage || hasCustomAlternateImage)
        {
          if (originalIMP != NULL)
            {
              originalIMP(self, _cmd, cellFrame, controlView);
            }
          return;
        }

      defaultButton = WinUIThemeButtonIsDefault(cell);

      /* High contrast fills a pressed or hovered button with the highlight
         colour, so its title takes the highlight text colour, as a default
         button's. */
      if (enabled && (defaultButton
                      || (contrastButton && ([cell isHighlighted]
                                             || WinUIThemeViewIsHovered(controlView)))))
        {
          textColor = WinUIThemeColorFromTheme(theme,
                                               @"accentTextColor",
                                               [NSColor selectedControlTextColor]);
        }
      /* A disabled accent button keeps its shape (WinUIThemeDrawButtonChrome). */
      else if (enabled == NO && defaultButton && contrastButton == NO && [cell isBordered])
        {
          textColor = WinUIThemeDisabledOnAccentTextColor(theme);
        }

      /* The title colour while pressed: TextFillColorSecondary, or
         TextOnAccentFillColorSecondary on an accent button. */
      if ([cell isHighlighted] && enabled && [[theme settings] highContrastEnabled] == NO)
        {
          textColor = defaultButton
            ? WinUIThemeColorWithAlpha(textColor, [[theme settings] prefersDarkAppearance] ? 0.50 : 0.70)
            : WinUIThemeColorFromTheme(theme, @"secondaryLabelColor", textColor);
        }
      WinUIThemeDrawButtonLabel(theme,
                                cell,
                                titleRect,
                                controlView,
                                textColor,
                                NO);
      return;
    }
}

/* A check box's or radio's title where the theme draws it: WinUI's 8px
   after the indicator, not libs-gui's image-and-gap guess. A caller that
   draws the title itself (Trellis's wrapping check box) asks here. */
- (NSRect) _overrideNSButtonCellMethod_titleRectForBounds: (NSRect)theRect
{
  typedef NSRect (*TitleRectIMP)(id, SEL, NSRect);
  TitleRectIMP originalIMP = (TitleRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSButtonCell class]);
  NSButtonCell *cell = (NSButtonCell *)self;
  WinUITheme *theme = WinUIThemeActiveTheme();

  if (theme != nil && [cell isKindOfClass: [NSMenuItemCell class]] == NO
      && (WinUIThemeButtonCellIsCheckbox(cell) || WinUIThemeButtonCellIsRadio(cell)))
    {
      return WinUIThemeIndicatorTitleRect(theme, cell, theRect, NULL);
    }
  return (originalIMP != NULL) ? originalIMP(self, _cmd, theRect) : theRect;
}

/* Measured with the drawing's geometry (#14). libs-gui's -cellSize adds
   6pt beside the margins and measures the title in the cell's font, and
   knows nothing of the indicator and gap the theme draws for a checkbox
   or radio, so a control sized to fit cut its title. */
- (NSSize) _overrideNSButtonCellMethod_cellSize
{
  typedef NSSize (*CellSizeIMP)(id, SEL);
  CellSizeIMP originalIMP = (CellSizeIMP)WinUIThemeOriginalMethod(_cmd, self, [NSButtonCell class]);
  WinUITheme *theme = WinUIThemeActiveTheme();
  NSButtonCell *cell = (NSButtonCell *)self;
  NSSize size = (originalIMP != NULL) ? originalIMP(self, _cmd) : NSZeroSize;

  if (theme == nil || [cell isKindOfClass: [NSMenuItemCell class]])
    {
      return size;
    }

  if (WinUIThemeButtonCellIsCheckbox(cell) || WinUIThemeButtonCellIsRadio(cell))
    {
      CGFloat indicatorSize = WinUIThemeIndicatorSizeForHeight(theme, CGFLOAT_MAX);
      NSSize titleSize = ([cell imagePosition] == NSImageOnly) ? NSZeroSize
        : [[cell attributedTitle] size];

      size.width = WinUIThemeIndicatorLeading + indicatorSize
        + ((titleSize.width > 0.0) ? WinUIThemeIndicatorLabelGap + ceil(titleSize.width)
                                   : WinUIThemeIndicatorLeading)
        + WinUIThemeCellHorizontalMargins(cell);
      size.height = MAX(ceil(titleSize.height), indicatorSize + 2.0);
      return size;
    }

  /* The buttons whose title -drawInteriorWithFrame:inView: draws. */
  if (WinUIThemeButtonCellUsesSearchImage(cell) || WinUIThemeButtonCellUsesCancelImage(cell)
      || ([cell image] != nil && WinUIThemeButtonCellUsesLegacyReturnImage(cell) == NO)
      || ([cell alternateImage] != nil
          && [cell alternateImage] != [NSImage imageNamed: @"common_retH"])
      || [[cell title] length] == 0)
    {
      return size;
    }

  size.width = ceil(WinUIThemeButtonTitleSize(theme, cell).width)
    + 2.0 * WinUIThemeButtonTitleInset(cell) + WinUIThemeCellHorizontalMargins(cell);
  return size;
}

@end
