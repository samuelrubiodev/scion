// NSSound: WAV files (PCM 8/16/24-bit, float) decoded and played through the host's audio output; isPlaying, the
// delegate when a sound ends or is stopped, looping, a missing sound. Prints "NSSOUND OK".
#import <AppKit/AppKit.h>
#include <math.h>

static int fails;
#define CHECK(c, ...) do { if (c) printf("  ok: " __VA_ARGS__); else { printf("  FAIL: " __VA_ARGS__); fails++; } printf("\n"); fflush(stdout); } while (0)

/* a WAV of a 440 Hz tone: bits 8/16/24 PCM or 32 float */
static NSData *wav(int bits, int rate, int channels, double seconds) {
    int bps = bits / 8, frames = (int)(rate * seconds), size = frames * channels * bps, fmt = bits == 32 ? 3 : 1;
    NSMutableData *d = [NSMutableData data];
    void (^u32)(uint32_t) = ^(uint32_t v) { [d appendBytes:&v length:4]; };
    void (^u16)(uint16_t) = ^(uint16_t v) { [d appendBytes:&v length:2]; };
    [d appendBytes:"RIFF" length:4]; u32(36 + size); [d appendBytes:"WAVEfmt " length:8];
    u32(16); u16(fmt); u16(channels); u32(rate); u32(rate * channels * bps); u16(channels * bps); u16(bits);
    [d appendBytes:"data" length:4]; u32(size);
    for (int i = 0; i < frames; i++) for (int c = 0; c < channels; c++) {
        double v = 0.5 * sin(2 * M_PI * 440 * i / rate);
        if (bits == 32) { float f = (float)v; [d appendBytes:&f length:4]; }
        else if (bits == 8) { uint8_t b = (uint8_t)(128 + v * 127); [d appendBytes:&b length:1]; }
        else { int32_t s = (int32_t)(v * ((1 << (bits - 1)) - 1)); [d appendBytes:&s length:bps]; }
    }
    return d;
}

@interface Watcher : NSObject <NSSoundDelegate>
@property int calls; @property BOOL finished;
@end
@implementation Watcher
- (void)sound:(NSSound *)s didFinishPlaying:(BOOL)f { self.calls++; self.finished = f; }
@end

static void spin(Watcher *w, double seconds) {
    for (double t = 0; t < seconds && !w.calls; t += 0.02) [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

int main(void) {
    @autoreleasepool {
        for (int bits = 8; bits <= 32; bits += 8) {
            NSSound *s = [[NSSound alloc] initWithData:wav(bits, 22050, 2, 0.5)];
            CHECK(s && fabs(s.duration - 0.5) < 0.001, "%d-bit stereo WAV decoded (%.3f s)", bits, s.duration);
        }
        CHECK(![[NSSound alloc] initWithData:[@"not a wav" dataUsingEncoding:NSUTF8StringEncoding]], "anything else is not a sound");
        CHECK(![NSSound soundNamed:@"NoSuchSound"], "a sound the app does not have is nil");

        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"tone.wav"];
        [wav(16, 22050, 1, 0.3) writeToFile:path atomically:NO];
        NSSound *s = [[NSSound alloc] initWithContentsOfFile:path byReference:YES];
        Watcher *w = [Watcher new];
        s.delegate = w;
        CHECK(s && [s.name isEqualToString:@"tone"], "a file's sound is named after it");
        double t0 = [NSDate timeIntervalSinceReferenceDate];
        CHECK([s play] && s.isPlaying, "plays");
        CHECK(![s play], "a sound already playing does not start again");
        spin(w, 3);
        double took = [NSDate timeIntervalSinceReferenceDate] - t0;
        CHECK(w.calls == 1 && w.finished && !s.isPlaying, "the delegate hears it finished (%d calls)", w.calls);
        CHECK(took > 0.25 && took < 2.5, "it lasts about as long as the sound (%.2f s)", took);

        w.calls = 0; s.loops = YES;
        [s play];
        [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        CHECK(s.isPlaying, "a looping sound is still playing after its length");
        CHECK([s stop], "stops");
        spin(w, 2);
        CHECK(w.calls == 1 && !w.finished && !s.isPlaying, "a stopped sound tells the delegate it did not finish");
    }
    printf(fails ? "NSSOUND: %d FAILURES\n" : "NSSOUND OK\n", fails);
    return fails != 0;
}
