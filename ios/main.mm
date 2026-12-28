// The iPhone and iPad front end: a full-screen Metal view. Outside a game
// there is a Play button and three round ones (scores, help, about). During
// a game the left half of the screen is a thumbstick, the right half flaps,
// and a pause button sits in the corner.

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

#pragma mark - Buttons

static UIColor *Gold(void)
{
    return [UIColor colorWithRed:0.86 green:0.65 blue:0.22 alpha:1.0];
}

// The big button for the one thing to do next.
static UIButton *MainButton(NSString *title, id target, SEL action)
{
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.title = title;
    configuration.baseBackgroundColor = Gold();
    configuration.baseForegroundColor = UIColor.blackColor;
    configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    configuration.contentInsets = NSDirectionalEdgeInsetsMake(14.0, 48.0, 14.0, 48.0);
    configuration.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey, id> *(NSDictionary<NSAttributedStringKey, id> *attributes) {
        NSMutableDictionary<NSAttributedStringKey, id> *heavy = [attributes mutableCopy];
        heavy[NSFontAttributeName] = [UIFont systemFontOfSize:22.0 weight:UIFontWeightHeavy];
        return heavy;
    };
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

static const CGFloat kRoundButtonSize = 48.0;

// Gold while what it opens is open.
static void Choose(UIButton *button, BOOL chosen)
{
    UIButtonConfiguration *configuration = button.configuration;
    configuration.baseBackgroundColor = chosen ? Gold() : [UIColor colorWithWhite:0.5 alpha:0.45];
    configuration.baseForegroundColor = chosen ? UIColor.blackColor : UIColor.whiteColor;
    button.configuration = configuration;
}

// A round button that shows only a symbol. VoiceOver reads its name out.
static UIButton *RoundButton(UIImage *symbol, NSString *name, id target, SEL action)
{
    UIButtonConfiguration *configuration = [UIButtonConfiguration filledButtonConfiguration];
    configuration.image = symbol;
    configuration.preferredSymbolConfigurationForImage =
        [UIImageSymbolConfiguration configurationWithPointSize:18.0 weight:UIImageSymbolWeightBold];
    configuration.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    UIButton *button = [UIButton buttonWithConfiguration:configuration primaryAction:nil];
    button.accessibilityLabel = name;
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.widthAnchor constraintEqualToConstant:kRoundButtonSize].active = YES;
    [button.heightAnchor constraintEqualToConstant:kRoundButtonSize].active = YES;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    Choose(button, NO);
    return button;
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

// The controls and the menu go under the game when that leaves a band this
// high. If not, they lie over the game's lower edge.
static const CGFloat kRoomBelowGame = 150.0;

// How far the menu and the pause button stay from the screen's edge.
static const CGFloat kEdgeMargin = 20.0;

// The help text scrolls this many game pixels per arrow key press.
static const CGFloat kHelpScrollStep = 3.0;

@implementation GameViewController {
    GL::Game *_game;
    MTKView *_metalView;
    CGRect _gameRect;  // where the game is drawn, in view points

    StickZone *_stick;
    FlapZone *_flap;
    BOOL _playing;

    UIStackView *_menu;
    UIButton *_scores, *_help, *_about;
    UIButton *_pauseButton;
    UIView *_pauseOverlay;
    GL::Game::Screen _shownScreen;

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
    [self buildPause];
    [self updateInterface];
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
//   xcrun simctl launch <device> <bundle id> -show help|scores|about|game|paused
- (void)showFromLaunchArguments
{
    NSString *show = [NSUserDefaults.standardUserDefaults stringForKey:@"show"];
    if ([show isEqualToString:@"help"]) {
        [self toggleHelp];
    } else if ([show isEqualToString:@"scores"]) {
        [self toggleHighScores];
    } else if ([show isEqualToString:@"about"]) {
        [self toggleAbout];
    } else if ([show isEqualToString:@"game"]) {
        [self newGame];
    } else if ([show isEqualToString:@"paused"]) {
        [self newGame];
        [self pauseResume];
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

// The two zones share the screen, half each. The rest is placed by how much
// room the game leaves below itself.
- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    const CGSize size = self.view.bounds.size;
    const CGFloat half = size.width / 2.0;
    _stick.frame = CGRectMake(0.0, 0.0, half, size.height);
    _flap.frame = CGRectMake(half, 0.0, size.width - half, size.height);

    const CGFloat gameHeight = MIN(size.height, size.width * GL_GAME_HEIGHT / GL_GAME_WIDTH);
    const CGFloat band = (size.height - gameHeight) / 2.0;
    const BOOL roomy = band >= kRoomBelowGame;
    const CGFloat belowGame = size.height - band / 2.0;

    // Without room under the game the controls lie over its lower corners,
    // under thumbs that hold the device by its sides.
    const CGFloat inset = MIN(half * 0.4, 130.0);
    const CGFloat restY = roomy ? belowGame : size.height * 0.8;
    _stick.rest = CGPointMake(inset, restY);
    _flap.rest = CGPointMake(half - inset, restY);

    const CGSize menu = [_menu systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    const CGFloat lowest = size.height - self.view.safeAreaInsets.bottom - kEdgeMargin - menu.height / 2.0;
    _menu.bounds = CGRectMake(0.0, 0.0, menu.width, menu.height);
    _menu.center = CGPointMake(half, roomy ? belowGame : lowest);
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

#pragma mark Interface

// Outside a game: Play, and the three things there are to look at.
- (void)buildMenu
{
    // iOS 15 has no trophy.
    UIImage *trophy = [UIImage systemImageNamed:@"trophy.fill"] ?: [UIImage systemImageNamed:@"rosette"];
    _scores = RoundButton(trophy, @"High Scores", self, @selector(toggleHighScores));
    _help = RoundButton([UIImage systemImageNamed:@"questionmark"], @"Help", self, @selector(toggleHelp));
    _about = RoundButton([UIImage systemImageNamed:@"info"], @"About", self, @selector(toggleAbout));

    UIButton *play = MainButton(@"Play", self, @selector(newGame));
    _menu = [[UIStackView alloc] initWithArrangedSubviews:@[play, _scores, _help, _about]];
    _menu.axis = UILayoutConstraintAxisHorizontal;
    _menu.alignment = UIStackViewAlignmentCenter;
    _menu.spacing = 14.0;
    [self.view addSubview:_menu];
}

// During a game: a pause button in the corner, and what it brings up.
- (void)buildPause
{
    _pauseButton = RoundButton([UIImage systemImageNamed:@"pause.fill"], @"Pause", self, @selector(pauseResume));
    [self.view addSubview:_pauseButton];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_pauseButton.topAnchor constraintEqualToAnchor:safe.topAnchor constant:kEdgeMargin],
        [_pauseButton.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-kEdgeMargin],
    ]];

    UILabel *paused = [[UILabel alloc] init];
    paused.text = @"Paused";
    paused.font = [UIFont systemFontOfSize:34.0 weight:UIFontWeightHeavy];
    paused.textColor = UIColor.whiteColor;

    UIButtonConfiguration *plain = [UIButtonConfiguration plainButtonConfiguration];
    plain.title = @"End Game";
    plain.baseForegroundColor = UIColor.whiteColor;
    UIButton *end = [UIButton buttonWithConfiguration:plain primaryAction:nil];
    [end addTarget:self action:@selector(endGame) forControlEvents:UIControlEventTouchUpInside];

    UIButton *resume = MainButton(@"Resume", self, @selector(pauseResume));
    UIStackView *choices = [[UIStackView alloc] initWithArrangedSubviews:@[paused, resume, end]];
    choices.axis = UILayoutConstraintAxisVertical;
    choices.alignment = UIStackViewAlignmentCenter;
    choices.spacing = 18.0;
    [choices setCustomSpacing:32.0 afterView:paused];
    choices.translatesAutoresizingMaskIntoConstraints = NO;

    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
    UIVisualEffectView *overlay = [[UIVisualEffectView alloc] initWithEffect:blur];
    overlay.frame = self.view.bounds;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [overlay.contentView addSubview:choices];
    [NSLayoutConstraint activateConstraints:@[
        [choices.centerXAnchor constraintEqualToAnchor:overlay.contentView.centerXAnchor],
        [choices.centerYAnchor constraintEqualToAnchor:overlay.contentView.centerYAnchor],
    ]];
    [self.view addSubview:overlay];
    _pauseOverlay = overlay;
}

// Shows what fits the moment: the menu, the game's controls, or the pause.
- (void)updateInterface
{
    const BOOL paused = _playing && _game->paused();
    _menu.hidden = _playing;
    _pauseButton.hidden = !_playing || paused;
    _pauseOverlay.hidden = !paused;

    // The controls are there while a game runs. Without them, touches go to
    // the game itself: lightning, and scrolling the help.
    const BOOL controls = _playing && !paused;
    _stick.hidden = !controls;
    _flap.hidden = !controls;
    if (!controls) {
        [_stick letGo];
    }

    _shownScreen = _game->screen();
    Choose(_scores, _shownScreen == GL::Game::ScreenHighScores);
    Choose(_help, _shownScreen == GL::Game::ScreenHelp);
    Choose(_about, _shownScreen == GL::Game::ScreenAbout);
}

- (void)newGame
{
    _game->newGame();
}

// A round button opens its screen, and closes it when it is the one open.
- (void)toggle:(GL::Game::Screen)screen
{
    if (_game->screen() == screen) {
        _game->closeScreen();
    } else if (screen == GL::Game::ScreenHighScores) {
        _game->showHighScores();
    } else if (screen == GL::Game::ScreenHelp) {
        _game->showHelp();
    } else {
        _game->showAbout();
    }
    [self updateInterface];
}

- (void)toggleHighScores
{
    [self toggle:GL::Game::ScreenHighScores];
}

- (void)toggleHelp
{
    [self toggle:GL::Game::ScreenHelp];
}

- (void)toggleAbout
{
    [self toggle:GL::Game::ScreenAbout];
}

- (void)pauseResume
{
    _game->pauseResumeGame();
    [self updateInterface];
}

- (void)endGame
{
    _game->endGame();
}

#pragma mark Game events

- (void)gameEvent:(GL::Game::Event)event
{
    _playing = (event == GL::Game::EventStarted);
    [self updateInterface];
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
    // The game opens and closes screens by itself too: the scores after a
    // name is entered, About at a tap.
    if (_game->screen() != _shownScreen) {
        [self updateInterface];
    }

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
        // Escape pauses a game and Return starts one.
        if (down && _playing && press.key.keyCode == UIKeyboardHIDUsageKeyboardEscape) {
            [self pauseResume];
            handled = YES;
            continue;
        }
        if (down && !_playing && press.key.keyCode == UIKeyboardHIDUsageKeyboardReturnOrEnter) {
            [self newGame];
            handled = YES;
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
