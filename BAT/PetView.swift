import AppKit
import SwiftUI

enum PetAnimationState: CaseIterable {
    case idle
    case runningRight
    case runningLeft
    case waving
    case jumping
    case failed
    case waiting
    case running
    case review

    var displayName: String {
        switch self {
        case .idle: "Idle"
        case .runningRight: "Running Right"
        case .runningLeft: "Running Left"
        case .waving: "Waving"
        case .jumping: "Jumping"
        case .failed: "Failed"
        case .waiting: "Listening"
        case .running: "Speaking"
        case .review: "Thinking"
        }
    }

    var descriptor: PetAnimationDescriptor {
        switch self {
        case .idle:
            PetAnimationDescriptor(row: 0, frameCount: 6, duration: 5.5)
        case .runningRight:
            PetAnimationDescriptor(row: 1, frameCount: 8, duration: 1.06)
        case .runningLeft:
            PetAnimationDescriptor(row: 2, frameCount: 8, duration: 1.06)
        case .waving:
            PetAnimationDescriptor(row: 3, frameCount: 4, duration: 0.7)
        case .jumping:
            PetAnimationDescriptor(row: 4, frameCount: 5, duration: 0.84)
        case .failed:
            PetAnimationDescriptor(row: 5, frameCount: 8, duration: 1.22)
        case .waiting:
            PetAnimationDescriptor(row: 6, frameCount: 6, duration: 1.01)
        case .running:
            PetAnimationDescriptor(row: 7, frameCount: 6, duration: 0.82)
        case .review:
            PetAnimationDescriptor(row: 8, frameCount: 6, duration: 1.03)
        }
    }
}

struct PetAnimationDescriptor: Equatable {
    let row: Int
    let frameCount: Int
    let duration: TimeInterval

    var frameDuration: TimeInterval {
        duration / Double(frameCount)
    }

    func frame(at date: Date) -> Int {
        let elapsed = date.timeIntervalSinceReferenceDate
            .truncatingRemainder(dividingBy: duration)
        return min(Int(elapsed / frameDuration), frameCount - 1)
    }
}

struct PetAppearanceTransition: Equatable {
    static let fullDuration: TimeInterval = 1.35

    let startProgress: Double
    let endProgress: Double
    let startedAt: Date

    static func settled(_ progress: Double) -> Self {
        Self(
            startProgress: progress,
            endProgress: progress,
            startedAt: .distantPast
        )
    }

    var duration: TimeInterval {
        Self.fullDuration * abs(endProgress - startProgress)
    }

    var isSettled: Bool {
        startProgress == endProgress
    }

    func progress(at date: Date) -> Double {
        guard duration > 0 else { return endProgress }

        let elapsed = max(0, date.timeIntervalSince(startedAt))
        let linearProgress = min(elapsed / duration, 1)
        let easedProgress = linearProgress * linearProgress * (3 - (2 * linearProgress))
        return startProgress + ((endProgress - startProgress) * easedProgress)
    }
}

struct PetAppearanceVisualState: Equatable {
    let progress: Double

    init(progress: Double) {
        self.progress = min(max(progress, 0), 1)
    }

    var petOpacity: Double { petReveal }
    var petScale: Double { 0.28 + (0.72 * petReveal) }
    var petBlurRadius: Double { 7 * (1 - petReveal) }

    var vortexOpacity: Double {
        guard progress > 0, progress < 1 else { return 0 }
        return pow(sin(.pi * progress), 1.35)
    }

    var vortexScale: Double {
        0.18 + (1.02 * pow(max(0, sin(.pi * progress)), 0.72))
    }

    var vortexRotationDegrees: Double {
        -135 + (270 * progress)
    }

    private var petReveal: Double {
        Self.smoothStep(from: 0.24, to: 0.76, value: progress)
    }

    private static func smoothStep(from lowerBound: Double, to upperBound: Double, value: Double) -> Double {
        let normalized = min(max((value - lowerBound) / (upperBound - lowerBound), 0), 1)
        return normalized * normalized * (3 - (2 * normalized))
    }
}

struct PetView: View {
    private static let dragThreshold: CGFloat = 5

    let artwork: PetArtwork
    let animationStartedAt: Date
    let animationState: PetAnimationState
    let appearanceTransition: PetAppearanceTransition
    let conversationPhase: ConversationPhase
    let conversationText: String
    let communicationMode: CommunicationMode
    let unreadMessageCount: Int
    let contextMenuController: PetWindowController?
    let onInteraction: () -> Void
    let onDragStarted: (CGFloat) -> Void
    let onDragChanged: () -> Void
    let onDragEnded: () -> Void

