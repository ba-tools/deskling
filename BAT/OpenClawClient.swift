@preconcurrency import CryptoKit
@preconcurrency import Foundation
import Security

enum OpenClawConnectionStatus: Equatable {
    case disconnected
    case connecting
    case pairingRequired
    case connected
    case unavailable

    var displayText: String {
        switch self {
        case .disconnected: "Disconnected"
        case .connecting: "Connecting…"
        case .pairingRequired: "Pairing required"
        case .connected: "Connected"
        case .unavailable: "Unavailable"
        }
    }
}

enum GatewaySecretKind: String, Sendable {
    case token, password
    var label: String { "Gateway " + rawValue }
}

enum OpenClawClientError: LocalizedError, Sendable {
    case malformedGatewayMessage
    case gateway(String)
    case approvalUnconfirmed
    case pairingRequired(String?)
    case credentialRequired(GatewaySecretKind)
    case connectionClosed
    case responseTimedOut
    case emptyResponse
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .malformedGatewayMessage:
            "OpenClaw returned an unreadable message."
        case .gateway(let message):
            "OpenClaw: \(message)"
        case .credentialRequired(let kind):
            "Enter the gateway \(kind.rawValue) supplied by its owner, then connect again."
        case .approvalUnconfirmed:
            "OpenClaw closed the connection before confirming access. Check Devices in your gateway for a pending Deskling request, then choose Check again."
        case .pairingRequired:
            "Approve Deskling in your OpenClaw gateway, then check again."
        case .connectionClosed:
            "BAT lost its connection to OpenClaw."
        case .responseTimedOut:
            "OpenClaw took too long to respond."
        case .emptyResponse:
            "OpenClaw finished without a spoken response."
        case .keychain(let status):
            "BAT could not access its OpenClaw credentials (Keychain error \(status))."
        }
    }
}

enum OpenClawDeviceAuth {
    static func payloadV3(
        deviceID: String,
        clientID: String,
        clientMode: String,
        role: String,
        scopes: [String],
        signedAtMilliseconds: Int64,
        token: String?,
        nonce: String,
        platform: String,
        deviceFamily: String
    ) -> String {
        [
            "v3",
            deviceID,
            clientID,
            clientMode,
            role,
            scopes.joined(separator: ","),
            String(signedAtMilliseconds),
            token ?? "",
            nonce,
            platform.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            deviceFamily.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        ].joined(separator: "|")
    }
}

enum OpenClawMessageParser {
    static func assistantText(from message: JSONValue?) -> String? {
        message?["content"]?.arrayValue?
            .compactMap { block in
                guard block["type"]?.stringValue == "text" else { return nil }
                return block["text"]?.stringValue
            }
            .joined(separator: "\n")
    }
}

enum JSONValue: Codable, Equatable, Sendable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case integer(Int64)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()

        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .integer(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()

        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    subscript(key: String) -> JSONValue? {
        guard case .object(let object) = self else { return nil }
        return object[key]
    }

    var stringValue: String? {
        guard case .string(let string) = self else { return nil }
        return string
    }

    var arrayValue: [JSONValue]? {
        guard case .array(let array) = self else { return nil }
        return array
    }
}

private struct OpenClawGatewayRequest: Encodable {
    let type = "req"
    let id: String
    let method: String
    let params: JSONValue
}

private struct OpenClawGatewayError: Decodable, Sendable {
    let code: String
    let message: String
    let details: JSONValue?
}

private struct OpenClawGatewayFrame: Decodable, Sendable {
    let type: String
    let id: String?
    let ok: Bool?
    let event: String?
    let payload: JSONValue?
    let error: OpenClawGatewayError?

    var challengeNonce: String? {
        guard type == "event", event == "connect.challenge",
              let nonce = payload?["nonce"]?.stringValue, !nonce.isEmpty else { return nil }
        return nonce
    }
}

private struct OpenClawDeviceIdentity {
    let privateKey: Curve25519.Signing.PrivateKey

    var publicKey: String {
        privateKey.publicKey.rawRepresentation.base64URLEncodedString()
    }

    var deviceID: String {
        SHA256.hash(data: privateKey.publicKey.rawRepresentation)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    func signature(for payload: String) throws -> String {
        try privateKey.signature(for: Data(payload.utf8)).base64URLEncodedString()
    }
}

private struct OpenClawCredentialStore {
    private let namespace: String

