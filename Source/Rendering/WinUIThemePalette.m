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

#import "WinUIThemePalette.h"

#import "../Settings/WinUIThemeSettings.h"

static NSColor *
WinUIThemeRGB(CGFloat red, CGFloat green, CGFloat blue)
{
  return [NSColor colorWithCalibratedRed: red / 255.0
                                   green: green / 255.0
                                    blue: blue / 255.0
                                   alpha: 1.0];
}

@implementation WinUIThemePalette

+ (NSColorList *) colorListForSettings: (WinUIThemeSettings *)settings
{
  NSColorList *colors = [[NSColorList alloc] initWithName: @"System" fromFile: nil];
  BOOL dark = [settings prefersDarkAppearance];
  /* WinUI's AccentFillColorDefault: the accent's Dark1 shade in the light
     theme, Light2 in the dark one; text on it (TextOnAccentFillColorPrimary)
     is white, or black in the dark theme. Selected text keeps the accent
     itself with white text, as WinUI's text controls do. */
  NSColor *accent = [settings accentShade: dark ? 2 : -1];
  NSColor *textSelection = [settings accentColor];
  NSColor *textOnAccent = dark ? [NSColor blackColor] : [NSColor whiteColor];
  BOOL highContrast = [settings highContrastEnabled];
  BOOL reducedTransparency = [settings reducedTransparencyEnabled];
  NSColor *controlColor = nil;
  NSColor *windowBackground = nil;
  NSColor *controlBackground = nil;
  NSColor *surfaceColor = nil;
  NSColor *menuBarBackground = nil;
  NSColor *menuBarBorderColor = nil;
  NSColor *menuBackground = nil;
  NSColor *menuBorderColor = nil;
  NSColor *menuSelectionColor = nil;
  NSColor *menuSelectionTextColor = nil;
  NSColor *menuSeparatorColor = nil;
  NSColor *headerBackground = nil;
  NSColor *textColor = nil;
  NSColor *secondaryTextColor = nil;
  NSColor *disabledTextColor = nil;
  NSColor *shadowColor = nil;
  NSColor *darkShadowColor = nil;
  NSColor *separatorColor = nil;
  NSColor *selectedTextColor = nil;
  NSColor *selectedInactiveColor = nil;
  NSColor *gridColor = nil;
  NSColor *alternateRowBackground = nil;
  NSColor *rowBackground = nil;
  NSColor *highlightedRowBackground = nil;
  NSColor *highlightedRowTextColor = nil;
  NSColor *buttonTextColor = nil;

  if (dark)
    {
      controlColor = WinUIThemeRGB(45, 45, 45);
      windowBackground = WinUIThemeRGB(32, 32, 32);
      controlBackground = WinUIThemeRGB(38, 38, 38);
      surfaceColor = WinUIThemeRGB(42, 42, 42);
      menuBarBackground = WinUIThemeRGB(28, 28, 28);
      menuBarBorderColor = WinUIThemeRGB(58, 58, 58);
      menuBackground = WinUIThemeRGB(44, 44, 44);
      menuBorderColor = WinUIThemeRGB(35, 35, 35);
      menuSelectionColor = WinUIThemeRGB(40, 73, 110);
      menuSelectionTextColor = WinUIThemeRGB(245, 245, 245);
      menuSeparatorColor = WinUIThemeRGB(61, 61, 61);
      headerBackground = WinUIThemeRGB(36, 36, 36);
      textColor = WinUIThemeRGB(245, 245, 245);
      secondaryTextColor = WinUIThemeRGB(198, 198, 198);
      /* TextFillColorDisabled (white at 36%) over a disabled control. */
      disabledTextColor = WinUIThemeRGB(120, 120, 120);
      shadowColor = WinUIThemeRGB(74, 74, 74);
      darkShadowColor = WinUIThemeRGB(16, 16, 16);
      separatorColor = WinUIThemeRGB(66, 66, 66);
      selectedTextColor = WinUIThemeRGB(255, 255, 255);
      rowBackground = WinUIThemeRGB(34, 34, 34);
      alternateRowBackground = WinUIThemeRGB(38, 38, 38);
      selectedInactiveColor = WinUIThemeRGB(74, 74, 74);
      gridColor = WinUIThemeRGB(67, 67, 67);
      highlightedRowBackground = WinUIThemeRGB(40, 73, 110);
      highlightedRowTextColor = WinUIThemeRGB(245, 245, 245);
    }
  else
    {
      controlColor = WinUIThemeRGB(243, 243, 243);
      /* SolidBackgroundFillColorBase: a WinUI window's page, without Mica. */
      windowBackground = WinUIThemeRGB(243, 243, 243);
      controlBackground = WinUIThemeRGB(255, 255, 255);
      surfaceColor = WinUIThemeRGB(250, 250, 251);
      menuBarBackground = WinUIThemeRGB(246, 246, 246);
      menuBarBorderColor = WinUIThemeRGB(229, 229, 231);
      menuBackground = WinUIThemeRGB(249, 249, 249);
      menuBorderColor = WinUIThemeRGB(234, 234, 234);
      menuSelectionColor = WinUIThemeRGB(232, 242, 255);
      menuSelectionTextColor = WinUIThemeRGB(22, 22, 22);
      menuSeparatorColor = WinUIThemeRGB(235, 235, 235);
      headerBackground = WinUIThemeRGB(247, 247, 248);
      textColor = WinUIThemeRGB(22, 22, 22);
      secondaryTextColor = WinUIThemeRGB(84, 84, 84);
      /* TextFillColorDisabled (black at 36%) over a disabled control. */
      disabledTextColor = WinUIThemeRGB(157, 157, 157);
      shadowColor = WinUIThemeRGB(209, 209, 209);
      darkShadowColor = WinUIThemeRGB(168, 168, 168);
      separatorColor = WinUIThemeRGB(226, 226, 226);
      selectedTextColor = WinUIThemeRGB(255, 255, 255);
      rowBackground = WinUIThemeRGB(252, 252, 252);
      alternateRowBackground = WinUIThemeRGB(247, 248, 249);
      selectedInactiveColor = WinUIThemeRGB(230, 236, 242);
      gridColor = WinUIThemeRGB(223, 226, 229);
      highlightedRowBackground = WinUIThemeRGB(232, 242, 255);
      highlightedRowTextColor = WinUIThemeRGB(22, 22, 22);
    }

  /* High contrast (#45): the contrast theme's colours, as WinUI's
     SystemColor* resources use them. Window and WindowText for surfaces
     and text; Hilight and HilightText for selection, the accent and
     hovered menu items; GrayText for disabled text; ButtonFace and
     ButtonText for buttons. Borders and separators are the text colour.
     HotTrackingColor is the link colour (linkColor, below). */
  if (highContrast)
    {
      NSColor *window = [settings contrastColor: @"Window"];
      NSColor *windowText = [settings contrastColor: @"WindowText"];
      NSColor *highlight = [settings contrastColor: @"Hilight"];
      NSColor *highlightText = [settings contrastColor: @"HilightText"];

      controlColor = [settings contrastColor: @"ButtonFace"];
      buttonTextColor = [settings contrastColor: @"ButtonText"];
      windowBackground = window;
      controlBackground = window;
      surfaceColor = window;
      menuBarBackground = window;
      menuBarBorderColor = windowText;
      menuBackground = window;
      menuBorderColor = windowText;
      menuSelectionColor = highlight;
      menuSelectionTextColor = highlightText;
      menuSeparatorColor = windowText;
      headerBackground = window;
      textColor = windowText;
      secondaryTextColor = windowText;
      disabledTextColor = [settings contrastColor: @"GrayText"];
      shadowColor = windowText;
      darkShadowColor = windowText;
      separatorColor = windowText;
      selectedTextColor = highlightText;
      rowBackground = window;
      alternateRowBackground = window;
      selectedInactiveColor = highlight;
      gridColor = windowText;
      highlightedRowBackground = highlight;
      highlightedRowTextColor = highlightText;
      accent = highlight;
    }
  else if (reducedTransparency)
    {
      if (dark)
        {
          controlColor = WinUIThemeRGB(38, 38, 38);
          windowBackground = WinUIThemeRGB(24, 24, 24);
          controlBackground = WinUIThemeRGB(31, 31, 31);
          surfaceColor = WinUIThemeRGB(35, 35, 35);
          menuBarBackground = WinUIThemeRGB(26, 26, 26);
          menuBarBorderColor = WinUIThemeRGB(72, 72, 72);
          menuBackground = WinUIThemeRGB(30, 30, 30);
          menuBorderColor = WinUIThemeRGB(76, 76, 76);
          headerBackground = WinUIThemeRGB(32, 32, 32);
          shadowColor = WinUIThemeRGB(90, 90, 90);
          separatorColor = WinUIThemeRGB(82, 82, 82);
          menuSeparatorColor = separatorColor;
          rowBackground = WinUIThemeRGB(29, 29, 29);
          alternateRowBackground = WinUIThemeRGB(34, 34, 34);
          gridColor = WinUIThemeRGB(78, 78, 78);
          selectedInactiveColor = WinUIThemeRGB(84, 84, 84);
        }
      else
        {
          controlColor = WinUIThemeRGB(236, 236, 237);
          windowBackground = WinUIThemeRGB(241, 241, 242);
          controlBackground = WinUIThemeRGB(246, 246, 247);
          surfaceColor = WinUIThemeRGB(244, 244, 245);
          menuBarBackground = WinUIThemeRGB(242, 242, 243);
          menuBarBorderColor = WinUIThemeRGB(214, 214, 216);
          menuBackground = WinUIThemeRGB(246, 246, 247);
          menuBorderColor = WinUIThemeRGB(212, 212, 214);
          headerBackground = WinUIThemeRGB(238, 238, 239);
          shadowColor = WinUIThemeRGB(188, 188, 190);
          darkShadowColor = WinUIThemeRGB(154, 154, 156);
          separatorColor = WinUIThemeRGB(210, 210, 212);
          menuSeparatorColor = separatorColor;
          rowBackground = WinUIThemeRGB(247, 247, 248);
          alternateRowBackground = WinUIThemeRGB(242, 242, 243);
          selectedInactiveColor = WinUIThemeRGB(222, 228, 234);
          gridColor = WinUIThemeRGB(205, 208, 212);
        }
    }

  [colors setColor: controlBackground forKey: @"controlBackgroundColor"];
  [colors setColor: controlColor forKey: @"controlColor"];
  [colors setColor: shadowColor forKey: @"controlShadowColor"];
  [colors setColor: darkShadowColor forKey: @"controlDarkShadowColor"];
  [colors setColor: textColor forKey: @"controlTextColor"];
  [colors setColor: disabledTextColor forKey: @"disabledControlTextColor"];
  [colors setColor: textColor forKey: @"labelColor"];
  [colors setColor: secondaryTextColor forKey: @"secondaryLabelColor"];
  [colors setColor: windowBackground forKey: @"textBackgroundColor"];
  [colors setColor: textColor forKey: @"textColor"];
  [colors setColor: windowBackground forKey: @"windowBackgroundColor"];
  [colors setColor: shadowColor forKey: @"windowFrameColor"];
  [colors setColor: textColor forKey: @"windowFrameTextColor"];
  [colors setColor: menuBarBackground forKey: @"menuBarBackgroundColor"];
  [colors setColor: menuBarBorderColor forKey: @"menuBarBorderColor"];
  [colors setColor: menuBackground forKey: @"menuBackgroundColor"];
  /* Tool tips (#95): the flyout's colours, as the theme draws its tips
     (#39), for apps that draw their own hints with the system colours. */
  [colors setColor: menuBackground forKey: @"toolTipColor"];
  [colors setColor: textColor forKey: @"toolTipTextColor"];
  [colors setColor: menuBorderColor forKey: @"menuBorderColor"];
  [colors setColor: menuSeparatorColor forKey: @"menuSeparatorColor"];
  [colors setColor: headerBackground forKey: @"headerBackgroundColor"];
  [colors setColor: textColor forKey: @"headerTextColor"];
  [colors setColor: separatorColor forKey: @"separatorColor"];
  [colors setColor: surfaceColor forKey: @"surfaceColor"];
  /* LayerFillColorDefault over the backdrop: the content area beside a
     navigation pane (the Trellis pack's --tr-layer). */
  [colors setColor: highContrast ? windowBackground
                     : (dark ? WinUIThemeRGB(40, 40, 40) : WinUIThemeRGB(249, 249, 249))
             forKey: @"layerBackgroundColor"];
  /* A TextBox at rest: ControlFillColorDefault over the window, as
     WinUIThemeTextBoxFillColorOver draws it (the pack's --tr-field). */
  [colors setColor: highContrast ? windowBackground
                     : (dark ? WinUIThemeRGB(45, 45, 45) : WinUIThemeRGB(252, 252, 252))
             forKey: @"textBoxBackgroundColor"];
  [colors setColor: controlBackground forKey: @"fieldBackgroundColor"];
  /* A selected NavigationView item: SubtleFillColorSecondary over the
     pane, the text and the accent mark; in high contrast, Highlight with
     HighlightText and a HighlightText mark (the pack's --tr-nav-*). */
  [colors setColor: highContrast ? accent
                     : (dark ? WinUIThemeRGB(45, 45, 45) : WinUIThemeRGB(234, 234, 234))
             forKey: @"navigationSelectionColor"];
  [colors setColor: highContrast ? selectedTextColor : textColor
             forKey: @"navigationSelectionTextColor"];
  /* A selected row on a card (the pack's --tr-list-selected): over the
     card's surface, a step past the hover layer, so the selected row
     stays the most visible one. NavigationView's colour is for the
     darker pane: on a dark card it was 3 steps from a plain row (#2D2D2D
     on #2A2A2A), fainter than hover (aimanager-next-windows #9027178).
     High contrast keeps the window's colour and the HighlightText mark;
     a Highlight fill would need the row's text to change with it. */
  [colors setColor: highContrast ? windowBackground
                     : (dark ? WinUIThemeRGB(57, 57, 57) : WinUIThemeRGB(234, 234, 234))
             forKey: @"listSelectionColor"];
  [colors setColor: highContrast ? selectedTextColor : accent
             forKey: @"navigationSelectionMarkColor"];
  [colors setColor: accent forKey: @"accentColor"];
  /* A hyperlink: AccentTextFillColorPrimary (the accent's Dark2 in light,
     Light3 in dark); high contrast's HotTrackingColor, its hyperlink
     colour. The pack's --tr-link reads it; Trellis's LinkText default
     stayed the ordinary blue in high contrast. */
  {
    NSColor *hotTracking = highContrast ? [settings contrastColor: @"HotTrackingColor"] : nil;

    [colors setColor: (hotTracking != nil) ? hotTracking
                       : (highContrast ? textColor : [settings accentShade: dark ? 3 : -2])
              forKey: @"linkColor"];
  }
  /* The keyboard focus ring for anyone who draws their own
     (keyboardFocusIndicatorColor: Trellis's rows and tables, split views):
     FocusStrokeColorOuter, the primary text colour, as the theme's own
     ring uses. libs-gui's default is black, which vanished on dark and
     dark high-contrast backgrounds. */
  [colors setColor: textColor forKey: @"keyboardFocusIndicatorColor"];
  [colors setColor: accent forKey: @"highlightColor"];
  [colors setColor: accent forKey: @"selectedControlColor"];
  /* Text on the accent (TextOnAccentFillColorPrimary), for the theme's
     accent fills: default buttons, checked boxes, the selected segment. */
  [colors setColor: highContrast ? selectedTextColor : textOnAccent forKey: @"accentTextColor"];
  /* SystemFillColorSuccess, for success text and marks (Trellis's
     --tr-success-text reads successTextColor, then successColor): a
     readable green in each appearance; high contrast has no green, so
     the text colour. */
  {
    NSColor *success = highContrast ? textColor
      : (dark ? WinUIThemeRGB(108, 203, 95) : WinUIThemeRGB(15, 123, 15));

    [colors setColor: success forKey: @"successColor"];
    [colors setColor: success forKey: @"successTextColor"];
    /* SystemFillColorSuccessBackground, InfoBar's success fill (the
       Trellis pack's --tr-success-background); none in high contrast. */
    [colors setColor: highContrast ? windowBackground
                       : (dark ? WinUIThemeRGB(57, 61, 27) : WinUIThemeRGB(223, 246, 221))
               forKey: @"successBackgroundColor"];
  }
  /* SystemFillColorCritical and SystemFillColorCaution, with Caution's
     background (InfoBar's warning fill), for Trellis's --tr-danger and
     --tr-warning(-text) (the role pack names them with -tr-system()). */
  {
    NSColor *critical = highContrast ? textColor
      : (dark ? WinUIThemeRGB(255, 153, 164) : WinUIThemeRGB(196, 43, 28));
    NSColor *caution = highContrast ? textColor
      : (dark ? WinUIThemeRGB(252, 225, 0) : WinUIThemeRGB(157, 93, 0));
    NSColor *cautionBackground = highContrast ? windowBackground
      : (dark ? WinUIThemeRGB(67, 53, 25) : WinUIThemeRGB(255, 244, 206));

    [colors setColor: critical forKey: @"criticalColor"];
    [colors setColor: caution forKey: @"cautionColor"];
    [colors setColor: cautionBackground forKey: @"cautionBackgroundColor"];
    /* SystemFillColorCriticalBackground, InfoBar's error fill. */
    [colors setColor: highContrast ? windowBackground
                       : (dark ? WinUIThemeRGB(68, 39, 38) : WinUIThemeRGB(253, 231, 233))
               forKey: @"criticalBackgroundColor"];
  }
  /* A selected control's or row's text (#66): WinUI's selection is a subtle
     fill, so it keeps the primary text colour; in high contrast it's the
     highlight, with HighlightText. */
  [colors setColor: highContrast ? selectedTextColor : textColor forKey: @"selectedControlTextColor"];
  [colors setColor: highContrast ? selectedTextColor : textColor forKey: @"alternateSelectedControlTextColor"];
  [colors setColor: menuSelectionColor forKey: @"menuSelectionColor"];
  [colors setColor: menuSelectionColor forKey: @"selectedMenuItemColor"];
  [colors setColor: menuSelectionTextColor forKey: @"selectedMenuItemTextColor"];
  [colors setColor: highContrast ? accent : textSelection forKey: @"selectedTextBackgroundColor"];
  [colors setColor: selectedTextColor forKey: @"selectedTextColor"];
  [colors setColor: gridColor forKey: @"gridColor"];
  [colors setColor: rowBackground forKey: @"rowBackgroundColor"];
  [colors setColor: alternateRowBackground forKey: @"alternateRowBackgroundColor"];
  [colors setColor: highlightedRowBackground forKey: @"highlightedTableRowBackgroundColor"];
  [colors setColor: highlightedRowTextColor forKey: @"highlightedTableRowTextColor"];
  [colors setColor: selectedInactiveColor forKey: @"selectedInactiveColor"];
  [colors setColor: (buttonTextColor != nil) ? buttonTextColor : textColor forKey: @"buttonTextColor"];

  return AUTORELEASE(colors);
}

@end
