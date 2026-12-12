/* autolayout_solver.m — Mathematical, negative, dynamic, and integration tests for the Auto Layout solver. */
#import <AppKit/AppKit.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <pthread.h>
#include <stdlib.h>

static int g_fail = 0;

static void check(int cond, const char *name) {
    if (!cond) {
        fprintf(stderr, "FAIL: %s\n", name);
        g_fail++;
    }
}

static void check_near(double actual, double expected, double tol, const char *name) {
    if (!isfinite(actual) || fabs(actual - expected) > tol) {
        fprintf(stderr, "FAIL: %s (got %.6f, expected %.6f, tol %.6f)\n", name, actual, expected, tol);
        g_fail++;
    }
}

/* Custom view with controllable intrinsicContentSize, flipped flag, and layout counter. */
@interface SolverTestView : NSView
@property (nonatomic) NSSize customIntrinsic;
@property (nonatomic) BOOL customFlipped;
@property (nonatomic) int layoutCount;
@property (nonatomic, copy) void (^onLayout)(SolverTestView *v);
@end

@implementation SolverTestView
- (instancetype)initWithFrame:(NSRect)r {
    self = [super initWithFrame:r];
    if (self) _customIntrinsic = NSMakeSize(NSViewNoIntrinsicMetric, NSViewNoIntrinsicMetric);
    return self;
}
- (BOOL)isFlipped { return _customFlipped; }
- (NSSize)intrinsicContentSize { return _customIntrinsic; }
- (void)layout {
    [super layout];
    _layoutCount++;
    if (_onLayout) _onLayout(self);
}
@end

/* Embedded NSViewController tracking viewWillLayout / viewDidLayout. */
@interface SolverTestVC : NSViewController
@property (nonatomic) int willCount;
@property (nonatomic) int didCount;
@end

@implementation SolverTestVC
- (void)loadView {
    SolverTestView *v = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    v.translatesAutoresizingMaskIntoConstraints = NO;
    self.view = v;
}
- (void)viewWillLayout { [super viewWillLayout]; _willCount++; }
- (void)viewDidLayout { [super viewDidLayout]; _didCount++; }
@end

static NSLayoutConstraint *pin(id a, NSLayoutAttribute aa, NSLayoutRelation rel, id b, NSLayoutAttribute ba, CGFloat m, CGFloat c, NSLayoutPriority p) {
    NSLayoutConstraint *k = [NSLayoutConstraint constraintWithItem:a attribute:aa relatedBy:rel toItem:b attribute:ba multiplier:m constant:c];
    k.priority = p;
    return k;
}

