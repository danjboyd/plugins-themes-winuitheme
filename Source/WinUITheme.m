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

#import "WinUITheme.h"

#import "Settings/WinUIThemeSettings.h"
#import "Settings/WinUIThemeMetrics.h"
#import "Rendering/WinUIThemePalette.h"
#import "Rendering/WinUIThemeDrawing.h"
#import "Rendering/WinUIThemeNibWindows.h"
#import "Rendering/WinUIThemeFluentIcons.h"
#import "Native/WinUIThemeShellDialogs.h"
#import "Native/WinUIThemeWindowIntegration.h"
#import "Native/WinUIThemeToolbarInMenuBar.h"
#import "Native/WinUIThemeCaption.h"
#import "GSWindowTabbing.h"

#import <AppKit/AppKit.h>
#import <GNUstepGUI/GSDisplayServer.h>

static NSString *WinUIThemeRuntimeDefaultsDomain = @"WinUIThemeRuntimeDomain";

@interface WinUITheme ()
- (void) applyRuntimeDefaults;
- (void) removeRuntimeDefaults;
- (void) refreshRuntimeDefaultsIfNeeded;
- (NSDictionary *) runtimeDefaultsDictionary;
- (BOOL) shouldUseWindowIntegration;
- (void) windowNeedsMainMenu: (NSNotification *)notification;
- (void) applicationDidFinishLaunching: (NSNotification *)notification;
- (void) defaultsDidChange: (NSNotification *)notification;
- (void) observeLiveSettingKeys: (BOOL)observe;
- (void) addFont: (NSFont *)font
          forKey: (NSString *)key
     toDictionary: (NSMutableDictionary *)dictionary;
@end

/* The WinUITheme instance last activated. Its overrides' originals are the
   ones it recorded, even after another theme has become the current one:
   GSTheme records a theme's originals when it's created, so a theme created
   while WinUITheme was active takes WinUITheme's override as its original,
   and calls it while WinUITheme isn't current. Asking the current theme
   then gave back the same override, which called itself until the stack
   overflowed (QuirkProbe theme-round-trip, 0xC00000FD on gui 0.33). */
static GSTheme *WinUIThemeOwnTheme = nil;

IMP
WinUIThemeOriginalMethod(SEL selector, id receiver, Class baseClass)
{
  static NSMapTable *prototypes = nil;
  GSTheme *theme = [GSTheme theme];
  IMP imp;
  id prototype;

  if ([theme isKindOfClass: [WinUITheme class]] == NO && WinUIThemeOwnTheme != nil)
    {
      theme = WinUIThemeOwnTheme;
    }
  imp = [theme overriddenMethod: selector for: receiver];

  if (imp != NULL || baseClass == Nil)
    {
      return imp;
    }
  /* An instance of exactly `baseClass`, used only as a lookup key: it is never
     initialised, messaged, or freed. */
  if (prototypes == nil)
    {
      prototypes = [[NSMapTable alloc]
        initWithKeyOptions: NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
              valueOptions: NSPointerFunctionsOpaqueMemory | NSPointerFunctionsOpaquePersonality
                  capacity: 16];
    }
  prototype = (id)NSMapGet(prototypes, (void *)baseClass);
  if (prototype == nil)
    {
      prototype = class_createInstance(baseClass, 0);
      NSMapInsert(prototypes, (void *)baseClass, (void *)prototype);
    }
  return [theme overriddenMethod: selector for: prototype];
}

/* NSParagraphStyle's class version went to 4 when libs-gui renumbered
   NSTextAlignment. */
static BOOL
WinUIThemeUsesAppKitAlignments(void)
{
  static int appKit = -1;

  if (appKit < 0)
    {
      appKit = [NSParagraphStyle version] >= 4 ? 1 : 0;
    }
  return appKit == 1;
}

NSTextAlignment
WinUIThemeCenterTextAlignment(void)
{
  return WinUIThemeUsesAppKitAlignments() ? 1 : 2;
}

