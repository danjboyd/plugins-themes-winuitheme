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
#import "../Native/WinUIThemeWindowIntegration.h"
#import "../Native/WinUIThemeCaption.h"

#import "../Settings/WinUIThemeMetrics.h"
#import "../Settings/WinUIThemeSettings.h"

#import <AppKit/NSBezierPath.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import <AppKit/NSGraphics.h>
#import <AppKit/NSImage.h>
#import <AppKit/NSMenuItem.h>
#import <AppKit/NSMenuItemCell.h>
#import <AppKit/NSMenuView.h>
#import <AppKit/NSOutlineView.h>
#import <AppKit/NSParagraphStyle.h>
#import <AppKit/NSScrollView.h>
#import <AppKit/NSScroller.h>
#import <AppKit/NSStringDrawing.h>
#import <AppKit/NSTabView.h>
#import <AppKit/NSTabViewItem.h>
#import <AppKit/NSTableColumn.h>
#import <AppKit/NSTableHeaderCell.h>
#import <AppKit/NSTableHeaderView.h>
#import <AppKit/NSTableView.h>
#import <AppKit/NSWindow.h>

#import <math.h>
#import <objc/runtime.h>

static void
WinUIThemeMenuTrace(NSString *message)
{
  static NSUInteger traceCount = 0;
  NSString *path = nil;
  NSFileHandle *handle = nil;
  NSData *data = nil;

  if (message == nil || traceCount > 200)
    {
      return;
    }

  traceCount++;
  path = [NSTemporaryDirectory() stringByAppendingPathComponent: @"WinUITheme-menu-trace.log"];
  if ([[NSFileManager defaultManager] fileExistsAtPath: path] == NO)
    {
      [[NSData data] writeToFile: path atomically: YES];
    }

  handle = [NSFileHandle fileHandleForWritingAtPath: path];
  if (handle == nil)
    {
      return;
    }

  [handle seekToEndOfFile];
  data = [[message stringByAppendingString: @"\r\n"] dataUsingEncoding: NSUTF8StringEncoding];
  if (data != nil)
    {
      [handle writeData: data];
    }
  [handle closeFile];
}

@interface NSMenuItemCell (WinUIThemeMenuCellPrivate)
- (NSString *) _keyEquivalentString;
- (void) _drawAttributedText: (NSAttributedString *)string
                     inFrame: (NSRect)cellFrame;
- (void) _drawText: (NSString *)title
           inFrame: (NSRect)cellFrame;
@end

typedef enum
{
  WinUIThemeMenuChevronUp = 0,
  WinUIThemeMenuChevronDown,
  WinUIThemeMenuChevronLeft,
  WinUIThemeMenuChevronRight
} WinUIThemeMenuChevronDirection;

/* Space between a menu bar title and its item's edges, and the pad
   NSMenuView already puts there (its _horizontalEdgePad). */
static const CGFloat WinUIThemeMenuBarTitleInset = 8.0;
static const CGFloat WinUIThemeMenuViewHorizontalEdgePad = 4.0;
/* A flyout item's space between its text and accelerator, and after it. */
static const CGFloat WinUIThemeMenuKeyEquivalentGap = 24.0;
static const CGFloat WinUIThemeMenuKeyEquivalentTrailing = 8.0;

static CGFloat
WinUIThemeMinimumMenuFontSize(BOOL horizontal)
{
  return horizontal ? 13.0 : 13.0;
}

static NSFont *
WinUIThemeFontWithMinimumSize(NSFont *font, CGFloat minimumSize)
{
  NSFontManager *fontManager = nil;
  NSFont *resolvedFont = nil;
  NSString *fontName = nil;
  NSString *familyName = nil;
  CGFloat pointSize = 0.0;

  if (font == nil)
    {
      return nil;
    }

  pointSize = MAX(minimumSize, [font pointSize]);
  if (fabs(pointSize - [font pointSize]) < 0.01)
    {
      return font;
    }

  fontName = [font fontName];
  if ([fontName length] > 0)
    {
      resolvedFont = [NSFont fontWithName: fontName size: pointSize];
      if (resolvedFont != nil)
        {
          return resolvedFont;
        }
    }

  familyName = [font familyName];
  fontManager = [NSFontManager sharedFontManager];
  if (fontManager != nil && [familyName length] > 0)
    {
      resolvedFont = [fontManager fontWithFamily: familyName
                                          traits: 0
                                          weight: 5
                                            size: pointSize];
      if (resolvedFont != nil)
        {
          return resolvedFont;
        }
    }

  return [NSFont systemFontOfSize: pointSize];
}

static NSFont *
WinUIThemeResolvedMenuTextFont(WinUITheme *theme,
                               NSFont *font,
                               BOOL horizontal,
                               BOOL popupOwned)
{
  CGFloat minimumSize = WinUIThemeMinimumMenuFontSize(horizontal);

  if ((font == nil || [font pointSize] + 0.01 < minimumSize)
      && theme != nil
      && [theme isKindOfClass: [WinUITheme class]])
    {
      font = (popupOwned
              ? [[theme settings] interfaceFont]
              : (horizontal
                 ? [[theme settings] menuBarFont]
                 : [[theme settings] menuFont]));
    }
  if (font == nil)
    {
      font = [NSFont systemFontOfSize: MAX([NSFont systemFontSize], minimumSize)];
    }

  return WinUIThemeFontWithMinimumSize(font, minimumSize);
}

static NSDictionary *
WinUIThemeMenuTextAttributes(NSFont *font,
                             NSColor *textColor,
                             NSTextAlignment alignment)
{
  NSMutableParagraphStyle *style = [[[NSMutableParagraphStyle alloc] init] autorelease];

  [style setAlignment: alignment];
  [style setLineBreakMode: NSLineBreakByTruncatingTail];

  return [NSDictionary dictionaryWithObjectsAndKeys:
                         (font != nil ? font : [NSFont systemFontOfSize: [NSFont systemFontSize]]),
                         NSFontAttributeName,
                         (textColor != nil ? textColor : [NSColor controlTextColor]),
                         NSForegroundColorAttributeName,
                         style,
                         NSParagraphStyleAttributeName,
                         nil];
}

/* A selection in a key window is active. So is one in a combo box's list:
   libs-gui's GSComboWindow never becomes key, and it's open only while
   its combo box tracks, where WinUI's drop-down shows the accent pill. */
static BOOL
WinUIThemeViewIsActive(NSView *view)
{
  static Class comboWindowClass = Nil;
  NSWindow *window = [view window];

  if (comboWindowClass == Nil)
    {
      comboWindowClass = NSClassFromString(@"GSComboWindow");
    }
  if (window != nil && comboWindowClass != Nil && [window isKindOfClass: comboWindowClass])
    {
      return YES;
    }
  return (window != nil ? [window isKeyWindow] : NO);
}

/* A chevron at most maxWidth wide, stroked lineWidth thick. */
static void
WinUIThemeDrawMenuChevronSized(NSRect rect,
                               WinUIThemeMenuChevronDirection direction,
                               NSColor *color,
                               CGFloat maxWidth,
                               CGFloat lineWidth)
{
  NSBezierPath *path = [NSBezierPath bezierPath];
  NSPoint center = NSMakePoint(NSMidX(rect), NSMidY(rect));
  CGFloat width = MAX(4.0, MIN(maxWidth, floor(MIN(rect.size.width, rect.size.height) * 0.45)));
  CGFloat height = MAX(3.0, width * 0.58);

  switch (direction)
    {
      case WinUIThemeMenuChevronUp:
        [path moveToPoint: NSMakePoint(center.x - (width / 2.0), center.y + (height / 2.0))];
        [path lineToPoint: NSMakePoint(center.x, center.y - (height / 2.0))];
        [path lineToPoint: NSMakePoint(center.x + (width / 2.0), center.y + (height / 2.0))];
        break;

      case WinUIThemeMenuChevronDown:
        [path moveToPoint: NSMakePoint(center.x - (width / 2.0), center.y - (height / 2.0))];
        [path lineToPoint: NSMakePoint(center.x, center.y + (height / 2.0))];
        [path lineToPoint: NSMakePoint(center.x + (width / 2.0), center.y - (height / 2.0))];
        break;

      case WinUIThemeMenuChevronLeft:
        [path moveToPoint: NSMakePoint(center.x + (height / 2.0), center.y - (width / 2.0))];
        [path lineToPoint: NSMakePoint(center.x - (height / 2.0), center.y)];
        [path lineToPoint: NSMakePoint(center.x + (height / 2.0), center.y + (width / 2.0))];
        break;

      case WinUIThemeMenuChevronRight:
      default:
        [path moveToPoint: NSMakePoint(center.x - (height / 2.0), center.y - (width / 2.0))];
        [path lineToPoint: NSMakePoint(center.x + (height / 2.0), center.y)];
        [path lineToPoint: NSMakePoint(center.x - (height / 2.0), center.y + (width / 2.0))];
        break;
    }

  [path setLineWidth: lineWidth];
  [path setLineJoinStyle: NSRoundLineJoinStyle];
  [path setLineCapStyle: NSRoundLineCapStyle];
  [color set];
  [path stroke];
}

/* A menu item's submenu chevron: 12pt for 14pt text, as MenuFlyoutItem's
   12px glyph, growing with the menu font as Windows' text size grows it
   (21pt at 225%). It stayed 12pt, a speck beside 27.5pt text. */
static CGFloat
WinUIThemeMenuGlyphSize(NSFont *font)
{
  CGFloat size = (font != nil) ? [font pointSize] : 14.0;

  return MAX(12.0, round(12.0 * size / 14.0));
}

/* Whether a menu item shows libs-gui's own image for its state (the
   NSMenuCheckmark and NSMenuMixedState bitmaps, a fixed 12-odd points),
   which this theme draws instead as WinUI's check glyph at the size of the
   chevron, so it grows with the text. An app's own state images stay. */
static BOOL
WinUIThemeMenuItemUsesStockStateImage(NSMenuItem *item, NSInteger state)
{
  NSImage *image = nil;
  NSString *expected = nil;

  if (state == NSOnState)
    {
      image = [item onStateImage];
      expected = @"NSMenuCheckmark";
    }
  else if (state == NSMixedState)
    {
      image = [item mixedStateImage];
      expected = @"NSMenuMixedState";
    }
  return image != nil && [[image name] isEqualToString: expected];
}

static NSImage *
WinUIThemeCreateDisclosureImage(WinUITheme *theme,
                                WinUIThemeMenuChevronDirection direction,
                                BOOL emphasized)
{
  /* An NSBrowser branch chevron: 12pt for 14pt text, growing with the
     text as the menu's does (large-text sweep, #13737). */
  CGFloat glyph = WinUIThemeMenuGlyphSize([NSFont systemFontOfSize: 0.0]);
  NSImage *image = [[[NSImage alloc] initWithSize: NSMakeSize(glyph, glyph)] autorelease];
  NSColor *baseColor = nil;

  if (image == nil)
    {
      return nil;
    }

  baseColor = emphasized
    ? WinUIThemeColorFromTheme(theme, @"accentColor", [NSColor selectedControlColor])
    : WinUIThemeColorFromTheme(theme, @"secondaryLabelColor", [NSColor controlTextColor]);

  [image lockFocus];
  [[NSColor clearColor] set];
  NSRectFill(NSMakeRect(0.0, 0.0, glyph, glyph));
  WinUIThemeDrawMenuChevronSized(NSMakeRect(glyph / 12.0, glyph / 12.0, glyph * 10.0 / 12.0, glyph * 10.0 / 12.0),
                                 direction, baseColor, 7.0 * glyph / 12.0, 1.5 * glyph / 12.0);
  [image unlockFocus];

  return image;
}

static void
WinUIThemeDrawSelectionFill(NSRect frame,
                            CGFloat radius,
                            NSColor *fillColor,
                            NSColor *borderColor)
{
  NSRect drawRect = NSInsetRect(NSIntegralRect(frame), 0.5, 0.5);
  NSBezierPath *path = WinUIThemeRoundedPath(drawRect, radius);

  [fillColor set];
  [path fill];

  if (borderColor != nil)
    {
      [borderColor set];
      [path setLineWidth: 1.0];
      [path stroke];
    }
}

static NSColor *
WinUIThemeDataViewBorderColor(WinUITheme *theme)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSColor *separator = WinUIThemeColorFromTheme(theme,
                                                @"separatorColor",
                                                [NSColor controlShadowColor]);

  return WinUIThemeBlendColor(separator,
                              dark ? [NSColor whiteColor] : [NSColor blackColor],
                              dark ? 0.08 : 0.02);
}

static NSColor *
WinUIThemeDataViewRailColor(WinUITheme *theme)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSColor *surface = WinUIThemeColorFromTheme(theme,
                                              @"surfaceColor",
                                              [NSColor controlBackgroundColor]);
  NSColor *window = WinUIThemeColorFromTheme(theme,
                                             @"windowBackgroundColor",
                                             [NSColor windowBackgroundColor]);

  return WinUIThemeBlendColor(surface, window, dark ? 0.22 : 0.06);
}

static NSColor *
WinUIThemeSelectionBorderColor(WinUITheme *theme,
                               NSColor *fillColor,
                               BOOL active,
                               BOOL outline)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSColor *separator = WinUIThemeColorFromTheme(theme,
                                                @"separatorColor",
                                                [NSColor controlShadowColor]);
  NSColor *accent = WinUIThemeColorFromTheme(theme,
                                             @"accentColor",
                                             [NSColor selectedControlColor]);

  if (active)
    {
      return WinUIThemeBlendColor(fillColor,
                                  accent,
                                  outline ? (dark ? 0.34 : 0.38) : (dark ? 0.22 : 0.24));
    }

  return WinUIThemeBlendColor(fillColor,
                              separator,
                              dark ? 0.28 : 0.34);
}

