// sensorprobe load — generate measurable CPU/GPU load for H1 fixture runs (T0.10).
// CPU load is a pure compute spin (AGENTS.md: `yes` is far too light).
import Foundation

import Metal

import SensorCore

func runLoad(_ args: [String]) {
    guard args.count == 2, args[0] == "cpu" || args[0] == "gpu",
          let seconds = Int(args[1]), seconds > 0 else {
        print("usage: sensorprobe load <cpu|gpu> <seconds>")
        exit(1)
    }
    if args[0] == "cpu" { runLoadCPU(seconds) } else { runLoadGPU(seconds) }
}

// MARK: - CPU

/// Written once per worker at exit; keeps the compiler from eliminating the
/// loop. Each worker owns one slot — no reallocation, no cross-thread races.
private var cpuLoadSink = [Double](repeating: 0, count: 64)

private func runLoadCPU(_ seconds: Int) {
    let workers = min(MachineInfo.current.ncpu, cpuLoadSink.count)
    let deadline = Date().addingTimeInterval(TimeInterval(seconds))
    print("spinning \(workers) compute threads for \(seconds)s")

    let finished = DispatchSemaphore(value: 0)
    for slot in 0 ..< workers {
        let worker = Thread { cpuWorkerBody(slot: slot, deadline: deadline, finished: finished) }
        worker.qualityOfService = QualityOfService.userInteractive
        worker.start()
    }
    for _ in 0 ..< workers { finished.wait() }
    print("cpu load done")
}

/// One worker: 8 independent SIMD4 FMA chains. A single dependency chain is
/// latency-bound (~8 W on M4 Pro); parallel chains saturate the FPUs.
private func cpuWorkerBody(slot: Int, deadline: Date, finished: DispatchSemaphore) {
    var a0 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    var a1 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    var a2 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    var a3 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    var a4 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    var a5 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    var a6 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    var a7 = SIMD4<Double>.random(in: 1.0 ..< 2.0)
    let b = SIMD4<Double>(repeating: 1.0000001)
    let c = SIMD4<Double>(repeating: 1e-9)

    while Date() < deadline {
        for _ in 0 ..< 100_000 {
            a0 = a0 * b + c
            a1 = a1 * b + c
            a2 = a2 * b + c
            a3 = a3 * b + c
            a4 = a4 * b + c
            a5 = a5 * b + c
            a6 = a6 * b + c
            a7 = a7 * b + c
        }
    }
    let total = ((a0 + a1) + (a2 + a3)) + ((a4 + a5) + (a6 + a7))
    cpuLoadSink[slot] = total[0] + total[1] + total[2] + total[3]
    finished.signal()
}

// MARK: - GPU

/// Compute kernel compiled at runtime; the loop body cannot be optimized away.
private let burnKernelSource = """
#include <metal_stdlib>
using namespace metal;
kernel void burn(device float *data [[buffer(0)]], uint tid [[thread_position_in_grid]]) {
    float x = float(tid) * 0.001 + 1.0;
    for (int i = 0; i < 20000; i++) {
        x = sqrt(fabs(fma(x, 1.000001, 0.0000001)));
    }
    data[tid & 1023] = x;
}
"""

private func runLoadGPU(_ seconds: Int) {
    guard let device = MTLCreateSystemDefaultDevice(),
          let library = try? device.makeLibrary(source: burnKernelSource, options: nil),
          let function = library.makeFunction(name: "burn"),
          let pipeline = try? device.makeComputePipelineState(function: function),
          let queue = device.makeCommandQueue(),
          let buffer = device.makeBuffer(length: 4096, options: .storageModeShared)
    else {
        print("Metal unavailable")
        exit(1)
    }

    let threadsPerGroup = min(256, pipeline.maxTotalThreadsPerThreadgroup)
    let gridWidth = threadsPerGroup * 256
    let deadline = Date().addingTimeInterval(TimeInterval(seconds))
    print("burning GPU (\(device.name)) for \(seconds)s")

    var kernels = 0
    while Date() < deadline {
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeComputeCommandEncoder() else { break }
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(buffer, offset: 0, index: 0)
        encoder.dispatchThreads(MTLSize(width: gridWidth, height: 1, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: threadsPerGroup, height: 1, depth: 1))
        encoder.endEncoding()
        command.commit()
        command.waitUntilCompleted()   // throttle: keeps the queue shallow
        kernels += 1
    }
    print("gpu load done (\(kernels) kernels)")
}