    @State private var isDraggingPet = false

    init(
        artwork: PetArtwork = .painted,
        animationStartedAt: Date = .now,
        animationState: PetAnimationState = .idle,
        appearanceTransition: PetAppearanceTransition = .settled(1),
        conversationPhase: ConversationPhase = .idle,
        conversationText: String = ConversationPhase.idle.statusText,
        communicationMode: CommunicationMode = .text,
        unreadMessageCount: Int = 0,
        contextMenuController: PetWindowController? = nil,
        onInteraction: @escaping () -> Void = {},
        onDragStarted: @escaping (CGFloat) -> Void = { _ in },
        onDragChanged: @escaping () -> Void = {},
        onDragEnded: @escaping () -> Void = {}
    ) {
        self.artwork = artwork
        self.animationStartedAt = animationStartedAt
        self.animationState = animationState
        self.appearanceTransition = appearanceTransition
        self.conversationPhase = conversationPhase
        self.conversationText = conversationText
        self.communicationMode = communicationMode
        self.unreadMessageCount = unreadMessageCount
        self.contextMenuController = contextMenuController
        self.onInteraction = onInteraction
        self.onDragStarted = onDragStarted
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    var body: some View {
        PetAnimationCanvas(
            artwork: artwork,
            animationStartedAt: animationStartedAt,
            animationState: animationState,
            appearanceTransition: appearanceTransition,
            unreadMessageCount: unreadMessageCount
        )
            .contentShape(.rect)
            .contextMenu {
                if let contextMenuController {
                    PetMenuContent(controller: contextMenuController)
                }
            }
            .gesture(petInteractionGesture)
            .help(
                interactionHelp
            )
            .accessibilityRepresentation {
                Button("BAT desktop pet", action: onInteraction)
                    .accessibilityValue(conversationText)
                    .accessibilityHint(
                        interactionHint
                    )
            }
        .frame(width: 300, height: 270, alignment: .bottomTrailing)
    }

    private var petInteractionGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard isDraggingPet || dragDistance(for: value.translation) >= Self.dragThreshold else {
                    return
                }

                if !isDraggingPet {
                    isDraggingPet = true
                    onDragStarted(value.translation.width)
                }
                onDragChanged()
            }
            .onEnded { value in
                let didDrag = isDraggingPet
                    || dragDistance(for: value.translation) >= Self.dragThreshold

                if didDrag {
                    if !isDraggingPet {
                        onDragStarted(value.translation.width)
                        onDragChanged()
                    }
                    onDragEnded()
                } else {
                    onInteraction()
                }

                isDraggingPet = false
            }
    }

    private func dragDistance(for translation: CGSize) -> CGFloat {
        sqrt((translation.width * translation.width) + (translation.height * translation.height))
    }

    private var interactionHelp: String {
        if unreadMessageCount > 0 {
            return "Click to read BAT's new message, or drag to move BAT"
        }
        return "Click to open or close BAT’s bubble, or drag to move BAT"
    }

    private var interactionHint: String {
        if unreadMessageCount > 0 {
            return "Opens the chat at the unread response. Drag with the pointer to move BAT."
        }
        return "Opens or closes BAT’s bubble. Drag with the pointer to move BAT."
    }
}

private struct PetAnimationCanvas: View {
    let artwork: PetArtwork
    let animationStartedAt: Date
    let animationState: PetAnimationState
    let appearanceTransition: PetAppearanceTransition
    let unreadMessageCount: Int

    var body: some View {
        TimelineView(
            .animation(
                minimumInterval: 1 / 60,
                paused: appearanceTransition.isSettled
            )
        ) { context in
            let visualState = PetAppearanceVisualState(
                progress: appearanceTransition.progress(at: context.date)
            )

            ZStack(alignment: .bottom) {
                Group {
                    switch artwork {
                    case .painted:
                        PaintedBATView(state: animationState, startedAt: animationStartedAt)
                    case .original:
                        AnimatedPetView(animationState: animationState)
                            .frame(width: artwork.stageSize.width, height: artwork.stageSize.height)
                    }
                }
                    .scaleEffect(visualState.petScale, anchor: .bottom)
                    .blur(radius: visualState.petBlurRadius)
                    .opacity(visualState.petOpacity)

                Image("MagicVortex")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 184, height: 184)
                    .scaleEffect(visualState.vortexScale)
                    .rotationEffect(.degrees(visualState.vortexRotationDegrees))
                    .opacity(visualState.vortexOpacity)
            }
        }
        .frame(width: artwork.stageSize.width, height: artwork.stageSize.height)
        .overlay(alignment: .topTrailing) {
            if unreadMessageCount > 0 {
                UnreadMessageBadge(count: unreadMessageCount)
                    .offset(x: -6, y: -4)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: unreadMessageCount)
    }
}

