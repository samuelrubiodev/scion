# Changelog

## Unreleased

- Linux: status items' menus go to the desktop's tray as D-Bus menus (`com.canonical.dbusmenu`), drawn in the desktop's
  own style; the menu's delegate updates it as it opens (`menuNeedsUpdate:`, `menuWillOpen:`), and the chosen item runs
  its action. Hosts that cannot (Windows, no tray) open them as before.

- Linux: windows with a Metal layer (`MTKView`, `CAMetalLayer`) have the menu bar too: the layer draws into a child X
  window under it.

- Linux: status items show in the tray. Each is a StatusNotifierItem on the session bus (libgio, loaded when needed),
  registered with the desktop's StatusNotifierWatcher; a click (Activate) or a right click (ContextMenu) reaches the
  app as on Windows, and its menu opens as a context menu of Scion's. New test: `NSStatusItem in the tray` (through
  D-Bus; `tests/run.sh` starts a session bus when there is none).

- Linux: the menu bar. Scion draws it at the top of each titled window (the window grows by it; the app's content and
  coordinates do not change) and opens its menus, submenus and context menus in windows of their own, with the pointer
  and the keyboard (arrows, Return, Escape). Items are validated before a menu opens, as on Windows. New test:
  `menu bar` (real pointer input through XTest).

- Faster: `malloc` keeps per-thread caches of freed blocks (no lock for most calls); objects from
  `class_createInstance` count their references in their `malloc` header with atomics instead of the runtime's locked
  side table (arena chunks are aligned and know which blocks hold objects); libSystem finds the current thread through
  `%gs` / `TPIDRRO_EL0` instead of a host call. On x86_64 `malloc`+`free` is 3–4x faster and `retain`+`release` 1.4x.

- Faster: mutexes, condition variables and `malloc`'s lock are taken with atomics in the guest, with no host call
  unless a thread has to sleep or be woken; arm64 code runs the ARMv8.1 LSE atomics (CAS, LDADD, SWP...) and LDAPR in
  the JIT instead of leaving it for each one (`patches/dynarmic-lse.patch`), with exclusives done as an inline host
  compare-and-swap (`SCION_EXCLUSIVE_MONITOR=1` for dynarmic's global monitor); `NSString` hashing and equality no
  longer copy the string; GCD no longer reads the CPU count from `/sys` on every `dispatch_async`. Retain/release is
  about 1.4x (x86_64) and 1.8x (arm64) faster, `dispatch_group_async` 10x. New: `docs/performance.md`, a
  micro-benchmark (`tests/bench`) and the `atomics` test.

- Windows x64: async signal injection no longer touches a thread inside a kernel transition
  (`CONTEXT_EXCEPTION_ACTIVE`), and DF is clear in the signal trampoline.

- The Mach-O loader releases each image's file mapping once it is linked (`host_unmap_file`), so its pages are no
  longer kept resident for the whole run.

- Smaller Swift libraries: `llvm-strip-18 -x` drops local symbols from each slice before `lipo`.

- Objective-C method cache: retired tables are now reclaimed with epochs (EBR), eliminating ~132 KiB retained per
  cache flush.

- Auto Layout: new weighted least-squares solver with connected components, sparse `LDL^T` factorization, and a plan
  cache for faster layout on larger windows.

- Hardening: Mach-O rebase/bind loops and malformed chained-fixup variants are rejected, `NSSecureCoding` is enforced
  on collection unarchiving, `NIBArchive` varints are bounded, and `scion install` validates bundle IDs and paths.

- CoreLocation on Windows: the location comes from Windows' location service (the WinRT `Geolocator`), when the
  privacy settings let desktop apps use it. New test: `CoreLocation host service` (whatever the host answers, it must
  be consistent).

- eul 1.6.2 (a SwiftUI system monitor in the menu bar) shows its icon on x86_64 and arm64: two test cases, run by the
  Swift workflow. What it needed:
  - Main storyboards: `NSMainStoryboardFile` loads the storyboard's main menu nib, which holds the app delegate.
  - IOKit: an empty I/O Registry and real power sources, from the host's battery (`/sys/class/power_supply` on Linux,
    `GetSystemPowerStatus` on Windows).
  - libSystem: `getloadavg`, `host_info`, processor sets, `pid_for_task`, `sysctlnametomib`.
  - Small frameworks: CoreBluetooth (unsupported), IOBluetooth (no paired devices), SpriteKit's
    `SKKeyframeSequence`, Intents' base classes, WidgetKit's `WidgetCenter` and timeline types.
  - SwiftUI: `GestureState`, `position`, `zIndex`, `rotation3DEffect`, `focusable`, `minimumScaleFactor`, and blur,
    brightness and shadow effects that draw nothing.
  - Combine: `CombineLatest3`. Foundation: `willChangeValue(for:)` / `didChangeValue(for:)`.
  - `NSFileHandle`: background reads and the throwing methods. `NSMenu`: `appearance` and `size`.
  - A status item's window counts as visible.
