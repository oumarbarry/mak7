import Foundation
import IOKit

struct Report: Sendable {
    let passed: Bool
    /// False when the test was stopped before the end.
    let completed: Bool
    /// The main results, a few lines.
    let details: [String]
    /// Everything, for someone who was not there: to copy, save or send.
    let text: String

    var verdict: String { Self.verdict(passed: passed, completed: completed) }

    static func verdict(passed: Bool, completed: Bool) -> String {
        passed ? (completed ? "PASS: no error found." : "STOPPED: no error so far.") : "FAIL: this Mac returned wrong results."
    }
}

extension Report {
    /// `errors` is the final count: it can be higher than the last sample's.
    init(options: Options, subject: String, started: Date, samples: [Sample], errors: Int, details: [String], hottestName: String) {
        passed = errors == 0
        completed = samples.count == options.seconds
        self.details = details

        let meaning = if !passed {
            "\(errors == 1 ? "1 result" : "\(errors.formatted()) results") did not match the known answer. A healthy Mac returns none. Run the test again: if wrong results come back, the hardware is probably faulty or overheating."
        } else if completed {
            "Every result matched the known answer for the whole test. This shows the Mac coped with this load for this long. It does not prove it is faultless."
        } else {
            "Every result matched the known answer until the test was stopped, but a short run proves little."
        }
        let english = Locale(identifier: "en_US")
        let facts = [
            ("Test", "\(options.target.title). \(options.target.explanation)"),
            ("Tested", subject),
            ("Started", started.formatted(Date.FormatStyle(date: .long, time: .shortened).locale(english))),
            ("Ran for", "\(clock(samples.count)) of \(clock(options.seconds))"),
            ("Mac", Machine.description),
            ("macOS", ProcessInfo.processInfo.operatingSystemVersionString.replacingOccurrences(of: "Version ", with: "")),
            ("Mak 7", Options.version),
        ]
        var lines = ["Mak 7 report", "", Self.verdict(passed: passed, completed: completed), meaning, ""]
        lines += facts.map { $0.0.padding(toLength: 10, withPad: " ", startingAt: 0) + $0.1 }
        lines += ["", "Results"] + details
        if !samples.isEmpty {
            lines += ["", "Minute by minute",
                      "Hottest: the hottest \(hottestName) sensor. Speed: compared with the first \(Session.referenceSeconds) seconds; a lasting drop usually means the Mac slows down to cool itself.",
                      "",
                      "Minute   Hottest   Speed   Wrong results"]
            var before = 0
            for start in stride(from: 0, to: samples.count, by: 60) {
                let minute = samples[start..<min(start + 60, samples.count)]
                let hottest = minute.compactMap(\.celsius).max()
                let speeds = minute.compactMap(\.speed)
                let speed = speeds.isEmpty ? "–" : percent(speeds.reduce(0, +) / Double(speeds.count))
                // The last row also takes errors found after the last sample, so the total matches.
                let count = start + 60 >= samples.count ? errors : minute.last!.errors
                let wrong = count - before
                before = count
                lines.append([String(start / 60 + 1), hottest.map { String(format: "%.0f°C", $0) } ?? "–", speed, String(wrong)]
                    .enumerated().map { $1.leftPadding([6, 7, 5, 13][$0]) }.joined(separator: "   "))
            }
        }
        text = lines.joined(separator: "\n") + "\n"
    }
}

/// "MacBook Pro (14-inch, Nov 2023), Mac15,6, Apple M3 Pro, 18 GB of memory"
enum Machine {
    static let description: String = {
        func sysctl(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var bytes = [CChar](repeating: 0, count: size)
            guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
            return String(decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
        // The marketing name, as in About This Mac.
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { IOObjectRelease(product) }
        let name = (IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data).map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let memory = gigabytes(Int(ProcessInfo.processInfo.physicalMemory)) + " of memory"
        return [name, sysctl("hw.model"), sysctl("machdep.cpu.brand_string"), memory].compactMap { $0 }.joined(separator: ", ")
    }()
}

private func clock(_ seconds: Int) -> String { Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)) }

private extension String {
    func leftPadding(_ width: Int) -> String { count >= width ? self : String(repeating: " ", count: width - count) + self }
}
