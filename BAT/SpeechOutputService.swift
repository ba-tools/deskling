@preconcurrency import AVFoundation
@preconcurrency import Foundation

struct PocketTTSRequest {
    static let endpoint = URL(string: "http://127.0.0.1:8124/tts")!
    static let defaultVoice = "lola"

    static func make(
        text: String,
        voice: String = defaultVoice,
        endpoint: URL = endpoint,
        boundary: String = "bat-pocket-tts-\(UUID().uuidString)"
    ) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue(
            "multipart/form-data; boundary=\(boundary)",
            forHTTPHeaderField: "Content-Type"
        )
        request.httpBody = multipartBody(
            fields: [("text", text), ("voice_url", voice)],
            boundary: boundary
        )
        return request
    }

    private static func multipartBody(
        fields: [(name: String, value: String)],
        boundary: String
    ) -> Data {
        var body = Data()

        for field in fields {
            body.append("--\(boundary)\r\n".utf8Data)
            body.append(
                "Content-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n".utf8Data
            )
            body.append(field.value.utf8Data)
            body.append("\r\n".utf8Data)
        }

        body.append("--\(boundary)--\r\n".utf8Data)
        return body
    }
}

struct PocketTTSWaveParser {
    struct Format: Equatable, Sendable {
        let audioFormat: UInt16
        let channels: UInt16
        let sampleRate: UInt32
        let bitsPerSample: UInt16
    }

    enum ParserError: Error, Equatable {
        case invalidHeader
        case missingFormat
        case unsupportedFormat(Format)
        case incompleteWave
        case truncatedSample
    }

    private(set) var format: Format?
    private var buffer = Data()
    private var foundRIFFHeader = false
    private var foundDataChunk = false

    mutating func append(_ data: Data) throws -> Data? {
        buffer.append(data)
        try parseHeaderIfPossible()

        guard foundDataChunk else { return nil }
        let completeByteCount = buffer.count - (buffer.count % 2)
        guard completeByteCount > 0 else { return nil }

        let pcm = Data(buffer.prefix(completeByteCount))
        buffer.removeFirst(completeByteCount)
        return pcm
    }

    mutating func finish() throws {
        guard foundDataChunk else { throw ParserError.incompleteWave }
        guard buffer.isEmpty else { throw ParserError.truncatedSample }
    }

    private mutating func parseHeaderIfPossible() throws {
        if !foundRIFFHeader {
            guard buffer.count >= 12 else { return }
            guard buffer.ascii(at: 0, count: 4) == "RIFF",
                  buffer.ascii(at: 8, count: 4) == "WAVE" else {
                throw ParserError.invalidHeader
            }
            buffer.removeFirst(12)
            foundRIFFHeader = true
        }

        while !foundDataChunk {
            guard buffer.count >= 8 else { return }
            let chunkID = buffer.ascii(at: 0, count: 4)
            let chunkSize = Int(buffer.littleEndianUInt32(at: 4))

            if chunkID == "data" {
                buffer.removeFirst(8)
                guard let format else { throw ParserError.missingFormat }
                let expected = Format(
                    audioFormat: 1,
                    channels: 1,
                    sampleRate: 24_000,
                    bitsPerSample: 16
                )
                guard format == expected else {
                    throw ParserError.unsupportedFormat(format)
                }
                foundDataChunk = true
                return
            }

            let paddedChunkSize = chunkSize + (chunkSize % 2)
            guard buffer.count >= 8 + paddedChunkSize else { return }

            if chunkID == "fmt " {
                guard chunkSize >= 16 else { throw ParserError.invalidHeader }
                format = Format(
                    audioFormat: buffer.littleEndianUInt16(at: 8),
                    channels: buffer.littleEndianUInt16(at: 10),
                    sampleRate: buffer.littleEndianUInt32(at: 12),
                    bitsPerSample: buffer.littleEndianUInt16(at: 22)
                )
            }

            buffer.removeFirst(8 + paddedChunkSize)
        }
    }
}

private enum PocketTTSEvent: Sendable {
    case response(statusCode: Int)
    case data(Data)
    case completed(errorDescription: String?)
}

