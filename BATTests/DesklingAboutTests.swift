import AppKit
import Testing
@testable import Deskling

struct DesklingAboutTests {
    @Test @MainActor
    func aboutOpensOneUsableWindowWithTheBundledLicense() throws {
        DesklingAbout.show()
        let about = try #require(NSApp.windows.first { $0.title == "About Deskling" && $0.isVisible })
        defer { about.close() }
        let size = try #require(about.contentView?.bounds.size)
        #expect(size.width >= 300 && size.height >= 280)
        DesklingAbout.show()
        #expect(NSApp.windows.filter { $0.title == "About Deskling" && $0.isVisible }.count == 1)
        let license = try #require(Bundle.main.url(forResource: "LICENSE", withExtension: nil))
        let text = try String(contentsOf: license, encoding: .utf8)
        #expect(text.contains("MIT License") && text.contains("BA Tools"))
    }
}