NSTextAlignment
WinUIThemeRightTextAlignment(void)
{
  return WinUIThemeUsesAppKitAlignments() ? 2 : 1;
}

@implementation WinUITheme

+ (NSString *) themeName
{
  return @"WinUI";
}

- (id) initWithBundle: (NSBundle *)bundle
{
  /* Window tabs (#72): Apple's NSWindow tabbing API (the shared code in
     Source/WindowTabbing, drawn by WinUIThemeWindowTabs.m), where NSWindow
     lacks it. Before GSTheme's -initWithBundle: records the methods the
     theme overrides, so that an override of -sendEvent:, -close or the
     others calls the tabbing code's hook as its original; GSTheme loads
     the user's theme as NSApplication is made, so the API is there before
     an app sets up its first window (ObjcMarkdown checks for it then).
     On unless WinUIThemeWindowTabs is NO (since 0.1.0-alpha7; checked
     with ObjcMarkdown). Later calls do nothing. */
  {
    id tabs = [[NSUserDefaults standardUserDefaults] objectForKey: @"WinUIThemeWindowTabs"];

    if (tabs == nil || [tabs respondsToSelector: @selector(boolValue)] == NO || [tabs boolValue])
      {
        GSWindowTabbingInstall();
      }
  }
  /* Compact metrics for windows loaded from nibs (#182). */
  WinUIThemeNibWindowsInstall();
  self = [super initWithBundle: bundle];
  if (self != nil)
    {
      _settings = [WinUIThemeSettings new];
      _metrics = [WinUIThemeMetrics new];
      _runtimeDefaultsApplied = NO;
      [self reloadConfiguration];
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_settings);
  RELEASE(_metrics);
  RELEASE(_palette);
  [super dealloc];
}

- (void) reloadConfiguration
{
  [_settings reload];
  [_metrics reloadFromSettings: _settings];
  DESTROY(_palette);
  [self refreshRuntimeDefaultsIfNeeded];
  if ([self shouldUseWindowIntegration])
    {
      WinUIThemeWindowIntegrationReloadTheme(self);
    }
  else
    {
      WinUIThemeWindowIntegrationDeactivate();
    }
}

- (void) systemSettingsDidChange
{
  id textSizes = WinUIThemeTextScaleSnapshotTake(self);

  [self reloadConfiguration];
  if ([GSTheme theme] == self)
    {
      /* NSColor keeps the palette it had at activation; this notification
         has it take the new one and recache every system colour. Window
         decorations, browsers and the interface style refresh too. */
      [[NSNotificationCenter defaultCenter]
        postNotificationName: GSThemeDidActivateNotification
                      object: self
                    userInfo: nil];
      if ([self shouldUseWindowIntegration])
        {
          WinUIThemeWindowIntegrationReloadTheme(self);
        }
      /* AppKit's signal that system colours changed (a light/dark flip, the
         accent, contrast): views that cached a colour, such as Trellis's
         labels (beb8866), re-apply theirs. */
      [[NSNotificationCenter defaultCenter]
        postNotificationName: NSSystemColorsDidChangeNotification
                      object: nil
                    userInfo: nil];
      /* Open windows take a new text size too, not only controls made
         afterwards (#105). */
      WinUIThemeTextScaleApply(self, textSizes);
    }
}

- (WinUIThemeSettings *) settings
{
  return _settings;
}

- (WinUIThemeMetrics *) metrics
{
  return _metrics;
}

