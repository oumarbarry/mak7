import Foundation

func runInTerminal(_ options: Options) -> Int32 {
    setvbuf(stdout, nil, _IONBF, 0)
    let session: Session
    do { session = try Session(options) } catch { fail(error.reason) }

    signal(SIGINT, SIG_IGN)
    let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    interrupt.setEventHandler { session.stop() }
    interrupt.resume()

    let live = isatty(STDOUT_FILENO) == 1
    print("Testing \(session.subject) for \(options.seconds)s. Press Ctrl-C to stop early.")
    let report = session.run { sample in
        let second = String(format: "%5d", sample.second)
        let line = "\(second)s   \(celsius(sample.celsius))   speed \(sample.speed.map(percent) ?? "...")   errors \(sample.errors)"
        print(live ? "\r\u{1B}[K" + line : line, terminator: live ? "" : "\n")
    }
    if live { print() }
    print("\n" + report.details.joined(separator: "\n"))
    print(report.passed ? (report.completed ? "PASS: no error found." : "STOPPED: no error so far.") : "FAIL: this Mac returned wrong results.")
    return report.passed ? 0 : 1
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let arguments = Array(CommandLine.arguments.dropFirst())
// One program, two faces: opened as "Mak 7.app" it shows a window.
if arguments.isEmpty && Bundle.main.bundlePath.hasSuffix(".app") {
    Mak7App.main()
    exit(0)
}
if arguments.contains("--help") {
    print(Options.usage)
    exit(0)
}
if arguments.first == "skill" {
    do {
        switch arguments.dropFirst() {
        case []: print(AgentSkill.guide())
        case ["install"]: try AgentSkill.install().forEach { print("Installed \($0)") }
        case ["remove"]:
            try AgentSkill.remove()
            print("Removed.")
        default: fail(Options.usage)
        }
    } catch { fail(error.localizedDescription) }
    exit(0)
}
guard let options = Options(arguments) else { fail(Options.usage) }
exit(runInTerminal(options))
