import Foundation

/// Where the audio for AirPlay comes from. `handler` gets s16le stereo at 44.1 kHz and the
/// wall-clock time (Unix, milliseconds) at which the chunk arrived.
protocol AirPlaySource: AnyObject {
    func start(handler: @escaping (Data, Double) -> Void) throws
    func stop()
}

/// Everything the Mac plays. The normal output is silent meanwhile.
final class SystemAudioSource: AirPlaySource {
    private let tap = SystemAudioTap()

    func start(handler: @escaping (Data, Double) -> Void) throws {
        try tap.start(muteLocalOutput: true) { buffer in
            handler(Data(buffer), Date().timeIntervalSince1970 * 1000)
        }
    }

    func stop() { tap.stop() }
}

/// A raw PCM file in a loop, paced in real time. For checks without system audio.
final class FileSource: AirPlaySource {
    private let pcm: Data
    private let gapFrames: Int
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "net.gerdan.Pegel.filesource", qos: .userInteractive)

    init?(path: String, gapSeconds: Double) {
        guard let data = FileManager.default.contents(atPath: path), data.count >= 4 else { return nil }
        pcm = data.prefix(data.count / 4 * 4)
        gapFrames = Int(gapSeconds * 44_100)
    }

    func start(handler: @escaping (Data, Double) -> Void) throws {
        let chunkFrames = 441
        let total = pcm.count / 4 + gapFrames
        var position = 0
        let began = Date()
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .microseconds(200))
        timer.setEventHandler { [pcm] in
            // By the clock, not by the number of ticks: a late tick is merged with the next one.
            let due = Int(Date().timeIntervalSince(began) * 44_100)
            while position + chunkFrames <= due {
                var chunk = Data(count: chunkFrames * 4)
                let offset = (position % total) * 4
                if offset < pcm.count {
                    let end = min(offset + chunkFrames * 4, pcm.count)
                    chunk.replaceSubrange(0..<(end - offset), with: pcm[offset..<end])
                }
                position += chunkFrames
                handler(chunk, Date().timeIntervalSince1970 * 1000)
            }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }
}

/// Sends one audio source to any number of AirPlay receivers, in sync, each with its own volume.
///
/// Every receiver has its own sender process. They stay in sync because all of them are told the
/// same thing: sample `n` of the source is audible at `origin + n / 44100 + delay`.
final class AirPlayEngine {
    struct Status: Equatable {
        enum Phase: Equatable { case connecting, playing, failed }
        var phase: Phase
        var volume: Int
        var message: String?
    }

    /// Called on the main thread with the state of every receiver that is in use or has failed.
    var onChange: (([String: Status]) -> Void)?
    var makeSource: () -> AirPlaySource = { SystemAudioSource() }
    var verbose = false

    /// Time between a sound on the Mac and the same sound from the speakers, in milliseconds.
    var delayMs: Double = 500

    private final class Entry {
        var receiver: AirPlayReceiver
        var sender: AirPlaySender?
        var phase = Status.Phase.connecting
        var volume: Int
        var message: String?
        var wantsAudio = false
        var firstFrame: Int64?
        var retries = 0
        var hasPlayed = false
        /// Frames this receiver still has to leave out to be back on the common timeline.
        var skipFrames: Int64 = 0
        var reanchors: [Date] = []
        let credentials: String?
        init(receiver: AirPlayReceiver, volume: Int, credentials: String?) {
            self.receiver = receiver
            self.volume = volume
            self.credentials = credentials
        }
    }

    private let queue = DispatchQueue(label: "net.gerdan.Pegel.airplay", qos: .userInteractive)
    private var entries: [String: Entry] = [:]
    private var source: AirPlaySource?
    private var sourceGeneration = 0
    private let binary: URL?
    private var logHandle: FileHandle?

    // Timeline: frame `n` of the source belongs to wall-clock time `originMs + n / 44.1`.
    private var originMs: Double?
    private var frames: Int64 = 0
    /// Senders start on a 10 ms grid, so their start times are whole milliseconds.
    private let gridFrames: Int64 = 441
    // Drift between the source's sample clock and the wall clock.
    private var earliestLateMs = Double.greatestFiniteMagnitude
    private var driftWindowStart = 0.0
    private var pendingCorrectionMs = 0.0
    private var dropFrames = 0
    private var lastChunkMs = 0.0
    /// Keeps the timeline moving while the source is quiet: a capture of the system audio
    /// delivers nothing at all while no program plays.
    private var filler: DispatchSourceTimer?
    private var lastFillerMs = 0.0
    private var fillerSkips = 0
    private let waitingLock = NSLock()
    private var waitingChunks = 0
    private var activity: NSObjectProtocol?

