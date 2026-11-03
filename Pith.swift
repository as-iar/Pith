// Pith: drag a file, hold Shift (convert), Command (tools) or Control (actions), drop on a wedge.
// Everything runs locally, and only when asked: nothing is watched or optimised automatically.
import AppKit
import Carbon.HIToolbox
import PDFKit
import UniformTypeIdentifiers
import Vision
import CoreImage

// MARK: - Helpers

enum Kind { case image, audio, video, pdf, doc, subtitle, archive, other }

func isDir(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

func kind(of url: URL) -> Kind {
    let ext = url.pathExtension.lowercased()
    if isDir(url) { return .other }
    if ["zip", "tar", "gz", "tgz", "bz2", "xz", "rar", "7z"].contains(ext) { return .archive }
    if ["srt", "vtt", "ass", "ssa"].contains(ext) { return .subtitle }
    guard let t = UTType(filenameExtension: ext) else { return .other }
    if t.conforms(to: .pdf) { return .pdf }
    if t.conforms(to: .image) { return .image }
    if t.conforms(to: .movie) { return .video }
    if t.conforms(to: .audio) { return .audio }
    if t.conforms(to: .text) || ["docx", "doc", "odt", "rtfd", "webarchive"].contains(ext) { return .doc }
    return .other
}

/// A Homebrew tool, if installed (pngquant, jpegoptim, gifsicle, gs, cwebp, cjxl, ffmpeg, ffprobe).
func brew(_ name: String) -> String? {
    ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)"].first { FileManager.default.isExecutableFile(atPath: $0) }
}
let ffmpegPath = brew("ffmpeg")

/// Next to the source, never overwriting: "a compressed.jpg", "a compressed 2.jpg", ...
/// Empty `ext` gives a folder-style name.
func out(_ src: URL, _ ext: String, _ suffix: String = "") -> URL {
    let dir = src.deletingLastPathComponent().path
    let name = src.deletingPathExtension().lastPathComponent + (suffix.isEmpty ? "" : " \(suffix)")
    let dot = ext.isEmpty ? "" : ".\(ext)"
    var path = "\(dir)/\(name)\(dot)", n = 2
    while FileManager.default.fileExists(atPath: path) { path = "\(dir)/\(name) \(n)\(dot)"; n += 1 }
    return URL(fileURLWithPath: path)
}

func run(_ tool: String, _ args: [String]) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

func output(_ tool: String, _ args: [String]) -> Data? {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? data : nil
}

func sips(_ args: [String]) -> Bool { run("/usr/bin/sips", args) }
func ff(_ args: [String]) -> Bool { ffmpegPath.map { run($0, ["-y"] + args) } ?? false }
func all(_ urls: [URL], _ f: (URL) -> Bool) -> Bool { urls.map(f).allSatisfy { $0 } }  // no short-circuit: try every file
func write(_ s: String, to url: URL) -> Bool { (try? s.write(to: url, atomically: true, encoding: .utf8)) != nil }

func size(_ url: URL) -> Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
func tmp(_ ext: String) -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext) }
func place(_ temp: URL, as dest: URL) -> URL? { (try? FileManager.default.moveItem(at: temp, to: dest)) != nil ? dest : nil }

func pixels(_ url: URL) -> (w: Int, h: Int)? {
    guard let rep = NSImageRep(contentsOf: url), rep.pixelsWide > 0 else { return nil }
    return (rep.pixelsWide, rep.pixelsHigh)
}

struct Media { var w = 0, h = 0, duration = 0.0, audio = false }
func probe(_ url: URL) -> Media? {
    guard let p = brew("ffprobe"),
          let data = output(p, ["-v", "error", "-show_entries", "stream=codec_type,width,height:format=duration", "-of", "json", url.path]),
          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    var m = Media()
    for s in json["streams"] as? [[String: Any]] ?? [] {
        if s["codec_type"] as? String == "audio" { m.audio = true }
        if s["codec_type"] as? String == "video", m.w == 0 { m.w = s["width"] as? Int ?? 0; m.h = s["height"] as? Int ?? 0 }
    }
    m.duration = Double((json["format"] as? [String: Any])?["duration"] as? String ?? "") ?? 0
    return m
}

// MARK: - Results

/// Brief "−63% · 2.4 MB → 0.9 MB" note near the cursor, like Clop's floating result.
func report(_ src: URL, _ dst: URL?) -> Bool {
    guard let dst else { return false }
    if dst == src { Toast.show("\(src.lastPathComponent)\nAlready as small as it gets"); return true }
    let before = size(src), after = size(dst), f = ByteCountFormatter()
    let pct = before > 0 ? Int((1 - Double(after) / Double(before)) * 100) : 0
    let change = pct >= 0 ? "−\(pct)%" : "+\(-pct)%"
    Toast.show("\(dst.lastPathComponent)\n\(change) · \(f.string(fromByteCount: Int64(before))) → \(f.string(fromByteCount: Int64(after)))")
    return true
}

final class Toast {
    static let panel: NSPanel = {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 56), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .popUpMenu; p.backgroundColor = .clear; p.isOpaque = false; p.ignoresMouseEvents = true
        let glass = NSGlassEffectView(frame: p.contentLayoutRect)
        glass.cornerRadius = 14
        glass.contentView = label
        p.contentView = glass
        return p
    }()
    static let label: NSTextField = {
        let l = NSTextField(wrappingLabelWithString: "")
        l.font = .systemFont(ofSize: 12, weight: .medium); l.alignment = .center
        return l
    }()
    static var hide: DispatchWorkItem?

    static func show(_ text: String) {
        DispatchQueue.main.async {
            label.stringValue = text
            label.frame = panel.contentLayoutRect.insetBy(dx: 10, dy: 8)
            let m = NSEvent.mouseLocation
            panel.setFrameOrigin(NSPoint(x: m.x + 24, y: m.y + 24))
            panel.orderFrontRegardless()
            hide?.cancel()
            hide = DispatchWorkItem { panel.orderOut(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: hide!)
        }
    }
}

// MARK: - Choices

/// Set by the CLI (--choice) so choice-taking tools can run unattended.
var cliChoice: String?

