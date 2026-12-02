#if canImport(Foundation)
import Foundation
import SwiftGodotRuntime

#if canImport(UIKit)
import UIKit
#endif

#initSwiftExtension(
	cdecl: "swift_entry_point",
	types: [
		Display.self
	]
)

// Godot reports the orientation the project is configured with, not the live one, and iOS gives landscape
// safe-area insets symmetrically, so neither says which edge the sensor housing is on. The window scene's
// interface orientation does. Values are UIInterfaceOrientation raw values, 0 when unknown or off iOS.
// Unchecked because SwiftGodot's base object is not annotated; every use of this object's state is on the main actor.
@Godot
class Display: RefCounted, @unchecked Sendable {

	// A 180° turn between the two landscapes changes neither the window size nor the insets, so Godot sends
	// nothing; this is the only notice a layout gets that the housing moved to the other side.
	@Signal var interfaceOrientationChanged: SignalWithArguments<Int>

	#if canImport(UIKit)
	private var observation: NSKeyValueObservation?
	private var lastOrientation = 0
	#endif

	// Godot calls in on its main loop, which on iOS is UIKit's main thread.
	@Callable(autoSnakeCase: true)
	func getInterfaceOrientation() -> Int {
		#if canImport(UIKit)
		return MainActor.assumeIsolated {
			guard let scene = Self.activeScene() else { return 0 }
			observe(scene)
			return scene.effectiveGeometry.interfaceOrientation.rawValue
		}
		#else
		return 0
		#endif
	}

	#if canImport(UIKit)
	// Attached on first query rather than in init, since the scene may not be connected when Godot constructs us.
	@MainActor
	private func observe(_ scene: UIWindowScene) {
		guard observation == nil else { return }
		lastOrientation = scene.effectiveGeometry.interfaceOrientation.rawValue
		observation = scene.observe(\.effectiveGeometry, options: [.new]) { [weak self] scene, _ in
			DispatchQueue.main.async {
				guard let self else { return }
				let orientation = scene.effectiveGeometry.interfaceOrientation.rawValue
				guard orientation != self.lastOrientation else { return }
				self.lastOrientation = orientation
				self.interfaceOrientationChanged.emit(orientation)
			}
		}
	}

	@MainActor
	private static func activeScene() -> UIWindowScene? {
		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
	}
	#endif
}
#endif
