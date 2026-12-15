import AppKit
import SwiftUI
import AVKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers

// Screen recording for the Spectacle port: Spectacle's three recording modes (Rectangular Region, Window,
// Full Screen), its options (mouse pointer, system audio, microphone) and its video page.
// The recording itself is made by ScreenCaptureKit.

enum RecordMode: String, CaseIterable {
    case region = "Rectangular Region", window = "Window", screen = "Full Screen"
}
enum RecordTarget {
    case screen(NSScreen)
    case window(CGWindowID)
    case region(NSRect, NSScreen)       // AppKit screen coordinates
}
struct RecordError: LocalizedError { let message: String; var errorDescription: String? { message } }

final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var video: AVAssetWriterInput?
    private var system: AVAssetWriterInput?
    private var mic: AVAssetWriterInput?
    private var sessionStarted = false
    private let queue = DispatchQueue(label: "kde.spectacle.recorder")
    var failure: String?
    var onStopped: ((String?) -> Void)?

    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    func start(_ target: RecordTarget, to url: URL, pointer: Bool, systemAudio: Bool, microphone: Bool, exclude: [CGWindowID]) async throws {
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { throw RecordError(message: "Allow Screen Recording for KDE Dock in System Settings › Privacy & Security, then try again.") }
        let skip = content.windows.filter { exclude.contains($0.windowID) }
        let config = SCStreamConfiguration()
        let filter: SCContentFilter
        var points = CGSize.zero
        var scale: CGFloat = 2
        switch target {
        case .screen(let screen), .region(_, let screen):
            guard let display = content.displays.first(where: { $0.displayID == Self.displayID(screen) }) else { throw RecordError(message: "That screen is not available.") }
            filter = SCContentFilter(display: display, excludingWindows: skip)
            scale = screen.backingScaleFactor
            points = screen.frame.size
            if case .region(let r, _) = target {
                let local = CGRect(x: r.minX - screen.frame.minX, y: screen.frame.maxY - r.maxY, width: r.width, height: r.height)
                config.sourceRect = local
                points = local.size
            }
        case .window(let id):
            guard let window = content.windows.first(where: { $0.windowID == id }) else { throw RecordError(message: "That window is not available.") }
            filter = SCContentFilter(desktopIndependentWindow: window)
            points = window.frame.size
            scale = NSScreen.main?.backingScaleFactor ?? 2
        }
        config.width = max(2, Int(points.width * scale) & ~1)        // video sizes must be even
        config.height = max(2, Int(points.height * scale) & ~1)
        config.showsCursor = pointer
        config.capturesAudio = systemAudio
        config.captureMicrophone = microphone
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 6
        // H.264 in an MP4, which plays in QuickTime and on Windows. About 1.5 bits per pixel per second
        // is plenty for screen content, and roughly half what the system encoder used.
        let pixels = Double(config.width * config.height)
        let bitrate = Int(min(6_000_000, max(400_000, pixels * 30 * 0.05)))
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: config.width, AVVideoHeightKey: config.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 60,
                AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        writer.add(video)
        func audioInput() -> AVAssetWriterInput {
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVNumberOfChannelsKey: 2, AVSampleRateKey: 48000, AVEncoderBitRateKey: 96000,
            ])
            input.expectsMediaDataInRealTime = true
            writer.add(input)
            return input
        }
        if systemAudio { system = audioInput() }
        if microphone { mic = audioInput() }
        guard writer.startWriting() else { throw RecordError(message: writer.error?.localizedDescription ?? "The file could not be created.") }
        self.writer = writer
        self.video = video
        sessionStarted = false
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        try await stream.startCapture()
        self.stream = stream
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid, let writer = writer, writer.status == .writing else { return }
        switch type {
        case .screen:
            // Only finished frames; the others are placeholders for "nothing changed".
            guard let list = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = list.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
            if !sessionStarted {
                writer.startSession(atSourceTime: sb.presentationTimeStamp)
                sessionStarted = true
            }
            if video?.isReadyForMoreMediaData == true { video?.append(sb) }
        case .audio:
            if sessionStarted, system?.isReadyForMoreMediaData == true { system?.append(sb) }
        case .microphone:
            if sessionStarted, mic?.isReadyForMoreMediaData == true { mic?.append(sb) }
        @unknown default: break
        }
    }

    /// Ends the recording and waits until the file is complete and playable.
    func stop() async {
        guard let stream = stream else { return }
        self.stream = nil
        try? await stream.stopCapture()
        queue.sync {}                                   // let the last frames be written
        video?.markAsFinished(); system?.markAsFinished(); mic?.markAsFinished()
        guard let writer = writer else { return }
        self.writer = nil
        if sessionStarted && writer.status == .writing {
            await writer.finishWriting()
            if writer.status == .failed { failure = writer.error?.localizedDescription }
        } else {
            writer.cancelWriting()
            failure = "Nothing was recorded."
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        failure = error.localizedDescription
        DispatchQueue.main.async { self.onStopped?(error.localizedDescription) }
    }

    /// GIF is made from the finished video: ten pictures a second, at most 960 pixels wide.
    static func makeGIF(from video: URL, to gif: URL) async -> Bool {
        let asset = AVURLAsset(url: video)
        guard let duration = try? await asset.load(.duration), duration.seconds > 0 else { return false }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 960, height: 960)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let frames = max(1, Int(duration.seconds * 10))
        guard let dest = CGImageDestinationCreateWithURL(gif as CFURL, UTType.gif.identifier as CFString, frames, nil) else { return false }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        var added = 0
        for i in 0..<frames {
            let time = CMTime(seconds: Double(i) / 10, preferredTimescale: 600)
            if let image = try? await generator.image(at: time).image {
                CGImageDestinationAddImage(dest, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
                added += 1
            }
        }
        return added > 0 && CGImageDestinationFinalize(dest)
    }
}

