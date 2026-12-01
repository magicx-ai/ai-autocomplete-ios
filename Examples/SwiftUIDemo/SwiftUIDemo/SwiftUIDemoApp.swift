//
//  SwiftUIDemoApp.swift
//  SwiftUIDemo
//

import SwiftUI

@main
struct SwiftUIDemoApp: App {
    init() {
        // Route the SDK's debug network observer into the Network tab's store.
        // Demo-only: the seam is nil in any consumer of the released SDK.
        NetworkLogCapture.install(into: .shared)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
