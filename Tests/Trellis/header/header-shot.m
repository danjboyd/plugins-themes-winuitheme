/* header-shot - a <window-header> in a real window, under WinUITheme.

   trellis-render draws a document's content view, and a header lives in
   the window's toolbar, so it never shows there. This opens the window,
   checks that the theme drew the two kinds of view switcher and the title
   row as it should, and saves the window.

     header-shot FILE.trellis APP-PACK.trellis light|dark|contrast OUT.png

   GNUstep writes to its user's registry on every launch, so this runs only
   where TRELLIS_TEST_USER names the user, as trellis-render does (CI).

   Copyright (C) 2026 Daniel Boyd
   Licensed under the GNU LGPL, version 2.1 or later; see COPYING.LIB. */

#import <AppKit/AppKit.h>
#import "TRLoader.h"
#import "TRRoles.h"
#import "TRWindowHeader.h"

@interface NSObject (HeaderShotThemeStyle)
- (NSString *) GSThemeStyle;
@end

static int failures = 0;

static void
Check(BOOL ok, NSString *what)
{
  printf("%s: %s\n", ok ? "pass" : "FAIL", [what UTF8String]);
  if (ok == NO)
    {
      failures++;
    }
}

static NSView *
FindView(NSView *view, Class viewClass, NSString *label)
{
  if ([view isKindOfClass: viewClass]
      && (label == nil || [[(NSSegmentedControl *)view labelForSegment: 0] isEqualToString: label]))
    {
      return view;
    }
  for (NSView *child in [view subviews])
    {
      NSView *found = FindView(child, viewClass, label);

      if (found != nil)
        {
          return found;
        }
    }
  return nil;
}

static NSRect
InWindow(NSView *view)
{
  return [view convertRect: [view bounds] toView: nil];
}

/* The toolbar and caption are transparent, for Windows' own backdrop (Mica)
   to show through, and a bitmap has none: puts the window's colour, which
   stands in for it, behind every pixel. */
static void
FillBehind(NSBitmapImageRep *rep, NSColor *color)
{
  NSInteger x, y, i;
  CGFloat back[3];

  color = [color colorUsingColorSpaceName: NSCalibratedRGBColorSpace];
  if (color == nil || [rep hasAlpha] == NO || [rep samplesPerPixel] != 4 || [rep bitsPerSample] != 8)
    {
      return;
    }
  [color getRed: &back[0] green: &back[1] blue: &back[2] alpha: NULL];
  for (y = 0; y < [rep pixelsHigh]; y++)
    for (x = 0; x < [rep pixelsWide]; x++)
      {
        NSUInteger p[4];
        BOOL straight = ([rep bitmapFormat] & NSAlphaNonpremultipliedBitmapFormat) != 0;

        [rep getPixel: p atX: x y: y];
        for (i = 0; i < 3; i++)
          {
            CGFloat own = straight ? p[i] * p[3] / 255.0 : p[i];

            p[i] = MIN(255, (NSUInteger)(own + back[i] * (255 - p[3]) + 0.5));
          }
        p[3] = 255;
        [rep setPixel: p atX: x y: y];
      }
}

