import StoreKit
import SwiftGodotRuntime

#initSwiftExtension(
	cdecl: "swift_entry_point",
	types: [
		InAppPurchase.self,
		IAPProduct.self,
	]
)

let OK: Int = 0

// A Callable only ever leaves this file through callDeferred, which Godot queues under a lock for its main loop, so
// handing one to a task is safe. Vouched for narrowly, as in GameCenter, rather than silencing the whole module.
extension Callable: @retroactive @unchecked Sendable {}

// StoreKit 2 bridge. The game server validates every transaction with Apple and is the only judge of it, so this
// plugin decides nothing: it hands every transaction over, verified on device or not, and finishes one only when the
// client relays the server's verdict, or when it is a revocation, which grants nothing. Finishing a transaction here
// on a failed local check would consume a paid purchase the server never saw.
@Godot
class InAppPurchase: RefCounted, @unchecked Sendable {
	enum InAppPurchaseStatus: Int {
		case purchaseOK = 0
		case purchasePendingAuthorization = 3
		case purchaseCancelledByUser = 4
	}
	enum InAppPurchaseError: Int, Error {
		case failedToGetProducts = 1
		case purchaseFailed = 2
		case noSuchProduct = 3
		case failedToRestorePurchases = 4
		case userCancelled = 5
	}

	// (productID, jws, transactionId, originalTransactionId)
	@Signal var productPurchased: SignalWithArguments<String, String, String, String>
	// (productID, revocationDateMs, revocationReason, transactionId, originalTransactionId)
	@Signal var productRevoked: SignalWithArguments<String, String, String, String, String>

	// Only touched from Godot's thread, in initialize and deinit.
	private var updateListenerTask: Task<Void, Never>?

	deinit {
		updateListenerTask?.cancel()
	}

	// Starts listening before sweeping, so a transaction that lands mid-sweep is still heard. A second call replaces
	// the listener rather than adding one, or every update would be delivered twice.
	@Callable
	func initialize(productIDs: [String], onComplete: Callable) {
		updateListenerTask?.cancel()
		updateListenerTask = Task.detached { [weak self] in
			for await result in Transaction.updates {
				guard let self else { return }
				await self.deliver(result)
			}
		}
		Task {
			await sweepUnfinished()
			onComplete.callDeferred()
		}
	}

	// The server grants only to the account the token names, so a purchase without a valid token would charge the
	// player for something no account can claim. It is refused before StoreKit can charge.
	@Callable
	func purchase(_ productID: String, appAccountToken: String, onComplete: Callable) {
		guard let token = UUID(uuidString: appAccountToken) else {
			GD.pushError("IAP purchase refused, appAccountToken is not a UUID: \(appAccountToken)")
			onComplete.callDeferred(Variant(InAppPurchaseError.purchaseFailed.rawValue), nil)
			return
		}
		Task {
			let product: Product
			do {
				guard let found = try await Product.products(for: [productID]).first else {
					GD.pushError("IAP Product doesn't exist: \(productID)")
					onComplete.callDeferred(Variant(InAppPurchaseError.noSuchProduct.rawValue), nil)
					return
				}
				product = found
			} catch {
				GD.pushError("IAP failed to load \(productID): \(error)")
				onComplete.callDeferred(Variant(InAppPurchaseError.failedToGetProducts.rawValue), nil)
				return
			}

			do {
				switch try await product.purchase(options: [.appAccountToken(token)]) {
				case .success(let result):
					await deliver(result)
					onComplete.callDeferred(Variant(OK), Variant(InAppPurchaseStatus.purchaseOK.rawValue))
				case .pending:
					onComplete.callDeferred(Variant(OK), Variant(InAppPurchaseStatus.purchasePendingAuthorization.rawValue))
				case .userCancelled:
					onComplete.callDeferred(Variant(OK), Variant(InAppPurchaseStatus.purchaseCancelledByUser.rawValue))
				@unknown default:
					onComplete.callDeferred(Variant(InAppPurchaseError.purchaseFailed.rawValue), nil)
				}
			} catch {
				GD.pushError("IAP purchase of \(productID) failed: \(error)")
				onComplete.callDeferred(Variant(InAppPurchaseError.purchaseFailed.rawValue), nil)
			}
		}
	}