- Fixes found on the way:
  - `NSNotificationCenter.removeObserver` released objects while holding its lock (a deinit that removes its own
    observers deadlocked).
  - Weak references to Swift objects were loaded through the root's reference count and freed them a release early.
  - Windows released when closed were released once too often under ARC.
  - `free()` now stops at a double free, with a backtrace.
  - On the Linux host, guest reads of host memory that its malloc had opened since faulted.
  - `SMCopyAllJobDictionaries` returns an empty array.

- CoreLocation: `CLLocationManager` (authorization, `requestLocation`, continuous updates with the distance filter,
  delegate callbacks on the main queue) and `CLLocation` (distances, archiving), with the host's location: GeoClue on
  Linux (through libgio when it is installed), or `SCION_LOCATION="lat,lon[,accuracy[,altitude]]"` on any host (`off`:
  denied). `CLGeocoder` answers "no result". Tests: `CoreLocation` and `CoreLocation denied`.

- Foundation's async `URLSession.data(for:delegate:)` and `data(from:delegate:)`: the Foundation overlay is built once
  more after `_Concurrency` (`FOUNDATION_ONLY=1 src/build_swift_overlays.sh`), with `src/swift/FoundationAsync.swift`.
  PureMac's update check uses it; PureMac now has no missing imports.

- PureMac 3.4.0 (SwiftUI, Charts, CryptoKit; x86_64 and arm64) opens its main window: two test cases, run by the
  Swift workflow.

- What PureMac calls at launch: `NSApplication.servicesProvider`, `NSUpdateDynamicServices`,
  `attributesOfFileSystemForPath:` (`NSFileSystemSize`, `NSFileSystemFreeSize`...), the iCloud download states,
  `rewinddir`, `proc_listallpids` and `proc_pidpath` (this process only), and `getattrlist` failing cleanly
  (preserving real `host_statistics(64)` and `proc_pidinfo` from `#59`).

- Foundation for PureMac: `Date.FormatStyle` (`.dateTime` with `year()`, `month()`, `day()`, `hour()`, `minute()`,
  `second()`; `formatted(date:time:)`, `formatted()`), percent formats with a precision, `BinaryInteger.formatted()`,
  `Locale.Language`, localized strings with interpolations (`"\(count) files"` looks up `"%lld files"`), and
  `CGContext.draw(_:in:byTiling:)`. `UTType` bridges to Objective-C. CryptoKit, a new framework: `SHA256`.
  Templates give two-digit minutes and seconds after an hour (`"jm"` -> `h:mm a`).

- SwiftUI for desktop apps (PureMac): `HSplitView`, `DisclosureGroup`, `ViewThatFits`, `Stepper`, `Gradient` and
  `LinearGradient` (painted with its first color for now), `FileDocument` with `fileExporter` (a save panel), a progress
  view with a label, `Text(_:format:)`, `task(id:)`, `alert(item:)`, `confirmationDialog`, `AccessibilityFocusState`,
  the inset table and unified toolbar styles, text selection, move and exit commands, `onDrag`, `openWindow`,
  `controlActiveState` and more environment values. `offset`, `aspectRatio`, `ignoresSafeArea`, `coordinateSpace`,
  `listRowBackground` and `onPreferenceChange` are now inlinable with Apple's modifier types, as apps expect. Apps that
  link `libswiftUniformTypeIdentifiers.dylib` get Scion's `UniformTypeIdentifiers`; Foundation has `NSItemProvider`.

