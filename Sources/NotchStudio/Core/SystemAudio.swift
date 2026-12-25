import AVFoundation
import AudioToolbox
import CoreAudio

enum AudioProblem: LocalizedError {
    case unsupported, noOutput, failed(String, OSStatus)
    var errorDescription: String? {
        switch self {
        case .unsupported: "Нужна macOS 14.2 или новее"
        case .noOutput: "Не найдено устройство вывода звука"
        case .failed(let step, let code): "Звук системы недоступен (\(step), \(code))"
        }
    }
}

/// Listens to everything the Mac plays through one shared Core Audio tap. Nothing is recorded or stored.
final class SystemAudio: @unchecked Sendable {
    static let shared = SystemAudio()
    typealias Handler = (AVAudioPCMBuffer) -> Void

    // Opening and closing happen on `control`; buffers arrive on `io`.
    private let control = DispatchQueue(label: "com.notchstudio.audio.control", qos: .userInitiated)
    private let io = DispatchQueue(label: "com.notchstudio.audio.io", qos: .userInteractive)
    private let lock = NSLock()
    private var handlers: [String: Handler] = [:]
    private var heardAt = Date.distantPast
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var watchesOutput = false

    /// When a non-silent sample last arrived. macOS delivers pure silence until the person allows access.
    var lastSound: Date { lock.withLock { heardAt } }

    func add(_ id: String, handler: @escaping Handler) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            control.async {
                self.lock.withLock { self.handlers[id] = handler }
                do {
                    if self.procID == nil { try self.open() }
                    done.resume()
                } catch {
                    self.lock.withLock { self.handlers[id] = nil }
                    self.close()
                    done.resume(throwing: error)
                }
            }
        }
    }

    func remove(_ id: String) {
        control.async {
            let empty = self.lock.withLock { () -> Bool in self.handlers[id] = nil; return self.handlers.isEmpty }
            if empty { self.close() }
        }
    }

    private func open() throws {
        guard #available(macOS 14.2, *) else { throw AudioProblem.unsupported }
        guard let output = Self.defaultOutput(), let outputUID = Self.uid(of: output) else { throw AudioProblem.noOutput }

        let tap = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tap.uuid = UUID()
        tap.name = "Notch Studio"
        tap.isPrivate = true
        tap.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(tap, &tapID), "tap")

        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Notch Studio",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tap.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]]
        ]
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &deviceID), "device")

        var stream = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = Self.address(kAudioTapPropertyFormat)
        try check(AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &stream), "format")
        guard let format = AVAudioFormat(streamDescription: &stream) else { throw AudioProblem.failed("format", 0) }

        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, io) { [weak self] _, input, _, _, _ in
            guard let self, let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input, deallocator: nil) else { return }
            let silent = Self.isSilent(buffer)
            let current = self.lock.withLock { () -> [Handler] in
                if !silent { self.heardAt = Date() }
                return Array(self.handlers.values)
            }
            current.forEach { $0(buffer) }
        }, "callback")
        try check(AudioDeviceStart(deviceID, procID), "start")
        watchOutput()
    }

    private func close() {
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
            self.procID = nil
        }
        if deviceID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(deviceID); deviceID = AudioObjectID(kAudioObjectUnknown) }
        if tapID != kAudioObjectUnknown {
            if #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    /// Plugging in headphones changes the output device, so the tap is rebuilt around the new one.
    private func watchOutput() {
        guard !watchesOutput else { return }
        watchesOutput = true
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, control) { [weak self] _, _ in
            guard let self, self.procID != nil else { return }
            self.close()
            do { try self.open() } catch { self.close() }
        }
    }

    private func check(_ status: OSStatus, _ step: String) throws {
        if status != noErr { throw AudioProblem.failed(step, status) }
    }

    private static func isSilent(_ buffer: AVAudioPCMBuffer) -> Bool {
        guard let samples = buffer.floatChannelData?[0] else { return false }
        for i in stride(from: 0, to: Int(buffer.frameLength), by: 16) where abs(samples[i]) > 0.00001 { return false }
        return true
    }

    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func defaultOutput() -> AudioObjectID? {
        var id = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != kAudioObjectUnknown ? id : nil
    }

    private static func uid(of device: AudioObjectID) -> String? {
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var address = address(kAudioDevicePropertyDeviceUID)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value?.takeRetainedValue() as String? : nil
    }
}

