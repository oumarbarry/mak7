import Foundation
import Synchronization

/// What was measured at one second of a test.
struct Sample: Sendable, Equatable {
    let second: Int
    /// Nil when this Mac exposes no known sensor.
    let celsius: Double?
    /// 1 is the speed of the first seconds. Nil until that reference is known.
    let speed: Double?
    let errors: Int
}

/// One complete test, from start to verdict. The terminal and the window both use it.
final class Session: Sendable {
    struct CannotStart: Error { let reason: String }

    /// The first seconds, before the chip heats up, are the reference speed.
    static let referenceSeconds = 5

    let options: Options
    /// What is under test, such as "11 cores".
    let subject: String
    private let memory: Memory?
    private let gpu: GPU?
    private let threads = ProcessInfo.processInfo.activeProcessorCount
    private let stopRequested = Atomic<Bool>(false)

    /// Slow for the memory and graphics tests: call it away from the main thread.
    init(_ options: Options) throws(CannotStart) {
        self.options = options
        var memory: Memory?, gpu: GPU?
        switch options.target {
        case .cpu:
            subject = "\(threads) cores"
        case .gpu:
            gpu = GPU()
            guard let gpu else { throw CannotStart(reason: "No usable graphics chip found.") }
            subject = "the graphics of the \(gpu.name)"
        case .memory:
            let size = Memory.safeSize()
            guard size >= Memory.minimumBytes else {
                throw CannotStart(reason: "Only \(gigabytes(size)) can be tested safely, too little to be useful. Close some apps and try again.")
            }
            memory = Memory(bytes: size)
            guard memory != nil else { throw CannotStart(reason: "macOS refused to set \(gigabytes(size)) of memory aside.") }
            subject = "\(gigabytes(size)) of \(gigabytes(Int(ProcessInfo.processInfo.physicalMemory))) of memory"
        }
        self.memory = memory
        self.gpu = gpu
    }

    func stop() { stopRequested.store(true, ordering: .relaxed) }

    /// Blocks until the end, and calls `onSample` every second.
    func run(onSample: (Sample) -> Void) -> Report {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Stability test")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let sensors = Sensors(options.target == .gpu ? Sensors.gpu : Sensors.cpu)
        let test = StressTest()
        let clock = ContinuousClock(), start = clock.now, processorStart = processorSeconds()
        if let memory {
            test.startMemory(memory, threads: threads, injectError: options.injectError)
        } else if let gpu {
            test.startGPU(gpu, injectError: options.injectError)
        } else {
            test.startCPU(threads: threads, injectError: options.injectError)
        }

        var speeds: [Double] = [], samples: [Sample] = []
        let started = Date()
        var hottest: Double?
        var last = (time: start, checked: 0)
        for second in 1...options.seconds {
            // Short naps, so that a stop request is obeyed at once.
            while clock.now < start + .seconds(second), !stopRequested.load(ordering: .relaxed) {
                Thread.sleep(forTimeInterval: min(0.1, max(0, (start + .seconds(second) - clock.now) / .seconds(1))))
            }
            if stopRequested.load(ordering: .relaxed) { break }

            let now = clock.now, checked = test.checked
            speeds.append(Double(checked - last.checked) / ((now - last.time) / .seconds(1)))
            last = (now, checked)
            let celsius = sensors.hottest
            hottest = [hottest, celsius].compactMap { $0 }.max()
            let speed = speeds.count > Self.referenceSeconds ? speeds.last! / average(speeds.prefix(Self.referenceSeconds)) : nil
            let sample = Sample(second: second, celsius: celsius, speed: speed, errors: test.errorCount)
            samples.append(sample)
            onSample(sample)
        }
        test.stop()
        let share = (processorSeconds() - processorStart) / ((clock.now - start) / .seconds(1) * Double(threads))
        return report(test, speeds: speeds, samples: samples, started: started, hottest: hottest, processorShare: share)
    }

    private func report(_ test: StressTest, speeds: [Double], samples: [Sample], started: Date, hottest: Double?, processorShare: Double) -> Report {
        let errors = test.errorCount
        let completed = speeds.count == options.seconds
        var details: [String] = []
        if !completed { details.append("Stopped after \(speeds.count)s of \(options.seconds)s.") }
        if let memory {
            details.append("Memory read back: \(gigabytes(test.checked)), \(test.checked / memory.bytes) times over. Wrong values: \(errors)")
            if let bits = memory.firstWrongBits { details.append("Wrong bits in the first one: 0x\(String(bits, radix: 16))") }
        } else {
            details.append("Calculations checked: \(test.checked.formatted(.number.locale(Locale(identifier: "en_US")))), wrong: \(errors)")
        }
        if let failure = gpu?.failure { details.append("macOS reported: \(failure)") }
        details.append("Hottest \(gpu == nil ? "core" : "graphics sensor"): \(celsius(hottest))")
        let reference = Self.referenceSeconds
        if speeds.count >= reference * 2 {
            let end = average(speeds.suffix(reference)) / average(speeds.prefix(reference))
            details.append("Speed at the end: \(percent(end)) of the first \(reference) seconds")
        }
        if gpu == nil && processorShare < 0.9 {
            details.append("Note: other apps were busy, this test only got \(percent(processorShare)) of the processor. Ignore the speed.")
        }
        return Report(options: options, subject: subject, started: started, samples: samples, errors: errors, details: details,
                      hottestName: gpu == nil ? "processor core" : "graphics")
    }
}

/// Processor time used by this program, all threads together.
private func processorSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return [usage.ru_utime, usage.ru_stime].reduce(0) { $0 + Double($1.tv_sec) + Double($1.tv_usec) / 1e6 }
}

private func average(_ values: ArraySlice<Double>) -> Double { values.reduce(0, +) / Double(values.count) }
func gigabytes(_ bytes: Int) -> String { String(format: "%.1f GB", Double(bytes) / Double(1 << 30)) }
func percent(_ ratio: Double) -> String { String(format: "%.0f%%", ratio * 100) }
func celsius(_ value: Double?) -> String { value.map { String(format: "%.0f°C", $0) } ?? "no sensor" }
