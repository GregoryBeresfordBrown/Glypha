// The iPhone and iPad front end: a full-screen Metal view, the left half of
// the screen for a thumbstick and the right half for flapping, and the game's
// few menu commands as buttons along the top.

#import <UIKit/UIKit.h>
#import <MetalKit/MetalKit.h>
#import <AVFoundation/AVFoundation.h>
#include "GLGame.h"
#include "GLMetal.h"
#include "Stick.h"

#if !__has_feature(objc_arc)
#error "ios/main.mm must be compiled with -fobjc-arc"
#endif

static UIColor *ControlFill(BOOL active)
{
    return [UIColor colorWithWhite:1.0 alpha:active ? 0.38 : 0.12];
}

static void StyleControl(UIView *view)
{
    view.userInteractionEnabled = NO;
    view.backgroundColor = ControlFill(NO);
    view.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.35].CGColor;
    view.layer.borderWidth = 1.0;
}

static void MakeRound(UIView *view, CGFloat diameter)
{
    view.bounds = CGRectMake(0.0, 0.0, diameter, diameter);
    view.layer.cornerRadius = diameter / 2.0;
}

#pragma mark - StickZone

// The left thumb's half of the screen. The stick is under the thumb wherever
// it comes down (see Stick.h), so there is no button to miss or slide off.
@interface StickZone : UIView
@property (nonatomic, copy) void (^onChange)(int was, int now);  // -1 left, 0 neither, 1 right
@property (nonatomic) CGPoint rest;  // where the stick is shown while nobody holds it
- (void)letGo;
@end

@implementation StickZone {
    Stick _stick;
    UITouch *_thumb;  // the touch that has the stick
    UIView *_base, *_knob;
    int _direction;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self != nil) {
        // A new touch takes the stick over, so a palm resting on the glass
        // can't keep it from the thumb.
        self.multipleTouchEnabled = YES;
        _base = [[UIView alloc] init];
        _knob = [[UIView alloc] init];
        StyleControl(_base);
        StyleControl(_knob);
        const CGFloat knob = 56.0;
        MakeRound(_knob, knob);
        MakeRound(_base, knob + 2.0 * _stick.reach);
        [self addSubview:_base];
        [self addSubview:_knob];
    }
    return self;
}

- (void)setRest:(CGPoint)rest
{
    _rest = rest;
    [self show];
}

- (void)show
{
    _base.center = _stick.held ? CGPointMake(_stick.baseX, _stick.baseY) : _rest;
    _knob.center = _stick.held ? CGPointMake(_stick.knobX, _stick.knobY) : _rest;
    _knob.backgroundColor = ControlFill(_stick.held);

    const int direction = _stick.direction();
    if (direction != _direction) {
        const int was = _direction;
        _direction = direction;
        if (self.onChange != nil) {
            self.onChange(was, direction);
        }
    }
}

- (void)letGo
{
    _thumb = nil;
    _stick.up();
    [self show];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent * __unused)event
{
    _thumb = touches.anyObject;
    const CGPoint point = [_thumb locationInView:self];
    _stick.down(static_cast<float>(point.x), static_cast<float>(point.y));
    [self show];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent * __unused)event
{
    if (_thumb != nil && [touches containsObject:_thumb]) {
        const CGPoint point = [_thumb locationInView:self];
        _stick.moved(static_cast<float>(point.x), static_cast<float>(point.y));
        [self show];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent * __unused)event
{
    if (_thumb != nil && [touches containsObject:_thumb]) {
        [self letGo];
    }
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent * __unused)event
{
    if (_thumb != nil && [touches containsObject:_thumb]) {
        [self letGo];
    }
}

@end

#pragma mark - FlapZone

// The right thumb's half of the screen. Every touch that lands in it is one
// flap, on the disc or not. Two fingers can drum on it.
@interface FlapZone : UIView
@property (nonatomic, copy) void (^onPress)(void);
@property (nonatomic) CGPoint rest;  // where the disc is shown
@end

@implementation FlapZone {
    UIView *_disc;
    UILabel *_label;
}

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self != nil) {
        self.multipleTouchEnabled = YES;
        _disc = [[UIView alloc] init];
        StyleControl(_disc);
        MakeRound(_disc, 112.0);
        _label = [[UILabel alloc] initWithFrame:_disc.bounds];
        _label.text = @"FLAP";
        _label.textAlignment = NSTextAlignmentCenter;
        _label.textColor = [UIColor colorWithWhite:1.0 alpha:0.8];
        _label.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightHeavy];
        [_disc addSubview:_label];
        [self addSubview:_disc];
    }
    return self;
}