/// A pop-up menu at the cursor; "Custom…" asks for a value. Call from a background queue.
func choose(_ options: [String], custom: String? = nil) -> String? {
    if let cliChoice { return cliChoice }
    if Thread.isMainThread { return nil }  // CLI without --choice: nothing to ask
    return DispatchQueue.main.sync {
        final class Pick: NSObject { var value: String?; @objc func pick(_ s: NSMenuItem) { value = s.title } }
        let menu = NSMenu(), pick = Pick()
        for o in options + (custom == nil ? [] : ["Custom…"]) {
            let item = menu.addItem(withTitle: o, action: #selector(Pick.pick(_:)), keyEquivalent: "")
            item.target = pick
        }
        NSApp.activate()
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        guard pick.value == "Custom…", let custom else { return pick.value }
        let alert = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        alert.messageText = custom
        alert.accessoryView = field
        alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert.runModal() == .alertFirstButtonReturn && !field.stringValue.isEmpty ? field.stringValue : nil
    }
}

/// "8 MB (Discord)" / "8" / "8mb" → bytes.
func bytes(_ s: String) -> Int? {
    let n = s.lowercased().prefix { "0123456789.".contains($0) }
    guard let v = Double(n), v > 0 else { return nil }
    return Int(v * (s.lowercased().contains("kb") ? 1_000 : 1_000_000))
}

/// "16:9" / "1920x1080" / "1920×1080" → (w, h).
func ratio(_ s: String) -> (Double, Double)? {
    let parts = s.prefix { "0123456789:x×. ".contains($0) }.split { ":x×".contains($0) }
        .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    return parts.count == 2 && parts[0] > 0 && parts[1] > 0 ? (parts[0], parts[1]) : nil
}

let sizeChoices = ["1 MB", "5 MB", "8 MB (Discord)", "10 MB", "25 MB (Gmail)"]
let cropChoices = ["16:9", "4:3", "3:2", "1:1", "9:16", "3:4 (iPad)"]

// MARK: - Optimisation (Clop-style, always to a new file next to the original)

/// Keeps the format where it has a good optimiser (PNG, JPEG, GIF); everything else becomes JPEG,
/// as Clop does for HEIC/TIFF/BMP.
func optimizeImage(_ src: URL, aggressive: Bool) -> URL? {
    let ext = src.pathExtension.lowercased()
    switch ext {
    case "png":
        guard let pq = brew("pngquant") else { break }
        let dst = out(src, "png", "optimized")
        return run(pq, ["--quality", aggressive ? "30-60" : "65-85", "--speed", "1", "--strip", "--output", dst.path, src.path]) ? dst : nil
    case "gif":
        guard let gs = brew("gifsicle") else { break }
        let dst = out(src, "gif", "optimized")
        return run(gs, ["-O3", "--lossy=\(aggressive ? 100 : 30)", "-o", dst.path, src.path]) ? dst : nil
    default:
        break
    }
    // JPEG (and the fallback for everything else)
    let t = tmp("jpg")
    guard ["jpg", "jpeg"].contains(ext) ? (try? FileManager.default.copyItem(at: src, to: t)) != nil
            : sips(["-s", "format", "jpeg", "-s", "formatOptions", "90", src.path, "--out", t.path]) else { return nil }
    if let jo = brew("jpegoptim") {
        _ = run(jo, ["--strip-all", "--all-progressive", "-m\(aggressive ? 60 : 82)", t.path])
    } else {
        _ = sips(["-s", "formatOptions", aggressive ? "60" : "80", t.path])
    }
    return place(t, as: out(src, "jpg", "optimized"))
}

func optimizeVideo(_ src: URL, aggressive: Bool) -> URL? {
    // Apple's media engine, like Clop: fast and light on the battery.
    let dst = out(src, "mp4", "optimized")
    return ff(["-i", src.path, "-c:v", "h264_videotoolbox", "-q:v", aggressive ? "35" : "55", "-pix_fmt", "yuv420p",
               "-c:a", "aac", "-b:a", aggressive ? "64k" : "128k", "-movflags", "+faststart", dst.path]) ? dst : nil
}

/// WAV → MP3, AIFF/FLAC → AAC (Clop's defaults); anything else is re-encoded smaller in place of format.
func optimizeAudio(_ src: URL, aggressive: Bool) -> URL? {
    let ext = src.pathExtension.lowercased()
    let toAAC = ["aif", "aiff", "flac", "m4a", "alac"].contains(ext)
    let dst = out(src, toAAC ? "m4a" : "mp3", "optimized")
    let codec = toAAC ? ["-c:a", "aac_at", "-b:a", aggressive ? "96k" : "160k"] : ["-c:a", "libmp3lame", "-b:a", aggressive ? "96k" : "160k"]
    return ff(["-i", src.path, "-map", "0:a", "-map", "0:v?", "-c:v", "mjpeg", "-vf", "scale='min(600,iw)':-2"] + codec + [dst.path]) ? dst
        : ff(["-i", src.path, "-vn"] + codec + [dst.path]) ? dst : nil  // no (or odd) cover art
}

func gsPDF(_ src: URL, _ dst: URL, preset: String, dpi: Int? = nil) -> Bool {
    guard let gs = brew("gs") else { return false }
    var args = ["-sDEVICE=pdfwrite", "-dCompatibilityLevel=1.5", "-dPDFSETTINGS=/\(preset)", "-dNOPAUSE", "-dBATCH", "-dQUIET"]
    if let dpi {
        args += ["-dDownsampleColorImages=true", "-dColorImageResolution=\(dpi)", "-dDownsampleGrayImages=true",
                 "-dGrayImageResolution=\(dpi)", "-dDownsampleMonoImages=true", "-dMonoImageResolution=\(dpi * 2)"]
    }
    return run(gs, args + ["-sOutputFile=\(dst.path)", src.path])
}

func optimizePDF(_ src: URL, aggressive: Bool) -> URL? {
    let dst = out(src, "pdf", "optimized")
    if gsPDF(src, dst, preset: aggressive ? "screen" : "ebook") { return dst }
    return PDFDocument(url: src).map { pdfSave($0, dst, compress: true) } == true ? dst : nil
}

/// Like Clop, a result that isn't smaller is thrown away and the original is kept as the answer.
func optimize(_ src: URL, aggressive: Bool = false) -> URL? {
    let result: URL?
    switch kind(of: src) {
    case .image: result = optimizeImage(src, aggressive: aggressive)
    case .video: result = optimizeVideo(src, aggressive: aggressive)
    case .audio: result = optimizeAudio(src, aggressive: aggressive)
    case .pdf:   result = optimizePDF(src, aggressive: aggressive)
    default:     result = nil
    }
    guard let result, size(result) >= size(src) else { return result }
    try? FileManager.default.removeItem(at: result)
    return src
}

// MARK: - Fit under a size

/// Tries ever-stronger settings until the result fits, starting from the original each time.
/// Downscaling is used only when compression alone isn't enough.
func fitUnder(_ src: URL, _ limit: Int) -> URL? {
    if size(src) <= limit { return src }
    let label = "under \(ByteCountFormatter().string(fromByteCount: Int64(limit)))"
    func first(_ attempts: [(URL) -> Bool], ext: String) -> URL? {
        for attempt in attempts {
            let t = tmp(ext)
            if attempt(t) && size(t) > 0 && size(t) <= limit { return place(t, as: out(src, ext, label)) }
            try? FileManager.default.removeItem(at: t)
        }
        return nil
    }
    let scales = [1.0, 0.75, 0.5, 0.35, 0.25, 0.15, 0.1]
    switch kind(of: src) {
    case .image where src.pathExtension.lowercased() == "png" && brew("pngquant") != nil:
        guard let (w, _) = pixels(src) else { return nil }
        return first(scales.flatMap { s in [85, 60, 35].map { q in { (t: URL) -> Bool in
            let input = s == 1 ? src : tmp("png")
            guard s == 1 || sips(["--resampleWidth", "\(max(1, Int(Double(w) * s)))", src.path, "--out", input.path]) else { return false }
            return run(brew("pngquant")!, ["--quality", "0-\(q)", "--speed", "1", "--strip", "--force", "--output", t.path, input.path])
        } } }, ext: "png")
    case .image where src.pathExtension.lowercased() == "gif" && brew("gifsicle") != nil:
        return first(scales.flatMap { s in [40, 100, 200].map { l in { (t: URL) -> Bool in
            run(brew("gifsicle")!, ["-O3", "--lossy=\(l)", "--scale", "\(s)", "-o", t.path, src.path])
        } } }, ext: "gif")
    case .image:
        guard let (w, _) = pixels(src) else { return nil }
        return first(scales.flatMap { s in [85, 70, 55, 40].map { q in { (t: URL) -> Bool in
            sips(["-s", "format", "jpeg", "-s", "formatOptions", "\(q)", "--resampleWidth", "\(max(1, Int(Double(w) * s)))", src.path, "--out", t.path])
        } } }, ext: "jpg")
    case .video:
        guard let m = probe(src), m.duration > 0 else { return nil }
        let audio = m.audio ? 64_000.0 : 0
        let target = Double(limit) * 8 * 0.92 / m.duration - audio
        guard target > 30_000 else { return nil }
        return first([1.0, 0.85, 0.7, 0.55].map { cut in { (t: URL) -> Bool in
            let bps = Int(target * cut)
            // Low bitrates look better at lower resolutions.
            let height = bps < 250_000 ? 480 : bps < 700_000 ? 720 : bps < 2_000_000 ? 1080 : m.h
            return ff(["-i", src.path, "-c:v", "libx264", "-preset", "medium", "-b:v", "\(bps)", "-maxrate", "\(bps * 12 / 10)",
                       "-bufsize", "\(bps * 2)", "-vf", "scale=-2:'min(\(height),ih)'", "-pix_fmt", "yuv420p"]
                      + (m.audio ? ["-c:a", "aac", "-b:a", "64k"] : ["-an"]) + ["-movflags", "+faststart", t.path])
        } }, ext: "mp4")
    case .audio:
        guard let m = probe(src), m.duration > 0 else { return nil }
        let kbps = min(320, Int(Double(limit) * 8 * 0.95 / m.duration / 1000))
        guard kbps >= 24 else { return nil }
        return first([1.0, 0.8, 0.6].map { cut in { (t: URL) -> Bool in
            ff(["-i", src.path, "-vn", "-c:a", "libmp3lame", "-b:a", "\(max(24, Int(Double(kbps) * cut)))k", t.path])
        } }, ext: "mp3")
    case .pdf:
        return first([("printer", nil), ("ebook", nil), ("screen", nil), ("screen", 50), ("screen", 30)].map { p in { (t: URL) -> Bool in
            gsPDF(src, t, preset: p.0, dpi: p.1)
        } }, ext: "pdf")
    default:
        return nil
    }
}

// MARK: - Downscale, crop, speed

func downscale(_ src: URL, _ choice: String) -> URL? {
    let c = choice.lowercased()
    if kind(of: src) == .video {
        let filter: String
        if c.hasSuffix("%"), let p = Double(c.dropLast()) { filter = "scale=trunc(iw*\(p / 100)/2)*2:-2" }
        else if let h = Int(c.prefix { $0.isNumber }) { filter = "scale=-2:'min(\(h),ih)'" }  // "720p" or "720"
        else { return nil }
        let dst = out(src, src.pathExtension, "downscaled")
        return ff(["-i", src.path, "-vf", filter, "-c:a", "copy", dst.path]) ? dst : nil
    }
    guard let (w, _) = pixels(src) else { return nil }
    let width: Int
    if c.hasSuffix("%"), let p = Double(c.dropLast()) { width = Int(Double(w) * p / 100) }
    else if let px = Int(c.prefix { $0.isNumber }) { width = px }
    else { return nil }
    let dst = out(src, src.pathExtension, "downscaled")
    return sips(["--resampleWidth", "\(max(1, min(width, w)))", src.path, "--out", dst.path]) ? dst : nil
}

/// The largest region of the given shape, centred on what Vision finds most eye-catching (else the middle).
func cropRect(width w: Int, height h: Int, aspect: (Double, Double), focus: CGPoint) -> CGRect {
    let a = aspect.0 / aspect.1
    let cw = min(Double(w), Double(h) * a), ch = cw / a
    let x = min(max(0, Double(w) * focus.x - cw / 2), Double(w) - cw)
    let y = min(max(0, Double(h) * focus.y - ch / 2), Double(h) - ch)
    return CGRect(x: x, y: y, width: cw, height: ch).integral
}

func salientCentre(_ url: URL) -> CGPoint {
    let req = VNGenerateAttentionBasedSaliencyImageRequest()
    guard (try? VNImageRequestHandler(url: url).perform([req])) != nil,
          let box = (req.results?.first as? VNSaliencyImageObservation)?.salientObjects?.first?.boundingBox
    else { return CGPoint(x: 0.5, y: 0.5) }
    return CGPoint(x: box.midX, y: 1 - box.midY)  // Vision is bottom-left origin; we crop from the top-left
}

func crop(_ src: URL, _ choice: String) -> URL? {
    guard let aspect = ratio(choice) else { return nil }
    let exact = choice.contains("x") || choice.contains("×")  // "1920x1080" also resizes to exactly that
    switch kind(of: src) {
    case .image:
        guard let (w, h) = pixels(src) else { return nil }
        let r = cropRect(width: w, height: h, aspect: aspect, focus: salientCentre(src))
        let dst = out(src, src.pathExtension, "cropped")
        guard sips(["-c", "\(Int(r.height))", "\(Int(r.width))", "--cropOffset", "\(Int(r.minY))", "\(Int(r.minX))", src.path, "--out", dst.path])
        else { return nil }
        if exact { _ = sips(["-z", "\(Int(aspect.1))", "\(Int(aspect.0))", dst.path]) }
        return dst
    case .video:
        guard let m = probe(src), m.w > 0 else { return nil }
        let r = cropRect(width: m.w, height: m.h, aspect: aspect, focus: CGPoint(x: 0.5, y: 0.5))
        var vf = "crop=\(Int(r.width) / 2 * 2):\(Int(r.height) / 2 * 2):\(Int(r.minX)):\(Int(r.minY))"
        if exact { vf += ",scale=\(Int(aspect.0) / 2 * 2):\(Int(aspect.1) / 2 * 2)" }
        let dst = out(src, src.pathExtension, "cropped")
        return ff(["-i", src.path, "-vf", vf, "-c:a", "copy", dst.path]) ? dst : nil
    case .pdf:
        // Trims margins to a screen shape, e.g. 3:4 to fill an iPad.
        guard let doc = PDFDocument(url: src) else { return nil }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let b = page.bounds(for: .mediaBox)
            let r = cropRect(width: Int(b.width), height: Int(b.height), aspect: aspect, focus: CGPoint(x: 0.5, y: 0.5))
            page.setBounds(r.offsetBy(dx: b.minX, dy: b.minY), for: .cropBox)
        }
        let dst = out(src, "pdf", "cropped")
        return pdfSave(doc, dst) ? dst : nil
    default:
        return nil
    }
}

