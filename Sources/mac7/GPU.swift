import Foundation
import Metal
import Synchronization

/// Makes the graphics chip repeat calculations that the processor has already
/// done, and compares every result bit by bit.
///
/// Same chaotic formula as `Kernel`, in 32-bit numbers: Apple's graphics chips
/// have no 64-bit ones.
final class GPU: @unchecked Sendable {  // Only constants, a lock, and one result buffer per slot.
    /// Batches queued at once, so the chip never waits for the processor.
    static let slots = 3

    private static let iterations = 16_384
    private static let threads = 1 << 18
    private static let lanes = 4
    /// Distinct starting numbers. Results repeat with this period.
    private static let period = 1024
    static let resultsPerBatch = threads * lanes

    private static let source = """
        #include <metal_stdlib>
        using namespace metal;

        kernel void stress(device const float4 *start [[buffer(0)]],
                           device uint4 *results [[buffer(1)]],
                           constant uint &corrupted [[buffer(2)]],
                           uint id [[thread_position_in_grid]]) {
            float4 x = start[id % \(period / lanes)];
            uint4 sums = 0;
            for (uint half_ = 0; half_ < 2; half_++) {
                for (uint i = 0; i < \(iterations / 2); i++) {
                    sums += as_type<uint4>(x);
                    x = 3.99f * x * (1.0f - x);
                }
                if (half_ == 0 && id == corrupted) { x = as_type<float4>(as_type<uint4>(x) ^ uint4(1, 0, 0, 0)); }
            }
            results[id] = sums;
        }
        """

    let name: String
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let start: MTLBuffer
    private let results: [MTLBuffer]
    private let expected: [UInt32]
    private let firstFailure = Mutex<String?>(nil)

    /// What macOS said the first time a batch did not finish.
    var failure: String? { firstFailure.withLock { $0 } }

    /// Nil when this Mac has no usable graphics chip.
    init?() {
        let options = MTLCompileOptions()
        // By default Metal may reorder calculations to go faster, which changes
        // the last bits. Safe mode follows the same rules as the processor.
        options.mathMode = .safe
        let numbers = (1...Self.period).map { Float($0) / Float(Self.period + 1) }
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let function = try? device.makeLibrary(source: Self.source, options: options).makeFunction(name: "stress"),
              let pipeline = try? device.makeComputePipelineState(function: function),
              let start = device.makeBuffer(bytes: numbers, length: numbers.count * 4, options: .storageModeShared)
        else { return nil }
        results = (0..<Self.slots).compactMap { _ in
            device.makeBuffer(length: Self.resultsPerBatch * 4, options: .storageModeShared)
        }
        guard results.count == Self.slots else { return nil }
        name = device.name
        self.queue = queue
        self.pipeline = pipeline
        self.start = start
        expected = Self.reference(numbers)
    }

    /// The same calculation on the processor.
    private static func reference(_ numbers: [Float]) -> [UInt32] {
        var x = numbers, sums = [UInt32](repeating: 0, count: numbers.count)
        for _ in 0..<iterations {
            for i in x.indices {
                sums[i] &+= x[i].bitPattern
                x[i] = 3.99 * x[i] * (1 - x[i])
            }
        }
        return sums
    }

    /// Runs one batch and returns how many results are wrong. `corrupt` flips
    /// the lowest bit of one number halfway through one calculation.
    func run(slot: Int, corrupt: Bool = false) -> Int {
        autoreleasepool {
            let results = results[slot]
            // Erased first, or a chip that does nothing would pass on old results.
            memset(results.contents(), 0, results.length)
            var corrupted: UInt32 = corrupt ? 12_345 : .max
            guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return Self.resultsPerBatch }
            encoder.setComputePipelineState(pipeline)
            encoder.setBuffer(start, offset: 0, index: 0)
            encoder.setBuffer(results, offset: 0, index: 1)
            encoder.setBytes(&corrupted, length: 4, index: 2)
            encoder.dispatchThreads(MTLSize(width: Self.threads, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: pipeline.maxTotalThreadsPerThreadgroup, height: 1, depth: 1))
            encoder.endEncoding()
            commands.commit()
            commands.waitUntilCompleted()
            if let error = commands.error {
                firstFailure.withLock { $0 = $0 ?? error.localizedDescription }
            }
            // A batch that crashed or timed out leaves zeros, counted as wrong.
            return wrongResults(in: results)
        }
    }

    private func wrongResults(in buffer: MTLBuffer) -> Int {
        let period = Self.period, values = buffer.contents().bindMemory(to: UInt32.self, capacity: Self.resultsPerBatch)
        var wrong = 0
        for block in stride(from: 0, to: Self.resultsPerBatch, by: period) where memcmp(values + block, expected, period * 4) != 0 {
            for i in 0..<period where values[block + i] != expected[i] { wrong += 1 }
        }
        return wrong
    }
}