	// Queried fresh each time; StoreKit caches products itself, and a cache here could hide one that loads later.
	// onComplete: (error: Int, products: [IAPProduct])
	@Callable(autoSnakeCase: true)
	func getProducts(identifiers: [String], onComplete: Callable) {
		Task {
			do {
				var products = VariantArray()
				for storeProduct in try await Product.products(for: identifiers) {
					let product = IAPProduct()
					product.productID = storeProduct.id
					product.displayName = storeProduct.displayName
					product.displayPrice = storeProduct.displayPrice
					product.storeDescription = storeProduct.description
					product.type = IAPProduct.typeCode(storeProduct.type)
					products.append(Variant(product))
				}
				onComplete.callDeferred(Variant(OK), Variant(products))
			} catch {
				GD.pushError("IAP failed to load products: \(error)")
				onComplete.callDeferred(Variant(InAppPurchaseError.failedToGetProducts.rawValue), nil)
			}
		}
	}

	// Consumables never appear in currentEntitlements, so one whose validation failed on a network error is only
	// recoverable from the unfinished queue.
	@Callable(autoSnakeCase: true)
	func sweepUnfinishedTransactions(onComplete: Callable) {
		Task {
			await sweepUnfinished()
			onComplete.callDeferred(Variant(OK))
		}
	}

	// onComplete: (error: Int, result: {productID: "jws|transactionId|originalTransactionId"})
	@Callable(autoSnakeCase: true)
	func restoreAndReconcile(onComplete: Callable) {
		Task {
			do {
				try await AppStore.sync()
				var result = VariantDictionary()
				for await entitlement in Transaction.currentEntitlements {
					let transaction = entitlement.unsafePayloadValue
					result[Variant(transaction.productID)] = Variant(
						"\(entitlement.jwsRepresentation)|\(transaction.id)|\(transaction.originalID)")
				}
				onComplete.callDeferred(Variant(OK), Variant(result))
			} catch StoreKitError.userCancelled {
				GD.print("IAP restore cancelled by user")
				onComplete.callDeferred(Variant(InAppPurchaseError.userCancelled.rawValue), nil)
			} catch is CancellationError {
				GD.print("IAP restore cancelled")
				onComplete.callDeferred(Variant(InAppPurchaseError.userCancelled.rawValue), nil)
			} catch {
				GD.pushError("IAP restore failed: \(error)")
				onComplete.callDeferred(Variant(InAppPurchaseError.failedToRestorePurchases.rawValue), nil)
			}
		}
	}

	// What the Apple ID on this device owns, whichever game account bought it. Unlike restoreAndReconcile it skips
	// AppStore.sync, so it never asks the player to sign in; revoked and refunded items are already left out.
	// onComplete: (error: Int, productIDs: [String])
	@Callable(autoSnakeCase: true)
	func ownedProductIds(onComplete: Callable) {
		Task {
			var ids = VariantArray()
			for await entitlement in Transaction.currentEntitlements {
				if case .verified(let transaction) = entitlement {
					ids.append(Variant(transaction.productID))
				}
			}
			onComplete.callDeferred(Variant(OK), Variant(ids))
		}
	}

	// Called once the server has granted or rejected the transaction. Not finding it is the normal outcome of a
	// second finish for the same transaction, reported apart from success only for the log.
	// onComplete: (error: Int)
	@Callable(autoSnakeCase: true)
	func finishTransaction(transactionId: String, onComplete: Callable) {
		Task {
			for await result in Transaction.unfinished {
				let transaction = result.unsafePayloadValue
				if String(transaction.id) == transactionId {
					await transaction.finish()
					onComplete.callDeferred(Variant(OK))
					return
				}
			}
			onComplete.callDeferred(Variant(InAppPurchaseError.noSuchProduct.rawValue))
		}
	}

	private func sweepUnfinished() async {
		for await result in Transaction.unfinished {
			await deliver(result)
		}
	}

	// A revocation is acted on only when verified, since an unverified one could be forged to strip a purchase; it
	// is finished either way because it grants nothing. App Store Server Notifications tell the server independently.
	private func deliver(_ result: VerificationResult<Transaction>) async {
		let transaction = result.unsafePayloadValue
		let txId = String(transaction.id)
		let origTxId = String(transaction.originalID)

		guard let revoked = transaction.revocationDate else {
			let jws = result.jwsRepresentation
			await MainActor.run { self.productPurchased.emit(transaction.productID, jws, txId, origTxId) }
			return
		}

		if case .verified = result {
			let revokedMs = String(Int64(revoked.timeIntervalSince1970 * 1000))
			let reason = transaction.revocationReason == .developerIssue ? "developer_issue" : "other"
			await MainActor.run { self.productRevoked.emit(transaction.productID, revokedMs, reason, txId, origTxId) }
		}
		await transaction.finish()
	}
}
