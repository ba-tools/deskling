import AppKit
import Observation
import SwiftUI

enum PetBubble: String {
    case welcome
    case chat
}

@Observable
@MainActor
final class PetWindowController {
    static let shared = PetWindowController()

    static let petHeight: CGFloat = 170

    private static let windowSize = CGSize(width: 300, height: 270)
    private static let chatPanelWidth: CGFloat = 390
    private static let maximumTranscriptHeight: CGFloat = 280
    private static let communicationModeDefaultsKey = "BAT.communicationMode"
    private static let themeDefaultsKey = "BAT.theme"

    private static let welcomeShownKey = "BAT.hasShownWelcome"
    private static let preferredBubbleKey = "BAT.preferredBubble"

    private static let demoSequence: [(state: PetAnimationState, seconds: Double)] = [
        (.idle, 2.5),
        (.runningRight, 2),
        (.runningLeft, 2),
        (.waving, 2),
        (.jumping, 2),
        (.failed, 2),
        (.waiting, 2),
        (.running, 2),
        (.review, 2.5),
    ]

    private(set) var isVisible = false
    private(set) var isDemoRunning = false
    private var animationStartedAt = Date()
    private(set) var artwork: PetArtwork
    private static let artworkKey = "BAT.artwork"
    private(set) var animationState: PetAnimationState = .idle
    private(set) var conversationPhase: ConversationPhase = .idle
    private(set) var conversationText = ConversationPhase.idle.statusText
    let gateway: GatewayConnection
    var openClawStatus: OpenClawConnectionStatus { gateway.status }
    private var isEditingGateway = false
    var showsGatewayForm: Bool { isChatPresented && (isEditingGateway || gateway.client == nil) }
    var usesPocketVoice: Bool {
        didSet { defaults.set(usesPocketVoice, forKey: "BAT.usesPocketVoice") }
    }
    private(set) var presentedBubble: PetBubble?
    private var preferredBubble: PetBubble
    var isChatPresented: Bool { presentedBubble == .chat }
    private(set) var isTextResponsePending = false
    private(set) var chatMessages: [ChatMessage] = []
    private(set) var communicationMode: CommunicationMode
    private(set) var theme: BATTheme
    private(set) var chatAttention = ChatAttentionState()

    var unreadMessageCount: Int { chatAttention.unreadCount }
    var hasUnreadMessages: Bool { chatAttention.hasUnreadMessages }

    var chatTranscriptHeight: CGFloat {
        guard !chatMessages.isEmpty else { return 112 }

        let contentHeight = chatMessages.reduce(CGFloat.zero) { height, message in
            height + Self.estimatedMessageHeight(message.text) + 9
        }
        return min(Self.maximumTranscriptHeight, max(112, contentHeight + 24))
    }