static CGFloat
WinUIThemeMenuCornerRadius(WinUITheme *theme, BOOL horizontal)
{
  CGFloat baseRadius = [[theme metrics] controlCornerRadius];

  (void)baseRadius;
  return horizontal ? WinUIThemeControlCornerRadius(theme) : WinUIThemeOverlayCornerRadius(theme);
}

static CGFloat
WinUIThemeEffectiveMenuCornerRadius(WinUITheme *theme,
                                    BOOL horizontal,
                                    BOOL popupOwned)
{
#ifdef _WIN32
  if (horizontal == NO)
    {
      (void)popupOwned;
      return 0.0;
    }
#else
  (void)popupOwned;
#endif

  return WinUIThemeMenuCornerRadius(theme, horizontal);
}

/* SubtleFillColorSecondary over the flyout or menu bar: black at 3.7% in
   light mode, white at 6% in dark. */
static NSColor *
WinUIThemeMenuItemHoverColor(WinUITheme *theme, BOOL menuBar)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSColor *background = WinUIThemeColorFromTheme(theme,
                                                 menuBar ? @"menuBarBackgroundColor" : @"menuBackgroundColor",
                                                 [NSColor controlBackgroundColor]);

  return WinUIThemeBlendColor(background,
                              dark ? [NSColor whiteColor] : [NSColor blackColor],
                              dark ? 0.06 : 0.037);
}

static BOOL
WinUIThemeMenuViewOwnedByPopup(NSMenuView *menuView)
{
  SEL selector = NSSelectorFromString(@"_ownedByPopUp");
  id menu = nil;
  IMP implementation = NULL;

  if (menuView == nil || [menuView respondsToSelector: @selector(menu)] == NO)
    {
      return NO;
    }

  menu = [menuView menu];
  if (menu == nil || [menu respondsToSelector: selector] == NO)
    {
      return NO;
    }

  implementation = [menu methodForSelector: selector];
  if (implementation == NULL)
    {
      return NO;
    }

  return ((BOOL (*)(id, SEL))implementation)(menu, selector);
}

static id
WinUIThemePopupOwningCellForMenuView(NSMenuView *menuView)
{
  SEL selector = NSSelectorFromString(@"_owningPopUp");
  id menu = nil;
  IMP implementation = NULL;

  if (menuView == nil || [menuView respondsToSelector: @selector(menu)] == NO)
    {
      return nil;
    }

  menu = [menuView menu];
  if (menu == nil || [menu respondsToSelector: selector] == NO)
    {
      return nil;
    }

  implementation = [menu methodForSelector: selector];
  if (implementation == NULL)
    {
      return nil;
    }

  return ((id (*)(id, SEL))implementation)(menu, selector);
}

static NSFont *
WinUIThemePopupMenuTextFont(WinUITheme *theme, NSView *controlView)
{
  NSMenuView *menuView = nil;
  id popupCell = nil;
  NSFont *font = nil;

  if ([controlView isKindOfClass: [NSMenuView class]] == NO)
    {
      return [[theme settings] interfaceFont];
    }

  menuView = (NSMenuView *)controlView;
  popupCell = WinUIThemePopupOwningCellForMenuView(menuView);
  if (popupCell != nil && [popupCell respondsToSelector: @selector(font)])
    {
      font = [popupCell font];
    }

  return WinUIThemeResolvedMenuTextFont(theme, font, NO, YES);
}

static BOOL
WinUIThemePopupMenuPullsDown(NSMenuView *menuView)
{
  id popupCell = WinUIThemePopupOwningCellForMenuView(menuView);

  if (popupCell == nil || [popupCell respondsToSelector: @selector(pullsDown)] == NO)
    {
      return NO;
    }

  return [(id)popupCell pullsDown];
}

static BOOL
WinUIThemeMenuItemCellOwnedByPopup(NSMenuItemCell *cell, NSView *controlView)
{
  if ([controlView isKindOfClass: [NSMenuView class]])
    {
      return WinUIThemeMenuViewOwnedByPopup((NSMenuView *)controlView);
    }

  (void)cell;
  return NO;
}

static inline BOOL
WinUIThemeUsesPopupButtonCellLayout(NSMenuItemCell *cell)
{
  NSMenuView *menuView = nil;

  if (cell == nil || [cell respondsToSelector: @selector(menuView)] == NO)
    {
      return NO;
    }

  menuView = [cell menuView];
  if (menuView == nil || [menuView isHorizontal])
    {
      return NO;
    }

  return WinUIThemeMenuViewOwnedByPopup(menuView);
}

static NSInteger
WinUIThemePopupMenuItemIndex(NSMenuItemCell *cell, NSView *controlView)
{
  NSMenuView *menuView = nil;
  NSInteger itemCount = 0;
  NSInteger index = 0;

  if (cell == nil
      || [controlView isKindOfClass: [NSMenuView class]] == NO
      || WinUIThemeMenuItemCellOwnedByPopup(cell, controlView) == NO)
    {
      return -1;
    }

  menuView = (NSMenuView *)controlView;
  itemCount = [[menuView menu] numberOfItems];
  for (index = 0; index < itemCount; index++)
    {
      if ([menuView menuItemCellForItemAtIndex: index] == cell)
        {
          return index;
        }
    }

  return -1;
}

static NSString *
WinUIThemePopupButtonDisplayString(NSMenuItemCell *cell)
{
  NSString *title = nil;
  NSInteger selectedIndex = -1;
  id item = nil;

  if (cell == nil || [cell respondsToSelector: @selector(indexOfSelectedItem)] == NO)
    {
      return @"";
    }

  if ([cell respondsToSelector: @selector(selectedItem)])
    {
      item = [(id)cell selectedItem];
      if ([item respondsToSelector: @selector(title)])
        {
          title = [item title];
        }
    }
  if ([title length] == 0 && [cell respondsToSelector: @selector(indexOfSelectedItem)])
    {
      selectedIndex = [(id)cell indexOfSelectedItem];
      if (selectedIndex >= 0 && [cell respondsToSelector: @selector(itemAtIndex:)])
        {
          item = [(id)cell itemAtIndex: selectedIndex];
          if ([item respondsToSelector: @selector(title)])
            {
              title = [item title];
            }
        }
    }
  if ([title length] == 0 && [cell menuItem] != nil)
    {
      title = [[cell menuItem] title];
    }

  return (title != nil) ? title : @"";
}

static NSInteger
WinUIThemePopupMenuHighlightedItemIndex(NSView *controlView)
{
  if ([controlView isKindOfClass: [NSMenuView class]] == NO
      || [controlView respondsToSelector: @selector(highlightedItemIndex)] == NO)
    {
      return -1;
    }

  return [(id)controlView highlightedItemIndex];
}

static BOOL
WinUIThemePopupMenuItemIsHovered(NSMenuItemCell *cell, NSView *controlView)
{
  NSInteger highlightedIndex = -1;
  NSInteger itemIndex = -1;

  if (WinUIThemeMenuItemCellOwnedByPopup(cell, controlView) == NO)
    {
      return NO;
    }

  highlightedIndex = WinUIThemePopupMenuHighlightedItemIndex(controlView);
  itemIndex = WinUIThemePopupMenuItemIndex(cell, controlView);
  return (itemIndex >= 0 && itemIndex == highlightedIndex);
}

static NSRect
WinUIThemePopupMenuAdjustedCellFrame(NSMenuItemCell *cell,
                                     NSView *controlView,
                                     NSRect cellFrame)
{
  NSMenuView *menuView = nil;
  NSInteger itemCount = 0;
  NSInteger itemIndex = -1;
  BOOL flipped = NO;
  CGFloat topInset = 2.0;
  CGFloat bottomInset = 2.0;
  NSRect adjusted = cellFrame;

  if (WinUIThemeMenuItemCellOwnedByPopup(cell, controlView) == NO
      || [controlView isKindOfClass: [NSMenuView class]] == NO)
    {
      return cellFrame;
    }

  menuView = (NSMenuView *)controlView;
  itemCount = [[menuView menu] numberOfItems];
  itemIndex = WinUIThemePopupMenuItemIndex(cell, controlView);
  flipped = [menuView isFlipped];

  adjusted = NSInsetRect(adjusted, 6.0, 0.0);
  if (itemCount > 1)
    {
      if (itemIndex == 0)
        {
          topInset = 3.0;
          bottomInset = 1.0;
        }
      else if (itemIndex == itemCount - 1)
        {
          topInset = 1.0;
          bottomInset = 3.0;
        }
    }

  adjusted.size.height = MAX(0.0, adjusted.size.height - topInset - bottomInset);
  if (flipped)
    {
      adjusted.origin.y += topInset;
    }
  else
    {
      adjusted.origin.y += bottomInset;
    }

  return adjusted;
}

static NSRect
WinUIThemePopupMenuTitleRect(NSMenuItemCell *cell,
                             NSView *controlView,
                             NSRect cellFrame)
{
  NSRect titleRect = WinUIThemePopupMenuAdjustedCellFrame(cell, controlView, cellFrame);
  CGFloat leadingInset = 8.0;
  CGFloat trailingInset = 8.0;

  if ([[cell menuItem] hasSubmenu])
    {
      trailingInset += 12.0;
    }

  titleRect.origin.x += leadingInset;
  titleRect.size.width = MAX(0.0, titleRect.size.width - leadingInset - trailingInset);
  return titleRect;
}

static NSColor *
WinUIThemeMenuSelectionBorderColor(WinUITheme *theme,
                                   NSColor *fillColor,
                                   BOOL horizontal)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSColor *accent = WinUIThemeColorFromTheme(theme,
                                             @"accentColor",
                                             [NSColor selectedControlColor]);
  NSColor *border = WinUIThemeColorFromTheme(theme,
                                             horizontal ? @"menuBarBorderColor" : @"menuBorderColor",
                                             [NSColor controlShadowColor]);

  return WinUIThemeBlendColor(fillColor,
                              WinUIThemeBlendColor(accent, border, horizontal ? 0.64 : 0.38),
                              horizontal ? (dark ? 0.20 : 0.16) : (dark ? 0.32 : 0.26));
}

static NSColor *
WinUIThemePopupMenuSelectionFillColor(WinUITheme *theme, BOOL enabled)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSColor *background = WinUIThemeColorFromTheme(theme,
                                                 @"menuBackgroundColor",
                                                 [NSColor controlBackgroundColor]);
  NSColor *selection = WinUIThemeColorFromTheme(theme,
                                                @"selectedMenuItemColor",
                                                [NSColor selectedMenuItemColor]);

  if (enabled == NO)
    {
      return WinUIThemeBlendColor(selection, background, dark ? 0.42 : 0.34);
    }

  return selection;
}

static void
WinUIThemePreparePopupMenuTypography(WinUITheme *theme, NSMenuView *menuView)
{
  NSFont *popupFont = nil;
  NSInteger itemCount = 0;
  NSInteger index = 0;

  if (menuView == nil)
    {
      return;
    }

  popupFont = WinUIThemePopupMenuTextFont(theme, menuView);
  if (popupFont == nil)
    {
      return;
    }

  if ([menuView respondsToSelector: @selector(font)]
      && [[menuView font] isEqual: popupFont] == NO)
    {
      [menuView setFont: popupFont];
    }

  itemCount = [[menuView menu] numberOfItems];
  for (index = 0; index < itemCount; index++)
    {
      NSMenuItemCell *cell = [menuView menuItemCellForItemAtIndex: index];

      if (cell == nil)
        {
          continue;
        }

      if ([[cell font] isEqual: popupFont] == NO)
        {
          [cell setFont: popupFont];
        }
      if ([cell respondsToSelector: @selector(setNeedsSizing:)])
        {
          [cell setNeedsSizing: YES];
        }
    }

  if ([menuView respondsToSelector: @selector(setNeedsSizing:)])
    {
      [menuView setNeedsSizing: YES];
    }
}

static char WinUIThemeHoverRowKey;
/* The row the pointer left, while its fill fades out (#105). */
static char WinUIThemeHoverLastRowKey;
static char WinUIThemeHoverInKey;
static char WinUIThemeHoverOutKey;

/* The view whose tracking rect says whether the pointer is over a table:
   its scroll view. A tracking rect on the table itself, inside the clip
   view, saw no entering. */
static NSView *
WinUIThemeTableHoverView(NSTableView *tableView)
{
  NSScrollView *scrollView = [tableView enclosingScrollView];

  return (scrollView != nil) ? (NSView *)scrollView : (NSView *)tableView;
}

/* The row under the pointer, which -mouseMoved: records, or -1. */
static NSInteger
WinUIThemeTableHoverRow(NSTableView *tableView)
{
  NSNumber *row = objc_getAssociatedObject(tableView, &WinUIThemeHoverRowKey);

  return (row != nil && WinUIThemeViewIsHovered(WinUIThemeTableHoverView(tableView)))
    ? [row integerValue] : -1;
}

/* WinUI's list and tree rows under the pointer (#28, #43):
   SubtleFillColorSecondary, the selection's shape without its pill. A
   selected row keeps its selection. libs-gui tracks no row hover: the
   table's window gets mouse-moved events, which -mouseMoved: turns into
   the row, and the table's scroll view a tracking rect, whose exit clears
   it. High contrast has no hover fill. */