int
main(int argc, const char **argv)
{
  @autoreleasepool
    {
      NSString *user = [[[NSProcessInfo processInfo] environment] objectForKey: @"TRELLIS_TEST_USER"];
      NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
      NSMutableDictionary *arguments = nil;
      NSError *error = nil;

      if (argc != 5)
        {
          fprintf(stderr, "usage: header-shot FILE.trellis APP-PACK.trellis light|dark|contrast OUT.png\n");
          return 2;
        }
      if ([user length] == 0 || [user caseInsensitiveCompare: NSUserName()] != NSOrderedSame)
        {
          fprintf(stderr, "header-shot: runs only as the test user TRELLIS_TEST_USER names\n");
          return 3;
        }

      NSString *mode = [NSString stringWithUTF8String: argv[3]];

      arguments = [[defaults volatileDomainForName: NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary dictionary];
      [arguments setObject: @"WinUITheme" forKey: @"GSTheme"];
      [arguments setObject: [mode isEqualToString: @"dark"] ? @"2" : @"1" forKey: @"WinUIThemeColorScheme"];
      if ([mode isEqualToString: @"contrast"])
        {
          [arguments setObject: @"YES" forKey: @"WinUIThemeHighContrast"];
        }
      [defaults removeVolatileDomainForName: NSArgumentDomain];
      [defaults setVolatileDomain: arguments forName: NSArgumentDomain];
      [NSApplication sharedApplication];

      TRRolePack *pack = [TRRolePack packWithComponentsFile: [NSString stringWithUTF8String: argv[2]] error: &error];

      if (pack == nil)
        {
          fprintf(stderr, "header-shot: the app's pack doesn't load: %s\n", [[error localizedDescription] UTF8String]);
          return 3;
        }
      [TRRolePack registerPack: pack forTheme: [TRRolePack activeThemeName]];
      Check([[TRRolePack activeThemeName] isEqualToString: @"WinUITheme"],
            [NSString stringWithFormat: @"the active theme is %@", [TRRolePack activeThemeName]]);
      Check([TRRolePack packLoadError] == nil,
            [NSString stringWithFormat: @"the theme's pack loads (%@)", [TRRolePack packLoadError] ?: @"no error"]);

      TRBoxView *box = [TRLoader loadFile: [NSString stringWithUTF8String: argv[1]] owner: nil error: &error];

      if (box == nil)
        {
          fprintf(stderr, "header-shot: %s\n", [[error localizedDescription] UTF8String]);
          return 3;
        }

      NSWindow *window = [[NSWindow alloc] initWithContentRect: NSMakeRect(40, 200, 980, 220)
                                                     styleMask: (NSTitledWindowMask | NSClosableWindowMask
                                                                 | NSMiniaturizableWindowMask
                                                                 | NSResizableWindowMask)
                                                       backing: NSBackingStoreBuffered
                                                         defer: NO];

      [window setReleasedWhenClosed: NO];
      [window setTitle: @"Example"];
      [window setContentView: box];
      [window orderFront: nil];
      [window display];
      [[NSRunLoop currentRunLoop] runUntilDate: [NSDate dateWithTimeIntervalSinceNow: 1.0]];
      [window display];

      NSView *frameView = [[window contentView] superview];
      NSSegmentedControl *scope = (NSSegmentedControl *)FindView(frameView, [NSSegmentedControl class], @"Mine");
      NSSegmentedControl *look = (NSSegmentedControl *)FindView(frameView, [NSSegmentedControl class], @"Table");
      NSView *title = [TRLoader viewWithIdentifier: @"tr-header-title" inView: box];

      Check(scope != nil && [[scope GSThemeStyle] isEqualToString: @"selector-bar"],
            [NSString stringWithFormat: @"Mine | Everyone is a SelectorBar (%@, %@)", [scope GSThemeStyle],
                                        NSStringFromRect([scope frame])]);
      Check(look != nil && [look GSThemeStyle] == nil,
            [NSString stringWithFormat: @"Table | List is a Segmented control (%@, %@)", [look GSThemeStyle],
                                        NSStringFromRect([look frame])]);
      Check([title window] == window && [[(NSTextField *)title stringValue] isEqualToString: @"All projects"],
            [NSString stringWithFormat: @"the page title is in the row (%@)", NSStringFromRect(InWindow(title))]);
      Check([[window title] isEqualToString: @"Example"],
            [NSString stringWithFormat: @"the window keeps the app's title (%@)", [window title]]);
      Check(title != nil && scope != nil && NSMaxX(InWindow(title)) <= NSMinX(InWindow(scope))
              && NSMaxX(InWindow(scope)) <= NSMinX(InWindow(look)),
            [NSString stringWithFormat: @"title, then Mine | Everyone, then Table | List (%@ %@ %@)",
                                        NSStringFromRect(InWindow(title)), NSStringFromRect(InWindow(scope)),
                                        NSStringFromRect(InWindow(look))]);

      NSBitmapImageRep *rep = [frameView bitmapImageRepForCachingDisplayInRect: [frameView bounds]];

      [frameView cacheDisplayInRect: [frameView bounds] toBitmapImageRep: rep];
      FillBehind(rep, [NSColor windowBackgroundColor]);
      Check([[rep representationUsingType: NSPNGFileType properties: [NSDictionary dictionary]]
              writeToFile: [NSString stringWithUTF8String: argv[4]] atomically: YES],
            [NSString stringWithFormat: @"saved %s", argv[4]]);
      [window orderOut: nil];
    }
  return failures > 0 ? 1 : 0;
}
