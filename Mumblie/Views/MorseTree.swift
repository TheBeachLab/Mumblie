import SwiftUI

/// A telegraph training plate. The routes are derived from the same alphabet
/// as the transmitter. Horizontal and vertical bars both stand for a dash.
struct MorseTree: View {
    let path: String
    private static let layout: [(Character, Int, Int)] = [
        ("O", 0, 0), ("M", 1, 0), ("T", 2, 0), ("E", 4, 0), ("I", 5, 0), ("S", 6, 0), ("H", 7, 0),
        ("Q", 0, 1), ("G", 1, 1), ("U", 5, 1), ("V", 6, 1),
        ("Z", 1, 2), ("F", 5, 2),
        ("Y", 0, 3), ("K", 1, 3), ("N", 2, 3), ("A", 4, 3), ("R", 5, 3), ("L", 6, 3),
        ("C", 1, 4), ("X", 1, 5), ("D", 2, 5), ("W", 4, 5), ("P", 5, 5),
        ("B", 2, 6), ("J", 4, 6)
    ]

    var body: some View {
        Canvas { context, size in
            let dx = size.width / 8.1, dy = size.height / 7.3
            let r = min(9, dx * 0.21, dy * 0.28)
            func point(_ x: Int, _ y: Int) -> CGPoint {
                CGPoint(x: dx * (CGFloat(x) + 0.55), y: dy * (CGFloat(y) + 0.78))
            }
            let start = point(3, 0)
            var nodes: [String: CGPoint] = ["": start]
            for (letter, x, y) in Self.layout {
                if let code = MorseCode.signals[letter] { nodes[code] = point(x, y) }
            }
            let light = Color(0xffed91)
            for (code, node) in nodes where !code.isEmpty {
                guard let parent = nodes[String(code.dropLast())] else { continue }
                var line = Path()
                line.move(to: parent)
                line.addLine(to: node)
                context.stroke(line, with: .color(.black.opacity(0.58)), lineWidth: 4)
                context.stroke(line, with: .color(path.hasPrefix(code) ? light : Color(0xa6aca1)), lineWidth: 2)
            }
            var arrow = Path()
            arrow.move(to: CGPoint(x: start.x - r, y: start.y - r))
            arrow.addLine(to: CGPoint(x: start.x + r, y: start.y - r))
            arrow.addLine(to: CGPoint(x: start.x, y: start.y + r * 1.3))
            arrow.closeSubpath()
            context.fill(arrow, with: .color(light))
            for (letter, _, _) in Self.layout {
                guard let code = MorseCode.signals[letter], let node = nodes[code],
                      let parent = nodes[String(code.dropLast())] else { continue }
                let active = path.hasPrefix(code)
                let head = path == code
                let dot = code.last == "."
                let vertical = node.x == parent.x
                let w = dot ? r : (vertical ? r * 0.64 : r * 1.45)
                let h = dot ? r : (vertical ? r * 1.35 : r * 0.64)
                let rect = CGRect(x: node.x - w, y: node.y - h, width: 2 * w, height: 2 * h)
                let shape = Path(roundedRect: rect, cornerRadius: dot ? r : 2)
                if active {
                    context.drawLayer { layer in
                        layer.addFilter(.blur(radius: 5))
                        layer.fill(shape, with: .color(.orange))
                    }
                }
                context.fill(shape, with: .linearGradient(Gradient(colors: active
                    ? [Color(0xfff3a5), Color(0xff7c18)] : [Color(0xc3b174), Color(0x958345)]),
                    startPoint: rect.origin, endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                context.stroke(shape, with: .color(head ? .white : Color(0x171b13)), lineWidth: head ? 2 : 1)
                let label = Text(verbatim: String(letter))
                    .font(.system(size: min(dx * 0.37, dy * 0.55), weight: .black, design: .monospaced))
                    .foregroundColor(head ? light : Color(0xedf0dc))
                // Offset labels off the rails, just like raised lettering on a key chart.
                let side: CGFloat = node.x < start.x ? -1 : 1
                let pos = CGPoint(x: node.x + side * dx * 0.30, y: node.y - dy * 0.39)
                context.draw(label, at: pos)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background {
            ZStack {
                LinearGradient.finish(0x454c3b, 0x252f27)
                Grain().opacity(0.32)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(LinearGradient.finish(0x080a08, 0x686f62), lineWidth: 3)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Árbol Morse")
        .accessibilityValue(MorseCode.visible(path))
    }
}
