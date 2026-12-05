import AppKit
import SwiftUI
import Sparkle

enum BATTheme: String, CaseIterable, Identifiable {
    case auto
    case light
    case dark

    var id: Self { self }

    var displayName: String {
        switch self {
        case .auto: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var systemImage: String {
        switch self {
        case .auto: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .auto: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var appearance: NSAppearance? {
        switch self {
        case .auto: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

@main
@MainActor
struct BATApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            PetMenuContent(controller: .shared)
        } label: {
            Image("MenuBarIcon")
                .renderingMode(.template)
                .accessibilityLabel("Deskling")
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
struct PetMenuContent: View {
    let controller: PetWindowController

    var body: some View {
        Button(controller.isVisible ? "Hide" : "Show") {
            controller.toggleVisibility()
        }
        .keyboardShortcut("b", modifiers: [.control, .option])

        Button(controller.conversationPhase.isActive ? "Cancel Conversation" : "Talk") {
            controller.handleTalkAction()
        }
        .keyboardShortcut(.space, modifiers: [.control, .option])

        Button(controller.isChatPresented ? "Close Chat" : "Chat") {
            controller.toggleChat()
        }

        Picker("Mode", selection: communicationModeBinding) {
            ForEach(CommunicationMode.allCases) { mode in
                Label(mode.displayName, systemImage: mode.systemImage)
                    .tag(mode)
            }
        }

        Picker("Pet artwork", selection: Binding(get: { controller.artwork }, set: { controller.setArtwork($0) })) {
            ForEach(PetArtwork.allCases, id: \.self) { artwork in
                Text(artwork.rawValue).tag(artwork)
            }
        }

        Picker("Theme", selection: themeBinding) {
            ForEach(BATTheme.allCases) { theme in
                Label(theme.displayName, systemImage: theme.systemImage)
                    .tag(theme)
            }
        }

        if controller.hasUnreadMessages {
            Button("Unread Messages (\(controller.unreadMessageCount))") {
                controller.showChat()
            }
        }

        Button(controller.gateway.client == nil ? "Connect OpenClaw…" : "OpenClaw Settings…") {
            controller.showGatewaySetup()
        }

        Toggle("Use local Pocket TTS voice", isOn: Binding(
            get: { controller.usesPocketVoice },
            set: { controller.usesPocketVoice = $0 }
        ))

        if controller.conversationPhase.isActive {
            Text("Voice: \(controller.conversationPhase.statusText)")
        }

        Divider()

        Button("Meet BAT") {
            controller.showWelcome()
        }

        Button(controller.isDemoRunning ? "Stop Animation Demo" : "Play Animation Demo") {
            controller.toggleAnimationDemo()
        }

        if controller.isDemoRunning {
            Text("Now: \(controller.animationState.displayName)")
        }

        Divider()

        Button("About Deskling") { DesklingAbout.show() }

        if AppUpdates.isConfigured {
            Button("Check for Updates…") { AppUpdates.controller.checkForUpdates(nil) }
        }

        Button("Quit Deskling") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private var communicationModeBinding: Binding<CommunicationMode> {
        Binding(
            get: { controller.communicationMode },
            set: { mode in controller.setCommunicationMode(mode) }
        )
    }

    private var themeBinding: Binding<BATTheme> {
        Binding(
            get: { controller.theme },
            set: { theme in controller.setTheme(theme) }
        )
    }
}

@MainActor
private enum AppUpdates {
    static let isConfigured = !(Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? "").isEmpty
    static let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                         userDriverDelegate: nil)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var globalHotKeyManager: GlobalHotKeyManager?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isRunningUnitTests else { return }

        let controller = PetWindowController.shared
        controller.start()

        do {
            globalHotKeyManager = try GlobalHotKeyManager(controller: controller)
        } catch {
            NSLog("BAT could not register its global keyboard shortcuts: %@", error.localizedDescription)
        }

        if CommandLine.arguments.contains("--animation-demo") {
            controller.playAnimationDemo()
        }

        if CommandLine.arguments.contains("--conversation-demo") {
            controller.startConversation()
        }

        if CommandLine.arguments.contains("--chat-demo") {
            controller.showChat()
        }
    }

    private static var isRunningUnitTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }
}
