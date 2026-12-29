import AVFoundation
import CoreAudio
import Observation
import Synchronization
import os

/// Choices kept between launches. The mic is left out on purpose: it is only ever on when asked.
private enum Saved {
    static let store = UserDefaults.standard
    static func float(_ key: String, default value: Float) -> Float { store.object(forKey: key) as? Float ?? value }
}

@MainActor @Observable
final class DuoModel {
    /// Every pair of headphones the Mac is connected to, including those turned off in the app.
    private(set) var connected: [AudioDevice] = []
    /// The ones in use.
    private(set) var headsets: [AudioDevice] = []
    /// Battery percentages, by lowercase address.
    private(set) var batteries: [String: Int] = [:]
    /// Sample rates of the headsets in use, by UID.
    private(set) var rates: [String: Double] = [:]
    /// The version waiting on GitHub, if this one is older.
    private(set) var newVersion: String?
    /// When the sleep timer mutes the sound.
    private(set) var mutesAt: Date?
    private(set) var volumes: [String: Float] = [:]
    private(set) var isPlayingToBoth = false
    private(set) var isTalking = false
    /// Set when the sound was sent somewhere other than the headphones, such as the speakers.
    private(set) var otherOutput: String?
    private(set) var hasVolumeKeys = false
    private(set) var message: String?
    private(set) var paired: [PairedHeadset] = []
    private(set) var connecting: Set<String> = []
    /// Addresses of connected headsets that are playing for another device.
    private(set) var usedElsewhere: Set<String> = []
    var wantsBoth = Saved.store.object(forKey: "wantsBoth") as? Bool ?? true {
        didSet {
            Saved.store.set(wantsBoth, forKey: "wantsBoth")
            if !wantsBoth { stopReconnecting() }
            sync()
        }
    }
    /// How long to keep trying after a headset drops out; 0 turns it off.
    var reconnectSeconds = Saved.store.object(forKey: "reconnectSeconds") as? Int ?? 10 {
        didSet { Saved.store.set(reconnectSeconds, forKey: "reconnectSeconds"); if reconnectSeconds == 0 { stopReconnecting() } }
    }
    var keepsAwake = Saved.store.bool(forKey: "keepsAwake") {
        didSet { Saved.store.set(keepsAwake, forKey: "keepsAwake"); updateAwake() }
    }
    var checksForUpdates = Saved.store.object(forKey: "checksForUpdates") as? Bool ?? true {
        didSet { Saved.store.set(checksForUpdates, forKey: "checksForUpdates"); newVersion = nil; nextUpdateCheck = .distantPast }
    }
    /// Address of the headset that sets the timing for the others.
    private var clockAddress = Saved.store.string(forKey: "clock") {
        didSet { Saved.store.set(clockAddress, forKey: "clock"); sync() }
    }
    var wantsTalk = false { didSet { failedMics = []; wantsTalk ? askForMic() : restartTalk() } }
    nonisolated static let macMic = "mac"
    static let bothMics = "both"
    /// `macMic`, `bothMics`, or the Bluetooth address of the headset whose mic is used.
    var micChoice = Saved.store.string(forKey: "mic") ?? DuoModel.bothMics {
        didSet { Saved.store.set(micChoice, forKey: "mic"); repairs = 0; failedMics = []; message = nil; restartTalk() }
    }
    /// Each mic's slider, 0...1, by `macMic` or headset address. Missing means the default.
    private var micShares = Saved.store.dictionary(forKey: "micShares") as? [String: Float] ?? [:] {
        didSet { Saved.store.set(micShares, forKey: "micShares"); updateMicGains() }
    }
    private(set) var mutedMics: Set<String> = [] { didSet { updateMicGains() } }
    /// Both extra volumes start off each time, so nobody gets a loud surprise.
    var hasExtraVoices = false { didSet { updateMicGains() } }
    var wantsExtraVolume = false { didSet { movieLevels.boost = wantsExtraVolume ? Self.boost : 1; hasMovieSoundFailed = false; updateMovieSound() } }
    /// How much of the movie is left while someone speaks; 1 leaves it alone.
    var movieDuck = Saved.float("movieDuck", default: DuoModel.duckChoices[1].level) {
        didSet { Saved.store.set(movieDuck, forKey: "movieDuck"); movieLevels.duck = movieDuck; hasMovieSoundFailed = false; updateMovieSound() }
    }
    static let duckChoices: [(name: String, level: Float)] = [("A little quieter", 0.6), ("Quieter", 0.35), ("Almost silent", 0.12), ("Same volume", 1)]
    private static let boost: Float = 2
    private(set) var isMovieSoundWorking = false
    var softensLoudVoices = Saved.store.object(forKey: "softensLoudVoices") as? Bool ?? true {
        didSet {
            Saved.store.set(softensLoudVoices, forKey: "softensLoudVoices")
            settings.softensLoudVoices.store(softensLoudVoices, ordering: .relaxed)
        }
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

    static let reconnectChoices = [0, 5, 10, 30]
    static let timerMinutes = [30, 60, 90, 120]
    static let sensitivityRange: ClosedRange<Float> = 20...65
    static let holdRange: ClosedRange<Float> = 0.3...2
    private static let defaultMicShare: Float = 0.4
    private static let defaultSensitivity: Float = 52

    private static let log = Logger(subsystem: "uz.rasulov.movieduo", category: "voice")

    let settings = TalkSettings()
    /// Connected headsets that have a mic, by address.
    private(set) var headsetsWithMic: Set<String> = []

    var canUseBothMics: Bool {
        headsets.count > 1 && headsets.allSatisfy { headsetsWithMic.contains($0.address) }
            && MicLimits.canOpenAll(phoneLink: headsets.filter { $0.isBluetooth && !assistantHeadsets.contains($0.address) }.count, assistant: assistantHeadsets.count)
    }

    /// True when the movie keeps its full quality while this headset's own mic is on.
    func keepsQuality(_ headset: AudioDevice) -> Bool {
        !headset.isBluetooth || highStereoHeadsets.contains(headset.address) || assistantHeadsets.contains(headset.address)
    }

    private var hasChosenMic: Bool { Saved.store.string(forKey: "mic") != nil }

    /// The saved choice. When two headsets can't both use their mics, one read over its assistant channel
    /// is paired with the MacBook mic, which keeps the movie's quality on every headset.
    var activeMic: String {
        if micChoice == Self.bothMics {
            switch MicLimits.start(canOpenAll: canUseBothMics, isChosen: hasChosenMic, keepsQuality: headsets.allSatisfy(keepsQuality), assistant: assistantHeadsets.count) {
            case .all: return Self.bothMics
            case .assistant: return headsets.first { assistantHeadsets.contains($0.address) }?.address ?? Self.macMic
            case .mac: return Self.macMic
            }
        }
        return headsetsWithMic.contains(micChoice) ? micChoice : Self.macMic
    }
    private let keys = VolumeKeys()
    private var balance: [String: Float] = [:]
    private var volumeBeforeMute: Float?
    private var duo: AudioObjectID?
    private var joined: [String] = []
    private var previousOutputUID: String?
    private var paths: [TalkPath] = []
    private var micGains: [String: MicGain] = [:]
    private let speaking = SpeechFlag()
    private let movieLevels = MovieLevels()
    private var movieSound: MovieSound?
    /// Stops the once-a-second retries until something changes.
    private var hasMovieSoundFailed = false
    /// The devices behind the joined output. A headset can come back under a new number when its mic opens.
    private var joinedIDs: Set<AudioObjectID> = []
    private var micOpenedAt = Date.distantPast
    private var repairs = 0
    private static let micSettleTime: TimeInterval = 15
    private static let maxRepairs = 2
    /// Addresses of the headsets that can play in full quality with their own mic on.
    private(set) var highStereoHeadsets: Set<String> = []
    /// Addresses of the headsets whose mic can be read over their voice-assistant channel.
    private(set) var assistantHeadsets: Set<String> = []
    /// Headsets whose mic didn't work, by address. The chosen mic stays chosen; they are left out until the next try.
    private var failedMics: Set<String> = []
    private static let retryTime = Duration.seconds(8)
    /// The mics open that way now, by address.
    private var assistants: [String: AssistantMic] = [:]
    /// The headset that is in high stereo now.
    private var highStereo: AudioDevice?
    /// True while a headset changes mode. The joined output is gone for that moment.
    private var isSwitching = false
    private static let qualityCheckDelay: TimeInterval = 3
    private static let silentMicDelay: TimeInterval = 10
    /// True while a headset that another device was using is the only output, which makes macOS take it back.
    private var isClaiming = false
    private var claims = 0
    private var claimedAt = Date.distantPast
    private static let claimTime = Duration.seconds(1.5)
    private static let maxClaims = 2
    private static let connectTries = 2, outputChecks = 20
    private static let claimResetTime: TimeInterval = 60
    private var pendingSync: Task<Void, Never>?
    private var reconnects: [String: Task<Void, Never>] = [:]
    /// Name of the headset that dropped out and is being called back.
    private(set) var reconnecting: String?
    private let awake = KeepAwake()
    private var nextBatteryCheck = Date.distantPast
    private var nextUpdateCheck = Date.distantPast
    private static let batteryInterval: TimeInterval = 30
    private static let updateInterval: TimeInterval = 24 * 60 * 60
    private static let settleTime = Duration.seconds(2)
    private static let keyStep: Float = 1.0 / 16

    var master: Float { volumes.values.max() ?? 0 }

    var status: String {
        if let otherOutput { return "Sound is going to \(otherOutput)" }
        if let reconnecting { return "Reconnecting \(reconnecting)…" }
        if isPlayingToBoth { return headsets.count > 2 ? "Playing to all \(headsets.count)" : "Playing to both" }
        if wantsBoth, headsets.count < 2, connected.count > 1 { return "Turn on one more below" }
        switch headsets.count {
        case 0: return "Connect two headphones"
        case 1: return "Connect one more"
        default: return "Off"
        }
    }

    init() {
        settings.softensLoudVoices.store(softensLoudVoices, ordering: .relaxed)
        settings.thresholdDB = -sensitivity
        settings.holdSeconds = holdSeconds
        movieLevels.duck = movieDuck
        #if DEMO
        showDemo()
        #else
        Devices.destroyDuo()
        keys.isActive = { [weak self] in MainActor.assumeIsolated { self.map { $0.isPlayingToBoth && $0.otherOutput == nil } ?? false } }
        keys.onPress = { [weak self] key in MainActor.assumeIsolated { self?.press(key) } }
        Devices.onDeviceListChange { [weak self] in MainActor.assumeIsolated { self?.scheduleSync() } }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        sync()
        #endif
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
        #if !DEMO
        syncDevices()
        #endif
    }

    private func syncDevices() {
        guard !isSwitching else { return scheduleSync() }
        let all = Devices.all(), micBefore = activeMic
        let dropped = headsets.filter { old in old.isBluetooth && joined.contains(old.uid) && !all.contains { $0.uid == old.uid } }
        connected = all.filter(\.isHeadset).sorted { $0.uid < $1.uid }
        let before = headsets
        headsets = connected.filter(isIncluded)
        // Chosen only when the set changes: rates also move when a mic opens, and that must not restart the sound.
        if Set(before.map(\.address)) != Set(headsets.map(\.address)) { failedMics = [] }
        if before != headsets { automaticClock = MainClock.automatic(headsets) { Devices.sampleRate($0.id) }?.address }
        dropped.filter(isIncluded).forEach(reconnect)
        if isTalking, let failed = dropped.first(where: { $0.address == micBefore }), isMicFresh { note(failed, "stopped playing when its mic turned on") }
        nextBatteryCheck = .distantPast
        let addresses = Set(headsets.map(\.address))
        highStereoHeadsets = Set(headsets.filter { $0.isBluetooth && HighStereo.isSupported($0.id) }.map(\.address))
        assistantHeadsets = Set(headsets.filter { $0.isBluetooth && AssistantMic.isSupported(address: $0.address) }.map(\.address)).subtracting(highStereoHeadsets)
        headsetsWithMic = Set(all.filter(\.hasInput).map(\.address)).union(assistantHeadsets).intersection(addresses)
        readVolumes()
        let wanted = wantsBoth && headsets.count >= 2 ? inClockOrder.map(\.uid) : []
        if wanted == joined {
            if !joined.isEmpty, Set(headsets.map(\.id)) != joinedIDs { repairJoin() }
            return
        }
        leave()
        if !wanted.isEmpty { join() }
        restartTalk()
        updateMovieSound()
    }

    private var isMicFresh: Bool { Date.now.timeIntervalSince(micOpenedAt) < Self.micSettleTime }

    /// Points the joined output at a headset that came back as a new device, without closing its mic:
    /// closing it would make the headset change once more.
    private func repairJoin() {
        Self.log.info("a headset came back as a new device, joining again")
        if isMicFresh { repairs += 1 }
        if repairs > Self.maxRepairs, let headset = headsets.first(where: { $0.address == activeMic }) { note(headset, "keeps reconnecting while its mic is on") }
        if let old = highStereo {
            // A headset that reconnected has usually fallen back to its normal mode, so set it up again.
            highStereo = headsets.first { $0.address == old.address && HighStereo.profile($0.id) == HighStereo.voice }
        }
        stopMovieSound()
        // Paths into the old output end with it; paths between headsets keep running.
        paths.filter { $0.route.output == duo }.forEach { $0.stop() }
        paths.removeAll { $0.route.output == duo }
        Devices.destroyDuo()
        do {
            let id = try Devices.createDuo(inClockOrder)
            duo = id
            joinedIDs = Set(headsets.map(\.id))
            if otherOutput == nil { try Devices.setDefaultOutput(id) }
        } catch {
            leave()
            return message = error.localizedDescription
        }
        restartTalk()
        updateMovieSound()
    }

    private func note(_ headset: AudioDevice, _ problem: String) {
        Self.log.info("headset mic: \(problem, privacy: .public)")
        message = "\(shortName(headset.name)) \(problem)."
    }

    /// Leaves one mic out and says why. The choice stays as it is: Movie Duo never switches mics by itself.
    private func micFailed(on headset: AudioDevice, because reason: String, retries: Bool) {
        note(headset, retries ? "\(reason). Trying again" : "\(reason). Choose the microphone again to retry")
        failedMics = failedMics.union([headset.address])
        restartTalk()
        guard retries else { return }
        Task {
            try? await Task.sleep(for: Self.retryTime)
            guard failedMics.contains(headset.address) else { return }
            failedMics = failedMics.subtracting([headset.address])
            restartTalk()
        }
    }

    // MARK: Full quality with a headset's mic on

    /// The headset that should be in high stereo now, if any.
    private var wantedHighStereo: AudioDevice? {
        guard wantsTalk, duo != nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return nil }
        return headsets.first { highStereoHeadsets.contains($0.address) && !failedMics.contains($0.address) && (activeMic == $0.address || activeMic == Self.bothMics) }
    }