/* 1. Exact known analytical solutions + inequalities + hugging/compression + multipliers + guides. */
static void test_exact_solutions(void) {
    SolverTestView *root = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    root.customFlipped = YES;
    SolverTestView *a = [[SolverTestView alloc] initWithFrame:NSZeroRect];
    SolverTestView *b = [[SolverTestView alloc] initWithFrame:NSZeroRect];
    a.translatesAutoresizingMaskIntoConstraints = NO;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    a.customIntrinsic = NSMakeSize(80, 30);
    b.customIntrinsic = NSMakeSize(120, 40);
    [a setContentHuggingPriority:750 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [b setContentHuggingPriority:250 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [root addSubview:a];
    [root addSubview:b];

    /* a.left = 20, b.left = a.right + 10, b.right = root.right - 20 -> a hugs to 80, b stretches to 270. */
    [root addConstraints:@[
        pin(a, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 20, 1000),
        pin(b, NSLayoutAttributeLeading, NSLayoutRelationEqual, a, NSLayoutAttributeTrailing, 1, 10, 1000),
        pin(b, NSLayoutAttributeTrailing, NSLayoutRelationEqual, root, NSLayoutAttributeTrailing, 1, -20, 1000),
        pin(a, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 15, 1000),
        pin(b, NSLayoutAttributeCenterY, NSLayoutRelationEqual, a, NSLayoutAttributeCenterY, 1, 0, 1000),
        pin(b, NSLayoutAttributeBottom, NSLayoutRelationLessThanOrEqual, root, NSLayoutAttributeBottom, 1, -10, 1000),
    ]];
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];

    check_near(a.frame.origin.x, 20.0, 0.5, "exact: a.x");
    check_near(a.frame.size.width, 80.0, 0.5, "exact: a.w hugs at 750");
    check_near(b.frame.origin.x, 110.0, 0.5, "exact: b.x");
    check_near(b.frame.size.width, 270.0, 0.5, "exact: b.w stretches at 250");
    check_near(a.frame.origin.y, 15.0, 0.5, "exact: a.y");
    check_near(a.frame.size.height, 30.0, 0.5, "exact: a.h");
    check_near(b.frame.size.height, 40.0, 0.5, "exact: b.h");
    check_near(NSMidY(b.frame), NSMidY(a.frame), 0.5, "exact: b.centerY == a.centerY");

    /* Compression resistance vs low-priority width: a has compression 750 (80), cap width <= 50 at 500 -> stays 80. */
    NSLayoutConstraint *cap = pin(a, NSLayoutAttributeWidth, NSLayoutRelationLessThanOrEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 50, 500);
    [root addConstraint:cap];
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(a.frame.size.width, 80.0, 0.5, "exact: compression resistance beats prio 500");

    /* Raise cap priority to required -> a shrinks to 50, b expands to 300. */
    cap.priority = NSLayoutPriorityRequired;
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(a.frame.size.width, 50.0, 0.5, "exact: required cap shrinks a to 50");
    check_near(b.frame.size.width, 300.0, 0.5, "exact: b expands to 300");

    /* Non-mutating fittingSize check. */
    NSSize fs = [root fittingSize];
    check(isfinite(fs.width) && isfinite(fs.height) && fs.width >= 100.0 && fs.height >= 40.0, "exact: fittingSize finite & bounded");
}

/* 2. Negative & extreme cases: underconstrained, redundant, conflicting required, tied priorities, extreme/non-finite. */
static void test_negative_and_extreme(void) {
    /* Underconstrained view must stay put (stay-put regularization), not collapse to 0 or NaN. */
    SolverTestView *root = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    root.customFlipped = YES;
    SolverTestView *freeV = [[SolverTestView alloc] initWithFrame:NSMakeRect(37, 53, 91, 47)];
    freeV.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:freeV];
    /* Only pin left >= 10 (already satisfied by x=37). */
    [root addConstraint:pin(freeV, NSLayoutAttributeLeading, NSLayoutRelationGreaterThanOrEqual, root, NSLayoutAttributeLeading, 1, 10, 1000)];
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(freeV.frame.origin.x, 37.0, 0.5, "underconstrained: stay-put x");
    check_near(freeV.frame.origin.y, 53.0, 0.5, "underconstrained: stay-put y");
    check_near(freeV.frame.size.width, 91.0, 0.5, "underconstrained: stay-put w");
    check_near(freeV.frame.size.height, 47.0, 0.5, "underconstrained: stay-put h");

    /* Redundant constraints (10 identical required width=123). */
    SolverTestView *red = [[SolverTestView alloc] initWithFrame:NSZeroRect];
    red.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:red];
    [root addConstraint:pin(red, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 10, 1000)];
    [root addConstraint:pin(red, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 10, 1000)];
    [root addConstraint:pin(red, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 25, 1000)];
    for (int i = 0; i < 10; i++) {
        [root addConstraint:pin(red, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 123, 1000)];
    }
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(red.frame.size.width, 123.0, 0.5, "redundant: exact width 123");

    /* Conflicting required constraints (width == 100 AND width == 200 at 1000) -> finite midpoint ~150. */
    SolverTestView *conf = [[SolverTestView alloc] initWithFrame:NSZeroRect];
    conf.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:conf];
    [root addConstraints:@[
        pin(conf, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 0, 1000),
        pin(conf, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 0, 1000),
        pin(conf, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 20, 1000),
        pin(conf, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 100, 1000),
        pin(conf, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 200, 1000),
    ]];
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(conf.frame.size.width, 150.0, 1.0, "conflict: finite symmetric compromise ~150");

    /* Tied optional priorities: two views split 200px equally. */
    SolverTestView *t1 = [[SolverTestView alloc] initWithFrame:NSZeroRect];
    SolverTestView *t2 = [[SolverTestView alloc] initWithFrame:NSZeroRect];
    t1.translatesAutoresizingMaskIntoConstraints = NO;
    t2.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:t1];
    [root addSubview:t2];
    [root addConstraints:@[
        pin(t1, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 0, 1000),
        pin(t2, NSLayoutAttributeLeading, NSLayoutRelationEqual, t1, NSLayoutAttributeTrailing, 1, 0, 1000),
        pin(t2, NSLayoutAttributeTrailing, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 200, 1000),
        pin(t1, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 0, 1000),
        pin(t2, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 0, 1000),
        pin(t1, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 20, 1000),
        pin(t2, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 20, 1000),
        pin(t1, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 150, 500),
        pin(t2, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 150, 500),
    ]];
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(t1.frame.size.width, 100.0, 0.5, "tied: t1.w == 100");
    check_near(t2.frame.size.width, 100.0, 0.5, "tied: t2.w == 100");

    /* Extreme constants and non-finite inputs (NaN / Inf) must not poison valid views or crash. */
    SolverTestView *ext = [[SolverTestView alloc] initWithFrame:NSMakeRect(10, 10, 40, 20)];
    ext.translatesAutoresizingMaskIntoConstraints = NO;
    ext.customIntrinsic = NSMakeSize(NAN, INFINITY);
    [root addSubview:ext];
    [root addConstraints:@[
        pin(ext, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 100000.0, 1000),
        pin(ext, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, NAN, 1000),
        pin(ext, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, INFINITY, 30.0, 1000),
    ]];
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(ext.frame.origin.x, 100000.0, 1.0, "extreme: large constant x=1e5");
    check(isfinite(ext.frame.size.width) && isfinite(ext.frame.size.height), "non-finite: finite output despite NaN/Inf");
    check_near(red.frame.size.width, 123.0, 0.5, "non-finite: unrelated sibling unaffected");
}