func speed(_ src: URL, _ choice: String) -> URL? {
    guard let f = Double(choice.filter { "0123456789.".contains($0) }), f > 0 else { return nil }
    var tempo: [String] = [], left = f  // atempo only takes 0.5…2 per step
    while left > 2 { tempo.append("atempo=2"); left /= 2 }
    while left < 0.5 { tempo.append("atempo=0.5"); left /= 0.5 }
    tempo.append("atempo=\(left)")
    let dst = out(src, src.pathExtension, "\(choice.replacingOccurrences(of: "×", with: "x"))")
    let video = ["-i", src.path, "-filter:v", "setpts=PTS/\(f)"]
    return ff(video + ["-filter:a", tempo.joined(separator: ","), dst.path]) || ff(video + ["-an", dst.path]) ? dst : nil
}

/// Re-saves without EXIF/GPS/camera info. Lossless for JPEG (jpegoptim) and PNG/TIFF.
func stripInfo(_ src: URL) -> URL? {
    let ext = src.pathExtension.lowercased(), dst = out(src, src.pathExtension, "clean")
    if ["jpg", "jpeg"].contains(ext), let jo = brew("jpegoptim") {
        guard (try? FileManager.default.copyItem(at: src, to: dst)) != nil else { return nil }
        return run(jo, ["--strip-all", dst.path]) ? dst : nil
    }
    guard let source = CGImageSourceCreateWithURL(src as CFURL, nil), let type = CGImageSourceGetType(source),
          let dest = CGImageDestinationCreateWithURL(dst as CFURL, type, CGImageSourceGetCount(source), nil) else { return nil }
    for i in 0..<CGImageSourceGetCount(source) {
        guard let img = CGImageSourceCreateImageAtIndex(source, i, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, nil)
    }
    return CGImageDestinationFinalize(dest) ? dst : nil
}

