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

#import "WinUIThemeSettings.h"

#import <AppKit/AppKit.h>
#import <math.h>

#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN 1
#include <windows.h>
#endif

/* WinUI's type ramp (#44): Body is Segoe UI Variable Text at 14px, with
   Segoe UI on Windows 10. "SegoeUIVariable" is the variable font's
   default (Text) instance. WinUI ignores the non-client metrics' message
   and menu fonts, Segoe UI at 9pt, and so does the theme. */
static NSString *WinUIThemeDefaultInterfaceFontName = @"SegoeUIVariable";
static NSString *WinUIThemeDefaultMonospaceFontName = @"Cascadia Mono";
static CGFloat WinUIThemeDefaultInterfaceFontSize = 14.0;
/* GNUstep's default NSFontSize, which Gorm and nib layouts were made at. */
static CGFloat WinUIThemeCompactInterfaceFontSize = 12.0;

/* The user's WinUIThemeMetrics, then the app's own in its Info.plist (an app
   laid out for WinUI's metrics declares "winui"), then whether it has a
   main nib or Gorm file. */
static BOOL
WinUIThemeWantsCompactMetrics(void)
{
  NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
  NSString *choice = [[NSUserDefaults standardUserDefaults] stringForKey: @"WinUIThemeMetrics"];
  id declared = [info objectForKey: @"WinUIThemeMetrics"];
  NSEnumerator *enumerator = nil;
  NSString *key = nil;

  if (choice == nil && [declared isKindOfClass: [NSString class]])
    {
      choice = declared;
    }
  if (choice != nil && [choice caseInsensitiveCompare: @"compact"] == NSOrderedSame)
    {
      return YES;
    }
  if (choice != nil && [choice caseInsensitiveCompare: @"winui"] == NSOrderedSame)
    {
      return NO;
    }
  enumerator = [[NSArray arrayWithObjects: @"NSMainNibFile", @"NSMainStoryboardFile",
                                           @"GSMainMarkupFile", nil] objectEnumerator];
  while ((key = [enumerator nextObject]) != nil)
    {
      id value = [info objectForKey: key];

      if ([value isKindOfClass: [NSString class]] && [value length] > 0)
        {
          return YES;
        }
    }
  return NO;
}
static CGFloat WinUIThemeDefaultMonospaceFontSize = 9.0;
static CGFloat WinUIThemeMinimumResolvedInterfaceFontSize = 13.0;
static CGFloat WinUIThemeMinimumResolvedMenuFontSize = 13.0;
static NSString *WinUIThemePersonalizeRegistryPath = @"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
static NSString *WinUIThemeAccentRegistryPath = @"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\Accent";
static NSString *WinUIThemeAccessibilityRegistryPath = @"Control Panel\\Accessibility";
/* Settings > Accessibility > Text size: TextScaleFactor, 100 to 225. */
static NSString *WinUIThemeTextScaleRegistryPath = @"Software\\Microsoft\\Accessibility";
/* Windows' default blue. */
static NSString *WinUIThemeDefaultAccentHex = @"0078D4";

/* WinUI's text scaling (Segoe's type ramp at Settings' Text size): text
   grows by (18 - e ln size) for each 100% of the setting, so 14px is
   19.4px at 150%, not 21, and a title grows less than its caption. */
static CGFloat
WinUIThemeScaledTextSize(CGFloat size, CGFloat scale)
{
  if (size <= 0.0 || scale <= 1.0)
    {
      return size;
    }
  return size + MAX(0.0, 18.0 - M_E * log(size)) * (scale - 1.0);
}

static CGFloat
WinUIThemeHalfPoint(CGFloat size)
{
  return round(size * 2.0) / 2.0;
}

static NSNumber *
WinUIThemeBooleanNumberFromArgumentValue(NSString *value)
{
  if ([value length] == 0)
    {
      return nil;
    }

  value = [value lowercaseString];
  if ([value isEqualToString: @"1"]
      || [value isEqualToString: @"yes"]
      || [value isEqualToString: @"true"]
      || [value isEqualToString: @"on"])
    {
      return [NSNumber numberWithBool: YES];
    }
  if ([value isEqualToString: @"0"]
      || [value isEqualToString: @"no"]
      || [value isEqualToString: @"false"]
      || [value isEqualToString: @"off"])
    {
      return [NSNumber numberWithBool: NO];
    }

  return nil;
}

static NSColor *
WinUIThemeColorFromHexString(NSString *string)
{
  unsigned int rgb = 0;
  NSString *value = [string stringByReplacingOccurrencesOfString: @"#" withString: @""];

  if ([value length] != 6)
    {
      return nil;
    }
  if ([[NSScanner scannerWithString: value] scanHexInt: &rgb] == NO)
    {
      return nil;
    }

  return [NSColor colorWithCalibratedRed: ((rgb >> 16) & 0xFF) / 255.0
                                   green: ((rgb >> 8) & 0xFF) / 255.0
                                    blue: (rgb & 0xFF) / 255.0
                                   alpha: 1.0];
}

/* Shades for an accent Windows didn't give a palette for (an override,
   or no AccentPalette): lighter shades blend towards white and darker ones
   towards black, about as Windows' palette steps. */
