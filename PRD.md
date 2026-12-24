# Product Requirements Document (PRD): OruBar

**Product Name:** **OruBar**  
**Tagline:** *One icon. One shortcut. A quiet menu bar.*  
**Bundle Identifier:** `io.nesin.orubar`  
**Platform:** macOS 15.0+ (Universal Binary: Apple Silicon + Intel)  
**Required test targets:** macOS 15 (Sequoia) and macOS 27. Both must pass before any release.  
**Author / Org:** Nesin Technologies LLP (`https://nesin.io/orubar/`)  
**Reference Codebase:** `~/Code/orukey` (pure Swift + AppKit + `Makefile`, zero dependencies)  
**Status:** v1.5, Phase 1 built and released. Hiding and launcher activation verified on macOS 27.2; macOS 15 still to verify (see §8).  
**Date:** December 24, 2026

---

## 1. Executive Summary

Modern macOS menu bars quickly become cluttered with background utility icons. Existing managers like **Bartender** and **Ice** solve this, but they have grown feature-heavy: custom menu bar theming, continuous screen-capture pipelines, secondary bars, and multi-section rules that consume noticeable RAM, CPU, and battery.

**OruBar** is a minimalist, ultra-lightweight macOS utility built in the same zero-bloat spirit as **OruKey**. It has **two core capabilities** and nothing else:

