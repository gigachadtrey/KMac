import AppKit
import SwiftUI
import Carbon.HIToolbox
import Vision
import ImageIO
import UniformTypeIdentifiers
import Combine

// A macOS re-creation of KDE Spectacle, following the layout, wording, defaults and shortcuts in its source
// (invent.kde.org/graphics/spectacle). Capturing is done by macOS's `screencapture`.

enum ShotMode: String, CaseIterable {
    case region = "Rectangular Region", full = "Full Desktop", screen = "Current Screen",
         active = "Active Window", pick = "Window Under Cursor"
    var shortcut: String {
        switch self {
        case .region: return "⌘⇧Print"
        case .full: return "⇧Print"
        case .screen: return ""
        case .active: return "⌘Print"
        case .pick: return "⌘⌃Print"
        }
    }
}

/// Toolbar icons from KDE's Breeze theme (LGPL, licence files sit next to them).
func breeze(_ name: String) -> NSImage {
    let url = Bundle.main.resourceURL?.appendingPathComponent("breeze/\(name).svg")
    let image = url.flatMap { NSImage(contentsOf: $0) } ?? NSImage(size: NSSize(width: 22, height: 22))
    image.size = NSSize(width: 18, height: 18)
    image.isTemplate = true
    return image
}

struct ToolButton: View {
    let icon: String
    var title = ""
    var help = ""
    var on = false
    let action: () -> Void
    @ObservedObject private var hover = Flag()
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(nsImage: breeze(icon))
                if !title.isEmpty { Text(title).fixedSize() }
            }
            .padding(.horizontal, 7)
            .frame(minWidth: 32, minHeight: 30)
            .background(RoundedRectangle(cornerRadius: 3).fill(cBlue.opacity(on ? 0.4 : hover.on ? 0.2 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(cBlue.opacity(on || hover.on ? 0.6 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help.isEmpty ? title : help)
        .onHover { hover.on = $0 }
    }
}

// MARK: - Annotations

enum Tool: String, CaseIterable {
    case freehand = "draw-freehand", highlight = "draw-highlight", line = "draw-line",
         arrow = "draw-arrow", rectangle = "draw-rectangle", ellipse = "draw-ellipse",
         text = "draw-text", number = "draw-number", blur = "blur", pixelate = "pixelate", crop = "transform-crop"
    var title: String {
        switch self {
        case .freehand: return "Freehand"
        case .highlight: return "Highlighter"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .rectangle: return "Rectangle"
        case .ellipse: return "Ellipse"
        case .text: return "Text"
        case .number: return "Number"
        case .blur: return "Blur"
        case .pixelate: return "Pixelate"
        case .crop: return "Crop"
        }
    }
}
struct Mark {
    var tool: Tool, points: [CGPoint], color: NSColor, width: CGFloat
    var fill: NSColor? = nil
    var shadow = false
    var text = ""
    var fontSize: CGFloat = 28
    var strength: CGFloat = 12
    var patch: CGImage? = nil       // the blurred or pixelated pixels

    var box: NSRect {
        guard let a = points.first, let b = points.last else { return .zero }
        return NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Draws into the current context. Points are in image pixels, origin bottom left.
    func draw() {
        guard let a = points.first, let b = points.last else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if shadow && tool != .highlight && tool != .blur && tool != .pixelate {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.5)
            s.shadowOffset = NSSize(width: 3, height: -3)
            s.shadowBlurRadius = 6
            s.set()
        }
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = tool == .highlight ? width * 5 : width
        switch tool {
        case .freehand, .highlight:
            path.move(to: a)
            points.dropFirst().forEach { path.line(to: $0) }
        case .line, .arrow:
            path.move(to: a)
            path.line(to: b)
            if tool == .arrow {
                let angle = atan2(b.y - a.y, b.x - a.x), length = width * 5
                for side in [CGFloat.pi * 0.82, -CGFloat.pi * 0.82] {
                    path.move(to: b)
                    path.line(to: CGPoint(x: b.x + cos(angle + side) * length, y: b.y + sin(angle + side) * length))
                }
            }
        case .rectangle: path.appendRect(box)
        case .ellipse: path.appendOval(in: box)
        case .text:
            (text as NSString).draw(at: b, withAttributes: [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: color])
            return
        case .number:
            let r = fontSize * 0.8
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: b.x - r, y: b.y - r, width: r * 2, height: r * 2)).fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: fontSize), .foregroundColor: NSColor.white]
            let size = (text as NSString).size(withAttributes: attributes)
            (text as NSString).draw(at: NSPoint(x: b.x - size.width / 2, y: b.y - size.height / 2), withAttributes: attributes)
            return
        case .blur, .pixelate:
            if let patch = patch { NSImage(cgImage: patch, size: box.size).draw(in: box) }
            else { NSColor.gray.withAlphaComponent(0.6).setFill(); box.fill(using: .sourceOver) }
            return
        case .crop:
            NSColor.white.setStroke()
            path.appendRect(box)
            path.lineWidth = 2
        }
        if let fill = fill, tool == .rectangle || tool == .ellipse { fill.setFill(); path.fill() }
        if tool != .crop { (tool == .highlight ? color.withAlphaComponent(0.4) : color).setStroke() }
        path.stroke()
    }
}

/// The part of the picture under a blur or pixelate box, processed.
func obscured(_ image: CGImage, _ box: NSRect, _ tool: Tool, _ strength: CGFloat) -> CGImage? {
    let r = box.integral.intersection(NSRect(x: 0, y: 0, width: image.width, height: image.height))
    if r.width < 2 || r.height < 2 { return nil }
    let source = CIImage(cgImage: image)
    let filtered = tool == .blur
        ? source.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": strength])
        : source.clampedToExtent().applyingFilter("CIPixellate", parameters: ["inputScale": max(4, strength * 1.5), "inputCenter": CIVector(x: r.minX, y: r.minY)])
    return CIContext().createCGImage(filtered, from: r)
}

/// Cuts the picture down to `box` (origin bottom left).
func crop(_ image: CGImage, to box: NSRect) -> CGImage? {
    let r = CGRect(x: box.minX, y: CGFloat(image.height) - box.maxY, width: box.width, height: box.height).integral
    return image.cropping(to: r)
}