static NSArray *
WinUIThemeAccentPaletteFromColor(NSColor *accent)
{
  static const CGFloat steps[7] = { 0.62, 0.40, 0.18, 0.0, 0.16, 0.42, 0.66 };
  NSColor *rgb = [accent colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  NSMutableArray *palette = [NSMutableArray arrayWithCapacity: 7];
  NSUInteger index = 0;

  if (rgb == nil)
    {
      return nil;
    }
  for (index = 0; index < 7; index++)
    {
      NSColor *towards = (index < 3) ? [NSColor whiteColor] : [NSColor blackColor];
      NSColor *shade = (index == 3) ? rgb : [rgb blendedColorWithFraction: steps[index] ofColor: towards];

      [palette addObject: (shade != nil) ? shade : rgb];
    }
  return palette;
}

static NSString *
WinUIThemeHexStringFromColor(NSColor *color)
{
  NSColor *rgbColor = [color colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  NSInteger red = 0;
  NSInteger green = 0;
  NSInteger blue = 0;

  if (rgbColor == nil)
    {
      return nil;
    }

  red = (NSInteger)round([rgbColor redComponent] * 255.0);
  green = (NSInteger)round([rgbColor greenComponent] * 255.0);
  blue = (NSInteger)round([rgbColor blueComponent] * 255.0);

  return [NSString stringWithFormat: @"%02lX%02lX%02lX",
                                      (long)red,
                                      (long)green,
                                      (long)blue];
}

static NSFont *
WinUIThemeResolveFont(NSString *preferredName,
                      CGFloat preferredSize,
                      NSArray *fallbackNames,
                      BOOL fixedPitch)
{
  NSFont *font = nil;
  NSFontManager *fontManager = [NSFontManager sharedFontManager];
  NSEnumerator *enumerator = [fallbackNames objectEnumerator];
  NSString *candidate = nil;
  CGFloat size = preferredSize > 0.0 ? preferredSize : WinUIThemeDefaultInterfaceFontSize;
  NSFontTraitMask traits = fixedPitch ? NSFixedPitchFontMask : 0;

  if ([preferredName length] > 0)
    {
      font = [NSFont fontWithName: preferredName size: size];
      if (font == nil && fontManager != nil)
        {
          font = [fontManager fontWithFamily: preferredName
                                      traits: traits
                                      weight: 5
                                        size: size];
        }
    }

  while (font == nil && (candidate = [enumerator nextObject]) != nil)
    {
      font = [NSFont fontWithName: candidate size: size];
      if (font == nil && fontManager != nil)
        {
          font = [fontManager fontWithFamily: candidate
                                      traits: traits
                                      weight: 5
                                        size: size];
        }
    }

  if (font == nil && fixedPitch)
    {
      font = [NSFont userFixedPitchFontOfSize: size];
    }
  else if (font == nil)
    {
      font = [NSFont systemFontOfSize: size];
    }

  return font;
}

/* The Semibold (600) face of `font`'s family: WinUI's BodyStrong, Subtitle
   and Title, and the theme's bold (#44). Segoe UI Variable names it
   SegoeUIVariable-SemiboldText, Segoe UI SegoeUI-Semibold. By name first:
   the variable font has a Semibold for each optical size. Bold if the
   family has no Semibold. */
NSFont *
WinUIThemeSemiboldFont(NSFont *font, CGFloat size)
{
  NSFontManager *fontManager = [NSFontManager sharedFontManager];
  NSString *name = [font fontName];
  NSArray *candidates = nil;
  NSEnumerator *enumerator = nil;
  NSString *candidate = nil;
  NSFont *semibold = nil;

  if (font == nil)
    {
      return [NSFont boldSystemFontOfSize: size];
    }
  if (size <= 0.0)
    {
      size = [font pointSize];
    }

  candidates = [NSArray arrayWithObjects:
                          [name stringByAppendingString: @"-SemiboldText"],
                          [name stringByAppendingString: @"-Semibold"],
                          nil];
  enumerator = [candidates objectEnumerator];
  while (semibold == nil && (candidate = [enumerator nextObject]) != nil)
    {
      semibold = [NSFont fontWithName: candidate size: size];
    }
  if (semibold == nil && fontManager != nil && [[font familyName] length] > 0)
    {
      semibold = [fontManager fontWithFamily: [font familyName]
                                      traits: 0
                                      weight: 7
                                        size: size];
      if ([fontManager weightOfFont: semibold] < 6)
        {
          semibold = [fontManager fontWithFamily: [font familyName]
                                          traits: NSBoldFontMask
                                          weight: 9
                                            size: size];
        }
    }
  if (semibold == nil && fontManager != nil)
    {
      semibold = [fontManager convertFont: [NSFont fontWithName: name size: size]
                              toHaveTrait: NSBoldFontMask];
    }
  return (semibold != nil) ? semibold : [NSFont boldSystemFontOfSize: size];
}

#ifdef _WIN32
static BOOL
WinUIThemeReadRegistryDWORD(NSString *subkey,
                            NSString *valueName,
                            DWORD *value)
{
  HKEY key = NULL;
  DWORD type = 0;
  DWORD size = sizeof(DWORD);
  LONG status = ERROR_SUCCESS;

  if (subkey == nil || valueName == nil || value == NULL)
    {
      return NO;
    }

  status = RegOpenKeyExA(HKEY_CURRENT_USER,
                         [subkey UTF8String],
                         0,
                         KEY_QUERY_VALUE,
                         &key);
  if (status != ERROR_SUCCESS)
    {
      return NO;
    }

  status = RegQueryValueExA(key,
                            [valueName UTF8String],
                            NULL,
                            &type,
                            (LPBYTE)value,
                            &size);
  RegCloseKey(key);

  return (status == ERROR_SUCCESS && type == REG_DWORD);
}

/* The scale the theme draws at itself, as a DPI. In a DPI-aware process
   (the carried libs-back with GSBackDPIAware, or an app's manifest)
   gnustep-gui draws each window at its screen's scale, so the theme
   draws in points: 96. A DPI-unaware process is told 96 by Windows, and
   stretched. */
static CGFloat
WinUIThemeSystemDpi(void)
{
  HMODULE user32 = LoadLibraryW(L"user32.dll");
  CGFloat dpi = 96.0;

  if (user32 != NULL)
    {
      typedef HANDLE (WINAPI *WinUIThemeGetThreadContextFunc)(void);
      typedef int (WINAPI *WinUIThemeGetAwarenessFunc)(HANDLE);
      WinUIThemeGetThreadContextFunc getThreadContext = (WinUIThemeGetThreadContextFunc)
        GetProcAddress(user32, "GetThreadDpiAwarenessContext");
      WinUIThemeGetAwarenessFunc getAwareness = (WinUIThemeGetAwarenessFunc)
        GetProcAddress(user32, "GetAwarenessFromDpiAwarenessContext");

      /* DPI_AWARENESS_UNAWARE is 0 */
      if (getThreadContext != NULL && getAwareness != NULL
          && getAwareness(getThreadContext()) > 0)
        {
          FreeLibrary(user32);
          return 96.0;
        }
    }
  if (user32 != NULL)
    {
      typedef UINT (WINAPI *WinUIThemeGetDpiForSystemFunc)(void);
      WinUIThemeGetDpiForSystemFunc getDpiForSystem = NULL;

      getDpiForSystem = (WinUIThemeGetDpiForSystemFunc)
        GetProcAddress(user32, "GetDpiForSystem");
      if (getDpiForSystem != NULL)
        {
          dpi = (CGFloat)getDpiForSystem();
        }
      FreeLibrary(user32);
    }

  if (dpi <= 0.0)
    {
      dpi = 96.0;
    }

  return dpi;
}

static BOOL
WinUIThemeHighContrastEnabledFromSystem(void)
{
  HIGHCONTRASTW settings;

  memset(&settings, 0, sizeof(settings));
  settings.cbSize = sizeof(settings);
  if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, settings.cbSize, &settings, 0) == FALSE)
    {
      return NO;
    }

  return ((settings.dwFlags & HCF_HIGHCONTRASTON) != 0);
}

