# AGENTS.md

## Project

SpaceLens is a native SwiftUI disk-inspection utility for macOS 14 and newer. It discovers mounted volumes, measures filesystem usage, and presents the results as an interactive sunburst chart and an accessible ranked list.

Keep the product name **SpaceLens**. The DaisyDisk screenshots supplied during initial development are visual references only; do not copy DaisyDisk branding, proprietary assets, or exact layouts.

## Repository Map

- `Package.swift` — Swift Package Manager manifest.
- `Sources/SpaceLens/SpaceLensApp.swift` — application entry point and menu commands.
- `Sources/SpaceLens/Models/` — filesystem, volume, scan, and chart-layout data models.
- `Sources/SpaceLens/Models/ScanSessionStore.swift` — in-memory scan cache and selected-folder session models keyed by standardized path.
- `Sources/SpaceLens/Services/DiskScanner.swift` — asynchronous recursive filesystem scanner.
- `Sources/SpaceLens/Services/VolumeDiscovery.swift` — mounted-volume discovery.
- `Sources/SpaceLens/Services/ScanCoordinator.swift` — FIFO queue that bounds how many scans and analyses run at once.
- `Sources/SpaceLens/Services/LocalStorageReset.swift` and `ApplicationRelauncher.swift` — clear the app's own stored state and relaunch it as on first launch.
- `Sources/SpaceLens/Models/AppUpdate.swift`, `Services/UpdateChecker.swift`, `ViewModels/AppUpdateStore.swift`, and `Views/UpdateBannerView.swift` — update notices: version comparison and check policy, the GitHub request, notice state and preferences, and the banner.
- `Sources/SpaceLens/ViewModels/AppViewModel.swift` — application state, navigation, scanning, and macOS actions.
- `Sources/SpaceLens/Views/` — SwiftUI interface and interactive sunburst chart.
- `Sources/SpaceLens/Support/` — formatting, design tokens, and the product identification in `BrandLogo`, `BrandLogoCatalog`, and `StorageItemIcon`.
- `Sources/SpaceLens/Support/StorageItemDescription.swift` and `StorageItemDescriptionCatalog.swift` — path matching and static text explaining well-known folders in the inspector.
- `Sources/SpaceLens/Support/ScanFactCatalog.swift` and `Models/ScanFact.swift` — the facts shown during scans and the deck that deals them without repeats.
- `Sources/SpaceLens/Resources/BrandLogos/` — bundled logo PNGs; regenerate them with `Scripts/generate_brand_logos.sh` from the pinned sources in `Support/BrandLogos/sources.tsv`.
- `Tests/SpaceLensTests/` — XCTest coverage for scanner and chart layout.
- `Scripts/run_self_tests.sh` — framework-free tests for Command Line Tools installations.
- `Scripts/package_app.sh` — release build, `.app` assembly, and stable-identity signing with an ad-hoc fallback.
- `Scripts/resolve_signing_identity.sh` — selects the configured or local development signing identity.
- `Support/Info.plist.in` — app-bundle metadata template.
- `Support/SpaceLensIcon.svg` — app-icon source; edit it, then regenerate `SpaceLensIcon.png` with `Scripts/generate_app_icon.sh`.
- `dist/SpaceLens.app` — generated app bundle; do not edit by hand.

## Required Commands

Run these from the repository root:

```bash
make build
make test
make app
```

- `make test` is the required minimum verification after changes to scanning, models, or chart layout.
- Run `make build` after all source changes.
- Run `make app` when changing app code, bundle metadata, or packaging behavior.
- Full Xcode installations may additionally run `swift test` or the XCTest target in Xcode.

Some Command Line Tools installations have a mismatched default SDK. On such machines, select a compatible SDK explicitly:

```bash
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk swift build
SPACELENS_SDK_PATH=/Library/Developer/CommandLineTools/SDKs/MacOSX15.5.sdk make test
```

Do not hard-code this compatibility override into application source code.

## Filesystem Safety

