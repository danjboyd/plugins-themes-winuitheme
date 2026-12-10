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

#import "WinUIThemeFluentIcons.h"

/* One Segoe Fluent Icons glyph as an image representation. It's vector:
   drawn from the font at whatever size the image is drawn, so it's sharp
   at every display scale. It draws in the theme's text colour (light,
   dark or high contrast alike): an app or Trellis may copy the image's
   representations into an unnamed image that nothing tints, and a black
   glyph would vanish on a dark window. Where the theme does tint the
   image (a template in a button), only its shape is used.

   A custom image rep, so NSImage draws it each time rather than caching
   it: gnustep-gui caches any other non-bitmap rep at the rep's own 16 px
   and stretches that, so a 48 px icon (Trellis's empty states) came out
   blurry. gnustep-gui 0.33 and later skip the cache for custom reps
   (07f989ea2). Its delegate and selector are unused: -draw is ours. */
@interface WinUIThemeGlyphImageRep : NSCustomImageRep
{
  NSString *_glyph;
  NSString *_fontName;
}
- (id) initWithGlyph: (unichar)glyph fontName: (NSString *)fontName;
@end

@implementation WinUIThemeGlyphImageRep

- (id) initWithGlyph: (unichar)glyph fontName: (NSString *)fontName
{
  self = [super init];
  if (self != nil)
    {
      _glyph = [[NSString alloc] initWithCharacters: &glyph length: 1];
      _fontName = [fontName copy];
      [self setSize: NSMakeSize(16.0, 16.0)];
      [self setAlpha: YES];
      [self setOpaque: NO];
      [self setColorSpaceName: NSCalibratedRGBColorSpace];
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_glyph);
  RELEASE(_fontName);
  [super dealloc];
}

- (id) copyWithZone: (NSZone *)zone
{
  WinUIThemeGlyphImageRep *copy = [super copyWithZone: zone];

  copy->_glyph = [_glyph copyWithZone: zone];
  copy->_fontName = [_fontName copyWithZone: zone];
  return copy;
}

/* FontIcon's glyph fills its em square: the font at the rect's size,
   centred on the rect by the glyph's own bounds. */
- (BOOL) drawInRect: (NSRect)rect
{
  CGFloat size = MIN(NSWidth(rect), NSHeight(rect));
  NSFont *font;
  NSColor *color = [NSColor controlTextColor];
  NSDictionary *attributes;
  NSSize textSize;

  if (size <= 0.0)
    {
      return NO;
    }
  font = [NSFont fontWithName: _fontName size: size];
  if (font == nil)
    {
      return NO;
    }
  attributes = [NSDictionary dictionaryWithObjectsAndKeys:
    font, NSFontAttributeName,
    (color != nil) ? color : [NSColor blackColor], NSForegroundColorAttributeName, nil];
  textSize = [_glyph sizeWithAttributes: attributes];
  [_glyph drawAtPoint: NSMakePoint(NSMidX(rect) - textSize.width / 2.0,
                                   NSMidY(rect) - textSize.height / 2.0)
       withAttributes: attributes];
  return YES;
}

- (BOOL) draw
{
  return [self drawInRect: NSMakeRect(0.0, 0.0, [self size].width, [self size].height)];
}

@end

static NSMutableArray *WinUIThemeFluentIconImages = nil;
static NSString *WinUIThemeFluentIconsFont = nil;

NSString *
WinUIThemeFluentIconsFontName(void)
{
  return WinUIThemeFluentIconsFont;
}

/* Segoe Fluent Icons (Windows 11), else Segoe MDL2 Assets (Windows 10):
   the system's own, never shipped with the theme. */
static NSString *
WinUIThemeFluentIconsFindFont(void)
{
  NSArray *candidates = [NSArray arrayWithObjects:
    @"Segoe Fluent Icons", @"SegoeFluentIcons", @"Segoe MDL2 Assets", @"SegoeMDL2Assets", nil];
  NSEnumerator *e = [candidates objectEnumerator];
  NSString *name;

  while ((name = [e nextObject]) != nil)
    {
      NSFont *font = [NSFont fontWithName: name size: 16.0];

      if (font != nil && [[font familyName] rangeOfString: @"Segoe"].location != NSNotFound)
        {
          return name;
        }
    }
  return nil;
}

void
WinUIThemeFluentIconsActivate(NSBundle *themeBundle)
{
  NSString *path = [themeBundle pathForResource: @"FluentIcons" ofType: @"plist"];
  NSDictionary *table = (path != nil) ? [NSDictionary dictionaryWithContentsOfFile: path] : nil;
  NSEnumerator *e;
  NSString *iconName;

  WinUIThemeFluentIconsDeactivate();
  if ([table count] == 0)
    {
      return;
    }
  ASSIGN(WinUIThemeFluentIconsFont, WinUIThemeFluentIconsFindFont());
  if (WinUIThemeFluentIconsFont == nil)
    {
      return;
    }
  WinUIThemeFluentIconImages = [[NSMutableArray alloc] init];
  e = [table keyEnumerator];
  while ((iconName = [e nextObject]) != nil)
    {
      NSString *hex = [table objectForKey: iconName];
      unsigned int codepoint = 0;
      NSImage *image;
      WinUIThemeGlyphImageRep *rep;

      if ([hex isKindOfClass: [NSString class]] == NO
          || [[NSScanner scannerWithString: hex] scanHexInt: &codepoint] == NO
          || codepoint == 0 || codepoint > 0xFFFF)
        {
          continue;
        }
      rep = AUTORELEASE([[WinUIThemeGlyphImageRep alloc] initWithGlyph: (unichar)codepoint
                                                              fontName: WinUIThemeFluentIconsFont]);
      image = AUTORELEASE([[NSImage alloc] initWithSize: NSMakeSize(16.0, 16.0)]);
      [image addRepresentation: rep];
      [image setCacheMode: NSImageCacheNever];
      /* An image already named this (the app's own, loaded) keeps the name. */
      if ([image setName: iconName])
        {
          [WinUIThemeFluentIconImages addObject: image];
        }
    }
}

void
WinUIThemeFluentIconsDeactivate(void)
{
  NSEnumerator *e = [WinUIThemeFluentIconImages objectEnumerator];
  NSImage *image;

  while ((image = [e nextObject]) != nil)
    {
      [image setName: nil];
    }
  DESTROY(WinUIThemeFluentIconImages);
  DESTROY(WinUIThemeFluentIconsFont);
}