- (void)setRest:(CGPoint)rest
{
    _rest = rest;
    _disc.center = rest;
}

// Lit while any finger is still down in the zone.
- (void)showFingers:(UIEvent *)event
{
    BOOL down = NO;
    for (UITouch *touch in [event touchesForView:self]) {
        if (touch.phase != UITouchPhaseEnded && touch.phase != UITouchPhaseCancelled) {
            down = YES;
        }
    }
    _disc.backgroundColor = ControlFill(down);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event
{
    for (NSUInteger i = 0; i < touches.count; ++i) {
        if (self.onPress != nil) {
            self.onPress();
        }
    }
    [self showFingers:event];
}

- (void)touchesEnded:(NSSet<UITouch *> * __unused)touches withEvent:(UIEvent *)event
{
    [self showFingers:event];
}

- (void)touchesCancelled:(NSSet<UITouch *> * __unused)touches withEvent:(UIEvent *)event
{
    [self showFingers:event];
}

@end

#pragma mark - GameViewController

@interface GameViewController : UIViewController <MTKViewDelegate>
- (void)gameEvent:(GL::Game::Event)event;
- (void)askHighScoreName:(NSString *)name place:(int)place;
- (void)interrupted;
- (void)setRendering:(BOOL)rendering;
@end

static void GameCallback(GL::Game::Event event, void *context)
{
    GameViewController *controller = (__bridge GameViewController *)context;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller gameEvent:event];
    });
}

static void HighScoreNameCallback(const char *name, int place, void *context)
{
    GameViewController *controller = (__bridge GameViewController *)context;
    NSString *current = [NSString stringWithUTF8String:name] ?: @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller askHighScoreName:current place:place];
    });
}

// The game reads its keys 30 times a second and has to see the flap key up
// between two flaps. A tap can be shorter than that, so taps are queued and
// played back as key presses long enough for the game not to miss one.
static const CFTimeInterval kFlapPhase = 0.04;
static const int kMaxQueuedFlaps = 3;

// The strip along the top that is kept for the menu's buttons.
static const CGFloat kMenuHeight = 52.0;

// The controls go under the game when that leaves a band this high.
static const CGFloat kRoomForControls = 150.0;

// The help text scrolls this many game pixels per arrow key press.
static const CGFloat kHelpScrollStep = 3.0;

@implementation GameViewController {
    GL::Game *_game;
    MTKView *_metalView;
    CGRect _gameRect;  // where the game is drawn, in view points

    StickZone *_stick;
    FlapZone *_flap;
    UIStackView *_menu;
    UIButton *_newGame, *_help, *_scores, *_about, *_pause, *_endGame;
    BOOL _playing;

    int _queuedFlaps;
    BOOL _flapKeyDown;
    CFTimeInterval _flapPhaseEnd;

    CGPoint _dragStart, _dragLast;
    BOOL _dragged;
    CGFloat _scrollCarry;
}

- (void)dealloc
{
    delete _game;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;

    _metalView = [[MTKView alloc] initWithFrame:self.view.bounds device:GL::Metal::device()];
    _metalView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _metalView.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    _metalView.clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 1.0);
    _metalView.preferredFramesPerSecond = 60;
    _metalView.userInteractionEnabled = NO;
    _metalView.delegate = self;
    [self.view addSubview:_metalView];

    _game = new GL::Game(GameCallback, HighScoreNameCallback, (__bridge void *)self);
    _game->renderer()->resize(GL_GAME_WIDTH, GL_GAME_HEIGHT);

    [self buildControls];
    [self buildMenu];
    [self updateMenu];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self becomeFirstResponder];  // for a hardware keyboard
#if TARGET_OS_SIMULATOR
    [self showFromLaunchArguments];