/* 3. Dynamic coupling/decoupling, constant reuse, cache invalidation, dealloc safety, reentrancy. */
static void test_dynamic_and_invalidation(void) {
    /* Build 32 views (>24 vars per axis -> exercises sparse LDL^T path AND plan cache). */
    SolverTestView *root = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600)];
    root.customFlipped = YES;
    NSMutableArray<SolverTestView *> *views = [NSMutableArray array];
    NSMutableArray<NSLayoutConstraint *> *padCons = [NSMutableArray array];
    for (int i = 0; i < 32; i++) {
        SolverTestView *v = [[SolverTestView alloc] initWithFrame:NSZeroRect];
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:v];
        [views addObject:v];
        NSLayoutConstraint *lx = (i == 0)
            ? pin(v, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 10, 1000)
            : pin(v, NSLayoutAttributeLeading, NSLayoutRelationEqual, views[i - 1], NSLayoutAttributeTrailing, 1, 5, 1000);
        [padCons addObject:lx];
        [root addConstraint:lx];
        [root addConstraint:pin(v, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 20, 1000)];
        [root addConstraint:pin(v, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 10 + i * 2, 1000)];
        [root addConstraint:pin(v, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 15, 1000)];
    }
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(views[31].frame.origin.x, 10.0 + 31.0 * 25.0, 0.5, "sparse: uncoupled chain last x");
    check_near(views[31].frame.size.height, 15.0, 0.5, "sparse: uncoupled height");

    /* Constant-only mutation (cache hit + factor reuse). */
    padCons[0].constant = 24.0;
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(views[0].frame.origin.x, 24.0, 0.5, "sparse reuse: first x updated to 24");
    check_near(views[31].frame.origin.x, 24.0 + 31.0 * 25.0, 0.5, "sparse reuse: chain shifted by +14");

    /* Couple X and Y dynamically via aspect ratio (width == 2 * height on views[15], removing its fixed height). */
    NSLayoutConstraint *couple = pin(views[15], NSLayoutAttributeHeight, NSLayoutRelationEqual, views[15], NSLayoutAttributeWidth, 2.0, 0.0, 1000);
    /* Override views[15] height by adding a required coupling after removing nothing? Better: use a fresh view with aspect ratio. */
    SolverTestView *ar = [[SolverTestView alloc] initWithFrame:NSZeroRect];
    ar.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:ar];
    NSLayoutConstraint *arW = pin(ar, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 50, 1000);
    NSLayoutConstraint *arCpl = pin(ar, NSLayoutAttributeHeight, NSLayoutRelationEqual, ar, NSLayoutAttributeWidth, 2.0, 0.0, 1000);
    [root addConstraints:@[
        pin(ar, NSLayoutAttributeLeading, NSLayoutRelationEqual, views[15], NSLayoutAttributeLeading, 1, 0, 1000),
        pin(ar, NSLayoutAttributeTop, NSLayoutRelationEqual, views[15], NSLayoutAttributeBottom, 1, 4, 1000),
        arW,
        arCpl,
    ]];
    (void)couple;
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(ar.frame.size.width, 50.0, 0.5, "dynamic couple: ar.w == 50");
    check_near(ar.frame.size.height, 100.0, 0.5, "dynamic couple: ar.h == 2 * ar.w == 100");

    /* Decouple X/Y and set independent height == 33. */
    [root removeConstraint:arCpl];
    [root addConstraint:pin(ar, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 33, 1000)];
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(ar.frame.size.height, 33.0, 0.5, "dynamic decouple: ar.h == 33");

    /* Subview removal + dealloc safety (ensure plan cache does not retain or dereference dead views). */
    @autoreleasepool {
        SolverTestView *ephemeral = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        for (int i = 0; i < 30; i++) {
            SolverTestView *c = [[SolverTestView alloc] initWithFrame:NSZeroRect];
            c.translatesAutoresizingMaskIntoConstraints = NO;
            [ephemeral addSubview:c];
            [ephemeral addConstraints:@[
                pin(c, NSLayoutAttributeLeading, NSLayoutRelationEqual, ephemeral, NSLayoutAttributeLeading, 1, i * 5, 1000),
                pin(c, NSLayoutAttributeTop, NSLayoutRelationEqual, ephemeral, NSLayoutAttributeTop, 1, i * 4, 1000),
                pin(c, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 10, 1000),
                pin(c, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 10, 1000),
            ]];
        }
        ephemeral.needsLayout = YES;
        [ephemeral layoutSubtreeIfNeeded];
    }
    /* Re-layout root after ephemeral root was deallocated. */
    padCons[0].constant = 12.0;
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    check_near(views[0].frame.origin.x, 12.0, 0.5, "dealloc safety: root layout succeeds after ephemeral dealloc");

    /* Reentrancy: -layout queries fittingSize (nested solve_once_ex) and updates a constraint. */
    __block int reentrantCalls = 0;
    __block NSSize nestedFit = NSZeroSize;
    __weak SolverTestView *weakRoot = root;
    views[0].onLayout = ^(SolverTestView *v) {
        (void)v;
        reentrantCalls++;
        if (reentrantCalls == 1) {
            nestedFit = [weakRoot fittingSize];
            arW.constant = 72.0;
            weakRoot.needsLayout = YES;
        }
    };
    views[0].needsLayout = YES;
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];
    [root layoutSubtreeIfNeeded];
    check(reentrantCalls >= 1 && isfinite(nestedFit.width) && nestedFit.width > 0, "reentrancy: nested fittingSize inside -layout");
    check_near(ar.frame.size.width, 72.0, 0.5, "reentrancy: constraint mutated in -layout applied");
    views[0].onLayout = nil;
}

