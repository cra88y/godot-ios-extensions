// swift-tools-version: 6.0

import PackageDescription

var swiftSettings: [SwiftSetting] = [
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
			swiftSettings: swiftSettings
		),
		.target(
			name: "Display",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: swiftSettings
		),
		.target(
			name: "GameCenter",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: swiftSettings
		),
		.target(
			name: "Haptics",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: swiftSettings
		),
		.target(
			name: "InAppPurchase",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: swiftSettings
		),
		.target(
			name: "Settings",
			dependencies: [.product(name: "SwiftGodotRuntime", package: "SwiftGodotBinary")],
			swiftSettings: swiftSettings
		),
	]
)
