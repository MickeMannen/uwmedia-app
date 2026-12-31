// The media engine of the Apple runners: the iPhone's and iPad's
// (ios/Runner) and the Mac's (macos/Runner) compile this one file. On the
// phones it is the only engine; on a Mac it stands beside ffmpeg
// (docs/design/macos-remove-ffmpeg.md).
import Accelerate
import AVFoundation
import CoreImage
import ImageIO
import VideoToolbox
import Vision

#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif
#if os(iOS)
  import UIKit
#endif

struct EngineError: Error, CustomStringConvertible {
  let description: String
}

/// The phone's media engine on iOS (spec §2, §9; owner, 2026-11-13: native
/// engines): a video probed and its frames taken by AVFoundation, and
/// written by an asset reader and writer with the app's colour LUTs
/// (changing at their times) and its overlay pictures applied by Core
/// Image, as HEVC at the bit rate asked for. One encode at a time; the
/// Dart side asks for its progress and may cancel it. An export that iOS
/// interrupts (the screen locked, the app left the foreground) is started
/// again once the app is back.
// One line of the engine's progress in the app's output (flutter run's
// log in a debug or profile build), for following an export the phone
// interrupted.
func engineTrace(_ line: @autoclosure () -> String) {
  print("uwmedia engine: \(line())")
  // The output is a pipe there, which holds lines back until it is full.
  fflush(stdout)
}

func describe(_ error: Error?) -> String {
  guard let error = error as NSError? else { return "none" }
  var text = "\(error.domain) \(error.code) \(error.localizedDescription)"
  if let under = error.userInfo[NSUnderlyingErrorKey] as? NSError {
    text += " <- \(under.domain) \(under.code)"
  }
  return text
}

final class MediaEngine {
  static let shared = MediaEngine()