    init() {
        binary = AirPlayEngine.locateBinary()
        let directory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Pegel", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("airplay.log")
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > 2_000_000 || size == 0 { FileManager.default.createFile(atPath: url.path, contents: nil) }
        logHandle = FileHandle(forWritingAtPath: url.path)
        logHandle?.seekToEndOfFile()
    }

    /// Called on the main thread when a receiver turns down the keys of an earlier pairing.
    var onCredentialsRejected: ((String) -> Void)?
    var isAvailable: Bool { binary != nil }
    var senderBinary: URL? { binary }

    static func locateBinary() -> URL? {
        var candidates: [URL] = []
        if let path = ProcessInfo.processInfo.environment["PEGEL_CLIAIRPLAY"] { candidates.append(URL(fileURLWithPath: path)) }
        if let url = Bundle.main.url(forAuxiliaryExecutable: "cliairplay") { candidates.append(url) }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        candidates.append(executable.deletingLastPathComponent().appendingPathComponent("cliairplay"))
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("vendor/cliairplay"))
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    // MARK: Control (any thread)

    func activate(_ receiver: AirPlayReceiver, volume: Int, credentials: String? = nil) {
        queue.async { [self] in
            if let entry = entries[receiver.id], entry.sender != nil { return }
            let entry = Entry(receiver: receiver, volume: volume, credentials: credentials)
            entries[receiver.id] = entry
            launch(entry)
            publish()
        }
    }

    func deactivate(_ id: String) {
        queue.async { [self] in
            guard let entry = entries.removeValue(forKey: id) else { return }
            entry.sender?.stop()
            entry.sender = nil
            stopSourceIfIdle()
            publish()
        }
    }

    func setVolume(_ id: String, _ percent: Int) {
        queue.async { [self] in
            let level = min(max(percent, 0), 100)
            guard let entry = entries[id], entry.volume != level else { return }
            entry.volume = level
            entry.sender?.setVolume(level)
            publish()
        }
    }

    /// Stops everything and waits until the sender processes are told. For app termination.
    func shutDown() {
        queue.sync {
            let senders = entries.values.compactMap(\.sender)
            senders.forEach { $0.requestStop() }
            // Give them a moment to end their sessions properly, so the speakers are free at once.
            let deadline = Date().addingTimeInterval(1.2)
            while Date() < deadline, senders.contains(where: \.isRunning) { usleep(20_000) }
            senders.forEach { $0.kill() }
            entries = [:]
            source?.stop()
            source = nil
            sourceGeneration += 1
            stopFiller()
            originMs = nil
            endActivity()
        }
    }

    /// Forgets a receiver that has failed, so that it is shown as idle again.
    func clearFailure(_ id: String) {
        queue.async { [self] in
            guard let entry = entries[id], entry.phase == .failed else { return }
            entries[id] = nil
            publish()
        }
    }

    /// The output device changed: the capture hangs on the old one.
    func restartSource() {
        queue.async { [self] in
            guard source != nil else { return }
            source?.stop()
            source = nil
            sourceGeneration += 1
            // The timeline goes on: the filler bridges the gap and the senders keep their start.
            let source = makeSource()
            let generation = sourceGeneration
            do {
                try source.start { [weak self] data, arrival in self?.receive(data, arrival, generation) }
                self.source = source
                log("source restarted")
            } catch {
                log("source failed on restart: \(error)")
            }
        }
    }

    // MARK: Senders (engine queue)

