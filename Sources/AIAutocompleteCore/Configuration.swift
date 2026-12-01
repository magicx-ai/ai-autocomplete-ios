import Foundation

// Value-typed bag of inputs that drive the controller. Nested under
// `AIAutocompleteController` for namespacing; lives in its own file per
// the CLAUDE.md layout. Mirrors the React SDK's `inputProps` / `dropdownProps`
// (tdb.md §4.5) — interaction fields the views read, callbacks the controller
// fires.

public extension AIAutocompleteController {
    struct Configuration: Sendable {
        /// Auth + transport configuration.
        public var apiConfig: APIConfig

        /// Per-request timeout applied to `/suggest` and telemetry POSTs.
        /// Defaults to 15 seconds.
        public var requestTimeout: TimeInterval

        /// Per-suggestion-type option overrides. Empty by default.
        public var optionOverrides: OptionOverrides

        /// When `true`, the user-visible `text` of every completed param is
        /// withheld from the server request (placeholder + type still sent)
        /// and from telemetry `query_data`. The `submit()` result and
        /// `rawQuery` are unaffected — masking is an outbound-payload concern
        /// only. Defaults to `false`.
        public var maskCompletedText: Bool

        /// When `true`, a word the user is still typing never becomes a chip —
        /// neither an exact match for the active pill's options nor a param
        /// the server identified in the text. The word becomes a chip when it
        /// ends: a space, Return / ``AIAutocompleteController/submit()``, or a
        /// hardware-keyboard Tab (headless consumers can end it with
        /// ``AIAutocompleteController/endTypedWord()``). Picking an option is
        /// unchanged. Only typing opens a word: text you set with
        /// ``AIAutocompleteController/prefillText(_:)`` commits at once, as in
        /// the JS SDK, while text written through
        /// ``AIAutocompleteController/updateText(_:)`` (the input view's path,
        /// and `textBinding`) counts as typing. Defaults to `false`. Mirrors
        /// the JS SDK's `commitOnWordEnd`.
        public var commitOnWordEnd: Bool

        /// Seed for ``AIAutocompleteController/additionalContext`` — free-form
        /// JSON sent as `additional_context` on every `/suggest` request so
        /// the server can tailor suggestions to the user or app state in front
        /// of it (a profile, workspace state, the open template). Keys that
        /// match your catalog's field names are honoured most reliably; prose
        /// is weaker. `nil` (the default) omits the field. For context that
        /// changes as the session goes on, mutate the controller property
        /// instead of rebuilding the controller. Keep the compacted payload
        /// within ``AutocompleteRequest/maxAdditionalContextBytes``.
        public var additionalContext: JSONValue?

        /// Seed for ``AIAutocompleteController/language`` — a BCP 47 language
        /// tag (e.g. `"es"`) sent as `meta.language` on every `/suggest`
        /// request (and as `language` on every telemetry event), so the server
        /// writes suggestion, pill, and option text in that language. `nil`
        /// (the default) sends the device language,
        /// `Locale.current.identifier(.bcp47)`. Sent verbatim when set; the
        /// SDK does not validate the tag. As in the JS SDK it also picks the
        /// words the SDK draws itself (skip, submit, "Smart Suggestion", Done,
        /// the "and" joining multi_select picks); those are English while it
        /// is `nil`, whatever the device language.
        public var language: String?

        /// Seed for ``AIAutocompleteController/currency`` — the shopper's
        /// presentment currency, conversion rate and optional country, sent
        /// in the request `meta` when the code is non-empty and the rate is
        /// finite and positive. `nil` (the default) sends none of them.
        /// Mirrors the JS SDK's `currency` option.
        public var currency: CurrencyOptions?

        /// Your product id. When set, what the dropdown offers before anything
        /// is typed — the mount request, and any later request with nothing
        /// typed, completed, skipped or identified — is read from a
        /// cacheable URL for the product and the shopper's language
        /// (`…/starting-state/{productId}/{language}`, beside the suggest
        /// endpoint; `{language}` is the lowercased primary subtag of the
        /// language the request sends, so `es-MX` reads `…/es`; Traditional
        /// Chinese (`zh-TW`, `zh-HK`, `zh-MO`, `zh-Hant…`) reads `…/zh-TW`; a
        /// language without a 2–3 letter one reads
        /// `…/starting-state/{productId}`), with no credential, instead of a
        /// `/suggest` request. The default and dev API hosts are read through
        /// their CDN hosts (`cdn.ai-autocomplete.com`,
        /// `dev-cdn.ai-autocomplete.com`) — allow them wherever your app
        /// restricts network hosts; custom endpoints are read where they are.
        /// Falls back to `/suggest` in the same fetch when it cannot be read.
        /// `nil` (the default) always asks `/suggest`.
        public var productId: String?