  private let lock = NSLock()
  private var running = false
  private var cancelled = false
  private var percent: Int?
  private var reader: AVAssetReader?
  private var writer: AVAssetWriter?

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    let reply: (Any?) -> Void = { value in DispatchQueue.main.async { result(value) } }
    let fail: (Error) -> Void = { error in
      DispatchQueue.main.async {
        let code = (error as? EngineError)?.description == "Stopped" ? "cancelled" : "engine"
        result(FlutterError(code: code, message: "\(error)", details: nil))
      }
    }
    switch call.method {
    case "probe":
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "engine", message: "No path", details: nil))
        return
      }
      Task.detached {
        do { reply(try await self.probe(path)) } catch { fail(error) }
      }
    case "frameAt":
      guard let path = args["path"] as? String, let maxWidth = args["maxWidth"] as? Int,
        let maxHeight = args["maxHeight"] as? Int
      else {
        result(FlutterError(code: "engine", message: "No path or size", details: nil))
        return
      }
      Task.detached {
        do {
          reply(
            try await self.frameAt(
              path,
              seconds: args["seconds"] as? Double ?? 0,
              maxWidth: maxWidth,
              maxHeight: maxHeight,
              exact: args["exact"] as? Bool ?? false))
        } catch { fail(error) }
      }
    case "encode":
      guard args["input"] is String, args["output"] is String else {
        result(FlutterError(code: "engine", message: "No input or output", details: nil))
        return
      }
      lock.lock()
      let busy = running
      if !busy {
        running = true
        cancelled = false
        percent = nil
      }
      lock.unlock()
      if busy {
        result(FlutterError(code: "busy", message: "Another video is being written", details: nil))
        return
      }
      Task.detached {
        // Free for the next encode before the answer is given: a batch
        // starts its next file at once.
        func free() {
          self.lock.lock()
          self.running = false
          self.reader = nil
          self.writer = nil
          self.lock.unlock()
        }
        do {
          let done = try await self.encodeAgainWhenInterrupted(args)
          free()
          reply(done)
        } catch {
          try? FileManager.default.removeItem(atPath: args["output"] as? String ?? "")
          free()
          fail(error)
        }
      }
    case "copy":
      guard let input = args["input"] as? String, let output = args["output"] as? String else {
        result(FlutterError(code: "engine", message: "No input or output", details: nil))
        return
      }
      Task.detached {
        do {
          try await self.copy(input, to: output)
          reply(nil)
        } catch {
          try? FileManager.default.removeItem(atPath: output)
          fail(error)
        }
      }
    case "photoThumb":
      guard let path = args["path"] as? String, let side = args["side"] as? Int else {
        result(FlutterError(code: "engine", message: "No path or size", details: nil))
        return
      }
      Task.detached {
        do { reply(try self.photoThumb(path, side: side)) } catch { fail(error) }
      }
    case "rawDevelop":
      guard let path = args["path"] as? String else {
        result(FlutterError(code: "engine", message: "No file", details: nil))
        return
      }
      Task.detached {
        do {
          let data = try self.developRaw(
            path, scale: (args["scale"] as? NSNumber)?.doubleValue,
            gains: (args["gains"] as? [NSNumber])?.map { $0.doubleValue },
            expose: (args["exposure"] as? Bool) ?? false)
          reply(FlutterStandardTypedData(bytes: data))
        } catch {
          fail(error)
        }
      }
    case "rawDevelopDeep":
      guard let path = args["path"] as? String, let output = args["output"] as? String else {
        result(FlutterError(code: "engine", message: "No file", details: nil))
        return
      }
      Task.detached {
        do {
          reply(
            try self.developRawDeep(
              path, to: output,
              gains: (args["gains"] as? [NSNumber])?.map { $0.doubleValue }))
        } catch {
          try? FileManager.default.removeItem(atPath: output)
          fail(error)
        }
      }
    case "join":
      guard let inputs = args["inputs"] as? [String], inputs.count > 1,
        let output = args["output"] as? String
      else {
        result(FlutterError(code: "engine", message: "No parts or no output", details: nil))
        return
      }
      lock.lock()
      let joinBusy = running
      if !joinBusy {
        running = true
        cancelled = false
        percent = nil
      }
      lock.unlock()
      if joinBusy {
        result(FlutterError(code: "busy", message: "Another video is being written", details: nil))
        return
      }
      let fade = (args["fade"] as? NSNumber)?.doubleValue ?? 0
      Task.detached {
        let free = {
          self.lock.lock()
          self.running = false
          self.lock.unlock()
        }
        do {
          try await self.join(inputs, to: output, fade: fade)
          free()
          reply(nil)
        } catch {
          try? FileManager.default.removeItem(atPath: output)
          let stopped = self.isCancelled()
          free()
          if stopped {
            DispatchQueue.main.async {
              result(FlutterError(code: "cancelled", message: "Stopped", details: nil))
            }
          } else {
            fail(error)
          }
        }
      }
    case "framesOpen":
      do {
        try frames.open(args)
        result(nil)
      } catch {
        result(FlutterError(code: "engine", message: "\(error)", details: nil))
      }
    case "framesAdd":
      guard let picture = args["rgba"] as? FlutterStandardTypedData else {
        result(FlutterError(code: "engine", message: "No picture", details: nil))
        return
      }
      let count = args["count"] as? Int ?? 1
      Task.detached {
        do {
          try await self.frames.add(picture.data, count: count)
          reply(nil)
        } catch { fail(error) }
      }
    case "framesClose":
      Task.detached {
        do {
          try await self.frames.close()
          reply(nil)
        } catch { fail(error) }
      }
    case "framesCancel":
      frames.cancel()
      result(nil)
    case "progress":
      lock.lock()
      let value = running ? percent : nil
      lock.unlock()
      result(value)
    case "track":
      guard let path = args["path"] as? String, let box = args["box"] as? [String: Any],
        let x = (box["x"] as? NSNumber)?.doubleValue,
        let y = (box["y"] as? NSNumber)?.doubleValue,
        let width = (box["width"] as? NSNumber)?.doubleValue,
        let height = (box["height"] as? NSNumber)?.doubleValue
      else {
        result(FlutterError(code: "engine", message: "No path or box", details: nil))
        return
      }
      lock.lock()
      trackStopped = false
      trackFraction = 0
      lock.unlock()
      let backward = (args["backward"] as? Bool) ?? false
      Task.detached {
        do {
          let box = CGRect(x: x, y: y, width: width, height: height)
          let from = (args["start"] as? NSNumber)?.doubleValue ?? 0
          let to = (args["end"] as? NSNumber)?.doubleValue
          reply(
            backward
              ? try await self.trackBackward(path, from: from, to: to ?? 0, box: box)
              : try await self.track(path, from: from, to: to, box: box))
        } catch { fail(error) }
      }
    case "trackProgress":
      lock.lock()
      let value = trackFraction
      lock.unlock()
      result(value)
    case "trackStop":
      lock.lock()
      trackStopped = true
      lock.unlock()
      result(nil)
    case "playOpen":
      guard let path = args["path"] as? String, let width = args["width"] as? Int,
        let height = args["height"] as? Int
      else {
        result(FlutterError(code: "engine", message: "No path or size", details: nil))
        return
      }
      Task.detached {
        do {
          // The reading's number: what asks for its frames and ends it
          // says it, so that a reading opened after it is not taken for
          // it.
          let session = try await self.playOpen(
            path,
            from: (args["start"] as? NSNumber)?.doubleValue ?? 0,
            fps: (args["fps"] as? NSNumber)?.doubleValue ?? 25,
            width: width, height: height)
          reply(session)
        } catch { fail(error) }
      }
    case "playNext":
      let session = (args["session"] as? NSNumber)?.intValue
      playQueue.async { reply(self.playNext(session)) }
    case "playClose":
      let session = (args["session"] as? NSNumber)?.intValue
      playQueue.async {
        self.playClose(session)
        reply(nil)
      }
    case "cancel":
      lock.lock()
      // Only the flag: the pumps stop at their next sample, and the encode
      // cancels the reader once none of them reads from it. Cancelling it
      // here, under a pump's copyNextSampleBuffer, crashes on a phone.
      cancelled = true
      lock.unlock()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private let frames = FrameWriter()

  // An HDR (HLG or PQ) video.
  private static func isHdr(_ format: CMFormatDescription) -> Bool {
    let transfer =
      CMFormatDescriptionGetExtension(
        format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
    return transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
      || transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
  }

  // The bits of each colour value of a video's pictures: 10 for what the
  // cameras call 10-bit, 8 where the file does not say.
  private static func bits(_ format: CMFormatDescription) -> Int {
    if let said = (CMFormatDescriptionGetExtension(
      format, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? NSNumber)?
      .intValue, said > 0
    {
      return said
    }
    // Not said (a camera's H.264, for one): from the decoder's own
    // record in the file.
    let atoms =
      CMFormatDescriptionGetExtension(
        format, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms)
      as? [String: Any]
    if let hvcC = atoms?["hvcC"] as? Data, hvcC.count > 17 {
      return Int(hvcC[hvcC.startIndex + 17] & 7) + 8
    }
    if let avcC = atoms?["avcC"] as? Data {
      let b = [UInt8](avcC)
      // Only the profiles above Main say their depth, after the
      // parameter sets.
      guard b.count > 6, [100, 110, 122, 144, 244].contains(b[1]) else { return 8 }
      var at = 6
      for _ in 0..<Int(b[5] & 0x1f) {
        guard at + 2 <= b.count else { return 8 }
        at += 2 + Int(b[at]) << 8 + Int(b[at + 1])
      }
      guard at < b.count else { return 8 }
      let pictureSets = Int(b[at])
      at += 1
      for _ in 0..<pictureSets {
        guard at + 2 <= b.count else { return 8 }
        at += 2 + Int(b[at]) << 8 + Int(b[at + 1])
      }
      if at + 1 < b.count { return Int(b[at + 1] & 7) + 8 }
    }
    return 8
  }

  private func probe(_ path: String) async throws -> [String: Any?] {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw EngineError(description: "No video in the file")
    }
    let (size, transform, fps, rate, formats) = try await track.load(
      .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate,
      .formatDescriptions)
    let shown = size.applying(transform)
    let duration = try await asset.load(.duration)
    var mime: String?
    var hdr = false
    var bits = 8
    if let format = formats.first {
      bits = Self.bits(format)
      mime =
        switch CMFormatDescriptionGetMediaSubType(format) {
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha: "video/hevc"
        case kCMVideoCodecType_H264: "video/avc"
        default: "video/mp4"
        }
      hdr = Self.isHdr(format)
    }
    return [
      "width": Int(abs(shown.width).rounded()),
      "height": Int(abs(shown.height).rounded()),
      "durationMs": Int(duration.seconds * 1000),
      "fps": fps > 0 ? Double(fps) : nil,
      "bitrate": rate > 0 ? Int(rate) : nil,
      "mime": mime,
      "hdr": hdr,
      "bits": bits,
    ]
  }

  // A frame as RGBA bytes, upright, fitted inside the size asked for.
  // [exact] takes the frame at that time; otherwise one near it that is
  // quick to get (an SDR clip's frame is always the one at that time).
  // Its colours are those the Python app's OpenCV and the desktop's
  // ffmpeg read: YUV turned into RGB by the BT.601 matrix whatever the
  // clip is tagged with, without colour management (spec §10.30). An HDR
  // clip's frame is turned to sRGB by AVFoundation.
  private var trackStopped = false
  // How far a follow is, 0 to 1 (spec §10.137).
  private var trackFraction = 0.0

  // A video played (spec §10.120): one reader that goes through the
  // file, its frames handed out one at a time as they are asked for, so
  // that a frame costs its decoding and no search for it.
  private let playQueue = DispatchQueue(label: "uwmedia.engine.play")
  private var playReader: AVAssetReader?
  private var playOutput: AVAssetReaderTrackOutput?
  private var playOrientation = CGImagePropertyOrientation.up
  private var playStep = 0.04
  private var playDue = 0.0
  private var playSize = (width: 0, height: 0)

  // Counts the readings opened: the one open is the last.
  private var playSession = 0

  private func playOpen(_ path: String, from: Double, fps: Double, width: Int, height: Int)
    async throws -> Int
  {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw EngineError(description: "No video in the file")
    }
    let transform = try await track.load(.preferredTransform)
    let orientation: CGImagePropertyOrientation
    switch (transform.a, transform.b, transform.c, transform.d) {
    case (0, 1, -1, 0): orientation = .right
    case (-1, 0, 0, -1): orientation = .down
    case (0, -1, 1, 0): orientation = .left
    default: orientation = .up
    }
    // The frames come as they are stored: a video shot upright is asked
    // for lying down and turned afterwards.
    let turned = orientation == .right || orientation == .left
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(
      start: CMTime(seconds: max(0, from), preferredTimescale: 600000),
      duration: .positiveInfinity)
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: turned ? height : width,
        kCVPixelBufferHeightKey as String: turned ? width : height,
      ])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
      throw EngineError(description: "The video cannot be read")
    }
    reader.add(output)
    guard reader.startReading() else {
      throw reader.error ?? EngineError(description: "The video cannot be read")
    }
    return playQueue.sync { () -> Int in
      playReader?.cancelReading()
      playReader = reader
      playOutput = output
      playOrientation = orientation
      playStep = fps > 0 ? 1 / fps : 0.04
      playDue = from
      playSize = (width, height)
      playSession += 1
      return playSession
    }
  }

  // The next frame to show, as RGB with its time; `nil` at the video's
  // end. Frames between two that are due are passed over. Asked for the
  // reading number [session] when another one is open by now, there is
  // none: that reading has ended.
  private func playNext(_ session: Int? = nil) -> [String: Any]? {
    if let session, session != playSession { return nil }
    guard let output = playOutput else { return nil }
    while let sample = output.copyNextSampleBuffer() {
      let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
      if seconds + 0.0005 < playDue { continue }
      guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
      while playDue <= seconds + 0.0005 { playDue += playStep }
      var image = CIImage(cvPixelBuffer: pixels)
      if playOrientation != .up { image = image.oriented(playOrientation) }
      image = image.transformed(
        by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
      let width = playSize.width
      let height = playSize.height
      var rgba = [UInt8](repeating: 0, count: width * height * 4)
      rawContext.render(
        image, toBitmap: &rgba, rowBytes: width * 4,
        bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8,
        colorSpace: nil)
      var rgb = [UInt8](repeating: 0, count: width * height * 3)
      rgba.withUnsafeBufferPointer { from in
        rgb.withUnsafeMutableBufferPointer { to in
          var o = 0
          var i = 0
          let end = width * height * 4
          while i < end {
            to[o] = from[i]
            to[o + 1] = from[i + 1]
            to[o + 2] = from[i + 2]
            o += 3
            i += 4
          }
        }
      }
      return [
        "seconds": seconds, "width": width, "height": height,
        "rgb": FlutterStandardTypedData(bytes: Data(rgb)),
      ]
    }
    return nil
  }

  // Ends the reading; with [session], only when it is the one open (a
  // reading that ends late leaves the one opened after it alone).
  private func playClose(_ session: Int? = nil) {
    if let session, session != playSession { return }
    playReader?.cancelReading()
    playReader = nil
    playOutput = nil
  }

  // A subject followed through a video (spec §10.123): Vision's object
  // tracker, started on [box] (fractions of the upright picture, from
  // its top left) at [from] seconds and run to [to] or the video's end.
  // Gives the box at each frame, in the same terms, with the tracker's
  // confidence; "lost" is the time the tracker gave up at, if it did,
  // and "stopped" says that it was told to stop.
  private func track(_ path: String, from: Double, to: Double?, box: CGRect) async throws
    -> [String: Any]
  {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw EngineError(description: "No video track")
    }
    let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
    let duration = CMTimeGetSeconds(try await asset.load(.duration))
    let until = min(to ?? duration, duration)
    // Decoded small, the longer side 960: the tracker needs no more.
    let scale = min(1, 960 / max(natural.width, natural.height))
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(
      start: CMTime(seconds: max(0, from), preferredTimescale: 600000),
      duration: .positiveInfinity)
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: max(2, Int(natural.width * scale)),
        kCVPixelBufferHeightKey as String: max(2, Int(natural.height * scale)),
      ])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw EngineError(description: "The video cannot be read") }
    reader.add(output)
    guard reader.startReading() else {
      throw reader.error ?? EngineError(description: "The video cannot be read")
    }
    // The frames come as they are stored; Vision is told how to turn
    // them, and then counts from the upright picture's bottom left.
    let orientation: CGImagePropertyOrientation
    switch (transform.a, transform.b, transform.c, transform.d) {
    case (0, 1, -1, 0): orientation = .right
    case (-1, 0, 0, -1): orientation = .down
    case (0, -1, 1, 0): orientation = .left
    default: orientation = .up
    }
    let handler = VNSequenceRequestHandler()
    var last = VNDetectedObjectObservation(
      boundingBox: CGRect(
        x: box.minX, y: 1 - box.minY - box.height, width: box.width, height: box.height))
    var boxes: [[String: Any]] = []
    var lost: Double?
    var stopped = false
    while let sample = output.copyNextSampleBuffer() {
      lock.lock()
      let stop = trackStopped
      lock.unlock()
      if stop {
        stopped = true
        break
      }
      guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
      let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
      if let to, seconds > to { break }
      let request = VNTrackObjectRequest(detectedObjectObservation: last)
      request.trackingLevel = .accurate
      do {
        try handler.perform([request], on: pixels, orientation: orientation)
      } catch {
        lost = seconds
        break
      }
      guard let found = request.results?.first as? VNDetectedObjectObservation else {
        lost = seconds
        break
      }
      last = found
      let b = found.boundingBox
      boxes.append([
        "seconds": seconds, "x": Double(b.minX), "y": Double(1 - b.maxY),
        "width": Double(b.width), "height": Double(b.height),
        "confidence": Double(found.confidence),
      ])
      if until > from {
        lock.lock()
        trackFraction = min(1, max(0, (seconds - from) / (until - from)))
        lock.unlock()
      }
    }
    reader.cancelReading()
    var reply: [String: Any] = ["boxes": boxes, "stopped": stopped]
    if let lost { reply["lost"] = lost }
    return reply
  }

  // The subject followed back from [from] seconds to [to] (spec §10.137):
  // the frames read forward a piece of [piece] seconds at a time, each
  // piece's frames given to the tracker from its last to its first, the
  // pieces from the latest to the earliest. The boxes come in order of
  // time, as [track]'s; "lost" is the time the tracker gave up at, going
  // back.
  private func trackBackward(_ path: String, from: Double, to: Double, box: CGRect)
    async throws -> [String: Any]
  {
    let piece = 2.0
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      throw EngineError(description: "No video track")
    }
    let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
    let scale = min(1, 960 / max(natural.width, natural.height))
    let orientation: CGImagePropertyOrientation
    switch (transform.a, transform.b, transform.c, transform.d) {
    case (0, 1, -1, 0): orientation = .right
    case (-1, 0, 0, -1): orientation = .down
    case (0, -1, 1, 0): orientation = .left
    default: orientation = .up
    }
    let earliest = max(0, min(to, from))
    let handler = VNSequenceRequestHandler()
    var last = VNDetectedObjectObservation(
      boundingBox: CGRect(
        x: box.minX, y: 1 - box.minY - box.height, width: box.width, height: box.height))
    var boxes: [[String: Any]] = []
    var lost: Double?
    var stopped = false
    // The latest time a box was found for: the next piece ends before it.
    var before = from + 0.0005
    var pieceEnd = from
    outer: while pieceEnd > earliest {
      let pieceStart = max(earliest, pieceEnd - piece)
      let reader = try AVAssetReader(asset: asset)
      reader.timeRange = CMTimeRange(
        start: CMTime(seconds: pieceStart, preferredTimescale: 600000),
        end: CMTime(seconds: pieceEnd + 0.05, preferredTimescale: 600000))
      let output = AVAssetReaderTrackOutput(
        track: track,
        outputSettings: [
          kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
          kCVPixelBufferWidthKey as String: max(2, Int(natural.width * scale)),
          kCVPixelBufferHeightKey as String: max(2, Int(natural.height * scale)),
        ])
      // The piece's frames are held while the tracker goes through them
      // backward: copies of their own, not the decoder's buffers, which
      // it fills again.
      output.alwaysCopiesSampleData = true
      guard reader.canAdd(output) else { throw EngineError(description: "The video cannot be read") }
      reader.add(output)
      guard reader.startReading() else {
        throw reader.error ?? EngineError(description: "The video cannot be read")
      }
      var frames: [(Double, CVPixelBuffer)] = []
      while let sample = output.copyNextSampleBuffer() {
        let seconds = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))
        if seconds < before && seconds >= earliest - 0.0005,
          let pixels = CMSampleBufferGetImageBuffer(sample),
          let copy = copyPixels(pixels)
        {
          frames.append((seconds, copy))
        }
      }
      reader.cancelReading()
      for (seconds, pixels) in frames.reversed() {
        lock.lock()
        let stop = trackStopped
        lock.unlock()
        if stop {
          stopped = true
          break outer
        }
        let request = VNTrackObjectRequest(detectedObjectObservation: last)
        request.trackingLevel = .accurate
        do {
          try handler.perform([request], on: pixels, orientation: orientation)
        } catch {
          lost = seconds
          break outer
        }
        guard let found = request.results?.first as? VNDetectedObjectObservation else {
          lost = seconds
          break outer
        }
        last = found
        before = seconds
        let b = found.boundingBox
        boxes.append([
          "seconds": seconds, "x": Double(b.minX), "y": Double(1 - b.maxY),
          "width": Double(b.width), "height": Double(b.height),
          "confidence": Double(found.confidence),
        ])
        if from > earliest {
          lock.lock()
          trackFraction = min(1, max(0, (from - seconds) / (from - earliest)))
          lock.unlock()
        }
      }
      if frames.isEmpty && pieceStart <= earliest { break }
      pieceEnd = pieceStart
    }
    var reply: [String: Any] = ["boxes": Array(boxes.reversed()), "stopped": stopped]
    if let lost { reply["lost"] = lost }
    return reply
  }

  // A BGRA picture copied into a buffer of its own.
  private func copyPixels(_ source: CVPixelBuffer) -> CVPixelBuffer? {
    let width = CVPixelBufferGetWidth(source)
    let height = CVPixelBufferGetHeight(source)
    var copy: CVPixelBuffer?
    guard
      CVPixelBufferCreate(
        nil, width, height, CVPixelBufferGetPixelFormatType(source),
        [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &copy)
        == kCVReturnSuccess,
      let copy
    else { return nil }
    CVPixelBufferLockBaseAddress(source, .readOnly)
    CVPixelBufferLockBaseAddress(copy, [])
    defer {
      CVPixelBufferUnlockBaseAddress(copy, [])
      CVPixelBufferUnlockBaseAddress(source, .readOnly)
    }
    guard let from = CVPixelBufferGetBaseAddress(source),
      let to = CVPixelBufferGetBaseAddress(copy)
    else { return nil }
    let fromRow = CVPixelBufferGetBytesPerRow(source)
    let toRow = CVPixelBufferGetBytesPerRow(copy)
    for row in 0..<height {
      memcpy(to + row * toRow, from + row * fromRow, min(fromRow, toRow))
    }
    return copy
  }

  private func frameAt(
    _ path: String, seconds: Double, maxWidth: Int, maxHeight: Int, exact: Bool
  ) async throws -> [String: Any]? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    guard let track = try await asset.loadTracks(withMediaType: .video).first else {
      return nil
    }
    let (formats, transform, fps) = try await track.load(
      .formatDescriptions, .preferredTransform, .nominalFrameRate)
    let frame =
      formats.contains(where: Self.isHdr)
      ? generatedFrame(asset, seconds: seconds, exact: exact)
      : try yuvFrame(
        asset, track, seconds: seconds, transform: transform, fps: Double(fps))
    guard let frame else { return nil }
    let (width, height, rgba) = frame
    let scale = min(Double(maxWidth) / Double(width), Double(maxHeight) / Double(height))
    if scale < 1 {
      // Made smaller by averaging, as ffmpeg's area scale does on the
      // desktop (AVFoundation's own scaling moved the colour analysis on
      // real footage).
      let outWidth = max(1, Int((Double(width) * scale).rounded()))
      let outHeight = max(1, Int((Double(height) * scale).rounded()))
      return [
        "width": outWidth,
        "height": outHeight,
        "rgba": FlutterStandardTypedData(
          bytes: Data(
            Self.areaScaled(rgba, width, height, to: outWidth, outHeight))),
      ]
    }
    return [
      "width": width,
      "height": height,
      "rgba": FlutterStandardTypedData(bytes: Data(rgba)),
    ]
  }

  // A photo small, its longer side [side] at most, upright, as sRGB RGBA
  // (the Review page's pictures, spec §10.261): ImageIO makes it from the
  // file without decoding it whole, where the app's own decoder read
  // every pixel of a 48-megapixel HEIC; `nil` when it cannot be read.
  private func photoThumb(_ path: String, side: Int) throws -> [String: Any]? {
    guard
      let source = CGImageSourceCreateWithURL(
        URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: side,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    let width = image.width
    let height = image.height
    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = rgba.withUnsafeMutableBytes { bytes -> Bool in
      guard
        let context = CGContext(
          data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: space,
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.interpolationQuality = .high
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    return [
      "width": width,
      "height": height,
      "rgba": FlutterStandardTypedData(bytes: Data(rgba)),
    ]
  }

  // Core Image without colour management: the YUV of a frame turned into
  // RGB by its buffer's matrix and nothing else.
  private let rawContext = CIContext(options: [
    .workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
  ])

  // The decoded frame shown at [seconds] (the first whose time is not
  // before it, half a frame allowed), read as BT.601 YUV and turned
  // upright; `nil` past the end.
  private func yuvFrame(
    _ asset: AVAsset, _ track: AVAssetTrack, seconds: Double, transform: CGAffineTransform,
    fps: Double
  ) throws -> (Int, Int, [UInt8])? {
    let frameTime = fps > 0 ? 1 / fps : 1.0 / 30
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRange(
      start: CMTime(seconds: max(0, seconds - frameTime), preferredTimescale: 600000),
      duration: .positiveInfinity)
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String:
          kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
      ])
    output.alwaysCopiesSampleData = false
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? EngineError(description: "Unreadable") }
    defer { reader.cancelReading() }
    while let sample = output.copyNextSampleBuffer() {
      let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
      guard time >= seconds - frameTime / 2, let buffer = CMSampleBufferGetImageBuffer(sample)
      else { continue }
      CVBufferSetAttachment(
        buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_601_4,
        .shouldPropagate)
      var image = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
      // The track's turn (a phone held upright): a quarter, half or
      // three quarters.
      let turns = Int((atan2(transform.b, transform.a) / (.pi / 2)).rounded())
      switch (turns + 4) % 4 {
      case 1: image = image.oriented(.right)
      case 2: image = image.oriented(.down)
      case 3: image = image.oriented(.left)
      default: break
      }
      image = image.transformed(
        by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
      let width = Int(image.extent.width.rounded())
      let height = Int(image.extent.height.rounded())
      var rgba = [UInt8](repeating: 255, count: width * height * 4)
      rawContext.render(
        image, toBitmap: &rgba, rowBytes: width * 4,
        bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8,
        colorSpace: nil)
      return (width, height, rgba)
    }
    return nil
  }

  // A frame from AVFoundation's own image generator, in sRGB.
  private func generatedFrame(
    _ asset: AVAsset, seconds: Double, exact: Bool
  ) -> (Int, Int, [UInt8])? {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    if exact {
      generator.requestedTimeToleranceBefore = .zero
      generator.requestedTimeToleranceAfter = .zero
    }
    guard
      let image = try? generator.copyCGImage(
        at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
    else {
      return nil
    }
    let width = image.width
    let height = image.height
    var rgba = [UInt8](repeating: 255, count: width * height * 4)
    let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    return drawn ? (width, height, rgba) : nil
  }

  // [rgba] (width x height) made [outWidth] x [outHeight] by averaging
  // the source pixels each output pixel covers, parts of a pixel by the
  // part covered (ffmpeg's `flags=area`, OpenCV's INTER_AREA).
  private static func areaScaled(
    _ rgba: [UInt8], _ width: Int, _ height: Int, to outWidth: Int, _ outHeight: Int
  ) -> [UInt8] {
    // The source pixels and their weights for each output column or row.
    func spans(_ from: Int, _ to: Int) -> [[(index: Int, weight: Float)]] {
      let step = Double(from) / Double(to)
      return (0..<to).map { o in
        let start = Double(o) * step
        let end = min(Double(from), start + step)
        var parts: [(index: Int, weight: Float)] = []
        var i = Int(start)
        while Double(i) < end {
          let covered = min(end, Double(i + 1)) - max(start, Double(i))
          if covered > 0 { parts.append((i, Float(covered / step))) }
          i += 1
        }
        return parts
      }
    }
    let columns = spans(width, outWidth)
    let rows = spans(height, outHeight)
    // Across first (every source row), then down.
    var across = [Float](repeating: 0, count: height * outWidth * 3)
    rgba.withUnsafeBufferPointer { source in
      for y in 0..<height {
        let row = y * width * 4
        for (ox, parts) in columns.enumerated() {
          var r: Float = 0
          var g: Float = 0
          var b: Float = 0
          for (x, weight) in parts {
            let i = row + x * 4
            r += Float(source[i]) * weight
            g += Float(source[i + 1]) * weight
            b += Float(source[i + 2]) * weight
          }
          let o = (y * outWidth + ox) * 3
          across[o] = r
          across[o + 1] = g
          across[o + 2] = b
        }
      }
    }
    var out = [UInt8](repeating: 255, count: outWidth * outHeight * 4)
    for (oy, parts) in rows.enumerated() {
      for ox in 0..<outWidth {
        var sums: [Float] = [0, 0, 0]
        for (y, weight) in parts {
          let i = (y * outWidth + ox) * 3
          sums[0] += across[i] * weight
          sums[1] += across[i + 1] * weight
          sums[2] += across[i + 2] * weight
        }
        let o = (oy * outWidth + ox) * 4
        for c in 0..<3 {
          out[o + c] = UInt8(min(255, max(0, sums[c].rounded())))
        }
      }
    }
    return out
  }

  // What Core Image is asked to do to each frame. The LUT filter and the
  // layers' pictures are made when their time comes and one of each kept
  // (a clip may have a hundred LUTs of four megabytes as a cube).
  private final class Effects {
    let lutSize: Int
    let luts: [(seconds: Double, bytes: Data)]
    // How long before a LUT's time the one before starts turning into it.
    let lutFade: Double
    // How much the picture is sharpened after the LUT (spec §10.273): an
    // unsharp mask's amount with a blur of radius 1; 0 for none.
    let sharpen: Double
    let layers: [(x: Double, y: Double, pictures: [(seconds: Double, path: String)])]
    let fit: CGSize?
    let crop: CGRect?
    // Where the crop's top-left corner is through the video (a moving
    // window, spec §10.122): times from the start of what is written,
    // in order; empty for a crop that stands still.
    let cropMoves: [(seconds: Double, x: Double, y: Double)]
    // The colour space whose values the LUT and the layers' pictures
    // meet: an SDR video's own (its frames' as AVFoundation hands them
    // over), so that they are the values ffmpeg gives them on the
    // desktop; sRGB for an HDR source, which Core Image turns to SDR.
    let hdr: Bool
    private var space: CGColorSpace?
    private let lock = NSLock()
    private var lutShown = -1
    private var mixShown: Float = 0
    private var lutFilter: CIFilter?
    private var cubes: [Int: [Float]] = [:]
    private var pictureShown: [Int]
    private var pictures: [CIImage?]
    // A comparison: the pictures of its mask (white where the corrected
    // picture shows) and of its divider line, of the frame's size.
    let compareMaskPath: String?
    let compareLinePath: String?
    private var compareMask: CIImage?
    private var compareLine: CIImage?

    init(_ args: [String: Any], hdr: Bool) {
      self.hdr = hdr
      compareMaskPath = args["compareMask"] as? String
      compareLinePath = args["compareLine"] as? String
      lutSize = args["lutSize"] as? Int ?? 0
      luts = (args["luts"] as? [[String: Any]] ?? []).compactMap {
        guard let lut = $0["lut"] as? FlutterStandardTypedData else { return nil }
        return (seconds: $0["seconds"] as? Double ?? 0, bytes: lut.data)
      }
      lutFade = (args["lutFade"] as? NSNumber)?.doubleValue ?? 0
      sharpen = (args["sharpen"] as? NSNumber)?.doubleValue ?? 0
      layers = (args["layers"] as? [[String: Any]] ?? []).map { layer in
        (
          x: (layer["x"] as? NSNumber)?.doubleValue ?? 0,
          y: (layer["y"] as? NSNumber)?.doubleValue ?? 0,
          pictures: (layer["pictures"] as? [[String: Any]] ?? []).map {
            (seconds: $0["seconds"] as? Double ?? 0, path: $0["path"] as? String ?? "")
          }
        )
      }
      if let width = args["width"] as? Int, let height = args["height"] as? Int {
        fit = CGSize(width: width, height: height)
      } else {
        fit = nil
      }
      if let part = args["crop"] as? [String: Any],
        let x = (part["x"] as? NSNumber)?.doubleValue,
        let y = (part["y"] as? NSNumber)?.doubleValue,
        let width = (part["width"] as? NSNumber)?.doubleValue,
        let height = (part["height"] as? NSNumber)?.doubleValue
      {
        crop = CGRect(x: x, y: y, width: width, height: height)
      } else {
        crop = nil
      }
      cropMoves = (args["cropMoves"] as? [[String: Any]] ?? []).compactMap {
        guard let seconds = ($0["seconds"] as? NSNumber)?.doubleValue,
          let x = ($0["x"] as? NSNumber)?.doubleValue,
          let y = ($0["y"] as? NSNumber)?.doubleValue
        else { return nil }
        return (seconds: seconds, x: x, y: y)
      }
      pictureShown = [Int](repeating: -1, count: layers.count)
      pictures = [CIImage?](repeating: nil, count: layers.count)
    }

    /// Throws for a LUT that is not [lutSize]³ colours.
    func check() throws {
      let count = lutSize * lutSize * lutSize * 3
      if !luts.isEmpty && (lutSize < 2 || luts.contains(where: { $0.bytes.count != count })) {
        throw EngineError(description: "A colour LUT of the wrong size")
      }
    }

    private static func index(_ starts: [Double], at seconds: Double) -> Int {
      var index = 0
      while index + 1 < starts.count && starts[index + 1] <= seconds {
        index += 1
      }
      return index
    }

    // The app's LUT (bytes, red changing fastest) as Core Image's cube:
    // RGBA floats in the same order.
    private func cube(_ index: Int) -> [Float] {
      if let kept = cubes[index] { return kept }
      let count = lutSize * lutSize * lutSize
      let bytes = [UInt8](luts[index].bytes)
      var cube = [Float](repeating: 1, count: count * 4)
      for i in 0..<count {
        cube[i * 4] = Float(bytes[i * 3]) / 255
        cube[i * 4 + 1] = Float(bytes[i * 3 + 1]) / 255
        cube[i * 4 + 2] = Float(bytes[i * 3 + 2]) / 255
      }
      // The one shown and the one it fades to; the others go.
      cubes = cubes.filter { $0.key == index - 1 || $0.key == index + 1 }
      cubes[index] = cube
      return cube
    }

    // The LUT of the frame at [seconds], applied in [space]: the one
    // whose time has come, and over the last [lutFade] seconds before the
    // next one's time a mix of the two, so that the colour moves from one
    // to the other instead of jumping.
    private func filter(at seconds: Double, _ space: CGColorSpace) -> CIFilter? {
      let index = Effects.index(luts.map(\.seconds), at: seconds)
      var mix: Float = 0
      if lutFade > 0, index + 1 < luts.count {
        let end = luts[index + 1].seconds
        let start = max(end - lutFade, luts[index].seconds)
        if seconds > start, end > start {
          // In 1/64ths: a filter is kept for the frames that share one.
          mix = Float(((seconds - start) / (end - start) * 64).rounded(.down)) / 64
        }
      }
      if index == lutShown && mix == mixShown { return lutFilter }
      var data = cube(index)
      if mix > 0 {
        let next = cube(index + 1)
        var weight = mix
        let from = data
        vDSP_vintb(from, 1, next, 1, &weight, &data, 1, vDSP_Length(data.count))
      }
      let filter = CIFilter(name: "CIColorCubeWithColorSpace")
      filter?.setValue(lutSize, forKey: "inputCubeDimension")
      filter?.setValue(data.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: "inputCubeData")
      filter?.setValue(space, forKey: "inputColorSpace")
      lutShown = index
      mixShown = mix
      lutFilter = filter
      return filter
    }

    // The moving crop's corner at a time: the first's before it, the
    // last's after it, in a straight line between two.
    func cropCorner(at seconds: Double) -> (x: Double, y: Double)? {
      guard let first = cropMoves.first, let last = cropMoves.last else { return nil }
      if seconds <= first.seconds { return (first.x, first.y) }
      if seconds >= last.seconds { return (last.x, last.y) }
      var low = 0
      var high = cropMoves.count - 1
      while high - low > 1 {
        let middle = (low + high) / 2
        if cropMoves[middle].seconds <= seconds { low = middle } else { high = middle }
      }
      let a = cropMoves[low]
      let b = cropMoves[high]
      let span = b.seconds - a.seconds
      let k = span <= 0 ? 1 : (seconds - a.seconds) / span
      return (a.x + (b.x - a.x) * k, a.y + (b.y - a.y) * k)
    }

    func apply(to source: CIImage, at seconds: Double, renderSize: CGSize) -> CIImage {
      lock.lock()
      defer { lock.unlock() }
      let space =
        self.space
        ?? (hdr ? nil : source.colorSpace) ?? CGColorSpace(name: CGColorSpace.sRGB)!
      self.space = space
      var image = source
      if let crop {
        // A part of the picture (a portrait copy for sharing); the rows
        // are counted from the top, Core Image's from the bottom.
        let whole = source.extent
        // On whole pixels, so that the picture is not blurred by a
        // corner between two.
        let corner = cropCorner(at: seconds)
        let left = (corner?.x ?? Double(crop.minX)).rounded()
        let top = (corner?.y ?? Double(crop.minY)).rounded()
        image = source.cropped(
          to: CGRect(
            x: whole.minX + left, y: whole.maxY - top - crop.height,
            width: crop.width, height: crop.height))
      }
      // The frame the LUT and the layers work on: the picture, or what
      // the crop left of it, with its corner at the origin.
      image = image.transformed(
        by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
      let work = image.extent.size
      let original = image
      if !luts.isEmpty, let filter = filter(at: seconds, space) {
        filter.setValue(image, forKey: kCIInputImageKey)
        image = filter.outputImage ?? image
      }
      if !luts.isEmpty, sharpen > 0, let unsharp = CIFilter(name: "CIUnsharpMask") {
        // The edges taken as they are beyond the picture, so that its
        // border is not darkened, and cut back to it.
        let extent = image.extent
        unsharp.setValue(image.clampedToExtent(), forKey: kCIInputImageKey)
        unsharp.setValue(1.0, forKey: kCIInputRadiusKey)
        unsharp.setValue(sharpen, forKey: kCIInputIntensityKey)
        image = unsharp.outputImage?.cropped(to: extent) ?? image
      }
      if !luts.isEmpty, let maskPath = compareMaskPath {
        // The original where the mask is black, the corrected picture
        // where it is white; the mask's greys taken as they are.
        if compareMask == nil {
          compareMask = CIImage(
            contentsOf: URL(fileURLWithPath: maskPath), options: [.colorSpace: NSNull()])
        }
        if let mask = compareMask, let blend = CIFilter(name: "CIBlendWithMask") {
          blend.setValue(image, forKey: kCIInputImageKey)
          blend.setValue(original, forKey: kCIInputBackgroundImageKey)
          blend.setValue(mask, forKey: kCIInputMaskImageKey)
          image = blend.outputImage ?? image
        }
        if compareLine == nil, let linePath = compareLinePath {
          compareLine = CIImage(
            contentsOf: URL(fileURLWithPath: linePath), options: [.colorSpace: space])
        }
        if let line = compareLine {
          image = line.composited(over: image)
        }
      }
      for (number, layer) in layers.enumerated() where !layer.pictures.isEmpty {
        let index = Effects.index(layer.pictures.map(\.seconds), at: seconds)
        if pictureShown[number] != index {
          // Its values taken as [space]'s, as ffmpeg lays them on.
          pictures[number] = CIImage(
            contentsOf: URL(fileURLWithPath: layer.pictures[index].path),
            options: [.colorSpace: space])
          pictureShown[number] = index
        }
        guard let picture = pictures[number] else { continue }
        // The picture's top-left corner at (x, y) of the frame; Core
        // Image's origin is the bottom left.
        let placed = picture.transformed(
          by: CGAffineTransform(
            translationX: layer.x.rounded(),
            y: (work.height - layer.y - picture.extent.height).rounded()))
        image = placed.composited(over: image)
      }
      image = image.cropped(to: CGRect(origin: .zero, size: work))
      if fit != nil {
        // Scaled to fit and padded with black, as ffmpeg's scale and
        // pad; after the layers, so that they lie on the picture.
        let scale = min(renderSize.width / work.width, renderSize.height / work.height)
        let lanczos = CIFilter(name: "CILanczosScaleTransform")
        lanczos?.setValue(image, forKey: kCIInputImageKey)
        lanczos?.setValue(scale, forKey: kCIInputScaleKey)
        lanczos?.setValue(1.0, forKey: kCIInputAspectRatioKey)
        let scaled =
          lanczos?.outputImage
          ?? image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let placed = scaled.transformed(
          by: CGAffineTransform(
            translationX: ((renderSize.width - scaled.extent.width) / 2 - scaled.extent.minX)
              .rounded(),
            y: ((renderSize.height - scaled.extent.height) / 2 - scaled.extent.minY).rounded()))
        image = placed.composited(
          over: CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: renderSize)))
      }
      return image.cropped(to: CGRect(origin: .zero, size: renderSize))
    }
  }

  // The video and its sound as they are, in a file of [output]'s type
  // (an MP4, or a MOV for that ending), its index at the front: what a
  // run writes of a video it changes nothing in.
  private func copy(_ input: String, to output: String) async throws {
    let out = URL(fileURLWithPath: output)
    try? FileManager.default.removeItem(at: out)
    let asset = AVURLAsset(url: URL(fileURLWithPath: input))
    guard
      let export = AVAssetExportSession(
        asset: asset, presetName: AVAssetExportPresetPassthrough)
    else {
      throw EngineError(description: "The video cannot be copied")
    }
    let type: AVFileType = out.pathExtension.lowercased() == "mov" ? .mov : .mp4
    guard export.supportedFileTypes.contains(type) else {
      throw EngineError(description: "The video cannot be copied into this kind of file")
    }
    export.outputURL = out
    export.outputFileType = type
    export.shouldOptimizeForNetworkUse = true
    await export.export()
    guard export.status == .completed else {
      throw export.error ?? EngineError(description: "The video could not be copied")
    }
  }

  /// The videos at [inputs] (the parts of one video, each written by
  /// this engine in one size) as one video at [output], one after the
  /// other (spec §10.167). Without a fade the pictures and the sound are
  /// copied as they are. With one, each part fades into the next over
  /// [fade] seconds, picture and sound, and the video is encoded anew by
  /// the system's export for the parts' codec.
  private func join(_ inputs: [String], to output: String, fade: Double) async throws {
    let out = URL(fileURLWithPath: output)
    try? FileManager.default.removeItem(at: out)
    let composition = AVMutableComposition()
    // The assets are held with their tracks: a track does not keep its
    // asset, and one whose asset is gone cannot be exported.
    var pieces:
      [(asset: AVURLAsset, video: AVAssetTrack, audio: AVAssetTrack?, range: CMTimeRange)] = []
    for input in inputs {
      let asset = AVURLAsset(
        url: URL(fileURLWithPath: input),
        options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
      guard let video = try await asset.loadTracks(withMediaType: .video).first else {
        throw EngineError(description: "A part has no picture")
      }
      let range = try await video.load(.timeRange)
      let audio = try await asset.loadTracks(withMediaType: .audio).first
      pieces.append((asset, video, audio, range))
    }
    let first = pieces[0].video
    let transform = try await first.load(.preferredTransform)
    let natural = try await first.load(.naturalSize)
    let rate = try await first.load(.nominalFrameRate)
    let formats = try await first.load(.formatDescriptions)
    let codec = formats.first.map { CMFormatDescriptionGetMediaSubType($0) }
    let mov = out.pathExtension.lowercased() == "mov"
    let crossing = fade > 0
    let overlap = CMTime(seconds: crossing ? fade : 0, preferredTimescale: 600)

    // Without a fade one track of each kind; with one, two that take the
    // parts in turn, so that the end of a part and the start of the next
    // lie over each other.
    let tracks = crossing ? 2 : 1
    var videoTracks: [AVMutableCompositionTrack] = []
    var audioTracks: [AVMutableCompositionTrack] = []
    for _ in 0..<tracks {
      guard
        let video = composition.addMutableTrack(
          withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
      else {
        throw EngineError(description: "The parts cannot be joined")
      }
      video.preferredTransform = transform
      videoTracks.append(video)
    }
    if pieces.contains(where: { $0.audio != nil }) {
      for _ in 0..<tracks {
        if let audio = composition.addMutableTrack(
          withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        {
          audioTracks.append(audio)
        }
      }
    }
    var starts: [CMTime] = []
    var cursor = CMTime.zero
    for (i, piece) in pieces.enumerated() {
      starts.append(cursor)
      try videoTracks[i % tracks].insertTimeRange(piece.range, of: piece.video, at: cursor)
      if let audio = piece.audio, !audioTracks.isEmpty {
        // The sound as long as the picture, no longer.
        let heard = try await audio.load(.timeRange)
        let length = CMTimeMinimum(piece.range.duration, heard.duration)
        try audioTracks[i % tracks].insertTimeRange(
          CMTimeRange(start: heard.start, duration: length), of: audio, at: cursor)
      }
      cursor = cursor + piece.range.duration - overlap
    }

    let preset: String
    if !crossing {
      preset = AVAssetExportPresetPassthrough
    } else if codec == kCMVideoCodecType_AppleProRes422 {
      preset = AVAssetExportPresetAppleProRes422LPCM
    } else if codec == kCMVideoCodecType_H264 {
      preset = AVAssetExportPresetHighestQuality
    } else {
      preset = AVAssetExportPresetHEVCHighestQuality
    }
    guard let export = AVAssetExportSession(asset: composition, presetName: preset) else {
      throw EngineError(description: "The parts cannot be joined")
    }
    let type: AVFileType = mov ? .mov : .mp4
    guard export.supportedFileTypes.contains(type) else {
      throw EngineError(description: "The parts cannot be joined into this kind of file")
    }
    if crossing {
      // Each part alone on the picture, and between two the one that
      // ends fading out over the one that starts.
      var instructions: [AVMutableVideoCompositionInstruction] = []
      for (i, piece) in pieces.enumerated() {
        let start = starts[i]
        let end = start + piece.range.duration
        let aloneFrom = i == 0 ? start : start + overlap
        let aloneTo = i == pieces.count - 1 ? end : end - overlap
        let own = AVMutableVideoCompositionLayerInstruction(assetTrack: videoTracks[i % tracks])
        own.setTransform(transform, at: .zero)
        if aloneTo > aloneFrom {
          let alone = AVMutableVideoCompositionInstruction()
          alone.timeRange = CMTimeRange(start: aloneFrom, end: aloneTo)
          alone.layerInstructions = [own]
          instructions.append(alone)
        }
        if i < pieces.count - 1 {
          let across = AVMutableVideoCompositionInstruction()
          across.timeRange = CMTimeRange(start: aloneTo, end: end)
          let leaving = AVMutableVideoCompositionLayerInstruction(
            assetTrack: videoTracks[i % tracks])
          leaving.setTransform(transform, at: .zero)
          leaving.setOpacityRamp(fromStartOpacity: 1, toEndOpacity: 0, timeRange: across.timeRange)
          let coming = AVMutableVideoCompositionLayerInstruction(
            assetTrack: videoTracks[(i + 1) % tracks])
          coming.setTransform(transform, at: .zero)
          across.layerInstructions = [leaving, coming]
          instructions.append(across)
        }
      }
      let upright = natural.applying(transform)
      let video = AVMutableVideoComposition()
      video.instructions = instructions
      video.renderSize = CGSize(width: abs(upright.width), height: abs(upright.height))
      video.frameDuration = CMTime(
        value: 600, timescale: CMTimeScale((Double(rate > 0 ? rate : 30) * 600).rounded()))
      export.videoComposition = video
      if !audioTracks.isEmpty {
        let mix = AVMutableAudioMix()
        var parameters: [AVMutableAudioMixInputParameters] = []
        for (t, track) in audioTracks.enumerated() {
          let own = AVMutableAudioMixInputParameters(track: track)
          for (i, piece) in pieces.enumerated() where i % tracks == t {
            let start = starts[i]
            let end = start + piece.range.duration
            if i > 0 {
              own.setVolumeRamp(
                fromStartVolume: 0, toEndVolume: 1,
                timeRange: CMTimeRange(start: start, duration: overlap))
            }
            if i < pieces.count - 1 {
              own.setVolumeRamp(
                fromStartVolume: 1, toEndVolume: 0,
                timeRange: CMTimeRange(start: end - overlap, duration: overlap))
            }
          }
          parameters.append(own)
        }
        mix.inputParameters = parameters
        export.audioMix = mix
      }
    }
    export.outputURL = out
    export.outputFileType = type
    export.shouldOptimizeForNetworkUse = true
    // How far it is, and a Stop, while the export goes.
    let watch = Task.detached { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard let self else { return }
        if self.isCancelled() {
          export.cancelExport()
          return
        }
        let done = Int((export.progress * 100).rounded())
        self.lock.withLock { self.percent = done }
      }
    }
    await export.export()
    watch.cancel()
    guard export.status == .completed else {
      throw export.error ?? EngineError(description: "The parts could not be joined")
    }
  }

  /// A camera's RAW file developed by the system's own decoder (Core
  /// Image's RAW filter), with the camera's white balance, upright, in
  /// sRGB, as a PNG: nothing is lost on the way to the colour
  /// correction, which makes much of little (a JPEG of the finest
  /// quality moved the corrected colours by 7 levels of 255 on average,
  /// 2026-12-15). Throws for a camera the system does not know.
  private func developRaw(_ path: String, scale: Double?, gains: [Double]?, expose: Bool = false)
    throws -> Data
  {
    guard let filter = CIRAWFilter(imageURL: URL(fileURLWithPath: path)) else {
      throw EngineError(description: "This RAW file cannot be developed by the system")
    }
    if let gains {
      Self.balance(filter, gains: gains)
    }
    if expose {
      Self.expose(filter)
    }
    if let scale, scale > 0, scale < 1 {
      filter.scaleFactor = Float(scale)
    }
    guard let image = filter.outputImage,
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let data = CIContext(options: [.workingFormat: CIFormat.RGBAh]).pngRepresentation(
        of: image, format: .RGBA8, colorSpace: space)
    else {
      throw EngineError(description: "This RAW file cannot be developed by the system")
    }
    return data
  }

  /// The white balance of [filter] moved so that the picture's red,
  /// green and blue come out multiplied by [gains] (in linear light,
  /// against each other: only their ratios count), as far as the
  /// decoder's temperature and tint reach (spec §10.175). The balance is
  /// then done on the RAW data, before the camera's curve, and not on
  /// the developed picture after it. Found by trying: a small
  /// development takes a few milliseconds, and the two ratios go one way
  /// each with the temperature and with the tint.
  private static func balance(_ filter: CIRAWFilter, gains: [Double]) {
    guard gains.count == 3, gains.allSatisfy({ $0 > 0 && $0.isFinite }),
      let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)
    else { return }
    let full = filter.scaleFactor
    filter.scaleFactor = 0.0625
    defer { filter.scaleFactor = full }
    let context = CIContext(options: [.workingFormat: CIFormat.RGBAh])
    // The picture's mean red, green and blue as it is developed now.
    func means() -> [Double]? {
      guard let image = filter.outputImage else { return nil }
      let extent = image.extent.integral
      let w = Int(extent.width)
      let h = Int(extent.height)
      guard w > 0, h > 0 else { return nil }
      var pixels = [Float](repeating: 0, count: w * h * 4)
      pixels.withUnsafeMutableBytes { raw in
        context.render(
          image, toBitmap: raw.baseAddress!, rowBytes: w * 16, bounds: extent, format: .RGBAf,
          colorSpace: linear)
      }
      var sum = [0.0, 0.0, 0.0]
      for i in stride(from: 0, to: pixels.count, by: 4) {
        for c in 0..<3 {
          sum[c] += Double(min(max(pixels[i + c], 0), 1))
        }
      }
      return sum.allSatisfy({ $0 > 0 }) ? sum : nil
    }
    let shotTemperature = filter.neutralTemperature
    let shotTint = filter.neutralTint
    guard let shot = means() else { return }
    // What the ratios are to become.
    let redGreen = shot[0] / shot[1] * gains[0] / gains[1]
    let blueGreen = shot[2] / shot[1] * gains[2] / gains[1]
    var temperature = Double(shotTemperature)
    var tint = Double(shotTint)
    for _ in 0..<4 {
      // The temperature: red against blue (warmer, more red).
      var low = log(2500.0)
      var high = log(50000.0)
      for _ in 0..<14 {
        let mid = (low + high) / 2
        filter.neutralTemperature = Float(exp(mid))
        filter.neutralTint = Float(tint)
        guard let m = means() else { break }
        if m[0] / m[2] < redGreen / blueGreen { low = mid } else { high = mid }
      }
      temperature = exp((low + high) / 2)
      // The tint: red and blue together against green.
      var lowTint = -150.0
      var highTint = 150.0
      for _ in 0..<14 {
        let mid = (lowTint + highTint) / 2
        filter.neutralTemperature = Float(temperature)
        filter.neutralTint = Float(mid)
        guard let m = means() else { break }
        if (m[0] * m[2]) / (m[1] * m[1]) < redGreen * blueGreen { lowTint = mid } else { highTint = mid }
      }
      tint = (lowTint + highTint) / 2
    }
    filter.neutralTemperature = Float(temperature)
    filter.neutralTint = Float(tint)
    engineTrace(
      "RAW balance: \(shotTemperature) K, tint \(shotTint) as shot; \(Int(temperature)) K, tint "
        + "\(Int(tint)) for gains \(gains)")
  }

  /// Where the brightest of the picture is to lie, of 1, and how far
  /// the exposure is moved to bring it there, in stops (spec §10.188).
  static let rawExposureTarget = 0.94
  static let rawExposureShare = 0.995
  static let rawExposureMost = 2.0
  static let rawExposureLeast = 0.1

  /// The exposure of [filter] moved, on the RAW data, so that the
  /// brightest of the picture (the level [rawExposureShare] of its
  /// pixels lie under, by the brightest of each pixel's red, green and
  /// blue, as the picture is shown) comes to [rawExposureTarget]: a
  /// picture whose highlights the camera's exposure pushed past white
  /// gets them back from what the RAW data holds above it, and a dark
  /// one is lifted before it is made 8 bits and not after. Never more
  /// than [rawExposureMost] stops either way; a move under
  /// [rawExposureLeast] is not made. Found by trying, as the balance is.
  private static func expose(_ filter: CIRAWFilter) {
    guard let shown = CGColorSpace(name: CGColorSpace.sRGB) else { return }
    let full = filter.scaleFactor
    filter.scaleFactor = 0.0625
    defer { filter.scaleFactor = full }
    let context = CIContext(options: [.workingFormat: CIFormat.RGBAh])
    // The level the brightest share of the pixels starts at, 0 to 1.
    func top() -> Double? {
      guard let image = filter.outputImage else { return nil }
      let extent = image.extent.integral
      let w = Int(extent.width)
      let h = Int(extent.height)
      guard w > 0, h > 0 else { return nil }
      var pixels = [UInt8](repeating: 0, count: w * h * 4)
      pixels.withUnsafeMutableBytes { raw in
        context.render(
          image, toBitmap: raw.baseAddress!, rowBytes: w * 4, bounds: extent, format: .RGBA8,
          colorSpace: shown)
      }
      var counts = [Int](repeating: 0, count: 256)
      for i in stride(from: 0, to: pixels.count, by: 4) {
        counts[Int(max(pixels[i], pixels[i + 1], pixels[i + 2]))] += 1
      }
      let under = Int(Double(w * h) * rawExposureShare)
      var seen = 0
      for level in 0..<256 {
        seen += counts[level]
        if seen >= under { return Double(level) / 255 }
      }
      return 1
    }
    let shot = filter.exposure
    guard let asShot = top() else { return }
    var low = -rawExposureMost
    var high = rawExposureMost
    for _ in 0..<10 {
      let mid = (low + high) / 2
      filter.exposure = shot + Float(mid)
      guard let level = top() else { break }
      if level < rawExposureTarget { low = mid } else { high = mid }
    }
    let move = (low + high) / 2
    filter.exposure = abs(move) < rawExposureLeast ? shot : shot + Float(move)
    engineTrace(
      "RAW exposure: the brightest at \(asShot) as shot; moved "
        + "\(abs(move) < rawExposureLeast ? 0 : move) stops")
  }

  /// The same RAW file developed at 16 bits a channel (spec §10.174):
  /// its pixels written to [output] as they lie in memory, four 16-bit
  /// values a pixel (red, green, blue, and one not used), sRGB, upright.
  /// Gives the picture's width and height.
  private func developRawDeep(_ path: String, to output: String, gains: [Double]?) throws
    -> [String: Any]
  {
    guard let filter = CIRAWFilter(imageURL: URL(fileURLWithPath: path)) else {
      throw EngineError(description: "This RAW file cannot be developed by the system")
    }
    if let gains {
      Self.balance(filter, gains: gains)
    }
    guard
      let image = filter.outputImage,
      let space = CGColorSpace(name: CGColorSpace.sRGB)
    else {
      throw EngineError(description: "This RAW file cannot be developed by the system")
    }
    let extent = image.extent.integral
    let width = Int(extent.width)
    let height = Int(extent.height)
    guard width > 0, height > 0 else {
      throw EngineError(description: "This RAW file cannot be developed by the system")
    }
    let rowBytes = width * 8
    var data = Data(count: rowBytes * height)
    data.withUnsafeMutableBytes { raw in
      CIContext(options: [.workingFormat: CIFormat.RGBAh]).render(
        image, toBitmap: raw.baseAddress!, rowBytes: rowBytes, bounds: extent,
        format: .RGBA16, colorSpace: space)
    }
    try data.write(to: URL(fileURLWithPath: output))
    return ["width": width, "height": height]
  }

  private func isCancelled() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return cancelled
  }

  // Whether [error] is iOS taking the export away (the screen locked,
  // the app left the foreground): AVFoundation's "operation interrupted",
  // itself or underneath, or any failure while the app is not active.
  private func isInterruption(_ error: Error) async -> Bool {
    #if os(iOS)
    var next: NSError? = error as NSError
    while let current = next {
      if current.domain == AVFoundationErrorDomain
        && (current.code == AVError.Code.operationInterrupted.rawValue
          || current.code == AVError.Code.sessionWasInterrupted.rawValue)
      {
        return true
      }
      next = current.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    if error is EngineError { return false }
    return await !Self.appActive()
    #else
    // A Mac takes no export away.
    return false
    #endif
  }

  // Whether the app is in the foreground; a Mac's app always counts.
  private static func appActive() async -> Bool {
    #if os(iOS)
    return await UIApplication.shared.applicationState == .active
    #else
    return true
    #endif
  }

  // The encode, started again (up to three times) when iOS interrupted
  // it, once the app is in the foreground again.
  private func encodeAgainWhenInterrupted(_ args: [String: Any]) async throws -> [String: Any] {
    #if os(macOS)
      // A Mac slows an app that is behind other windows (App Nap) and may
      // sleep: neither while a video is written.
      let activity = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleSystemSleepDisabled], reason: "Writing a video")
      defer { ProcessInfo.processInfo.endActivity(activity) }
    #endif
    var tries = 0
    while true {
      do {
        return try await encode(args)
      } catch {
        if isCancelled() { throw EngineError(description: "Stopped") }
        let interrupted = await isInterruption(error)
        let active = await Self.appActive()
        engineTrace(
          "encode failed: \(describe(error)); interruption \(interrupted), app active \(active)")
        guard interrupted else { throw error }
        tries += 1
        if tries > 3 {
          throw EngineError(
            description: "iOS stopped the export because the screen locked or UWMedia was "
              + "left. Keep UWMedia open and run it again.")
        }
        while await !Self.appActive() {
          if isCancelled() { throw EngineError(description: "Stopped") }
          try await Task.sleep(nanoseconds: 500_000_000)
        }
        engineTrace("app active again: encode try \(tries + 1)")
      }
    }
  }

  private func encode(_ args: [String: Any]) async throws -> [String: Any] {
    let source = URL(fileURLWithPath: args["input"] as! String)
    let out = URL(fileURLWithPath: args["output"] as! String)
    try? FileManager.default.removeItem(at: out)
    let asset = AVURLAsset(url: source)
    guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
      throw EngineError(description: "No video in the file")
    }
    let whole = try await asset.load(.duration).seconds
    // A part of the video only ("start" and "end", seconds): the LUTs'
    // and pictures' times count from its start.
    let from = min(max((args["start"] as? NSNumber)?.doubleValue ?? 0, 0), max(whole, 0))
    let to = min((args["end"] as? NSNumber)?.doubleValue ?? whole, whole)
    let part = to > from && (from > 0 || to < whole)
    let first = part ? CMTime(seconds: from, preferredTimescale: 600) : CMTime.zero
    let duration = part ? to - from : whole
    let formats = try await videoTrack.load(.formatDescriptions)
    let hdr = formats.contains(where: Self.isHdr)
    // HEVC, but H.264 for a copy made for sharing.
    let h264 = args["codec"] as? String == "h264"
    // ProRes 422 for a video that goes on to an editor (the Mac's
    // setting, spec §10.169): 10 bits whatever the source, into a MOV,
    // at the encoder's own rate.
    let prores = args["codec"] as? String == "prores422"
    // A 10-bit source stays 10-bit (HEVC Main 10), as the desktop's
    // ffmpeg keeps it: the frames are read, worked on and written with
    // more than 8 bits. A copy for sharing is 8-bit H.264 whatever the
    // source.
    let tenBit = !h264 && (prores || (formats.map(Self.bits).max() ?? 8) >= 10)
    let deep = tenBit ? CIContext(options: [.workingFormat: CIFormat.RGBAh]) : nil
    let effects = Effects(args, hdr: hdr)
    try effects.check()
    // withLock, not lock()/unlock(): this is an async function.
    lock.withLock { percent = nil }

    // Every frame goes through Core Image, which also turns the picture
    // upright; the output is SDR (BT.709).
    let composition = AVMutableVideoComposition(
      asset: asset,
      applyingCIFiltersWithHandler: { request in
        request.finish(
          with: effects.apply(
            to: request.sourceImage, at: request.compositionTime.seconds - first.seconds,
            renderSize: request.renderSize),
          context: deep)
      })
    if let fit = effects.fit {
      composition.renderSize = fit
    }
    composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
    composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
    composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
    let size = composition.renderSize

    let reader = try AVAssetReader(asset: asset)
    if part {
      reader.timeRange = CMTimeRange(
        start: first, duration: CMTime(seconds: duration, preferredTimescale: 600))
    }
    let videoOut = AVAssetReaderVideoCompositionOutput(
      videoTracks: [videoTrack],
      videoSettings: [
        kCVPixelBufferPixelFormatTypeKey as String:
          tenBit
          ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
          : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      ])
    videoOut.videoComposition = composition
    videoOut.alwaysCopiesSampleData = false
    reader.add(videoOut)

    let mov = prores || out.pathExtension.lowercased() == "mov"
    let writer = try AVAssetWriter(outputURL: out, fileType: mov ? .mov : .mp4)
    var compression: [String: Any] = [:]
    if tenBit && !prores {
      compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String
    }
    if !prores, let bitrate = (args["bitrate"] as? NSNumber)?.intValue, bitrate > 0 {
      compression[AVVideoAverageBitRateKey] = bitrate
    }
    var videoSettings: [String: Any] = [
      AVVideoCodecKey: prores
        ? AVVideoCodecType.proRes422 : h264 ? AVVideoCodecType.h264 : AVVideoCodecType.hevc,
      AVVideoWidthKey: Int(size.width),
      AVVideoHeightKey: Int(size.height),
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
    ]
    if !compression.isEmpty {
      videoSettings[AVVideoCompressionPropertiesKey] = compression
    }
    let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoIn.expectsMediaDataInRealTime = false
    writer.add(videoIn)

    // The sound as it is; a kind the file type cannot hold (PCM or
    // spatial sound in an MP4) as AAC.
    var audio: [(AVAssetReaderOutput, AVAssetWriterInput)] = []
    for track in try await asset.loadTracks(withMediaType: .audio) {
      let format = try await track.load(.formatDescriptions).first
      let kind = format.map { CMFormatDescriptionGetMediaSubType($0) }
      let aac = kind == kAudioFormatMPEG4AAC
      var output: AVAssetReaderOutput = AVAssetReaderTrackOutput(
        track: track, outputSettings: nil)
      var input = AVAssetWriterInput(
        mediaType: .audio, outputSettings: nil, sourceFormatHint: format)
      if !(aac || mov) || !writer.canAdd(input) {
        let source = format.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0) }?
          .pointee
        let channels = min(max(Int(source?.mChannelsPerFrame ?? 2), 1), 2)
        let rate = source.map { $0.mSampleRate }.flatMap { $0 > 0 ? $0 : nil } ?? 48000
        output = AVAssetReaderTrackOutput(
          track: track,
          outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVNumberOfChannelsKey: channels,
          ])
        input = AVAssetWriterInput(
          mediaType: .audio,
          outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: channels,
            AVSampleRateKey: min(rate, 48000),
            AVEncoderBitRateKey: 96000 * channels,
          ])
      }
      input.expectsMediaDataInRealTime = false
      guard reader.canAdd(output), writer.canAdd(input) else {
        throw EngineError(description: "The sound of this video cannot be written")
      }
      reader.add(output)
      writer.add(input)
      audio.append((output, input))
    }

    let stop = lock.withLock {
      self.reader = reader
      self.writer = writer
      return cancelled
    }
    if stop { throw EngineError(description: "Stopped") }

    let started = Date()
    guard reader.startReading() else {
      throw reader.error ?? EngineError(description: "The video could not be read")
    }
    guard writer.startWriting() else {
      throw writer.error ?? EngineError(description: "The video could not be written")
    }
    writer.startSession(atSourceTime: first)

    await withTaskGroup(of: Void.self) { group in
      group.addTask {
        await MediaEngine.pump(
          videoOut, into: videoIn, writer: writer, queue: "uwmedia.engine.video",
          stop: self.isCancelled
        ) { time in
          guard duration > 0 else { return }
          self.lock.lock()
          self.percent = max(0, min(100, Int((time - first.seconds) / duration * 100)))
          self.lock.unlock()
        }
      }
      for (number, (output, input)) in audio.enumerated() {
        group.addTask {
          await MediaEngine.pump(
            output, into: input, writer: writer, queue: "uwmedia.engine.audio\(number)",
            stop: self.isCancelled)
        }
      }
    }

    engineTrace(
      "pumps ended: reader \(reader.status.rawValue) \(describe(reader.error)), "
        + "writer \(writer.status.rawValue) \(describe(writer.error))")
    if isCancelled() {
      reader.cancelReading()
      writer.cancelWriting()
      throw EngineError(description: "Stopped")
    }
    if reader.status == .failed {
      writer.cancelWriting()
      throw reader.error ?? EngineError(description: "The video could not be read")
    }
    if writer.status == .failed {
      reader.cancelReading()
      throw writer.error ?? EngineError(description: "The video could not be written")
    }
    await writer.finishWriting()
    if isCancelled() {
      // Stopped after the last sample: no result is left either.
      try? FileManager.default.removeItem(at: out)
      throw EngineError(description: "Stopped")
    }
    if writer.status != .completed {
      reader.cancelReading()
      throw writer.error ?? EngineError(description: "The video could not be written")
    }
    let bytes = (try? FileManager.default.attributesOfItem(atPath: out.path)[.size] as? Int) ?? 0
    return [
      "ms": Int(Date().timeIntervalSince(started) * 1000),
      "bytes": bytes,
      "mime": prores ? "video/prores" : h264 ? "video/avc" : "video/hevc",
      "encoder": "AVAssetWriter",
    ]
  }

  // Resumes a continuation once, whoever asks first.
  private final class Once {
    private let lock = NSLock()
    private var done: CheckedContinuation<Void, Never>?

    init(_ done: CheckedContinuation<Void, Never>) { self.done = done }

    func resume() {
      lock.lock()
      let waiting = done
      done = nil
      lock.unlock()
      waiting?.resume()
    }
  }

  // Every sample of [output] into [input], as fast as the writer takes
  // them, until [stop] says Stop was pressed. A writer that failed, or one
  // waiting when Stop comes, may never ask for more: a watch on its state
  // and on [stop] ends the wait then. The reader is never cancelled here:
  // the caller does that once every pump has ended.
  private static func pump(
    _ output: AVAssetReaderOutput, into input: AVAssetWriterInput, writer: AVAssetWriter,
    queue: String, stop: @escaping () -> Bool, progress: ((Double) -> Void)? = nil
  ) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      let done = Once(continuation)
      let serial = DispatchQueue(label: queue)
      var finished = false
      func watch() {
        serial.asyncAfter(deadline: .now() + 0.5) {
          if finished { return }
          if writer.status == .failed || writer.status == .cancelled || stop() {
            engineTrace("\(queue): watch ends it, writer \(writer.status.rawValue)")
            finished = true
            done.resume()
          } else {
            watch()
          }
        }
      }
      watch()
      input.requestMediaDataWhenReady(on: serial) {
        while input.isReadyForMoreMediaData {
          if finished { return }
          if stop() {
            finished = true
            done.resume()
            return
          }
          guard let sample = output.copyNextSampleBuffer(), input.append(sample) else {
            engineTrace("\(queue): no more samples, writer \(writer.status.rawValue)")
            finished = true
            input.markAsFinished()
            done.resume()
            return
          }
          progress?(CMSampleBufferGetPresentationTimeStamp(sample).seconds)
        }
      }
    }
  }
}

