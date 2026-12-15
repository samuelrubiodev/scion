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
"Before" is the main branch before this work; "now" adds everything below. The machine is noisy: differences under
about 20% mean little.

| | native Linux | x86_64 before | x86_64 now | arm64 before | arm64 now |
|---|---:|---:|---:|---:|---:|
| CPU: hash 50 MB (ms) | 39 | 40 | 38 | 199 | 106 |
| `malloc` + `free`, 64 B | 10 | 45 | 9–13 | 183 | 48–50 |
| `pthread_mutex` lock + unlock | 4 | 22 | 16 | 82 | 47 |
| `objc_msgSend` (cached) | | 3 | 2 | 18 | 15 |
| `retain` + `release` | | 48 | 25 | 305 | 160 |
| `alloc` + `init` + `release` | | 152 | 115 | 954 | 640 |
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
- **Per-thread `malloc` caches.** Each thread keeps up to 32 freed blocks of each size class (as glibc's tcache), so
  most `malloc`/`free` pairs take no lock; they go back to the shared lists when the thread ends.
- **Reference counts in the object's header.** Arena chunks are now 4 MB-aligned and registered, each with a bitmap of
  the blocks that hold Objective-C objects; an object from `class_createInstance` keeps its count in its `malloc`
  header and `retain`/`release` are one atomic operation, without the side table's lock (which other objects still use).
- **The current thread without a host call.** libSystem reads its thread structure from `%gs` (x86_64) or `TPIDRRO_EL0`
  (arm64) instead of asking the host: `errno`, `pthread_getspecific` and the `malloc` caches use it.

## What is left

In order of expected effect:

1. **Foundation's collections and strings** go through messages for every element and keep strings as UTF-16 copies;
   `NSDictionary` builds an `NSNumber` and hashes it through messages. Direct access to the concrete classes' storage
   would help, as the `NSString` fix did.
2. **The arm64 JIT.** dynarmic's code is about 3 times slower than native. Its optimization passes and the size of
   blocks (calls, returns, `check_halt_on_memory_access`) are the levers; the code cache already saves compile time
   on later runs.
3. **`objc_msgSend` on arm64**: 15 ns against 2 on x86_64, mostly the JIT's cost per call and block; for arm64 apps
   it now dominates `retain`/`release` and allocation.
4. **System calls** cost a host call each, a few tens of nanoseconds more than native on Linux: file I/O is close to native already.
