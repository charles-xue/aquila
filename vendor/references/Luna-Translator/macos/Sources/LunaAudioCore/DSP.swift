import Foundation

public enum DSP {
    public static func int16Samples(_ data: Data) -> [Int16] {
        let count = data.count / 2
        var samples = [Int16](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for i in 0 ..< count {
                samples[i] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
            }
        }
        return samples
    }

    public static func pcm16Data(_ samples: [Int16]) -> Data {
        var data = Data(count: samples.count * 2)
        data.withUnsafeMutableBytes { raw in
            for (i, s) in samples.enumerated() {
                raw.storeBytes(of: s.littleEndian, toByteOffset: i * 2, as: Int16.self)
            }
        }
        return data
    }

    /// RMS normalised to full scale (0...1).
    public static func rms(_ samples: [Int16]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for s in samples {
            let x = Double(s) / 32768.0
            sum += x * x
        }
        return (sum / Double(samples.count)).squareRoot()
    }

    public static func dbfs(rms: Double) -> Double {
        guard rms > 1e-6 else { return -120 }
        return 20 * log10(rms)
    }

    /// Fraction of total signal energy that sits at `frequency` (Goertzel,
    /// evaluated in blocks so slow drift from resampling does not matter).
    /// ~1.0 for a pure tone, ~0 for silence or unrelated audio. Returns 0 when
    /// the input is essentially silent (below about -90 dBFS).
    public static func toneRatio(_ samples: [Int16], sampleRate: Double, frequency: Double, blockSize: Int = 1600) -> Double {
        guard blockSize > 0, samples.count >= blockSize else { return 0 }
        let omega = 2 * Double.pi * frequency / sampleRate
        let coeff = 2 * cos(omega)
        var toneEnergy = 0.0
        var totalEnergy = 0.0
        var start = 0
        while start + blockSize <= samples.count {
            var s1 = 0.0, s2 = 0.0, energy = 0.0
            for i in start ..< start + blockSize {
                let x = Double(samples[i]) / 32768.0
                energy += x * x
                let s0 = x + coeff * s1 - s2
                s2 = s1
                s1 = s0
            }
            let power = s1 * s1 + s2 * s2 - coeff * s1 * s2
            // A pure sinusoid of amplitude A gives power ≈ (A·N/2)², energy ≈ A²·N/2.
            toneEnergy += 2 * power / Double(blockSize)
            totalEnergy += energy
            start += blockSize
        }
        let analysed = Double(start)
        guard totalEnergy / analysed > 1e-9 else { return 0 }
        return min(1, toneEnergy / totalEnergy)
    }

    public static func sine(frequency: Double, sampleRate: Double, seconds: Double, amplitude: Double = 0.5) -> [Int16] {
        let count = Int(sampleRate * seconds)
        let step = 2 * Double.pi * frequency / sampleRate
        return (0 ..< count).map { i in
            Int16(max(-32767, min(32767, (amplitude * sin(step * Double(i)) * 32767).rounded())))
        }
    }
}

public enum WAV {
    /// 44-byte canonical header + PCM16LE mono data.
    public static func pcm16Mono(sampleRate: Int, pcm: Data) -> Data {
        var out = Data(capacity: 44 + pcm.count)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        out.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
        out.append(contentsOf: Array("WAVE".utf8))
        out.append(contentsOf: Array("fmt ".utf8)); u32(16)
        u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        out.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count))
        out.append(pcm)
        return out
    }

    /// Minimal reader for files produced by `pcm16Mono` (tests / self-checks).
    public static func parsePCM16Mono(_ data: Data) -> (sampleRate: Int, pcm: Data)? {
        guard data.count >= 44,
              data.prefix(4) == Data("RIFF".utf8),
              data[8 ..< 12] == Data("WAVE".utf8)
        else { return nil }
        func u32(_ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 | Int(data[at + 2]) << 16 | Int(data[at + 3]) << 24 }
        let rate = u32(24)
        let length = u32(40)
        guard data.count >= 44 + length else { return nil }
        return (rate, Data(data[44 ..< 44 + length]))
    }
}