func flatten(_ image: CGImage, _ marks: [Mark]) -> CGImage {
    if marks.isEmpty { return image }
    let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    marks.forEach { $0.draw() }
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

final class CanvasView: NSView {
    var model: Spectacle?
    var draft: Mark?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var fitted: NSRect {
        guard let image = model?.image else { return .zero }
        let area = bounds.insetBy(dx: 12, dy: 12)
        // Never enlarge past the real size of the capture.
        let scale = min(area.width / CGFloat(image.width), area.height / CGFloat(image.height), 1 / (window?.backingScaleFactor ?? 2))
        let size = NSSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let model = model, let image = model.image else { return }
        let r = fitted
        NSImage(cgImage: image, size: r.size).draw(in: r)
        let t = NSAffineTransform()
        t.translateX(by: r.minX, yBy: r.minY)
        t.scale(by: r.width / CGFloat(image.width))
        NSGraphicsContext.saveGraphicsState()
        r.clip()
        t.concat()
        (model.marks + (draft.map { [$0] } ?? [])).forEach { $0.draw() }
        NSGraphicsContext.restoreGraphicsState()
    }
    private func imagePoint(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil), r = fitted
        let k = CGFloat(model?.image?.width ?? 1) / max(r.width, 1)
        return CGPoint(x: (p.x - r.minX) * k, y: (p.y - r.minY) * k)
    }
    override func mouseDown(with e: NSEvent) {
        guard let model = model, model.editing else { return }
        draft = model.newMark(at: imagePoint(e), scale: window?.backingScaleFactor ?? 2)
        if draft?.tool == .text || draft?.tool == .number { needsDisplay = true }
    }
    override func mouseDragged(with e: NSEvent) {
        if draft != nil {
            if draft!.tool == .text || draft!.tool == .number { draft!.points = [imagePoint(e)] }
            else { draft!.points.append(imagePoint(e)) }
            needsDisplay = true
        } else if let url = model?.temporaryFile() {
            // Outside edit mode, dragging the picture drags it out as a file.
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(fitted, contents: NSImage(contentsOf: url))
            beginDraggingSession(with: [item], event: e, source: self)
        }
    }
    override func mouseUp(with e: NSEvent) {
        if let mark = draft { model?.finish(mark) }
        draft = nil
        needsDisplay = true
    }
}
extension CanvasView: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
}
struct Canvas: NSViewRepresentable {
    let model: Spectacle
    let marks: Int
    func makeNSView(context: Context) -> CanvasView { let v = CanvasView(); v.model = model; return v }
    func updateNSView(_ v: CanvasView, context: Context) { v.needsDisplay = true }
}

// MARK: - Rectangular region overlay

final class OverlayWindow: NSWindow { override var canBecomeKey: Bool { true } }

final class RegionView: NSView {
    let image: CGImage
    private var mouse: CGPoint?
    private var shiftHeld = false
    var selection = NSRect.zero
    private var anchor = CGPoint.zero
    private var drag: (move: Bool, from: CGPoint, start: NSRect)?
    private var bars: [NSView] = []
    private var offsets: [Int: CGPoint] = [:]      // where the user dragged each toolbar to
    private var draft: Mark?
    private var textField: NSTextField?
    private var sink: AnyCancellable?