/// A video written from pictures the app draws (the Overlay Generator's
/// overlay alone, `docs/design/macos-remove-ffmpeg.md` step 4): each picture shown for
/// a number of frames, as ProRes 4444 with its transparency or as HEVC.
/// One at a time: opened, given its pictures in order, closed.
final class FrameWriter {
  private var writer: AVAssetWriter?
  private var input: AVAssetWriterInput?
  private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
  private var width = 0
  private var height = 0
  private var alpha = false
  private var timescale: Int32 = 30000
  private var frameTicks: Int64 = 1000
  private var written: Int64 = 0
  private var output: URL?
  private var cancelled = false

  func open(_ args: [String: Any]) throws {
    guard writer == nil else {
      throw EngineError(description: "Another video is being written")
    }
    guard let path = args["output"] as? String, let width = args["width"] as? Int,
      let height = args["height"] as? Int, width > 0, height > 0
    else {
      throw EngineError(description: "No output or size")
    }
    let fps = (args["fps"] as? NSNumber)?.doubleValue ?? 30
    let prores = args["codec"] as? String == "prores4444"
    let out = URL(fileURLWithPath: path)
    try? FileManager.default.removeItem(at: out)
    let writer = try AVAssetWriter(
      outputURL: out, fileType: out.pathExtension.lowercased() == "mp4" ? .mp4 : .mov)
    var settings: [String: Any] = [
      AVVideoCodecKey: prores ? AVVideoCodecType.proRes4444 : AVVideoCodecType.hevc,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
    ]
    if !prores, let quality = (args["quality"] as? NSNumber)?.doubleValue {
      settings[AVVideoCompressionPropertiesKey] = [AVVideoQualityKey: quality]
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    guard writer.canAdd(input) else {
      throw EngineError(description: "This kind of video cannot be written here")
    }
    writer.add(input)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
      ])
    guard writer.startWriting() else {
      throw writer.error ?? EngineError(description: "The video could not be written")
    }
    writer.startSession(atSourceTime: .zero)
    // Whole ticks a frame at any rate: 29.97 is 30000 over 1001.
    timescale = Int32((fps * 1000).rounded())
    frameTicks = 1000
    written = 0
    cancelled = false
    alpha = prores
    self.width = width
    self.height = height
    self.writer = writer
    self.input = input
    self.adaptor = adaptor
    output = out
  }

  /// [rgba] (width by height, the alpha not multiplied in) for the next
  /// [count] frames.
  func add(_ rgba: Data, count: Int) async throws {
    guard let writer, let input, let adaptor, let pool = adaptor.pixelBufferPool else {
      throw EngineError(description: "No video is being written")
    }
    guard rgba.count == width * height * 4 else {
      throw EngineError(description: "A picture of the wrong size")
    }
    var made: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
    guard let buffer = made else {
      throw EngineError(description: "No room for a picture")
    }
    CVPixelBufferLockBaseAddress(buffer, [])
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    if let base = CVPixelBufferGetBaseAddress(buffer) {
      rgba.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
        var from = vImage_Buffer(
          data: UnsafeMutableRawPointer(mutating: source.baseAddress!),
          height: vImagePixelCount(height), width: vImagePixelCount(width),
          rowBytes: width * 4)
        var to = vImage_Buffer(
          data: base, height: vImagePixelCount(height), width: vImagePixelCount(width),
          rowBytes: rowBytes)
        // RGBA to BGRA.
        let order: [UInt8] = [2, 1, 0, 3]
        vImagePermuteChannels_ARGB8888(&from, &to, order, vImage_Flags(kvImageNoFlags))
      }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    if alpha {
      CVBufferSetAttachment(
        buffer, kCVImageBufferAlphaChannelModeKey,
        kCVImageBufferAlphaChannelMode_StraightAlpha, .shouldPropagate)
    }
    for _ in 0..<max(count, 0) {
      while !input.isReadyForMoreMediaData {
        if cancelled || writer.status != .writing {
          throw writer.error ?? EngineError(description: "Stopped")
        }
        try await Task.sleep(nanoseconds: 2_000_000)
      }
      if cancelled { throw EngineError(description: "Stopped") }
      let time = CMTime(value: written * frameTicks, timescale: timescale)
      guard adaptor.append(buffer, withPresentationTime: time) else {
        throw writer.error ?? EngineError(description: "The video could not be written")
      }
      written += 1
    }
  }

  func close() async throws {
    guard let writer, let input else {
      throw EngineError(description: "No video is being written")
    }
    defer { forget() }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: written * frameTicks, timescale: timescale))
    await writer.finishWriting()
    if writer.status != .completed {
      if let output { try? FileManager.default.removeItem(at: output) }
      throw writer.error ?? EngineError(description: "The video could not be written")
    }
  }

  /// Stops the video being written and removes what there is of it.
  func cancel() {
    cancelled = true
    writer?.cancelWriting()
    if let output { try? FileManager.default.removeItem(at: output) }
    forget()
  }

  private func forget() {
    writer = nil
    input = nil
    adaptor = nil
    output = nil
  }
}

