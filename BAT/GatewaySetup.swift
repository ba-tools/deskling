import SwiftUI

enum GatewayAddress: LocalizedError {
    case invalid
    case insecure
    case containsCredentials

    var errorDescription: String? {
        switch self {
        case .invalid: "Enter the address of your OpenClaw gateway, including its port if it uses one."
        case .insecure: "Use HTTPS or WSS for a gateway on another computer."
        case .containsCredentials: "Enter the gateway address without a sign-in link or token. You can enter a token separately."
        }
    }

    static func parse(_ input: String) throws -> URL {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasScheme = value.contains("://")
        guard !value.isEmpty, !value.contains("\\"),
              !value.contains(where: \.isWhitespace),
              var parts = URLComponents(string: hasScheme ? value : "wss://" + value, encodingInvalidCharacters: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.port.map({ (1...65535).contains($0) }) ?? true
        else { throw Self.invalid }
        guard parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else {
            throw Self.containsCredentials
        }
        guard parts.percentEncodedHost?.contains("%") == false,
              let text = parts.string, let hostRange = parts.rangeOfHost else { throw Self.invalid }
        if text[hostRange.upperBound...].hasPrefix(":"), parts.port == nil { throw Self.invalid }
        let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        switch parts.scheme?.lowercased() {
        case "wss", "https": parts.scheme = !hasScheme && local ? "ws" : "wss"
        case "ws", "http":
            guard local else { throw Self.insecure }
            parts.scheme = "ws"
        default: throw Self.invalid
        }
        parts.host = host
        if parts.port == (parts.scheme == "wss" ? 443 : 80) { parts.port = nil }
        if parts.path == "/" { parts.path = "" }
        guard let url = parts.url else { throw Self.invalid }
        return url
    }
}

@MainActor
@Observable
final class GatewayConnection {
    private let defaults: UserDefaults
    private static let addressKey = "BAT.gatewayAddress"
    private(set) var client: OpenClawClient?
    private var candidate: OpenClawClient?
    private(set) var status = OpenClawConnectionStatus.disconnected
    private(set) var feedback = ""
    private(set) var requiredSecret: GatewaySecretKind?
    private(set) var approvalCommand: String?
    var isChecking: Bool { candidate != nil }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let saved = defaults.string(forKey: Self.addressKey),
           let url = try? GatewayAddress.parse(saved) {
            select(OpenClawClient(endpoint: url))
        }
    }

    private func select(_ connection: OpenClawClient) {
        client?.stop()
        client = connection
        status = connection.status
        connection.onStatusChange = { [weak self] status in self?.status = status }
    }

    func cancelCheck() {
        candidate?.stop()
        candidate = nil
        feedback = ""
        requiredSecret = nil
        approvalCommand = nil
    }

    func connect(address: String, secret: String, kind: GatewaySecretKind = .token, beforeSwitch: @escaping (URL) -> Void,
                 onConnected: @escaping () -> Void) {
        cancelCheck()
        let url: URL
        do {
            url = try GatewayAddress.parse(address)
        } catch {
            feedback = error.localizedDescription
            return
        }
        let credential = kind == .password ? secret : secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let attempt = OpenClawClient(endpoint: url, initialSecret: credential.isEmpty ? nil : credential, secretKind: kind)
        candidate = attempt
        Task {
            guard candidate === attempt else { return }
            do {
                try await attempt.connect()
                guard candidate === attempt else { return }
                beforeSwitch(url)
                candidate = nil
                select(attempt)
                defaults.set(url.absoluteString, forKey: Self.addressKey)
                onConnected()
            } catch {
                guard candidate === attempt else { return }
                candidate = nil
                attempt.stop()
                if case OpenClawClientError.pairingRequired(let id) = error {
                    feedback = "In your gateway dashboard, open Devices and approve Deskling. Then choose Check again."
                    if let id, UUID(uuidString: id) != nil {
                        approvalCommand = "openclaw devices approve " + id
                    } else {
                        approvalCommand = "openclaw devices list"
                    }
                } else if case OpenClawClientError.approvalUnconfirmed = error {
                    feedback = error.localizedDescription
                    approvalCommand = "openclaw devices list"
                } else if case OpenClawClientError.credentialRequired(let kind) = error {
                    requiredSecret = kind
                    feedback = error.localizedDescription
                } else if error is URLError {
                    feedback = "Couldn’t reach this gateway. Check the address and that this Mac is on its network."
                } else {
                    feedback = error.localizedDescription
                }
            }
        }
    }

    func disconnect() {
        cancelCheck()
        client?.stop()
        client = nil
        status = .disconnected
        defaults.removeObject(forKey: Self.addressKey)
    }
}

