import AVFoundation
import CoreAudio
import Observation
import os

/// Choices kept between launches. The mic is left out on purpose: it is only ever on when asked.
private enum Saved {
    static let store = UserDefaults.standard
    static func float(_ key: String, default value: Float) -> Float { store.object(forKey: key) as? Float ?? value }
}

@MainActor @Observable
final class DuoModel {
    private(set) var headsets: [AudioDevice] = []
    private(set) var volumes: [String: Float] = [:]
    private(set) var isPlayingToBoth = false
    private(set) var isTalking = false
    /// Set when the sound was sent somewhere other than the headphones, such as the speakers.
    private(set) var otherOutput: String?
    private(set) var hasVolumeKeys = false
    private(set) var message: String?
    private(set) var paired: [PairedHeadset] = []
    private(set) var connecting: Set<String> = []
    var wantsBoth = Saved.store.object(forKey: "wantsBoth") as? Bool ?? true {
        didSet { Saved.store.set(wantsBoth, forKey: "wantsBoth"); sync() }
    }
    var wantsTalk = false { didSet { wantsTalk ? askForMic() : restartTalk() } }
    static let macMic = "mac"
    static let bothMics = "both"
    /// `macMic`, `bothMics`, or the Bluetooth address of the headset whose mic is used.
    var micChoice = Saved.store.string(forKey: "mic") ?? DuoModel.macMic {
        didSet { Saved.store.set(micChoice, forKey: "mic"); restartTalk() }
    }
    var voiceGain = Saved.float("voiceGain", default: DuoModel.defaultGain) {
        didSet { Saved.store.set(voiceGain, forKey: "voiceGain"); settings.gain = voiceGain }
    }
    /// Higher picks up quieter speech.
    var sensitivity = Saved.float("sensitivity", default: DuoModel.defaultSensitivity) {
        didSet { Saved.store.set(sensitivity, forKey: "sensitivity"); settings.thresholdDB = -sensitivity }
    }

    /// How long the voice channel stays open after the last word.
    var holdSeconds = Saved.float("holdSeconds", default: SpeechGate.defaultHoldSeconds) {
        didSet { Saved.store.set(holdSeconds, forKey: "holdSeconds"); settings.holdSeconds = holdSeconds }
    }
    /// Bluetooth addresses of headsets the app should leave alone.
    private(set) var excluded = Set(Saved.store.stringArray(forKey: "excluded") ?? []) {
        didSet { Saved.store.set(excluded.sorted(), forKey: "excluded"); sync() }
    }

    static let gainRange: ClosedRange<Float> = 0.5...12
    static let sensitivityRange: ClosedRange<Float> = 20...65
    static let holdRange: ClosedRange<Float> = 0.3...2
    private static let defaultGain: Float = 3
    private static let defaultSensitivity: Float = 52

    private static let log = Logger(subsystem: "uz.rasulov.movieduo", category: "voice")

    let settings = TalkSettings()
    /// Connected headsets that have a mic, by address.
    private(set) var headsetsWithMic: Set<String> = []

    /// The Mac can keep only one Bluetooth mic open; a second one goes silent.
    var canUseBothMics: Bool {
        headsets.count > 1 && headsets.allSatisfy { headsetsWithMic.contains($0.address) } && headsets.filter(\.isBluetooth).count < 2
    }

    /// The saved choice, or the MacBook mic while that choice isn't possible.
    var activeMic: String {
        if micChoice == Self.bothMics { return canUseBothMics ? micChoice : Self.macMic }
        return headsetsWithMic.contains(micChoice) ? micChoice : Self.macMic
    }
    private let keys = VolumeKeys()
    private var balance: [String: Float] = [:]
    private var volumeBeforeMute: Float?
    private var duo: AudioObjectID?
    private var joined: [String] = []
    private var previousOutputUID: String?
    private var paths: [TalkPath] = []
    private var pendingSync: Task<Void, Never>?
    private static let settleTime = Duration.seconds(2)
    private static let keyStep: Float = 1.0 / 16

    var master: Float { volumes.values.max() ?? 0 }