    /// The headset has to be idle while it changes, so the movie plays on the other one meanwhile.
    private func switchHighStereo(to wanted: AudioDevice?) {
        guard !isSwitching, let headset = highStereo ?? wanted else { return }
        isSwitching = true
        stopTalk()
        stopMovieSound()
        if otherOutput == nil, let other = headsets.first(where: { $0.address != headset.address }) { try? Devices.setDefaultOutput(other.id) }
        Devices.destroyDuo()
        duo = nil
        let isLeaving = highStereo != nil, volume = Devices.volume(headset.id), mic = micDevice(of: headset)
        highStereo = nil
        Task {
            let problem = await Task.detached { () -> (any Error)? in
                if isLeaving { HighStereo.leave(headset.id, mic: mic) } else {
                    do { try HighStereo.enter(headset.id) } catch { return error }
                }
                // Each mode has its own volume, and nothing plays yet, so nobody hears the jump.
                if let volume { Devices.setVolume(headset.id, volume) }
                return nil
            }.value
            Self.log.info("high stereo \(isLeaving ? "off" : "on"): \(problem.map { "\($0)" } ?? "ok", privacy: .public), \(Devices.sampleRate(headset.id), privacy: .public) Hz")
            if !isLeaving, problem == nil { highStereo = headset }
            if let problem { micFailed(on: headset, because: Self.explain(problem), retries: false) }
            micOpenedAt = .distantPast
            joinedIDs = [] // makes the sync below join them again
            isSwitching = false
            sync()
        }
    }

