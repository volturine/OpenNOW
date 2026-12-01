# Qt/native CI

This fork's CI runs in GitHub Actions on [volturine/OpenNOW](https://github.com/volturine/OpenNOW)
on [Blacksmith](https://www.blacksmith.sh) runners. Blacksmith only serves GitHub organizations,
which is why the fork lives under the `volturine` organization; its GitHub App must be installed on
the repository or every job stays queued. `main` is the only long-lived branch.

## Triggers

`qt-ci` runs on pull requests targeting `main`, pushes to `main`, and manual dispatches.
Feature-branch pushes do not start a second copy of the pull-request matrix. Open a PR or
dispatch the workflow to validate a feature branch. Superseded push/PR runs are cancelled;
manual runs remain independent.

`qt-ci` checks Linux x64, Windows x64, and macOS ARM64. Manual package builds also cover
Linux ARM64, Windows ARM64, and Intel macOS x64. The release-candidate workflow builds all
three platforms on x64 and ARM64.

## Runners

| Work | Runner |
| --- | --- |
| Shared checks and small jobs | `blacksmith-2vcpu-ubuntu-2404` |
| Linux x64 checks | `blacksmith-16vcpu-ubuntu-2404` |
| Linux x64 packages | `blacksmith-8vcpu-ubuntu-2404` |
| Linux ARM64 packages | `blacksmith-8vcpu-ubuntu-2404-arm` |
| Windows x64 checks | `blacksmith-16vcpu-windows-2025` |
| Windows x64 and ARM64 packages | `blacksmith-8vcpu-windows-2025` |
| macOS ARM64 checks and packages, `qt-ci` Intel cross-builds | `blacksmith-6vcpu-macos-15` |
| Release-candidate Intel macOS packages | GitHub-hosted `macos-15-intel` |
| Update-signing jobs | `blacksmith-2vcpu-ubuntu-2404`, separate job, no workspace cache |

Pin the Ubuntu version: the signing jobs require Python 3.11 or newer and OpenSSL 3.
Linux Rust targets are kept on Blacksmith sticky disks (`useblacksmith/stickydisk`); other
platforms use `actions/cache`. Blacksmith bills larger machines as multiples of its 2-vCPU
minute (16 vCPU counts 16x, the macOS machine 20x), so a full `qt-ci` run uses far more
than the free monthly allowance.

Windows desktop-application tests are not run by GitHub Actions. Windows x64 checks run
Cargo tests, `ctest -L ci-unit`, and the signed update-helper integration. Windows ARM64 is
cross-built and packaged, not runtime-tested.

Release dispatches must select a branch or tag pointing to `source_commit`; preflight
rejects a different revision. Build jobs check out the workflow's immutable `github.sha`,
not an independently supplied ref, so a dispatch input cannot select code that writes into
the caller's cache scope.

## Caches

No cache is required for correctness: misses rebuild from source, and the test,
packaging, smoke, and signing steps are unchanged.

- **Qt SDK:** `install-qt-action` caches the downloaded SDK and Windows ARM64 host tools.
- **Rust:** `.github/actions/rust-build-cache` saves complete Cargo target directories,
  including vendored native libraries, build-script outputs, and Cargo fingerprints, on a
  Blacksmith sticky disk on Linux and as `actions/cache` archives elsewhere. Keys separate operating systems, architectures, caller
  namespaces, Rust and native toolchains, ABI settings, and the committed vendor tree,
  then the lockfiles and source commit, with compatible fallbacks. Cargo still checks
  source changes, features, profiles, and dependency versions; a cache hit is not
  permission to skip a build or a test. The cache does not include Cargo credentials,
  configuration, installed tools, or release signing material.
- **Qt C++:** `ccache-action` persists a compressed compiler cache, capped at 1 GB per
  platform/architecture. CMake uses `ccache` as its compiler launcher, including Windows
  Ninja Multi-Config builds.
- **SDL3:** `actions/cache` persists only the Release installation. Keys include the SDL
  release, host and target architecture, compiler/CMake identity, macOS deployment target,
  and recipe hash. There is deliberately no partial-key restore for this prebuilt dependency.

Nightly package jobs and release candidates share one cache namespace per platform;
`opennow-qt/tests/test_ci_workflow.py` pins that alignment. All compiler and dependency
caches distinguish the target architecture, including cross-builds on the same host.

Rust caches are written only by push or manual runs on `main` that have the triggering
commit checked out. Pull requests and manual runs on other branches only restore. GitHub
scopes caches by branch, so feature branches can read `main`'s caches but not the reverse.
GitHub keeps 10 GB of caches per repository and evicts the least recently used; Rust
targets for several operating systems and architectures compete for that space, so expect
an occasional cold build.

## Native checks

Qt and native dependencies are installed before Cargo compilation. The native check
runner uses independent core, streamer, and Qt lanes with a bounded CPU budget and
separate logs. Core tests finish before the signed-helper integration test cleans and
rebuilds their shared target. That integration test keeps its single-threaded execution
and ephemeral signing key.

Each Qt build directory has one CTest scheduler. Full package performance acceptance does
not overlap external Rust workloads.

## Manual build experiments

The manual `qt-ci` workflow builds Intel macOS packages on the Apple Silicon runner. It
builds x86_64 libraries and applications with native ARM compiler tools, then runs target
Rust tests and packaged-app checks through Rosetta. Rosetta checks do not validate
Intel-specific GPU behavior. These packages support nightly signing and publication after
the unchanged artifact checks and protected signing approval.

The same workflow accepts `linux_arm64_host=x64` to benchmark an additional ARM64 Linux
release and all Qt test executables cross-built on the x64 runner, alongside the native
ARM64 baseline. The default is `native`. A separate Ubuntu 24.04 ARM64 development sysroot
is downloaded and extracted without installing ARM programs on the host. The ARM runner
then restores the build/test tree without rebuilding, verifies its revision, version,
paths, file hashes, ELF architecture and CTest inventory, and runs the complete CTest,
AppImage, bundled-DEB and smoke checks. No tests run under emulation. This option disables
nightly signing and publication, and Flatpak is not cross-compiled. Run it with
`linux_arm64_host=x64` and `publish_nightly=false`.

## Measuring changes

The first run after a compiler, cache-key, or recipe change can be cold. Use two
consecutive runs on the same commit to tell a cold cache from a warm one, and a
subsequent source edit to check incremental invalidation. Changes to vendored sources
must rebuild the affected native library.

The `native-check-diagnostics-*` artifacts contain separate lane logs, elapsed times,
the Qt JUnit report, and Cargo timing reports from test compilation. Compare those phase
times, the CCache Statistics job summaries, cache restore/save logs and total job time,
including cache transfer, before claiming a speedup. A workflow's creation time and its
first job's start time show queueing delays, which are separate from build performance.

Local checks for the cache and release trust contracts:

```sh
python3 -m unittest discover -s opennow-qt/tests -p test_ci_build_cache.py
python3 -m unittest discover -s opennow-qt/tests -p test_ci_release_trust.py
actionlint .github/workflows/qt-ci.yml .github/workflows/qt-release-candidate.yml
```

The native Windows build and packaging still need Windows CI, and desktop runtime
validation must be run separately on Windows. Production signing is not exercised by
ordinary PR validation.

References: [Cargo build timings](https://doc.rust-lang.org/cargo/reference/timings.html),
[GitHub cache matching](https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching),
[Blacksmith runners](https://docs.blacksmith.sh/blacksmith-runners/overview).
