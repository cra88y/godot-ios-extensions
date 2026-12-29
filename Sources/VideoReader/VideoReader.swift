@preconcurrency import AVFoundation
import SwiftGodotRuntime

#initSwiftExtension(
	cdecl: "swift_entry_point",
	types: [
		VideoReader.self
	]
)

// A Callable only ever leaves this module through callDeferred, which Godot queues under a lock for its main loop.
extension Callable: @retroactive @unchecked Sendable {}

// Reads a video file for a game that draws it: what it is, then single frames as RGBA8. Nothing here waits. Every
// answer arrives on Godot's main loop, once, with an error that is empty when it worked.
@Godot
class VideoReader: RefCounted, @unchecked Sendable {

	// Only touched from Godot's thread.
	private var video: Video?

	deinit {
		video?.cancel()
	}

	// Answers (seconds, width, height, error), sized as the video is shown. Frames come no larger than maxSide.
	@Callable(autoSnakeCase: true)
	func open(path: String, maxSide: Int, onOpen: Callable) {
		close()
		let video = Video(path: path, maxSide: maxSide)
		self.video = video
		Task {
			do {
				let facts = try await video.facts()
				onOpen.callDeferred(Variant(facts.seconds), Variant(facts.width), Variant(facts.height), Variant(""))
			} catch {
				onOpen.callDeferred(Variant(0.0), Variant(0), Variant(0), Variant("\(error)"))
			}
		}
	}

	// Answers (pixels, width, height, error).
	@Callable(autoSnakeCase: true)
	func readFrame(seconds: Double, onFrame: Callable) {
		guard let video else {
			onFrame.callDeferred(Variant(PackedByteArray()), Variant(0), Variant(0), Variant("No video is open"))
			return
		}
		Task {
			do {
				let frame = try await video.frame(at: seconds)
				onFrame.callDeferred(
					Variant(PackedByteArray(frame.pixels)), Variant(frame.width), Variant(frame.height), Variant(""))
			} catch {
				onFrame.callDeferred(Variant(PackedByteArray()), Variant(0), Variant(0), Variant("\(error)"))
			}
		}
	}

	// Frames still being read answer with an error.
	@Callable(autoSnakeCase: true)
	func close() {
		video?.cancel()
		video = nil
	}

	// Lets the player pick one video and copies it into Documents/studio_media. Answers (path, error), both empty when
	// they backed out.
	@Callable(autoSnakeCase: true)
	func pickVideo(onPick: Callable) {
		#if canImport(UIKit)
		Task { @MainActor in VideoPicker.shared.show(onPick: onPick) }
		#else
		onPick.callDeferred(Variant(""), Variant("Picking a video needs iOS"))
		#endif
	}
}

struct Failure: LocalizedError, CustomStringConvertible {
	let description: String
	var errorDescription: String? { description }
	init(_ description: String) { self.description = description }
}

// One open file. Set up whole and never changed, so any number of tasks can read from it at once.
private final class Video: @unchecked Sendable {
	private let asset: AVURLAsset
	private let frames: AVAssetImageGenerator

	init(path: String, maxSide: Int) {
		asset = AVURLAsset(url: URL(fileURLWithPath: path))
		frames = AVAssetImageGenerator(asset: asset)
		frames.appliesPreferredTrackTransform = true
		frames.maximumSize = CGSize(width: maxSide, height: maxSide)
		// Within a frame at 30 a second; exact would decode from the last keyframe every time.
		let near = CMTime(value: 1, timescale: 30)
		frames.requestedTimeToleranceBefore = near
		frames.requestedTimeToleranceAfter = near
	}

	func facts() async throws -> (seconds: Double, width: Int, height: Int) {
		guard let track = try await asset.loadTracks(withMediaType: .video).first else {
			throw Failure("There is no picture in \(asset.url.lastPathComponent)")
		}
		let seconds = try await asset.load(.duration).seconds
		guard seconds.isFinite, seconds > 0 else { throw Failure("\(asset.url.lastPathComponent) has no length") }
		let (size, turn) = try await track.load(.naturalSize, .preferredTransform)
		// A turned video comes out with a negative side.
		let shown = CGRect(origin: .zero, size: size).applying(turn)
		return (seconds, Int(shown.width.rounded()), Int(shown.height.rounded()))
	}

	func frame(at seconds: Double) async throws -> (pixels: [UInt8], width: Int, height: Int) {
		let image = try await frames.image(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600)).image
		let (width, height) = (image.width, image.height)
		guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { throw Failure("sRGB is unavailable") }
		var pixels = [UInt8](repeating: 0, count: width * height * 4)
		let drawn = pixels.withUnsafeMutableBytes { memory -> Bool in
			guard let context = CGContext(
				data: memory.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
				space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
			else { return false }
			context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
			return true
		}
		guard drawn else { throw Failure("No memory for a \(width)x\(height) frame") }
		return (pixels, width, height)
	}

	func cancel() { frames.cancelAllCGImageGeneration() }
}