private struct UnreadMessageBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "bubble.fill")
                .font(.caption.weight(.bold))

            if count > 1 {
                Text(count > 99 ? "99+" : "\(count)")
                    .font(.caption2.weight(.bold))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, count > 1 ? 8 : 7)
        .frame(minWidth: 28, minHeight: 28)
        .background(.cyan, in: .capsule)
        .overlay {
            Capsule()
                .stroke(.white.opacity(0.8), lineWidth: 1.5)
        }
        .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
        .accessibilityLabel("\(count) unread BAT message\(count == 1 ? "" : "s")")
    }
}

private struct WelcomeBubbleContent: View {
    let controller: PetWindowController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hi, I’m BAT.")
                    .font(.title3.bold())
                Spacer()
                Button("Close welcome", systemImage: "xmark", action: controller.closeBubble)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    .help("Close welcome")
            }

            Text("Drag me anywhere on your desktop. To hide me or bring me back, use the bat in your menu bar.")
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                Button("Make me jump", action: controller.jump)
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.conversationPhase.isActive || controller.isTextResponsePending || controller.animationState == .jumping)
                Button("Open chat", action: controller.showChat)
                    .buttonStyle(.bordered)
                    .help("Chat with OpenClaw")
            }
        }
        .padding(16)
    }
}

struct ChatBubbleView: View {
    let controller: PetWindowController

    @Environment(\.colorScheme) private var colorScheme
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    var body: some View {
        bubbleSurface
        .onChange(of: controller.gateway.client?.endpoint) {
            draft = ""
        }
        .onChange(of: controller.showsGatewayForm) {
            inputFocused = controller.isChatPresented && !controller.showsGatewayForm && controller.communicationMode == .text
        }
        .onAppear {
            if controller.isChatPresented, controller.communicationMode == .text {
                inputFocused = true
            }
        }
        .onChange(of: controller.isChatPresented) { _, isPresented in
            if isPresented, controller.communicationMode == .text {
                inputFocused = true
            }
        }
        .onChange(of: controller.communicationMode) { _, mode in
            inputFocused = mode == .text && controller.isChatPresented
        }
        .preferredColorScheme(controller.theme.colorScheme)
    }

    @ViewBuilder
    private var presentedContent: some View {
        if controller.presentedBubble == .welcome {
            WelcomeBubbleContent(controller: controller)
        } else if controller.showsGatewayForm {
            GatewaySetupView(controller: controller)
        } else {
            chatContent
        }
    }

