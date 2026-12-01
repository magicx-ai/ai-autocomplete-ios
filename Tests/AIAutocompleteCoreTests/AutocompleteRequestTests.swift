import XCTest
@testable import AIAutocompleteCore

/// Encoding coverage for ``AutocompleteRequest``. Encodable-only — the SDK
/// never decodes requests, so wire shape is checked via `JSONSerialization`
/// rather than a decoder round-trip.
final class AutocompleteRequestTests: XCTestCase {

    func testRequestUsesSchemaOneParameterNames() throws {
        let request = AutocompleteRequest(
            data: .init(
                rawQuery: "{{BRAND_1}} shoes",
                completedParams: [.init(placeholder: "{{BRAND_1}}", parameter: "brand", text: "Nike")],
                identifiedParams: [.init(parameter: "category", text: "shoes")],
                recentlySuggested: [.init(parameter: "size", text: "Size")]
            ),
            meta: .init(requestId: "r", sessionId: "s", requestAt: "now", language: "en", clientVersion: "2.0.0")
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(request)) as? [String: Any])
        let meta = try XCTUnwrap(json["meta"] as? [String: Any])
        let body = try XCTUnwrap(json["data"] as? [String: Any])
        XCTAssertEqual(meta["schema_version"] as? String, "1.0")
        for key in ["completed_params", "identified_params", "recently_suggested"] {
            let entry = try XCTUnwrap((body[key] as? [[String: Any]])?.first)
            XCTAssertNotNil(entry["parameter"])
            XCTAssertNil(entry["type"])
        }
        let identified = try XCTUnwrap((body["identified_params"] as? [[String: Any]])?.first)
        XCTAssertEqual(identified["text"] as? String, "shoes")
        XCTAssertNil(identified["value"])
    }

    func testAutocompleteRequestEncodesToExpectedWireShape() throws {
        let original = AutocompleteRequest(
            data: .init(
                rawQuery: "Send a {{TASK_1}}",
                completedParams: [
                    CompletedParam(placeholder: "{{TASK_1}}", parameter: "task", text: "email")
                ]
            ),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-05-27T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])
        let metaDict = try XCTUnwrap(dict["meta"] as? [String: Any])

        XCTAssertEqual(dataDict["raw_query"] as? String, "Send a {{TASK_1}}")

        let paramsArray = try XCTUnwrap(dataDict["completed_params"] as? [[String: Any]])
        XCTAssertEqual(paramsArray.count, 1)
        XCTAssertEqual(paramsArray[0]["placeholder"] as? String, "{{TASK_1}}")
        XCTAssertEqual(paramsArray[0]["parameter"] as? String, "task")
        XCTAssertEqual(paramsArray[0]["text"] as? String, "email")

        XCTAssertEqual(metaDict["request_id"] as? String, "req-123")
        XCTAssertEqual(metaDict["session_id"] as? String, "sess-456")
        XCTAssertEqual(metaDict["request_at"] as? String, "2026-05-27T10:00:00Z")
        XCTAssertEqual(metaDict["language"] as? String, "en-US")
        XCTAssertEqual(metaDict["client_version"] as? String, "1.0.0")
    }

    func testIdentifiedParamsEncodeAsParameterAndText() throws {
        let original = AutocompleteRequest(
            data: .init(
                rawQuery: "Send email to Bob",
                completedParams: [],
                identifiedParams: [IdentifiedParam(parameter: "contact", text: "Bob")]
            ),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-07-29T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])
        let identified = try XCTUnwrap(dataDict["identified_params"] as? [[String: Any]])

        XCTAssertEqual(identified.count, 1)
        // Identified and completed params use the same parameter/text names.
        XCTAssertEqual(identified[0]["parameter"] as? String, "contact")
        XCTAssertEqual(identified[0]["text"] as? String, "Bob")
    }

    func testIdentifiedParamsKeyIsOmittedWhenNil() throws {
        let original = AutocompleteRequest(
            data: .init(rawQuery: "Send", completedParams: []),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-07-29T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])

        XCTAssertNil(dataDict["identified_params"], "Empty identified set must be omitted, not sent as []")
    }

    func testRequestAcceptsTraditionalAutocomplete() throws {
        let original = AutocompleteRequest(
            data: .init(rawQuery: "red dr", completedParams: []),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-10-27T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])

        XCTAssertEqual(dataDict["accepts_traditional_autocomplete"] as? Bool, true)
    }

    // MARK: - client_option_parameters

    func testClientOptionParametersEncodeAsEmptyArrayByDefault() throws {
        let original = AutocompleteRequest(
            data: .init(rawQuery: "", completedParams: []),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-11-11T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])

        XCTAssertEqual(dataDict["client_option_parameters"] as? [String], [])
    }

    func testClientOptionParametersEncodeTheGivenNames() throws {
        let original = AutocompleteRequest(
            data: .init(rawQuery: "", completedParams: [], clientOptionParameters: ["Which image"]),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-11-11T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])

        XCTAssertEqual(dataDict["client_option_parameters"] as? [String], ["Which image"])
    }

    // MARK: - additional_context

    func testAdditionalContextEncodesAsNestedJSONWithKeysVerbatim() throws {
        let original = AutocompleteRequest(
            data: .init(
                rawQuery: "",
                completedParams: [],
                additionalContext: .object([
                    "userProfile": .object(["homeStore": .string("Downtown"), "tier": .string("gold")]),
                    "favorites": .array([.string("cold brew")]),
                    "visits": .int(3)
                ])
            ),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-08-19T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])
        let context = try XCTUnwrap(dataDict["additional_context"] as? [String: Any])

        // The wire key is snake_cased, but the consumer's own keys travel
        // untouched: JSONEncoder fast-paths `[String: Encodable]` dictionaries
        // and writes their keys verbatim, so `.convertToSnakeCase` never sees
        // them. This assertion is the guard — if Foundation ever changed that,
        // it fails here rather than on a customer's catalog keys.
        let profile = try XCTUnwrap(context["userProfile"] as? [String: Any])
        XCTAssertEqual(profile["homeStore"] as? String, "Downtown")
        XCTAssertEqual(profile["tier"] as? String, "gold")
        XCTAssertEqual(context["favorites"] as? [String], ["cold brew"])
        XCTAssertEqual(context["visits"] as? Int, 3)
    }

    func testAdditionalContextOmittedWhenNil() throws {
        let original = AutocompleteRequest(
            data: .init(rawQuery: "", completedParams: []),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-08-19T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let dataDict = try XCTUnwrap(dict["data"] as? [String: Any])

        XCTAssertNil(dataDict["additional_context"], "nil context must be omitted, not sent as null")
    }

    // MARK: - Currency

    func testCurrencyEncodesCodeRateAndCountryInMeta() throws {
        let meta = try encodedMeta(currency: CurrencyOptions(code: "CAD", rate: 1.35, country: "CA"))
        XCTAssertEqual(meta["currency"] as? String, "CAD")
        XCTAssertEqual(meta["currency_rate"] as? Double, 1.35)
        XCTAssertEqual(meta["country"] as? String, "CA")
    }

    func testCurrencyWithoutCountryOmitsCountryKey() throws {
        let meta = try encodedMeta(currency: CurrencyOptions(code: "USD", rate: 1))
        XCTAssertEqual(meta["currency"] as? String, "USD")
        XCTAssertEqual(meta["currency_rate"] as? Double, 1)
        XCTAssertNil(meta["country"])
    }

    func testInvalidOrMissingCurrencyOmitsAllCurrencyKeys() throws {
        let invalid: [CurrencyOptions?] = [
            nil,
            CurrencyOptions(code: "CAD", rate: 0, country: "CA"),
            CurrencyOptions(code: "CAD", rate: -1, country: "CA"),
            CurrencyOptions(code: "CAD", rate: .nan, country: "CA"),
            CurrencyOptions(code: "CAD", rate: .infinity, country: "CA"),
            CurrencyOptions(code: "CAD", rate: -.infinity, country: "CA"),
            CurrencyOptions(code: "", rate: 1.35, country: "CA")
        ]
        for currency in invalid {
            let meta = try encodedMeta(currency: currency)
            for key in ["currency", "currency_rate", "country"] {
                XCTAssertNil(meta[key], "\(key) must be omitted for \(String(describing: currency))")
            }
        }
    }

    // MARK: - meta.source

    func testMetaSourceEncodesAsTheWireStringTheServerExpects() throws {
        for (surface, wire) in [(TelemetryEvent.Source.fullSDK, "full-sdk"),
                                (TelemetryEvent.Source.headlessSDK, "headless-sdk")] {
            let original = AutocompleteRequest(
                data: .init(rawQuery: "", completedParams: []),
                meta: .init(
                    requestId: "req-123",
                    sessionId: "sess-456",
                    requestAt: "2026-09-17T10:00:00Z",
                    language: "en-US",
                    clientVersion: "1.0.0",
                    source: surface
                )
            )

            let encoded = try encoder.encode(original)
            let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            let metaDict = try XCTUnwrap(dict["meta"] as? [String: Any])

            // The key is already one word, so `.convertToSnakeCase` leaves it
            // alone — `source`, matching the telemetry envelope's own field.
            XCTAssertEqual(metaDict["source"] as? String, wire)
        }
    }

    func testMetaSourceOmittedWhenNil() throws {
        let original = AutocompleteRequest(
            data: .init(rawQuery: "", completedParams: []),
            meta: .init(
                requestId: "req-123",
                sessionId: "sess-456",
                requestAt: "2026-09-17T10:00:00Z",
                language: "en-US",
                clientVersion: "1.0.0"
            )
        )

        let encoded = try encoder.encode(original)
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let metaDict = try XCTUnwrap(dict["meta"] as? [String: Any])

        XCTAssertNil(metaDict["source"], "an unset source must be omitted, not sent as null")
    }

    func testMetaTimezoneEncodesTheIANAName() throws {
        let request = AutocompleteRequest(
            data: .init(rawQuery: "", completedParams: []),
            meta: .init(
                requestId: "r",
                sessionId: "s",
                requestAt: "now",
                language: "en",
                clientVersion: "2.0.0",
                timezone: "Asia/Seoul"
            )
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(request)) as? [String: Any])
        let meta = try XCTUnwrap(json["meta"] as? [String: Any])

        XCTAssertEqual(meta["timezone"] as? String, "Asia/Seoul")
    }

    func testMetaTimezoneOmittedWhenNil() throws {
        let meta = try encodedMeta(currency: nil)

        XCTAssertNil(meta["timezone"], "an unset time zone must be omitted, not sent as null")
    }

    func testMaxAdditionalContextBytesMatchesServerCap() {
        XCTAssertEqual(AutocompleteRequest.maxAdditionalContextBytes, 2000)
    }

    // MARK: - Helpers

    private func encodedMeta(currency: CurrencyOptions?) throws -> [String: Any] {
        let request = AutocompleteRequest(
            data: .init(rawQuery: "", completedParams: []),
            meta: .init(
                requestId: "r",
                sessionId: "s",
                requestAt: "now",
                language: "en",
                currency: currency,
                clientVersion: "2.0.0"
            )
        )
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(request)) as? [String: Any])
        return try XCTUnwrap(json["meta"] as? [String: Any])
    }

    private lazy var encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return encoder
    }()
}
