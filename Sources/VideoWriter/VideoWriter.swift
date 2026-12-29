@preconcurrency import AVFoundation
@preconcurrency import Metal
import MetalPerformanceShaders
import Photos
import SwiftGodotRuntime
import os

#initSwiftExtension(
	cdecl: "swift_entry_point",
	types: [
		VideoWriter.self
	]
)

// A Callable only ever leaves this file through callDeferred, which Godot queues under a lock for its main loop.
extension Callable: @retroactive @unchecked Sendable {}

// Saves drawn frames as an .mp4. A frame stays on the GPU the whole way: Godot's texture is converted straight into the
// encoder's own buffer, on Godot's own command queue, so it is read after the frame that drew it and before the next.
//
// The caller passes RenderingDevice.get_driver_resource handles, from frame_post_draw on the render thread, and only
// when the rendering driver is "metal": any other driver's handle is not a Metal object and using it would crash.
@Godot
class VideoWriter: RefCounted, @unchecked Sendable {

	// Only touched from Godot's thread.
	private var take: Take?
	private var refusal = ""

	deinit {
		take?.cancel()
	}

	// soundPath is a real file path, or empty for a silent video. False means nothing started, and finish says why.
	@Callable(autoSnakeCase: true)
	func start(width: Int, height: Int, fps: Int, soundPath: String) -> Bool {
		cancel()
		do {
			take = try Take(width: width, height: height, fps: fps, soundPath: soundPath)
			return true
		} catch {
			refusal = "\(error)"
			return false
		}
	}

	// frame is the frame's place in the video and must rise; the clock never enters into it. Waits when the encoder is
	// a few frames behind, which is what paces the caller. False means the save has failed, and finish says why.
	@Callable(autoSnakeCase: true)
	func append(frame: Int, texture: Int, commandQueue: Int) -> Bool {
		take?.append(frame: frame, texture: texture, commandQueue: commandQueue) ?? false
	}

	// Calls back once with (path, error), one of them empty. The file is the caller's to delete.
	@Callable(autoSnakeCase: true)
	func finish(onComplete: Callable) {
		guard let take else {
			onComplete.callDeferred(Variant(""), Variant(refusal.isEmpty ? "No video was started" : refusal))
			return
		}
		self.take = nil
		take.finish { path, error in onComplete.callDeferred(Variant(path), Variant(error)) }
	}

	@Callable(autoSnakeCase: true)
	func cancel() {
		take?.cancel()
		take = nil
		refusal = ""
	}

	// ProcessInfo.ThermalState: 0 nominal, 1 fair, 2 serious, 3 critical. A slow save is the phone's heat as often as ours.
	@Callable(autoSnakeCase: true)
	func getThermalState() -> Int { ProcessInfo.processInfo.thermalState.rawValue }

	@Callable(autoSnakeCase: true)
	func isLowPower() -> Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

	// Saves an exported video into the Photos library using add-only authorization, then invokes (ok, error).
	@Callable(autoSnakeCase: true)
	func saveToPhotos(path: String, onComplete: Callable) {
		let url = URL(fileURLWithPath: path)
		PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
			guard status == .authorized || status == .limited else {
				onComplete.callDeferred(Variant(false), Variant("Photos access was denied. Enable Add Photos in Settings."))
				return
			}
			PHPhotoLibrary.shared().performChanges({
				PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
			}) { ok, error in
				onComplete.callDeferred(Variant(ok), Variant(error?.localizedDescription ?? ""))
			}
		}
	}
}

private struct Failure: Error, CustomStringConvertible {
	let description: String
	init(_ description: String) { self.description = description }
}

// One video from start to file. Godot's thread converts frames; everything that touches the writer after init happens
// on `queue`, in order. The first failure is kept and stops the rest, and a cancel is just another failure.
private final class Take: @unchecked Sendable {
	private struct Frame: @unchecked Sendable {
		let time: CMTime
		let buffer: CVPixelBuffer
		// The GPU writes through this, so it has to outlive the commands.
		let target: CVMetalTexture
		let commands: MTLCommandBuffer
	}

	private static let inFlight = 3
	private static let poll: UInt32 = 1000

	private let url: URL
	private let width: Int, height: Int, fps: Int32
	private let writer: AVAssetWriter
	private let video: AVAssetWriterInput
	private let frames: AVAssetWriterInputPixelBufferAdaptor
	private let sound: Sound?

	private let queue = DispatchQueue(label: "video-writer")
	private let slots = DispatchSemaphore(value: Take.inFlight)
	private let failure = OSAllocatedUnfairLock<String?>(initialState: nil)

	// Godot's thread only.
	private var last = -1
	private var textures: CVMetalTextureCache?
	private var converter: MPSImageConversion?

