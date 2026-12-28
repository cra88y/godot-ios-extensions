@preconcurrency import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import SwiftGodotRuntime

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
		self.durationSeconds = CMTimeGetSeconds(asset.duration)
		if let track = asset.tracks(withMediaType: .video).first {
			let transformed = track.naturalSize.applying(track.preferredTransform)
			self.width = Int(abs(transformed.width).rounded())
			self.height = Int(abs(transformed.height).rounded())
		}
		self.lastError = ""
		return durationSeconds.isFinite && durationSeconds > 0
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
