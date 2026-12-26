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
        _draft = State(initialValue: radio.station)
    }

    var body: some View {
        NavigationStack {
            Form {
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
            .onAppear { nameFocused = draft.username.isEmpty }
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
                            }
                        }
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
