import GameKit
import SwiftGodotRuntime

#if canImport(UIKit)
import UIKit
typealias SignInController = UIViewController
#else
import AppKit
typealias SignInController = NSViewController
#endif

#initSwiftExtension(
	cdecl: "swift_entry_point",
	types: [
		GameCenter.self,
		GameCenterPlayerLocal.self,
		GameCenterAchievement.self,
		GameCenterAchievementDescription.self,
	]
)

let OK: Int = 0

// A Callable only ever leaves this file through callDeferred, which Godot queues under a lock for its main loop, so
// handing one to another isolation domain is safe. SwiftGodot does not say so; this is the one type vouched for here.
extension Callable: @retroactive @unchecked Sendable {}

// Game Center bridge. Every callable that takes onComplete calls it exactly once, deferred onto Godot's main loop:
// with OK and its result, or with GameKit's own error code while the detail goes out on log_message. Nothing GameKit returns is
// kept here; GameKit caches and owns that truth, and a copy would go stale and be shared across tasks. All state on
// this object is touched only on the main actor; unchecked because SwiftGodot's base object is not annotated.
@Godot
class GameCenter: RefCounted, @unchecked Sendable {
	@Signal var logMessage: SignalWithArguments<String>
	// GameKit signed in a player no authenticate call was waiting for, such as after an account switch made while the
	// app was in the background. The game asks authenticate again to read who it is.
	@Signal var playerChanged: SimpleSignal

	// GameKit calls the sign-in handler again on every later change of sign-in state, for the life of the app. A
	// caller of authenticate is answered by the first call after it asked; later calls only log.
	private var pendingSignIns: [Callable] = []

	// MARK: Sign-in

	// onComplete: (error: Int, player: GameCenterPlayerLocal)
	@Callable(autoSnakeCase: true)
	func authenticate(onComplete: Callable) {
		Task { @MainActor in
			if GKLocalPlayer.local.isAuthenticated {
				onComplete.callDeferred(Variant(OK), Variant(GameCenterPlayerLocal(GKLocalPlayer.local)))
				return
			}
			pendingSignIns.append(onComplete)
			// Assigning the handler is what starts an attempt, so a retry after a failure assigns it again.
			GKLocalPlayer.local.authenticateHandler = { [weak self] controller, error in
				Task { @MainActor in self?.signInChanged(controller, error) }
			}
		}
	}

	@Callable(autoSnakeCase: true)
	func isAuthenticated() -> Bool {
		GKLocalPlayer.local.isAuthenticated
	}

	// The signed identity the game server checks with Apple before it trusts a Game Center login.
	// onComplete: (error: Int, data: {game_player_id, team_player_id, bundle_id, public_key_url, timestamp, salt, signature})
	@Callable(autoSnakeCase: true)
	func generateServerAuthData(onComplete: Callable) {
		fetch(onComplete, "Fetching server auth data") {
			let player = GKLocalPlayer.local
			let (publicKeyURL, signature, salt, timestamp) = try await player.fetchItemsForIdentityVerificationSignature()
			var data = VariantDictionary()
			data["game_player_id"] = Variant(player.gamePlayerID)
			data["team_player_id"] = Variant(player.teamPlayerID)
			data["bundle_id"] = Variant(Bundle.main.bundleIdentifier ?? "")
			data["public_key_url"] = Variant(publicKeyURL.absoluteString)
			data["timestamp"] = Variant(String(timestamp))
			data["salt"] = Variant(salt.base64EncodedString())
			data["signature"] = Variant(signature.base64EncodedString())
			return Variant(data)
		}
	}

	// MARK: Leaderboards

	// onComplete: (error: Int)
	@Callable(autoSnakeCase: true)
	func submitScore(score: Int, leaderboardIDs: [String], onComplete: Callable) {
		run(onComplete, "Submitting score") {
			try await GKLeaderboard.submitScore(score, context: 0, player: GKLocalPlayer.local, leaderboardIDs: leaderboardIDs)
		}
	}

	// MARK: Achievements

	// Reported straight to Game Center, which shows its own banner once the achievement completes.
	// onComplete: (error: Int)
	@Callable(autoSnakeCase: true)
	func reportAchievement(achievementID: String, percentComplete: Double, onComplete: Callable) {
		run(onComplete, "Reporting achievement") {
			let achievement = GKAchievement(identifier: achievementID)
			achievement.percentComplete = percentComplete
			achievement.showsCompletionBanner = true
			try await GKAchievement.report([achievement])
		}
	}