#endif

/* High contrast's colours (#45), by the names Windows' contrast themes
   give them in their [Control Panel\Colors] sections. These read a
   .theme file, not the system, so they build on any platform. */
static NSArray *
WinUIThemeContrastColorNames(void)
{
  return [NSArray arrayWithObjects: @"Window", @"WindowText", @"Hilight", @"HilightText",
                                    @"HotTrackingColor", @"GrayText", @"ButtonFace",
                                    @"ButtonText", nil];
}

static NSColor *
WinUIThemeContrastRGB(unsigned int red, unsigned int green, unsigned int blue)
{
  return [NSColor colorWithCalibratedRed: red / 255.0
                                   green: green / 255.0
                                    blue: blue / 255.0
                                   alpha: 1.0];
}

#ifdef _WIN32
/* The active contrast theme's colours, as WinUI's SystemColor* resources
   read them. */
static NSDictionary *
WinUIThemeContrastColorsFromSystem(void)
{
  static const int indexes[] = {
    COLOR_WINDOW, COLOR_WINDOWTEXT, COLOR_HIGHLIGHT, COLOR_HIGHLIGHTTEXT,
    COLOR_HOTLIGHT, COLOR_GRAYTEXT, COLOR_BTNFACE, COLOR_BTNTEXT
  };
  NSArray *names = WinUIThemeContrastColorNames();
  NSMutableDictionary *colors = [NSMutableDictionary dictionary];
  NSUInteger i;

  for (i = 0; i < [names count]; i++)
    {
      DWORD color = GetSysColor(indexes[i]);

      [colors setObject: WinUIThemeContrastRGB(GetRValue(color), GetGValue(color), GetBValue(color))
                 forKey: [names objectAtIndex: i]];
    }
  return colors;
}
#endif

/* A contrast theme's file: a path to a .theme file, or one of Windows'
   by its name in Settings (Aquatic, Desert, Dusk, Night sky). */