- (void) activate
{
  ASSIGN(WinUIThemeOwnTheme, self);
  [self reloadConfiguration];
  [self applyRuntimeDefaults];
  _runtimeDefaultsApplied = YES;
  [super activate];
  WinUIThemeFluentIconsActivate([self bundle]);
  /* Activated again while active (libs-back on WM_THEMECHANGED): one of
     each observer, not two. */
  [[NSNotificationCenter defaultCenter] removeObserver: self name: NSWindowDidBecomeKeyNotification object: nil];
  [[NSNotificationCenter defaultCenter] removeObserver: self name: NSWindowDidBecomeMainNotification object: nil];
  [[NSNotificationCenter defaultCenter] removeObserver: self name: NSApplicationDidFinishLaunchingNotification object: nil];
  [[NSNotificationCenter defaultCenter] removeObserver: self name: NSUserDefaultsDidChangeNotification object: nil];
  [[NSNotificationCenter defaultCenter] addObserver: self
                                           selector: @selector(windowNeedsMainMenu:)
                                               name: NSWindowDidBecomeKeyNotification
                                             object: nil];
  [[NSNotificationCenter defaultCenter] addObserver: self
                                           selector: @selector(windowNeedsMainMenu:)
                                               name: NSWindowDidBecomeMainNotification
                                             object: nil];
  [[NSNotificationCenter defaultCenter] addObserver: self
                                           selector: @selector(applicationDidFinishLaunching:)
                                               name: NSApplicationDidFinishLaunchingNotification
                                             object: nil];
  [[NSNotificationCenter defaultCenter] addObserver: self
                                           selector: @selector(defaultsDidChange:)
                                               name: NSUserDefaultsDidChangeNotification
                                             object: nil];
  [self observeLiveSettingKeys: YES];
  WinUIThemeOverlayScrollersSettingChanged();
  WinUIThemeToolbarInMenuBarSetActive(YES);
  if ([self shouldUseWindowIntegration])
    {
      WinUIThemeWindowIntegrationActivate(self);
    }
  else
    {
      WinUIThemeWindowIntegrationDeactivate();
    }
}

- (void) deactivate
{
  NSNotificationCenter *center = [NSNotificationCenter defaultCenter];

  [center removeObserver: self name: NSWindowDidBecomeKeyNotification object: nil];
  [center removeObserver: self name: NSWindowDidBecomeMainNotification object: nil];
  [center removeObserver: self name: NSApplicationDidFinishLaunchingNotification object: nil];
  [center removeObserver: self name: NSUserDefaultsDidChangeNotification object: nil];
  [self observeLiveSettingKeys: NO];
  WinUIThemeToolbarInMenuBarSetActive(NO);
  WinUIThemeWindowIntegrationDeactivate();
  WinUIThemeFluentIconsDeactivate();
  [self removeRuntimeDefaults];
  _runtimeDefaultsApplied = NO;
  [super deactivate];
}

/* Settings that apply to open windows, changed by the app or the user
   (NSUserDefaults notices a `defaults write` when it synchronises): the
   toolbar in the menu bar's row (#91), and overlay scroll bars. */
- (void) defaultsDidChange: (NSNotification *)notification
{
  /* Defaults may change on any thread; windows only on the main one. */
  if ([NSThread isMainThread] == NO)
    {
      [self performSelectorOnMainThread: @selector(defaultsDidChange:)
                             withObject: nil
                          waitUntilDone: NO];
      return;
    }
  WinUIThemeToolbarInMenuBarSettingChanged();
  WinUIThemeOverlayScrollersSettingChanged();
}

/* The keys of the settings above. Since gnustep-base 1.32 the app's own
   -setObject:forKey: posts NSUserDefaultsDidChangeNotification only at
   the next -synchronize (libs-base 936bdfd), so a change the app makes
   in its own process reached open windows late, or never. A key-value
   observer of each key hears of it at once, as on macOS. */
static NSString *const WinUIThemeLiveSettingKeys[] = {
  @"WinUIThemeOverlayScrollbars",
  @"GSThemeToolbarInMenuBar",
  @"WinUIThemeMenuStyle",
};
static char WinUIThemeLiveSettingContext;
static BOOL WinUIThemeObservingLiveSettings = NO;

