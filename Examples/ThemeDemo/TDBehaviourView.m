#import "TDBehaviourView.h"

@interface NSWindow (TDMenuWindow)
- (NSMenu *) _menu;
@end

@implementation TDBehaviourView

- (NSButton *) buttonNamed: (NSString *)title frame: (NSRect)frame type: (NSButtonType)type action: (SEL)action
{
  NSButton *button = [[[NSButton alloc] initWithFrame: frame] autorelease];

  [button setTitle: title];
  [button setButtonType: type];
  [button setBezelStyle: NSRoundedBezelStyle];
  [button setTarget: self];
  [button setAction: action];
  [self addSubview: button];
  return button;
}

- (id) initWithFrame: (NSRect)frame
{
  if ((self = [super initWithFrame: frame]) != nil)
    {
      NSArray *arguments = [[NSProcessInfo processInfo] arguments];
      NSUInteger at = [arguments indexOfObject: @"--behaviour-dir"];
      NSArray *order = [NSArray arrayWithObjects: @"button", @"check", @"radio1", @"radio2", @"radio3",
                                @"switch", @"slider", @"combo", @"text", @"menu", @"dialog", nil];
      NSMutableDictionary *controls = [NSMutableDictionary dictionary];
      NSSwitch *toggle = [[[NSSwitch alloc] initWithFrame: NSMakeRect(424.0, 24.0, 44.0, 32.0)] autorelease];
      NSSlider *slider = [[[NSSlider alloc] initWithFrame: NSMakeRect(520.0, 24.0, 160.0, 32.0)] autorelease];
      NSPopUpButton *combo = [[[NSPopUpButton alloc] initWithFrame: NSMakeRect(520.0, 88.0, 160.0, 32.0)
                                                          pullsDown: NO] autorelease];
      NSTextField *text = [[[NSTextField alloc] initWithFrame: NSMakeRect(16.0, 88.0, 200.0, 32.0)] autorelease];
      NSUInteger index;

      [controls setObject: [self buttonNamed: @"Button" frame: NSMakeRect(16.0, 24.0, 120.0, 32.0)
                                        type: NSMomentaryPushInButton action: @selector(clicked:)] forKey: @"button"];
      [controls setObject: [self buttonNamed: @"Check" frame: NSMakeRect(152.0, 24.0, 120.0, 32.0)
                                        type: NSSwitchButton action: NULL] forKey: @"check"];
      for (index = 0; index < 3; index++)
        {
          [controls setObject: [self buttonNamed: @"Radio" frame: NSMakeRect(288.0, 24.0 + 40.0 * index, 120.0, 32.0)
                                            type: NSRadioButton action: @selector(pickedRadio:)]
                       forKey: [NSString stringWithFormat: @"radio%lu", (unsigned long)(index + 1)]];
        }
      [self addSubview: toggle];
      [controls setObject: toggle forKey: @"switch"];
      [slider setMinValue: 0.0];
      [slider setMaxValue: 100.0];
      [self addSubview: slider];
      [controls setObject: slider forKey: @"slider"];
      [combo addItemsWithTitles: [NSArray arrayWithObjects: @"One", @"Two", @"Three", nil]];
      [self addSubview: combo];
      [controls setObject: combo forKey: @"combo"];
      [self addSubview: text];
      [controls setObject: text forKey: @"text"];
      [controls setObject: [self buttonNamed: @"Menu" frame: NSMakeRect(16.0, 152.0, 120.0, 32.0)
                                        type: NSMomentaryPushInButton action: NULL] forKey: @"menu"];
      [controls setObject: [self buttonNamed: @"Dialog" frame: NSMakeRect(152.0, 152.0, 120.0, 32.0)
                                        type: NSMomentaryPushInButton action: @selector(openDialog:)] forKey: @"dialog"];
      _contextMenu = [[NSMenu alloc] initWithTitle: @"Context"];
      [_contextMenu addItemWithTitle: @"First" action: @selector(picked:) keyEquivalent: @""];
      [_contextMenu addItemWithTitle: @"Second" action: @selector(picked:) keyEquivalent: @""];
      [_contextMenu addItemWithTitle: @"Third" action: @selector(picked:) keyEquivalent: @""];
      for (index = 0; index < 3; index++)
        {
          [[_contextMenu itemAtIndex: index] setTarget: self];
        }
      [[controls objectForKey: @"menu"] setMenu: _contextMenu];
      /* Tab goes the way the reference app's does: as they were added. */
      for (index = 0; index < [order count]; index++)
        {
          [[controls objectForKey: [order objectAtIndex: index]] setNextKeyView:
            [controls objectForKey: [order objectAtIndex: (index + 1) % [order count]]]];
        }
      ASSIGN(_controls, controls);
      ASSIGN(_sequence, @"0");
      ASSIGN(_dialogResult, @"none");
      ASSIGN(_menuPicked, @"none");
      if (at != NSNotFound && at + 1 < [arguments count])
        {
          NSRunLoop *loop = [NSRunLoop currentRunLoop];

          ASSIGN(_directory, [arguments objectAtIndex: at + 1]);
          _timer = [NSTimer timerWithTimeInterval: 0.03 target: self selector: @selector(tick:)
                                         userInfo: nil repeats: YES];
          [loop addTimer: _timer forMode: NSDefaultRunLoopMode];
          [loop addTimer: _timer forMode: NSEventTrackingRunLoopMode];
          [loop addTimer: _timer forMode: NSModalPanelRunLoopMode];
        }
    }
  return self;
}

