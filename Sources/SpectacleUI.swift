import AppKit
import SwiftUI

func setting<T>(_ key: String, _ fallback: T) -> T { store.object(forKey: "shot.\(key)") as? T ?? fallback }
func keep(_ key: String, _ value: Any) { store.set(value, forKey: "shot.\(key)") }

// MARK: - Shared menus. Every button carries its name.

struct NamedMenu<C: View>: View {
    let icon: String, title: String
    @ViewBuilder let content: () -> C
    var body: some View {
        Menu { content() } label: {
            HStack(spacing: 5) {
                Image(nsImage: breeze(icon)).renderingMode(.template)
                Text(title).fixedSize()
                Image(systemName: "chevron.down").font(.system(size: 9))
            }
            .foregroundColor(cText)
            .padding(.horizontal, 6)
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct NewScreenshotMenu: View {
    let model: Spectacle
    var body: some View {
        NamedMenu(icon: "camera-photo", title: "New Screenshot") {
            ForEach(ShotMode.allCases, id: \.self) { mode in
                Button(mode.shortcut.isEmpty ? mode.rawValue : "\(mode.rawValue)   \(mode.shortcut)") {
                    model.closeOverlay()
                    model.capture(mode)
                }
            }
        }
    }
}
struct NewRecordingMenu: View {
    @ObservedObject var model: Spectacle
    var body: some View {
        NamedMenu(icon: "camera-video", title: "New Recording") {
            if model.recording { Button("Finish recording") { model.finishRecording() } }
            else { ForEach(RecordMode.allCases, id: \.self) { mode in Button(mode.rawValue) { model.startRecording(mode) } } }
        }
    }
}
struct OptionsMenu: View {
    @ObservedObject var model: Spectacle
    var body: some View {
        NamedMenu(icon: "configure", title: "Options") {
            Section("Screenshot Settings") {
                Toggle("Include mouse pointer", isOn: $model.pointer)
                Toggle("Include window shadow", isOn: $model.shadow)
                Toggle("Quit after manual Save or Copy", isOn: $model.quitAfter)
                Picker("Delay", selection: $model.delay) {
                    ForEach([0, 1, 2, 3, 5, 10, 30, 60], id: \.self) { Text($0 == 0 ? "No Delay" : "\($0) seconds").tag($0) }
                }
            }
            Section("Recording Settings") {
                Toggle("Include mouse pointer", isOn: $model.videoPointer)
                Toggle("Record system audio", isOn: $model.videoSystemAudio).disabled(model.videoFormat == "gif")
                Toggle("Record microphone", isOn: $model.videoMicrophone).disabled(model.videoFormat == "gif")
            }
            Button("Configure Spectacle…") { model.showSettings() }
            Button("Help") { NSWorkspace.shared.open(URL(string: "https://docs.kde.org/stable_kf6/en/spectacle/spectacle/")!) }
        }
    }
}

// MARK: - The capture overlay's toolbars (Spectacle's FloatingToolBar)

/// Window colour at 95%, a 20% outline, 3pt corners and 4pt padding.
struct BarFrame<Content: View>: View {
    let content: Content
    init(@ViewBuilder _ content: () -> Content) { self.content = content() }
    var body: some View {
        HStack(spacing: 2) {
            VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in HStack(spacing: 3) { Circle().frame(width: 2.5, height: 2.5); Circle().frame(width: 2.5, height: 2.5) } } }
                .foregroundColor(cText.opacity(0.45)).frame(width: 8)
            content
        }
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: kWindow).opacity(0.95)))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.white.opacity(0.2)))
            .foregroundColor(cText)
            .font(.system(size: 13.33))
            .fixedSize()
    }
}
struct SizeText: View {
    let text: String
    var body: some View { Text(text).monospacedDigit().padding(.horizontal, 6).frame(height: 30).fixedSize() }
}
struct BarSeparator: View { var body: some View { cFrame.frame(width: 1, height: 22).padding(.horizontal, 2) } }

