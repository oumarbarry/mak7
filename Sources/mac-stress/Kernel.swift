import Synchronization

/// The calculation every core repeats, whose exact result is known in advance.
///
/// It iterates the logistic map, x = r * x * (1 - x), in its chaotic regime.
/// In that regime a small error usually grows until everything differs, but
/// rounding can also erase it at the next step. So every intermediate value is
/// added to a running integer sum, which keeps the trace of any wrong one.
enum Kernel {
    static let iterations = 1_000_000
    /// IEEE 754 fixes every step to the last bit, so this holds on any Mac.
    /// Cross-checked with a separate Python implementation.
    static let expected: UInt64 = 15_161_028_245_627_209_528

    /// 32 independent numbers: enough to keep all the floating-point units of a
    /// performance core busy while earlier results are still in flight.
    static let lanes = 32

    /// Read atomically on each run. Without it the compiler sees that `run`
    /// always returns the same value, computes it once, and the load vanishes.
    private static let seed = Atomic<Int>(1)

    /// `corruptLane` flips the lowest bit of that number halfway: the smallest error
    /// there is, to prove that the check catches it.
    @inline(never)
    static func run(corruptLane: Int? = nil) -> UInt64 {
        let seed = seed.load(ordering: .relaxed)
        return withUnsafeTemporaryAllocation(of: Double.self, capacity: lanes * 2) { buffer in
            let x = buffer.baseAddress!
            let sums = UnsafeMutableRawPointer(x + lanes).bindMemory(to: UInt64.self, capacity: lanes)
            for i in 0..<lanes { x[i] = Double(i + seed) / 64; sums[i] = 0 }
            iterate(x, sums, iterations / 2)
            if let lane = corruptLane { x[lane] = Double(bitPattern: x[lane].bitPattern ^ 1) }
            iterate(x, sums, iterations / 2)

            var hash: UInt64 = 0
            for i in 0..<lanes { hash = (hash ^ sums[i]) &* 0x100_0000_01b3 }
            return hash
        }
    }

    // A plain loop on purpose: the compiler turns it into vector instructions.
    // Writing it with SIMD32<Double> compiled to scalar code, 70 times slower.
    @inline(__always)
    private static func iterate(_ x: UnsafeMutablePointer<Double>, _ sums: UnsafeMutablePointer<UInt64>, _ count: Int) {
        for _ in 0..<count {
            for i in 0..<lanes {
                sums[i] &+= x[i].bitPattern
                x[i] = 3.99 * x[i] * (1 - x[i])
            }
        }
    }
}