- (void) dealloc
{
  RELEASE(_directory);
  RELEASE(_sequence);
  RELEASE(_last);
  RELEASE(_controls);
  RELEASE(_contextMenu);
  RELEASE(_dialogResult);
  RELEASE(_menuPicked);
  [super dealloc];
}

- (BOOL) isFlipped
{
  return YES;
}

- (void) drawRect: (NSRect)rect
{
  [[NSColor windowBackgroundColor] set];
  NSRectFill(rect);
  [[NSColor colorWithCalibratedRed: 1.0 green: 0.0 blue: 1.0 alpha: 1.0] set];
  NSRectFill(NSMakeRect(0.0, 0.0, 8.0, 8.0));
}

- (void) clicked: (id)sender
{
  (void)sender;
  _clicks++;
}

- (void) pickedRadio: (id)sender
{
  int index;

  for (index = 1; index <= 3; index++)
    {
      NSButton *radio = [_controls objectForKey: [NSString stringWithFormat: @"radio%d", index]];

      [radio setState: radio == sender ? NSOnState : NSOffState];
    }
}

- (void) picked: (id)sender
{
  ASSIGN(_menuPicked, [sender title]);
}

- (void) openDialog: (id)sender
{
  NSAlert *alert = [[[NSAlert alloc] init] autorelease];
  NSInteger result;

  (void)sender;
  [alert setMessageText: @"Dialog"];
  [alert setInformativeText: @"Text"];
  [alert addButtonWithTitle: @"OK"];
  [alert addButtonWithTitle: @"Cancel"];
  _dialogOpen = YES;
  result = [alert runModal];
  _dialogOpen = NO;
  ASSIGN(_dialogResult, result == NSAlertFirstButtonReturn ? @"ok" : @"cancel");
}

/* Tab goes the way the reference app's does, as they were added: the
   window, left to itself, orders them by where they are. */
- (void) orderForTab
{
  NSArray *order = [NSArray arrayWithObjects: @"button", @"check", @"radio1", @"radio2", @"radio3",
                            @"switch", @"slider", @"combo", @"text", @"menu", @"dialog", nil];
  NSUInteger index;

  [[self window] setAutorecalculatesKeyViewLoop: NO];
  for (index = 0; index < [order count]; index++)
    {
      [[_controls objectForKey: [order objectAtIndex: index]] setNextKeyView:
        [_controls objectForKey: [order objectAtIndex: (index + 1) % [order count]]]];
    }
}