// MARK: - Clipboard (manual: menu item or ⌃⇧C)

func optimizeClipboard() {
    let pb = NSPasteboard.general
    let files = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    let imageData = pb.data(forType: .png) ?? pb.data(forType: .tiff).flatMap { NSBitmapImageRep(data: $0)?.representation(using: .png, properties: [:]) }
    DispatchQueue.global(qos: .userInitiated).async {
        if !files.isEmpty {
            let results = files.compactMap { f in optimize(f).map { (f, $0) } }
            guard !results.isEmpty else { DispatchQueue.main.async { NSSound.beep() }; return }
            results.forEach { _ = report($0.0, $0.1) }
            DispatchQueue.main.async { pb.clearContents(); pb.writeObjects(results.map(\.1) as [NSURL]) }
        } else if let imageData {
            let src = tmp("png")
            guard (try? imageData.write(to: src)) != nil, let dst = optimizeImage(src, aggressive: false),
                  let data = try? Data(contentsOf: dst) else { DispatchQueue.main.async { NSSound.beep() }; return }
            _ = report(src, dst)
            DispatchQueue.main.async { pb.clearContents(); pb.setData(data, forType: .png) }
        } else {
            DispatchQueue.main.async { NSSound.beep() }
        }
    }
}

func ocr(_ src: URL) -> String? {
    let req = VNRecognizeTextRequest()
    guard (try? VNImageRequestHandler(url: src).perform([req])) != nil else { return nil }
    return req.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
}