    var status: String {
        if let otherOutput { return "Sound is going to \(otherOutput)" }
        if isPlayingToBoth { return "Playing to both" }
        switch headsets.count {
        case 0: return "Connect both headphones to start"
        case 1: return "Now connect the other headphones"
        default: return "Off"
        }
    }

    init() {
        settings.gain = voiceGain
        settings.thresholdDB = -sensitivity
        settings.holdSeconds = holdSeconds
        Devices.destroyDuo()
        keys.isActive = { [weak self] in MainActor.assumeIsolated { self.map { $0.isPlayingToBoth && $0.otherOutput == nil } ?? false } }
        keys.onPress = { [weak self] key in MainActor.assumeIsolated { self?.press(key) } }
        Devices.onDeviceListChange { [weak self] in MainActor.assumeIsolated { self?.scheduleSync() } }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        sync()
    }

    // MARK: Playing to both

    /// Bluetooth devices appear and settle in steps, so wait before joining them.
    private func scheduleSync() {
        pendingSync?.cancel()
        pendingSync = Task { [weak self] in
            try? await Task.sleep(for: Self.settleTime)
            guard !Task.isCancelled else { return }
            self?.sync()
        }
    }

    private func sync() {
        headsets = Devices.all().filter { $0.isHeadset && !excluded.contains($0.address.lowercased()) }.sorted { $0.uid < $1.uid }
        let addresses = Set(headsets.map(\.address))
        headsetsWithMic = Set(Devices.all().filter(\.hasInput).map(\.address)).intersection(addresses)
        readVolumes()
        let wanted = wantsBoth && headsets.count >= 2 ? headsets.map(\.uid) : []
        guard wanted != joined else { return }
        leave()
        if !wanted.isEmpty { join() }
        restartTalk()
    }

    private func join() {
        do {
            let current = Devices.defaultOutput
            previousOutputUID = Devices.all().first { $0.id == current }?.uid
            let id = try Devices.createDuo(headsets)
            duo = id
            try Devices.setDefaultOutput(id)
            joined = headsets.map(\.uid)
            isPlayingToBoth = true
            message = nil
        } catch {
            leave()
            message = error.localizedDescription
        }
    }

    private func leave() {
        stopTalk()
        if let duo {
            let wasDefault = Devices.defaultOutput == duo
            Devices.destroyDuo()
            if wasDefault, let old = Devices.all().first(where: { $0.uid == previousOutputUID }) { try? Devices.setDefaultOutput(old.id) }
        }
        duo = nil
        joined = []
        isPlayingToBoth = false
        otherOutput = nil
    }

    func quit() { leave() }

    func takeOutput() {
        guard let duo else { return }
        do { try Devices.setDefaultOutput(duo); otherOutput = nil } catch { message = error.localizedDescription }
    }

    /// macOS moves the sound to one headset when it connects or is put on, so take it back.
    /// Any other output was picked on purpose and is left alone.
    private func checkOutput() {
        guard let duo else { return }
        let current = Devices.defaultOutput
        if headsets.contains(where: { $0.id == current }) { return takeOutput() }
        let other = current == duo ? nil : Devices.all().first { $0.id == current }?.name
        if other != otherOutput { otherOutput = other }
    }

    func setIncluded(_ headset: PairedHeadset, _ isIncluded: Bool) {
        excluded = isIncluded ? excluded.subtracting([headset.id]) : excluded.union([headset.id])
    }

    func resetVoice() {
        micChoice = Self.macMic
        voiceGain = Self.defaultGain
        sensitivity = Self.defaultSensitivity
        holdSeconds = SpeechGate.defaultHoldSeconds
    }

    func connect(_ headset: PairedHeadset) {
        connecting.insert(headset.id)
        message = nil
        Task {
            let isConnected = await PairedHeadsets.connect(headset)
            connecting.remove(headset.id)
            if !isConnected { message = "Couldn't reach \(headset.name). Turn it on, and check it isn't in use by your phone." }
        }
    }

    // MARK: Volume