/* 4. Embedded NSViewController preferredContentSize (small -> large -> small) on non-resizable & resizable windows. */
static void test_embedded_vc_preferred_content_size(void) {
    /* Non-resizable window: should grow AND shrink back cleanly with embedded VC preferredContentSize. */
    NSWindow *fixedWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 220, 160)
                                                     styleMask:NSWindowStyleMaskTitled
                                                       backing:NSBackingStoreBuffered
                                                         defer:NO];
    NSView *cv = fixedWin.contentView;
    SolverTestVC *vc = [[SolverTestVC alloc] init];
    vc.preferredContentSize = NSMakeSize(220, 160);
    [cv addSubview:vc.view];
    [cv addConstraints:@[
        pin(vc.view, NSLayoutAttributeLeading, NSLayoutRelationEqual, cv, NSLayoutAttributeLeading, 1, 0, 1000),
        pin(vc.view, NSLayoutAttributeTrailing, NSLayoutRelationEqual, cv, NSLayoutAttributeTrailing, 1, 0, 1000),
        pin(vc.view, NSLayoutAttributeTop, NSLayoutRelationEqual, cv, NSLayoutAttributeTop, 1, 0, 1000),
        pin(vc.view, NSLayoutAttributeBottom, NSLayoutRelationEqual, cv, NSLayoutAttributeBottom, 1, 0, 1000),
    ]];
    cv.needsLayout = YES;
    [cv layoutSubtreeIfNeeded];
    check_near(cv.frame.size.width, 220.0, 1.0, "vc small: width 220");
    check_near(cv.frame.size.height, 160.0, 1.0, "vc small: height 160");

    vc.preferredContentSize = NSMakeSize(460, 340);
    [cv layoutSubtreeIfNeeded];
    check_near(cv.frame.size.width, 460.0, 1.0, "vc large: width 460");
    check_near(cv.frame.size.height, 340.0, 1.0, "vc large: height 340");

    vc.preferredContentSize = NSMakeSize(200, 150);
    [cv layoutSubtreeIfNeeded];
    check_near(cv.frame.size.width, 200.0, 1.0, "vc shrink: width 200");
    check_near(cv.frame.size.height, 150.0, 1.0, "vc shrink: height 150");
    check(vc.willCount >= 3 && vc.didCount >= 3, "vc lifecycle: viewWillLayout and viewDidLayout fired");

    /* Resizable window: stayPriority (500) > preferredContentSize (400), so window resists shrinking to 220x160. */
    NSWindow *resWin = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 500, 400)
                                                   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskResizable)
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    NSView *rcv = resWin.contentView;
    SolverTestVC *rvc = [[SolverTestVC alloc] init];
    rvc.preferredContentSize = NSMakeSize(220, 160);
    [rcv addSubview:rvc.view];
    [rcv addConstraints:@[
        pin(rvc.view, NSLayoutAttributeLeading, NSLayoutRelationEqual, rcv, NSLayoutAttributeLeading, 1, 0, 1000),
        pin(rvc.view, NSLayoutAttributeTrailing, NSLayoutRelationEqual, rcv, NSLayoutAttributeTrailing, 1, 0, 1000),
        pin(rvc.view, NSLayoutAttributeTop, NSLayoutRelationEqual, rcv, NSLayoutAttributeTop, 1, 0, 1000),
        pin(rvc.view, NSLayoutAttributeBottom, NSLayoutRelationEqual, rcv, NSLayoutAttributeBottom, 1, 0, 1000),
    ]];
    rcv.needsLayout = YES;
    [rcv layoutSubtreeIfNeeded];
    check(rcv.frame.size.width >= 380.0 && rcv.frame.size.width <= 500.5, "resizable window: resists preferredContentSize width shrink");
    check(rcv.frame.size.height >= 300.0 && rcv.frame.size.height <= 400.5, "resizable window: resists preferredContentSize height shrink");
}