        /// Overrides the server-suggested placeholder shown in an empty input.
        /// `nil` defers to `controller.placeholder`. Consumed by the views.
        public var customPlaceholder: String?

        /// When the dropdown is allowed to open. `.auto` opens on focus with
        /// the caret at the end of the input, `.manual` only after a pill tap,
        /// `.hidden` never. Consumed by `isDropdownOpen`.
        public var dropdownTrigger: DropdownTrigger

        /// When `true` (default), the dropdown closes when the input loses
        /// focus. When `false`, it stays open across blur.
        public var closeDropdownOnBlur: Bool

        /// When `false` (the default), non-tappable (header / informational)
        /// options are stripped from `filteredOptions` before the dropdown sees
        /// them. Set `true` to render them, dimmed and inert, alongside the
        /// tappable ones. (Deliberate delta from React, whose
        /// `showNonTappableOptions` defaults to showing them.)
        public var showNonTappableOptions: Bool

        /// When `true` (the default), an option that carries an
        /// ``SuggestionOption/icon`` draws that icon before its text in the
        /// dropdown. Set `false` to render every option row as text only.
        /// Mirrors the React SDK's `showOptionIcons`.
        public var showOptionIcons: Bool

        /// When `true` (the default), a completed param's chip in the input
        /// draws the icon of the option that answered it (carried on
        /// ``CompletedParamState/icon``). Set `false` to render chips as text
        /// only. Mirrors the React SDK's `showChipIcons`.
        ///
        /// Only the `.highlight` completed-param emphasis draws a chip icon —
        /// the glyph sits inside the capsule the highlight paints.
        public var showChipIcons: Bool

        /// When `true`, every completed param's chip in the input ends in a
        /// small, faint "×" that removes that chip in one tap, the same result
        /// as Backspace at the chip's trailing edge. Defaults to `false`.
        /// Mirrors the React SDK's `showChipRemove`.
        ///
        /// Only the `.highlight` completed-param emphasis draws the "×": it
        /// sits inside the capsule the highlight paints.
        public var showChipRemove: Bool

        /// Whether the dropdown renders above or below the input. View-level
        /// placement directive; defaults to `.below`.
        public var optionsPosition: OptionsPosition

        /// Where unfilled-parameter pills render. `.dropdown` (default) places
        /// them in a pill bar inside the dropdown, nearest the input edge (above
        /// the options grid when `optionsPosition == .below`, below it when
        /// `.above`); `.inline` places them in the input; `.hidden` renders them
        /// nowhere (active-pill state is still tracked). Mirrors the React SDK's
        /// `pillPlacement`.
        public var pillPlacement: PillPlacement

        /// When `true` (the default), the dropdown's pill bar ends in a small
        /// "skip" button that dismisses the active pill — the same action as
        /// ``AIAutocompleteController/skipActivePill()``, which headless
        /// consumers call directly. It sits at the bar's trailing edge:
        /// visually top-right when the dropdown opens below the input,
        /// bottom-right when `optionsPosition` is `.above` (the stack is
        /// reversed). Set `false` to hide it.
        ///
        /// It hides during re-edit (an already answered param isn't skippable),
        /// while the input is empty (the pristine starting state stays free of
        /// the affordance; ``AIAutocompleteController/skipActivePill()`` is
        /// still callable there), and whenever no actionable pill is on screen
        /// — including the fallback skeleton, which has nothing to skip. While
        /// a *cached* pill refreshes the button stays visible but renders
        /// disabled, as it also does for the ~170 ms selection window, where
        /// `skipActivePill()` itself no-ops.
        ///
        /// Only consulted when `pillPlacement == .dropdown`, the one placement
        /// that builds a pill bar. Mirrors the React SDK's `showSkipButton`.
        public var showSkipButton: Bool