    init(endpoint: URL) {
        namespace = SHA256.hash(data: Data(endpoint.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    private let service = "org.batools.bat.openclaw"
    private let privateKeyAccount = "device-private-key"
    private let deviceTokenAccount = "operator-device-token"

    func loadOrCreateIdentity() throws -> OpenClawDeviceIdentity {
        if let data = try data(for: privateKeyAccount),
           let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) {
            return OpenClawDeviceIdentity(privateKey: privateKey)
        }

        let identity = OpenClawDeviceIdentity(privateKey: Curve25519.Signing.PrivateKey())
        try store(identity.privateKey.rawRepresentation, for: privateKeyAccount)
        return identity
    }

    func deviceToken() throws -> String? {
        guard let data = try data(for: deviceTokenAccount) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func storeDeviceToken(_ token: String) throws {
        try store(Data(token.utf8), for: deviceTokenAccount)
    }

    private func data(for account: String) throws -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: namespace + "." + account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        switch status {
        case errSecSuccess:
            return item as? Data
        case errSecItemNotFound:
            return nil
        default:
            throw OpenClawClientError.keychain(status)
        }
    }

    private func store(_ data: Data, for account: String) throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: namespace + "." + account,
        ]
        let attributes: [CFString: Any] = [kSecValueData: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)

        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw OpenClawClientError.keychain(updateStatus)
        }

        var newItem = query
        newItem[kSecValueData] = data
        newItem[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(newItem as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw OpenClawClientError.keychain(addStatus)
        }
    }
}

@MainActor
final class OpenClawClient {
    typealias StatusHandler = (OpenClawConnectionStatus) -> Void

    let endpoint: URL
    private let credentials: OpenClawCredentialStore
    private var initialSecret: String?
    private let secretKind: GatewaySecretKind
    private var sessionKey = "agent:main:bat"

    private static let clientID = "openclaw-macos"
    private static let clientMode = "ui"
    private static let clientVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    private static let role = "operator"
    private static let scopes = ["operator.read", "operator.write"]
    private static let platform = "macos"
    private static let deviceFamily = "desktop"

    private struct ActiveResponse {
        let primaryRunID: String
        var runIDs: Set<String>
        var latestText = ""
        let onUpdate: (String) -> Void
        let continuation: CheckedContinuation<String, any Error>
    }

    private let session: URLSession
    private var socket: URLSessionWebSocketTask?
    private var connectTask: Task<Void, any Error>?
    private var receiveTask: Task<Void, Never>?
    private var responseTimeoutTask: Task<Void, Never>?
    private var pendingRequests: [
        String: CheckedContinuation<JSONValue, any Error>
    ] = [:]
    private var activeResponse: ActiveResponse?
    var onStatusChange: StatusHandler?
    private(set) var status = OpenClawConnectionStatus.disconnected

    init(endpoint: URL, initialSecret: String? = nil, secretKind: GatewaySecretKind = .token) {
        self.endpoint = endpoint
        self.credentials = OpenClawCredentialStore(endpoint: endpoint)
        self.initialSecret = initialSecret
        self.secretKind = secretKind
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        session = URLSession(configuration: configuration, delegate: GatewayRedirectDelegate(), delegateQueue: nil)
    }

    func response(
        to message: String,
        onUpdate: @escaping (String) -> Void
    ) async throws -> String {
        try await connect()
        try Task.checkCancellation()
        guard activeResponse == nil else {
            throw OpenClawClientError.gateway("another BAT conversation is still active")
        }

        let runID = UUID().uuidString.lowercased()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                activeResponse = ActiveResponse(
                    primaryRunID: runID,
                    runIDs: [runID],
                    onUpdate: onUpdate,
                    continuation: continuation
                )
                scheduleResponseTimeout()

                Task { [weak self] in
                    await self?.submit(message: message, runID: runID)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard self?.activeResponse?.primaryRunID == runID else { return }
                self?.cancelCurrentResponse()
            }
        }
    }

    func cancelCurrentResponse() {
        guard let activeResponse else { return }
        let runID = activeResponse.primaryRunID
        finishActiveResponse(.failure(CancellationError()))

        guard status == .connected else { return }
        Task { [weak self] in
            guard let self else { return }
            _ = try? await self.request(
                method: "chat.abort",
                params: .object([
                    "sessionKey": .string(self.sessionKey),
                    "runId": .string(runID),
                ])
            )
        }
    }

