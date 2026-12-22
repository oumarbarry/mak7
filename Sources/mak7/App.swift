import Charts
import SwiftUI

struct Mak7App: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("Mak 7", id: "main") { ContentView(assistants: delegate.assistants) }
            .defaultSize(width: 760, height: 620)
            .commands {
                CommandGroup(after: .appSettings) {
                    Button(delegate.assistants.isInstalled ? "Stop AI Assistants from Using Mak 7" : "Let AI Assistants Use Mak 7…") { delegate.assistants.toggle() }
                }
            }
    }
}

/// Whether AI assistants know how to use Mak 7, and the message after a change.
@MainActor @Observable
final class AssistantLink {
    private(set) var isInstalled = AgentSkill.isInstalled()
    var message: String?

    /// The app may have moved since the last time: the skill holds its path.
    init() { if isInstalled { _ = try? AgentSkill.install() } }

    func toggle() {
        do {
            if isInstalled {
                try AgentSkill.remove()
                message = "They can no longer run Mak 7."
            } else {
                try AgentSkill.install()
                message = "In a new conversation with Claude Code, or another assistant that can run commands on this Mac, ask for example: “Stress test my Mac for 10 minutes and tell me how it copes.”"
            }
        } catch { message = error.localizedDescription }
        isInstalled = AgentSkill.isInstalled()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let assistants = AssistantLink()

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool { true }
}

extension Options.Target {
    var title: String {
        switch self {
        case .cpu: "Processor"
        case .memory: "Memory"
        case .gpu: "Graphics"
        case .power: "Power"
        }
    }

    var explanation: String {
        switch self {
        case .cpu: "Every core repeats a calculation whose exact result is known."
        case .memory: "Free memory is filled with known values, then read back. Close your apps to test more of it."
        case .gpu: "The graphics chip repeats calculations the processor has already done. The screen may feel slow."
        case .power: "The processor and the graphics chip both run their test at once: the most heat and power this Mac can draw. The screen may feel slow."
        }
    }
}

@MainActor @Observable
final class TestModel {
    enum Phase {
        case idle, preparing
        case running(Session)
        case finished(Report)
        case refused(String)
    }

    var target = Options.Target.cpu { didSet { if target != oldValue { clear() } } }
    var seconds = 600 { didSet { if seconds != oldValue { clear() } } }
    private(set) var phase = Phase.idle
    private(set) var samples: [Sample] = []

    var canStop: Bool { if case .running = phase { true } else { false } }

    var isBusy: Bool {
        switch phase {
        case .preparing, .running: true
        case .idle, .finished, .refused: false
        }
    }

    func start() {
        var options = Options()
        options.target = target
        options.seconds = seconds
        samples = []
        phase = .preparing
        // Its own thread: a session blocks from start to end.
        Thread.detachNewThread { [self, options] in
            do throws(Session.CannotStart) {
                let session = try Session(options)
                DispatchQueue.main.async { self.phase = .running(session) }
                let report = session.run { sample in
                    DispatchQueue.main.async { self.samples.append(sample) }
                }
                DispatchQueue.main.async { self.phase = .finished(report) }
            } catch {
                DispatchQueue.main.async { self.phase = .refused(error.reason) }
            }
        }
    }

    func stop() {
        if case .running(let session) = phase { session.stop() }
    }

    private func clear() {
        samples = []
        phase = .idle
    }
}

struct ContentView: View {
    @State var model = TestModel()
    let assistants: AssistantLink
    /// The second under the pointer, shared by both charts.
    @State private var hovered: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            status.frame(minHeight: 92, alignment: .topLeading)
            Trace(title: "Temperature", samples: model.samples, seconds: model.seconds, range: 20...120, marks: [40, 60, 80, 100],
                  hovered: $hovered, value: \.celsius, label: { "\(Int($0.rounded()))°" })
            Trace(title: "Speed", samples: model.samples, seconds: model.seconds, range: 0...1.25, marks: [0, 0.5, 1],
                  hovered: $hovered, value: \.speed, label: percent)
        }
        .padding(24)
        // Narrower, the toolbar hides the Start button.
        .frame(minWidth: 720, minHeight: 520)
        .alert("AI assistants", isPresented: Binding { assistants.message != nil } set: { _ in assistants.message = nil }) {
            Button("OK") {}
        } message: { Text(assistants.message ?? "") }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Test", selection: $model.target) {
                    ForEach([Options.Target.cpu, .memory, .gpu, .power], id: \.self) { Text($0.title) }
                }
                .pickerStyle(.segmented)
                .disabled(model.isBusy)
            }
            ToolbarItem {
                // We write the button text ourselves: with a plain Picker it was
                // once seen empty on first launch. Never reproduced since.
                Menu(durationName(model.seconds)) {
                    Picker("Duration", selection: $model.seconds) {
                        ForEach([60, 600, 3600], id: \.self) { Text(durationName($0)) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                .accessibilityLabel("Duration, \(durationName(model.seconds))")
                .disabled(model.isBusy)
            }
            ToolbarItem(placement: .primaryAction) {
                if model.isBusy {
                    Button("Stop", action: model.stop).keyboardShortcut(".").disabled(!model.canStop)
                } else {
                    Button("Start", action: model.start).keyboardShortcut("r").buttonStyle(.borderedProminent)
                }
            }
        }
    }

    @ViewBuilder private var status: some View {
        switch model.phase {
        case .idle:
            VStack(alignment: .leading, spacing: 12) {
                Status(headline: "Ready", details: [model.target.explanation])
                if !assistants.isInstalled {
                    Button("Let AI assistants run the tests for you…", action: assistants.toggle).buttonStyle(.link)
                }
            }
        case .preparing:
            Status(headline: "Getting ready", details: [model.target.explanation])
        case .running(let session):
            let errors = model.samples.last?.errors ?? 0
            let left = Duration.seconds(model.seconds - (model.samples.last?.second ?? 0))
            Status(headline: errors == 0 ? "No error so far" : errorCount(errors), symbol: errors == 0 ? nil : .failed,
                   details: ["Testing \(session.subject). \(left.formatted(.time(pattern: .minuteSecond))) left."])
        case .finished(let report):
            VStack(alignment: .leading, spacing: 12) {
                if !report.passed {
                    Status(headline: "This Mac returned wrong results", symbol: .failed, details: report.details)
                } else if report.completed {
                    Status(headline: "No error found", symbol: .passed, details: report.details)
                } else {
                    // No green check: a short run proves little.
                    Status(headline: "Stopped, no error so far", details: report.details)
                }
                ReportActions(report: report)
            }
        case .refused(let reason):
            Status(headline: "The test could not start", details: [reason])
        }
    }

    private func durationName(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide).locale(Locale(identifier: "en_US")))
    }

    private func errorCount(_ errors: Int) -> String { errors == 1 ? "1 error" : "\(errors.formatted()) errors" }
}

