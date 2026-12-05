import Foundation

enum CommunicationMode: String, CaseIterable, Identifiable {
    case text
    case voice

    var id: Self { self }

    var displayName: String {
        switch self {
        case .text: "Text"
        case .voice: "Voice"
        }
    }

    var systemImage: String {
        switch self {
        case .text: "keyboard"
        case .voice: "waveform"
        }
    }

    var speaksResponses: Bool { self == .voice }
}

struct ChatAttentionState: Equatable {
    private(set) var unreadCount = 0

    var hasUnreadMessages: Bool { unreadCount > 0 }

    mutating func receiveAssistantResponse(whileChatIsPresented: Bool) {
        guard !whileChatIsPresented else { return }
        unreadCount += 1
    }

    mutating func markAllRead() {
        unreadCount = 0
    }
}

struct ChatMessage: Identifiable, Equatable {
    enum Role: Equatable {
        case user
        case assistant
    }

    let id: UUID
    let role: Role
    var text: String

    init(id: UUID = UUID(), role: Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }
}

enum ConversationPhase: CaseIterable, Equatable {
    case idle
    case listening
    case thinking
    case speaking
    case error

    var isActive: Bool { self != .idle }

    var statusText: String {
        switch self {
        case .idle: "Ready"
        case .listening: "Listening…"
        case .thinking: "Thinking…"
        case .speaking: "Speaking…"
        case .error: "Needs attention"
        }
    }

    var animationState: PetAnimationState {
        switch self {
        case .idle: .idle
        case .listening: .waiting
        case .thinking: .review
        case .speaking: .running
        case .error: .failed
        }
    }
}