/// The extension of the camera's RAW format that the file at [url] is by
/// its bytes, or nil when it is none the app knows. Photos can hand the
/// RAW half of a RAW + JPEG pair over as a JPEG by type and by name
/// (owner on a Mac, 2026-12-16: an ARW as "DSC09843.jpeg", and the
/// preview was black; spec §10.199 b), and the system's own reader then
/// goes by the name.
func rawExtensionByContent(of url: URL) -> String? {
  guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
  defer { try? handle.close() }
  let head = [UInt8](handle.readData(ofLength: 1 << 16))
  guard head.count >= 16 else { return nil }
  func starts(_ text: String) -> Bool {
    Array(text.utf8) == Array(head.prefix(text.utf8.count))
  }
  if starts("FUJIFILMCCD-RAW") { return "raf" }
  if Array(head[4..<12]) == Array("ftypcrx ".utf8) { return "cr3" }
  if starts("IIRO") || starts("IIRS") || starts("MMOR") { return "orf" }
  if starts("IIU\0") { return "rw2" }
  let little = starts("II*\0")
  guard little || starts("MM\0*") else { return nil }
  // A TIFF file: the camera's make in its first directory says whose.
  func number(_ at: Int, _ bytes: Int) -> Int? {
    guard at >= 0, at + bytes <= head.count else { return nil }
    var value = 0
    for i in 0..<bytes {
      value = value << 8 | Int(head[little ? at + bytes - 1 - i : at + i])
    }
    return value
  }
  guard let directory = number(4, 4), let entries = number(directory, 2) else { return nil }
  var make = ""
  for index in 0..<min(entries, 200) {
    let entry = directory + 2 + index * 12
    guard let tag = number(entry, 2), let count = number(entry + 4, 4) else { break }
    if tag == 0xC612 {
      // DNGVersion.
      return "dng"
    }
    if tag == 0x010F, count > 0, count < 64 {
      let at = count <= 4 ? entry + 8 : (number(entry + 8, 4) ?? -1)
      if at >= 0, at + count <= head.count {
        make = String(decoding: head[at..<(at + count)], as: UTF8.self).uppercased()
      }
    }
  }
  for (name, ext) in [
    ("SONY", "arw"), ("CANON", "cr2"), ("NIKON", "nef"), ("PENTAX", "pef"), ("RICOH", "pef"),
  ] where make.contains(name) {
    return ext
  }
  return nil
}
