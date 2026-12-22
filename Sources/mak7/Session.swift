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
    /// Slow for the memory and graphics tests: call it away from the main thread.
    init(_ options: Options) throws(CannotStart) {
        self.options = options
        var memory: Memory?, gpu: GPU?
        if options.target == .gpu || options.target == .power {
            gpu = GPU()
            guard gpu != nil else { throw CannotStart(reason: "No usable graphics chip found.") }
        }
        switch options.target {
        case .cpu:
            subject = "\(threads) cores"
        case .gpu:
            subject = "the graphics of the \(gpu!.name)"
        case .power:
            subject = "\(threads) cores and the graphics of the \(gpu!.name), together"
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

    /// One part under load, with the work it did each second.
    private final class Part {
        let test = StressTest()
        var rates: [Double] = []
        var lastChecked = 0
        /// Compared with its own first seconds. Nil until those are known.
        var speed: Double? { rates.count > Session.referenceSeconds ? rates.last! / average(rates.prefix(Session.referenceSeconds)) : nil }
    }

    /// Blocks until the end, and calls `onSample` every second.
    func run(onSample: (Sample) -> Void) -> Report {
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Stability test")
        defer { ProcessInfo.processInfo.endActivity(activity) }

        let prefixes = switch options.target {
        case .gpu: Sensors.gpu
        case .power: Sensors.cpu + Sensors.gpu
        case .cpu, .memory: Sensors.cpu
        }
        let sensors = Sensors(prefixes)
        let clock = ContinuousClock(), start = clock.now, processorStart = processorSeconds()
        let processor = options.target == .cpu || options.target == .power ? Part() : nil
        let graphics = gpu.map { _ in Part() }
        let memoryPart = memory.map { _ in Part() }
        if let memory, let memoryPart {
            memoryPart.test.startMemory(memory, threads: threads, injectError: options.injectError)
        }
        // With both under load, the injected error goes to the processor only: one error, not two.
        processor?.test.startCPU(threads: threads, injectError: options.injectError)
        if let gpu, let graphics { graphics.test.startGPU(gpu, injectError: options.injectError && processor == nil) }
        let parts = [processor, graphics, memoryPart].compactMap { $0 }
        func errors() -> Int { parts.reduce(0) { $0 + $1.test.errorCount } }

        var samples: [Sample] = []
        let started = Date()
        var hottest: Double?
        var lastTime = start
        for second in 1...options.seconds {
            // Short naps, so that a stop request is obeyed at once.
            while clock.now < start + .seconds(second), !stopRequested.load(ordering: .relaxed) {
                Thread.sleep(forTimeInterval: min(0.1, max(0, (start + .seconds(second) - clock.now) / .seconds(1))))
            }
            if stopRequested.load(ordering: .relaxed) { break }

            let now = clock.now
            for part in parts {
                let checked = part.test.checked
                part.rates.append(Double(checked - part.lastChecked) / ((now - lastTime) / .seconds(1)))
                part.lastChecked = checked
            }
            lastTime = now
            let celsius = sensors.hottest
            hottest = [hottest, celsius].compactMap { $0 }.max()
            // Both parts count equally, whatever their units.
            let speeds = parts.compactMap(\.speed)
            let sample = Sample(second: second, celsius: celsius, speed: speeds.count == parts.count ? average(speeds[...]) : nil, errors: errors())
            samples.append(sample)
            onSample(sample)
        }
        parts.forEach { $0.test.stop() }
        let share = (processorSeconds() - processorStart) / ((clock.now - start) / .seconds(1) * Double(threads))

        let english = Locale(identifier: "en_US")
        let completed = samples.count == options.seconds
        var details: [String] = []
        if !completed { details.append("Stopped after \(samples.count)s of \(options.seconds)s.") }
        if let memory, let memoryPart {
            let test = memoryPart.test
            details.append("Memory read back: \(gigabytes(test.checked)), \(test.checked / memory.bytes) times over. Wrong values: \(test.errorCount)")
            if let bits = memory.firstWrongBits { details.append("Wrong bits in the first one: 0x\(String(bits, radix: 16))") }
        }
        let both = processor != nil && graphics != nil
        for (part, name) in [(processor, "Processor calculations"), (graphics, "Graphics results")] {
            guard let test = part?.test else { continue }
            details.append("\(both ? name : "Calculations") checked: \(test.checked.formatted(.number.locale(english))), wrong: \(test.errorCount)")
        }
        if let failure = gpu?.failure { details.append("macOS reported: \(failure)") }
        let sensorName = switch options.target {
        case .gpu: "graphics sensor"
        case .power: "sensor"
        case .cpu, .memory: "core"
        }
        details.append("Hottest \(sensorName): \(celsius(hottest))")
        let reference = Self.referenceSeconds
        if samples.count >= reference * 2 {
            let ends = parts.map { average($0.rates.suffix(reference)) / average($0.rates.prefix(reference)) }
            details.append("Speed at the end: \(percent(average(ends[...]))) of the first \(reference) seconds"
                + (both ? " (processor \(percent(ends[0])), graphics \(percent(ends[1])))" : ""))
        }
        if processor != nil || memory != nil, share < 0.9 {
            details.append("Note: other apps were busy, this test only got \(percent(share)) of the processor. Ignore the speed.")
        }
        let hottestName = switch options.target {
        case .gpu: "graphics"
        case .power: "processor or graphics"
        case .cpu, .memory: "processor core"
        }
        return Report(options: options, subject: subject, started: started, samples: samples, errors: errors(), details: details,
                      hottestName: hottestName)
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