	// onComplete: (error: Int, achievements: [GameCenterAchievement])
	@Callable(autoSnakeCase: true)
	func getAchievements(onComplete: Callable) {
		fetch(onComplete, "Loading achievements") {
			var result = VariantArray()
			for achievement in try await GKAchievement.loadAchievements() {
				result.append(Variant(GameCenterAchievement(achievement)))
			}
			return Variant(result)
		}
	}

	// onComplete: (error: Int, descriptions: [GameCenterAchievementDescription])
	@Callable(autoSnakeCase: true)
	func getAchievementDescriptions(onComplete: Callable) {
		fetch(onComplete, "Loading achievement descriptions") {
			var result = VariantArray()
			for description in try await GKAchievementDescription.loadAchievementDescriptions() {
				result.append(Variant(GameCenterAchievementDescription(description)))
			}
			return Variant(result)
		}
	}

	// onComplete: (error: Int)
	@Callable(autoSnakeCase: true)
	func resetAchievements(onComplete: Callable) {
		run(onComplete, "Resetting achievements") {
			try await GKAchievement.resetAchievements()
		}
	}

	// MARK: Game Center screens
	// GKAccessPoint.trigger is the iOS 26 successor, but its completion is reported never to fire on 26.0, and a
	// close callback that never fires is the failure this bridge exists to rule out.

	// onClose: () — called once the screen is gone, or at once if it could not be shown.
	@Callable(autoSnakeCase: true)
	func showLeaderboardsOverlay(onClose: Callable) {
		show(onClose) { GKGameCenterViewController(state: .leaderboards) }
	}

	@Callable(autoSnakeCase: true)
	func showLeaderboardOverlay(leaderboardID: String, onClose: Callable) {
		show(onClose) { GKGameCenterViewController(leaderboardID: leaderboardID, playerScope: .global, timeScope: .allTime) }
	}

	@Callable(autoSnakeCase: true)
	func showAchievementsOverlay(onClose: Callable) {
		show(onClose) { GKGameCenterViewController(state: .achievements) }
	}

	// MARK: The only ways a callable answers

	private func run(_ onComplete: Callable, _ action: String, _ work: @escaping @MainActor () async throws -> Void) {
		Task { @MainActor in
			do {
				try await work()
				onComplete.callDeferred(Variant(OK))
			} catch {
				onComplete.callDeferred(Variant(failed(action, error)))
			}
		}
	}

	private func fetch(_ onComplete: Callable, _ action: String, _ work: @escaping @MainActor () async throws -> Variant) {
		Task { @MainActor in
			do {
				let result = try await work()
				onComplete.callDeferred(Variant(OK), result)
			} catch {
				onComplete.callDeferred(Variant(failed(action, error)), nil)
			}
		}
	}

	// Every failure answers with the code GameKit gave, so the game reads one code space (GKError, or the underlying
	// NSError such as a URL error) and never a number of this bridge's own that collides with one of Apple's.
	@MainActor
	private func failed(_ action: String, _ error: Error?) -> Int {
		let code: Int
		if let gkError = error as? GKError {
			code = gkError.code.rawValue
		} else if let error {
			let nsError = error as NSError
			// NSError code 0 is a real code in some domains; it must never read as OK.
			code = nsError.code == OK ? -1 : nsError.code
		} else {
			code = GKError.Code.notAuthenticated.rawValue
		}
		log("\(action) failed (code \(code)): \(error.map { "\($0)" } ?? "not signed in")")
		return code
	}

	private func show(_ onClose: Callable, _ makeScreen: @escaping @MainActor () -> GKGameCenterViewController) {
		Task { @MainActor in
			if !GameKitPresenter.shared.show(makeScreen(), onClose: onClose) {
				log("Game Center screen not shown: another is open or there is no window to show it over")
			}
		}
	}

	@MainActor
	private func log(_ message: String) {
		logMessage.emit(message)
	}

	// MARK: Sign-in state

	@MainActor
	private func signInChanged(_ controller: SignInController?, _ error: Error?) {
		// GameKit hands over its sign-in screen and calls again once the player is done with it.
		if let controller {
			if GameKitPresenter.shared.present(controller) { return }
			log("Game Center sign-in screen could not be shown")
			let waiting = pendingSignIns
			pendingSignIns = []
			for onComplete in waiting { onComplete.callDeferred(Variant(-1), nil) }
			return
		}

		let waiting = pendingSignIns
		pendingSignIns = []
		let local = GKLocalPlayer.local
		guard error == nil, local.isAuthenticated else {
			let code = failed("Game Center sign-in", error)
			for onComplete in waiting { onComplete.callDeferred(Variant(code), nil) }
			return
		}
		if waiting.isEmpty {
			playerChanged.emit()
			return
		}
		let player = Variant(GameCenterPlayerLocal(local))
		for onComplete in waiting { onComplete.callDeferred(Variant(OK), player) }
	}
}
