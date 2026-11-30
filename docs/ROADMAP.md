# NotchDeck → platform: roadmap

> Status: approved 2026-11-30. This is a living document: tick items off and correct facts as phases land.
> Baseline: commit `4a03dfc` (mac v0.2.1, windows-v0.1.0). Paths are relative to the repo root; Windows paths are relative to `windows/NotchDeck/`.
> "ASSUMPTION" marks anything not verified in code or current docs.

## Context

NotchDeck ships as two apps (Swift/AppKit for macOS, WPF/.NET 10 for Windows). Each has a hard-coded tab enum, flat `show*` toggles, a single island on one screen, no auto-update and a manual release process. The strategy is to make NotchDeck itself the product. Every new feature becomes a **module**, and each module gets a launch ("a free alternative to X, built into NotchDeck"). That needs four things: a module architecture shared in concept across platforms, a release and update pipeline so modules reach users, multi-monitor and placement flexibility, and then the modules themselves.

---

## 1. Current state (verified)

### Corrections to the original brief
| Claim in the brief | Reality |
|---|---|
| Swift 6 | swift-tools **6.0**, but **`.swiftLanguageMode(.v5)`** (`Package.swift:12,30`). Strict concurrency is off. Not changing this here. |
| Windows release is single-file | True only from the CLI. The `.csproj` has no `PublishSingleFile`, `SelfContained` or `RuntimeIdentifier` (they're passed in `windows/README.md:61` and `build.yml:58-60`). Only `<Version>0.1.0` is set (`NotchDeck.csproj:20`); `app.manifest:3` has its own `0.1.0.0`. |
| Shelf needs persistence work | **Mac already persists it** as `shelf.bookmarks` in UserDefaults (`Widgets/Shelf/Shelf.swift:17,68-83`). **Windows doesn't** (in-memory `ShelfModel`). Clipboard isn't persisted on either platform (by design). |
| Mac has no screen-change handling | It does: `didChangeScreenParametersNotification` → `layout()` (`Notch/NotchWindow.swift:91-92`). It only re-places the single panel. The observer token is never stored. |
| CI builds = releases | CI signs **ad hoc** (`Scripts/bundle.sh:40`, no `signing.env` on the runner). Releases since v0.2.1 were built locally with "NotchDeck Local Signing" (`Scripts/setup-signing.sh:19`). A CI-built release would break Accessibility for every user. |
| Volume/brightness HUD on both platforms | Mac only (`Widgets/MediaKeys/MediaKeys.swift`, CGEvent tap at :61). Windows has no audio-endpoint code. |

### Feature matrix
| Module (ID) | macOS | Windows |
|---|---|---|
| `nowPlaying` | `Widgets/NowPlaying/*`: mediaremote-adapter v0.9.1 via `/usr/bin/perl` (`NowPlayingBackends.swift:61-64,106`), AppleScript fallback (`NowPlaying.swift:15-18`) | `Widgets/NowPlayingModel.cs`: GSMTC (:22,:69) |
| `calendar` | `Widgets/Calendar/Calendar.swift`: EventKit only (`requestFullAccessToEvents` :38) | `Widgets/CalendarModel.cs`: iCal URLs only, Ical.Net 4.3.1, 15-minute refresh (:36), today and tomorrow, max 8 events (:73-96). No COM or Graph. |
| `shelf` | `Shelf.swift`: AirDrop (:60-64), persisted | `ShelfModel`/`ShelfView`: drop target (`IslandWindow.xaml.cs:273-301`), not persisted, no share |
| `clipboard` | `Clipboard.swift`: 0.5 s poll, 25 items | `ClipboardMonitor.cs`: `WM_CLIPBOARDUPDATE`, 25 items, skips private copies |
| `timer` | `Timer.swift` + notifications | `TimerModel` + tray toast (`App.xaml.cs:67-71`) |
| `battery` | `Battery.swift` (IOPS), header badge plus charging transient | `BatteryMonitor.cs` (`GetSystemPowerStatus`, 20 s poll) |
| `hud` | `MediaKeys.swift`: Accessibility | — |
| `macros` | `Macros/*`, Macro Studio, CGEvent tap (`MacroEngine.swift:28`), Carbon hotkeys (:657); JSON in `~/Library/Application Support/NotchDeck/Macros/<id>.json` | `Macros/*`, LL hooks (`Interop/LowLevelInputHook.cs:45`); JSON in `%APPDATA%\NotchDeck\Macros\<id>.json`. Neither has a schema version field. |

### Monolith points the module architecture replaces
- **Mac**
  - `NotchViewModel.Tab` (`Notch/NotchViewModel.swift:7-20`); `visibleTabs` (:108-118); `accessory` priority logic (:89-101)
  - Switches over tabs: `NotchViews.swift:78,211-220,252`, `NotchWindow.swift:199`, `PreviewRenderer.swift:35-45`
  - Flat toggles: `App/AppSettings.swift`, UserDefaults keys `settings.widget.{calendar,nowPlaying,shelf,clipboard,timer,battery,hud,macros}`, `settings.liveActivities`, `settings.screen`, `settings.hoverDelay`, `settings.collapseDelay`, `settings.macros.*` (registered :51-67). No schema version.
  - Settings UI: `Settings/SettingsView.swift:58-103` (Widgets tab)
- **Windows**
  - `IslandTab { Home, Shelf, Clipboard, Timer, Macros }` (`Island/IslandViewModel.cs:13`); `IsTabVisible` (:112-120); `IslandAccessory` (:16)
  - Start/stop on toggle (:68-95)
  - `Core/AppSettings.cs`: `%APPDATA%\NotchDeck\settings.json`, camelCase keys `showNowPlaying, showCalendar, showShelf, showClipboard, showTimer, showMacros, showBattery, liveActivities, openDelayMs, closeDelayMs, hideInFullscreen, calendarFeeds, recordMouseMoves, recordHotkey, playLastHotkey`. No version; a JSON that fails to parse silently resets to defaults (:37-41).

### Island and window facts
- **Mac**
  - One `NotchPanel` (`NotchWindow.swift:75`), `NotchGeometry.resolve` picks one screen (:12-22). The virtual notch is 180 pt × menu-bar height (:34-38).
  - Closed size = notch + 2×accessory side width. Open size = 640 × (notch + 176) (`NotchViewModel.swift:33-57`).
  - Hover works by polling `NSEvent.mouseLocation` from 3 NSEvent monitors (`NotchWindow.swift:135,138,142`). They are installed once and never removed.
  - `isPointOverIsland` converts using `NSScreen.screens.first` (:96-100).
- **Windows**
  - `Left = (PrimaryScreenWidth - Width)/2; Top = 0` (`IslandWindow.xaml.cs:79-80`). Closed 150×7 idle / 250–280×30 with activity; open 720×250 (`IslandViewModel.cs:138-145`).
  - Click-through comes from toggling `WS_EX_TRANSPARENT` (:69-72, :83-89).
  - Hover uses a 40 ms `GetCursorPos` poll (:47,:95).
  - Handles `DpiChanged` and `DisplaySettingsChanged` (:55-56,:64) but has no `WM_DPICHANGED` hook. Primary monitor only.

### Release facts
- **CI:** `build.yml` runs on push to main and on PRs. It does mac build + `swift test`, an Intel preview smoke test, and a Windows x64/arm64 publish. There are no tags, release, appcast or signing.
- **Signing scripts:** `bundle.sh` has no `--options runtime`, `--timestamp` or entitlements, so builds can't be notarized as they are. It packages `build/NotchDeck.zip`, which is renamed by hand.
- **Tags:** `v0.1.0`, `v0.2.0`, `v0.2.1`, `windows-v0.1.0`. Info.plist: `0.2.1` / `CFBundleVersion 3`. Bundle ID `io.github.notchdeck.NotchDeck`.
- **Tests:** mac has `Tests/NotchDeckTests/MacroTests.swift` only (15 tests). Windows has **no tests**.
- **Licence:** MIT (`LICENSE`).

---

## 2. Target architecture

### 2.1 Concepts (identical on both platforms)
- **Module**: stable string ID (camelCase, never renamed), display name, glyph, `placements` (home card / tab / header badge / live activity / background), required permissions, `defaultEnabled`, optional minimum OS, own settings, a start/stop lifecycle, and optional views (tab, home card, settings section).
- **ModuleRegistry**: a static ordered catalogue of module types (compiled in; no dynamic loading until Phase 6).
- **ModuleHost**: an observable runtime. It instantiates enabled modules, starts/stops them on toggle, exposes `visibleTabs`, `homeCards` and `headerBadges`, and arbitrates **live activities** by priority.
- **Core transients** (volume, brightness, charging) stay a core channel with top priority. They aren't module activities, which preserves today's behaviour (`NotchViewModel.swift:89-101`).
- **Home** is a core container, not a module. Modules contribute cards to it.

Canonical IDs, kept in a new `shared/modules.json` and checked by tests on **both** platforms:

`nowPlaying, calendar, shelf, clipboard, timer, battery, hud (mac-only), macros`

Later modules: `teleprompter, appVolume, readAloud, capture, focusTracker`.

### 2.2 Swift signatures
```swift
struct ModuleID: RawRepresentable, Hashable, Codable, Sendable { let rawValue: String }
struct ModulePlacement: OptionSet { static let homeCard, tab, headerBadge, liveActivity, background }
enum ModulePermission: String { case accessibility, calendar, notifications, appleEvents,
                                      microphone, speechRecognition, systemAudioCapture, screenRecording }

struct LiveActivity: Identifiable {
    let id: ModuleID; let priority: Int; let sideWidth: CGFloat
    let leading: AnyView; let trailing: AnyView
}

@MainActor protocol NotchModule: AnyObject {
    static var id: ModuleID { get }
    static var displayName: String { get }
    static var symbol: String { get }
    static var placements: ModulePlacement { get }
    static var permissions: [ModulePermission] { get }
    static var defaultEnabled: Bool { get }
    static var isAvailable: Bool { get }          // e.g. macOS 14.2 for appVolume
    init(context: ModuleContext)
    func start(); func stop()
    var liveActivity: LiveActivity? { get }       // @Observable-backed
    func makeTabView() -> AnyView?
    func makeHomeCard() -> AnyView?
    func makeSettingsView() -> AnyView?
}

struct ModuleContext { let settings: ModuleSettings; let host: ModuleHostAPI }   // requestExpand, showTransient, openTab
@MainActor @Observable final class ModuleHost {
    init(registry: [any NotchModule.Type], store: SettingsStore)
    var visibleTabs: [ModuleID] { get }; var homeCards: [ModuleID] { get }
    var currentActivity: LiveActivity? { get }
    func setEnabled(_ id: ModuleID, _ on: Bool)
}
struct ModuleSettings {                            // scoped key-value: "modules.<id>.<key>"
    func bool(_ key: String, default: Bool) -> Bool; func set(_ v: Bool, for key: String) // + string/double/codable
}
```

### 2.3 C# signatures
```csharp
public static class ModuleIds { public const string NowPlaying = "nowPlaying", Calendar = "calendar", ... }
[Flags] public enum ModulePlacement { HomeCard = 1, Tab = 2, HeaderBadge = 4, LiveActivity = 8, Background = 16 }
public sealed record LiveActivity(string ModuleId, int Priority, double SideWidth, object Leading, object Trailing);

public interface INotchModule : IDisposable {
    string Id { get; } string DisplayName { get; } string Glyph { get; }
    ModulePlacement Placements { get; } IReadOnlyList<ModulePermission> Permissions { get; }
    bool DefaultEnabled { get; } bool IsAvailable { get; }
    void Start(ModuleContext ctx); void Stop();
    LiveActivity? CurrentActivity { get; } event EventHandler? ActivityChanged;
    FrameworkElement? CreateTabView(); FrameworkElement? CreateHomeCard(); FrameworkElement? CreateSettingsView();
}
public sealed class ModuleHost : INotifyPropertyChanged { /* same API as Swift */ }
```

### 2.4 Settings schema v2 and migration
- **Logical keys are the same on both platforms:**
  - `schemaVersion`
  - `modules.order`
  - `modules.<id>.enabled`
  - `modules.<id>.<setting>`, e.g. `modules.calendar.feeds`, `modules.macros.recordHotkey`
  - `island.*`: `openDelayMs`, `closeDelayMs`, `liveActivities`, `hideInFullscreen`
  - `displays.<displayId>.*`
  - `appearance.*`
  - `updates.channel`, `updates.autoCheck`
- **Mac:** UserDefaults with those dotted keys. Add `SettingsStore` and `SettingsMigration.swift`.
  - Migrate v1 → v2 by reading the **persistent domain only**, not registered defaults. Mapping: `settings.widget.X → modules.X.enabled`, `settings.macros.* → modules.macros.*`, `settings.hoverDelay` (s) → `island.openDelayMs`, and so on.
  - Write `schemaVersion = 2` and **keep v1 keys untouched** for one release so a downgrade still works.
  - `shelf.bookmarks` → `modules.shelf.bookmarks`, with the old key kept as a fallback.
- **Windows:** `settings.json` becomes `{ "schemaVersion": 2, "island": {...}, "modules": { "shelf": { "enabled": true, ... } }, ... }`.
  - The migration parses into `JsonNode` first, maps `showShelf → modules.shelf.enabled` and the rest, and backs up the original to `settings.v1.json` before the first v2 write.
  - It also fixes the silent reset: an unparseable file is copied to `settings.corrupt-<ts>.json` before defaults are used.
- **Macro JSON:** no change in Phase 0. A later `"schemaVersion"` field must be optional, with a missing value meaning v1.
- **Tests:**
  - Mac: `Tests/NotchDeckTests/SettingsMigrationTests.swift` using an isolated `UserDefaults(suiteName:)`.
  - Windows: new `windows/NotchDeck.Tests` xUnit project, with v1 JSON fixtures. Both suites assert IDs against `shared/modules.json`.

### 2.5 Folder layout (minimal churn: **no** `Widgets/ → Modules/` rename)
```
shared/modules.json                         # canonical IDs, placements, platform availability
Sources/NotchDeck/Core/Modules/             # NotchModule.swift, ModuleHost.swift, ModuleRegistry.swift, LiveActivity.swift
Sources/NotchDeck/Core/Settings/            # SettingsStore.swift, SettingsMigration.swift (AppSettings becomes a facade)
Sources/NotchDeck/Core/Updates/             # UpdaterController.swift (Sparkle)
Sources/NotchDeck/Widgets/<X>/<X>Module.swift   # adapter per existing widget
windows/NotchDeck/Core/Modules/             # INotchModule.cs, ModuleHost.cs, ModuleRegistry.cs
windows/NotchDeck/Core/Settings/            # SettingsStore.cs, SettingsMigration.cs
windows/NotchDeck/Core/Updates/             # UpdateService.cs (Velopack)
windows/NotchDeck/Widgets/<X>Module.cs
windows/NotchDeck.Tests/
```

---

## 3. Phases

### Phase 0: foundation (≈3–4 weeks)

**Reordered within Phase 0: release pipeline and updaters first, then the module refactor.** Every release before the updater ships is another manual download for every user. The module refactor is also the riskiest change, so it should reach users through a channel that can push a fix the same day.

**PR sequence:**
- [x] **0.0** `docs/ROADMAP.md` (#1)
- [x] **0.1** Version source and release workflow (see §6) (#2)
- [x] **0.2** Sparkle on Mac (#3)
- [x] **0.3** Velopack on Windows (#4)
- [x] **0.4** Ship **v0.3.0** on both platforms, the last manual update (#5; published 2026-11-30, plus fixes #6, #7)
- [x] **0.5** Mac module core plus settings v2 migration (no UI change) (this PR). `AppSettings` keeps its property names on top of the v2 keys; `ModuleHost` is wired in with 0.7a.
- [x] **0.6** Same on Windows, plus the test project (this PR). Core logic lives in `windows/NotchDeck.Core` (no WPF) so `windows/NotchDeck.Tests` also runs on macOS/Linux; unreadable settings are kept as `settings.corrupt-<date>.json`.
- [x] **0.7a/b** Port widgets to modules. Mac (0.7a, #11): the island's tabs, Home cards, header badge and live activity come from `ModuleHost`; `Tab` and the `show…` switches are gone. Windows (0.7b): `ModuleHost` starts/stops the widgets, decides which tabs can open and picks the live activity; the island's XAML pages and the `Show…` switches stay (same `modules.<id>.enabled` values) until 0.8 builds Settings from the registry.
- [ ] **0.8** Settings UI generated from the registry. Mac done in 0.8a (Widgets tab from the module list; module options via `makeSettingsView()`). Windows (0.8b): Settings switches from the catalog.
- [ ] **0.8c** Windows island's tab buttons, pages and Home cards from the running modules (`Create…View`), replacing the fixed XAML and `Show…` bindings. Needs checking on a Windows PC while reviewing.
- [ ] **0.9** Homebrew tap and winget. Cask, winget manifests and `distribute.yml` added (#15). Tap `AIvanov971/homebrew-tap` is live (passes `brew audit`; install needs `brew trust`) and `HOMEBREW_TAP_TOKEN` is set. Waiting on the first winget submission and `WINGET_TOKEN`.

#### Auto-update on Mac: Sparkle 2 (2.10.x, MIT, SPM)
- **Signing:** Sparkle accepts an update if the **EdDSA signature is valid *or*** the Apple code signature is valid and matches. EdDSA alone is enough, so the self-signed identity works with no Developer ID needed.
  - Accessibility survives only if the **same identity** signs every release. That's a TCC requirement, separate from Sparkle.
  - Updates installed by Sparkle don't trigger "Open Anyway" again. ASSUMPTION: Sparkle doesn't carry the quarantine attribute onto installed updates.
- **Files:**
  - `Package.swift` (add the Sparkle dependency)
  - `Core/Updates/UpdaterController.swift` (`SPUStandardUpdaterController`)
  - "Check for Updates…" in `NotchDeckApp.swift` MenuBarExtra and in Settings → About
  - `updates.autoCheck` and `updates.channel` settings; the channel maps to `allowedChannels` (`beta`)
  - `Info.plist`: `SUFeedURL`, `SUPublicEDKey`, `SUEnableAutomaticChecks`
  - `bundle.sh`: copy `Sparkle.framework` into `Contents/Frameworks`, add an rpath `@executable_path/../Frameworks`, and sign the framework and its XPC services/Autoupdate with the same identity, inside-out
- **Appcast:** built by `.github/workflows/appcast.yml` when a release is *published* (never from a draft), using `sign_update` and `Scripts/update-appcast.py`, with the EdDSA private key in the `release` environment. The feed itself is signed too (`SURequireSignedFeed`). Published to **GitHub Pages** (`gh-pages` branch, `https://aivanov971.github.io/NotchDeck/appcast.xml`) with all items. Beta items carry `<sparkle:channel>beta</sparkle:channel>`.
- **Risks:**
  - SwiftPM binary target combined with per-arch `--triple` builds plus `lipo` (`bundle.sh:54-68`). Sparkle is a universal xcframework, so copy it once and don't lipo it. Verify on the Intel runner (`build.yml` mac-intel job).
  - EdDSA key loss means no more updates. Back it up offline.

#### Auto-update on Windows: Velopack (recommended) vs a custom GitHub check
| | Velopack 1.2.x (MIT) | Custom check + self-replacing exe |
|---|---|---|
| Effort | ~2–3 days | ~1 week, plus edge cases (locked exe, rollback, arm64) |
| Deltas, channels, rollback | built in | none |
| Signing hook | `vpk pack --signParams` / Azure flags | manual |
| Install model | Setup.exe → `%LocalAppData%\NotchDeck`, no admin; also emits a portable zip | portable only |

**Recommendation: Velopack.**
- **Changes:** `App.xaml.cs` gets a custom `Main` that calls `VelopackApp.Build().Run()` first. `Core/Updates/UpdateService.cs` uses `UpdateManager` + `GithubSource` (prerelease releases are the beta channel). The Settings window gets a "Check for updates" button and an auto-check toggle.
- **Launch at login:** the HKCU Run entry (`AppSettings.cs:118-150`) must point to Velopack's stable stub exe, not the versioned folder.
- **Data:** `settings.json` and macros in `%APPDATA%` are untouched by installs and updates.
- **Risks:**
  - Single-file publish combined with Velopack is undocumented (ASSUMPTION it's fine). Fallback: publish a non-single-file folder, since Velopack handles packaging anyway.
  - Existing portable-zip users need one manual move to Setup.exe. Explain this in the release notes.

#### Code signing and SmartScreen (Windows)
- **Azure Artifact Signing** (formerly Trusted Signing) is **not available to individuals outside the US/CA**. A Bulgarian individual can't use it; an EU-registered company could.
- **Recommendation: apply to SignPath Foundation** (free for OSS; MIT qualifies; needs an automated CI build and MFA; SignPath is listed as the publisher).
- Fallback: an OV certificate from a cloud HSM vendor (ASSUMPTION ≈ €200–400/yr), or stay unsigned.
- SmartScreen reputation still builds up per file even when signed.

#### Release workflow (`.github/workflows/release.yml`)
- **Trigger:** tag `v*`. A tag containing `-` (e.g. `v0.4.0-beta.1`) becomes a prerelease on the beta channel.
- **Jobs:**
  1. **mac:** import the p12 from secrets into a temp keychain → `bundle.sh` → **assert the designated requirement matches `Scripts/designated-requirement.txt`** (this guard stops a release from silently breaking TCC) → zip → `sign_update`.
  2. **windows:** x64 and arm64 → `dotnet publish` → `vpk pack` (plus SignPath once approved).
  3. **publish:** `gh release create` as a **draft**, assets `NotchDeck-macOS-vX.Y.Z.zip`, Velopack assets, `NotchDeck-Windows-vX.Y.Z-{x64,arm64}.zip` → regenerate the appcast → push to `gh-pages` → bump the tap cask → open a winget PR.
- The draft is published by hand. That's the human gate.
- **Secrets:** `MAC_SIGNING_P12`, `MAC_SIGNING_P12_PASSWORD`, `SPARKLE_ED_PRIVATE_KEY`, `HOMEBREW_TAP_TOKEN`, `WINGET_TOKEN`. Put them all in a GitHub **Environment "release"** with the maintainer as required reviewer.
- **Security note:** a leaked signing p12 lets any binary inherit NotchDeck's Accessibility grant on users' machines. Keep it in an environment-protected secret only.

#### Versioning (both platforms, one scheme)
- One SemVer and **one tag `vX.Y.Z`**, with **one GitHub Release** carrying both platforms' assets.
- Next release is **v0.3.0** for both (Windows jumps 0.1.0 → 0.3.0). The old `windows-v*` tags stay as history.
- `CFBundleVersion` = `(major*10000 + minor*100 + patch)*100 + 99` for a final release, `+ N` for `-beta.N` (0.3.0 → 30099, 0.4.0-beta.1 → 40001, 0.4.0 → 40099; all greater than today's 3). This keeps Sparkle's ordering monotonic, betas included.
- `Scripts/set-version.sh X.Y.Z` updates `Info.plist` (both keys), `NotchDeck.csproj <Version>` and `app.manifest` together. The workflow fails if the tag doesn't match them.

#### Distribution channels
- **Homebrew:** official homebrew/cask is disabling casks that fail Gatekeeper (Homebrew 5.0 → Sept 2026), and `--no-quarantine` is deprecated.
  - Without Developer ID: a **personal tap** `AIvanov971/homebrew-tap`, `Casks/notchdeck.rb` with `auto_updates true` (installed with `brew install --cask aivanov971/tap/notchdeck`).
  - With Developer ID and notarization: submit to official homebrew/cask once it meets their notability bar (ASSUMPTION about the exact thresholds).
- **winget:** submit `AIvanov971.NotchDeck` via `wingetcreate` (v1.28). Use the Velopack Setup.exe as `InstallerType: exe` with silent switch `--silent` (ASSUMPTION: verify the Velopack CLI switch). Zip with `NestedInstallerType: portable` is an accepted fallback. Signing isn't required, but Defender/AV scans are.

**Acceptance criteria (Phase 0):**
- Pushing `v0.3.0` produces a draft release with mac and Windows assets, an updated appcast and a tap bump, with no manual steps beyond publishing the draft.
- Mac v0.3.0 → v0.3.1 updates through Sparkle **with Accessibility still granted** (`--diagnose-permissions` shows the same designated requirement).
- Windows v0.3.0 → v0.3.1 updates through Velopack. Settings and macros are intact; launch-at-login still works.
- Existing v1 settings on both platforms migrate with every toggle preserved. Downgrading to v0.2.1 still reads the old keys.
- `Tab`/`IslandTab` enums and `show*` properties are gone. Tabs, home cards, badges and live activities come from `ModuleHost`, and the IDs match `shared/modules.json` (tested on both sides).
- `swift test`, `make app` and `dotnet build` / `dotnet test` all pass in CI.

**Manual test checklist (Phase 0):**
- [ ] Install v0.2.1 with Accessibility granted → install v0.3.0 → the HUD and macros still work without re-granting.
- [ ] On v0.3.0, menu bar "Check for Updates…" with a v0.3.1 draft published → update dialog → relaunch → version is 0.3.1 → HUD works.
- [ ] Toggle off Clipboard and Timer on v0.2.1 → update → both still off. Toggle on → the tab reappears without a restart.
- [ ] Windows: run the portable 0.1.0 → install Setup 0.3.0 → settings and macros carry over. Settings → Check for updates finds 0.3.1 → it applies and restarts.
- [ ] Corrupt `settings.json` by hand → the app starts with defaults, and a `settings.corrupt-*.json` backup exists.
- [ ] Live-activity priority: start the timer while music is playing → the timer wins. Change the volume → the HUD transient overrides both.

### Phase 1: Mac, one notch per monitor (≈2 weeks)

**Goal:** one island per `NSScreen`, rebuilt on any display change, sharing a single module host.

**Changes:**
- **`Notch/NotchWindow.swift`:**
  - Split it into `IslandSceneManager`, a singleton that owns `[DisplayKey: IslandController]` and the **single** set of NSEvent monitors.
  - It routes mouse position to the island whose screen contains it, and keeps the observer token so it can be removed.
  - It rebuilds by **diffing** (it doesn't tear everything down) on `didChangeScreenParametersNotification`.
  - Mirroring: skip screens where `CGDisplayMirrorsDisplay(id) != kCGNullDirectDisplay`.
- **`IslandController`:** one per screen, owning its `NotchPanel`, `NotchGeometry` and `IslandState` (isExpanded, selectedTab).
- **`NotchViewModel`:** keeps only shared data. **Only one island can be expanded at a time.**
- **`DisplayKey`** = `CGDisplayCreateUUIDFromDisplayID` string. It's stable across reconnects; display IDs and indices aren't.
- **`macros.isPointOverIsland`** checks all islands (it's at `NotchWindow.swift:96` today, using `screens.first`).
- **Settings:** `displays.<uuid>.enabled`, `displays.<uuid>.modules` (optional subset; empty means all), `island.liveActivityScreen = all | builtIn | main | <uuid>`. `settings.screen` is migrated: `builtIn` → live activities on built-in, all screens enabled.
- **Settings UI:** a new "Displays" tab listing connected and remembered displays.

**Pill on screens without a notch (proposed sizes, made adjustable by a hidden debug setting):**
- **Visible:** 64 × 4 pt capsule, top-centre, flush with the top edge, 70% white on dark or black on light menu bar.
- **Hover zone:** 200 × 8 pt from the top edge. It's mouse polling, so it never steals clicks from menu items.
- **With a live activity on that screen:** grows to the closed-island size at menu-bar height (today's virtual notch, 180 pt + sides).
- **Debug and preview:** `debug.showHitAreas` draws the hot zone. Extend `--render-previews` with a pill frame.
- **Edge cases:**
  - Menu bar auto-hidden (`visibleFrame.maxY == frame.maxY`): keep the 4 pt pill and lengthen the open delay by 150 ms so it doesn't fight the menu-bar reveal.
  - Full-screen Space: hide the pill (`NSWorkspace.activeSpaceDidChangeNotification` plus a check for a full-screen window on that screen). ASSUMPTION about the most reliable detection; prototype first.
  - "Displays have separate Spaces" off: panels use `.canJoinAllSpaces` plus `.fullScreenAuxiliary` on every screen. Verify there's no flicker on Space switch.
  - Clamshell: the built-in display disappears → diff removes its island → reconnect restores the settings by UUID.

**Risks:** a coordinate-space mix-up (CG top-left vs Cocoa bottom-left) per screen, which needs a unit-tested helper. Panel level `mainMenuWindow+3` on secondary screens.

**Acceptance criteria:**
- N connected displays give N islands (minus disabled and mirrored ones).
- Plug and unplug 10× → no leaked panels (Debug menu shows the panel count), and still exactly 3 event monitors.
- Per-display toggles survive a reconnect.

**Manual test checklist:**
- [ ] MacBook alone → the notch island works as before.
- [ ] Plug in an external monitor → a 4 pt pill appears top-centre within 1 s → hover it → the panel opens on that monitor → move the pointer away → it closes.
- [ ] Hover the built-in notch while the external one is open → the external closes and the built-in opens.
- [ ] Close the lid (clamshell) → the external island remains → open the lid → the built-in island returns.
- [ ] Mirror displays → one island.
- [ ] Set live activities to "built-in only" → play music → the activity shows only on the notch.
- [ ] Full-screen Safari on the external monitor → the pill is hidden there.
- [ ] Auto-hide menu bar → the pill is still hoverable, and the menu bar still reveals.
- [ ] Drag a file to the pill on the external monitor → it opens on the Shelf tab.

### Phase 2: Windows placement, customisation and calendars (≈4–5 weeks)

**2a. Moveable island**
- **New placement model:** `Core/Placement/IslandPlacement.cs`, a record holding:
  - `MonitorKey`: device path from `QueryDisplayConfig` / `DISPLAYCONFIG_TARGET_DEVICE_NAME.monitorDevicePath`. It's stable, unlike `\\.\DISPLAY1`.
  - `Edge`: Top | Bottom | Left | Right | Free
  - `Along`: 0..1 position along the edge
  - `FreeX`, `FreeY`: fractions of the work area
- **Positioning:** always inside `MONITORINFO.rcWork`, so it avoids the taskbar. Positions are computed in **physical pixels** and applied with `SetWindowPos`, which avoids WPF DIP mix-ups on mixed DPI. Add a `WM_DPICHANGED` hook via `HwndSource` (missing today). Monitor reconnects fall back to the primary monitor while keeping the saved placement for when it returns.
- **Moving:**
  - A drag grip in the open header, using manual drag because the window is `WS_EX_NOACTIVATE`.
  - A tray item "Move island…" enters move mode. Snapping within 24 px to edges, corners and the centre line, with guides shown.
- **Left/right edges:** the closed pill becomes vertical, and the panel opens inward.
- **Changes:** `Island/IslandWindow.xaml(.cs)` (replace `Reposition` :77-81), the hot-zone math (:126-161), and the new `Core/Placement/*` and `Interop/DisplayConfig.cs`.

**2b. Customisation**
- `appearance.closedWidth/closedHeight/openWidth/openHeight/cornerRadius/background(#AARRGGBB)/opacity/theme(system|dark|light)`, plus the existing `island.openDelayMs`.
- Per-island module subset.
- **Multiple islands:** `IslandManager` with one `IslandWindow` per configured monitor (max one per monitor in v1).
- **Click-through must work for every edge:** the `SetClickThrough` toggle is per window and already independent of position. Keep it that way.

**2c. Calendar: shared `CalendarProvider` abstraction** (Windows first, reused on Mac in Phase 3)
```
CalendarSourceKind: eventKit | outlookDesktop | microsoftGraph | google | caldav | ics
CalendarSource   { id: UUID, kind, displayName, accountHint, calendars: [CalendarRef] }     // in settings, no secrets
CalendarRef      { id, name, colorHex, enabled }
CalendarEvent    { id, iCalUID?, sourceId, calendarId, title, start, end, isAllDay, location?, joinURL?, colorHex }
interface CalendarProvider { kind; requiresSignIn; SignIn(); SignOut(); ListCalendars(); GetEvents(range, calendarIds) }
CalendarAggregator: merge, dedupe by iCalUID+start, sort, cache
```
- **Settings:** `modules.calendar.sources`. **Secrets** go in Windows Credential Manager (`CredWrite` generic `NotchDeck/calendar/<sourceId>`), and the MSAL cache goes through `Microsoft.Identity.Client.Extensions.Msal` (DPAPI). Never in `settings.json`.
- **Migration:** existing `calendarFeeds` lines become `ics` sources.
- **Recommended order:**
  1. **ICS** (refactor of the existing code into a provider)
  2. **Outlook desktop (classic) via late-bound COM**: `Outlook.Application` → `GetDefaultFolder(olFolderCalendar)` → `Items.IncludeRecurrences + Sort + Restrict(range)`. Read only `Subject/Start/End/Location/AllDayEvent/GlobalAppointmentID`; avoid `Organizer`/`Recipients` to stay clear of the Object Model Guard (ASSUMPTION: verify on a managed machine). No cloud consent is needed. New Outlook has **no COM**, but classic Outlook is supported until at least 2029.
  3. **Microsoft Graph** via MSAL.NET + WAM broker (`Microsoft.Identity.Client` + `.Broker`, MIT). Authority `common` (work and personal), scopes `Calendars.Read offline_access User.Read`.
  4. **Google** (see decisions)
  5. **iCloud CalDAV** with an app-specific password
- **"Connect calendar" flow:** button → source picker → sign-in (WAM / browser loopback / password form) → calendar checklist with colour swatches → Save. Multiple accounts are allowed.
- **New dependencies:** MSAL (MIT). Google: `Google.Apis.Calendar.v3` (Apache-2.0), or plain HTTP plus loopback OAuth. CalDAV: plain HTTP with `REPORT` calendar-query, reusing Ical.Net to parse.
- **Risks:**
  - Tenant admins may block user consent to an unverified multi-tenant app. That's why COM comes before Graph.
  - COM may start Outlook headless if it isn't running.

**Acceptance criteria:**
- The island can be placed on any monitor and edge, or free. Its position persists per monitor key across reboots and replug, and it never overlaps the taskbar.
- Mixed-DPI (100% + 150%) placement is pixel-correct.
- Click-through works wherever it's placed.
- Classic Outlook events appear with no sign-in. A Graph account and an ICS feed coexist with separate colours.
- No token appears in `settings.json` (a test greps it).

**Manual test checklist:**
- [ ] Drag the island to the bottom-right corner of monitor 2 → it snaps → reboot → it's still there.
- [ ] Unplug monitor 2 → the island moves to the primary → replug → it returns to monitor 2.
- [ ] Taskbar on the left → set the left edge → the island sits right of the taskbar.
- [ ] Move the window between 100% and 150% monitors → size is correct.
- [ ] With the island closed, click through it onto a desktop icon directly underneath.
- [ ] Classic Outlook with a recurring meeting → it shows today's occurrence.
- [ ] Connect an Outlook.com account → pick 2 calendars → events show in their colours → Sign out → the credential is removed from Credential Manager.

### Phase 3: Mac calendars beyond Apple (≈1–2 weeks)
- **Option A, recommended for v1:** "Connect calendar" → "Google / Exchange / Outlook.com" opens System Settings → Internet Accounts (`x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension`, ASSUMPTION about the exact URL on macOS 26), with a short guide. EventKit then sees those accounts with no OAuth and no Google verification.
- Add **ICS** and **CalDAV** providers, which port 1:1 from Windows. Secrets go in the Keychain (`kSecClassGenericPassword`, service `NotchDeck.calendar`).
- **Option B** (direct Google/Microsoft OAuth on Mac) is deferred. Do it only if users ask, since it reuses the Phase 2 OAuth clients.
- **Changes:** `Widgets/Calendar/Calendar.swift` → `CalendarProvider` protocol, with `EventKitProvider`, `ICSProvider`, `CalDAVProvider` and `CalendarAggregator`. EventKit calendar colours come from `EKCalendar.cgColor`.
- **Acceptance criteria / checklist:** add a Google account in Internet Accounts → its events appear with the right colour. Add an ICS URL → the events merge and the same meeting isn't duplicated. Remove the ICS source → its Keychain item is deleted.

### Phase 4: demand-proven modules (each ≈1–2 weeks)

**Teleprompter (`teleprompter`)** — an alternative to Moody, Notchie and CueNotch
- Text sits in the expanded island near the camera, with speed, font-size, mirror and start/stop controls on hotkeys.
- **Scrolling v1 is language-independent voice activity:** RMS from `AVAudioEngine` scrolls while you speak and pauses when you stop.
- **v2 adds word alignment** where on-device recognition supports the locale. Bulgarian on-device recognition is an ASSUMPTION; check `SFSpeechRecognizer.supportsOnDeviceRecognition` and the macOS 26 `SpeechAnalyzer`.
- **Capture exclusion:**
  - **`sharingType = .none` no longer hides windows from ScreenCaptureKit on macOS 15+.** It only affects legacy CGWindowList capture. Zoom, Teams, Meet and OBS full-screen shares on 15+ **will show it**.
  - Document this honestly and recommend sharing a window or app rather than the whole screen. Never market it as "invisible" on Mac.
  - Windows: `SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE)` (Win10 2004+) works against Graphics Capture and DXGI duplication.
- **Permissions:** microphone and speech recognition.

**Per-app volume (`appVolume`)** — an alternative to SoundSource; OneNotch parity
- **Mac** (`@available(macOS 14.2, *)`; `isAvailable` is false on 14.0–14.1):
  - Creates one `CATapDescription` per app with mute-when-tapped, then a private aggregate device whose IOProc applies gain and outputs to the default device.
  - Needs `NSAudioCaptureUsageDescription`. The TCC prompt is "System Audio Recording", triggered at `AudioDeviceStart`. **A denial is silent (zeroed buffers)**, so detect it via `kAudioDevicePermissionsError` when setting the tap description.
- **Risks:** latency, CPU, the reported level attenuation on multichannel devices, and device switching. Prototype with one app before building the UI.
- **Windows:** `IAudioSessionManager2` → `ISimpleAudioVolume` per session. Use a small COM interop of our own, or NAudio (MIT). This is low risk.

**Shelf improvements**
- Windows: persistence (same model as Mac bookmarks: a list of paths in `%APPDATA%\NotchDeck\shelf.json`, with missing files dropped) and a Share button via `DataTransferManager` with `IDataTransferManagerInterop.ShowShareUIForWindow` (Nearby Share).
- Mac: already persisted; only add a "Clear on quit" option.

**Acceptance criteria / checklist:**
- [ ] Teleprompter: start a Zoom whole-screen share on macOS 15 → the doc explains it's visible (we verify the documented behaviour). On Windows → excluded. Speaking scrolls the text; silence pauses it.
- [ ] appVolume: Spotify at 30% while Safari is at 100%, at the same time; switching the output device keeps the gains; denying the permission shows a clear message.

### Phase 5: modules that set NotchDeck apart (each ≈2–4 weeks)

**Read selection aloud in Bulgarian (`readAloud`)**
- Global hotkey → grab the selection (AX on Mac, which we already have Accessibility for; UIA/clipboard fallback on Windows) → TTS → progress and stop in the notch.
- **Engines, in order:**
  1. **System voices first** (zero download): macOS Bulgarian voice via `AVSpeechSynthesizer` and Windows OneCore `bg-BG` (ASSUMPTION: verify which voices ship by default).
  2. **Supertonic 3** as a downloadable "high quality" voice. It **supports `bg`**; the weights are **OpenRAIL-M**. Redistribution is allowed if the licence and its use restrictions are passed on to users. Download on first use from Hugging Face, with the licence shown before download.
  3. Piper Bulgarian voice ("dimitar", ~1.4 h single-speaker dataset, likely lower quality). If used, run it through **sherpa-onnx (Apache-2.0)**, **not** `piper1-gpl` (GPL-3.0; ASSUMPTION: verify current licence).
- **Acceptance:** a blind listening test on 5 Bulgarian paragraphs picks the default engine. Models are never bundled in the app zip.

**Quick capture (`capture`)** — the notch as launcher for a future recorder app
- **Contract** in `docs/contracts/capture-handoff.md`, versioned:
  - Request: `notchdeck-recorder://v1/record?mode=screen|window|area&display=<uuid>&audio=system,mic`, or `notchdeck-recorder://v1/screenshot?...`
  - Callback: `notchdeck://v1/capture-finished?path=<file-url>&kind=video|image`
- **Fallback when the recorder isn't installed:** `screencapture -i` on Mac, `ms-screenclip:` on Windows.

**Focus tracker (`focusTracker`)** — "You're working on X right now"
- Off by default.
- Records the frontmost app plus window title (AX on Mac; `GetForegroundWindow` on Windows) to local SQLite or JSONL under Application Support / `%APPDATA%`.
- Rule-based categories first. Local model (Apple Foundation Models on macOS 26 where available) comes later.
- No network. One-click "delete all data".

### Phase 6: platform
- **Module SDK, recommended: declarative manifest plus a sandboxed WebView** (WKWebView / WebView2). The same package runs on both platforms.
  - It has a narrow JS bridge: `notchdeck.storage`, `notchdeck.liveActivity.set`, `notchdeck.notify`, and `fetch` limited to allowlisted domains declared in the manifest.
  - In-process native plugins were rejected: library validation, notarization and crash isolation on Mac, and the risk of arbitrary code in a process holding Accessibility.
  - Out-of-process native modules were rejected: the effort is too high for v1.
- **Gallery:**
  - Cloudflare Pages (site), R2 (packages), Worker (`/index.json` and version resolution).
  - Packages are zips with `manifest.json` + SHA-256, signed with an Ed25519 gallery key that the app verifies before install.
- **Supporter licence:** unlocks nothing (a badge or thank-you only). It's an offline-verifiable Ed25519-signed key, sold through a merchant of record (Lemon Squeezy or Paddle, which handle EU VAT), plus GitHub Sponsors (ASSUMPTION: available to Bulgarian accounts via Stripe).

### Phase 7: marketing checklist (per module launch)
- [ ] 30–45 s video (later recorded with our own capture module) → X, Mastodon, r/macapps (and r/Windows11 for Windows modules)
- [ ] Comparison page in `docs/compare/` and a README section: vs Moody / vs SoundSource / vs OneNotch, with honest limitations (e.g. the teleprompter capture caveat)
- [ ] AlternativeTo entry as an alternative to each named app
- [ ] Release notes plus a GIF in the GitHub Release
- [ ] The tap and winget update automatically through the release workflow

### Order (value/effort)
The original order stays, with two changes:
1. **Release pipeline and updaters before the module refactor** within Phase 0 (reasons above).
2. **Windows "Outlook desktop (COM)" calendar comes right after placement** inside Phase 2. It needs no cloud setup or decisions, so it ships while the Azure and Google decisions are still open.

---

## 4. Decisions only the maintainer can make (with recommendation)

| # | Decision | Options and cost | Recommendation |
|---|---|---|---|
| 1 | **Apple Developer Program + notarization** | $99/yr. Gives a Developer ID, hardened runtime plus `--timestamp` in `bundle.sh`, notarytool in CI, no "Open Anyway" step, and eligibility for the official Homebrew cask. **Switching identity resets Accessibility once for every user.** Without it: personal tap plus "Open Anyway" on first install only (Sparkle handles later updates). | **Buy it, and switch in v0.3.0**, the same release that introduces Sparkle, so the one-time reset happens while the user base is small. If not, everything else in the plan still works. |
| 2 | **Windows code signing** | Azure Artifact Signing (not available to an individual in Bulgaria). SignPath Foundation (free OSS). OV cert (~€200–400/yr, ASSUMPTION). Unsigned. | **Apply to SignPath Foundation now**; ship unsigned until approved. |
| 3 | **Azure app registration for Graph** | Free. Created in the Entra admin centre (any Microsoft account): multi-tenant + personal accounts, public client flows **on**, redirect URIs `ms-appx-web://microsoft.aad.brokerplugin/<clientId>` and `https://login.microsoftonline.com/common/oauth2/nativeclient`, delegated `Calendars.Read`, `offline_access`, `User.Read`. Publisher verification (needs a Microsoft Partner Network ID) cuts down "unverified app" consent blocks in organisations. | Do it in Phase 2. Skip publisher verification at first; COM covers corporate machines. |
| 4 | **Google OAuth verification** | `calendar.readonly` is a sensitive scope. Unverified apps get a 100-user cap and a warning screen, and verification needs a verified domain plus privacy policy and can take weeks. | **Defer.** Mac users use Internet Accounts. Windows Google users get the guided "secret iCal address" import for now. Start verification only when the domain or site exists. |
| 5 | **Versioning** | Unified vs separate | **Unified SemVer, one `vX.Y.Z` tag, one release**, starting at v0.3.0. |
| 6 | **Update hosting** | GitHub Releases + GitHub Pages (free) vs Cloudflare | **GitHub Releases + Pages** now. Revisit with the Phase 6 gallery. |
| 7 | **TTS licences** | System voices / Supertonic 3 (OpenRAIL-M, use restrictions passed on) / Piper voice via sherpa-onnx | System voices by default. Supertonic as an opt-in download with its licence shown. Avoid GPL runtimes. |
| 8 | **Signing key custody** | A local keychain only vs a p12 in a GitHub Environment secret | p12 in an **Environment-protected** secret, plus an offline backup of it and of the Sparkle EdDSA key. |

---

## 5. Not in the first iteration
- No `Widgets/ → Modules/` folder rename or Swift 6 language-mode migration (separate later work).
- No dynamic or third-party module loading, SDK or gallery before Phase 6.
- No more than one island per monitor on Windows; no free placement on Mac (Mac stays notch/pill-at-top).
- No direct Google/Microsoft OAuth on Mac; no Google OAuth anywhere until verification is decided.
- No MSIX / Microsoft Store / Mac App Store.
- No settings sync across devices or cloud features.
- No AI categorisation in the first focus-tracker version; no recorder or editor inside NotchDeck.
- No delta updates on Mac at first (`generate_appcast` deltas can come later).
- No changes to macro JSON format in Phase 0.

---

## 6. First concrete PR (0.1): "Single version source + tag-driven release workflow"

**Scope** (small, reviewable, no app-code changes):
1. `Scripts/set-version.sh <X.Y.Z>`: sets `CFBundleShortVersionString`, sets `CFBundleVersion` (see Versioning above) in `Sources/NotchDeck/Resources/Info.plist`, `<Version>` in `windows/NotchDeck/NotchDeck.csproj`, and `assemblyIdentity version` in `windows/NotchDeck/app.manifest`. `--check <tag>` mode exits non-zero on a mismatch.
2. `Scripts/bundle.sh`:
   - Honour `SIGN_KEYCHAIN` and an `OUTPUT_ZIP` name (default unchanged).
   - Add `Scripts/designated-requirement.txt`, generated from the v0.2.1 release build with `codesign -d -r-`, plus a `--verify-dr` check.
3. `.github/workflows/release.yml`:
   - On `v*` tags: verify the version → mac job (temp keychain from the `MAC_SIGNING_P12` secret → bundle → **DR check** → `NotchDeck-macOS-vX.Y.Z.zip`)
   - Windows job (x64/arm64 publish → `NotchDeck-Windows-vX.Y.Z-{arch}.zip`)
   - Publish job (`gh release create --draft`, `--prerelease` when the tag contains `-`)
   - Runs in Environment `release`.
4. `docs/RELEASING.md`: one-time p12 export from `notchdeck-signing.keychain-db` (`security export -t identities -f pkcs12`, run by the maintainer), adding the secrets, the tagging steps, and how to verify.
5. README / `windows/README.md`: release asset names updated.

**Not in this PR:** Sparkle, Velopack, appcast, tap, winget, any app behaviour.

**Verification:**
- `Scripts/set-version.sh --check v0.2.1` passes on the current tree.
- `make app && Scripts/bundle.sh --verify-dr` passes locally.
- `swift test` and `dotnet build` pass.
- Push a throwaway tag `v0.2.2-rc.1` on a fork, or use `workflow_dispatch` with a dry-run input → a draft prerelease appears with three zips. Download the mac zip → `codesign -d -r-` matches the file → the app launches and Accessibility is still trusted (`--diagnose-permissions`). Then delete the draft.

## 7. Execution rules
- Small PRs, one per logical step, with no unrelated changes.
- Before each commit: `swift test`, `make app`, `dotnet build` (plus `dotnet test` once the test project exists).
- Never break existing user settings or macro JSON; migrations are additive and keep v1 keys for one release.
- Keep `README.md` and `windows/README.md` current in the same PR as the change.

### Sources (external claims, checked 2026-11-30)
- Sparkle docs and releases: https://sparkle-project.org/documentation/ · https://github.com/sparkle-project/Sparkle/releases
- Gatekeeper on Sequoia and later: https://www.macrumors.com/2024/08/06/macos-sequoia-gatekeeper-security-change/ · https://eclecticlight.co/2026/08/11/how-can-you-run-code-that-hasnt-been-notarised/
- TCC and code-signing identity: https://developer.apple.com/forums/thread/785384
- Homebrew Gatekeeper policy: https://brew.sh/2025/11/12/homebrew-5.0.0 · https://brew.sh/2026/06/11/homebrew-6.0.0/
- Velopack: https://docs.velopack.io/packaging/overview · https://docs.velopack.io/packaging/signing
- Azure Artifact Signing: https://learn.microsoft.com/en-us/azure/artifact-signing/faq · SignPath Foundation: https://signpath.org/terms
- winget: https://learn.microsoft.com/en-us/windows/package-manager/package/repository
- `sharingType` and ScreenCaptureKit: https://github.com/tauri-apps/tauri/issues/14200 · https://github.com/electron/electron/issues/48258
- Process taps: https://github.com/altuzar/sonicflow · https://developer.apple.com/forums/thread/848578 · https://developer.apple.com/forums/thread/771864
- MSAL with WAM: https://learn.microsoft.com/en-us/entra/msal/dotnet/acquiring-tokens/desktop-mobile/wam · WPF quickstart: https://learn.microsoft.com/en-us/entra/identity-platform/quickstart-desktop-app-wpf-sign-in
- Google unverified apps: https://support.google.com/cloud/answer/7454865
- Classic Outlook through 2029: https://techcommunity.microsoft.com/t5/outlook-blog/new-outlook-for-windows-a-guide-to-product-availability/ba-p/4078895
- Supertonic 3: https://huggingface.co/Supertone/supertonic-3 · Piper Bulgarian voice dataset: https://prod.datacollective.mozillafoundation.org/datasets/cmhpahaib00d8mk07ely2m8wh