    private static func explain(_ problem: any Error) -> String {
        switch problem as? HighStereo.Problem {
        case .blockedByBluetoothInput: "can’t use its mic in full quality while a Bluetooth mouse, keyboard or controller is connected"
        case .usedByOtherDevice: "is being used by another device"
        default: "couldn’t keep full quality with its mic on"
        }
    }

    private func micDevice(of headset: AudioDevice) -> AudioObjectID? { Devices.all().first { $0.hasInput && $0.address == headset.address }?.id }

    /// Never trades the movie's quality for a mic when the headset can do both, and never keeps a dead mic.
    private func checkHeadsetMic() {
        let openFor = Date.now.timeIntervalSince(micOpenedAt)
        if let highStereo, isTalking, openFor > Self.qualityCheckDelay {
            let rate = Devices.sampleRate(highStereo.id)
            if !HighStereo.isGood(profile: HighStereo.profile(highStereo.id), rate: rate) {
                Self.log.info("high stereo lost, now \(rate, privacy: .public) Hz")
                return micFailed(on: highStereo, because: Self.explain(HighStereo.Problem.refused), retries: false)
            }
        }
        guard openFor > Self.silentMicDelay, openFor < Self.silentMicDelay * 2,
              let silent = paths.first(where: { $0.route.key != Self.macMic && !$0.route.usesAssistant && !$0.hasHeardMic }),
              let headset = headsets.first(where: { $0.address == silent.route.key }) else { return }
        micFailed(on: headset, because: "sent no sound from its mic", retries: false)
    }

