# AIAutocompleteKit

## Project Overview

iOS port of the React/vanilla autocomplete SDK (sibling JS SDK, [`magicx-ai/ai-autocomplete-js`](https://github.com/magicx-ai/ai-autocomplete-js)). Same server contract, same domain model, same behavioral spec — adapted to native iOS idioms.

Shipped as **three SwiftPM library products** in a single package, with one-way dependencies (Core ← UIKit ← SwiftUI):

- **`AIAutocompleteCore`** — headless. State machine, query builder, API client, filtering, `AIAutocompleteController`. No UIKit, no SwiftUI. Unit-testable.
- **`AIAutocompleteUIKit`** — Tier 1 + Tier 2. `AIAutocompleteView` (UITextView-backed, TextKit 2 attachments for inline pills), `AIAutocompleteDropdownView` (UICollectionView grid), keyboard nav, shimmer animator.
- **`AIAutocompleteSwiftUI`** — thin `UIViewRepresentable` wrapper over the UIKit views. Adds `.aiAutocompleteAppearance(_:)` and `.submitButton { … }` modifiers, `@FocusState` forwarding.

There is no Swift equivalent of vanilla's "headless" tier — `AIAutocompleteController` from Core already is the headless interface. Tier 2 in this SDK is "consumer provides input view, library provides dropdown."

Why UIKit-first with a SwiftUI wrapper: UITextView + `NSTextAttachment` is the only way to get reliable inline pills with proper caret handling, IME support, and edit-range clamping. SwiftUI's `TextField`/`TextEditor` can't host attachments. See [docs/tdb.md §6.1](docs/tdb.md) for the full rationale.

## Tech Stack

- **Language:** Swift 5.10+ (strict-concurrency-ready)
- **Minimum platform:** iOS 17.0
- **Concurrency:** Swift Concurrency only — no GCD, no Combine in the public API
- **Distribution:** SwiftPM, built from source by consumers at a version tag of this repo (`magicx-ai/ai-autocomplete-ios`). Versions up to 2.1.1 shipped as prebuilt XCFrameworks.
- **Build:** `swift build` for cross-compilation; `xcodebuild` against `AIAutocompleteKit.xcworkspace` for demos and tests
- **Testing:** XCTest unit tests + XCTest UI tests against the demo apps
- **Linting:** SwiftLint, strict mode in CI
- **Zero runtime dependencies.** Foundation + URLSession + UIKit/SwiftUI/CoreAnimation only.

## Repo Layout

Structure per [tdb.md §5.1](docs/tdb.md).

```
AIAutocompleteKit/
├── Package.swift                                  swift-tools-version: 5.10
├── AIAutocompleteKit.xcworkspace/                 bundles Package.swift + both demo projects
├── .swiftlint.yml
├── docs/
│   └── tdb.md                                     canonical design doc — read this first
├── README.md                                      consumer README (installation, usage)
├── CONTRIBUTING.md, CODE_OF_CONDUCT.md, SECURITY.md, LICENSE
├── CLAUDE.md, lessons.md
├── scripts/
│   ├── check-public-safety.mjs                    keeps private names out of the public repo
│   ├── qa-mock-server.py, qa-screenshot.sh, ui-tests.sh
├── .github/
│   ├── CODEOWNERS
│   ├── dependabot.yml                             weekly grouped GitHub Actions updates
│   ├── ISSUE_TEMPLATE/                            bug / feature forms; questions go to Discussions
│   ├── pull_request_template.md                   What / Why / Testing
│   └── workflows/
│       ├── ci.yml                                 lint → (size, test, build) in parallel
│       ├── release.yml                            one-button release: tag + GitHub Release
│       ├── public-safety.yml                      runs scripts/check-public-safety.mjs
│       └── claude-code-review.yml
├── Sources/
│   ├── AIAutocompleteCore/                        no UIKit, no SwiftUI
│   │   ├── AIAutocompleteController.swift         @MainActor @Observable
│   │   ├── Configuration.swift
│   │   ├── APIConfig.swift                        .apiKey(...) / .accessToken(...) cases
│   │   ├── AutocompleteClient.swift               internal protocol (test seam)
│   │   ├── DefaultAutocompleteClient.swift        URLSession-based
│   │   ├── TokenManager.swift                     actor — 30s refresh skew, single-flight
│   │   ├── DebounceScheduler.swift                @MainActor — dual-tier 100ms/300ms
│   │   ├── QueryBuilder.swift                     pure
│   │   ├── Filtering.swift                        pure
│   │   ├── Segments.swift                         pure
│   │   ├── OptionOverridesEngine.swift            pure
│   │   └── Models/                                one type per file. Wire types
│   │                                               (CompletedParam, SuggestionOption,
│   │                                               Suggestion, InputItem, Autocomplete{Request,Response})
│   │                                               co-located with their client-state
│   │                                               counterparts (e.g. CompletedParamState
│   │                                               next to CompletedParam). Standalone
│   │                                               client types — Segment, AutocompleteResult.
│   │                                               Plus JSONValue, AIAutocompleteError.
│   ├── AIAutocompleteUIKit/                       depends on Core
│   │   ├── AIAutocompleteAppearance.swift         visual theme tokens (UIColor / UIFont)
│   │   ├── AIAutocompleteView.swift               Tier 1 container UIView
│   │   ├── PillTextView.swift                     UITextView + TextKit 2
│   │   ├── PillAttachment.swift                   NSTextAttachment
│   │   ├── AIAutocompleteDropdownView.swift       Tier 2
│   │   ├── SuggestionGridView.swift               UICollectionView (compositional layout)
│   │   ├── SuggestionCell.swift
│   │   └── ShimmerAnimator.swift                  CAGradientLayer + CABasicAnimation
│   └── AIAutocompleteSwiftUI/                     depends on UIKit + Core
│       ├── AIAutocomplete.swift                   UIViewRepresentable
│       ├── AIAutocompleteDropdown.swift
│       └── AppearanceModifier.swift               .aiAutocompleteAppearance(_:)
├── Tests/
│   ├── AIAutocompleteCoreTests/                   includes Fixtures/, Mocks/
│   ├── AIAutocompleteUIKitTests/
│   └── AIAutocompleteSwiftUITests/
└── Examples/
    ├── UIKitDemo/UIKitDemo.xcodeproj/             standalone iOS app
    └── SwiftUIDemo/SwiftUIDemo.xcodeproj/         standalone iOS app
```

**Layout convention.** Each module's sources sit flat under `Sources/<Module>/`; access is carried by the `public` / `internal` modifiers, not by folder placement. Within `Models/`, **one primary type per file**, with two exceptions worth surfacing:

- Wire/state pairs co-locate — `CompletedParam` + `CompletedParamState` share [CompletedParam.swift](Sources/AIAutocompleteCore/Models/CompletedParam.swift), because the state type collapses to its wire counterpart at encoding time and the mapping is closed.
- Container + element pairs co-locate — `Suggestion` + `SuggestionOption` share [Suggestion.swift](Sources/AIAutocompleteCore/Models/Suggestion.swift), because the option type only appears as the payload of `Suggestion.options` and never carries a separate identity at the public boundary.

Introduce additional subfolders only when a group of files shares an axis worth surfacing. Likely future siblings as the codebase grows: `Networking/` (`DefaultAutocompleteClient`, `TokenManager`, `AutocompleteClient`), `Engine/` (`QueryBuilder`, `Filtering`, `Segments`, `OptionOverridesEngine`), `Util/` (`DebounceScheduler`).

## Architecture

Three-layer composition (Core / UIKit / SwiftUI) with strict one-way dependencies. Keeping Core UIKit-free leaves a future AppKit/macOS module possible without rewriting state logic.

1. **State** — single source of truth is `AIAutocompleteController` (`@MainActor` + `@Observable`). The `@Observable` macro provides property-level tracking; UIKit views subscribe via `withObservationTracking` in a re-entrant loop; SwiftUI re-runs `body` automatically when read properties change. ([tdb.md §5.4](docs/tdb.md))

2. **Logic** — controller owns the state machine; pure helpers (`QueryBuilder`, `Filtering`, `Segments`, `OptionOverridesEngine`) compute patches and derived state without side effects. `DebounceScheduler` (`@MainActor`) holds dual-tier `Task` handles. `TokenManager` (actor) serializes refresh across concurrent fetches.

3. **Render** — `AIAutocompleteView` (UIKit Tier 1) and `AIAutocompleteDropdownView` (UIKit Tier 2) read controller state via observation. SwiftUI wrappers are `UIViewRepresentable` thunks that forward bindings.

**Why no controlled/uncontrolled API split.** React needs that distinction because `useState` lives inside a functional component — lifting state out for persistence / external control / global stores requires a controlled pattern. Swift's `@Observable` controller is already long-lived, externally observable, and externally mutable, so the React controlled-mode use cases (draft persistence, external Clear buttons, deeplink pre-fill, etc.) all work via `controller.updateText(_:)` plus standard observation. No separate binding API. ([tdb.md §5.4](docs/tdb.md))

## Key Domain Concepts

Same vocabulary as the React SDK — wire format is identical (snake_case JSON over a single POST).

- **Pills** — inline chips in the input representing **unfilled** suggestion parameters (e.g. `[type]`, `[goal]`).
- **Completed params** — a filled suggestion parameter (by tap or exact-match promotion), rendered as a compact chip: regular-weight primary-color text on a faint rounded fill drawn behind the run.
- **Active pill** — the pill currently being filled. The dropdown shows options for this pill.
- **`CompletedParam`** — wire type sent to the server.
- **`CompletedParamState`** — client-side extension of `CompletedParam` with identity and cached suggestion metadata. Stripped down to `CompletedParam` before encoding to the wire.
- **`JSONValue`** — Codable container for arbitrary metadata (TypeScript's `Record<string, unknown>` equivalent). Keeps `Any` out of the public API.
- **Catalog report (`custom_fields`)** — the optional block a `/suggest` response carries describing the catalog read behind it: the filters it applied, the ones it had to drop, and the items (`items.total` / `items.matched`) the applied ones left standing. Decoded into `CustomFieldsReport`, exposed as `controller.customFields`, and carried on `AutocompleteResult.customFields`. Its matched items also become the dropdown's product strip (`controller.products`) unless `Configuration.products` supplies a custom search. Absence is "no catalog was read", not an empty catalog — see [tdb.md §4.1](docs/tdb.md).

## Tenant vocabulary stays out of the SDK

Customer-specific enum values (e.g. a tenant's `kind` enum, `suggestion_type` strings) are **never** baked into the public API. Ship as `String?` so any tenant can hit the endpoint without an SDK rev. The React SDK enforces this same rule.

## API Call Triggers

Identical to React. Implemented in `AIAutocompleteController`.

1. **On init** — empty request to fetch initial suggestions. With `Configuration.productId` set, every empty request (no text, completed, skipped or identified params — init, or a later request once the input is cleared) is a credential-free `GET …/starting-state/{productId}/{language}` (primary subtag of `meta.language`; Traditional Chinese reads `zh-TW`) beside the suggest endpoint instead; an unreadable answer falls back to `/suggest` in the same fetch. ([tdb.md §5.3.2](docs/tdb.md))
2. **On option selection** — fires a `/suggest` request immediately (undebounced) on **every** answered suggestion, not only once the cached pills run out. The next parameter the server suggests is therefore conditioned on the answer just given. The request is issued directly by `selectOption` via `fetchNow()` rather than by the typing scheduler, whose raw-query length gate a selection can't be relied on to clear (`QueryBuilder` swaps the option's text for a `{{TYPE_N}}` token). `fetchNow()` cancels the debounced scheduler itself, which is what keeps the selection to a single request; `skipNextFetch` is armed alongside it as a defensive guard only and is consumed by `fetchNow()`, so it never leaks past the selection. While a cached next-pill remains, it becomes active after the ~170ms streak and carries the loading state until the response replaces the whole set. A **date** pill that becomes active in that window shows the option grid's skeleton bars rather than a live calendar — the dropdown gates the datepicker on `inlineLoading` ([tdb.md §7.7](docs/tdb.md)), since a month of day cells has no skeleton form and a calendar drawn over loading pills would take an answer the response is about to invalidate. `inSelectionAnimation` runs ~170ms in parallel after every selection: it keeps the just-selected suggestion visible and withholds rendering the next pill/response until the selection animation fades out (visual debounce only, not a gate on the network call). A pick that lands *inside* that ~170ms window is refused rather than answered, so it fires **no** request — the answered pill is still on screen there, and `selectOption(_:)` resolves its target at call time, so the tap would otherwise answer the same pill twice or answer the next one off a stale list. Unlike skip's equivalent guard, which is Core-side in `skipActivePill`, this one lives in `AIAutocompleteDropdownView.answer(with:)`: a consumer calling `selectOption` directly is not covered by it. ([tdb.md §2](docs/tdb.md), [§3](docs/tdb.md))

   **Date ranges** — the first endpoint is an unfinished local selection. Confirming the second endpoint completes one parameter and fires one immediate request. Switching editors or cancelling the range abandons the pending endpoint. ([tdb.md §7.7](docs/tdb.md))

   **multi_select** — a tap on or just past a row's checkbox only toggles a pick and sends nothing. A tap anywhere else on the row answers the question (`answerMultiSelect(with:)`): it ticks that option if needed and commits it with every earlier pick in one undebounced request. VoiceOver, Switch Control and the keyboard always toggle. Done (`commitMultiSelect()`) commits every pick in one undebounced request. Done with no picks, or a typed phrase that matches no option, takes the skip path (an unmatched phrase first commits any picks). While the phrase still matches an option, both typing ticks wait. ([tdb.md §7.9](docs/tdb.md))

   **Re-edit** — replacing a completed param's value refetches the same way, once the replacement is committed — whether the replacement was tapped or typed to an exact match. Both go through `fetchNow()`: swapping one answer for another leaves the tokenized raw query unchanged, so the typing scheduler's length gate would never send it. Changing an answer is answering, and everything suggested after that param was conditioned on the value just replaced. The request goes out *after* the pick, never during it: the re-edit dropdown shows that param's own cached options, and a response mid-interaction would swap them under the user.

   **Submit promotion** — when `submit()` / `prepareSubmit()` promotes an exact completion match, the new param schedules a debounced fetch like any `completedParams` change; `submitAndReset()` cancels it via `reset()`. ([tdb.md §2](docs/tdb.md), [§7.3](docs/tdb.md))

   **When you change when a request fires, update both this section and [tdb.md §2](docs/tdb.md)/[§7.1](docs/tdb.md) in the same commit.** They describe one behavior from two angles and will silently drift apart otherwise.
3. **On skip** — `skipActivePill()` fires a request **only when the skip consumes the last cached pill**. Unlike a selection (which fetches on every answer), a decline carries less signal, and skipping through several pills would otherwise cost a round-trip each; while cached pills remain the skip rides along on whatever request goes out next. Every request and the submit result echo the skip as a `completed_params` entry with `text: "skipped"` so the server stops re-suggesting it. A skip recorded *while a request is in flight* is not in that request's payload, so its response is reconciled on arrival — suggestions of the raced type are dropped rather than resurrecting the pill the user just dismissed. ([tdb.md §2](docs/tdb.md))
4. **On typing** — dual-tier debounce (fast 100ms if ≥ 2 chars gained; slow 300ms otherwise, on any change of `raw_query` — so a same-length paste still fetches), AND smart suppression: skip if a filter-zone match exists, the user is typing a placeholder prefix, or `skipNextFetch` is armed. The filter-zone skip is lifted on the slow tick while the product strip has cards, so the cards narrow to what is typed (JS `shouldRefreshProducts`); an open multi_select still waits. While an `optionOverrides` entry owns the active pill, each tick asks the consumer instead and no request goes out; when it answers empty for a typed phrase, that phrase goes to the server once, immediately (JS `consumerTick`, tdb §4.3). Under `commitOnWordEnd`, an `endTypedWord()` that makes a chip without changing the text (e.g. hardware Tab) arms the same debounce, mirroring vanilla's fetch on every `completedParams` change. ([tdb.md §7.1](docs/tdb.md))

Client-side filtering happens instantly on every keystroke (substring, case-insensitive). If 0 options remain, hide dropdown. If exact match exists in the filter zone, promote synchronously via §7.3.

## Dropdown visibility across a keyboard dismissal

Putting the keyboard away (page tap, hide key, `AIAutocompleteView.blur()`) leaves an open dropdown on screen; the next tap outside the widget closes it, and a press on a control — including a SwiftUI `Button`, recognised by its accessibility trait — closes it straight away. `controller.isDropdownHeld` / `setDropdownHeld(_:)` carry the state; Mac Catalyst keeps close-on-blur. ([tdb.md §6.5](docs/tdb.md))

## Networking

- **Schema 1.0:** every suggest request sends `meta.schema_version: "1.0"`; response metadata exposes the echoed version. `parameter` identifies parameters in completed params, identified hints (`{parameter, text}`), recent hints, input tokens, suggestion blocks, and options. `Suggestion.type` is the optional value-type descriptor (`kind`, `dateFormat`, `separator`, `unit`). Wire keys use the existing snake-case encoder/decoder strategies and explicit `CodingKeys`.
- **Option identity:** a server option's `parameter` names the selected catalog parameter, including for informational rows. Client-created calendar and override options receive a missing parameter from their parent. `CompletedParamState.suggestionParameter` retains the source block's identifier for re-edit. A non-empty `option.value` is sent as completed-param `text`; the visible query retains the option's display label, and masking withholds the canonical value too.
- **Date formatting:** honor the server's declared date format and range separator. `YYYY` and `YYYY-MM` represent year/month precision supported by parameter settings, alongside day-precision formats. Preserve the descriptor through overrides and re-edit. A calendar pick types the suggestion's optional `leadIn` ("from", "until") before the date as plain text, never inside the completed param. See [tdb.md §7.7](docs/tdb.md).

- `URLSession` (shared, or per-controller `.ephemeral` if `apiConfig.endpoint` is set).
- `JSONEncoder` / `JSONDecoder` with `.convertFromSnakeCase` / `.convertToSnakeCase` strategies and `.iso8601` dates.
- **No retries** on network errors (matches React). The one exception, also matching React: a single force-refresh retry on `401` in access-token mode.
- **No streaming.** Single POST → single JSON response. `is_ready` is exposed as `controller.isReady` so consumers can hide loading UI.
- Default endpoint: `https://api.ai-autocomplete.com/api/suggest` (configurable).
- **Endpoint overrides:** `APIConfig` carries `telemetryEndpoint`, `startingStateEndpoint` and `locationEndpoint` beside `endpoint`. Unset, each derives from a suggest endpoint ending in `/suggest`; for any other suggest endpoint that request is not sent (no telemetry, the starting state goes through `/suggest`, the location field takes typed text). Mirrors JS `utils/endpoints.ts`.
- **Telemetry** (`/telemetry/events`, derived from the suggest endpoint unless `telemetryEndpoint` is set) fires fire-and-forget on `option` and `pill` events, plus the server-gated search funnel (`search_started` / `impression` / `submit`) while `meta.funnel_telemetry` is on. Failures are swallowed — telemetry must never disrupt UI or surface to `onError`. ([tdb.md §5.3.1](docs/tdb.md))

## Concurrency model

- Swift Concurrency end-to-end. No GCD.
- `@MainActor` on anything that touches state or UI: `AIAutocompleteController`, all views, `DebounceScheduler`, `ShimmerAnimator`.
- Networking runs off-main via implicit nonisolated execution inside `DefaultAutocompleteClient.suggest`; continuation hops back to main when assigning state.
- One actor: `TokenManager`. Justified by the need to serialize refresh across concurrent fetches.
- Every fetch is a `Task`; new fetches cancel old. Belt-and-suspenders race protection via a monotonic `requestVersion: UInt64` checked before applying results.
- `Task.detached` is never used.
- All public types are `Sendable`; configuration closures are `@Sendable`.

## Error model

Typed `AIAutocompleteError` enum: `.network(URLError)`, `.http(status:, message:)`, `.decoding(DecodingError)`, `.unauthorized` (post-retry 401), `.tokenProvider(Error)`, `.cancelled`, `.invalidConfiguration(String)`. `.cancelled` is **not** propagated to `onError` (matches React's AbortController behavior). The UI never blocks on error — the dropdown stays usable with cached options.

## Commands

All commands run from the repo root.

```sh
# Build  (what CI uses for size measurement)
# `-Xcc -isysroot` is required, not optional: emit-module delegates C-interop header
# resolution to swiftc's embedded Clang, which otherwise falls back to the macOS
# sysroot and fails to load UIKit ("using sysroot for 'MacOSX' but targeting 'iPhone'").
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
swift build -c release \
  --triple arm64-apple-ios17.0 \
  -Xswiftc -sdk -Xswiftc "$SDK" \
  -Xcc -isysroot -Xcc "$SDK"

xcodebuild build -workspace AIAutocompleteKit.xcworkspace \
  -scheme SwiftUIDemo -destination 'generic/platform=iOS Simulator'   # builds Core + UIKit + SwiftUI transitively

# Test Core (headless Mac Catalyst, no simulator)
xcodebuild test -scheme AIAutocompleteKit-Package \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -only-testing:AIAutocompleteCoreTests
  # Move AIAutocompleteKit.xcworkspace aside while running this package meta-scheme;
  # the workspace shadows it. CI restores the workspace with an EXIT trap.
  # UIKit/SwiftUI tests require an application host; do not add them to this command.

# Test appearance (existing UIKitDemo hosts the scoped UIKit/SwiftUI test bundles)
xcrun simctl bootstatus "$APPEARANCE_SIMULATOR_ID" -b
xcodebuild test -project Examples/UIKitDemo/UIKitDemo.xcodeproj \
  -scheme AppearanceTests \
  -destination "platform=iOS Simulator,id=$APPEARANCE_SIMULATOR_ID" \
  -parallel-testing-enabled NO \
  IPHONEOS_DEPLOYMENT_TARGET=17.0 CODE_SIGNING_ALLOWED=NO
  # Choose an available iPhone UDID with simctl first (CI selects an installed runtime).
  # The shared test scheme clears the demo API key; all mounted-view tests use mocks.
  # Existing test files are referenced, not copied, and their assertions are unchanged.

# UI scenarios (both demo apps on the simulator, software keyboard up)
scripts/ui-tests.sh                       # all scenarios, iPhone 17 Pro
scripts/ui-tests.sh -d "iPhone 16e"       # another simulator (name or UDID)
scripts/ui-tests.sh -o UIKitScenarioTests/test04TappingOptionCompletesParamWithOneRequest
  # Drives UIKitDemo (the UIKit view) and SwiftUIDemo (the SwiftUI wrapper) through
  # Examples/UITests against an in-process fixture /suggest server: no API key, no
  # network. Each scenario asserts controller state, the exact request count and
  # payload, and that the input and dropdown stay clear of the keyboard; checkpoint
  # screenshots land in /tmp/aia-ui-tests/<device>/screenshots.

# Lint
swiftlint lint --strict                                  # what CI runs — exits nonzero on any warning
swiftlint lint --fix                                     # auto-fix supported rules

# Size profiling (see README.md "Package size")
brew install bloaty
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
swift build -c release --triple arm64-apple-ios17.0 \
  -Xswiftc -sdk -Xswiftc "$SDK" \
  -Xcc -isysroot -Xcc "$SDK"
for module in AIAutocompleteCore AIAutocompleteUIKit AIAutocompleteSwiftUI; do
  bloaty ".build/arm64-apple-ios/release/${module}.build/${module}.swift.o"
done
```

## CI

[.github/workflows/ci.yml](.github/workflows/ci.yml). **PR-only** (no post-merge re-run on `main` — branch protection's required checks gate the merge), with a `concurrency` group that cancels in-flight runs when a PR is pushed again. Draft PRs skip CI. `size` and `test` depend on `lint` so a trivial style failure doesn't burn macOS runner minutes; `build` runs in parallel.

Cost note: macOS runners bill at 10× Linux, so `lint` runs on Linux and the macOS jobs are kept lean. The `size` job runs only when a PR is opened/reopened/marked-ready, not on every push to it.

- **lint** — SwiftLint strict mode against `Sources/` + `Tests/`. Runs on `ubuntu-latest` via the official `ghcr.io/realm/swiftlint` container (no Xcode needed → 10× cheaper than macOS).
- **test** — Core unit tests on headless Mac Catalyst with the workspace-stash workaround.
- **appearance-tests** — the existing appearance class and both mode classes run inside UIKitDemo on an available iPhone simulator. The two test bundles reference their package test files directly; no assertions are skipped. Results are uploaded as an xcresult artifact. Other view suites are outside this scoped scheme.
- **size** — cross-compiles each library for arm64 iOS device, runs bloaty on the `.o`, prints a budget-aware banner. Per-module budget 250 KB ([tdb.md §8.4](docs/tdb.md)); non-blocking — emits `::warning::` when exceeded. PR-open only (not on every push).
- **build** — `xcodebuild build` of SwiftUIDemo, which transitively compiles all three libraries (Core + UIKit + SwiftUI). UIKitDemo is built separately only as the appearance-test host; the build job needs no second demo build.

## Releases

One button, implemented per [tdb.md §8.5](docs/tdb.md): **Actions → Release → Run workflow** with a semver version (`-` suffix = pre-release) and a "What changed" summary (markdown; `\n` = new line). Stages:

1. **test** — Core unit tests (Mac Catalyst, as in CI). Nothing is written until they pass.
2. **prepare** — when `main` lacks the bump, one bot commit (summary → new `CHANGELOG.md` section, `sdkVersion` bump) on branch `release/X.Y.Z` with its PR opened, and the run stops (`main` takes changes only through a PR); land it and run the same version again. When `main` has the bump, annotated tag `X.Y.Z` on `main` (bare semver, no `v` prefix).
3. **release** — builds the DocC archives and creates the GitHub Release for the tag, with the CHANGELOG section as its notes. The package builds from source, so the tag itself is the release: SwiftPM resolves it as soon as **prepare** pushes it. If **release** fails, re-run that job alone.

Consumers install from this repo at a version tag and build from source. Setup: the `SOURCE_PUSH_TOKEN` secret holds a PAT with contents and pull requests read/write on this repo; **prepare** needs it to push the bump branch, open its PR (one opened with the built-in token would not start the checks it needs) and push the tag. The **release** job uses the built-in token.

The release workflow owns `sdkVersion`: source changes retain the last released value until **prepare** sets the chosen version. `[Unreleased]` changelog entries record pending work; the release operator includes those changes in the workflow’s "What changed" input, which writes the dated version section.

## Coding Conventions

### Swift
- `// swift-tools-version: 5.10` in `Package.swift`. Don't bump without checking SwiftPM behavior changes.
- All public types are `Sendable`. Public closures are `@Sendable`.
- No force-unwraps (`!`) in library code. `swiftlint`'s `force_unwrapping` rule is enabled — escape via `// swiftlint:disable:next force_unwrapping` only when there's a documented invariant the compiler can't see.
- Prefer `struct` over `class` for value types. Use `final class` when reference semantics are required.
- `enum` for closed sums; raw-value enums only when the raw value is part of the public API.
- No `unsafeFlags` in `Package.swift`: consumers resolve this package as a versioned dependency, and SwiftPM refuses unsafe flags there. Library evolution was on while releases shipped as binaries; it is off now that consumers build from source.

### Naming
- Types/protocols: `PascalCase` (`AIAutocompleteController`, `AutocompleteClient`)
- Properties, methods, locals: `camelCase`
- Files: one primary type per file, filename matches that type (`AIAutocompleteController.swift`)
- Test files mirror source: `Sources/Foo/Bar.swift` → `Tests/FooTests/BarTests.swift`

### Public API
- Doc comments (`///`) on every `public` declaration — DocC is generated from these at release.
- `@inlinable` only where genuinely hot.
- Don't bake tenant-specific vocabulary (enum values like a tenant's `kind` enum) into public types — ship as `String?`.

### Concurrency
- No GCD. No `DispatchQueue.main.async` — use `await MainActor.run { … }` or annotate the function `@MainActor`.
- Every `Task` you start must be stored and cancelled in a deinit / supersede path. No leaked tasks. One deliberate exception: the one-shot `Task { @MainActor [weak self] in … }` hop that re-arms a `withObservationTracking` loop (funnel telemetry, the option source). It captures only a weak `self`, and `onChange` fires once per arm, so it cannot outlive the controller.
- Use `Task.sleep(for:)` for timers; never `DispatchSourceTimer` or `Timer`.

### Imports
- Each module's `Sources/<Module>/` files import the minimum needed. Core never imports UIKit / SwiftUI.
- No `@_implementationOnly import`.

## Testing

- XCTest only.
- Test files in `Tests/<Module>Tests/`, mirroring source layout.
- JSON fixtures live in `Tests/<Module>Tests/Fixtures/` and are loaded via `Bundle.module` (declared as `resources: [.process("Fixtures")]` on the corresponding test target in `Package.swift`).
- Mock the `AutocompleteClient` protocol — never hit the real network in tests.
- View-layer coverage comes from XCTest UI tests against the demo apps (`UIKitDemo`, `SwiftUIDemo`): `Examples/UITests`, run with `scripts/ui-tests.sh`. A scenario records how the SDK behaves end to end on both hosts, so a change to user-visible behavior updates its scenario in the same PR, and a new behavior adds one. Run locally before merging; the suite is not a CI job.

## Public repository

This repository is public, and so is everything in it: code, comments, tests, fixtures, docs, commit messages, pull request titles and descriptions, review threads. The server is not. Write only what a client of the API can observe — the wire contract and the behavior it produces — and never:

- how the server works inside (its pipeline, models, prompts, storage, ranking, flags, the language it is written in), or the names, PRs or design docs of private repositories;
- customer or prospect names, or catalog data copied from a real deployment (sample data is made up);
- internal tickets, people, channels, dashboards or hostnames other than the public API and CDN.

`.github/workflows/public-safety.yml` runs `scripts/check-public-safety.mjs` on every pull request and push to main. It reads its terms from the `PUBLIC_SAFETY_DENYLIST` secret, never from the tree — a committed list of private names would publish them. To run it locally (`node scripts/check-public-safety.mjs`), put the same terms, one per line, in a gitignored `.public-safety-denylist` at the root.

## Reference: React SDK

The React/vanilla SDK (sibling JS SDK, `magicx-ai/ai-autocomplete-js`) is the **canonical source of truth** for:

- Wire format (`raw_query`, `completed_params`, response shape, telemetry payloads)
- Behavioral spec (debounce timings, smart-suppression conditions, exact-match promotion, re-edit lifecycle, token refresh skew)
- Domain vocabulary (pill / completed param / active pill / placeholder)

When in doubt about a behavior, the React implementation is the contract. The TDB notes deltas where this iOS port deliberately diverges (e.g. no controlled/uncontrolled split — §5.4).

## Publishing work: the review gate

Pushing or opening a PR is gated. `.claude/hooks/review-gate.sh` runs as a
`PreToolUse` hook on the Bash tool (wired in `.claude/settings.json`) and blocks
any command that starts with `git push`, `gt submit`, `gt stack submit`, `gt ss`
or `gh pr create` unless the current `HEAD` has been approved.

Approval comes from **`/review-loop`**, which runs the same standard as the
GitHub `claude-code-review.yml` workflow — locally, and in a loop — spawning a
fresh Sonnet reviewer each round, fixing what it flags, and re-reviewing until
it returns `READY`. On approval it writes `HEAD` to
`<git-dir>/review-loop-pass`, which the gate matches against the current commit.

Two consequences worth knowing:

- **Any new commit or amend invalidates the approval**, because the marker holds
  a specific SHA. That is deliberate: it forces a re-review of whatever is
  actually about to be pushed, not of an earlier version of it.
- **The gate self-filters.** It only matches a publish command at the *start* of
  a command segment, so mentioning `git push` in a commit message, an `echo`, or
  any other `git` subcommand is ignored and runs untouched.

The marker lives inside `.git/`, so it is never committed and never shared —
approval is per-clone, which is what you want.

## Lessons Learned

**RULE:** When you make a mistake that wasn't caught by SwiftLint, the compiler, or tests (e.g. wrong assumption about an Apple API, a Swift Concurrency subtlety, an Xcode/SPM tooling gotcha, a divergence from the React SDK's contract), log it in [lessons.md](lessons.md) at project root. Read `lessons.md` before starting any task. Never repeat the same mistake.

Entry format:
```
### [Category] Short description
**Mistake:** What went wrong
**Fix:** How it was resolved
```

Common categories so far: `[Concurrency]`, `[SPM]`, `[Xcode]`, `[TextKit]`, `[Networking]`, `[Codable]`, `[Sendable]`, `[Contract]` (drift from React SDK).