    private func launch(_ entry: Entry) {
        guard let binary else {
            fail(entry, L("Sender-Programm fehlt", "Sender program missing"))
            return
        }
        guard let localAddress = LocalNetwork.localAddress(reaching: entry.receiver.address) else {
            fail(entry, L("Nicht im selben Netz", "Not on the same network"))
            return
        }
        let sender = AirPlaySender(receiver: entry.receiver, queue: queue)
        let id = entry.receiver.id
        sender.onLine = { [weak self] line in
            guard let self else { return }
            if line.contains("[STATUS]"), !line.contains("playing elapsed_ms") || self.verbose {
                self.log("\(entry.receiver.name): \(line)")
            } else if line.contains("[ERROR]") || line.contains("Falling back") {
                self.log("\(entry.receiver.name): \(line)")
            }
        }
        sender.onEvent = { [weak self, weak sender] event in
            guard let self, let sender, let entry = self.entries[id], entry.sender === sender else { return }
            self.handle(event, for: entry)
        }
        entry.sender = sender
        entry.phase = .connecting
        entry.message = nil
        entry.wantsAudio = false
        entry.firstFrame = nil
        entry.skipFrames = 0
        do {
            try sender.launch(binary: binary, localAddress: localAddress, volume: entry.volume,
                              credentials: entry.credentials)
            log("\(entry.receiver.name): sender started for \(entry.receiver.address):\(entry.receiver.port) via \(localAddress), volume \(entry.volume)")
            startTimelineIfNeeded()
        } catch {
            entry.sender = nil
            fail(entry, error.localizedDescription)
        }
    }

    private func handle(_ event: AirPlaySender.Event, for entry: Entry) {
        switch event {
        case .connected:
            // Only now: the capture silences the Mac's own output, which must not happen for a
            // receiver that never answers.
            let wasRunning = source != nil
            startSourceIfNeeded()
            // Starting the capture takes a moment. Catch up first, so that this receiver joins
            // at the present and has the whole delay left for its start. Not while audio is
            // flowing: there it would put a few milliseconds of silence into what others play.
            if !wasRunning { fillSilence(force: true) }
            entry.wantsAudio = true
        case .audioBuffered:
            guard let originMs, let firstFrame = entry.firstFrame else { return }
            let target = (originMs + Double(firstFrame) / 44.1 + delayMs).rounded()
            entry.sender?.start(atUnixMs: UInt64(target))
        case .started(let requested, let at):
            if at > requested + 2 {
                // The start came too late for the plan; the receiver plays that much behind the others.
                log("\(entry.receiver.name): start moved by \(at - requested) ms")
                if entry.retries < 2 {
                    entry.retries += 1
                    relaunch(entry)
                    return
                }
            }
            entry.phase = .playing
            entry.hasPlayed = true
            entry.message = nil
            publish()
            queue.asyncAfter(deadline: .now() + 60) { [weak entry] in
                if let entry, entry.phase == .playing { entry.retries = 0 }
            }
        case .reanchored(let shifted):
            // The sender could not keep the plan (a start acknowledged too late, a stall on the
            // network) and moved its own timeline back by `shifted` frames. Leaving out as much
            // audio for this receiver puts it back in step with the others.
            let now = Date()
            entry.reanchors = entry.reanchors.filter { now.timeIntervalSince($0) < 10 } + [now]
            if entry.reanchors.count > 2 {
                // It does not settle: start this sender afresh on the common timeline.
                log("\(entry.receiver.name): timeline moved \(entry.reanchors.count) times in 10 s, restarting the sender")
                entry.reanchors = []
                relaunch(entry)
            } else {
                entry.skipFrames += Int64(shifted)
                log("\(entry.receiver.name): timeline moved by \(shifted) frames, skipping as much")
            }
        case .ended(let code, let detail):
            entry.sender = nil
            log("\(entry.receiver.name): sender ended, code \(code ?? "-") \(detail ?? "")")
            guard let code else { return }
            let final = ["auth_required", "auth_failed", "pairing_refused", "receiver_closed"].contains(code)
            if !final, entry.retries < (entry.hasPlayed ? 3 : 1) {
                entry.retries += 1
                entry.phase = .connecting
                publish()
                // After sleep the network needs a while; wait longer each time.
                queue.asyncAfter(deadline: .now() + [2.0, 5.0, 10.0][entry.retries - 1]) { [weak self] in
                    guard let self, self.entries[entry.receiver.id] === entry, entry.sender == nil else { return }
                    self.launch(entry)
                }
            } else {
                if entry.credentials != nil, ["auth_required", "auth_failed"].contains(code) {
                    // The receiver no longer knows the keys (reset, or paired anew elsewhere).
                    let id = entry.receiver.id
                    onMainRunLoop { [weak self] in self?.onCredentialsRejected?(id) }
                }
                fail(entry, AirPlayEngine.describe(code))
            }
        }
    }

