#if canImport(UserNotifications)

import UserNotifications
import SwiftGodotRuntime

#initSwiftExtension(
	cdecl: "swift_entry_point",
	types: [
		Notifications.self
	]
)

// Local reminders only: no APNs token, so no push entitlement, server secret or privacy-label change.
// The game cancels on every foreground, so nothing needs to present while the app is open.
@Godot
class Notifications: RefCounted {

	// Asking again after the player has answered shows nothing, so the game may call this on every qualifying claim.
	@Callable(autoSnakeCase: true)
	func requestAuthorization() {
		UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
			if let error {
				GD.pushError("Notification authorization failed: \(error)")
			}
		}
	}

	// Scheduling without authorization is accepted and never delivered, so the caller need not check first.
	// Reusing an id replaces the pending request, which keeps at most one reminder per id.
	@Callable(autoSnakeCase: true)
	func schedule(id: String, title: String, body: String, seconds: Double) {
		guard seconds > 0 else { return }
		let content = UNMutableNotificationContent()
		content.title = title
		content.body = body
		content.sound = .default
		let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
		let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
		UNUserNotificationCenter.current().add(request) { error in
			if let error {
				GD.pushError("Notification schedule failed: \(error)")
			}
		}
	}

	@Callable(autoSnakeCase: true)
	func cancel(id: String) {
		let center = UNUserNotificationCenter.current()
		center.removePendingNotificationRequests(withIdentifiers: [id])
		center.removeDeliveredNotifications(withIdentifiers: [id])
	}
}
#endif  // UserNotifications
