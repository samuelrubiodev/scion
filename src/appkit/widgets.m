/* widgets.m — the rest of AppKit: colors, fonts, appearance, pasteboard, alerts, panels, controllers, Auto Layout objects
 * and the controls (drawn and interactive). Stack and grid views lay out their subviews; constraints are solved in layout.m. */
#import "internal.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

/* ======================================================================= NSColorSpace, NSColor */
@implementation NSColorSpace
#define CS(name) + (NSColorSpace *)name { static NSColorSpace *s; if (!s) s = [[NSColorSpace alloc] init]; return s; }
CS(sRGBColorSpace) CS(genericRGBColorSpace) CS(deviceRGBColorSpace) CS(displayP3ColorSpace) CS(extendedSRGBColorSpace)
#undef CS
- (CGColorSpaceRef)CGColorSpace { return CGColorSpaceCreateWithName(kCGColorSpaceSRGB); }
- (NSString *)localizedName { return @"sRGB IEC61966-2.1"; }
@end

@interface NSColor () { @public CGFloat _c[4]; CGColorRef _cg; } @end
@implementation NSColor
static NSColor *rgba(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
    NSColor *c = [[[NSColor alloc] init] autorelease];
    c->_c[0] = r; c->_c[1] = g; c->_c[2] = b; c->_c[3] = a;
    return c;
}
- (void)dealloc { if (_cg) CGColorRelease(_cg); [super dealloc]; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
+ (NSColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return rgba(r, g, b, a); }
+ (NSColor *)colorWithSRGBRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return rgba(r, g, b, a); }
+ (NSColor *)colorWithCalibratedRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return rgba(r, g, b, a); }
+ (NSColor *)colorWithDeviceRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return rgba(r, g, b, a); }
+ (NSColor *)colorWithDisplayP3Red:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return rgba(r, g, b, a); }
+ (NSColor *)colorWithWhite:(CGFloat)w alpha:(CGFloat)a { return rgba(w, w, w, a); }
+ (NSColor *)colorWithCalibratedWhite:(CGFloat)w alpha:(CGFloat)a { return rgba(w, w, w, a); }
+ (NSColor *)colorWithDeviceWhite:(CGFloat)w alpha:(CGFloat)a { return rgba(w, w, w, a); }
+ (NSColor *)colorWithGenericGamma22White:(CGFloat)w alpha:(CGFloat)a { return rgba(w, w, w, a); }
+ (NSColor *)colorWithHue:(CGFloat)h saturation:(CGFloat)s brightness:(CGFloat)v alpha:(CGFloat)a {
    h = fmod(h, 1) * 6; int i = (int)h; CGFloat f = h - i, p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f));
    switch (i) { case 0: return rgba(v, t, p, a); case 1: return rgba(q, v, p, a); case 2: return rgba(p, v, t, a);
                 case 3: return rgba(p, q, v, a); case 4: return rgba(t, p, v, a); default: return rgba(v, p, q, a); }
}
+ (NSColor *)colorWithCGColor:(CGColorRef)c {
    const CGFloat *k = CGColorGetComponents(c);
    size_t n = CGColorGetNumberOfComponents(c);
    return n >= 4 ? rgba(k[0], k[1], k[2], k[3]) : n == 2 ? rgba(k[0], k[0], k[0], k[1]) : rgba(0, 0, 0, 1);
}
+ (NSColor *)colorWithName:(NSString *)n dynamicProvider:(NSColor * (^)(NSAppearance *))p { return p([NSApp effectiveAppearance]); }
+ (NSColor *)colorWithPatternImage:(NSImage *)i { return rgba(0.5, 0.5, 0.5, 1); }
#define C(name, r, g, b, a) + (NSColor *)name { return rgba(r, g, b, a); }
C(blackColor, 0, 0, 0, 1) C(whiteColor, 1, 1, 1, 1) C(clearColor, 0, 0, 0, 0) C(redColor, 1, 0, 0, 1) C(greenColor, 0, 1, 0, 1)
C(blueColor, 0, 0, 1, 1) C(yellowColor, 1, 1, 0, 1) C(orangeColor, 1, 0.5, 0, 1) C(purpleColor, 0.5, 0, 0.5, 1) C(brownColor, 0.6, 0.4, 0.2, 1)
C(cyanColor, 0, 1, 1, 1) C(magentaColor, 1, 0, 1, 1) C(grayColor, 0.5, 0.5, 0.5, 1) C(lightGrayColor, 2 / 3., 2 / 3., 2 / 3., 1)
C(darkGrayColor, 1 / 3., 1 / 3., 1 / 3., 1)
/* system colors: the dark appearance */
C(systemRedColor, 1, 0.271, 0.227, 1) C(systemGreenColor, 0.196, 0.843, 0.294, 1) C(systemBlueColor, 0.039, 0.518, 1, 1)
C(systemOrangeColor, 1, 0.624, 0.039, 1) C(systemYellowColor, 1, 0.839, 0.039, 1) C(systemPinkColor, 1, 0.216, 0.373, 1)
C(systemPurpleColor, 0.749, 0.353, 0.949, 1) C(systemTealColor, 0.353, 0.784, 0.98, 1) C(systemIndigoColor, 0.369, 0.361, 0.902, 1)
C(systemBrownColor, 0.675, 0.557, 0.408, 1) C(systemGrayColor, 0.596, 0.596, 0.616, 1) C(systemMintColor, 0.4, 0.831, 0.812, 1)
C(systemCyanColor, 0.392, 0.824, 1, 1) C(labelColor, 1, 1, 1, 0.85) C(secondaryLabelColor, 1, 1, 1, 0.55) C(tertiaryLabelColor, 1, 1, 1, 0.25)
C(quaternaryLabelColor, 1, 1, 1, 0.1) C(textColor, 1, 1, 1, 1) C(textBackgroundColor, 0.118, 0.118, 0.118, 1)
C(systemFillColor, 0.47, 0.47, 0.50, 0.36) C(secondarySystemFillColor, 0.47, 0.47, 0.50, 0.32)
C(tertiarySystemFillColor, 0.46, 0.46, 0.50, 0.24) C(quaternarySystemFillColor, 0.46, 0.46, 0.50, 0.18)
C(windowBackgroundColor, 0.196, 0.196, 0.196, 1) C(controlColor, 1, 1, 1, 0.25) C(controlBackgroundColor, 0.118, 0.118, 0.118, 1)
C(controlTextColor, 1, 1, 1, 0.85) C(disabledControlTextColor, 1, 1, 1, 0.25) C(controlAccentColor, 0.039, 0.518, 1, 1)
C(selectedControlColor, 0, 0.345, 0.816, 1) C(selectedTextBackgroundColor, 0.247, 0.388, 0.545, 1) C(separatorColor, 1, 1, 1, 0.1)
C(gridColor, 0.102, 0.102, 0.102, 1) C(linkColor, 0.255, 0.612, 1, 1) C(placeholderTextColor, 1, 1, 1, 0.25)
C(underPageBackgroundColor, 0.157, 0.157, 0.157, 1) C(unemphasizedSelectedContentBackgroundColor, 0.275, 0.275, 0.275, 1)
C(selectedContentBackgroundColor, 0, 0.345, 0.816, 1) C(keyboardFocusIndicatorColor, 0.102, 0.663, 1, 0.5) C(headerTextColor, 1, 1, 1, 1)
C(shadowColor, 0, 0, 0, 1) C(highlightColor, 0.706, 0.706, 0.706, 1) C(windowFrameTextColor, 1, 1, 1, 0.85)
C(alternateSelectedControlTextColor, 1, 1, 1, 1) C(selectedMenuItemTextColor, 1, 1, 1, 1) C(findHighlightColor, 1, 1, 0, 1)
#undef C
- (CGFloat)redComponent { return _c[0]; }
- (CGFloat)greenComponent { return _c[1]; }
- (CGFloat)blueComponent { return _c[2]; }
- (CGFloat)alphaComponent { return _c[3]; }
- (CGFloat)whiteComponent { return (_c[0] + _c[1] + _c[2]) / 3; }
- (void)getHue:(CGFloat *)h saturation:(CGFloat *)s brightness:(CGFloat *)b alpha:(CGFloat *)a {
    CGFloat mx = fmax(_c[0], fmax(_c[1], _c[2])), mn = fmin(_c[0], fmin(_c[1], _c[2])), d = mx - mn, hh = 0;
    if (d > 0) hh = mx == _c[0] ? fmod((_c[1] - _c[2]) / d, 6) : mx == _c[1] ? (_c[2] - _c[0]) / d + 2 : (_c[0] - _c[1]) / d + 4;
    if (h) *h = hh < 0 ? hh / 6 + 1 : hh / 6;
    if (s) *s = mx > 0 ? d / mx : 0;
    if (b) *b = mx;
    if (a) *a = _c[3];
}
- (CGFloat)hueComponent { CGFloat h; [self getHue:&h saturation:0 brightness:0 alpha:0]; return h; }
- (CGFloat)saturationComponent { CGFloat s; [self getHue:0 saturation:&s brightness:0 alpha:0]; return s; }
- (CGFloat)brightnessComponent { CGFloat b; [self getHue:0 saturation:0 brightness:&b alpha:0]; return b; }
- (CGColorRef)CGColor { if (!_cg) _cg = CGColorCreateSRGB(_c[0], _c[1], _c[2], _c[3]); return _cg; }
- (NSColorSpace *)colorSpace { return [NSColorSpace sRGBColorSpace]; }
- (NSInteger)numberOfComponents { return 4; }
- (void)getRed:(CGFloat *)r green:(CGFloat *)g blue:(CGFloat *)b alpha:(CGFloat *)a { if (r) *r = _c[0]; if (g) *g = _c[1]; if (b) *b = _c[2]; if (a) *a = _c[3]; }
- (void)getComponents:(CGFloat *)c { memcpy(c, _c, sizeof _c); }
- (NSColor *)colorWithAlphaComponent:(CGFloat)a { return rgba(_c[0], _c[1], _c[2], a); }
- (NSColor *)colorUsingColorSpace:(NSColorSpace *)s { return self; }
- (NSColor *)colorUsingColorSpaceName:(NSString *)n { return self; }
- (NSColor *)blendedColorWithFraction:(CGFloat)f ofColor:(NSColor *)o {
    return rgba(_c[0] + (o->_c[0] - _c[0]) * f, _c[1] + (o->_c[1] - _c[1]) * f, _c[2] + (o->_c[2] - _c[2]) * f, _c[3] + (o->_c[3] - _c[3]) * f);
}
- (NSColor *)highlightWithLevel:(CGFloat)l { return [self blendedColorWithFraction:l ofColor:[NSColor whiteColor]]; }
- (NSColor *)shadowWithLevel:(CGFloat)l { return [self blendedColorWithFraction:l ofColor:[NSColor blackColor]]; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[NSColor class]] && !memcmp(_c, ((NSColor *)o)->_c, sizeof _c); }
- (NSUInteger)hash { return (NSUInteger)(_c[0] * 255) << 24 | (NSUInteger)(_c[1] * 255) << 16 | (NSUInteger)(_c[2] * 255) << 8 | (NSUInteger)(_c[3] * 255); }
- (NSString *)description { return [NSString stringWithFormat:@"sRGB %g %g %g %g", _c[0], _c[1], _c[2], _c[3]]; }
- (void)set { CGContextRef c = mw_cg(); CGContextSetRGBFillColor(c, _c[0], _c[1], _c[2], _c[3]); CGContextSetRGBStrokeColor(c, _c[0], _c[1], _c[2], _c[3]); }
- (void)setFill { CGContextSetRGBFillColor(mw_cg(), _c[0], _c[1], _c[2], _c[3]); }
- (void)setStroke { CGContextSetRGBStrokeColor(mw_cg(), _c[0], _c[1], _c[2], _c[3]); }
@end

/* ======================================================================= fonts */
/* a font descriptor is its attributes (a CTFontDescriptorRef too): name or family, size, traits */
NSFontDescriptorAttributeName const NSFontNameAttribute = @"NSFontNameAttribute", NSFontFamilyAttribute = @"NSFontFamilyAttribute",
    NSFontSizeAttribute = @"NSFontSizeAttribute", NSFontFaceAttribute = @"NSFontFaceAttribute", NSFontVisibleNameAttribute = @"NSFontVisibleNameAttribute",
    NSFontTraitsAttribute = @"NSCTFontTraitsAttribute", NSFontMatrixAttribute = @"NSFontMatrixAttribute",
    NSFontFixedAdvanceAttribute = @"NSCTFontFixedAdvanceAttribute";
NSFontDescriptorTraitKey const NSFontSymbolicTrait = @"NSCTFontSymbolicTrait", NSFontWeightTrait = @"NSCTFontWeightTrait",
    NSFontWidthTrait = @"NSCTFontProportionTrait", NSFontSlantTrait = @"NSCTFontSlantTrait";