    func stop() {
        initialSecret = nil
        onStatusChange = nil
        connectTask?.cancel()
        receiveTask?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session.invalidateAndCancel()
        failPendingRequests(with: CancellationError())
        finishActiveResponse(.failure(CancellationError()))
        setStatus(.disconnected)
    }

    func connect() async throws {
        if status == .connected, socket != nil { return }
        if let connectTask {
            return try await connectTask.value
        }

        let task = Task { @MainActor [weak self] in
            guard let self else { throw OpenClawClientError.connectionClosed }
            try await self.performConnect()
        }
        connectTask = task

        do {
            try await task.value
            connectTask = nil
        } catch {
            connectTask = nil
            throw error
        }
    }

    private func performConnect() async throws {
        setStatus(.connecting)

        try Task.checkCancellation()
        // A Keychain prompt can outlast the gateway’s short-lived handshake challenge.
        let store = credentials
        let identity: OpenClawDeviceIdentity
        let storedToken: String?
        do {
            (identity, storedToken) = try await Task.detached {
                (try store.loadOrCreateIdentity(), try store.deviceToken())
            }.value
        } catch {
            setStatus(.unavailable)
            throw error
        }
        try Task.checkCancellation()
        let socket = session.webSocketTask(with: endpoint)
        self.socket = socket
        let timeout = Task {
            try await Task.sleep(for: .seconds(30))
            socket.cancel(with: .goingAway, reason: nil)
        }
        defer { timeout.cancel() }

        do {
            socket.resume()
            let challenge = try await Self.receiveFrame(from: socket)
            guard let nonce = challenge.challengeNonce else {
                throw OpenClawClientError.malformedGatewayMessage
            }

            try Task.checkCancellation()
            let token = initialSecret == nil ? storedToken : (secretKind == .token ? initialSecret : nil)
            let signedAt = Int64(Date().timeIntervalSince1970 * 1_000)
            let signaturePayload = OpenClawDeviceAuth.payloadV3(
                deviceID: identity.deviceID,
                clientID: Self.clientID,
                clientMode: Self.clientMode,
                role: Self.role,
                scopes: Self.scopes,
                signedAtMilliseconds: signedAt,
                token: token,
                nonce: nonce,
                platform: Self.platform,
                deviceFamily: Self.deviceFamily
            )
            let connectID = UUID().uuidString.lowercased()
            var auth: [String: JSONValue] = [:]
            if let initialSecret {
                auth[secretKind.rawValue] = .string(initialSecret)
            } else if let storedToken {
                auth["deviceToken"] = .string(storedToken)
            }
            let connectParams: JSONValue = .object([
                "minProtocol": .integer(3),
                "maxProtocol": .integer(4),
                "client": .object([
                    "id": .string(Self.clientID),
                    "displayName": .string("Deskling"),
                    "version": .string(Self.clientVersion),
                    "platform": .string(Self.platform),
                    "deviceFamily": .string(Self.deviceFamily),
                    "mode": .string(Self.clientMode),
                ]),
                "role": .string(Self.role),
                "scopes": .array(Self.scopes.map(JSONValue.string)),
                "caps": .array([]),
                "commands": .array([]),
                "permissions": .object([:]),
                "auth": .object(auth),
                "locale": .string(Locale.current.identifier),
                "userAgent": .string("Deskling/\(Self.clientVersion)"),
                "device": .object([
                    "id": .string(identity.deviceID),
                    "publicKey": .string(identity.publicKey),
                    "signature": .string(try identity.signature(for: signaturePayload)),
                    "signedAt": .integer(signedAt),
                    "nonce": .string(nonce),
                ]),
            ])
            try await send(
                OpenClawGatewayRequest(
                    id: connectID,
                    method: "connect",
                    params: connectParams
                ),
                through: socket
            )

            let response: OpenClawGatewayFrame
            do {
                response = try await Self.receiveFrame(from: socket)
            } catch {
                try Task.checkCancellation()
                if socket.closeReason.flatMap({ String(data: $0, encoding: .utf8) })?
                    .localizedCaseInsensitiveContains("pairing required") == true {
                    throw OpenClawClientError.pairingRequired(nil)
                }
                if error is OpenClawClientError { throw error }
                throw OpenClawClientError.approvalUnconfirmed
            }
            guard response.type == "res", response.id == connectID else {
                throw OpenClawClientError.malformedGatewayMessage
            }
            guard response.ok == true else {
                throw clientError(from: response.error)
            }
            guard response.payload?["type"]?.stringValue == "hello-ok" else {
                throw OpenClawClientError.malformedGatewayMessage
            }

            try Task.checkCancellation()
            if let deviceToken = response.payload?["auth"]?["deviceToken"]?.stringValue {
                try credentials.storeDeviceToken(deviceToken)
            } else if initialSecret != nil, storedToken == nil {
                throw OpenClawClientError.gateway("The gateway did not issue a device token. Check device pairing and try again.")
            }
            if let agent = response.payload?["snapshot"]?["sessionDefaults"]?["defaultAgentId"]?.stringValue,
               !agent.isEmpty {
                sessionKey = "agent:\(agent):bat"
            }
            initialSecret = nil
            setStatus(.connected)
            receiveTask = Task { @MainActor [weak self, weak socket] in
                guard let socket else { return }
                await self?.receiveLoop(socket: socket)
            }
        } catch {
            if self.socket === socket {
                self.socket = nil
            }
            socket.cancel(with: .goingAway, reason: nil)
            let clientError = error as? OpenClawClientError

            if case .pairingRequired = clientError {
                setStatus(.pairingRequired)
            } else {
                setStatus(.unavailable)
            }
            throw error
        }
    }

