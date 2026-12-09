// The suspend, walk and resume approach is adapted from ThreadBacktrace.swift in
// https://github.com/muhittincamdali/iOS-Performance-Optimization-Toolkit
//
// MIT License
//
// Copyright (c) 2025-2026 Muhittin Camdali
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import Darwin

/// Reads the call stack of another thread in this process. Supported on arm64.
enum ThreadBacktrace {
    private static let maximumFrames = 64

    /// Monotonic seconds. Reading it takes no lock, so it is safe while a thread is suspended.
    static func now() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    /// Return addresses, innermost first, and when the thread was stopped to read them.
    /// The addresses are empty if the thread cannot be read.
    static func sample(_ thread: thread_t) -> (addresses: [UInt], suspendedAt: Double) {
        guard thread != pthread_mach_thread_np(pthread_self()) else { return ([], now()) }
        // Allocate before suspending. The suspended thread may hold the allocator's lock.
        let frames = UnsafeMutablePointer<UInt>.allocate(capacity: maximumFrames)
        let record = UnsafeMutablePointer<UInt>.allocate(capacity: 2)
        defer {
            frames.deallocate()
            record.deallocate()
        }
        guard thread_suspend(thread) == KERN_SUCCESS else { return ([], now()) }
        // No allocation, locks, or logging until the thread is resumed.
        let suspendedAt = now()
        let count = walk(thread, into: frames, using: record)
        thread_resume(thread)
        return (Array(UnsafeBufferPointer(start: frames, count: count)), suspendedAt)
    }

    /// One line per frame. Swift names stay mangled; pipe them through `xcrun swift-demangle`.
    static func describe(_ addresses: [UInt]) -> [String] {
        addresses.enumerated().map { index, address in
            // A return address points after the call, so look one byte back.
            let lookup = index == 0 ? address : address &- 1
            var info = Dl_info()
            guard let pointer = UnsafeRawPointer(bitPattern: lookup), dladdr(pointer, &info) != 0,
                  let path = info.dli_fname, let base = info.dli_fbase else {
                return "#\(index) 0x\(String(address, radix: 16))"
            }
            let image = String(cString: path).split(separator: "/").last.map(String.init) ?? "?"
            let imageOffset = String(lookup &- UInt(bitPattern: base), radix: 16)
            let symbol = info.dli_sname.map { String(cString: $0) } ?? "?"
            return "#\(index) \(image)+0x\(imageOffset) \(symbol)"
        }
    }

    private static func walk(
        _ thread: thread_t, into frames: UnsafeMutablePointer<UInt>, using record: UnsafeMutablePointer<UInt>
    ) -> Int {
        #if arch(arm64) && !_ptrauth(_arm64e)
        var state = arm_thread_state64_t()
        var stateCount = mach_msg_type_number_t(
            MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size
        )
        let result = withUnsafeMutablePointer(to: &state) { pointer in
            pointer.withMemoryRebound(to: natural_t.self, capacity: Int(stateCount)) {
                thread_get_state(thread, ARM_THREAD_STATE64, $0, &stateCount)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }

        frames[0] = strip(UInt(state.__pc))
        var count = 1
        var framePointer = UInt(state.__fp)
        let size = vm_size_t(2 * MemoryLayout<UInt>.stride)
        while count < maximumFrames, framePointer != 0, framePointer % 8 == 0 {
            // vm_read_overwrite fails on a bad address instead of crashing.
            var copied: vm_size_t = 0
            guard vm_read_overwrite(
                mach_task_self_, vm_address_t(framePointer), size,
                vm_address_t(UInt(bitPattern: record)), &copied
            ) == KERN_SUCCESS, copied == size, record[1] != 0 else { break }
            frames[count] = strip(record[1])
            count += 1
            // Callers sit higher on the stack. Anything else ends the walk.
            guard record[0] > framePointer else { break }
            framePointer = record[0]
        }
        return count
        #else
        return 0
        #endif
    }

    /// Removes pointer authentication bits from system code addresses.
    private static func strip(_ address: UInt) -> UInt {
        address & 0x0000_000F_FFFF_FFFF
    }
}