1. **Hide by Default:** Every menu bar item is hidden unless the user explicitly keeps it visible.
2. **Spotlight-Lite Launcher:** A fast, keyboard-first frosted-glass panel (inspired by [Drop Down](https://getdropdown.app) and Spotlight), opened by a global hotkey or by clicking OruBar's menu bar icon, to fuzzy-search any menu bar item and open its native menu.

---

## 2. Goals, Non-Goals & Resource Budgets

### Goals
- **Ultra-low resource footprint:** Invisible in Activity Monitor at idle, matching OruKey's pure-AppKit discipline.
- **Zero-clutter default:** Newly installed menu bar apps stay hidden without any configuration.
- **Instant keyboard access:** Hotkey, type 2–3 letters, `Return`, native menu is open.
- **Minimal, native aesthetic:** Frosted glass (`NSVisualEffectView`), generous spacing, zero visual noise.
- **Safe by design:** Quitting (or crashing) restores the standard menu bar. No persistent system modifications.

### Non-Goals (Out of Scope for v1)
- Built-in widgets (weather, battery, timer, Now Playing).
- Menu bar styling (tints, borders, split bars).
- Multiple hidden tiers ("Always Hidden" vs "Hidden") or a secondary icon bar.
- Continuous screen recording / live icon streaming.
- Auto-hide rules based on battery, Wi-Fi, or location.
- Private APIs (`CGS*`, SkyLight). Public APIs only, even where that costs features.

### Performance & Resource Budgets

| Metric | Target | Hard Ceiling |
|---|---|---|
| **Idle CPU** | `0.0%` | `< 0.1%` |
| **Idle Memory (physical footprint)** | `< 20 MB` | `< 30 MB` |
| **Launcher-open Memory** | `< 30 MB` | `< 40 MB` |
| **Launcher visible after hotkey** | `< 50 ms` (cached list) | `< 100 ms` |
| **Item list refreshed after open** | `< 150 ms` | `< 400 ms` |
| **`Return` to native menu open** | `< 250 ms` | `< 500 ms` |
| **Cold Launch** | `< 200 ms` | `< 400 ms` |
| **Binary Size (Universal)** | `< 2 MB` | `< 5 MB` |
| **Idle timers / polling / event taps** | `0` | `0` |

Notes on the budgets:
- A bare AppKit agent app with one status item already sits around 12–18 MB, so the v1.1 figure of `< 12 MB` was not achievable. Measure OruKey's footprint as the baseline and adjust.
- The launcher panel and its views are built lazily on first open and torn down on close, so idle memory is not paying for UI.
- One-shot timers while the bar is revealed (auto re-hide) are allowed. Nothing may repeat while idle.

---

## 3. Target User & Core Workflows

### Target User
Minimalist macOS power users and developers who run 10–30 background utilities (VPNs, clipboard managers, Docker, Raycast, Tailscale), want only 1–3 essentials visible, prefer the keyboard, and refuse to run heavy or polling-based utilities.

### Primary Workflows
1. **Passive cleanliness:** OruBar launches at login. The menu bar shows the clock, Control Center, the items the user kept, and OruBar's single icon.
2. **Keyboard access:** Press the hotkey, type `tail`, `Return`. Tailscale's native menu opens.
3. **Mouse access:** Click OruBar's icon. The same launcher appears beneath it. Click a row.
4. **Keeping an item visible:** `⌥`-click OruBar's icon to reveal everything, then `⌘`-drag the item to the right of OruBar's icon. It stays visible from then on.

---

## 4. Functional Requirements

### 4.1 Feature 1: Hide by Default

**How visibility is decided (the key design decision):** position is the single source of truth. Anything to the **left** of OruBar's divider (a thin line beside its icon) is hidden; anything to the **right** is visible. There is no stored allowlist. macOS already persists each item's position across restarts, so OruBar stores nothing and cannot get out of sync.

- **Hide by default:** On launch, OruBar collapses everything left of its divider.
- **New apps:** macOS adds new status items at the far left, so they land in the hidden section automatically.
- **Keeping an item visible:** The user `⌘`-drags it to the right of OruBar's icon (native macOS behaviour). To hide it again, `⌘`-drag it back to the left.
- **Arrange mode (`⌥`-click the icon, or `Temporarily Show All` in the menu):** Reveals every item and draws the divider as a visible thin line so the user can see where the boundary is while dragging. Ends on the next click outside the menu bar, on `Esc`, or after 30 s. The global event monitor for this exists only while revealed.
- **First launch:** OruBar places its divider at the far right (next to Control Center), so everything is hidden from the start, then opens arrange mode once with a one-line hint: "⌘-drag what you want to keep to the right of ⌄".
- **Self-protection:** OruBar's icon and divider are interchangeable. If the user drags them out of order, their roles swap, so the icon can never end up in the hidden section.
- **Clean restoration:** Quitting removes the divider and all items return. A crash does the same, since the divider dies with the process.
- **No permission needed:** Hiding and arrange mode work with zero permissions. Only the launcher needs Accessibility.

What cannot be hidden: Control Center and whatever else macOS pins at the far right. On macOS 27 the clock is movable and gets hidden like any other item until it is dragged right of the divider. macOS 27 may also show its own `«` overflow marker next to the app menus while items are hidden.

### 4.2 Feature 2: Spotlight-Lite Launcher

- **Triggers:**
  - Global shortcut, default `⌥ ⇧ Space`, customizable.
  - Left-click on OruBar's menu bar icon.
- **Contents:** Every menu bar item, hidden ones first in menu bar order, then visible ones under a subtle divider. Each row has an icon, the app name, and an item title when one app owns several items.
- **Search:** Fuzzy match on app name and item title (`vp` matches `Mullvad VPN`). Filtering is in-memory and synchronous.
- **Open is instant, refresh is async:** The panel appears immediately with the last-known list, then a background scan replaces it. The scan never blocks the first frame.
- **Keyboard:**
  - `↑` / `↓` or `⌃N` / `⌃P`: move selection.
  - `Return`: left-click the item (opens its native menu).
  - `⌘ Return`: right-click the item.
  - `⌘ ,`: open Settings.
  - `Esc`: dismiss.
- **Mouse:** Hover highlights, click activates, right-click activates with a secondary click.
- **Dismissal:** On activation, on click outside, on `Esc`, or when the panel loses key status.
- **Focus:** The panel is a non-activating `NSPanel` that can become key. The user's frontmost app stays frontmost, which matters because the next step clicks in the menu bar.
- **Activation opens the real menu:** OruBar never rebuilds or proxies another app's menu. See §6.3 for how a hidden item gets clicked.

### 4.3 Minimal Settings

- **Access:** Right-click OruBar's icon for a native `NSMenu`:
  - `Open Launcher` (with shortcut hint)
  - `Temporarily Show All`
  - `Settings…` (`⌘ ,`)
  - `Quit OruBar` (`⌘ Q`)
  
  Also `⌘ ,` while the launcher is open.
- **Settings window (pure AppKit, single pane, matching OruKey's style):**
  - `Launch at login` (`SMAppService.mainApp`)
  - `Launcher shortcut` (key recorder)
  - `Accessibility` status with an "Open Accessibility Settings…" button (same UX as OruKey)
  - `Arrange menu bar items…` button (enters arrange mode)
  - Footer link: `Built by Nesin Technologies LLP` → `https://nesin.io/orubar/`

There is no "Allowed Items" list with checkboxes in v1. Arrange mode replaces it. See §9 for why.

---

## 5. UX & Visual Design Direction

Inspired by **[Drop Down](https://getdropdown.app)**, Spotlight, and **OruKey**:
- **Surface:** `NSVisualEffectView` (`.hudWindow` or `.popover` material), 1px hairline border (`white @ 12%` dark, `black @ 8%` light), `14–16px` corner radius, soft shadow.
- **Typography:** System font, muted secondary text for item titles and hints.
- **Layout:** `~420–460px` wide, at most 6–7 rows visible, then scrolls.
- **Zero chrome:** No title bar or traffic lights on the launcher.
- **Position:** Centered on the screen with the cursor when opened by hotkey; anchored under OruBar's icon when opened by click. Not configurable in v1.

### Conceptual Wireframes

#### 1. Menu Bar State (Default)
```text
[🍎 File Edit View ... ]                    [ ⌄ ]  [ KeptApp ]  [ Wi-Fi  🔋 ]  [ ⌃  Thu 8:51 PM ]
                                              ▲
                                OruBar icon (everything to its left is hidden)
```

#### 2. Launcher
```text
╭────────────────────────────────────────────────────╮
│  🔍  Search menu bar apps...                       │
├────────────────────────────────────────────────────┤
│  ▸ [Icon]  Tailscale                               │
│    [Icon]  Docker Desktop                          │
│    [Icon]  Raycast                                 │
│    [Icon]  CleanShot X                             │
│  ────────────────────────────────────────────────  │
│    [Icon]  1Password                       Visible │
├────────────────────────────────────────────────────┤
│  ⏎ Open    ⌘⏎ Right-Click    ⌘, Settings    Esc    │
╰────────────────────────────────────────────────────╯
```

#### 3. Settings Window
```text
╭──────────────────────────────────────────────╮
│  ● ● ●             OruBar                    │
├──────────────────────────────────────────────┤
│  [✓] Launch OruBar at login                  │
│  Launcher shortcut               [ ⌥ ⇧ Spc ] │
│  Accessibility                  ✓ Granted    │
│  [ Arrange menu bar items… ]                 │
│                                              │
│  Built by Nesin Technologies LLP             │
╰──────────────────────────────────────────────╯
```

---

## 6. Technical Architecture & Project Conventions

Modeled on `~/Code/orukey`.

### 6.1 Build System & Packaging (Matching OruKey)
- **Compiler:** Swift 5 (`-O -whole-module-optimization -swift-version 5`), `swiftc` via `Makefile`. No `.xcodeproj`, no SPM.
- **Universal Binary:** `arm64-apple-macos15.0` + `x86_64-apple-macos15.0` (`MIN_MACOS := 15.0`), `lipo`, `strip -x`.
- **`Resources/Info.plist`:**
  - `CFBundleName` / `CFBundleDisplayName`: `OruBar`
  - `CFBundleIdentifier`: `io.nesin.orubar`
  - `LSMinimumSystemVersion`: `15.0`
  - `LSUIElement`: `true`
  - `NSHumanReadableCopyright`: `MIT License`
- **Signing & Release:**
  - `local.mk` (gitignored) for local `SIGN_ID`, default ad-hoc (`-`). Use a stable identity during development, otherwise the Accessibility grant resets on every rebuild.
  - `RELEASE_ID ?= Developer ID Application: Nesin Technologies LLP (G6F5XSRP34)`
  - `NOTARY_PROFILE ?= orubar`
  - `scripts/release.sh` for signing, notarization, stapling, zipping.
- **Not sandboxed, not on the Mac App Store.** Accessibility control of other apps rules both out.
- **Unit tests (`make test`):** Pure Swift binary (`Tests/main.swift`, no XCTest) covering fuzzy matching and item sorting/dedup.

### 6.2 Source Layout
```text
orubar/
├── Makefile
├── LICENSE
├── README.md
├── Resources/
│   └── Info.plist
├── Sources/
│   ├── main.swift              # NSApplication + AppDelegate
│   ├── Shared.swift            # Bundle ID, UserDefaults keys
│   ├── MenuBarHider.swift      # Control item + divider item, collapse/reveal, self-protection
│   ├── MenuBarScanner.swift    # On-demand Accessibility discovery of menu bar items
│   ├── MenuBarInvoker.swift    # Reveal, click, re-hide
│   ├── FuzzyMatcher.swift      # Pure Swift fuzzy search (unit tested)
│   ├── HotKeyManager.swift     # Carbon RegisterEventHotKey
│   ├── LauncherPanel.swift     # Non-activating frosted NSPanel
│   └── SettingsWindow.swift    # Single-pane AppKit settings
├── Tests/
│   └── main.swift
└── scripts/
    └── release.sh
```

### 6.3 Core Mechanisms

1. **Hiding (zero CPU):**
   - Two permanent `NSStatusItem`s with fixed `autosaveName`s: the control icon and, to its left, a divider. Everything left of the divider is hidden.
   - **Why not one very long item:** that is the classic trick, and it fails on macOS 27. Measured on 27.2: when items do not fit, the system drops the *leftmost* ones instead of pushing them off-screen, and it leaves out any single item wider than about half the display (900 pt was accepted on a 1920 pt display, 950 pt was not).
   - **Hidden:** the divider widens to 400 pt and extra 400 pt spacers are created immediately to its left, enough to out-span the widest display plus one. On macOS 27 the system then drops everything further left; on older systems the same row pushes those items off-screen. No work happens in OruBar after that.
   - Spacers are created 1 pt wide and widened ~120 ms later. A spacer created at full width is left out of the bar entirely.
   - **Revealed:** the extra spacers are removed and the divider returns to a 10 pt line. Because the extras only exist while hidden, nothing can be dragged in between them.
   - **Initial placement:** seed `NSStatusItem Preferred Position <name>` before creating each item. Smaller values sit further right, so the icon gets 1, the divider 2, and each extra spacer the divider's saved value plus a tiny increment.
   - **Self-protection:** the two permanent items are interchangeable. If they are ever found in the wrong order, their roles swap, so the icon is always the right-hand one.

2. **Discovery (on demand, Accessibility-based):**
   - Runs only when the launcher opens or arrange mode starts.
   - For each running app: `AXUIElementCreateApplication(pid)` → `AXExtrasMenuBar` → children, reading `AXPosition`, `AXSize`, `AXTitle`/`AXDescription`/`AXIdentifier`. This gives owner app, frame, and a per-item identity in one pass, including apps with several items.
   - Runs off the main thread, concurrently, with `AXUIElementSetMessagingTimeout` of ~0.2 s per app so one hung app cannot stall the scan.
   - Row icon: `NSRunningApplication.icon`. System items owned by Control Center all share one app icon, so map their `AXIdentifier` (e.g. `com.apple.menuextra.wifi`) to SF Symbols with a small static table.
   - **Do not use `CGWindowListCopyWindowInfo` with layer 25.** On macOS 15 each item is its own layer-25 window owned by its app, but measured on macOS 27.2 there are zero layer-25 windows: the whole bar is two layer-24 windows owned by `MenuBarAgent`. Accessibility is the one mechanism that can serve both, so it is the only discovery path. No per-OS branches unless the Phase 0 spike forces one.

3. **Activating a hidden item:**
   - An off-screen item cannot simply be `AXPress`ed: its menu opens anchored to the off-screen position.
   - Sequence: dismiss launcher → reveal (`divider.length` small) → wait for the target's `AXPosition` to land on-screen (re-read a few times over at most ~200 ms) → `AXPress`, falling back to a synthetic `CGEvent` click at its frame with the cursor position restored → re-hide when the menu closes.
   - **Re-hide trigger, no polling:** an `AXObserver` for `kAXMenuClosedNotification` on the target app, plus a temporary global monitor for the next click outside the menu bar or app switch, plus a one-shot 30 s fallback timer. All are removed once re-hidden.
   - `⌘ Return` uses the same sequence with a right-click event.

4. **Permissions:**
   - **Accessibility (required for the launcher only):** discovery and clicking. Without it, hiding and arrange mode still work and the launcher shows a single "Grant Accessibility" row.
   - **Screen Recording:** not used in v1.

---

## 7. Edge Cases & Known Limitations

1. **Reveal can overflow on notched or small displays.** With many items, revealing everything may push some behind the notch, where they cannot be clicked. v1 accepts this and shows "Couldn't reach *App*" rather than failing silently. The fix (temporarily moving only the target item) is Phase 2.
2. **Apps with several items:** Identify by `AXIdentifier`, else `AXDescription`/`AXTitle`, else child index.
3. **Items that ignore `AXPress`:** Fall back to the synthetic click. Some apps only respond to one or the other.
4. **Full-screen Spaces:** `LauncherPanel` uses `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]` and `.popUpMenu` level.
5. **"Automatically hide and show the menu bar":** The bar must be visible for a click to land. Detect it and report rather than clicking blind.
6. **Multiple displays:** Each display has its own menu bar copy. Read frames from, and click on, the display that has the active menu bar.
7. **Two menu bar architectures:** macOS 15 hosts each status item in its owning app's window; macOS 27 draws the bar in `MenuBarAgent` (see §6.3.2). OruBar must work on both. Every mechanism in §6.3 is public API chosen to be architecture-independent, but each one is verified on both OS versions in Phase 0 and again before each release. Expect differences in item frame timing after reveal, in which process answers `AXPress`, and in whether `kAXMenuClosedNotification` comes from the owning app or the system.
8. **Testing macOS 15:** The development machine runs macOS 27, so macOS 15 needs a second Mac or a VM (Apple Virtualization via UTM/Tart on Apple Silicon). Menu bar behaviour in a VM matches real hardware except for the notch.

---

## 8. Phased Roadmap

### Phase 0: Feasibility Spike
Results so far. Launch with `ORUBAR_DEBUG=1` to log positions, scan results and clicks.

| Question | macOS 27.2 | macOS 15 |
|---|---|---|
| Does the hiding mechanism hide items and restore on quit? | **Yes**, with the spacer row (§6.3.1). The single long item does not. | Not yet tested |
| Does seeding the preferred position place OruBar at the far right? | **Yes** | Not yet tested |
| Does `AXExtrasMenuBar` enumeration return every item with usable frames? | **Yes, but only while the bar is shown.** Hidden items do not exist in Accessibility at all, so the launcher reveals the bar while it is open. System items are wrapped in an `AXGroup`. | Not yet tested |
| After reveal, does `AXPress` or a synthetic click open the menu in place? | **Yes** (verified with Tailscale) | Not yet tested |
| Does `kAXMenuClosedNotification` fire for status item menus? | **Not reliably.** Replaced in 1.0.2 by watching the window list for the menu or popover the click opened; verified with 15 apps and system items | Not yet tested |

Measured on macOS 27.2 (Apple Silicon, 1920 pt display): 0.0% CPU while hidden (every thread blocked over a 10 s sample), 12–23 MB physical footprint, 551 KB universal binary.

### Phase 1: MVP
- [x] Scaffold matching `~/Code/orukey` (`Makefile`, `Info.plist`, `io.nesin.orubar`, `Tests/main.swift`).
- [x] `MenuBarHider`: hide by default, arrange mode, first-launch placement, self-protection, clean restore.
- [x] `HotKeyManager` + icon click → `LauncherPanel`.
- [x] `MenuBarScanner`, `FuzzyMatcher`, keyboard navigation, `MenuBarInvoker` (reveal → click → re-hide). Written; the Accessibility paths are unverified until the rows above are filled in.
- [x] `SettingsWindow`: launch at login, shortcut recorder, Accessibility status, arrange button.
- [ ] Measure against the §2 budgets and record the numbers in the README.
- [ ] Run the full manual test pass (hide, arrange, launcher, activate, re-hide, quit-restore) on macOS 15 and macOS 27.

### Phase 2: Polish (v1.1)
- [ ] Move only the target item on-screen instead of revealing everything (synthetic `⌘`-drag). Fixes the notch limitation and enables a "keep visible" toggle from the launcher. Known to be the most fragile technique in this category, so it ships behind verification on each supported macOS version.
- [ ] Most-recently-used ordering in the launcher.
- [ ] Menu bar icon style picker (chevron, dot, slash).
- [ ] Optional real menu bar glyphs in rows (single-frame capture, opt-in, needs Screen Recording).

### Phase 3: Release (v1.2)
- [ ] Developer ID signing, notarization, stapling via `make release`.
- [ ] README, light/dark screenshots, GitHub release, Homebrew cask.

---

## 9. Changes from v1.1 (Review Notes)

| v1.1 | v1.2 | Why |
|---|---|---|
| Discovery via `CGWindowListCopyWindowInfo`, layer 25 | Accessibility (`AXExtrasMenuBar`) | Probed on macOS 27.2: no layer-25 windows exist, so the old method finds nothing. |
| Stored allowlist of bundle IDs with checkboxes in Settings | Position is the only source of truth; `⌘`-drag in arrange mode | With a divider, visibility *is* position. A second list can disagree with it, and toggling a checkbox would require synthesizing `⌘`-drags, the least reliable part of this whole category. |
| `⌘ P` pin/unpin, "Allowed Items" list in Phase 1 | Deferred to Phase 2 with the synthetic drag | Same reason. v1.1 also listed it in both Phase 1 and Phase 2. |
| `AXPress` on the hidden item as the primary path | Reveal first, then press | A menu opened from an off-screen item appears off-screen. |
| Re-hide "once the menu dismisses" (unspecified) | `AXObserver` + one-shot fallback | Needed a mechanism that does not poll. |
| No first-launch behaviour | Seed divider position, open arrange mode once | New status items appear at the far left, so a naive first launch hides nothing. |
| No guard on item order | Icon and divider swap roles by position | Dragging the icon left of the divider would hide OruBar itself. |
| One divider with `length = 10_000` | A row of 400 pt spacers that exist only while hidden | macOS 27 drops the leftmost items that do not fit and ignores items wider than about half the display, so the single long item hides nothing there. |
| Idle RAM `< 12 MB`, scan `< 5 ms`, open `< 35 ms` | Budgets in §2 | AppKit baseline is above 12 MB; an AX scan across ~150 processes is tens of milliseconds, so open from cache and refresh async. |
| Launcher panel focus unspecified | Non-activating key panel | Keeps the user's app frontmost. |
| Icon style picker, position preference, live glyph toggle in Settings | Removed from v1 | Not needed for the two core features; each adds settings surface. |
| No feasibility step | Phase 0 spike | Four OS behaviours carry the whole design and none were verified. |
| macOS 13.0+ | macOS 15.0+, with 15 and 27 as required test targets | macOS 15 support is a requirement. 13 and 14 would be shipped untested, so the floor moves to the oldest version that actually gets verified. |
