import SwiftUI

extension Color {
    init(_ rgb: Int) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

extension LinearGradient {
    static func finish(_ tones: Int...) -> LinearGradient {
        LinearGradient(colors: tones.map(Color.init), startPoint: .top, endPoint: .bottom)
    }
}

/// A single small, deterministic, tiled texture. All buttons and recesses are live shapes.
struct Grain: View {
    private static let image: CGImage = {
        let n = 384
        var state: UInt32 = 47
        let pixels = (0..<(n * n)).map { _ -> UInt8 in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(state >> 24)
        }
        let source = CGDataProvider(data: Data(pixels) as CFData)!
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }()

    var body: some View {
        Image(decorative: Self.image, scale: 2)
            .resizable(resizingMode: .tile)
            .interpolation(.none)
            .blendMode(.overlay)
            .allowsHitTesting(false)
    }
}

struct Casing: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(0x404345), Color(0x2a2d2e), Color(0x191b1d)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Grain().opacity(0.24)
            LinearGradient(stops: [
                .init(color: .black.opacity(0.76), location: 0),
                .init(color: .white.opacity(0.08), location: 0.018),
                .init(color: .clear, location: 0.047),
                .init(color: .clear, location: 0.94),
                .init(color: .black.opacity(0.38), location: 0.988),
                .init(color: .black.opacity(0.8), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

struct Screw: View {
    let angle: Double
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient.finish(0x08090a, 0x55585a))
            Circle().fill(Color(0x0b0c0c)).padding(1)
            Circle().fill(AngularGradient(colors: [0x454749, 0x9ca0a0, 0x303334, 0x515354, 0xb2b5b4, 0x454749].map(Color.init),
                                            center: .center)).padding(3)
            Image(systemName: "hexagon.fill").resizable().aspectRatio(contentMode: .fit)
                .foregroundStyle(Color(0x0e1011)).padding(6).rotationEffect(.degrees(angle))
                .shadow(color: .white.opacity(0.6), radius: 0.4, y: 0.7)
        }
        .frame(width: 21, height: 21)
        .accessibilityHidden(true)
    }
}

struct Grille: View {
    var body: some View {
        HStack(spacing: 17) {
            Screw(angle: 16)
            GeometryReader { geo in
                let h = geo.size.height
                let rows = max(4, min(8, Int(h / 14)))
                let gap = max(3, h / CGFloat(rows) * 0.32)
                VStack(spacing: gap) {
                    ForEach(0..<rows, id: \.self) { i in
                        ZStack {
                            Capsule().fill(LinearGradient.finish(0x000000, 0x111315, 0x050505))
                            Canvas { context, size in
                                for y in stride(from: 1.0, to: size.height, by: 2.4) {
                                    for x in stride(from: 0.0, to: size.width, by: 2.4) {
                                        let dot = CGRect(x: x, y: y, width: 1.2, height: 1.2)
                                        context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.19)))
                                    }
                                }
                            }.clipShape(Capsule())
                            Capsule().strokeBorder(LinearGradient.finish(0x050505, 0x161719), lineWidth: 1.7)
                        }
                        .compositingGroup()
                        .shadow(color: .white.opacity(0.25), radius: 0.5, y: 1.1)
                        .padding(.horizontal, i == 0 || i == rows - 1 ? 17 : 0)
                    }
                }
            }
            Screw(angle: 43)
        }
        .accessibilityHidden(true)
    }
}

