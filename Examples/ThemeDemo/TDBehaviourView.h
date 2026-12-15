#import <AppKit/AppKit.h>

/* Controls that report their state, for Tests/Scripts/Compare-Behaviour.ps1:
   it writes "N name" to command.txt in --behaviour-dir, this puts every
   control back to its start and focuses the named one, and state.txt always
   holds where things stand, led by that N. The reference app's behaviour
   page (BehaviourPage.cs) does the same; keep the two in step. */
@interface TDBehaviourView : NSView
{
  NSString *_directory;
  NSString *_sequence;
  NSString *_last;
  NSDictionary *_controls;
  NSTimer *_timer;
  NSMenu *_contextMenu;
  NSInteger _clicks;
  BOOL _dialogOpen;
  NSString *_dialogResult;
  NSString *_menuPicked;
}
@end
