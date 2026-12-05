import Foundation
import Testing
@testable import Deskling

struct SpeechOutputServiceTests {
    @Test
    func pocketRequestUsesLolaAndTheLoopbackService() throws {
        let request = PocketTTSRequest.make(
            text: "Hello from BAT",
            boundary: "test-boundary"
        )
        let body = try #require(request.httpBody)
        let bodyText = try #require(String(data: body, encoding: .utf8))

        #expect(request.url?.absoluteString == "http://127.0.0.1:8124/tts")
        #expect(request.httpMethod == "POST")
        #expect(
            request.value(forHTTPHeaderField: "Content-Type")
                == "multipart/form-data; boundary=test-boundary"
        )
        #expect(bodyText.contains("name=\"text\"\r\n\r\nHello from BAT"))
        #expect(bodyText.contains("name=\"voice_url\"\r\n\r\nlola"))
        #expect(bodyText.hasSuffix("--test-boundary--\r\n"))
    }

    @Test
    func waveParserStreamsPCMWhenEveryNetworkChunkIsOneByte() throws {
        let expectedPCM = Data([0x10, 0x20, 0x30, 0x40, 0x50, 0x60])
        let wave = makeWave(pcm: expectedPCM)
        var parser = PocketTTSWaveParser()
        var receivedPCM = Data()

        for byte in wave {
            if let chunk = try parser.append(Data([byte])) {
                receivedPCM.append(chunk)
            }
        }
        try parser.finish()

        #expect(
            parser.format
                == PocketTTSWaveParser.Format(
                    audioFormat: 1,
                    channels: 1,
                    sampleRate: 24_000,
                    bitsPerSample: 16
                )
        )
        #expect(receivedPCM == expectedPCM)
    }

    @Test
    func waveParserRejectsAnUnsupportedSampleRate() {
        var parser = PocketTTSWaveParser()
        let wave = makeWave(pcm: Data([0, 0]), sampleRate: 16_000)

        #expect(throws: PocketTTSWaveParser.ParserError.unsupportedFormat(
            .init(audioFormat: 1, channels: 1, sampleRate: 16_000, bitsPerSample: 16)
        )) {
            _ = try parser.append(wave)
        }
    }

    private func makeWave(pcm: Data, sampleRate: UInt32 = 24_000) -> Data {
        var wave = Data("RIFF".utf8)
        wave.appendLittleEndian(UInt32(36 + pcm.count))
        wave.append(Data("WAVEfmt ".utf8))
        wave.appendLittleEndian(UInt32(16))
        wave.appendLittleEndian(UInt16(1))
        wave.appendLittleEndian(UInt16(1))
        wave.appendLittleEndian(sampleRate)
        wave.appendLittleEndian(sampleRate * 2)
        wave.appendLittleEndian(UInt16(2))
        wave.appendLittleEndian(UInt16(16))
        wave.append(Data("data".utf8))
        wave.appendLittleEndian(UInt32(pcm.count))
        wave.append(pcm)
        return wave
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ integer: T) {
        var value = integer.littleEndian
        Swift.withUnsafeBytes(of: &value) { bytes in
            append(contentsOf: bytes)
        }
    }
}
