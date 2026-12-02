import GameKit
import SwiftGodotRuntime

@Godot
class GameCenterAchievement: RefCounted {
	@Export var identifier: String = ""
	@Export var percentComplete: Double = 0
	@Export var isCompleted: Bool = false
	// Unix seconds.
	@Export var lastReportedDate: Double = 0

	convenience init(_ achievement: GKAchievement) {
		self.init()
		identifier = achievement.identifier
		percentComplete = achievement.percentComplete
		isCompleted = achievement.isCompleted
		lastReportedDate = achievement.lastReportedDate.timeIntervalSince1970
	}
}
