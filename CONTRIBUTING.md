# Contributing

Thanks for helping improve AIAutocompleteKit, the Swift SDK for Intent-1. This repository is the whole SDK: the three Swift Package Manager libraries (`AIAutocompleteCore` ← `AIAutocompleteUIKit` ← `AIAutocompleteSwiftUI`), their tests, and two demo apps. [CLAUDE.md](CLAUDE.md) describes the architecture and conventions in depth, and [lessons.md](lessons.md) records mistakes worth not repeating; both are worth reading before a larger change.

All commands run from the repository root.

## Setup

```sh
brew install swiftlint bloaty   # lint + size profiling; Xcode provides the rest
```

## Build

```sh
# Cross-compile all three libraries for iOS device (what CI's size job builds).
# -Xcc -isysroot is required — emit-module resolves UIKit through Clang, which
# ignores -Xswiftc -sdk and falls back to the macOS sysroot without it.
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
swift build -c release \
  --triple arm64-apple-ios17.0 \
  -Xswiftc -sdk -Xswiftc "$SDK" \
  -Xcc -isysroot -Xcc "$SDK"

# Or build everything through the demo app graph:
xcodebuild build -workspace AIAutocompleteKit.xcworkspace \
  -scheme SwiftUIDemo -destination 'generic/platform=iOS Simulator'
```

## Test

```sh
# Core unit tests on the host via Mac Catalyst — no simulator. Must run from a
# directory WITHOUT AIAutocompleteKit.xcworkspace (it shadows the auto-generated
# -Package scheme); CI moves the workspace aside for this step.
xcodebuild test -scheme AIAutocompleteKit-Package \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  -only-testing:AIAutocompleteCoreTests

# Drop -only-testing to also run the UIKit/SwiftUI view tests (not run in CI).
```

## Lint

```sh
swiftlint lint --strict   # what CI runs — exits nonzero on any warning
swiftlint lint --fix      # auto-fix supported rules
```

## Demos

Open `AIAutocompleteKit.xcworkspace`, run the `UIKitDemo` or `SwiftUIDemo` scheme. UIKitDemo reads the API key from the `AIAUTOCOMPLETE_API_KEY` environment variable (Scheme → Run → Arguments); SwiftUIDemo takes it in its in-app Settings (stored in the keychain).

## Package size

```sh
# After the cross-compile build above:
for module in AIAutocompleteCore AIAutocompleteUIKit AIAutocompleteSwiftUI; do
  bloaty ".build/arm64-apple-ios/release/${module}.build/${module}.swift.o"
done
```

Per-module budget is 250 KB; CI's `size` job prints a banner and warns when exceeded.

## Pull requests

- Please follow the [Code of Conduct](CODE_OF_CONDUCT.md).
- Keep each pull request to one change, and add a test for every bug you fix.
- `swiftlint lint --strict` and the Core unit tests must pass; CI runs both.
- Describe what changes for an app using the SDK. The release summary, which becomes the `CHANGELOG.md` section, is written from those descriptions.

## Releases

Maintainers release with **Actions → Release → Run workflow**, giving a semver version (`2.2.0`; a `-` suffix like `2.2.0-rc.1` marks a pre-release) and a "What changed" summary (markdown; type `\n` for a new line). Three stages:

1. **test** runs the Core unit tests. If they fail, nothing has been written anywhere.
2. **prepare**: `main` only takes changes through a pull request, so the first run opens one, `[NOTICKET] Release 2.2.0` on branch `release/2.2.0`, which adds the summary as the new `CHANGELOG.md` section and bumps `sdkVersion`. Land it and run Release again with the same version: this time `main` already has the bump, so the run tags it.
3. **release** creates the GitHub Release for the tag, with the notes and the DocC archives attached.

The package builds from source, so the tag is the release: Swift Package Manager can resolve the version as soon as **prepare** pushes it. If **release** fails after that, re-run just that job.

## Versioning

Strict [semver](https://semver.org): `MAJOR` for anything that can break an app (removing or renaming public API, changing a behavior contract), with a migration note in the release notes; `MINOR` for backwards-compatible additions; `PATCH` for bug fixes only. Apps pin "Up to Next Major", so a breaking change in a minor or patch release reaches them without warning. For a risky or large release, cut `X.Y.Z-rc.1` first: semver ranges skip pre-releases, so only apps that ask for that exact version get it.

## Reporting a security issue

Please don't open a public issue. See [SECURITY.md](SECURITY.md).

## License

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