- SpaceLens is read-only. Never add deletion, moving, cleanup, or automatic file-modification behavior unless the user explicitly requests it.
- **File > Reset SpaceLens…** (`LocalStorageReset`) is the only deletion. It may remove only SpaceLens' own preferences domain and support, cache, and saved-state folders, must not follow symbolic links, and must ask for confirmation first.
- Never follow symbolic links during scanning. This prevents cycles and avoids measuring data outside the selected root.
- Stay on the selected filesystem. Main-disk scans must skip `/System/Volumes` and `/Volumes`, and directory device/inode identities must prevent APFS firmlink duplication.
- Permission errors must be collected and shown as unreadable/protected items; one inaccessible path must not abort an otherwise valid scan.
- Scans must remain cancellable and must not block the main actor.
- Run independent filesystem subtrees through a bounded concurrency limiter. Never create an unbounded task per file or directory.
- Detached scan workers must be wrapped in a cancellation handler; cancelling or replacing a scan must terminate its worker.
- Provider-backed subtrees must be isolated behind a no-progress timeout. A filesystem call that stops responding must be reported as unreadable and must not freeze the remainder of the scan.
- Use allocated file size when available, falling back to logical file size.
- Treat mounted-volume notifications as refresh signals. Do not automatically begin an expensive scan when a disk is mounted.
- Preserve the Full Disk Access explanation. macOS privacy restrictions are expected and are not application failures.
- Gate startup-disk scans on the Full Disk Access preflight. The user must be able to open the macOS privacy pane, cancel, or explicitly continue with current access; folder scans must not be gated.
- The update check in `GitHubReleaseFetcher` is the only network request. It reads GitHub's latest release without credentials and must never send scan data, download a release, or install, replace, or modify the app. Ask before the first automatic check, check automatically at most once a day, and only from a packaged `.app`. Open only HTTPS links on github.com.

## Architecture and State

- Keep filesystem traversal in `DiskScanner`, mounted-disk enumeration in `VolumeDiscovery`, and UI state in `AppViewModel`.
- Perform filesystem work in a detached background task and publish UI changes on the main actor.
- `FileNode.id` is its standardized path. Avoid random identifiers that would destabilize hover, list, or navigation state.
- Keep sunburst geometry in `SunburstLayout` separate from Canvas rendering so it remains independently testable.
- At a volume root, scale the sunburst sweep to used capacity and leave the remaining angle transparent as labeled free space. Folder-only scans use the full circle.
- Sunburst angular width represents byte size; radial level and branch reach represent hierarchy depth. Never fill missing descendants with opaque background rings.
- A navigation path must always start with the current scan root. Breadcrumb navigation truncates this path; drilling into a directory appends to it.
- Scans and analyses are independent. Navigation and starting other work must never cancel them; only an explicit cancel or removing the scanned folder may. `ScanCoordinator` runs at most `defaultMaximumConcurrentActivities` at once and queues the rest in order.
- Requesting a location or analysis that is already active follows it instead of starting a duplicate; restarting an analysis because its folders changed must cancel its own previous run so stale results cannot replace newer results. Batches skip work that is already active.
- A finished background scan is cached but must not replace the location on screen.
- Report all scan and analysis progress through `AppViewModel.activities`, rendered in the panel at the bottom of the sidebar with a cancel control per activity. The only other place progress may appear is `ScanFactsView`. Do not add progress to the toolbar.
- Pages show `ScanFactsView` while work runs: live progress and a rotating fact for the page's topic. With no result yet, it fills the page, or sits beside the live chart for a first disk or folder scan. A refresh over existing results uses `FoldableScanFacts`, which covers them after `ScanFact.revealThreshold` and can be folded to reveal them; the choice to fold is remembered.
- Retain completed disk and selected-folder scans in `ScanSessionStore` for the app session. Returning home clears the current presentation, not the cache; selecting a cached location must offer view or rescan instead of scanning immediately.
- Keep picker-selected folders in the sidebar until removed or the app quits. Removing a folder from the sidebar clears only its session entry and cached scan; it must never modify the folder on disk.
- Retain at most `DiskScanner.retainedChildLimit` direct children per directory. Preserve byte and item totals through the synthetic `Smaller items` aggregate.
- Throttle progress delivery by elapsed time. The visual spinner must animate independently of filesystem progress events.
- Show elapsed time during a scan and preserve the completed scan duration in the results header.