static void
WinUIThemeDrawTableHover(WinUITheme *theme, NSTableView *tableView, NSRect clipRect)
{
  BOOL dark = [[theme settings] prefersDarkAppearance];
  NSInteger row;
  NSRect rowRect, itemRect;

  if ([tableView window] == nil || [[theme settings] highContrastEnabled])
    {
      return;
    }
  WinUIThemeTrackHover(WinUIThemeTableHoverView(tableView));
  if ([[tableView window] acceptsMouseMovedEvents] == NO)
    {
      [[tableView window] setAcceptsMouseMovedEvents: YES];
    }

  /* The row under the pointer fades in over WinUI's 83ms, and the one it
     left, or the row as the pointer leaves the table, fades out (#105). */
  {
    NSNumber *stored = objc_getAssociatedObject(tableView, &WinUIThemeHoverRowKey);
    NSNumber *last = objc_getAssociatedObject(tableView, &WinUIThemeHoverLastRowKey);
    BOOL over = (WinUIThemeTableHoverRow(tableView) >= 0);
    CGFloat amountIn = WinUIThemeAnimatedValue(tableView, &WinUIThemeHoverInKey, over ? 1.0 : 0.0, 0.083, WinUIThemeCurveLinear);
    CGFloat amountOut = WinUIThemeAnimatedValue(tableView, &WinUIThemeHoverOutKey, 0.0, 0.083, WinUIThemeCurveLinear);
    NSInteger rows[2];
    CGFloat amounts[2];
    int i;

    rows[0] = (stored != nil) ? [stored integerValue] : -1;
    amounts[0] = amountIn;
    rows[1] = (last != nil) ? [last integerValue] : -1;
    amounts[1] = amountOut;
    for (i = 0; i < 2; i++)
      {
        row = rows[i];
        if (amounts[i] <= 0.0 || row < 0 || row >= [tableView numberOfRows]
            || [tableView isRowSelected: row] || (i == 1 && row == rows[0] && amounts[0] > 0.0))
          {
            continue;
          }
        rowRect = [tableView rectOfRow: row];
        if (NSIntersectsRect(rowRect, clipRect) == NO)
          {
            continue;
          }
        itemRect = NSInsetRect(rowRect, 4.0, NSHeight(rowRect) > 20.0 ? 2.0 : 1.0);
        [NSGraphicsContext saveGraphicsState];
        NSRectClip(clipRect);
        [WinUIThemeBlendColor(WinUIThemeColorFromTheme(theme, @"rowBackgroundColor",
                                                       [NSColor controlBackgroundColor]),
                              dark ? [NSColor whiteColor] : [NSColor blackColor],
                              (dark ? 0.06 : 0.037) * amounts[i]) set];
        [WinUIThemeRoundedPath(itemRect, WinUIThemeControlCornerRadius(theme)) fill];
        [NSGraphicsContext restoreGraphicsState];
      }
  }
}

/* The selected row being drawn, in high contrast: its table, and the colour
   its text takes (#66). */
static NSView *WinUIThemeRowTextView = nil;
static NSColor *WinUIThemeRowTextColor = nil;

NSColor *
WinUIThemeSelectedRowTextColor(NSView *controlView)
{
  return (controlView != nil && controlView == WinUIThemeRowTextView) ? WinUIThemeRowTextColor : nil;
}

/* In high contrast a selected row is the highlight, so its text is
   HighlightText, whatever colour the app gave the cell or its attributed
   string (libs-gui sets a table cell's text colour only, and an outline
   cell's not at all). In light and dark the selection is a subtle fill and
   the app's colours stay. */
static BOOL
WinUIThemeBeginRow(WinUITheme *theme, NSInteger row, NSTableView *tableView)
{
  if ([[theme settings] highContrastEnabled] == NO
      || [tableView isRowSelected: row] == NO)
    {
      return NO;
    }
  WinUIThemeRowTextView = tableView;
  WinUIThemeRowTextColor = WinUIThemeColorFromTheme(theme, @"highlightedTableRowTextColor",
                                                    [NSColor selectedControlTextColor]);
  return YES;
}

static void
WinUIThemeEndRow(BOOL began)
{
  if (began)
    {
      WinUIThemeRowTextView = nil;
      WinUIThemeRowTextColor = nil;
    }
}

@implementation WinUITheme (MenusAndData)

- (void) displayPopUpMenu: (NSMenuView *)menuView
            withCellFrame: (NSRect)cellFrame
        controlViewWindow: (NSWindow *)controlViewWindow
            preferredEdge: (NSRectEdge)edge
             selectedItem: (int)selectedItem
{
  BOOL popupOwned = WinUIThemeMenuViewOwnedByPopup(menuView);
  BOOL pullsDown = (popupOwned && WinUIThemePopupMenuPullsDown(menuView));
  int placementSelectedItem = selectedItem;

  if (popupOwned && pullsDown == NO)
    {
      WinUIThemePreparePopupMenuTypography(self, menuView);

      if ([menuView respondsToSelector: @selector(setHighlightedItemIndex:)]
          && selectedItem >= 0)
        {
          [menuView setHighlightedItemIndex: selectedItem];
        }

      placementSelectedItem = -1;
      WinUIThemeSetDropDownList(menuView, MAX(0, selectedItem), cellFrame);
      /* WinUI's ComboBoxItem, as recorded: 37pt from one to the next.
         libs-gui makes the rows as tall as the frame it's given. */
      cellFrame.size.height = MAX(NSHeight(cellFrame), [_metrics menuItemHeight] + 5.0);
    }

  [super displayPopUpMenu: menuView
            withCellFrame: cellFrame
        controlViewWindow: controlViewWindow
            preferredEdge: edge
             selectedItem: placementSelectedItem];
  WinUIThemeSetDropDownList(nil, -1, NSZeroRect);
}

- (void) drawBackgroundForMenuView: (NSMenuView *)menuView
                         withFrame: (NSRect)bounds
                         dirtyRect: (NSRect)dirtyRect
                        horizontal: (BOOL)horizontal
{
  WinUIThemeMenuTrace([NSString stringWithFormat: @"drawBackground horizontal=%d bounds=%@ dirty=%@ menuView=%@",
                                                 horizontal,
                                                 NSStringFromRect(bounds),
                                                 NSStringFromRect(dirtyRect),
                                                 menuView]);
  BOOL popupOwned = (horizontal == NO && WinUIThemeMenuViewOwnedByPopup(menuView));
  NSColor *background = WinUIThemeColorFromTheme(self,
                                                 horizontal ? @"menuBarBackgroundColor" : @"menuBackgroundColor",
                                                 [NSColor controlBackgroundColor]);
  NSColor *borderColor = WinUIThemeColorFromTheme(self,
                                                  horizontal ? @"menuBarBorderColor" : @"menuBorderColor",
                                                  [NSColor controlShadowColor]);
  NSRect drawRect = horizontal ? NSIntegralRect(bounds) : NSInsetRect(NSIntegralRect(bounds), 0.5, 0.5);
  /* In the title bar (#134) the caption under it draws the tab strip and
     its foot line; the bar draws only its "..." button. */
  BOOL inTitleBar = (horizontal && WinUIThemeMenuBarInTitleBar([menuView window]));

  if (horizontal && inTitleBar == NO && NSIsEmptyRect(NSIntersectionRect(bounds, dirtyRect)) == NO)
    {
      if (WinUIThemeWindowShowsMica([menuView window]))
        {
          /* Mica shows through the menu bar (#47) */
          NSRectFillUsingOperation(NSIntersectionRect(bounds, dirtyRect), NSCompositeClear);
        }
      else
        {
          [background set];
          NSRectFill(NSIntersectionRect(bounds, dirtyRect));
        }
    }

  if (horizontal)
    {
      NSRect edgeRect = NSMakeRect(bounds.origin.x,
                                   [menuView isFlipped] ? NSMaxY(bounds) - 1.0 : bounds.origin.y,
                                   bounds.size.width,
                                   1.0);

      if (inTitleBar == NO)
        {
          [borderColor set];
          NSRectFill(NSIntersectionRect(edgeRect, dirtyRect));
        }

      /* The overflow button of a bar too narrow for its titles (#77):
         WinUI's More glyph, three dots in a row; the folded titles have no
         rects, so nothing else draws here. Selected or open, it has an
         open title's fill. */
      {
        NSRect overflow = WinUIThemeMenuBarOverflowRect(menuView);
        NSInteger dot;

        if (NSIsEmptyRect(overflow) == NO && NSIntersectsRect(overflow, dirtyRect))
          {
            if (WinUIThemeMenuBarOverflowSelected(menuView))
              {
                NSRect fill = NSInsetRect(overflow, 5.0, 4.0);

                if ([[self settings] highContrastEnabled])
                  {
                    [WinUIThemeColorFromTheme(self, @"selectedMenuItemColor",
                                              [NSColor selectedMenuItemColor]) set];
                    NSRectFill(fill);
                  }
                else
                  {
                    [WinUIThemeMenuItemHoverColor(self, YES) set];
                    [WinUIThemeRoundedPath(fill, WinUIThemeEffectiveMenuCornerRadius(self, YES, NO)) fill];
                  }
              }
            [WinUIThemeColorFromTheme(self,
                                      (WinUIThemeMenuBarOverflowSelected(menuView)
                                       && [[self settings] highContrastEnabled])
                                        ? @"selectedMenuItemTextColor" : @"labelColor",
                                      [NSColor controlTextColor]) set];
            for (dot = -1; dot <= 1; dot++)
              {
                [[NSBezierPath bezierPathWithOvalInRect:
                   NSMakeRect(floor(NSMidX(overflow)) - 1.0 + 6.0 * dot,
                              floor(NSMidY(overflow)) - 1.0, 2.0, 2.0)] fill];
              }
          }
      }
      return;
    }

  /* WinUI's MenuFlyout (#39): a flat panel, without the Win32-classic
     icon gutter. On Windows DWM rounds the window to 8pt and shadows it
     where it can (Windows 11 with a GPU); a rounded fill would leave the
     opaque window's corners showing. */
  if (NSIsEmptyRect(NSIntersectionRect(bounds, dirtyRect)) == NO)
    {
      CGFloat radius = WinUIThemeEffectiveMenuCornerRadius(self, NO, popupOwned);
      NSBezierPath *panelPath = WinUIThemeRoundedPath(drawRect, radius);

      WinUIThemeWindowIntegrationRoundPopupWindow([menuView window], NO, borderColor);
      [background set];
      if (radius > 0.0)
        {
          [panelPath fill];
        }
      else
        {
          NSRectFill(NSIntersectionRect(bounds, dirtyRect));
        }
      [borderColor set];
      [panelPath setLineWidth: 1.0];
      [panelPath stroke];
    }
}

- (NSRect) drawMenuTitleBackground: (GSTitleView *)aTitleView
                         withBounds: (NSRect)bounds
                           withClip: (NSRect)clipRect
{
  BOOL dark = [[self settings] prefersDarkAppearance];
  NSColor *background = WinUIThemeColorFromTheme(self,
                                                 @"menuBarBackgroundColor",
                                                 [NSColor controlColor]);
  NSColor *border = WinUIThemeColorFromTheme(self,
                                             @"menuBarBorderColor",
                                             [NSColor controlShadowColor]);
  NSColor *surface = WinUIThemeColorFromTheme(self,
                                              @"surfaceColor",
                                              [NSColor controlBackgroundColor]);
  NSRect drawRect = NSIntersectionRect(bounds, clipRect);

  (void)aTitleView;

  if (NSIsEmptyRect(drawRect))
    {
      return bounds;
    }

  [WinUIThemeBlendColor(background, surface, dark ? 0.08 : 0.12) set];
  NSRectFill(drawRect);

  [border set];
  NSRectFill(NSMakeRect(bounds.origin.x,
                        NSMaxY(bounds) - 1.0,
                        bounds.size.width,
                        1.0));
  NSRectFill(NSMakeRect(bounds.origin.x,
                        bounds.origin.y,
                        bounds.size.width,
                        1.0));

  return bounds;
}

/* Whether `cell` is the item its pop-up button has selected. */
static BOOL
WinUIThemePopupMenuItemIsSelected(NSMenuItemCell *cell, NSView *controlView)
{
  id owner = nil;
  NSInteger index;

  if ([controlView isKindOfClass: [NSMenuView class]] == NO)
    {
      return NO;
    }
  owner = WinUIThemePopupOwningCellForMenuView((NSMenuView *)controlView);
  index = WinUIThemePopupMenuItemIndex(cell, controlView);
  return index >= 0 && [owner respondsToSelector: @selector(indexOfSelectedItem)]
    && [owner indexOfSelectedItem] == index;
}

/* A menu item's pointer-over fill fading in as the highlight reaches it,
   and out as it leaves (#105), over WinUI's 83ms: the menu view keeps the
   item it left (-setHighlightedItemIndex:) and the two amounts. */
static char WinUIThemeMenuFadeInKey;
static char WinUIThemeMenuFadeOutKey;
static char WinUIThemeMenuFadeLastKey;