- (void) observeLiveSettingKeys: (BOOL)observe
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSUInteger i;

  if (observe == WinUIThemeObservingLiveSettings || defaults == nil)
    {
      return;
    }
  for (i = 0; i < sizeof(WinUIThemeLiveSettingKeys) / sizeof(WinUIThemeLiveSettingKeys[0]); i++)
    {
      if (observe)
        {
          [defaults addObserver: self
                     forKeyPath: WinUIThemeLiveSettingKeys[i]
                        options: 0
                        context: &WinUIThemeLiveSettingContext];
        }
      else
        {
          [defaults removeObserver: self
                        forKeyPath: WinUIThemeLiveSettingKeys[i]
                           context: &WinUIThemeLiveSettingContext];
        }
    }
  WinUIThemeObservingLiveSettings = observe;
}

- (void) observeValueForKeyPath: (NSString *)keyPath
                       ofObject: (id)object
                         change: (NSDictionary *)change
                        context: (void *)context
{
  if (context != &WinUIThemeLiveSettingContext)
    {
      [super observeValueForKeyPath: keyPath ofObject: object change: change context: context];
      return;
    }
  [self defaultsDidChange: nil];
}

/* Once the app's own launch code has run (it may build its menus then). */
- (void) applicationDidFinishLaunching: (NSNotification *)notification
{
  [self performSelector: @selector(tidyMainMenu) withObject: nil afterDelay: 0.0];
}

/* With NSWindows95InterfaceStyle, GNUstep puts the main menu only into the
   windows that exist when the menu is first updated (-[NSMenu update] calls
   -updateAllWindowsWithMenu: once), so a window created after launch has no
   menu bar. Attach it when such a window becomes key or main. Windows given a
   menu of their own, and windows that can't become main (panels, menus), are
   left alone. */
/* No menu bar row while the "..." sits in the title bar (#134); the
   row is CommandBar's 40pt while it holds the toolbar (#91). */
- (float) menuHeightForWindow: (NSWindow *)window
{
  float height;

  if (WinUIThemeMenuBarInTitleBar(window))
    {
      return 0.0;
    }
  height = [super menuHeightForWindow: window];
  if (WinUIThemeWindowHoldsToolbarInMenuBar(window))
    {
      height += WinUIThemeToolbarInMenuBarExtraHeight(height);
    }
  return height;
}

- (void) windowNeedsMainMenu: (NSNotification *)notification
{
  NSWindow *window = [notification object];
  NSMenu *mainMenu = [NSApp mainMenu];

  [self tidyMainMenu];

  if ([window isKindOfClass: [NSWindow class]] == NO)
    {
      return;
    }
  if (mainMenu == nil
      || NSInterfaceStyleForKey(@"NSMenuInterfaceStyle", nil) != NSWindows95InterfaceStyle)
    {
      WinUIThemeWindowTabsWindowBecameKey(window);
      return;
    }
  if ([window canBecomeMainWindow] == NO || [window menu] != nil)
    {
      WinUIThemeWindowTabsWindowBecameKey(window);
      return;
    }
  [self updateMenu: mainMenu forWindow: window];
  WinUIThemeWindowTabsWindowBecameKey(window);
}

- (NSColorList *) colors
{
  if (_palette == nil)
    {
      _palette = RETAIN([WinUIThemePalette colorListForSettings: _settings]);
    }
  return _palette;
}

- (NSColor *) colorNamed: (NSString *)aName
                   state: (GSThemeControlState)elementState
{
  NSColor *color = [super colorNamed: aName state: elementState];

  if (color == nil && [aName length] > 0)
    {
      color = [[self colors] colorWithKey: aName];
    }

  return color;
}

- (BOOL) menuShouldShowIcon
{
  return NO;
}

- (CGFloat) menuBarHeight
{
  return [_metrics menuBarHeight];
}

- (CGFloat) menuItemHeight
{
  return [_metrics menuItemHeight];
}