static NSString *
WinUIThemeContrastThemePath(NSString *name)
{
  NSDictionary *files = [NSDictionary dictionaryWithObjectsAndKeys:
    @"hcblack.theme", @"aquatic",
    @"hcwhite.theme", @"desert",
    @"hc1.theme", @"dusk",
    @"hc2.theme", @"night-sky",
    nil];
  NSString *key = [[[name lowercaseString] componentsSeparatedByString: @" "] componentsJoinedByString: @"-"];
  NSString *file = [files objectForKey: key];
  NSString *root = [[[NSProcessInfo processInfo] environment] objectForKey: @"SystemRoot"];

  if (file == nil)
    {
      return [[NSFileManager defaultManager] fileExistsAtPath: name] ? name : nil;
    }
  if ([root length] == 0)
    {
      root = @"C:\\Windows";
    }
  return [[[root stringByAppendingPathComponent: @"Resources"]
                 stringByAppendingPathComponent: @"Ease of Access Themes"]
                 stringByAppendingPathComponent: file];
}

/* The colours in a .theme file's [Control Panel\Colors] section
   ("Window=32 32 32"), or nil when any is missing. */
static NSDictionary *
WinUIThemeContrastColorsFromThemeFile(NSString *path)
{
  NSData *data = (path != nil) ? [NSData dataWithContentsOfFile: path] : nil;
  const unsigned char *bytes = (const unsigned char *)[data bytes];
  NSString *text = nil;
  NSEnumerator *lines = nil;
  NSString *line = nil;
  NSMutableDictionary *colors = [NSMutableDictionary dictionary];
  NSEnumerator *names = nil;
  NSString *name = nil;
  BOOL inColors = NO;

  if (data == nil)
    {
      return nil;
    }
  /* Windows writes them in UTF-16 or ANSI. */
  if ([data length] >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE)
    {
      text = AUTORELEASE([[NSString alloc] initWithData: data encoding: NSUnicodeStringEncoding]);
    }
  else
    {
      text = AUTORELEASE([[NSString alloc] initWithData: data encoding: NSISOLatin1StringEncoding]);
    }
  lines = [[text componentsSeparatedByString: @"\n"] objectEnumerator];
  while ((line = [lines nextObject]) != nil)
    {
      NSRange equals;
      NSArray *parts = nil;

      line = [line stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]];
      if ([line hasPrefix: @"["])
        {
          inColors = ([line caseInsensitiveCompare: @"[Control Panel\\Colors]"] == NSOrderedSame);
          continue;
        }
      equals = [line rangeOfString: @"="];
      if (inColors == NO || equals.location == NSNotFound)
        {
          continue;
        }
      parts = [[line substringFromIndex: NSMaxRange(equals)] componentsSeparatedByString: @" "];
      if ([parts count] == 3)
        {
          [colors setObject: WinUIThemeContrastRGB([[parts objectAtIndex: 0] intValue],
                                                   [[parts objectAtIndex: 1] intValue],
                                                   [[parts objectAtIndex: 2] intValue])
                     forKey: [line substringToIndex: equals.location]];
        }
    }
  names = [WinUIThemeContrastColorNames() objectEnumerator];
  while ((name = [names nextObject]) != nil)
    {
      if ([colors objectForKey: name] == nil)
        {
          return nil;
        }
    }
  return colors;
}

/* High contrast forced on (WinUIThemeHighContrast, --high-contrast)
   without Windows' being on: black on white, or white on black in the dark
   scheme, with the highlight in the text colour. Disabled text is a grey,
   as in Windows' own contrast themes (Desert's #6D6D6D on white, 5.3:1;
   Aquatic's #A6A6A6 on black, 8.6:1): in the text's own ink a disabled
   control looked the same as an enabled one. */
static NSDictionary *
WinUIThemeContrastColorsForScheme(BOOL dark)
{
  NSColor *back = dark ? [NSColor blackColor] : [NSColor whiteColor];
  NSColor *ink = dark ? [NSColor whiteColor] : [NSColor blackColor];
  NSColor *gray = dark ? WinUIThemeContrastRGB(166, 166, 166) : WinUIThemeContrastRGB(109, 109, 109);

  return [NSDictionary dictionaryWithObjectsAndKeys:
    back, @"Window", ink, @"WindowText", ink, @"Hilight", back, @"HilightText",
    ink, @"HotTrackingColor", gray, @"GrayText", back, @"ButtonFace", ink, @"ButtonText",
    nil];
}

static CGFloat
WinUIThemeContrastLuminance(NSColor *color)
{
  NSColor *rgb = [color colorUsingColorSpaceName: NSCalibratedRGBColorSpace];

  return (rgb == nil) ? 1.0
    : 0.2126 * [rgb redComponent] + 0.7152 * [rgb greenComponent] + 0.0722 * [rgb blueComponent];
}

#ifdef _WIN32
/* The app accent, as Windows' Settings sets it: AccentColorMenu is
   0xAABBGGRR. (DWM's ColorizationColor, read before, is the window
   frame's colour, which the user can turn off or tint differently.) */
static NSColor *
WinUIThemeAccentColorFromSystem(void)
{
  DWORD accent = 0;

  if (WinUIThemeReadRegistryDWORD(WinUIThemeAccentRegistryPath,
                                  @"AccentColorMenu",
                                  &accent) == NO)
    {
      return nil;
    }

  return [NSColor colorWithCalibratedRed: (accent & 0xFF) / 255.0
                                   green: ((accent >> 8) & 0xFF) / 255.0
                                    blue: ((accent >> 16) & 0xFF) / 255.0
                                   alpha: 1.0];
}