func removeBackground(_ src: URL) -> Bool {
    let handler = VNImageRequestHandler(url: src), req = VNGenerateForegroundInstanceMaskRequest()
    guard (try? handler.perform([req])) != nil, let obs = req.results?.first,
          let buf = try? obs.generateMaskedImage(ofInstances: obs.allInstances, from: handler, croppedToInstancesExtent: false)
    else { return false }
    return (try? CIContext().writePNGRepresentation(of: CIImage(cvPixelBuffer: buf), to: out(src, "png", "cutout"),
                                                    format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)) != nil
}

/// Every page at 300 DPI. One page → a file, several → a folder.
func renderPages(_ src: URL, _ ext: String) -> Bool {
    guard let doc = PDFDocument(url: src), doc.pageCount > 0 else { return false }
    let type: NSBitmapImageRep.FileType = ext == "png" ? .png : .jpeg
    var dir: URL?
    if doc.pageCount > 1 {
        dir = out(src, "")
        try? FileManager.default.createDirectory(at: dir!, withIntermediateDirectories: true)
    }
    return (0..<doc.pageCount).allSatisfy { i in
        guard let page = doc.page(at: i) else { return false }
        let size = page.bounds(for: .mediaBox).size, scale = 300.0 / 72
        let img = page.thumbnail(of: NSSize(width: size.width * scale, height: size.height * scale), for: .mediaBox)
        guard let data = img.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: type, properties: [:])
        else { return false }
        let dest = dir.map { $0.appendingPathComponent("\(i + 1).\(ext)") } ?? out(src, ext)
        return (try? data.write(to: dest)) != nil
    }
}

func pdfText(_ src: URL, as type: NSAttributedString.DocumentType, ext: String) -> Bool {
    guard let doc = PDFDocument(url: src) else { return false }
    let text = NSMutableAttributedString()
    for i in 0..<doc.pageCount { if let s = doc.page(at: i)?.attributedString { text.append(s); text.append(NSAttributedString(string: "\n")) } }
    guard let data = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: type])
    else { return false }
    return (try? data.write(to: out(src, ext))) != nil
}

func pdfSave(_ doc: PDFDocument, _ url: URL, compress: Bool = false) -> Bool {
    doc.write(to: url, withOptions: compress ? [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true] : nil)
}

// MARK: - Conversions (Shift)

func formats(for kind: Kind) -> [String] {
    switch kind {
    case .image:    return ["JPG", "PNG", "WEBP", "AVIF", "JXL", "HEIC", "TIFF", "GIF", "PDF", "TXT", "ZIP"]
    case .audio:    return ["MP3", "M4A", "WAV", "FLAC", "OPUS", "AIFF", "ZIP"]
    case .video:    return ["MP4", "HEVC", "AV1", "WEBM", "MOV", "MKV", "GIF", "MP3", "M4A", "ZIP"]
    case .pdf:      return ["PNG", "JPG", "TXT", "DOCX", "RTF", "HTML", "ZIP"]
    case .doc:      return ["DOCX", "DOC", "RTF", "TXT", "HTML", "ODT", "ZIP"]
    case .subtitle: return ["SRT", "VTT", "ASS", "ZIP"]
    case .archive:  return ["Extract"]
    case .other:    return ["ZIP"]
    }
}