- (CGFloat) menuSeparatorHeight
{
  return [_metrics menuSeparatorHeight];
}

- (float) defaultScrollerWidth
{
  return [_metrics scrollerWidth];
}

- (CGFloat) tabHeightForType: (NSTabViewType)type
{
  CGFloat height = [super tabHeightForType: type];

  switch (type)
    {
      case NSTopTabsBezelBorder:
      case NSBottomTabsBezelBorder:
      case NSLeftTabsBezelBorder:
      case NSRightTabsBezelBorder:
        height = MAX(height, [_metrics minimumTabHeight]);
        break;

      default:
        break;
    }

  return height;
}

- (Class) openPanelClass
{
  return [WinUIThemeOpenPanel class];
}

- (Class) savePanelClass
{
  return [WinUIThemeSavePanel class];
}

- (Class) printPanelClass
{
  return [WinUIThemePrintPanel class];
}

- (Class) pageLayoutClass
{
  return [WinUIThemePageLayout class];
}

- (id<GSWindowDecorator>) windowDecorator
{
  if ([GSCurrentServer() handlesWindowDecorations])
    {
      return (id<GSWindowDecorator>)[WinUIThemeBackendWindowDecorationView class];
    }

  return (id<GSWindowDecorator>)[WinUIThemeStandardWindowDecorationView class];
}

- (void) addFont: (NSFont *)font
          forKey: (NSString *)key
     toDictionary: (NSMutableDictionary *)dictionary
{
  if (font == nil || key == nil || dictionary == nil)
    {
      return;
    }

  [dictionary setObject: [font fontName] forKey: key];
  [dictionary setObject: [NSNumber numberWithFloat: [font pointSize]]
                 forKey: [NSString stringWithFormat: @"%@Size", key]];
}

- (NSDictionary *) runtimeDefaultsDictionary
{
  NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
  NSFont *interfaceFont = [_settings interfaceFont];
  NSFont *menuFont = [_settings menuFont];
  NSFont *menuBarFont = [_settings menuBarFont];
  NSFont *fixedPitchFont = [_settings fixedPitchFont];
  CGFloat baseFontSize = [_settings interfaceFontSize];

  [self addFont: interfaceFont forKey: @"NSFont" toDictionary: dictionary];
  [self addFont: interfaceFont forKey: @"NSUserFont" toDictionary: dictionary];
  [self addFont: interfaceFont forKey: @"NSControlContentFont" toDictionary: dictionary];
  [self addFont: interfaceFont forKey: @"NSLabelFont" toDictionary: dictionary];
  [self addFont: interfaceFont forKey: @"NSMessageFont" toDictionary: dictionary];
  /* WinUI's ToolTip uses Caption, 12px at the text size (#22). */
  [self addFont: [NSFont fontWithName: [interfaceFont fontName]
                                 size: [_settings scaledTextSize: 12.0]]
         forKey: @"NSToolTipsFont"
   toDictionary: dictionary];
  /* Bold is WinUI's Semibold (#44): left unset, gui's bold system font
     wasn't Segoe at all. */
  [self addFont: [_settings semiboldInterfaceFontOfSize: [interfaceFont pointSize]]
         forKey: @"NSBoldFont"
   toDictionary: dictionary];
  [self addFont: menuFont forKey: @"NSMenuFont" toDictionary: dictionary];
  [self addFont: menuBarFont forKey: @"NSMenuBarFont" toDictionary: dictionary];
  [self addFont: fixedPitchFont forKey: @"NSUserFixedPitchFont" toDictionary: dictionary];

  [dictionary setObject: [NSNumber numberWithFloat: baseFontSize]
                 forKey: @"NSFontSize"];
  /* WinUI's Caption, 12px, and a size below it. */
  [dictionary setObject: [NSNumber numberWithFloat: MAX(9.0, baseFontSize - 2.0)]
                 forKey: @"NSSmallFontSize"];
  [dictionary setObject: [NSNumber numberWithFloat: MAX(8.0, baseFontSize - 3.0)]
                 forKey: @"NSMiniFontSize"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics menuBarHeight]]
                 forKey: @"GSMenuBarHeight"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics menuItemHeight]]
                 forKey: @"GSMenuItemHeight"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics menuSeparatorHeight]]
                 forKey: @"GSMenuSeparatorHeight"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics scrollerWidth]]
                 forKey: @"GSScrollerDefaultWidth"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics minimumTabHeight]]
                 forKey: @"GSMinimumTabHeight"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics maximumTabHeight]]
                 forKey: @"GSMaximumTabHeightPrivate"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics controlHeight]]
                 forKey: @"GSControlHeight"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics textFieldHeight]]
                 forKey: @"GSTextFieldHeightPrivate"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics popupControlHeight]]
                 forKey: @"GSPopupControlHeightPrivate"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics tableRowHeight]]
                 forKey: @"GSTableRowHeightPrivate"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics controlCornerRadius]]
                 forKey: @"GSControlCornerRadiusPrivate"];
  [dictionary setObject: [NSNumber numberWithFloat: [_metrics windowCornerRadius]]
                 forKey: @"GSWindowCornerRadiusPrivate"];

  return dictionary;
}

