#import "RMAmbientBackgroundView.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static NSColor *RMAmbientColor(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    return [NSColor colorWithSRGBRed:red green:green blue:blue alpha:alpha];
}

static NSArray *RMAmbientCGColors(NSArray<NSColor *> *colors) {
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:colors.count];
    for (NSColor *color in colors) {
        [result addObject:(__bridge id)color.CGColor];
    }
    return result;
}

static NSArray *RMAmbientPalette(CGFloat red, CGFloat green, CGFloat blue, CGFloat alpha) {
    return @[
        RMAmbientColor(red, green, blue, alpha),
        RMAmbientColor(red * 0.78, green * 0.78, blue * 0.78, alpha * 0.48),
        RMAmbientColor(red * 0.55, green * 0.55, blue * 0.55, 0.0),
    ];
}

@interface RMAmbientBackgroundView ()
@property (nonatomic, strong) CAGradientLayer *baseLayer;
@property (nonatomic, strong) CAGradientLayer *pineLayer;
@property (nonatomic, strong) CAGradientLayer *oceanLayer;
@property (nonatomic, strong) CAGradientLayer *lampLayer;
@property (nonatomic, strong) CAGradientLayer *vignetteLayer;
@property (nonatomic, assign) BOOL layersReady;
@property (nonatomic, assign) BOOL reduceMotion;
@property (nonatomic, assign) BOOL motionPreferenceApplied;
@property (nonatomic, assign) CGSize lastLayoutSize;
@property (nonatomic, assign) BOOL hasLaidOut;
@property (nonatomic, strong) id accessibilityObserver;
@end

@implementation RMAmbientBackgroundView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.wantsLayer = YES;
        self.accessibilityObserver = [[NSWorkspace sharedWorkspace].notificationCenter
            addObserverForName:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification *note) {
                        (void)note;
                        [self refreshMotionPreference];
                    }];
        [self ensureLayers];
    }
    return self;
}

- (CALayer *)makeBackingLayer {
    return [CALayer layer];
}

- (BOOL)isOpaque {
    return YES;
}

- (CAGradientLayer *)radialLayerWithColors:(NSArray *)colors {
    CAGradientLayer *layer = [CAGradientLayer layer];
    layer.type = kCAGradientLayerRadial;
    layer.colors = colors;
    layer.locations = @[@0.0, @0.52, @1.0];
    layer.startPoint = CGPointMake(0.5, 0.5);
    layer.endPoint = CGPointMake(1.0, 1.0);
    return layer;
}

- (void)ensureLayers {
    if (self.layersReady || self.layer == nil) {
        return;
    }

    self.layer.masksToBounds = YES;
    self.layer.backgroundColor = RMAmbientColor(0.008, 0.022, 0.024, 1.0).CGColor;

    self.baseLayer = [CAGradientLayer layer];
    self.baseLayer.startPoint = CGPointMake(0.18, 1.0);
    self.baseLayer.endPoint = CGPointMake(0.82, 0.0);
    self.baseLayer.locations = @[@0.0, @0.5, @1.0];
    [self.layer addSublayer:self.baseLayer];

    self.pineLayer = [self radialLayerWithColors:RMAmbientCGColors(
        RMAmbientPalette(0.043, 0.235, 0.184, 0.70))];
    self.oceanLayer = [self radialLayerWithColors:RMAmbientCGColors(
        RMAmbientPalette(0.035, 0.138, 0.220, 0.72))];
    self.lampLayer = [self radialLayerWithColors:RMAmbientCGColors(
        RMAmbientPalette(0.180, 0.122, 0.070, 0.34))];
    [self.layer addSublayer:self.pineLayer];
    [self.layer addSublayer:self.oceanLayer];
    [self.layer addSublayer:self.lampLayer];

    self.vignetteLayer = [self radialLayerWithColors:RMAmbientCGColors(@[
        RMAmbientColor(0.0, 0.0, 0.0, 0.0),
        RMAmbientColor(0.0, 0.0, 0.0, 0.16),
        RMAmbientColor(0.0, 0.0, 0.0, 0.56),
    ])];
    self.vignetteLayer.locations = @[@0.0, @0.62, @1.0];
    [self.layer addSublayer:self.vignetteLayer];

    self.layersReady = YES;
    [self resetLayerAppearance];
}