/* 5. Hit testing, flipped vs non-flipped geometry, and no unnecessary layout on clean subtree. */
static void test_hit_testing_and_no_spurious_layout(void) {
    for (int flipped = 0; flipped <= 1; flipped++) {
        SolverTestView *root = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
        root.customFlipped = flipped ? YES : NO;
        SolverTestView *child = [[SolverTestView alloc] initWithFrame:NSZeroRect];
        child.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:child];
        [root addConstraints:@[
            pin(child, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 40, 1000),
            pin(child, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 20, 1000),
            pin(child, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 80, 1000),
            pin(child, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 50, 1000),
        ]];
        root.needsLayout = YES;
        [root layoutSubtreeIfNeeded];
        double expectedY = flipped ? 20.0 : (200.0 - 20.0 - 50.0);
        check_near(child.frame.origin.x, 40.0, 0.5, flipped ? "flipped: child.x" : "unflipped: child.x");
        check_near(child.frame.origin.y, expectedY, 0.5, flipped ? "flipped: child.y" : "unflipped: child.y");

        NSPoint inside = [root convertPoint:NSMakePoint(NSMidX(child.frame), NSMidY(child.frame)) toView:nil];
        NSPoint outside = [root convertPoint:NSMakePoint(5.0, 5.0) toView:nil];
        check([root hitTest:inside] == child, flipped ? "flipped: hitTest inside" : "unflipped: hitTest inside");
        check([root hitTest:outside] == root, flipped ? "flipped: hitTest outside" : "unflipped: hitTest outside");

        /* Calling layoutSubtreeIfNeeded again when clean must be a strict no-op. */
        int before = root.layoutCount;
        [root layoutSubtreeIfNeeded];
        [root layoutSubtreeIfNeeded];
        check(root.layoutCount == before, flipped ? "flipped: clean layoutSubtreeIfNeeded is no-op" : "unflipped: clean layoutSubtreeIfNeeded is no-op");
    }
}

