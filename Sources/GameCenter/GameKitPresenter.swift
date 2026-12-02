import GameKit
import SwiftGodotRuntime

#if canImport(UIKit)
import UIKit
#endif

// Shows GameKit's own screens over Godot's view, one at a time: UIKit will not present over a controller that is
// already presenting, so a second request is answered at once instead of waiting on a close that cannot come. A
// screen can leave by its Done button or by a swipe, and either way onClose runs exactly once. One for the app,
// since UIKit presents one screen at a time whoever asks.
@MainActor
final class GameKitPresenter: NSObject, GKGameCenterControllerDelegate {
	static let shared = GameKitPresenter()

	private var onClose: Callable?

	func show(_ screen: GKGameCenterViewController, onClose: Callable) -> Bool {
		#if canImport(UIKit)
		guard self.onClose == nil else {
			onClose.callDeferred()
			return false
		}
		screen.gameCenterDelegate = self
		screen.presentationController?.delegate = self
		guard present(screen) else {
			onClose.callDeferred()
			return false
		}
		self.onClose = onClose
		return true
		#else
		onClose.callDeferred()
		return false
		#endif
	}

	nonisolated func gameCenterViewControllerDidFinish(_ screen: GKGameCenterViewController) {
		#if canImport(UIKit)
		MainActor.assumeIsolated {
			screen.dismiss(animated: true) { self.closed() }
		}
		#endif
	}

	private func closed() {
		let callback = onClose
		onClose = nil
		callback?.callDeferred()
	}

	#if canImport(UIKit)
	func present(_ controller: UIViewController) -> Bool {
		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
		var top = (scene?.keyWindow ?? scene?.windows.first)?.rootViewController
		while let presented = top?.presentedViewController { top = presented }
		guard let top else { return false }
		top.present(controller, animated: true)
		return true
	}
	#else
	func present(_ controller: SignInController) -> Bool { false }
	#endif
}

#if canImport(UIKit)
extension GameKitPresenter: UIAdaptivePresentationControllerDelegate {
	nonisolated func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
		MainActor.assumeIsolated { closed() }
	}
}
#endif