@implementation NSFontDescriptor { NSDictionary *_attrs; }
+ (NSFontDescriptor *)fontDescriptorWithFontAttributes:(NSDictionary *)a { NSFontDescriptor *d = [[[self alloc] init] autorelease]; d->_attrs = [a ?: @{} copy]; return d; }
+ (NSFontDescriptor *)fontDescriptorWithName:(NSString *)n size:(CGFloat)s { return [self fontDescriptorWithFontAttributes:@{NSFontNameAttribute: n ?: @"Helvetica", NSFontSizeAttribute: @(s)}]; }
- (instancetype)initWithFontAttributes:(NSDictionary *)a { if ((self = [super init])) _attrs = [a ?: @{} copy]; return self; }
- (void)dealloc { [_attrs release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
- (NSDictionary *)fontAttributes { return _attrs ?: @{}; }
- (id)objectForKey:(NSString *)k { return _attrs[k]; }
- (CGFloat)pointSize { return [_attrs[NSFontSizeAttribute] doubleValue]; }
- (NSString *)postscriptName { return _attrs[NSFontNameAttribute]; }
- (uint32_t)symbolicTraits {
    uint32_t t = [_attrs[NSFontTraitsAttribute][NSFontSymbolicTrait] unsignedIntValue];
    NSString *n = _attrs[NSFontNameAttribute];
    if ([n rangeOfString:@"Bold"].location != NSNotFound) t |= 2;
    if ([n rangeOfString:@"Italic"].location != NSNotFound || [n rangeOfString:@"Oblique"].location != NSNotFound) t |= 1;
    return t;
}
- (NSFontDescriptor *)fontDescriptorByAddingAttributes:(NSDictionary *)a {
    NSMutableDictionary *m = [[_attrs mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
    [m addEntriesFromDictionary:a];
    return [NSFontDescriptor fontDescriptorWithFontAttributes:m];
}
- (NSFontDescriptor *)fontDescriptorWithSize:(CGFloat)s { return [self fontDescriptorByAddingAttributes:@{NSFontSizeAttribute: @(s)}]; }
- (NSFontDescriptor *)fontDescriptorWithFamily:(NSString *)f {
    NSMutableDictionary *m = [[_attrs mutableCopy] autorelease]; [m removeObjectForKey:NSFontNameAttribute]; m[NSFontFamilyAttribute] = f;
    return [NSFontDescriptor fontDescriptorWithFontAttributes:m];
}
- (NSFontDescriptor *)fontDescriptorWithSymbolicTraits:(uint32_t)t {
    NSMutableDictionary *traits = [[_attrs[NSFontTraitsAttribute] mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
    traits[NSFontSymbolicTrait] = @(t);
    return [self fontDescriptorByAddingAttributes:@{NSFontTraitsAttribute: traits}];
}
- (NSArray *)matchingFontDescriptorsWithMandatoryKeys:(NSSet *)k { return @[self]; }
- (NSFontDescriptor *)matchingFontDescriptorWithMandatoryKeys:(NSSet *)k { return self; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[NSFontDescriptor class]] && [[self fontAttributes] isEqual:[o fontAttributes]]; }
- (NSUInteger)hash { return [[self fontAttributes] hash]; }
@end
@interface NSFont () { @public CGFloat _size; NSFontWeight _weight; NSString *_name; BOOL _fixed; } @end
@implementation NSFont
static NSFont *font(NSString *name, CGFloat size, NSFontWeight w, BOOL fixed) {
    NSFont *f = [[[NSFont alloc] init] autorelease];
    f->_name = [name copy]; f->_size = size > 0 ? size : 13; f->_weight = w; f->_fixed = fixed;
    return f;
}
- (void)dealloc { [_name release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
+ (NSFont *)systemFontOfSize:(CGFloat)s { return font(@".AppleSystemUIFont", s, NSFontWeightRegular, NO); }
+ (NSFont *)systemFontOfSize:(CGFloat)s weight:(NSFontWeight)w { return font(@".AppleSystemUIFont", s, w, NO); }
/* text styles: macOS 14 sizes */
+ (NSFont *)preferredFontForTextStyle:(NSString *)st options:(NSDictionary *)o {
    static NSDictionary *sizes; if (!sizes) sizes = [@{NSFontTextStyleLargeTitle: @26, NSFontTextStyleTitle1: @22, NSFontTextStyleTitle2: @17, NSFontTextStyleTitle3: @15,
        NSFontTextStyleHeadline: @13, NSFontTextStyleSubheadline: @11, NSFontTextStyleBody: @13, NSFontTextStyleCallout: @12, NSFontTextStyleFootnote: @10,
        NSFontTextStyleCaption1: @10, NSFontTextStyleCaption2: @10} retain];
    CGFloat s = [sizes[st] doubleValue] ?: 13;
    return [st isEqualToString:NSFontTextStyleHeadline] ? [self boldSystemFontOfSize:s] : [self systemFontOfSize:s];
}
+ (NSFont *)preferredFontForTextStyle:(NSString *)st { return [self preferredFontForTextStyle:st options:@{}]; }
+ (NSFont *)boldSystemFontOfSize:(CGFloat)s { return font(@".AppleSystemUIFontBold", s, NSFontWeightBold, NO); }
+ (NSFont *)monospacedSystemFontOfSize:(CGFloat)s weight:(NSFontWeight)w { return font(@".AppleSystemUIFontMonospaced", s, w, YES); }
+ (NSFont *)monospacedDigitSystemFontOfSize:(CGFloat)s weight:(NSFontWeight)w { return font(@".AppleSystemUIFont", s, w, NO); }
+ (NSFont *)userFixedPitchFontOfSize:(CGFloat)s { return font(@"Menlo-Regular", s, NSFontWeightRegular, YES); }
+ (NSFont *)userFontOfSize:(CGFloat)s { return font(@"Helvetica", s, NSFontWeightRegular, NO); }
+ (NSFont *)labelFontOfSize:(CGFloat)s { return [self systemFontOfSize:s]; }
+ (NSFont *)menuFontOfSize:(CGFloat)s { return [self systemFontOfSize:s]; }
+ (NSFont *)messageFontOfSize:(CGFloat)s { return [self systemFontOfSize:s]; }
+ (NSFont *)controlContentFontOfSize:(CGFloat)s { return [self systemFontOfSize:s]; }
+ (NSFont *)fontWithName:(NSString *)n size:(CGFloat)s { return font(n, s, NSFontWeightRegular, [n rangeOfString:@"Mono"].location != NSNotFound || [n hasPrefix:@"Menlo"] || [n hasPrefix:@"Courier"]); }
/* the descriptor's name, else its family with its bold and italic traits ("Family-BoldItalic"), else the system font */
+ (NSFont *)fontWithDescriptor:(NSFontDescriptor *)d size:(CGFloat)s {
    CGFloat size = s ? s : d.pointSize;
    NSString *name = [d objectForKey:NSFontNameAttribute], *family = [d objectForKey:NSFontFamilyAttribute];
    uint32_t t = d.symbolicTraits;
    if (!name && family) name = (t & 3) ? [NSString stringWithFormat:@"%@-%@%@", family, (t & 2) ? @"Bold" : @"", (t & 1) ? @"Italic" : @""] : family;
    if (name && (t & 2) && [name rangeOfString:@"Bold"].location == NSNotFound && ![name hasPrefix:@"."]) name = [name stringByAppendingString:@"-Bold"];
    if (!name) return (t & 2) ? [self boldSystemFontOfSize:size] : [self systemFontOfSize:size];
    if ([name hasPrefix:@".AppleSystemUIFont"] && (t & 2)) return [self boldSystemFontOfSize:size];
    return [self fontWithName:name size:size];
}
+ (CGFloat)systemFontSize { return 13; }
+ (CGFloat)smallSystemFontSize { return 11; }
+ (CGFloat)labelFontSize { return 10; }
+ (CGFloat)systemFontSizeForControlSize:(NSControlSize)c { return c == NSControlSizeMini ? 9 : c == NSControlSizeSmall ? 11 : 13; }
- (CGFloat)pointSize { return _size; }
- (CGFloat)ascender { CGFloat a; mw_font_metrics(self, &a, NULL); return a; }
- (CGFloat)descender { CGFloat d; mw_font_metrics(self, NULL, &d); return -d; }
- (CGFloat)capHeight { return _size * 0.7; }
- (CGFloat)xHeight { return _size * 0.52; }
- (CGFloat)leading { return 0; }
- (CGFloat)underlinePosition { return -_size * 0.1; }
- (NSFontWeight)weight { return _weight; }
- (NSString *)fontName { return _name; }
- (NSString *)familyName { return _name; }
- (NSString *)displayName { return _name; }
- (NSFontDescriptor *)fontDescriptor { return [NSFontDescriptor fontDescriptorWithName:_name size:_size]; }
- (BOOL)isFixedPitch { return _fixed; }
- (NSRect)boundingRectForFont { return NSMakeRect(0, self.descender, _size, self.ascender - self.descender); }
- (CGFloat)defaultLineHeightForFont { return ceil(self.ascender - self.descender); }
@end

/* ======================================================================= appearance */
@implementation NSAppearance { NSString *_name; }
static NSAppearance *g_current;
+ (NSAppearance *)appearanceNamed:(NSAppearanceName)n {
    static NSMutableDictionary *all;
    if (!all) all = [[NSMutableDictionary alloc] init];
    NSAppearance *a = all[n];
    if (!a) { a = [[[NSAppearance alloc] init] autorelease]; a->_name = [n copy]; all[n] = a; }
    return a;
}
+ (NSAppearance *)currentAppearance { return g_current ? g_current : [NSApp effectiveAppearance]; }
+ (void)setCurrentAppearance:(NSAppearance *)a { [a retain]; [g_current release]; g_current = a; }
+ (NSAppearance *)currentDrawingAppearance { return [self currentAppearance]; }
- (NSAppearanceName)name { return _name; }
- (NSAppearanceName)bestMatchFromAppearancesWithNames:(NSArray *)names {
    if ([names containsObject:_name]) return _name;
    BOOL dark = [_name rangeOfString:@"Dark"].location != NSNotFound;
    for (NSString *n in names) if (([n rangeOfString:@"Dark"].location != NSNotFound) == dark) return n;
    return nil;
}
- (void)performAsCurrentDrawingAppearance:(void (^)(void))b { b(); }
@end
@implementation NSShadow
- (void)dealloc { [_shadowColor release]; [super dealloc]; }
- (void)set { }
@end
@interface NSParagraphStyle (MW) - (void)_mwCopyFrom:(NSParagraphStyle *)p; @end
@implementation NSTextTab { NSTextAlignment _a; CGFloat _l; NSDictionary *_o; }
- (instancetype)initWithTextAlignment:(NSTextAlignment)a location:(CGFloat)l options:(NSDictionary *)o { _a = a; _l = l; _o = [o copy]; return self; }
- (void)dealloc { [_o release]; [super dealloc]; }
- (id)copyWithZone:(NSZone *)z { return [self retain]; }
- (NSTextAlignment)alignment { return _a; } - (CGFloat)location { return _l; } - (NSDictionary *)options { return _o ?: @{}; }
@end
@implementation NSParagraphStyle
+ (NSParagraphStyle *)defaultParagraphStyle { static NSParagraphStyle *p; if (!p) p = [[NSParagraphStyle alloc] init]; return p; }
- (instancetype)init { if ((self = [super init])) { _alignment = NSTextAlignmentNatural; _lineBreakMode = NSLineBreakByWordWrapping; _baseWritingDirection = -1; } return self; }
- (void)dealloc { [_tabStops release]; [super dealloc]; }
- (NSTextAlignment)alignment { return _alignment; }
- (NSLineBreakMode)lineBreakMode { return _lineBreakMode; }
- (CGFloat)lineSpacing { return _lineSpacing; } - (CGFloat)paragraphSpacing { return _paragraphSpacing; } - (CGFloat)paragraphSpacingBefore { return _paragraphSpacingBefore; }
- (CGFloat)headIndent { return _headIndent; } - (CGFloat)tailIndent { return _tailIndent; } - (CGFloat)firstLineHeadIndent { return _firstLineHeadIndent; }
- (CGFloat)minimumLineHeight { return _minimumLineHeight; } - (CGFloat)maximumLineHeight { return _maximumLineHeight; }
- (CGFloat)lineHeightMultiple { return _lineHeightMultiple; } - (CGFloat)hyphenationFactor { return _hyphenationFactor; } - (CGFloat)defaultTabInterval { return _defaultTabInterval; }
- (NSInteger)baseWritingDirection { return _baseWritingDirection; } - (NSInteger)lineBreakStrategy { return _lineBreakStrategy; }
- (NSArray *)tabStops { return _tabStops ?: @[]; }
- (BOOL)allowsDefaultTighteningForTruncation { return _allowsDefaultTighteningForTruncation; }
- (void)_mwCopyFrom:(NSParagraphStyle *)p {
    _alignment = p->_alignment; _lineBreakMode = p->_lineBreakMode; _baseWritingDirection = p->_baseWritingDirection; _lineBreakStrategy = p->_lineBreakStrategy;
    _lineSpacing = p->_lineSpacing; _paragraphSpacing = p->_paragraphSpacing; _paragraphSpacingBefore = p->_paragraphSpacingBefore; _headIndent = p->_headIndent;
    _tailIndent = p->_tailIndent; _firstLineHeadIndent = p->_firstLineHeadIndent; _minimumLineHeight = p->_minimumLineHeight; _maximumLineHeight = p->_maximumLineHeight;
    _lineHeightMultiple = p->_lineHeightMultiple; _hyphenationFactor = p->_hyphenationFactor; _defaultTabInterval = p->_defaultTabInterval;
    [_tabStops release]; _tabStops = [p->_tabStops copy]; _allowsDefaultTighteningForTruncation = p->_allowsDefaultTighteningForTruncation;
}
- (id)copyWithZone:(NSZone *)z { if ([self class] == [NSParagraphStyle class]) return [self retain]; NSParagraphStyle *p = [[NSParagraphStyle alloc] init]; [p _mwCopyFrom:self]; return p; }
- (id)mutableCopyWithZone:(NSZone *)z { NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init]; [p _mwCopyFrom:self]; return p; }
@end
@implementation NSMutableParagraphStyle
@dynamic alignment, lineBreakMode, lineSpacing, paragraphSpacing, paragraphSpacingBefore, headIndent, tailIndent, firstLineHeadIndent,
    minimumLineHeight, maximumLineHeight, lineHeightMultiple, hyphenationFactor, defaultTabInterval, baseWritingDirection, lineBreakStrategy, tabStops,
    allowsDefaultTighteningForTruncation;
- (void)setAlignment:(NSTextAlignment)a { _alignment = a; } - (void)setLineBreakMode:(NSLineBreakMode)m { _lineBreakMode = m; }
- (void)setLineSpacing:(CGFloat)v { _lineSpacing = v; } - (void)setParagraphSpacing:(CGFloat)v { _paragraphSpacing = v; }
- (void)setParagraphSpacingBefore:(CGFloat)v { _paragraphSpacingBefore = v; } - (void)setHeadIndent:(CGFloat)v { _headIndent = v; }
- (void)setTailIndent:(CGFloat)v { _tailIndent = v; } - (void)setFirstLineHeadIndent:(CGFloat)v { _firstLineHeadIndent = v; }
- (void)setMinimumLineHeight:(CGFloat)v { _minimumLineHeight = v; } - (void)setMaximumLineHeight:(CGFloat)v { _maximumLineHeight = v; }
- (void)setLineHeightMultiple:(CGFloat)v { _lineHeightMultiple = v; } - (void)setHyphenationFactor:(CGFloat)v { _hyphenationFactor = v; }
- (void)setDefaultTabInterval:(CGFloat)v { _defaultTabInterval = v; } - (void)setBaseWritingDirection:(NSInteger)v { _baseWritingDirection = v; }
- (void)setLineBreakStrategy:(NSInteger)v { _lineBreakStrategy = v; } - (void)setTabStops:(NSArray *)t { [_tabStops release]; _tabStops = [t copy]; }
- (void)setAllowsDefaultTighteningForTruncation:(BOOL)f { _allowsDefaultTighteningForTruncation = f; }
- (void)setParagraphStyle:(NSParagraphStyle *)p { [self _mwCopyFrom:p]; }
- (void)addTabStop:(NSTextTab *)t { self.tabStops = [self.tabStops arrayByAddingObject:t]; }
- (void)removeTabStop:(NSTextTab *)t { NSMutableArray *a = [[self.tabStops mutableCopy] autorelease]; [a removeObject:t]; self.tabStops = a; }
- (id)copyWithZone:(NSZone *)z { NSParagraphStyle *p = [[NSParagraphStyle alloc] init]; [p _mwCopyFrom:self]; return p; }
@end
/* ======================================================================= NSPasteboard (the Windows clipboard, text only) */
@implementation NSPasteboard { NSInteger _changes; }
+ (NSPasteboard *)generalPasteboard { static NSPasteboard *p; if (!p) p = [[self alloc] init]; return p; }
- (NSArray *)types { return @[NSPasteboardTypeString]; }
- (NSInteger)changeCount { return _changes; }
- (NSInteger)clearContents { ui(UI_CLIPBOARD, 1, U(""), 0, 0, 0); return ++_changes; }
- (NSInteger)declareTypes:(NSArray *)t owner:(id)o { return ++_changes; }
static BOOL is_text(NSString *t) { return [t isEqualToString:NSPasteboardTypeString] || [t isEqualToString:NSStringPboardType] || [t isEqualToString:@"public.plain-text"]; }
- (BOOL)setString:(NSString *)s forType:(NSPasteboardType)t {
    if (!is_text(t)) return NO;
    ui(UI_CLIPBOARD, 1, U([s UTF8String]), 0, 0, 0);
    _changes++;
    return YES;
}
- (BOOL)setData:(NSData *)d forType:(NSPasteboardType)t {
    if (!is_text(t)) return NO;
    NSString *s = [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease];
    return s ? [self setString:s forType:t] : NO;
}
- (NSString *)stringForType:(NSPasteboardType)t {
    if (!is_text(t)) return nil;
    char *p = (char *)(uintptr_t)ui(UI_CLIPBOARD, 0, 0, 0, 0, 0);
    if (!p) return nil;
    NSString *s = [NSString stringWithUTF8String:p];
    ui(UI_FREE, U(p), 0, 0, 0, 0);
    return s;
}
- (NSData *)dataForType:(NSPasteboardType)t { return [[self stringForType:t] dataUsingEncoding:NSUTF8StringEncoding]; }
- (BOOL)writeObjects:(NSArray *)o {
    for (id x in o) {
        if ([x isKindOfClass:[NSString class]]) return [self setString:x forType:NSPasteboardTypeString];
        if ([x isKindOfClass:[NSPasteboardItem class]]) {
            NSString *s = [x stringForType:NSPasteboardTypeString] ?: [x stringForType:NSStringPboardType] ?: [x stringForType:@"public.plain-text"];
            if (s) return [self setString:s forType:NSPasteboardTypeString];
        }
    }
    return NO;
}
- (NSArray *)readObjectsForClasses:(NSArray *)c options:(NSDictionary *)o { NSString *s = [self stringForType:NSPasteboardTypeString]; return s ? @[s] : @[]; }
- (NSPasteboardType)availableTypeFromArray:(NSArray *)t { for (NSString *x in t) if (is_text(x) && [self stringForType:x]) return x; return nil; }
- (BOOL)canReadObjectForClasses:(NSArray *)c options:(NSDictionary *)o { return [self stringForType:NSPasteboardTypeString] != nil; }
@end
@implementation NSPasteboardItem { NSMutableDictionary *_data; NSMutableArray *_types; }
- (instancetype)init { if ((self = [super init])) { _data = [[NSMutableDictionary alloc] init]; _types = [[NSMutableArray alloc] init]; } return self; }
- (void)dealloc { [_data release]; [_types release]; [super dealloc]; }
- (NSArray<NSPasteboardType> *)types { return [[_types copy] autorelease]; }
- (BOOL)setData:(NSData *)d forType:(NSPasteboardType)t {
    if (!t || !d) return NO;
    if (![_types containsObject:t]) [_types addObject:t];
    _data[t] = [[d copy] autorelease];
    return YES;
}
- (BOOL)setString:(NSString *)s forType:(NSPasteboardType)t {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    return d ? [self setData:d forType:t] : NO;
}
- (BOOL)setPropertyList:(id)p forType:(NSPasteboardType)t {
    NSData *d = p ? [NSPropertyListSerialization dataWithPropertyList:p format:NSPropertyListXMLFormat_v1_0 options:0 error:NULL] : nil;
    return d ? [self setData:d forType:t] : NO;
}
- (NSData *)dataForType:(NSPasteboardType)t { return t ? _data[t] : nil; }
- (NSString *)stringForType:(NSPasteboardType)t {
    NSData *d = [self dataForType:t];
    return d ? [[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] autorelease] : nil;
}
- (id)propertyListForType:(NSPasteboardType)t {
    NSData *d = [self dataForType:t];
    return d ? [NSPropertyListSerialization propertyListWithData:d options:0 format:NULL error:NULL] : nil;
}
- (NSPasteboardType)availableTypeFromArray:(NSArray<NSPasteboardType> *)ts {
    for (NSPasteboardType t in ts) if (_data[t]) return t;
    return nil;
}
@end

/* ======================================================================= NSAlert (a Windows message box), panels */
@implementation NSAlert { NSMutableArray *_btns; }
@synthesize delegate = _mwDelegate, helpAnchor = _mwHelpAnchor;
+ (NSAlert *)alertWithError:(NSError *)e {
    NSAlert *a = [[[self alloc] init] autorelease];
    a.messageText = e.localizedDescription ? e.localizedDescription : @"Error";
    a.alertStyle = NSAlertStyleCritical;
    return a;
}
- (instancetype)init { if ((self = [super init])) { _btns = [[NSMutableArray alloc] init]; _messageText = @""; _informativeText = @""; } return self; }
- (void)dealloc { [_btns release]; [_messageText release]; [_informativeText release]; [_icon release]; [_accessoryView release]; [super dealloc]; }
- (NSArray *)buttons { return [[_btns copy] autorelease]; }
- (NSButton *)addButtonWithTitle:(NSString *)t { NSButton *b = [NSButton buttonWithTitle:t target:nil action:NULL]; b.tag = NSAlertFirstButtonReturn + (NSInteger)[_btns count]; [_btns addObject:b]; return b; }
- (NSButton *)suppressionButton { return nil; }
- (NSWindow *)window { return nil; }
- (void)layout { }
- (NSModalResponse)runModal {
    int style = _alertStyle == NSAlertStyleCritical ? 2 : _alertStyle == NSAlertStyleWarning ? 1 : 0;
    NSUInteger n = [_btns count] ? [_btns count] : 1;
    /* ponytail: Windows button captions (OK / Yes, No, Cancel), not the app's titles */
    int64_t r = ui(UI_ALERT, U([_messageText UTF8String]), U([_informativeText UTF8String]), (uint64_t)style, n > 3 ? 3 : n, 0);
    return NSAlertFirstButtonReturn + r;
}
- (void)beginSheetModalForWindow:(NSWindow *)w completionHandler:(void (^)(NSModalResponse))h { NSModalResponse r = [self runModal]; if (h) h(r); }
@end
/* the Windows file dialogs (IFileOpenDialog / IFileSaveDialog), modal on the host */
@interface NSObject (MWUTType) - (NSString *)preferredFilenameExtension; @end
@implementation NSSavePanel { @protected NSURL *_url; NSMutableArray *_urls; }
- (instancetype)init {
    struct objc_super sup = {self, [NSResponder class]}; /* a panel needs no window of its own */
    self = ((id (*)(struct objc_super *, SEL))objc_msgSendSuper)(&sup, @selector(init));
    if (self) { _canCreateDirectories = YES; _urls = [[NSMutableArray alloc] init]; }
    return self;
}
+ (NSSavePanel *)savePanel { return [[[self alloc] init] autorelease]; }
- (void)dealloc {
    [_url release]; [_urls release]; [_directoryURL release]; [_nameFieldStringValue release]; [_message release]; [_prompt release];
    [_allowedFileTypes release]; [_allowedContentTypes release];
    [super dealloc];
}
- (NSURL *)URL { return _url; }
- (uint32_t)_mwFlags { return UI_FD_SAVE | (_canCreateDirectories ? UI_FD_CREATE_DIRS : 0) | (_showsHiddenFiles ? UI_FD_HIDDEN : 0); }
- (NSModalResponse)_mwRun:(NSWindow *)owner {
    NSMutableArray *ext = [NSMutableArray array];
    for (NSString *t in _allowedFileTypes) [ext addObject:[t hasPrefix:@"."] ? [t substringFromIndex:1] : t];
    for (id t in _allowedContentTypes) if ([t respondsToSelector:@selector(preferredFilenameExtension)] && [t preferredFilenameExtension]) [ext addObject:[t preferredFilenameExtension]];
    NSString *types = [ext count] ? [ext componentsJoinedByString:@";"] : nil;
    NSString *title = self.message.length ? self.message : self.title;
    MwFileDialog d = {[self _mwFlags], owner ? [owner _mwId] : [[NSApp keyWindow] _mwId], [title UTF8String], [_prompt UTF8String],
                      [_directoryURL.path UTF8String], [_nameFieldStringValue UTF8String], [types UTF8String]};
    char *r = (char *)(uintptr_t)ui(UI_FILE_DIALOG, U(&d), 0, 0, 0, 0);
    [_urls removeAllObjects]; [_url release]; _url = nil;
    if (!r) return NSModalResponseCancel;
    for (NSString *line in [[NSString stringWithUTF8String:r] componentsSeparatedByString:@"\n"])
        if ([line length]) [_urls addObject:[NSURL fileURLWithPath:line]];
    ui(UI_FREE, U(r), 0, 0, 0, 0);
    _url = [[_urls firstObject] retain];
    return _url ? NSModalResponseOK : NSModalResponseCancel;
}
- (NSModalResponse)runModal { return [self _mwRun:nil]; }
- (NSInteger)runModalForDirectory:(NSString *)d file:(NSString *)f { self.directoryURL = d ? [NSURL fileURLWithPath:d] : nil; self.nameFieldStringValue = f; return [self runModal]; }
/* the dialog is modal on Windows: the handler runs right after, on the next pass of the main loop */
- (void)beginWithCompletionHandler:(void (^)(NSModalResponse))h { [self beginSheetModalForWindow:nil completionHandler:h]; }
- (void)beginSheetModalForWindow:(NSWindow *)w completionHandler:(void (^)(NSModalResponse))h {
    NSModalResponse r = [self _mwRun:w];
    if (!h) return;
    void (^c)(NSModalResponse) = [h copy];
    [self retain];
    dispatch_async(dispatch_get_main_queue(), ^{ c(r); [c release]; [self release]; });
}
@end
@implementation NSOpenPanel
+ (NSOpenPanel *)openPanel { NSOpenPanel *p = [[[self alloc] init] autorelease]; p.canChooseFiles = YES; return p; }
- (NSArray *)URLs { return [[_urls copy] autorelease]; }
- (uint32_t)_mwFlags {
    return (_canChooseFiles ? UI_FD_FILES : 0) | (_canChooseDirectories ? UI_FD_DIRS : 0) | (_allowsMultipleSelection ? UI_FD_MULTIPLE : 0)
         | (self.showsHiddenFiles ? UI_FD_HIDDEN : 0);
}
@end

/* ======================================================================= controllers */
@interface _MWChildControllers : NSObject { @public NSMutableArray *items; } @end
@implementation _MWChildControllers
- (instancetype)init { if ((self = [super init])) items = [[NSMutableArray alloc] init]; return self; }
- (void)dealloc {
    for (id c in items) objc_setAssociatedObject(c, "mw_parent", nil, OBJC_ASSOCIATION_ASSIGN);
    [items release];
    [super dealloc];
}
@end

#define VC_UI_DIAG(fmt, ...) do { if (mw_ui_diag_enabled()) fprintf(stderr, "[scion-ui-diag] " fmt "\n", ##__VA_ARGS__); } while (0)

@implementation NSViewController
@synthesize view = _view, preferredContentSize = _preferredContentSize;
- (instancetype)initWithNibName:(NSString *)n bundle:(NSBundle *)b { if ((self = [super init])) { _nibName = [n copy]; _nibBundle = [b retain]; } return self; }
- (instancetype)init { return [self initWithNibName:nil bundle:nil]; }
- (void)dealloc {
    if (_view && objc_getAssociatedObject(_view, "mw_vc") == self) {
        objc_setAssociatedObject(_view, "mw_vc", nil, OBJC_ASSOCIATION_ASSIGN);
    }
    [_view release]; [_title release]; [_representedObject release]; [_nibName release]; [_nibBundle release];
    [super dealloc];
}
- (NSView *)view {
    if (!_view) {
        [self loadView];
        if (_view && objc_getAssociatedObject(_view, "mw_vc") != self) {
            objc_setAssociatedObject(_view, "mw_vc", self, OBJC_ASSOCIATION_ASSIGN);
        }
        [self viewDidLoad];
    } else if (objc_getAssociatedObject(_view, "mw_vc") != self) {
        objc_setAssociatedObject(_view, "mw_vc", self, OBJC_ASSOCIATION_ASSIGN);
    }
    return _view;
}
- (void)setView:(NSView *)v {
    if (_view && objc_getAssociatedObject(_view, "mw_vc") == self) {
        objc_setAssociatedObject(_view, "mw_vc", nil, OBJC_ASSOCIATION_ASSIGN);
    }
    [v retain]; [_view release]; _view = v;
    if (_view) objc_setAssociatedObject(_view, "mw_vc", self, OBJC_ASSOCIATION_ASSIGN);
}
- (BOOL)isViewLoaded { return _view != nil; }
/* a popover follows its content controller's preferred size (NSHostingController keeps it up to date) */
- (NSSize)preferredContentSize { return _preferredContentSize; }
- (void)setPreferredContentSize:(NSSize)s {
    NSSize old = _preferredContentSize;
    _preferredContentSize = s;
    id pop = objc_getAssociatedObject(self, "mw_popover");
    if (pop) [pop performSelector:@selector(_mwContentSizeChanged)];
    if (_view && (fabs(old.width - s.width) > 1e-4 || fabs(old.height - s.height) > 1e-4)) {
        _view.needsLayout = YES;
        if (_view.superview) _view.superview.needsLayout = YES;
    }
}
- (void)loadView {
    /* the named nib, or one named after the class (and without its "Controller" suffix), with the controller as File's Owner */
    NSBundle *b = _nibBundle ? _nibBundle : [NSBundle bundleForClass:[self class]];
    NSString *n = _nibName, *cn = NSStringFromClass([self class]);
    if (!n && [cn rangeOfString:@"."].location != NSNotFound) cn = [cn pathExtension]; /* Swift: Module.Class */
    if (!n && [b pathForResource:cn ofType:@"nib"]) n = cn;
    if (!n && [cn hasSuffix:@"Controller"] && [b pathForResource:[cn substringToIndex:[cn length] - 10] ofType:@"nib"]) n = [cn substringToIndex:[cn length] - 10];
    if (n) [b loadNibNamed:n owner:self topLevelObjects:NULL];
    if (!_view) _view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 270)];
}
- (void)viewDidLoad { } - (void)viewWillAppear { } - (void)viewDidAppear { } - (void)viewWillDisappear { } - (void)viewDidDisappear { }
- (void)viewWillLayout { } - (void)viewDidLayout { } - (void)updateViewConstraints { }
- (BOOL)_mwIsAppeared {
    return [objc_getAssociatedObject(self, "mw_appeared") boolValue];
}
- (void)_mwNotifyWillAppear {
    if ([self _mwIsAppeared]) return;
    VC_UI_DIAG("VC viewWillAppear: %s", class_getName([self class]));
    [self viewWillAppear];
    NSView *myView = _view;
    for (NSViewController *c in [self childViewControllers]) {
        if (c->_view && myView && [c->_view isDescendantOf:myView]) [c _mwNotifyWillAppear];
    }
}
- (void)_mwNotifyDidAppear {
    if ([self _mwIsAppeared]) return;
    objc_setAssociatedObject(self, "mw_appeared", @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    VC_UI_DIAG("VC viewDidAppear: %s", class_getName([self class]));
    [self viewDidAppear];
    NSView *myView = _view;
    for (NSViewController *c in [self childViewControllers]) {
        if (c->_view && myView && [c->_view isDescendantOf:myView]) [c _mwNotifyDidAppear];
    }
}
- (void)_mwNotifyWillDisappear {
    if (![self _mwIsAppeared]) return;
    VC_UI_DIAG("VC viewWillDisappear: %s", class_getName([self class]));
    [self viewWillDisappear];
    for (NSViewController *c in [self childViewControllers]) [c _mwNotifyWillDisappear];
}
- (void)_mwNotifyDidDisappear {
    if (![self _mwIsAppeared]) return;
    objc_setAssociatedObject(self, "mw_appeared", @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    VC_UI_DIAG("VC viewDidDisappear: %s", class_getName([self class]));
    [self viewDidDisappear];
    for (NSViewController *c in [self childViewControllers]) [c _mwNotifyDidDisappear];
}
- (NSMutableArray *)_mwChildren:(BOOL)create {
    _MWChildControllers *box = objc_getAssociatedObject(self, "mw_children");
    if (!box && create) {
        box = [[[_MWChildControllers alloc] init] autorelease];
        objc_setAssociatedObject(self, "mw_children", box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return box ? box->items : nil;
}
- (NSArray *)childViewControllers {
    NSMutableArray *a = [self _mwChildren:NO];
    return a ? [[a copy] autorelease] : @[];
}
- (void)setChildViewControllers:(NSArray *)children {
    NSMutableArray *a = [self _mwChildren:NO];
    while ([a count]) [self removeChildViewControllerAtIndex:(NSInteger)[a count] - 1];
    for (NSViewController *c in children) [self addChildViewController:c];
}
- (NSViewController *)parentViewController {
    return objc_getAssociatedObject(self, "mw_parent");
}
- (void)insertChildViewController:(NSViewController *)c atIndex:(NSInteger)i {
    if (!c || c == self) return;
    if ([c parentViewController]) [c removeFromParentViewController];
    NSMutableArray *a = [self _mwChildren:YES];
    NSUInteger idx = i < 0 ? 0 : (NSUInteger)i > [a count] ? [a count] : (NSUInteger)i;
    [a insertObject:c atIndex:idx];
    objc_setAssociatedObject(c, "mw_parent", self, OBJC_ASSOCIATION_ASSIGN);
}
- (void)addChildViewController:(NSViewController *)c {
    NSMutableArray *a = [self _mwChildren:YES];
    [self insertChildViewController:c atIndex:(NSInteger)[a count]];
}
- (void)removeChildViewControllerAtIndex:(NSInteger)i {
    NSMutableArray *a = [self _mwChildren:NO];
    if (!a || i < 0 || (NSUInteger)i >= [a count]) return;
    NSViewController *c = [a objectAtIndex:(NSUInteger)i];
    objc_setAssociatedObject(c, "mw_parent", nil, OBJC_ASSOCIATION_ASSIGN);
    [a removeObjectAtIndex:(NSUInteger)i];
}
- (void)removeFromParentViewController {
    NSViewController *p = [self parentViewController];
    if (!p) return;
    NSMutableArray *a = [p _mwChildren:NO];
    NSUInteger idx = [a indexOfObjectIdenticalTo:self];
    if (idx != NSNotFound) [p removeChildViewControllerAtIndex:(NSInteger)idx];
    else objc_setAssociatedObject(self, "mw_parent", nil, OBJC_ASSOCIATION_ASSIGN);
}
- (void)transitionFromViewController:(NSViewController *)fromVC toViewController:(NSViewController *)toVC options:(NSUInteger)opts completionHandler:(void (^)(void))h {
    if (fromVC && toVC && fromVC != toVC) {
        NSView *container = fromVC.view.superview ?: self.view;
        toVC.view.frame = fromVC.view.frame;
        if (fromVC.view.superview) [container replaceSubview:fromVC.view with:toVC.view];
        else [container addSubview:toVC.view];
    }
    if (h) h();
}
- (void)presentViewControllerAsSheet:(NSViewController *)vc { [[NSWindow windowWithContentViewController:vc] makeKeyAndOrderFront:nil]; }
- (void)presentViewControllerAsModalWindow:(NSViewController *)vc { [self presentViewControllerAsSheet:vc]; }
- (void)dismissViewController:(NSViewController *)vc { [vc.view.window close]; }
- (void)dismissController:(id)s { [self.view.window close]; }
@end
@implementation NSWindowController
@synthesize window = _window;
- (instancetype)initWithWindow:(NSWindow *)w { if ((self = [super init])) { self.window = w; _shouldCascadeWindows = YES; } return self; }
- (instancetype)initWithWindowNibName:(NSString *)n { return [self initWithWindowNibName:n owner:self]; }
- (instancetype)initWithWindowNibName:(NSString *)n owner:(id)o { if ((self = [self initWithWindow:nil])) { _windowNibName = [n copy]; _owner = o; } return self; }
- (instancetype)initWithWindowNibPath:(NSString *)p owner:(id)o {
    if ((self = [self initWithWindow:nil])) { _windowNibPath = [p copy]; _windowNibName = [[[p lastPathComponent] stringByDeletingPathExtension] copy]; _owner = o; }
    return self;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; [_window release]; [_contentViewController release]; [_windowFrameAutosaveName release]; [_windowNibName release]; [_windowNibPath release]; [super dealloc]; }
- (void)setWindow:(NSWindow *)w {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    if (_window) [nc removeObserver:self name:NSWindowWillCloseNotification object:_window];
    [w retain]; [_window release]; _window = w; w.windowController = self; w.releasedWhenClosed = NO;
    if (w && [self respondsToSelector:@selector(_mwWindowWillClose:)]) [nc addObserver:self selector:@selector(_mwWindowWillClose:) name:NSWindowWillCloseNotification object:w];
}
- (NSWindow *)window { if (!_window) { [self windowWillLoad]; [self loadWindow]; [self windowDidLoad]; } return _window; }
- (BOOL)isWindowLoaded { return _window != nil; }
- (void)setContentViewController:(NSViewController *)vc { [vc retain]; [_contentViewController release]; _contentViewController = vc; self.window.contentViewController = vc; }
- (void)showWindow:(id)s { [self.window makeKeyAndOrderFront:s]; }
- (void)close { [_window close]; }
- (void)loadWindow {
    NSString *name = [self windowNibName], *p = [self windowNibPath];   /* subclasses override these */
    if (_window || (!name && !p)) return;
    NSBundle *b = [NSBundle bundleForClass:[_owner ?: self class]];
    if (!p) p = [b pathForResource:name ofType:@"nib"] ?: [[NSBundle mainBundle] pathForResource:name ofType:@"nib"];
    id doc = self.document;
    if ([doc respondsToSelector:@selector(windowControllerWillLoadNib:)]) [doc windowControllerWillLoadNib:self];
    if (p) [[[[NSNib alloc] initWithNibNamed:p bundle:b] autorelease] instantiateWithOwner:_owner ? _owner : self topLevelObjects:NULL];
    if (!_window) { NSLog(@"%@ could not load its window nib %@", self, name); return; }
    if (doc) [self synchronizeWindowTitleWithDocumentName];
    if ([doc respondsToSelector:@selector(windowControllerDidLoadNib:)]) [doc windowControllerDidLoadNib:self];
}
- (void)windowDidLoad { }
- (void)windowWillLoad { }
@end

/* ======================================================================= Auto Layout objects (solved in layout.m) */
@implementation NSLayoutConstraint
@synthesize firstItem = _first, secondItem = _second, firstAttribute = _fa, secondAttribute = _sa, relation = _rel, multiplier = _mul;
+ (instancetype)constraintWithItem:(id)a attribute:(NSLayoutAttribute)aa relatedBy:(NSLayoutRelation)r toItem:(id)b attribute:(NSLayoutAttribute)ba
    multiplier:(CGFloat)m constant:(CGFloat)c {
    NSLayoutConstraint *k = [[[self alloc] init] autorelease];
    k->_first = a; k->_second = b; k->_fa = aa; k->_sa = ba; k->_rel = r; k->_mul = m; k.constant = c; k.priority = NSLayoutPriorityRequired;
    return k;
}
/* the visual format language: "H:|-[a]-(>=8)-[b(==a)]-|", "V:|-20@750-[c(44)]" ... */
typedef struct { NSLayoutRelation rel; CGFloat c; id view; NSLayoutPriority p; } VflPred;
static NSString *vfl_word(NSScanner *sc) {
    NSString *w = nil;
    [sc scanCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"] intoString:&w];
    return w;
}
static BOOL vfl_number(NSScanner *sc, NSDictionary *metrics, CGFloat *out) {
    double d;
    if ([sc scanDouble:&d]) { *out = d; return YES; }
    NSUInteger at = sc.scanLocation;
    NSString *w = vfl_word(sc);
    if (w && [metrics[w] respondsToSelector:@selector(doubleValue)]) { *out = [metrics[w] doubleValue]; return YES; }
    sc.scanLocation = at;
    return NO;
}
/* one predicate: (relation)? (constant | metric | view) (@priority)? */
static BOOL vfl_pred(NSScanner *sc, NSDictionary *metrics, NSDictionary *views, VflPred *p) {
    p->rel = NSLayoutRelationEqual; p->c = 0; p->view = nil; p->p = NSLayoutPriorityRequired;
    if ([sc scanString:@"==" intoString:NULL]) p->rel = NSLayoutRelationEqual;
    else if ([sc scanString:@">=" intoString:NULL]) p->rel = NSLayoutRelationGreaterThanOrEqual;
    else if ([sc scanString:@"<=" intoString:NULL]) p->rel = NSLayoutRelationLessThanOrEqual;
    if (!vfl_number(sc, metrics, &p->c)) {
        NSString *w = vfl_word(sc);
        if (!w || !views[w]) return NO;
        p->view = views[w];
    }
    if ([sc scanString:@"@" intoString:NULL]) { CGFloat pr; if (vfl_number(sc, metrics, &pr)) p->p = (NSLayoutPriority)pr; }
    return YES;
}
/* a list: a single predicate, or "(pred,pred,...)" */
static NSUInteger vfl_preds(NSScanner *sc, NSDictionary *metrics, NSDictionary *views, VflPred *out, NSUInteger max) {
    NSUInteger n = 0;
    if ([sc scanString:@"(" intoString:NULL]) {
        do { if (n < max && vfl_pred(sc, metrics, views, &out[n])) n++; } while ([sc scanString:@"," intoString:NULL]);
        [sc scanString:@")" intoString:NULL];
    } else if (vfl_pred(sc, metrics, views, &out[0])) n = 1;
    return n;
}
/* b.lead (rel) a.trail + gap (the superview's own edges when a or b is it) */
static void vfl_connect(NSMutableArray *out, id a, BOOL aSuper, id b, BOOL bSuper, const VflPred *gap, NSUInteger ngap, BOOL pending, BOOL standard,
                        NSLayoutAttribute lead, NSLayoutAttribute trail) {
    VflPred one = {NSLayoutRelationEqual, 0, nil, NSLayoutPriorityRequired};
    if (!pending) { gap = &one; ngap = 1; }
    else if (standard) { one.c = (aSuper || bSuper) ? 20 : 8; gap = &one; ngap = 1; }
    for (NSUInteger i = 0; i < ngap; i++) {
        NSLayoutConstraint *c = [NSLayoutConstraint constraintWithItem:b attribute:bSuper ? trail : lead relatedBy:gap[i].rel toItem:a
                                                             attribute:aSuper ? lead : trail multiplier:1 constant:gap[i].c];
        c.priority = gap[i].p;
        [out addObject:c];
    }
}
+ (NSArray *)constraintsWithVisualFormat:(NSString *)f options:(NSLayoutFormatOptions)o metrics:(NSDictionary *)metrics views:(NSDictionary *)views {
    NSMutableArray *out = [NSMutableArray array];
    NSScanner *sc = [NSScanner scannerWithString:[f stringByReplacingOccurrencesOfString:@" " withString:@""]];
    sc.charactersToBeSkipped = nil;
    BOOL vertical = NO;
    if ([sc scanString:@"V:" intoString:NULL]) vertical = YES; else [sc scanString:@"H:" intoString:NULL];
    NSLayoutAttribute lead = vertical ? NSLayoutAttributeTop : NSLayoutAttributeLeading, trail = vertical ? NSLayoutAttributeBottom : NSLayoutAttributeTrailing,
                      size = vertical ? NSLayoutAttributeHeight : NSLayoutAttributeWidth;
    id prev = nil;           /* the item the next connection starts at (a view, or the superview) */
    BOOL prevIsSuper = NO;
    VflPred gap[4]; NSUInteger ngap = 0; BOOL pendingGap = NO, standard = NO;
    NSMutableArray *chain = [NSMutableArray array];
    NSView *superview = nil;
    for (id v in views.allValues) if ([v isKindOfClass:[NSView class]] && [v superview]) { superview = [v superview]; break; }
    while (!sc.isAtEnd) {
        if ([sc scanString:@"|" intoString:NULL]) {
            if (prev) vfl_connect(out, prev, prevIsSuper, superview, YES, gap, ngap, pendingGap, standard, lead, trail);
            prev = superview; prevIsSuper = YES; pendingGap = NO; standard = NO;
        } else if ([sc scanString:@"-" intoString:NULL]) {
            pendingGap = YES; standard = YES;
            NSUInteger at = sc.scanLocation;
            ngap = vfl_preds(sc, metrics, views, gap, 4);
            if (ngap) { standard = NO; [sc scanString:@"-" intoString:NULL]; } else sc.scanLocation = at;
        } else if ([sc scanString:@"[" intoString:NULL]) {
            NSString *name = vfl_word(sc);
            id view = name ? views[name] : nil;
            VflPred sp[4]; NSUInteger nsp = 0;
            if ([sc scanString:@"(" intoString:NULL]) {
                do { if (nsp < 4 && vfl_pred(sc, metrics, views, &sp[nsp])) nsp++; } while ([sc scanString:@"," intoString:NULL]);
                [sc scanString:@")" intoString:NULL];
            }
            [sc scanString:@"]" intoString:NULL];
            if (!view) { NSLog(@"*** VFL: no view named %@ in %@", name, f); return @[]; }
            for (NSUInteger i = 0; i < nsp; i++) {
                NSLayoutConstraint *c = sp[i].view
                    ? [NSLayoutConstraint constraintWithItem:view attribute:size relatedBy:sp[i].rel toItem:sp[i].view attribute:size multiplier:1 constant:0]
                    : [NSLayoutConstraint constraintWithItem:view attribute:size relatedBy:sp[i].rel toItem:nil attribute:NSLayoutAttributeNotAnAttribute multiplier:1 constant:sp[i].c];
                c.priority = sp[i].p;
                [out addObject:c];
            }
            if (prev) vfl_connect(out, prev, prevIsSuper, view, NO, gap, ngap, pendingGap, standard, lead, trail);
            prev = view; prevIsSuper = NO; pendingGap = NO; standard = NO;
            [chain addObject:view];
        } else { NSLog(@"*** VFL: cannot parse %@ at %lu", f, (unsigned long)sc.scanLocation); return out; }
    }
    /* options: align every view of the chain to the first on these attributes */
    for (NSLayoutAttribute a = 1; a <= 12; a++) {
        if (!(o & (1u << a)) || chain.count < 2) continue;
        NSLayoutAttribute attr = a == 11 ? NSLayoutAttributeLastBaseline : a;
        for (NSUInteger i = 1; i < chain.count; i++)
            [out addObject:[NSLayoutConstraint constraintWithItem:chain[i] attribute:attr relatedBy:NSLayoutRelationEqual toItem:chain[0] attribute:attr multiplier:1 constant:0]];
    }
    return out;
}
- (void)_mwSetActiveFlag:(BOOL)a { _active = a; }
+ (void)activateConstraints:(NSArray *)c { for (NSLayoutConstraint *k in c) k.active = YES; }
+ (void)deactivateConstraints:(NSArray *)c { for (NSLayoutConstraint *k in c) k.active = NO; }
- (void)dealloc { [_identifier release]; [super dealloc]; }
- (void)_mwRelayout {
    for (id i in @[_first ? _first : [NSNull null], _second ? _second : [NSNull null]])
        if ([i isKindOfClass:[NSView class]]) { [i setNeedsLayout:YES]; [[i superview] setNeedsLayout:YES]; }
}
- (void)setActive:(BOOL)a {
    if (a == _active) return;
    _active = a;
    NSView *v = [_first isKindOfClass:[NSView class]] ? _first : nil;
    if (a) [v addConstraint:self]; else [v removeConstraint:self];
    [self _mwRelayout];
}
- (void)setConstant:(CGFloat)c { if (c == _constant) return; _constant = c; [self _mwRelayout]; }
- (void)setPriority:(NSLayoutPriority)p { _priority = p; [self _mwRelayout]; }
@end
@implementation NSLayoutAnchor { @public id _item; NSLayoutAttribute _attr; }
+ (instancetype)_mw:(id)item attr:(NSLayoutAttribute)a { NSLayoutAnchor *x = [[[self alloc] init] autorelease]; x->_item = item; x->_attr = a; return x; }
- (NSLayoutConstraint *)_mwTo:(NSLayoutAnchor *)a rel:(NSLayoutRelation)r m:(CGFloat)m c:(CGFloat)c {
    return [NSLayoutConstraint constraintWithItem:_item attribute:_attr relatedBy:r toItem:a ? a->_item : nil
                                        attribute:a ? a->_attr : NSLayoutAttributeNotAnAttribute multiplier:m constant:c];
}
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)a { return [self _mwTo:a rel:NSLayoutRelationEqual m:1 c:0]; }
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)a { return [self _mwTo:a rel:NSLayoutRelationGreaterThanOrEqual m:1 c:0]; }
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)a { return [self _mwTo:a rel:NSLayoutRelationLessThanOrEqual m:1 c:0]; }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)a constant:(CGFloat)c { return [self _mwTo:a rel:NSLayoutRelationEqual m:1 c:c]; }
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)a constant:(CGFloat)c { return [self _mwTo:a rel:NSLayoutRelationGreaterThanOrEqual m:1 c:c]; }
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)a constant:(CGFloat)c { return [self _mwTo:a rel:NSLayoutRelationLessThanOrEqual m:1 c:c]; }
@end
@implementation NSLayoutXAxisAnchor
- (NSLayoutConstraint *)constraintEqualToSystemSpacingAfterAnchor:(NSLayoutXAxisAnchor *)a multiplier:(CGFloat)m { return [self _mwTo:a rel:NSLayoutRelationEqual m:1 c:8 * m]; }
@end
@implementation NSLayoutYAxisAnchor
- (NSLayoutConstraint *)constraintEqualToSystemSpacingBelowAnchor:(NSLayoutYAxisAnchor *)a multiplier:(CGFloat)m { return [self _mwTo:a rel:NSLayoutRelationEqual m:1 c:8 * m]; }
@end
@implementation NSLayoutDimension
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c {
    if ([_item isKindOfClass:[NSView class]]) { /* the one constraint worth honoring without a solver: a fixed size */
        NSView *v = _item; NSSize s = v.frame.size;
        if (_attr == NSLayoutAttributeWidth) s.width = c; else s.height = c;
        [v setFrameSize:s];
    }
    return [self _mwTo:nil rel:NSLayoutRelationEqual m:1 c:c];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c { return [self _mwTo:nil rel:NSLayoutRelationGreaterThanOrEqual m:1 c:c]; }
- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c { return [self _mwTo:nil rel:NSLayoutRelationLessThanOrEqual m:1 c:c]; }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m { return [self _mwTo:a rel:NSLayoutRelationEqual m:m c:0]; }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m constant:(CGFloat)c { return [self _mwTo:a rel:NSLayoutRelationEqual m:m c:c]; }
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m { return [self _mwTo:a rel:NSLayoutRelationGreaterThanOrEqual m:m c:0]; }
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m { return [self _mwTo:a rel:NSLayoutRelationLessThanOrEqual m:m c:0]; }
@end
#define ANCHORS(cls) \
- (NSLayoutXAxisAnchor *)leadingAnchor { return [NSLayoutXAxisAnchor _mw:self attr:NSLayoutAttributeLeading]; } \
- (NSLayoutXAxisAnchor *)trailingAnchor { return [NSLayoutXAxisAnchor _mw:self attr:NSLayoutAttributeTrailing]; } \
- (NSLayoutXAxisAnchor *)leftAnchor { return [NSLayoutXAxisAnchor _mw:self attr:NSLayoutAttributeLeft]; } \
- (NSLayoutXAxisAnchor *)rightAnchor { return [NSLayoutXAxisAnchor _mw:self attr:NSLayoutAttributeRight]; } \
- (NSLayoutXAxisAnchor *)centerXAnchor { return [NSLayoutXAxisAnchor _mw:self attr:NSLayoutAttributeCenterX]; } \
- (NSLayoutYAxisAnchor *)topAnchor { return [NSLayoutYAxisAnchor _mw:self attr:NSLayoutAttributeTop]; } \
- (NSLayoutYAxisAnchor *)bottomAnchor { return [NSLayoutYAxisAnchor _mw:self attr:NSLayoutAttributeBottom]; } \
- (NSLayoutYAxisAnchor *)centerYAnchor { return [NSLayoutYAxisAnchor _mw:self attr:NSLayoutAttributeCenterY]; } \
- (NSLayoutDimension *)widthAnchor { return [NSLayoutDimension _mw:self attr:NSLayoutAttributeWidth]; } \
- (NSLayoutDimension *)heightAnchor { return [NSLayoutDimension _mw:self attr:NSLayoutAttributeHeight]; }
@interface NSLayoutAnchor (MW) + (instancetype)_mw:(id)item attr:(NSLayoutAttribute)a; @end
@implementation NSLayoutGuide
ANCHORS(NSLayoutGuide)
- (NSRect)frame { return _owningView ? (_mwSafeArea ? _owningView.safeAreaRect : _owningView.bounds) : NSZeroRect; }
- (void)dealloc { [_identifier release]; [super dealloc]; }
@end
@implementation NSView (MWAnchors)
ANCHORS(NSView)
- (NSLayoutYAxisAnchor *)firstBaselineAnchor { return [NSLayoutYAxisAnchor _mw:self attr:NSLayoutAttributeFirstBaseline]; }
- (NSLayoutYAxisAnchor *)lastBaselineAnchor { return [NSLayoutYAxisAnchor _mw:self attr:NSLayoutAttributeLastBaseline]; }
@end
@implementation NSView (NSLayoutGuideSupport)
- (void)addLayoutGuide:(NSLayoutGuide *)g { g.owningView = self; }
- (void)removeLayoutGuide:(NSLayoutGuide *)g { g.owningView = nil; }
- (NSArray *)layoutGuides { return @[]; }
- (NSLayoutGuide *)safeAreaLayoutGuide { NSLayoutGuide *g = [[[NSLayoutGuide alloc] init] autorelease]; g.owningView = self; g->_mwSafeArea = YES; return g; }
- (NSLayoutGuide *)layoutMarginsGuide { return [self safeAreaLayoutGuide]; }
@end
@implementation NSAnimationContext
+ (NSAnimationContext *)currentContext { static NSAnimationContext *c; if (!c) c = [[self alloc] init]; return c; }
/* no animations: the changes apply at once, the completion runs on the next pass of the main loop */
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *))changes completionHandler:(void (^)(void))done {
    if (changes) changes([self currentContext]);
    if (done) dispatch_async(dispatch_get_main_queue(), done);
}
+ (void)runAnimationGroup:(void (^)(NSAnimationContext *))changes { [self runAnimationGroup:changes completionHandler:nil]; }
+ (void)beginGrouping { } + (void)endGrouping { }
@end


/* Controls (NSCell..NSVisualEffectView) live in controls.m */

@implementation NSClipView
- (void)dealloc { [_documentView release]; [_backgroundColor release]; [super dealloc]; }
- (BOOL)isFlipped { return YES; }
- (void)setDocumentView:(NSView *)v { [_documentView removeFromSuperview]; [v retain]; [_documentView release]; _documentView = v; if (v) [self addSubview:v]; }
@end
@implementation NSScrollView
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        NSClipView *c = [[NSClipView alloc] initWithFrame:NSMakeRect(0, 0, r.size.width, r.size.height)];
        c.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        self.contentView = c; [c release];
    }
    return self;
}
- (void)dealloc { [_contentView release]; [_backgroundColor release]; [super dealloc]; }
- (void)setContentView:(NSClipView *)c { [_contentView removeFromSuperview]; [c retain]; [_contentView release]; _contentView = c; if (c) [self addSubview:c]; }
- (NSView *)documentView { return _contentView.documentView; }
/* -setDocumentView: is implemented in scroll.m */
- (NSSize)contentSize { return _contentView.frame.size; }
@end
static void mw_text_option_set(id self, SEL _cmd, void *v) { }
@implementation NSText
- (void)dealloc { [_string release]; [_font release]; [_textColor release]; [_backgroundColor release]; [super dealloc]; }
- (BOOL)acceptsFirstResponder { return _editable || _selectable; }
- (void)keyDown:(NSEvent *)e { if (_editable) [self interpretKeyEvents:@[e]]; else [super keyDown:e]; }
- (void)insertText:(id)s { if (!_editable) return; NSString *t = [s isKindOfClass:[NSAttributedString class]] ? [s string] : s; self.string = [(_string ? _string : @"") stringByAppendingString:t]; }
- (void)deleteBackward:(id)s { if (_editable && [_string length]) self.string = [_string substringToIndex:[_string length] - 1]; }
/* the many text options apps set (spelling, substitutions, link detection...): accepted and ignored */
+ (BOOL)resolveInstanceMethod:(SEL)sel {
    const char *n = sel_getName(sel); size_t l = strlen(n);
    if (l > 4 && !strncmp(n, "set", 3) && strchr(n, ':') == n + l - 1) {
        class_addMethod(self, sel, (IMP)mw_text_option_set, "v@:@"); return YES;
    }
    return [super resolveInstanceMethod:sel];
}
@end
NSNotificationName const NSTextDidBeginEditingNotification = @"NSTextDidBeginEditingNotification", NSTextDidEndEditingNotification = @"NSTextDidEndEditingNotification",
    NSTextDidChangeNotification = @"NSTextDidChangeNotification", NSTextViewDidChangeSelectionNotification = @"NSTextViewDidChangeSelectionNotification";