- (BOOL) shouldUseWindowIntegration
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  id disabledValue = [defaults objectForKey: @"WinUIThemeDisableWindowIntegration"];

  return (disabledValue == nil || [disabledValue boolValue] == NO);
}

- (void) applyRuntimeDefaults
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableArray *searchList = [[defaults searchList] mutableCopy];
  NSUInteger index = NSNotFound;

  /* Setting a volatile domain that's already there raises. It is there
     when the active theme is activated again: libs-back's win32 backend
     does that on every WM_THEMECHANGED, as Windows sends when its contrast
     theme is switched. */
  if ([defaults volatileDomainForName: WinUIThemeRuntimeDefaultsDomain] != nil)
    {
      [defaults removeVolatileDomainForName: WinUIThemeRuntimeDefaultsDomain];
    }
  [defaults setVolatileDomain: [self runtimeDefaultsDictionary]
                      forName: WinUIThemeRuntimeDefaultsDomain];

  if ([searchList containsObject: WinUIThemeRuntimeDefaultsDomain] == NO)
    {
      index = [searchList indexOfObject: @"GSThemeDomain"];
      if (index == NSNotFound)
        {
          index = [searchList indexOfObject: GSConfigDomain];
        }
      if (index == NSNotFound)
        {
          index = [searchList indexOfObject: NSRegistrationDomain];
        }
      if (index == NSNotFound)
        {
          index = [searchList count];
        }

      [searchList insertObject: WinUIThemeRuntimeDefaultsDomain atIndex: index];
      [defaults setSearchList: searchList];
    }

  [defaults synchronize];
  [[NSNotificationCenter defaultCenter]
    postNotificationName: NSUserDefaultsDidChangeNotification
                  object: defaults];
  RELEASE(searchList);
}

- (void) removeRuntimeDefaults
{
  NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
  NSMutableArray *searchList = [[defaults searchList] mutableCopy];

  [searchList removeObject: WinUIThemeRuntimeDefaultsDomain];
  [defaults setSearchList: searchList];
  [defaults removeVolatileDomainForName: WinUIThemeRuntimeDefaultsDomain];
  [defaults synchronize];
  [[NSNotificationCenter defaultCenter]
    postNotificationName: NSUserDefaultsDidChangeNotification
                  object: defaults];

  RELEASE(searchList);
}

- (void) refreshRuntimeDefaultsIfNeeded
{
  if (_runtimeDefaultsApplied == NO)
    {
      return;
    }

  [self removeRuntimeDefaults];
  [self applyRuntimeDefaults];
}

@end