    private func receiveLoop(socket: URLSessionWebSocketTask) async {
        do {
            while !Task.isCancelled, self.socket === socket {
                let frame = try await Self.receiveFrame(from: socket)
                handle(frame)
            }
        } catch {
            guard !Task.isCancelled, self.socket === socket else { return }
            self.socket = nil
            failPendingRequests(with: OpenClawClientError.connectionClosed)
            finishActiveResponse(.failure(OpenClawClientError.connectionClosed))
            setStatus(.unavailable)
        }
    }

    private func handle(_ frame: OpenClawGatewayFrame) {
        if frame.type == "res", let id = frame.id,
           let continuation = pendingRequests.removeValue(forKey: id) {
            if frame.ok == true {
                continuation.resume(returning: frame.payload ?? .null)
            } else {
                continuation.resume(throwing: clientError(from: frame.error))
            }
            return
        }

        guard frame.type == "event", frame.event == "chat", let payload = frame.payload else {
            return
        }
        handleChatEvent(payload)
    }

    private func handleChatEvent(_ payload: JSONValue) {
        guard var activeResponse,
              payload["sessionKey"]?.stringValue == self.sessionKey else { return }

        if let runID = payload["runId"]?.stringValue,
           !activeResponse.runIDs.contains(runID) {
            return
        }

        let state = payload["state"]?.stringValue
        if let text = OpenClawMessageParser.assistantText(from: payload["message"]),
           !text.isEmpty {
            activeResponse.latestText = text
            self.activeResponse = activeResponse
            activeResponse.onUpdate(text)
        }

        switch state {
        case "final":
            let finalText = activeResponse.latestText.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if finalText.isEmpty {
                finishActiveResponse(.failure(OpenClawClientError.emptyResponse))
            } else {
                finishActiveResponse(.success(finalText))
            }
        case "error":
            let message = payload["error"]?.stringValue ?? "the assistant run failed"
            finishActiveResponse(.failure(OpenClawClientError.gateway(message)))
        case "aborted":
            finishActiveResponse(.failure(CancellationError()))
        default:
            break
        }
    }

    private func submit(message: String, runID: String) async {
        do {
            let response = try await request(
                method: "chat.send",
                params: .object([
                    "sessionKey": .string(self.sessionKey),
                    "message": .string(message),
                    "deliver": .bool(false),
                    "timeoutMs": .integer(180_000),
                    "idempotencyKey": .string(runID),
                ])
            )
            if let acceptedRunID = response["runId"]?.stringValue,
               var activeResponse,
               activeResponse.runIDs.contains(runID) {
                activeResponse.runIDs.insert(acceptedRunID)
                self.activeResponse = activeResponse
            }

            if response["status"]?.stringValue == "error" {
                finishActiveResponse(
                    .failure(OpenClawClientError.gateway("the assistant run could not start"))
                )
            }
        } catch {
            if activeResponse?.primaryRunID == runID {
                finishActiveResponse(.failure(error))
            }
        }
    }