/* a text view: the text is its NSTextStorage, laid out with its runs and paragraph styles (coretext.m); the selection
 * and a caret; clicking and dragging, typing, deleting, the arrows and copy/paste. ponytail: no input methods, no undo. */
@implementation NSTextView {
    NSTextStorage *_storage; NSLayoutManager *_lm; NSTextContainer *_tc; NSDictionary *_typing; NSColor *_ipColor;
    NSRange _sel; id<NSTextViewDelegate> _tvDelegate; BOOL _allowsUndo, _fieldEditor, _vres, _hres; NSSize _minSize, _maxSize, _inset;
    _MWTextLayout *_layout; NSString *_layoutText; CGFloat _layoutWidth; NSUInteger _anchor;
}
@synthesize allowsUndo = _allowsUndo, fieldEditor = _fieldEditor, verticallyResizable = _vres, horizontallyResizable = _hres, minSize = _minSize, maxSize = _maxSize, textContainerInset = _inset;
/* a text view of this class inside a scroll view (macOS 10.14) */
+ (NSScrollView *)scrollableTextView {
    NSScrollView *sv = [[[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 240, 135)] autorelease];
    sv.hasVerticalScroller = YES;
    NSTextView *tv = [[[self alloc] initWithFrame:NSMakeRect(0, 0, 240, 135)] autorelease];
    tv.autoresizingMask = NSViewWidthSizable;
    sv.documentView = tv;
    return sv;
}
+ (NSScrollView *)scrollablePlainDocumentContentTextView { return [self scrollableTextView]; }
+ (NSScrollView *)scrollableDocumentContentTextView { return [self scrollableTextView]; }
- (instancetype)initWithFrame:(NSRect)r textContainer:(NSTextContainer *)c {
    if ((self = [super initWithFrame:r])) {
        _storage = [[NSTextStorage alloc] init];
        _lm = [[NSLayoutManager alloc] init]; [_storage addLayoutManager:_lm];
        _tc = c ? [c retain] : [[NSTextContainer alloc] initWithSize:NSMakeSize(r.size.width, 1e7)];
        [_lm addTextContainer:_tc];
        _tc.textView = self;
        self.editable = YES; self.selectable = YES; self.drawsBackground = YES; self.richText = YES;
        _vres = YES; _maxSize = NSMakeSize(1e7, 1e7);
        _typing = [@{NSFontAttributeName: [NSFont systemFontOfSize:12], NSForegroundColorAttributeName: [NSColor textColor]} copy];
    }
    return self;
}
- (instancetype)initWithFrame:(NSRect)r { return [self initWithFrame:r textContainer:nil]; }
- (void)dealloc { [_storage release]; [_lm release]; [_tc release]; [_typing release]; [_ipColor release]; [_layout release]; [_layoutText release]; [super dealloc]; }
- (BOOL)isFlipped { return YES; }
- (NSTextStorage *)textStorage { return _storage; }
- (NSLayoutManager *)layoutManager { return _lm; }
- (NSTextContainer *)textContainer { return _tc; }
- (void)setTextContainer:(NSTextContainer *)c { [c retain]; [_tc release]; _tc = c; c.textView = self; }
- (void)replaceTextContainer:(NSTextContainer *)c { self.textContainer = c; }
- (id<NSTextViewDelegate>)delegate { return _tvDelegate; }
- (void)setDelegate:(id<NSTextViewDelegate>)d { _tvDelegate = d; }
- (NSDictionary *)typingAttributes { return _typing; }
- (void)setTypingAttributes:(NSDictionary *)a { [_typing release]; _typing = [a copy]; }
- (NSColor *)insertionPointColor { return _ipColor ?: [NSColor textColor]; }
- (void)setInsertionPointColor:(NSColor *)c { [c retain]; [_ipColor release]; _ipColor = c; }
- (NSString *)string { return [[_storage.string copy] autorelease]; }
- (void)setString:(NSString *)s {
    [_storage replaceCharactersInRange:NSMakeRange(0, [_storage length]) withAttributedString:[[[NSAttributedString alloc] initWithString:s ?: @"" attributes:_typing] autorelease]];
    _sel = NSMakeRange([_storage length], 0); [self _mwLayout];
}
- (NSFont *)font { return [_storage length] ? [_storage attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] : _typing[NSFontAttributeName]; }
- (void)setFont:(NSFont *)f { if (!f) return; [self _mwType:NSFontAttributeName value:f]; }
- (NSColor *)textColor { return _typing[NSForegroundColorAttributeName]; }
- (void)setTextColor:(NSColor *)c { if (!c) return; [self _mwType:NSForegroundColorAttributeName value:c]; }
- (void)_mwType:(NSString *)k value:(id)v {
    NSMutableDictionary *t = [[_typing mutableCopy] autorelease]; t[k] = v; self.typingAttributes = t;
    if ([_storage length]) [_storage addAttribute:k value:v range:NSMakeRange(0, [_storage length])];
    self.needsDisplay = YES;
}
- (NSRange)selectedRange { return _sel; }
- (void)setSelectedRange:(NSRange)r {
    NSUInteger n = [_storage length]; if (r.location > n) r = NSMakeRange(n, 0); if (NSMaxRange(r) > n) r.length = n - r.location;
    _sel = r; self.needsDisplay = YES;
    /* typing continues in the style of the text before the caret */
    if (n && self.richText) { NSDictionary *a = [_storage attributesAtIndex:r.location ? r.location - 1 : 0 effectiveRange:NULL]; if ([a count]) self.typingAttributes = a; }
    if ([(id)_tvDelegate respondsToSelector:@selector(textViewDidChangeSelection:)]) [_tvDelegate textViewDidChangeSelection:[NSNotification notificationWithName:NSTextViewDidChangeSelectionNotification object:self]];
}
- (NSArray *)selectedRanges { return @[[NSValue valueWithRange:_sel]]; }
- (void)setSelectedRanges:(NSArray *)a { if ([a count]) self.selectedRange = [a[0] rangeValue]; }
- (BOOL)hasMarkedText { return NO; }
- (NSUndoManager *)undoManager { return nil; }
/* geometry: the text wrapped at the view's width less the insets and the container's line padding */
- (NSRect)_mwTextRect { NSRect b = self.bounds; CGFloat pad = _tc ? _tc.lineFragmentPadding : 5; return NSMakeRect(_inset.width + pad, _inset.height, fmax(1, b.size.width - 2 * (_inset.width + pad)), b.size.height - 2 * _inset.height); }
/* the layout, kept while the text, its attributes and the width stay the same */
- (_MWTextLayout *)_mwLayoutNow {
    CGFloat w = [self _mwTextRect].size.width;
    NSString *key = [NSString stringWithFormat:@"%lu %lu", (unsigned long)[_storage length], (unsigned long)[_storage hash]];
    NSAttributedString *snap = [[_storage copy] autorelease];
    if (!_layout || w != _layoutWidth || ![_layoutText isEqual:key] || ![objc_getAssociatedObject(self, "mw_snap") isEqualToAttributedString:snap]) {
        [_layout release]; _layout = [mw_text_layout(snap, w) retain];
        [_layoutText release]; _layoutText = [key copy]; _layoutWidth = w;
        objc_setAssociatedObject(self, "mw_snap", snap, OBJC_ASSOCIATION_RETAIN);
    }
    return _layout;
}
- (NSSize)_mwTextSize:(NSString *)s {
    _MWTextLayout *t = [self _mwLayoutNow];
    CGFloat a, d; mw_font_metrics(self.font, &a, &d);
    return NSMakeSize(0, fmax(t->height, ceil(a + d)));
}
- (void)_mwLayout {
    if (_vres) {   /* grow with the text, like a text view in a scroll view */
        CGFloat h = [self _mwTextSize:_storage.string].height + 2 * _inset.height;
        CGFloat want = fmin(fmax(h, _minSize.height), _maxSize.height), min = self.superview ? self.superview.bounds.size.height : 0;
        if (fabs(fmax(want, min) - self.frame.size.height) > 0.5) [self setFrameSize:NSMakeSize(self.frame.size.width, fmax(want, min))];
    }
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)r {
    if (self.drawsBackground) mw_fill_round(self.bounds, 0, self.backgroundColor ?: [NSColor textBackgroundColor]);
    NSRect t = [self _mwTextRect];
    _MWTextLayout *l = [self _mwLayoutNow];
    if (_sel.length && self.isSelectable)
        for (NSValue *v in mw_text_rects(l, _sel)) { NSRect q = v.rectValue; q.origin.x += t.origin.x; q.origin.y += t.origin.y; mw_fill_round(q, 0, [NSColor selectedTextBackgroundColor]); }
    mw_text_layout_draw(l, t.origin);
    if (self.window.firstResponder == self && self.isEditable && !_sel.length) {
        NSRect c = mw_text_caret(l, _sel.location, self.font);
        [self.insertionPointColor setFill];
        NSRectFill(NSMakeRect(t.origin.x + c.origin.x, t.origin.y + c.origin.y, 1, c.size.height));
    }
}
- (NSUInteger)characterIndexForInsertionAtPoint:(NSPoint)p {
    NSRect t = [self _mwTextRect];
    return mw_text_index([self _mwLayoutNow], NSMakePoint(p.x - t.origin.x, p.y - t.origin.y));
}
- (NSRect)firstRectForCharacterRange:(NSRange)r actualRange:(NSRangePointer)ar {
    NSRect t = [self _mwTextRect], c = mw_text_caret([self _mwLayoutNow], r.location, self.font);
    c.origin.x += t.origin.x; c.origin.y += t.origin.y;
    if (ar) *ar = r;
    return [self.window convertRectToScreen:[self convertRect:c toView:nil]];
}
- (BOOL)acceptsFirstResponder { return self.isSelectable; }
- (BOOL)becomeFirstResponder {
    if ([(id)_tvDelegate respondsToSelector:@selector(textShouldBeginEditing:)] && ![_tvDelegate textShouldBeginEditing:self]) return NO;
    NSNotification *n = [NSNotification notificationWithName:NSTextDidBeginEditingNotification object:self];
    if ([(id)_tvDelegate respondsToSelector:@selector(textDidBeginEditing:)]) [_tvDelegate textDidBeginEditing:n];
    [[NSNotificationCenter defaultCenter] postNotification:n];
    self.needsDisplay = YES; return YES;
}
- (BOOL)resignFirstResponder {
    NSNotification *n = [NSNotification notificationWithName:NSTextDidEndEditingNotification object:self];
    if ([(id)_tvDelegate respondsToSelector:@selector(textDidEndEditing:)]) [_tvDelegate textDidEndEditing:n];
    [[NSNotificationCenter defaultCenter] postNotification:n];
    self.needsDisplay = YES; return YES;
}
- (void)mouseDown:(NSEvent *)e {
    [self.window makeFirstResponder:self];
    NSUInteger i = [self characterIndexForInsertionAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
    if (e.clickCount >= 2) {   /* a word, or the paragraph */
        NSString *s = _storage.string;
        if (e.clickCount >= 3 || ![s length]) { self.selectedRange = [s paragraphRangeForRange:NSMakeRange(MIN(i, [s length]), 0)]; return; }
        NSUInteger a = MIN(i, [s length] - 1), b = a;
        NSCharacterSet *w = [NSCharacterSet alphanumericCharacterSet];
        while (a > 0 && [w characterIsMember:[s characterAtIndex:a - 1]]) a--;
        while (b < [s length] && [w characterIsMember:[s characterAtIndex:b]]) b++;
        self.selectedRange = NSMakeRange(a, MAX(b, a + 1) - a);
        return;
    }
    if (e.modifierFlags & NSEventModifierFlagShift) { _anchor = _sel.location; self.selectedRange = NSMakeRange(MIN(_anchor, i), (NSUInteger)labs((long)i - (long)_anchor)); return; }
    _anchor = i;
    self.selectedRange = NSMakeRange(i, 0);
}
- (void)mouseDragged:(NSEvent *)e {
    NSUInteger i = [self characterIndexForInsertionAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
    self.selectedRange = NSMakeRange(MIN(_anchor, i), (NSUInteger)labs((long)i - (long)_anchor));
}
- (void)keyDown:(NSEvent *)e { if (self.isEditable) [self interpretKeyEvents:@[e]]; else [super keyDown:e]; }
- (void)doCommandBySelector:(SEL)s {
    if ([(id)_tvDelegate respondsToSelector:@selector(textView:doCommandBySelector:)] && [_tvDelegate textView:self doCommandBySelector:s]) return;
    if ([self respondsToSelector:s]) ((void (*)(id, SEL, id))objc_msgSend)(self, s, self);
}
- (BOOL)shouldChangeTextInRange:(NSRange)r replacementString:(NSString *)s {
    if (!self.isEditable) return NO;
    return ![(id)_tvDelegate respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementString:)] || [_tvDelegate textView:self shouldChangeTextInRange:r replacementString:s];
}
- (void)didChangeText {
    [self _mwLayout];
    NSNotification *n = [NSNotification notificationWithName:NSTextDidChangeNotification object:self];
    if ([(id)_tvDelegate respondsToSelector:@selector(textDidChange:)]) [_tvDelegate textDidChange:n];
    [[NSNotificationCenter defaultCenter] postNotification:n];
}
- (void)_mwReplace:(NSRange)r with:(NSString *)t {
    if (![self shouldChangeTextInRange:r replacementString:t]) return;
    [_storage replaceCharactersInRange:r withAttributedString:[[[NSAttributedString alloc] initWithString:t attributes:_typing] autorelease]];
    _sel = NSMakeRange(r.location + [t length], 0);
    [self didChangeText];
    self.selectedRange = _sel;
}
- (void)insertText:(id)s replacementRange:(NSRange)r {
    NSString *t = [s isKindOfClass:[NSAttributedString class]] ? [s string] : s;
    [self _mwReplace:r.location == NSNotFound ? _sel : r with:t ?: @""];
}
- (void)insertText:(id)s { [self insertText:s replacementRange:NSMakeRange(NSNotFound, 0)]; }
- (void)insertNewline:(id)s { if (_fieldEditor) [self.window makeFirstResponder:nil]; else [self insertText:@"\n"]; }
- (void)insertLineBreak:(id)s { [self insertText:@"\n"]; }
- (void)insertNewlineIgnoringFieldEditor:(id)s { [self insertText:@"\n"]; }
- (void)insertTab:(id)s { if (_fieldEditor) [self.window selectNextKeyView:self]; else [self insertText:@"\t"]; }
- (void)insertBacktab:(id)s { [self.window selectPreviousKeyView:self]; }
- (void)deleteBackward:(id)s {
    if (_sel.length) [self _mwReplace:_sel with:@""];
    else if (_sel.location > 0) { NSRange c = [_storage.string rangeOfComposedCharacterSequenceAtIndex:_sel.location - 1]; [self _mwReplace:c with:@""]; }
}
- (void)deleteForward:(id)s {
    if (_sel.length) [self _mwReplace:_sel with:@""];
    else if (_sel.location < [_storage length]) [self _mwReplace:[_storage.string rangeOfComposedCharacterSequenceAtIndex:_sel.location] with:@""];
}
- (void)moveLeft:(id)s { self.selectedRange = NSMakeRange(_sel.length ? _sel.location : _sel.location ? [_storage.string rangeOfComposedCharacterSequenceAtIndex:_sel.location - 1].location : 0, 0); }
- (void)moveRight:(id)s { self.selectedRange = NSMakeRange(_sel.length ? NSMaxRange(_sel) : _sel.location < [_storage length] ? NSMaxRange([_storage.string rangeOfComposedCharacterSequenceAtIndex:_sel.location]) : _sel.location, 0); }
- (void)moveToBeginningOfLine:(id)s { self.selectedRange = NSMakeRange([_storage.string lineRangeForRange:NSMakeRange(_sel.location, 0)].location, 0); }
- (void)moveToEndOfLine:(id)s { NSRange l = [_storage.string lineRangeForRange:NSMakeRange(_sel.location, 0)]; NSUInteger e = NSMaxRange(l); if (e > l.location && [_storage.string characterAtIndex:e - 1] == '\n') e--; self.selectedRange = NSMakeRange(e, 0); }
- (void)moveUp:(id)s { NSUInteger i = mw_text_vertical([self _mwLayoutNow], _sel.location, -1, self.font); self.selectedRange = NSMakeRange(i == NSNotFound ? 0 : i, 0); }
- (void)moveDown:(id)s { NSUInteger i = mw_text_vertical([self _mwLayoutNow], NSMaxRange(_sel), 1, self.font); self.selectedRange = NSMakeRange(i == NSNotFound ? [_storage length] : i, 0); }
- (void)moveLeftAndModifySelection:(id)s { if (_sel.location) self.selectedRange = NSMakeRange(_sel.location - 1, _sel.length + 1); }
- (void)moveRightAndModifySelection:(id)s { if (NSMaxRange(_sel) < [_storage length]) self.selectedRange = NSMakeRange(_sel.location, _sel.length + 1); }
- (void)moveToBeginningOfDocument:(id)s { self.selectedRange = NSMakeRange(0, 0); }
- (void)moveToEndOfDocument:(id)s { self.selectedRange = NSMakeRange([_storage length], 0); }
- (void)selectAll:(id)s { self.selectedRange = NSMakeRange(0, [_storage length]); }
- (void)cancelOperation:(id)s { }
- (void)complete:(id)s { }   /* ponytail: no completion list */
- (NSRange)rangeForUserCompletion { return NSMakeRange(_sel.location, 0); }
- (void)checkTextInDocument:(id)s { } - (void)showFindIndicatorForRange:(NSRange)r { }
- (void)copy:(id)s {
    if (!_sel.length) return;
    NSPasteboard *pb = [NSPasteboard generalPasteboard]; [pb clearContents]; [pb setString:[_storage.string substringWithRange:_sel] forType:NSPasteboardTypeString];
}
- (void)cut:(id)s { if (_sel.length && self.isEditable) { [self copy:s]; [self _mwReplace:_sel with:@""]; } }
- (void)paste:(id)s { NSString *t = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString]; if (t) [self insertText:t]; }
- (void)pasteAsPlainText:(id)s { [self paste:s]; }
- (void)scrollRangeToVisible:(NSRange)r { }
- (void)setFrameSize:(NSSize)s { [super setFrameSize:s]; if (_tc && _tc.size.width < 1e6) _tc.size = NSMakeSize(s.width, _tc.size.height); }
- (void)sizeToFit { [self _mwLayout]; }
@end