static CGFloat
WinUIThemeMenuItemFade(NSMenuItemCell *cell, NSView *controlView, BOOL highlighted)
{
  NSNumber *last = nil;
  NSInteger index;

  if ([controlView isKindOfClass: [NSMenuView class]] == NO)
    {
      return highlighted ? 1.0 : 0.0;
    }
  if (highlighted)
    {
      return WinUIThemeAnimatedValue(controlView, &WinUIThemeMenuFadeInKey, 1.0, 0.083, WinUIThemeCurveLinear);
    }
  last = objc_getAssociatedObject(controlView, &WinUIThemeMenuFadeLastKey);
  index = [[(NSMenuView *)controlView menu] indexOfItem: [cell menuItem]];
  if (last == nil || [last integerValue] != index || index < 0)
    {
      return 0.0;
    }
  return WinUIThemeAnimatedValue(controlView, &WinUIThemeMenuFadeOutKey, 0.0, 0.083, WinUIThemeCurveLinear);
}

- (void) drawBorderAndBackgroundForMenuItemCell: (NSMenuItemCell *)cell
                                      withFrame: (NSRect)cellFrame
                                         inView: (NSView *)controlView
                                          state: (GSThemeControlState)state
                                   isHorizontal: (BOOL)isHorizontal
{
  BOOL dark = [[self settings] prefersDarkAppearance];
  BOOL highlighted = WinUIThemeStateIsHighlighted(state);
  BOOL enabled = [cell isEnabled];
  BOOL popupOwned = (isHorizontal == NO
                     && WinUIThemeMenuItemCellOwnedByPopup(cell, controlView));
  BOOL popupHovered = (popupOwned
                       && WinUIThemePopupMenuItemIsHovered(cell, controlView));
  NSColor *selection = WinUIThemeColorFromTheme(self,
                                                @"selectedMenuItemColor",
                                                [NSColor selectedMenuItemColor]);
  NSColor *background = WinUIThemeColorFromTheme(self,
                                                 isHorizontal ? @"menuBarBackgroundColor" : @"menuBackgroundColor",
                                                 [NSColor controlBackgroundColor]);
  NSColor *borderColor = nil;
  NSRect drawRect = (popupOwned
                     ? WinUIThemePopupMenuAdjustedCellFrame(cell, controlView, cellFrame)
                     : NSInsetRect(cellFrame,
                                   isHorizontal ? 5.0 : 7.0,
                                   isHorizontal ? 4.0 : 1.5));
  CGFloat radius = WinUIThemeEffectiveMenuCornerRadius(self,
                                                       isHorizontal,
                                                       popupOwned);

  /* A ComboBox's drop-down (#40): the item under the pointer and the
     selected one get the flyout's subtle fill; the selected one also a
     3x16pt accent pill at its leading edge. */
  if (popupOwned && [[self settings] highContrastEnabled] == NO)
    {
      BOOL selectedItem = WinUIThemePopupMenuItemIsSelected(cell, controlView);
      CGFloat amount = selectedItem ? 1.0 : WinUIThemeMenuItemFade(cell, controlView, popupHovered);

      if (amount > 0.0)
        {
          [WinUIThemeBlendColor(background, WinUIThemeMenuItemHoverColor(self, NO), amount) set];
          [WinUIThemeRoundedPath(drawRect, WinUIThemeControlCornerRadius(self)) fill];
        }
      if (selectedItem)
        {
          NSRect pill = NSMakeRect(NSMinX(drawRect), floor(NSMidY(drawRect) - 8.0), 3.0, 16.0);

          [WinUIThemeColorFromTheme(self, @"accentColor", [NSColor selectedControlColor]) set];
          [WinUIThemeRoundedPath(pill, 1.5) fill];
        }
      return;
    }
  /* High contrast (#82): the selected item in Highlight, its pill in
     HighlightText, as WinUI's ComboBox draws it in a contrast theme; the
     others keep the hover treatment. */
  if (popupOwned && WinUIThemePopupMenuItemIsSelected(cell, controlView))
    {
      NSRect pill = NSMakeRect(NSMinX(drawRect) + 2.0, floor(NSMidY(drawRect) - 8.0), 3.0, 16.0);

      [selection set];
      [WinUIThemeRoundedPath(drawRect, WinUIThemeControlCornerRadius(self)) fill];
      [WinUIThemeColorFromTheme(self, @"selectedMenuItemTextColor", [NSColor selectedMenuItemTextColor]) set];
      [WinUIThemeRoundedPath(pill, 1.5) fill];
      return;
    }
  if (popupOwned)
    {
      highlighted = popupHovered;
      selection = WinUIThemePopupMenuSelectionFillColor(self, enabled);
    }

  if (highlighted == NO && (isHorizontal || popupOwned || [[self settings] highContrastEnabled]
                            || WinUIThemeMenuItemFade(cell, controlView, NO) <= 0.0))
    {
      return;
    }

  /* A MenuFlyoutItem under the pointer (#39): SubtleFillColorSecondary,
     4pt corners, 4pt in from the flyout's sides and 2pt from its
     neighbours. An open MenuBarItem has the same fill. High contrast keeps
     the system highlight. */
  if (isHorizontal && [[self settings] highContrastEnabled] == NO)
    {
      [WinUIThemeMenuItemHoverColor(self, YES) set];
      [WinUIThemeRoundedPath(drawRect, radius) fill];
      return;
    }
  if (isHorizontal == NO && popupOwned == NO && [[self settings] highContrastEnabled] == NO)
    {
      NSRect itemRect = NSMakeRect(NSMinX(cellFrame) + 3.0,
                                   NSMinY(cellFrame) + 2.0,
                                   MAX(0.0, NSWidth(cellFrame) - 6.0),
                                   MAX(0.0, NSHeight(cellFrame) - 4.0));

      [WinUIThemeBlendColor(background, WinUIThemeMenuItemHoverColor(self, NO),
                            WinUIThemeMenuItemFade(cell, controlView, highlighted)) set];
      [WinUIThemeRoundedPath(itemRect, WinUIThemeControlCornerRadius(self)) fill];
      return;
    }

  if (enabled == NO)
    {
      selection = WinUIThemeBlendColor(selection,
                                       background,
                                       dark ? 0.48 : 0.34);
    }

  borderColor = WinUIThemeColorWithAlpha(WinUIThemeMenuSelectionBorderColor(self,
                                                                            selection,
                                                                            isHorizontal),
                                         isHorizontal ? (dark ? 0.34 : 0.30)
                                                      : (popupOwned ? (dark ? 0.50 : 0.42)
                                                                    : (dark ? 0.72 : 0.70)));
  WinUIThemeDrawSelectionFill(drawRect, radius, selection, borderColor);
}

- (void) drawTitleForMenuItemCell: (NSMenuItemCell *)cell
                        withFrame: (NSRect)cellFrame
                           inView: (NSView *)controlView
                            state: (GSThemeControlState)state
                     isHorizontal: (BOOL)isHorizontal
{
  BOOL popupButtonDisplay = ([controlView isKindOfClass: [NSMenuView class]] == NO
                             && [cell respondsToSelector: @selector(indexOfSelectedItem)]);
  NSString *title = popupButtonDisplay ? WinUIThemePopupButtonDisplayString(cell)
                                       : [[cell menuItem] title];
  BOOL popupOwned = (isHorizontal == NO
                     && WinUIThemeMenuItemCellOwnedByPopup(cell, controlView));
  BOOL popupHovered = (popupOwned && WinUIThemePopupMenuItemIsHovered(cell, controlView));
  BOOL highlighted = (popupOwned ? popupHovered
                                 : WinUIThemeStateIsHighlighted(state));
  NSRect popupCellFrame = (popupOwned
                           ? WinUIThemePopupMenuAdjustedCellFrame(cell, controlView, cellFrame)
                           : cellFrame);
  NSRect titleRect = (popupOwned
                      ? WinUIThemePopupMenuTitleRect(cell, controlView, cellFrame)
                      : [cell titleRectForBounds: cellFrame]);
  NSColor *textColor = nil;
  NSDictionary *attributes = nil;
  NSAttributedString *attributedTitle = nil;
  NSFont *font = (popupOwned
                  ? WinUIThemePopupMenuTextFont(self, controlView)
                  : [cell font]);
  NSSize titleSize = NSZeroSize;

  WinUIThemeMenuTrace([NSString stringWithFormat: @"drawTitle horizontal=%d title=%@ frame=%@ controlView=%@ titleRect=%@ state=%d",
                                                 isHorizontal,
                                                 title,
                                                 NSStringFromRect(cellFrame),
                                                 controlView,
                                                 NSStringFromRect(titleRect),
                                                 (int)state]);

  if ([title length] == 0)
    {
      return;
    }

  font = WinUIThemeResolvedMenuTextFont(self, font, isHorizontal, popupOwned);

  if ([cell isEnabled] == NO)
    {
      textColor = WinUIThemeColorFromTheme(self,
                                           @"disabledControlTextColor",
                                           [NSColor disabledControlTextColor]);
    }
  else if (popupOwned && [[self settings] highContrastEnabled]
           && WinUIThemePopupMenuItemIsSelected(cell, controlView))
    {
      /* On the selected item's Highlight (#82). */
      textColor = WinUIThemeColorFromTheme(self, @"selectedMenuItemTextColor",
                                           [NSColor selectedMenuItemTextColor]);
    }
  else if (highlighted)
    {
      BOOL systemHighlight = (popupOwned == NO && [[self settings] highContrastEnabled]);

      textColor = WinUIThemeColorFromTheme(self,
                                           systemHighlight ? @"selectedMenuItemTextColor" : @"controlTextColor",
                                           systemHighlight ? [NSColor selectedMenuItemTextColor]
                                                           : [NSColor controlTextColor]);
    }
  else
    {
      textColor = WinUIThemeColorFromTheme(self,
                                           isHorizontal ? @"labelColor" : @"controlTextColor",
                                           [NSColor controlTextColor]);
    }

  attributes = WinUIThemeMenuTextAttributes(font,
                                            textColor,
                                            isHorizontal ? WinUIThemeCenterTextAlignment() : NSLeftTextAlignment);
  attributedTitle = [[[NSAttributedString alloc] initWithString: title
                                                     attributes: attributes] autorelease];
  titleSize = [attributedTitle size];
  /* Access keys, underlined while Alt is held or the bar was reached from
     the keyboard (#78), as Win32 menus show them. */
  if (popupButtonDisplay == NO && popupOwned == NO && WinUIThemeMenuAccessKeysVisible())
    {
      NSRange accessKey = WinUIThemeMenuAccessKeyRange(title);

      if (accessKey.location != NSNotFound)
        {
          NSMutableAttributedString *underlined = AUTORELEASE([attributedTitle mutableCopy]);

          [underlined addAttribute: NSUnderlineStyleAttributeName
                             value: [NSNumber numberWithInteger: NSUnderlineStyleSingle]
                             range: accessKey];
          attributedTitle = underlined;
        }
    }
  if (popupButtonDisplay)
    {
      NSRect drawRect = NSInsetRect(NSIntegralRect(cellFrame), 1.0, 1.0);
      BOOL enabled = [cell isEnabled];

      if (enabled)
        {
          attributes = WinUIThemeMenuTextAttributes(font,
                                                    WinUIThemeColorFromTheme(self, @"labelColor",
                                                                             [NSColor controlTextColor]),
                                                    NSLeftTextAlignment);
          attributedTitle = AUTORELEASE([[NSAttributedString alloc] initWithString: title
                                                                        attributes: attributes]);
        }
      titleRect = drawRect;
      titleRect.origin.x += 11.0;
      titleRect.size.width = MAX(0.0, titleRect.size.width - (WinUIThemeComboBoxGlyphInset + 23.0));
      titleRect.origin.y = floor(NSMidY(drawRect) - (titleSize.height / 2.0));
      titleRect.size.height = ceil(titleSize.height) + 1.0;
      [attributedTitle drawInRect: titleRect];
      WinUIThemeDrawComboBoxGlyph(self, cellFrame, enabled);
      return;
    }
  if (isHorizontal == NO && popupOwned == NO)
    {
      titleRect = NSInsetRect(titleRect, 2.0, 0.0);
      titleRect.size.width = MAX(0.0, titleRect.size.width - 4.0);
    }
  else if (isHorizontal)
    {
      titleRect = NSInsetRect(NSIntegralRect(cellFrame), WinUIThemeMenuBarTitleInset, 0.0);
      titleRect.origin.y = floor(NSMidY(cellFrame) - (titleSize.height / 2.0));
      titleRect.size.height = ceil(titleSize.height) + 1.0;
      [attributedTitle drawInRect: titleRect];
      return;
    }

  titleRect.origin.y = floor(NSMidY(popupOwned ? popupCellFrame : titleRect)
                             - (titleSize.height / 2.0)
                             - (popupOwned ? 1.0 : 0.0));
  titleRect.size.height = ceil(titleSize.height);
  [attributedTitle drawInRect: titleRect];
}

/* Menu bar items: NSMenuView makes each item its title's width plus a 4pt
   edge pad on each side, but -drawTitleForMenuItemCell:... draws the title
   WinUIThemeMenuBarTitleInset in from each edge, which clipped every title
   ("Fil", "Ed"). Widen the title by the difference. */
- (CGFloat) proposedTitleWidth: (CGFloat)proposedWidth
                   forMenuView: (NSMenuView *)aMenuView
{
  if ([aMenuView isHorizontal] == NO)
    {
      return proposedWidth;
    }

  return ceil(proposedWidth)
    + 2.0 * (WinUIThemeMenuBarTitleInset - WinUIThemeMenuViewHorizontalEdgePad);
}

