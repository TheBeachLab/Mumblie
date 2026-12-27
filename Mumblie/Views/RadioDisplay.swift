import SwiftUI

struct RadioGlass<Content: View>: View {
    let transmitting: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        let border = RoundedRectangle(cornerRadius: 23, style: .continuous)
        let glass = RoundedRectangle(cornerRadius: 13, style: .continuous)
        ZStack {
            border.fill(LinearGradient.finish(0x0b0c0d, 0x66696a))
            border.fill(Color(0x0a0b0c)).padding(1.5)
            border.fill(LinearGradient.finish(0x484b4b, 0x222526, 0x111314)).padding(3.5)
            glass.fill(.black).padding(10)
            ZStack {
                LinearGradient.finish(transmitting ? 0xf45c19 : 0xe7a33f,
                                      transmitting ? 0xff9358 : 0xffcf72,
                                      transmitting ? 0xff612f : 0xf6b850)
                Grain().opacity(0.21)
                Canvas { context, size in
                    var grid = Path()
                    for i in stride(from: 0.0, through: max(size.width, size.height), by: 3) {
                        grid.move(to: CGPoint(x: 0, y: i)); grid.addLine(to: CGPoint(x: size.width, y: i))
                        grid.move(to: CGPoint(x: i, y: 0)); grid.addLine(to: CGPoint(x: i, y: size.height))
                    }
                    context.stroke(grid, with: .color(.black.opacity(0.11)), lineWidth: 0.4)
                }
                glass.strokeBorder(Color(0x5d2d00).opacity(0.82), lineWidth: 5)
                    .blur(radius: 4).offset(y: 2)
                content().padding(.horizontal, 16).padding(.vertical, 11)
                LinearGradient(stops: [
                    .init(color: .white.opacity(0.19), location: 0),
                    .init(color: .white.opacity(0.055), location: 0.41),
                    .init(color: .clear, location: 0.412)
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .clipShape(glass)
            .padding(13)
        }
    }
}

struct RadioDisplay: View {
    let radio: Radio

    var body: some View {
        RadioGlass(transmitting: radio.talking) { content }
    }

    private var status: LocalizedStringKey {
        switch radio.link {
        case .off: "RADIO APAGADA"
        case .connecting: "CONECTANDO"
        case .online: radio.pendingChannelID != nil ? "CAMBIANDO" : radio.talking ? "TX • AL AIRE" : radio.speaker != nil ? "RX • RECIBIENDO" : "EN ESCUCHA"
        }
    }

    private var title: String {
        switch radio.link {
        case .off: radio.station.valid ? radio.station.username : String(localized: "Sin conexión")
        case .connecting: radio.station.username
        case .online: radio.channel?.name ?? "Mumble"
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Image(systemName: radio.online ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                Text(status).tracking(0.35)
                Spacer()
                Image(systemName: "person.2.fill")
                Text("\(radio.users.count)")
            }
            .font(.system(size: 13, weight: .bold, design: .monospaced))
            Rectangle().frame(height: 1).opacity(0.55).padding(.vertical, 1)
            HStack(spacing: 10) {
                if radio.online {
                    Text(radio.number)
                        .font(.system(size: 26, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .foregroundStyle(Color(0xffc16a))
                        .background(Color(0x332008), in: RoundedRectangle(cornerRadius: 4))
                }
                Text(title)
                    .font(.system(size: 40, weight: .bold, design: .monospaced))
                    .tracking(-1.6)
            }.frame(maxHeight: .infinity)
            HStack(spacing: 6) {
                if let began = radio.beganAt {
                    Image(systemName: "mic.fill")
                    Text(radio.station.username)
                    Spacer()
                    Text(timerInterval: began...Date.distantFuture, countsDown: false)
                        .frame(width: 55, alignment: .trailing)
                } else if let speaker = radio.speaker {
                    Image(systemName: "speaker.wave.2.fill")
                    Text(speaker)
                } else {
                    Text(radio.station.host.isEmpty ? String(localized: "Configurar servidor") : radio.station.host)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                }
            }.font(.system(size: 15, weight: .semibold, design: .monospaced))
        }
        .foregroundStyle(Color(0x32230c))
        .shadow(color: .black.opacity(0.14), radius: 0.4, x: 0.6, y: 0.8)
        .lineLimit(1).minimumScaleFactor(0.5)
    }
}
