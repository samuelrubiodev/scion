# Performance

Where Scion spends its time, how to measure it, and what is left to speed up.

## Measuring

`tests/build.sh` builds a micro-benchmark, `out/tests/bench_{x86_64,arm64}` ([`tests/bench/bench.m`](../tests/bench/bench.m)),
that times the paths apps hit most: CPU work, `malloc`, system calls, locks, threads, the Objective-C runtime,
Foundation and GCD. Run it through Scion; an argument runs one group (`cpu`, `malloc`, `sys`, `lock`, `thread`, `tls`,
`objc`, `fnd`, `gcd`):

```sh
bin/scion out/tests/bench_x86_64
bin/scion out/tests/bench_arm64 objc
```

The C parts build natively too (`clang -O2 -DNATIVE -x c tests/bench/bench.m -lpthread`), for a baseline on the same
machine. To see where the time goes, `perf record bin/scion ...` works on the Linux host: host code has symbols, guest
code shows as offsets in the Mach-O files (subtract the slice's offset in a universal file, from
`llvm-objdump --macho --universal-headers`, then look the address up with `llvm-nm -n --arch=...`).

## Where it stands

Measured on the native Linux host, on a 2-CPU x86_64 cloud machine (lower is better; ns per operation unless noted).
"Before" is the main branch before these changes; "after" adds guest-side locks, native LSE atomics in the arm64 JIT and the other
fixes below.

| | native Linux | x86_64 before | x86_64 after | arm64 before | arm64 after |
|---|---:|---:|---:|---:|---:|
| CPU: hash 50 MB (ms) | 39 | 40 | 38 | 199 | 106 |
| `malloc` + `free`, 64 B | 10 | 45 | 34 | 183 | 97 |
| `pthread_mutex` lock + unlock | 4 | 22 | 16 | 82 | 47 |
| `objc_msgSend` (cached) | | 3 | 2 | 18 | 15 |
| `retain` + `release` | | 48 | 35 | 305 | 166 |
| `alloc` + `init` + `release` | | 152 | 141 | 954 | 637 |
| `NSString` `isEqual:` + `hash` | | 399 | 83 | 2670 | 460 |
| `NSDictionary` lookup | | 134 | 112 | 698 | 581 |
| `NSJSONSerialization`, small object | | 6240 | 4170 | 28615 | 21595 |
| `dispatch_sync` (serial queue) | | 52 | 28 | 331 | 211 |
| `dispatch_group_async` | | 12477 | 1280 | 14610 | 2359 |

x86_64 code runs natively, so CPU work goes at native speed and the cost is in what Scion implements itself: its
libSystem, Objective-C runtime, Foundation and GCD. arm64 code goes through dynarmic, about 3 times slower than native
for plain CPU work, plus the cost of whatever leaves the JIT (host calls, instructions it cannot compile).

## What was done

- **Locks without host calls.** `pthread_mutex`, `pthread_cond` and `malloc`'s lock were host locks: two host calls per
  lock and unlock, and for arm64 code two exits from the JIT. They are now a 32-bit word in the guest taken with
  atomics, and the host's futex (Linux) or `WaitOnAddress` (Windows) is called only to sleep or wake a waiter. A
  condition variable signal with nobody waiting makes no host call.
- **LSE atomics in the JIT.** Code built for Apple Silicon uses the ARMv8.1 atomics (CAS, LDADD, SWP...) and LDAPR for
  every atomic operation, refcounts included; dynarmic did not know them, so each one left the JIT for Scion's
  interpreter. [`patches/dynarmic-lse.patch`](../patches/dynarmic-lse.patch) compiles them as an exclusive load and
  store that run again when the store loses a race. The exclusives themselves are now inline: a host compare-and-swap
  against the value loaded (as QEMU's user mode does) instead of dynarmic's global monitor, which took a spin lock and
  cleared 256 processors' reservations on every store. `SCION_EXCLUSIVE_MONITOR=1` brings the monitor back.
- **`NSString` hashing and equality** read the characters in chunks on the stack, instead of copying each string to the
  heap; constant strings copy their characters without a message per character.
- **The CPU count** is read once: glibc's `sysconf` reads `/sys` every time, and GCD asked for it on every
  `dispatch_async`.

## What is left

In order of expected effect:

1. **Reference counts.** `retain` and `release` look the object up in a side table under a lock, on every call. Apple's
   runtime keeps the count in the object's `isa` (non-pointer isa); a lock-free table, or the count in the `malloc`
   header for objects Scion allocated, would cut most of that.
2. **`malloc`.** One global lock and power-of-two size classes, with no per-thread caches; a mimalloc-style allocator
   (per-thread free lists) would bring it close to native.
3. **Foundation's collections and strings** go through messages for every element and keep strings as UTF-16 copies;
   `NSDictionary` builds an `NSNumber` and hashes it through messages. Direct access to the concrete classes' storage
   would help, as the `NSString` fix did.
4. **The arm64 JIT.** dynarmic's code is about 3 times slower than native. Its optimization passes and the size of
   blocks (calls, returns, `check_halt_on_memory_access`) are the levers; the code cache already saves compile time
   on later runs.
5. **System calls** cost a host call each, a few tens of nanoseconds more than native on Linux: file I/O is close to native already.