/* Windows' accent palette: AccentPalette is eight RGBA entries, Light3,
   Light2, Light1, the accent, Dark1, Dark2, Dark3 and one unused. */
static NSArray *
WinUIThemeAccentPaletteFromSystem(void)
{
  HKEY key = NULL;
  DWORD type = 0;
  BYTE bytes[32];
  DWORD size = sizeof(bytes);
  NSMutableArray *palette = nil;
  NSUInteger index = 0;
  LONG status = RegOpenKeyExA(HKEY_CURRENT_USER,
                              [WinUIThemeAccentRegistryPath UTF8String],
                              0,
                              KEY_QUERY_VALUE,
                              &key);

  if (status != ERROR_SUCCESS)
    {
      return nil;
    }
  status = RegQueryValueExA(key, "AccentPalette", NULL, &type, bytes, &size);
  RegCloseKey(key);
  if (status != ERROR_SUCCESS || type != REG_BINARY || size < 28)
    {
      return nil;
    }

  palette = [NSMutableArray arrayWithCapacity: 7];
  for (index = 0; index < 7; index++)
    {
      [palette addObject: [NSColor colorWithCalibratedRed: bytes[index * 4] / 255.0
                                                    green: bytes[index * 4 + 1] / 255.0
                                                     blue: bytes[index * 4 + 2] / 255.0
                                                    alpha: 1.0]];
    }
  return palette;
}
#endif

@implementation WinUIThemeSettings

- (id) init
{
  self = [super init];
  if (self != nil)
    {
      [self reload];
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_interfaceFontName);
  RELEASE(_menuFontName);
  RELEASE(_monospaceFontName);
  RELEASE(_accentColor);
  RELEASE(_accentPalette);
  RELEASE(_contrastColors);
  [super dealloc];
}

- (void) reload
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSString *interfaceFontNameOverride = [defaults stringForKey: @"WinUIThemeInterfaceFontName"];
  NSString *menuFontName = nil;
  NSString *monospaceFontNameOverride = [defaults stringForKey: @"WinUIThemeMonospaceFontName"];
  NSString *accentHexOverride = [defaults stringForKey: @"WinUIThemeAccentColorHex"];
  NSNumber *colorSchemeOverride = [defaults objectForKey: @"WinUIThemeColorScheme"];
  NSNumber *preferDarkOverride = [defaults objectForKey: @"WinUIThemePreferDark"];
  NSNumber *preferLightOverride = [defaults objectForKey: @"WinUIThemePreferLight"];
  NSNumber *highContrastOverride = [defaults objectForKey: @"WinUIThemeHighContrast"];
  NSString *contrastThemeOverride = [defaults stringForKey: @"WinUIThemeContrastTheme"];
  NSNumber *reducedTransparencyOverride = [defaults objectForKey: @"WinUIThemeReducedTransparency"];
  NSNumber *desktopScaleFactorOverride = [defaults objectForKey: @"WinUIThemeDesktopScaleFactor"];
  NSNumber *interfaceFontSizeOverride = [defaults objectForKey: @"WinUIThemeInterfaceFontSize"];
  NSNumber *textScaleOverride = [defaults objectForKey: @"WinUIThemeTextScaleFactor"];
  NSNumber *monospaceFontSizeOverride = [defaults objectForKey: @"WinUIThemeMonospaceFontSize"];
  NSArray *arguments = [[NSProcessInfo processInfo] arguments];
  NSString *interfaceFontName = nil;
  NSString *monospaceFontName = nil;
  NSString *accentHex = nil;
  NSString *commandModeOverride = nil;
  NSNumber *commandHighContrastOverride = nil;
  NSString *commandContrastTheme = nil;
  NSDictionary *contrastColors = nil;
  BOOL systemHighContrast = NO;
  NSNumber *commandReducedTransparencyOverride = nil;
  CGFloat interfaceFontSize = 0.0;
  CGFloat menuFontSize = 0.0;
  CGFloat monospaceFontSize = 0.0;
  CGFloat commandScaleFactorOverride = 0.0;
  CGFloat desktopScaleFactor = 1.0;
  CGFloat textScaleFactor = 1.0;
  BOOL highContrast = NO;
  BOOL reducedTransparency = NO;
  BOOL dynamicScrollbars = YES;
  BOOL systemSettingsAvailable = NO;
  BOOL compactMetrics = WinUIThemeWantsCompactMetrics();
  WinUIThemeColorScheme colorScheme = WinUIThemeColorSchemePreferLight;
  NSColor *accentColor = nil;
  NSArray *accentPalette = nil;
  NSUInteger i = 1;