        /// Whether an option that carries an `image_url` draws it as a square
        /// thumbnail before its text in the dropdown. Defaults to `true`.
        ///
        /// Set `false` to render option rows without pictures: the option's
        /// `icon` draws instead, exactly as it does for an option that carries
        /// no picture — a row never leads with two visuals, so switching the
        /// pictures off hands the lead back to the icon rather than leaving a
        /// gap. Rows also stop growing to the tile's height, so the list packs
        /// back to text-sized rows.
        ///
        /// Consumed by the views. Mirrors the React SDK's `showOptionImages`.
        public var showOptionImages: Bool

        /// Whether an option that carries an `item_count` shows it as a muted
        /// label at the row's trailing edge ("12 items"). Defaults to `true`.
        ///
        /// Set `false` to hide the counts. The hidden count also leaves the
        /// row's accessible name — VoiceOver reads only the option's text —
        /// and gives its width back to that text, which can let a long option
        /// wrap to fewer lines.
        ///
        /// Consumed by the views. Mirrors the React SDK's `showOptionCounts`.
        public var showOptionCounts: Bool

        /// When `true` (the default), a location parameter the server sends
        /// without options is answered by a search field over the server's
        /// location search (`…/locations/autocomplete`): cities, addresses,
        /// landmarks. Set `false` to keep the field but take typed text only,
        /// so nothing the user types there is sent for a lookup. Mirrors the
        /// JS SDK's `locationSearch`.
        public var locationSearch: Bool

        /// Whether the Tier 1 view takes first responder when it appears.
        /// Defaults to `true`. Consumed by the views. Skipped when the view
        /// appears beneath a modally presented controller — first responder is
        /// global, so focusing there would slide the keyboard in over the modal.
        public var autoFocus: Bool

        /// Tier 1 only. When `true` (the default), the Tier 1 views clear the
        /// input and start a new session after `onSubmit` runs — on the return
        /// key and on the submit button. Set `false` to keep the query in
        /// place, e.g. when `onSubmit` pushes a results screen and a cleared
        /// field would flash empty behind the transition; call
        /// ``AIAutocompleteController/reset()`` (then
        /// ``AIAutocompleteController/start()``) yourself when you want a fresh
        /// session. Consulted by
        /// ``AIAutocompleteController/submitFromTier1()``; the headless
        /// `submit()` / `submitAndReset()` calls ignore it. Mirrors the JS
        /// SDK's `resetOnSubmit`.
        public var resetOnSubmit: Bool

        /// Source tag on every telemetry POST *and* on `meta.source` of every
        /// `/api/suggest` request — not telemetry-only. UIKit / SwiftUI Tier 1
        /// wrappers flip this to `.fullSDK`.
        public var telemetrySource: TelemetryEvent.Source

        /// Invoked on the main actor for every terminal error.
        /// `.cancelled` is never propagated here.
        public var onError: (@MainActor (AIAutocompleteError) -> Void)?

        /// Invoked by `submit()`. Tier 1 view wrappers call `reset()` after
        /// this returns (unless `resetOnSubmit` is `false`); the headless
        /// controller does not.
        public var onSubmit: (@MainActor (AutocompleteResult) -> Void)?

        /// Invoked after every successful `/suggest` round-trip with the
        /// structured query as the SDK now understands it — the same
        /// ``AutocompleteResult`` `onSubmit` delivers, so a consumer can mirror
        /// the query as it is built (a live preview, a saved draft, analytics)
        /// without waiting for submit.
        ///
        /// Fires once per response that was applied, including the initial
        /// request from `start()` (an empty result) and a response that
        /// promoted typed text into a completed param. Never fires for a
        /// request that failed, was cancelled, or was superseded by a newer one
        /// before it returned — those reach ``onError`` or nothing at all.
        ///
        /// Nothing fires for a keystroke that hasn't been sent yet: typing is
        /// debounced, so this lags the input by a beat. Read
        /// ``AIAutocompleteController/currentResult`` for the value as it
        /// stands right now.
        public var onResult: (@MainActor (AutocompleteResult) -> Void)?

        /// Invoked when the widget gains focus: the input, or the location
        /// search field in the dropdown. Fired on a true transition only, so
        /// focus moving between the two fires nothing.
        public var onFocus: (@Sendable @MainActor () -> Void)?

        /// Invoked when the widget loses focus: neither the input nor the
        /// location search field holds it. Fired on a true transition only.
        public var onBlur: (@Sendable @MainActor () -> Void)?

