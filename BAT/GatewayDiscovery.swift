import Foundation
import Observation

struct NearbyGateway: Hashable {
    let name: String
    let addresses: Set<String>
    let endpoint: URL

    init?(name: String, hostName: String, port: Int, addresses: Set<String> = []) {
        let host = (hostName.hasSuffix(".") ? String(hostName.dropLast()) : hostName).lowercased()
        let labels = host.components(separatedBy: ".")
        guard (1...65535).contains(port), host.utf8.count <= 253, labels.count >= 2,
              labels.last != "localhost", labels.last?.contains(where: \.isLetter) == true,
              labels.allSatisfy({ label in
                  (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
                      && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }),
              let url = try? GatewayAddress.parse("wss://\(host):\(port)") else { return nil }
        let cleanName = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        self.addresses = addresses
        self.name = cleanName.isEmpty ? host : String(String(cleanName).prefix(63))
        endpoint = url
    }
}

@MainActor
private final class BonjourGateways: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var resolved: [NetService: NearbyGateway] = [:]
    private(set) var unavailable = false

    func find() async -> Set<NearbyGateway> {
        browser.delegate = self
        browser.searchForServices(ofType: "_openclaw-gw._tcp.", inDomain: "local.")
        defer {
            browser.delegate = nil
            browser.stop()
            for service in services { service.delegate = nil; service.stop() }
        }
        try? await Task.sleep(for: .seconds(5))
        return Set(resolved.values)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard !services.contains(service), services.count < 32 else { return }
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 4)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        service.stop()
        resolved.removeValue(forKey: service)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        unavailable = true
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard services.contains(sender), let host = sender.hostName else { return }
        let addresses = (sender.addresses ?? []).compactMap { data in
            data.withUnsafeBytes { buffer -> String? in
                guard buffer.count >= MemoryLayout<sockaddr>.size,
                      let address = buffer.bindMemory(to: sockaddr.self).baseAddress else { return nil }
                var ip = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard getnameinfo(address, socklen_t(buffer.count), &ip, socklen_t(ip.count),
                                  nil, 0, NI_NUMERICHOST) == 0 else { return nil }
                return String(decoding: ip.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        resolved[sender] = NearbyGateway(name: sender.name, hostName: host, port: sender.port, addresses: Set(addresses))
    }
}

@Observable @MainActor
final class GatewayDiscovery {
    var message = ""
    private(set) var choices: [URL] = []

    struct LocalConfiguration: Decodable {
        struct Gateway: Decodable { let port: Int? }
        let gateway: Gateway?
    }

    static func localPorts(environment: [String: String], launchAgent: [String: Any]?, configPort: Int?) -> [Int] {
        let arguments = launchAgent?["ProgramArguments"] as? [String] ?? []
        let flag = arguments.firstIndex(of: "--port")
        let argument = flag.flatMap { arguments.dropFirst($0 + 1).first }
        let serviceEnv = launchAgent?["EnvironmentVariables"] as? [String: String]
        var ports: [Int] = []
        for value in [argument, environment["OPENCLAW_GATEWAY_PORT"], serviceEnv?["OPENCLAW_GATEWAY_PORT"], configPort.map(String.init), "18789"] {
            if let value, let port = Int(value), (1...65535).contains(port), !ports.contains(port) {
                ports.append(port)
            }
        }
        return ports
    }

    func find() async {
        choices = []
        message = "Looking for OpenClaw on this Mac…"
        let plistURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/ai.openclaw.gateway.plist")
        let plist = (try? Data(contentsOf: plistURL)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any]
        }
        let env = ProcessInfo.processInfo.environment
        let state = env["OPENCLAW_STATE_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".openclaw")
        let config = env["OPENCLAW_CONFIG_PATH"].map { URL(fileURLWithPath: $0) }
            ?? state.appendingPathComponent("openclaw.json")
        let ports = Self.localPorts(environment: env, launchAgent: plist, configPort: Self.configuredPort(at: config))
        var found = await Self.verified(ports.compactMap { URL(string: "ws://localhost:\($0)") })
        if found.isEmpty, !Task.isCancelled {
            found = await Self.verified(ports.compactMap { URL(string: "wss://localhost:\($0)") })
        }
        guard !Task.isCancelled else { return }
        if !found.isEmpty {
            choices = found
            message = found.count == 1 ? "Found OpenClaw on this Mac." : "Choose a gateway on this Mac."
            return
        }

        message = "Looking for OpenClaw on your local network…"
        var browser = BonjourGateways()
        var nearby = await browser.find()
        if nearby.isEmpty, !browser.unavailable, !Task.isCancelled {
            // First-use network permission can arrive after the first browse window.
            browser = BonjourGateways()
            nearby = await browser.find()
        }
        guard !Task.isCancelled else { return }
        let endpoints = Set(nearby.map(\.endpoint)).sorted { $0.absoluteString < $1.absoluteString }
        var verified = await Self.verified(endpoints)
        guard !Task.isCancelled else { return }
        let unresolved = nearby.filter { !verified.contains($0.endpoint) }
        if !unresolved.isEmpty, let status = await TailnetPeers.current(), !Task.isCancelled {
            let alternatives = Set(unresolved.compactMap { status.secureEndpoint(for: $0.addresses) })
                .subtracting(verified).sorted { $0.absoluteString < $1.absoluteString }
            verified += await Self.verified(alternatives)
        }
        guard !Task.isCancelled else { return }
        choices = verified
        if !verified.isEmpty {
            message = verified.count == 1 ? "Found OpenClaw on your network." : "Choose a gateway on your network."
        } else if !nearby.isEmpty {
            let names = Set(nearby.map(\.name)).sorted().joined(separator: ", ")
            message = "Found \(names). Enter the gateway’s HTTPS address to connect securely."
        } else if browser.unavailable {
            message = "Network discovery is unavailable. Enter an address or allow Local Network access in System Settings."
        } else {
            message = "No gateway found. Enter its address or search again."
        }
    }

    private static func configuredPort(at file: URL) -> Int? {
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true, let size = values?.fileSize, size < 2_000_000,
              let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return (try? decoder.decode(LocalConfiguration.self, from: data))?.gateway?.port
    }

    private static func verified(_ candidates: [URL]) async -> [URL] {
        await withTaskGroup(of: URL?.self) { group in
            for url in candidates {
                group.addTask { await OpenClawClient.recognizesGateway(at: url) ? url : nil }
            }
            var found = Set<URL>()
            for await url in group {
                if let url { found.insert(url) }
            }
            return candidates.filter { found.contains($0) }
        }
    }
}