#ifdef _WIN32
  {
    DWORD appsUseLightTheme = 1;
    DWORD enableTransparency = 1;
    DWORD textScale = 100;

    desktopScaleFactor = WinUIThemeSystemDpi() / 96.0;
    systemHighContrast = WinUIThemeHighContrastEnabledFromSystem();
    highContrast = systemHighContrast;
    reducedTransparency = YES;
    if (WinUIThemeReadRegistryDWORD(WinUIThemePersonalizeRegistryPath,
                                    @"EnableTransparency",
                                    &enableTransparency) == YES)
      {
        reducedTransparency = (enableTransparency == 0);
        systemSettingsAvailable = YES;
      }
    {
      DWORD dynamic = 1;

      if (WinUIThemeReadRegistryDWORD(WinUIThemeAccessibilityRegistryPath,
                                      @"DynamicScrollbars",
                                      &dynamic) == YES)
        {
          dynamicScrollbars = (dynamic != 0);
        }
    }
    if (WinUIThemeReadRegistryDWORD(WinUIThemePersonalizeRegistryPath,
                                    @"AppsUseLightTheme",
                                    &appsUseLightTheme) == YES)
      {
        colorScheme = (appsUseLightTheme == 0)
          ? WinUIThemeColorSchemePreferDark
          : WinUIThemeColorSchemePreferLight;
        systemSettingsAvailable = YES;
      }
    if (WinUIThemeReadRegistryDWORD(WinUIThemeTextScaleRegistryPath,
                                    @"TextScaleFactor",
                                    &textScale) == YES
        && textScale >= 100 && textScale <= 225)
      {
        textScaleFactor = textScale / 100.0;
      }

    accentPalette = WinUIThemeAccentPaletteFromSystem();
    accentColor = (accentPalette != nil)
      ? [accentPalette objectAtIndex: 3]
      : WinUIThemeAccentColorFromSystem();
    if (accentColor != nil)
      {
        accentHex = WinUIThemeHexStringFromColor(accentColor);
        systemSettingsAvailable = YES;
      }
  }
