import Darwin
import Synchronization

/// A block of real memory, filled with known values and read back.
final class Memory: Sendable {
    /// Must stay far above the processor caches (tens of MB), otherwise the
    /// values are read back from the cache and the memory chips stay untested.
    static let minimumBytes = 512 << 20

    let bytes: Int
    private nonisolated(unsafe) let words: UnsafeMutablePointer<UInt64>
    private let firstError = Mutex<UInt64?>(nil)

    /// The bits that differed in the first wrong value found.
    var firstWrongBits: UInt64? { firstError.withLock { $0 } }

    /// Nil when macOS refuses to set that much memory aside.
    init?(bytes: Int) {
        let pointer = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0)
        guard let pointer, pointer != MAP_FAILED else { return nil }
        // Locked: otherwise macOS compresses it or moves it to the disk, and we
        // would be testing the SSD.
        guard mlock(pointer, bytes) == 0 else { munmap(pointer, bytes); return nil }
        self.bytes = bytes
        words = pointer.bindMemory(to: UInt64.self, capacity: bytes / MemoryLayout<UInt64>.size)
    }

    deinit { munmap(words, bytes) }

    /// Half of what macOS can hand over without pushing apps to the disk.
    static func safeSize() -> Int {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        // free_count already includes speculative pages. External pages are
        // copies of files, which macOS can drop and read again.
        let pages = Int(stats.free_count) + Int(stats.purgeable_count) + Int(stats.external_page_count)
        return pages / 2 * Int(getpagesize())
    }

    /// Values that look random but depend only on the position. No two positions
    /// share one, so reading from a wrong address is caught too.
    struct Pattern {
        let seed: UInt64, mask: UInt64

        init(round: Int, inverted: Bool) {
            seed = UInt64(round + 1) &* 0x9E37_79B9_7F4A_7C15
            mask = inverted ? .max : 0
        }

        @inline(__always) func value(at index: Int) -> UInt64 {
            var v = UInt64(truncatingIfNeeded: index) &+ seed
            v ^= v << 13
            v ^= v >> 7
            v ^= v << 17
            return v ^ mask
        }
    }

    func slice(_ index: Int, of count: Int) -> Range<Int> {
        let total = bytes / MemoryLayout<UInt64>.size
        return total * index / count ..< total * (index + 1) / count
    }

    func fill(_ range: Range<Int>, _ pattern: Pattern) {
        for i in range { words[i] = pattern.value(at: i) }
    }

    func check(_ range: Range<Int>, _ pattern: Pattern, report: (_ words: Int, _ errors: Int) -> Void) {
        let step = 1 << 20
        for start in stride(from: range.lowerBound, to: range.upperBound, by: step) {
            let part = start..<min(start + step, range.upperBound)
            // One fast pass with no branch. The value-by-value search only runs
            // when something differs. A value that is right on the second read
            // still counts as one error.
            var wrongBits: UInt64 = 0
            for i in part { wrongBits |= words[i] ^ pattern.value(at: i) }
            if wrongBits == 0 { report(part.count, 0); continue }
            let wrong = part.lazy.map { self.words[$0] ^ pattern.value(at: $0) }.filter { $0 != 0 }
            let bits = wrong.first ?? wrongBits
            firstError.withLock { $0 = $0 ?? bits }
            report(part.count, max(1, wrong.reduce(0) { count, _ in count + 1 }))
        }
    }

    func flipBit(at index: Int) { words[index] ^= 1 }
}