#endif
}

#if TARGET_OS_SIMULATOR
// The simulator can't be tapped from the command line, so a screen can be
// asked for at launch, to take a screenshot of it:
//   xcrun simctl launch <device> <bundle id> -show help|scores|about|game
- (void)showFromLaunchArguments
{
    NSString *show = [NSUserDefaults.standardUserDefaults stringForKey:@"show"];
    if ([show isEqualToString:@"help"]) {
        [self showHelp];
    } else if ([show isEqualToString:@"scores"]) {
        [self showHighScores];
    } else if ([show isEqualToString:@"about"]) {
        [self showAbout];
    } else if ([show isEqualToString:@"game"]) {
        [self newGame];
    }
}
#endif

- (BOOL)canBecomeFirstResponder
{
    return YES;
}

- (BOOL)prefersStatusBarHidden
{
    return YES;
}

- (BOOL)prefersHomeIndicatorAutoHidden
{
    return YES;
}

- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures
{
    return UIRectEdgeAll;
}

#pragma mark Controls

- (void)buildControls
{
    GL::Game *game = _game;

    _stick = [[StickZone alloc] init];
    _stick.onChange = ^(int was, int now) {
        if (was != 0) {
            game->handleKeyUpEvent(was < 0 ? GL::Game::KeyLeftArrow : GL::Game::KeyRightArrow);
        }
        if (now != 0) {
            game->handleKeyDownEvent(now < 0 ? GL::Game::KeyLeftArrow : GL::Game::KeyRightArrow);
        }
    };
    [self.view addSubview:_stick];

    __weak GameViewController *weakSelf = self;
    _flap = [[FlapZone alloc] init];
    _flap.onPress = ^{
        [weakSelf queueFlap];
    };
    [self.view addSubview:_flap];
}

// The two zones share the screen below the menu, half each.
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    const CGRect bounds = self.view.bounds;
    const CGFloat top = self.view.safeAreaInsets.top + kMenuHeight;
    const CGFloat half = bounds.size.width / 2.0;
    const CGFloat height = bounds.size.height - top;
    _stick.frame = CGRectMake(0.0, top, half, height);
    _flap.frame = CGRectMake(half, top, bounds.size.width - half, height);

    // The controls are drawn under the game when the screen is tall enough to
    // leave room there. Otherwise they lie over its lower corners, under
    // thumbs that hold the device by its sides.
    const CGFloat gameHeight = MIN(bounds.size.height, bounds.size.width * GL_GAME_HEIGHT / GL_GAME_WIDTH);
    const CGFloat below = (bounds.size.height - gameHeight) / 2.0;
    const CGFloat restY = below >= kRoomForControls ? height - below / 2.0 : height * 0.8;
    const CGFloat inset = MIN(half * 0.4, 130.0);
    _stick.rest = CGPointMake(inset, restY);
    _flap.rest = CGPointMake(half - inset, restY);
}

- (void)queueFlap
{
    if (_queuedFlaps < kMaxQueuedFlaps) {
        ++_queuedFlaps;
    }
}

- (void)playQueuedFlaps
{
    const CFTimeInterval now = CACurrentMediaTime();
    if (now < _flapPhaseEnd) {
        return;
    }
    if (_flapKeyDown) {
        _game->handleKeyUpEvent(GL::Game::KeySpacebar);
        _flapKeyDown = NO;
        _flapPhaseEnd = now + kFlapPhase;
    } else if (_queuedFlaps > 0) {
        --_queuedFlaps;
        _game->handleKeyDownEvent(GL::Game::KeySpacebar);
        _flapKeyDown = YES;
        _flapPhaseEnd = now + kFlapPhase;
    }
}

#pragma mark Menu