    private func join() {
        do {
            let current = Devices.defaultOutput
            previousOutputUID = Devices.all().first { $0.id == current }?.uid
            let id = try Devices.createDuo(inClockOrder)
            duo = id
            try Devices.setDefaultOutput(id)
            joined = inClockOrder.map(\.uid)
            joinedIDs = Set(headsets.map(\.id))
            isPlayingToBoth = true
            message = nil
        } catch {
            leave()
            message = error.localizedDescription
        }
    }

    private func leave() {
        stopTalk()
        stopMovieSound()
        if let duo {
            let wasDefault = Devices.defaultOutput == duo
            Devices.destroyDuo()
            if wasDefault, let old = Devices.all().first(where: { $0.uid == previousOutputUID }) { try? Devices.setDefaultOutput(old.id) }
        }
        if let highStereo { HighStereo.leave(highStereo.id, mic: micDevice(of: highStereo)) }
        highStereo = nil
        duo = nil
        joined = []
        joinedIDs = []
        isPlayingToBoth = false
        otherOutput = nil
    }

    func quit() { stopReconnecting(); leave(); AssistantMic.finishClosing() }

    private var automaticClock: String?
    private var inClockOrder: [AudioDevice] {
        let isChosenHere = headsets.contains { $0.address == clockAddress }
        return MainClock.order(headsets, main: isChosenHere ? clockAddress : automaticClock, id: \.address)
    }