        /// A stable visitor id that the host keeps across launches, for example
        /// one stored in the keychain or `UserDefaults`. It is sent as
        /// `visitor_id` on funnel telemetry so searches can be joined to what
        /// the visitor does afterwards. It must be a UUID v4. Return `nil`, or
        /// leave this unset (the default), to send no id.
        ///
        /// It is called only after the server switches funnel telemetry on
        /// (`meta.funnel_telemetry`). A host that creates the id lazily
        /// therefore creates nothing while funnel telemetry is off. Mirrors
        /// the JS SDK's `visitorId`.
        public var visitorId: (@Sendable @MainActor () -> String?)?

        /// Whether the dropdown shows a product strip (default `true`). It
        /// draws the items the `/suggest` response reports as matching the
        /// query (`custom_fields.items`) with no extra request, or the results
        /// of a custom ``products`` search. `false` shows no strip and runs no
        /// custom search; ``AIAutocompleteController/customFields`` stays
        /// readable either way. Mirrors the JS SDK's `showProducts`.
        public var showProducts: Bool

        /// How the product strip lays its cards out (default `.row`). Mirrors
        /// the JS SDK's `productsLayout`.
        public var productsLayout: ProductsLayout

        /// What a product card's tile shows when the item has no picture or
        /// every source fails to load (default `.image`). Mirrors the JS SDK's
        /// `productImageFallback`.
        public var productImageFallback: ProductImageFallback

        /// A custom source for the product strip. `nil` (the default) draws the
        /// server's matched items. Set it to feed the strip from your own
        /// search on the SDK's `/suggest` cadence instead; the server's items
        /// are then not drawn. Mirrors the JS SDK's `products`.
        public var products: ProductsConfiguration?

        /// Rewrites the built-in cards before the strip draws them: called with
        /// the SDK's cards and the response items they came from, in the same
        /// order, and the strip shows what it returns. Does not apply to a
        /// custom ``products`` source. Mirrors the JS SDK's `mapProducts`.
        public var mapProducts: (@MainActor (_ products: [Product], _ items: [MatchedItem]) -> [Product])?

        /// Called when the user taps a product card. The SDK never navigates:
        /// the app decides what a selection means (open the product page, add
        /// to cart, fill the input). Mirrors the JS SDK's `onProductSelect`.
        public var onProductSelect: (@MainActor (Product) -> Void)?

        public init(
            apiConfig: APIConfig,
            requestTimeout: TimeInterval = 15,
            optionOverrides: OptionOverrides = [:],
            maskCompletedText: Bool = false,
            commitOnWordEnd: Bool = false,
            additionalContext: JSONValue? = nil,
            language: String? = nil,
            currency: CurrencyOptions? = nil,
            productId: String? = nil,
            customPlaceholder: String? = nil,
            dropdownTrigger: DropdownTrigger = .auto,
            closeDropdownOnBlur: Bool = true,
            showNonTappableOptions: Bool = false,
            showOptionIcons: Bool = true,
            showChipIcons: Bool = true,
            showChipRemove: Bool = false,
            optionsPosition: OptionsPosition = .below,
            pillPlacement: PillPlacement = .dropdown,
            showSkipButton: Bool = true,
            showOptionImages: Bool = true,
            showOptionCounts: Bool = true,
            locationSearch: Bool = true,
            autoFocus: Bool = true,
            resetOnSubmit: Bool = true,
            telemetrySource: TelemetryEvent.Source = .headlessSDK,
            onError: (@MainActor (AIAutocompleteError) -> Void)? = nil,
            onSubmit: (@MainActor (AutocompleteResult) -> Void)? = nil,
            onResult: (@MainActor (AutocompleteResult) -> Void)? = nil,
            onFocus: (@Sendable @MainActor () -> Void)? = nil,
            onBlur: (@Sendable @MainActor () -> Void)? = nil,
            visitorId: (@Sendable @MainActor () -> String?)? = nil,
            showProducts: Bool = true,
            productsLayout: ProductsLayout = .row,
            productImageFallback: ProductImageFallback = .image,
            products: ProductsConfiguration? = nil,
            mapProducts: (@MainActor (_ products: [Product], _ items: [MatchedItem]) -> [Product])? = nil,
            onProductSelect: (@MainActor (Product) -> Void)? = nil
        ) {
            self.apiConfig = apiConfig
            self.requestTimeout = requestTimeout
            self.optionOverrides = optionOverrides
            self.maskCompletedText = maskCompletedText
            self.commitOnWordEnd = commitOnWordEnd
            self.additionalContext = additionalContext
            self.language = language
            self.currency = currency
            self.productId = productId
            self.customPlaceholder = customPlaceholder
            self.dropdownTrigger = dropdownTrigger
            self.closeDropdownOnBlur = closeDropdownOnBlur
            self.showNonTappableOptions = showNonTappableOptions
            self.showOptionIcons = showOptionIcons
            self.showChipIcons = showChipIcons
            self.showChipRemove = showChipRemove
            self.optionsPosition = optionsPosition
            self.pillPlacement = pillPlacement
            self.showSkipButton = showSkipButton
            self.showOptionImages = showOptionImages
            self.showOptionCounts = showOptionCounts
            self.locationSearch = locationSearch
            self.autoFocus = autoFocus
            self.resetOnSubmit = resetOnSubmit
            self.telemetrySource = telemetrySource
            self.onError = onError
            self.onSubmit = onSubmit
            self.onResult = onResult
            self.onFocus = onFocus
            self.onBlur = onBlur
            self.visitorId = visitorId
            self.showProducts = showProducts
            self.productsLayout = productsLayout
            self.productImageFallback = productImageFallback
            self.products = products
            self.mapProducts = mapProducts
            self.onProductSelect = onProductSelect
        }
    }

