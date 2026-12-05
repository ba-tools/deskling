import Foundation

/// Uses the local Tailscale client to associate a Bonjour address with a known peer.
struct TailnetPeers: Decodable, Sendable {
    struct Peer: Decodable, Sendable {
        let dnsName: String
        let tailnetIPs: [String]?
        let endpoints: [String]?
        let currentEndpoint: String?

        private enum CodingKeys: String, CodingKey {
            case dnsName = "DNSName"
            case tailnetIPs = "TailscaleIPs"
            case endpoints = "Addrs"
            case currentEndpoint = "CurAddr"
        }
    }

    private let peers: [String: Peer]?

    private enum CodingKeys: String, CodingKey { case peers = "Peer" }

    func secureEndpoint(for addresses: Set<String>) -> URL? {
        let matches = peers?.values.filter { peer in
            if !addresses.isDisjoint(with: peer.tailnetIPs ?? []) { return true }
            // Public endpoints can be shared by multiple machines behind the same router.
            let endpoints = (peer.endpoints ?? []) + [peer.currentEndpoint].compactMap { $0 }
            return endpoints.contains { endpoint in
                guard let colon = endpoint.lastIndex(of: ":") else { return false }
                let ip = String(endpoint[..<colon]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                return addresses.contains(ip) && Self.isPrivateLANAddress(ip)
            }
        } ?? []
        guard matches.count == 1, let peer = matches.first,
              let url = NearbyGateway(name: "", hostName: peer.dnsName, port: 443)?.endpoint,
              url.host()?.hasSuffix(".ts.net") == true else { return nil }
        return url
    }

    private static func isPrivateLANAddress(_ ip: String) -> Bool {
        if ip.contains(":") { return ip.hasPrefix("fc") || ip.hasPrefix("fd") }
        let octets = ip.split(separator: ".").compactMap { UInt8($0) }
        guard octets.count == 4 else { return false }
        return octets[0] == 10 || (octets[0] == 172 && (16...31).contains(octets[1]))
            || (octets[0] == 192 && octets[1] == 168)
    }

    static func current() async -> TailnetPeers? {
        let cli = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
        guard FileManager.default.isExecutableFile(atPath: cli) else { return nil }
        let process = Process()
        return await withTaskCancellationHandler {
            await Task.detached(priority: .utility) {
                let output = Pipe()
                process.executableURL = URL(fileURLWithPath: cli)
                process.arguments = ["status", "--json"]
                process.standardOutput = output
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch { return nil }
                let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 3, execute: timeout)
                defer { timeout.cancel() }
                let data = try? output.fileHandleForReading.readToEnd()
                process.waitUntilExit()
                guard process.terminationStatus == 0, let data else { return nil }
                return try? JSONDecoder().decode(TailnetPeers.self, from: data)
            }.value
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
