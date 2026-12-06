// Turns recorded frames (PNG + times.txt) into docs/images/demo.gif and site/demo.mp4,
// or, with a scene name, into the website's feature clip site/clip-<scene>.mp4 (no GIF).
//   swift scripts/make-demo-media.swift <frames-folder> [scene]
import AVFoundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

let dir = CommandLine.arguments[1]
let scene = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
let times = try! String(contentsOfFile: dir + "/times.txt", encoding: .utf8).split(separator: "\n").compactMap { Double($0) }
let files = (try! FileManager.default.contentsOfDirectory(atPath: dir)).filter { $0.hasSuffix(".png") }.sorted()
let n = min(times.count, files.count)

func scaled(_ path: String, width: Int) -> CGImage {
    let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil)!
    let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: width, kCGImageSourceCreateThumbnailWithTransform: true]
    return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)!
}

// GIF for the README: 800 px wide (under the 10 MB GitHub shows inline), every frame with its real duration.
if scene == nil {
let gifURL = URL(fileURLWithPath: "docs/images/demo.gif")
let gif = CGImageDestinationCreateWithURL(gifURL as CFURL, UTType.gif.identifier as CFString, n, nil)!
CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for i in 0..<n {
    let d = i + 1 < n ? times[i + 1] - times[i] : 2.0
    CGImageDestinationAddImage(gif, scaled(dir + "/" + files[i], width: 800), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: d]] as CFDictionary)
}
CGImageDestinationFinalize(gif)
}

// MP4 for the website: 1600 px wide H.264 at 30 fps, holding each frame for its real duration.
let mp4URL = URL(fileURLWithPath: scene.map { "site/clip-\($0).mp4" } ?? "site/demo.mp4")
try? FileManager.default.removeItem(at: mp4URL)
let first = scaled(dir + "/" + files[0], width: 1600)
let w = first.width / 2 * 2, h = first.height / 2 * 2
let writer = try! AVAssetWriter(outputURL: mp4URL, fileType: .mp4)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000]])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
writer.add(input); writer.startWriting(); writer.startSession(atSourceTime: .zero)
func buffer(_ img: CGImage) -> CVPixelBuffer {
    var pb: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
    CVPixelBufferLockBaseAddress(pb!, [])
    let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    CVPixelBufferUnlockBaseAddress(pb!, [])
    return pb!
}
for i in 0..<n {
    while !input.isReadyForMoreMediaData { usleep(1000) }
    adaptor.append(buffer(scaled(dir + "/" + files[i], width: 1600)), withPresentationTime: CMTime(seconds: times[i] - times[0], preferredTimescale: 600))
}
input.markAsFinished()
let done = DispatchSemaphore(value: 0)
writer.finishWriting { done.signal() }
done.wait()
print("\(scene.map { "clip-\($0).mp4" } ?? "demo.gif and demo.mp4") written (\(n) frames, \(String(format: "%.1f", times[n - 1] - times[0])) s)")