    /// Custom product search for the strip. Mirrors the JS SDK's
    /// `ProductsConfig`, with `transform` folded into ``fetch``: return the
    /// mapped cards directly.
    struct ProductsConfiguration: Sendable {
        /// Runs your product search for `query` (what the user has typed) and
        /// returns its cards. You own the request entirely — auth, body,
        /// locale. Called on the SDK's own `/suggest` cadence, never on a timer
        /// of its own and never with a blank query. The task is cancelled the
        /// moment a newer query supersedes it; a result that arrives anyway is
        /// dropped.
        ///
        /// A throw empties the strip and never reaches `onError`, `error` or
        /// `isLoading`: those belong to the suggestions.
        public var fetch: @Sendable (_ query: String) async throws -> [Product]

        /// Optional cap the SDK applies to what ``fetch`` returns.
        public var limit: Int?

        public init(limit: Int? = nil, fetch: @escaping @Sendable (_ query: String) async throws -> [Product]) {
            self.limit = limit
            self.fetch = fetch
        }
    }

    /// How the product strip lays its cards out. Mirrors the JS SDK's
    /// `ProductsLayout` (`"row" | "list"`).
    enum ProductsLayout: Sendable, Equatable, Hashable {
        /// A horizontally scrolling shelf of cards, picture above text.
        case row
        /// The same cards stacked as full-width rows — thumbnail on the left,
        /// vendor, title and price on the right — for results that read as a
        /// list (courses, listings, documents) rather than products on a
        /// shelf. The column scrolls vertically inside
        /// `AIAutocompleteAppearance.productListMaxHeight`.
        case list
    }

    /// What a product tile shows when its picture is missing or fails to load.
    /// Mirrors the JS SDK's `ProductImageFallback` (`"image" | "initial"`).
    enum ProductImageFallback: Sendable, Equatable, Hashable {
        /// A "no picture" placeholder glyph on the tile's fill.
        case image
        /// The title's first character (``Product/initial``), large and
        /// centred on the tile, in `productTitleColor`.
        case initial
    }

    /// When the dropdown is permitted to open.
    enum DropdownTrigger: Sendable, Equatable, Hashable {
        /// Open on focus when the caret sits at the end of the input.
        case auto
        /// Open only after the user taps a pill.
        case manual
        /// Never open.
        case hidden
    }

    /// Dropdown placement relative to the input.
    enum OptionsPosition: Sendable, Equatable, Hashable {
        case above
        case below
    }

    /// Where unfilled-parameter pills render. Mirrors the React SDK's
    /// `pillPlacement` (`"inline" | "dropdown" | "hidden"`).
    enum PillPlacement: Sendable, Equatable, Hashable {
        /// In the input, inline with the typed text.
        case inline
        /// In a pill bar inside the dropdown, nearest the input edge: above the
        /// options grid when `optionsPosition == .below`, below it when `.above`
        /// (the default).
        case dropdown
        /// Not rendered anywhere. Active-pill state is still tracked.
        case hidden
    }
}