- (void) drawSeparatorItemForMenuItemCell: (NSMenuItemCell *)cell
                                withFrame: (NSRect)cellFrame
                                   inView: (NSView *)controlView
                             isHorizontal: (BOOL)isHorizontal
{
  NSBezierPath *path = [NSBezierPath bezierPath];
  NSColor *separator = WinUIThemeColorFromTheme(self,
                                                @"menuSeparatorColor",
                                                [self menuSeparatorColor]);
  CGFloat leftInset = isHorizontal ? 10.0 : 0.0;
  CGFloat rightInset = isHorizontal ? 12.0 : 0.0;
  CGFloat y = floor(NSMidY(cellFrame)) + 0.5;

  (void)cell;
  (void)controlView;

  [separator set];
  [path setLineWidth: 1.0];
  [path moveToPoint: NSMakePoint(cellFrame.origin.x + leftInset, y)];
  [path lineToPoint: NSMakePoint(NSMaxX(cellFrame) - rightInset, y)];
  [path stroke];
}

- (CGFloat) menuSeparatorInset
{
  return 14.0;
}

- (NSColor *) tableHeaderTextColorForState: (GSThemeControlState)state
{
  NSColor *secondary = WinUIThemeColorFromTheme(self,
                                                @"secondaryLabelColor",
                                                [NSColor disabledControlTextColor]);

  if (WinUIThemeStateIsHighlighted(state))
    {
      return WinUIThemeBlendColor(secondary,
                                  WinUIThemeColorFromTheme(self,
                                                           @"labelColor",
                                                           [NSColor controlTextColor]),
                                  0.18);
    }

  return secondary;
}

- (void) drawTableCornerView: (NSView *)cornerView
                    withClip: (NSRect)aRect
{
  NSColor *background = WinUIThemeColorFromTheme(self,
                                                 @"headerBackgroundColor",
                                                 [NSColor controlColor]);
  NSColor *surface = WinUIThemeColorFromTheme(self,
                                              @"surfaceColor",
                                              [NSColor controlBackgroundColor]);
  NSColor *separator = WinUIThemeColorFromTheme(self,
                                                @"gridColor",
                                                [NSColor gridColor]);
  NSRect drawRect = NSIntersectionRect([cornerView bounds], aRect);
  BOOL dark = [[self settings] prefersDarkAppearance];

  if (NSIsEmptyRect(drawRect))
    {
      return;
    }

  background = WinUIThemeBlendColor(background, surface, dark ? 0.12 : 0.18);
  [background set];
  NSRectFill(drawRect);

  [separator set];
  NSRectFill(NSMakeRect(drawRect.origin.x,
                        [cornerView isFlipped] ? NSMaxY(drawRect) - 1.0 : drawRect.origin.y,
                        drawRect.size.width,
                        1.0));
}

/* The header's background and dividers only: NSTableHeaderCell draws its
   title afterwards with -drawInteriorWithFrame:inView:, in the colour
   -tableHeaderTextColorForState: gives it, inside
   -tableHeaderCellDrawingRectForBounds:. */
- (void) drawTableHeaderCell: (NSTableHeaderCell *)cell
                   withFrame: (NSRect)cellFrame
                      inView: (NSView *)controlView
                       state: (GSThemeControlState)state
{
  NSRect drawRect = NSIntegralRect(cellFrame);
  BOOL dark = [[self settings] prefersDarkAppearance];
  NSColor *background = WinUIThemeColorFromTheme(self,
                                                 @"headerBackgroundColor",
                                                 [NSColor controlColor]);
  NSColor *surface = WinUIThemeColorFromTheme(self,
                                              @"surfaceColor",
                                              [NSColor controlBackgroundColor]);
  NSColor *separator = WinUIThemeColorFromTheme(self,
                                                @"gridColor",
                                                [NSColor gridColor]);
  NSColor *accent = WinUIThemeColorFromTheme(self,
                                             @"accentColor",
                                             [NSColor selectedControlColor]);
  CGFloat dividerY = [controlView isFlipped] ? NSMaxY(drawRect) - 1.0 : drawRect.origin.y;

  /* GNUstep centres header titles by default; WinUI (and Cocoa) start them
     at the leading edge. Titles an app aligned left or right keep that. */
  if ([cell alignment] == WinUIThemeCenterTextAlignment())
    {
      [cell setAlignment: NSLeftTextAlignment];
    }

  background = WinUIThemeBlendColor(background, surface, dark ? 0.12 : 0.18);
  if (WinUIThemeStateIsHighlighted(state))
    {
      background = WinUIThemeBlendColor(background, accent, dark ? 0.10 : 0.05);
    }

  [background set];
  NSRectFill(drawRect);

  [separator set];
  NSRectFill(NSMakeRect(drawRect.origin.x, dividerY, drawRect.size.width, 1.0));

  /* WinUI shows column dividers only while the pointer is over the
     header, where they can be dragged (#28). */
  WinUIThemeTrackHover(controlView);
  if (WinUIThemeViewIsHovered(controlView) || [[self settings] highContrastEnabled])
    {
      NSRectFill(NSMakeRect(NSMaxX(drawRect) - 1.0,
                            drawRect.origin.y + 4.0,
                            1.0,
                            MAX(0.0, drawRect.size.height - 8.0)));
    }
}

/* Titles 12pt in, as WinUI's column headers: NSCell's -titleRectForBounds:
   adds 3pt to this for a bezeled cell, which header cells are. */
- (NSRect) tableHeaderCellDrawingRectForBounds: (NSRect)theRect
{
  return NSInsetRect(theRect, 9.0, 1.0);
}

/* A tab view's content (#49): a card, as the content under a WinUI
   SelectorBar sits on: CardBackgroundFillColorDefault inside
   CardStrokeColorDefault, 8pt corners. */
- (void) drawTabViewBezelRect: (NSRect)aRect
                  tabViewType: (NSTabViewType)type
                       inView: (NSView *)view
{
  if (type != NSTopTabsBezelBorder && type != NSNoTabsBezelBorder)
    {
      [super drawTabViewBezelRect: aRect tabViewType: type inView: view];
      return;
    }
  WinUIThemeFillAndStrokeRoundedRect(NSInsetRect(NSIntegralRect(aRect), 0.5, 0.5),
                                     WinUIThemeOverlayCornerRadius(self),
                                     WinUIThemeBrowserCardColor(self),
                                     WinUIThemeCardStrokeColor(self), 1.0);
}

- (void) drawTabViewRect: (NSRect)rect
                  inView: (NSView *)view
               withItems: (NSArray *)items
            selectedItem: (NSTabViewItem *)selectedItem
{
  NSTabView *tabView = (NSTabView *)view;
  NSTabViewType type = [tabView tabViewType];
  NSRect bounds = [view bounds];
  NSRect contentRect = [self tabViewBackgroundRectForBounds: bounds tabViewType: type];
  NSRect stripRect = NSMakeRect(bounds.origin.x,
                                [view isFlipped] ? bounds.origin.y : NSMaxY(contentRect),
                                bounds.size.width,
                                [self tabHeightForType: type]);
  BOOL flipped = [view isFlipped];
  /* A strip too short for a label and the pill (compact metrics' GSTheme
     height, #31): the label centred, the pill across the card's top edge,
     where WinUI's Pivot draws its indicator. */
  BOOL tight = (NSHeight(stripRect) < 28.0);
  CGFloat x = bounds.origin.x + 4.0;
  NSUInteger index = 0;
  NSColor *accent = WinUIThemeColorFromTheme(self, @"accentColor", [NSColor selectedControlColor]);
  NSFont *font = WinUIThemePreferredControlFont(self, [NSFont systemFontOfSize: 0.0], NO);
  Ivar rectIvar = class_getInstanceVariable([NSTabViewItem class], "_rect");

  (void)rect;

  if (type != NSTopTabsBezelBorder)
    {
      [super drawTabViewRect: rect
                      inView: view
                   withItems: items
                selectedItem: selectedItem];
      return;
    }

  [self drawTabViewBezelRect: contentRect tabViewType: type inView: view];

  /* Top tabs are WinUI's SelectorBar (#49): text items 12pt in from
     their sides, the selected one in the primary text colour over a
     3x16pt accent pill, the rest in the secondary colour. Each item's
     rect is recorded as -drawLabel:inRect: would, for NSTabView's
     -tabViewItemAtPoint:, or a click on a tab selected nothing. */
  for (index = 0; index < [items count]; index++)
    {
      NSTabViewItem *item = [items objectAtIndex: index];
      NSString *title = [item label];
      BOOL selected = (item == selectedItem);
      NSColor *textColor = selected
        ? WinUIThemeColorFromTheme(self, @"labelColor", [NSColor controlTextColor])
        : WinUIThemeColorFromTheme(self, @"secondaryLabelColor", [NSColor disabledControlTextColor]);
      NSDictionary *attributes = WinUIThemeMenuTextAttributes(font, textColor, WinUIThemeCenterTextAlignment());
      NSSize labelSize = [title sizeWithAttributes: attributes];
      CGFloat tabWidth = MAX(40.0, ceil(labelSize.width + 24.0));
      NSRect tabRect = NSMakeRect(x, NSMinY(stripRect), tabWidth, NSHeight(stripRect));
      NSRect labelRect = NSInsetRect(tabRect, 12.0, 0.0);

      if (rectIvar != NULL)
        {
          *(NSRect *)((char *)item + ivar_getOffset(rectIvar)) = tabRect;
        }
      if (selected)
        {
          NSRect pill = NSMakeRect(floor(NSMidX(tabRect) - 8.0),
                                   tight ? (flipped ? NSMaxY(tabRect) - 1.5 : NSMinY(tabRect) - 1.5)
                                         : (flipped ? NSMaxY(tabRect) - 5.0 : NSMinY(tabRect) + 2.0),
                                   16.0, 3.0);

          [accent set];
          [WinUIThemeRoundedPath(pill, 1.5) fill];
        }

      /* Centred, 2pt up, clear of the pill (centred in a tight strip). */
      labelRect.origin.y = floor(NSMidY(tabRect) - (labelSize.height / 2.0))
        + (tight ? 0.0 : (flipped ? -2.0 : 2.0));
      labelRect.size.height = labelSize.height;
      [title drawInRect: labelRect withAttributes: attributes];
      x += tabWidth;
    }
}

- (void) drawScrollViewRect: (NSRect)rect
                     inView: (NSView *)view
{
  NSScrollView *scrollView = (NSScrollView *)view;
  NSBorderType borderType = [scrollView borderType];
  NSColor *surface = WinUIThemeColorFromTheme(self,
                                              @"surfaceColor",
                                              [NSColor controlBackgroundColor]);
  NSColor *borderColor = WinUIThemeDataViewBorderColor(self);
  NSColor *railColor = WinUIThemeDataViewRailColor(self);
  NSRect bounds = NSInsetRect(NSIntegralRect([view bounds]), 0.5, 0.5);
  CGFloat radius = WinUIThemeOverlayCornerRadius(self);
  NSBezierPath *path = nil;
  NSScroller *verticalScroller = [scrollView verticalScroller];
  NSScroller *horizontalScroller = [scrollView horizontalScroller];

  (void)rect;

  if (borderType == NSNoBorder)
    {
      return;
    }

  path = WinUIThemeRoundedPath(bounds, radius);
  [surface set];
  [path fill];

  [borderColor set];
  [path setLineWidth: 1.0];
  [path stroke];

  /* Scroll bars over the content have no rail (#29); always shown, they
     sit on one, as WinUI's do, without a dividing line. */
  if (WinUIThemeUsesOverlayScrollers())
    {
      return;
    }
  if ([scrollView hasVerticalScroller] && verticalScroller != nil)
    {
      [railColor set];
      NSRectFill([verticalScroller frame]);
    }
  if ([scrollView hasHorizontalScroller] && horizontalScroller != nil)
    {
      [railColor set];
      NSRectFill([horizontalScroller frame]);
    }
}

- (void) drawTableViewBackgroundInClipRect: (NSRect)clipRect
                                    inView: (NSView *)view
                       withBackgroundColor: (NSColor *)backgroundColor
{
  NSTableView *tableView = (NSTableView *)view;
  BOOL outline = [tableView isKindOfClass: [NSOutlineView class]];
  NSColor *rowBackground = WinUIThemeColorFromTheme(self,
                                                    @"rowBackgroundColor",
                                                    backgroundColor);
  NSColor *alternateRowBackground = WinUIThemeColorFromTheme(self,
                                                             @"alternateRowBackgroundColor",
                                                             rowBackground);
  CGFloat rowHeight = [tableView rowHeight];
  NSInteger startingRow = [tableView rowAtPoint: NSMakePoint(0.0, NSMinY(clipRect))];
  NSInteger endingRow = [tableView rowAtPoint: NSMakePoint(0.0, NSMaxY(clipRect))];
  NSInteger row = 0;

  [rowBackground set];
  NSRectFill(clipRect);
  WinUIThemeDrawTableHover(self, tableView, clipRect);

  if ([tableView usesAlternatingRowBackgroundColors] == NO || rowHeight <= 0.0)
    {
      return;
    }

  if (startingRow < 0)
    {
      startingRow = 0;
    }
  if (endingRow < 0)
    {
      endingRow = [tableView numberOfRows] - 1;
    }

  for (row = startingRow; row <= endingRow; row++)
    {
      NSRect rowRect = NSIntersectionRect([tableView rectOfRow: row], clipRect);

      if ((row % 2) == 1 && NSIsEmptyRect(rowRect) == NO)
        {
          if (outline)
            {
              WinUIThemeDrawSelectionFill(NSInsetRect(rowRect, 6.0, 0.0),
                                          8.0,
                                          alternateRowBackground,
                                          nil);
            }
          else
            {
              [alternateRowBackground set];
              NSRectFill(rowRect);
            }
        }
    }
}

