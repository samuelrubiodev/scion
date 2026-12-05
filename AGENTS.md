# AGENTS.md — Scion Fork Development Guide

This guide gives AI agents (Gemini App, Antigravity, and CI-assisted workflows) the operational context needed to work on this fork of Scion (`samuelrubiodev/scion`) without re-discovering the architecture, build system, or constraints from scratch.

## 1. Architecture Overview

Scion runs unmodified macOS binaries (`x86_64` and `arm64`, Mach-O) on Windows x64 and Linux x86_64 without macOS:
- **Host (`src/host.cpp`, `src/host_linux.cpp`, `src/arm64.cpp`, `src/ui.cpp`, `src/ui_linux.cpp`, `src/uibridge.h`):** Loads Mach-O binaries (`dyld-lite`), maps Darwin paths, implements hostcalls (`src/hostcalls.h`), runs `x86_64` guests natively via ABI thunks, and translates `arm64` guests via Dynarmic JIT (`deps/dynarmic`).
- **Guest frameworks (`src/` & `sdk/`):** Clean-room Mach-O universal (`x86_64` + `arm64`) `.dylib` libraries (`bin/lib/`): `libSystem.B.dylib`, `libobjc.A.dylib`, `Foundation.dylib`, `AppKit.dylib`, `Metal.dylib`, `CoreText`, `QuartzCore`, `AudioToolbox.dylib`, `GameController.dylib`, plus Swift overlays/SwiftUI (`src/swift/`).
- **Graphics/Metal:** Host-side `scion-metal.dll` / `scion-msl.dll` (and `.so` on Linux) translate Metal/AIR/MSL to Vulkan.

See [docs/architecture.md](docs/architecture.md) and [CONTRIBUTING.md](CONTRIBUTING.md) for full details.

## 2. Repository & Branch Organization

- `upstream`: `https://github.com/inigo99/scion` (read-only reference; never push or open PRs without explicit user approval).
- `origin`: `https://github.com/samuelrubiodev/scion` (active fork).
- Branches:
  - `main`: tracks `upstream/main` cleanly; do not commit directly to `main`.
  - `development`: active development branch; all feature/fix/test work lands here.
  - `ci/setup`: CI/workflow infrastructure branch.
- Key directories:
  - `sdk/include/`: public clean-room headers (`AppKit/`, `Foundation/`, `QuartzCore/`, etc.).
  - `src/`: host (`*.cpp`) and guest frameworks (`foundation/`, `appkit/`, `metal/`, `objc/`, `system/`, `swift/`).
  - `tests/`: regression suites (`objc/`, `c/`, `cpp/`, `gcd/`, `audio/`, `swift/`, `fuzz/`), `tests/build.sh`, `tests/cases.txt`, `tests/run.sh`, `tests/run.ps1`.
  - `scripts/`: `fetch-deps.sh`, `build-dynarmic.sh`, `build-clang-linux.sh`, `build-llvm-mingw.sh`, `package.sh`.
  - `.github/workflows/`: `ci.yml`, `swift.yml`, `heavy.yml`, `release.yml`.

## 3. Clean-Room & Code Style Rules (Mandatory)

Follow [CONTRIBUTING.md](CONTRIBUTING.md) strictly:
- **Clean-room only:** Implement from public documentation, public headers, open-source code under compatible licenses (MIT/Apache/BSD), and observed runtime behavior. Never copy or disassemble Apple closed-source binaries, and never commit Apple SDK/binaries/proprietary `.app` bundles.
- **No GPL** in Scion's libraries; compatible third-party notices go in `THIRD_PARTY_NOTICES.md`.
- **Language & memory:** C11, Objective-C with **MRC** (`-fno-objc-arc`) in `src/`, Objective-C with **ARC** (`-fobjc-arc`) in `tests/objc/`, C++20 on host, Swift 6 in `src/swift/`.
- **Portability:** Guest libraries never call Win32/POSIX host APIs directly; go through `src/hostcalls.h` or `src/uibridge.h`.
- **Comments & commits:** English comments in code (`ponytail:` for intentional shortcuts). Conventional commits without `Co-Authored-By` or AI attribution.

## 4. Build System & Dependency Reuse

- **Core build (fast, minutes):**
  ```sh
  PATH="/usr/lib/llvm-18/bin:$PATH" sh src/build.sh
  PATH="/usr/lib/llvm-18/bin:$PATH" sh tests/build.sh
  ```
  Produces `bin/scion.exe`, `bin/scionw.exe`, `bin/scion`, `bin/lib/*.dylib`, and `out/tests/*_{x86_64,arm64}`.