    private func relaunch(_ entry: Entry) {
        entry.sender?.stop()
        entry.sender = nil
        entry.phase = .connecting
        launch(entry)
        publish()
    }

    private func fail(_ entry: Entry, _ message: String) {
        entry.phase = .failed
        entry.message = message
        entry.sender = nil
        log("\(entry.receiver.name): failed: \(message)")
        stopSourceIfIdle()
        publish()
    }

    static func describe(_ code: String) -> String {
        switch code {
        case "auth_required", "auth_failed": return L("Passwort oder Kopplung nötig", "Password or pairing required")
        case "pairing_refused": return L("Gerät lehnt gerade ab", "Device refuses right now")
        case "receiver_closed": return L("Vom Gerät beendet", "Ended by the device")
        case "connect_failed": return L("Keine Verbindung", "No connection")
        case "source": return L("Systemton nicht verfügbar", "System audio not available")
        default: return L("Übertragung abgebrochen", "Stream ended")
        }
    }

    // MARK: Audio (engine queue)

    private func startTimelineIfNeeded() {
        guard filler == nil else { return }
        originMs = AirPlayEngine.nowMs().rounded()
        frames = 0
        dropFrames = 0
        pendingCorrectionMs = 0
        earliestLateMs = .greatestFiniteMagnitude
        driftWindowStart = originMs ?? 0
        startFiller()
        // Without this macOS may slow the timers of an app that shows no window.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Sending audio to AirPlay speakers")
        log("timeline started")
    }

    private func startSourceIfNeeded() {
        guard source == nil, entries.values.contains(where: { $0.sender != nil }) else { return }
        let source = makeSource()
        sourceGeneration += 1
        let generation = sourceGeneration
        earliestLateMs = .greatestFiniteMagnitude
        driftWindowStart = AirPlayEngine.nowMs()
        do {
            try source.start { [weak self] data, arrival in self?.receive(data, arrival, generation) }
            self.source = source
            log("source started")
        } catch {
            log("source failed: \(error)")
            stopFiller()
            originMs = nil
            for entry in entries.values {
                entry.sender?.stop()
                entry.sender = nil
                entry.phase = .failed
                entry.message = AirPlayEngine.describe("source")
            }
            publish()
        }
    }

    private var isIdle: Bool {
        !entries.values.contains(where: { $0.sender != nil || $0.phase == .connecting })
    }