	init(width: Int, height: Int, fps: Int, soundPath: String) throws {
		// H.264 stores colour at half size.
		guard width > 0, height > 0, width % 2 == 0, height % 2 == 0 else {
			throw Failure("Video size must be even, not \(width)x\(height)")
		}
		guard (1...240).contains(fps) else { throw Failure("Video can't be \(fps) frames a second") }
		(self.width, self.height, self.fps) = (width, height, Int32(fps))
		url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
		writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
		writer.shouldOptimizeForNetworkUse = true

		video = AVAssetWriterInput(
			mediaType: .video,
			outputSettings: [
				AVVideoCodecKey: AVVideoCodecType.h264,
				AVVideoWidthKey: width,
				AVVideoHeightKey: height,
				AVVideoColorPropertiesKey: [
					AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
					AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
					AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
				],
				AVVideoCompressionPropertiesKey: [
					AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
					// About 15 Mbit/s at 1080x1920 and 60 fps, above what the apps it is posted to keep.
					AVVideoAverageBitRateKey: width * height * fps / 8,
					AVVideoExpectedSourceFrameRateKey: fps,
				],
			]
		)
		video.expectsMediaDataInRealTime = false
		frames = AVAssetWriterInputPixelBufferAdaptor(
			assetWriterInput: video,
			sourcePixelBufferAttributes: [
				kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
				kCVPixelBufferWidthKey as String: width,
				kCVPixelBufferHeightKey as String: height,
				kCVPixelBufferMetalCompatibilityKey as String: true,
				kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
			]
		)
		sound = soundPath.isEmpty ? nil : try Sound(path: soundPath)

		guard writer.canAdd(video) else { throw Failure("This device can't encode \(width)x\(height) video") }
		writer.add(video)
		if let sound {
			guard writer.canAdd(sound.input) else { throw Failure("This sound can't go in a video") }
			writer.add(sound.input)
		}
		guard writer.startWriting() else {
			try? FileManager.default.removeItem(at: url)
			throw Failure(Self.reason(writer))
		}
		writer.startSession(atSourceTime: .zero)
	}

	func append(frame: Int, texture: Int, commandQueue: Int) -> Bool {
		guard failure.withLock({ $0 }) == nil else { return false }
		slots.wait()
		do {
			let converted = try convert(frame: frame, texture: texture, commandQueue: commandQueue)
			queue.async { [self] in
				write(converted)
				slots.signal()
			}
			return true
		} catch {
			slots.signal()
			fail("\(error)")
			return false
		}
	}

	func finish(_ done: @escaping @Sendable (_ path: String, _ error: String) -> Void) {
		let end = time(last + 1)
		if last < 0 { fail("The video has no frames") }
		queue.async { [self] in
			video.markAsFinished()
			if let sound {
				while sound.hasMore(before: end), healthy() {
					sound.feed(before: end)
					if let soundErr = sound.errorReason { fail(soundErr); break }
					usleep(Self.poll)
				}
				sound.end()
				if let soundErr = sound.errorReason { fail(soundErr) }
			}
			guard healthy() else {
				done("", discard())
				return
			}
			// Cuts the sound where the picture ends.
			writer.endSession(atSourceTime: end)
			writer.finishWriting { [self] in
				if writer.status == .completed {
					done(url.path, "")
				} else {
					fail(Self.reason(writer))
					done("", discard())
				}
			}
		}
	}

	func cancel() {
		fail("Cancelled")
		queue.async { [self] in _ = discard() }
	}

