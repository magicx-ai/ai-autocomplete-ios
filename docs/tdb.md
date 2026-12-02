# AIAutocompleteKit — Technical Design Brief

---

## 1. Overview

This document covers the implementation of `AIAutocompleteKit`, the iOS port of [`magicx-ai/ai-autocomplete-js`](https://github.com/magicx-ai/ai-autocomplete-js). It provides a guided autocomplete experience on iOS — a pill-based text input + dropdown of suggestions — and talks to the same AI Autocomplete server.

The SDK ships two tiers of integration, mirroring the React SDK:

- **Tier 1 — drop-in:** `AIAutocompleteView` (UIKit) / `AIAutocomplete` (SwiftUI). Full experience. Library owns the text view (with inline pills), dropdown, and all state.
- **Tier 2 — headless:** `AIAutocompleteController` (Core) + optional `AIAutocompleteDropdownView` / `AIAutocompleteDropdown`. Consumer owns the input and pill rendering. The controller is a single `@Observable` `@MainActor` class — the same instance drives SwiftUI views (via property tracking in `body`) and UIKit views (via observation callbacks). Swift analog of React's `useAIAutocomplete()`.

The package ships three SwiftPM library products; consumers import only what they need:

| Consumer | Imports | What they get |
|---|---|---|
| UIKit app | `import AIAutocompleteUIKit` | `AIAutocompleteView` (Tier 1) + `AIAutocompleteController` + `AIAutocompleteDropdownView` (Tier 2). Core pulled in transitively. |
| SwiftUI app | `import AIAutocompleteSwiftUI` | `AIAutocomplete` view (Tier 1, `UIViewRepresentable`) + `AIAutocompleteController` + `AIAutocompleteDropdown` view (Tier 2). UIKit + Core pulled in transitively. |
| Headless / custom UI | `import AIAutocompleteCore` | `AIAutocompleteController` + state types only. No views. For fully custom UI in either framework, or for unit testing. |

**Scope:** iOS only for v1 (no macOS/watchOS/tvOS/visionOS). Same `/api/suggest` endpoint, auth schemes (Bearer / Basic / access token), and `X-App-Identifier` header as the React SDK.

**React SDK reference:** [`magicx-ai/ai-autocomplete-js`](https://github.com/magicx-ai/ai-autocomplete-js) — canonical source for API shape, server contract, and UX behavior.

---

## 2. Requirements (functional)

Mirrors the React SDK.

- **Fetch triggers:**
  - On mount — empty request to get initial suggestions. With `Configuration.productId` set, every empty request (mount, or any later request with nothing typed, completed, skipped or identified) reads the product's cacheable starting state instead, falling back to `/suggest` (§5.3.2).
  - On typing — dual-tier debounce: **100ms fast** (`raw_query` gained ≥ 2 chars) + **300ms slow** (≥ 1 char changed, or any change of `raw_query` — a same-length paste still fetches). Both timers cleared when either fires. While a consumer `optionOverrides` entry owns the active pill, the tick asks the consumer instead and no request goes out; an empty answer for a typed phrase sends that phrase to the server once (§4.3). While the product strip has cards, the slow tick goes out past the filter-zone suppression (§7.1). An `endTypedWord()` that makes a chip (`commitOnWordEnd`) arms the same debounce (§7.1).
  - On option selection — appends the selection to `completedParams` and fires a request **immediately, undebounced, on every answered suggestion** (`fetchNow()`), so the next parameter the server suggests is conditioned on the answer just given. The typing scheduler cannot be the thing that issues it: it gates on a raw-query length delta (≥ 2 chars fast / ≥ 1 slow), and `QueryBuilder` swaps the option's text for a `{{TYPE_N}}` token, so a selection can leave the raw query barely longer — or exactly the same length — as before. `fetchNow()` cancels whatever the debounced scheduler had armed, which is what keeps the selection to exactly one request; `skipNextFetch` is armed alongside it as a defensive guard only (the selection path is synchronous, so nothing can observe the flag in between) and is consumed by `fetchNow()` so it can't leak past the selection and swallow the user's next keystroke. When actionable suggestions are still cached (`remainingActionable > 0`), the next pill becomes active after the ~170ms streak and carries the loading state until the response replaces the set wholesale; when none remain, the just-answered suggestion is deliberately held in place as the input's loading pill. Either way the dropdown's loading skeleton mirrors the rows the user just answered (the *skeleton mirror*): each tap answer records `filteredOptions` (and the pill they belong to) before mutating, and `dropdownOptions` / `dropdownSuggestion` serve that record while `inlineLoading` is true, so the bars keep the answered list's count and widths instead of reshuffling to the next pill's. The mirror is released when `isLoading` falls, and on `stop()` / `reset()`; a picker answer (calendar, time wheel) or an identified-date commit records none, and typed exact-match promotion deliberately records none either (no tap, no window to bridge — as in the JS SDK). Independently of fetch behavior, `inSelectionAnimation` runs for ~170ms after every selection: it keeps the just-selected suggestion visible, suppresses the loading spinner, and withholds rendering of the next pill / new response until the selection animation fades out — purely visual debounce so the dropdown doesn't flicker. The fetch runs in parallel with the animation; only the *display* of the result is gated. Mirrors React's `fetchNow` + `skipNextFetch` and `inSelectionAnimation` (gates rendering only, not the network call). No opt-out. A pick that lands *inside* that ~170ms window is refused rather than answered, and therefore fires no request at all: the answered pill's body is deliberately still on screen for the whole window, and `selectOption(_:)` resolves its target when it is called, so a fast second tap would answer the same pill twice — or answer the *next* one with a value read off the list the user is still looking at. The card is not inert for the window (scrolling and pill taps still work); only committing another answer is refused. Note the asymmetry with skip: that guard lives in Core (`skipActivePill`), whereas this one currently lives in the shipped `AIAutocompleteDropdownView`, which routes every option-row and calendar-day pick and the time wheel's commit (Done or hardware Enter) through it. The multi_select Done is disabled for the window; its Enter path needs no gate, because a commit clears the picks and a second press takes the skip path, which `skipActivePill` refuses inside the window. `AIAutocompleteController.selectOption` itself is therefore *not* guarded — a consumer rendering its own dropdown against Core owns this rule. Whether the guard should move into Core is an open question: Core's `selectOption` is also the programmatic path for answering pills back-to-back, where the 170ms window is not an animation anyone is watching but an arbitrary wait. A `multi_select` question is the exception to "every tap answers": a tap on or just past the checkbox only edits the draft and sends nothing, while a tap elsewhere on the row, or Done, commits all picks in one such request (§7.9).
  - Date-range selection — the first endpoint stays local; confirming the second endpoint answers one parameter and follows the immediate request rule above. Cancelling or switching editors abandons the pending start (§7.7).
  - On skip — `skipActivePill()` dismisses the active pill without filling it and fires a request **only when the skip consumes the last cached pill** (`fetchNow()`). Deliberately unlike a selection, which fetches on every answer: a decline carries less signal than an answer, and skipping through several pills would otherwise cost a round-trip each. While cached pills remain, the next pill is served from cache and the skip rides along on whatever request goes out next. Every request and the submit result echo each skip as a `completed_params` entry with `text: "skipped"` and an empty placeholder (nothing was substituted into `raw_query`, so a `{{TYPE_N}}` token would point at text that doesn't exist), deduped by type, and withheld once a param of that type ends up filled. Because a skip recorded *while a request is in flight* is not in that request's payload, the response is reconciled on arrival: suggestions whose type was skipped after the request went out are dropped rather than resurrecting the pill the user just dismissed, while a skip the request *did* carry leaves the response alone (the server re-suggesting it is a required param it refuses to drop, and the server wins). No-op during re-edit, while the calendar answers a date the user wrote (the pill bar names that span's parameter), and during the ~170ms selection window, in each case because the head of `suggestions` is not what the user is looking at. Mirrors React's `skipActivePill` + `utils/skippedParams.ts`.
  - On re-edit selection — replacing a completed param's value refetches on the same terms, once the replacement is committed, whether it was tapped or typed to an exact match (both via `fetchNow()`; the tokenized raw query is unchanged by the swap, so the debounced path's length gate cannot be what sends it). Fired after the pick, never during it: the re-edit dropdown shows that param's own cached options, and a response landing mid-interaction would swap them under the user. Previously this was the one answer path that reached the server only on the next keystroke or at submit.
  - On submit promotion — when `submit()` / `prepareSubmit()` promotes an exact completion match (§7.3), the new completed param schedules a debounced fetch (`scheduleDebouncedFetch()`), matching vanilla's refetch on any `completedParams` change. `submitAndReset()` cancels it through `reset()`, so a Tier 1 submit sends no extra request.
  - **Smart fetch suppression:** the debounce skips the fetch when either (a) the user's filter text matches a tappable option in the active suggestion with no exact match (filtering will hit client-side), or (b) the user is typing a prefix of the server's placeholder and no params are completed yet. See §7.1.
- Each request includes `meta.request_id` (UUID), `meta.request_at` (RFC3339), `meta.language` (BCP47 — `controller.language`, seeded from `Configuration.language`; when `nil`, `Locale.current.identifier(.bcp47)`), `meta.client_version` (SDK version), `meta.source` (the SDK surface — `full-sdk` for the built-in views, `headless-sdk` for a consumer driving the controller itself; seeded from `Configuration.telemetrySource`, the same tag telemetry events carry, and omitted when unset), and `meta.schema_version: "1.0"` (wire interface version). The id of the latest request whose response was applied is exposed as `controller.requestId`, so a consumer can join its own analytics to the suggestions on screen: it is assigned only after the request-version guard, so a superseded or failed request never changes it, and `reset()` clears it. Mirrors the JS SDK's `getRequestId()`. When `controller.currency` (seeded from `Configuration.currency`) has a non-empty code and a finite, positive rate, it also carries `meta.currency`, `meta.currency_rate` and — if set — `meta.country`; otherwise none of the three is sent. Mirrors the JS SDK's `currency` option.
- **Submit:** `onSubmit` callback with `AutocompleteResult` (plain text query, raw_query with tokens, completed_params, identified_params, is_ready, custom_fields). Tier 1 views (`AIAutocompleteView`, `AIAutocomplete`) auto-call `reset()` after `onSubmit` fires; Tier 2 headless controllers do not. Matches React's `renderMode === "full"` behavior.
- **Result after every round-trip:** `onResult` delivers the same `AutocompleteResult` once per *applied* response — the initial `start()` fetch included — so a consumer can mirror the structured query as it is built without waiting for submit. Fired after the response is written to state (a response can promote typed text into a completed param and replaces the identified set wholesale), and never for a request that failed, was cancelled, or was superseded. `controller.currentResult` answers the same question on demand, including keystrokes the debounce has not sent yet. All three paths share one builder (`makeResult()`, `AIAutocompleteController+Result.swift`) so they cannot drift — mirrors React's `result` event / `getResult()` over `buildSubmitResult`.
- **Accessibility:** dropdown is a `UIAccessibilityContainer` with `.button` traits per option; the active option is announced via `UIAccessibility.post(.layoutChanged, argument:)`. Re-edit exposed as an `UIAccessibilityCustomAction` on each pill.

Non-functional requirements live in §11.

---

## 3. High-level diagram

```mermaid
sequenceDiagram
  participant U as User
  participant V as AIAutocompleteView (UIKit) / AIAutocomplete (SwiftUI)
  participant C as AIAutocompleteController
  participant N as AutocompleteClient
  participant S as Server

  Note over V: View mounts → controller.start()
  C->>N: suggest(rawQuery: "", completedParams: [])
  N->>S: POST /api/suggest
  S-->>N: suggestions
  N-->>C: AutocompleteResponse
  C-->>V: @Observable change → re-render placeholder + [type] pill

  U->>V: Taps "automation" (more pills already queued)
  V->>C: selectOption(...)
  C-->>V: bold "automation" in textView + 650ms shimmer sweep (CAGradientLayer)
  Note over C: fetchNow() fires immediately — every answer goes back.<br>remainingActionable > 0, so the next cached pill takes over after the<br>~170ms streak and carries the loading state until the response lands.
  par fetch in parallel with animation
    C->>N: suggest(rawQuery: "Create a {{TASK_1}}", ...)
    S-->>N: suggestions conditioned on the answer
    N-->>C: response replaces the cached set wholesale
  end
  C-->>V: dropdown shows the next pill's options

  U->>V: Taps last pill option
  V->>C: selectOption(...)
  Note over C: fetchNow() again; remainingActionable == 0, so the just-answered<br>suggestion stays as the input's loading pill and the dropdown's skeleton<br>mirrors the answered rows until the response lands.<br>inSelectionAnimation runs ~170ms in parallel (gates render, not fetch)
  par fetch in parallel with animation
    C->>N: suggest(rawQuery: "Create a {{TASK_1}} for {{GOAL_1}}", ...)
    S-->>N: fresh suggestions
    N-->>C: response (held until inSelectionAnimation clears)
  end
  Note over C: animation clears → render new pill + options
  C-->>V: replace cached options

  U->>V: Types "onboard"
  Note over C: extractFilterQuery → client-side substring filter
  C-->>V: dropdown filters instantly
  Note over C: smart suppression → skip debounced fetch

  U->>V: Backspaces a completed pill's text
  Note over C: reconcileParams → mark invalid
  C-->>V: restore [goal] pill with cached options
```

---

## 4. API spec

### 4.1 API types

Schema 1.0 names each parameter with `parameter`. Identified hints use `{parameter, text}`. Every server option carries its own `parameter`, which selections and exact-match promotion retain even when the block has a general name. Client-created options receive the parent parameter when they omit one. A selected option's `value`, when non-empty, is echoed as completed-param `text`; its display `text` stays in the visible input. The response metadata echoes the schema version.


The request/response payload shapes exchanged with the `/api/suggest` server. Client-only state derived from these lives in §4.2; wire and state types are co-located per type under `Sources/AIAutocompleteCore/Models/` (e.g. `CompletedParam` and `CompletedParamState` share `CompletedParam.swift`). The wire/state distinction keeps the server contract isolated from in-memory state that can evolve freely.

Codable; field names lowercased-snake-cased via `JSONDecoder.keyDecodingStrategy = .convertFromSnakeCase` so Swift properties stay camelCase. Mirrors the React SDK's payload shape.

> **Deviations from React SDK** — both keep tenant vocabulary out of the public Swift API.
>
> - The React types expose a `kind` field on `CompletedParam` and `SuggestionOption`, typed as a tenant-specific string union. The Swift SDK drops `kind` entirely: the React SDK never reads it for filtering, rendering, telemetry, or any other behavior; it is only copied between wire payload, state, and consumer callbacks. Integrations needing per-suggestion categorization route it through `metadata: JSONValue?` (already on `SuggestionOption`) instead.
> - The React types expose a tenant-specific numeric hint on `AutocompleteRequest.data`; the Swift SDK drops it. Per-request hints go through `additionalContext` (below).

```swift
public struct CompletedParam: Codable, Sendable, Equatable {
  public let placeholder: String   // "{{TASK_1}}"
  public let parameter: String          // server-defined
  public let text: String?         // omitted when maskCompletedText
}

public struct SuggestionOption: Codable, Sendable, Hashable {
  public let text: String
  public let parameter: String?  // required when decoding a server option
  public let value: String?      // canonical catalog value
  public let icon: String?      // icon name — resolved as an SF Symbol by the UIKit views
  public let iconSvg: String?   // icon_svg: the server's own SVG markup. Carried, never drawn (no SVG rasterizer in UIKit)
  public let tag: String?
  public let isTappable: Bool
  public let metadata: JSONValue?
}
```

`imageURL` and `itemCount` are served only for catalogs that carry them, and are resolved for
display through `imageSource` / `hasImage` / `formattedItemCount` / `itemCountLabel(unit:)` on
`SuggestionOption` — the same derivations the built-in dropdown uses, exposed so a consumer-drawn
dropdown matches it. `imageSource` accepts only an `http(s)` URL with a host; the React SDK
additionally resolves a root-relative path against the hosting page, which has no counterpart in a
native app.
A Shopify-hosted PNG (`cdn.shopify.com/s/files/…` or a store's `/cdn/shop/…`) is requested at
`width=120&format=pjpg`, a Shopify-hosted WebP at `width=120` alone so Shopify picks AVIF or WebP
(`ShopifyImage`); `imageSources` lists that thumbnail, then the original,
and the built-in thumbnail falls back to the original when the small version fails to load.
Leading visuals are **all-or-nothing per list**: the built-in dropdown draws option pictures and
icons only when every tappable option has one (a loadable picture with `showOptionImages` on, or
an `icon` that resolves to an SF Symbol with `showOptionIcons` on). If any tappable option has
neither, no row draws one, so a list never mixes rows with and without a leading visual.
Non-tappable rows don't count. This matches the JS SDK's `optionsShowLeadingVisuals`, which takes
the same two switches. The verdict folds into the grid's effective switches, so a list that
passes it can still mix pictured and icon rows — those keep the reserved picture column.

**The count's unit word is a token, not a string in the model.** `formattedItemCount` is the
grouped number alone (`"1,200"`); the word after it comes from
`AIAutocompleteAppearance.optionCountUnit`, a `SuggestionOption.ItemCountUnit` (`.default` ⇒
`"item"`/`"items"`, `.init("sneakers")` for one word at every count, `.numberOnly` for the bare
number). This mirrors React, where the row prints the number and the stylesheet appends
`--aia-option-count-unit` / `--aia-option-count-unit-one` — the unit is a display decision, so it
belongs to whoever styles the rows rather than to a render option. `itemCountLabel` (no argument)
stays as the joined stock label for consumer-drawn rows. Because the word is measured out of the
text's available width, it is part of `SuggestionGridView`'s row-plan signature: renaming the unit
re-measures wrapping even though no count changed.

```swift

public struct Suggestion: Codable, Sendable, Equatable {
  public let parameter: String
  public let text: String          // pill display text
  public let required: Bool
  public let options: [SuggestionOption]?
  public let type: SuggestionType?
  public let leadIn: String?       // `lead_in` — typed before a picker's answer (§7.7)
  public let completesWord: Bool?  // `completes_word` — how a picked option joins the typed text (§7.3)
}

public struct InputItem: Codable, Sendable, Equatable {
  public let parameter: String
  public let text: String
  public let state: State
  public enum State: String, Codable, Sendable { case completed, inProgress = "in_progress" }
}

// Encodable-only — the SDK sends requests, never decodes them.
// Inner types named `Body` (not `Data`) to avoid shadowing `Foundation.Data`
// inside extensions on the outer type. Wire keys still resolve to `data` /
// `meta` via the property names.
public struct AutocompleteRequest: Encodable, Sendable {
  public struct Body: Encodable, Sendable {
    public let rawQuery: String
    public let completedParams: [CompletedParam]
    public let identifiedParams: [IdentifiedParam]?      // omitted when empty
    public let recentlySuggested: [RecentlySuggested]?   // omitted when no pending span
    public let additionalContext: JSONValue?             // omitted when nil; see below
    public let clientOptionParameters: [String]          // optionOverrides keys, sorted; always sent ([] when none)
  }
  public static let maxAdditionalContextBytes = 2000     // server cap on the compacted UTF-8 payload
  public struct Meta: Encodable, Sendable {
    public let requestId: String   // per-request UUID
    public let sessionId: String   // per-controller UUID; rotated on reset()
    public let requestAt: String   // ISO8601
    public let language: String
    public let clientVersion: String
    public let source: TelemetryEvent.Source?   // omitted when nil; the surface tag telemetry carries
    public let schemaVersion = "1.0"
  }
  public let data: Body
  public let meta: Meta
}

`additional_context` is free-form JSON the calling app supplies — a user profile, workspace or session state, the app currently open — so suggestions can reflect it. Any JSON value is accepted; `null` / `{}` / `[]` / `""` count as absent. Keys that match the product's catalog field names are honoured most reliably. Payloads past 2000 bytes (compacted UTF-8 — non-ASCII costs 2–4 B/char, `/` costs 2 as it is sent escaped) are truncated on a character boundary with `…`, never rejected, so the SDK exposes the cap as `maxAdditionalContextBytes` plus `JSONValue.compactUTF8ByteCount` for consumers to size against.

The consumer sets it via `Configuration.additionalContext` (seed) and mutates `controller.additionalContext` for context that evolves across a session; `makeRequest()` reads the controller property. Assigning it never fires a request — the next trigger in §2 carries it — and it survives `reset()`, being consumer-owned input rather than session state.

// Decodable-only — the SDK receives responses, never encodes them.
public struct AutocompleteResponse: Decodable, Sendable {
  public struct Body: Decodable, Sendable {
    public let rawQuery: String
    public let input: [InputItem]
    public let suggestions: [Suggestion]
    public let isReady: Bool?
    public let customFields: CustomFieldsReport?   // `custom_fields` — catalog report
  }
  public struct Meta: Decodable, Sendable {
    public let requestId: String
    public let requestAt: String
    public let schemaVersion: String
  }
  public let data: Body
  public let meta: Meta
}
```

**Catalog report (`custom_fields`).** An optional block on a response describing the catalog read behind it: `applied_filters` (the constraints the catalog read ran under), `dropped_filters` (constraints the query expressed that the catalog could not answer), and `items { total, matched }` (what the applied filters left standing, capped by the server). Decoded into `CustomFieldsReport` / `ExpressedFilter` / `MatchedItems` / `MatchedItem`, exposed as `controller.customFields` and carried on `AutocompleteResult.customFields`. Absent whenever no catalog was read — a product with no catalog, a starting-state response, or a request whose suggestions offer no option-bearing parameter — so `nil` means "no news", never "empty catalog". Replaced wholesale per applied response, so it always describes the suggestions on screen. Each filter names its parameter `parameter` (schema 1.0; the pre-1.0 `param` is still read). An unknown `op` decodes to `nil` and a missing list to `[]`, on the same "never fail the whole response" rule as `InputItem.source` and `Suggestion.formatType`.

**Product strip.** As in the JS SDK, the same block feeds the dropdown's product strip by default: each `custom_fields.items.matched` entry becomes a `Product` card (`Product(matchedItem:language:)`, mirroring `productFromMatchedItem`: `productLink` as the card's `url`, prices formatted in `resolvedLanguage`, the struck price only for a real markdown). The cards are exposed as `controller.products` and land in the same apply as the response's suggestions, so cards and options always answer one query; a response with no block empties the strip. `Configuration.mapProducts` rewrites the built-in cards (re-run on demand with `refreshProducts()`), and `Configuration.showProducts = false` draws none while `customFields` stays readable. `Configuration.products` swaps the source for the app's own search: its `fetch` runs once per outbound `/suggest` request (`scheduleFetch`, the same cadence and supersession; no timer of its own), never for a blank query, capped by `limit`; the server's items are then not drawn, and a throwing search empties the strip without touching `isLoading`, `error` or `onError`. A non-empty strip holds the dropdown open on its own, but only through the content test — `.manual` and `.hidden` triggers still gate it (JS `computeDropdownVisibility`). A card tap calls `selectProduct(_:)` → `Configuration.onProductSelect`; the SDK never navigates. Deltas from JS: `Configuration` is immutable, so there is no `update()`/`resync`; `fetch` returns `[Product]` directly (no separate `transform`), and `mapProducts` cannot throw. `fetch` gets no abort signal: a superseded search's `Task` is cancelled instead. **UIKit strip.** `AIAutocompleteDropdownView` draws `controller.products` as the web's `"row"` layout (`ProductStripView` / `ProductCardView`): a "Best match" label on the option text's leading edge, then a horizontally scrolling row of uniformly tall cards — the web's flex row stretching every card to its tallest is reproduced by measuring one height for the set. Each card is one VoiceOver button (vendor, title, price, struck price, "Sold out"). The picture loads through the option tiles' `OptionImageView` (`Product.imageSources`: Shopify PNG/WebP at `ShopifyImage.productImageWidth`, then the original), fitted rather than cropped, with the tile's fill dropped once it loads. A sold-out card desaturates its picture (`CIColorControls` at 0.45, the web's `grayscale(0.55)`). The strip sits between the option body and the brand footer; while it has cards it carries the footer's band as padding and the body reserves none (the web zeroes the grid's footer overlap under `[data-aia-has-products]`), and the grid's keyboard clamp subtracts the strip's height so the whole card stays above the keyboard. `showProducts = false` builds no strip. The card fonts follow Dynamic Type, re-resolved against the strip's trait collection and clamped at `maximumContentSizeCategory` like the option font; a text-size change re-measures the row. Deltas: the press fill replaces the web's hover; the placeholder is the SF Symbol `photo` rather than the web's inline storefront pictogram, and it shows while a picture loads, not only after one fails; a products change rebuilds every card where the web reconciles them by key (a footer-band change only re-pads); the web's `role=group` / `aria-labelledby` section becomes a header-trait label. `Configuration.productsLayout = .list` (JS `productsLayout: "list"`) stacks the same cards as full-width rows: a `productListImageSize` (44pt) thumbnail on the left and the text column on the right, both centred, with 6 × 8pt padding, 2pt between rows, and the "Sold out" badge a dark banner across the thumbnail's bottom edge (`productListBadgeBackgroundColor` / `productListBadgeTextColor`, 7pt at 0.02em). The column scrolls vertically inside `productListMaxHeight` (320pt, the web's `--aia-product-list-max-height`) and takes only the height it needs below that. Unlike the web, it also yields to the screen: when the dropdown opens below the input the grid reports the room the card has past it (`SuggestionGridView.onUsableHeightChange`, bounded by the keyboard or the home indicator; above the input the reading lags a SwiftUI host's lift, so the list keeps the token there), and the column keeps to half of what is left after the strip's own label and padding — never less than one row — so on a short phone with the keyboard up the options and the list both stay above it, each scrolling. At large text sizes the banner shrinks its word to fit the fixed-width thumbnail (the web's `--aia-product-badge-list-font-size` token and bottom-only corner radius are not ported; the banner reuses `productImageCornerRadius`). A row's height depends on where its text wraps, so the strip re-measures the list whenever its width changes, from the same text measurement the shelf uses. `Configuration.productImageFallback = .initial` (JS `productImageFallback: "initial"`) shows the title's first character (`Product.initial`: trimmed, NFC-composed, uppercased locale-independently as JS does, first grapheme, `"?"` when blank) centred on a tile whose item has no picture or whose every source failed (`OptionImageView.onPictureMissing`), in `productInitialFont` (24pt semibold) and `productTitleColor`. While a picture loads the tile shows only its fill, as on the web. The initial shrinks to fit a list thumbnail rather than following Dynamic Type: it stands in for a picture, and VoiceOver reads the title. Not yet ported: add to cart (`onProductAddToCart`), the mouse-wheel row scrolling and the image-CDN preconnect. Each item also carries the JS SDK's merchandising fields — `compareAtPrice` (the struck pre-markdown price; `displayCompareAtPrice(language:)` returns it only when it reads as a higher number than `price`), `variantId` (the variant a filter chose; the handle link becomes `/products/{handle}?variant=…`) and `available` (`false` is sold out, `nil` is unknown).

That derivation prefers the item's own `item_url` — the page an uploaded catalog named, absolute or storefront-relative — over the `/products/{handle}` path a platform item implies, and falls back to no link when neither is present. `item_url` is merchant-authored and is handed on as a link target, so it is accepted only when it is an http(s) URL or a root-relative path, judged after the normalization a browser applies before parsing (tabs/newlines dropped, backslash read as slash) rather than from the leading characters — `/\evil.example/x` is protocol-relative to a `WKWebView` even though Foundation's `URL` reads it as a path. A rejected value falls back to the handle path exactly as the JS SDK's does.

### 4.2 Client-only state types

In-memory only, never serialized to the server. Three types:

- **`CompletedParamState`** — extends the API `CompletedParam` (§4.1) with: `id: UUID` (stable identity), required `text: String`, `suggestionParameter: String`, `suggestionPlaceholder: String`, cached `options: [SuggestionOption]` (for re-edit), `type: SuggestionType?` (declared formatting), optional canonical `value`, and `metadata: JSONValue?`. Conforms to `Identifiable`, `Equatable`, `Sendable`.
- **`Segment`** — enum: `.text(String)` or `.completed(value: String, param: CompletedParamState)`. Used by the UIKit pill text view to render bold pill spans inline with free text.
- **`AutocompleteResult`** — passed to `onSubmit`, to `onResult` after every applied response, and returned by `currentResult`. Six fields: `query: String` (trimmed plain text), `rawQuery: String` (with `{{PLACEHOLDER}}` tokens), `completedParams: [CompletedParam]`, `identifiedParams: [IdentifiedParam]` (server-recognized spans in their wire `parameter` / `text` shape, tentative and never tokenized into `rawQuery`), `isReady: Bool` (the server's completeness verdict from the last response), `customFields: CustomFieldsReport?` (the catalog report the latest applied response carried — §4.1). The last three default to empty / `false` / `nil`, so a result built before any response has landed is well-defined. Unlike the request payload, the result is never subject to `maskCompletedText` — masking is an outbound-payload concern.

### 4.3 Configuration

`APIConfig` is a `Sendable` enum with two cases — `.apiKey(APIKeyConfig)` and `.accessToken(AccessTokenConfig)` — modelled as a discriminated union to keep auth modes type-safe.

| Case | Fields |
|---|---|
| `APIKeyConfig` | `endpoint: URL?`, `apiKey: String`, `authScheme: AuthScheme = .bearer` (`.bearer` or `.basic`), `appIdentifier: String?`, `extraHeaders: [String: String] = [:]` |
| `AccessTokenConfig` | `endpoint: URL?`, `appIdentifier: String?`, `extraHeaders: [String: String] = [:]`, `accessToken: String?` (optional pre-seed), `getAccessToken: @Sendable () async throws -> AccessToken` |
| `AccessToken` | `accessToken: String`, `expiresAt: TimeInterval?` (UNIX ms; matches React's number type) |

**`OptionOverrides`** is `[String: OptionOverride]`, keyed by suggestion `parameter`, where `OptionOverride` is `@Sendable (_ query: String, _ suggestion: Suggestion) async throws -> [SuggestionOption]`. The consumer owns the options for an overridden parameter outright: it is *asked*, asynchronously, and the server is only the fallback. Matches the JS SDK's `OptionSourceController`:

1. **Response-time** (`OptionOverridesEngine.strip`): every suggestion whose `parameter` has an override lands with `options: []`, every other field (`type`, `leadIn`, `completesWord`) kept. The server's list is discarded, not merged — storing it would put options the consumer never approved on screen and let exact-match promotion answer the pill with them.
2. **Ask cadence** (`OptionSourceController`): a pill (or a re-edit of an overridden param) coming on screen is asked at once with whatever has been typed for it (`optionQuery`, usually `""`), and again on the fetch scheduler's debounce ticks when the phrase moved by the scheduler's own rule (2 characters on the fast timer, any change on the slow, a deletion always). One ask is in flight at a time: a superseding ask cancels the previous `Task`, and a version counter drops an answer that lands after its cancel. A picker pill (date, span, time, an option-less location) and an identified-date edit are never asked; an overridden location already resolves to `.options`. A traditional-autocomplete suggestion is never asked either.
3. **The answer is the pill's option set**, written into the suggestion (or the edited param's cached options) with a missing option `parameter` filled from the pill's. Listed as-is when it was produced for the phrase on screen (re-filtering would drop a fuzzy or synonym match, "St Kilda" for "mel"); between two answers the last one is filtered locally by what is typed. A non-empty answer re-runs exact-match promotion.
4. **Server fallback, once per phrase.** While an override owns the pill the server is not asked (§7.1), and neither the product strip's slow-tick refresh nor a custom product search runs (both ride that request, as in JS, where `consumerTick` returns before the products path). `stop()` abandons an ask in flight and `start()` re-asks the pill still on screen. An empty answer for a non-empty phrase sends that phrase to the server at once, through the scheduler's own gates (`attemptFetchNow`); the phrase is remembered (one slot) so the server's answer re-suggesting the same parameter doesn't re-ask it. An empty answer for `""` leaves the pill with no options. During a re-edit the no-match exit waits for that miss instead of judging a pending answer by the previous one. A throw is contained, logged once per controller, and reads as an empty answer.
5. **Loading** — `optionSearch` (`OptionSearch(parameter:query:isLoading:)`) and `isSearchingOptions` are public. A pending ask shows the skeleton through `inlineLoading` in any mode and holds the dropdown open like a pending request. An ask that answers within `OptionSourceController.loadingGrace` (32 ms) never raises it.

Swift deltas from JS: cancellation is `Task` cancellation, not an `AbortSignal` argument; there is no synchronous answer, so the JS sync-array fast path is the 32 ms grace instead; `Configuration` is immutable, so JS `update({ optionOverrides })` / `refresh()` has no counterpart; and JS's store subscription is a `withObservationTracking` loop on the pill's identity (re-checked on the next main-actor turn) plus direct syncs on the hot paths (an applied response, a keystroke, entering or leaving a re-edit).

### 4.4 `JSONValue`

`SuggestionOption.metadata` is `Record<string, unknown>` in TS. Swift needs an explicit Codable container. Ship a minimal `JSONValue` enum (string / int / double / bool / null / array / object) in Core, with subscript and dynamic-member access for ergonomic reads. Avoids leaking `Any` through the public API.

### 4.5 Public API — `AIAutocompleteController`

The headless equivalent of React's `useAIAutocomplete()`. One `@MainActor @Observable` class drives both UIKit and SwiftUI.

```swift
@MainActor
@Observable
public final class AIAutocompleteController {
  public let configuration: Configuration

  // Reactive state
  public private(set) var text: String = ""
  public private(set) var completedParams: [CompletedParamState] = []
  public private(set) var suggestions: [Suggestion] = []
  public internal(set) var skippedParams: [SkippedParamState] = []   // dismissed pills, echoed as text: "skipped"
  public private(set) var segments: [Segment] = []
  public private(set) var activeIndex: Int = -1
  public private(set) var isLoading: Bool = false
  public private(set) var isReady: Bool = false
  public private(set) var customFields: CustomFieldsReport?   // catalog report of the latest response (§4.1)
  public private(set) var requestId: String?           // meta.request_id of the latest applied /suggest request; nil before the first applies and after reset()
  public private(set) var error: AIAutocompleteError?
  public private(set) var newParamID: UUID?            // shimmer target
  public private(set) var placeholder: String?
  public private(set) var isFocused: Bool = false      // driven by the Tier 1 view

  // Re-edit state (§7.6)
  public private(set) var editingParam: CompletedParamState?
  public private(set) var editingAnchor: Int?          // UTF-16 offset
  public private(set) var editingTail: Int?            // UTF-16 offset
  public private(set) var caretOffset: Int?

  // Lifecycle
  public init(configuration: Configuration)
  public func start()                                  // fires initial fetch
  public func stop()                                   // cancels in-flight task

  // Input
  public func updateText(_ value: String)
  public func selectOption(_ option: SuggestionOption, in suggestion: Suggestion)
  public func setActivePill(_ index: Int)
  public func skipActivePill()                         // dismiss the active pill; echoed to the server
  public func setFocused(_ focused: Bool)              // fires onFocus / onBlur on transition
  public func setDropdownHeld(_ held: Bool)            // keeps the open dropdown up through a keyboard-dismissal blur
  public func removeLastParam()
  public func reset()                                  // rotates sessionId
  public func submit()                                 // Tier 1 auto-resets after; runs prepareSubmit() first
  public func prepareSubmit()                          // promote an exact completion match (§7.3)
  public func submitFromTier1()                        // Tier 1 views: submitAndReset(), or submit() if !resetOnSubmit
  public func clearNewParamID()
  public func dismissError()

  // Re-edit (§7.6)
  public func startEditingParam(_ paramID: UUID)
  public func exitEditMode()
  public func handleCaretAfterInput(offset: Int?)
  public func handleCaretMove(offset: Int?)
  public func replaceEditingRange(with replacement: String) -> Bool
  public func removeEditingParam() -> Bool             // Backspace on a selected param deletes it whole

  // Chips (§6.5)
  public func removeIdentifiedParam(atCaret offset: Int) -> Bool  // Backspace at an identified chip's trailing edge deletes it whole
  public func endTypedWord() -> Bool  // commitOnWordEnd: ends the open word (exact match + held identified params)

  // Derived
  public var filteredOptions: [SuggestionOption] { … }
  public var isDropdownOpen: Bool { … }
  public var optionQuery: String { … }             // phrase an OptionOverride is asked with (trimmed)
  public var isSearchingOptions: Bool { … }        // a consumer OptionOverride was asked and hasn't answered
  public internal(set) var optionSearch: OptionSearch?

  public struct Configuration: Sendable {
    public var apiConfig: APIConfig
    public var requestTimeout: TimeInterval = 15
    public var optionOverrides: OptionOverrides = [:]
    public var maskCompletedText: Bool = false
    public var commitOnWordEnd: Bool = false         // open word never becomes a chip until space / Return / Tab ends it
    public var additionalContext: JSONValue?        // seed for controller.additionalContext → additional_context
    public var language: String?                    // seed for controller.language → meta.language (nil = device locale)
    public var currency: CurrencyOptions?           // seed for controller.currency → meta.currency/currency_rate/country
    public var customPlaceholder: String?

    // Interaction behavior
    public var dropdownTrigger: DropdownTrigger = .auto
    public var closeDropdownOnBlur: Bool = true
    public var showNonTappableOptions: Bool = false  // deliberate delta from React, which shows them by default
    public var optionsPosition: OptionsPosition = .below
    public var showSkipButton: Bool = true          // trailing "skip" button in the dropdown's pill bar
    public var showOptionIcons: Bool = true         // option rows draw their icon
    public var showChipIcons: Bool = true           // completed chips draw the icon of the option that answered them
    public var showChipRemove: Bool = false         // completed chips end in a small "×" that removes the chip in one tap
    public var showOptionImages: Bool = true        // option rows draw `image_url`; off ⇒ the option's icon draws instead
    public var showOptionCounts: Bool = true        // option rows show `item_count` ("12 items") at the trailing edge
    public var autoFocus: Bool = true
    public var resetOnSubmit: Bool = true           // Tier 1: clear + new session after onSubmit (submitFromTier1())

    // Callbacks
    public var onSubmit: (@MainActor (AutocompleteResult) -> Void)?
    public var onResult: (@MainActor (AutocompleteResult) -> Void)?   // after every applied response
    public var onError: (@MainActor (AIAutocompleteError) -> Void)?
    public var onFocus: (@MainActor () -> Void)?
    public var onBlur: (@MainActor () -> Void)?
  }

  public enum DropdownTrigger: Sendable { case auto, manual, hidden }
  public enum OptionsPosition: Sendable { case above, below }
}
```

React's `inputProps` / `dropdownProps` bags translate to direct UIKit delegates and SwiftUI bindings — Swift consumers read controller properties and wire delegates themselves rather than passing prop bags through views.

### 4.6 Public API — UIKit Tier 1

```swift
public final class AIAutocompleteView: UIView {
  public init(configuration: AIAutocompleteController.Configuration)
  public init(controller: AIAutocompleteController)    // BYO controller (e.g. test fixture)

  public var controller: AIAutocompleteController { get }
  public var appearance: AIAutocompleteAppearance { get set }
  public var submitButtonView: UIView?                 // custom button; nil → built-in default arrow button
  public var showsSubmitButton: Bool                   // default true; false hides the button entirely

  @discardableResult public func focus() -> Bool       // becomeFirstResponder
  @discardableResult public func blur() -> Bool        // resignFirstResponder + dismiss dropdown
  public func reset()
}
```

The view's intrinsic height is input-only: the dropdown floats out of flow as a `clipsToBounds = false` child pinned to the input edge, so it never contributes to `intrinsicContentSize` (which reports the input stack's height) and can't feed the `.above` clamp into a layout loop. This matches React's `position: absolute` dropdown and the SwiftUI wrapper's overlay — the dropdown overlays surrounding content rather than pushing it.

### 4.7 Public API — SwiftUI Tier 1

```swift
public struct AIAutocomplete: View {
  public init(
    configuration: AIAutocompleteController.Configuration,
    appearance: AIAutocompleteAppearance = .default
  )
  public init(controller: AIAutocompleteController, appearance: AIAutocompleteAppearance = .default)

  public var body: some View { … }   // UIViewRepresentable internally
}

extension AIAutocomplete {
  public func submitButton<Content: View>(@ViewBuilder _ content: () -> Content) -> some View
}
```

SwiftUI consumers can also drop down to Tier 2 by holding `@State private var controller: AIAutocompleteController` directly; `body` re-renders on `@Observable` changes.

---

## 5. Architecture

### 5.1 Module structure

Three modules under `Sources/`, with one-way dependencies **Core ← UIKit ← SwiftUI**. Keeping Core UIKit-free leaves the door open to a future AppKit/macOS module without rewriting state logic.

```
AIAutocompleteKit/
├── Package.swift
├── Sources/
│   ├── AIAutocompleteCore/                         no UIKit, no SwiftUI
│   │   ├── AIAutocompleteController.swift          @MainActor @Observable
│   │   ├── Configuration.swift
│   │   ├── APIConfig.swift
│   │   ├── AutocompleteClient.swift                internal protocol (test seam)
│   │   ├── DefaultAutocompleteClient.swift         URLSession-based
│   │   ├── TokenManager.swift                      actor
│   │   ├── DebounceScheduler.swift                 @MainActor — dual-tier timer
│   │   ├── QueryBuilder.swift                      pure
│   │   ├── Filtering.swift                         pure
│   │   ├── Segments.swift                          pure
│   │   ├── OptionOverridesEngine.swift             pure
│   │   └── Models/                                 one type per file. Wire +
│   │                                               co-located client state (e.g.
│   │                                               CompletedParam + CompletedParamState),
│   │                                               Segment, AutocompleteResult,
│   │                                               JSONValue, AIAutocompleteError
│   ├── AIAutocompleteUIKit/                        depends on Core
│   │   ├── AIAutocompleteAppearance.swift          visual theme tokens (UIColor / UIFont)
│   │   ├── AIAutocompleteView.swift                Tier 1, container UIView
│   │   ├── PillTextView.swift                      UITextView + TextKit 2
│   │   ├── PillAttachment.swift                    NSTextAttachment
│   │   ├── AIAutocompleteDropdownView.swift        Tier 2
│   │   ├── SuggestionGridView.swift                UICollectionView
│   │   ├── SuggestionCell.swift
│   │   ├── ShimmerAnimator.swift                   CAGradientLayer + CABasicAnimation
│   └── AIAutocompleteSwiftUI/                      depends on UIKit + Core
│       ├── AIAutocomplete.swift                    UIViewRepresentable
│       ├── AIAutocompleteDropdown.swift
│       └── AppearanceModifier.swift                .aiAutocompleteAppearance(_:)
├── Tests/
│   ├── AIAutocompleteCoreTests/
│   ├── AIAutocompleteUIKitTests/
│   ├── AIAutocompleteSwiftUITests/
│   └── Fixtures/                                   captured JSON responses
└── Examples/
    ├── UIKitDemo/
    ├── SwiftUIDemo/
    └── Examples.xcworkspace                        bundles package + demos
```

**Layout convention.** Each module's source files sit flat under `Sources/<Module>/` rather than under `Public/` and `Internal/` subfolders. Access is carried by Swift's `public` / `internal` modifiers on the declarations themselves; nothing about the folder structure affects visibility. Within `Models/`, the rule is **one primary type per file** — except for wire/state pairs (e.g. `CompletedParam` and `CompletedParamState`), which co-locate because the state type collapses to its wire counterpart for encoding and the pairing is closed. Subfolders are introduced only when a group of files shares an axis worth surfacing in the tree — `Models/` is the first such group (data shapes that flow across the public boundary). Likely future groupings, added when the file count crosses the readability threshold:

- `Networking/` — `DefaultAutocompleteClient`, `TokenManager`, `AutocompleteClient` protocol
- `Engine/` — pure state-machine helpers: `QueryBuilder`, `Filtering`, `Segments`, `OptionOverridesEngine`
- `Util/` — small cross-cutting helpers like `DebounceScheduler`

These splits are organizational, not architectural. None of them carries a meaning the compiler enforces; they exist purely so the file tree narrates the codebase.

### 5.2 Internal service layer

- **`AutocompleteClient` protocol** — the only abstraction the controller depends on for networking. `func suggest(_ request:) async throws -> AutocompleteResponse`. The controller takes it via dependency injection; tests pass a `MockAutocompleteClient`.
- **`DefaultAutocompleteClient`** — `URLSession`-based. Handles request envelope, header construction, 401 refresh retry (access-token mode), and decoding. Strips client-only fields (`id`, `suggestionParameter`, etc.) when building the wire payload, exactly like React's `toWireParam`.
- **`TokenManager` (actor)** — caches access tokens by `expiresAt`, refreshing **30 seconds before expiry** (matches React's `tokenManager.ts` skew). Single-flight: concurrent callers coalesce onto one in-flight refresh task. `getToken(forceRefresh: Bool = false) async throws -> String`. Actor isolation prevents thundering-herd refreshes when multiple in-flight requests hit a 401 simultaneously.
- **`DebounceScheduler`** — `@MainActor` helper holding two `Task<Void, Never>` handles (fast / slow). On schedule: cancel sibling timer if it would fire later; on fire: cancel the other. Mirrors React's dual-tier `useDebouncedFetch`.

### 5.3 Networking

- **Transport:** `URLSession.shared` with a per-controller `URLSessionConfiguration.ephemeral` if `apiConfig.endpoint` is set; otherwise shared. Adds `Content-Type`, `Authorization`, `X-App-Identifier`, and any `extraHeaders`.
- **Encoding:** `JSONEncoder` with `.snake_case` key strategy and `.iso8601` date strategy. Decoding mirrors.
- **No retries** on network errors (matching React). The one exception, again matching React: in access-token mode, a single force-refresh retry on `401`.
- **No streaming.** Single POST → single JSON response. The `is_ready` response field is exposed as `controller.isReady` so consumers can hide loading UI.
- **Default endpoint:** `https://api.ai-autocomplete.com/api/suggest` (configurable). Identical to React's `DEFAULT_SUGGEST_ENDPOINT`.

### 5.3.1 Telemetry endpoint

Fire-and-forget POSTs to a sibling endpoint, mirroring React's `sendTelemetry`. The URL is `apiConfig.telemetryEndpoint` when set, else derived from the suggest endpoint by rewriting the trailing `/suggest` to `/telemetry/events` (preserves consumer's custom origin/path-prefix, query and fragment). A suggest endpoint that does not end in `/suggest`, with no `telemetryEndpoint`, sends no telemetry at all. Auth, `X-App-Identifier`, and any `extraHeaders` resolve identically to `/suggest`.

Fires on two triggers — **`option` event** (option select, including exact-match auto-promote from §7.3) and **`pill` event** (completed-pill tap). Payload is a JSON object with `source` (`"full-sdk"` for Tier 1, `"headless-sdk"` for Tier 2), `session_id`, `type`, `language` (the same BCP 47 tag `/suggest` sends as `meta.language`), `at` (ISO8601), and `query_data` (event-specific context: option text, suggestion type, pill placeholder, etc.). Failures are swallowed — telemetry must never disrupt the UI and is never surfaced to `onError`.

### 5.3.2 Starting-state endpoint

With `Configuration.productId` set, an **empty** request — no text, no completed or skipped params, no identified params — is answered by a credential-free `GET` of `…/starting-state/{productId}/{language}`, derived from the suggest endpoint by rewriting the trailing `/suggest` (query and fragment preserved; the id is percent-encoded). `{language}` is the primary subtag of the request's own `meta.language`, with `_` read as `-` and lowercased (`es-MX` → `es`, `fr_CA` → `fr`) — except Chinese, which follows the server registry: a `Hant` script subtag, or (with no script subtag) a `TW`/`HK`/`MO` region, reads the regional `zh-TW` copy, and every other Chinese tag (`zh-CN`, `zh-Hans-TW`) reads `zh` — so every shopper in one language shares one cached copy and a new server language needs no SDK release; a language without a 2–3 letter ASCII primary subtag reads the bare `…/starting-state/{productId}`. The default and dev API hosts are then swapped for the CDN in front of them — exactly `api.ai-autocomplete.com` → `cdn.ai-autocomplete.com` and `dev-api.ai-autocomplete.com` → `dev-cdn.ai-autocomplete.com` on `https`; any other authority (custom host, explicit port, look-alike suffix) is read where it is. The request carries no `Authorization`, `X-App-Identifier` or extra headers: the URL is per product, so every visitor shares one cached copy. A non-2xx status, a transport error, or a body without a `data.suggestions` array resolves to `nil`, and the same fetch then sends the usual `/suggest` request; a missing `meta` is tolerated. An endpoint that does not end in `/suggest` has no starting-state URL, so its empty requests go straight to `/suggest`. `apiConfig.startingStateEndpoint`, when set, replaces the derived base: `/{productId}` and the language path are appended to its path (a trailing slash dropped first; query and fragment kept), and it is read as given — never moved to a CDN host. Mirrors the JS SDK's `utils/startingState.ts` and `utils/endpoints.ts`.

**Search funnel (server-gated, mirrors the JS SDK).** While the latest `/suggest` response carries `meta.funnel_telemetry: true`, four more events go out: `search_started` (once per session, when the *user* first puts text in an empty field, by typing via `updateText(_:)` or by picking an option; `prefillText(_:)` never counts), `impression` (after each applied response: the actionable pills with up to 50 option texts each, plus `product_ids`, the product strip's card ids in order; one goes out for a strip with no pills too, and an identical repeat of both is not resent. When the response also carries `meta.visible_impression: true`, an `impression` goes out only while the dropdown is visible — `isDropdownOpen && !isLoading`: a response that lands while it is closed or loading sends none, opening it sends one for what it shows (re-checked on the next main-actor turn via `withObservationTracking`, so a response that opens it reports first with its own request id), and closing it lets the next showing count again), `submit` (from `submit()`, the single path for keyboard, Tier 1 button and headless submits: `query` plus the filled pills as `{key, value}`), and `product_click` (from `selectProduct(_:)`: `query`, `product_id`, the catalog's `origin_id` when the card came from a matched item that has one, and the card's 1-based `position` in `products`, `null` if it is not there). While the switch is on, every event also carries `request_id` (the `meta.request_id` of the request whose response is on screen) and `visitor_id` (from `Configuration.visitorId`, called only while the switch is on), and `option` events add the answered pill's `key`, the option's 1-based `position` in the server's list (`null` for a calendar day), and `chip_origin` (`tap` when the user picked the option — a dropdown or calendar pick, a re-edit pick, or a day picked for an identified date; `typed` when exact-match promotion made the chip — sync, response-time, re-edit, word-end or submit promotion). While it is off, or before any response says, none of that is sent and `option` / `pill` keep their pre-funnel payload. Under `maskCompletedText`, `impression` and `submit` send `raw_query` as `query`, `submit` omits pill values, and `option` omits `position` (JS sends these unmasked; telemetry masking is a recorded divergence, §11.5). JS's `keepalive` flag has no counterpart: a URLSession task is not torn down by the next screen the way a page navigation tears down a fetch.

### 5.4 State management

Single source of truth: `AIAutocompleteController`. The `@Observable` macro generates property-level tracking; UIKit views subscribe via `withObservationTracking` in a re-entrant loop; SwiftUI re-runs `body` automatically when any read property changes.

**Why no separate controlled/uncontrolled API.** React needs that distinction because `useState` lives inside a functional component — lifting state out (for persistence, parent control, global stores) requires a controlled pattern. Swift's `@Observable` controller is already long-lived, externally observable, and externally mutable, so the use cases that drive controlled mode in React (draft persistence, external "Clear" buttons, global store integration, deeplink pre-fill, form validation, testing) all work via `controller.updateText(_:)` plus standard observation — no separate binding API needed. The 5% gap is purely syntactic (`$controller.text` shorthand inside SwiftUI).

### 5.5 Error handling

Typed `AIAutocompleteError` enum with cases: `.network(URLError)`, `.http(status:, message:)`, `.decoding(DecodingError)`, `.unauthorized` (post-retry 401), `.tokenProvider(Error)`, `.cancelled`, `.invalidConfiguration(String)`. `controller.error` is set on the main actor and surfaced to `onError`. `.cancelled` is **not** propagated (matches React's AbortController behavior). The UI never blocks on error — dropdown stays usable with cached options.

**`error` lifecycle.** The fetch that owns `isLoading` owns `error` too: starting a fetch raises `isLoading` and clears `error` in the same step, so a stale failure never outlives the request that replaced it. Without that, a network blip followed by a successful retry would leave a consumer's error banner up permanently, since nothing on the success path writes `error`. It is otherwise cleared only by `dismissError()` (on demand — nothing auto-dismisses on a timer or on user input) and by `reset()`. Mirrors the React/vanilla SDK, which raises the flag as `store.set({ isLoading: true, error: null })`.

### 5.6 Cancellation

- Every fetch is a `Task` stored on `currentFetchTask`. Starting a new fetch cancels the previous one.
- Cancellation is **cooperative**: `URLSession`'s async API throws `URLError(.cancelled)` when the task is cancelled. The controller catches it, maps to `.cancelled`, and silently drops the result.
- **Race-condition prevention:** in addition to cancellation, each fetch carries a monotonic `requestVersion: UInt64`. The completion handler only applies results if `version == latestRequestVersion`. This belt-and-suspenders approach matches React's `versionRef.current` pattern and protects against the (rare) case where a cancelled task's continuation has already enqueued onto the main actor.

### 5.7 Threading / concurrency model

- **Default: Swift Concurrency.** The whole SDK is built around `async/await` and `Task`. Cancellation, debounce timers, and main-thread hops all become structured, statically-checked operations — eliminating an entire class of GCD-era bugs (forgotten `DispatchQueue.main.async`, leaked `DispatchWorkItem`s, manual cancel flags).
- **`@MainActor` everywhere it touches state or UI** — `AIAutocompleteController`, all views, `DebounceScheduler`, `ShimmerAnimator`.
- **Networking** runs off the main actor via implicit nonisolated execution inside `DefaultAutocompleteClient.suggest`. The continuation hops back to main when assigning state.
- **Actors** — only one: `TokenManager`. Justified because token refresh must serialize across concurrent fetches.
- **`Task`** — every fetch, every debounce. Store the handle, cancel on supersede.
- **`Task.detached`** — never. We don't need to escape inheritance.
- **`Sendable` discipline** — all public types are `Sendable`. Configuration closures (`onSubmit`, `onError`, `getAccessToken`) are `@Sendable` so they survive Swift 6 strict-concurrency checks.
- **No GCD anywhere.** The shimmer is a CSS-keyframe-equivalent on iOS: a `CAGradientLayer` mask animated by a `CABasicAnimation` (650ms `easeOut`, matching React's `magicx-aia-textShimmer` keyframe). Core Animation handles timing on its own render thread — no `CADisplayLink`, no `DispatchQueue`, no manual frame callbacks.

---

## 6. UIKit and SwiftUI support

### 6.1 Why UIKit-first with a SwiftUI wrapper

This is the decisive architectural call. The React SDK's UX relies on inline pills inside a single editable text field — typing flows around already-placed pills like bold inline elements. The only iOS primitive that supports this is `UITextView` with `NSTextAttachment`-based runs. SwiftUI's `TextField` and `TextEditor` do not support arbitrary inline attachments or per-character attributes, and `AttributedString` cannot be made interactive inside a `TextEditor`.

So: **the source of truth for the editable text input is a `UITextView` subclass**, wrapped in `UIViewRepresentable` for SwiftUI. This is the same pattern Stripe (`STPPaymentField`), Sentry, and Algolia use for their iOS SDKs.

The dropdown could in principle be pure SwiftUI, but keeping it UIKit too — `UICollectionView` with a compositional layout — gives us a single styling pipeline and avoids a confusing split where Tier 1 mixes UIKit text + SwiftUI dropdown. The SwiftUI wrapper is then trivially "embed the UIKit thing."

**Tradeoff acknowledged:** SwiftUI consumers lose access to native SwiftUI modifiers like `.font()`, `.foregroundStyle()`, `.keyboardType()`, etc. on the wrapped view. We expose these through `AIAutocompleteAppearance` and an `.aiAutocompleteAppearance(_:)` view modifier. This is documented as a known limitation — same compromise every UIKit-backed SwiftUI component makes.

### 6.2 Which UIKit text input — `UITextView`

| Candidate | Verdict |
|---|---|
| `UITextField` | Single-line, no per-character attribute control, no `NSTextAttachment` support in the input portion. Reject. |
| `UITextView` (TextKit 1) | Works, but TextKit 1 has known bugs with `NSTextAttachment` interaction. iOS 16+ deprecates new TextKit 1 features. Reject. |
| `UITextView` (TextKit 2) | **Pick.** First-class on iOS 16+. `NSTextLayoutManager` handles attachments cleanly. Pills become `NSTextAttachment` instances with custom views via `attachmentViewProvider`. |
| Custom `CALayer`-drawn input | Rebuilds keyboard input, IME, accessibility, and selection from scratch. Reject — months of work for no UX gain. |

We subclass `UITextView` as `PillTextView`. Initializer sets `textLayoutManager` (TextKit 2), disables smart-quotes/auto-correction by default (configurable), and installs the custom attachment view provider.

**Chip icons are drawn, never typed.** A completed param carries the icon of the option that answered it (`CompletedParamState.icon`, resolved as an SF Symbol), and the chip draws it inside its capsule ahead of the text — matching the React SDK's `.magicx-aia-segment-icon`. It is *not* an inline attachment: the whole offset model here rests on "text-view offset == `controller.text` offset" (`caretOffsetInText`), and a `U+FFFC` in the middle of the text would shift every offset after it. Instead `makeAttributedText` reserves the glyph's width as `.kern` whitespace ahead of the param — the same mechanism that already reserves the capsule's padding — and `updateCompletedPills` draws the glyph into that gap as a layer in the fill host behind the text. Kern moves glyphs, not character counts, so the caret, re-edit ranges and `extractPlainText` are untouched. A param that *opens* the text has no preceding character to hang the kern on, so it draws no icon. Toggled off with `showChipIcons`; the dropdown's option rows are toggled independently with `showOptionIcons`.

**A chip's "×" is a button over reserved room, never a character.** With `showChipRemove` on (off by default; the web SDK's option of the same name), every completed chip ends in a small, faint "×" that removes it in one tap, with the result Backspace at the chip's trailing edge gives: the chip's text and the space seam it leaves come out, any re-edit open on a chip closes first, and the caret parks where the chip began (`AIAutocompleteController.removeCompletedParam(_:)`, which a multi_select group chip answers by removing the whole group). Identified spans get none. For the same offset reason as the icon, the mark is not an inline attachment: `PillTextView.reservingChipRemoveRoom` adds its room (a 5pt gap plus the mark, about 0.36 of the font size) as `.kern` after the chip's last character, the capsule's last line fragment grows over that room, and one `ChipRemoveButton` per chip is laid over it on each capsule pass, drawing two strokes in the chip's text colour at 0.32 opacity. It is a `UIControl` rather than a layer so the tap never reaches the text view's own tap recognizers (caret placement, tap-to-re-edit; `handleTap` also refuses a point inside a button as a backstop) and never changes the first responder, so the keyboard stays as it was. Its tap target runs from 1pt past the chip's last glyph (a tap on that letter still re-edits the chip) to just past the capsule's trailing edge and is 44pt tall while the text is one line; once the text wraps it is held to the capsule's height plus 4pt so it cannot cover the line above or below. VoiceOver reaches it as a "Remove <value>" custom action on the text view. The buttons themselves are not accessibility elements, and the pass that lays them out returns at once while the option is off. Needs the `.highlight` emphasis, like the icon.

**An option row's icon keeps its column while the row loads.** `SuggestionGridView` freezes a loading plan from the options last rendered — one bar per option, each with the width of the word it stands in for. That plan also records the row's icon column (`SuggestionGridView.iconColumnWidth(for:showsIcon:)` — the SF Symbol's width plus `SuggestionCell.elementSpacing`), and the skeleton bar starts past it. The icon itself is not drawn while the row loads, but its room is held, so the bar and the text that succeeds it start at the same x: a row that is on screen when a request fires no longer loses its icon's width for the duration and get it back when the response lands, which read as the text sliding left and then right. The same `iconColumnWidth` call feeds the row-height measurement (`lineCount(for:font:columnWidth:showsIcon:)`), so the column the text wraps against and the column the bar holds open cannot drift apart. A cold load has no options to mirror and therefore no column to hold. Mirrors the React SDK, where the loading row's icon is `visibility: hidden` (not `display: none`) and keeps the content box's hanging indent.

### 6.3 SwiftUI wrapper strategy

`AIAutocomplete: View` wraps `AIAutocompleteView` in a `UIViewRepresentable`:

```swift
public struct AIAutocomplete: View {
  @State private var controller: AIAutocompleteController
  let appearance: AIAutocompleteAppearance

  public init(configuration: AIAutocompleteController.Configuration,
              appearance: AIAutocompleteAppearance = .default) {
    self._controller = State(initialValue: .init(configuration: configuration))
    self.appearance = appearance
  }

  public var body: some View {
    _AIAutocompleteRepresentable(controller: controller, appearance: appearance)
      .onAppear { controller.start() }
      .onDisappear { controller.stop() }
  }
}

private struct _AIAutocompleteRepresentable: UIViewRepresentable {
  let controller: AIAutocompleteController
  let appearance: AIAutocompleteAppearance

  func makeUIView(context: Context) -> AIAutocompleteView {
    AIAutocompleteView(controller: controller)
  }

  func updateUIView(_ uiView: AIAutocompleteView, context: Context) {
    uiView.appearance = appearance
  }
}
```

Sizing: `AIAutocompleteView` overrides `intrinsicContentSize` to report the layout manager's measured size; SwiftUI honors it via `sizeThatFits` proposal.

### 6.4 Lifecycle differences

| Event | UIKit | SwiftUI |
|---|---|---|
| Start fetching | `didMoveToWindow` (when added to a window) | `.onAppear` |
| Stop fetching | `willMove(toWindow: nil)` | `.onDisappear` |
| Re-init controller | manual (`view.controller = …`) | new `@State` instance on identity change |

The controller's `start()` is idempotent and re-fetches the initial empty request if `suggestions.isEmpty`. `stop()` cancels in-flight tasks but preserves state — re-entering view brings the suggestions back without a flicker.

### 6.5 Focus, selection, cursor, composition

- **Focus** — `becomeFirstResponder()` on `PillTextView`. SwiftUI exposes `@FocusState` via a `.focused($focus, equals: …)` modifier on the wrapper (forwards to the underlying text view).
- **Held open across a keyboard dismissal (mirrors the JS SDK's `HoldOpenController`)** — on iOS, putting the keyboard away is not the user leaving the search, so an open dropdown survives the blur. While the dropdown is open and the input focused, `DropdownHoldTracker` (owned by `AIAutocompleteDropdownView`) latches `controller.isDropdownHeld`, which keeps `isDropdownOpen` true through the blur that follows — whether a page tap, the keyboard's hide key, or `AIAutocompleteView.blur()` caused it. It watches the window with a non-cancelling, simultaneous tap recognizer while the dropdown is open: a tap outside the widget while the input is blurred releases the hold after 150 ms (unless the input was refocused meanwhile), and a scroll never counts as a tap. A press outside the widget on something the user acts on — a `UIControl`, an editable `UITextView`, or SwiftUI content whose accessibility element under the finger carries a button, link, search-field, adjustable or key trait (a SwiftUI `Button` has no `UIControl` behind it) — drops the hold at touch-down, so the dropdown closes with the blur as before; if the input is still focused 150 ms later (a button that doesn't take focus) the hold re-latches. The hold is dropped whenever the dropdown closes for any other reason, so it never re-opens one, and when the dropdown leaves its window. Mac Catalyst keeps plain close-on-blur (no on-screen keyboard). `closeDropdownOnBlur: false` is unaffected: it already keeps the dropdown open. Headless consumers can drive the same state with `setDropdownHeld(_:)`.
- **Selection / cursor** — `selectedTextRange` is the source of truth. The controller tracks `filterBase: Int` as a UTF-16 offset (matches NSString indexing that `UITextView` uses internally). After a pill insert, cursor is placed immediately after the attachment, with a trailing space for natural typing.
- **Composition / IME** — `UITextView`'s `markedTextRange` is non-nil during multi-stage IME (e.g. Pinyin, Japanese). The debounce scheduler **must not** fire while `markedTextRange != nil`, otherwise we'd send half-composed characters to the server. The text-change handler checks this and defers until composition completes.
- **Backspace at an identified chip** — `identifiedParams` render as chips indistinguishable from completed ones, so they delete like chips too: one Backspace at the chip's trailing edge removes the whole span (plus its seam space — §7.6). `PillTextView.deleteBackward()` calls `controller.removeIdentifiedParam(atCaret:)`, which returns `false` unless a chip really ends at the caret, so anything else falls through to the default delete. Unlike a completed chip there is **no** intermediate "selected" press: an identified chip carries no cached options and is deliberately not re-editable, so there's no state to select into. The caret never enters the chip in either case.
- **Backspace into a completed param** — enters the re-edit lifecycle (§7.6) rather than deleting a character. When the caret sits immediately after a bold completed param and the user backspaces, `PillTextView.deleteBackward()` reads the `.pillParamID` attribute stamped on that run and calls `controller.startEditingParam(_:)`. The param's "completed" (bold) status is dropped, its cached options drive the dropdown, and the user keeps typing to re-filter or re-promote — mirroring the React `selectionchange → startEditingParam` entry. (No separate `removeParamAtCaret` call; the re-edit state machine owns this transition.)

### 6.6 Dropdown grid rendering

`SuggestionGridView` (Tier 2) is backed by a `UICollectionViewDiffableDataSource`, not `reloadData()`. The dominant interactive path is *narrowing* — each keystroke runs client-side substring filtering over the same option list, so most updates delete a few rows while the survivors keep their cells. Diffing by identity means only the changed rows are re-rendered (and inserts/removals animate); a full-disjoint replacement (e.g. a fresh fetch for a new pill) costs about the same as `reloadData` at this row count, so there's no downside in the worst case.

- **Item identity is the full `SuggestionOption`** (plus an occurrence index so duplicate option text can't collapse into one identifier). Because identity carries the rendered content, a changed option is modeled as delete+insert and re-renders, while an unchanged option keeps its existing cell with no work. **Do not** weaken identity to text-only or a positional index — diffable diffs on identity, not content, so either reintroduces stale-cell bugs (a retained identifier whose data changed is never re-rendered).
- **Appearance changes** repaint in place via `snapshot.reconfigureItems(...)` (re-runs the cell provider on the existing cell, no re-dequeue) rather than rebuilding the data. The compositional layout object is rebuilt only when `appearance.columns` changes; color/font-only changes skip it.
- This is an iOS-idiom divergence from React's DOM list rendering, same intent (incremental updates), and is the reason the grid carries the diffable machinery instead of a one-line `reloadData`.

**Keyboard-aware height.** The grid clamps its height to the available space along its growth axis (`computeAvailableHeight()`), scrolling internally past that cap. The axis follows `configuration.optionsPosition`, and is always measured from the grid's *input-anchored* edge toward the free one — so clamping moves only the free edge and can't feed back into the measurement:

- **`.below`** (default) — from the grid's top down to the lower of the window's safe-area bottom and the keyboard top. Bounding by the window bottom (not the keyboard alone) keeps the dropdown bounded even before a keyboard frame is known.
- **`.above`** — from the grid's bottom up to the top safe-area inset. The keyboard never enters the math: the input sits between the dropdown and the keyboard, so the consumer is expected to keep the input's bottom keyboard-aware (pinned above the keyboard), and the dropdown floats above it and grows upward toward the top of the screen. (The SwiftUI demo's Appearance editor exposes a Below/Above toggle that pins the input to the bottom of the screen to demonstrate this.)

The bound is recomputed from the grid's *window position*, which shifts not only when the keyboard frame changes but when the input grows — a newly added pill or a long string wrapping to another line slides the dropdown along its axis. That shift is an **origin-only move**: the grid's bounds (and its frame within the dropdown, which it fills) don't change, so UIKit issues no `layoutSubviews`, and a host-positioned UIView gets no geometry callback at all. The clamp therefore has to be driven by whoever actually observes the move:

- **UIKit Tier 1** — `AIAutocompleteView.layoutSubviews` forwards `recomputeHeightForCurrentPosition()` to the dropdown after `super.layoutSubviews()` has repositioned it (same layout pass, no visible lag), and a content update arms a `setNeedsLayout()` so the re-clamp lands once the grown input has settled.
- **SwiftUI** — the dropdown is a separately-positioned `UIViewRepresentable` (overlay in Tier 1, sibling in Tier 2) with no UIKit ancestor to forward from, *and* SwiftUI positions it by moving its host, so the hosted view gets no geometry callback of its own on a move. The re-clamp is therefore driven from inside UIKit: `AIAutocompleteDropdownView` runs a `CADisplayLink` (`positionTracker`) while it's on screen that re-clamps against its current window position every frame. This catches every move regardless of cause and doesn't depend on a SwiftUI `GeometryReader` → `@State` → `updateUIView` round-trip, which coalesces and lags under rapid typing — the earlier approach that left the dropdown behind the keyboard ~30% of the time. The re-clamp is cheap (one coordinate conversion + guarded constraint write) and reads the top edge, never the height, so it can't feed back into its own trigger. `updateUIView` still lands one immediate clamp on appearance/state changes.


### 6.7 Motion

The UIKit views follow the house typing and chip motion spec (the same timings as the web SDKs):

- **Live-match cue.** While the user types, the option whose text starts with `controller.optionFilterQuery` (the text ``filteredOptions`` is matched against; empty with no active pill or before typing in re-edit) gets the `optionMatchBackgroundColor` fill and medium weight while the other rows dim to 42% opacity, so the row they are typing toward is visible before they tap it.
- **Chip form fade.** A chip committed by a single selection fades its background in over the spec's chip duration; chips that were already on screen, or several arriving at once (a fresh response), appear without the fade.
- **Height easing.** When the text view's content height changes (a wrap to another line, a chip added), the change is eased rather than snapped. The layout pass runs on the `AIAutocompleteView`'s superview, which owns its frame, so other pending layout in that superview eases with it. The new height is recorded before the animation starts, so a layout pass during the animation never re-enters it.
- **Option rows swap.** A new question's rows (or real rows replacing skeletons) leave and enter: the outgoing set fades out over 160ms lifting 4pt, and after 120ms the new rows rise 7pt from transparent over 340ms on cubic-bezier(.2,.8,.2,1), one row every 40ms from the input's side outward. Rows, not cells, are the unit, so a two-column layout reads as rows arriving. The row against the input starts first: the top row below the input, the bottom row above it (`SuggestionGridView.rowEnterDelay`, JS `optionEnterDelayMs`). The enter is a presentation-only layer animation, so the rows stay tappable throughout.
- **Placeholder typewriter.** The starting-state placeholder types itself into the empty input (`PlaceholderTypewriter`, JS `render/placeholderTypewriter.ts`): one character every 33ms, 70ms more after a space or hyphen, no caret. A different phrase fades the one on screen out over 120ms, leaves the field empty for 50ms, then types in from nothing. Display state only: `controller.placeholder` stays the full phrase, because Core's prefix suppression, filter-base promotion, pending span, exact-match promotion and selection prefix all read it; the typed prefix is the `.placeholderGhost` run, which `extractPlainText` strips. It runs only while the input is empty, so the user's first keystroke drops it at once, and with `animationsEnabled` off the phrase appears whole. The fade scales the `placeholderColor` token's own opacity.
- **Options open / close.** The card fades as one piece, as on the web: in over 320ms after a 40ms delay, out over 280ms, both on cubic-bezier(0.25, 0.1, 0.25, 1). There is no transform, so Auto Layout, the SwiftUI host and hit-testing always see the full card, and the card stays tappable during the fade. Armed on the open edge only, so a keystroke never restarts it; dropped on close, on leaving the window, and with `animationsEnabled` off.
- **Submit readiness.** The default submit button eases between its not-ready and ready colors when `controller.isReady` flips. This changes the default look: the built-in button now sits grey (`submitButtonIdleBackgroundColor` / `submitButtonIdleForegroundColor`) until the query is ready, including the empty initial state. Set the idle colors equal to the ready ones to keep the old always-dark button.

Coverage: `AIAutocompleteControllerDropdownTests` asserts `optionFilterQuery`; `SuggestionCellTests` and `SuggestionGridViewTests` assert the live-match states and prefix; `AIAutocompleteAppearanceTests` asserts the new token defaults. The visual timings themselves are checked by hand in the demo apps.

---

## 7. Autocomplete behavior

### 7.1 Debouncing

`DebounceScheduler` (`@MainActor`) holds two cancellable `Task` handles — a fast 100ms and slow 300ms timer. On each text change: if ≥ 2 chars gained since last fetch, cancel both and start fast; else if ≥ 1 char changed, cancel both and start slow. Each timer is a `Task` running `try? await Task.sleep(for:)` then invoking the fire closure. Either firing cancels the other. Exact React parity.

The slow tier also fires on **any change** of `raw_query` from what the server last saw, not only on a length delta: a same-length replacement (paste, select-all-and-type — `"merino"` → `"size m"`) must still reach the server. Identical text never refetches.

**Word end without a text change.** Under `commitOnWordEnd`, `endTypedWord()` (hardware-keyboard Tab, headless key handling, the start of `submit()`) can make a chip while the text stays the same. When it does, it arms the same debounce, through the same gates, as a keystroke would. This mirrors vanilla's fetch controller, which schedules a fetch on every `completedParams` change. Without it, a Tab that promotes the last cached pill would leave the dropdown empty until the next keystroke.

**Only typing opens a word.** Under `commitOnWordEnd`, text written through `updateText(_:)` — the input view's path, and the SwiftUI `textBinding` — can open a word; text the host sets with `prefillText(_:)` (a carried-over query, a deep link) never does, so a prefilled exact match becomes a chip at once. This mirrors the JS SDK's `fromUser` flag on `applyTextChange`. A consumer that drives `textBinding` for a prefill gets typing semantics and can call `endTypedWord()` to commit. With `commitOnWordEnd` off (the default) the two behave the same, and the sync promotion in §7.3 and the response-time promotion are both deferred while a word is open.

**Consumer tick.** Before the suppression conditions below, a debounce tick asks `OptionSourceController.tick` (JS `consumerTick`): when an `optionOverrides` entry owns the active pill (or the re-edited param) and hasn't already answered the phrase empty, the tick asks the consumer for the new phrase — under the same 2-character / any-change rule — and the server is not asked. `.owns` without a new ask leaves the slow timer to re-check. Only once the consumer misses does the server get the phrase (§4.3).

**Smart suppression.** Before either timer fires the actual network call, the controller checks three conditions; if any is true, the fetch is skipped:

1. **Filter-zone match exists.** The active suggestion's tappable options contain at least one option whose text contains the user's filter query (case-insensitive), AND no *exact* match exists in the filter zone. If an exact match exists, §7.3 promotion handles it instead — no need to suppress. **Lifted on the slow tick while `products` is non-empty** (JS `shouldRefreshProducts`): the product strip answers the query, so cards left from before the user started filtering would stand for an older query. The fast tick still waits, and an open multi_select question still waits on either tick.
2. **Placeholder prefix typed.** `Filtering.isTypingPlaceholderPrefix(text:completedParamCount:placeholderText:)` — i.e. `completedParamCount == 0 && !text.isEmpty && placeholder?.lowercased().hasPrefix(text.lowercased())`. At the start of input, if the user is typing a prefix of the server-provided placeholder ("Create a…"), don't fetch — they're typing along with the suggestion. The same predicate is the one exception to client-side filtering below, shared so the scheduler and the dropdown can't disagree about whether the user is filtering.
3. **`skipNextFetch` one-shot flag.** Armed by the selection paths, which are its only writers, while `fetchNow()` issues the selection's own undebounced request — it suppresses a *redundant second* request, not the round-trip itself. On those paths the arm is defensive rather than load-bearing: `fetchNow()` runs in the same synchronous stack and cancels the debounce itself. It is kept because it mirrors the JS core and keeps the flag meaningful if a suspension point is ever introduced there. `fetchNow()` consumes the flag, so it never survives the selection; `scheduleDebouncedFetch` also consumes it before either timer arms. See §2 fetch triggers for details.

In all cases, client-side state (cached options, pre-fetched next pill) keeps the dropdown responsive without round-tripping the server.

**Date, date-range and time params are exempt from condition 1** (§7.7; `FormatType.isPicker`). A suggestion answered with a calendar ignores its own options, so no filter-zone match can ever be on screen; letting one suppress the request would strand the user with options they cannot see and no round-trip. The exemption resolves the format from **the suggestion whose options the condition inspects** — the queued active pill — not from `activeFormatType`, which follows the param being re-edited. In re-edit those are different pills.

**Client-side filtering (`currentFilterQuery()` → `filteredOptions`).** What the user typed *is* the filter query — extracted from the region past the effective filter base — with one exception: while `isTypingPlaceholderPrefix` holds and the filter base is still 0, the query is empty and the full option list stays on screen. There is deliberately **no** "has a response landed yet" gate: the query only ever reaches the active suggestion's options, so before any response there is nothing to filter either way. A gate keyed on the last fetched `raw_query` would never open from an empty input, because the mount fetch's raw query is empty — filtering would stay inert for the whole first pill. The same reasoning applies to the response-time half of §7.3, whose query is likewise ungated.

### 7.2 Request cancellation

Each fetch is a `Task` held on `currentFetchTask` and tagged with a monotonic `requestVersion: UInt64`. Starting a new fetch cancels the previous one. The fetch closure awaits `client.suggest(...)`, then race-guards by checking `myVersion == self.requestVersion` before applying results. `URLError(.cancelled)` and `CancellationError` are caught and swallowed; other errors are mapped to `AIAutocompleteError` and assigned to `controller.error` on the main actor. See §5.6 for why cancellation + version guard are belt-and-suspenders.

With `Configuration.productId` set, an empty request first awaits the credential-free starting-state read (§5.3.2) inside the same task and under the same version tag. A read that fails or returns nothing usable falls through to `client.suggest(...)` in that task; if the task was cancelled while the read was in flight, it stops there as `.cancelled` instead of falling through, so a superseded mount never reaches `/suggest`. Either way the response is applied by the same race-guarded path as any `/suggest` response.

### 7.3 Exact-match promotion

When the user's typed filter text exactly matches a tappable option (case-insensitive), the SDK auto-promotes it to a completed pill without requiring a tap. Fires in two places:

- **Synchronously on `updateText`** — after every text change, the controller checks the filter zone against the active suggestion's tappable options. If an exact match exists, promote immediately via the same path as `selectOption`.
- **On fetch response** — when a response arrives, re-check whether the user has typed an exact match against the fresh options since the request was sent. If so, synthesize a `CompletedParamState`, append it, and discard the matched suggestion before applying the rest.
- **On submit (completion suggestions)** — `submit()` first runs `prepareSubmit()` (`AIAutocompleteController+SubmitPromotion.swift`): when the whole open phrase (text after the last completed param, trimmed, case-insensitive) equals exactly one tappable option of the traditional autocomplete suggestion, it becomes a completed param named after that option's parameter, keeping the typed casing. Equal candidates answering different parameters promote nothing. Skipped during a re-edit or an identified-date edit. Typing alone still never promotes a completion. Mirrors the JS SDK's `prepareSubmit()`.

Implemented via `Filtering.findTypedExactMatch` (which wraps `Filtering.findExactMatch`). The §7.1 suppression check uses the same exact-match decision.

**Phrase exact match (`meta.phrase_exact_match`).** When the latest applied response carries `meta.phrase_exact_match: true`, the exact-match decision (sync promotion, response-time promotion, and the §7.1 "no exact match" condition) also compares the phrase from the start of the word that response cut to the end of the text. For example, "Pantalones de mujer" typed past a response for "Pantalones" matches the option "Pantalones de mujer" even though the filter query is only "de mujer". This compare applies only when the user typed more after the cut word, and it never changes which options the dropdown filters to. When the flag is absent, behavior is unchanged. Re-edit promotion is unaffected. Mirrors the JS SDK.

**Date, date-range and time params are exempt from both call sites** (§7.7; `FormatType.isPicker`): their options are on the wire but never rendered, so promoting one because the typed text happens to equal it would answer the pill with something the user never saw. As in §7.1, both sites resolve the format from the candidate suggestion they are about to match against, never from `activeFormatType`. The re-edit promotion (route 4 of §7.6) is deliberately **not** gated, matching the JS SDK — see §7.7.

**How a picked option joins the typed text.** When an option is tapped, `selectOption` appends it to the text before `filterBase` (the fragment typed after the last response is the filter query and is always replaced). `Suggestion.completesWord` (wire `completes_word`, optional) decides what happens to that prefix first, and only the text after the last completed param is ever cut:

- `true` — the option completes the word the server saw being typed, so it replaces the prefix's last typed word (`lastTypedWordCut(of:)`); with no typed word there, the prefix is cut after its last space.
- `false` — the option follows the typed text and is appended as is, with no overlap cut.
- absent — typed text the option already starts with is dropped (`Filtering.findPrefixOverlap`), looking only at the text after the last completed param (`selectionOverlap(prefix:optionText:)`): an earlier answer is not the start of this one, so a size "m" chip is never consumed as the first letter of "mesh".

A traditional autocomplete option takes its own path (`completionPrefix(for:)`) regardless of the flag. Mirrors the `completes_word` branches of the JS SDK's `computeSelectionPatch` (`selection/SelectionFlow.ts`).

### 7.4 Caching, retry, timeout

Options per suggestion are cached client-side for re-edit; there's no HTTP response cache because server state is request-tied. No network retries except the single 401 refresh in access-token mode (matches React). Per-request timeout is 15s via `URLRequest.timeoutInterval`, configurable on `Configuration`. No backoff (no retries to back off from).

### 7.5 Empty / partial / invalid / rapidly changing input

- **Empty** — initial mount fetch with `raw_query: ""`. If the user clears the field, treat as a fresh empty request after debounce.
- **Partial** (mid-IME, mid-word) — IME guard described in §6.5. Mid-word: dual-tier debounce handles it; the slow 300ms path catches single-character edits.
- **Invalid** (text doesn't parse to known params) — `reconcileParams` walks `completedParams` in declaration order with a position cursor `pos = 0`, searching for each param's text starting at `pos`. If a param's text isn't found at or after `pos`, it's marked invalid; if found, `pos` advances past its match. Order matters — a param appearing earlier in the text than its position in the array is invalid even if its substring exists. Invalid params have their suggestion restored with cached options so the user can resume typing or pick from the dropdown.
- **Locating a param's text** — every walk that finds a completed or identified param in the text (`Segments`, `QueryBuilder`, and through them the `{{TYPE_N}}` tokens in `raw_query` and the re-edit anchor) goes through `ParamTextLocator.range(of:in:from:)`: the first **whole-word** occurrence at or after the cursor wins, so a size "m" lands on the standalone "m" rather than inside "Women's"; when no whole-word occurrence exists (no word breaks, as in CJK text) it falls back to the first occurrence of any kind. Mirrors the JS SDK's `indexOfParamText`.
- **Rapidly changing** — combination of debounce + cancellation + version guard. Worst case: many fetches start, all but the last get cancelled; if any complete before cancellation, the version check drops their results.

### 7.6 Re-edit lifecycle

When the user taps a completed pill (or otherwise enters re-edit), the controller tracks an editing range over the pill's span in the text and exposes enough state for Tier 2 consumers to render the UI themselves.

**State** (`editingParam`, `editingAnchor`, `editingTail`, `caretOffset`):

- `editingParam` is the `CompletedParamState` currently being re-edited (or `nil`).
- `editingAnchor` and `editingTail` bound the editable text range as UTF-16 offsets.
- `caretOffset` is the caret position within that range.

**Transitions:**

1. **Enter** — `startEditingParam(paramID:)`. The pill un-bolds, anchor/tail are set to the pill's text span, caret lands at the end. The pill's cached `options` become the active dropdown suggestion (synthesized from `suggestionParameter` + `suggestionPlaceholder` + cached options).
2. **Type inside the range** — consumer calls `replaceEditingRange(with:)` with new text. Returns `false` if the replacement is rejected (e.g. caret outside range).
3. **In-edit option select** — `selectOption(_:in:)` while `editingParam != nil` creates a new `CompletedParamState` inheriting the editing param's cached suggestion metadata (icon, tag, `metadata`), not a fresh blank. Then exits edit mode.
4. **Promotion-back-to-bold** — if the user types text that exactly matches a tappable option (case-insensitive) inside the editing range, auto-promote via the same mechanism as §7.3. Exits edit mode.
5. **Explicit exit** — `exitEditMode()`. Caret is left wherever it is; editing state is cleared.
6. **Delete the whole chip** — `removeEditingParam()` (Backspace while the chip is selected), or equivalently `replaceEditingRange(with: "")`. A chip is atomic, so **the separating space goes with it**: `"Send <chip> later"` becomes `"Send later"`, never `"Send  later"`, and a leading chip's trailing space goes too. Both routes share `ChipSpan.remove(from:start:end:)` so they can't disagree. This is more than cosmetic — a stranded `" "` is non-empty text, so it would keep the server placeholder suppressed and send the next request as `raw_query: " "` instead of taking the empty-input restart in `attemptFetch`. `filterBase` is **rebased** (`ChipSpan.rebase`), not merely clamped: an offset that pointed past the chip moved left by the number of units removed, and clamping alone would leave it aimed at the wrong word until the next response reset it.

**Caret coordination:**

UIKit's `PillTextView` calls `handleCaretAfterInput(offset:)` from its delegate after the system applies an input event, and `handleCaretMove(offset:)` from `textViewDidChangeSelection`. Both clamp to the editing range when active. SwiftUI's wrapper forwards these the same way.

### 7.7 Date and date-range parameters

`Suggestion.type` declares `{kind, date_format, separator, unit}`. `kind: "date"` opens a single-date calendar; `kind: "date_range"` opens a range calendar. Unknown kinds remain decodable and use the options list. **The descriptor is the only signal**: a parameter without one is an option list, however date-like its name or options look — the SDK never guesses (guessing from options once turned a "Ring size" offering `4.75`, `7.25`, `8.5` into a calendar). Re-edit reads the completed param's cached `type`.

An identified span (`input` item with `source: "identified"`) carries its own optional `type`, stored on `IdentifiedParamState.type`. Tapping it opens the calendar only when that type's kind is `date`; the span's text only places the calendar (the month it opens on), never decides whether it opens. A `date_range` span stays inert — identified spans have only a single-date picker here. Committing a span records `type: {kind: "date"}` on the new completed param so re-edit re-opens the calendar.

The UIKit dropdown uses an inline `UIDatePicker`. Single dates commit on selection. Ranges expose **Use start date** and **Use end date** buttons: the first confirmation stores an endpoint locally, and the second commits one answer with chronologically ordered endpoints. These buttons allow a same-day range. The first confirmation sends neither a suggest request nor option telemetry. Leaving re-edit, resetting, stopping, or switching pills cancels the pending endpoint.

Headless calendar options carry `parameter` and ISO metadata. `selectOption` formats the selected date using `date_format`, or collects two endpoints for a range. The range separator is used exactly as supplied, spaces included. Supported formats match the server: `YYYY-MM-DD`, `YYYY-MM`, `YYYY`, `DD/MM/YYYY`, `MM/DD/YYYY`, `DD-MM-YYYY`, and `MM-DD-YYYY`. `YYYY` and `YYYY-MM` deliberately commit year/month precision, matching parameter settings even when several calendar days map to the same value. Calendars use local Gregorian date components; a date is never shifted through UTC. Without a declared format a date commits the way a person would write it, in fixed English (JS `formatDate`): today through six days out as its bare weekday ("Tuesday" — the window stops before day seven so every weekday names exactly one date), further out this year as "March 23", another year as "March 23 2027". Each end of a range is written absolute (`DateGrid.absoluteText`, JS `formatAbsoluteDate`): a weekday names a different date every week, which one answer can carry and a span cannot. Reading back (`DateGrid.date(fromDisplayText:)`, JS `parseDate`) accepts all three shapes and is deliberately relative: a weekday is its one date in the next seven days counted from now, so once the picked Tuesday has passed a re-edit opens on the Tuesday the sentence names now; a year-less date is this year. Not ported: JS's one-day range collapse ("September 11" rather than "September 11 - September 11"), which arrived with the JS range calendar and needs the range read back from metadata as JS does.

`Suggestion.leadIn` (wire `lead_in`, optional) is the joining phrase a calendar answer reads after — "from", "until". When a date or date-range picker answers its suggestion, `selectOption` types it as plain text before the picked date (`hotel in Tokyo` → `hotel in Tokyo from 17/11/2028`); the completed param's text and value stay the date alone, and its slice offset accounts for the inserted words. It is skipped when the typed text already ends with the lead-in or the date text starts with it (word-wise, case-insensitive), and its inner whitespace collapses to single spaces. A multi_select answer types it too, before its joined values (`in Red and Blue`); other option-list suggestions never do, and re-edit keeps whatever lead-in already precedes the date — both matching JS `leadInToType`.

`CompletedParamState.type` preserves the entire descriptor through selection, query rebuilding, overrides, and re-edit. Reopening a range parses both endpoints using the declared format and separator. `selectedDateISO`, `selectedDateRangeEndISO`, and `dateRangeStartISO` expose the completed or pending selection to custom views.

Suppression and fresh exact-match promotion resolve the format from the candidate suggestion, independently of the calendar currently being re-edited. Both calendar kinds are exempt from acting on catalog options hidden by the picker.

The range prompts and confirmation titles come from `AIAutocompleteAppearance.dateRangeStartPrompt`, `dateRangeEndPrompt`, `dateRangeStartButtonTitle`, and `dateRangeEndButtonTitle`. Defaults are English; consumers supply localized strings from their app. Changing appearance refreshes the labels for the current endpoint.


**Withheld while a request is in flight.** `AIAutocompleteDropdownView` shows the calendar (and the time wheel, §7.8) only when its view is non-nil **and** `controller.inlineLoading` is false; while loading, the option grid takes the body back and draws its skeleton bars. The case that needs it: the server suggests a plain param followed by a date, so answering the first fires the undebounced request of §2 and the date pill becomes active before the response lands. The pill bar is already showing skeletons for that window — a live calendar over them would take a date answered against suggestions the response is about to replace, and a month of day cells has no skeleton form worth drawing. The cells are never handed to the grid either (it is passed an empty list whenever a date pill is active), so they can't render as skeleton rows. Keyboard forwarding follows the flag: with the calendar withheld, `moveHighlight` / `selectHighlighted` route to the grid, which already no-ops while it shows skeletons. Ported from the JS SDK's `showsDateGrid = isDate && !isLoading`, which its vanilla, React and Angular renderers each carry.

**Known divergence.** The re-edit exact-match promotion (route 4 of §7.6) is **not** gated on format, on either SDK — JS gates only the fresh-input promotion. Re-editing a completed date param and typing text matching a cached option still promotes it. Kept at parity deliberately rather than fixed unilaterally in the port.

### 7.8 Time parameters

`kind: "time"` (`FormatType.time`) answers with a time wheel — hour, minutes in steps of 5, AM/PM — instead of the suggestion's options. Only the declared kind triggers it: a list of `6 PM / 7 PM / 8 PM` without the type stays a list. `FormatType.isPicker` (true for date, date range and time) is the question every option gate asks (filtering, exact-match promotion, the request gates, option telemetry); `isCalendar` stays date-only for month paging and range logic.

The core owns the value. `controller.timeView` is `{minutes, isTouched}`: the wheel opens on the answer being re-edited, else the middle of the server's suggested times, else the next whole hour, and is untouched until moved. `setTime(minutes:)` / `stepTime(by:)` move it (snapped to 5 minutes) and commit nothing; `resetTime()` puts a moved wheel back; `commitTime()` answers through `selectOption`, so re-edit, telemetry and the follow-up request are the ordinary ones. The committed text is English (`7:30 PM`, like dates) with `metadata["aiaTime"] = "19:30"`. A turn is keyed per pill like the datepicker's paged month (`dateViewKey`) and dropped when the key changes or on commit. `filteredOptions` is empty for a time pill and the wheel alone holds the dropdown open.

### 7.9 multi_select questions

`kind: "multi_select"` (`Suggestion.isMultiSelect`) is answered with several options at once. Ported from the JS SDK's `toggleMultiSelectOption` / `commitMultiSelect` (`AIAutocompleteController+MultiSelect.swift`).

- **Toggle.** While such a question is open (`multiSelectView != nil`), `selectOption` routes a row to `toggleMultiSelectOption`, which only edits a draft tagged with `dateViewKey`. Nothing is committed and nothing is sent. Typing filters the rows and keeps the picks. The draft is dropped once the question changes (`dropStaleDrafts`, the same observers as the time wheel's draft).
- **Answer from a row.** `answerMultiSelect(with:)` ticks the option if it is not already picked, then calls `commitMultiSelect()`, so the row and every earlier pick go out in the same single undebounced request as Done. It is a no-op for a non-tappable option or when no multi_select question is open. UIKit calls it for a tap outside the checkbox (below); it matches the JS SDK's `selectOption(option, { commit: true })`.
- **Done.** `commitMultiSelect()` joins the picks in pick order with the word for "and" in `controller.language` (`MultiSelectJoin`, the web's `uiStrings.and`; English when `nil`, never the device language) and sends that text through the ordinary `selectOption` path. That gives the same prefix, capitalization, animation and one undebounced request. The selection then splits the joined text into one `CompletedParamState` per value, all sharing one `group`, so the wire carries one `completed_params` entry per value and `raw_query` reads `{{COLORS_1}}, {{COLORS_2}} and {{COLORS_3}}`. Telemetry sends one `option` event per value. Done with no picks is `skipActivePill()`.
- **Typing.** While the phrase matches at least one option, both debounce ticks wait and exact-match promotion is off (an exact match narrows the list; it does not answer). A phrase that matches nothing closes the question and stays in the input: the picks commit ahead of it, or with none the question is skipped.
- **The chip.** `Segments.derive` folds a group into one `.completed` segment spanning the joined text. A group never opens for re-edit (`startEditingParam` refuses it). Backspace at its trailing edge removes it whole (`removeGroupedParam(atCaret:)`), and so does `removeLastParam()`. Editing away any one value drops the whole group in `Segments.reconcile`.
- **UIKit.** `SuggestionCell.setChecked(_:)` leads each row with an 18pt checkbox. It has a 1pt border and a 6pt radius; when picked it gets a solid `confirmBackgroundColor` fill and border with a `confirmTextColor` check (the web's `--aia-confirm-*` tokens: near-black grey with white on light, soft grey with black on dark). A tap deselects the row so the checkbox, not the selected face, carries the state. Where the tap lands decides what it does: `SuggestionCell` records the touch-down x, and `isCheckboxTap` treats the band from the row's leading edge to 10pt past the checkbox (at least 44pt wide, mirrored in RTL) as the checkbox. A tap there toggles (`onSelectOption`); a tap anywhere else answers (`onCommitOption` → `answerMultiSelect(with:)`). With VoiceOver or Switch Control running, or when no touch is on record (a programmatic or keyboard selection, an offscreen cell), the row toggles. The list shows at most three rows (`SuggestionGridView.multiSelectMaxVisibleRows`, via `rowCap`, both in `SuggestionGridView+MultiSelect.swift`) and scrolls past that, whatever `maxVisibleOptionRows` says, so Done stays in view. `MultiSelectDoneView` is a 44pt button with 12pt corners, as wide as the options (`SuggestionGridView.widestOptionExtent`: the widest row's text, checkbox, icon and count from the grid's leading edge, applied in the dropdown's `layoutSubviews`), at least 120pt (`Metrics.minWidth`) and at most the row, with 15pt semibold text in the same `done*` colors as the time picker's Done (`doneBackgroundColor` / `doneTextColor`, `donePressedBackgroundColor` while pressed: soft blue-gray with navy on light, the confirm grey with black on dark; the checkbox stays on `confirm*`). It sits under the options at the card's far edge, and the grid reserves its height. The brand footer is hidden while it, or the time wheel with its own Done, shows (the web hides `[data-aia-footer]` the same way). It is hidden over loading skeletons and disabled during the selection animation. Return commits (`commitMultiSelect()`) instead of submitting. `selectHighlighted()` picks the highlighted row first when nothing is picked, then commits. Backspace at a group chip's trailing edge calls `removeGroupedParam(atCaret:)`. The web's Space-toggles-the-highlight shortcut has no software-keyboard counterpart and is not ported.

### 7.10 Location parameters

`kind: "location"` with **no options** (`FormatType.location`) answers with a search field over the server's location search instead of a list. A location parameter that comes with options stays `.options`, and so does one the consumer covers with an `optionOverrides` entry (`honoringLocationOverride`). `isPicker` is true for it, so every option gate skips it like the calendar and the time wheel. Ported from the JS SDK's `location/location.ts` and `AIAutocomplete.setLocationQuery` / `moveLocationHighlight` / `commitLocation`, in `AIAutocompleteController+Location.swift`.

- **Route.** `POST {query, session_token, language}` to `apiConfig.locationEndpoint`, else the suggest endpoint's sibling `…/locations/autocomplete` (none for a path that doesn't end in `/suggest`). Same headers and auth as `/suggest`, including the one forced refresh on a 401. The answer is `{places: [{id, name, secondary?}]}`, and entries without an id or name are dropped. Nothing from `/suggest` gates it. A **404** turns the search off for the rest of the controller, and the field then takes typed text only. Any other failure fails that search only. `Configuration.locationSearch = false` keeps the field but sends nothing.
- **State.** `controller.locationView` is `{query, places, status, highlighted}`, with status `idle` / `loading` / `done` / `error` / `unavailable`. It is keyed per pill with `dateViewKey`, and in re-edit it opens on the answer being replaced. `setLocationQuery(_:)` searches a phrase of 2+ characters (trimmed) after a 250 ms pause. Each phrase cancels the one before it, and only the phrase still in the field may land. While the next search loads, the last places stay listed with nothing highlighted. A landed list highlights its first place. One session token covers every search for a pill, then the pick.
- **Mirror.** While the field is on screen (open panel, no field focus), the input's live phrase (`livePhrase`: the text after the last completed param, or a re-edit's own phrase) goes into it, cut to the place name by `LocationSearch.query(fromTyped:)`: the last word, two around a place-name start or end word, three when both frame it. It runs on each text change and when the field comes on screen, keyed on `dateViewKey` + text so a reopen keeps a search typed in the field. A cut under 2 characters leaves the field alone. JS `subscribeLocationMirror` / `mirrorTypedIntoLocationSearch`.
- **Commit.** `commitLocation(at:)` answers with the tapped row, else the highlighted place, else the trimmed typed text, through `selectOption`, so the lead-in, re-edit, telemetry and the follow-up request are the ordinary ones. A place reads `Seattle, WA` (name + first part of `secondary`) and carries `metadata["aiaPlace"] = {"id": …}`; typed text carries none. The search is dropped on an actual commit.
- **Focus.** The field lives in the dropdown, so `setLocationFieldFocused(_:)` (called *before* the input resigns) makes it count as focus: `isDropdownOpen`'s focus gate and `onFocus` / `onBlur` use `isFocused || isLocationFieldFocused`, so moving between the two fires nothing. The core lets go of that focus when the field's pill leaves (`dropStaleDrafts`). `filteredOptions` is empty for a location pill, and the field alone holds the dropdown open.
- **UIKit.** `LocationFieldView` replaces the option grid while `locationView != nil` and no request is in flight, like the calendar and the wheel. It draws a search field (magnifier, 8×10pt padding, `locationFieldCornerRadius` 10, a 6% fill) above place rows (pin, name in `locationFont`, 13pt secondary line, 8% highlight). While a search with nothing listed loads, three skeleton bars show; otherwise a note says Return uses the typed text (plus "No places found" after a search that found nothing). Rows are reused in place, so a render never replaces a pressed row. The field takes first responder whenever the widget has focus, unless the user left it for the input (Escape, Backspace in an empty field, a tap on the input). It claims focus in `textFieldShouldBeginEditing` before the input resigns, and hands focus back to `AIAutocompleteDropdownView.locationFocusReturnTarget` (Tier 1: its own input) on an answer. `PillTextView` keeps a re-edit alive across that hand-off, and `DropdownHoldTracker` counts the field as focus. Hardware ↑/↓ walk the places and Return answers, in the field or forwarded through `moveHighlight` / `selectHighlighted`.

---

## 8. Package and build setup

### 8.1 SwiftPM layout

One `Package.swift`, the same for development and for consumers: standard `.target`-based source targets with a `.testTarget` for each module. Consumers resolve it at a version tag and build from source (§8.5). See §5.1 for the file tree.

### 8.2 Minimum versions

- **iOS 17.** Required for `@Observable` and TextKit 2 stability fixes.
- **Swift 5.10** for typed-throws-ready code and complete Sendable checking. Will move to **Swift 6** as soon as a stable release is widely available.
- **No library evolution, no unsafe flags.** Consumers build from source, so the modules need no binary-stable interface, and SwiftPM refuses `unsafeFlags` in a package resolved as a versioned dependency. (Library evolution was on while releases shipped as prebuilt XCFrameworks, up to 2.1.1.)

### 8.3 Dependency policy

**Zero dependencies, runtime and test-time.** Pulling in Alamofire, Swift Collections, etc. forces consumers to resolve them and adds binary size. The state machine and HTTP needs fit comfortably in Foundation. Test coverage is XCTest unit tests + XCTest UI tests against the demo apps, so `Package.swift` stays dependency-free in every configuration.

### 8.4 Package and binary size

- **Size goal:** each module's compiled code ≤ 250 KB for an arm64 device build. Consumers build from source, so the linker strips what they don't use; the budget keeps the whole SDK small for apps that use all of it.
- **What constrains size:**
  - No images / nibs / xibs.
  - `@inlinable` only where genuinely hot.
- **Size enforcement in CI:** the PR `size` job prints a budget-aware banner from the cross-compiled objects and emits a non-blocking workflow warning when a module is over. Reach for `bloaty` locally only when investigating a specific regression.
- **No bundled resources.** All colors, fonts, and spacing live in `AIAutocompleteAppearance` and default to fixed RGB values matching the React SDK's light-mode palette (§11.6). User-facing strings come from the server (suggestion / pill / option text), system-provided labels (VoiceOver gestures, etc.), or appearance tokens (date-range prompts and confirmation titles; consumers supply localized text).

### 8.5 Distribution & release

**Source via SwiftPM.** Consumers add `https://github.com/magicx-ai/ai-autocomplete-ios.git` in Xcode (or in their `Package.swift`) and SwiftPM builds the three libraries from source at the version tag they resolve. The same repository holds the source, the tags and the GitHub Releases. Versions up to 2.1.1 shipped as prebuilt static XCFrameworks (`.binaryTarget`s pointing at Release assets); from the first source release on, the tag's own `Package.swift` is the consumer manifest, so an app pinned "Up to Next Major" moves to source builds with nothing to change.

**Channel.** SwiftPM only. No CocoaPods or Carthage — both are end-of-life trajectories.

Access to the *service* is gated by API credentials (`apiConfig`), not by package access.

**Versioning.** Strict semantic versioning. Pre-release tags follow `X.Y.Z-rc.1`; semver ranges skip them, so only apps that ask for the exact version get one.

**Release process.**

1. Run the release workflow (**Actions → Release → Run workflow**) with the semver version and a "What changed" summary (markdown; a typed `\n` becomes a new line). `.github/workflows/release.yml` runs three stages:
   - **test** — the Core unit tests (Mac Catalyst, same invocation as CI). Nothing is written until they pass.
   - **prepare** — validates the version (semver shape, tag not already taken), then prepares one `github-actions[bot]` commit — `[NOTICKET] Release X.Y.Z` — that records the summary as `CHANGELOG.md`'s `## [X.Y.Z] - <date>` section and bumps `AIAutocompleteController.sdkVersion` (consumed by `meta.client_version`). `main` takes changes only through a pull request, so when `main` lacks the bump the commit goes to branch `release/X.Y.Z`, its PR is opened, and the run stops. Once the PR lands, the same version is run again: `main` now carries the bump, nothing is committed, and annotated tag `X.Y.Z` is pushed on `main`'s head (bare semver, no `v` prefix).
   - **release** — builds a DocC archive per module via `xcodebuild docbuild` and creates the GitHub Release `vX.Y.Z` for the tag, with the CHANGELOG section as its body and the DocC archives attached (`-` versions as pre-releases).
2. The tag is resolvable by SwiftPM the moment **prepare** pushes it; consumers update by bumping their version constraint.
3. If **release** fails after the tag is pushed, re-run that job alone.

**Symbolication.** The SDK compiles into the consumer's app, so crash reports symbolicate through the app's own dSYM like the rest of its code.

**Documentation.** DocC archive per module built at release time and attached to the GitHub Release. Public API only.

---

## 9. Public API usage examples

### 9.1 UIKit — Tier 1 drop-in

```swift
import AIAutocompleteUIKit

final class HomeViewController: UIViewController {
  let autocomplete = AIAutocompleteView(configuration: .init(
    apiConfig: .apiKey(.init(apiKey: APIKeys.magicx)),
    onSubmit: { result in
      print("Final query: \(result.query)")
    }
  ))

  override func viewDidLoad() {
    super.viewDidLoad()
    autocomplete.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(autocomplete)
    NSLayoutConstraint.activate([
      autocomplete.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
      autocomplete.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      autocomplete.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
    ])
  }
}
```

### 9.2 SwiftUI — Tier 1 drop-in

```swift
import AIAutocompleteSwiftUI

struct ContentView: View {
  var body: some View {
    AIAutocomplete(configuration: .init(
      apiConfig: .apiKey(.init(apiKey: APIKeys.magicx)),
      onSubmit: { result in print(result.query) }
    ))
    .aiAutocompleteAppearance(.brand)
    .padding()
  }
}
```

Tier 2 headless (UIKit + SwiftUI), access-token auth, and option overrides examples live in the SDK README rather than this brief.

---

## 10. Test workspace

`Examples.xcworkspace` bundles the SwiftPM package, the two demo apps, and all test targets so contributors can edit the SDK and run demos against the in-tree source.

| Target | What it covers |
|---|---|
| `Examples/UIKitDemo` | UIKit Tier 1 (`AIAutocompleteView`), navigation push, theming. Hardcoded API key from `xcconfig`. |
| `Examples/SwiftUIDemo` | SwiftUI Tier 1 (`AIAutocomplete`), SwiftUI Tier 2 with custom input, access-token auth flow, dark mode, Dynamic Type. |
| `AIAutocompleteCoreTests` | Pure unit tests — `QueryBuilder`, `Filtering`, `Segments`, `OptionOverridesEngine`, `DebounceScheduler` (with `ContinuousClock`), `TokenManager` race conditions. Also full state-machine tests on `AIAutocompleteController` using a `MockAutocompleteClient`. |
| `AIAutocompleteUIKitTests` | `PillTextView` attachment placement, deleteBackward boundary, IME guard. XCTest UI tests against `UIKitDemo` cover dropdown rendering on the golden path. |
| `AIAutocompleteSwiftUITests` | Wrapper sizing, `@FocusState` propagation, appearance modifier. XCTest UI tests against `SwiftUIDemo`. |

**Fixtures:** `Tests/<Module>Tests/Fixtures/*.json` — captured server responses for empty / task-selected / goal-selected / fully-filled states, loaded via `Bundle.module`. `MockAutocompleteClient` returns these by request shape. Same fixtures power preview-mode `AIAutocomplete(mockSuggestions:)` initializer.

---

## 11. Non-functional requirements

### 11.1 Platform and dependencies

- **Minimum target: iOS 17.** Required for `@Observable` macro, TextKit 2 stability, and `ScrollView` keyboard-avoidance.
- **Zero third-party runtime dependencies.** `URLSession`, `Foundation`, `UIKit`, `SwiftUI` only. Avoids SwiftPM resolution churn for consumers.
- **Binary size target:** ≤ 250 KB per slice, stripped, no debug symbols.
- **Resource-free.** All UI rendered from code — no images, no nib/xib, no bundled string resources. The server localizes suggestion, pill, and option text based on `meta.language`. `controller.language` also picks the words the SDK draws itself — the skip button and its VoiceOver label, the default submit button's VoiceOver label, the "Smart Suggestion" header, the time wheel and multi_select Done, the time wheel's label, and the "and" joining multi_select picks — from a code-defined table of the web SDK's 18 languages (`UIStrings`, JS `uiStringsFor(opts.language)`). With no language set they are English; the device language never switches them. Date-range prompts and confirmation titles are supplied through appearance tokens, with English defaults; consumers localize them in their app.
- **Thread safety:** controller and views are `@MainActor`. Network/IO uses Swift Concurrency tasks dispatched off the main actor.
- **Preview-safe:** SwiftUI views must render in Xcode Previews without firing network requests — use the `mockSuggestions:` initializer.

### 11.2 Performance

- **Cold start to first suggestion render:** target ≤ 300ms on iPhone 14, with median network latency. Initial fetch fires from `start()`, dropdown renders skeleton until response.
- **Typing → filtered options:** ≤ 16ms (single frame). Filtering is pure substring matching on already-cached options.
- **Pill insertion animation:** 650ms text shimmer sweep via `CAGradientLayer` + `CABasicAnimation` — matches React's `magicx-aia-textShimmer` CSS keyframe.
- **Memory:** controller holds ≤ ~50 options × ~5 suggestion buckets ≈ < 100 KB even with maximally-rich responses.

### 11.3 Accessibility

- VoiceOver: text view announces placeholder + pill labels; dropdown items have `.button` traits + descriptive labels.
- Re-edit exposed via `UIAccessibilityCustomAction` on each pill ("Re-edit task: automation").
- Dynamic Type: dropdown cells use `UIFontMetrics.scaledFont(for:)`; max scale clamped at `.accessibility3` by default (configurable).
- Reduce Motion: shimmer sweep disabled when `UIAccessibility.isReduceMotionEnabled`; pill appears instantly.
- High contrast / dark mode: the stock appearance tokens are dynamic `UIColor`s (light/dark palettes keyed on `userInterfaceStyle`), so the input and dropdown adapt to dark mode out of the box. Colors baked into `CGColor` / `CAShapeLayer` snapshots — the surface `layer.borderColor`, the re-edit highlight fill — are re-resolved on trait changes via `registerForTraitChanges`; the option-select pulse resolves its color against the live trait collection on each press. Consumers can supply their own dynamic `UIColor`s for increased-contrast or custom palettes (§11.6).

### 11.4 Security & API key handling

- API key never logged (logger redacts the `Authorization` header).
- Key lives only in the `APIConfig` value the consumer constructs. SDK never persists it.
- For access-token mode, `TokenManager` holds the token in-memory only; never written to disk.
- TLS: default `URLSession` configuration (TLS 1.2+, ATS enforced). No certificate pinning.

### 11.5 Privacy / data handling

- **Telemetry**: the SDK fires fire-and-forget POSTs to a derived `/telemetry/events` endpoint (see §5.3.1) on option select and pill tap, plus — only while the latest response carries `meta.funnel_telemetry: true` — the funnel events `search_started`, `impression` and `submit`. Same auth and origin as `/suggest`. No third-party services; the telemetry endpoint is whatever the consumer's configured suggest URL resolves to. Document this prominently in the README so consumers know what's sent and where.
- **Funnel identifiers**: while the funnel is on, each event also carries `request_id` (the id of the `/suggest` request whose response was on screen) and, if the host supplies one, `visitor_id`. `visitor_id` comes only from the host's `Configuration.visitorId` closure, which the SDK calls lazily and only while the funnel is on; the SDK itself generates and persists no identifier. Under `maskCompletedText` the funnel events withhold completed values the same way `/suggest` does: `impression` and `submit` send the tokenized raw query instead of the typed text, and option texts and positions are withheld.
- **No third-party SDKs / analytics services.** The only outbound traffic is to the configured endpoint, its `/telemetry/events` sibling and, when `Configuration.productId` is set, the starting-state read beside it (plus the location search for a location parameter) — or, for each, the `APIConfig` override that replaces it (`telemetryEndpoint`, `startingStateEndpoint`, `locationEndpoint`).
- **Starting state** (`Configuration.productId`): an empty request is answered by a `GET …/starting-state/{productId}/{language}` beside the suggest endpoint (on the API's CDN host for the two hosted environments, §5.3.2). It carries no credential, no `X-App-Identifier`, no extra headers and no cookies, so it reveals only the product id and the request's language; the response is shared across visitors. A failed read falls back to `/suggest` in the same fetch and is never surfaced to `onError`.
- `maskCompletedText: true` config suppresses sending pill text in the wire payload (matches React), useful for PII-sensitive flows. Telemetry's `query_data` payload is also subject to this setting.
- `additionalContext` is sent verbatim as `additional_context` on every `/suggest` request, and only when the consumer sets it. Whatever the consumer puts in it (a user profile, app state) goes to the configured endpoint; it is never sent to telemetry, and `maskCompletedText` does not apply to it — the consumer decides what it carries.
- `meta.language` carries `controller.language` when the consumer sets it, otherwise `Locale.current.identifier(.bcp47)`. Every telemetry event carries the same value as top-level `language`. Document this in the privacy notes.

### 11.6 Theming / customization

`AIAutocompleteAppearance` (in the UIKit module — it stores `UIColor` / `UIFont`, which Core does not import) is a `Sendable` struct exposing the base font, text/placeholder/pill/dropdown/border colors, pill corner radius, shimmer color, column count, and an `animations` master switch, plus the full set of React's remaining design tokens: `optionSelectedTextColor` (`--aia-option-color-selected`), `optionHighlightBackgroundColor` (`--aia-option-bg`; it also colors the option-select press pulse, subsuming React's `--aia-streak-rgb`), `caretColor` (`--aia-caret-color`), `submitButtonBackgroundColor` / `submitButtonForegroundColor` (`--aia-submit-bg` / `--aia-submit-color`), and the per-element `pillFont` / `optionFont` overrides (`--aia-pill-font-size` / `--aia-option-font-size`) which fall back to `font` when unset. Default colors are dynamic `UIColor`s carrying both of the React SDK's palettes (`appearance.css`) — light under `.light`, dark under `.dark` — so the iOS and web SDKs render identically in either mode out of the box, the native analogue of React's `prefers-color-scheme` switch. Consumers who want increased-contrast or custom palettes supply their own `UIColor`s (dynamic or fixed). SwiftUI consumers apply via `.aiAutocompleteAppearance(_:)`, which injects through `EnvironmentValues`; SwiftUI's own `.preferredColorScheme` and the system appearance propagate into the hosted views' trait collection automatically, so the dynamic defaults track them with no bridge.

The dropdown (and input) surface is selected by `appearance.dropdownSurface`, mirroring React's "Bg type" Solid / Glass control. `.solid` paints `dropdownBackgroundColor`; `.glass` renders system Liquid Glass via a `UIVisualEffectView` behind the grid — a `UIGlassEffect` on iOS 26+, falling back to a `.systemThinMaterial` `UIBlurEffect` on iOS 17–25. The grid's collection view and cells are transparent, so the material reads through, and the dropdown's `masksToBounds` corner clipping shapes the glass.

React's `mode: "light" | "dark" | "auto"` maps to `appearance.mode`: `.auto` (the default) sets the SDK view's `overrideUserInterfaceStyle` to `.unspecified`, while `.light` / `.dark` pin that widget and its children. Live appearance updates apply to both UIKit views and the existing SwiftUI appearance modifier. The host window and surrounding SwiftUI color scheme remain unchanged; returning to `.auto` restores inheritance. Mode selects the dynamic palette without replacing stored color values. React's `animations: boolean` becomes `appearance.animations`, ANDed with `UIAccessibility.isReduceMotionEnabled` at runtime. `pillPlacement: "inline" | "dropdown" | "hidden"` maps to `configuration.pillPlacement`: `.dropdown` (the default) and `.hidden` suppress the inline attachments by feeding the input an empty pill list — the attachment infrastructure stays intact, no rebuild of the field — and the pills render in the dropdown's pill bar (`.dropdown`) or nowhere (`.hidden`); `.inline` renders unfilled-parameter pills in the input as `NSTextAttachment`s.

### 11.7 Implementation notes

- **Offline / failure:** loss of connectivity surfaces as `AIAutocompleteError.network(...)`; the dropdown stays usable with cached options. HTTP 5xx surfaces through `onError` with last-known-good suggestions preserved. No offline persistence — state is per-session.
- **Backward compatibility:** semver from v1.0; wire decoding ignores unknown keys.

---

## 12. Logging

One in-process logging surface for SDK engineers, distinct from the server-side telemetry POSTs in §5.3.1. Consumer-facing analytics are served by telemetry (§5.3.1).

### 12.1 Internal — `os_log` diagnostics

For SDK engineers debugging via Console.app or `sysdiagnose`. When enabled, runs always-on under subsystem `ai.magicx.autocomplete.internal`. Engineer-facing only.

| Category | What we log | Privacy |
|---|---|---|
| `network` | `/suggest` request started / completed / cancelled / failed with status + duration + version | `private` for endpoint URL with query, `public` for status code |
| `telemetry` | `/telemetry/events` POST attempt: endpoint, event type, HTTP status or error kind, duration | `public` for type and status; `private` for endpoint and any payload values |
| `state` | Controller state transitions (initial fetch, option selected, reconcile detected invalid param) | All `public` (no user text) |
| `text` | Filter base shifts, IME composition start/end | `private` for any user-entered text |
| `error` | Decoding errors, token-provider throws | `public` for error kind, `private` for any details |

Not yet implemented; the SDK ships without internal os_log.