/// The full report as text, for someone who was not there.
private struct ReportActions: View {
    let report: Report
    @State private var copied = false
    @State private var saving = false

    var body: some View {
        HStack(spacing: 8) {
            Button(copied ? "Copied" : "Copy Report") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(report.text, forType: .string)
                copied = true
                Task { try? await Task.sleep(for: .seconds(2)); copied = false }
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Export Report…") { saving = true }
                .keyboardShortcut("e")
        }
        .fileExporter(isPresented: $saving, item: report.text, contentTypes: [.plainText],
                      defaultFilename: "Mak 7 report \(Date().formatted(.iso8601.year().month().day())).txt") { _ in }
    }
}

/// The verdict. Color is kept for it: the rest of the window stays neutral.
private struct Status: View {
    enum Symbol { case passed, failed }

    let headline: String
    var symbol: Symbol?
    let details: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                switch symbol {
                case .passed: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                case nil: EmptyView()
                }
                Text(headline)
            }
            .font(.title.weight(.semibold))
            ForEach(details, id: \.self) { Text($0).foregroundStyle(.secondary) }
        }
        .textSelection(.enabled)
    }
}

/// One measurement drawn like a chart recorder: the paper is as long as the
/// whole test, and the line advances along it.
private struct Trace: View {
    let title: String
    let samples: [Sample]
    let seconds: Int
    let range: ClosedRange<Double>
    let marks: [Double]
    @Binding var hovered: Int?
    let value: KeyPath<Sample, Double?>
    let label: (Double) -> String

    private var shown: Sample? {
        guard let hovered else { return samples.last }
        return samples.last { $0.second <= hovered } ?? samples.first
    }

    /// ponytail: one point in six for a one-hour test, which can hide a
    /// one-second spike. Keep the extremes of each group if that matters.
    private var drawn: [(second: Int, value: Double)] {
        let step = max(1, seconds / 600)
        return samples.compactMap { sample in
            guard sample.second % step == 0, let value = sample[keyPath: value] else { return nil }
            return (sample.second, min(max(value, range.lowerBound), range.upperBound))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                if hovered != nil, let shown { Text("at \(clock(shown.second))").foregroundStyle(.secondary) }
                Text(shown?[keyPath: value].map(label) ?? "–")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(shown?[keyPath: value] == nil ? .tertiary : .primary)
            }
            .monospacedDigit()
            chart
        }
    }

    private var chart: some View {
        Chart {
            ForEach(drawn, id: \.second) { point in
                LineMark(x: .value("Time", point.second), y: .value(title, point.value))
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                    .foregroundStyle(Color.primary)
            }
            if let first = samples.first(where: { $0.errors > 0 }) {
                RuleMark(x: .value("Time", first.second))
                    .foregroundStyle(.red)
                    .annotation(position: .trailing, alignment: .top) { Text("First error").font(.caption) }
            }
            if hovered != nil, let shown {
                RuleMark(x: .value("Time", shown.second)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartXScale(domain: 0...seconds)
        .chartYScale(domain: range)
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, through: seconds, by: seconds == 600 ? 120 : seconds / 6))) { mark in
                AxisGridLine()
                // The last label would not fit to the right of its line.
                let isLast = mark.as(Int.self) == seconds
                AxisValueLabel(anchor: isLast ? .topTrailing : .topLeading) { if let second = mark.as(Int.self) { Text(clock(second)) } }
            }
        }
        .chartYAxis {
            AxisMarks(values: marks) { mark in
                AxisGridLine()
                AxisValueLabel { // Same width in both charts, so that their times line up.
                    if let number = mark.as(Double.self) { Text(label(number)).frame(width: 34, alignment: .leading) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                    guard case .active(let point) = phase, !samples.isEmpty, let plot = proxy.plotFrame else { hovered = nil; return }
                    hovered = proxy.value(atX: point.x - geometry[plot].minX)
                }
            }
        }
    }

    private func clock(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }
}
