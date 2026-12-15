import IkigaiCore
import IkigaiRender
import SwiftUI

/// New Scene from Template: pick a layered scene, then fill its layers with your own pictures in the Studio.
struct TemplatePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var templates: [Template] = []
    @State private var selection: URL?
    @State private var creating = false
    private var app = AppModel.shared

    struct Template: Identifiable, Sendable {
        let folder: URL
        let summary: String
        let still: CGImage?
        var id: URL { folder }
        var name: String { folder.lastPathComponent }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Start from a template").marquee(34).foregroundStyle(Theme.screen)
                Text("Every layer is a slot for your own picture. In the Studio, right-click a layer and choose Replace Picture.")
                    .font(.system(size: 13)).foregroundStyle(Theme.screen2)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 3), spacing: 16) {
                ForEach(templates) { template in
                    Button { selection = template.folder } label: { card(template) }
                        .buttonStyle(.plain)
                        .simultaneousGesture(TapGesture(count: 2).onEnded { Task { await use(template.folder) } })
                        .accessibilityLabel(template.name)
                        .accessibilityValue(template.summary)
                        .accessibilityAddTraits(selection == template.folder ? .isSelected : [])
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Use Template") { if let selection { Task { await use(selection) } } }
                    .buttonStyle(PrimaryButtonStyle(large: true))
                    .disabled(selection == nil || creating)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 860)
        .background(Theme.house2)
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    private func card(_ template: Template) -> some View {
        let selected = selection == template.folder
        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                Theme.house3
                if let still = template.still { Image(decorative: still, scale: 1).resizable().scaledToFill() }
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Theme.tungsten : Theme.line, lineWidth: selected ? 2 : 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(template.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(selected ? Theme.tungsten : Theme.screen)
                Text(template.summary).font(.system(size: 11.5)).foregroundStyle(Theme.screen3)
            }
        }
        .contentShape(.rect)
    }

    /// Reads the bundled templates and draws their stills off the main thread.
    private func load() async {
        templates = await Task.detached {
            guard let root = Bundle.main.url(forResource: "Templates", withExtension: nil),
                  let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
            return folders.filter(\.hasDirectoryPath).sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { folder in
                guard let scene = try? SceneDocument.load(entry: folder.appending(path: "scene.json"), package: folder) else { return nil }
                return Template(folder: folder, summary: Self.summary(of: scene),
                                still: try? Thumbnailer.sceneStill(scene, size: CGSize(width: 480, height: 300)))
            }
        }.value
        selection = selection ?? templates.first?.folder
    }

    /// "4 layers · Sway · Dust": what's in it, read from the scene itself.
    nonisolated private static func summary(of scene: SceneDocument.Resolved) -> String {
        var parts = ["\(scene.layers.count) layers"]
        var effects: [SceneDocument.Effect] = []
        for layer in scene.layers where layer.effect != .none && !effects.contains(layer.effect) { effects.append(layer.effect) }
        parts += effects.map(\.title)
        if scene.particles > 0 { parts.append(scene.particleStyle.rawValue.capitalized) }
        return parts.joined(separator: " · ")
    }

    private func use(_ folder: URL) async {
        guard !creating else { return }
        creating = true
        guard let id = await app.createScene(fromTemplate: folder) else { creating = false; return }
        dismiss()
        openWindow(id: WindowID.studio, value: id)
    }
}
