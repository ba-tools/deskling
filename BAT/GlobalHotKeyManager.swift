import Carbon.HIToolbox
import Foundation

enum GlobalShortcut: UInt32, CaseIterable {
    case togglePet = 1
    case toggleConversation = 2

    var displayText: String {
        switch self {
        case .togglePet:
            "⌃⌥B"
        case .toggleConversation:
            "⌃⌥Space"
        }
    }

    fileprivate var keyCode: UInt32 {
        switch self {
        case .togglePet:
            UInt32(kVK_ANSI_B)
        case .toggleConversation:
            UInt32(kVK_Space)
        }
    }
}

enum GlobalHotKeyRegistrationError: LocalizedError {
    case couldNotInstallHandler(OSStatus)
    case couldNotRegister(GlobalShortcut, OSStatus)

    var errorDescription: String? {
        switch self {
        case .couldNotInstallHandler(let status):
            "The keyboard shortcut handler could not be installed (error \(status))."
        case .couldNotRegister(let shortcut, let status):
            "The \(shortcut.displayText) shortcut could not be registered (error \(status))."
        }
    }
}

@MainActor
final class GlobalHotKeyManager {
    nonisolated fileprivate static let signature: OSType = 0x42415448 // “BATH”

    private let controller: PetWindowController
    private var eventHandler: EventHandlerRef?
    private var hotKeyReferences: [EventHotKeyRef] = []

    init(controller: PetWindowController) throws {
        self.controller = controller
        try installEventHandler()
        try GlobalShortcut.allCases.forEach(register)
    }

    isolated deinit {
        for reference in hotKeyReferences {
            UnregisterEventHotKey(reference)
        }

        if let eventHandler {
            RemoveEventHandler(eventHandler)
        }
    }

    fileprivate func perform(_ shortcut: GlobalShortcut) {
        switch shortcut {
        case .togglePet:
            controller.toggleVisibility()
        case .toggleConversation:
            controller.handleTalkAction()
        }
    }

    private func installEventHandler() throws {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            batGlobalHotKeyHandler,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &eventHandler
        )

        guard status == noErr else {
            throw GlobalHotKeyRegistrationError.couldNotInstallHandler(status)
        }
    }

    private func register(_ shortcut: GlobalShortcut) throws {
        let identifier = EventHotKeyID(
            signature: Self.signature,
            id: shortcut.rawValue
        )
        let modifiers = UInt32(controlKey | optionKey)
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            modifiers,
            identifier,
            GetApplicationEventTarget(),
            0,
            &reference
        )

        guard status == noErr, let reference else {
            throw GlobalHotKeyRegistrationError.couldNotRegister(shortcut, status)
        }

        hotKeyReferences.append(reference)
    }
}

private nonisolated func batGlobalHotKeyHandler(
    _ nextHandler: EventHandlerCallRef?,
    _ event: EventRef?,
    _ userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event, let userData else { return OSStatus(eventNotHandledErr) }

    var identifier = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &identifier
    )

    guard status == noErr,
          identifier.signature == GlobalHotKeyManager.signature,
          let shortcut = GlobalShortcut(rawValue: identifier.id)
    else {
        return OSStatus(eventNotHandledErr)
    }

    let manager = Unmanaged<GlobalHotKeyManager>
        .fromOpaque(userData)
        .takeUnretainedValue()

    MainActor.assumeIsolated {
        manager.perform(shortcut)
    }
    return noErr
}
