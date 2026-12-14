// Records the scripted demo tour as PNG frames, capturing only Devtop's own windows.
// Nothing else on screen can appear: only the demo process's windows are captured by ScreenCaptureKit, not cropped out,
// so other apps and an installed copy of Devtop showing real data are left out.
//   swift scripts/record-tour.swift <frames-folder> [scene]
// Set DEVTOP_TOUR_SCREEN=<n> to record on another display (NSScreen index, for example 1 for an external one),
// DEVTOP_TOUR_WIDTH=<points> for a narrower window and DEVTOP_TOUR_ARGS="-appearance light" for light mode.
// Then: swift scripts/make-demo-media.swift <frames-folder> [scene]
// Without a scene it records the full tour; with one (search, processes, diagnose, agents) a short feature clip.
import AppKit
import ScreenCaptureKit

let out = CommandLine.arguments[1]
try? FileManager.default.removeItem(atPath: out)
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

// Launch Devtop on sample data with the scripted tour.
let app = Process()
// DEVTOP_APP picks another build, for example "dist/Devtop Dev.app" from scripts/demo.sh.
app.executableURL = URL(fileURLWithPath: (ProcessInfo.processInfo.environment["DEVTOP_APP"] ?? "dist/Devtop.app") + "/Contents/MacOS/Devtop")
var env = ProcessInfo.processInfo.environment
let scene = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
env["DEVTOP_DEMO"] = "1"; env["DEVTOP_TOUR"] = scene ?? "1"
app.environment = env
// DEVTOP_TOUR_ARGS="-appearance light" passes settings for this launch only (the argument domain is never saved).
// Window restoration is off: a copy of Devtop that was closed to the menu bar would otherwise restore no window.
app.arguments = ["-ApplePersistenceIgnoreState", "YES"] + (env["DEVTOP_TOUR_ARGS"].map { $0.split(separator: " ").map(String.init) } ?? [])
let pipe = Pipe()
app.standardOutput = pipe
try! app.run()
var tourDone = false, tourStarted = false
pipe.fileHandleForReading.readabilityHandler = { h in
    let s = String(decoding: h.availableData, as: UTF8.self)
    if s.contains("TOUR-START") { tourStarted = true }
    if s.contains("TOUR-DONE") { tourDone = true }
}

func shareable() async -> (SCShareableContent, SCRunningApplication, SCWindow)? {
    guard let c = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
          let a = c.applications.first(where: { $0.processID == app.processIdentifier }),
          let w = c.windows.filter({ $0.owningApplication?.processID == app.processIdentifier && $0.windowLayer == 0 && $0.frame.width > 600 })
              .max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }) else { return nil }
    return (c, a, w)
}

let sem = DispatchSemaphore(value: 0)
Task {
    var found: (SCShareableContent, SCRunningApplication, SCWindow)?
    // A scene may move the window to another display first; it says so with TOUR-START.
    if scene != nil { for _ in 0..<200 where !tourStarted { try? await Task.sleep(for: .milliseconds(50)) } }
    for _ in 0..<50 { found = await shareable(); if found != nil { break }; try? await Task.sleep(for: .milliseconds(200)) }
    guard let (content, _, window) = found, let display = content.displays.first(where: { $0.frame.intersects(window.frame) }) else {
        print("Devtop window not found"); app.terminate(); exit(1)
    }
    // Keep the demo window active so it doesn't flicker between active and inactive styling.
    let front = NSRunningApplication(processIdentifier: app.processIdentifier)
    front?.activate(); try? await Task.sleep(for: .milliseconds(400))
    // Only the demo process's own windows are composited, then cropped to the area they cover. Windows are picked
    // by process, not by app: an installed copy of Devtop shares the bundle identifier and would otherwise be
    // captured too, with real data. The list is refreshed every frame so sheets the tour opens are included.
    func ownWindows() async -> [SCWindow] {
        guard let c = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else { return [] }
        return c.windows.filter { $0.owningApplication?.processID == app.processIdentifier && $0.windowLayer == 0 }
    }
    func filter() async -> SCContentFilter? {
        let own = await ownWindows()
        return own.isEmpty ? nil : SCContentFilter(display: display, including: own)
    }
    let cfg = SCStreamConfiguration()
    let scale = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == display.displayID })?.backingScaleFactor ?? 2
    cfg.width = Int(display.frame.width * scale); cfg.height = Int(display.frame.height * scale)
    let r = window.frame
    // Everything except Devtop's windows is transparent, so the window is found from the first frame's opaque area.
    var crop: CGRect?
    func opaqueBounds(_ img: CGImage) -> CGRect {
        let w = img.width, h = img.height
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var minX = w, minY = h, maxX = 0, maxY = 0
        for y in stride(from: 0, to: h, by: 2) { for x in stride(from: 0, to: w, by: 2) where px[(y * w + x) * 4 + 3] > 200 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        return CGRect(x: minX, y: minY, width: maxX - minX + 2, height: maxY - minY + 2)
    }
    cfg.showsCursor = false
    // A feature clip starts with its scene, not with the app opening.
    if scene != nil { while !tourStarted { try? await Task.sleep(for: .milliseconds(50)) } }
    let t0 = Date()
    var times: [String] = []
    var i = 0
    while !tourDone && Date().timeIntervalSince(t0) < 60 {
        if front?.isActive == false { front?.activate() }
        if let f = await filter(), let full = try? await SCScreenshotManager.captureImage(contentFilter: f, configuration: cfg) {
            if crop == nil { crop = opaqueBounds(full); print("crop \(crop!) of \(full.width)×\(full.height)") }
            guard let img = full.cropping(to: crop!) else { continue }
            let rep = NSBitmapImageRep(cgImage: img)
            try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: String(format: "%@/f%04d.png", out, i)))
            times.append(String(format: "%.3f", Date().timeIntervalSince(t0))); i += 1
        }
        try? await Task.sleep(for: .milliseconds(scene == nil ? 120 : 30))
    }
    try! times.joined(separator: "\n").write(toFile: out + "/times.txt", atomically: true, encoding: .utf8)
    print("\(i) frames, \(String(format: "%.1f", Date().timeIntervalSince(t0))) s, window \(Int(r.width))×\(Int(r.height))")
    app.terminate()
    sem.signal()
}
sem.wait()