/* ---------------------------------------------------------------- NSStackView: lays its arranged views out in a row or column */
@implementation NSStackView { NSMutableArray *_arranged; NSMapTable *_custom; }
+ (instancetype)stackViewWithViews:(NSArray *)v { NSStackView *s = [[[self alloc] initWithFrame:NSZeroRect] autorelease]; for (NSView *x in v) [s addArrangedSubview:x]; return s; }
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _arranged = [[NSMutableArray alloc] init]; _spacing = 8; _detachesHiddenViews = YES;
        _alignment = NSLayoutAttributeCenterY; _distribution = NSStackViewDistributionFill;
        _custom = [[NSMapTable alloc] init];
    }
    return self;
}
- (void)dealloc { [_arranged release]; [_custom release]; [super dealloc]; }
- (BOOL)isFlipped { return YES; }
- (void)setOrientation:(NSUserInterfaceLayoutOrientation)o {
    _orientation = o;
    if (o == NSUserInterfaceLayoutOrientationVertical && _alignment == NSLayoutAttributeCenterY) _alignment = NSLayoutAttributeCenterX;
    if (o == NSUserInterfaceLayoutOrientationHorizontal && _alignment == NSLayoutAttributeCenterX) _alignment = NSLayoutAttributeCenterY;
    self.needsLayout = YES;
}
- (NSArray *)arrangedSubviews { return [[_arranged copy] autorelease]; }
- (NSArray *)views { return [self arrangedSubviews]; }
- (NSArray *)detachedViews { return @[]; }
- (void)insertArrangedSubview:(NSView *)v atIndex:(NSInteger)i {
    [_arranged removeObjectIdenticalTo:v];
    [_arranged insertObject:v atIndex:(NSUInteger)(i < 0 ? 0 : i > (NSInteger)[_arranged count] ? (NSInteger)[_arranged count] : i)];
    if (v.superview != self) [self addSubview:v];
    self.needsLayout = YES;
}
- (void)addArrangedSubview:(NSView *)v { [self insertArrangedSubview:v atIndex:(NSInteger)[_arranged count]]; }
- (void)removeArrangedSubview:(NSView *)v { [_arranged removeObjectIdenticalTo:v]; self.needsLayout = YES; }
- (void)willRemoveSubview:(NSView *)v { [_arranged removeObjectIdenticalTo:v]; }
- (void)addView:(NSView *)v inGravity:(NSStackViewGravity)g { [self addArrangedSubview:v]; }
- (void)insertView:(NSView *)v atIndex:(NSUInteger)i inGravity:(NSStackViewGravity)g { [self insertArrangedSubview:v atIndex:(NSInteger)i]; }
- (void)removeView:(NSView *)v { [v removeFromSuperview]; }
- (void)setViews:(NSArray *)v inGravity:(NSStackViewGravity)g { for (NSView *x in [[_arranged copy] autorelease]) [x removeFromSuperview]; for (NSView *x in v) [self addArrangedSubview:x]; }
- (NSArray *)viewsInGravity:(NSStackViewGravity)g { return [self arrangedSubviews]; }
- (void)setCustomSpacing:(CGFloat)s afterView:(NSView *)v { [_custom setObject:@(s) forKey:v]; self.needsLayout = YES; }
- (CGFloat)customSpacingAfterView:(NSView *)v { NSNumber *n = [_custom objectForKey:v]; return n ? [n doubleValue] : _spacing; }
- (void)setHuggingPriority:(NSLayoutPriority)p forOrientation:(NSLayoutConstraintOrientation)o { }
- (void)setClippingResistancePriority:(NSLayoutPriority)p forOrientation:(NSLayoutConstraintOrientation)o { }
- (void)setVisibilityPriority:(float)p forView:(NSView *)v { }
static NSSize fit(NSView *v) {
    NSSize s = [v fittingSize];
    NSSize f = v.frame.size;
    if (s.width < 0 || (f.width > 0 && v.constraints.count)) s.width = f.width;
    if (s.height < 0 || (f.height > 0 && v.constraints.count)) s.height = f.height;
    return s;
}
- (NSSize)intrinsicContentSize { return [self fittingSize]; } /* AppKit's internal constraints size a stack to its views */
- (NSArray *)_shown { NSMutableArray *a = [NSMutableArray array]; for (NSView *v in _arranged) if (!(v.isHidden && _detachesHiddenViews)) [a addObject:v]; return a; }
- (NSSize)fittingSize {
    BOOL h = _orientation == NSUserInterfaceLayoutOrientationHorizontal;
    CGFloat main = 0, cross = 0;
    NSArray *shown = [self _shown];
    for (NSUInteger i = 0; i < [shown count]; i++) {
        NSSize s = fit(shown[i]);
        main += h ? s.width : s.height;
        if (i + 1 < [shown count]) main += [self customSpacingAfterView:shown[i]];
        cross = fmax(cross, h ? s.height : s.width);
    }
    return h ? NSMakeSize(main + _edgeInsets.left + _edgeInsets.right, cross + _edgeInsets.top + _edgeInsets.bottom)
             : NSMakeSize(cross + _edgeInsets.left + _edgeInsets.right, main + _edgeInsets.top + _edgeInsets.bottom);
}
- (void)layout {
    BOOL h = _orientation == NSUserInterfaceLayoutOrientationHorizontal;
    NSArray *shown = [self _shown];
    NSRect b = self.bounds;
    CGFloat x = _edgeInsets.left, y = _edgeInsets.top;
    CGFloat availMain = h ? b.size.width - _edgeInsets.left - _edgeInsets.right : b.size.height - _edgeInsets.top - _edgeInsets.bottom;
    CGFloat availCross = h ? b.size.height - _edgeInsets.top - _edgeInsets.bottom : b.size.width - _edgeInsets.left - _edgeInsets.right;
    CGFloat used = 0;
    for (NSUInteger i = 0; i < [shown count]; i++) { NSSize s = fit(shown[i]); used += h ? s.width : s.height; if (i + 1 < [shown count]) used += [self customSpacingAfterView:shown[i]]; }
    CGFloat extra = [shown count] && (_distribution == NSStackViewDistributionFillEqually || _distribution == NSStackViewDistributionEqualSpacing) ? (availMain - used) : 0;
    for (NSUInteger i = 0; i < [shown count]; i++) {
        NSView *v = shown[i];
        NSSize s = fit(v);
        CGFloat m = h ? s.width : s.height, c = h ? s.height : s.width;
        if (_distribution == NSStackViewDistributionFillEqually) m += extra / [shown count];
        if (_distribution == NSStackViewDistributionFill && i + 1 == [shown count] && availMain > used) m += availMain - used; /* the last one stretches */
        BOOL fillCross = (h && (_alignment == NSLayoutAttributeTop || _alignment == NSLayoutAttributeBottom) && NO) || _alignment == NSLayoutAttributeWidth || _alignment == NSLayoutAttributeHeight;
        if (fillCross) c = availCross;
        CGFloat off = (_alignment == NSLayoutAttributeCenterX || _alignment == NSLayoutAttributeCenterY) ? (availCross - c) / 2
                    : (_alignment == NSLayoutAttributeTrailing || _alignment == NSLayoutAttributeRight || _alignment == NSLayoutAttributeBottom) ? availCross - c : 0;
        if (h) [v setFrame:NSMakeRect(x, _edgeInsets.top + off, m, c)];
        else [v setFrame:NSMakeRect(_edgeInsets.left + off, y, c, m)];
        CGFloat gap = i + 1 < [shown count] ? [self customSpacingAfterView:v] : 0;
        if (_distribution == NSStackViewDistributionEqualSpacing && [shown count] > 1) gap += extra / ([shown count] - 1);
        if (h) x += m + gap; else y += m + gap;
    }
}
@end