    func isClock(_ headset: AudioDevice) -> Bool { inClockOrder.first == headset }

    func useAsClock(_ headset: AudioDevice) { clockAddress = headset.address }

    /// Joined headsets that run at different sample rates can sound off pitch.
    var hasMixedRates: Bool { isPlayingToBoth && Set(rates.values).count > 1 }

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

    /// AirPods can stay with an iPhone while they are connected to the Mac, and then play nothing from it.
    /// Playing to the joined output doesn't take them back, but choosing them as the output does.
    private func claimHeadsets() {
        guard duo != nil, !isClaiming, otherOutput == nil else { return }
        guard let lost = headsets.first(where: { HighStereo.profile($0.id) == HighStereo.otherDevice }) else {
            if Date.now.timeIntervalSince(claimedAt) > Self.claimResetTime { claims = 0 }
            return
        }
        guard claims < Self.maxClaims else {
            let note = "\(shortName(lost.name)) is being used by another device. Click Move to Mac, or stop the sound there."
            if message != note { message = note }
            return
        }
        claims += 1
        claimedAt = .now
        isClaiming = true
        Self.log.info("taking a headset back from another device, try \(self.claims, privacy: .public)")
        do { try Devices.setDefaultOutput(lost.id) } catch { message = error.localizedDescription }
        Task {
            try? await Task.sleep(for: Self.claimTime)
            isClaiming = false
            takeOutput()
            restartTalk()
        }
    }

    func isIncluded(_ headset: AudioDevice) -> Bool { !excluded.contains(headset.address.lowercased()) }

    /// `id` is a lowercase address.
    func setIncluded(_ id: String, _ isIncluded: Bool) {
        excluded = isIncluded ? excluded.subtracting([id]) : excluded.union([id])
        // Turning one of two off should leave the sound on the other, not on whatever played before.
        guard wantsBoth, !isIncluded, headsets.count == 1, connected.count > 1 else { return }
        do { try Devices.setDefaultOutput(headsets[0].id) } catch { message = error.localizedDescription }
    }

    func resetVoice() {
        micChoice = Self.bothMics
        Saved.store.removeObject(forKey: "mic")
        micShares = [:]
        mutedMics = []
        softensLoudVoices = true
        sensitivity = Self.defaultSensitivity
        holdSeconds = SpeechGate.defaultHoldSeconds
    }

    func bringHere(_ headset: AudioDevice) {
        claims = 0
        connect(PairedHeadset(id: headset.address.lowercased(), name: headset.name))
    }

    func connect(_ headset: PairedHeadset) {
        guard !connecting.contains(headset.id) else { return }
        connecting.insert(headset.id)
        message = nil
        Task {
            var isConnected = false
            for _ in 0..<Self.connectTries where !isConnected {
                guard await PairedHeadsets.connect(headset, takesOver: true) else { break }
                isConnected = await playsHere(headset.id)
            }
            connecting.remove(headset.id)
            if !isConnected { message = "Couldn't reach \(headset.name). Turn it on, and check it isn't in use by your phone." }
        }
    }