private final class PocketTTSStreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncStream<PocketTTSEvent>.Continuation

    init(continuation: AsyncStream<PocketTTSEvent>.Continuation) {
        self.continuation = continuation
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        continuation.yield(.response(statusCode: statusCode))
        completionHandler(.allow)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        continuation.yield(.data(data))
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: (any Error)?
    ) {
        continuation.yield(.completed(errorDescription: error?.localizedDescription))
        continuation.finish()
    }
}

@MainActor
final class SpeechOutputService: NSObject, AVSpeechSynthesizerDelegate {
    private enum Backend {
        case idle
        case pocket
        case apple
    }

    private let synthesizer = AVSpeechSynthesizer()
    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let pocketAudioFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 24_000,
        channels: 1,
        interleaved: false
    )!

    private var backend = Backend.idle
    private var currentSpeechID: UUID?
    private var onCompletion: (() -> Void)?

    private var pocketSession: URLSession?
    private var pocketSessionDelegate: PocketTTSStreamDelegate?
    private var pocketTask: URLSessionDataTask?
    private var pocketEventTask: Task<Void, Never>?
    private var waveParser = PocketTTSWaveParser()
    private var pocketPlaybackStarted = false
    private var pocketNetworkFinished = false
    private var pendingPocketBuffers = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, usePocketVoice: Bool, onCompletion: @escaping () -> Void) {
        stop()

        let speechID = UUID()
        currentSpeechID = speechID
        self.onCompletion = onCompletion
        if usePocketVoice {
            startPocketSpeech(text, speechID: speechID)
        } else {
            speakWithMacVoice(text, speechID: speechID)
        }
    }

    func stop() {
        currentSpeechID = nil
        onCompletion = nil
        backend = .idle
        stopPocketSpeech()

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
    }

    private func startPocketSpeech(_ text: String, speechID: UUID) {
        backend = .pocket
        waveParser = PocketTTSWaveParser()
        pocketPlaybackStarted = false
        pocketNetworkFinished = false
        pendingPocketBuffers = 0

        let eventPair = AsyncStream.makeStream(of: PocketTTSEvent.self)
        let delegate = PocketTTSStreamDelegate(continuation: eventPair.continuation)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 120
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        let task = session.dataTask(with: PocketTTSRequest.make(text: text))

        pocketSessionDelegate = delegate
        pocketSession = session
        pocketTask = task
        pocketEventTask = Task { @MainActor [weak self] in
            for await event in eventPair.stream {
                guard !Task.isCancelled else { return }
                self?.handlePocketEvent(event, text: text, speechID: speechID)
            }
        }
        task.resume()
    }

    private func handlePocketEvent(_ event: PocketTTSEvent, text: String, speechID: UUID) {
        guard currentSpeechID == speechID, backend == .pocket else { return }

        switch event {
        case let .response(statusCode):
            guard statusCode == 200 else {
                speakWithMacVoice(text, speechID: speechID)
                return
            }

        case let .data(data):
            do {
                if let pcm = try waveParser.append(data), !pcm.isEmpty {
                    try schedulePocketAudio(pcm, speechID: speechID)
                }
            } catch {
                handlePocketFailure(text, speechID: speechID)
            }

        case let .completed(errorDescription):
            if errorDescription != nil {
                handlePocketFailure(text, speechID: speechID)
                return
            }

            do {
                try waveParser.finish()
                pocketNetworkFinished = true
                finishPocketSpeechIfReady(speechID: speechID)
            } catch {
                handlePocketFailure(text, speechID: speechID)
            }
        }
    }

    private func schedulePocketAudio(_ pcm: Data, speechID: UUID) throws {
        let frameCount = AVAudioFrameCount(pcm.count / MemoryLayout<Int16>.size)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(
                pcmFormat: pocketAudioFormat,
                frameCapacity: frameCount
              ),
              let samples = buffer.floatChannelData?.pointee else {
            throw PocketTTSWaveParser.ParserError.invalidHeader
        }

        buffer.frameLength = frameCount
        pcm.withUnsafeBytes { bytes in
            for index in 0..<Int(frameCount) {
                let sample = bytes.loadUnaligned(fromByteOffset: index * 2, as: Int16.self)
                samples[index] = Float(Int16(littleEndian: sample)) / 32768
            }
        }

        if !audioEngine.isRunning {
            let output = audioEngine.outputNode.outputFormat(forBus: 0)
            guard output.sampleRate > 0, output.channelCount > 0 else {
                throw CocoaError(.featureUnsupported)
            }
            if playerNode.engine == nil {
                audioEngine.attach(playerNode)
                audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: pocketAudioFormat)
            }
            audioEngine.prepare()
            try audioEngine.start()
        }

        pendingPocketBuffers += 1
        playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in
                self?.pocketBufferDidPlay(speechID: speechID)
            }
        }
        if !playerNode.isPlaying {
            playerNode.play()
        }
        pocketPlaybackStarted = true
    }

    private func pocketBufferDidPlay(speechID: UUID) {
        guard currentSpeechID == speechID, backend == .pocket else { return }
        pendingPocketBuffers = max(0, pendingPocketBuffers - 1)
        finishPocketSpeechIfReady(speechID: speechID)
    }

    private func finishPocketSpeechIfReady(speechID: UUID) {
        guard pocketNetworkFinished, pendingPocketBuffers == 0 else { return }
        finishSpeech(speechID: speechID)
    }

    private func handlePocketFailure(_ text: String, speechID: UUID) {
        if pocketPlaybackStarted {
            finishSpeech(speechID: speechID)
        } else {
            speakWithMacVoice(text, speechID: speechID)
        }
    }

    private func speakWithMacVoice(_ text: String, speechID: UUID) {
        guard currentSpeechID == speechID else { return }
        stopPocketSpeech(cancelEventTask: false)
        backend = .apple

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        utterance.pitchMultiplier = 1.08
        synthesizer.speak(utterance)
    }

    private func finishSpeech(speechID: UUID) {
        guard currentSpeechID == speechID else { return }
        let completion = onCompletion
        currentSpeechID = nil
        onCompletion = nil
        backend = .idle
        stopPocketSpeech()
        completion?()
    }

    private func stopPocketSpeech(cancelEventTask: Bool = true) {
        if cancelEventTask {
            pocketEventTask?.cancel()
        }
        pocketEventTask = nil
        pocketTask?.cancel()
        pocketTask = nil
        pocketSession?.invalidateAndCancel()
        pocketSession = nil
        pocketSessionDelegate = nil

        if playerNode.engine != nil {
            playerNode.stop()
            playerNode.reset()
        }
        if audioEngine.isRunning {
            audioEngine.stop()
        }

        waveParser = PocketTTSWaveParser()
        pocketPlaybackStarted = false
        pocketNetworkFinished = false
        pendingPocketBuffers = 0
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor [weak self] in
            guard let self,
                  self.backend == .apple,
                  let speechID = self.currentSpeechID else { return }
            self.finishSpeech(speechID: speechID)
        }
    }
}

private extension String {
    var utf8Data: Data { Data(utf8) }
}

private extension Data {
    func ascii(at offset: Int, count: Int) -> String? {
        guard offset >= 0, count >= 0, offset + count <= self.count else { return nil }
        let start = index(startIndex, offsetBy: offset)
        let end = index(start, offsetBy: count)
        return String(data: self[start..<end], encoding: .ascii)
    }

    func littleEndianUInt16(at offset: Int) -> UInt16 {
        UInt16(byte(at: offset)) | (UInt16(byte(at: offset + 1)) << 8)
    }

    func littleEndianUInt32(at offset: Int) -> UInt32 {
        UInt32(byte(at: offset))
            | (UInt32(byte(at: offset + 1)) << 8)
            | (UInt32(byte(at: offset + 2)) << 16)
            | (UInt32(byte(at: offset + 3)) << 24)
    }

    private func byte(at offset: Int) -> UInt8 {
        self[index(startIndex, offsetBy: offset)]
    }
}