- (UIButton *)menuButton:(NSString *)title action:(SEL)action
{
    UIButtonConfiguration *configuration = [UIButtonConfiguration grayButtonConfiguration];
    configuration.title = title;
    configuration.baseForegroundColor = UIColor.whiteColor;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    configuration.buttonSize = UIButtonConfigurationSizeSmall;
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)buildMenu
{
    _newGame = [self menuButton:@"New Game" action:@selector(newGame)];
    _help = [self menuButton:@"Help" action:@selector(showHelp)];
    _scores = [self menuButton:@"High Scores" action:@selector(showHighScores)];
    _about = [self menuButton:@"About" action:@selector(showAbout)];
    _pause = [self menuButton:@"Pause" action:@selector(pauseResume)];
    _endGame = [self menuButton:@"End Game" action:@selector(endGame)];

    _menu = [[UIStackView alloc] initWithArrangedSubviews:@[_newGame, _help, _scores, _about, _pause, _endGame]];
    _menu.axis = UILayoutConstraintAxisHorizontal;
    _menu.spacing = 10.0;
    _menu.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_menu];
    [NSLayoutConstraint activateConstraints:@[
        [_menu.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_menu.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8.0],
    ]];
}

// While a game runs only Pause and End Game make sense, as in the Mac menus.
- (void)updateMenu
{
    for (UIButton *button in @[_newGame, _help, _scores, _about]) {
        button.hidden = _playing;
    }
    _pause.hidden = !_playing;
    _endGame.hidden = !_playing;
    // The controls are there during a game only. Without one, touches go to
    // the game itself: lightning, and scrolling the help.
    _stick.hidden = !_playing;
    _flap.hidden = !_playing;
    if (!_playing) {
        [_stick letGo];
    }
    UIButtonConfiguration *configuration = _pause.configuration;
    configuration.title = _game->paused() ? @"Resume" : @"Pause";
    _pause.configuration = configuration;
}

- (void)newGame
{
    _game->newGame();
}

- (void)showHelp
{
    _game->showHelp();
}

- (void)showHighScores
{
    _game->showHighScores();
}

- (void)showAbout
{
    _game->showAbout();
}

- (void)pauseResume
{
    _game->pauseResumeGame();
    [self updateMenu];
}

- (void)endGame
{
    _game->endGame();
}

#pragma mark Game events

- (void)gameEvent:(GL::Game::Event)event
{
    _playing = (event == GL::Game::EventStarted);
    [self updateMenu];
}

- (void)askHighScoreName:(NSString *)name place:(int)place
{
    NSString *title = [NSString stringWithFormat:@"Your score is #%d of the ten best", place];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:@"Enter your name (15 characters)."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = name;
        field.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    GL::Game *game = _game;
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction * __unused action) {
        NSString *entered = weakAlert.textFields.firstObject.text ?: @"";
        game->processHighScoreName(entered.UTF8String, place);
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

// Something took the screen away (a call, the app switcher): don't let the
// game run on unseen.
- (void)interrupted
{
    if (_playing && !_game->paused()) {
        [self pauseResume];
    }
}

- (void)setRendering:(BOOL)rendering
{
    _metalView.paused = !rendering;
}

#pragma mark Drawing

- (void)mtkView:(MTKView * __unused)view drawableSizeWillChange:(CGSize __unused)size
{
}

// The game fills the screen as far as its shape allows.
- (void)drawInMTKView:(MTKView *)view
{
    [self playQueuedFlaps];

    const CGSize pixels = view.drawableSize;
    if (pixels.width <= 0.0 || pixels.height <= 0.0) {
        return;
    }
    const CGRect target = GL::Metal::fitRect(pixels, GL_GAME_WIDTH, GL_GAME_HEIGHT);
    const CGFloat pointsPerPixel = view.bounds.size.width / pixels.width;
    _gameRect = CGRectApplyAffineTransform(target, CGAffineTransformMakeScale(pointsPerPixel, pointsPerPixel));

    if (GL::Metal::beginFrame(view, target)) {
        _game->run();
        GL::Metal::endFrame();
    }
}

#pragma mark Touches on the game itself

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent * __unused)event
{
    _dragStart = [touches.anyObject locationInView:self.view];
    _dragLast = _dragStart;
    _dragged = NO;
    _scrollCarry = 0.0;
}