// MARK: - Choosing what to record

final class PickerWindow: NSWindow { override var canBecomeKey: Bool { true } }

/// Dimmed screen where the area is dragged out or a window is clicked.
final class PickView: NSView {
    let windowMode: Bool
    let screen: NSScreen
    var done: ((RecordTarget?) -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?
    private var hoverRect: NSRect?
    private var hoverID: CGWindowID?

    init(windowMode: Bool, screen: NSScreen) {
        self.windowMode = windowMode
        self.screen = screen
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: windowMode ? .pointingHand : .crosshair) }

    private var selection: NSRect? {
        if windowMode { return hoverRect }
        guard let a = start, let b = current else { return nil }
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    override func draw(_ dirtyRect: NSRect) {
        let dim = NSColor.black.withAlphaComponent(0.45)
        guard let r = selection, r.width > 0 else {
            dim.setFill(); bounds.fill()
            let hint = windowMode ? "Click a window to record it. Press Esc to cancel." : "Drag over the area to record. Press Esc to cancel."
            drawLabel(hint, at: NSPoint(x: bounds.midX, y: bounds.midY))
            return
        }
        let path = NSBezierPath(rect: bounds)
        path.append(NSBezierPath(rect: r))
        path.windingRule = .evenOdd
        dim.setFill(); path.fill()
        kBlue.setStroke()
        let border = NSBezierPath(rect: r.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()
        drawLabel("\(Int(r.width) * Int(screen.backingScaleFactor)) × \(Int(r.height) * Int(screen.backingScaleFactor))", at: NSPoint(x: r.midX, y: max(r.minY - 18, 14)))
    }
    private func drawLabel(_ text: String, at point: NSPoint) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        let box = NSRect(x: point.x - size.width / 2 - 8, y: point.y - size.height / 2 - 4, width: size.width + 16, height: size.height + 8)
        kWindow.setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        s.draw(at: NSPoint(x: box.minX + 8, y: box.minY + 4))
    }

    /// The topmost normal window under the pointer that does not belong to this program.
    private func windowUnder(_ global: NSPoint) -> (CGWindowID, NSRect)? {
        let primary = NSScreen.screens.first?.frame.height ?? 0
        let cg = CGPoint(x: global.x, y: primary - global.y)
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for w in list {
            guard w[kCGWindowLayer as String] as? Int == 0, w[kCGWindowOwnerPID as String] as? pid_t != getpid(),
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { continue }
            let rect = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            if rect.contains(cg) { return (id, NSRect(x: rect.minX, y: primary - rect.maxY, width: rect.width, height: rect.height)) }
        }
        return nil
    }

    override func mouseMoved(with e: NSEvent) {
        guard windowMode else { return }
        let global = NSEvent.mouseLocation
        if let (id, rect) = windowUnder(global) {
            hoverID = id
            hoverRect = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY).intersection(bounds)
        } else { hoverID = nil; hoverRect = nil }
        needsDisplay = true
    }
    override func mouseDown(with e: NSEvent) {
        if windowMode { if let id = hoverID { done?(.window(id)) }; return }
        start = convert(e.locationInWindow, from: nil)
        current = start
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        guard !windowMode else { return }
        current = convert(e.locationInWindow, from: nil)
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        guard !windowMode, let r = selection else { return }
        if r.width < 8 || r.height < 8 { start = nil; current = nil; needsDisplay = true; return }
        done?(.region(r.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), screen))
    }
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { done?(nil) } else { super.keyDown(with: e) }
    }
    override func cursorUpdate(with event: NSEvent) { (windowMode ? NSCursor.pointingHand : NSCursor.crosshair).set() }
}

enum TargetPicker {
    private static var window: PickerWindow?
    static func pick(windowMode: Bool, completion: @escaping (RecordTarget?) -> Void) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        let w = PickerWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.acceptsMouseMovedEvents = true
        let view = PickView(windowMode: windowMode, screen: screen)
        view.done = { target in
            w.orderOut(nil)
            window = nil
            completion(target)
        }
        w.contentView = view
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view)
        view.window?.invalidateCursorRects(for: view)
    }
}

// MARK: - The video page

/// Spectacle's RecordingView: the recording, with a toolbar (play, position, time) that fades in under the pointer.
final class VideoModel: ObservableObject {
    let url: URL
    let player: AVPlayer?
    let isGIF: Bool
    @Published var playing = false
    @Published var position = 0.0
    @Published var duration = 1.0
    private var observer: Any?