- (void) drawTableViewGridInClipRect: (NSRect)aRect
                              inView: (NSView *)view
{
  NSTableView *tableView = (NSTableView *)view;
  BOOL outline = [tableView isKindOfClass: [NSOutlineView class]];
  NSInteger startingRow = [tableView rowAtPoint: NSMakePoint(0.0, NSMinY(aRect))];
  NSInteger endingRow = [tableView rowAtPoint: NSMakePoint(0.0, NSMaxY(aRect))];
  NSInteger row = 0;
  NSInteger column = 0;
  NSInteger columnCount = [tableView numberOfColumns];
  NSTableViewGridLineStyle mask = [tableView gridStyleMask];
  NSColor *gridColor = WinUIThemeColorWithAlpha(WinUIThemeColorFromTheme(self,
                                                                         @"gridColor",
                                                                         [tableView gridColor]),
                                                [[self settings] prefersDarkAppearance] ? 0.68 : 1.0);

  if (mask == NSTableViewGridNone)
    {
      return;
    }

  [gridColor set];

  if (startingRow < 0)
    {
      startingRow = 0;
    }
  if (endingRow < 0)
    {
      endingRow = [tableView numberOfRows] - 1;
    }

  if ((mask & NSTableViewSolidHorizontalGridLineMask) != 0)
    {
      for (row = startingRow; row <= endingRow; row++)
        {
          NSRect rowRect = NSIntersectionRect([tableView rectOfRow: row], aRect);

          if (NSIsEmptyRect(rowRect) == NO)
            {
              CGFloat leftInset = outline ? 14.0 : 0.0;
              CGFloat rightInset = outline ? 16.0 : 0.0;

              NSRectFill(NSMakeRect(rowRect.origin.x + leftInset,
                                    NSMaxY(rowRect) - 1.0,
                                    MAX(0.0, rowRect.size.width - leftInset - rightInset),
                                    1.0));
            }
        }
    }

  if (outline || (mask & NSTableViewSolidVerticalGridLineMask) == 0)
    {
      return;
    }

  for (column = 0; column < columnCount; column++)
    {
      NSRect columnRect = NSIntersectionRect([tableView rectOfColumn: column], aRect);

      if (NSIsEmptyRect(columnRect) == NO)
        {
          NSRectFill(NSMakeRect(NSMaxX(columnRect) - 1.0,
                                columnRect.origin.y,
                                1.0,
                                columnRect.size.height));
        }
    }
}

/* WinUI's ListView and TreeView selection (#43): a selected row gets
   SubtleFillColorSecondary, 4pt corners, 4pt in from the sides and 2pt from
   its neighbours, and a 3x16pt accent pill at its leading edge (in an
   inactive window, the secondary text colour). Its text stays the primary
   colour. High contrast keeps the system highlight. Column selection is
   unchanged. */
- (void) highlightTableViewSelectionInClipRect: (NSRect)clipRect
                                        inView: (NSView *)view
                              selectingColumns: (BOOL)selectingColumns
{
  NSTableView *tableView = (NSTableView *)view;
  BOOL active = WinUIThemeViewIsActive(view);
  BOOL outline = [tableView isKindOfClass: [NSOutlineView class]];
  BOOL highContrast = [[self settings] highContrastEnabled];
  BOOL dark = [[self settings] prefersDarkAppearance];
  NSIndexSet *selectedIndexes = selectingColumns
    ? [tableView selectedColumnIndexes]
    : [tableView selectedRowIndexes];
  NSColor *fillColor = active
    ? WinUIThemeColorFromTheme(self,
                               @"highlightedTableRowBackgroundColor",
                               [NSColor selectedTextBackgroundColor])
    : WinUIThemeColorFromTheme(self,
                               @"selectedInactiveColor",
                               [NSColor secondarySelectedControlColor]);
  NSColor *pillColor = active
    ? WinUIThemeColorFromTheme(self, @"accentColor", [NSColor selectedControlColor])
    : WinUIThemeColorFromTheme(self, @"secondaryLabelColor", [NSColor controlTextColor]);
  NSUInteger index = [selectedIndexes firstIndex];

  if (selectingColumns == NO && highContrast == NO)
    {
      NSColor *rows = WinUIThemeColorFromTheme(self, @"rowBackgroundColor",
                                               [NSColor controlBackgroundColor]);

      fillColor = WinUIThemeBlendColor(rows, dark ? [NSColor whiteColor] : [NSColor blackColor],
                                       dark ? 0.06 : 0.037);
    }

  while (index != NSNotFound)
    {
      NSRect selectionRect = selectingColumns
        ? [tableView rectOfColumn: index]
        : [tableView rectOfRow: index];

      if (selectingColumns)
        {
          selectionRect = NSInsetRect(NSIntersectionRect(selectionRect, clipRect), 1.0, 2.0);
          if (NSIsEmptyRect(selectionRect) == NO)
            {
              WinUIThemeDrawSelectionFill(selectionRect,
                                          WinUIThemeControlCornerRadius(self),
                                          fillColor,
                                          WinUIThemeSelectionBorderColor(self, fillColor, active, outline));
            }
        }
      else if (highContrast)
        {
          selectionRect = NSIntersectionRect(selectionRect, clipRect);
          if (NSIsEmptyRect(selectionRect) == NO)
            {
              [fillColor set];
              NSRectFill(selectionRect);
            }
        }
      else if (NSIntersectsRect(selectionRect, clipRect))
        {
          NSRect itemRect = NSInsetRect(selectionRect, 4.0, NSHeight(selectionRect) > 20.0 ? 2.0 : 1.0);
          CGFloat pillHeight = MIN(16.0, MAX(6.0, NSHeight(itemRect) - 8.0));
          NSRect pill = NSMakeRect(NSMinX(itemRect),
                                   floor(NSMidY(itemRect) - pillHeight / 2.0),
                                   3.0, pillHeight);
          NSGraphicsContext *context = [NSGraphicsContext currentContext];

          [context saveGraphicsState];
          [[NSBezierPath bezierPathWithRect: clipRect] addClip];
          [fillColor set];
          [WinUIThemeRoundedPath(itemRect, WinUIThemeControlCornerRadius(self)) fill];
          [pillColor set];
          [WinUIThemeRoundedPath(pill, 1.5) fill];
          [context restoreGraphicsState];
        }

      index = [selectedIndexes indexGreaterThanIndex: index];
    }
}

- (NSRect) drawOutlineCell: (NSTableColumn *)tb
               outlineView: (NSOutlineView *)outlineView
                      item: (id)item
               drawingRect: (NSRect)inputRect
                  rowIndex: (NSInteger)rowIndex
{
  NSRect drawingRect = inputRect;
  NSInteger level = MAX(0, [outlineView levelForItem: item]);
  CGFloat indentation = [outlineView indentationPerLevel] * level;
  BOOL expandable = [outlineView isExpandable: item];
  BOOL expanded = expandable ? [outlineView isItemExpanded: item] : NO;
  BOOL selected = [[outlineView selectedRowIndexes] containsIndex: rowIndex];
  NSRect glyphRect = NSZeroRect;
  NSColor *glyphColor = nil;
  /* The chevron's slot: 12pt for 14pt text, growing with the text as the
     menu's chevron does (large-text sweep, #13737). libs-gui's expand
     click spans its own image's width plus 10pt, about 22pt, so at 225%
     (21pt) the glyph's last 2pt or so fall outside it. */
  CGFloat glyph = 12.0;

  if (tb != [outlineView outlineTableColumn])
    {
      return inputRect;
    }

  /* WinUI's TreeView (#51): each level indented, the chevron in a 12pt
     slot before the title (empty on leaf rows, so titles line up). Both
     from the row's indented edge: -frameOfOutlineCellAtRow: already
     includes the indentation, and adding it again put a nested row's
     chevron over its title. */
  glyph = WinUIThemeMenuGlyphSize([NSFont systemFontOfSize: 0.0]);
  glyphRect = NSMakeRect(NSMinX(inputRect) + indentation + 3.0,
                         floor(NSMidY(inputRect) - glyph / 2.0),
                         glyph, glyph);

  glyphColor = (selected && [[self settings] highContrastEnabled])
    ? WinUIThemeColorFromTheme(self,
                               @"selectedMenuItemTextColor",
                               [NSColor selectedMenuItemTextColor])
    : WinUIThemeColorFromTheme(self, @"secondaryLabelColor", [NSColor controlTextColor]);

  if (expandable)
    {
      WinUIThemeDrawMenuChevronSized(glyphRect,
                                     expanded ? WinUIThemeMenuChevronDown : WinUIThemeMenuChevronRight,
                                     glyphColor, 7.0 * glyph / 12.0, 1.5 * glyph / 12.0);
    }

  /* The title after the slot and 3pt either side: 18pt at 14pt text. */
  drawingRect.origin.x += indentation + glyph + 6.0;
  drawingRect.size.width = MAX(0.0, drawingRect.size.width - indentation - glyph - 6.0);
  return drawingRect;
}

- (NSImage *) branchImage
{
  return WinUIThemeCreateDisclosureImage(self, WinUIThemeMenuChevronRight, NO);
}

- (NSImage *) highlightedBranchImage
{
  return WinUIThemeCreateDisclosureImage(self, WinUIThemeMenuChevronDown, YES);
}

- (void) drawTableViewRow: (NSInteger)rowIndex
                 clipRect: (NSRect)clipRect
                   inView: (NSTableView *)tableView
{
  BOOL began = WinUIThemeBeginRow(self, rowIndex, tableView);

  [super drawTableViewRow: rowIndex clipRect: clipRect inView: tableView];
  WinUIThemeEndRow(began);
}

- (void) drawOutlineViewRow: (NSInteger)rowIndex
                   clipRect: (NSRect)clipRect
                     inView: (NSOutlineView *)outlineView
{
  BOOL began = WinUIThemeBeginRow(self, rowIndex, outlineView);

  [super drawOutlineViewRow: rowIndex clipRect: clipRect inView: outlineView];
  WinUIThemeEndRow(began);
}

@end

@implementation WinUITheme (MenusAndDataOverrides)

/* Tool tips (#39, #22): WinUI's ToolTip, the flyout's colours and border
   with 4pt corners from DWM where it gives them (Windows 11), Caption text
   inside ToolTipBorderPadding (9, 6, 9 and 8 points from the left, top,
   right and bottom), in place of libs-gui's black box 2pt round its text in
   the system tool-tip colours. */
static const CGFloat WinUIThemeToolTipPaddingLeft = 9.0;
static const CGFloat WinUIThemeToolTipPaddingTop = 6.0;
static const CGFloat WinUIThemeToolTipPaddingRight = 9.0;
static const CGFloat WinUIThemeToolTipPaddingBottom = 8.0;
/* libs-gui's window round the text: 2pt each side, and a point it adds to
   the text's size. */
static const CGFloat WinUIThemeToolTipGNUstepMargin = 4.0;
static const CGFloat WinUIThemeToolTipGNUstepFudge = 1.0;
/* How much lower the theme put the tip than libs-gui asked, so that the
   moves libs-gui makes as the pointer moves keep it there. */
static CGFloat WinUIThemeToolTipDrop = 0.0;

/* libs-gui sizes the tip's window to its text and 2pt each side, and
   places it below the pointer. The theme pads it as WinUI does, keeping
   its top edge where libs-gui put it (clear of the pointer) and on the
   screen. */
/* The screen the pointer is on, or nil. */
static NSScreen *
WinUIThemeScreenUnderPointer(void)
{
  NSPoint pointer = [NSEvent mouseLocation];
  NSEnumerator *enumerator = [[NSScreen screens] objectEnumerator];
  NSScreen *screen = nil;

  while ((screen = [enumerator nextObject]) != nil)
    {
      if (NSPointInRect(pointer, [screen frame]))
        {
          return screen;
        }
    }
  return nil;
}