    private func readVolumes() {
        let current = headsets.reduce(into: [String: Float]()) { $0[$1.uid] = Devices.volume($1.id) }
        guard current != volumes else { return }
        volumes = current
        balance = LinkedVolume.balance(of: current, previous: balance)
    }

    func setMaster(_ value: Float) {
        apply(LinkedVolume.volumes(master: value, balance: balance))
    }

    func setVolume(_ headset: AudioDevice, _ value: Float) {
        apply(volumes.merging([headset.uid: value]) { $1 })
        balance = LinkedVolume.balance(of: volumes, previous: balance)
    }

    private func apply(_ new: [String: Float]) {
        for headset in headsets { if let level = new[headset.uid] { Devices.setVolume(headset.id, level) } }
        volumes = new
    }

    private func press(_ key: VolumeKeys.Key) {
        switch key {
        case .up: setMaster((volumeBeforeMute ?? master) + Self.keyStep); volumeBeforeMute = nil
        case .down: setMaster(master - Self.keyStep)
        case .mute: toggleMute()
        }
    }

    var isMuted: Bool { master == 0 }

    func toggleMute() {
        if isMuted { setMaster(volumeBeforeMute ?? Self.keyStep); volumeBeforeMute = nil } else { volumeBeforeMute = master; setMaster(0) }
    }

    func enableVolumeKeys() { VolumeKeys.askForPermission() }

    // MARK: Talking

    private func askForMic() {
        Task {
            if await AVCaptureDevice.requestAccess(for: .audio) { restartTalk() } else {
                wantsTalk = false
                message = "Allow the microphone in System Settings › Privacy & Security › Microphone."
            }
        }
    }

    private func stopTalk() {
        paths.forEach { $0.stop() }
        paths = []
        isTalking = false
        settings.voiceLevel = 0
    }

    private func restartTalk() {
        stopTalk()
        guard wantsTalk, let duo, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return }
        do {
            try startPaths(duo)
            isTalking = true
            message = nil
        } catch {
            stopTalk()
            message = error.localizedDescription
        }
    }

    private func startPaths(_ duo: AudioObjectID) throws {
        let inputs = Devices.all().filter(\.hasInput)
        func mic(of headset: AudioDevice) throws -> AudioObjectID {
            guard let mic = inputs.first(where: { $0.address == headset.address }) else {
                throw AudioError(action: "Finding the mic on \(headset.name)", status: -1)
            }
            return mic.id
        }
        func add(_ mic: AudioObjectID, to output: AudioObjectID, raises: SpeechFlag? = nil, yieldsTo: SpeechFlag? = nil) throws {
            paths.append(try TalkPath(mic: mic, output: output, settings: settings, raises: raises, yieldsTo: yieldsTo))
        }
        if activeMic == Self.bothMics {
            for speaker in headsets {
                for listener in headsets where listener != speaker { try add(mic(of: speaker), to: listener.id) }
            }
            return
        }
        guard let macMic = inputs.first(where: \.isMacMic) else { throw AudioError(action: "Finding the MacBook mic", status: -1) }
        guard let speaker = headsets.first(where: { $0.address == activeMic }) else { return try add(macMic.id, to: duo) }
        // The headset's mic goes to the other person and the MacBook mic covers the reply. The MacBook
        // also hears the first voice, so it stays quiet while that person talks.
        let speaking = SpeechFlag()
        for listener in headsets where listener != speaker { try add(mic(of: speaker), to: listener.id, raises: speaking) }
        try add(macMic.id, to: speaker.id, yieldsTo: speaking)
    }

    private func tick() {
        checkOutput()
        readVolumes()
        let known = headsets.count < 2 ? PairedHeadsets.disconnected().filter { !excluded.contains($0.id) } : []
        if known != paired { paired = known }
        let trusted = keys.start()
        if trusted != hasVolumeKeys { hasVolumeKeys = trusted }
        for path in paths { Self.log.info("\(path.summary, privacy: .public)") }
        if paths.contains(where: \.ratesChanged) {
            Self.log.info("rates changed, rebuilding voice paths")
            restartTalk()
        }
    }
}