    /// Ends the capture a moment after the last receiver is gone. The Mac's own output comes back
    /// with that, and the app first gets the chance to put the Mac's level back (see `onChange`).
    private func stopSourceIfIdle() {
        guard filler != nil, isIdle else { return }
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.stopSourceNow() }
    }

    private func stopSourceNow() {
        guard filler != nil, isIdle else { return }
        source?.stop()
        source = nil
        sourceGeneration += 1
        stopFiller()
        originMs = nil
        endActivity()
        log("source and timeline stopped")
    }

    private func endActivity() {
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private func startFiller() {
        stopFiller()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(10), repeating: .milliseconds(10), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.fillSilence() }
        filler = timer
        timer.resume()
    }

    private func stopFiller() {
        filler?.cancel()
        filler = nil
    }

    /// From the source's thread: hand a chunk to the engine queue.
    private func receive(_ data: Data, _ arrivalMs: Double, _ generation: Int) {
        waitingLock.lock()
        waitingChunks += 1
        waitingLock.unlock()
        queue.async { [self] in
            waitingLock.lock()
            waitingChunks -= 1
            waitingLock.unlock()
            guard sourceGeneration == generation else { return }
            ingest(data, arrivalMs: arrivalMs)
        }
    }

    /// When the source has delivered nothing for a moment, continue with silence, a little behind
    /// real time so that audio that is merely late still fits in.
    private func fillSilence(force: Bool = false) {
        guard let originMs else { return }
        let now = AirPlayEngine.nowMs()
        let sinceLast = now - lastFillerMs
        lastFillerMs = now
        let behind = now - (originMs + Double(frames) / 44.1)
        if !force {
            guard behind > 30 else {
                fillerSkips = 0
                return
            }
            // Not when it was this process that stood still: then the source's audio is merely
            // waiting to be taken, and silence on top of it would have to be cut out again.
            // The source gets a few ticks to catch up before the gap is filled after all.
            waitingLock.lock()
            let waiting = waitingChunks
            waitingLock.unlock()
            if waiting > 0 || sinceLast >= 25 {
                fillerSkips += 1
                guard fillerSkips > 3 else { return }
            }
        }
        fillerSkips = 0
        guard behind > 12 else { return }
        distribute(Data(count: Int((behind - 12) * 44.1) * 4))
    }

    private static func nowMs() -> Double { Date().timeIntervalSince1970 * 1000 }

    private func ingest(_ incoming: Data, arrivalMs: Double) {
        var data = incoming
        if dropFrames > 0 {
            let drop = min(dropFrames, data.count / 4)
            data.removeFirst(drop * 4)
            dropFrames -= drop
            if data.isEmpty { return }
        }
        let count = Int64(data.count / 4)
        guard let originMs else { return }

        // How late this chunk is against the timeline. Scheduling only ever adds delay, so the
        // smallest value over a few seconds is the clock difference.
        let late = arrivalMs - (originMs + Double(frames + count) / 44.1)
        if arrivalMs - lastChunkMs > 200 {
            earliestLateMs = .greatestFiniteMagnitude
            driftWindowStart = arrivalMs
        }
        lastChunkMs = arrivalMs
        earliestLateMs = min(earliestLateMs, late)
        if arrivalMs - driftWindowStart > 4000 {
            if abs(earliestLateMs) > 6 { pendingCorrectionMs = earliestLateMs }
            earliestLateMs = .greatestFiniteMagnitude
            driftWindowStart = arrivalMs
        }
        // Wait for a quiet moment, where a correction cannot be heard, unless it is getting large.
        if pendingCorrectionMs != 0, abs(pendingCorrectionMs) > 80 || AirPlayEngine.isSilent(data) {
            let correction = Int((abs(pendingCorrectionMs) * 44.1).rounded())
            if pendingCorrectionMs > 0 {
                // The source runs behind: fill the gap for everyone, the group stays in step.
                distribute(Data(count: correction * 4))
            } else {
                dropFrames = correction
            }
            log(String(format: "timeline corrected by %+.1f ms", pendingCorrectionMs))
            pendingCorrectionMs = 0
            earliestLateMs = .greatestFiniteMagnitude
            driftWindowStart = arrivalMs
        }
        distribute(data)
    }

    private func distribute(_ data: Data) {
        let count = Int64(data.count / 4)
        for entry in entries.values {
            guard let sender = entry.sender, entry.wantsAudio else { continue }
            if entry.firstFrame == nil {
                // Join at the next grid point that falls into this chunk.
                let boundary = (frames + gridFrames - 1) / gridFrames * gridFrames
                guard boundary < frames + count else { continue }
                entry.firstFrame = boundary
                sender.write(data.suffix(from: data.startIndex + Int(boundary - frames) * 4))
            } else if entry.skipFrames > 0 {
                let skip = min(entry.skipFrames, count)
                entry.skipFrames -= skip
                // Also with nothing new: what is still queued for the sender has to go out.
                sender.write(skip < count ? data.suffix(from: data.startIndex + Int(skip) * 4) : Data())
            } else {
                sender.write(data)
            }
        }
        frames += count
    }

    private static func isSilent(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for sample in samples where sample > 8 || sample < -8 { return false }
            return true
        }
    }

    // MARK: State

    private func publish() {
        var snapshot: [String: Status] = [:]
        for (id, entry) in entries {
            snapshot[id] = Status(phase: entry.phase, volume: entry.volume, message: entry.message)
        }
        onMainRunLoop { [onChange] in onChange?(snapshot) }
    }

    private func log(_ text: String) {
        let stamp = AirPlayEngine.stampFormatter.string(from: Date())
        let line = "\(stamp) \(text)\n"
        logHandle?.write(Data(line.utf8))
        if verbose { FileHandle.standardError.write(Data(line.utf8)) }
    }

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()
}