/// The size, Accept, Cancel, Save, Save As, Copy, Extract Text and Export. In the main toolbar only
/// Accept and Cancel carry text; in the finalizer toolbar beside the selection every button does.
struct ActionsRow: View {
    @ObservedObject var model: Spectacle
    let size: String
    let textOnAll: Bool
    var body: some View {
        HStack(spacing: 4) {
            SizeText(text: size)
            ToolButton(icon: "dialog-ok", title: "Accept") { model.overlayDone(.accept) }
            ToolButton(icon: "dialog-cancel", title: "Cancel") { model.overlayDone(.cancel) }
            ToolButton(icon: "document-save", title: textOnAll ? "Save" : "", help: "Save") { model.overlayDone(.save) }
            ToolButton(icon: "document-save-as", title: textOnAll ? "Save As…" : "", help: "Save As…") { model.overlayDone(.saveAs) }
            ToolButton(icon: "edit-copy", title: textOnAll ? "Copy" : "", help: "Copy") { model.overlayDone(.copy) }
            ToolButton(icon: "document-scan", title: textOnAll ? "Extract Text" : "", help: "Extract Text") { model.overlayDone(.text) }
            NamedMenu(icon: "document-share", title: "Export") {
                Button("Open Default Screenshots Folder") { model.closeOverlay(); model.openFolder() }
                Button("Open in Preview") { model.overlayDone(.preview) }
            }
        }
    }
}
struct MenusRow: View {
    @ObservedObject var model: Spectacle
    var body: some View {
        HStack(spacing: 4) {
            NewScreenshotMenu(model: model)
            NewRecordingMenu(model: model)
            OptionsMenu(model: model)
        }
    }
}
/// Bottom of the screen. With nothing selected it holds the actions as well as the menus.
struct OverlayMainBar: View {
    @ObservedObject var model: Spectacle
    let size: String
    let full: Bool
    var body: some View {
        BarFrame {
            HStack(spacing: 4) {
                if full { ActionsRow(model: model, size: size, textOnAll: false); BarSeparator() }
                MenusRow(model: model)
            }
        }
    }
}
/// Next to the selection.
struct OverlayFinalBar: View {
    @ObservedObject var model: Spectacle
    let size: String
    var body: some View { BarFrame { ActionsRow(model: model, size: size, textOnAll: true) } }
}
/// The drawing tools, with the options of the chosen tool underneath.
struct OverlayAnnotationBar: View {
    @ObservedObject var model: Spectacle
    static let tools: [(Tool, String)] = [
        (.freehand, "Freehand"), (.highlight, "Highlighter"), (.line, "Line"), (.arrow, "Arrow"), (.rectangle, "Rectangle"),
        (.ellipse, "Ellipse"), (.pixelate, "Pixelate"), (.blur, "Blur"), (.text, "Text"), (.number, "Number"),
    ]
    var body: some View {
        BarFrame {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    ToolButton(icon: "edit-undo", help: "Undo") { model.undo() }.disabled(model.marks.isEmpty)
                    ToolButton(icon: "edit-redo", help: "Redo") { model.redoMark() }.disabled(model.redo.isEmpty)
                    BarSeparator()
                    ToolButton(icon: "transform-crop", help: "Crop", on: model.overlayTool == nil) { model.overlayTool = nil }
                    ForEach(Self.tools, id: \.0) { entry in
                        ToolButton(icon: entry.0.rawValue, help: entry.1, on: model.overlayTool == entry.0) { model.overlayTool = entry.0; model.tool = entry.0 }
                    }
                }
                if let t = model.overlayTool {
                    cFrame.frame(height: 1)
                    ToolOptionsRow(model: model, tool: t)
                }
            }
        }
    }
}
/// Only the settings that apply to the chosen tool.
struct ToolOptionsRow: View {
    @ObservedObject var model: Spectacle
    let tool: Tool
    var body: some View {
        let t = tool
        HStack(spacing: 12) {
            if [.freehand, .highlight, .line, .arrow, .rectangle, .ellipse].contains(t) {
                Stepper("Stroke width: \(Int(model.width))", value: $model.width, in: 1...30).fixedSize()
            }
            if ![.blur, .pixelate, .crop].contains(t) { ColorPicker("Color:", selection: $model.color).fixedSize() }
            if t == .rectangle || t == .ellipse {
                Toggle("Fill", isOn: $model.fillShapes)
                ColorPicker("", selection: $model.fillColor).labelsHidden().fixedSize()
            }
            if t == .text || t == .number { Stepper("Font size: \(Int(model.fontSize))", value: $model.fontSize, in: 8...96).fixedSize() }
            if t == .blur || t == .pixelate { Stepper("Strength: \(Int(model.strength))", value: $model.strength, in: 2...60).fixedSize() }
            if ![.highlight, .blur, .pixelate, .crop].contains(t) { Toggle("Shadow", isOn: $model.markShadow) }
        }.padding(.horizontal, 4).frame(height: 30)
    }
}

