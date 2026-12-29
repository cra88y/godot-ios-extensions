@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import PhotosUI
import SwiftGodotRuntime
#if canImport(UIKit)
import UIKit
#endif
import UniformTypeIdentifiers

extension Callable: @retroactive @unchecked Sendable {}

#initSwiftExtension(
	cdecl: "swift_entry_point",
	types: [
		VideoReader.self
	]
)

// Reads metadata and RGBA8 frames from a local .mp4/.mov file via AVAssetReader/AVAssetImageGenerator.
// Pairs with VideoWriter so external video clips plug into Block Studio's IClipMedia contract on iOS.
@Godot
class VideoReader: RefCounted, @unchecked Sendable {

	private var asset: AVURLAsset?
	private var generator: AVAssetImageGenerator?
	private var width: Int = 0
	private var height: Int = 0
	private var durationSeconds: Double = 0
	private var lastError = ""

	@Callable(autoSnakeCase: true)
	func open(path: String) -> Bool {
		close()
		let url = URL(fileURLWithPath: path)
		guard FileManager.default.fileExists(atPath: url.path) else {
			lastError = "File not found: \(path)"
			return false
		}
		let asset = AVURLAsset(url: url)
		let gen = AVAssetImageGenerator(asset: asset)
		gen.appliesPreferredTrackTransform = true
		gen.requestedTimeToleranceBefore = CMTime(seconds: 0.03, preferredTimescale: 600)
		gen.requestedTimeToleranceAfter = CMTime(seconds: 0.03, preferredTimescale: 600)
		self.asset = asset
		self.generator = gen
		switch Self.facts(of: asset) {
		case .success(let facts):
			self.durationSeconds = facts.seconds
			self.width = Int(abs(facts.shown.width).rounded())
			self.height = Int(abs(facts.shown.height).rounded())
			self.lastError = ""
			return durationSeconds.isFinite && durationSeconds > 0
		case .failure(let error):
			close()
			lastError = "\(error)"
			return false
		}
	}

	private struct Facts: Sendable {
		var seconds = 0.0
		var shown = CGSize.zero
	}

	// Written once by the task before it signals, and read only after the wait.
	private final class Answer: @unchecked Sendable {
		var result: Result<Facts, Error> = .success(Facts())
	}

	// AVFoundation only answers asynchronously and open answers its caller, so this waits. The task runs off Godot's
	// thread and needs nothing from it, so the wait cannot hold up what it waits for.
	private static func facts(of asset: AVURLAsset) -> Result<Facts, Error> {
		let answer = Answer()
		let done = DispatchSemaphore(value: 0)
		Task.detached {
			do {
				var facts = Facts(seconds: try await asset.load(.duration).seconds)
				if let track = try await asset.loadTracks(withMediaType: .video).first {
					let (size, turn) = try await track.load(.naturalSize, .preferredTransform)
					facts.shown = size.applying(turn)
				}
				answer.result = .success(facts)
			} catch {
				answer.result = .failure(error)
			}
			done.signal()
		}
		done.wait()
		return answer.result
	}

	@Callable(autoSnakeCase: true)
	func close() {
		generator?.cancelAllCGImageGeneration()
		generator = nil
		asset = nil
		width = 0
		height = 0
		durationSeconds = 0
	}

	@Callable(autoSnakeCase: true)
	func getWidth() -> Int { width }

	@Callable(autoSnakeCase: true)
	func getHeight() -> Int { height }

	@Callable(autoSnakeCase: true)
	func getDuration() -> Double { durationSeconds }

	@Callable(autoSnakeCase: true)
	func getLastError() -> String { lastError }

	// Opens the native iOS PHPickerViewController (videos only), copies the picked file into Documents/studio_media,
	// and calls back with (path, error) via callDeferred. No-op error on non-UIKit (macOS check-api) builds.
	@Callable(autoSnakeCase: true)
	func pickVideo(onComplete: Callable) {
		#if canImport(UIKit)
		DispatchQueue.main.async {
			guard let scene = UIApplication.shared.connectedScenes
				.compactMap({ $0 as? UIWindowScene })
				.first(where: { $0.activationState == .foregroundActive }),
				let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
			else {
				onComplete.callDeferred(Variant(""), Variant("No active window to present photo picker."))
				return
			}
			var top = root
			while let presented = top.presentedViewController { top = presented }
			var config = PHPickerConfiguration(photoLibrary: .shared())
			config.filter = .videos
			config.selectionLimit = 1
			config.preferredAssetRepresentationMode = .current
			let picker = PHPickerViewController(configuration: config)
			let delegate = VideoPickerDelegate(onComplete: onComplete)
			picker.delegate = delegate
			objc_setAssociatedObject(picker, &VideoPickerDelegate.key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
			top.present(picker, animated: true)
		}
		#else
		onComplete.callDeferred(Variant(""), Variant("Native photo picker is iOS-only."))
		#endif
	}

	// Returns an RGBA8 PackedByteArray for a decoded frame at timeSeconds, or empty on failure.
	@Callable(autoSnakeCase: true)
	func readFrameRgba(timeSeconds: Double, maxSide: Int) -> PackedByteArray {
		guard let gen = generator else {
			lastError = "No video open"
			return PackedByteArray()
		}
		if maxSide > 0 {
			gen.maximumSize = CGSize(width: maxSide, height: maxSide)
		}
		let cm = CMTime(seconds: max(0, timeSeconds), preferredTimescale: 600)
		do {
			let cg = try gen.copyCGImage(at: cm, actualTime: nil)
			let w = cg.width
			let h = cg.height
			let bytesPerRow = w * 4
			var buf = [UInt8](repeating: 0, count: h * bytesPerRow)
			guard let ctx = CGContext(
				data: &buf,
				width: w,
				height: h,
				bitsPerComponent: 8,
				bytesPerRow: bytesPerRow,
				space: CGColorSpaceCreateDeviceRGB(),
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			) else {
				lastError = "CGContext creation failed"
				return PackedByteArray()
			}
			ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
			return PackedByteArray(buf)
		} catch {
			lastError = "\(error)"
			return PackedByteArray()
		}
	}
}

#if canImport(UIKit)
private final class VideoPickerDelegate: NSObject, PHPickerViewControllerDelegate, @unchecked Sendable {
	nonisolated(unsafe) static var key: UInt8 = 0
	private let onComplete: Callable

	init(onComplete: Callable) {
		self.onComplete = onComplete
		super.init()
	}

	func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
		picker.dismiss(animated: true)
		guard let provider = results.first?.itemProvider,
			provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier)
		else {
			onComplete.callDeferred(Variant(""), Variant(""))
			return
		}
		let callback = self.onComplete
		provider.loadFileRepresentation(forTypeIdentifier: UTType.movie.identifier) { url, error in
			if let error {
				callback.callDeferred(Variant(""), Variant(error.localizedDescription))
				return
			}
			guard let url else {
				callback.callDeferred(Variant(""), Variant("Video file unavailable."))
				return
			}
			let fm = FileManager.default
			guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
				callback.callDeferred(Variant(""), Variant("Documents directory unavailable."))
				return
			}
			let dir = docs.appendingPathComponent("studio_media", isDirectory: true)
			do {
				try fm.createDirectory(at: dir, withIntermediateDirectories: true)
				let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension
				let dest = dir.appendingPathComponent("\(UUID().uuidString).\(ext)")
				try fm.copyItem(at: url, to: dest)
				callback.callDeferred(Variant(dest.path), Variant(""))
			} catch {
				callback.callDeferred(Variant(""), Variant(error.localizedDescription))
			}
		}
	}
}
#endif
