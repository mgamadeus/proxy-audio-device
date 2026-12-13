import Foundation

/// One stream to one receiver: a `cliairplay` child process (Music Assistant's AirPlay sender,
/// github.com/music-assistant/airplay-cli). PCM goes to its stdin, commands to a named pipe,
/// and it reports its state as `[STATUS] …` lines.
///
/// All methods and callbacks run on the queue passed to `init`.
final class AirPlaySender {
    enum Event {
        case connected
        case audioBuffered
        case started(requestedMs: UInt64, atMs: UInt64)
        case reanchored(frames: Int)
        /// The process is gone. `code` is the sender's error slug, if it reported one.
        case ended(code: String?, detail: String?)
    }

    let receiver: AirPlayReceiver
    var onEvent: ((Event) -> Void)?
    var onLine: ((String) -> Void)?

    private let queue: DispatchQueue
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let commandPath: String
    private var commandFD: Int32 = -1
    private var inputFD: Int32 = -1
    private var backlog = Data()
    private var partialLine = Data()
    private var errorCode: String?
    private var errorDetail: String?
    private var ended = false
    private var stopping = false

    /// One second of audio. More than that waiting means the process no longer reads.
    private let backlogLimit = 176_400
    private static var counter = 0

    init(receiver: AirPlayReceiver, queue: DispatchQueue) {
        self.receiver = receiver
        self.queue = queue
        AirPlaySender.counter += 1
        commandPath = NSTemporaryDirectory() + "pegel-\(getpid())-\(AirPlaySender.counter).cmd"
    }

    /// - Parameter credentials: the keys from an earlier pairing, for receivers that want one.
    func launch(binary: URL, localAddress: String, volume: Int, credentials: String?) throws {
        unlink(commandPath)
        guard mkfifo(commandPath, 0o600) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        // Read-write so that opening never waits for the other side.
        commandFD = open(commandPath, O_RDWR | O_NONBLOCK)

        process.executableURL = binary
        process.arguments = [
            "--protocol", "auto",
            // The sender's own clock over NTP: needs no privileged ports and leaves UDP 319/320
            // to the system's AirPlay.
            "--timing", "ntp",
            "--port", String(receiver.port),
            "--volume", String(volume),
            "--if", localAddress,
            "--cmdpipe", commandPath,
            "--client-name", "Pegel",
            "--txt", receiver.txtArgument,
        ]
        if let credentials {
            process.arguments! += ["--dacp", AirPlayCredentials.clientID, "--auth", credentials]
        }
        process.arguments!.append(receiver.address)
        // For trying other routes by hand, e.g. PEGEL_CLIAIRPLAY_ARGS="--ap2-native --debug 5".
        if let extra = ProcessInfo.processInfo.environment["PEGEL_CLIAIRPLAY_ARGS"] {
            process.arguments?.insert(contentsOf: extra.split(separator: " ").map(String.init), at: 0)
        }
        process.standardInput = input
        process.standardOutput = output
        process.standardError = output
        process.terminationHandler = { [weak self] _ in
            self?.queue.async { self?.finish() }
        }
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.queue.async { self?.consume(data) }
        }
        try process.run()
        try? input.fileHandleForReading.close()
        inputFD = input.fileHandleForWriting.fileDescriptor
        _ = fcntl(inputFD, F_SETFL, fcntl(inputFD, F_GETFL) | O_NONBLOCK)
    }

    /// Interleaved s16le stereo at 44.1 kHz.
    func write(_ data: Data) {
        guard inputFD >= 0, !ended else { return }
        backlog.append(data)
        while !backlog.isEmpty {
            let written = backlog.withUnsafeBytes { Darwin.write(inputFD, $0.baseAddress, $0.count) }
            if written > 0 {
                backlog.removeFirst(written)
            } else if errno == EAGAIN || errno == EINTR {
                break
            } else {
                backlog.removeAll()
                inputFD = -1
                return
            }
        }
        if backlog.count > backlogLimit {
            errorCode = "stalled"
            errorDetail = "sender does not read audio"
            backlog.removeAll()
            process.terminate()
        }
    }

    /// The first sample written is audible at `unixMs` (wall clock).
    func start(atUnixMs unixMs: UInt64) {
        command("START_UNIX_MS=\(unixMs)\nACTION=START\n")
    }

    func setVolume(_ percent: Int) {
        command("VOLUME=\(min(max(percent, 0), 100))\n")
    }

    func stop() {
        guard !ended, !stopping else { return }
        stopping = true
        command("ACTION=STOP\n")
        queue.asyncAfter(deadline: .now() + 2) { [self] in
            if process.isRunning { process.terminate() }
        }
    }

    /// For ending everything at once: ask the sender to close its session, …
    func requestStop() {
        guard !ended, !stopping else { return }
        stopping = true
        command("ACTION=STOP\n")
    }

    var isRunning: Bool { process.isRunning }

    /// … and after a moment make sure it is gone.
    func kill() {
        stopping = true
        if process.isRunning { process.terminate() }
        cleanUp()
    }

    private func command(_ text: String) {
        guard commandFD >= 0 else { return }
        _ = text.withCString { Darwin.write(commandFD, $0, strlen($0)) }
    }

    private func consume(_ data: Data) {
        partialLine.append(data)
        while let newline = partialLine.firstIndex(of: 0x0A) {
            let line = String(decoding: partialLine[partialLine.startIndex..<newline], as: UTF8.self)
            partialLine.removeSubrange(partialLine.startIndex...newline)
            handle(line)
        }
    }

    private func handle(_ line: String) {
        onLine?(line)
        guard let range = line.range(of: "[STATUS] ") else { return }
        let status = line[range.upperBound...]
        if status.hasPrefix("connected") {
            onEvent?(.connected)
        } else if status.hasPrefix("audio buffered_ms") {
            onEvent?(.audioBuffered)
        } else if status.hasPrefix("started") {
            onEvent?(.started(requestedMs: UInt64(field("requested_unix_ms", in: status) ?? "") ?? 0,
                              atMs: UInt64(field("at_unix_ms", in: status) ?? "") ?? 0))
        } else if status.hasPrefix("REANCHOR") {
            onEvent?(.reanchored(frames: Int(field("shifted_frames", in: status) ?? "") ?? 0))
        } else if status.hasPrefix("error") {
            errorCode = field("code", in: status)
            if let start = status.range(of: "detail=\"") {
                errorDetail = String(status[start.upperBound...].prefix { $0 != "\"" })
            }
        } else if status.hasPrefix("receiver_closed") {
            errorCode = errorCode ?? "receiver_closed"
        }
    }

    private func field(_ name: String, in status: Substring) -> String? {
        guard let range = status.range(of: name + "=") else { return nil }
        return String(status[range.upperBound...].prefix { $0 != " " })
    }

    private func finish() {
        guard !ended else { return }
        ended = true
        cleanUp()
        onEvent?(.ended(code: stopping ? nil : (errorCode ?? "exit_\(process.terminationStatus)"), detail: errorDetail))
    }

    private func cleanUp() {
        output.fileHandleForReading.readabilityHandler = nil
        if commandFD >= 0 { close(commandFD) }
        commandFD = -1
        inputFD = -1
        try? input.fileHandleForWriting.close()
        unlink(commandPath)
    }
}