    init(image: CGImage, size: NSSize) {
        self.image = image
        super.init(frame: NSRect(origin: .zero, size: size))
        sink = Spectacle.shared.$overlayTool.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.layoutBars() } }
    }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }
    // The four-line crosshair everywhere except over the toolbar.
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    private func updateCursor() {
        if bars.contains(where: { !$0.isHidden && $0.frame.contains(mouse ?? .zero) }) { NSCursor.arrow.set() } else { NSCursor.crosshair.set() }
    }
    override func cursorUpdate(with e: NSEvent) { updateCursor() }
    override func mouseMoved(with e: NSEvent) {
        mouse = convert(e.locationInWindow, from: nil)
        updateCursor()
        if Spectacle.shared.magnifier != 0 { needsDisplay = true }
    }
    override func flagsChanged(with e: NSEvent) { shiftHeld = e.modifierFlags.contains(.shift); needsDisplay = true }

    private func drawMagnifier() {
        let mode = Spectacle.shared.magnifier      // 0 never, 1 always, 2 while holding Shift
        guard mode == 1 || (mode == 2 && shiftHeld), let p = mouse else { return }
        let k = CGFloat(image.width) / bounds.width
        let span: CGFloat = 25
        let source = CGRect(x: p.x * k - span / 2, y: (bounds.height - p.y) * k - span / 2, width: span, height: span).integral
        guard let part = image.cropping(to: source) else { return }
        var box = NSRect(x: p.x + 24, y: p.y - 174, width: 150, height: 150)
        if box.maxX > bounds.width { box.origin.x = p.x - 174 }
        if box.minY < 0 { box.origin.y = p.y + 24 }
        NSGraphicsContext.current?.imageInterpolation = .none
        NSImage(cgImage: part, size: box.size).draw(in: box)
        kBlue.setStroke()
        NSBezierPath(rect: box).stroke()
        let cross = NSBezierPath()
        cross.move(to: NSPoint(x: box.midX, y: box.minY)); cross.line(to: NSPoint(x: box.midX, y: box.maxY))
        cross.move(to: NSPoint(x: box.minX, y: box.midY)); cross.line(to: NSPoint(x: box.maxX, y: box.midY))
        cross.stroke()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var handles: [(CGPoint, CGPoint)] {      // handle position, opposite corner or edge
        let s = selection
        return [(s.minX, s.minY), (s.midX, s.minY), (s.maxX, s.minY), (s.minX, s.midY),
                (s.maxX, s.midY), (s.minX, s.maxY), (s.midX, s.maxY), (s.maxX, s.maxY)].map {
            (CGPoint(x: $0.0, y: $0.1), CGPoint(x: s.minX + s.maxX - $0.0, y: s.minY + s.maxY - $0.1))
        }
    }

    func cropped() -> CGImage? {
        commitText()
        let base = flatten(image, Spectacle.shared.marks)      // what was drawn on the screen is part of the picture
        if selection.isEmpty { return base }
        let k = CGFloat(image.width) / bounds.width
        // CGImage rows count from the top, view coordinates from the bottom.
        let r = CGRect(x: selection.minX * k, y: (bounds.height - selection.maxY) * k,
                       width: selection.width * k, height: selection.height * k).integral
        return base.cropping(to: r)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSImage(cgImage: image, size: bounds.size).draw(in: bounds)
        let scale = CGFloat(image.width) / bounds.width
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.scale(by: 1 / scale)
        t.concat()
        (Spectacle.shared.marks + (draft.map { [$0] } ?? [])).forEach { $0.draw() }
        NSGraphicsContext.restoreGraphicsState()
        let dim = NSBezierPath(rect: bounds)
        if !selection.isEmpty { dim.appendRect(selection); dim.windingRule = .evenOdd }
        (Spectacle.shared.lightMask ? NSColor.white : NSColor.black).withAlphaComponent(selection.isEmpty ? 0.25 : 0.5).setFill()
        dim.fill()
        if selection.isEmpty {
            let text = "Click and drag to make a selection." as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20), .foregroundColor: kText]
            let size = text.size(withAttributes: attributes)
            let pill = NSRect(x: bounds.midX - size.width / 2 - 22, y: bounds.midY - size.height / 2 - 14,
                              width: size.width + 44, height: size.height + 28)
            kWindow.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 20, yRadius: 20).fill()
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attributes)
            drawMagnifier()
            return
        }
        kBlue.setStroke()
        NSBezierPath(rect: selection.insetBy(dx: -0.5, dy: -0.5)).stroke()
        if drag == nil {
            kBlue.setFill()
            for (p, _) in handles {
                let dot = NSBezierPath(ovalIn: NSRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12))
                dot.fill()
                NSColor.white.setStroke()
                dot.lineWidth = 1
                dot.stroke()
            }
        }
        if drag != nil, let m = mouse {       // the size follows the pointer while dragging
            let text = "\(Int((selection.width * scale).rounded()))×\(Int((selection.height * scale).rounded()))" as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 13.33, weight: .regular), .foregroundColor: kText]
            let size = text.size(withAttributes: attrs)
            var box = NSRect(x: m.x + 18, y: m.y - (size.height + 8) / 2, width: size.width + 14, height: size.height + 8)
            if box.maxX > bounds.width { box.origin.x = m.x - 18 - box.width }
            box.origin.y = min(max(box.minY, 2), bounds.height - box.height - 2)
            kWindow.withAlphaComponent(0.9).setFill()
            NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
            text.draw(at: NSPoint(x: box.minX + 7, y: box.minY + 4), withAttributes: attrs)
        }
        drawMagnifier()
    }

    private var imageScale: CGFloat { CGFloat(image.width) / bounds.width }
    private func inImage(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x * imageScale, y: p.y * imageScale) }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        commitText()
        if let tool = Spectacle.shared.overlayTool {         // drawing on the screen
            Spectacle.shared.tool = tool
            if tool == .text { return beginText(at: p) }
            draft = Spectacle.shared.newMark(at: inImage(p), scale: imageScale)
            if tool == .number { needsDisplay = true }
            return
        }
        if e.clickCount == 2, selection.contains(p) { return Spectacle.shared.overlayDone(.accept) }
        if !selection.isEmpty, let h = handles.first(where: { hypot($0.0.x - p.x, $0.0.y - p.y) < 12 }) {
            // Dragging a handle keeps the opposite side fixed; edge handles change one direction only.
            anchor = h.1
            drag = (false, h.0, selection)
        } else if selection.contains(p) {
            drag = (true, p, selection)
        } else {
            anchor = p
            selection = .zero
            drag = (false, p, .zero)
        }
        bars.forEach { $0.isHidden = true }
        mouse = p
        needsDisplay = true
    }
    override func mouseDragged(with e: NSEvent) {
        NSCursor.crosshair.set()
        if draft != nil {
            var p = convert(e.locationInWindow, from: nil)
            p.x = min(max(p.x, 0), bounds.width); p.y = min(max(p.y, 0), bounds.height)
            if draft!.tool == .number { draft!.points = [inImage(p)] } else { draft!.points.append(inImage(p)) }
            needsDisplay = true
            return
        }
        guard let d = drag else { return }
        var p = convert(e.locationInWindow, from: nil)
        p.x = min(max(p.x, 0), bounds.width); p.y = min(max(p.y, 0), bounds.height)
        mouse = p
        if d.move {
            var r = d.start.offsetBy(dx: p.x - d.from.x, dy: p.y - d.from.y)
            r.origin.x = min(max(r.minX, 0), bounds.width - r.width)
            r.origin.y = min(max(r.minY, 0), bounds.height - r.height)
            selection = r
        } else {
            var r = NSRect(x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(anchor.x - p.x), height: abs(anchor.y - p.y))
            if !d.start.isEmpty && d.from.x == d.start.midX { r.origin.x = d.start.minX; r.size.width = d.start.width }
            if !d.start.isEmpty && d.from.y == d.start.midY { r.origin.y = d.start.minY; r.size.height = d.start.height }
            selection = r
        }
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        if let mark = draft { draft = nil; commit(mark); needsDisplay = true; return }
        drag = nil
        if selection.width < 2 || selection.height < 2 { selection = .zero }
        if Spectacle.shared.releaseToAccept && !selection.isEmpty { return Spectacle.shared.overlayDone(.accept) }
        showToolbar()
        needsDisplay = true
    }

    // MARK: Marks drawn on the screen

    private func commit(_ mark: Mark) {
        let model = Spectacle.shared
        var m = mark
        if m.tool != .number && (m.points.count < 2 || (m.box.width < 3 && m.box.height < 3)) { return }
        if m.tool == .blur || m.tool == .pixelate {
            m.patch = obscured(flatten(image, model.marks), m.box, m.tool, m.strength)
            if m.patch == nil { return }
            m.points = [CGPoint(x: max(m.box.minX, 0), y: max(m.box.minY, 0)),
                        CGPoint(x: min(m.box.maxX, CGFloat(image.width)), y: min(m.box.maxY, CGFloat(image.height)))]
        }
        model.marks.append(m)
        model.redo = []
    }
    /// Text is typed right where it was clicked.
    private func beginText(at p: NSPoint) {
        let model = Spectacle.shared
        let size = CGFloat(model.fontSize)
        let field = NSTextField(frame: NSRect(x: p.x, y: p.y - size, width: 260, height: size + 10))
        field.placeholderString = "Text"
        field.font = .systemFont(ofSize: size)
        field.textColor = NSColor(model.color)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.target = self
        field.action = #selector(textDone)
        addSubview(field)
        window?.makeFirstResponder(field)
        textField = field
    }
    @objc private func textDone() { commitText() }
    private func commitText() {
        guard let field = textField else { return }
        textField = nil
        let text = field.stringValue
        let origin = field.frame.origin
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        if text.isEmpty { return }
        let model = Spectacle.shared
        var m = model.newMark(at: inImage(NSPoint(x: origin.x + 2, y: origin.y + 4)), scale: imageScale)
        m.text = text
        model.marks.append(m)
        model.redo = []
        needsDisplay = true
    }

    // MARK: Toolbars, placed as in Spectacle's CaptureOverlay

    func showToolbar() { layoutBars() }
    func layoutBars() {
        bars.forEach { $0.removeFromSuperview() }
        bars = []
        let model = Spectacle.shared
        let k = imageScale
        let area = selection.isEmpty ? bounds : selection
        let size = "\(Int((area.width * k).rounded()))×\(Int((area.height * k).rounded()))"
        func host<V: View>(_ v: V) -> NSView {
            let h = DragBar(rootView: v)
            let id = bars.count
            h.onDrag = { [weak self] d in
                let o = self?.offsets[id] ?? .zero
                self?.offsets[id] = CGPoint(x: o.x + d.x, y: o.y + d.y)
            }
            h.appearance = NSAppearance(named: .darkAqua)
            var f = h.fittingSize
            f.width = min(f.width, bounds.width - 8)
            h.frame = NSRect(origin: .zero, size: f)
            addSubview(h)
            bars.append(h)
            return h
        }
        func place(_ v: NSView, centerX: CGFloat, y: CGFloat) {
            let id = bars.firstIndex(of: v) ?? 0
            let o = offsets[id] ?? .zero
            v.frame.origin = NSPoint(x: min(max(centerX - v.frame.width / 2 + o.x, 4), bounds.width - v.frame.width - 4),
                                     y: min(max(y + o.y, 4), bounds.height - v.frame.height - 4))
        }
        let handlesRect = selection.insetBy(dx: -7, dy: -7)
        if selection.isEmpty {
            place(host(OverlayMainBar(model: model, size: size, full: true)), centerX: bounds.midX, y: 4)
        } else {
            let final = host(OverlayFinalBar(model: model, size: size))
            var y = handlesRect.minY - 4 - final.frame.height                  // below the selection
            if y < 4 { y = selection.minY + 18 }                                // no room: inside, near its bottom
            place(final, centerX: selection.midX, y: y)
            let main = host(OverlayMainBar(model: model, size: size, full: false))
            place(main, centerX: bounds.midX, y: 4)
            // The main toolbar steps aside for the finalizer toolbar and the handles.
            main.isHidden = main.frame.intersects(final.frame) || main.frame.intersects(handlesRect)
        }
        let ann = host(OverlayAnnotationBar(model: model))
        // Keep clear of the camera notch (the menu bar's height on notched Macs).
        let top = bounds.maxY - ((window?.screen ?? NSScreen.main)?.safeAreaInsets.top ?? 0) - 4
        if selection.isEmpty {
            place(ann, centerX: bounds.midX, y: top - ann.frame.height)
        } else if top - handlesRect.maxY >= ann.frame.height + 8 {
            place(ann, centerX: selection.midX, y: handlesRect.maxY + 4)       // above the selection
        } else {
            place(ann, centerX: selection.midX, y: min(selection.maxY - 18 - ann.frame.height, top - ann.frame.height))
        }
    }

    override func keyDown(with e: NSEvent) {
        switch Int(e.keyCode) {
        case kVK_Escape: Spectacle.shared.overlayDone(.cancel)
        case kVK_Return, kVK_ANSI_KeypadEnter: Spectacle.shared.overlayDone(.accept)
        case kVK_ANSI_Z where e.modifierFlags.contains(.command):
            if e.modifierFlags.contains(.shift) { Spectacle.shared.redoMark() } else { Spectacle.shared.undo() }
            needsDisplay = true
        case kVK_ANSI_C where e.modifierFlags.contains(.command): Spectacle.shared.overlayDone(.copy)
        case kVK_ANSI_S where e.modifierFlags.contains(.command): Spectacle.shared.overlayDone(.save)
        default: super.keyDown(with: e)
        }
    }
}