    /// A Bluetooth link alone isn't enough: AirPods can be linked and still belong to an iPhone.
    private func playsHere(_ id: String) async -> Bool {
        for _ in 0..<Self.outputChecks {
            try? await Task.sleep(for: .milliseconds(500))
            if let output = Devices.all().first(where: { $0.hasOutput && $0.address.lowercased() == id }), HighStereo.profile(output.id) != HighStereo.otherDevice { return true }
        }
        return false
    }

    /// Keeps trying until the headset is back or the time is up.
    private func reconnect(_ lost: AudioDevice) {
        guard wantsBoth, reconnectSeconds > 0 else { return }
        let headset = PairedHeadset(id: lost.address.lowercased(), name: lost.name)
        let deadline = Date.now.addingTimeInterval(TimeInterval(reconnectSeconds))
        reconnects[headset.id]?.cancel()
        connecting.insert(headset.id)
        reconnecting = shortName(lost.name)
        reconnects[headset.id] = Task {
            while !Task.isCancelled, Date.now < deadline {
                if await PairedHeadsets.connect(headset) { break }
                try? await Task.sleep(for: .seconds(1))
            }
            // A cancelled try may have been replaced by a newer one, which owns the entry now.
            guard !Task.isCancelled else { return }
            connecting.remove(headset.id)
            reconnects[headset.id] = nil
            if reconnects.isEmpty { reconnecting = nil }
        }
    }

    private func stopReconnecting() {
        reconnects.values.forEach { $0.cancel() }
        connecting.subtract(reconnects.keys)
        reconnects = [:]
        reconnecting = nil
    }

    // MARK: Extras

    func setTimer(minutes: Int?) { mutesAt = minutes.map { Date.now.addingTimeInterval(TimeInterval($0 * 60)) } }

    private func updateAwake() { awake.set(keepsAwake && isPlayingToBoth && otherOutput == nil && !isMuted) }

    private func runTimer() {
        guard let mutesAt, Date.now >= mutesAt else { return }
        self.mutesAt = nil
        if !isMuted { toggleMute() }
    }

