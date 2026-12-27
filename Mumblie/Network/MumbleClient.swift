import CryptoKit
import Foundation
import Network
import Security

@MainActor
final class MumbleClient {
    var onEvent: ((MumbleEvent) -> Void)?

    private var connection: NWConnection?
    private var generation = UUID()
    private var stream = MumbleFrame.Stream()
    private var session = MumbleSession()
    private var keepAlive: Task<Void, Never>?
    private var lastReply = ContinuousClock.now

    func connect(host: String, port: UInt16, username: String, password: String, fingerprint: String?,
                 requireSystemTrust: Bool = false) {
        disconnect()
        guard let endpoint = NWEndpoint.Port(rawValue: port), port > 0, !host.isEmpty,
              !host.utf8.contains(0), !username.isEmpty else {
            onEvent?(.disconnected(String(localized: "Revisa el servidor, el puerto y tu nombre.")))
            return
        }

        let id = generation
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        // Each attempt must verify the leaf against the current endpoint pin.
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_tls_server_name(options, host)
        sec_protocol_options_set_verify_block(options, { @Sendable [weak self] _, reference, complete in
            let trust = sec_trust_copy_ref(reference).takeRetainedValue()
            let policy = SecPolicyCreateSSL(true, host as CFString)
            guard SecTrustSetPolicies(trust, policy) == errSecSuccess,
                  let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = chain.first else {
                complete(false)
                return
            }
            let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            let presented = digest.map { String(format: "%02X", $0) }.joined(separator: ":")
            let accepted: Bool
            if let fingerprint {
                // A saved pin remains mandatory even if a different cert is publicly trusted.
                let matches = fingerprint.uppercased().replacingOccurrences(of: ":", with: "")
                    == presented.replacingOccurrences(of: ":", with: "")
                accepted = matches && (!requireSystemTrust || SecTrustEvaluateWithError(trust, nil))
            } else {
                accepted = SecTrustEvaluateWithError(trust, nil)
            }
            if !accepted {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == id else { return }
                    self.close(.untrusted(presented))
                }
            }
            complete(accepted)
        }, DispatchQueue.global(qos: .userInitiated))

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let socket = NWConnection(host: NWEndpoint.Host(host), port: endpoint,
                                  using: NWParameters(tls: tls, tcp: tcp))
        connection = socket
        socket.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                switch state {
                case .ready:
                    // TLS verification must succeed before any credentials leave the app.
                    for frame in MumbleSession.hello(username: username, password: password) {
                        self.send(frame)
                    }
                    self.receive()
                case .failed(let error), .waiting(let error):
                    self.close(.disconnected(error.localizedDescription))
                case .cancelled: self.close(.disconnected(String(localized: "Conexión cerrada.")))
                default: break
                }
            }
        }
        lastReply = .now
        socket.start(queue: .main)
        keepAlive = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, self.generation == id else { return }
                let timeout: Duration = self.session.synced ? .seconds(25) : .seconds(15)
                if self.lastReply.duration(to: .now) >= timeout {
                    self.close(.disconnected(String(localized: "El servidor no responde.")))
                    return
                }
                if self.session.synced {
                    self.send(MumbleSession.ping(timestamp: DispatchTime.now().uptimeNanoseconds))
                }
            }
        }
    }

    func disconnect() {
        // Invalidate queued callbacks before cancelling an old connection.
        generation = UUID()
        keepAlive?.cancel()
        keepAlive = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        stream = MumbleFrame.Stream()
        session = MumbleSession()
    }

    func join(channelID: UInt32) {
        if let frame = session.join(channelID: channelID) { send(frame) }
    }

    func sendOpus(_ data: Data, end: Bool) {
        if let frame = session.speech(data, end: end) { send(frame) }
    }

    private func close(_ event: MumbleEvent) {
        disconnect()
        onEvent?(event)
    }

    private func send(_ frame: MumbleFrame) {
        let id = generation
        connection?.send(content: frame.encoded, completion: .contentProcessed { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.close(.disconnected(error.localizedDescription))
            }
        })
    }

    private func receive() {
        let id = generation
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                if let data { self.stream.append(data) }
                do {
                    while let frame = try self.stream.next() {
                        if frame.kind == .sync || (frame.kind == .ping && self.session.synced) {
                            self.lastReply = .now
                        }
                        for event in try self.session.handle(frame) {
                            if case .disconnected = event {
                                self.close(event)
                                return
                            }
                            self.onEvent?(event)
                            guard self.generation == id else { return }
                        }
                    }
                } catch {
                    self.close(.disconnected(String(localized: "Respuesta de Mumble no válida.")))
                    return
                }
                if done || error != nil {
                    self.close(.disconnected(error?.localizedDescription ?? String(localized: "El servidor cerró la conexión.")))
                } else {
                    self.receive()
                }
            }
        }
    }
}