## UI Conventions

- Use native SwiftUI and AppKit APIs; avoid third-party dependencies unless clearly justified.
- Use SF Symbols for interface icons. Do not use emoji as icons.
- Identify products with their real artwork: installed applications, document types, and macOS system folders use their system icon; tools, languages, services, and model publishers use a logo from `BrandLogo`. Add new logos to `sources.tsv`, and check them on light and dark surfaces. Keep SF Symbols for controls, categories, and anything without a brand.
- Match common product names only where a tool's data is expected, as `StorageItemIcon.resolve` does. A project folder named `Cursor` or an npm package named `signal` must keep a generic icon.
- Keep folder descriptions universal and short (200 characters at most): what the location is, what fills it, and what deleting it costs. Match by known location as `StorageItemDescription.resolve` does, so same-named project folders stay undescribed. Descriptions only inform; they must not gain delete actions. Fold text longer than three lines until clicked.
- Keep exactly `ScanFactTopic.factsPerTopic` facts per topic, 240 characters at most, each with a source. Date any figure that can change, say when a number is an estimate or reported by a third party, and re-verify time-sensitive facts against sources before editing them. Facts only inform; they must not suggest SpaceLens deletes anything.
- Load system icons off the main actor through `SystemIconLoader`; a stalled disk must not freeze the interface.
- Support both light and dark appearances through `SpaceTheme`.
- The chart must provide hover feedback, click-to-drill behavior, and context actions without layout shifts.
- Give clickable rows, buttons, and menus outside the chart pointer feedback with `hoverFeedback` from `Support/HoverFeedback.swift`: `.row` for narrow selectable rows, `.surface` for wide panel rows, `.control` for buttons with their own chrome. Leave static cards without it.
- Color cannot be the only way to understand storage data. Maintain the ranked textual item list and accessibility labels.
- Continuous loading animation must respect `accessibilityReduceMotion` and expose a textual accessibility value.
- Every clickable icon-only control needs an accessibility label or useful help text.
- Keep Finder and Terminal actions available from both the chart/list context menus and the current-folder inspector.
- Preserve a minimum usable window size of approximately 1100 × 620 points unless adding a genuinely adaptive compact layout.

## Tests

Add or update tests when changing:

- symbolic-link handling;
- size aggregation and child sorting;
- scan progress or cancellation;
- bounded parallel traversal;
- scan queueing or scans surviving navigation;
- fact counts, rotation, or repeat avoidance;
- unreadable-item behavior;
- stalled provider-directory behavior;
- sunburst proportions, depth limits, or hierarchy;
- navigation-path semantics.

If XCTest is unavailable in the active Command Line Tools installation, update the matching checks in `Scripts/SelfTests.swift` and verify with `make test`.

## Packaging

- `Scripts/package_app.sh` must remain deterministic and may only replace `dist/SpaceLens.app`.
- Keep the executable name, bundle name, and `CFBundleExecutable` synchronized as `SpaceLens`.
- Validate packaged changes with:

```bash
codesign --verify --deep --strict --verbose=2 dist/SpaceLens.app
plutil -lint dist/SpaceLens.app/Contents/Info.plist
```

- Prefer a stable code-signing identity for builds that use privacy-protected resources. The packaging script automatically selects `SpaceLens Local Development`, accepts `SPACELENS_CODESIGN_IDENTITY`, and otherwise warns before falling back to ad-hoc signing.
- Distribution outside the local machine requires a Developer ID certificate, hardened runtime, and notarization; do not claim a local or self-signed build is notarized.

## Change Discipline

- Preserve unrelated user changes.
- Prefer small, focused Swift types and testable pure functions.
- Do not edit generated files in `.build/` or `dist/` manually.
- Update `README.md` when supported macOS versions, permissions, commands, or user-facing features change.
