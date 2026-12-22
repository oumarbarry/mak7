import Foundation
import Testing
@testable import mak7

@Test func rightCalculationMatches() {
    #expect(Kernel.run() == Kernel.expected)
}

/// Lane 7 once slipped through: rounding erased the error at the next step.
@Test(arguments: 0..<Kernel.lanes) func oneFlippedBitIsCaught(lane: Int) {
    #expect(Kernel.run(corruptLane: lane) != Kernel.expected)
}

/// The compiler once removed repeated runs, leaving the processor idle.
@Test func repeatedRunsReallyRun() {
    let clock = ContinuousClock()
    let once = clock.measure { _ = Kernel.run() }
    let tenTimes = clock.measure { for _ in 0..<10 { _ = Kernel.run() } }
    #expect(tenTimes > once * 3)
}

@Test func injectedErrorIsCountedOnce() {
    let test = StressTest()
    test.startCPU(threads: 2, injectError: true)
    while test.checked < 4 { Thread.sleep(forTimeInterval: 0.01) }
    test.stop()
    #expect(test.errorCount == 1)
}

@Test func memoryErrorIsCountedOnce() throws {
    let memory = try #require(Memory(bytes: 64 << 20))
    let test = StressTest()
    test.startMemory(memory, threads: 3, injectError: true)
    test.stop()
    #expect(test.errorCount == 1)
    #expect(memory.firstWrongBits == 1)
    // Even stopped at once, every byte was read back with both patterns.
    #expect(test.checked >= memory.bytes * 2)
}

/// The graphics chip and the processor agree to the last bit, and one flipped
/// bit among a million results is seen.
@Test func gpuErrorIsCountedOnce() throws {
    let gpu = try #require(GPU())
    #expect(gpu.run(slot: 0) == 0)
    let test = StressTest()
    test.startGPU(gpu, injectError: true)
    test.stop()
    #expect(test.errorCount == 1)
    #expect(gpu.failure == nil)
}