- (void) _overrideGSTTPanelMethod_setFrame: (NSRect)frame display: (BOOL)flag
{
  typedef void (*SetFrameIMP)(id, SEL, NSRect, BOOL);
  SetFrameIMP originalIMP = (SetFrameIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSTTPanel"));
  NSWindow *window = (NSWindow *)self;
  GSTheme *current = [GSTheme theme];
  NSAttributedString *text = nil;

  if ([current isKindOfClass: [WinUITheme class]] && NSIsEmptyRect(frame) == NO)
    {
      NSView *content = [window contentView];

      if ([content isKindOfClass: NSClassFromString(@"GSTTView")])
        {
          text = [content valueForKey: @"text"];
        }
    }
  if (text != nil)
    {
      NSSize textSize = [text size];
      NSSize asked;
      NSSize askedScaled;
      CGFloat guiScale = [window userSpaceScaleFactor];
      /* How much libs-gui scaled the text's room by: 1 before gui 0.33. */
      CGFloat textScale = 0.0;

      /* As libs-gui measures it: wrapped at 300pt. */
      if (textSize.width > 300.0)
        {
          textSize = [text boundingRectWithSize: NSMakeSize(300.0, 1e7) options: 0].size;
        }
      if (guiScale <= 0.0)
        {
          guiScale = 1.0;
        }
      asked = NSMakeSize(textSize.width + WinUIThemeToolTipGNUstepFudge + WinUIThemeToolTipGNUstepMargin,
                         textSize.height + WinUIThemeToolTipGNUstepFudge + WinUIThemeToolTipGNUstepMargin);
      /* gui 0.33 scales the text's room (not its 2pt margins) by the
         panel's scale factor. */
      askedScaled = NSMakeSize((textSize.width + WinUIThemeToolTipGNUstepFudge) * guiScale
                                 + WinUIThemeToolTipGNUstepMargin,
                               (textSize.height + WinUIThemeToolTipGNUstepFudge) * guiScale
                                 + WinUIThemeToolTipGNUstepMargin);
      if (fabs(NSWidth(frame) - asked.width) <= 1.0 && fabs(NSHeight(frame) - asked.height) <= 1.0)
        {
          textScale = 1.0;
        }
      else if (fabs(NSWidth(frame) - askedScaled.width) <= 1.0
               && fabs(NSHeight(frame) - askedScaled.height) <= 1.0)
        {
          textScale = guiScale;
        }
      NSScreen *pointerScreen = WinUIThemeScreenUnderPointer();
      /* The tip stays on the screen the pointer is on: the panel's own
         screen is where it last showed. */
      NSRect visible = [(pointerScreen != nil ? pointerScreen
                         : ([window screen] != nil ? [window screen] : [NSScreen mainScreen])) visibleFrame];

      if (textScale > 0.0)
        {
          /* libs-gui places a new tip just off the pointer and keeps it on
             the main screen (the key window's), so a tip for a view on
             another monitor opened on the main one. There, it's placed
             as libs-gui does and kept on the pointer's screen. */
          if (pointerScreen != nil && pointerScreen != [NSScreen mainScreen])
            {
              NSPoint pointer = [NSEvent mouseLocation];

              frame.origin = NSMakePoint(pointer.x + 8.0, pointer.y - 15.0 - NSHeight(frame));
              visible = [pointerScreen visibleFrame];
            }
          /* A new tip: pad it. libs-gui gives the size in points as the
             window's frame, which is in pixels; on a scaled display the
             window draws its text at the screen's scale, so the padded
             size is scaled too. */
          CGFloat scale = MAX(1.0, (pointerScreen != nil) ? [pointerScreen userSpaceScaleFactor]
                                                          : [window userSpaceScaleFactor]);
          CGFloat width = ((NSWidth(frame) - WinUIThemeToolTipGNUstepMargin) / textScale
            + WinUIThemeToolTipPaddingLeft + WinUIThemeToolTipPaddingRight) * scale;
          CGFloat height = ((NSHeight(frame) - WinUIThemeToolTipGNUstepMargin) / textScale
            + WinUIThemeToolTipPaddingTop + WinUIThemeToolTipPaddingBottom) * scale;

          /* The tip hides as the pointer leaves its view's window. */
          WinUIThemeAskForPointerLeave();
          WinUIThemeToolTipDrop = ceil(height) - NSHeight(frame);
          frame.size = NSMakeSize(ceil(width), ceil(height));
          frame.origin.y -= WinUIThemeToolTipDrop;
        }
      else if (NSEqualSizes(frame.size, [window frame].size))
        {
          /* libs-gui moving it with the pointer. */
          frame.origin.y -= WinUIThemeToolTipDrop;
        }
      if (NSMinY(frame) < NSMinY(visible))
        {
          frame.origin.y = NSMinY(visible);
        }
      if (NSMaxX(frame) > NSMaxX(visible))
        {
          frame.origin.x = MAX(NSMinX(visible), NSMaxX(visible) - NSWidth(frame));
        }
      /* A screen shorter than the main one, or beside it. */
      if (NSMaxY(frame) > NSMaxY(visible))
        {
          frame.origin.y = MAX(NSMinY(visible), NSMaxY(visible) - NSHeight(frame));
        }
      if (NSMinX(frame) < NSMinX(visible))
        {
          frame.origin.x = NSMinX(visible);
        }
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, frame, flag);
    }
}

- (void) _overrideGSTTViewMethod_drawRect: (NSRect)dirtyRect
{
  typedef void (*DrawRectIMP)(id, SEL, NSRect);
  DrawRectIMP originalIMP = (DrawRectIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSTTView"));
  NSView *view = (NSView *)self;
  GSTheme *current = [GSTheme theme];
  WinUITheme *theme = [current isKindOfClass: [WinUITheme class]] ? (WinUITheme *)current : nil;
  NSAttributedString *text = nil;
  NSMutableAttributedString *colored = nil;
  NSColor *background = nil;
  NSColor *border = nil;
  NSRect bounds = [view bounds];

  if (theme == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, dirtyRect);
        }
      return;
    }

  background = WinUIThemeColorFromTheme(theme, @"menuBackgroundColor", [NSColor controlBackgroundColor]);
  border = WinUIThemeColorFromTheme(theme, @"menuBorderColor", [NSColor controlShadowColor]);
  WinUIThemeWindowIntegrationRoundPopupWindow([view window], YES, border);
  [background set];
  NSRectFill(bounds);
  [border set];
  NSFrameRect(bounds);

  text = [view valueForKey: @"text"];
  if ([text length] > 0)
    {
      colored = AUTORELEASE([text mutableCopy]);
      [colored addAttribute: NSForegroundColorAttributeName
                      value: WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor])
                      range: NSMakeRange(0, [colored length])];
      [colored drawInRect: NSMakeRect(NSMinX(bounds) + WinUIThemeToolTipPaddingLeft,
                                      NSMinY(bounds) + WinUIThemeToolTipPaddingBottom,
                                      NSWidth(bounds) - WinUIThemeToolTipPaddingLeft
                                        - WinUIThemeToolTipPaddingRight,
                                      NSHeight(bounds) - WinUIThemeToolTipPaddingTop
                                        - WinUIThemeToolTipPaddingBottom)];
    }
}

/* Items of a pop-up button's menu are laid out by the theme (title and
   check mark only), so they report no image, key equivalent or state image
   and draw none; other menu items keep libs-gui's layout. */
- (NSCellImagePosition) _overrideNSMenuItemCellMethod_imagePosition
{
  typedef NSCellImagePosition (*ImagePositionIMP)(id, SEL);
  ImagePositionIMP originalIMP = (ImagePositionIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);

  if (WinUIThemeUsesPopupButtonCellLayout((NSMenuItemCell *)self))
    {
      return NSNoImage;
    }

  return (originalIMP != NULL) ? originalIMP(self, _cmd) : NSNoImage;
}

- (CGFloat) _overrideNSMenuItemCellMethod_imageWidth
{
  typedef CGFloat (*ImageWidthIMP)(id, SEL);
  ImageWidthIMP originalIMP = (ImageWidthIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);

  if (WinUIThemeUsesPopupButtonCellLayout((NSMenuItemCell *)self))
    {
      return 0.0;
    }

  return (originalIMP != NULL) ? originalIMP(self, _cmd) : 0.0;
}

- (NSRect) _overrideNSMenuItemCellMethod_imageRectForBounds: (NSRect)cellFrame
{
  typedef NSRect (*ImageRectIMP)(id, SEL, NSRect);
  ImageRectIMP originalIMP = (ImageRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);

  if (WinUIThemeUsesPopupButtonCellLayout((NSMenuItemCell *)self))
    {
      return NSZeroRect;
    }

  return (originalIMP != NULL) ? originalIMP(self, _cmd, cellFrame) : NSZeroRect;
}

- (NSRect) _overrideNSMenuItemCellMethod_keyEquivalentRectForBounds: (NSRect)cellFrame
{
  typedef NSRect (*KeyEquivalentRectIMP)(id, SEL, NSRect);
  KeyEquivalentRectIMP originalIMP = (KeyEquivalentRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);

  if (WinUIThemeUsesPopupButtonCellLayout((NSMenuItemCell *)self))
    {
      return NSZeroRect;
    }

  return (originalIMP != NULL) ? originalIMP(self, _cmd, cellFrame) : NSZeroRect;
}

- (CGFloat) _overrideNSMenuItemCellMethod_stateImageWidth
{
  typedef CGFloat (*StateImageWidthIMP)(id, SEL);
  StateImageWidthIMP originalIMP = (StateImageWidthIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);
  NSMenuItemCell *cell = (NSMenuItemCell *)self;

  CGFloat width = 0.0;

  if (WinUIThemeUsesPopupButtonCellLayout(cell))
    {
      return 0.0;
    }

  width = (originalIMP != NULL) ? originalIMP(self, _cmd) : 0.0;
  /* An item that shows a state: its column holds the check glyph at the
     chevron's size, which grows with the text (#789). */
  if (width > 0.0 && [[GSTheme theme] isKindOfClass: [WinUITheme class]]
      && [[cell menuView] isHorizontal] == NO)
    {
      NSFont *font = [cell font] != nil ? [cell font] : [NSFont menuFontOfSize: 0.0];

      width = MAX(width, WinUIThemeMenuGlyphSize(font));
    }
  return width;
}

- (CGFloat) _overrideNSMenuItemCellMethod_keyEquivalentWidth
{
  typedef CGFloat (*KeyEquivalentWidthIMP)(id, SEL);
  KeyEquivalentWidthIMP originalIMP = (KeyEquivalentWidthIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);
  NSMenuItemCell *cell = (NSMenuItemCell *)self;

  CGFloat width = 0.0;

  if (WinUIThemeUsesPopupButtonCellLayout(cell))
    {
      return 0.0;
    }

  width = (originalIMP != NULL) ? originalIMP(self, _cmd) : 0.0;
  if ([[cell menuView] isHorizontal] == NO && (width > 0.0 || [[cell menuItem] hasSubmenu]))
    {
      /* MenuFlyoutItem: 24pt between the text and the accelerator, and
         padding after it. */
      NSFont *font = [cell font] != nil ? [cell font] : [NSFont menuFontOfSize: 0.0];

      width = MAX(width, WinUIThemeMenuGlyphSize(font)) + WinUIThemeMenuKeyEquivalentGap
        + WinUIThemeMenuKeyEquivalentTrailing;
    }
  return width;
}

- (NSRect) _overrideNSMenuItemCellMethod_stateImageRectForBounds: (NSRect)cellFrame
{
  typedef NSRect (*StateRectIMP)(id, SEL, NSRect);
  StateRectIMP originalIMP = (StateRectIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);
  NSMenuItemCell *cell = (NSMenuItemCell *)self;

  if (WinUIThemeUsesPopupButtonCellLayout(cell))
    {
      return NSZeroRect;
    }

  return (originalIMP != NULL) ? originalIMP(self, _cmd, cellFrame) : cellFrame;
}

- (void) _overrideNSMenuItemCellMethod_drawKeyEquivalentWithFrame: (NSRect)cellFrame
                                                           inView: (NSView *)controlView
{
  typedef void (*DrawKeyEquivalentIMP)(id, SEL, NSRect, NSView *);
  DrawKeyEquivalentIMP originalIMP = (DrawKeyEquivalentIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);
  NSMenuItemCell *cell = (NSMenuItemCell *)self;

  GSTheme *current = [GSTheme theme];
  WinUITheme *theme = [current isKindOfClass: [WinUITheme class]] ? (WinUITheme *)current : nil;
  NSRect keyRect;
  NSColor *color = nil;

  if (WinUIThemeUsesPopupButtonCellLayout(cell))
    {
      return;
    }
  if (theme == nil || [[cell menuView] isHorizontal])
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, cellFrame, controlView);
        }
      return;
    }

  keyRect = [cell keyEquivalentRectForBounds: cellFrame];
  keyRect.size.width = MAX(0.0, NSWidth(keyRect) - WinUIThemeMenuKeyEquivalentTrailing);
  color = [cell isEnabled]
    ? WinUIThemeColorFromTheme(theme, @"secondaryLabelColor", [NSColor controlTextColor])
    : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);
  if ([cell isHighlighted] && [[theme settings] highContrastEnabled])
    {
      color = WinUIThemeColorFromTheme(theme, @"selectedMenuItemTextColor", [NSColor selectedMenuItemTextColor]);
    }

  if ([[cell menuItem] hasSubmenu])
    {
      NSFont *font = [cell font] != nil ? [cell font] : [NSFont menuFontOfSize: 0.0];
      CGFloat glyph = WinUIThemeMenuGlyphSize(font);

      WinUIThemeDrawMenuChevronSized(NSMakeRect(NSMaxX(keyRect) - glyph, NSMidY(keyRect) - glyph / 2.0,
                                                glyph, glyph),
                                     WinUIThemeMenuChevronRight,
                                     color,
                                     7.0 * glyph / 12.0,
                                     1.5 * glyph / 12.0);
    }
  else
    {
      NSString *key = [cell _keyEquivalentString];

      if ([key length] > 0)
        {
          NSFont *font = [cell font] != nil ? [cell font] : [NSFont menuFontOfSize: 0.0];
          NSDictionary *attributes = WinUIThemeMenuTextAttributes(font, color, WinUIThemeRightTextAlignment());
          NSSize size = [key sizeWithAttributes: attributes];
          NSRect textRect = NSMakeRect(NSMinX(keyRect),
                                       floor(NSMidY(keyRect) - size.height / 2.0),
                                       NSWidth(keyRect),
                                       ceil(size.height));

          [key drawInRect: textRect withAttributes: attributes];
        }
    }
}

