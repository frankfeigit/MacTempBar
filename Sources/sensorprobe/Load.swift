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

private func runLoadCPU(_ seconds: Int) {
    let workers = MachineInfo.current.ncpu
    let deadline = Date().addingTimeInterval(TimeInterval(seconds))
    print("spinning \(workers) compute threads for \(seconds)s")

    let finished = DispatchSemaphore(value: 0)
    for _ in 0 ..< workers {
        Thread {
            var x = Double.random(in: 1 ... 2)
            while Date() < deadline {
                // ~2M FMAs between deadline checks; sqrt keeps the compiler
                // from eliminating the loop.
                for _ in 0 ..< 2_000_000 { x = x.squareRoot() * 1.0000001 + 1e-9 }
            }
            withExtendedLifetime(x) { finished.signal() }
        }.start()
    }
    for _ in 0 ..< workers { finished.wait() }
    print("cpu load done")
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
          let buffer = try? device.makeBuffer(length: 4096, options: .storageModeShared)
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
