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
#import "../Native/WinUIThemeToolbarInMenuBar.h"
#import "../Settings/WinUIThemeSettings.h"
#import "../Settings/WinUIThemeMetrics.h"

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSTheme.h>
#import <GNUstepGUI/GSToolbarView.h>
#import <objc/runtime.h>

/* Toolbars as WinUI's CommandBar, after the Adwaita theme's toolbar
   layout. libs-gui gives every item a fixed 60pt (50pt small) slot with a
   label row even for empty labels, drops views taller than 32pt, makes
   images 32x32 and draws a dark grey line under the toolbar
   (libs-gui#972). The theme sizes items from their content instead:

   - icon only: CommandBar's 48pt row, 40pt AppBarButtons
   - icon and label: a 20pt icon over a caption-sized label, as an
     AppBarButton with its label at the bottom
   - label only: 32pt text buttons
   - views stay however tall they are, and the row grows to fit them

   Every item then gets the tallest one's height, so the row is even.
   In the menu bar's row (#91, GSThemeToolbarInMenuBar) every item gets
   the row's height, and image items are icon-only 32pt buttons with 16pt
   icons, their labels tool tips.
   Buttons get AppBarButton's hover and pressed fills (the text colour at
   6% and 4%, 4pt corners), and view items' labels are drawn in the text
   colour (libs-gui draws them black, lost in the dark palette). */

/* GSToolbarButton and GSToolbarBackView, private to libs-gui. */
@protocol WinUIThemeToolbarButton
- (NSToolbarItem *) toolbarItem;
@end

@interface NSToolbarItem (WinUIThemeToolbarPrivate)
- (NSView *) _backView;
@end

@interface NSToolbar (WinUIThemeToolbarPrivate)
- (NSView *) _toolbarView;
@end

static const CGFloat WinUIThemeToolbarRowHeight = 48.0;
static const CGFloat WinUIThemeToolbarButtonSize = 40.0;
static const CGFloat WinUIThemeToolbarTextButtonHeight = 32.0;
/* Each side of an item: 8pt between items, as CommandBar's. */
static const CGFloat WinUIThemeToolbarSpacing = 4.0;
static const CGFloat WinUIThemeToolbarIconPadding = 10.0;
static const CGFloat WinUIThemeToolbarLabeledIconPadding = 6.0;
static const CGFloat WinUIThemeToolbarLabelPadding = 12.0;
static const CGFloat WinUIThemeToolbarLabelGap = 4.0;
static const CGFloat WinUIThemeToolbarIconSize = 20.0;
static const CGFloat WinUIThemeToolbarSmallIconSize = 16.0;
/* In the menu bar's row (#91): CommandBar's 36pt buttons and 20pt icons
   in its 40pt row; a compact CommandBar's 32pt buttons and 16pt icons in
   the 32pt row compact metrics keep. */
static const CGFloat WinUIThemeToolbarMenuRowButtonSize = 36.0;
static const CGFloat WinUIThemeToolbarMenuRowIconSize = 20.0;
static const CGFloat WinUIThemeToolbarCompactButtonSize = 32.0;
static const CGFloat WinUIThemeToolbarCompactIconSize = 16.0;

/* On a toolbar button: its hover tracking-rect tag, and whether the
   pointer is over it. */
static char WinUIThemeToolbarButtonTrackingKey;
static char WinUIThemeToolbarButtonHoverKey;
/* On a toolbar button: the theme's copy of its item's image at the
   icon's size (#89). */
static char WinUIThemeToolbarButtonImageKey;

/* Owns toolbar buttons' tracking rects and records hover from their
   enter and exit events. (The window's -mouseLocationOutsideOfEventStream
   goes stale at draw time.) */
@interface WinUIThemeToolbarHoverTracker : NSObject
+ (WinUIThemeToolbarHoverTracker *) sharedTracker;
@end

@implementation WinUIThemeToolbarHoverTracker

+ (WinUIThemeToolbarHoverTracker *) sharedTracker
{
  static WinUIThemeToolbarHoverTracker *tracker = nil;

  if (tracker == nil)
    {
      tracker = [WinUIThemeToolbarHoverTracker new];
    }
  return tracker;
}

