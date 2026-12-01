// swift-tools-version: 5.10
import PackageDescription

// Consumers build this package from source, so it carries no unsafe flags:
// SwiftPM refuses `unsafeFlags` in any package resolved as a versioned
// dependency.
let package = Package(
    name: "AIAutocompleteKit",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "AIAutocompleteCore", targets: ["AIAutocompleteCore"]),
        .library(name: "AIAutocompleteUIKit", targets: ["AIAutocompleteUIKit"]),
        .library(name: "AIAutocompleteSwiftUI", targets: ["AIAutocompleteSwiftUI"])
    ],
    targets: [
        .target(
            name: "AIAutocompleteCore",
            path: "Sources/AIAutocompleteCore"
        ),
        .target(
            name: "AIAutocompleteUIKit",
            dependencies: ["AIAutocompleteCore"],
            path: "Sources/AIAutocompleteUIKit"
        ),
        .target(
            name: "AIAutocompleteSwiftUI",
            dependencies: ["AIAutocompleteUIKit", "AIAutocompleteCore"],
            path: "Sources/AIAutocompleteSwiftUI"
        ),
        .testTarget(
            name: "AIAutocompleteCoreTests",
            dependencies: ["AIAutocompleteCore"],
            path: "Tests/AIAutocompleteCoreTests",
            resources: [.process("Fixtures")]
        ),
        .testTarget(
            name: "AIAutocompleteUIKitTests",
            dependencies: ["AIAutocompleteUIKit"],
            path: "Tests/AIAutocompleteUIKitTests"
        ),
        .testTarget(
            name: "AIAutocompleteSwiftUITests",
            dependencies: ["AIAutocompleteSwiftUI"],
            path: "Tests/AIAutocompleteSwiftUITests"
        )
    ]
)
