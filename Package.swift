// swift-tools-version: 6.2
import PackageDescription
// Same language mode and default isolation as the app target.
let settings: [SwiftSetting] = [.swiftLanguageMode(.v5), .defaultIsolation(MainActor.self), .enableUpcomingFeature("NonisolatedNonsendingByDefault")]
let package = Package(name: "calorietracker", targets: [
    .target(name: "calorietracker", swiftSettings: settings),
    .testTarget(name: "calorietrackerTests", dependencies: ["calorietracker"], swiftSettings: [.swiftLanguageMode(.v5)]),
])
