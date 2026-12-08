// swift-tools-version: 6.0

import PackageDescription

// The plugins the game ships compile under Swift 6, where unsafe sharing across threads is a hard error. Warnings
// stay visible but are not fatal: Apple deprecates APIs every year, and a runner's Xcode update must not break a build.
let strict: [SwiftSetting] = [
	.swiftLanguageMode(.v6),
]

// Upstream plugins the game does not ship, built as upstream left them.
let legacy: [SwiftSetting] = [
	.unsafeFlags(["-suppress-warnings"]),
	.swiftLanguageMode(.v5),
]

let package = Package(
	name: "iOS Plugins",
	platforms: [
		.iOS(.v17),
		.macOS(.v14),
	],

	// MARK: Products
	products: [
		.library(
			name: "Bonjour",
			type: .dynamic,
			targets: ["Bonjour"]
		),
		.library(
			name: "Display",
			type: .dynamic,
			targets: ["Display"]
		),
		.library(
			name: "GameCenter",
			type: .dynamic,
			targets: ["GameCenter"]
		),
		.library(
			name: "Haptics",
			type: .dynamic,
			targets: ["Haptics"]
		),
		.library(
			name: "InAppPurchase",
			type: .dynamic,
			targets: ["InAppPurchase"]
		),
		.library(
			name: "Notifications",
			type: .dynamic,
			targets: ["Notifications"]
		),
		.library(
			name: "Settings",
			type: .dynamic,
			targets: ["Settings"]
		),
	],

	// MARK: Dependencies
	dependencies: [
		// Prebuilt XCFrameworks plus a prebuilt macro plugin: neither SwiftGodot nor swift-syntax compiles here.
		// The plugins link only SwiftGodotRuntime (core variants, Object, RefCounted); the full Godot API binding
		// is the bulk of SwiftGodot's size and nothing here calls it.
		.package(url: "https://github.com/migueldeicaza/SwiftGodotBinary", exact: "0.99.2")
	],

	// MARK: Targets
	targets: [
		.target(
			name: "Bonjour",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: legacy
		),
		.target(
			name: "Display",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: strict
		),
		.target(
			name: "GameCenter",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: strict
		),
		.target(
			name: "Haptics",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: legacy
		),
		.target(
			name: "InAppPurchase",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: strict
		),
		.target(
			name: "Notifications",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: legacy
		),
		.target(
			name: "Settings",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: legacy
		),
	]
)
