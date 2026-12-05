@preconcurrency import AVFoundation
import Foundation
@preconcurrency import Speech

enum SpeechPermissionState: Equatable {
    case authorized
    case microphoneDenied
    case speechRecognitionDenied
}

enum SpeechRecognitionFailure: LocalizedError, Sendable {
    case recognizerUnavailable
    case audioInputUnavailable
    case audioConfigurationChanged
    case noSpeech
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .recognizerUnavailable:
            "Speech recognition is currently unavailable."
        case .audioInputUnavailable:
            "BAT could not access an audio input device."
        case .audioConfigurationChanged:
            "The audio input changed. Please try talking to BAT again."
        case .noSpeech:
            "BAT didn’t hear anything."
        case .recognitionFailed(let message):
            "Speech recognition failed: \(message)"
        }
    }
}

private final class SpeechAudioBufferSink: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest

    init(request: SFSpeechAudioBufferRecognitionRequest) {
        self.request = request
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }
}

@MainActor
final class SpeechRecognitionService {
    private static let silenceDuration: Duration = .seconds(1.35)
    private static let maximumListeningDuration: Duration = .seconds(15)

    private let recognizer: SFSpeechRecognizer? = {
        let recognizer = SFSpeechRecognizer(locale: .current)
        recognizer?.queue = .main
        return recognizer
    }()

    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var silenceTask: Task<Void, Never>?
    private var maximumDurationTask: Task<Void, Never>?
    private var audioEngine: AVAudioEngine?
    private var tappedInputNode: AVAudioInputNode?
    private var audioConfigurationObserver: NSObjectProtocol?
    private var transcript = ""
    private var onTranscript: ((String) -> Void)?
    private var onCompletion: ((Result<String, SpeechRecognitionFailure>) -> Void)?

    nonisolated static func requestPermissions() async -> SpeechPermissionState {
        guard await requestMicrophonePermission() else {
            return .microphoneDenied
        }

        guard await requestSpeechRecognitionPermission() else {
            return .speechRecognitionDenied
        }

        return .authorized
    }

    func start(
        onTranscript: @escaping (String) -> Void,
        onCompletion: @escaping (Result<String, SpeechRecognitionFailure>) -> Void
    ) throws {
        stop()

        guard let recognizer, recognizer.isAvailable else {
            throw SpeechRecognitionFailure.recognizerUnavailable
        }

        let audioEngine = AVAudioEngine()
        let inputNode = audioEngine.inputNode
        let currentFormat = inputNode.outputFormat(forBus: 0)
        guard currentFormat.sampleRate > 0, currentFormat.channelCount > 0 else {
            throw SpeechRecognitionFailure.audioInputUnavailable
        }

        self.audioEngine = audioEngine

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition

        self.transcript = ""
        self.onTranscript = onTranscript
        self.onCompletion = onCompletion
        recognitionRequest = request

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let updatedTranscript = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let errorMessage = error?.localizedDescription

            Task { @MainActor [weak self] in
                self?.handleRecognitionUpdate(
                    transcript: updatedTranscript,
                    isFinal: isFinal,
                    errorMessage: errorMessage
                )
            }
        }

        let bufferSink = SpeechAudioBufferSink(request: request)
        let audioTap: @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void = { buffer, _ in
            bufferSink.append(buffer)
        }

        inputNode.installTap(
            onBus: 0,
            bufferSize: 1_024,
            format: nil,
            block: audioTap
        )
        tappedInputNode = inputNode

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            stop()
            throw SpeechRecognitionFailure.recognitionFailed(error.localizedDescription)
        }

        audioConfigurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleAudioConfigurationChange()
            }
        }

        maximumDurationTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.maximumListeningDuration)
            } catch {
                return
            }

            guard let self, !Task.isCancelled else { return }
            self.finishWithCurrentTranscript()
        }
    }

    func stop() {
        silenceTask?.cancel()
        maximumDurationTask?.cancel()
        silenceTask = nil
        maximumDurationTask = nil

        tearDownAudioEngine()

        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        transcript = ""
        onTranscript = nil
        onCompletion = nil
    }

    private func handleRecognitionUpdate(
        transcript updatedTranscript: String?,
        isFinal: Bool,
        errorMessage: String?
    ) {
        guard onCompletion != nil else { return }

        if let updatedTranscript, !updatedTranscript.isEmpty {
            transcript = updatedTranscript
            onTranscript?(updatedTranscript)
            scheduleSilenceTimeout()
        }

        if isFinal {
            finishWithCurrentTranscript()
        } else if let errorMessage {
            if transcript.isEmpty {
                finish(.failure(.recognitionFailed(errorMessage)))
            } else {
                finish(.success(transcript))
            }
        }
    }

    private func handleAudioConfigurationChange() {
        guard onCompletion != nil else { return }
        finish(.failure(.audioConfigurationChanged))
    }

    private func scheduleSilenceTimeout() {
        silenceTask?.cancel()
        silenceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.silenceDuration)
            } catch {
                return
            }

            guard let self, !Task.isCancelled else { return }
            self.finishWithCurrentTranscript()
        }
    }

    private func finishWithCurrentTranscript() {
        transcript.isEmpty
            ? finish(.failure(.noSpeech))
            : finish(.success(transcript))
    }

    private func finish(_ result: Result<String, SpeechRecognitionFailure>) {
        guard let completion = onCompletion else { return }

        silenceTask?.cancel()
        maximumDurationTask?.cancel()
        silenceTask = nil
        maximumDurationTask = nil

        tearDownAudioEngine()

        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        recognitionRequest = nil
        recognitionTask = nil
        transcript = ""
        onTranscript = nil
        onCompletion = nil

        completion(result)
    }

    private func tearDownAudioEngine() {
        if let audioConfigurationObserver {
            NotificationCenter.default.removeObserver(audioConfigurationObserver)
            self.audioConfigurationObserver = nil
        }

        guard let audioEngine else {
            tappedInputNode = nil
            return
        }

        if audioEngine.isRunning {
            audioEngine.stop()
        }

        if let tappedInputNode {
            tappedInputNode.removeTap(onBus: 0)
            self.tappedInputNode = nil
        }

        audioEngine.reset()
        self.audioEngine = nil
    }

    nonisolated private static func requestMicrophonePermission() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            true
        case .notDetermined:
            await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    continuation.resume(returning: granted)
                }
            }
        case .denied, .restricted:
            false
        @unknown default:
            false
        }
    }

    nonisolated private static func requestSpeechRecognitionPermission() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            true
        case .notDetermined:
            await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        case .denied, .restricted:
            false
        @unknown default:
            false
        }
    }
}