struct GatewaySetupView: View {
    let controller: PetWindowController
    @State private var address: String
    @State private var secret = ""
    @State private var secretKind: GatewaySecretKind = .token
    @State private var showsToken = false
    @State private var discovery = GatewayDiscovery()
    @State private var searchID = 0
    @State private var searching = false
    @State private var allowsPrefill: Bool

    init(controller: PetWindowController) {
        self.controller = controller
        let saved = controller.gateway.client?.endpoint.absoluteString ?? ""
        _address = State(initialValue: saved)
        _allowsPrefill = State(initialValue: saved.isEmpty)
    }

    var body: some View {
        let gateway = controller.gateway
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Connect OpenClaw").font(.headline)
                Spacer()
                Button("Close setup", systemImage: "xmark", action: controller.closeBubble)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Gateway address").font(.callout)
                        Spacer()
                        Button("Find again") { searchID += 1 }
                            .buttonStyle(.link).font(.caption)
                            .disabled(searching || gateway.isChecking)
                    }
                    TextField("Gateway address", text: Binding(get: { address }, set: { chooseAddress($0) }),
                              prompt: Text("localhost:18789 or https://…"))
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("Gateway address")
                        .onSubmit(connect)
                    if !discovery.message.isEmpty {
                        Text(discovery.message).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if discovery.choices.count > 1 || discovery.choices.first.map({ $0.absoluteString != address }) == true {
                        Menu("Choose gateway") {
                            ForEach(discovery.choices, id: \.self) { endpoint in
                                Button(endpoint.absoluteString) { chooseAddress(endpoint.absoluteString) }
                            }
                        }
                        .fixedSize()
                    }
                    DisclosureGroup(secretKind.label + " (if required)", isExpanded: $showsToken) {
                        SecureField(secretKind.label, text: $secret).textFieldStyle(.roundedBorder)
                            .accessibilityLabel(secretKind.label)
                            .onSubmit(connect)
                    }
                    .onChange(of: gateway.requiredSecret) {
                        if let kind = gateway.requiredSecret {
                            if kind != secretKind { secret = "" }
                            secretKind = kind
                            showsToken = true
                        }
                    }
                    if !gateway.feedback.isEmpty {
                        Text(gateway.feedback).font(.callout).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if gateway.requiredSecret == .token {
                        Text("On the gateway computer, run the token command in Terminal, then paste the token above.")
                            .font(.caption)
                        Button("Copy token command") {
                            Self.copyCommand("openclaw gateway auth-token --show")
                        }
                    }
                    if let command = gateway.approvalCommand {
                        HStack {
                            if let url = try? GatewayAddress.parse(address),
                               let dashboard = Self.dashboardURL(url) {
                                Link("Open dashboard", destination: dashboard)
                            }
                            Button("Copy command", systemImage: "doc.on.doc") {
                                Self.copyCommand(command)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            HStack {
                Button(gateway.isChecking ? "Connecting…" : (gateway.approvalCommand == nil ? "Connect" : "Check again"), action: connect)
                    .buttonStyle(.borderedProminent)
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || gateway.isChecking)
                Button(gateway.client == nil ? "Play offline" : "Back to chat") {
                    if gateway.client == nil { controller.showWelcome() } else { controller.showChat() }
                }
                if gateway.client != nil {
                    Spacer()
                    Button("Disconnect", action: controller.disconnectGateway)
                }
            }
        }
        .padding(16)
        .task(id: controller.isVisible ? searchID : nil) {
            guard controller.isVisible, allowsPrefill || searchID > 0 else { return }
            searching = true
            if allowsPrefill, secret.isEmpty { address = "" }
            await discovery.find()
            guard !Task.isCancelled else { return }
            searching = false
            if allowsPrefill, secret.isEmpty, !gateway.isChecking, discovery.choices.count == 1,
               let endpoint = discovery.choices.first {
                address = endpoint.absoluteString
            }
        }
        .onChange(of: controller.isVisible) {
            if !controller.isVisible { searching = false }
        }
    }

    private func chooseAddress(_ value: String) {
        allowsPrefill = false
        guard address != value else { return }
        address = value
        secret = ""
        secretKind = .token
        controller.gateway.cancelCheck()
    }

    private static func copyCommand(_ command: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(command, forType: .string)
    }

    private static func dashboardURL(_ url: URL) -> URL? {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.scheme = url.scheme == "wss" ? "https" : "http"
        return parts?.url
    }

    private func connect() {
        guard !controller.gateway.isChecking else { return }
        allowsPrefill = false
        controller.connectGateway(address: address, secret: secret, kind: secretKind)
    }
}