- (CGFloat)sideForBounds:(CGSize)size scale:(CGFloat)scale {
    return MAX(size.width, size.height) * scale;
}

- (void)layoutLayersForSize:(CGSize)size {
    if (size.width < 1.0 || size.height < 1.0) {
        return;
    }
    self.baseLayer.frame = CGRectMake(0.0, 0.0, size.width, size.height);
    self.vignetteLayer.frame = CGRectMake(0.0, 0.0, size.width, size.height);

    CGFloat pineSide = [self sideForBounds:size scale:0.94];
    self.pineLayer.bounds = CGRectMake(0.0, 0.0, pineSide, pineSide);
    self.oceanLayer.bounds = CGRectMake(0.0, 0.0, [self sideForBounds:size scale:1.02],
                                        [self sideForBounds:size scale:1.02]);
    self.lampLayer.bounds = CGRectMake(0.0, 0.0, [self sideForBounds:size scale:0.68],
                                       [self sideForBounds:size scale:0.68]);
}

- (void)resetLayerAppearance {
    if (!self.layersReady) {
        return;
    }
    [self.layer.sublayers enumerateObjectsUsingBlock:^(CALayer *layer, NSUInteger index, BOOL *stop) {
        (void)index;
        (void)stop;
        [layer removeAllAnimations];
    }];

    self.pineLayer.position = CGPointMake(CGRectGetWidth(self.bounds) * 0.30,
                                         CGRectGetHeight(self.bounds) * 0.62);
    self.oceanLayer.position = CGPointMake(CGRectGetWidth(self.bounds) * 0.72,
                                          CGRectGetHeight(self.bounds) * 0.38);
    self.lampLayer.position = CGPointMake(CGRectGetWidth(self.bounds) * 0.70,
                                         CGRectGetHeight(self.bounds) * 0.73);
    self.pineLayer.opacity = 0.92f;
    self.oceanLayer.opacity = 0.92f;
    self.lampLayer.opacity = 0.86f;
    self.baseLayer.colors = RMAmbientCGColors(@[
        RMAmbientColor(0.031, 0.094, 0.086, 1.0),
        RMAmbientColor(0.016, 0.050, 0.052, 1.0),
        RMAmbientColor(0.008, 0.022, 0.024, 1.0),
    ]);
}

- (void)addColorAnimationToLayer:(CALayer *)layer
                              from:(NSArray *)fromColors
                                to:(NSArray *)toColors
                          duration:(CFTimeInterval)duration
                          timeOffset:(CFTimeInterval)offset {
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"colors"];
    animation.fromValue = fromColors;
    animation.toValue = toColors;
    animation.duration = duration;
    animation.autoreverses = YES;
    animation.repeatCount = HUGE_VALF;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    animation.timeOffset = offset;
    [layer addAnimation:animation forKey:@"rm.ambient.colors"];
}

- (void)addDriftAnimationToLayer:(CALayer *)layer
                           center:(CGPoint)center
                         radiusX:(CGFloat)radiusX
                         radiusY:(CGFloat)radiusY
                        duration:(CFTimeInterval)duration
                         offset:(CFTimeInterval)offset {
    CGRect ellipseRect = CGRectMake(center.x - radiusX, center.y - radiusY,
                                    radiusX * 2.0, radiusY * 2.0);
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddEllipseInRect(path, NULL, ellipseRect);

    CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"position"];
    animation.path = path;
    animation.calculationMode = kCAAnimationPaced;
    animation.duration = duration;
    animation.repeatCount = HUGE_VALF;
    animation.timeOffset = offset;
    CFRelease(path);
    [layer addAnimation:animation forKey:@"rm.ambient.drift"];
}

- (void)addOpacityAnimationToLayer:(CALayer *)layer
                           duration:(CFTimeInterval)duration
                           timeOffset:(CFTimeInterval)offset {
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"opacity"];
    animation.fromValue = @0.72f;
    animation.toValue = @1.0f;
    animation.duration = duration;
    animation.autoreverses = YES;
    animation.repeatCount = HUGE_VALF;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    animation.timeOffset = offset;
    [layer addAnimation:animation forKey:@"rm.ambient.opacity"];
}

