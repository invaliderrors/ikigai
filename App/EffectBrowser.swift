import IkigaiCore
import SwiftUI

/// Choosing a layer's motion: a tile per effect with a small drawing of how it moves. Hovering a tile plays
/// that effect on the layer at full size on the canvas (effects are a few pixels of movement, invisible in a
/// thumbnail); clicking applies it.
struct EffectBrowser: View {
    let studio: StudioModel
    let current: SceneDocument.Effect
    @State private var hovered: SceneDocument.Effect?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Motion")
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(SceneDocument.Effect.allCases, id: \.self) { effect in
                    Button { studio.editSelectedLayer { $0.effect = effect } } label: {
                        EffectTile(effect: effect, selected: effect == current, hovered: effect == hovered)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(effect.title)
                    .accessibilityHint(effect.summary)
                    .accessibilityAddTraits(effect == current ? .isSelected : [])
                    .onHover { inside in
                        if inside {
                            hovered = effect
                            studio.tryEffect(effect)
                        } else if hovered == effect {
                            hovered = nil
                            studio.tryEffect(nil)
                        }
                    }
                }
            }
            // Two lines always, so the inspector doesn't jump as the pointer moves between tiles.
            Text((hovered ?? current).summary)
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.screen3)
                .lineLimit(2, reservesSpace: true)
        }
        .onDisappear { if hovered != nil { studio.tryEffect(nil) } }
    }
}

private struct EffectTile: View {
    let effect: SceneDocument.Effect
    let selected: Bool
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 4) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || effect == .none)) { timeline in
                let t = reduceMotion ? 1.0 : timeline.date.timeIntervalSinceReferenceDate
                Canvas { context, size in
                    EffectGlyph.draw(effect, in: &context, size: size, time: t,
                                     colour: selected ? Theme.tungsten : Theme.screen2)
                }
            }
            .frame(height: 34)
            .clipped()  // Canvas draws past its bounds; scroll's clouds wrap at the tile's edges
            Text(effect.title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.tungsten : Theme.screen)
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(selected ? Theme.tungstenTint : Theme.house3, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Theme.tungsten.opacity(0.45) : hovered ? Theme.screen3 : Theme.line))
        .contentShape(.rect)
    }
}

/// Line drawings of each effect's movement, echoing what the shader does.
private enum EffectGlyph {
    static func draw(_ effect: SceneDocument.Effect, in context: inout GraphicsContext, size: CGSize, time t: Double, colour: Color) {
        let w = size.width, h = size.height, mid = w / 2
        var path = Path()
        switch effect {
        case .none:  // a horizon and a sun: a picture that holds still
            path.move(to: CGPoint(x: mid - 26, y: h - 8)); path.addLine(to: CGPoint(x: mid + 26, y: h - 8))
            path.addEllipse(in: CGRect(x: mid - 5, y: h - 24, width: 10, height: 10))
        case .sway:  // stems fixed at the bottom, tips swinging
            for i in 0..<5 {
                let x = mid - 20 + CGFloat(i) * 10
                let tip = CGPoint(x: x + sin(t * 1.3 + Double(i) * 0.7) * 6, y: 4)
                path.move(to: CGPoint(x: x, y: h - 3))
                path.addQuadCurve(to: tip, control: CGPoint(x: x, y: h / 2))
            }
        case .ripple:  // short shimmering lines
            for row in 0..<3 {
                let y = 9 + CGFloat(row) * 8
                for x in stride(from: mid - 26, through: mid + 26, by: 2) {
                    let p = CGPoint(x: x, y: y + sin(x * 0.45 + t * 3 + Double(row)) * 1.6)
                    x == mid - 26 ? path.move(to: p) : path.addLine(to: p)
                }
            }
        case .wave:  // one slow swell moving sideways
            for x in stride(from: mid - 28, through: mid + 28, by: 2) {
                let p = CGPoint(x: x, y: h / 2 + sin(x * 0.13 - t * 1.6) * 7)
                x == mid - 28 ? path.move(to: p) : path.addLine(to: p)
            }
        case .shake:  // rising lines trembling, like heat over a road
            for i in 0..<4 {
                let x0 = mid - 15 + CGFloat(i) * 10
                for y in stride(from: h - 3, through: 3, by: -2) {
                    let p = CGPoint(x: x0 + sin(y * 0.6 + t * 9 + Double(i) * 2) * 1.4, y: y)
                    y == h - 3 ? path.move(to: p) : path.addLine(to: p)
                }
            }
        case .scroll:  // clouds drifting right and wrapping
            for (i, y) in [CGFloat(9), 22].enumerated() {
                let span = w + 36
                let x = CGFloat((t * 10 + Double(i) * 37).truncatingRemainder(dividingBy: Double(span))) - 18
                path.addRoundedRect(in: CGRect(x: x - 14, y: y - 4, width: 28, height: 9), cornerSize: CGSize(width: 4.5, height: 4.5))
            }
        }
        context.stroke(path, with: .color(colour), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
    }
}