    private var bubbleSurface: some View {
        presentedContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.primary)
            .background {
                RoundedRectangle(cornerRadius: 20)
                    .fill(.ultraThickMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20)
                            .fill(surfaceTint)
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .stroke(borderColor, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
            .padding(10)
    }

    private var surfaceTint: Color {
        colorScheme == .light ? .white.opacity(0.78) : .black.opacity(0.42)
    }

    private var borderColor: Color {
        colorScheme == .light ? .cyan.opacity(0.8) : .cyan.opacity(0.6)
    }

    private var chatContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                ConversationActivityIndicator(phase: displayedPhase)
                    .frame(width: 24, height: 18)

                VStack(alignment: .leading, spacing: 1) {
                    Text("BAT")
                        .font(.headline)
                    Text(headerStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    controller.setCommunicationMode(
                        controller.communicationMode == .text ? .voice : .text
                    )
                } label: {
                    Image(systemName: controller.communicationMode.systemImage)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .help(
                    "\(controller.communicationMode.displayName) mode — switch to "
                        + "\(controller.communicationMode == .text ? CommunicationMode.voice.displayName : CommunicationMode.text.displayName)"
                )
                .accessibilityLabel("\(controller.communicationMode.displayName) communication mode")
                .accessibilityHint(
                    "Switches to "
                        + "\(controller.communicationMode == .text ? CommunicationMode.voice.displayName : CommunicationMode.text.displayName) mode"
                )

                if controller.isTextResponsePending || controller.conversationPhase.isActive {
                    Button("Cancel", systemImage: "stop.fill") {
                        controller.cancelCurrentInteraction()
                    }
                    .buttonStyle(.borderless)
                    .labelStyle(.iconOnly)
                    .help("Cancel current response")
                }

                if controller.openClawStatus != .connected {
                    Button("Reconnect", action: controller.showGatewaySetup)
                        .buttonStyle(.borderless)
                }

                Button("Close Chat", systemImage: "xmark") {
                    controller.closeBubble()
                }
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .help("Close chat")
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Divider()

            if controller.chatMessages.isEmpty && controller.openClawStatus == .connected {
                Button("Say hello") { controller.sendTextMessage("Hello!") }
                    .frame(maxWidth: .infinity)
                    .frame(height: controller.chatTranscriptHeight)
            } else {
                ChatTranscript(messages: controller.chatMessages, communicationMode: controller.communicationMode)
                    .frame(height: controller.chatTranscriptHeight)
            }

            Divider()

            if controller.communicationMode == .text {
                textInput
            } else {
                voiceInput
            }
        }
    }

    private var textInput: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message BAT", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...4)
                .focused($inputFocused)
                .onSubmit(sendDraft)
                .accessibilityLabel("Message BAT")

            Button("Send", systemImage: "arrow.up.circle.fill", action: sendDraft)
                .buttonStyle(.borderless)
                .labelStyle(.iconOnly)
                .font(.title2)
                .disabled(trimmedDraft.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private var voiceInput: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(controller.conversationPhase.isActive ? controller.conversationPhase.statusText : "Push to talk")
                    .font(.callout.weight(.semibold))
                Text("Microphone stays off while idle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                controller.handleTalkAction()
            } label: {
                Label(
                    controller.conversationPhase.isActive ? "Cancel" : "Talk",
                    systemImage: controller.conversationPhase.isActive ? "stop.fill" : "mic.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(controller.conversationPhase.isActive ? .red : .cyan)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private var displayedPhase: ConversationPhase {
        if controller.conversationPhase.isActive {
            return controller.conversationPhase
        }
        return controller.isTextResponsePending ? .thinking : .idle
    }

    private var headerStatus: String {
        if controller.conversationPhase.isActive {
            return controller.conversationPhase.statusText
        }
        return controller.isTextResponsePending ? "Thinking…" : controller.openClawStatus.displayText
    }

    private var trimmedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func sendDraft() {
        let message = trimmedDraft
        guard !message.isEmpty else { return }
        draft = ""
        controller.sendTextMessage(message)
        inputFocused = true
    }
}

private struct ChatTranscript: View {
    let messages: [ChatMessage]
    let communicationMode: CommunicationMode

    private let bottomAnchor = "chat-bottom"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 9) {
                    if messages.isEmpty {
                        VStack(spacing: 7) {
                            Image(systemName: "bubble.left.and.bubble.right")
                                .font(.title2)
                                .foregroundStyle(.cyan)
                                .accessibilityHidden(true)
                            Text("Start a conversation")
                                .font(.headline)
                                .foregroundStyle(.primary)
                            Text(emptyStateDescription)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 86)
                        .accessibilityElement(children: .combine)
                    } else {
                        ForEach(messages) { message in
                            ChatMessageRow(message: message)
                                .id(message.id)
                        }
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(bottomAnchor)
                }
                .padding(12)
            }
            .scrollIndicators(.automatic)
            .onAppear {
                proxy.scrollTo(bottomAnchor, anchor: .bottom)
            }
            .onChange(of: messages) { _, _ in
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo(bottomAnchor, anchor: .bottom)
                }
            }
        }
    }

    private var emptyStateDescription: String {
        communicationMode == .text
            ? "Type a message below to begin."
            : "Use the Talk button below."
    }
}