#endif

  while (i < [arguments count])
    {
      NSString *argument = [arguments objectAtIndex: i];
      NSString *nextValue = (i + 1 < [arguments count])
        ? [arguments objectAtIndex: i + 1]
        : nil;

      if ([argument isEqualToString: @"--mode"] && [nextValue length] > 0)
        {
          commandModeOverride = [nextValue lowercaseString];
          i += 2;
          continue;
        }
      if ([argument isEqualToString: @"--scale"] && [nextValue length] > 0)
        {
          commandScaleFactorOverride = [nextValue floatValue];
          if (commandScaleFactorOverride > 10.0)
            {
              commandScaleFactorOverride = commandScaleFactorOverride / 100.0;
            }
          i += 2;
          continue;
        }
      if ([argument isEqualToString: @"--contrast-theme"] && [nextValue length] > 0)
        {
          commandContrastTheme = nextValue;
          i += 2;
          continue;
        }
      if ([argument isEqualToString: @"--high-contrast"])
        {
          NSNumber *parsedValue = nil;

          if ([nextValue hasPrefix: @"--"] == NO)
            {
              parsedValue = WinUIThemeBooleanNumberFromArgumentValue(nextValue);
              if (parsedValue != nil)
                {
                  commandHighContrastOverride = parsedValue;
                  i += 2;
                  continue;
                }
            }

          commandHighContrastOverride = [NSNumber numberWithBool: YES];
          i += 1;
          continue;
        }
      if ([argument isEqualToString: @"--reduced-transparency"])
        {
          NSNumber *parsedValue = nil;

          if ([nextValue hasPrefix: @"--"] == NO)
            {
              parsedValue = WinUIThemeBooleanNumberFromArgumentValue(nextValue);
              if (parsedValue != nil)
                {
                  commandReducedTransparencyOverride = parsedValue;
                  i += 2;
                  continue;
                }
            }

          commandReducedTransparencyOverride = [NSNumber numberWithBool: YES];
          i += 1;
          continue;
        }

      i += 1;
    }

  if ([interfaceFontName length] == 0)
    {
      interfaceFontName = interfaceFontNameOverride;
    }
  if ([menuFontName length] == 0)
    {
      menuFontName = interfaceFontName;
    }
  if ([interfaceFontName length] == 0)
    {
      interfaceFontName = WinUIThemeDefaultInterfaceFontName;
    }
  if ([menuFontName length] == 0)
    {
      menuFontName = interfaceFontName;
    }
  if ([monospaceFontName length] == 0)
    {
      monospaceFontName = monospaceFontNameOverride;
    }
  if ([monospaceFontName length] == 0)
    {
      monospaceFontName = WinUIThemeDefaultMonospaceFontName;
    }
  if (interfaceFontSize <= 0.0)
    {
      interfaceFontSize = [interfaceFontSizeOverride floatValue];
    }
  if (menuFontSize <= 0.0)
    {
      menuFontSize = interfaceFontSize;
    }
  if (monospaceFontSize <= 0.0)
    {
      monospaceFontSize = [monospaceFontSizeOverride floatValue];
    }
  /* A percentage, as Windows stores it. */
  if ([textScaleOverride floatValue] >= 100.0 && [textScaleOverride floatValue] <= 225.0)
    {
      textScaleFactor = [textScaleOverride floatValue] / 100.0;
    }
  /* Compact metrics: GNUstep's 12pt for the interface font, so labels
     fit layouts made at it; menus, which size themselves, keep WinUI's. */
  if (interfaceFontSize <= 0.0)
    {
      interfaceFontSize = WinUIThemeHalfPoint(WinUIThemeScaledTextSize(
        compactMetrics ? WinUIThemeCompactInterfaceFontSize : WinUIThemeDefaultInterfaceFontSize,
        textScaleFactor));
    }
  if (menuFontSize <= 0.0)
    {
      menuFontSize = compactMetrics ? WinUIThemeHalfPoint(WinUIThemeScaledTextSize(WinUIThemeDefaultInterfaceFontSize,
                                                                                   textScaleFactor))
                                    : interfaceFontSize;
    }
  if (monospaceFontSize <= 0.0)
    {
      monospaceFontSize = WinUIThemeHalfPoint(WinUIThemeScaledTextSize(WinUIThemeDefaultMonospaceFontSize,
                                                                       textScaleFactor));
    }
  /* An explicit WinUIThemeAccentColorHex wins over the system's accent,
     as the other WinUITheme* overrides do. */
  if (WinUIThemeColorFromHexString(accentHexOverride) != nil)
    {
      accentHex = accentHexOverride;
      accentColor = WinUIThemeColorFromHexString(accentHexOverride);
      accentPalette = nil;
    }
  if ([accentHex length] == 0)
    {
      accentHex = WinUIThemeDefaultAccentHex;
    }
  if (accentColor == nil)
    {
      accentColor = WinUIThemeColorFromHexString(accentHex);
    }
  if (accentColor == nil)
    {
      accentColor = WinUIThemeColorFromHexString(WinUIThemeDefaultAccentHex);
    }
  if (accentPalette == nil)
    {
      accentPalette = WinUIThemeAccentPaletteFromColor(accentColor);
    }

  if (colorSchemeOverride != nil)
    {
      NSInteger overrideValue = [colorSchemeOverride integerValue];

      if (overrideValue == WinUIThemeColorSchemePreferDark
          || overrideValue == WinUIThemeColorSchemePreferLight)
        {
          colorScheme = (WinUIThemeColorScheme)overrideValue;
        }
    }
  else if (preferDarkOverride != nil && [preferDarkOverride boolValue] == YES)
    {
      colorScheme = WinUIThemeColorSchemePreferDark;
    }
  else if (preferLightOverride != nil && [preferLightOverride boolValue] == YES)
    {
      colorScheme = WinUIThemeColorSchemePreferLight;
    }

  if (highContrastOverride != nil)
    {
      highContrast = [highContrastOverride boolValue];
    }
  if (reducedTransparencyOverride != nil)
    {
      reducedTransparency = [reducedTransparencyOverride boolValue];
    }
  if ([desktopScaleFactorOverride floatValue] > 0.0)
    {
      desktopScaleFactor = [desktopScaleFactorOverride floatValue];
    }
  if ([commandModeOverride isEqualToString: @"dark"])
    {
      colorScheme = WinUIThemeColorSchemePreferDark;
    }
  else if ([commandModeOverride isEqualToString: @"light"])
    {
      colorScheme = WinUIThemeColorSchemePreferLight;
    }
  if (commandHighContrastOverride != nil)
    {
      highContrast = [commandHighContrastOverride boolValue];
    }
  if (commandReducedTransparencyOverride != nil)
    {
      reducedTransparency = [commandReducedTransparencyOverride boolValue];
    }

  /* High contrast's colours: a contrast theme named for testing
     (WinUIThemeContrastTheme, --contrast-theme), which turns high contrast
     on unless it's turned off; else Windows' own while its high contrast is
     on; else black and white. The scheme follows the background, so
     colours blended over it lean the right way. */
  if ([commandContrastTheme length] == 0)
    {
      commandContrastTheme = contrastThemeOverride;
    }
  if ([commandContrastTheme length] > 0 && highContrastOverride == nil
      && commandHighContrastOverride == nil)
    {
      highContrast = YES;
    }
  if (highContrast)
    {
      if ([commandContrastTheme length] > 0)
        {
          contrastColors = WinUIThemeContrastColorsFromThemeFile(WinUIThemeContrastThemePath(commandContrastTheme));
          if (contrastColors == nil)
            {
              NSLog(@"WinUITheme: no contrast theme named %@", commandContrastTheme);
            }
        }
#ifdef _WIN32
      if (contrastColors == nil && systemHighContrast)
        {
          contrastColors = WinUIThemeContrastColorsFromSystem();
        }
#endif
      if (contrastColors != nil)
        {
          colorScheme = (WinUIThemeContrastLuminance([contrastColors objectForKey: @"Window"]) < 0.5)
            ? WinUIThemeColorSchemePreferDark : WinUIThemeColorSchemePreferLight;
        }
      else
        {
          contrastColors = WinUIThemeContrastColorsForScheme(colorScheme == WinUIThemeColorSchemePreferDark);
        }
    }
  if (commandScaleFactorOverride > 0.0)
    {
      desktopScaleFactor = commandScaleFactorOverride;
    }

  if ([interfaceFontNameOverride length] > 0)
    {
      interfaceFontName = interfaceFontNameOverride;
    }
  if ([monospaceFontNameOverride length] > 0)
    {
      monospaceFontName = monospaceFontNameOverride;
    }
  if ([interfaceFontSizeOverride floatValue] > 0.0)
    {
      interfaceFontSize = [interfaceFontSizeOverride floatValue];
      menuFontSize = interfaceFontSize;
    }
  if ([monospaceFontSizeOverride floatValue] > 0.0)
    {
      monospaceFontSize = [monospaceFontSizeOverride floatValue];
    }

  ASSIGNCOPY(_interfaceFontName, interfaceFontName);
  _interfaceFontSize = interfaceFontSize;
  ASSIGNCOPY(_menuFontName, menuFontName);
  _menuFontSize = menuFontSize;
  ASSIGNCOPY(_monospaceFontName, monospaceFontName);
  _monospaceFontSize = monospaceFontSize;
  ASSIGN(_accentColor, accentColor);
  ASSIGN(_accentPalette, accentPalette);
  _colorScheme = colorScheme;
  _highContrast = highContrast;
  ASSIGN(_contrastColors, contrastColors);
  _reducedTransparency = reducedTransparency;
  _dynamicScrollbars = dynamicScrollbars;
  _desktopScaleFactor = desktopScaleFactor > 0.0 ? desktopScaleFactor : 1.0;
  _textScaleFactor = textScaleFactor;
  _systemSettingsAvailable = systemSettingsAvailable;
  _compactMetrics = compactMetrics;
}