    private func request(method: String, params: JSONValue) async throws -> JSONValue {
        guard let socket, status == .connected else {
            throw OpenClawClientError.connectionClosed
        }
        let id = UUID().uuidString.lowercased()

        return try await withCheckedThrowingContinuation { continuation in
            pendingRequests[id] = continuation
            Task { @MainActor [weak self, weak socket] in
                guard let self, let socket else {
                    self?.completePendingRequest(
                        id: id,
                        result: .failure(OpenClawClientError.connectionClosed)
                    )
                    return
                }

                do {
                    try await self.send(
                        OpenClawGatewayRequest(id: id, method: method, params: params),
                        through: socket
                    )
                } catch {
                    self.completePendingRequest(id: id, result: .failure(error))
                }
            }
        }
    }

    private func completePendingRequest(
        id: String,
        result: Result<JSONValue, any Error>
    ) {
        guard let continuation = pendingRequests.removeValue(forKey: id) else { return }
        continuation.resume(with: result)
    }

    private func scheduleResponseTimeout() {
        responseTimeoutTask?.cancel()
        responseTimeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(180))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.finishActiveResponse(.failure(OpenClawClientError.responseTimedOut))
        }
    }

    private func finishActiveResponse(_ result: Result<String, any Error>) {
        guard let activeResponse else { return }
        self.activeResponse = nil
        responseTimeoutTask?.cancel()
        responseTimeoutTask = nil
        activeResponse.continuation.resume(with: result)
    }

    private func failPendingRequests(with error: any Error) {
        let pending = pendingRequests
        pendingRequests.removeAll()
        for continuation in pending.values {
            continuation.resume(throwing: error)
        }
    }

    private func setStatus(_ newStatus: OpenClawConnectionStatus) {
        guard newStatus != status else { return }
        status = newStatus
        onStatusChange?(newStatus)
    }

    private func send(
        _ request: OpenClawGatewayRequest,
        through socket: URLSessionWebSocketTask
    ) async throws {
        let data = try JSONEncoder().encode(request)
        guard let text = String(data: data, encoding: .utf8) else {
            throw OpenClawClientError.malformedGatewayMessage
        }
        try await socket.send(.string(text))
    }

    /// Reads the public greeting. Discovery has no access to cookies or stored credentials.
    nonisolated static func recognizesGateway(at endpoint: URL) async -> Bool {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: GatewayRedirectDelegate(), delegateQueue: nil)
        let socket = session.webSocketTask(with: endpoint)
        socket.maximumMessageSize = 16384
        defer { session.invalidateAndCancel() }
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return false }
            socket.resume()
            let deadline = Task {
                try await Task.sleep(for: .seconds(2))
                socket.cancel()
            }
            defer { deadline.cancel() }
            let frame = try? await receiveFrame(from: socket)
            return frame?.challengeNonce != nil
        } onCancel: {
            socket.cancel()
        }
    }

    nonisolated private static func receiveFrame(
        from socket: URLSessionWebSocketTask
    ) async throws -> OpenClawGatewayFrame {
        let message = try await socket.receive()
        let data: Data

        switch message {
        case .string(let text):
            data = Data(text.utf8)
        case .data(let receivedData):
            data = receivedData
        @unknown default:
            throw OpenClawClientError.malformedGatewayMessage
        }

        do {
            return try JSONDecoder().decode(OpenClawGatewayFrame.self, from: data)
        } catch {
            throw OpenClawClientError.malformedGatewayMessage
        }
    }

    private func clientError(from gatewayError: OpenClawGatewayError?) -> OpenClawClientError {
        guard let gatewayError else { return .malformedGatewayMessage }
        let detailCode = gatewayError.details?["code"]?.stringValue
        let requestID = gatewayError.details?["requestId"]?.stringValue

        if detailCode == "PAIRING_REQUIRED"
            || gatewayError.code == "PAIRING_REQUIRED"
            || gatewayError.message.localizedCaseInsensitiveContains("pairing required") {
            return .pairingRequired(requestID)
        }
        if ["AUTH_TOKEN_MISSING", "AUTH_TOKEN_MISMATCH", "AUTH_DEVICE_TOKEN_MISMATCH"].contains(detailCode)
            || gatewayError.message.localizedCaseInsensitiveContains("gateway token missing")
            || gatewayError.message.localizedCaseInsensitiveContains("gateway token mismatch") {
            return .credentialRequired(.token)
        }
        if detailCode == "AUTH_PASSWORD_MISSING" || detailCode == "AUTH_PASSWORD_MISMATCH" {
            return .credentialRequired(.password)
        }
        return .gateway(gatewayError.message)
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private final class GatewayRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
