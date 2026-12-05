import AppKit
import SwiftUI

@MainActor
enum DesklingAbout {
    private static let window: NSWindow = {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "About Deskling"
        window.isReleasedWhenClosed = false
        return window
    }()

    static func show() {
        if !window.isVisible {
            let content = NSHostingView(rootView: AboutView { window.close() })
            window.contentView = content
            window.setContentSize(content.fittingSize)
            window.center()
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

private struct AboutView: View {
    let close: () -> Void
    @State private var showingLicense = false

    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

    var body: some View {
        VStack(spacing: 10) {
            if showingLicense {
                Text("MIT License").font(.headline)
                ScrollView {
                    Text(verbatim: licenseText)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 205)
                Button("Back") { showingLicense = false }
                    .keyboardShortcut(.cancelAction)
            } else {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .frame(width: 56, height: 56)
                    .accessibilityHidden(true)
                Text("Deskling").font(.title2.bold())
                Text("by BA Tools").foregroundStyle(.secondary)
                if let version, let build {
                    Text("Version \(version) (\(build))").font(.caption)
                }
                Text("Meet BAT, a little pet that lives on your Mac.")
                HStack(spacing: 14) {
                    Link("Website", destination: URL(string: "https://batools.org/apps/deskling")!)
                    Link("GitHub", destination: URL(string: "https://github.com/ba-tools/deskling")!)
                    Link("Privacy", destination: URL(string: "https://batools.org/apps/deskling/privacy")!)
                }
                Divider()
                HStack {
                    Text("© 2026 BA Tools")
                    Button("MIT License") { showingLicense = true }.buttonStyle(.link)
                }
                .font(.caption)
                Button("Done") { close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 368, height: 328)
    }

    private var licenseText: String {
        guard let url = Bundle.main.url(forResource: "LICENSE", withExtension: nil),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return "The bundled license could not be opened."
        }
        return text
    }
}
