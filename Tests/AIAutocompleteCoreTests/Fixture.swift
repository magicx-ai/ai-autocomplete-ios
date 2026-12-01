import Foundation
import XCTest
@testable import AIAutocompleteCore

/// JSON fixture loader. Resources are declared on the test target in
/// `Package.swift` and accessed via `Bundle.module`. Anything under
/// `Tests/AIAutocompleteCoreTests/Fixtures/*.json` is available by name.
enum Fixture {
    /// Loads the named JSON fixture (no extension) as raw `Data`. Fails the
    /// surrounding test with one diagnostic if the file is missing.
    static func data(_ name: String, file: StaticString = #file, line: UInt = #line) throws -> Data {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: name, withExtension: "json"),
            "Fixture '\(name).json' not found in Bundle.module",
            file: file,
            line: line
        )
        return try Data(contentsOf: url)
    }

    /// Loads and decodes the named fixture into `T` using the SDK's
    /// snake_case + ISO8601 decoder configuration — the same pipeline
    /// ``DefaultAutocompleteClient`` uses.
    static func decode<T: Decodable>(
        _ parameter: T.Type,
        from name: String,
        file: StaticString = #file,
        line: UInt = #line
    ) throws -> T {
        let bytes = try data(name, file: file, line: line)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(T.self, from: bytes)
    }
}
