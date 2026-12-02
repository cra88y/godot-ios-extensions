import GameKit
import SwiftGodotRuntime

@Godot
class GameCenterAchievementDescription: RefCounted {
	@Export var identifier: String = ""
	@Export var title: String = ""
	@Export var unachievedDescription: String = ""
	@Export var achievedDescription: String = ""
	@Export var maximumPoints: Int = 0
	@Export var isHidden: Bool = false
	@Export var isReplayable: Bool = false
	// Share of players who have it, 0 to 100; -1 while Game Center has not computed it.
	@Export var rarityPercent: Double = -1

	convenience init(_ description: GKAchievementDescription) {
		self.init()
		identifier = description.identifier
		title = description.title
		unachievedDescription = description.unachievedDescription
		achievedDescription = description.achievedDescription
		maximumPoints = description.maximumPoints
		isHidden = description.isHidden
		isReplayable = description.isReplayable
		rarityPercent = description.rarityPercent ?? -1
	}
}