/* 6. Deterministic seeded random layout hierarchy verifying frames, required constraints, and hitTest. */
static uint64_t g_rng = 0x5eed6440cafe1234ULL;
static uint64_t next_rng(void) {
    uint64_t x = g_rng;
    x ^= x << 13; x ^= x >> 7; x ^= x << 17;
    return g_rng = x;
}

static void test_seeded_random_hierarchy(void) {
    const int ROWS = 10, COLS = 6; /* 60 views -> 240 vars (sparse path) */
    SolverTestView *root = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 900, 700)];
    root.customFlipped = YES;
    NSMutableArray<SolverTestView *> *cells = [NSMutableArray arrayWithCapacity:ROWS * COLS];
    double cellW[COLS], cellH[ROWS];
    for (int c = 0; c < COLS; c++) cellW[c] = 60.0 + (double)(next_rng() % 50);
    for (int r = 0; r < ROWS; r++) cellH[r] = 28.0 + (double)(next_rng() % 24);

    for (int r = 0; r < ROWS; r++) {
        for (int c = 0; c < COLS; c++) {
            SolverTestView *v = [[SolverTestView alloc] initWithFrame:NSZeroRect];
            v.translatesAutoresizingMaskIntoConstraints = NO;
            v.customIntrinsic = NSMakeSize(cellW[c], cellH[r]);
            [root addSubview:v];
            [cells addObject:v];
            if (c == 0) [root addConstraint:pin(v, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 10, 1000)];
            else [root addConstraint:pin(v, NSLayoutAttributeLeading, NSLayoutRelationEqual, cells[r * COLS + (c - 1)], NSLayoutAttributeTrailing, 1, 6, 1000)];
            if (r == 0) [root addConstraint:pin(v, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 10, 1000)];
            else [root addConstraint:pin(v, NSLayoutAttributeTop, NSLayoutRelationEqual, cells[(r - 1) * COLS + c], NSLayoutAttributeBottom, 1, 6, 1000)];
            /* Mix required width/height with inequality floor. */
            [root addConstraint:pin(v, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, cellW[c], 1000)];
            [root addConstraint:pin(v, NSLayoutAttributeHeight, NSLayoutRelationGreaterThanOrEqual, nil, NSLayoutAttributeNotAnAttribute, 1, cellH[r], 1000)];
        }
    }
    root.needsLayout = YES;
    [root layoutSubtreeIfNeeded];

    double expY = 10.0;
    for (int r = 0; r < ROWS; r++) {
        double expX = 10.0;
        for (int c = 0; c < COLS; c++) {
            SolverTestView *v = cells[r * COLS + c];
            NSRect f = v.frame;
            if (fabs(f.origin.x - expX) > 1.0 || fabs(f.origin.y - expY) > 1.0 ||
                fabs(f.size.width - cellW[c]) > 1.0 || f.size.height < cellH[r] - 1.0) {
                fprintf(stderr, "FAIL: seeded cell(%d,%d) frame=(%.1f,%.1f,%.1f,%.1f) exp=(%.1f,%.1f,%.1f,>=%.1f)\n",
                        r, c, f.origin.x, f.origin.y, f.size.width, f.size.height, expX, expY, cellW[c], cellH[r]);
                g_fail++;
            }
            NSPoint mid = [root convertPoint:NSMakePoint(NSMidX(f), NSMidY(f)) toView:nil];
            if ([root hitTest:mid] != v) {
                fprintf(stderr, "FAIL: seeded cell(%d,%d) hitTest mismatch\n", r, c);
                g_fail++;
            }
            expX += cellW[c] + 6.0;
        }
        expY += cellH[r] + 6.0;
    }
}

