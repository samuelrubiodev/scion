/* autolayout.m: visual format language, a window that takes the size its content needs, guides of the safe area,
   constraints that leave with a removed view, fittingSize, NSViewController lifecycle, NSToolbar host layout,
   NSTextField.bezelStyle, NSButton layouts, NSGridView column/row moves, and bidirectional Cocoa bindings. */
#import <AppKit/AppKit.h>
#import <objc/message.h>
@interface NSViewController (TestDecl) - (void)setChildViewControllers:(NSArray *)c; @end
@interface NSObject (TestToolbarDecl) - (instancetype)initWithItemIdentifier:(NSString *)i; - (instancetype)initWithIdentifier:(NSString *)i; @end
@interface NSGridView (TestMoveDecl) - (void)moveColumnAtIndex:(NSInteger)a toIndex:(NSInteger)b; @end
@interface NSTextField (TestBezelDecl) - (NSUInteger)bezelStyle; - (void)setBezelStyle:(NSUInteger)s; @end
static int fails;
#define CHECK(c) do { if (!(c)) { printf("FAIL %s (line %d)\n", #c, __LINE__); fails++; } } while (0)
@interface Grid : NSView @end @implementation Grid - (NSSize)intrinsicContentSize { return NSMakeSize(173, 150); } @end