- (void)installAnimations {
    if (!self.layersReady) {
        return;
    }
    NSSize size = self.bounds.size;
    if (size.width < 1.0 || size.height < 1.0) {
        return;
    }

    [self addColorAnimationToLayer:self.baseLayer
                              from:RMAmbientCGColors(@[
                                  RMAmbientColor(0.031, 0.094, 0.086, 1.0),
                                  RMAmbientColor(0.016, 0.050, 0.052, 1.0),
                                  RMAmbientColor(0.008, 0.022, 0.024, 1.0),
                              ])
                                to:RMAmbientCGColors(@[
                                    RMAmbientColor(0.031, 0.081, 0.108, 1.0),
                                    RMAmbientColor(0.013, 0.040, 0.056, 1.0),
                                    RMAmbientColor(0.007, 0.019, 0.027, 1.0),
                                ])
                          duration:36.0
                        timeOffset:2.0];

    [self addColorAnimationToLayer:self.pineLayer
                              from:RMAmbientCGColors(RMAmbientPalette(0.043, 0.235, 0.184, 0.70))
                                to:RMAmbientCGColors(RMAmbientPalette(0.038, 0.208, 0.216, 0.68))
                          duration:27.0
                        timeOffset:4.0];
    [self addColorAnimationToLayer:self.oceanLayer
                              from:RMAmbientCGColors(RMAmbientPalette(0.035, 0.138, 0.220, 0.72))
                                to:RMAmbientCGColors(RMAmbientPalette(0.028, 0.168, 0.206, 0.68))
                          duration:33.0
                        timeOffset:11.0];
    [self addColorAnimationToLayer:self.lampLayer
                              from:RMAmbientCGColors(RMAmbientPalette(0.180, 0.122, 0.070, 0.34))
                                to:RMAmbientCGColors(RMAmbientPalette(0.200, 0.139, 0.082, 0.30))
                          duration:39.0
                        timeOffset:17.0];

    [self addDriftAnimationToLayer:self.pineLayer
                            center:CGPointMake(size.width * 0.30, size.height * 0.62)
                           radiusX:size.width * 0.075
                           radiusY:size.height * 0.065
                          duration:34.0
                            offset:3.0];
    [self addDriftAnimationToLayer:self.oceanLayer
                            center:CGPointMake(size.width * 0.72, size.height * 0.38)
                           radiusX:size.width * 0.065
                           radiusY:size.height * 0.075
                          duration:43.0
                            offset:19.0];
    [self addDriftAnimationToLayer:self.lampLayer
                            center:CGPointMake(size.width * 0.70, size.height * 0.73)
                           radiusX:size.width * 0.045
                           radiusY:size.height * 0.035
                          duration:29.0
                            offset:9.0];

    [self addOpacityAnimationToLayer:self.pineLayer duration:23.0 timeOffset:2.0];
    [self addOpacityAnimationToLayer:self.oceanLayer duration:31.0 timeOffset:13.0];
    [self addOpacityAnimationToLayer:self.lampLayer duration:37.0 timeOffset:20.0];
}

- (void)refreshMotionPreference {
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceMotion;
    if (self.motionPreferenceApplied && reduce == self.reduceMotion) {
        return;
    }
    self.reduceMotion = reduce;
    self.motionPreferenceApplied = YES;

    [self resetLayerAppearance];
    if (!reduce) {
        [self installAnimations];
    }
}

- (void)layoutLayersIfNeeded {
    if (!self.layersReady) {
        [self ensureLayers];
    }
    if (!self.layersReady) {
        return;
    }
    NSSize size = self.bounds.size;
    if (self.hasLaidOut && NSEqualSizes(size, self.lastLayoutSize)) {
        return;
    }
    self.hasLaidOut = YES;
    self.lastLayoutSize = size;
    [self layoutLayersForSize:size];
    self.motionPreferenceApplied = NO;
    [self refreshMotionPreference];
}

- (void)layout {
    [super layout];
    [self layoutLayersIfNeeded];
}

- (void)setFrameSize:(NSSize)newSize {
    [super setFrameSize:newSize];
    [self layoutLayersIfNeeded];
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [self ensureLayers];
    [self layoutLayersIfNeeded];
}

- (void)dealloc {
    if (self.accessibilityObserver) {
        [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:self.accessibilityObserver];
    }
}

@end