/* ---------------------------------------------------------------- NSGridView: rows x columns, sized to the cells' contents */
@implementation NSGridCell
@synthesize column = _column, row = _row;
+ (NSView *)emptyContentView { static NSView *v; if (!v) v = [[NSView alloc] initWithFrame:NSZeroRect]; return v; }
- (void)dealloc { [_contentView release]; [_customPlacementConstraints release]; [super dealloc]; }
- (void)_mwSetColumn:(NSGridColumn *)c row:(NSGridRow *)r { _column = c; _row = r; }
@end
@interface NSGridColumn () { @public NSGridView *_grid; } @end
@interface NSGridRow () { @public NSGridView *_grid; } @end
@interface NSGridView () { @public NSMutableArray *_rows, *_cols, *_cells; /* _cells: rows of NSGridCell */ } @end
@implementation NSGridColumn
- (NSInteger)numberOfCells { return (NSInteger)[_grid->_rows count]; }
- (NSGridCell *)cellAtIndex:(NSInteger)i { return [_grid cellAtColumnIndex:[_grid indexOfColumn:self] rowIndex:i]; }
- (void)mergeCellsInRange:(NSRange)r { }
- (void)setWidth:(CGFloat)w { _width = w; _grid.needsLayout = YES; }
- (void)setHidden:(BOOL)h { _hidden = h; _grid.needsLayout = YES; }
@end
@implementation NSGridRow
- (NSInteger)numberOfCells { return (NSInteger)[_grid->_cols count]; }
- (NSGridCell *)cellAtIndex:(NSInteger)i { return [_grid cellAtColumnIndex:i rowIndex:[_grid indexOfRow:self]]; }
- (void)mergeCellsInRange:(NSRange)r { }
- (void)setHeight:(CGFloat)h { _height = h; _grid.needsLayout = YES; }
- (void)setHidden:(BOOL)h { _hidden = h; _grid.needsLayout = YES; }
@end
@implementation NSGridView
+ (instancetype)gridViewWithNumberOfColumns:(NSInteger)c rows:(NSInteger)r {
    NSGridView *g = [[[self alloc] initWithFrame:NSZeroRect] autorelease];
    for (NSInteger i = 0; i < c; i++) [g addColumnWithViews:@[]];
    for (NSInteger i = 0; i < r; i++) [g addRowWithViews:@[]];
    return g;
}
+ (instancetype)gridViewWithViews:(NSArray *)rows { NSGridView *g = [[[self alloc] initWithFrame:NSZeroRect] autorelease]; for (NSArray *r in rows) [g addRowWithViews:r]; return g; }
- (instancetype)initWithFrame:(NSRect)r {
    if ((self = [super initWithFrame:r])) {
        _rows = [[NSMutableArray alloc] init]; _cols = [[NSMutableArray alloc] init]; _cells = [[NSMutableArray alloc] init];
        _rowSpacing = 6; _columnSpacing = 6; _xPlacement = NSGridCellPlacementLeading; _yPlacement = NSGridCellPlacementCenter;
    }
    return self;
}
- (void)dealloc { [_rows release]; [_cols release]; [_cells release]; [super dealloc]; }
- (BOOL)isFlipped { return YES; }
- (NSInteger)numberOfRows { return (NSInteger)[_rows count]; }
- (NSInteger)numberOfColumns { return (NSInteger)[_cols count]; }
- (NSGridRow *)rowAtIndex:(NSInteger)i { return [_rows objectAtIndex:(NSUInteger)i]; }
- (NSGridColumn *)columnAtIndex:(NSInteger)i { return [_cols objectAtIndex:(NSUInteger)i]; }
- (NSInteger)indexOfRow:(NSGridRow *)r { NSUInteger i = [_rows indexOfObjectIdenticalTo:r]; return i == NSNotFound ? -1 : (NSInteger)i; }
- (NSInteger)indexOfColumn:(NSGridColumn *)c { NSUInteger i = [_cols indexOfObjectIdenticalTo:c]; return i == NSNotFound ? -1 : (NSInteger)i; }
- (NSGridCell *)cellAtColumnIndex:(NSInteger)c rowIndex:(NSInteger)r { return _cells[(NSUInteger)r][(NSUInteger)c]; }
- (NSGridCell *)cellForView:(NSView *)v { for (NSArray *r in _cells) for (NSGridCell *c in r) if (c.contentView == v) return c; return nil; }
- (NSGridCell *)_newCell:(NSView *)v col:(NSGridColumn *)c row:(NSGridRow *)r {
    NSGridCell *cell = [[[NSGridCell alloc] init] autorelease];
    [cell _mwSetColumn:c row:r];
    if (v && v != [NSGridCell emptyContentView]) { cell.contentView = v; [self addSubview:v]; }
    return cell;
}
- (NSGridColumn *)_addColumn { NSGridColumn *c = [[[NSGridColumn alloc] init] autorelease]; c->_grid = self; [_cols addObject:c]; for (NSUInteger i = 0; i < [_rows count]; i++) [_cells[i] addObject:[self _newCell:nil col:c row:_rows[i]]]; return c; }
- (NSGridRow *)insertRowAtIndex:(NSInteger)idx withViews:(NSArray *)views {
    while ([_cols count] < [views count]) [self _addColumn];
    NSGridRow *r = [[[NSGridRow alloc] init] autorelease];
    r->_grid = self;
    NSMutableArray *cells = [NSMutableArray array];
    for (NSUInteger i = 0; i < [_cols count]; i++) [cells addObject:[self _newCell:i < [views count] ? views[i] : nil col:_cols[i] row:r]];
    NSUInteger at = (NSUInteger)(idx < 0 ? 0 : idx > (NSInteger)[_rows count] ? (NSInteger)[_rows count] : idx);
    [_rows insertObject:r atIndex:at];
    [_cells insertObject:cells atIndex:at];
    self.needsLayout = YES;
    return r;
}
- (NSGridRow *)addRowWithViews:(NSArray *)v { return [self insertRowAtIndex:(NSInteger)[_rows count] withViews:v]; }
- (NSGridColumn *)addColumnWithViews:(NSArray *)v {
    NSGridColumn *c = [self _addColumn];
    for (NSUInteger i = 0; i < [v count] && i < [_rows count]; i++) { NSGridCell *cell = _cells[i][[_cols count] - 1]; cell.contentView = v[i]; [self addSubview:v[i]]; }
    self.needsLayout = YES;
    return c;
}
- (void)removeRowAtIndex:(NSInteger)i { for (NSGridCell *c in _cells[(NSUInteger)i]) [c.contentView removeFromSuperview]; [_cells removeObjectAtIndex:(NSUInteger)i]; [_rows removeObjectAtIndex:(NSUInteger)i]; self.needsLayout = YES; }
- (void)removeColumnAtIndex:(NSInteger)i { for (NSMutableArray *r in _cells) { [[r[(NSUInteger)i] contentView] removeFromSuperview]; [r removeObjectAtIndex:(NSUInteger)i]; } [_cols removeObjectAtIndex:(NSUInteger)i]; self.needsLayout = YES; }
- (void)moveColumnAtIndex:(NSInteger)fromIndex toIndex:(NSInteger)toIndex {
    NSInteger nc = (NSInteger)[_cols count];
    if (fromIndex < 0 || fromIndex >= nc || toIndex < 0 || toIndex >= nc || fromIndex == toIndex) return;
    id col = [[_cols objectAtIndex:(NSUInteger)fromIndex] retain];
    [_cols removeObjectAtIndex:(NSUInteger)fromIndex];
    [_cols insertObject:col atIndex:(NSUInteger)toIndex];
    [col release];
    for (NSMutableArray *row in _cells) {
        if (fromIndex < (NSInteger)[row count] && toIndex < (NSInteger)[row count]) {
            id cell = [[row objectAtIndex:(NSUInteger)fromIndex] retain];
            [row removeObjectAtIndex:(NSUInteger)fromIndex];
            [row insertObject:cell atIndex:(NSUInteger)toIndex];
            [cell release];
        }
    }
    [self invalidateIntrinsicContentSize];
    self.needsLayout = YES;
    self.needsDisplay = YES;
}
- (void)moveRowAtIndex:(NSInteger)fromIndex toIndex:(NSInteger)toIndex {
    NSInteger nr = (NSInteger)[_rows count];
    if (fromIndex < 0 || fromIndex >= nr || toIndex < 0 || toIndex >= nr || fromIndex == toIndex) return;
    id row = [[_rows objectAtIndex:(NSUInteger)fromIndex] retain];
    [_rows removeObjectAtIndex:(NSUInteger)fromIndex];
    [_rows insertObject:row atIndex:(NSUInteger)toIndex];
    [row release];
    id cellRow = [[_cells objectAtIndex:(NSUInteger)fromIndex] retain];
    [_cells removeObjectAtIndex:(NSUInteger)fromIndex];
    [_cells insertObject:cellRow atIndex:(NSUInteger)toIndex];
    [cellRow release];
    [self invalidateIntrinsicContentSize];
    self.needsLayout = YES;
    self.needsDisplay = YES;
}
- (void)mergeCellsInHorizontalRange:(NSRange)h verticalRange:(NSRange)v { }
- (void)_mwSizes:(CGFloat *)cw rows:(CGFloat *)rh {
    for (NSUInteger c = 0; c < [_cols count]; c++) cw[c] = 0;
    for (NSUInteger r = 0; r < [_rows count]; r++) {
        rh[r] = 0;
        for (NSUInteger c = 0; c < [_cols count]; c++) {
            NSView *v = [_cells[r][c] contentView];
            if (!v || v.isHidden) continue;
            NSSize s = fit(v);
            cw[c] = fmax(cw[c], s.width); rh[r] = fmax(rh[r], s.height);
        }
    }
    for (NSUInteger c = 0; c < [_cols count]; c++) { NSGridColumn *k = _cols[c]; if (k.isHidden) cw[c] = 0; else if (k.width > 0 && k.width != NSGridViewSizeForContent) cw[c] = k.width; }
    for (NSUInteger r = 0; r < [_rows count]; r++) { NSGridRow *k = _rows[r]; if (k.isHidden) rh[r] = 0; else if (k.height > 0 && k.height != NSGridViewSizeForContent) rh[r] = k.height; }
}
- (NSSize)intrinsicContentSize { return [self fittingSize]; }
- (NSSize)fittingSize {
    NSUInteger nc = [_cols count], nr = [_rows count];
    CGFloat cw[nc ? nc : 1], rh[nr ? nr : 1], w = 0, h = 0;
    [self _mwSizes:cw rows:rh];
    for (NSUInteger c = 0; c < nc; c++) w += cw[c] + (c ? _columnSpacing : 0);
    for (NSUInteger r = 0; r < nr; r++) h += rh[r] + (r ? _rowSpacing : 0);
    return NSMakeSize(w, h);
}
static NSGridCellPlacement place(NSGridCellPlacement cell, NSGridCellPlacement line, NSGridCellPlacement grid) {
    return cell != NSGridCellPlacementInherited ? cell : line != NSGridCellPlacementInherited ? line : grid;
}
- (void)layout {
    NSUInteger nc = [_cols count], nr = [_rows count];
    CGFloat cw[nc ? nc : 1], rh[nr ? nr : 1];
    [self _mwSizes:cw rows:rh];
    CGFloat y = 0;
    for (NSUInteger r = 0; r < nr; r++) {
        CGFloat x = 0;
        for (NSUInteger c = 0; c < nc; c++) {
            NSGridCell *cell = _cells[r][c];
            NSView *v = cell.contentView;
            if (v && !v.isHidden) {
                NSSize s = fit(v);
                NSGridCellPlacement xp = place(cell.xPlacement, [_cols[c] xPlacement], _xPlacement), yp = place(cell.yPlacement, [_rows[r] yPlacement], _yPlacement);
                CGFloat w = xp == NSGridCellPlacementFill ? cw[c] : fmin(s.width, cw[c]), h = yp == NSGridCellPlacementFill ? rh[r] : fmin(s.height, rh[r]);
                CGFloat ox = xp == NSGridCellPlacementTrailing ? cw[c] - w : xp == NSGridCellPlacementCenter ? (cw[c] - w) / 2 : 0;
                CGFloat oy = yp == NSGridCellPlacementBottom ? rh[r] - h : yp == NSGridCellPlacementCenter ? (rh[r] - h) / 2 : 0;
                [v setFrame:NSMakeRect(x + ox, y + oy, w, h)];
            }
            x += cw[c] + (cw[c] > 0 ? _columnSpacing : 0);
        }
        y += rh[r] + (rh[r] > 0 ? _rowSpacing : 0);
    }
}
@end
@implementation NSSplitView @end
@implementation NSTabViewItem
- (instancetype)initWithIdentifier:(id)i { if ((self = [super init])) self.identifier = i; return self; }
+ (instancetype)tabViewItemWithViewController:(NSViewController *)vc { NSTabViewItem *t = [[[self alloc] initWithIdentifier:nil] autorelease]; t.view = vc.view; t.label = vc.title; return t; }
- (void)dealloc { [_label release]; [_view release]; [_identifier release]; [super dealloc]; }
@end
@implementation NSTabView { NSMutableArray *_items; NSInteger _sel; }
- (void)dealloc { [_items release]; [super dealloc]; }
- (void)addTabViewItem:(NSTabViewItem *)i { if (!_items) _items = [[NSMutableArray alloc] init]; [_items addObject:i]; if ([_items count] == 1) [self selectTabViewItemAtIndex:0]; }
- (void)selectTabViewItemAtIndex:(NSInteger)i {
    [[self selectedTabViewItem].view removeFromSuperview];
    _sel = i;
    NSView *v = [self selectedTabViewItem].view;
    if (v) { v.frame = self.bounds; v.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; [self addSubview:v]; }
}
- (NSArray *)tabViewItems { return _items ? [[_items copy] autorelease] : @[]; }
- (NSTabViewItem *)selectedTabViewItem { return _sel >= 0 && _sel < (NSInteger)[_items count] ? _items[(NSUInteger)_sel] : nil; }
@end
