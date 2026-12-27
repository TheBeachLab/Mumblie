import SwiftUI

struct RadioView: View {
    @Bindable var radio: Radio
    @GestureState private var touching = false

    var body: some View {
        Group {
            if radio.morse.mode != nil {
                MorseView(radio: radio, desk: radio.morse)
            } else {
                voicePanel
            }
        }
        .background { Casing() }
        .modifier(RadioPanels(radio: radio))
        .onDisappear { radio.release(); radio.morse.stop() }
        .sensoryFeedback(.impact(weight: .medium), trigger: radio.talking)
    }

    private var voicePanel: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let width = min(geo.size.width - 50, 390)
            let key = min(width * 0.79, h * 0.362)
            VStack(spacing: 0) {
                header.frame(height: min(60, h * 0.087))
                Spacer(minLength: 4)
                Button { radio.panel = radio.online ? .channels : .settings } label: {
                    RadioDisplay(radio: radio)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("display")
                .disabled(radio.talking || radio.pendingChannelID != nil)
                .frame(height: min(172, h * 0.222))
                Spacer(minLength: 6)
                keys.frame(height: min(55, max(44, h * 0.073)))
                Spacer(minLength: 12)
                Grille().frame(height: min(108, h * 0.128)).padding(.horizontal, 4)
                    .overlay { morseButton }
                Spacer(minLength: 12)
                talkKey.frame(width: key, height: key)
                Spacer(minLength: 4)
                Text(instruction)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .tracking(1.7)
                    .foregroundStyle(radio.talking ? Color(0xff8745) : Color(0xc3c6c6))
                    .shadow(color: .black, radius: 0.8, y: 1)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(height: 25)
            }
            .padding(.top, 6)
            .padding(.bottom, 8)
            .frame(width: width, height: h)
            .frame(maxWidth: .infinity)
        }
    }

    // An overlay keeps the original speaker, channel keys and PTT geometry.
    private var morseButton: some View {
        Button {
            radio.morse.select(radio.online ? .manual : .practice)
        } label: {
            Text(verbatim: "MORSE")
                .font(.system(size: 12, weight: .heavy, design: .rounded))
                .tracking(1.7)
                .foregroundStyle(Color(0xffad6a))
        }
        .buttonStyle(RubberKey(radius: 10, inset: 5))
        .frame(width: 86, height: 44)
        .accessibilityIdentifier("morse")
        .disabled(radio.talking || radio.link == .connecting || radio.pendingChannelID != nil)
    }

    private var header: some View {
        HStack(spacing: 10) {
            let heights: [CGFloat] = [10, 21, 32, 18, 11]
            HStack(spacing: 2.4) {
                ForEach(heights.indices, id: \.self) { i in
                    Capsule().fill(Color(0xff762c)).frame(width: 4, height: heights[i])
                }
            }.accessibilityHidden(true)
            Text("MUMBLIE")
                .font(.system(size: 26, weight: .black, design: .rounded).italic())
                .tracking(0.7)
                .foregroundStyle(Color(0xf1f1e9))
                .shadow(color: .black, radius: 1, y: 1)
            Spacer()
            Lamp(color: lampColor, lit: radio.link != .off)
            Button { radio.power() } label: {
                Image(systemName: "power")
                    .foregroundStyle(radio.online ? Color(0x9befbc) : Color(0xefefea))
            }
            .buttonStyle(RubberKey(radius: 25))
            .frame(width: 49, height: 49)
            .accessibilityLabel(radio.link == .off ? "Conectar" : "Desconectar" as LocalizedStringKey)
            .accessibilityIdentifier("power")
        }.padding(.horizontal, 3)
    }

    private var lampColor: Color {
        switch radio.link {
        case .off: Color(0x393e3d)
        case .connecting: Color(0xffc42b)
        case .online: radio.talking ? Color(0xff3419) : Color(0x3cfe8b)
        }
    }

    private var keys: some View {
        HStack(spacing: 7) {
            Button { radio.step(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Canal anterior")
                .disabled(radio.channels.count < 2)
            Button { radio.panel = .channels } label: {
                Text("CANALES")
                    .font(.system(size: 13, weight: .heavy, design: .rounded)).tracking(1.1).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(width: 124).accessibilityIdentifier("channels")
            .disabled(!radio.online)
            Button { radio.step(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel("Canal siguiente")
                .disabled(radio.channels.count < 2)
            Button { radio.panel = .settings } label: { Image(systemName: "gearshape.fill") }
                .accessibilityLabel("Ajustes")
                .accessibilityIdentifier("settings")
        }
        .buttonStyle(RubberKey())
        .disabled(radio.talking || radio.pendingChannelID != nil)
    }

    private var instruction: LocalizedStringKey {
        switch radio.link {
        case .off: radio.station.valid ? "PULSA PARA CONECTAR" : "PULSA PARA CONFIGURAR"
        case .connecting: "CONECTANDO…"
        case .online:
            switch radio.trigger {
            case .shortcut: "PULSA PARA TERMINAR"
            case .touch: "SUELTA PARA ESCUCHAR"
            case nil: radio.pendingChannelID != nil ? "CAMBIANDO DE CANAL…" : radio.canSpeak ? "MANTÉN PARA HABLAR" : "SOLO ESCUCHA"
            }
        }
    }

    @ViewBuilder private var talkKey: some View {
        if radio.online {
            TalkCap(pressed: radio.talking)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($touching) { _, held, _ in held = true })
                .onChange(of: touching) { _, held in
                    // GestureState also resets on cancellation, including system sheets.
                    if held { radio.press(.touch) }
                    else if radio.trigger == .touch { radio.release() }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("ptt")
                .accessibilityLabel(radio.talking ? "Terminar transmisión" : "Hablar" as LocalizedStringKey)
                .accessibilityAction { radio.toggleShortcut() }
        } else {
            Button { radio.power() } label: { TalkCap(pressed: false).contentShape(Circle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(radio.station.valid ? "Conectar radio" : "Configurar radio" as LocalizedStringKey)
                .accessibilityIdentifier("start")
                .disabled(radio.link == .connecting)
        }
    }
}

#Preview {
    RadioView(radio: Radio(station: Station()))
        .preferredColorScheme(.dark)
}

private struct RadioPanels: ViewModifier {
    @Bindable var radio: Radio

    func body(content: Content) -> some View {
        content
            .sheet(item: $radio.panel) { panel in
                switch panel {
                case .settings: StationSettings(radio: radio)
                case .channels: ChannelList(radio: radio)
                }
            }
            .alert("Mumblie", isPresented: Binding(
                get: { radio.notice != nil && radio.panel == nil },
                set: { if !$0 { radio.notice = nil } }
            )) {
                if radio.link == .off {
                    Button("Revisar ajustes") { radio.panel = .settings }
                }
                Button("Cerrar", role: .cancel) {}
            } message: { Text(radio.notice ?? "") }
            .alert(radio.previousPin == nil ? "Certificado desconocido" : "El certificado ha cambiado" as LocalizedStringKey,
                   isPresented: Binding(get: { radio.certificate != nil },
                                        set: { if !$0 { radio.certificate = nil } }),
                   presenting: radio.certificate) { pin in
                Button("Confiar y conectar") { radio.acceptCertificate(pin) }
                    .accessibilityIdentifier("trustCertificate")
                Button("Cancelar", role: .cancel) {}
            } message: { pin in
                Text("Comprueba la huella SHA-256 con el administrador de \(radio.station.host) antes de enviar tu contraseña.\n\n\(pin)")
            }
    }
}