/// The volume of the current output device, 0...1. Nil when the device has no software volume (some HDMI displays).
enum SystemVolume {
    static var value: Float? {
        get {
            guard let device = SystemAudio.defaultOutput() else { return nil }
            var volume = Float(0)
            var size = UInt32(MemoryLayout<Float>.size)
            var address = SystemAudio.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
            return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume) == noErr ? volume : nil
        }
        set {
            guard let newValue, let device = SystemAudio.defaultOutput() else { return }
            var volume = max(0, min(1, newValue))
            var address = SystemAudio.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float>.size), &volume)
            var muted = UInt32(volume <= 0.001 ? 1 : 0)
            address.mSelector = kAudioDevicePropertyMute
            AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &muted)
        }
    }
}

/// Turns captured audio into the format a speech model wants. Used from one queue at a time.
final class BufferConverter {
    let target: AVAudioFormat
    private var converter: AVAudioConverter?
    init(target: AVAudioFormat) { self.target = target }

    func convert(_ input: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if converter?.inputFormat != input.format {
            converter = AVAudioConverter(from: input.format, to: target)
            converter?.downmix = true
            converter?.primeMethod = .none
        }
        let frames = AVAudioFrameCount(Double(input.frameLength) * target.sampleRate / input.format.sampleRate) + 32
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: frames) else { return nil }
        var used = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if used { status.pointee = .noDataNow; return nil }
            used = true
            status.pointee = .haveData
            return input
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }
}

/// Loudness of the music in four bands, so the bars and the character move to the real sound. Optional.
final class SoundPulse: @unchecked Sendable {
    static let shared = SoundPulse()
    private let lock = NSLock()
    private var bands: [Float] = [0, 0, 0, 0]
    private var filters: [Float] = [0, 0, 0]
    private var updated = Date.distantPast
    private(set) var running = false

    /// Levels 0...1 from bass to treble, or nil when no sound is being measured.
    var levels: [Double]? {
        lock.withLock { Date().timeIntervalSince(updated) < 0.4 ? bands.map(Double.init) : nil }
    }

    func start() {
        guard !running else { return }
        running = true
        Task {
            do { try await SystemAudio.shared.add("pulse") { [weak self] in self?.measure($0) } } catch { running = false }
        }
    }

    func stop() {
        guard running else { return }
        running = false
        SystemAudio.shared.remove("pulse")
    }

    private func measure(_ buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
        let step = buffer.format.isInterleaved ? Int(buffer.format.channelCount) : 1
        let rate = Float(buffer.format.sampleRate)
        let cutoffs: [Float] = [150, 800, 3500].map { 1 - exp(-2 * .pi * $0 / rate) }
        var sums: [Float] = [0, 0, 0, 0]
        for i in 0..<Int(buffer.frameLength) {
            let x = samples[i * step]
            for f in 0..<3 { filters[f] += cutoffs[f] * (x - filters[f]) }
            let parts = [filters[0], filters[1] - filters[0], filters[2] - filters[1], x - filters[2]]
            for b in 0..<4 { sums[b] += parts[b] * parts[b] }
        }
        let gains: [Float] = [3.2, 4, 6, 9]
        lock.withLock {
            for b in 0..<4 {
                let level = min(1, sqrt(sums[b] / Float(buffer.frameLength)) * gains[b])
                bands[b] = max(level, bands[b] * 0.82)
            }
            if sums.reduce(0, +) > 0 { updated = Date() }
        }
    }
}