- **Heavy layers (avoid rebuilding unless changed):**
  - `scion-metal.dll` / `scion-msl.dll` (LLVM 20 MinGW) and Swift libraries (`libswift*.dylib`, `Combine.dylib`, `SwiftUI.dylib`) take hours.
  - Reuse them from the latest fork release, or fallback to `inigo99/scion` releases when `src/metal/mtlbridge.h` and core ABI remain compatible. Never reuse incompatible prebuilt libraries.
- **Packaging (`scripts/package.sh`):**
  - Release mode: `scripts/package.sh <version>` fails if Metal/Swift are missing.
  - Experimental CI mode: `scripts/package.sh <short_sha> --allow-partial` emits `out/scion-<short_sha>-windows-x64.zip` when complete, or `out/scion-<short_sha>-partial-windows-x64.zip` with `MISSING_COMPONENTS.txt` if optional Metal/Swift libraries are absent.

## 5. GitHub Actions & Remote Development

- Standard GitHub-hosted runners only (`ubuntu-24.04`, `windows-latest`; no self-hosted or larger paid runners).
- `ci.yml`: triggers on `push` to `main` and `development`, `pull_request`, and `workflow_dispatch`. Cancels obsolete runs via `concurrency`. Caches `deps/` and `deps/llvm20` (`clang-linux`), builds core + tests, packages `scion-<short_sha>-windows-x64` ZIP artifact, and runs `test` (`wine`, `native`), `windows`, and `fuzz`.
- `swift.yml`: triggers on Swift paths for `main`/`development` and `workflow_dispatch`; caches toolchain and Swift runtime/overlays.
- `heavy.yml`: `workflow_dispatch` only for rebuilding Metal DLLs or Swift libraries.
- `release.yml`: `v*` tags only (kept separate from `development`).
- **GitHub MCP note:**
  - OAuth tokens without the `workflow` scope cannot edit `.github/workflows/*.yml` remotely (`403 Forbidden`); workflow changes must be pushed from a local environment with `workflow` scope (e.g., Antigravity/WSL2). Gemini App can read code, commit to `development`, trigger `workflow_dispatch`, monitor runs, and inspect logs via GitHub Actions MCP tools.
  - Modifying scripts via GitHub MCP `push_files` strips the Git executable bit (`100755` -> `100644`). Always invoke build/test scripts via `bash <script>` (or `sh <script>`) in workflows and inter-script calls, and restore `100755` locally if a remote MCP edit clears it.

## 6. Testing Strategy & Architecture Differences

Always test both `x86_64` and `arm64` (`{arch}` in `tests/cases.txt`):
- **Linux native (`SCION=bin/scion tests/run.sh`):** Fastest validation of core, Foundation, AppKit logic, and software Vulkan (`lavapipe`) under `Xvfb`.
- **Wine (`tests/run.sh`):** Exercises `scion.exe` Win32/PE host behavior under Wine + `Xvfb` + `lavapipe`.
- **Windows cloud runner (`windows-latest`, `tests/run.ps1`):** Real Windows PE execution, but **no Vulkan GPU driver** (`SCION_SKIP='Metal|MSL|AppKit|2D drawing'`) and **no interactive desktop GPU/DWM validation**.
- **Synthetic vs. real GUI:** Passing `SCION_TEST_GUI` / unit tests proves startup and tested selectors, NOT full interactive usability. Real mouse/focus/windowing/GPU behavior on Windows bare metal must be validated on the user's physical machine when needed.
- **x86_64 vs. ARM64 differences:**
  - `x86_64` executes natively; `arm64` runs under Dynarmic JIT and exposes stricter ObjC/Swift ABI, `objc_msgSend` signature, and newer macOS SDK (`minos`) selector gaps earlier than older universal binaries.
  - When adding APIs or fixing bugs, add a focused regression test in `tests/` + `tests/cases.txt` so both architectures verify it in CI.

## 7. Reporting Failures & Progress

When reporting CI or test results:
- Separate **Linux native**, **Wine**, **Windows CI**, **synthetic/unit**, **ARM64 translation**, and **physical Windows GUI** results clearly.
- Cite exact failing job/test names, log lines, and missing components; never report a partial build or startup-only smoke check as full app compatibility.