// MARK: - Save As options

final class SaveOptions: ObservableObject {
    @Published var format: String
    @Published var quality: Double
    init(format: String, quality: Double) { self.format = format; self.quality = quality }
}
struct SaveAccessory: View {
    @ObservedObject var options: SaveOptions
    let formatChanged: (String) -> Void
    var body: some View {
        VStack(spacing: 8) {
            Picker("Format:", selection: $options.format) {
                ForEach(Spectacle.formats, id: \.self) { Text($0.uppercased()).tag($0) }
            }.onChange(of: options.format) { f in formatChanged(f) }
            HStack {
                Slider(value: $options.quality, in: 1...100) { Text("Compression Quality:") }
                Text("\(Int(options.quality))%").frame(width: 44)
            }.disabled(!["jpg", "heic"].contains(options.format))
        }.padding(12)
    }
}

// MARK: - Configure Spectacle

final class Page: ObservableObject { @Published var index = 0 }
struct SettingsView: View {
    @ObservedObject var model: Spectacle
    @ObservedObject var page = Page()
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(Array(["General", "Image Saving", "Video Saving", "Shortcuts"].enumerated()), id: \.0) { i, name in
                    ToolButton(icon: ["configure", "document-save", "camera-video", "edit-select"][i], title: name, on: page.index == i) { page.index = i }
                }
            }
            if page.index == 0 { general } else if page.index == 1 { saving } else if page.index == 2 { videoSaving } else { shortcuts }
        }
        .padding(12)
        .frame(width: 640, height: 520)
        .foregroundColor(cText)
        .background(Color(nsColor: kWindow))
        .tint(cBlue)
    }
    var general: some View {
        Form {
            Picker("When launching Spectacle:", selection: $model.launchAction) {
                Text("Take rectangular screenshot").tag(0)
                Text("Take full screen screenshot").tag(1)
                Text("Use last-used capture mode").tag(2)
                Text("Do not take a screenshot automatically").tag(3)
            }
            Toggle("Save file to default folder", isOn: $model.autoSave)
            Picker("After taking a screenshot:", selection: $model.clipboardAction) {
                Text("Do not copy anything").tag(0)
                Text("Copy image to clipboard").tag(1)
                Text("Copy file location to clipboard").tag(2)
            }
            Section("While Spectacle is running") {
                Picker("Press screenshot key to:", selection: $model.printKeyAction) {
                    Text("Take a new Screenshot").tag(0)
                    Text("Return focus to Spectacle").tag(1)
                }
            }
            Section("Rectangular Region Selection") {
                Toggle("Use light background", isOn: $model.lightMask)
                Toggle("Accept on click-and-release", isOn: $model.releaseToAccept)
                Picker("Show magnifier:", selection: $model.magnifier) {
                    Text("Never").tag(0)
                    Text("Always").tag(1)
                    Text("While holding Shift").tag(2)
                }
                Picker("Remember selected area:", selection: $model.rememberArea) {
                    Text("Never").tag(0)
                    Text("Always").tag(1)
                    Text("Until Spectacle is closed").tag(2)
                }
            }
            Section("Text Recognition (OCR)") {
                Toggle("Close after extraction (skips auto-save)", isOn: $model.closeAfterText)
            }
        }.formStyle(.grouped)
    }
    var saving: some View {
        Form {
            HStack {
                TextField("Save Location:", text: $model.saveFolder)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK, let url = panel.url { model.saveFolder = url.path }
                }
            }
            HStack {
                Slider(value: $model.quality, in: 0...100) { Text("Compression Quality:") }
                Text("\(Int(model.quality))%").frame(width: 44)
            }
            Text("For lossy image formats like JPEG").font(.system(size: 11)).foregroundColor(cDim)
            TextField("Filename:", text: $model.template)
            Picker("Format:", selection: $model.format) {
                ForEach(Spectacle.formats, id: \.self) { Text($0.uppercased()).tag($0) }
            }
            Text("Preview: \(model.preview)")
            Text("Placeholders: <yyyy> <yy> <MM> <dd> <HH> <mm> <ss> and %d for a number")
                .font(.system(size: 11)).foregroundColor(cDim)
        }.formStyle(.grouped)
    }
    var videoSaving: some View {
        Form {
            HStack {
                TextField("Save Location:", text: $model.videoFolder)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.canCreateDirectories = true
                    if panel.runModal() == .OK, let url = panel.url { model.videoFolder = url.path }
                }
            }
            TextField("Filename:", text: $model.videoTemplate)
            Picker("Format:", selection: $model.videoFormat) {
                ForEach(Spectacle.videoFormats, id: \.id) { Text($0.name).tag($0.id) }
            }
            Text("Preview: \(Spectacle.fileName(model.videoTemplate, date: Date(), format: model.videoFormat, in: model.videoFolderURL))")
            Text("Placeholders: <yyyy> <yy> <MM> <dd> <HH> <mm> <ss> and %d for a number")
                .font(.system(size: 11)).foregroundColor(cDim)
            if model.videoFormat == "gif" { Text("The selected video format does not support audio.").foregroundColor(cDim) }
        }.formStyle(.grouped)
    }
    var shortcuts: some View {
        Form {
            ForEach([("Launch Spectacle", "Print"), ("Capture Entire Desktop", "⇧Print"), ("Capture Active Window", "⌘Print"),
                     ("Capture Rectangular Region", "⌘⇧Print"), ("Capture Window Under Cursor", "⌘⌃Print")], id: \.0) { row in
                HStack { Text(row.0); Spacer(); Text(row.1).foregroundColor(cDim) }
            }
        }.formStyle(.grouped)
    }
}

