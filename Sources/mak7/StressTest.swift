import Foundation
import Synchronization

/// Repeats the same work on several threads until stopped, and counts errors.
final class StressTest: Sendable {
    private let done = Atomic<Int>(0)
    private let errors = Atomic<Int>(0)
    private let stopping = Atomic<Bool>(false)
    private let running = DispatchGroup()

    /// Work checked so far: calculations, graphics results, or bytes of memory.
    var checked: Int { done.load(ordering: .relaxed) }
    var errorCount: Int { errors.load(ordering: .relaxed) }

    func record(checked: Int, errors wrong: Int) {
        done.add(checked, ordering: .relaxed)
        errors.add(wrong, ordering: .relaxed)
    }

    /// `round` is always finished before a thread stops, so each one runs at least once.
    func start(threads: Int, round: @escaping @Sendable (_ thread: Int, _ round: Int) -> Void) {
        for index in 0..<threads {
            running.enter()
            let thread = Thread { [self] in
                var count = 0
                repeat {
                    round(index, count)
                    count += 1
                } while !stopping.load(ordering: .relaxed)
                running.leave()
            }
            // macOS has no core pinning on Apple silicon. At this priority, one
            // thread per core fills the performance and the efficiency cores.
            thread.qualityOfService = .userInteractive
            thread.start()
        }
    }

    func stop() {
        stopping.store(true, ordering: .relaxed)
        running.wait()
    }

    func startCPU(threads: Int, injectError: Bool = false) {
        start(threads: threads) { [self] thread, round in
            let corrupt = injectError && thread == 0 && round == 0
            record(checked: 1, errors: Kernel.run(corruptLane: corrupt ? 7 : nil) == Kernel.expected ? 0 : 1)
        }
    }

    /// The threads only hand out work and compare results: the graphics chip calculates.
    func startGPU(_ gpu: GPU, injectError: Bool = false) {
        start(threads: GPU.slots) { [self] slot, round in
            record(checked: GPU.resultsPerBatch, errors: gpu.run(slot: slot, corrupt: injectError && slot == 0 && round == 0))
        }
    }

    func startMemory(_ memory: Memory, threads: Int, injectError: Bool = false) {
        start(threads: threads) { [self] thread, round in
            let slice = memory.slice(thread, of: threads)
            // Writing a pattern then its exact opposite puts a 0 and a 1 in every
            // bit, so a bit stuck on either value is caught within one round.
            for inverted in [false, true] {
                let pattern = Memory.Pattern(round: round, inverted: inverted)
                memory.fill(slice, pattern)
                if injectError && thread == 0 && round == 0 && !inverted { memory.flipBit(at: slice.lowerBound + slice.count / 2) }
                memory.check(slice, pattern) { words, errors in
                    record(checked: words * MemoryLayout<UInt64>.size, errors: errors)
                }
            }
        }
    }
}
