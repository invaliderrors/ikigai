import CoreGraphics
import Foundation
import IkigaiCore
import IkigaiRender
import ImageIO
import Observation

/// One Studio window's working copy of a scene. Edits show at once; saving happens on its own
/// half a second after the last change, and a save that wouldn't load is never written.
@MainActor @Observable final class StudioModel {
    let wallpaperID: UUID
    private(set) var document: SceneDocument
    /// Index into `document.layers` (back to front).
    var selection: Int? {
        didSet { if painting, selection != oldValue { loadMask() } }
    }
    private(set) var status = "Saved"
    private(set) var preview: SceneHost?
    private(set) var history = EditHistory<SceneDocument>()

    /// Which time of day the canvas shows. Not saved: the desktop always follows the clock.
    enum TimePreview: String, CaseIterable { case now = "Now", day = "Day", night = "Night" }
    var timePreview = TimePreview.now {
        didSet { applyTimePreview() }
    }

    // Mask painting
    private(set) var painting = false
    var erasing = false
    /// Brush radius as a fraction of the canvas width.
    var brushSize = 0.04
    /// The mask being painted, redrawn as the brush moves; shown tinted over the canvas.
    private(set) var maskImage: CGImage?
    @ObservationIgnored private var maskCanvas: MaskCanvas?
    @ObservationIgnored private var lastBrushPoint: CGPoint?
    /// Masks painted in this window; ones the scene no longer uses are deleted when it closes.
    @ObservationIgnored private var paintedMasks: Set<String> = []

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var rebuildTask: Task<Void, Never>?
    private var app: AppModel { AppModel.shared }

    init?(wallpaperID: UUID) {
        guard let wallpaper = AppModel.shared.wallpaper(id: wallpaperID), wallpaper.manifest.kind == .scene,
              let document = try? AppModel.shared.library.scene(of: wallpaper) else { return nil }
        self.wallpaperID = wallpaperID
        self.document = document
        selection = document.layers.indices.last
        rebuildPreview()
    }

    var wallpaper: InstalledWallpaper? { app.wallpaper(id: wallpaperID) }

    var selectedLayer: SceneDocument.Layer? {
        selection.flatMap { document.layers.indices.contains($0) ? document.layers[$0] : nil }
    }

    // MARK: Editing

    func edit(_ change: (inout SceneDocument) -> Void) {
        let before = document
        change(&document)
        guard document != before else { return }
        history.record(before: before)
        applyToPreview()
        scheduleSave()
    }

    // MARK: Undo and redo

    func undo() {
        guard let previous = history.undo(from: document) else { return }
        restore(previous)
    }

    func redo() {
        guard let next = history.redo(from: document) else { return }
        restore(next)
    }

    /// Images added to the scene's folder stay there after an undo; they're small, and redo needs them.
    private func restore(_ state: SceneDocument) {
        document = state
        if let selection, selection >= document.layers.count { self.selection = document.layers.indices.last }
        if painting { loadMask() }
        applyToPreview()
        scheduleSave()
    }

    /// Plays an effect on the selected layer without changing the scene; nil puts the scene's own back.
    func tryEffect(_ effect: SceneDocument.Effect?) {
        guard let selection else { return }
        if let effect { preview?.tryEffect(effect, onLayer: selection) } else if let resolved { _ = preview?.applyLive(resolved) }
    }

    // MARK: Painting masks

    /// Starts painting the selected layer's mask. `aspect` is the canvas's width over height, so a round
    /// brush stays round on screen.
    func beginPainting(aspect: CGFloat) {
        guard selectedLayer.map({ $0.effect != .none }) == true else { return }
        maskAspect = aspect
        painting = true
        loadMask()
    }

    func endPainting() {
        painting = false
        maskCanvas = nil
        maskImage = nil
    }

    @ObservationIgnored private var maskAspect: CGFloat = 16 / 10