@interface TestTabVC : NSViewController {
@public
    int willAppearCount, didAppearCount, willDisappearCount, didDisappearCount;
    CGFloat minWidth, minHeight;
}
- (instancetype)initWithTitle:(NSString *)t w:(CGFloat)w h:(CGFloat)h;
@end
@implementation TestTabVC
- (instancetype)initWithTitle:(NSString *)t w:(CGFloat)w h:(CGFloat)h {
    if ((self = [super init])) { self.title = t; minWidth = w; minHeight = h; }
    return self;
}
- (void)loadView {
    NSView *v = [[NSView alloc] initWithFrame:NSZeroRect];
    NSTextField *lbl = [NSTextField labelWithString:self.title ?: @"Tab"];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:lbl];
    [v addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-16-[lbl(>=w)]-16-|" options:0 metrics:@{@"w": @(minWidth)} views:@{@"lbl": lbl}]];
    [v addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-16-[lbl(>=h)]-16-|" options:0 metrics:@{@"h": @(minHeight)} views:@{@"lbl": lbl}]];
    self.view = v;
}
- (void)viewWillAppear { [super viewWillAppear]; willAppearCount++; }
- (void)viewDidAppear { [super viewDidAppear]; didAppearCount++; }
- (void)viewWillDisappear { [super viewWillDisappear]; willDisappearCount++; }
- (void)viewDidDisappear { [super viewDidDisappear]; didDisappearCount++; }
@end

@interface TestPrefsVC : NSViewController {
@public
    id toolbar;
    NSMutableArray *ids;
    int willAppearCount, didAppearCount, switchCount;
}
@end
@implementation TestPrefsVC
- (instancetype)init {
    if ((self = [super init])) {
        Class tbCls = NSClassFromString(@"NSToolbar");
        toolbar = [[tbCls alloc] initWithIdentifier:@"TestPrefsTB"];
        [toolbar performSelector:@selector(setDelegate:) withObject:self];
        ids = [NSMutableArray array];
    }
    return self;
}
- (void)loadView { self.view = [[NSView alloc] initWithFrame:NSZeroRect]; }
- (void)setChildViewControllers:(NSArray *)children {
    [super setChildViewControllers:children];
    [ids removeAllObjects];
    for (NSViewController *c in children) [ids addObject:c.title ?: @"Tab"];
    if (children.count) {
        NSViewController *first = children[0];
        NSSize fs = [first.view fittingSize];
        self.view.frame = NSMakeRect(0, 0, fs.width, fs.height);
        [self.view addSubview:first.view];
        first.view.frame = self.view.bounds;
        self.title = first.title;
    }
}
- (void)viewWillAppear { [super viewWillAppear]; willAppearCount++; }
- (void)viewDidAppear {
    [super viewDidAppear];
    didAppearCount++;
    if (!self.view.window.toolbar) {
        self.view.window.toolbar = toolbar;
        self.view.window.toolbarStyle = NSWindowToolbarStylePreference;
    }
}
- (NSArray *)toolbarDefaultItemIdentifiers:(id)tb { return ids; }
- (id)toolbar:(id)tb itemForItemIdentifier:(NSString *)ident willBeInsertedIntoToolbar:(BOOL)flag {
    Class itemCls = NSClassFromString(@"NSToolbarItem");
    id it = [[itemCls alloc] initWithItemIdentifier:ident];
    [it setValue:ident forKey:@"label"];
    ((void (*)(id, SEL, id))objc_msgSend)(it, @selector(setTarget:), self);
    ((void (*)(id, SEL, SEL))objc_msgSend)(it, @selector(setAction:), @selector(switchTab:));
    return it;
}
- (void)switchTab:(id)sender {
    NSString *ident = [sender valueForKey:@"itemIdentifier"];
    NSUInteger idx = [ids indexOfObject:ident];
    if (idx == NSNotFound || idx >= self.childViewControllers.count) return;
    switchCount++;
    NSViewController *next = self.childViewControllers[idx];
    for (NSView *sub in [self.view.subviews copy]) [sub removeFromSuperview];
    NSSize fs = [next.view fittingSize];
    NSRect nf = NSMakeRect(0, 0, fs.width, fs.height);
    NSRect wf = [self.view.window frameRectForContentRect:nf];
    [self.view.window setFrame:wf display:NO];
    next.view.frame = self.view.bounds;
    [self.view addSubview:next.view];
    self.view.window.title = next.title;
}
@end

@interface TestModel : NSObject
@property BOOL flagA, flagB;
@property NSInteger choice;
@property(copy) NSString *text;
@end
@implementation TestModel @end

@interface TestTextField : NSTextField @end
@implementation TestTextField
+ (Class)cellClass { return [NSTextFieldCell class]; }
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        /* 1. Original Auto Layout + safe area + removed view constraints */
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSZeroRect styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        NSView *root = w.contentView;
        root.additionalSafeAreaInsets = NSEdgeInsetsMake(10, 0, 0, 0);
        NSView *old = [[NSView alloc] init]; old.translatesAutoresizingMaskIntoConstraints = NO; [root addSubview:old];
        [root addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-(300)-[o(50)]" options:0 metrics:nil views:@{@"o": old}]];
        [old removeFromSuperview];   /* its constraints go with it */
        NSView *child = [[NSView alloc] init]; child.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:child];
        [root addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[c]|" options:0 metrics:nil views:@{@"c": child}]];
        [NSLayoutConstraint activateConstraints:@[[child.topAnchor constraintEqualToAnchor:root.safeAreaLayoutGuide.topAnchor],
                                                  [child.bottomAnchor constraintEqualToAnchor:root.bottomAnchor]]];
        Grid *g = [[Grid alloc] init]; g.translatesAutoresizingMaskIntoConstraints = NO; [child addSubview:g];
        NSTextField *l = [NSTextField labelWithString:@"Nov"]; l.translatesAutoresizingMaskIntoConstraints = NO; [child addSubview:l];
        NSDictionary *v = NSDictionaryOfVariableBindings(g, l);
        [child addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-pad-[g]-pad-|" options:0 metrics:@{@"pad": @2} views:v]];
        [child addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"V:|-[l]-(>=4@750)-[g]-5-|" options:NSLayoutFormatAlignAllLeft metrics:nil views:v]];
        [root layoutSubtreeIfNeeded];
        NSSize c = [w contentRectForFrameRect:w.frame].size;
        CHECK(fabs(c.width - 177) < 1.5);
        CHECK(c.height >= 150 + 5 + 4 + 10 + 8 && c.height < 230);
        CHECK(fabs(g.frame.origin.x - 2) < 1 && fabs(g.frame.size.width - 173) < 1.5);
        CHECK(fabs(l.frame.origin.x - g.frame.origin.x) < 1);   /* aligned left */
        CHECK(fabs(NSMaxY(child.frame) - (c.height - 10)) < 1); /* under the safe area's top inset */
        for (NSLayoutConstraint *k in root.constraints) CHECK(k.firstItem != old && k.secondItem != old);

        /* 2. NSTextField bezelStyle, cellClass, usesSingleLineMode, refusesFirstResponder */
        TestTextField *tf = [[TestTextField alloc] initWithFrame:NSMakeRect(0, 0, 120, 22)];
        CHECK([tf respondsToSelector:@selector(bezelStyle)]);
        CHECK([tf respondsToSelector:@selector(setBezelStyle:)]);
        CHECK([tf bezelStyle] == 0);
        NSSize sqSize = [tf intrinsicContentSize];
        [tf setBezelStyle:1]; /* NSTextFieldRoundedBezel */
        CHECK([tf bezelStyle] == 1);
        CHECK([tf.cell isKindOfClass:[NSTextFieldCell class]]);
        CHECK([(NSTextFieldCell *)tf.cell bezelStyle] == 1);
        NSSize rdSize = [tf intrinsicContentSize];
        CHECK(rdSize.width > sqSize.width);
        tf.usesSingleLineMode = YES;
        CHECK(tf.cell.usesSingleLineMode == YES);
        CHECK([tf acceptsFirstResponder] == YES);
        tf.refusesFirstResponder = YES;
        CHECK([tf acceptsFirstResponder] == NO);

        /* 3. NSButton help bezel & vertical NSImageBelow checkbox */
        NSButton *helpBtn = [NSButton buttonWithTitle:@"" target:nil action:NULL];
        helpBtn.bezelStyle = NSBezelStyleHelpButton;
        NSSize hs = [helpBtn intrinsicContentSize];
        CHECK(hs.width >= 20 && hs.height >= 20);
        NSButton *cb = [NSButton checkboxWithTitle:@"Mon" target:nil action:NULL];
        NSSize hcb = [cb intrinsicContentSize];
        cb.imagePosition = NSImageBelow;
        NSSize vcb = [cb intrinsicContentSize];
        CHECK(vcb.height > hcb.height);

        /* 4. NSGridView moveColumnAtIndex:toIndex: and wrapper fittingSize */
        NSButton *c0 = [NSButton checkboxWithTitle:@"Su" target:nil action:NULL];
        NSButton *c1 = [NSButton checkboxWithTitle:@"Mo" target:nil action:NULL];
        NSButton *c2 = [NSButton checkboxWithTitle:@"Tu" target:nil action:NULL];
        NSGridView *gv = [NSGridView gridViewWithViews:@[@[c0, c1, c2]]];
        CHECK([gv respondsToSelector:@selector(moveColumnAtIndex:toIndex:)]);
        [gv moveColumnAtIndex:0 toIndex:2];
        CHECK([[gv cellAtColumnIndex:0 rowIndex:0] contentView] == c1);
        CHECK([[gv cellAtColumnIndex:1 rowIndex:0] contentView] == c2);
        CHECK([[gv cellAtColumnIndex:2 rowIndex:0] contentView] == c0);
        NSView *wrapper = [[NSView alloc] initWithFrame:NSZeroRect];
        gv.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [wrapper addSubview:gv];
        NSSize wfs = [wrapper fittingSize];
        CHECK(wfs.width > 40 && wfs.height > 10);

        /* 5. Preferences window: fittingSize, NSViewController lifecycle, lazy NSToolbar, tab switching */
        TestPrefsVC *pvc = [[TestPrefsVC alloc] init];
        TestTabVC *t0 = [[TestTabVC alloc] initWithTitle:@"General" w:220 h:140];
        TestTabVC *t1 = [[TestTabVC alloc] initWithTitle:@"Appearance" w:220 h:200];
        [pvc setChildViewControllers:@[t0, t1]];
        CHECK([t0.view fittingSize].width >= 250 && [t0.view fittingSize].height >= 170);
        CHECK(pvc.view.frame.size.width >= 250 && pvc.view.frame.size.height >= 170);
        NSPanel *pw = [[NSPanel alloc] initWithContentRect:NSZeroRect
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
        pw.contentViewController = pvc;
        CHECK([pw.title isEqualToString:@"General"]);
        NSSize cBefore = [pw contentRectForFrameRect:pw.frame].size;
        CHECK(cBefore.width >= 250 && cBefore.height >= 170);
        [pw orderFront:nil];
        CHECK(pvc->willAppearCount == 1 && pvc->didAppearCount == 1);
        CHECK(t0->willAppearCount == 1 && t0->didAppearCount == 1);
        CHECK(pw.toolbar != nil);
        CHECK([[pw.toolbar performSelector:@selector(items)] count] == 2);
        NSSize cWithTB = [pw contentRectForFrameRect:pw.frame].size;
        CHECK(fabs(cWithTB.width - cBefore.width) < 2 && fabs(cWithTB.height - cBefore.height) < 2);
        NSArray *tbItems = [pw.toolbar performSelector:@selector(items)];
        [pvc switchTab:tbItems[1]];
        CHECK(pvc->switchCount == 1);
        CHECK(t0->willDisappearCount == 1 && t0->didDisappearCount == 1);
        CHECK(t1->willAppearCount == 1 && t1->didAppearCount == 1);
        CHECK([pw.title isEqualToString:@"Appearance"]);
        CHECK([pw contentRectForFrameRect:pw.frame].size.height >= 230);
        [pw close];
        CHECK(t1->willDisappearCount == 1 && t1->didDisappearCount == 1);

        /* 6. Cocoa Bindings: multi-predicate enabled, NSSegmentedControl selectedIndex, NSNullPlaceholder, bidirectional push */
        TestModel *m = [[TestModel alloc] init];
        m.flagA = YES; m.flagB = NO; m.choice = 1; m.text = nil;
        NSButton *bBtn = [NSButton checkboxWithTitle:@"Opt" target:nil action:NULL];
        [bBtn bind:NSEnabledBinding toObject:m withKeyPath:@"flagA" options:nil];
        [bBtn bind:@"enabled2" toObject:m withKeyPath:@"flagB" options:nil];
        CHECK(bBtn.isEnabled == NO);
        m.flagB = YES;
        CHECK(bBtn.isEnabled == YES);
        [bBtn bind:NSValueBinding toObject:m withKeyPath:@"flagA" options:nil];
        CHECK(bBtn.state == NSControlStateValueOn);
        [bBtn performClick:nil];
        CHECK(m.flagA == NO);

        NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithLabels:@[@"A", @"B", @"C"] trackingMode:NSSegmentSwitchTrackingSelectOne target:nil action:NULL];
        [seg bind:@"selectedIndex" toObject:m withKeyPath:@"choice" options:nil];
        CHECK(seg.selectedSegment == 1);
        m.choice = 2;
        CHECK(seg.selectedSegment == 2);

        NSTextField *btf = [NSTextField textFieldWithString:@""];
        [btf bind:NSValueBinding toObject:m withKeyPath:@"text" options:@{NSNullPlaceholderBindingOption: @"MMM d"}];
        CHECK([btf.stringValue isEqualToString:@""]);
        CHECK([btf.placeholderString isEqualToString:@"MMM d"]);
        [btf insertText:@"EEE"];
        CHECK([m.text isEqualToString:@"EEE"]);

        printf(fails ? "AUTOLAYOUT FAIL\n" : "AUTOLAYOUT OK\n");
    }
    return fails;
}