// MARK: - Controller

enum OverlayAction { case accept, cancel, save, saveAs, copy, edit, preview, text }

final class Spectacle: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = Spectacle()
    @Published var image: CGImage?
    @Published var marks: [Mark] = []
    @Published var redo: [Mark] = []
    @Published var editing = false
    @Published var tool = Tool.freehand
    @Published var color = Color.red
    @Published var width = 3.0
    @Published var status = ""
    @Published var savedName: String?
    @Published var delay = store.integer(forKey: "shot.delay") { didSet { store.set(delay, forKey: "shot.delay") } }
    @Published var pointer = store.bool(forKey: "shot.pointer") { didSet { store.set(pointer, forKey: "shot.pointer") } }
    @Published var shadow = store.object(forKey: "shot.shadow") as? Bool ?? true { didSet { store.set(shadow, forKey: "shot.shadow") } }
    @Published var quitAfter = store.bool(forKey: "shot.quitAfter") { didSet { store.set(quitAfter, forKey: "shot.quitAfter") } }
    @Published var fillShapes = false
    @Published var fillColor = Color.yellow
    @Published var markShadow = true
    @Published var fontSize = 18.0
    @Published var strength = 12.0
    @Published var recording = false
    @Published var overlayTool: Tool?           // nil: select the area
    @Published var recordedTime = "00:00:00"
    @Published var video: VideoModel?

    // Settings, with the names and defaults from spectacle.kcfg.
    @Published var launchAction = setting("launchAction", 0) { didSet { keep("launchAction", launchAction) } }
    @Published var printKeyAction = setting("printKeyAction", 0) { didSet { keep("printKeyAction", printKeyAction) } }
    @Published var autoSave = setting("autoSave", false) { didSet { keep("autoSave", autoSave) } }
    @Published var clipboardAction = setting("clipboardAction", 0) { didSet { keep("clipboardAction", clipboardAction) } }
    @Published var lightMask = setting("lightMask", false) { didSet { keep("lightMask", lightMask) } }
    @Published var releaseToAccept = setting("releaseToAccept", false) { didSet { keep("releaseToAccept", releaseToAccept) } }
    @Published var magnifier = setting("magnifier", 2) { didSet { keep("magnifier", magnifier) } }
    @Published var rememberArea = setting("rememberArea", 2) { didSet { keep("rememberArea", rememberArea) } }
    @Published var closeAfterText = setting("closeAfterText", false) { didSet { keep("closeAfterText", closeAfterText) } }
    @Published var saveFolder = setting("saveFolder", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Screenshots").path) { didSet { keep("saveFolder", saveFolder) } }
    @Published var quality = setting("quality", 90.0) { didSet { keep("quality", quality) } }
    @Published var format = setting("format", "png") { didSet { keep("format", format) } }
    @Published var template = setting("template", "Screenshot_<yyyy><MM><dd>_<HH><mm><ss>") { didSet { keep("template", template) } }
    @Published var videoMicrophone = setting("videoMicrophone", false) { didSet { keep("videoMicrophone", videoMicrophone) } }
    @Published var videoPointer = setting("videoPointer", true) { didSet { keep("videoPointer", videoPointer) } }
    @Published var videoSystemAudio = setting("videoSystemAudio", false) { didSet { keep("videoSystemAudio", videoSystemAudio) } }
    @Published var videoFormat = setting("videoFormat", "mp4") { didSet { keep("videoFormat", videoFormat) } }
    @Published var videoFolder = setting("videoFolder", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/Screencasts").path) { didSet { keep("videoFolder", videoFolder) } }
    @Published var videoTemplate = setting("videoTemplate", "Screencast_<yyyy><MM><dd>_<HH><mm><ss>") { didSet { keep("videoTemplate", videoTemplate) } }
    @Published var recordTab = false

    private var lastArea = NSRect.zero
    private var recorder: ScreenRecorder?
    private var recordTimer: Timer?
    private var recordingStarted: Date?
    private var pendingFile: (URL, URL)?
    private var finishing = false
    private var stopButton: NSPanel?
    private var stopLabel: StopLabel?
    private var recordFrame: RecordingFrame?
    private var settingsWindow: NSWindow?
    var window: NSWindow?
    private var overlay: OverlayWindow?
    private var busy = false
    var folder: URL { URL(fileURLWithPath: (saveFolder as NSString).expandingTildeInPath) }

    static func activeWindowID() -> CGWindowID? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let match = list.first { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }
        return match?[kCGWindowNumber as String] as? CGWindowID
    }

    static func arguments(_ mode: ShotMode, delay: Int, pointer: Bool, shadow: Bool, screen: Int, windowID: CGWindowID?) -> [String] {
        var a = ["-x"]
        if pointer { a.append("-C") }
        if delay > 0 { a += ["-T", "\(delay)"] }
        if !shadow { a.append("-o") }
        switch mode {
        case .full: break
        case .screen, .region: a += ["-D", "\(screen)"]     // region: freeze the screen, select afterwards
        case .active: if let id = windowID { a += ["-l", "\(id)"] }
        case .pick: a += ["-i", "-W"]
        }
        return a
    }

    func capture(_ mode: ShotMode) {
        if busy || overlay != nil { return }
        if !CGPreflightScreenCaptureAccess() {
            CGRequestScreenCaptureAccess()
            status = "Allow Screen Recording in System Settings, then restart the panel."
            show()
            return
        }
        busy = true
        store.set(mode.rawValue, forKey: "shot.lastMode")
        let id = mode == .active ? Self.activeWindowID() : nil
        let mouse = NSEvent.mouseLocation
        let index = NSScreen.screens.firstIndex { $0.frame.contains(mouse) } ?? 0
        let screen = NSScreen.screens[index]
        window?.orderOut(nil)       // keep Spectacle itself out of the picture
        let out = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("spectacle-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = Self.arguments(mode, delay: delay, pointer: pointer, shadow: shadow, screen: index + 1, windowID: id) + [out.path]
        p.terminationHandler = { _ in
            DispatchQueue.main.async {
                self.busy = false
                let data = try? Data(contentsOf: out)
                try? FileManager.default.removeItem(at: out)
                // No file means the window selection was cancelled.
                guard let shot = data.flatMap({ NSBitmapImageRep(data: $0)?.cgImage }) else { return }
                if mode == .region { self.showOverlay(shot, on: screen) } else { self.present(shot); self.afterCapture() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            do { try p.run() } catch { self.busy = false; self.status = error.localizedDescription; self.show() }
        }
    }

    func showOverlay(_ shot: CGImage, on screen: NSScreen) {
        let view = RegionView(image: shot, size: screen.frame.size)
        let w = OverlayWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        w.isReleasedWhenClosed = false
        w.contentView = view
        w.acceptsMouseMovedEvents = true
        let stored = NSRectFromString(store.string(forKey: "shot.area") ?? "")
        // "Until Spectacle is closed": the real Spectacle quits after each capture, but this one stays running,
        // so the area is only kept while its window is still open.
        let remembered = rememberArea == 1 ? stored : rememberArea == 2 && window?.isVisible == true ? lastArea : .zero
        view.selection = remembered.intersection(view.bounds)
        if view.selection.isNull { view.selection = .zero }
        marks = []; redo = []; overlayTool = nil
        view.showToolbar()
        overlay = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view)
        NSCursor.crosshair.set()
    }

    func overlayDone(_ action: OverlayAction) {
        guard let view = overlay?.contentView as? RegionView else { return }
        let shot = view.cropped()
        lastArea = action == .cancel ? .zero : view.selection
        if rememberArea == 1 { store.set(NSStringFromRect(view.selection), forKey: "shot.area") }
        closeOverlay()
        guard action != .cancel, let shot = shot else { return }
        load(shot)
        switch action {
        case .accept: show(); afterCapture()
        case .edit: editing = true; show()
        case .save: save()
        case .saveAs: saveAs()
        case .copy: copyImage()
        case .preview: openInPreview()
        case .text: show(); extractText()
        case .cancel: break
        }
    }
    func closeOverlay() {
        overlay?.orderOut(nil)
        overlay = nil
        NSCursor.arrow.set()
    }

    /// "After taking a screenshot" settings.
    private func afterCapture() {
        var saved: URL?
        if autoSave || clipboardAction == 2 { saved = save() }
        if clipboardAction == 1 { copyImage() }
        if clipboardAction == 2, let url = saved {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
            status = "Saved, and the file location was copied: \(url.path)"
        }
    }

    /// What the Print key and the Control Center tile do.
    func launch() {
        if overlay != nil { return }
        if window?.isVisible == true && printKeyAction == 1 { return show() }
        switch launchAction {
        case 0: capture(.region)
        case 1: capture(.full)
        case 2: capture(ShotMode(rawValue: store.string(forKey: "shot.lastMode") ?? "") ?? .region)
        default: show()
        }
    }

    func newMark(at point: CGPoint, scale: CGFloat) -> Mark {
        var m = Mark(tool: tool, points: [point], color: NSColor(color), width: CGFloat(width) * scale)
        m.fill = fillShapes ? NSColor(fillColor) : nil
        m.shadow = markShadow
        m.fontSize = CGFloat(fontSize) * scale
        m.strength = CGFloat(strength)
        if tool == .number { m.text = "\(marks.filter { $0.tool == .number }.count + 1)" }
        if tool == .text { m.text = "Text" }
        return m
    }

    func finish(_ mark: Mark) {
        var m = mark
        switch m.tool {
        case .text:
            let alert = NSAlert()
            alert.messageText = "Text"
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            alert.accessoryView = field
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            if alert.runModal() != .alertFirstButtonReturn || field.stringValue.isEmpty { return }
            m.text = field.stringValue
        case .number: break
        default:
            if m.points.count < 2 || (m.box.width < 3 && m.box.height < 3) { return }
        }
        guard let image = image else { return }
        if m.tool == .crop {
            // Cropping bakes in the marks made so far.
            if let cut = crop(flatten(image, marks), to: m.box.intersection(NSRect(x: 0, y: 0, width: image.width, height: image.height))) {
                self.image = cut
                marks = []; redo = []
            }
            return
        }
        if m.tool == .blur || m.tool == .pixelate {
            m.patch = obscured(flatten(image, marks), m.box, m.tool, m.strength)
            if m.patch == nil { return }
            m.points = [CGPoint(x: max(m.box.minX, 0), y: max(m.box.minY, 0)),
                        CGPoint(x: min(m.box.maxX, CGFloat(image.width)), y: min(m.box.maxY, CGFloat(image.height)))]
        }
        marks.append(m)
        redo = []
    }

    private func load(_ shot: CGImage) {
        closeVideo()
        image = shot
        marks = []; redo = []
        editing = false
        status = ""
        savedName = nil
    }
    func present(_ shot: CGImage) { load(shot); show() }

    var hasWindow: Bool { window != nil }
    /// Takes the editor out of the taskbar and forgets what was in it.
    func closeEditor() {
        window?.orderOut(nil)
        window = nil
        NSApp.setActivationPolicy(.accessory)
        NotificationCenter.default.post(name: .spectacleWindowChanged, object: nil)
    }
    func windowDidBecomeKey(_ n: Notification) { NotificationCenter.default.post(name: .spectacleWindowChanged, object: nil) }
    func windowDidResignKey(_ n: Notification) { NotificationCenter.default.post(name: .spectacleWindowChanged, object: nil) }
    func windowDidMiniaturize(_ n: Notification) { NotificationCenter.default.post(name: .spectacleWindowChanged, object: nil) }
    func windowWillClose(_ n: Notification) { DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory); NotificationCenter.default.post(name: .spectacleWindowChanged, object: nil) } }

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 500),
                             styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentView = NSHostingView(rootView: SpectacleView(model: self))
            w.center()
            window = w
        }
        retitle()
        NSApp.setActivationPolicy(.regular)       // so Cmd-Tab can find the editor while it is open
        NSApp.activate(ignoringOtherApps: true)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .spectacleWindowChanged, object: nil)
    }
    private func retitle() {
        window?.title = image == nil ? "Spectacle" : "\(savedName ?? "Unsaved*") — Spectacle"
    }

    // MARK: Export

    static let formats = ["png", "jpg", "tiff", "bmp", "gif", "heic"]

    static func encode(_ image: CGImage, format: String, quality: Double) -> Data? {
        let type: UTType = ["png": .png, "jpg": .jpeg, "tiff": .tiff, "bmp": .bmp, "gif": .gif, "heic": .heic][format] ?? .png
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality / 100] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Expands <yyyy> <yy> <MM> <dd> <HH> <mm> <ss> and %d (the next free number).
    static func fileName(_ template: String, date: Date, format: String, in folder: URL) -> String {
        var name = template
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for key in ["yyyy", "yy", "MM", "dd", "HH", "mm", "ss"] {
            f.dateFormat = key
            name = name.replacingOccurrences(of: "<\(key)>", with: f.string(from: date))
        }
        name = name.replacingOccurrences(of: "/", with: "-")
        if name.isEmpty { name = "Screenshot" }
        if name.contains("%d") {
            var n = 1
            while FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(name.replacingOccurrences(of: "%d", with: "\(n)")).\(format)").path) { n += 1 }
            return "\(name.replacingOccurrences(of: "%d", with: "\(n)")).\(format)"
        }
        var result = "\(name).\(format)", n = 1
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(result).path) {
            result = "\(name)-\(n).\(format)"    // never overwrite silently
            n += 1
        }
        return result
    }
    var preview: String { Self.fileName(template, date: Date(), format: format, in: folder) }

    func temporaryFile() -> URL? {
        guard let image = image, let data = Self.encode(flatten(image, marks), format: format, quality: quality) else { return nil }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(savedName ?? preview)
        do { try data.write(to: url) } catch { return nil }
        return url
    }
    @discardableResult
    private func write(to url: URL, format: String) -> URL? {
        guard let image = image, let data = Self.encode(flatten(image, marks), format: format, quality: quality) else {
            status = "Could not create a \(format) image."
            show()
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            savedName = url.lastPathComponent
            status = "The screenshot was saved to \(url.path)"
            retitle()
            return url
        } catch {
            status = error.localizedDescription
            show()
            return nil
        }
    }
    @discardableResult
    func save() -> URL? { write(to: folder.appendingPathComponent(preview), format: format) }
    func saveManually() { if save() != nil && quitAfter { window?.close() } }
    func saveAs() {
        let panel = NSSavePanel()
        let options = SaveOptions(format: format, quality: quality)
        let accessory = NSHostingView(rootView: SaveAccessory(options: options) { [weak panel] f in
            guard let panel = panel else { return }
            panel.nameFieldStringValue = ((panel.nameFieldStringValue as NSString).deletingPathExtension as NSString).appendingPathExtension(f) ?? panel.nameFieldStringValue
        })
        accessory.frame = NSRect(x: 0, y: 0, width: 420, height: 84)
        panel.accessoryView = accessory
        panel.directoryURL = folder
        panel.nameFieldStringValue = preview
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            quality = options.quality
            if write(to: url, format: options.format) != nil && quitAfter { window?.close() }
        }
    }
    func copyImage() {
        guard let image = image, let data = Self.encode(flatten(image, marks), format: "png", quality: 100) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
        status = "The screenshot has been copied to the clipboard."
        if quitAfter { window?.close() }
    }
    func copyLocation() {
        guard let url = save() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        status = "Saved, and the file location was copied: \(url.path)"
    }

    func extractText() {
        guard let image = image else { return }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        do { try VNImageRequestHandler(cgImage: image).perform([request]) }
        catch { status = error.localizedDescription; return }
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        if text.isEmpty { status = "No text was found."; return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = "Extracted text copied to the clipboard."
        if closeAfterText { window?.close() }
    }

    // MARK: Recording

    /// Spectacle's startRecording: choose what to record, then record it until it is finished.
    func startRecording(_ mode: RecordMode) {
        if recording { return }
        lastArea = .zero
        closeOverlay()
        window?.orderOut(nil)
        let begin: (RecordTarget?) -> Void = { [weak self] target in
            guard let self = self else { return }
            guard let target = target else { return self.show() }
            self.beginRecording(target)
        }
        switch mode {
        case .screen:
            let mouse = NSEvent.mouseLocation
            begin(.screen(NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]))
        case .region: TargetPicker.pick(windowMode: false, completion: begin)
        case .window: TargetPicker.pick(windowMode: true, completion: begin)
        }
    }
    func record(region: Bool) { startRecording(region ? .region : .screen) }

    private func beginRecording(_ target: RecordTarget) {
        let folder = videoFolderURL
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let finalName = Self.fileName(videoTemplate, date: Date(), format: videoFormat, in: folder)
        let final = folder.appendingPathComponent(finalName)
        // GIF is made from a video recorded to a temporary file.
        let file = videoFormat == "gif" ? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("spectacle-\(UUID().uuidString).mp4") : final
        recordFrame?.close()
        recordFrame = RecordingFrame(target: target)
        showStopButton()
        let hud = ([stopButton.map { CGWindowID($0.windowNumber) }, recordFrame?.windowID]).compactMap { $0 }
        let rec = ScreenRecorder()
        recorder = rec
        status = ""
        rec.onStopped = { [weak self] message in
            guard let self = self, self.recording else { return }
            self.status = message ?? "The recording stopped."
            self.finishRecording()
        }
        _Concurrency.Task { @MainActor in
            do {
                try await rec.start(target, to: file, pointer: self.videoPointer, systemAudio: self.videoSystemAudio && self.videoFormat != "gif",
                                    microphone: self.videoMicrophone && self.videoFormat != "gif", exclude: hud)
            } catch {
                self.recorder = nil
                self.stopButton?.orderOut(nil)
                self.recordFrame?.close()
                self.status = error.localizedDescription
                return self.show()
            }
            self.recording = true
            self.recordingStarted = Date()
            self.recordedTime = "00:00:00"
            self.recordTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self = self, let t = self.recordingStarted else { return }
                let s = Int(Date().timeIntervalSince(t))
                self.recordedTime = String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                self.stopLabel?.update(self.recordedTime)
            }
            self.pendingFile = (file, final)
        }
    }
    func stopRecording() { finishRecording() }
    /// Called when the panel quits mid-recording, so the file is still complete and playable.
    func finishForQuit() {
        guard recording, let rec = recorder else { return }
        recordTimer?.invalidate()
        stopButton?.orderOut(nil)
        recordFrame?.close()
        let done = DispatchSemaphore(value: 0)
        _Concurrency.Task { await rec.stop(); done.signal() }
        let limit = Date().addingTimeInterval(8)
        while done.wait(timeout: .now()) != .success && Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    /// Spectacle's finishRecording.
    func finishRecording() {
        guard let rec = recorder, recording, !finishing else { return }
        finishing = true
        recordTimer?.invalidate()
        stopButton?.orderOut(nil)
        recordFrame?.close()
        recordFrame = nil
        _Concurrency.Task { @MainActor in
            await rec.stop()
            self.recorder = nil
            self.recording = false
            self.finishing = false
            guard let (file, final) = self.pendingFile else { return }
            self.pendingFile = nil
            var result: URL? = FileManager.default.fileExists(atPath: file.path) ? file : nil
            if result != nil, file != final {
                self.status = "Making the GIF…"
                self.show()
                result = await ScreenRecorder.makeGIF(from: file, to: final) ? final : nil
                try? FileManager.default.removeItem(at: file)
            }
            if let url = result {
                self.openVideo(url)
                self.status = "The recording was saved to \(url.path)"
            } else {
                self.status = rec.failure ?? "The recording could not be saved."
                self.show()
            }
        }
    }
    func openVideo(_ url: URL) {
        video = VideoModel(url: url)
        image = nil
        editing = false
        savedName = url.lastPathComponent
        show()
    }
    func closeVideo() { video?.player?.pause(); video = nil }

    func saveVideoAs() {
        guard let url = video?.url else { return }
        let panel = NSSavePanel()
        panel.directoryURL = videoFolderURL
        panel.nameFieldStringValue = url.lastPathComponent
        panel.allowedContentTypes = [UTType(filenameExtension: url.pathExtension) ?? .movie]
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
            try FileManager.default.copyItem(at: url, to: dest)
            status = "The recording was saved to \(dest.path)"
        } catch { status = error.localizedDescription }
    }
    /// Puts the file itself on the clipboard, as Finder's Copy does, so it pastes as a video into Discord, Messages, Mail or a Finder folder.
    func copyVideoFile() {
        guard let url = video?.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([url as NSURL])
        status = "The video was copied to the clipboard."
    }
    func copyVideoLocation() {
        guard let url = video?.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
        NSPasteboard.general.writeObjects([url as NSURL])
        status = "The location was copied to the clipboard."
    }
    var videoFolderURL: URL { URL(fileURLWithPath: (videoFolder as NSString).expandingTildeInPath) }
    static let videoFormats: [(id: String, name: String)] = [("mp4", "MP4/H.264"), ("gif", "GIF (compatible, but inefficient)")]

    private func showStopButton() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main ?? NSScreen.screens[0]
        let label = StopLabel()
        let panel = NSPanel(contentRect: NSRect(x: screen.visibleFrame.maxX - 250, y: screen.visibleFrame.maxY - 46, width: 240, height: 36),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.contentView = NSHostingView(rootView: StopHUD(label: label) { [weak self] in self?.finishRecording() })
        panel.orderFrontRegardless()
        stopButton = panel
        stopLabel = label
    }

    func showSettings() {
        closeOverlay()
        if settingsWindow == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = "Configure — Spectacle"
            w.appearance = NSAppearance(named: .darkAqua)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SettingsView(model: self))
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
    func openInPreview() {
        guard let file = temporaryFile() else { return }
        NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"),
                                configuration: NSWorkspace.OpenConfiguration())
    }
    func printImage() {
        guard let image = image else { return }
        let flat = flatten(image, marks)
        let view = NSImageView(frame: NSRect(x: 0, y: 0, width: 540, height: 720))
        view.image = NSImage(cgImage: flat, size: NSSize(width: flat.width, height: flat.height))
        NSPrintOperation(view: view).run()
    }
    func undo() { if let m = marks.popLast() { redo.append(m) } }
    func redoMark() { if let m = redo.popLast() { marks.append(m) } }

    /// Print Screen reaches macOS as F13. Registering a hot key needs no permission.
    /// The key combinations are Spectacle's defaults, with ⌘ standing in for Meta.
    func registerHotKeys() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            if isLockRunning() { return noErr }    // no screenshot windows over the lock screen
            let modes: [ShotMode] = [.region, .full, .active, .region, .pick]
            if id.id == 100 { Klipper.shared.onShortcut?() }
            else if id.id == 101 { Spectacle.shared.launch() }
            else if id.id == 0 { Spectacle.shared.launch() }
            else if Int(id.id) < modes.count { Spectacle.shared.capture(modes[Int(id.id)]) }
            return noErr
        }, 1, &spec, nil, nil)
        for (i, mods) in [0, shiftKey, cmdKey, cmdKey | shiftKey, cmdKey | controlKey].enumerated() {
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(kVK_F13), UInt32(mods), EventHotKeyID(signature: 0x4b444553, id: UInt32(i)),
                                             GetApplicationEventTarget(), 0, &ref)
            if result != noErr { print("Print Screen hot key \(i) unavailable:", result) }
        }
        var clipboard: EventHotKeyRef?
        let result = RegisterEventHotKey(UInt32(kVK_ANSI_V), UInt32(optionKey), EventHotKeyID(signature: 0x4b444553, id: 100),
                                         GetApplicationEventTarget(), 0, &clipboard)
        if result != noErr { print("Clipboard hot key unavailable:", result) }
        var launcher: EventHotKeyRef?
        let launchResult = RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(cmdKey | shiftKey), EventHotKeyID(signature: 0x4b444553, id: 101),
                                               GetApplicationEventTarget(), 0, &launcher)
        if launchResult != noErr { print("⌘⇧S for Spectacle unavailable:", launchResult) }
    }
}