- Swift Charts: a new framework, `Charts`, with Apple's names: `Chart`, `LineMark` and `PointMark` over numbers, dates
  or categories, series, `foregroundStyle`, `symbol`, `symbolSize`, `lineStyle`, the app's own axis marks (`AxisMarks`,
  `AxisGridLine`, `AxisTick`, `AxisValueLabel`) and `chartXScale`/`chartYScale` domains: what PureMac uses.

- Whisky 2.3.5 (a SwiftUI app for macOS 14, arm64) opens its main window: a test case, run by the Swift workflow.

- `SCION_THREAD_DUMP` on Linux (arm64 guests): where each guest thread is, every few seconds (a thread that does not
  stop shows where it last was). `SCION_TRACE` lists the weak imports bound to NULL too. The Swift workflow's report
  of the real SwiftUI apps uses both: Whisky waited because it called `WindowGroup(id:title:lazyContent:)` (macOS 14.5,
  weakly imported), which SwiftUI now has.

- SwiftUI for real apps (Whisky), second part: `Table` and `TableColumn` (with a selection and sort comparators),
  `TextField(value:format:)`, `ContentTransition.symbolEffect`; in Foundation, `SortComparator`, `KeyPathComparator`,
  `String.StandardComparator`, format and parse styles (`FloatingPointFormatStyle`, `Date.ISO8601FormatStyle`),
  `Date.now`, `URL.DirectoryHint` and the file path APIs, `String.LocalizationValue`, `URLRequest`, key-path KVO
  (`observe`, `publisher(for:)`), the throwing `FileHandle` methods; `os.Logger`; two new
  frameworks, `UniformTypeIdentifiers` (`UTType`) and `Symbols` (symbol effects, accepted but not drawn).

- SwiftUI for real apps (Whisky), first part: `GroupBox`, `Section(isExpanded:)`, `List` with a set of selected rows,
  text field styles and formatters, `onSubmit`, `searchable`, `safeAreaInset`, `FocusState`, `Namespace`,
  `onChange(of:initial:)`, `StrokeShapeView`, optional `AppStorage` values; `WindowGroup`, `ProgressView(value:)`,
  `foregroundStyle`, `tint` and `CommandsBuilder` now match Apple's ABI.

- Two real SwiftUI window apps, Whisky 2.3.5 and PureMac 3.4.0, in `tests/apps/fetch.sh`; the Swift workflow runs
  them and reports what they print and the imports Scion lacks for them.

- `NSWorkspace` opens URLs and documents with the host's default program and shows files in its file manager
  (`openURL:`, `openFile:`, `selectFile:inFileViewerRootedAtPath:`, `activateFileViewerSelectingURLs:`): Windows'
  shell (`ShellExecuteW`, Explorer `/select`) and `xdg-open` on Linux. New host call `UI_OPEN`. Closes #6.
- README: running on Linux is the native host's; the Wine instructions are gone (Wine stays a way to test the Windows
  build, see docs/testing.md).

- Notifications appear on the desktop: a delivered `UNNotificationRequest` is shown by the host (Windows: a balloon,
  a toast on Windows 10/11, from an icon of the app's in the notification area; Linux: `notify-send`, when libnotify is
  installed), with the app's name. New host call `UI_NOTIFY`.

- UserNotifications: `UNUserNotificationCenter` (always authorized), notification content, sounds, time-interval
  triggers and requests; a notification is delivered when its trigger fires and written to the log (no system toast
  yet). `NSHapticFeedbackManager`, which does nothing. Apps that link UserNotifications.framework get them from
  AppKit.dylib.