    init(url: URL) {
        self.url = url
        isGIF = url.pathExtension.lowercased() == "gif"
        player = isGIF ? nil : AVPlayer(url: url)
        guard let player = player else { return }
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] t in
            guard let self = self else { return }
            self.position = t.seconds
            if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
            self.playing = player.timeControlStatus == .playing
            if self.playing == false, self.duration - self.position < 0.05 { self.playing = false }
        }
    }
    deinit { if let o = observer { player?.removeTimeObserver(o) } }
    func toggle() {
        guard let player = player else { return }
        if player.timeControlStatus == .playing { player.pause() }
        else {
            if duration - position < 0.1 { player.seek(to: .zero) }
            player.play()
        }
    }
    func seek(_ seconds: Double) { player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600)) }
    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
    }
}
final class PlayerNSView: NSView {
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; layer = AVPlayerLayer() }
    required init?(coder: NSCoder) { nil }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
struct PlayerSurface: NSViewRepresentable {
    let model: VideoModel
    func makeNSView(context: Context) -> NSView {
        if model.isGIF {
            let v = NSImageView()
            v.image = NSImage(contentsOf: model.url)
            v.animates = true
            v.imageScaling = .scaleProportionallyUpOrDown
            return v
        }
        let v = PlayerNSView(frame: .zero)
        v.playerLayer.player = model.player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {}
}
struct RecordingPage: View {
    @ObservedObject var model: Spectacle
    @ObservedObject var video: VideoModel
    @ObservedObject var hover = Flag()

    var body: some View {
        ZStack(alignment: .bottom) {
            PlayerSurface(model: video)
            if !video.isGIF && !video.playing && video.position < 0.05 {
                BIcon(name: "media-playback-start", size: 64).opacity(0.7).allowsHitTesting(false)
            }
            Color.clear.contentShape(Rectangle()).onTapGesture { video.toggle() }
            if !video.isGIF {
                HStack(spacing: 8) {
                    ToolButton(icon: video.playing ? "media-playback-pause" : "media-playback-start", help: video.playing ? "Pause" : "Play") { video.toggle() }
                    Slider(value: Binding(get: { video.position }, set: { video.seek($0) }), in: 0...max(1, video.duration))
                    Text("\(VideoModel.clock(video.position)) / \(VideoModel.clock(video.duration))").monospacedDigit().padding(.horizontal, 4)
                }
                .padding(5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: kWindow)))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(cFrame))
                .padding(10)
                .opacity(hover.on ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: hover.on)
            }
        }
        .onHover { hover.on = $0 }
        .background(Color.black.opacity(0.25))
    }
}

// MARK: - While recording

final class StopLabel: ObservableObject {
    @Published var time = "00:00:00"
    func update(_ t: String) { time = t }
}
/// The small panel shown while recording: the elapsed time and the Finish button.
struct StopHUD: View {
    @ObservedObject var label: StopLabel
    let stop: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.red).frame(width: 10, height: 10).padding(.leading, 10)
            Text(label.time).monospacedDigit()
            ToolButton(icon: "media-playback-stop", title: "Finish recording", action: stop)
        }
        .frame(width: 240, height: 36)
        .background(Color(nsColor: kWindow))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(cFrame))
        .foregroundColor(cText)
        .font(.system(size: 13.33))
    }
}

// MARK: - The frame shown around what is being recorded

/// Dims the rest of the screen and draws a dotted line just outside the recorded area, as Spectacle does.
/// The window ignores the mouse and is left out of the recording.
final class RecordingFrame {
    private let window: NSWindow
    var windowID: CGWindowID { CGWindowID(window.windowNumber) }

    /// The area in AppKit screen coordinates, and its screen, or nil for a whole screen (nothing to mark).
    static func area(for target: RecordTarget) -> (NSRect, NSScreen)? {
        switch target {
        case .screen: return nil
        case .region(let r, let s): return (r, s)
        case .window(let id):
            guard let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]],
                  let b = list.first?[kCGWindowBounds as String] as? [String: CGFloat] else { return nil }
            let primary = NSScreen.screens.first?.frame.height ?? 0
            let rect = NSRect(x: b["X"] ?? 0, y: primary - (b["Y"] ?? 0) - (b["Height"] ?? 0), width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) else { return nil }
            return (rect, screen)
        }
    }

    init?(target: RecordTarget) {
        guard let (rect, screen) = Self.area(for: target) else { return nil }
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .screenSaver
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let view = FrameView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.hole = rect.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        window.contentView = view
        window.orderFrontRegardless()
    }
    func close() { window.orderOut(nil) }
}

private final class FrameView: NSView {
    var hole = NSRect.zero
    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        dim.append(NSBezierPath(rect: hole))
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.5).setFill()
        dim.fill()
        let line = NSBezierPath(rect: hole.insetBy(dx: -2.5, dy: -2.5))
        line.lineWidth = 1.5
        NSColor.white.setStroke()
        line.stroke()
        kWindow.setStroke()
        line.setLineDash([5, 5], count: 2, phase: 0)
        line.stroke()
    }
}