    /// Starts from the layer's mask file when it has one, otherwise from nothing (no motion until painted).
    private func loadMask() {
        guard let layer = selectedLayer, let folder = wallpaper?.entryURL.deletingLastPathComponent() else { return endPainting() }
        let existing = layer.mask.flatMap { name in
            CGImageSourceCreateWithURL(folder.appending(path: name) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        let width = 1280
        maskCanvas = MaskCanvas(width: width, height: max(Int((CGFloat(width) / maskAspect).rounded()), 1), from: existing)
        maskImage = maskCanvas?.image
    }

    /// One step of a brush stroke, at a point of the layer's picture (0...1, origin top-left).
    func paint(at point: CGPoint, radius: CGFloat) {
        guard let maskCanvas else { return }
        if let last = lastBrushPoint {
            maskCanvas.stroke(from: last, to: point, radius: radius, erase: erasing)
        } else {
            maskCanvas.dab(at: point, radius: radius, erase: erasing)
        }
        lastBrushPoint = point
        maskImage = maskCanvas.image
    }

    /// Saves the stroke as a new mask file, so undo can go back to the previous one.
    func endStroke() {
        lastBrushPoint = nil
        guard let maskCanvas, let wallpaper, let layer = selectedLayer else { return }
        let stem = (layer.image as NSString).deletingPathExtension
        let temporary = FileManager.default.temporaryDirectory.appending(path: "ikigai-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
            let file = temporary.appending(path: "\(stem)-mask.png")
            try maskCanvas.writePNG(to: file)
            let name = try app.library.addImage(file, to: wallpaper)
            paintedMasks.insert(name)
            editSelectedLayer { $0.mask = name }
        } catch {
            app.alert = AppModel.message(for: error, item: "the mask")
        }
    }

    /// Deletes masks painted in this window that the saved scene doesn't use (strokes since undone, and
    /// every stroke but the last). Call after the final save.
    func discardUnusedMasks() {
        guard let folder = wallpaper?.entryURL.deletingLastPathComponent() else { return }
        let used = Set(document.layers.flatMap { [$0.image] + ($0.mask.map { [$0] } ?? []) })
        for name in paintedMasks.subtracting(used) { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
        paintedMasks = []
    }

    func editSelectedLayer(_ change: (inout SceneDocument.Layer) -> Void) {
        guard let selection, document.layers.indices.contains(selection) else { return }
        edit { change(&$0.layers[selection]) }
    }

    /// Adds pictures as new layers on top.
    func addLayers(_ images: [URL]) {
        guard let wallpaper else { return }
        for image in images {
            do {
                let name = try app.library.addImage(image, to: wallpaper)
                edit { $0.layers.append(SceneDocument.Layer(image: name)) }
                selection = document.layers.count - 1
            } catch {
                app.alert = AppModel.message(for: error, item: image.lastPathComponent)
            }
        }
    }

    /// Swaps the selected layer's picture, keeping its depth, motion, mask and placement. The old file stays
    /// in the scene's folder so undo can bring it back.
    func replacePicture(_ image: URL) {
        guard let wallpaper else { return }
        do {
            let name = try app.library.addImage(image, to: wallpaper)
            editSelectedLayer { $0.image = name }
        } catch {
            app.alert = AppModel.message(for: error, item: image.lastPathComponent)
        }
    }

    /// Uses a picture as the selected layer's mask: white is full effect, black none.
    func setMask(_ image: URL?) {
        guard let wallpaper else { return }
        defer { if painting { loadMask() } }  // paint on from the new mask
        guard let image else { return editSelectedLayer { $0.mask = nil } }
        do {
            let name = try app.library.addImage(image, to: wallpaper)
            editSelectedLayer { $0.mask = name }
        } catch {
            app.alert = AppModel.message(for: error, item: image.lastPathComponent)
        }
    }

    func removeSelectedLayer() {
        guard let selection, document.layers.count > 1 else { return }  // a scene keeps at least one layer
        edit { $0.layers.remove(at: selection) }
        self.selection = min(selection, document.layers.count - 1)
    }

    func moveLayer(from source: Int, to destination: Int) {
        guard source != destination, document.layers.indices.contains(source), document.layers.indices.contains(destination) else { return }
        edit { $0.layers.move(fromOffsets: [source], toOffset: destination > source ? destination + 1 : destination) }
        selection = destination
    }

    // MARK: Preview and saving

    private var resolved: SceneDocument.Resolved? {
        guard let wallpaper else { return nil }
        return try? SceneDocument.resolve(document, folder: wallpaper.entryURL.deletingLastPathComponent(), package: wallpaper.packageURL)
    }

    /// Cheap edits change the running preview in place; ones that need new textures rebuild it once the
    /// sliders settle, so dragging blur doesn't rebuild on every step.
    private func applyToPreview() {
        guard let resolved else { return }
        if preview?.applyLive(resolved) == true { return }
        rebuildTask?.cancel()
        rebuildTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            rebuildPreview()
        }
    }

    private func rebuildPreview() {
        guard let resolved, let host = SceneHost(scene: resolved) else { return }
        host.setPlaying(true)
        preview = host
        applyTimePreview()
    }

    private func applyTimePreview() {
        let daylight: Double? = switch timePreview { case .now: nil; case .day: 1; case .night: 0 }
        preview?.previewDaylight(daylight)
    }

    private func scheduleSave() {
        status = "Editing…"
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    func save() {
        guard let wallpaper else { return }
        do {
            try app.library.saveScene(document, to: wallpaper)
            status = "Saved"
            app.sceneSaved(wallpaper)
        } catch {
            status = "Not saved: \(error.localizedDescription)"
        }
    }

    /// Saves anything pending right away (the window is closing).
    func flush() {
        guard saveTask != nil, status != "Saved" else { return }
        saveTask?.cancel()
        save()
    }
}