/// A toolbar that can be picked up by its left grip or its edge and moved, like Spectacle's floating bars.
final class DragBar<V: View>: NSHostingView<V> {
    var onDrag: ((CGPoint) -> Void)?
    private var last = NSPoint.zero
    private func grabbable(_ p: NSPoint) -> Bool { p.x < 16 || p.x > bounds.width - 5 || p.y < 5 || p.y > bounds.height - 5 }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if grabbable(p) { last = e.locationInWindow; NSCursor.closedHand.set() } else { super.mouseDown(with: e) }
    }
    override func mouseDragged(with e: NSEvent) {
        guard grabbable(convert(e.locationInWindow, from: nil)) || last != .zero else { return super.mouseDragged(with: e) }
        let d = CGPoint(x: e.locationInWindow.x - last.x, y: e.locationInWindow.y - last.y)
        last = e.locationInWindow
        frame.origin.x += d.x; frame.origin.y += d.y
        onDrag?(d)
    }
    override func mouseUp(with e: NSEvent) { last = .zero; super.mouseUp(with: e) }
    override func resetCursorRects() { addCursorRect(NSRect(x: 0, y: 0, width: 16, height: bounds.height), cursor: .openHand) }
}

extension Notification.Name { static let spectacleWindowChanged = Notification.Name("kde.spectacle.window") }