	private func time(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame), timescale: fps) }

	private func fail(_ why: String) {
		failure.withLock { $0 = $0 ?? why }
	}

	// The writer stops by itself when the disk fills or the app loses the encoder in the background.
	private func healthy() -> Bool {
		if writer.status != .writing { fail(Self.reason(writer)) }
		return failure.withLock { $0 } == nil
	}

	private static func reason(_ writer: AVAssetWriter) -> String {
		writer.error.map { "\($0.localizedDescription) (\(($0 as NSError).domain) \(($0 as NSError).code))" }
			?? "The video writer stopped"
	}

	private func discard() -> String {
		if writer.status == .writing { writer.cancelWriting() }
		try? FileManager.default.removeItem(at: url)
		return failure.withLock { $0 } ?? ""
	}

	private func write(_ frame: Frame) {
		frame.commands.waitUntilCompleted()
		guard frame.commands.status == .completed else {
			fail("The GPU dropped a frame: \(frame.commands.error?.localizedDescription ?? "no reason given")")
			return
		}
		// The writer holds back whichever of picture and sound is ahead, so each wait also feeds the other.
		let ahead = CMTimeAdd(frame.time, CMTime(value: 1, timescale: 1))
		sound?.feed(before: ahead)
		if let soundErr = sound?.errorReason { fail(soundErr); return }
		while !video.isReadyForMoreMediaData {
			guard healthy() else { return }
			usleep(Self.poll)
			sound?.feed(before: ahead)
			if let soundErr = sound?.errorReason { fail(soundErr); return }
		}
		guard healthy() else { return }
		if !frames.append(frame.buffer, withPresentationTime: frame.time) { fail(Self.reason(writer)) }
	}

	private func convert(frame: Int, texture: Int, commandQueue: Int) throws -> Frame {
		guard frame > last else { throw Failure("Frame \(frame) came after frame \(last)") }
		guard let source = Self.object(texture) as? MTLTexture,
			let commandQueue = Self.object(commandQueue) as? MTLCommandQueue
		else { throw Failure("The frame is not a Metal texture") }
		guard source.width == width, source.height == height else {
			throw Failure("The frame is \(source.width)x\(source.height), the video \(width)x\(height)")
		}
		// Accept rgba8Unorm directly or reinterpret rgba8Unorm_srgb raw bytes without linear darkening.
		let rawSource: MTLTexture
		if source.pixelFormat == .rgba8Unorm {
			rawSource = source
		} else if source.pixelFormat == .rgba8Unorm_srgb, let view = source.makeTextureView(pixelFormat: .rgba8Unorm) {
			rawSource = view
		} else {
			throw Failure("The frame's pixel format \(source.pixelFormat.rawValue) is not supported")
		}

		let device = source.device
		if textures == nil { CVMetalTextureCacheCreate(nil, nil, device, nil, &textures) }
		let toEncoder = self.converter ?? MPSImageConversion(
			device: device, srcAlpha: .alphaIsOne, destAlpha: .alphaIsOne, backgroundColor: nil, conversionInfo: nil)
		converter = toEncoder

		var pixels: CVPixelBuffer?
		var target: CVMetalTexture?
		if let pool = frames.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels) }
		guard let textures, let pixels else { throw Failure("No memory for a video frame") }
		CVMetalTextureCacheCreateTextureFromImage(
			nil, textures, pixels,
			[kCVMetalTextureUsage: MTLTextureUsage.shaderWrite.rawValue] as CFDictionary,
			.bgra8Unorm, width, height, 0, &target)
		guard let target, let destination = CVMetalTextureGetTexture(target),
			let commands = commandQueue.makeCommandBuffer()
		else { throw Failure("No memory for a video frame") }

		// Tagged as what the file says it is, so the encoder does not convert the colours again.
		for (key, value) in [
			(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
			(kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2),
			(kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2),
		] { CVBufferSetAttachment(pixels, key, value, .shouldPropagate) }

		toEncoder.encode(commandBuffer: commands, sourceTexture: rawSource, destinationTexture: destination)
		commands.commit()
		last = frame
		return Frame(time: time(frame), buffer: pixels, target: target, commands: commands)
	}

	private static func object(_ handle: Int) -> AnyObject? {
		UnsafeRawPointer(bitPattern: handle).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
	}
}

// The sound file, decoded as the picture needs it.
private final class Sound {
	private static let rate = 48_000, channels = 2

	let input = AVAssetWriterInput(
		mediaType: .audio,
		outputSettings: [
			AVFormatIDKey: kAudioFormatMPEG4AAC,
			AVSampleRateKey: Sound.rate,
			AVNumberOfChannelsKey: Sound.channels,
			AVEncoderBitRateKey: 192_000,
		]
	)
	private let reader: AVAssetReader
	private let output: AVAssetReaderTrackOutput
	private var next: CMSampleBuffer?
	private var ended = false
	private(set) var errorReason: String?

	init(path: String) throws {
		let asset = AVURLAsset(url: URL(fileURLWithPath: path))
		guard let track = asset.tracks(withMediaType: .audio).first else {
			throw Failure("No sound in \((path as NSString).lastPathComponent)")
		}
		reader = try AVAssetReader(asset: asset)
		output = AVAssetReaderTrackOutput(
			track: track,
			outputSettings: [
				AVFormatIDKey: kAudioFormatLinearPCM,
				AVSampleRateKey: Self.rate,
				AVNumberOfChannelsKey: Self.channels,
				AVLinearPCMBitDepthKey: 16,
				AVLinearPCMIsFloatKey: false,
				AVLinearPCMIsBigEndianKey: false,
				AVLinearPCMIsNonInterleaved: false,
			]
		)
		input.expectsMediaDataInRealTime = false
		reader.add(output)
		guard reader.startReading() else {
			throw Failure("The sound can't be read: \(reader.error?.localizedDescription ?? "no reason given")")
		}
		next = output.copyNextSampleBuffer()
	}

	func hasMore(before limit: CMTime) -> Bool {
		next.map { CMSampleBufferGetPresentationTimeStamp($0) < limit } ?? false
	}

	// As much as the writer takes right now.
	func feed(before limit: CMTime) {
		while hasMore(before: limit), input.isReadyForMoreMediaData, let sample = next {
			guard input.append(sample) else { return }
			next = output.copyNextSampleBuffer()
		}
		if next == nil {
			if reader.status == .failed {
				errorReason = reader.error?.localizedDescription ?? "The sound stream failed while reading"
			}
			end()
		}
	}

	func end() {
		guard !ended else { return }
		ended = true
		input.markAsFinished()
	}
}