- (BOOL) compactMetrics
{
  return _compactMetrics;
}

- (NSString *) interfaceFontName
{
  return _interfaceFontName;
}

- (CGFloat) interfaceFontSize
{
  /* Compact metrics may go down to GNUstep's 12pt. */
  return MAX(_compactMetrics ? WinUIThemeCompactInterfaceFontSize : WinUIThemeMinimumResolvedInterfaceFontSize,
             _interfaceFontSize);
}

- (NSString *) monospaceFontName
{
  return _monospaceFontName;
}

- (CGFloat) monospaceFontSize
{
  return _monospaceFontSize;
}

- (NSColor *) accentColor
{
  return _accentColor;
}

- (NSColor *) accentShade: (NSInteger)level
{
  NSInteger index = 3 - MAX(-3, MIN(3, level));

  if ([_accentPalette count] < 7)
    {
      return _accentColor;
    }
  return [_accentPalette objectAtIndex: index];
}

- (WinUIThemeColorScheme) colorScheme
{
  return _colorScheme;
}

- (BOOL) prefersDarkAppearance
{
  return (_colorScheme == WinUIThemeColorSchemePreferDark);
}

- (BOOL) highContrastEnabled
{
  return _highContrast;
}

- (NSColor *) contrastColor: (NSString *)name
{
  return _highContrast ? [_contrastColors objectForKey: name] : nil;
}

- (BOOL) reducedTransparencyEnabled
{
  return _reducedTransparency;
}

- (BOOL) dynamicScrollbarsEnabled
{
  return _dynamicScrollbars;
}

- (CGFloat) desktopScaleFactor
{
  return _desktopScaleFactor;
}

- (CGFloat) textScaleFactor
{
  return _textScaleFactor;
}

- (CGFloat) scaledTextSize: (CGFloat)size
{
  return (_textScaleFactor <= 1.0) ? size
    : WinUIThemeHalfPoint(WinUIThemeScaledTextSize(size, _textScaleFactor));
}

- (CGFloat) unscaledTextSize: (CGFloat)size
{
  CGFloat low = size / MAX(1.0, _textScaleFactor);
  CGFloat high = size;
  int step;

  if (_textScaleFactor <= 1.0)
    {
      return size;
    }
  /* The curve only rises, at any size text has. */
  for (step = 0; step < 20; step++)
    {
      CGFloat middle = (low + high) / 2.0;

      if (WinUIThemeScaledTextSize(middle, _textScaleFactor) < size)
        {
          low = middle;
        }
      else
        {
          high = middle;
        }
    }
  return MAX(1.0, WinUIThemeHalfPoint(high));
}

- (BOOL) systemSettingsAvailable
{
  return _systemSettingsAvailable;
}

- (NSFont *) interfaceFont
{
  return WinUIThemeResolveFont(_interfaceFontName,
                               [self interfaceFontSize],
                               [NSArray arrayWithObjects: @"Segoe UI Variable", @"SegoeUI", @"Segoe UI", @"Arial", nil],
                               NO);
}

- (NSFont *) menuFont
{
  return WinUIThemeResolveFont(_menuFontName,
                               MAX(WinUIThemeMinimumResolvedMenuFontSize, _menuFontSize),
                               [NSArray arrayWithObjects: @"Segoe UI Variable", @"SegoeUI", @"Segoe UI", @"Arial", nil],
                               NO);
}

- (NSFont *) menuBarFont
{
  return WinUIThemeResolveFont(_menuFontName,
                               MAX(WinUIThemeMinimumResolvedMenuFontSize, _menuFontSize),
                               [NSArray arrayWithObjects: @"Segoe UI Variable", @"SegoeUI", @"Segoe UI", @"Arial", nil],
                               NO);
}

- (NSFont *) semiboldInterfaceFontOfSize: (CGFloat)size
{
  return WinUIThemeSemiboldFont([self interfaceFont], size);
}

- (NSFont *) fixedPitchFont
{
  return WinUIThemeResolveFont(_monospaceFontName,
                               _monospaceFontSize,
                               [NSArray arrayWithObjects: @"Cascadia Mono", @"Consolas", @"Courier New", nil],
                               YES);
}

@end

