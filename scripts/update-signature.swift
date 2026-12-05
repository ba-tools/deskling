import CryptoKit
import Foundation

// Packaging verifies the archive against the public key actually embedded in BAT.
enum SignatureError: Error { case invalidKey, invalidFeed, invalidURL }

let args = Array(CommandLine.arguments.dropFirst())
if args.count == 3 {
    for value in args.dropFirst() {
        guard let url = URLComponents(string: value, encodingInvalidCharacters: false),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
        else { throw SignatureError.invalidURL }
    }
    let text = try String(contentsOfFile: args[0], encoding: .utf8)
    guard let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
        throw SignatureError.invalidKey
    }
    let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else if args.count == 4 {
    let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: args[0])), format: nil)
    let feed = try XMLDocument(contentsOf: URL(fileURLWithPath: args[1]))
    let archive = try Data(contentsOf: URL(fileURLWithPath: args[2]), options: .mappedIfSafe)
    let ns = "http://www.andymatuschak.org/xml-namespaces/sparkle"
    guard let plist = info as? [String: Any], let key = plist["SUPublicEDKey"] as? String,
          let keyData = Data(base64Encoded: key),
          let item = try feed.nodes(forXPath: "/rss/channel/item").first as? XMLElement,
          item.elements(forLocalName: "version", uri: ns).first?.stringValue == plist["CFBundleVersion"] as? String,
          let enclosure = item.elements(forName: "enclosure").first,
          enclosure.attribute(forName: "url")?.stringValue == args[3],
          enclosure.attribute(forName: "length")?.stringValue == String(archive.count),
          let signature = enclosure.attribute(forLocalName: "edSignature", uri: ns)?.stringValue,
          let signatureData = Data(base64Encoded: signature),
          try Curve25519.Signing.PublicKey(rawRepresentation: keyData).isValidSignature(signatureData, for: archive)
    else { throw SignatureError.invalidFeed }
} else {
    exit(2)
}
