import Foundation
import Testing
@testable import VoxFlowCore

/// `encode` copies all samples in one go. These tests hold it to the exact
/// bytes of the original version, which appended one sample at a time.
@Suite("WAVEncoder bulk encoding")
struct WAVEncoderBulkTests {
    /// The original encoder, kept here as the reference.
    private static func sampleBySample(_ samples: [Int16], sampleRate: Double) -> Data {
        let dataSize = UInt32(samples.count * 2)
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(Data("RIFF".utf8)); append(36 + dataSize); data.append(Data("WAVE".utf8))
        data.append(Data("fmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate) * 2); append(UInt16(2)); append(UInt16(16))
        data.append(Data("data".utf8)); append(dataSize)
        for sample in samples { append(UInt16(bitPattern: sample)) }
        return data
    }

    @Test("same bytes as the original for every length around the edges", arguments: [0, 1, 2, 3, 7, 480, 481, 1023, 15_999, 16_001])
    func sameBytesAtAnyLength(count: Int) {
        let samples = (0..<count).map { Int16(truncatingIfNeeded: $0 &* 7919 &- 12_345) }
        #expect(WAVEncoder.encode(pcm16Samples: samples, sampleRate: 16_000) == Self.sampleBySample(samples, sampleRate: 16_000))
    }

    @Test("same bytes for every possible sample value")
    func sameBytesForEveryValue() {
        let samples = Array(Int16.min...Int16.max)
        #expect(WAVEncoder.encode(pcm16Samples: samples, sampleRate: 16_000) == Self.sampleBySample(samples, sampleRate: 16_000))
    }

    @Test("same bytes for silence and at other sample rates", arguments: [8_000, 16_000, 44_100, 48_000] as [Double])
    func sameBytesForSilence(sampleRate: Double) {
        let samples = [Int16](repeating: 0, count: 4_801)
        #expect(WAVEncoder.encode(pcm16Samples: samples, sampleRate: sampleRate) == Self.sampleBySample(samples, sampleRate: sampleRate))
    }

    @Test("same bytes for loud, clipped and out-of-range recordings")
    func sameBytesForOutOfRangeRecordings() {
        let recorded: [Float] = [0, -0, 1, -1, 1.0001, -1.0001, 2, -2, 1e9, -1e9, .infinity, -.infinity, .leastNonzeroMagnitude, 0.5, -0.5]
        let samples = PCM16Conversion.convert(recorded)
        #expect(samples.max() == 32_767)
        #expect(samples.min() == -32_767)
        #expect(WAVEncoder.encode(pcm16Samples: samples, sampleRate: 16_000) == Self.sampleBySample(samples, sampleRate: 16_000))
    }
}