- (void) startFrom: (NSString *)name
{
  NSTextField *text = [_controls objectForKey: @"text"];

  [self orderForTab];
  [[_controls objectForKey: @"check"] setState: NSOffState];
  [self pickedRadio: [_controls objectForKey: @"radio1"]];
  [(NSSwitch *)[_controls objectForKey: @"switch"] setState: NSControlStateValueOff];
  [[_controls objectForKey: @"slider"] setDoubleValue: 50.0];
  [[_controls objectForKey: @"combo"] selectItemAtIndex: 0];
  [[self window] makeFirstResponder: nil];
  [text setStringValue: @"Text"];
  [[self window] makeFirstResponder: [_controls objectForKey: name]];
  _clicks = 0;
  ASSIGN(_dialogResult, @"none");
  ASSIGN(_menuPicked, @"none");
}

- (NSString *) openThing
{
  NSEnumerator *windows = [[NSApp windows] objectEnumerator];
  NSWindow *window = nil;

  if (_dialogOpen)
    {
      return @"dialog";
    }
  while ((window = [windows nextObject]) != nil)
    {
      if ([window isVisible] && [window respondsToSelector: @selector(_menu)])
        {
          if ([window _menu] == _contextMenu)
            {
              return @"menu";
            }
          if ([window _menu] == [(NSPopUpButton *)[_controls objectForKey: @"combo"] menu])
            {
              return @"combo";
            }
        }
    }
  return @"none";
}

- (NSString *) focusName
{
  id responder = [[self window] firstResponder];
  NSEnumerator *names = [_controls keyEnumerator];
  NSString *name = nil;

  if ([responder isKindOfClass: [NSTextView class]] && [responder isFieldEditor])
    {
      responder = [responder delegate];
    }
  while ((name = [names nextObject]) != nil)
    {
      if ([_controls objectForKey: name] == responder)
        {
          return name;
        }
    }
  return @"other";
}

- (void) tick: (NSTimer *)timer
{
  NSString *command = [NSString stringWithContentsOfFile: [_directory stringByAppendingPathComponent: @"command.txt"]];
  NSArray *parts = [[command stringByTrimmingCharactersInSet: [NSCharacterSet whitespaceAndNewlineCharacterSet]]
                     componentsSeparatedByString: @" "];
  NSString *open = [self openThing];
  NSTextField *field = [_controls objectForKey: @"text"];
  NSText *editor = [field currentEditor];
  NSString *state = nil;
  int radio;

  (void)timer;
  /* A page that was built and dropped keeps quiet. */
  if ([self window] == nil)
    {
      return;
    }
  /* The test closes what it opened before starting over. */
  if ([parts count] == 2 && [[parts objectAtIndex: 0] isEqualToString: _sequence] == NO
      && [open isEqualToString: @"none"])
    {
      [self startFrom: [parts objectAtIndex: 1]];
      ASSIGN(_sequence, [parts objectAtIndex: 0]);
      editor = [field currentEditor];
    }
  for (radio = 3; radio > 0; radio--)
    {
      if ([[_controls objectForKey: [NSString stringWithFormat: @"radio%d", radio]] state] == NSOnState)
        {
          break;
        }
    }
  state = [NSString stringWithFormat:
    @"seq=%@ focus=%@ clicks=%ld check=%d radio=%d switch=%d slider=%.0f combo=%@ text=%@ open=%@ dialog=%@ menu=%@",
    _sequence, [open isEqualToString: @"none"] ? [self focusName] : @"popup", (long)_clicks,
    [[_controls objectForKey: @"check"] state] == NSOnState ? 1 : 0, radio,
    [(NSSwitch *)[_controls objectForKey: @"switch"] state] == NSControlStateValueOn ? 1 : 0,
    round([[_controls objectForKey: @"slider"] doubleValue]),
    [[_controls objectForKey: @"combo"] titleOfSelectedItem],
    [(editor != nil ? [editor string] : [field stringValue]) stringByReplacingOccurrencesOfString: @" " withString: @"_"],
    open, _dialogResult, _menuPicked];
  if ([state isEqualToString: _last] == NO
      && [[state stringByAppendingString: @" end"]
           writeToFile: [_directory stringByAppendingPathComponent: @"state.txt"] atomically: NO])
    {
      ASSIGN(_last, state);
    }
}

@end