- Real memory and CPU figures: `host_statistics(64)` (`HOST_VM_INFO64`, `HOST_VM_INFO`, `HOST_CPU_LOAD_INFO`,
  `HOST_LOAD_INFO`), `host_processor_info`, `task_info` (`MACH_TASK_BASIC_INFO`, `TASK_VM_INFO`, thread times),
  `proc_pidinfo(PROC_PIDTASKINFO)` for this process, `getrusage` and `sysctl` `hw.memsize` (so
  `NSProcessInfo.physicalMemory` is the machine's). New host call `PROC_STATS`: `/proc` on Linux, Windows'
  `GlobalMemoryStatusEx`, `GetSystemTimes` and process counters.

- `NSSound` plays WAV files (PCM 8/16/24/32-bit and float, any rate and channel count) through the host's audio
  output: `initWithContentsOfFile:`/`URL:`/`initWithData:`, `soundNamed:` (the app's resources), `play`, `stop`,
  `pause`, `resume`, `loops`, `volume`, `duration`, `isPlaying` and the delegate's `sound:didFinishPlaying:`. Closes #7.
- ImageIO reads images: `CGImageSourceCreateWithURL`/`WithData`, `CGImageSourceCopyPropertiesAtIndex` (pixel width and
  height), `CGImageSourceCreateImageAtIndex` and `CGImageSourceCreateThumbnailAtIndex` (scaled to
  `kCGImageSourceThumbnailMaxPixelSize`); `CGImageDestinationCreateWithData` and the JPEG quality option. Apps that link
  ImageIO.framework get it from AppKit.dylib. PureMac's image thumbnails use it.

- `NSFileManager.homeDirectoryForCurrentUser` and `homeDirectoryForUser:` (Whisky's settings read it at launch).

- SwiftUI `Animatable` views and modifiers written by an app: when their `animatableData` changes in an animated
  update, their body is evaluated on every frame with the data in between.

- SwiftUI animatable shapes: a shape's `animatableData` animates (an app's own shapes, `RoundedRectangle`'s corner
  size, `trim(from:to:)`, which now trims: `Path.trimmedPath(from:to:)`).

- SwiftUI's `Transition` protocol: `.transition(some Transition)` with the built-in transitions (opacity, move,
  offset, push, scale, slide, blurReplace, asymmetric, combined) and an app's own; a view that comes or goes is
  animated between its body at the identity phase and at willAppear / didDisappear. `CustomAnimation` drives an
  animation's progress.

- SwiftUI's macOS 14 animations: `PhaseAnimator` / `phaseAnimator` (repeating or run by a trigger), keyframes
  (`KeyframeAnimator` / `keyframeAnimator`, `KeyframeTimeline`, `KeyframeTrack` with linear, cubic, spring and move
  keyframes), `Spring`, `UnitCurve` and the animations built on them; `Double`, `CGFloat`, `CGPoint`, `CGSize` and
  `CGRect` are `Animatable`.

- SwiftUI toolbars: `.toolbar` with `ToolbarItem`, `ToolbarItemGroup`, `if`/`else` and plain views; the items of
  all a window's toolbars go in one bar above its content (navigation items leading, principal and status ones in
  the middle, the rest trailing).

- SwiftUI custom layouts: the `Layout` protocol (`sizeThatFits`, `placeSubviews`, caches, `LayoutSubview`s with
  their size, priority, spacing and `layoutValue(key:value:)`), `HStackLayout`, `VStackLayout`, `ZStackLayout` and
  `AnyLayout`, applied to views as `MyLayout { ... }`.

- SwiftUI animations: `withAnimation` (and its completion), `Transaction`, `withTransaction`, `transaction(_:)`,
  `animation(_:value:)`, `Binding.animation(_:)`; linear, eased and bezier curves, springs (`spring`, `smooth`,
  `snappy`, `bouncy`, `interpolatingSpring`), delay, speed and repeats. Frames, opacity, `rotationEffect` and
  `scaleEffect` (now drawn) move between the old and the new state; views that appear or go away do it with their
  transition (`opacity`, `move`, `slide`, `scale`, `offset`, `push`, `asymmetric`, `combined`).

- CI: `.github/workflows/swift.yml` builds Combine and SwiftUI with Swift 6.1.3 and runs the Swift tests on the native
  host and under Wine when Swift code changes; the Swift runtime and overlays are cached between runs.
