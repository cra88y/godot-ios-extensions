import StoreKit
import SwiftGodotRuntime

@Godot
class IAPProduct: RefCounted {
	static let TYPE_UNKNOWN: Int = 0
	static let TYPE_CONSUMABLE: Int = 1
	static let TYPE_NON_CONSUMABLE: Int = 2
	static let TYPE_AUTO_RENEWABLE: Int = 3
	static let TYPE_NON_RENEWABLE: Int = 4

	@Export var productID: String = ""
	@Export var displayName: String = ""
	@Export var storeDescription: String = ""
	@Export var displayPrice: String = ""
	@Export var type: Int = TYPE_UNKNOWN

	static func typeCode(_ type: Product.ProductType) -> Int {
		switch type {
		case .consumable: return TYPE_CONSUMABLE
		case .nonConsumable: return TYPE_NON_CONSUMABLE
		case .autoRenewable: return TYPE_AUTO_RENEWABLE
		case .nonRenewable: return TYPE_NON_RENEWABLE
		default: return TYPE_UNKNOWN
		}
	}
}