    private func refreshDetails() {
        let current = headsets.reduce(into: [String: Double]()) { $0[$1.uid] = Devices.sampleRate($1.id) }
        if current != rates { rates = current }
        if !connected.isEmpty, Date.now >= nextBatteryCheck {
            nextBatteryCheck = Date.now.addingTimeInterval(Self.batteryInterval)
            Task { let levels = await Battery.read(); if levels != batteries { batteries = levels } }
        }
        if checksForUpdates, Date.now >= nextUpdateCheck {
            nextUpdateCheck = Date.now.addingTimeInterval(Self.updateInterval)
            Task {
                do { newVersion = try await Updates.newer() } catch { Self.log.info("update check failed: \(error.localizedDescription, privacy: .public)") }
            }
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

    // MARK: Movie volume

    /// Taking the movie's sound adds a small delay, so it only happens while something needs it.
    var needsMovieSound: Bool { isPlayingToBoth && otherOutput == nil && (wantsExtraVolume || (isTalking && movieDuck < 1)) }

    private func stopMovieSound() {
        movieSound?.stop()
        movieSound = nil
        isMovieSoundWorking = false
    }

    private func updateMovieSound() {
        #if !DEMO
        if movieSound != nil, !needsMovieSound || movieSound?.ratesChanged == true { stopMovieSound() }
        guard needsMovieSound, !hasMovieSoundFailed, let duo, let clock = inClockOrder.first else { return }
        do {
            let sound = try movieSound ?? MovieSound(output: duo, clock: clock, levels: movieLevels)
            movieSound = sound
            try sound.update()
            if sound.isWorking != isMovieSoundWorking { isMovieSoundWorking = sound.isWorking }
        } catch {
            stopMovieSound()
            hasMovieSoundFailed = true
            message = error.localizedDescription
        }
        #endif
    }

    // MARK: Talking

    /// The mics in use, as keys for the functions below.
    var activeMics: [String] {
        switch activeMic {
        case Self.macMic: [Self.macMic]
        case Self.bothMics: headsets.map(\.address)
        default: [activeMic, Self.macMic]
        }
    }

    func micShare(_ mic: String) -> Float { micShares[mic] ?? Self.defaultMicShare }

    func setMicShare(_ mic: String, _ share: Float) { micShares = micShares.merging([mic: share]) { $1 } }

    func toggleMic(_ mic: String) { mutedMics = mutedMics.symmetricDifference([mic]) }

    private func updateMicGains() {
        for (mic, gain) in micGains {
            gain.value = mutedMics.contains(mic) ? 0 : MicVolume.gain(share: micShare(mic)) * (hasExtraVoices ? Self.boost : 1)
        }
    }

    private func micGain(_ mic: String) -> MicGain {
        let gain = micGains[mic] ?? MicGain()
        micGains[mic] = gain
        updateMicGains()
        return gain
    }

    private func askForMic() {
        #if DEMO
        isTalking = true
        #else
        Task {
            if await AVCaptureDevice.requestAccess(for: .audio) { restartTalk() } else {
                wantsTalk = false
                message = "Allow the microphone in System Settings › Privacy & Security › Microphone."
            }
        }
        #endif
    }

    private func stopTalk() {
        paths.forEach { $0.stop() }
        paths = []
        closeUnusedAssistants()
        isTalking = false
        settings.voiceLevel = 0
    }

    private func closeUnusedAssistants() {
        let used = Set(paths.filter(\.route.usesAssistant).map(\.route.key))
        for (address, mic) in assistants where !used.contains(address) { mic.stop() }
        assistants = assistants.filter { used.contains($0.key) }
    }

    /// One connection per headset, shared by every path that plays its voice.
    private func assistant(for headset: String) throws -> AssistantMic {
        if let open = assistants[headset] { return open }
        guard let mic = AssistantMic(address: headset) else { throw AudioError(action: "Finding the headset’s mic", status: -1) }
        mic.onState = { [weak self] state in
            Self.log.info("assistant mic: \(String(describing: state), privacy: .public)")
            // Leaves the mic's own callback first, because giving up closes it.
            if state == .listening { Task { @MainActor in if self?.message?.hasSuffix("Trying again.") == true { self?.message = nil } } }
            guard case .failed(let reason) = state else { return }
            Task { @MainActor in self?.assistantFailed(headset, reason) }
        }
        assistants = assistants.merging([headset: mic]) { $1 }
        mic.start()
        return mic
    }

    private func assistantFailed(_ address: String, _ reason: String) {
        guard assistants[address] != nil, let headset = headsets.first(where: { $0.address == address }) else { return }
        micFailed(on: headset, because: reason, retries: true)
    }

    /// Starts the voice paths that are needed and keeps the ones that already run, because closing
    /// and reopening a Bluetooth mic makes its headset drop the movie for a moment.
    private func restartTalk() {
        guard !isSwitching else { return } // runs again when the headset is ready
        let wanted = wantedHighStereo
        if let wanted, highStereo == nil, HighStereo.profile(wanted.id) == HighStereo.otherDevice {
            claimHeadsets()
            if isClaiming { return } // runs again when the headset is back
        }
        if wanted?.address != highStereo?.address { return switchHighStereo(to: wanted) }
        guard wantsTalk, let duo, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { return stopTalk() }
        do {
            let routes = try routes(to: duo)
            let kept = paths.filter { routes.contains($0.route) && !$0.ratesChanged }
            paths.filter { path in !kept.contains { $0 === path } }.forEach { $0.stop() }
            paths = kept
            closeUnusedAssistants()
            speaking.isUp.store(false, ordering: .relaxed)
            for route in routes where !kept.contains(where: { $0.route == route }) {
                if route.key != Self.macMic { micOpenedAt = .now }
                let assistant = route.usesAssistant ? try assistant(for: route.key) : nil
                paths.append(try TalkPath(route, assistant: assistant, settings: settings, gain: micGain(route.key), flag: speaking, movie: movieLevels))
            }
            isTalking = true
        } catch {
            stopTalk()
            message = error.localizedDescription
        }
        updateMovieSound()
    }

    private func routes(to duo: AudioObjectID) throws -> [TalkRoute] {
        let inputs = Devices.all().filter(\.hasInput)
        func usesAssistant(_ headset: AudioDevice) -> Bool { assistantHeadsets.contains(headset.address) }
        func mic(of headset: AudioDevice) throws -> AudioObjectID {
            if usesAssistant(headset) { return AudioObjectID(kAudioObjectUnknown) }
            guard let mic = inputs.first(where: { $0.address == headset.address }) else {
                throw AudioError(action: "Finding the mic on \(headset.name)", status: -1)
            }
            return mic.id
        }
        if activeMic == Self.bothMics {
            return try headsets.filter { !failedMics.contains($0.address) }.flatMap { speaker in
                try headsets.filter { $0 != speaker }.map { TalkRoute(mic: try mic(of: speaker), key: speaker.address, output: $0.id, usesAssistant: usesAssistant(speaker)) }
            }
        }
        guard let macMic = inputs.first(where: \.isMacMic) else { throw AudioError(action: "Finding the MacBook mic", status: -1) }
        guard let speaker = headsets.first(where: { $0.address == activeMic }) else {
            return [TalkRoute(mic: macMic.id, key: Self.macMic, output: duo)]
        }
        // The headset's mic goes to the other person and the MacBook mic covers the reply. The MacBook
        // also hears the first voice, so it stays quiet while that person talks.
        let own = failedMics.contains(speaker.address) ? nil : try mic(of: speaker)
        return (own == nil ? [] : headsets).filter { $0 != speaker }.map {
            TalkRoute(mic: own ?? 0, key: speaker.address, output: $0.id, raisesFlag: true, usesAssistant: usesAssistant(speaker))
        } + [TalkRoute(mic: macMic.id, key: Self.macMic, output: speaker.id, yieldsToFlag: true,
                       waitSeconds: usesAssistant(speaker) ? OwnVoiceMute.assistantWaitSeconds : OwnVoiceMute.waitSeconds)]
    }

    private func tick() {
        guard !isSwitching else { return }
        claimHeadsets()
        if !isClaiming { checkOutput() }
        readVolumes()
        runTimer()
        updateAwake()
        refreshDetails()
        updateMovieSound()
        let known = PairedHeadsets.missing(from: Set(connected.map { $0.address.lowercased() })).filter { !excluded.contains($0.id) }
        let taken = Set(connected.filter { $0.isBluetooth && HighStereo.profile($0.id) == HighStereo.otherDevice }.map(\.address))
        if taken != usedElsewhere { usedElsewhere = taken }
        if known != paired { paired = known }
        let trusted = keys.start()
        if trusted != hasVolumeKeys { hasVolumeKeys = trusted }
        for path in paths { Self.log.info("\(path.summary, privacy: .public)") }
        if paths.contains(where: \.ratesChanged) {
            Self.log.info("rates changed, rebuilding voice paths")
            restartTalk()
        }
        checkHeadsetMic()
    }
}

#if DEMO
extension DuoModel {
    /// Fills the panel with sample headphones, for checking the design and taking pictures.
    func showDemo() {
        signal(SIGABRT) { _ in _exit(134) } // no crash window while testing
        DemoPicture.start()
        excluded = []
        let sony = AudioDevice(id: 0, uid: "a", name: "WH-1000XM5", transport: kAudioDeviceTransportTypeBluetooth, hasInput: true, hasOutput: true)
        let pods = AudioDevice(id: 0, uid: "b", name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth, hasInput: true, hasOutput: true)
        connected = [sony, pods]; headsets = connected; volumes = ["a": 0.72, "b": 0.58]
        batteries = ["a": 100, "b": 64]; rates = ["a": 48000, "b": 48000]
        isPlayingToBoth = true; paired = []; message = nil
        if CommandLine.arguments.contains("whisper") { headsetsWithMic = ["a", "b"]; highStereoHeadsets = ["b"]; assistantHeadsets = CommandLine.arguments.contains("both") ? [] : ["a"]; wantsTalk = true; micChoice = Self.bothMics; hasExtraVoices = true; isMovieSoundWorking = true; settings.voiceLevel = 0.8 }
        if CommandLine.arguments.contains("three") {
            connected.append(AudioDevice(id: 0, uid: "c", name: "Beats Studio Pro", transport: kAudioDeviceTransportTypeBluetooth, hasInput: true, hasOutput: true))
            headsets = connected; volumes["c"] = 0.65; rates["c"] = 44100; paired = [PairedHeadset(id: "d", name: "AirPods")]
        }
        if CommandLine.arguments.contains("one-off") {
            excluded = ["b"]; connected = [sony, pods]; headsets = [sony]; isPlayingToBoth = false
        }
        if CommandLine.arguments.contains("connect") {
            connected = [sony]; headsets = [sony]; isPlayingToBoth = false; connecting = ["c"]
            paired = [PairedHeadset(id: "b", name: "AirPods Pro", isElsewhere: true), PairedHeadset(id: "c", name: "AirPods")]
        }
    }
}
#endif
