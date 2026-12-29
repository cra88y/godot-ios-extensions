#if canImport(UIKit)
import PhotosUI
import SwiftGodotRuntime
import UIKit
import UniformTypeIdentifiers

// Shows the system's video picker over Godot's view. It runs outside the app, so it needs no Photos permission. One for
// the app, since UIKit presents one screen at a time whoever asks; a second request is answered at once.
@MainActor
final class VideoPicker: NSObject, PHPickerViewControllerDelegate {
	static let shared = VideoPicker()

	private var onPick: Callable?

	func show(onPick: Callable) {
		let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
		let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
		var top = scene?.keyWindow?.rootViewController
		while let presented = top?.presentedViewController { top = presented }
		guard self.onPick == nil, let top else {
			onPick.callDeferred(Variant(""), Variant("The video picker can't open right now"))
			return
		}
		self.onPick = onPick
		var wanted = PHPickerConfiguration()
		wanted.filter = .videos
		// As it was filmed: converting a long video first can take minutes.
		wanted.preferredAssetRepresentationMode = .current
		let picker = PHPickerViewController(configuration: wanted)
		picker.delegate = self
		top.present(picker, animated: true)
	}

	// Also called, with nothing picked, for Cancel and for a swipe away.
	func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
		picker.dismiss(animated: true)
		guard let onPick else { return }
		self.onPick = nil
		guard let video = results.first?.itemProvider else {
			onPick.callDeferred(Variant(""), Variant(""))
			return
		}
		// The file is gone once this handler returns.
		video.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { file, error in
			do {
				guard let file else { throw error ?? Failure("The video could not be read") }
				let kept = try Self.keep(file)
				onPick.callDeferred(Variant(kept.path), Variant(""))
			} catch {
				onPick.callDeferred(Variant(""), Variant(error.localizedDescription))
			}
		}
	}

	private nonisolated static func keep(_ file: URL) throws -> URL {
		let folder = URL.documentsDirectory.appending(path: "studio_media", directoryHint: .isDirectory)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		let kept = folder.appending(path: UUID().uuidString).appendingPathExtension(file.pathExtension)
		try FileManager.default.copyItem(at: file, to: kept)
		return kept
	}
}
#endif
