import SwiftUI

struct MorseView: View {
    let radio: Radio
    @Bindable var desk: MorseDesk
    @FocusState private var writing: Bool

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 670
            let width = min(geo.size.width - 36, 406)
            VStack(spacing: compact ? 6 : 12) {
                header.frame(height: 48)
                screen.frame(height: compact ? 118 : 142)
                modes.frame(height: compact ? 55 : 65)
                if !writing { controls.frame(height: 44) }
                if let error = desk.error {
                    Text(error).font(.footnote).foregroundStyle(Color(0xffaf70))
                }
                switch desk.mode {
                case .manual, .practice:
                    keyPanel(height: geo.size.height, compact: compact)
                case .encode:
                    editor
                case .receive:
                    receiver
                case nil: EmptyView()
                }
            }
            .padding(.vertical, 6)
            .frame(width: width, height: geo.size.height, alignment: .top)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: desk.mode) { writing = false }
        .onDisappear { desk.stop() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button { desk.select(nil) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel("Volver a la radio").accessibilityIdentifier("morseBack")
                .frame(width: 50)
            Spacer()
            Lamp(color: desk.transmitting ? Color(0xff4314) : Color(0xffc048), lit: desk.keyed)
            Text(verbatim: "MORSE")
                .font(.system(size: 24, weight: .black, design: .rounded).italic())
                .tracking(1).foregroundStyle(Color(0xfaf5e9))
                .shadow(color: .black, radius: 1, y: 1)
            Spacer()
            Button {
                writing = false
                if desk.mode == .encode { desk.draft = "" }
                desk.reset()
            } label: { Image(systemName: "trash") }
                .accessibilityIdentifier("morseClear").accessibilityLabel("Borrar")
                .disabled(desk.running)
                .frame(width: 50)
        }
        .buttonStyle(RubberKey())
    }

    private var displayText: String {
        if desk.mode == .encode && !desk.running && desk.progress == 0 { return desk.message.text }
        return desk.reader.preview
    }

    private var notation: String {
        if desk.mode == .encode && !desk.running { return desk.message.notation }
        return desk.reader.history + (desk.reader.liveCode.isEmpty ? "" : " " + desk.reader.liveCode)
    }

    private var screen: some View {
        RadioGlass(transmitting: desk.transmitting) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: desk.keyed ? "waveform" : "waveform.path")
                    if desk.transmitting { Text(verbatim: "TX") }
                    else if desk.mode == .practice || (desk.mode == .encode && desk.running) { Text("Local") }
                    else if radio.online { Text(desk.sender ?? radio.channel?.name ?? "Mumble") }
                    else { Text("Sin conexión") }
                    Spacer()
                    Text(verbatim: "700 Hz")
                    if desk.mode == .receive { Text(verbatim: "~\(desk.reader.estimatedWPM) WPM") }
                }.font(.system(size: 13, weight: .bold, design: .monospaced))
                Divider().overlay(Color(0x513006).opacity(0.55))
                Text(verbatim: displayText.isEmpty ? "—" : displayText)
                    .font(.system(size: 31, weight: .black, design: .monospaced))
                    .truncationMode(.head).frame(maxHeight: .infinity)
                    .accessibilityIdentifier("morseText")
                Text(verbatim: notation.isEmpty ? "·  ·  ·" : MorseCode.visible(notation))
                    .font(.system(size: 18, weight: .black, design: .monospaced))
                    .truncationMode(.head)
                    .accessibilityIdentifier("morseSignals")
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(Color(0x32230c))
        }
    }

    private var modes: some View {
        HStack(spacing: 4) {
            ForEach(MorseDesk.Mode.allCases, id: \.self) { mode in
                Button {
                    writing = false
                    desk.select(mode)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: mode.icon)
                        Text(mode.title)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.65)
                    }.foregroundStyle(desk.mode == mode ? Color(0xffab5a) : Color(0xe4e4de))
                }
                .accessibilityIdentifier("morseMode\(mode.rawValue)")
                .accessibilityAddTraits(desk.mode == mode ? .isSelected : [])
                .overlay(alignment: .bottom) {
                    if desk.mode == mode {
                        Capsule().fill(Color(0xff852b)).frame(width: 30, height: 3)
                            .shadow(color: .orange, radius: 4).padding(.bottom, 6)
                    }
                }
            }
        }.buttonStyle(RubberKey(radius: 12))
    }

    private var controls: some View {
        HStack(spacing: 8) {
            let speeds = MorseCode.speeds
            let index = speeds.firstIndex(of: desk.wpm) ?? 0
            Button { desk.speed(speeds[max(0, index - 1)]) } label: { Image(systemName: "minus") }
                .accessibilityLabel("Más lento").frame(width: 52).disabled(index == 0)
            Spacer()
            Text(verbatim: "\(desk.wpm) WPM")
                .font(.system(size: 17, weight: .heavy, design: .monospaced))
                .tracking(1.3).foregroundStyle(Color(0xe8e8dc))
            Spacer()
            Button { desk.speed(speeds[min(speeds.count - 1, index + 1)]) } label: { Image(systemName: "plus") }
                .accessibilityLabel("Más rápido").frame(width: 52).disabled(index == speeds.count - 1)
        }
        .buttonStyle(RubberKey())
        .disabled(desk.running)
    }

    @ViewBuilder private func keyPanel(height: CGFloat, compact: Bool) -> some View {
        let local = desk.mode == .practice
        let enabled = local || radio.canSendMorse
        if local {
            MorseTree(path: desk.reader.path)
                .frame(maxHeight: .infinity)
        } else {
            Spacer(minLength: 0)
            Grille().frame(height: min(height * 0.1, 84))
            if !enabled { unavailable }
            Spacer(minLength: 0)
        }
        let size = min(height * (local ? 0.217 : 0.32), local ? 182 : 218)
        MorseKey(desk: desk, size: size)
            .disabled(!enabled).opacity(enabled ? 1 : 0.4)
        Text(local ? "Práctica local · Sin emitir" : "Toque corto para punto, largo para raya" as LocalizedStringKey)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(Color(0xe0dfd6))
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(.bottom, compact ? 2 : 8)
    }

    @ViewBuilder private var unavailable: some View {
        if !radio.online {
            Button {
                radio.power()
            } label: {
                Label("Conectar radio", systemImage: "power")
            }.buttonStyle(.bordered).tint(.orange).disabled(radio.link == .connecting)
        } else if !radio.canSpeak {
            Text("Solo puedes escuchar en este canal.").font(.footnote)
        }
    }

    private var editor: some View {
        VStack(spacing: 10) {
            HStack {
                TextField("Mensaje en Morse", text: $desk.draft, axis: .vertical)
                    .focused($writing)
                    .lineLimit(1...3)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .onChange(of: desk.draft) {
                        if desk.draft.count > 240 { desk.draft = String(desk.draft.prefix(240)) }
                        desk.reset()
                    }
                    .disabled(desk.running)
                    .accessibilityIdentifier("morseDraft")
                if writing {
                    Button { writing = false } label: { Image(systemName: "keyboard.chevron.compact.down") }
                        .accessibilityLabel("Cerrar teclado").accessibilityIdentifier("morseKeyboard")
                }
            }.padding(14).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 13))
            if !desk.message.unsupported.isEmpty {
                Text("Caracteres no admitidos: \(desk.message.unsupported)").foregroundStyle(.orange)
                    .lineLimit(2)
            } else {
                HStack {
                    Text(verbatim: "A–Z  Ñ  0–9")
                    Spacer()
                    Text(verbatim: String(format: "%.1f / 60 s", desk.message.units.isEmpty ? 0 : desk.duration))
                        .foregroundStyle(desk.duration > 60 ? Color.orange : .white)
                }.font(.footnote.monospaced())
            }
            if !writing {
                ScrollView {
                    Text(verbatim: MorseCode.visible(desk.message.notation))
                        .font(.system(.title3, design: .monospaced).bold())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(Color(0xffc375))
                }.frame(maxHeight: .infinity)
                ProgressView(value: desk.progress).tint(Color(0xff842f))
                if desk.running {
                    Button { desk.stop() } label: { Label("Detener", systemImage: "stop.fill") }
                        .accessibilityIdentifier("morseStop")
                        .buttonStyle(RubberKey()).frame(height: 60)
                } else {
                    if !radio.canSendMorse { unavailable }
                    HStack {
                        Button { desk.encode(send: false) } label: {
                            Label("Escuchar", systemImage: "play.fill")
                        }.accessibilityIdentifier("morsePreview")
                        Button { desk.encode(send: true) } label: {
                            Label("Emitir", systemImage: "antenna.radiowaves.left.and.right")
                                .foregroundStyle(Color(0xffae6c))
                        }.accessibilityIdentifier("morseSend").disabled(!radio.canSendMorse)
                    }
                    .buttonStyle(RubberKey()).frame(height: 60)
                    .disabled(!desk.valid)
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 4)
    }

    private var receiver: some View {
        VStack(spacing: 12) {
            if !radio.online { unavailable }
            if desk.reader.text.isEmpty {
                Spacer()
                Grille().frame(height: 78)
                Text("El receptor convierte los tonos de 700 Hz del canal en texto. Ajusta la velocidad si es necesario.")
                    .multilineTextAlignment(.center).foregroundStyle(Color(0xe3dfd1))
                    .font(.subheadline)
                Spacer()
            } else {
                ScrollView {
                    Text(verbatim: desk.reader.text)
                        .font(.system(.title2, design: .monospaced).weight(.bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(Color(0xffc375))
                        .textSelection(.enabled)
                }.defaultScrollAnchor(.bottom)
                .padding().background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }
}

private struct MorseKey: View {
    let desk: MorseDesk
    let size: CGFloat
    @GestureState private var touching = false
    @State private var began: Date?

    var body: some View {
        HStack {
            mark(false)
            Spacer(minLength: 4)
            TalkCap(pressed: desk.keyed, morse: true)
                .frame(width: size, height: size)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($touching) { _, down, _ in down = true }
                    .onChanged { event in
                        guard began == nil else { return }
                        began = event.time
                        desk.manual(down: true)
                    }
                    .onEnded { event in
                        desk.manual(down: false, duration: event.time.timeIntervalSince(began ?? event.time))
                        began = nil
                    })
                .onChange(of: touching) { _, down in
                    if !down && began != nil {
                        began = nil
                        desk.manual(down: false)
                    }
                }
                .onDisappear { began = nil; desk.manual(down: false) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Manipulador Morse")
                .accessibilityIdentifier("morseKey")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { desk.mark(dash: false) }
                .accessibilityAction(named: Text("Raya")) { desk.mark(dash: true) }
            Spacer(minLength: 4)
            mark(true)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: desk.keyed)
    }

    private func mark(_ dash: Bool) -> some View {
        Button { desk.mark(dash: dash) } label: {
            Capsule()
                .fill(Color(0xffbc74))
                .frame(width: dash ? 24 : 10, height: 10)
        }
        .buttonStyle(RubberKey())
        .frame(width: 54, height: 54)
        .accessibilityLabel(dash ? "Raya" : "Punto" as LocalizedStringKey)
        .accessibilityIdentifier(dash ? "morseDash" : "morseDot")
    }
}
