import Foundation
import Synchronization

let interrupted = Atomic<Bool>(false)

func runTest(_ options: Options) -> Int32 {
    signal(SIGINT, SIG_IGN)
    let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    interrupt.setEventHandler { interrupted.store(true, ordering: .relaxed) }
    interrupt.resume()

    let sensors = Sensors(options.target == .gpu ? Sensors.gpu : Sensors.cpu)
    let threads = ProcessInfo.processInfo.activeProcessorCount
    let live = isatty(STDOUT_FILENO) == 1
    setvbuf(stdout, nil, _IONBF, 0)

    let test = StressTest()
    let what: String
    var memory: Memory?, gpu: GPU?
    switch options.target {
    case .cpu:
        what = "\(threads) cores"
    case .gpu:
        gpu = GPU()
        guard let gpu else { fail("No usable graphics chip found.") }
        what = "the graphics of the \(gpu.name)"
    case .memory:
        let size = Memory.safeSize()
        guard size >= Memory.minimumBytes else {
            fail("Only \(gigabytes(size)) can be tested safely, too little to be useful. Close some apps and try again.")
        }
        memory = Memory(bytes: size)
        guard memory != nil else { fail("macOS refused to set \(gigabytes(size)) of memory aside.") }
        what = "\(gigabytes(size)) of \(gigabytes(Int(ProcessInfo.processInfo.physicalMemory))) of memory"
    }
    print("Testing \(what) for \(options.seconds)s. Press Ctrl-C to stop early.")

    let clock = ContinuousClock()
    let start = clock.now
    if let memory {
        test.startMemory(memory, threads: threads, injectError: options.injectError)
    } else if let gpu {
        test.startGPU(gpu, injectError: options.injectError)
    } else {
        test.startCPU(threads: threads, injectError: options.injectError)
    }

    // The first seconds, before the chip heats up, are the reference speed.
    let referenceSeconds = 5
    var speeds: [Double] = []
    var hottest: Double?
    var last = (time: start, checked: 0)

    for second in 1...options.seconds {
        Thread.sleep(forTimeInterval: max(0, (start + .seconds(second) - clock.now) / .seconds(1)))
        if interrupted.load(ordering: .relaxed) { break }

        let now = clock.now, checked = test.checked
        speeds.append(Double(checked - last.checked) / ((now - last.time) / .seconds(1)))
        last = (now, checked)

        let temperature = sensors.hottest
        hottest = [hottest, temperature].compactMap { $0 }.max()
        let speed = speeds.count > referenceSeconds
            ? percent(speeds.last!, of: average(speeds.prefix(referenceSeconds))) : "..."
        let line = "\(String(format: "%5d", second))s   \(celsius(temperature))   speed \(speed)   errors \(test.errorCount)"
        print(live ? "\r\u{1B}[K" + line : line, terminator: live ? "" : "\n")
    }
    test.stop()
    let share = processorSeconds() / ((clock.now - start) / .seconds(1) * Double(threads))
    if live { print() }

    let errors = test.errorCount
    if let memory {
        print("\nMemory read back: \(gigabytes(test.checked)), \(test.checked / memory.bytes) times over. Wrong values: \(errors)")
        if let bits = memory.firstWrongBits { print("Wrong bits in the first one: 0x\(String(bits, radix: 16))") }
    } else {
        print("\nCalculations checked: \(test.checked), wrong: \(errors)")
    }
    if let failure = gpu?.failure { print("macOS reported: \(failure)") }
    print("Hottest \(gpu == nil ? "core" : "graphics sensor"): \(celsius(hottest))")
    if speeds.count >= referenceSeconds * 2 {
        print("Speed at the end: \(percent(average(speeds.suffix(referenceSeconds)), of: average(speeds.prefix(referenceSeconds)))) of the first \(referenceSeconds) seconds")
    }
    if gpu == nil && share < 0.9 {
        print("Note: other apps were busy, this test only got \(percent(share, of: 1)) of the processor. Ignore the speed.")
    }
    print(errors == 0 ? "PASS: no error found." : "FAIL: this Mac returned wrong results.")
    return errors == 0 ? 0 : 1
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

/// Processor time used by this program, all threads together.
func processorSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
}

func gigabytes(_ bytes: Int) -> String { String(format: "%.1f GB", Double(bytes) / Double(1 << 30)) }
func average(_ values: ArraySlice<Double>) -> Double { values.reduce(0, +) / Double(values.count) }
func percent(_ value: Double, of reference: Double) -> String { String(format: "%.0f%%", value / reference * 100) }
func celsius(_ value: Double?) -> String { value.map { String(format: "%.0f°C", $0) } ?? "no sensor" }

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--help") {
    print(Options.usage)
    exit(0)
}
guard let options = Options(arguments) else { fail(Options.usage) }
exit(runTest(options))
