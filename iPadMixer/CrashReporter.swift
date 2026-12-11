import Darwin
import Foundation

enum CrashReporter {
    static let fileName = "iPadMixer-crash.log"

    nonisolated(unsafe) private static var logPath: UnsafeMutablePointer<CChar>?
    private static let signals: [Int32] = [
        SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP
    ]

    static var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
    }

    static func contents() -> String {
        (try? String(contentsOf: fileURL, encoding: .utf8)) ?? "No crash log yet."
    }

    static func install() {
        guard logPath == nil else { return }

        let documents = FileManager.default.urls(
            for: .documentDirectory,
            in: .userDomainMask
        )[0]
        let url = documents.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: url)
        logPath = strdup(url.path)

        NSSetUncaughtExceptionHandler(uncaughtExceptionHandler)

        for signal in signals {
            Darwin.signal(signal, crashSignalHandler)
        }

        write("SESSION START\n")
    }

    static func log(_ message: String) {
        write("[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n")
    }

    static func logSignal(_ signal: String) {
        writeRaw("SIGNAL \(signal)\n")
    }

    static func logException(_ exception: NSException) {
        let stack = exception.callStackSymbols.joined(separator: "\n")
        write(
            "UNCAUGHT EXCEPTION\n" +
            "\(exception.name.rawValue): \(exception.reason ?? "unknown")\n" +
            "\(stack)\n"
        )
    }

    private static func writeRaw(_ message: String) {
        guard let logPath else { return }
        let descriptor = open(logPath, O_CREAT | O_WRONLY | O_APPEND, S_IRUSR | S_IWUSR)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        message.withCString { pointer in
            _ = Darwin.write(descriptor, pointer, strlen(pointer))
        }
        fsync(descriptor)
    }

    private static func write(_ message: String) {
        writeRaw(message)
    }
}

private let uncaughtExceptionHandler: @convention(c) (NSException) -> Void = { exception in
    CrashReporter.logException(exception)
}

private let crashSignalHandler: @convention(c) (Int32) -> Void = { signal in
    let name: String
    switch signal {
    case SIGABRT: name = "SIGABRT"
    case SIGBUS: name = "SIGBUS"
    case SIGFPE: name = "SIGFPE"
    case SIGILL: name = "SIGILL"
    case SIGSEGV: name = "SIGSEGV"
    case SIGTRAP: name = "SIGTRAP"
    default: name = "SIGNAL \(signal)"
    }
    CrashReporter.logSignal(name)
    Darwin.signal(signal, SIG_DFL)
    raise(signal)
}
