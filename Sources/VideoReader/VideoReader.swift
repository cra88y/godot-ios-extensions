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

// Reads a video file for a game that draws it: what it is, then single frames as RGBA8 and its sound. Nothing here waits. Every
// answer arrives on Godot's main loop, once, with an error that is empty when it worked.
@Godot
class VideoReader: RefCounted, @unchecked Sendable {

	// Only touched from Godot's thread.
	private var video: Video?

	deinit {
		video?.cancel()
	}

	// Answers (seconds, width, height, error), sized as the video is shown. Frames come no larger than maxSide. Exact ones
	// are the very frame on screen at a moment, for saving; the others are quicker and may be a thirtieth of a second off.
	@Callable(autoSnakeCase: true)
	func open(path: String, maxSide: Int, exact: Bool, onOpen: Callable) {
		close()
		let video = Video(path: path, maxSide: maxSide, exact: exact)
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

	// Answers (samples, error) for that stretch: 16 bit stereo at 48000 a second, and none at all for a silent video.
	@Callable(autoSnakeCase: true)
	func readSound(from: Double, to: Double, onSound: Callable) {
		guard let video else {
			onSound.callDeferred(Variant(PackedByteArray()), Variant("No video is open"))
			return
		}
		Task.detached(priority: .userInitiated) {
			do {
				let samples = try await video.sound(from: from, to: to)
				onSound.callDeferred(Variant(PackedByteArray(samples)), Variant(""))
			} catch {
				onSound.callDeferred(Variant(PackedByteArray()), Variant("\(error)"))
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

	init(path: String, maxSide: Int, exact: Bool) {
		asset = AVURLAsset(url: URL(fileURLWithPath: path))
		frames = AVAssetImageGenerator(asset: asset)
		frames.appliesPreferredTrackTransform = true
		frames.maximumSize = CGSize(width: maxSide, height: maxSide)
		// Exact decodes from the last keyframe every time.
		let near = exact ? .zero : CMTime(value: 1, timescale: 30)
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

	func sound(from: Double, to: Double) async throws -> [UInt8] {
		guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
		let (rate, frameBytes) = (48000.0, 4)
		let start = max(0, from)
		let length = max(0, Int(((to - start) * rate).rounded()))
		guard length > 0 else { return [] }
		let reader = try AVAssetReader(asset: asset)
		reader.timeRange = CMTimeRange(
			start: CMTime(seconds: start, preferredTimescale: 48000), duration: CMTime(value: CMTimeValue(length), timescale: 48000))
		let output = AVAssetReaderTrackOutput(
			track: track,
			outputSettings: [
				AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16,
				AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
			])
		output.alwaysCopiesSampleData = false
		guard reader.canAdd(output) else { throw Failure("The sound of \(asset.url.lastPathComponent) can't be read") }
		reader.add(output)
		guard reader.startReading() else { throw reader.error ?? Failure("The sound can't be read") }
		var samples = [UInt8](repeating: 0, count: length * frameBytes)
		while let buffer = output.copyNextSampleBuffer() {
			guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
			// Put where it says it belongs: sound can start after the picture does, and the first buffer before what was asked.
			let at = Int(((CMSampleBufferGetPresentationTimeStamp(buffer).seconds - start) * rate).rounded()) * frameBytes
			let skip = max(0, -at)
			let count = min(CMBlockBufferGetDataLength(block) - skip, samples.count - max(0, at))
			guard count > 0 else { continue }
			let copied = samples.withUnsafeMutableBytes { memory -> OSStatus in
				guard let base = memory.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
				return CMBlockBufferCopyDataBytes(block, atOffset: skip, dataLength: count, destination: base + max(0, at))
			}
			guard copied == kCMBlockBufferNoErr else { throw Failure("The sound could not be copied (\(copied))") }
		}
		guard reader.status == .completed else { throw reader.error ?? Failure("The sound stopped short") }
		return samples
	}

	func cancel() { frames.cancelAllCGImageGeneration() }
}