- SwiftUI navigation: `NavigationStack` (its own path, a `NavigationPath` or a bound collection), `NavigationLink`
  (destinations, values, `isActive`, `tag`/`selection`), `navigationDestination(for:)`, `(isPresented:)` and
  `(item:)`, a back button (⌘[), `NavigationSplitView` with two or three columns and column widths, `NavigationView`
  as columns or a stack, their styles, and `navigationTitle` as the window's title.
- SwiftUI grids: `Grid` and `GridRow` (column widths, spans, column alignment, unsized cells), `LazyHGrid`, and
  `LazyVStack`/`LazyHStack` as their own types (they were aliases of `VStack`/`HStack`, a different ABI).
- SwiftUI fixes: `Text("n = \(n)")` with an `Int` showed a stray `d` (the `%lld` of `LocalizedStringKey`); a
  window's first `navigationTitle` was replaced by the `WindowGroup`'s title.
- `tests/swift/abi.sh` checks SwiftUI's exported symbols against Apple's names for the listed APIs.
- Networking: GCD read and write sources fire (on the kqueue, for sockets on both hosts and pipes on Linux; files count
  as always ready). `URLSession` keeps cookies (`NSHTTPCookie`, `NSHTTPCookieStorage`, saved between runs), follows
  redirects itself so cookies set on them are kept and the redirect delegate can stop them, and answers HTTP Basic
  challenges from the task's delegate or `NSURLCredentialStorage`. `NSURLCredential`, `NSURLProtectionSpace`,
  `NSURLAuthenticationChallenge` and `NSURLCache` (which keeps nothing) exist. With tests.
- CoreText and rich text: `NSAttributedString` keeps runs of attributes (it had one set for the whole string), with
  `CFAttributedString` on it. CoreText lays out lines, runs, typesetters, framesetters and frames with paragraph
  styles (alignment, indents, spacing, line heights, wrapping, truncation); attributed strings and `NSTextView` draw
  their runs (fonts, colors, underlines, backgrounds), and text views select, place the caret where clicked and move
  between lines. Fonts: families the system has are used by name, apps can register font files
  (`CTFontManagerRegisterFontsForURL`, `ATSApplicationFontsPath`), and font descriptors keep their attributes.
  `NSFontAttributeName` and the other attribute names are Apple's strings, and arm64 programs get arm64's
  `NSTextAlignment` values (center 1, right 2). With a test.
- Child processes: `posix_spawn` and `posix_spawnp` (file actions, working directory, environment), `waitpid`,
  `kill`, `system`, `popen`, and `NSTask` / Swift's `Process` with pipes, termination handlers and readability
  handlers (`src/proc.cpp`, on both hosts). A macOS program runs in a new scion, other programs natively; `exec*` run
  the new program as a child. With tests in C and Objective-C.
- Networking: BSD sockets (TCP, UDP, IPv4 and IPv6), `getaddrinfo` and `getnameinfo`, `poll`, `select`, and kqueue
  read and write filters on both hosts (`src/net.cpp`: Winsock on Windows, the kernel's sockets on Linux), with a test.
  `fcntl(F_SETFL, O_NONBLOCK)` and `FIONBIO` work.
- Networking: `URLSession` over HTTP and HTTPS (data, upload and download tasks; completion handlers or a delegate;
  cancel and timeouts), `NSURLConnection`, and `NSData`/`NSString` loading from http(s) URLs. Requests go through the
  host's HTTP stack (`src/http.cpp`: WinHTTP on Windows, libcurl on Linux, which the Linux host now needs), so system
  proxies and certificates apply. With a test against a local server.
- The LZFSE decoder (asset catalogs) no longer reads out of bounds on damaged data: initial FSE states are checked
  and the bit reader reads only the bytes it uses (found by the fuzzer, which made CI on main fail).
- arm64 guests start and warm up about twice as fast: dynarmic compiles guest code with half the CPU time
  (`patches/dynarmic-compile-speed.patch`). A small program starts in 10 ms instead of 80; Biome, esbuild and
  SwiftFormat use 40-55 % less CPU; each guest thread also needs 16 MB less memory.
- arm64 threads share translated code: a block one thread has compiled is copied and relocated by the others instead
  of compiled again (`patches/dynarmic-code-cache.patch`; `SCION_JIT_CACHE=0` turns it off). SwiftFormat runs 17 %
  faster and esbuild uses 11 % less CPU; single-threaded programs spend a few percent more to record their blocks.
- arm64 translated code is kept on disk for the next run of the same program (`%LOCALAPPDATA%\scion\jit`,
  `~/.cache/scion/jit`, 512 MB at most, safe to delete): from the second run Biome, esbuild and SwiftFormat start
  45-55 % faster with 50-60 % less CPU, and small programs use 40 % less; the first run spends a little more to save
  it. `SCION_JIT_CACHE=nodisk` keeps it in memory only. The files are mapped rather than read, and processes of the
  same program that run at the same time add up what they save instead of overwriting it.
- Windows: dylibs linked at address 0 load at the same address on every run instead of a random one.

## 0.2.0 (2026-11-25)

- **Native Linux host (preview)**, no Wine: `scion` for Linux runs command-line programs, AppKit and SwiftUI apps and
  Metal, x86_64 and arm64, with windows, input, controllers and audio through SDL2 and Metal on Vulkan
  (`scion-metal.so`, `scion-msl.so`); `scion install` adds freedesktop.org menu entries, icons and file types. Releases
  include `scion-<version>-linux-x86_64.tar.xz`. Under Wine, Linux paths given to `scion.exe` now work.
- Fixed: NSTableView column rectangles read `-width` through the wrong method signature (garbage column widths).
- Fixed: `-tableView:isGroupRow:` delegate answers could be misread; `+[NSString pathWithComponents:]` was missing
  (`+[NSURL fileURLWithPathComponents:]` raised).
- The core build is free of compiler warnings; `src/foundation/swift.m` is split into `calendar.m` and `url.m`.
- CI: a Windows test job, a manual heavy build (Metal host and Swift) and a release workflow on `v*` tags.
- CI: actions on Node 24; test and LLVM builds without warnings.
- Faster and lighter:
  - Mach-O images are mapped from their files instead of read and copied (native Linux host): large programs start
    several times faster (Biome: 120 → 15 ms) with half the memory.
  - arm64 guests no longer copy their registers on every host call (many threads: up to 2.5× faster), and the native
    Linux host re-reads its memory map only for the regions that changed.
  - Idle apps stay idle: `CFRunLoopRun` with nothing to run sleeps instead of spinning (Hex Fiend kept a core busy), a
    modal session no longer spins on a due timer of another mode, and `dispatch_main()`, the main run loop without
    AppKit and the Linux signal pump wait instead of polling every millisecond.
- Hardened readers: the loader checks every offset and size of a Mach-O file and names what it refuses; binary property
  lists can no longer expand exponentially or read past their end (Foundation and `scion install`). New libFuzzer
  targets in `tests/fuzz`, run by CI.
- Smaller releases: stripped host binaries and `scion-msl.so` without Clang's exported symbols; the Linux archive is a
  `.tar.xz` (19 MB).
- Build and CI: `src/build.sh`, `tests/build.sh` and `tests/run.sh` work in parallel (`JOBS`; the local suite takes
  6 → 3.5 minutes on two cores), and the input tests wait for their events instead of fixed delays. CI builds once,
  then runs the Wine, native, Windows and fuzzing jobs side by side.

## 0.1.0 (2026-11-24)

First public release.

- Runs macOS programs (Mach-O, x86_64 natively and arm64 through dynarmic) on Windows 10/11 x64, and under Wine on Linux.
- Scion's own libSystem, Objective-C runtime, Foundation, AppKit, Metal (on Vulkan, with AIR → SPIR-V translation and
  run-time MSL compilation), GameController, AudioToolbox, Swift runtime and overlays, Combine and SwiftUI.
- `scion install` / `scion uninstall` integrate app bundles with the Start menu, file types and installed apps.
- Third-party apps checked by the test suite: esbuild, Biome, SwiftFormat, class-dump, Hex Fiend, Itsycal and
  Reminders MenuBar.
- Regression suite runnable under Wine (`tests/run.sh`) and on Windows (`tests/run.ps1`).

Known issues in this release:

- `scion-metal.dll`, `scion-msl.dll` and the Swift libraries (`lib/libswift*.dylib`, `Combine.dylib`, `SwiftUI.dylib`)
  were built before the project took its current name and were renamed in place, not rebuilt. A few of their internal
  diagnostic messages may still appear in Spanish, and `SCION_SWIFTUI_DUMP=1` does not work (`=2` does). Building them
  from source ([docs/building.md](docs/building.md)) fixes both.