private struct ChatMessageRow: View {
    let message: ChatMessage

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack {
            if message.role == .user {
                Spacer(minLength: 44)
            }

            Text(message.text.isEmpty ? "…" : message.text)
                .font(.callout)
                .foregroundStyle(message.role == .user ? Color.white : Color.primary)
                .textSelection(.enabled)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(messageBackground, in: .rect(cornerRadius: 13))

            if message.role == .assistant {
                Spacer(minLength: 44)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(message.role == .user ? "You" : "BAT")
        .accessibilityValue(message.text)
    }

    private var messageBackground: Color {
        switch (message.role, colorScheme) {
        case (.user, .light):
            Color(red: 0, green: 0.43, blue: 0.54)
        case (.user, .dark):
            .cyan.opacity(0.7)
        case (.assistant, .light):
            .black.opacity(0.09)
        case (.assistant, .dark):
            .white.opacity(0.11)
        @unknown default:
            .secondary.opacity(0.16)
        }
    }
}

private struct ConversationActivityIndicator: View {
    let phase: ConversationPhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 15, paused: !phase.isActive)) { context in
            HStack(spacing: 2.5) {
                ForEach(0..<4, id: \.self) { index in
                    Capsule()
                        .fill(indicatorColor)
                        .frame(width: 3, height: barHeight(index: index, at: context.date))
                }
            }
            .frame(width: 24, height: 18)
        }
        .accessibilityHidden(true)
    }

    private var indicatorColor: Color {
        switch phase {
        case .idle: .secondary
        case .listening: .cyan
        case .thinking: .purple
        case .speaking: .mint
        case .error: .red
        }
    }

    private func barHeight(index: Int, at date: Date) -> CGFloat {
        guard phase.isActive else { return 3 }

        let speed = phase == .thinking || phase == .error ? 2.2 : 4.6
        let elapsed = date.timeIntervalSinceReferenceDate * speed
        let wave = (sin(elapsed + (Double(index) * 1.15)) + 1) / 2
        return 4 + (CGFloat(wave) * 12)
    }
}

private struct AnimatedPetView: View {
    let animationState: PetAnimationState

    var body: some View {
        let animation = animationState.descriptor

        Group {
            if PetSpriteSheet.image != nil {
                TimelineView(.animation(minimumInterval: animation.frameDuration)) { context in
                    PetSpriteFrameView(
                        row: animation.row,
                        frameIndex: animation.frame(at: context.date)
                    )
                }
            } else {
                Image("Pet")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            }
        }
        .frame(
            width: PetSpriteSheet.frameWidth * PetWindowController.petHeight / PetSpriteSheet.frameHeight,
            height: PetWindowController.petHeight
        )
    }
}

@MainActor
private enum PetSpriteSheet {
    static let frameWidth: CGFloat = 192
    static let frameHeight: CGFloat = 208
    static let rowCount = 9

    static let image: NSImage? = {
        guard let url = Bundle.main.url(
            forResource: "pet-spritesheet",
            withExtension: "webp"
        ) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()
}

private struct PetSpriteFrameView: NSViewRepresentable {
    let row: Int
    let frameIndex: Int

    func makeNSView(context: Context) -> PetSpriteFrameNSView {
        let view = PetSpriteFrameNSView()
        view.spriteSheet = PetSpriteSheet.image
        return view
    }

    func updateNSView(_ nsView: PetSpriteFrameNSView, context: Context) {
        nsView.row = row
        nsView.frameIndex = frameIndex
    }
}

private final class PetSpriteFrameNSView: NSView {
    var spriteSheet: NSImage? {
        didSet { needsDisplay = true }
    }

    var row = 0 {
        didSet { needsDisplay = true }
    }

    var frameIndex = 0 {
        didSet { needsDisplay = true }
    }

    override var isOpaque: Bool { false }
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let spriteSheet else { return }

        let sourceRect = NSRect(
            x: CGFloat(frameIndex) * PetSpriteSheet.frameWidth,
            y: CGFloat(PetSpriteSheet.rowCount - row - 1) * PetSpriteSheet.frameHeight,
            width: PetSpriteSheet.frameWidth,
            height: PetSpriteSheet.frameHeight
        )

        spriteSheet.draw(
            in: bounds,
            from: sourceRect,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: [.interpolation: NSImageInterpolation.high]
        )
    }
}

#Preview("Idle") {
    PetView()
        .padding()
        .background(.gray)
}

#Preview("Thinking") {
    PetView(animationState: .review)
        .padding()
        .background(.gray)
}

#Preview("Materializing") {
    PetView(
        appearanceTransition: PetAppearanceTransition(
            startProgress: 0.5,
            endProgress: 0.5,
            startedAt: .distantPast
        )
    )
    .padding()
    .background(.gray)
}