/// MKV/MP4/MOV into each other: repackage the streams as-is when the target can hold them (seconds, lossless),
/// else re-encode on the media engine. Built in a temp file, so a half-written one never sits next to the source.
func rewrap(_ src: URL, _ ext: String) -> Bool {
    guard let p = brew("ffprobe") else { return false }
    func codec(_ stream: String) -> String {
        let d = output(p, ["-v", "error", "-select_streams", stream, "-show_entries", "stream=codec_name", "-of", "csv=p=0", src.path])
        return String(decoding: d ?? Data(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let mkv = ext == "mkv", v = codec("v:0"), a = codec("a:0")
    let base = ["-i", src.path, "-map", "0:v:0", "-map", "0:a?"]
    let audio = mkv || ["", "aac", "ac3", "eac3", "mp3", "alac"].contains(a) ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
    let copy = base + ["-c:v", "copy"] + audio + (!mkv && v == "hevc" ? ["-tag:v", "hvc1"] : [])  // hvc1: QuickTime opens HEVC
    let tail = mkv ? [] : ["-movflags", "+faststart"]
    let attempts = [
        copy + ["-map", "0:s?", "-c:s", mkv ? "copy" : "mov_text"],
        copy,  // picture subtitles (PGS/VobSub) don't fit MP4/MOV
        base + ["-c:v", "h264_videotoolbox", "-q:v", "65", "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "192k"],
    ]
    for args in attempts {
        let t = tmp(ext)
        if ff(args + tail + [t.path]), let dst = place(t, as: out(src, ext)) { Toast.show("\(dst.lastPathComponent)\nConverted"); return true }
        try? FileManager.default.removeItem(at: t)
    }
    return false
}

func convertFile(_ src: URL, to fmt: String) -> Bool {
    let ext = fmt == "JPG" ? "jpg" : fmt.lowercased()
    if fmt == "ZIP" { return run("/usr/bin/ditto", ["-c", "-k", "--keepParent", src.path, out(src, "zip").path]) }
    switch kind(of: src) {
    case .image where fmt == "TXT":
        guard let text = ocr(src) else { return false }
        return write(text, to: out(src, "txt"))
    case .image where fmt == "WEBP" || fmt == "JXL":
        // sips can't write these; cwebp/cjxl read PNG/JPEG (cjxl turns a JPEG into JXL losslessly, reversibly).
        guard let tool = brew(fmt == "WEBP" ? "cwebp" : "cjxl") else { return false }
        let readable = ["png", "jpg", "jpeg"].contains(src.pathExtension.lowercased())
        let input = readable ? src : tmp("png")
        guard readable || sips(["-s", "format", "png", src.path, "--out", input.path]) else { return false }
        return run(tool, fmt == "WEBP" ? ["-q", "85", "-metadata", "none", input.path, "-o", out(src, "webp").path]
                                       : [input.path, out(src, "jxl").path])
    case .image:
        return sips(["-s", "format", fmt == "JPG" ? "jpeg" : ext, src.path, "--out", out(src, ext).path])
    case .video where ["MP4", "MOV", "MKV"].contains(fmt):
        return rewrap(src, ext)
    case .video where fmt == "HEVC":
        return ff(["-i", src.path, "-c:v", "hevc_videotoolbox", "-q:v", "55", "-tag:v", "hvc1", "-c:a", "aac", "-b:a", "128k",
                   out(src, "mp4", "hevc").path])
    case .video where fmt == "AV1":
        return ff(["-i", src.path, "-c:v", "libsvtav1", "-crf", "35", "-preset", "8", "-c:a", "libopus", "-b:a", "96k",
                   out(src, "webm", "av1").path])
    case .video where fmt == "GIF":
        // Two-pass palette: far cleaner colours than ffmpeg's default GIF palette.
        return ff(["-i", src.path, "-vf", "fps=15,scale='min(640,iw)':-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a",
                   out(src, "gif").path])
    case .pdf where fmt == "TXT":
        guard let text = PDFDocument(url: src)?.string else { return false }
        return write(text, to: out(src, "txt"))
    case .pdf where fmt == "PNG" || fmt == "JPG":
        return renderPages(src, ext)
    case .pdf:
        let types: [String: NSAttributedString.DocumentType] = ["DOCX": .officeOpenXML, "RTF": .rtf, "HTML": .html]
        return types[fmt].map { pdfText(src, as: $0, ext: ext) } ?? false
    case .doc:
        return run("/usr/bin/textutil", ["-convert", ext, src.path, "-output", out(src, ext).path])
    case .audio, .video, .subtitle:
        var args = ["-i", src.path]
        if fmt == "MP3" || fmt == "M4A" { args += ["-vn"] }
        return ff(args + [out(src, ext).path])
    case .archive:
        let dir = out(src, "")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return run("/usr/bin/tar", ["-xf", src.path, "-C", dir.path])  // bsdtar reads zip, tar.*, rar, 7z
    case .other:
        return false
    }
}

// MARK: - Tools (Command)

struct Op {
    let title: String
    var main = false  // UI-touching ops run on the main thread
    let run: ([URL]) -> Bool
}

func each(_ title: String, _ f: @escaping (URL) -> Bool) -> Op { Op(title: title) { all($0, f) } }

/// concat re-encodes and needs matching streams (same size, all with audio); mismatches fail with a beep.
func ffMerge(_ urls: [URL], video: Bool) -> Bool {
    let n = urls.count
    let streams = (0..<n).map { video ? "[\($0):v][\($0):a]" : "[\($0):a]" }.joined()
    return ff(urls.flatMap { ["-i", $0.path] } +
              ["-filter_complex", "\(streams)concat=n=\(n):v=\(video ? 1 : 0):a=1", out(urls[0], urls[0].pathExtension, "merged").path])
}

/// Optimise / Max / Fit Under, shared by every optimisable kind. Results report their savings.
func optimizeOps(_ kind: Kind) -> [Op] {
    var ops = [
        each("Optimize") { report($0, optimize($0)) },
        each("Max Optimize") { report($0, optimize($0, aggressive: true)) },  // Clop's ⌘-drop "aggressive"
        Op(title: "Fit Under") { urls in
            guard let c = choose(sizeChoices, custom: "Fit under how many MB?"), let limit = bytes(c) else { return true }
            return all(urls) { report($0, fitUnder($0, limit)) }
        },
    ]
    if kind == .audio { ops.remove(at: 1) }
    return ops
}

func choiceOp(_ title: String, _ options: [String], custom: String?, _ f: @escaping (URL, String) -> URL?) -> Op {
    Op(title: title) { urls in
        guard let c = choose(options, custom: custom) else { return true }  // menu dismissed: not an error
        return all(urls) { report($0, f($0, c)) }
    }
}

func tools(for kind: Kind, count: Int) -> [Op] {
    var ops: [Op]
    switch kind {
    case .image:
        ops = optimizeOps(kind) + [
            choiceOp("Downscale", ["75%", "50%", "25%", "10%", "1920 px wide", "1280 px wide"], custom: "Width in pixels, or a percentage like 40%", downscale),
            choiceOp("Crop", cropChoices + ["1920×1080"], custom: "Aspect ratio like 5:4, or a size like 1200x630", crop),
            each("Strip Info") { report($0, stripInfo($0)) },
            each("Rotate") { sips(["-r", "90", $0.path, "--out", out($0, $0.pathExtension, "rotated").path]) },
            each("Flip") { sips(["-f", "horizontal", $0.path, "--out", out($0, $0.pathExtension, "flipped").path]) },
            each("Cutout", removeBackground),
            each("Copy Text") { src in
                guard let text = ocr(src) else { return false }
                DispatchQueue.main.async { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
                return true
            },
        ]
        if count > 1 {
            ops.append(Op(title: "Make PDF") { urls in
                let doc = PDFDocument()
                for u in urls { if let img = NSImage(contentsOf: u), let page = PDFPage(image: img) { doc.insert(page, at: doc.pageCount) } }
                return doc.pageCount > 0 && pdfSave(doc, out(urls[0], "pdf", "combined"))
            })
        }
    case .video:
        ops = optimizeOps(kind) + [
            choiceOp("Downscale", ["1080p", "720p", "480p", "75%", "50%", "25%"], custom: "Height like 540, or a percentage like 40%", downscale),
            choiceOp("Crop", cropChoices + ["1920×1080"], custom: "Aspect ratio like 5:4, or a size like 1280x720", crop),
            choiceOp("Speed", ["0.5×", "1.5×", "2×", "4×"], custom: "Speed factor, e.g. 3", speed),
            each("Mute") { ff(["-i", $0.path, "-c:v", "copy", "-an", out($0, $0.pathExtension, "muted").path]) },
            each("Rotate") { ff(["-i", $0.path, "-vf", "transpose=1", "-c:a", "copy", out($0, $0.pathExtension, "rotated").path]) },
            each("Frame") { ff(["-i", $0.path, "-frames:v", "1", out($0, "png", "frame").path]) },
        ]
        if count > 1 { ops.append(Op(title: "Merge") { ffMerge($0, video: true) }) }
    case .audio:
        ops = optimizeOps(kind) + [
            choiceOp("Normalize", ["−14 LUFS (Streaming)", "−16 LUFS (Apple Music)"], custom: nil) { src, c in
                let lufs = c.contains("16") ? "-16" : "-14", dst = out(src, src.pathExtension, "normalized")
                return ff(["-i", src.path, "-af", "loudnorm=I=\(lufs):TP=-1.5:LRA=11", dst.path]) ? dst : nil
            },
        ]
        if count > 1 { ops.append(Op(title: "Merge") { ffMerge($0, video: false) }) }
    case .pdf:
        ops = optimizeOps(kind) + [
            choiceOp("Crop", ["3:4 (iPad)", "2:3 (iPad mini)", "9:19.5 (iPhone)", "3:4.3 (Kindle)"], custom: "Aspect ratio like 3:4", crop),
            each("Rotate") { src in
                guard let doc = PDFDocument(url: src) else { return false }
                for i in 0..<doc.pageCount { doc.page(at: i)?.rotation += 90 }
                return pdfSave(doc, out(src, "pdf", "rotated"))
            },
            each("Split") { src in
                guard let doc = PDFDocument(url: src) else { return false }
                return (0..<doc.pageCount).allSatisfy { i in
                    let one = PDFDocument()
                    guard let page = doc.page(at: i)?.copy() as? PDFPage else { return false }
                    one.insert(page, at: 0)
                    return pdfSave(one, out(src, "pdf", "p\(i + 1)"))
                }
            },
        ]
        if count > 1 {
            ops.append(Op(title: "Merge") { urls in
                let doc = PDFDocument()
                for u in urls { if let d = PDFDocument(url: u) { for i in 0..<d.pageCount { if let p = d.page(at: i)?.copy() as? PDFPage { doc.insert(p, at: doc.pageCount) } } } }
                return pdfSave(doc, out(urls[0], "pdf", "merged"))
            })
        }
    default:
        ops = []
    }
    return ops
}

// MARK: - Actions (Control)

let actions: [Op] = [
    Op(title: "AirDrop", main: true) { urls in
        guard let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: urls) else { return false }
        s.perform(withItems: urls); return true
    },
    Op(title: "Float", main: true) { Shelf.shared.show($0); return true },
    Op(title: "Copy", main: true) { urls in
        NSPasteboard.general.clearContents(); return NSPasteboard.general.writeObjects(urls as [NSURL])
    },
    Op(title: "Move", main: true) { urls in
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Move Here"
        NSApp.activate()
        guard p.runModal() == .OK, let dir = p.url else { return true }
        return all(urls) { (try? FileManager.default.moveItem(at: $0, to: dir.appendingPathComponent($0.lastPathComponent))) != nil }
    },
    Op(title: "Copy Path", main: true) { urls in
        NSPasteboard.general.clearContents(); return NSPasteboard.general.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    },
    Op(title: "Terminal", main: true) { urls in
        let dir = isDir(urls[0]) ? urls[0] : urls[0].deletingLastPathComponent()
        return run("/usr/bin/open", ["-a", "Terminal", dir.path])
    },
]

enum Mode { case convert, tools, actions }

func ops(_ mode: Mode, for urls: [URL]) -> [Op] {
    guard let first = urls.first else { return [] }
    switch mode {
    case .convert: return formats(for: kind(of: first)).map { f in each(f) { convertFile($0, to: f) } }
    case .tools:   return tools(for: kind(of: first), count: urls.count)
    case .actions: return actions
    }
}

// MARK: - Float shelf

final class Shelf: NSView, NSDraggingSource {
    static let shared = Shelf(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 120, height: 120),
                        styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: false)
    var urls: [URL] = [] { didSet { needsDisplay = true } }

    func show(_ urls: [URL]) {
        self.urls = urls
        if panel.contentView !== self {
            panel.contentView = self
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            let m = NSEvent.mouseLocation
            panel.setFrameTopLeftPoint(NSPoint(x: m.x + 40, y: m.y + 60))
        }
        panel.title = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
        panel.orderFrontRegardless()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSWorkspace.shared.icon(forFiles: urls.map(\.path))?.draw(in: bounds.insetBy(dx: 20, dy: 20))
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDragged(with e: NSEvent) {
        let items = urls.map { u in
            let item = NSDraggingItem(pasteboardWriter: u as NSURL)
            item.setDraggingFrame(bounds.insetBy(dx: 20, dy: 20), contents: NSWorkspace.shared.icon(forFile: u.path))
            return item
        }
        beginDraggingSession(with: items, event: e, source: self)
    }
    func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { [.copy, .move] }
    func draggingSession(_ s: NSDraggingSession, endedAt p: NSPoint, operation: NSDragOperation) {
        if operation != [] { panel.orderOut(nil) }
    }
}

// MARK: - Wheel

final class WheelView: NSView {
    var ops: [Op] = [] { didSet { selected = nil; needsDisplay = true } }
    var files: [URL] = []
    var selected: Int? { didSet { if selected != oldValue { needsDisplay = true } } }
    let inner: CGFloat = 46, outer: CGFloat = 200

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }

    var span: CGFloat { 360 / CGFloat(max(ops.count, 1)) }
    var mid: NSPoint { NSPoint(x: bounds.midX, y: bounds.midY) }

    /// Wedge 0 is centred at the top, going clockwise.
    func index(at p: NSPoint) -> Int? {
        let dx = p.x - mid.x, dy = p.y - mid.y
        guard hypot(dx, dy) > inner, !ops.isEmpty else { return nil }
        var a = 90 - atan2(dy, dx) * 180 / .pi + span / 2
        a = a.truncatingRemainder(dividingBy: 360); if a < 0 { a += 360 }
        return Int(a / span) % ops.count
    }

    override func draw(_ dirtyRect: NSRect) {
        for (i, op) in ops.enumerated() {
            // AppKit angles are counter-clockwise from +x; convert from our clockwise-from-top layout.
            let centre = 90 - CGFloat(i) * span
            if i == selected {
                let p = NSBezierPath()
                p.appendArc(withCenter: mid, radius: outer - 4, startAngle: centre - span / 2, endAngle: centre + span / 2)
                p.appendArc(withCenter: mid, radius: inner + 4, startAngle: centre + span / 2, endAngle: centre - span / 2, clockwise: true)
                p.close()
                NSColor.systemOrange.withAlphaComponent(0.75).setFill(); p.fill()
            }
            let r = (inner + outer) / 2, rad = centre * .pi / 180
            let s = NSAttributedString(string: op.title, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor])
            s.draw(at: NSPoint(x: mid.x + r * cos(rad) - s.size().width / 2, y: mid.y + r * sin(rad) - s.size().height / 2))
        }
        let cancel = NSAttributedString(string: "✕", attributes: [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.secondaryLabelColor])
        cancel.draw(at: NSPoint(x: mid.x - cancel.size().width / 2, y: mid.y - cancel.size().height / 2))
    }

    func track(_ s: NSDraggingInfo) -> NSDragOperation {
        selected = index(at: convert(s.draggingLocation, from: nil))
        return selected == nil ? [] : .copy
    }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { track(s) }
    override func draggingUpdated(_ s: NSDraggingInfo) -> NSDragOperation { track(s) }
    override func draggingExited(_ s: NSDraggingInfo?) { selected = nil }

    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let i = selected else { return false }
        let op = ops[i], files = files
        // Never block inside the drop callback; the source app is waiting on it.
        (op.main ? DispatchQueue.main : DispatchQueue.global(qos: .userInitiated)).async {
            if !op.run(files) { DispatchQueue.main.async { NSSound.beep() } }
        }
        return true
    }
}

// MARK: - App

final class App: NSObject, NSApplicationDelegate {
    let wheel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 420),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let view = WheelView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
    let dragPB = NSPasteboard(name: .drag)
    var baseline = 0, hiding = false, lastFlags: NSEvent.ModifierFlags = []
    var status: NSStatusItem!

    func applicationDidFinishLaunching(_ n: Notification) {
        wheel.level = .popUpMenu
        wheel.backgroundColor = .clear
        wheel.isOpaque = false
        wheel.hasShadow = false  // the glass draws its own edge
        let glass = NSGlassEffectView(frame: NSRect(x: 10, y: 10, width: 400, height: 400))
        glass.style = .clear
        glass.cornerRadius = 200
        glass.contentView = view
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 420))
        container.addSubview(glass)
        wheel.contentView = container

        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        status.button?.title = "◐"
        let menu = NSMenu()
        for hint in ["Drag a file, then hold:", "⇧  Convert", "⌘  Tools", "⌃  Actions"] { menu.addItem(withTitle: hint, action: nil, keyEquivalent: "") }
        menu.addItem(.separator())
        let clip = menu.addItem(withTitle: "Optimize Clipboard", action: #selector(clipboard), keyEquivalent: "c")
        clip.keyEquivalentModifierMask = [.control, .shift]
        clip.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
        status.menu = menu
        registerHotKey()
        NSApp.servicesProvider = self  // Finder: right-click → Services/Quick Actions → Optimize with Pith
        NSUpdateDynamicServices()

        baseline = dragPB.changeCount
        // 30 Hz poll of the drag pasteboard + mouse state; no Accessibility permission needed.
        Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { [unowned self] _ in tick() }
    }

    @objc func clipboard() { optimizeClipboard() }

    /// ⌃⇧C optimises whatever is on the clipboard, like Clop's on-demand hotkey. Carbon hot keys need no permissions.
    func registerHotKey() {
        var ref: EventHotKeyRef?
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in optimizeClipboard(); return noErr }, 1, &spec, nil, nil)
        RegisterEventHotKey(UInt32(kVK_ANSI_C), UInt32(controlKey | shiftKey), EventHotKeyID(signature: 0x50495448, id: 1),
                            GetApplicationEventTarget(), 0, &ref)
    }

    @objc func optimizeFiles(_ pb: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        DispatchQueue.global(qos: .userInitiated).async {
            if !all(urls, { report($0, optimize($0)) }) { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    func tick() {
        let flags = NSEvent.modifierFlags.intersection([.shift, .command, .control]), tapped = flags.subtracting(lastFlags)
        lastFlags = flags
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            baseline = dragPB.changeCount
            if wheel.isVisible && !hiding {
                hiding = true  // let the drop land before the panel disappears
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [self] in
                    wheel.orderOut(nil); view.selected = nil; hiding = false
                }
            }
            return
        }
        if flags.isEmpty, wheel.isVisible, !hiding {  // hold to show: letting go of the key hides the wheel mid-drag
            wheel.orderOut(nil); view.selected = nil; return
        }
        let mode: Mode? = tapped.contains(.shift) ? .convert : tapped.contains(.command) ? .tools : tapped.contains(.control) ? .actions : nil
        guard let mode, dragPB.changeCount != baseline else { return }
        let urls = wheel.isVisible ? view.files
            : dragPB.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        let choices = ops(mode, for: urls)
        guard !choices.isEmpty else { return }
        view.files = urls
        view.ops = choices
        if !wheel.isVisible {
            let m = NSEvent.mouseLocation
            wheel.setFrameOrigin(NSPoint(x: m.x - 210, y: m.y - 210))
            wheel.orderFrontRegardless()
        }
    }
}

// CLI for scripting/testing: Pith --run <convert|tools> <TITLE> [--choice <menu choice>] <file>...
var argv = CommandLine.arguments
if let i = argv.firstIndex(of: "--choice"), i + 1 < argv.count { cliChoice = argv[i + 1]; argv.removeSubrange(i...i + 1) }
if argv.count >= 5, argv[1] == "--run" {
    let urls = argv[4...].map { URL(fileURLWithPath: $0) }
    let op = ops(argv[2] == "tools" ? .tools : .convert, for: urls).first { $0.title.lowercased().hasPrefix(argv[3].lowercased()) }
    exit(op?.run(urls) == true ? 0 : 1)
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