/* 7. Negative stress test (AUD2-01): concurrent/reentrant plan cache build + view dealloc. */
static volatile int g_cache_stress_fail = 0;

static void *plan_cache_worker(void *arg) {
    int tid = (int)(intptr_t)arg;
    for (int iter = 0; iter < 40; iter++) {
        @autoreleasepool {
            int count = (iter % 3 == 0) ? 10 : 4; /* mix sparse (>24 vars) and dense (<=24 vars) */
            SolverTestView *root = [[SolverTestView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
            root.customFlipped = YES;
            __block int reentered = 0;
            root.onLayout = ^(SolverTestView *v) {
                if (!reentered) {
                    reentered = 1;
                    NSSize fit = [v fittingSize];
                    if (!isfinite(fit.width) || !isfinite(fit.height) || fit.width < 0 || fit.height < 0)
                        __atomic_fetch_add(&g_cache_stress_fail, 1, __ATOMIC_RELAXED);
                }
            };
            SolverTestView *prev = nil;
            for (int i = 0; i < count; i++) {
                SolverTestView *c = [[SolverTestView alloc] initWithFrame:NSZeroRect];
                c.translatesAutoresizingMaskIntoConstraints = NO;
                c.customIntrinsic = NSMakeSize(20.0 + (double)((tid + i) % 15), 18.0);
                [root addSubview:c];
                if (!prev) {
                    [root addConstraint:pin(c, NSLayoutAttributeLeading, NSLayoutRelationEqual, root, NSLayoutAttributeLeading, 1, 4, 1000)];
                } else {
                    [root addConstraint:pin(c, NSLayoutAttributeLeading, NSLayoutRelationEqual, prev, NSLayoutAttributeTrailing, 1, 2, 1000)];
                }
                [root addConstraint:pin(c, NSLayoutAttributeTop, NSLayoutRelationEqual, root, NSLayoutAttributeTop, 1, 4, 1000)];
                [root addConstraint:pin(c, NSLayoutAttributeWidth, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 20.0 + (double)(i % 5), 1000)];
                [root addConstraint:pin(c, NSLayoutAttributeHeight, NSLayoutRelationEqual, nil, NSLayoutAttributeNotAnAttribute, 1, 18.0, 1000)];
                prev = c;
            }
            root.needsLayout = YES;
            [root layoutSubtreeIfNeeded];
            NSSize fit = [root fittingSize];
            if (!isfinite(fit.width) || !isfinite(fit.height))
                __atomic_fetch_add(&g_cache_stress_fail, 1, __ATOMIC_RELAXED);
            /* root and subviews dealloc at end of autoreleasepool, racing mw_layout_view_dealloc against plan_acquire */
        }
    }
    return NULL;
}

static void test_plan_cache_concurrent_stress(void) {
    g_cache_stress_fail = 0;
    pthread_t th[4];
    for (int i = 0; i < 4; i++) {
        check(pthread_create(&th[i], NULL, plan_cache_worker, (void *)(intptr_t)i) == 0,
              "plan cache stress thread create");
    }
    for (int i = 0; i < 4; i++) pthread_join(th[i], NULL);
    check(g_cache_stress_fail == 0, "plan cache concurrent build/dealloc stress");
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        test_exact_solutions();
        test_negative_and_extreme();
        test_dynamic_and_invalidation();
        test_embedded_vc_preferred_content_size();
        test_hit_testing_and_no_spurious_layout();
        test_seeded_random_hierarchy();
        test_plan_cache_concurrent_stress();
    }
    if (g_fail) {
        fprintf(stderr, "AUTOLAYOUT SOLVER FAIL (%d failures)\n", g_fail);
        return 1;
    }
    puts("AUTOLAYOUT SOLVER OK");
    return 0;
}