// Dragging scrolls the help text.
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent * __unused)event
{
    const CGPoint point = [touches.anyObject locationInView:self.view];
    if (fabs(point.y - _dragStart.y) > 10.0) {
        _dragged = YES;
    }
    if (_dragged && !_playing && _gameRect.size.width > 0.0) {
        _scrollCarry += (_dragLast.y - point.y) * GL_GAME_WIDTH / _gameRect.size.width;
        while (fabs(_scrollCarry) >= kHelpScrollStep) {
            const BOOL down = _scrollCarry > 0.0;
            const GL::Game::Key key = down ? GL::Game::KeyDownArrow : GL::Game::KeyUpArrow;
            _game->handleKeyDownEvent(key);
            _game->handleKeyUpEvent(key);
            _scrollCarry += down ? -kHelpScrollStep : kHelpScrollStep;
        }
    }
    _dragLast = point;
}

// A tap is the Mac version's mouse click: lightning when no game is running.
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent * __unused)event
{
    const CGPoint point = [touches.anyObject locationInView:self.view];
    if (_dragged || !CGRectContainsPoint(_gameRect, point)) {
        return;
    }
    const CGFloat gamePixelsPerPoint = GL_GAME_WIDTH / _gameRect.size.width;
    const int h = static_cast<int>((point.x - CGRectGetMinX(_gameRect)) * gamePixelsPerPoint);
    const int v = static_cast<int>((point.y - CGRectGetMinY(_gameRect)) * gamePixelsPerPoint);
    _game->handleMouseDownEvent(GL::Point(h, v));
}

#pragma mark Hardware keyboard

- (BOOL)handlePresses:(NSSet<UIPress *> *)presses down:(BOOL)down
{
    BOOL handled = NO;
    for (UIPress *press in presses) {
        if (press.key == nil) {
            continue;
        }
        GL::Game::Key key = GL::Game::KeyNone;
        switch (press.key.keyCode) {
            case UIKeyboardHIDUsageKeyboardSpacebar:   key = GL::Game::KeySpacebar; break;
            case UIKeyboardHIDUsageKeyboardUpArrow:    key = GL::Game::KeyUpArrow; break;
            case UIKeyboardHIDUsageKeyboardDownArrow:  key = GL::Game::KeyDownArrow; break;
            case UIKeyboardHIDUsageKeyboardLeftArrow:  key = GL::Game::KeyLeftArrow; break;
            case UIKeyboardHIDUsageKeyboardRightArrow: key = GL::Game::KeyRightArrow; break;
            case UIKeyboardHIDUsageKeyboardA:          key = GL::Game::KeyA; break;
            case UIKeyboardHIDUsageKeyboardS:          key = GL::Game::KeyS; break;
            case UIKeyboardHIDUsageKeyboardPageUp:     key = GL::Game::KeyPageUp; break;
            case UIKeyboardHIDUsageKeyboardPageDown:   key = GL::Game::KeyPageDown; break;
            default: break;
        }
        if (key == GL::Game::KeyNone) {
            continue;
        }
        if (down) {
            _game->handleKeyDownEvent(key);
        } else {
            _game->handleKeyUpEvent(key);
        }
        handled = YES;
    }
    return handled;
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event
{
    if (![self handlePresses:presses down:YES]) {
        [super pressesBegan:presses withEvent:event];
    }
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event
{
    if (![self handlePresses:presses down:NO]) {
        [super pressesEnded:presses withEvent:event];
    }
}

@end

#pragma mark - App and scene

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SceneDelegate

- (GameViewController *)game
{
    return (GameViewController *)self.window.rootViewController;
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession * __unused)session options:(UISceneConnectionOptions * __unused)options
{
    if (![scene isKindOfClass:[UIWindowScene class]]) {
        return;
    }
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [[GameViewController alloc] init];
    [self.window makeKeyAndVisible];
}

- (void)sceneWillResignActive:(UIScene * __unused)scene
{
    [[self game] interrupted];
}

- (void)sceneDidEnterBackground:(UIScene * __unused)scene
{
    [[self game] setRendering:NO];
}

- (void)sceneWillEnterForeground:(UIScene * __unused)scene
{
    [[self game] setRendering:YES];
}

@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication * __unused)application didFinishLaunchingWithOptions:(NSDictionary * __unused)options
{
    // Game sounds mix with whatever is playing and obey the silent switch.
    [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryAmbient error:nil];
    return YES;
}

@end

int main(int argc, char *argv[])
{
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
