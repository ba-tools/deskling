import Foundation
import Testing
@testable import Deskling

struct OpenClawClientTests {
    @MainActor @Test
    func discoveryChecksOnlyValidConfiguredPortsAndTheDefault() {
        let agent: [String: Any] = ["ProgramArguments": ["openclaw", "gateway", "--port", "54321"],
                                     "EnvironmentVariables": ["OPENCLAW_GATEWAY_PORT": "65536"]]
        #expect(GatewayDiscovery.localPorts(environment: ["OPENCLAW_GATEWAY_PORT": "54321"],
                                            launchAgent: agent, configPort: 33441) == [54321, 33441, 18789])
        #expect(GatewayDiscovery.localPorts(environment: [:], launchAgent: nil, configPort: -1) == [18789])
    }

    @Test
    func bonjourUsesTheResolvedHostAndPortForTLS() {
        let gateway = NearbyGateway(name: "Desk", hostName: "Office.local.", port: 4443)
        #expect(gateway?.endpoint.absoluteString == "wss://office.local:4443")
        for host in ["foo.local/path", "name@other.local", "127.0.0.1", "test.local#token", "a.localhost", "a..local"] {
            #expect(NearbyGateway(name: "Desk", hostName: host, port: 443) == nil)
        }
        #expect(NearbyGateway(name: "Desk", hostName: "office.local.", port: 0) == nil)
    }

    @Test
    func tailnetMatchesOnlyUniquePrivateAddressesFromTheLocalClient() throws {
        let data = Data(#"""
        {"Peer":{
          "a":{"DNSName":"mini.example.ts.net.","TailscaleIPs":["100.64.0.1"],
               "Addrs":["192.168.1.2:1234","203.0.113.1:1234"],"CurAddr":"10.0.0.1:1234"},
          "b":{"DNSName":"laptop.example.ts.net.","Addrs":["10.0.0.1:3456"]},
          "c":{"DNSName":"wrong.example.","Addrs":["10.0.1.1:5678"]}
        }}
        """#.utf8)
        let status = try JSONDecoder().decode(TailnetPeers.self, from: data)
        for ip in ["192.168.1.2", "100.64.0.1"] {
            #expect(status.secureEndpoint(for: [ip])?.absoluteString == "wss://mini.example.ts.net")
        }
        for ip in ["10.0.0.1", "10.0.1.1", "203.0.113.1", "192.168.1.3"] {
            #expect(status.secureEndpoint(for: [ip]) == nil)
        }
    }

    @Test
    func gatewayAddressesNormalizeToTheSameCredentialScope() throws {
        #expect(try GatewayAddress.parse(" HTTPS://Example.org:443/ ").absoluteString == "wss://example.org")
        #expect(try GatewayAddress.parse("gateway.test/app").absoluteString == "wss://gateway.test/app")
        #expect(try GatewayAddress.parse("localhost:18789").absoluteString == "ws://localhost:18789")
        #expect(try GatewayAddress.parse("http://[::1]:18789").absoluteString == "ws://[::1]:18789")
    }

    @Test(arguments: ["", "ftp://server", "http://remote.test", "ws://localhost.example.org",
                      "https://user:password@server", "https://server/#token=test",
                      "https://server?token=test", "ws://localhost:99999", "https://server:",
                      "https://server:999999999999999999999", "https://a%2fb"])
    func rejectsUnsafeOrMalformedGatewayAddresses(_ value: String) {
        #expect(throws: GatewayAddress.self) { try GatewayAddress.parse(value) }
    }

    @MainActor
    @Test
    func failedReplacementKeepsTheLastWorkingAddressAndDisconnectClearsIt() {
        let suite = "BATTests.gateway." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("wss://saved.example", forKey: "BAT.gatewayAddress")
        let gateway = GatewayConnection(defaults: defaults)
        gateway.connect(address: "http://remote.example", secret: "", beforeSwitch: { _ in
            Issue.record("Invalid address replaced the working gateway")
        }, onConnected: { Issue.record("Invalid address connected") })
        #expect(gateway.client?.endpoint.absoluteString == "wss://saved.example")
        #expect(!gateway.feedback.isEmpty)
        #expect(gateway.status == .disconnected)
        gateway.disconnect()
        #expect(GatewayConnection(defaults: defaults).client == nil)
    }

    @Test
    func deviceSignaturePayloadMatchesOpenClawProtocolV3() {
        let payload = OpenClawDeviceAuth.payloadV3(
            deviceID: "device-123",
            clientID: "openclaw-macos",
            clientMode: "ui",
            role: "operator",
            scopes: ["operator.read", "operator.write"],
            signedAtMilliseconds: 1_754_200_000_000,
            token: "device-token",
            nonce: "challenge-nonce",
            platform: " macOS ",
            deviceFamily: " Desktop "
        )

        #expect(
            payload
                == "v3|device-123|openclaw-macos|ui|operator|operator.read,operator.write|1754200000000|device-token|challenge-nonce|macos|desktop"
        )
    }

    @Test
    func jsonValueRoundTripsGatewayPayloads() throws {
        let original: JSONValue = .object([
            "connected": .bool(true),
            "count": .integer(2),
            "values": .array([.string("BAT"), .null]),
        ])

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)

        #expect(decoded == original)
    }

    @Test
    func assistantTextJoinsOnlyTextContentBlocks() {
        let message: JSONValue = .object([
            "content": .array([
                .object(["type": .string("text"), "text": .string("First")]),
                .object(["type": .string("toolCall"), "name": .string("ignored")]),
                .object(["type": .string("text"), "text": .string("Second")]),
            ]),
        ])

        #expect(OpenClawMessageParser.assistantText(from: message) == "First\nSecond")
    }
}
