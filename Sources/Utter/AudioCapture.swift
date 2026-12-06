import Accelerate
import AudioToolbox
import AVFoundation

/// Converts arbitrary PCM buffers to a target format, one buffer at a time.
final class BufferConverter {
    private let converter: AVAudioConverter
    private let source: AVAudioFormat
    private let target: AVAudioFormat

    init?(from source: AVAudioFormat, to target: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: source, to: target) else { return nil }
        converter.primeMethod = .none
        // Mix every microphone channel into the mono the engines want. Without this the
        // converter keeps only the first channel, which is silent on some USB and
        // multi-channel microphones.
        if source.channelCount > target.channelCount { converter.downmix = true }
        self.converter = converter
        self.source = source
        self.target = target
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let ratio = target.sampleRate / source.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if consumed {
                status.pointee = .noDataNow
                return nil
            }
            consumed = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}

/// Microphone capture that delivers buffers already converted to the engine's format.
final class AudioCapture {
    /// A new engine for every recording: a reused one can keep the previous microphone's
    /// format after the input device changes (AirPods connected, etc.) and then fail or crash.
    private var engine: AVAudioEngine?
    /// The microphone of the current or last recording.
    private(set) var deviceName = "the microphone"
    /// Loudest buffer of the current or last recording, 0...1; stays 0 when the microphone
    /// delivered nothing or only digital silence (it failed to start).
    private var peak = Stats()
    var heardAnything: Bool { peak.value > 0.02 }

    private final class Stats: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Float = 0
        var value: Float { lock.withLock { stored } }
        func reset() { lock.withLock { stored = 0 } }
        func note(_ level: Float) { lock.withLock { stored = max(stored, level) } }
    }

    /// `onLevel` receives a 0...1 loudness value per buffer (audio thread).
    func start(
        format target: AVAudioFormat,
        onBuffer: @escaping (AVAudioPCMBuffer) -> Void,
        onLevel: @escaping (Float) -> Void
    ) throws {
        stop()
        peak.reset()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        // Record from the chosen microphone (see `Microphones.preferred`); without one the
        // input stays whatever macOS uses by default.
        if let device = Microphones.preferred(for: Settings.microphone), let unit = input.audioUnit {
            var id = device.id
            let status = AudioUnitSetProperty(
                unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                &id, UInt32(MemoryLayout<AudioDeviceID>.size))
            if status == noErr {
                deviceName = device.name
            } else {
                NSLog("Utter: could not record from %@ (%d); using the default microphone", device.name, status)
                deviceName = Microphones.systemDefault()?.name ?? "the microphone"
            }
        } else {
            deviceName = Microphones.systemDefault()?.name ?? "the microphone"
        }
        let source = input.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0 else {
            throw EngineError("No microphone input available")
        }
        guard let converter = BufferConverter(from: source, to: target) else {
            throw EngineError("Cannot convert microphone audio to \(target)")
        }
        // Passing nil lets the tap use whatever format the hardware is delivering right now.
        let peak = self.peak
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            if buffer.format == source {
                if let converted = converter.convert(buffer) { onBuffer(converted) }
            } else if let adapted = BufferConverter(from: buffer.format, to: target)?.convert(buffer) {
                onBuffer(adapted)
            }
            let level = Self.level(of: buffer)
            peak.note(level)
            onLevel(level)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
    }

    func stop() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
    }

    /// RMS mapped from roughly -50 dB (silence) ... -12 dB (loud speech) to 0...1.
    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var rms: Float = 0
        vDSP_rmsqv(samples, 1, &rms, vDSP_Length(buffer.frameLength))
        let db = 20 * log10(max(rms, 1e-6))
        return min(max((db + 50) / 38, 0), 1)
    }
}