/// Every word is covered, whatever the number of threads.
@Test func everyCorruptedWordIsFound() throws {
    let memory = try #require(Memory(bytes: 16 << 20))
    let total = memory.bytes / 8, pattern = Memory.Pattern(round: 3, inverted: true)
    #expect(memory.slice(0, of: 7).lowerBound == 0 && memory.slice(6, of: 7).upperBound == total)
    for thread in 0..<6 { #expect(memory.slice(thread, of: 7).upperBound == memory.slice(thread + 1, of: 7).lowerBound) }
    memory.fill(0..<total, pattern)
    let corrupted = [0, 1, 77, 1 << 20, (1 << 20) - 1, total - 1]
    for index in corrupted { memory.flipBit(at: index) }
    var errors = 0, words = 0
    memory.check(0..<total, pattern) { words += $0; errors += $1 }
    #expect(errors == corrupted.count)
    #expect(words == total)
}

/// A value written with one pattern never looks right for its opposite, and
/// neighbouring addresses differ: reading from the wrong place is visible.
@Test func patternsCoverBothBitValues() {
    let a = Memory.Pattern(round: 0, inverted: false), b = Memory.Pattern(round: 0, inverted: true)
    #expect((0..<1000).allSatisfy { a.value(at: $0) ^ b.value(at: $0) == .max })
    #expect(Set((0..<100_000).map { a.value(at: $0) }).count == 100_000)
}

@Test func durations() {
    #expect(Options([])?.seconds == 60)
    #expect(Options(["90"])?.seconds == 90)
    #expect(Options(["10m", "--inject-error"])?.seconds == 600)
    #expect(Options(["1h"])?.seconds == 3600)
    #expect(Options(["5m"])?.target == .cpu)
    #expect(Options(["memory", "5m"])?.target == .memory)
    #expect(Options(["gpu"])?.target == .gpu)
    for wrong in ["0", "-5", "m", "", "10x", "9223372036854775807h"] { #expect(Options([wrong]) == nil) }
}

/// Passes with no sensor at all: not every Mac exposes these.
@Test func temperaturesArePlausible() {
    for (_, celsius) in Sensors(Sensors.cpu + Sensors.gpu).temperatures() {
        #expect((1..<130).contains(celsius))
    }
}

@Test func sessionReportsTheInjectedError() throws {
    let session = try Session(#require(Options(["cpu", "2", "--inject-error"])))
    var samples: [Sample] = []
    let report = session.run { samples.append($0) }
    #expect(samples.map(\.second) == [1, 2])
    #expect(samples.last?.errors == 1)
    #expect(samples.allSatisfy { $0.speed == nil })
    #expect(!report.passed && report.completed)
}

@Test func stoppingEndsTheSessionEarly() throws {
    let session = try Session(#require(Options(["cpu", "1h"])))
    let clock = ContinuousClock()
    var report: Report?
    let time = clock.measure { report = session.run { _ in session.stop() } }
    #expect(report?.passed == true && report?.completed == false)
    #expect(time < .seconds(3))
}

/// `.agents` is always written, `.claude` only for people who use Claude.
@Test(arguments: [false, true]) func skillInstallsAndLeavesNothingBehind(usesClaude: Bool) throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    if usesClaude { try FileManager.default.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true) }

    let files = try AgentSkill.install(in: home, program: "/Apps/Oumar's/Mak 7.app/mak7")
    #expect(files.count == (usesClaude ? 2 : 1))
    for file in files {
        let text = try String(contentsOfFile: file, encoding: .utf8)
        #expect(text.hasPrefix("---\nname: mak7\n"))
        #expect(text.contains("'/Apps/Oumar'\\''s/Mak 7.app/mak7' skill"))
    }
    try AgentSkill.install(in: home, program: "/new/place")
    #expect(try String(contentsOfFile: files[0], encoding: .utf8).contains("'/new/place' skill"))

    try AgentSkill.remove(in: home)
    #expect(!AgentSkill.isInstalled(in: home))
    for file in files { #expect(!FileManager.default.fileExists(atPath: (file as NSString).deletingLastPathComponent)) }
}

@Test func someoneElsesSkillIsLeftAlone() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let file = home.appending(path: ".claude/skills/mak7/SKILL.md")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "mine".write(to: file, atomically: true, encoding: .utf8)
    #expect(throws: AgentSkill.NotOurs.self) { try AgentSkill.install(in: home) }
    #expect(!FileManager.default.fileExists(atPath: home.appending(path: ".agents").path))
    try AgentSkill.remove(in: home)
    #expect(try String(contentsOf: file, encoding: .utf8) == "mine")
}

@Test func reportCountsWrongResultsMinuteByMinute() throws {
    let options = try #require(Options(["cpu", "3m"]))
    let samples = (1...130).map { Sample(second: $0, celsius: 90, speed: $0 > 5 ? 0.9 : nil, errors: $0 >= 70 ? 1 : 0) }
    let report = Report(options: options, subject: "11 cores", started: .now, samples: samples, errors: 2, details: [], hottestName: "processor core")
    #expect(!report.passed && !report.completed)
    #expect(report.text.contains("FAIL: this Mac returned wrong results.\n2 results did not match"))
    #expect(report.text.contains("Ran for   2:10 of 3:00"))
    let rows = report.text.split(separator: "\n").drop { !$0.hasPrefix("Minute   Hottest") }.dropFirst().map { $0.split(separator: " ") }
    #expect(rows.map { $0.first! } == ["1", "2", "3"])
    #expect(rows.map { $0.last! } == ["0", "1", "1"])
}

@Test func anErrorAfterTheLastSampleStillFails() throws {
    let report = Report(options: try #require(Options(["cpu", "1h"])), subject: "11 cores", started: .now, samples: [],
                        errors: 1, details: [], hottestName: "processor core")
    #expect(!report.passed)
    #expect(report.verdict.hasPrefix("FAIL"))
}