- (void) setHover: (BOOL)hover forEvent: (NSEvent *)event
{
  NSView *button = (NSView *)[event userData];

  if (button == nil)
    {
      return;
    }
  objc_setAssociatedObject(button, &WinUIThemeToolbarButtonHoverKey,
                           hover ? [NSNumber numberWithBool: YES] : nil,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [button setNeedsDisplay: YES];
}

- (void) mouseEntered: (NSEvent *)event
{
  [self setHover: YES forEvent: event];
}

- (void) mouseExited: (NSEvent *)event
{
  [self setHover: NO forEvent: event];
}

@end

/* Spaces and separators: sized by libs-gui, given the row's height. */
static BOOL
WinUIThemeToolbarItemIsSpace(NSToolbarItem *item)
{
  NSString *identifier = [item itemIdentifier];

  return [identifier isEqualToString: NSToolbarSpaceItemIdentifier]
    || [identifier isEqualToString: NSToolbarFlexibleSpaceItemIdentifier]
    || [identifier isEqualToString: NSToolbarSeparatorItemIdentifier];
}

/* The menu bar's height when the toolbar is in its row (#91), else
   CommandBar's 48pt. */
static CGFloat
WinUIThemeToolbarRowHeightFor(NSToolbar *toolbar)
{
  if (WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      return [[GSTheme theme] menuHeightForWindow: [[toolbar _toolbarView] window]];
    }
  return WinUIThemeToolbarRowHeight;
}

/* Whether the menu bar's row is CommandBar's 40pt, not compact's 32. */
static BOOL
WinUIThemeToolbarMenuRowIsFull(NSToolbar *toolbar)
{
  return WinUIThemeToolbarRowHeightFor(toolbar) >= WinUIThemeToolbarInMenuBarRowHeight - 0.5;
}

/* Labels under icons; none in the menu bar's row, where a label-only
   toolbar keeps its text buttons. */
static BOOL
WinUIThemeToolbarShowsLabels(NSToolbar *toolbar)
{
  if (WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      return [toolbar displayMode] == NSToolbarDisplayModeLabelOnly;
    }
  return [toolbar displayMode] != NSToolbarDisplayModeIconOnly;
}

/* A text button: in a label-only toolbar, and in the menu bar's row an
   item with no image to show (#91). */
static BOOL
WinUIThemeToolbarTextItem(NSToolbarItem *item)
{
  NSToolbar *toolbar = [item toolbar];

  return [toolbar displayMode] == NSToolbarDisplayModeLabelOnly
    || (WinUIThemeToolbarIsInMenuBar(toolbar) && [item image] == nil && [item view] == nil
        && WinUIThemeToolbarItemIsSpace(item) == NO);
}

/* The label's font: the interface font for text buttons, WinUI's Caption
   size (12 of 14) under an icon. Kept: GSToolbarBackView doesn't retain
   its font. */
static NSFont *
WinUIThemeToolbarLabelFont(NSToolbar *toolbar)
{
  static NSFont *regular = nil;
  static NSFont *caption = nil;

  if (regular == nil || [regular pointSize] != [NSFont systemFontSize])
    {
      ASSIGN(regular, [NSFont systemFontOfSize: [NSFont systemFontSize]]);
      ASSIGN(caption, [NSFont systemFontOfSize: floor([NSFont systemFontSize] * 12.0 / 14.0 + 0.5)]);
    }
  return ([toolbar displayMode] == NSToolbarDisplayModeLabelOnly) ? regular : caption;
}

static NSSize
WinUIThemeToolbarLabelSize(NSToolbarItem *item)
{
  NSToolbar *toolbar = [item toolbar];
  NSString *label = [item label];
  NSSize size;

  if ((WinUIThemeToolbarShowsLabels(toolbar) == NO && WinUIThemeToolbarTextItem(item) == NO)
      || [label length] == 0)
    {
      return NSZeroSize;
    }
  size = [label sizeWithAttributes: [NSDictionary dictionaryWithObject: WinUIThemeToolbarLabelFont(toolbar)
                                                                forKey: NSFontAttributeName]];
  return NSMakeSize(ceil(size.width), ceil(size.height));
}

/* The size an item's image is drawn at: its own, scaled down to fit 20pt
   (16pt in small mode and in a compact menu bar row). The item's image keeps its own size (the button
   layout puts back the size libs-gui gives it), so this is always the
   app's. */
static NSSize
WinUIThemeToolbarImageSize(NSImage *image, NSToolbar *toolbar)
{
  NSSize size;
  CGFloat limit = ([toolbar sizeMode] == NSToolbarSizeModeSmall)
    ? WinUIThemeToolbarSmallIconSize : WinUIThemeToolbarIconSize;

  if (WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      limit = WinUIThemeToolbarMenuRowIsFull(toolbar)
        ? WinUIThemeToolbarMenuRowIconSize : WinUIThemeToolbarCompactIconSize;
    }

  if (image == nil)
    {
      return NSZeroSize;
    }
  size = [image size];
  if (size.width > limit || size.height > limit)
    {
      CGFloat scale = limit / MAX(size.width, size.height);

      size = NSMakeSize(floor(size.width * scale), floor(size.height * scale));
    }
  return size;
}

/* In the menu bar's row a view (a segmented control, a push button) is a
   compact control, 4pt clear of the row's top and foot, as a compact
   CommandBar's content is; it kept its own height, as tall as the row,
   and met the title bar (ScreenshotTool's tools and Copy). Its own
   height, kept here, comes back in a row of its own. */
static char WinUIThemeToolbarViewNaturalHeightKey;
static const CGFloat WinUIThemeToolbarCompactViewInset = 4.0;

static CGFloat
WinUIThemeToolbarViewHeight(NSToolbarItem *item)
{
  NSView *view = [item view];
  NSNumber *natural = objc_getAssociatedObject(view, &WinUIThemeToolbarViewNaturalHeightKey);
  CGFloat height = (natural != nil) ? [natural doubleValue] : NSHeight([view frame]);
  NSToolbar *toolbar = [item toolbar];

  if (view != nil && WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      CGFloat room = WinUIThemeToolbarRowHeightFor(toolbar) - 2.0 * WinUIThemeToolbarCompactViewInset;

      if (room > 0.0)
        {
          height = MIN(height, room);
        }
    }
  return height;
}

/* Gives a view item's view the height above, keeping its own the first
   time it changes. */
static void
WinUIThemeToolbarSizeViewHeight(NSToolbarItem *item)
{
  NSView *view = [item view];
  CGFloat height;

  if (view == nil)
    {
      return;
    }
  height = WinUIThemeToolbarViewHeight(item);
  if (fabs(NSHeight([view frame]) - height) < 0.5)
    {
      return;
    }
  if (objc_getAssociatedObject(view, &WinUIThemeToolbarViewNaturalHeightKey) == nil)
    {
      objc_setAssociatedObject(view, &WinUIThemeToolbarViewNaturalHeightKey,
                               [NSNumber numberWithDouble: NSHeight([view frame])],
                               OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  [view setFrameSize: NSMakeSize(NSWidth([view frame]), height)];
}

/* The least a view item's view is wide whatever its maxSize: a colour
   well 1.5 times its height, the theme's colour DropDownButton (#151),
   which the 40pt row's 32pt height took to a plain swatch at
   ScreenshotTool's 40pt. */
static CGFloat
WinUIThemeToolbarViewLeastWidth(NSToolbarItem *item)
{
  if ([[item view] isKindOfClass: [NSColorWell class]])
    {
      return ceil(WinUIThemeToolbarViewHeight(item) * 1.5);
    }
  return 0.0;
}

/* A view item's view width: its own, within the item's minSize and
   maxSize when it has them. */
static CGFloat
WinUIThemeToolbarViewWidth(NSToolbarItem *item)
{
  CGFloat width = NSWidth([[item view] frame]);
  CGFloat minWidth = [item minSize].width;
  CGFloat maxWidth = [item maxSize].width;

  if (minWidth > 0.0)
    {
      width = MAX(width, minWidth);
    }
  if (maxWidth > 0.0 && maxWidth >= minWidth)
    {
      width = MIN(width, maxWidth);
    }
  return MAX(width, WinUIThemeToolbarViewLeastWidth(item));
}

/* An item's content: the button an image item is drawn as, or a view
   item's view (with its label under it). */
static NSSize
WinUIThemeToolbarContentSize(NSToolbarItem *item)
{
  NSToolbar *toolbar = [item toolbar];
  NSSize label = WinUIThemeToolbarLabelSize(item);
  NSView *view = [item view];
  NSSize content;

  if (WinUIThemeToolbarTextItem(item))
    {
      /* 32pt, or the label's line and 3pt above and below once large
         text makes it taller (as the theme's table rows grow). */
      return NSMakeSize(label.width + 2.0 * WinUIThemeToolbarLabelPadding,
                        MAX(WinUIThemeToolbarTextButtonHeight, ceil(label.height) + 6.0));
    }
  if (view != nil)
    {
      content = NSMakeSize(WinUIThemeToolbarViewWidth(item), WinUIThemeToolbarViewHeight(item));
    }
  else if (WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      NSSize image = WinUIThemeToolbarImageSize([item image], toolbar);
      CGFloat button = WinUIThemeToolbarMenuRowIsFull(toolbar)
        ? WinUIThemeToolbarMenuRowButtonSize : WinUIThemeToolbarCompactButtonSize;

      return NSMakeSize(MAX(image.width + 2.0 * 8.0, button),
                        MAX(image.height + 2.0 * 8.0, button));
    }
  else
    {
      NSSize image = WinUIThemeToolbarImageSize([item image], toolbar);
      CGFloat padding = (label.height > 0.0)
        ? WinUIThemeToolbarLabeledIconPadding : WinUIThemeToolbarIconPadding;

      content = NSMakeSize(image.width + 2.0 * WinUIThemeToolbarIconPadding,
                           image.height + 2.0 * padding);
      if (label.height == 0.0)
        {
          content.width = MAX(content.width, WinUIThemeToolbarButtonSize);
          content.height = MAX(content.height, WinUIThemeToolbarButtonSize);
        }
    }
  if (label.height > 0.0)
    {
      content.width = MAX(content.width, label.width + 2.0 * WinUIThemeToolbarLabelPadding);
      content.height += WinUIThemeToolbarLabelGap + label.height;
    }
  return content;
}

/* The height an item's slot needs; in the menu bar's row, the row's. */
static CGFloat
WinUIThemeToolbarItemHeight(NSToolbarItem *item)
{
  NSSize content = WinUIThemeToolbarContentSize(item);
  NSToolbar *toolbar = [item toolbar];

  if (WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      return WinUIThemeToolbarRowHeightFor(toolbar);
    }
  return MAX(WinUIThemeToolbarRowHeight, content.height + 2.0 * 4.0);
}

/* Where an item's content sits in its slot: centred. */
static NSRect
WinUIThemeToolbarContentRect(NSToolbarItem *item, NSRect slot)
{
  NSSize content = WinUIThemeToolbarContentSize(item);

  return NSMakeRect(floor(NSMidX(slot) - content.width / 2.0),
                    floor(NSMidY(slot) - content.height / 2.0),
                    content.width, content.height);
}

/* Puts a view item's view in its slot, above its label. */
static void
WinUIThemePlaceToolbarView(NSView *backView, NSToolbarItem *item)
{
  NSView *view = [item view];
  NSRect content;

  if (view == nil || [view superview] != backView)
    {
      return;
    }
  WinUIThemeToolbarSizeViewHeight(item);
  content = WinUIThemeToolbarContentRect(item, [backView bounds]);
  [view setFrameOrigin: NSMakePoint(floor(NSMidX(content) - NSWidth([view frame]) / 2.0),
                                    NSMaxY(content) - NSHeight([view frame]))];
}

/* Gives an image item's button the item's image at the icon's size: a
   copy the theme owns, kept with the button, so the app's image (which
   it may share with other controls) is never resized. The theme set the
   app's image to 20pt, and ScreenshotTool's icons, redrawn from their
   images, shrank at each relayout (#89). */
static void
WinUIThemeToolbarApplyImage(NSButton *button, NSToolbarItem *item)
{
  NSToolbar *toolbar = [item toolbar];
  NSImage *image = [item image];
  NSImage *sized = objc_getAssociatedObject(button, &WinUIThemeToolbarButtonImageKey);
  NSSize size;

  if (toolbar == nil || image == nil || [item view] != nil
      || [toolbar displayMode] == NSToolbarDisplayModeLabelOnly)
    {
      return;
    }
  size = WinUIThemeToolbarImageSize(image, toolbar);
  if (sized == nil || NSEqualSizes([sized size], size) == NO
      || (sized != image && WinUIThemeSizedImageSource(sized) != image))
    {
      sized = WinUIThemeSizedImageCopy(image, size);
      objc_setAssociatedObject(button, &WinUIThemeToolbarButtonImageKey, sized,
                               OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
  if ([button image] != sized)
    {
      [button setImage: sized];
    }
}

/* libs-gui gives the flexible spaces the toolbar's width left over, then
   rounds each space's frame to device pixels (-centerScanRect:). At a
   window scale other than 1 that can take the items a fraction of a point
   past the toolbar's width, and -_visibleBackViews (the same sum: a view
   item at its minimum width and 10pt each side, others at their frames)
   then puts the item after the space into the ">>" menu with the row
   half empty: ScreenshotTool's Copy at 125% and 150% on the DPI-aware
   carried backend. The last flexible space gives back the excess,
   rounded up to a whole device pixel, and the items after it move
   back. */
static void
WinUIThemeToolbarKeepFlexibleSpaceInside(NSView *toolbarView, NSToolbar *toolbar)
{
  NSArray *items = [toolbar items];
  NSToolbarItem *flexible = nil;
  CGFloat total = 0.0;
  CGFloat excess;
  CGFloat scale = MAX(1.0, [[toolbarView window] userSpaceScaleFactor]);
  NSUInteger index;
  BOOL after = NO;

  for (index = 0; index < [items count]; index++)
    {
      NSToolbarItem *item = [items objectAtIndex: index];

      total += ([item view] != nil) ? [item minSize].width + 2.0 * 10.0 : NSWidth([[item _backView] frame]);
      if ([[item itemIdentifier] isEqualToString: NSToolbarFlexibleSpaceItemIdentifier])
        {
          flexible = item;
        }
    }
  excess = total - NSWidth([toolbarView frame]);
  if (flexible == nil || excess <= 0.0)
    {
      return;
    }
  excess = ceil(excess * scale - 0.001) / scale;
  for (index = 0; index < [items count]; index++)
    {
      NSToolbarItem *item = [items objectAtIndex: index];
      NSView *backView = [item _backView];
      NSRect frame = [backView frame];

      if (item == flexible)
        {
          /* Only what the space has: past that the items don't fit. */
          excess = MIN(excess, NSWidth(frame));
          frame.size.width -= excess;
          [backView setFrame: frame];
          after = YES;
        }
      else if (after)
        {
          frame.origin.x -= excess;
          [backView setFrame: frame];
        }
    }
}

/* Which items a toolbar too narrow for all of them keeps, by
   visibilityPriority, as AppKit's: libs-gui keeps the longest run from
   the start that fits beside its 28pt ">>" and ignores the priority.
   The Adwaita theme keeps the same rules:
   - An item counts as libs-gui counts it: a view item at its minimum
     width and 10pt either side, a flexible space nothing, any other at
     its back view's width. When all fit, all stay.
   - Only items go, never a separator or space on its own: the lowest
     priority first, the last of equals first, until the rest fit
     beside the ">>".
   - The separators and fixed spaces after an item go with it; those
     with no item before them (first, or after a flexible space) go
     with the item after them. A flexible space stays.
   - Items that went before the last to go, with its priority, come
     back leftmost first where they fit (Adwaita#81).
   - When the priorities never rise along the toolbar (all at the
     default, say) and nothing came back, or every item has the same
     priority, that's the run from the start: libs-gui's own, to the
     pixel. nil then. */
static const CGFloat WinUIThemeToolbarClippedItemsWidth = 28.0;
static const CGFloat WinUIThemeToolbarClippedItemViewInset = 10.0;

static CGFloat
WinUIThemeToolbarOverflowWidth(NSToolbarItem *item)
{
  if ([item view] != nil)
    {
      return [item minSize].width + 2.0 * WinUIThemeToolbarClippedItemViewInset;
    }
  if ([[item itemIdentifier] isEqualToString: NSToolbarFlexibleSpaceItemIdentifier])
    {
      return 0.0;
    }
  return NSWidth([[item _backView] frame]);
}

static NSInteger
WinUIThemeToolbarDropOrder(id a, id b, void *context)
{
  NSArray *items = (NSArray *)context;
  NSInteger first = [(NSToolbarItem *)[items objectAtIndex: [a unsignedIntegerValue]] visibilityPriority];
  NSInteger second = [(NSToolbarItem *)[items objectAtIndex: [b unsignedIntegerValue]] visibilityPriority];

  if (first != second)
    {
      return (first < second) ? NSOrderedAscending : NSOrderedDescending;
    }
  /* The later item first. */
  return [b compare: a];
}

static NSArray *
WinUIThemeToolbarKeptItems(NSView *toolbarView, NSToolbar *toolbar)
{
  NSArray *items = [toolbar items];
  NSUInteger count = [items count];
  NSMutableArray *order = [NSMutableArray arrayWithCapacity: count];
  NSMutableIndexSet *kept = [NSMutableIndexSet indexSetWithIndexesInRange: NSMakeRange(0, count)];
  CGFloat width = NSWidth([toolbarView frame]);
  CGFloat total = 0.0;
  NSMutableArray *gone = [NSMutableArray array];
  NSInteger last = NSIntegerMax;
  NSInteger lastGone;
  BOOL rises = NO;
  BOOL same = YES;
  NSUInteger returned = 0;
  NSEnumerator *enumerator = nil;
  NSNumber *index = nil;
  NSUInteger i;

  for (i = 0; i < count; i++)
    {
      NSToolbarItem *item = [items objectAtIndex: i];

      total += WinUIThemeToolbarOverflowWidth(item);
      if (WinUIThemeToolbarItemIsSpace(item) == NO)
        {
          rises = rises || [item visibilityPriority] > last;
          same = same && (last == NSIntegerMax || [item visibilityPriority] == last);
          last = [item visibilityPriority];
          [order addObject: [NSNumber numberWithUnsignedInteger: i]];
        }
    }
  if (total <= width)
    {
      return items;
    }
  [order sortUsingFunction: WinUIThemeToolbarDropOrder context: items];
  enumerator = [order objectEnumerator];
  while (total + WinUIThemeToolbarClippedItemsWidth > width && (index = [enumerator nextObject]) != nil)
    {
      NSUInteger dropped = [index unsignedIntegerValue];
      NSUInteger from = dropped;
      NSMutableIndexSet *group = [NSMutableIndexSet indexSet];
      NSUInteger j;

      /* The item, the separators and spaces after it, and those before
         it with no item before them (at the start, or after a flexible
         space). */
      while (from > 0 && WinUIThemeToolbarItemIsSpace([items objectAtIndex: from - 1])
             && [[[items objectAtIndex: from - 1] itemIdentifier]
                  isEqualToString: NSToolbarFlexibleSpaceItemIdentifier] == NO)
        {
          from--;
        }
      if (from > 0 && [[[items objectAtIndex: from - 1] itemIdentifier]
                        isEqualToString: NSToolbarFlexibleSpaceItemIdentifier] == NO)
        {
          from = dropped;
        }
      for (j = from; j < count; j++)
        {
          NSToolbarItem *item = [items objectAtIndex: j];

          if (j > dropped && (WinUIThemeToolbarItemIsSpace(item) == NO
                              || [[item itemIdentifier] isEqualToString: NSToolbarFlexibleSpaceItemIdentifier]))
            {
              break;
            }
          if ((j == dropped || [[item itemIdentifier] isEqualToString: NSToolbarFlexibleSpaceItemIdentifier] == NO)
              && [kept containsIndex: j])
            {
              total -= WinUIThemeToolbarOverflowWidth(item);
              [kept removeIndex: j];
              [group addIndex: j];
            }
        }
      [gone addObject: [NSArray arrayWithObjects: index, group, nil]];
    }
  /* The last item to go can leave room for some that went before it
     with the same priority: those come back, leftmost first, where they
     fit (ScreenshotTool's Colour and Copy, which went before its wide
     Tools). Lower ones stay in the ">>", so no item is kept while one
     above it isn't. */
  lastGone = ([gone count] > 0)
    ? [[items objectAtIndex: [[[gone lastObject] objectAtIndex: 0] unsignedIntegerValue]] visibilityPriority] : 0;
  for (i = [gone count] > 0 ? [gone count] - 1 : 0; i > 0; i--)
    {
      NSArray *drop = [gone objectAtIndex: i - 1];
      NSIndexSet *group = [drop objectAtIndex: 1];
      CGFloat groupWidth = 0.0;
      NSUInteger j;

      if ([[items objectAtIndex: [[drop objectAtIndex: 0] unsignedIntegerValue]] visibilityPriority] != lastGone)
        {
          break;
        }
      for (j = [group firstIndex]; j != NSNotFound; j = [group indexGreaterThanIndex: j])
        {
          groupWidth += WinUIThemeToolbarOverflowWidth([items objectAtIndex: j]);
        }
      if (total + groupWidth + WinUIThemeToolbarClippedItemsWidth <= width)
        {
          [kept addIndexes: group];
          total += groupWidth;
          returned++;
        }
    }
  /* Priorities that never rise, with nothing back (or all the same):
     libs-gui's run from the start. */
  if (rises == NO && (returned == 0 || same))
    {
      return nil;
    }
  return [items objectsAtIndexes: kept];
}

/* Items dropped from the middle: libs-gui would only clip the end, so
   they're hidden and the kept items laid out end to end, a view item at
   its minimum width; flexible spaces share what's left before the
   ">>". */
static void
WinUIThemeToolbarPackKeptItems(NSView *toolbarView, NSToolbar *toolbar)
{
  NSArray *items = [toolbar items];
  NSArray *kept = WinUIThemeToolbarKeptItems(toolbarView, toolbar);
  BOOL fromStart = (kept == nil || [kept count] == [items count]);
  NSMutableArray *flexible = [NSMutableArray array];
  NSEnumerator *enumerator = nil;
  NSToolbarItem *item = nil;
  CGFloat left = NSWidth([toolbarView frame]) - WinUIThemeToolbarClippedItemsWidth;
  CGFloat share = 0.0;
  CGFloat x = 0.0;

  enumerator = [items objectEnumerator];
  while ((item = [enumerator nextObject]) != nil)
    {
      [[item _backView] setHidden: (fromStart == NO && [kept containsObject: item] == NO)];
    }
  if (fromStart)
    {
      return;
    }
  enumerator = [kept objectEnumerator];
  while ((item = [enumerator nextObject]) != nil)
    {
      NSView *backView = [item _backView];
      NSView *view = [item view];

      if ([[item itemIdentifier] isEqualToString: NSToolbarFlexibleSpaceItemIdentifier])
        {
          [flexible addObject: item];
          continue;
        }
      if (view != nil && [view superview] == backView && [item minSize].width > 0.0)
        {
          /* A colour well keeps its DropDownButton width. */
          CGFloat least = MAX([item minSize].width, WinUIThemeToolbarViewLeastWidth(item));

          [view setFrameSize: NSMakeSize(least, NSHeight([view frame]))];
          [backView setFrameSize: NSMakeSize(least + 2.0 * WinUIThemeToolbarSpacing,
                                             NSHeight([backView frame]))];
          WinUIThemePlaceToolbarView(backView, item);
        }
      left -= NSWidth([backView frame]);
    }
  if ([flexible count] > 0)
    {
      share = floor(MAX(0.0, left) / [flexible count]);
    }
  enumerator = [kept objectEnumerator];
  while ((item = [enumerator nextObject]) != nil)
    {
      NSView *backView = [item _backView];

      if ([flexible containsObject: item])
        {
          [backView setFrameSize: NSMakeSize(share, NSHeight([backView frame]))];
        }
      [backView setFrameOrigin: NSMakePoint(x, NSMinY([backView frame]))];
      x += NSWidth([backView frame]);
    }
}

@implementation WinUITheme (Toolbar)

/* For apps: a toolbar too narrow for its items keeps them by
   visibilityPriority, not the run from the start libs-gui keeps, so an
   app needn't hold a minimum width for an item it must keep. Asked of
   the current theme ([GSTheme theme]), which the Adwaita theme answers
   too. */
- (BOOL) toolbarHonoursVisibilityPriority
{
  return YES;
}

/* The toolbar sits on the window background with a hairline under it
   (DividerStrokeColorDefault), not libs-gui's dark grey line. */
- (NSColor *) toolbarBackgroundColor
{
  return WinUIThemeColorFromTheme(self, @"windowBackgroundColor", [NSColor windowBackgroundColor]);
}

- (NSColor *) toolbarBorderColor
{
  return WinUIThemeBlendColor([self toolbarBackgroundColor],
                              WinUIThemeColorFromTheme(self, @"labelColor", [NSColor controlTextColor]),
                              [[self settings] highContrastEnabled] ? 1.0 : 0.08);
}

/* The fill under a toolbar's items: the menu bar's in its row (#91). */
- (NSColor *) toolbarBackgroundColorForToolbar: (NSToolbar *)toolbar
{
  if (WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      return WinUIThemeColorFromTheme(self, @"menuBarBackgroundColor", [self toolbarBackgroundColor]);
    }
  return [self toolbarBackgroundColor];
}

/* Over Mica (#47) the toolbar leaves its background transparent, as the
   title bar and menu bar do, keeping its hairline. */
- (void) drawToolbarRect: (NSRect)aRect
                   frame: (NSRect)viewFrame
              borderMask: (unsigned int)borderMask
{
  NSView *toolbarView = [NSView focusView];

  /* In the menu bar's row (#91): the menu bar's background and its line
     along the bottom. */
  if ([toolbarView respondsToSelector: @selector(toolbar)]
      && WinUIThemeToolbarIsInMenuBar([(id)toolbarView toolbar]))
    {
      if (WinUIThemeWindowShowsMica([toolbarView window]))
        {
          NSRectFillUsingOperation(aRect, NSCompositeClear);
        }
      else
        {
          [[self toolbarBackgroundColorForToolbar: [(id)toolbarView toolbar]] set];
          NSRectFill(aRect);
        }
      [WinUIThemeColorFromTheme(self, @"menuBarBorderColor", [NSColor controlShadowColor]) set];
      NSRectFill(NSIntersectionRect(aRect, NSMakeRect(0.0, 0.0, NSWidth(viewFrame), 1.0)));
      return;
    }
  if (WinUIThemeWindowShowsMica([[NSView focusView] window]) == NO)
    {
      [super drawToolbarRect: aRect frame: viewFrame borderMask: borderMask];
      return;
    }
  NSRectFillUsingOperation(aRect, NSCompositeClear);
  [[self toolbarBorderColor] set];
  if (borderMask & GSToolbarViewBottomBorder)
    {
      NSRectFill(NSMakeRect(0.0, 0.0, NSWidth(viewFrame), 1.0));
    }
  if (borderMask & GSToolbarViewTopBorder)
    {
      NSRectFill(NSMakeRect(0.0, NSHeight(viewFrame) - 1.0, NSWidth(viewFrame), 1.0));
    }
}

- (void) _overrideGSToolbarBackViewMethod_layout
{
  typedef void (*LayoutIMP)(id, SEL);
  LayoutIMP originalIMP = (LayoutIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarBackView"));
  NSView *backView = (NSView *)self;
  NSToolbarItem *item = [(id<WinUIThemeToolbarButton>)backView toolbarItem];
  NSToolbar *toolbar = [item toolbar];
  NSView *view = [item view];
  NSSize content;

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd);
    }
  if (toolbar == nil)
    {
      return;
    }
  /* libs-gui drops a view taller than 32pt (24pt small): keep it. */
  if (view != nil && [view superview] == nil && [toolbar displayMode] != NSToolbarDisplayModeLabelOnly)
    {
      [backView addSubview: view];
    }
  content = WinUIThemeToolbarContentSize(item);
  [backView setFrameSize: NSMakeSize(content.width + 2.0 * WinUIThemeToolbarSpacing,
                                     WinUIThemeToolbarItemHeight(item))];
  WinUIThemePlaceToolbarView(backView, item);
}

/* A view item's label, under the view (or alone, centred), in the text
   colour. */
- (void) _overrideGSToolbarBackViewMethod_drawRect: (NSRect)rect
{
  typedef void (*DrawIMP)(id, SEL, NSRect);
  DrawIMP originalIMP = (DrawIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarBackView"));
  NSView *backView = (NSView *)self;
  NSToolbarItem *item = [(id<WinUIThemeToolbarButton>)backView toolbarItem];
  NSToolbar *toolbar = [item toolbar];
  WinUITheme *theme = (WinUITheme *)[GSTheme theme];
  NSMutableParagraphStyle *style = nil;
  NSDictionary *attributes = nil;
  NSSize label;
  NSRect content;
  NSRect labelRect;

  if (toolbar == nil)
    {
      if (originalIMP != NULL)
        {
          originalIMP(self, _cmd, rect);
        }
      return;
    }
  label = WinUIThemeToolbarLabelSize(item);
  if (label.height == 0.0)
    {
      return;
    }
  content = WinUIThemeToolbarContentRect(item, [backView bounds]);
  labelRect = NSMakeRect(NSMinX([backView bounds]), NSMinY(content), NSWidth([backView bounds]), label.height);
  if ([backView isFlipped])
    {
      labelRect.origin.y = NSMaxY(content) - label.height;
    }
  if ([toolbar displayMode] == NSToolbarDisplayModeLabelOnly)
    {
      labelRect.origin.y = floor(NSMidY(content) - label.height / 2.0);
    }
  style = AUTORELEASE([[NSParagraphStyle defaultParagraphStyle] mutableCopy]);
  [style setAlignment: WinUIThemeCenterTextAlignment()];
  attributes = [NSDictionary dictionaryWithObjectsAndKeys:
    WinUIThemeToolbarLabelFont(toolbar), NSFontAttributeName,
    [item isEnabled]
      ? WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor])
      : WinUIThemeColorFromTheme(theme, @"disabledControlTextColor", [NSColor disabledControlTextColor]),
    NSForegroundColorAttributeName,
    style, NSParagraphStyleAttributeName, nil];
  [[item label] drawInRect: labelRect withAttributes: attributes];
}

/* After libs-gui places the items: every slot gets the row's height (the
   tallest item's), so the row is even and spaces don't set it. */
- (void) _overrideGSToolbarViewMethod__handleBackViewsFrame
{
  typedef void (*HandleIMP)(id, SEL);
  HandleIMP originalIMP = (HandleIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarView"));
  NSToolbar *toolbar = [(id)self toolbar];
  NSEnumerator *enumerator = nil;
  NSToolbarItem *item = nil;
  CGFloat row = 0.0;
  Ivar heightIvar = NULL;

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd);
    }
  if (toolbar == nil)
    {
      return;
    }
  /* In the menu bar's row the row is the menu bar's height; a taller
     view overhangs it, centred. */
  row = WinUIThemeToolbarRowHeightFor(toolbar);
  enumerator = [[toolbar items] objectEnumerator];
  while ((item = [enumerator nextObject]) != nil && WinUIThemeToolbarIsInMenuBar(toolbar) == NO)
    {
      if (WinUIThemeToolbarItemIsSpace(item) == NO)
        {
          row = MAX(row, WinUIThemeToolbarItemHeight(item));
        }
    }
  enumerator = [[toolbar items] objectEnumerator];
  while ((item = [enumerator nextObject]) != nil)
    {
      NSView *backView = [item _backView];

      [backView setFrameSize: NSMakeSize(NSWidth([backView frame]), row)];
      WinUIThemePlaceToolbarView(backView, item);
    }
  heightIvar = class_getInstanceVariable([self class], "_heightFromLayout");
  if (heightIvar != NULL)
    {
      *(CGFloat *)((char *)self + ivar_getOffset(heightIvar)) = row;
    }
}

/* After libs-gui shares out the flexible width: it sets each view to its
   slot less its own 10pt insets, narrower than the slot this layout gives
   it, so views shrank on every layout (Adwaita#9). Each view gets its slot
   less the theme's insets instead, within its item's minSize and
   maxSize. */
- (void) _overrideGSToolbarViewMethod__takeInAccountFlexibleSpaces
{
  typedef void (*TakeIMP)(id, SEL);
  TakeIMP originalIMP = (TakeIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarView"));
  NSToolbar *toolbar = [(id)self toolbar];
  NSEnumerator *enumerator = nil;
  NSToolbarItem *item = nil;

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd);
    }
  if (toolbar == nil)
    {
      return;
    }
  WinUIThemeToolbarKeepFlexibleSpaceInside((NSView *)self, toolbar);
  enumerator = [[toolbar items] objectEnumerator];
  while ((item = [enumerator nextObject]) != nil)
    {
      NSView *backView = [item _backView];
      NSView *view = [item view];
      CGFloat width, minWidth, maxWidth;

      if (view == nil || [view superview] != backView)
        {
          continue;
        }
      width = NSWidth([backView frame]) - 2.0 * WinUIThemeToolbarSpacing;
      minWidth = [item minSize].width;
      maxWidth = [item maxSize].width;
      if (maxWidth > 0.0 && maxWidth >= minWidth)
        {
          width = MIN(width, maxWidth);
        }
      width = MAX(width, MAX(minWidth, WinUIThemeToolbarViewLeastWidth(item)));
      [view setFrameSize: NSMakeSize(width, NSHeight([view frame]))];
      WinUIThemePlaceToolbarView(backView, item);
    }
  WinUIThemeToolbarPackKeptItems((NSView *)self, toolbar);
}

/* The items kept by visibilityPriority, not libs-gui's run from the
   start: -_manageClipView, -[NSToolbar visibleItems] and so the ">>"
   menu (the rest, in the toolbar's order) follow it. */
- (NSArray *) _overrideGSToolbarViewMethod__visibleBackViews
{
  typedef NSArray *(*VisibleIMP)(id, SEL);
  VisibleIMP originalIMP = (VisibleIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarView"));
  NSToolbar *toolbar = [(id)self toolbar];
  NSArray *kept = nil;

  if (toolbar == nil)
    {
      return (originalIMP != NULL) ? originalIMP(self, _cmd) : [NSArray array];
    }
  kept = WinUIThemeToolbarKeptItems((NSView *)self, toolbar);
  if (kept == nil)
    {
      return (originalIMP != NULL) ? originalIMP(self, _cmd) : [NSArray array];
    }
  return [kept valueForKey: @"_backView"];
}

/* libs-gui finds where a customisation drag drops by position in
   -_visibleBackViews and takes it as the toolbar's index, which only
   holds while the kept items are a run from the start. With a gap (an
   item before others gone to ">>" by visibilityPriority) a drop landed
   one or more places early. The same rules, counted in the toolbar's
   items: in front of the first kept item whose middle is past the
   point, else after the last; an item being moved only moves once the
   point crosses a neighbour's middle; one from the ">>" menu goes where
   a new one would. Adwaita#80 does the same. */
- (int) _overrideGSToolbarViewMethod__insertionIndexAtPoint: (NSPoint)location
{
  typedef int (*InsertionIMP)(id, SEL, NSPoint);
  InsertionIMP originalIMP = (InsertionIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarView"));
  NSToolbar *toolbar = [(id)self toolbar];
  NSArray *items = [toolbar items];
  NSArray *kept = (toolbar != nil) ? WinUIThemeToolbarKeptItems((NSView *)self, toolbar) : nil;
  NSUInteger dragged = [GSToolbarView draggedItemIndex];
  NSUInteger count = [kept count];
  NSUInteger itemIndexes[count > 0 ? count : 1];
  CGFloat middles[count > 0 ? count : 1];
  NSUInteger draggedKept = NSNotFound;
  NSUInteger index;
  BOOL gap = NO;

  for (index = 0; index < count; index++)
    {
      NSToolbarItem *item = [kept objectAtIndex: index];
      NSView *backView = [item _backView];

      itemIndexes[index] = [items indexOfObjectIdenticalTo: item];
      if (itemIndexes[index] == NSNotFound)
        {
          gap = NO;
          break;
        }
      middles[index] = NSMidX([backView convertRect: [backView bounds] toView: nil]);
      gap = gap || (itemIndexes[index] != index);
      if (itemIndexes[index] == dragged)
        {
          draggedKept = index;
        }
    }
  if (gap == NO)
    {
      return (originalIMP != NULL) ? originalIMP(self, _cmd, location) : 0;
    }

  if (draggedKept == NSNotFound)
    {
      /* A new item, or one from the ">>" menu, which is taken out first,
         so the indexes past it are one less (as Adwaita#80). */
      for (index = 0; index < count; index++)
        {
          if (location.x < middles[index])
            {
              return (int)((dragged != NSNotFound && dragged < itemIndexes[index])
                           ? itemIndexes[index] - 1 : itemIndexes[index]);
            }
        }
      return (int)((dragged != NSNotFound && dragged < itemIndexes[count - 1])
                   ? itemIndexes[count - 1] : itemIndexes[count - 1] + 1);
    }
  if (location.x < middles[draggedKept])
    {
      for (index = 0; index < count && itemIndexes[index] < dragged; index++)
        {
          if (location.x < middles[index])
            {
              return (int)itemIndexes[index];
            }
        }
    }
  else
    {
      for (index = count; index > 0 && itemIndexes[index - 1] > dragged; index--)
        {
          if (location.x > middles[index - 1])
            {
              return (int)itemIndexes[index - 1];
            }
        }
    }
  return (int)dragged;
}

- (void) _overrideGSToolbarButtonMethod_layout
{
  typedef void (*LayoutIMP)(id, SEL);
  LayoutIMP originalIMP = (LayoutIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarButton"));
  NSButton *button = (NSButton *)self;
  NSNumber *tag = objc_getAssociatedObject(button, &WinUIThemeToolbarButtonTrackingKey);
  NSToolbarItem *toolbarItem = [button respondsToSelector: @selector(toolbarItem)]
    ? [(id<WinUIThemeToolbarButton>)button toolbarItem] : nil;
  NSToolbar *toolbar = [toolbarItem toolbar];
  NSImage *itemImage = [toolbarItem image];
  NSSize ownSize = [itemImage size];

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd);
    }
  /* libs-gui makes the item's own image 32x32 (24x24 small): give it
     back its size; the button draws the theme's copy (#89). */
  if (toolbar != nil && itemImage != nil && NSEqualSizes([itemImage size], ownSize) == NO)
    {
      [itemImage setSize: ownSize];
    }
  if (toolbar != nil)
    {
      if (WinUIThemeToolbarItemIsSpace(toolbarItem))
        {
          [button setFrameSize: NSMakeSize(NSWidth([button frame]), WinUIThemeToolbarRowHeightFor(toolbar))];
        }
      else
        {
          WinUIThemeToolbarApplyImage(button, toolbarItem);
          [button setFont: WinUIThemeToolbarLabelFont(toolbar)];
          /* In the menu bar's row (#91) an icon without its label, or a
             label alone where there's no icon. */
          if (WinUIThemeToolbarIsInMenuBar(toolbar) && [toolbar displayMode] != NSToolbarDisplayModeLabelOnly)
            {
              [button setImagePosition: ([toolbarItem image] != nil) ? NSImageOnly : NSNoImage];
            }
          [button setFrameSize: NSMakeSize(WinUIThemeToolbarContentSize(toolbarItem).width
                                             + 2.0 * WinUIThemeToolbarSpacing,
                                           WinUIThemeToolbarItemHeight(toolbarItem))];
        }
      /* Without its label, a button is named by its tool tip, as an
         AppBarButton's label is. The item's own tool tip wins. */
      if ([toolbarItem toolTip] == nil)
        {
          [button setToolTip: WinUIThemeToolbarShowsLabels(toolbar) ? nil : [toolbarItem label]];
        }
    }
  /* The pressed state is the fill drawn below; GNUstep's own highlight
     (NSChangeGrayCellMask) turned the label white on it. */
  [[button cell] setHighlightsBy: NSNoCellMask];
  if (tag != nil)
    {
      [button removeTrackingRect: [tag integerValue]];
    }
  tag = [NSNumber numberWithInteger: [button addTrackingRect: [button bounds]
                                                      owner: [WinUIThemeToolbarHoverTracker sharedTracker]
                                                   userData: button
                                               assumeInside: NO]];
  objc_setAssociatedObject(button, &WinUIThemeToolbarButtonTrackingKey, tag,
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

/* AppBarButton's hover and pressed fills: SubtleFillColorSecondary (the
   text colour at 6%) under the pointer, SubtleFillColorTertiary (4%)
   pressed, 4pt corners. */
- (void) _overrideGSToolbarButtonCellMethod_drawWithFrame: (NSRect)cellFrame
                                                   inView: (NSView *)controlView
{
  typedef void (*DrawIMP)(id, SEL, NSRect, NSView *);
  DrawIMP originalIMP = (DrawIMP)WinUIThemeOriginalMethod(_cmd, self, NSClassFromString(@"GSToolbarButtonCell"));
  NSButtonCell *cell = (NSButtonCell *)self;
  WinUITheme *theme = (WinUITheme *)[GSTheme theme];
  NSToolbarItem *toolbarItem = [controlView respondsToSelector: @selector(toolbarItem)]
    ? [(id<WinUIThemeToolbarButton>)controlView toolbarItem] : nil;
  NSRect buttonRect = NSInsetRect(cellFrame, 1.0, 1.0);

  /* The button paints the toolbar's background first. A disabled item's
     icon is drawn at half opacity; drawn again over itself, with nothing
     under it redrawn, it darkened until it looked enabled (ScreenshotTool's
     Redo at a 1.5 UI scale, after the button was redisplayed alone). */
  if ([theme isKindOfClass: [WinUITheme class]] && [toolbarItem toolbar] != nil
      && WinUIThemeToolbarItemIsSpace(toolbarItem) == NO)
    {
      NSRect fill = cellFrame;

      /* In the menu bar's row, the row's line along the bottom stays. */
      if (WinUIThemeToolbarIsInMenuBar([toolbarItem toolbar]))
        {
          fill.size.height -= 1.0;
          if ([controlView isFlipped] == NO)
            {
              fill.origin.y += 1.0;
            }
        }
      if (WinUIThemeWindowShowsMica([controlView window]))
        {
          NSRectFillUsingOperation(fill, NSCompositeClear);
        }
      else
        {
          [[theme toolbarBackgroundColorForToolbar: [toolbarItem toolbar]] set];
          NSRectFill(fill);
        }
    }

  /* The button is the item's content, centred in its slot, and its image
     and label are drawn there. */
  if ([toolbarItem toolbar] != nil && WinUIThemeToolbarItemIsSpace(toolbarItem) == NO)
    {
      cellFrame = WinUIThemeToolbarContentRect(toolbarItem, cellFrame);
      buttonRect = cellFrame;
      /* The app may have given the item a new image since the layout. */
      if ([controlView isKindOfClass: [NSButton class]])
        {
          WinUIThemeToolbarApplyImage((NSButton *)controlView, toolbarItem);
        }
    }
  if ([theme isKindOfClass: [WinUITheme class]] && [controlView window] != nil && [cell isEnabled])
    {
      BOOL pressed = [cell isHighlighted];
      BOOL hover = (objc_getAssociatedObject(controlView, &WinUIThemeToolbarButtonHoverKey) != nil);

      if (pressed || hover)
        {
          NSColor *background = [theme toolbarBackgroundColorForToolbar: [toolbarItem toolbar]];
          NSColor *textColor = WinUIThemeColorFromTheme(theme, @"labelColor", [NSColor controlTextColor]);

          /* Over Mica the fill is WinUI's own, translucent. */
          NSColor *fill = WinUIThemeWindowShowsMica([controlView window])
            ? [textColor colorWithAlphaComponent: pressed ? 0.04 : 0.06]
            : WinUIThemeBlendColor(background, textColor, pressed ? 0.04 : 0.06);

          WinUIThemeFillAndStrokeRoundedRect(buttonRect,
                                             [[theme metrics] controlCornerRadius],
                                             fill,
                                             nil,
                                             0.0);
        }
    }
  /* A label alone: libs-gui draws it at the top of the frame it's given;
     give it a frame of the label's height, centred in the button. */
  if ([toolbarItem toolbar] != nil && [cell imagePosition] == NSNoImage)
    {
      CGFloat height = WinUIThemeToolbarLabelSize(toolbarItem).height;

      if (height > 0.0 && height < NSHeight(cellFrame))
        {
          cellFrame = NSMakeRect(NSMinX(cellFrame), floor(NSMidY(cellFrame) - height / 2.0),
                                 NSWidth(cellFrame), height);
        }
    }
  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, cellFrame, controlView);
    }
}


/* libs-gui's saved frame leaves out the menu bar's and the toolbar's
   rows, and restoring it adds back the ones already shown; an app that
   restores first has the window grow by each row as it arrives. Two
   things made the window come back another size at every launch:
   - In the menu bar's row the toolbar has no row of its own and the
     window doesn't grow by it: it came back the toolbar's height
     shorter (32px).
   - The rows are taken off and added back in points, but a window's
     frame is in device units: a row arriving grows it by its height
     times the scale factor (-changeWindowHeight:). At 125% a 32pt menu
     bar grew it 40 and the saved frame took 32 off: 8px taller each
     launch.
   This is how much more the saved frame should take off than
   libs-gui's does, in the frame's units; restoring adds it back. */
static CGFloat
WinUIThemeSavedFrameRowsCorrection(NSWindow *window)
{
  NSView *decoration = [[window contentView] superview];
  NSToolbar *toolbar = [window toolbar];
  CGFloat menuHeight = 0.0;
  CGFloat toolbarHeight = 0.0;
  CGFloat correction = 0.0;

  if ([decoration respondsToSelector: @selector(hasMenu)] && [(id)decoration hasMenu])
    {
      menuHeight = [[GSTheme theme] menuHeightForWindow: window];
    }
  if (toolbar != nil && [toolbar isVisible])
    {
      toolbarHeight = NSHeight([[toolbar _toolbarView] frame]);
    }
  /* libs-gui takes menuHeight + toolbarHeight off; the rows took the
     menu bar's height in frame units, and the toolbar's as well unless
     it's in the menu bar's row. */
  if (menuHeight > 0.0)
    {
      correction += WinUIThemeWindowRowFrameHeight(window, menuHeight) - menuHeight;
    }
  if (toolbarHeight > 0.0 && WinUIThemeToolbarIsInMenuBar(toolbar))
    {
      correction -= toolbarHeight;
    }
  else if (toolbarHeight > 0.0)
    {
      correction += WinUIThemeWindowRowFrameHeight(window, toolbarHeight) - toolbarHeight;
    }
  return correction;
}

/* The saved string with its frame's height grown by `delta`, its top kept. */
static NSString *
WinUIThemeSavedFrameGrown(NSString *string, CGFloat delta)
{
  long change = lround(delta);
  NSMutableArray *fields = [NSMutableArray array];
  NSEnumerator *enumerator = [[string componentsSeparatedByString: @" "] objectEnumerator];
  NSString *field = nil;

  while ((field = [enumerator nextObject]) != nil)
    {
      if ([field length] > 0)
        {
          [fields addObject: field];
        }
    }
  if ([fields count] < 4)
    {
      return string;
    }
  [fields replaceObjectAtIndex: 1 withObject:
    [NSString stringWithFormat: @"%ld", (long)[[fields objectAtIndex: 1] intValue] - change]];
  [fields replaceObjectAtIndex: 3 withObject:
    [NSString stringWithFormat: @"%ld", (long)[[fields objectAtIndex: 3] intValue] + change]];
  return [[fields componentsJoinedByString: @" "] stringByAppendingString: @" "];
}

typedef NSString *(*SavedFrameIMP)(id, SEL);
typedef void (*SetFrameFromStringIMP)(id, SEL, NSString *);

- (NSString *) _overrideNSWindowMethod_stringWithSavedFrame
{
  SavedFrameIMP originalIMP = (SavedFrameIMP)WinUIThemeOriginalMethod(_cmd, self, [NSWindow class]);
  NSString *string = originalIMP != NULL ? originalIMP(self, _cmd) : nil;
  CGFloat correction = WinUIThemeSavedFrameRowsCorrection((NSWindow *)self);

  return fabs(correction) >= 0.5 ? WinUIThemeSavedFrameGrown(string, -correction) : string;
}

- (void) _overrideNSWindowMethod_setFrameFromString: (NSString *)string
{
  SetFrameFromStringIMP originalIMP = (SetFrameFromStringIMP)WinUIThemeOriginalMethod(_cmd, self, [NSWindow class]);
  CGFloat correction = WinUIThemeSavedFrameRowsCorrection((NSWindow *)self);

  if (originalIMP != NULL)
    {
      originalIMP(self, _cmd, fabs(correction) >= 0.5 ? WinUIThemeSavedFrameGrown(string, correction) : string);
    }
}

@end
