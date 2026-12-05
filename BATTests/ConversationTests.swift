import SwiftUI
import Testing
@testable import Deskling

struct ConversationTests {
    @MainActor
    @Test
    func welcomeWindowFitsOnScreenAfterSwiftUILayout() async throws {
        let suite = "BATTests.welcomeLayout." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = PetWindowController(defaults: defaults)
        controller.start()
        defer {
            controller.closeBubble()
            controller.hide()
        }

        let panel = try #require(NSApp.windows.first { window in
            let host = window.contentView as? NSHostingView<ChatBubbleView>
            return host?.rootView.controller === controller
        })
        // Hosting views update their window constraints on the next layout pass.
        try await Task.sleep(for: .milliseconds(150))
        panel.contentView?.layoutSubtreeIfNeeded()
        let screen = try #require(panel.screen)
        #expect(panel.frame.size == CGSize(width: 390, height: 170))
        #expect(screen.visibleFrame.contains(panel.frame))

        controller.showChat()
        try await Task.sleep(for: .milliseconds(150))
        #expect(controller.showsGatewayForm)
        #expect(panel.frame.height == 340)
        #expect(screen.visibleFrame.contains(panel.frame))
    }

    @MainActor
    @Test
    func firstLaunchOffersOfflinePlayAndRemembersTheChosenBubble() async throws {
        let suite = "BATTests.welcome." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = PetWindowController(defaults: defaults)
        first.start()
        #expect(first.isVisible)
        #expect(first.presentedBubble == .welcome)
        #expect(first.animationState == .waving)
        first.jump()
        #expect(first.animationState == .jumping)
        first.closeBubble()
        first.handlePetInteraction()
        #expect(first.presentedBubble == .welcome)
        first.showChat()
        #expect(first.presentedBubble == .chat)
        #expect(first.conversationPhase == .idle)
        await Task.yield()
        #expect(first.openClawStatus == .disconnected)
        first.closeBubble()
        first.hide()

        let returning = PetWindowController(defaults: defaults)
        returning.start()
        #expect(returning.presentedBubble == nil)
        returning.handlePetInteraction()
        #expect(returning.presentedBubble == .chat)
        returning.showWelcome()
        returning.closeBubble()
        returning.handlePetInteraction()
        #expect(returning.presentedBubble == .welcome)
        returning.closeBubble()
        returning.hide()
    }

    @Test
    func everyConversationPhaseUsesTheMatchingPetAnimation() {
        #expect(ConversationPhase.idle.animationState == .idle)
        #expect(ConversationPhase.listening.animationState == .waiting)
        #expect(ConversationPhase.thinking.animationState == .review)
        #expect(ConversationPhase.speaking.animationState == .running)
        #expect(ConversationPhase.error.animationState == .failed)
    }

    @Test
    func onlyIdleIsAnInactiveConversationPhase() {
        let activePhases = ConversationPhase.allCases.filter(\.isActive)

        #expect(ConversationPhase.idle.isActive == false)
        #expect(activePhases == [.listening, .thinking, .speaking, .error])
    }

    @Test
    func chatMessageIdentityRemainsStableWhenStreamingTextChanges() {
        var message = ChatMessage(role: .assistant, text: "Hello")
        let id = message.id

        message.text = "Hello from OpenClaw"

        #expect(message.id == id)
        #expect(message.text == "Hello from OpenClaw")
    }

    @Test
    func communicationModesDescribeTheirResponseBehavior() {
        #expect(CommunicationMode.text.displayName == "Text")
        #expect(CommunicationMode.voice.displayName == "Voice")
        #expect(CommunicationMode.text.speaksResponses == false)
        #expect(CommunicationMode.voice.speaksResponses)
    }

    @Test
    func themesDescribeTheirAppearance() {
        #expect(BATTheme.allCases == [.auto, .light, .dark])
        #expect(BATTheme.auto.displayName == "Auto")
        #expect(BATTheme.light.colorScheme == .light)
        #expect(BATTheme.dark.colorScheme == .dark)
        #expect(BATTheme.auto.colorScheme == nil)
    }

    @Test
    func onlyResponsesReceivedBehindAClosedChatBecomeUnread() {
        var attention = ChatAttentionState()

        attention.receiveAssistantResponse(whileChatIsPresented: true)
        #expect(attention.unreadCount == 0)

        attention.receiveAssistantResponse(whileChatIsPresented: false)
        attention.receiveAssistantResponse(whileChatIsPresented: false)
        #expect(attention.unreadCount == 2)
        #expect(attention.hasUnreadMessages)

        attention.markAllRead()
        #expect(attention.unreadCount == 0)
        #expect(attention.hasUnreadMessages == false)
    }
}
