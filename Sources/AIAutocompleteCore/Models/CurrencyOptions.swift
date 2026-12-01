import Foundation

/// Presentment-currency context sent with every `/suggest` request, so the
/// server can price and filter in the shopper's currency. Mirrors the JS
/// SDK's `CurrencyOptions`.
///
/// Travels as `meta.currency`, `meta.currency_rate` and (when set)
/// `meta.country` — and only when ``isSendable``: a non-empty ``code`` and a
/// finite, positive ``rate``. Otherwise all three keys are omitted, exactly
/// as if no currency were configured.
public struct CurrencyOptions: Sendable, Equatable, Hashable {
    /// ISO 4217 presentment currency code (e.g. `"CAD"`). Sent verbatim.
    public var code: String

    /// Conversion rate from the shop currency to the presentment currency.
    /// Must be finite and greater than zero for the context to be sent.
    public var rate: Double

    /// Optional ISO 3166 alpha-2 country code (e.g. `"CA"`). `nil` omits
    /// `meta.country`.
    public var country: String?

    /// Creates a currency context.
    public init(code: String, rate: Double, country: String? = nil) {
        self.code = code
        self.rate = rate
        self.country = country
    }

    /// Whether this context goes on the wire: a non-empty ``code`` and a
    /// finite rate greater than zero.
    public var isSendable: Bool {
        !code.isEmpty && rate.isFinite && rate > 0
    }
}