    private var appearanceTransition: PetAppearanceTransition = .settled(0)

    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var hostingView: NSHostingView<PetView>?
    @ObservationIgnored private var chatPanel: BATChatPanel?
    @ObservationIgnored private var chatHostingView: NSHostingView<ChatBubbleView>?
    @ObservationIgnored private var screenParametersObserver: NSObjectProtocol?
    @ObservationIgnored private var demoTask: Task<Void, Never>?
    @ObservationIgnored private var visibilityTask: Task<Void, Never>?
    @ObservationIgnored private var notificationTask: Task<Void, Never>?
    @ObservationIgnored private var conversationTask: Task<Void, Never>?
    @ObservationIgnored private var textChatTask: Task<Void, Never>?
    @ObservationIgnored private var activeConversationID: UUID?
    @ObservationIgnored private var activeTextResponseID: UUID?
    @ObservationIgnored private var activeVoiceResponseID: UUID?
    @ObservationIgnored private var dragStartMouseLocation: CGPoint?
    @ObservationIgnored private var dragStartPanelOrigin: CGPoint?
    @ObservationIgnored private var lastDragMouseLocation: CGPoint?
    @ObservationIgnored private let speechRecognition = SpeechRecognitionService()
    @ObservationIgnored private let speechOutput = SpeechOutputService()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        gateway = GatewayConnection(defaults: defaults)
        usesPocketVoice = defaults.bool(forKey: "BAT.usesPocketVoice")
        artwork = defaults.string(forKey: Self.artworkKey).flatMap(PetArtwork.init(rawValue:)) ?? .painted
        preferredBubble = defaults.string(forKey: Self.preferredBubbleKey)
            .flatMap(PetBubble.init(rawValue:)) ?? .welcome
        let storedMode = defaults.string(forKey: Self.communicationModeDefaultsKey)
        communicationMode = CommunicationMode(rawValue: storedMode ?? "") ?? .text
        let storedTheme = defaults.string(forKey: Self.themeDefaultsKey)
        theme = BATTheme(rawValue: storedTheme ?? "") ?? .auto
    }

    func start() {
        createPanelIfNeeded()
        observeScreenChanges()
        show()
        if !defaults.bool(forKey: Self.welcomeShownKey) {
            showWelcome(activate: false)
            defaults.set(true, forKey: Self.welcomeShownKey)
        }
    }

    func toggleVisibility() {
        isVisible ? hide() : show()
    }

    func toggleAnimationDemo() {
        isDemoRunning ? stopAnimationDemo() : playAnimationDemo()
    }

    func handleTalkAction() {
        showChat()

        guard communicationMode == .voice else { return }
        conversationPhase.isActive ? cancelConversation() : startConversation()
    }

    func handlePetInteraction() {
        if hasUnreadMessages {
            showChat()
            return
        }

        if presentedBubble != nil {
            closeBubble()
        } else if preferredBubble == .welcome {
            showWelcome()
        } else {
            showChat()
        }
    }

    func showWelcome(activate: Bool = true) {
        gateway.cancelCheck()
        isEditingGateway = false
        presentBubble(.welcome, activate: activate)
        if !conversationPhase.isActive && !isTextResponsePending && !isDemoRunning {
            playPetReaction(.waving)
        }
    }

    func jump() {
        guard !conversationPhase.isActive && !isTextResponsePending && animationState != .jumping else { return }
        playPetReaction(.jumping)
    }

    func toggleChat() {
        isChatPresented ? closeBubble() : showChat()
    }

    func showGatewaySetup() {
        gateway.cancelCheck()
        isEditingGateway = true
        presentBubble(.chat, activate: true)
    }

    func connectGateway(address: String, secret: String, kind: GatewaySecretKind) {
        gateway.connect(address: address, secret: secret, kind: kind) { [weak self] url in
            guard let self else { return }
            self.cancelCurrentInteraction()
            if url != self.gateway.client?.endpoint {
                self.chatMessages.removeAll()
                self.chatAttention.markAllRead()
            }
        } onConnected: { [weak self] in
            self?.showChat()
        }
    }

    func disconnectGateway() {
        cancelCurrentInteraction()
        gateway.disconnect()
        chatMessages.removeAll()
        chatAttention.markAllRead()
        showWelcome()
    }

    func showChat() {
        gateway.cancelCheck()
        isEditingGateway = false
        chatAttention.markAllRead()
        refreshHostedPet()
        presentBubble(.chat, activate: true)
    }

    private func presentBubble(_ bubble: PetBubble, activate: Bool) {
        if activate {
            preferredBubble = bubble
            defaults.set(bubble.rawValue, forKey: Self.preferredBubbleKey)
        }
        presentedBubble = bubble
        show()
        updateChatPanel(activate: activate)
    }

    func closeBubble() {
        gateway.cancelCheck()
        presentedBubble = nil
        updateChatPanel()
    }

    func setCommunicationMode(_ mode: CommunicationMode) {
        guard communicationMode != mode else { return }

        if mode == .text, conversationPhase.isActive {
            cancelConversation()
        }
        communicationMode = mode
        defaults.set(mode.rawValue, forKey: Self.communicationModeDefaultsKey)
        refreshHostedPet()
        updateChatPanel(activate: isChatPresented)
    }

    func setArtwork(_ artwork: PetArtwork) {
        self.artwork = artwork
        defaults.set(artwork.rawValue, forKey: Self.artworkKey)
        refreshHostedPet()
        updateChatPanel()
    }

    func setTheme(_ theme: BATTheme) {
        guard self.theme != theme else { return }

        self.theme = theme
        defaults.set(theme.rawValue, forKey: Self.themeDefaultsKey)
        panel?.appearance = theme.appearance
        chatPanel?.appearance = theme.appearance
        refreshHostedPet()
    }

    func sendTextMessage(_ message: String) {
        let cleanedMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedMessage.isEmpty else { return }

        guard let openClaw = gateway.client else { showGatewaySetup(); return }
        showChat()
        cancelTextResponse()
        cancelConversation()

        chatMessages.append(ChatMessage(role: .user, text: cleanedMessage))
        let responseID = UUID()
        chatMessages.append(ChatMessage(id: responseID, role: .assistant, text: ""))
        activeTextResponseID = responseID
        isTextResponsePending = true
        notificationTask?.cancel()
        setAnimationState(.review)
        updateChatPanel()

        textChatTask = Task { [weak self] in
            guard let self else { return }

            do {
                let response = try await openClaw.response(
                    to: cleanedMessage
                ) { [weak self] partialResponse in
                    guard let self,
                          self.activeTextResponseID == responseID else { return }
                    self.updateChatMessage(id: responseID, text: partialResponse)
                }

                guard !Task.isCancelled,
                      self.activeTextResponseID == responseID else { return }
                self.updateChatMessage(id: responseID, text: response)
                self.finishTextResponse(id: responseID, response: response)
            } catch is CancellationError {
                return
            } catch {
                guard self.activeTextResponseID == responseID else { return }
                self.updateChatMessage(id: responseID, text: error.localizedDescription)
                self.finishTextResponse(id: responseID, response: nil)
            }
        }
    }

    func cancelCurrentInteraction() {
        cancelTextResponse()
        cancelConversation()
    }

    func startConversation() {
        guard gateway.client != nil else { showGatewaySetup(); return }
        setCommunicationMode(.voice)
        cancelTextResponse()
        cancelConversation()
        stopAnimationDemo()
        showChat()

        let conversationID = UUID()
        activeConversationID = conversationID
        setConversationPhase(.listening, text: "Preparing microphone…")

        conversationTask = Task { [weak self] in
            let permissionState = await SpeechRecognitionService.requestPermissions()
            guard let self,
                  !Task.isCancelled,
                  self.activeConversationID == conversationID
            else { return }

            switch permissionState {
            case .authorized:
                self.beginListening(conversationID: conversationID)
            case .microphoneDenied:
                self.showConversationError(
                    "Microphone access is off. Enable it in System Settings.",
                    conversationID: conversationID
                )
            case .speechRecognitionDenied:
                self.showConversationError(
                    "Speech Recognition access is off. Enable it in System Settings.",
                    conversationID: conversationID
                )
            }
        }
    }

    func cancelConversation() {
        activeConversationID = nil
        if let activeVoiceResponseID {
            markMessageCancelledIfEmpty(id: activeVoiceResponseID)
        }
        activeVoiceResponseID = nil
        conversationTask?.cancel()
        conversationTask = nil
        speechRecognition.stop()
        speechOutput.stop()
        gateway.client?.cancelCurrentResponse()
        setConversationPhase(.idle, text: ConversationPhase.idle.statusText)
    }

    func playAnimationDemo() {
        notificationTask?.cancel()
        demoTask?.cancel()
        cancelConversation()
        show()
        isDemoRunning = true

        demoTask = Task { [weak self] in
            for item in Self.demoSequence {
                guard let self, !Task.isCancelled else { return }
                self.setAnimationState(item.state)

                do {
                    try await Task.sleep(for: .seconds(item.seconds))
                } catch {
                    return
                }
            }

            guard let self, !Task.isCancelled else { return }
            self.setAnimationState(.idle)
            self.isDemoRunning = false
            self.demoTask = nil
        }
    }

    func stopAnimationDemo() {
        demoTask?.cancel()
        demoTask = nil
        isDemoRunning = false
        setAnimationState(.idle)
    }

    func show() {
        createPanelIfNeeded()
        constrainPanelToAvailableScreen()
        panel?.orderFrontRegardless()

        guard !isVisible else {
            updateChatPanel()
            return
        }

        isVisible = true
        transitionVisibility(to: 1)
        updateChatPanel()
    }

    func hide() {
        guard isVisible else { return }

        cancelConversation()
        cancelTextResponse()
        gateway.cancelCheck()
        isVisible = false
        chatPanel?.orderOut(nil)
        transitionVisibility(to: 0)
    }

    private func createPanelIfNeeded() {
        guard panel == nil else { return }

        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.windowSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.backgroundColor = .clear
        panel.appearance = theme.appearance
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.ignoresMouseEvents = false
        panel.level = .floating
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
        ]
        let hostingView = NSHostingView(
            rootView: makePetView()
        )
        panel.contentView = hostingView

        self.hostingView = hostingView
        self.panel = panel
        restorePetPosition()
    }

    private func createChatPanelIfNeeded() {
        guard chatPanel == nil else { return }

        let panel = BATChatPanel(
            contentRect: CGRect(origin: .zero, size: chatPanelSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.appearance = theme.appearance
        panel.isOpaque = false
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.level = .floating
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
        ]

        let hostingView = NSHostingView(rootView: ChatBubbleView(controller: self))
        // The placement calculation owns this panel's size. An intrinsic minimum
        // measured at a narrow width can otherwise push the bubble off screen.
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        self.chatHostingView = hostingView
        self.chatPanel = panel
    }

    private func beginPetDrag(initialHorizontalMovement: CGFloat) {
        guard let panel else { return }
        notificationTask?.cancel()

        if isDemoRunning {
            stopAnimationDemo()
        }

        let mouseLocation = NSEvent.mouseLocation
        dragStartMouseLocation = mouseLocation
        dragStartPanelOrigin = panel.frame.origin
        lastDragMouseLocation = mouseLocation

        if abs(initialHorizontalMovement) > 0.5 {
            setDragAnimation(movingRight: initialHorizontalMovement > 0)
        } else {
            setDragAnimation(movingRight: true)
        }
    }

    private func updatePetDrag() {
        guard let panel,
              let dragStartMouseLocation,
              let dragStartPanelOrigin
        else { return }

        let mouseLocation = NSEvent.mouseLocation
        if let lastDragMouseLocation {
            let horizontalMovement = mouseLocation.x - lastDragMouseLocation.x
            if abs(horizontalMovement) > 0.5 {
                setDragAnimation(movingRight: horizontalMovement > 0)
            }
        }

        let proposedOrigin = CGPoint(
            x: dragStartPanelOrigin.x + mouseLocation.x - dragStartMouseLocation.x,
            y: dragStartPanelOrigin.y + mouseLocation.y - dragStartMouseLocation.y
        )
        let destinationScreen = screen(containing: mouseLocation) ?? NSScreen.screens.first

        if let destinationScreen {
            panel.setFrameOrigin(
                PetPlacement.clampedOrigin(
                    proposedOrigin,
                    windowSize: panel.frame.size,
                    in: destinationScreen.visibleFrame
                )
            )
        } else {
            panel.setFrameOrigin(proposedOrigin)
        }

        lastDragMouseLocation = mouseLocation
        updateChatPanel()
    }

    private func endPetDrag() {
        guard dragStartMouseLocation != nil else { return }

        if let panel {
            PetPositionStore(defaults: defaults).save(panel.frame.origin)
        }
        dragStartMouseLocation = nil
        dragStartPanelOrigin = nil
        lastDragMouseLocation = nil
        setAnimationState(conversationPhase.animationState)
        updateChatPanel()
    }

    private func setDragAnimation(movingRight: Bool) {
        let state: PetAnimationState = movingRight ? .runningRight : .runningLeft
        guard animationState != state else { return }
        setAnimationState(state)
    }

    private func setAnimationState(_ state: PetAnimationState) {
        animationStartedAt = Date()
        animationState = state
        refreshHostedPet()
    }

    private func setConversationPhase(_ phase: ConversationPhase, text: String) {
        notificationTask?.cancel()
        conversationPhase = phase
        conversationText = text
        setAnimationState(phase.animationState)
        updateChatPanel()
    }

    private func beginListening(conversationID: UUID) {
        guard activeConversationID == conversationID else { return }

        conversationTask = nil
        setConversationPhase(.listening, text: ConversationPhase.listening.statusText)

        do {
            try speechRecognition.start { [weak self] transcript in
                guard let self,
                      self.activeConversationID == conversationID,
                      self.conversationPhase == .listening
                else { return }

                self.conversationText = transcript
                self.refreshHostedPet()
                self.updateChatPanel()
            } onCompletion: { [weak self] result in
                self?.handleRecognitionResult(result, conversationID: conversationID)
            }
        } catch let error as SpeechRecognitionFailure {
            showConversationError(
                error.localizedDescription,
                conversationID: conversationID
            )
        } catch {
            showConversationError(
                error.localizedDescription,
                conversationID: conversationID
            )
        }
    }

    private func handleRecognitionResult(
        _ result: Result<String, SpeechRecognitionFailure>,
        conversationID: UUID
    ) {
        guard activeConversationID == conversationID else { return }

        switch result {
        case .success(let transcript):
            guard let openClaw = gateway.client else { return }
            setConversationPhase(.thinking, text: ConversationPhase.thinking.statusText)
            chatMessages.append(ChatMessage(role: .user, text: transcript))
            let responseID = UUID()
            chatMessages.append(ChatMessage(id: responseID, role: .assistant, text: ""))
            activeVoiceResponseID = responseID
            updateChatPanel()

            conversationTask = Task { [weak self] in
                guard let self else { return }

                do {
                    let response = try await openClaw.response(
                        to: transcript
                    ) { [weak self] partialResponse in
                        guard let self,
                              self.activeConversationID == conversationID,
                              self.conversationPhase == .thinking else { return }
                        self.conversationText = partialResponse
                        self.updateChatMessage(id: responseID, text: partialResponse)
                        self.refreshHostedPet()
                    }

                    guard !Task.isCancelled,
                          self.activeConversationID == conversationID else { return }

                    self.updateChatMessage(id: responseID, text: response)
                    self.activeVoiceResponseID = nil
                    self.setConversationPhase(.speaking, text: response)
                    self.registerAssistantResponse()
                    self.speechOutput.speak(response, usePocketVoice: self.usesPocketVoice) { [weak self] in
                        self?.finishConversation(conversationID: conversationID)
                    }
                } catch is CancellationError {
                    return
                } catch {
                    self.updateChatMessage(id: responseID, text: error.localizedDescription)
                    self.activeVoiceResponseID = nil
                    self.showConversationError(
                        error.localizedDescription,
                        conversationID: conversationID
                    )
                }
            }
        case .failure(let error):
            showConversationError(error.localizedDescription, conversationID: conversationID)
        }
    }

    private func showConversationError(_ message: String, conversationID: UUID) {
        guard activeConversationID == conversationID else { return }

        speechRecognition.stop()
        speechOutput.stop()
        gateway.client?.cancelCurrentResponse()
        setConversationPhase(.error, text: message)

        conversationTask?.cancel()
        conversationTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(4))
            } catch {
                return
            }

            guard let self,
                  !Task.isCancelled,
                  self.activeConversationID == conversationID
            else { return }
            self.finishConversation(conversationID: conversationID)
        }
    }

    private func finishConversation(conversationID: UUID) {
        guard activeConversationID == conversationID else { return }

        activeConversationID = nil
        activeVoiceResponseID = nil
        conversationTask?.cancel()
        conversationTask = nil
        speechRecognition.stop()
        speechOutput.stop()
        setConversationPhase(.idle, text: ConversationPhase.idle.statusText)
    }

    private func cancelTextResponse() {
        guard activeTextResponseID != nil || textChatTask != nil else { return }

        if let activeTextResponseID {
            markMessageCancelledIfEmpty(id: activeTextResponseID)
        }
        activeTextResponseID = nil
        textChatTask?.cancel()
        textChatTask = nil
        isTextResponsePending = false
        gateway.client?.cancelCurrentResponse()

        if !conversationPhase.isActive {
            setAnimationState(.idle)
        }
        updateChatPanel()
    }

    private func finishTextResponse(id: UUID, response: String?) {
        guard activeTextResponseID == id else { return }

        activeTextResponseID = nil
        textChatTask = nil
        isTextResponsePending = false

        if let response, communicationMode.speaksResponses {
            let conversationID = UUID()
            activeConversationID = conversationID
            setConversationPhase(.speaking, text: response)
            registerAssistantResponse()
            speechOutput.speak(response, usePocketVoice: self.usesPocketVoice) { [weak self] in
                self?.finishConversation(conversationID: conversationID)
            }
        } else if !conversationPhase.isActive {
            setAnimationState(.idle)
            if response != nil {
                registerAssistantResponse()
            }
        }
        updateChatPanel()
    }

    private func registerAssistantResponse() {
        chatAttention.receiveAssistantResponse(whileChatIsPresented: isChatPresented)
        refreshHostedPet()
        playPetReaction(.waving)
    }

    private func playPetReaction(_ state: PetAnimationState) {
        notificationTask?.cancel()
        if isDemoRunning {
            stopAnimationDemo()
        }
        setAnimationState(state)

        let duration = state == .jumping ? PaintedBATPose.jumpDuration : 1.4
        notificationTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(duration))
            } catch {
                return
            }

            guard let self, !Task.isCancelled else { return }
            self.notificationTask = nil
            guard self.dragStartMouseLocation == nil else { return }
            self.setAnimationState(self.conversationPhase.animationState)
        }
    }

    private func updateChatMessage(id: UUID, text: String) {
        guard let index = chatMessages.firstIndex(where: { $0.id == id }) else { return }
        chatMessages[index].text = text
        updateChatPanel()
    }

    private func markMessageCancelledIfEmpty(id: UUID) {
        guard let index = chatMessages.firstIndex(where: { $0.id == id }),
              chatMessages[index].text.isEmpty else { return }
        chatMessages[index].text = "Cancelled."
    }

    private var chatPanelSize: CGSize {
        CGSize(
            width: Self.chatPanelWidth,
            height: showsGatewayForm ? 340 : (presentedBubble == .welcome ? 170 : chatTranscriptHeight + 134)
        )
    }

    private func updateChatPanel(activate: Bool = false) {
        let shouldPresent = isVisible && presentedBubble != nil
        guard shouldPresent else {
            chatPanel?.orderOut(nil)
            return
        }

        createChatPanelIfNeeded()
        guard let panel, let chatPanel else { return }

        let size = chatPanelSize
        let anchorFrame = CGRect(
            origin: CGPoint(x: panel.frame.maxX - artwork.stageSize.width, y: panel.frame.minY),
            size: artwork.stageSize
        )
        let destinationScreen = NSScreen.screens.max { first, second in
            anchorFrame.intersection(first.visibleFrame).area
                < anchorFrame.intersection(second.visibleFrame).area
        } ?? NSScreen.screens.first
        guard let destinationScreen else { return }

        let position = ChatBubblePlacement.position(
            anchorFrame: anchorFrame,
            bubbleSize: size,
            in: destinationScreen.visibleFrame
        )
        chatPanel.setFrame(
            CGRect(origin: position.origin, size: size),
            display: true
        )

        if activate {
            NSApp.activate(ignoringOtherApps: true)
            chatPanel.makeKeyAndOrderFront(nil)
        } else if !chatPanel.isVisible {
            chatPanel.orderFrontRegardless()
        }
    }

    private static func estimatedMessageHeight(_ text: String) -> CGFloat {
        max(
            36,
            measuredTextHeight(
                text.isEmpty ? "…" : text,
                width: chatPanelWidth - 118,
                font: .systemFont(ofSize: NSFont.systemFontSize)
            ) + 16
        )
    }

    private static func measuredTextHeight(_ text: String, width: CGFloat, font: NSFont) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let boundingRect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        return ceil(boundingRect.height)
    }

    private func transitionVisibility(to targetProgress: Double) {
        visibilityTask?.cancel()

        let now = Date()
        let currentProgress = appearanceTransition.progress(at: now)
        let transition = PetAppearanceTransition(
            startProgress: currentProgress,
            endProgress: targetProgress,
            startedAt: now
        )

        appearanceTransition = transition
        refreshHostedPet()

        guard transition.duration > 0 else {
            finishVisibilityTransition(transition)
            return
        }

        visibilityTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(transition.duration))
            } catch {
                return
            }

            guard let self, !Task.isCancelled else { return }
            self.finishVisibilityTransition(transition)
        }
    }

    private func finishVisibilityTransition(_ transition: PetAppearanceTransition) {
        guard appearanceTransition == transition else { return }

        appearanceTransition = .settled(transition.endProgress)
        refreshHostedPet()
        visibilityTask = nil

        if transition.endProgress == 0, !isVisible {
            panel?.orderOut(nil)
        }
    }

    private func refreshHostedPet() {
        hostingView?.rootView = makePetView()
    }

    private func makePetView() -> PetView {
        PetView(
            artwork: artwork,
            animationStartedAt: animationStartedAt,
            animationState: animationState,
            appearanceTransition: appearanceTransition,
            conversationPhase: conversationPhase,
            conversationText: conversationText,
            communicationMode: communicationMode,
            unreadMessageCount: unreadMessageCount,
            contextMenuController: self,
            onInteraction: { [weak self] in
                self?.handlePetInteraction()
            },
            onDragStarted: { [weak self] horizontalMovement in
                self?.beginPetDrag(initialHorizontalMovement: horizontalMovement)
            },
            onDragChanged: { [weak self] in
                self?.updatePetDrag()
            },
            onDragEnded: { [weak self] in
                self?.endPetDrag()
            }
        )
    }

    private func observeScreenChanges() {
        guard screenParametersObserver == nil else { return }

        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.constrainPanelToAvailableScreen()
                self.updateChatPanel()
            }
        }
    }

    private func restorePetPosition() {
        guard let panel, let origin = PetPositionStore(defaults: defaults).restoredOrigin(
            in: NSScreen.screens.map(\.visibleFrame), windowSize: panel.frame.size
        ) else { return }
        panel.setFrameOrigin(origin)
    }

    private func constrainPanelToAvailableScreen() {
        guard let panel else { return }

        let screen = NSScreen.screens.max { first, second in
            panel.frame.intersection(first.visibleFrame).area
                < panel.frame.intersection(second.visibleFrame).area
        } ?? NSScreen.screens.first
        guard let screen else { return }
        guard !screen.visibleFrame.contains(panel.frame) else { return }

        panel.setFrameOrigin(
            PetPlacement.clampedOrigin(
                panel.frame.origin,
                windowSize: panel.frame.size,
                in: screen.visibleFrame
            )
        )
    }

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }
}

private extension CGRect {
    var area: CGFloat {
        isNull ? 0 : width * height
    }
}

private final class BATChatPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