// MARK: - Main window

struct SpectacleView: View {
    @ObservedObject var model: Spectacle
    var body: some View {
        VStack(spacing: 0) {
            if model.video != nil { videoViewer } else if model.image == nil { launcher } else { viewer }
        }
        .frame(minWidth: 860, minHeight: 640)
        .background(Color(nsColor: kWindow))
        .foregroundColor(cText)
        .font(.system(size: 13.33))
        .tint(cBlue)
    }

    // Shown when there is nothing to look at yet: Spectacle's DialogPage, with its Screenshot and Recording tabs.
    var launcher: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                modeTab("camera-photo", "Screenshot", recording: false)
                modeTab("camera-video", "Recording", recording: true)
            }
            cFrame.frame(height: 1)
            if !model.status.isEmpty {
                Text(model.status).font(.system(size: 12)).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(cBlue.opacity(0.2))
            }
            HStack(alignment: .top, spacing: 32) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.recordTab ? "Make a Recording:" : "Take a Screenshot:").font(.system(size: 16)).padding(.bottom, 2)
                    if model.recordTab {
                        ForEach(RecordMode.allCases, id: \.self) { mode in
                            Button { model.startRecording(mode) } label: { Text(mode.rawValue).frame(maxWidth: .infinity) }.controlSize(.large)
                        }
                    } else {
                        ForEach(ShotMode.allCases, id: \.self) { mode in
                            Button { model.capture(mode) } label: { Text(mode.rawValue).frame(maxWidth: .infinity) }
                                .controlSize(.large).help(mode.shortcut)
                        }
                    }
                }.frame(width: 210)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Options").font(.system(size: 16)).padding(.bottom, 2)
                    if model.recordTab { recordingOptions } else { screenshotOptions }
                    HStack(spacing: 6) {
                        Button { model.showSettings() } label: { Label { Text("Configure Spectacle…") } icon: { Image(nsImage: breeze("configure")) } }
                        Button { NSWorkspace.shared.open(URL(string: "https://docs.kde.org/stable_kf6/en/spectacle/spectacle/")!) } label: {
                            Label { Text("Help") } icon: { Image(nsImage: breeze("help-contents")) }
                        }
                    }.padding(.top, 6)
                }
            }
            .padding(16)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    func modeTab(_ icon: String, _ title: String, recording: Bool) -> some View {
        let on = model.recordTab == recording
        return Button { model.recordTab = recording } label: {
            VStack(spacing: 3) {
                Image(nsImage: breeze(icon)).resizable().frame(width: 22, height: 22)
                Text(title)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(cBlue.opacity(on ? 0.2 : 0))
            .overlay(alignment: .bottom) { cBlue.frame(height: 2).opacity(on ? 1 : 0) }
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var screenshotOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Include mouse pointer", isOn: $model.pointer).help("Show the mouse cursor in the screenshot image.")
            Toggle("Include window shadow", isOn: $model.shadow).help("Show the window shadow when taking a screenshot of a window.")
            Toggle("Quit after manual Save or Copy", isOn: $model.quitAfter).help("Quit Spectacle after manually saving or copying the image.")
            HStack {
                Text("Delay:")
                Stepper(model.delay == 0 ? "No Delay" : "\(model.delay) second\(model.delay == 1 ? "" : "s")", value: $model.delay, in: 0...99)
            }
        }
    }
    var recordingOptions: some View {
        let audio = model.videoFormat != "gif"
        return VStack(alignment: .leading, spacing: 6) {
            Toggle("Include mouse pointer", isOn: $model.videoPointer).help("Show the mouse cursor in the screen recording.")
            Toggle("Record system audio", isOn: $model.videoSystemAudio).disabled(!audio)
                .help("Include the audio that is currently playing on the system in the recording.")
            Toggle("Record microphone", isOn: $model.videoMicrophone).disabled(!audio)
                .help("Include audio from the default microphone in the recording.")
            if !audio {
                Text("The selected video format does not support audio.").font(.system(size: 12)).padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading).background(cBlue.opacity(0.2))
            }
        }
    }

    // A finished recording: Spectacle's viewer in video mode (no annotation tools, Save As with its text, Copy Location).
    var videoViewer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                ToolButton(icon: "document-save-as", title: "Save As…") { model.saveVideoAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
                ToolButton(icon: "edit-copy", title: "Copy Video") { model.copyVideoFile() }.keyboardShortcut("c", modifiers: .command)
                ToolButton(icon: "edit-copy", title: "Copy Location") { model.copyVideoLocation() }
                NamedMenu(icon: "document-share", title: "Export") {
                    Button("Open Default Screencasts Folder") { NSWorkspace.shared.open(model.videoFolderURL) }
                    Button("Show in Finder") { if let u = model.video?.url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
                    Button("Open in Default Player") { if let u = model.video?.url { NSWorkspace.shared.open(u) } }
                }
                cFrame.frame(width: 1, height: 22).padding(.horizontal, 4)
                NewScreenshotMenu(model: model)
                NewRecordingMenu(model: model)
                OptionsMenu(model: model)
                Spacer(minLength: 0)
            }.padding(5)
            cFrame.frame(height: 1)
            if let video = model.video { RecordingPage(model: model, video: video) }
            if !model.status.isEmpty {
                Text(model.status).font(.system(size: 12)).padding(6).frame(maxWidth: .infinity, alignment: .leading).background(cBlue.opacity(0.2))
            }
        }
    }

    var viewer: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    ToolButton(icon: "document-save", title: "Save") { model.saveManually() }.keyboardShortcut("s")
                    ToolButton(icon: "document-save-as", title: "Save As…") { model.saveAs() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    ToolButton(icon: "edit-copy", title: "Copy") { model.copyImage() }.keyboardShortcut("c")
                    ToolButton(icon: "edit-copy", title: "Copy Location") { model.copyLocation() }
                    ToolButton(icon: "document-scan", title: "Extract Text") { model.extractText() }
                    NamedMenu(icon: "document-share", title: "Export") {
                        Button("Open Default Screenshots Folder") { model.openFolder() }
                        Button("Print…") { model.printImage() }
                        Button("Open in Preview") { model.openInPreview() }
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 2) {
                    ToolButton(icon: "edit-image", title: "Edit…", on: model.editing) { model.editing.toggle() }
                    if model.editing {
                        ToolButton(icon: "edit-undo", title: "Undo") { model.undo() }.disabled(model.marks.isEmpty).keyboardShortcut("z")
                        ToolButton(icon: "edit-redo", title: "Redo") { model.redoMark() }.disabled(model.redo.isEmpty).keyboardShortcut("z", modifiers: [.command, .shift])
                    }
                    cFrame.frame(width: 1, height: 22).padding(.horizontal, 4)
                    NewScreenshotMenu(model: model)
                    NewRecordingMenu(model: model)
                    OptionsMenu(model: model)
                    Spacer(minLength: 0)
                }
            }
            .padding(5)
            cFrame.frame(height: 1)
            HStack(spacing: 0) {
                if model.editing {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Tool.allCases, id: \.self) { t in
                            ToolButton(icon: t.rawValue, title: t.title, on: model.tool == t) { model.tool = t }
                        }
                        Spacer()
                    }.padding(5)
                    cFrame.frame(width: 1)
                }
                Canvas(model: model, marks: model.marks.count)
            }
            if model.editing {
                cFrame.frame(height: 1)
                toolOptions.padding(6)
            }
            if !model.status.isEmpty {
                Text(model.status).font(.system(size: 12)).padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(cBlue.opacity(0.2))
            }
        }
    }

    // Only the settings that apply to the chosen tool.
    var toolOptions: some View {
        let t = model.tool
        return HStack(spacing: 14) {
            if [.freehand, .highlight, .line, .arrow, .rectangle, .ellipse].contains(t) {
                Stepper("Stroke width: \(Int(model.width))", value: $model.width, in: 1...30).fixedSize()
            }
            if ![.blur, .pixelate, .crop].contains(t) { ColorPicker("Color:", selection: $model.color).fixedSize() }
            if t == .rectangle || t == .ellipse {
                Toggle("Fill", isOn: $model.fillShapes)
                ColorPicker("Fill color:", selection: $model.fillColor).fixedSize()
            }
            if t == .text || t == .number { Stepper("Font size: \(Int(model.fontSize))", value: $model.fontSize, in: 8...96).fixedSize() }
            if t == .blur || t == .pixelate { Stepper("Strength: \(Int(model.strength))", value: $model.strength, in: 2...60).fixedSize() }
            if ![.highlight, .blur, .pixelate, .crop].contains(t) { Toggle("Shadow", isOn: $model.markShadow) }
            if t == .crop { Text("Drag over the area to keep.") }
            Spacer()
        }
    }
}