struct RubberKey: ButtonStyle {
    var radius: CGFloat = 14
    var inset: CGFloat = 0
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let down = configuration.isPressed
        return ZStack {
            shape.fill(LinearGradient.finish(0x0c0d0e, 0x55585a))
            shape.fill(Color(0x08090a)).padding(1)
            shape.fill(LinearGradient.finish(0x242729, 0x0e1012)).padding(3)
            ZStack {
                shape.fill(LinearGradient.finish(0x474b4d, 0x292c2f))
                Grain().opacity(0.17).clipShape(shape)
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.27), .black.opacity(0.1)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 0.9)
                configuration.label
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color(0xf0f0ec))
                    .opacity(enabled ? 1 : 0.42)
                    .shadow(color: .black, radius: 1, y: 1)
            }
            .padding(4)
            .offset(y: down ? 0.7 : -2.4)
            .brightness(down ? -0.07 : 0)
        }
        .padding(.vertical, inset)
        .contentShape(shape)
        .animation(.easeOut(duration: 0.07), value: down)
    }
}

struct Lamp: View {
    let color: Color
    let lit: Bool
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient.finish(0x060607, 0x646768))
            Circle().fill(.black).padding(1)
            Circle().fill(RadialGradient(colors: [lit ? .white : Color(0x858585), color, color.opacity(0.35)],
                                           center: .init(x: 0.39, y: 0.3), startRadius: 0, endRadius: 7))
                .padding(2.5)
                .shadow(color: lit ? color : .clear, radius: 4)
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

/// Deep collar, concentric machining marks and a domed orange polymer key.
struct TalkCap: View {
    let pressed: Bool
    var morse = false
    var body: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width, proxy.size.height)
            ZStack {
                Circle().fill(LinearGradient.finish(0x070809, 0x484b4d, 0x64676a))
                Circle().fill(Color(0x08090a)).padding(d * 0.008)
                Circle().fill(AngularGradient(colors: [0x242628, 0x5c6061, 0x17191b, 0x242529, 0x707476, 0x242628].map(Color.init), center: .center))
                    .padding(d * 0.018)
                Circle().fill(LinearGradient.finish(0x34383b, 0x141618)).padding(d * 0.027)
                ForEach(0..<3, id: \.self) { i in
                    Circle().stroke(Color(0x08090b), lineWidth: 1.3)
                        .padding(d * (0.041 + 0.014 * CGFloat(i)))
                        .shadow(color: .white.opacity(0.33), radius: 0.5, y: 1)
                }
                Circle().fill(.black).padding(d * 0.079)
                Circle().fill(LinearGradient.finish(0x921e00, 0x6a1e02, 0xb93e07))
                    .padding(d * 0.096)
                    .offset(y: d * 0.009)
                ZStack {
                    Circle().fill(LinearGradient.finish(0xffc293, 0xff7629, 0xcd3500, 0x932500))
                    Circle().fill(RadialGradient(colors: pressed ?
                        [Color(0xff773f), Color(0xe7440c), Color(0xb22a02)] :
                        [Color(0xff964a), Color(0xff691c), Color(0xf54b0a)],
                        center: .init(x: 0.39, y: 0.19), startRadius: 0, endRadius: d * 0.58))
                        .padding(d * 0.022)
                    Grain().opacity(0.23).clipShape(Circle())
                    Circle().strokeBorder(Color(0x9c3106).opacity(0.50), lineWidth: 1.2)
                        .padding(d * 0.049)
                        .shadow(color: .white.opacity(0.55), radius: 0.55, y: 1)
                    VStack(spacing: d * 0.033) {
                        Image(systemName: morse ? "waveform" : "mic.fill")
                            .font(.system(size: d * 0.19, weight: .bold))
                        Text(verbatim: morse ? "CW" : "PTT").font(.system(size: d * 0.093, weight: .black, design: .rounded))
                            .tracking(d * 0.012).padding(.leading, d * 0.012)
                    }
                    .foregroundStyle(Color(0x311a11))
                    .shadow(color: .white.opacity(0.46), radius: 0.5, y: 1.1)
                }
                .frame(width: d * 0.785, height: d * 0.785)
                .offset(y: pressed ? d * 0.007 : -d * 0.027)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.48), radius: 7, y: 6)
            .frame(width: d, height: d)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            .animation(.easeOut(duration: 0.065), value: pressed)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
