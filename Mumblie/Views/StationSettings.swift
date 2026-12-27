import SwiftUI

struct StationSettings: View {
    let radio: Radio
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Station
    @State private var password = ""
    @State private var error: String?
    @FocusState private var nameFocused: Bool

    init(radio: Radio) {
        self.radio = radio
        _draft = State(initialValue: radio.savedStation)
    }

    var body: some View {
        NavigationStack {
            Form {
                NavigationLink {
                    PublicRoomPicker(radio: radio)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Servidores públicos")
                            Text(PublicServer.suggestions.map(\.name).joined(separator: " · "))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "globe")
                    }
                }
                .accessibilityIdentifier("publicServers")
                Section {
                    TextField("Tu nombre", text: $draft.username)
                        .accessibilityIdentifier("username")
                        .textContentType(.username)
                        .focused($nameFocused)
                    SecureField("Contraseña del servidor", text: $password)
                        .accessibilityIdentifier("password")
                        .textContentType(.password)
                } header: {
                    Text("Identidad")
                } footer: {
                    Text("Si el servidor es abierto, deja la contraseña en blanco. La contraseña se guarda en el llavero de este iPhone para este nombre y servidor.")
                }
                Section("Servidor Mumble") {
                    TextField("Dirección", text: $draft.host)
                        .accessibilityIdentifier("host")
                        .keyboardType(.URL)
                    HStack {
                        Text("Puerto")
                        TextField("64738", text: $draft.port)
                            .accessibilityIdentifier("port")
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.numberPad)
                    }
                    if !Station().host.isEmpty, draft.normalized != Station(username: draft.username).normalized {
                        Button("Restaurar servidor predeterminado") {
                            draft = Station(username: draft.username)
                        }
                    }
                }
                Button {
                    do { try radio.saveAndConnect(draft, password: password) }
                    catch { self.error = error.localizedDescription }
                } label: {
                    Label(radio.online ? "Volver a conectar" : "Guardar y conectar" as LocalizedStringKey,
                          systemImage: "antenna.radiowaves.left.and.right")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .disabled(!draft.normalized.valid || error != nil)
                .accessibilityIdentifier("connect")
                if let error { Text(error).foregroundStyle(.red) }

                Section("Cómo hablar") {
                    Label("Mantén PTT para hablar y suelta para escuchar. La primera vez, permite el micrófono y vuelve a pulsar.", systemImage: "hand.tap")
                    Label("En Ajustes del iPhone → Botón de Acción → Atajo, elige «Alternar transmisión» de Mumblie.", systemImage: "button.programmable")
                    Label("Con la radio conectada, acciona el botón una vez para hablar y otra para parar. El límite es un minuto.", systemImage: "timer")
                    Label("Mantén Mumblie en primer plano. Al salir de la app se desconecta la radio.", systemImage: "iphone")
                }
                .font(.subheadline)
                Section {
                    Link("Ayuda y soporte", destination: URL(string: "https://github.com/TheBeachLab/Mumblie#support")!)
                    Link("Política de privacidad", destination: URL(string: "https://github.com/TheBeachLab/Mumblie/blob/main/PRIVACY.md")!)
                }
            }
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Ajustes de radio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() }.accessibilityIdentifier("closePanel") } }
            .onAppear { nameFocused = draft.username.isEmpty && !draft.host.isEmpty }
            .onChange(of: draft.normalized.account, initial: true) { _, account in
                // Never carry a password typed for one destination to another.
                password = ""
                do {
                    password = try RadioKeychain.get("pass/" + account) ?? ""
                    error = nil
                } catch { self.error = error.localizedDescription }
            }
        }
        .tint(Color(0xff823d))
    }
}

private struct PublicRoomPicker: View {
    let radio: Radio
    @State private var alias = "Radio\(Int.random(in: 10000...99999))"
    @State private var selection: PublicRoom?
    @FocusState private var editingAlias: Bool

    var body: some View {
        Form {
            Section {
                LabeledContent("Alias temporal") {
                    TextField("Tu nombre", text: $alias)
                        .focused($editingAlias)
                        .multilineTextAlignment(.trailing)
                        .onSubmit { editingAlias = false }
                        .accessibilityIdentifier("guestAlias")
                }
            } footer: {
                Text("Elige un canal y pulsa Conectar. Los demás podrán ver tu alias y oírte cuando transmitas. Tus ajustes se conservarán.")
            }
            ForEach(PublicServer.suggestions) { server in
                Section {
                    ForEach(server.rooms, id: \.self) { name in
                        roomRow(PublicRoom(server: server, name: name))
                    }
                } header: {
                    Link(destination: server.info) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(server.name).font(.headline)
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                        }
                    }
                    .textCase(nil)
                } footer: {
                    Text(verbatim: "\(server.host):\(server.port)")
                        .font(.footnote.monospaced())
                }
            }
        }
        .navigationTitle("Servidores públicos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Conectar") {
                    if let selection { radio.connectAsGuest(to: selection, alias: alias) }
                }
                .disabled(selection?.server.guest(alias: alias).valid != true)
                .accessibilityIdentifier("guestConnect")
            }
        }
    }

    private func roomRow(_ room: PublicRoom) -> some View {
        let selected = selection == room
        return Button {
            editingAlias = false
            selection = room
        } label: {
            HStack {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                Text(room.name).foregroundStyle(.primary)
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("publicRoom." + room.name)
    }
}

#Preview("Servidores públicos") {
    NavigationStack { PublicRoomPicker(radio: Radio(station: Station())) }
        .preferredColorScheme(.dark)
        .tint(Color(0xff823d))
}

struct ChannelList: View {
    let radio: Radio
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Canales") {
                    ForEach(radio.channels) { channel in
                        Button { radio.join(channel.id) } label: {
                            HStack {
                                Text(channel.name).foregroundStyle(.primary)
                                Spacer()
                                if channel.id == radio.channelID { Image(systemName: "checkmark") }
                                else if !channel.canEnter { Image(systemName: "lock.fill") }
                            }
                        }
                        .disabled(!channel.canEnter)
                    }
                }
                Section("En este canal · \(radio.users.count)") {
                    ForEach(radio.users.keys.sorted(), id: \.self) { user in
                        let name = radio.users[user] ?? ""
                        Label(name, systemImage: radio.speaker == name ? "speaker.wave.2.fill" : "person")
                    }
                }
            }
            .navigationTitle(radio.channel?.name ?? "Mumble")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Cerrar") { dismiss() }.accessibilityIdentifier("closePanel") } }
        }
        .tint(Color(0xff823d))
        .presentationDetents([.medium, .large])
    }
}