- (void) _overrideNSMenuItemCellMethod_drawStateImageWithFrame: (NSRect)cellFrame
                                                        inView: (NSView *)controlView
{
  typedef void (*DrawStateImageIMP)(id, SEL, NSRect, NSView *);
  DrawStateImageIMP originalIMP = (DrawStateImageIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);
  NSMenuItemCell *cell = (NSMenuItemCell *)self;

  GSTheme *current = [GSTheme theme];
  NSMenuItem *item = [cell menuItem];
  NSInteger state = [item state];

  if (WinUIThemeUsesPopupButtonCellLayout(cell))
    {
      return;
    }

  /* ToggleMenuFlyoutItem's check: WinUI's check glyph (E73E) in the
     text's colour, at the chevron's size for this font, 12pt for 14pt
     text and 21pt at 225%; libs-gui's bitmap stayed 12pt (#789). The
     mixed state is a centred dash of the same width. */
  if ([current isKindOfClass: [WinUITheme class]] && [[cell menuView] isHorizontal] == NO
      && WinUIThemeMenuItemUsesStockStateImage(item, state))
    {
      WinUITheme *theme = (WinUITheme *)current;
      NSFont *font = [cell font] != nil ? [cell font] : [NSFont menuFontOfSize: 0.0];
      CGFloat glyph = WinUIThemeMenuGlyphSize(font);
      NSRect column = [cell stateImageRectForBounds: cellFrame];
      NSColor *color = [cell isEnabled]
        ? WinUIThemeColorFromTheme(theme, @"controlTextColor", [NSColor controlTextColor])
        : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]);

      if ([cell isHighlighted] && [[theme settings] highContrastEnabled])
        {
          color = WinUIThemeColorFromTheme(theme, @"selectedMenuItemTextColor", [NSColor selectedMenuItemTextColor]);
        }
      if (state == NSOnState)
        {
          /* The tick fills about 47% of its box (WinUIThemeDrawCheckmark
             is laid out for WinUI's 12px glyph in a 20px box), so the box
             is 20/12 of the glyph. The tick is drawn for a flipped view,
             as an NSButton is; NSMenuView isn't, so turn it over. */
          CGFloat box = round(glyph * 20.0 / 12.0);
          NSRect rect = NSMakeRect(round(NSMidX(column) - box / 2.0), round(NSMidY(column) - box / 2.0),
                                   box, box);
          NSAffineTransform *flip = nil;

          if ([controlView isFlipped] == NO)
            {
              flip = [NSAffineTransform transform];
              [flip translateXBy: 0.0 yBy: NSMinY(rect) + NSMaxY(rect)];
              [flip scaleXBy: 1.0 yBy: -1.0];
              [NSGraphicsContext saveGraphicsState];
              [flip concat];
            }
          WinUIThemeDrawCheckmark(rect, color);
          if (flip != nil)
            {
              [NSGraphicsContext restoreGraphicsState];
            }
        }
      else
        {
          CGFloat thickness = MAX(1.5, round(1.5 * glyph / 12.0 * 2.0) / 2.0);
          NSRect dash = NSMakeRect(round(NSMidX(column) - glyph * 4.0 / 12.0),
                                   round(NSMidY(column) - thickness / 2.0),
                                   round(glyph * 8.0 / 12.0), thickness);

          [color set];
          NSRectFill(dash);
        }
      return;
    }

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, cellFrame, controlView);
    }
}

- (void) _overrideNSMenuItemCellMethod_drawImageWithFrame: (NSRect)cellFrame
                                                    inView: (NSView *)controlView
{
  typedef void (*DrawImageIMP)(id, SEL, NSRect, NSView *);
  DrawImageIMP originalIMP = (DrawImageIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuItemCell class]);
  NSMenuItemCell *cell = (NSMenuItemCell *)self;

  if (WinUIThemeUsesPopupButtonCellLayout(cell))
    {
      return;
    }

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, cellFrame, controlView);
    }
}

/* A table built in code starts with libs-gui's defaults: 16pt rows, both
   grid lines, and 5x2pt intercell spacing. Those become WinUI's (#28):
   32pt rows (the theme's table row height, scaled with the desktop), no
   grid, and rows that meet. Tables from nibs keep their archived values,
   and an app's own settings, made after this, win. */
- (id) _overrideNSTableViewMethod_initWithFrame: (NSRect)frameRect
{
  typedef id (*InitWithFrameIMP)(id, SEL, NSRect);
  InitWithFrameIMP originalIMP
    = (InitWithFrameIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTableView class]);
  NSTableView *tableView = (originalIMP != NULL) ? originalIMP(self, _cmd, frameRect) : self;
  GSTheme *theme = [GSTheme theme];

  if (tableView == nil || [theme isKindOfClass: [WinUITheme class]] == NO)
    {
      return tableView;
    }
  if (fabs([tableView rowHeight] - 16.0) < 0.01)
    {
      [tableView setRowHeight: [[(WinUITheme *)theme metrics] tableRowHeight]];
    }
  if ([tableView gridStyleMask] == (NSTableViewSolidVerticalGridLineMask
                                    | NSTableViewSolidHorizontalGridLineMask))
    {
      [tableView setGridStyleMask: NSTableViewGridNone];
    }
  if (NSEqualSizes([tableView intercellSpacing], NSMakeSize(5.0, 2.0)))
    {
      [tableView setIntercellSpacing: NSZeroSize];
    }
  return tableView;
}

/* A submenu of a menu (not of the menu bar) opens beside the item that
   opened it, its first item level with that item, as Windows, WinUI's
   MenuFlyout and macOS place it; libs-gui put its top at the top of the
   parent menu, whichever item opened it, so a submenu of a low item was
   reached across its siblings (the "..." flyout's Help, a context menu's
   last submenu). Kept on the parent's screen: past the right edge it
   opens to the left of the parent; past the foot it moves up. */
- (NSPoint) _overrideNSMenuViewMethod_locationForSubmenu: (NSMenu *)submenu
{
  typedef NSPoint (*LocationIMP)(id, SEL, NSMenu *);
  LocationIMP originalIMP = (LocationIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuView class]);
  NSMenuView *menuView = (NSMenuView *)self;
  NSPoint location = (originalIMP != NULL) ? originalIMP(self, _cmd, submenu) : NSZeroPoint;
  NSWindow *window = [menuView window];
  NSMenuView *submenuView = [submenu menuRepresentation];
  NSWindow *submenuWindow = [submenuView window];
  NSInteger index = [[menuView menu] indexOfItemWithSubmenu: submenu];
  NSRect frame, submenuFrame, item, first, visible;
  CGFloat topPad;
  NSScreen *screen;

  if ([menuView isHorizontal] || submenu == nil || window == nil || submenuWindow == nil
      || index < 0 || [submenu numberOfItems] == 0
      || NSInterfaceStyleForKey(@"NSMenuInterfaceStyle", menuView) != NSWindows95InterfaceStyle
      || [[GSTheme theme] isKindOfClass: [WinUITheme class]] == NO)
    {
      return location;
    }
  frame = [window frame];
  submenuFrame = [submenuWindow frame];
  item = [menuView convertRect: [menuView rectOfItemAtIndex: index] toView: nil];
  first = [submenuView convertRect: [submenuView rectOfItemAtIndex: 0] toView: nil];
  /* The submenu's padding above its first item. */
  topPad = NSHeight(submenuFrame) - NSMaxY(first);
  location.y = NSMinY(frame) + NSMaxY(item) + topPad - NSHeight(submenuFrame);
  screen = ([window screen] != nil) ? [window screen] : [NSScreen mainScreen];
  visible = [screen visibleFrame];
  if (location.x + NSWidth(submenuFrame) > NSMaxX(visible))
    {
      location.x = NSMinX(frame) - NSWidth(submenuFrame) + (NSMaxX(frame) - location.x);
    }
  if (location.x < NSMinX(visible))
    {
      location.x = NSMinX(visible);
    }
  if (location.y < NSMinY(visible))
    {
      location.y = NSMinY(visible);
    }
  if (location.y + NSHeight(submenuFrame) > NSMaxY(visible))
    {
      location.y = MAX(NSMinY(visible), NSMaxY(visible) - NSHeight(submenuFrame));
    }
  return location;
}

/* The item the highlight leaves fades out and the one it reaches fades
   in (#105, WinUIThemeMenuItemFade). */
- (void) _overrideNSMenuViewMethod_setHighlightedItemIndex: (NSInteger)index
{
  typedef void (*SetIMP)(id, SEL, NSInteger);
  SetIMP originalIMP = (SetIMP)WinUIThemeOriginalMethod(_cmd, self, [NSMenuView class]);
  NSMenuView *menuView = (NSMenuView *)self;
  NSInteger old = [menuView highlightedItemIndex];

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, index);
    }
  if (old == index || [menuView isHorizontal]
      || [[GSTheme theme] isKindOfClass: [WinUITheme class]] == NO)
    {
      return;
    }
  WinUIThemeOpeningContentChanged([menuView window]);
  if (old >= 0)
    {
      CGFloat current = WinUIThemeAnimatedValue(menuView, &WinUIThemeMenuFadeInKey, 1.0, 0.083, WinUIThemeCurveLinear);

      objc_setAssociatedObject(menuView, &WinUIThemeMenuFadeLastKey, [NSNumber numberWithInteger: old],
                               OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      WinUIThemeAnimatedValue(menuView, &WinUIThemeMenuFadeOutKey, current, 0.0, WinUIThemeCurveLinear);
      WinUIThemeAnimatedValue(menuView, &WinUIThemeMenuFadeOutKey, 0.0, 0.083, WinUIThemeCurveLinear);
    }
  if (index >= 0)
    {
      WinUIThemeAnimatedValue(menuView, &WinUIThemeMenuFadeInKey, 0.0, 0.0, WinUIThemeCurveLinear);
      WinUIThemeAnimatedValue(menuView, &WinUIThemeMenuFadeInKey, 1.0, 0.083, WinUIThemeCurveLinear);
    }
}

/* The row under the pointer, for the hover fill. */
- (void) _overrideNSTableViewMethod_mouseMoved: (NSEvent *)event
{
  typedef void (*MouseMovedIMP)(id, SEL, NSEvent *);
  MouseMovedIMP originalIMP = (MouseMovedIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTableView class]);
  NSTableView *tableView = (NSTableView *)self;

  if ([[GSTheme theme] isKindOfClass: [WinUITheme class]])
    {
      NSPoint point = [tableView convertPoint: [event locationInWindow] fromView: nil];
      NSInteger row = [tableView rowAtPoint: point];
      NSNumber *old = objc_getAssociatedObject(tableView, &WinUIThemeHoverRowKey);

      WinUIThemeSetViewHovered(WinUIThemeTableHoverView(tableView), YES);

      if (old == nil || [old integerValue] != row)
        {
          if (old != nil && [old integerValue] >= 0 && [old integerValue] < [tableView numberOfRows])
            {
              [tableView setNeedsDisplayInRect: [tableView rectOfRow: [old integerValue]]];
            }
          if (row >= 0)
            {
              [tableView setNeedsDisplayInRect: [tableView rectOfRow: row]];
            }
          /* The old row's fill fades out from where it is; the new one's
             fades in from nothing. */
          if (old != nil && [old integerValue] >= 0)
            {
              CGFloat current = WinUIThemeAnimatedValue(tableView, &WinUIThemeHoverInKey, 1.0, 0.083, WinUIThemeCurveLinear);

              objc_setAssociatedObject(tableView, &WinUIThemeHoverLastRowKey, old,
                                       OBJC_ASSOCIATION_RETAIN_NONATOMIC);
              WinUIThemeAnimatedValue(tableView, &WinUIThemeHoverOutKey, current, 0.0, WinUIThemeCurveLinear);
              WinUIThemeAnimatedValue(tableView, &WinUIThemeHoverOutKey, 0.0, 0.083, WinUIThemeCurveLinear);
            }
          WinUIThemeAnimatedValue(tableView, &WinUIThemeHoverInKey, 0.0, 0.0, WinUIThemeCurveLinear);
          WinUIThemeAnimatedValue(tableView, &WinUIThemeHoverInKey, 1.0, 0.083, WinUIThemeCurveLinear);
          objc_setAssociatedObject(tableView, &WinUIThemeHoverRowKey,
                                   [NSNumber numberWithInteger: row],
                                   OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, event);
    }
}

/* libs-gui makes every header 22pt tall. A header grows when its titles'
   font needs more, as with a larger Windows text size (#44). */
- (void) _overrideNSTableViewMethod_tile
{
  typedef void (*TileIMP)(id, SEL);
  TileIMP originalIMP = (TileIMP)WinUIThemeOriginalMethod(_cmd, self, [NSTableView class]);
  NSTableView *tableView = (NSTableView *)self;
  NSTableHeaderView *headerView = nil;
  NSArray *columns = nil;
  NSFont *font = nil;
  CGFloat needed = 0.0;

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd);
    }
  if ([[GSTheme theme] isKindOfClass: [WinUITheme class]] == NO
      || (headerView = [tableView headerView]) == nil)
    {
      return;
    }

  columns = [tableView tableColumns];
  font = ([columns count] > 0) ? [[[columns objectAtIndex: 0] headerCell] font] : nil;
  if (font == nil)
    {
      font = [NSFont systemFontOfSize: 0];
    }
  /* The title's line, inside -tableHeaderCellDrawingRectForBounds:. */
  needed = ceil([font defaultLineHeightForFont]) + 2.0;
  if (NSHeight([headerView frame]) + 0.5 < needed)
    {
      [headerView setFrameSize: NSMakeSize(NSWidth([headerView frame]), needed)];
      [[tableView cornerView] setFrameSize: NSMakeSize(NSWidth([[tableView cornerView] frame]), needed)];
      [[tableView enclosingScrollView] tile];
    }
}

@end
