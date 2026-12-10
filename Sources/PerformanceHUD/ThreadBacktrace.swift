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
import Foundation
import MachO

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

    /// One symbolicated stack frame.
    struct Frame: Equatable, Sendable {
        let index: Int
        let address: UInt
        /// Full path of the image containing the frame, if it could be found.
        let imagePath: String?
        /// Where the image is loaded, for `atos -l`.
        let imageBase: UInt
        let imageOffset: UInt
        /// The nearest symbol. Swift names stay mangled.
        let symbol: String?

        var line: String {
            guard let imagePath else { return "#\(index) 0x\(String(address, radix: 16))" }
            let image = imagePath.split(separator: "/").last.map(String.init) ?? "?"
            return "#\(index) \(image)+0x\(String(imageOffset, radix: 16)) \(symbol ?? "?")"
        }
    }

    /// Looks up each address. `dladdr` can be slow, so prefer calling this off the main thread.
    static func symbolicate(_ addresses: [UInt]) -> [Frame] {
        addresses.enumerated().map { index, address in
            // A return address points after the call, so look one byte back.
            let lookup = index == 0 ? address : address &- 1
            var info = Dl_info()
            guard let pointer = UnsafeRawPointer(bitPattern: lookup), dladdr(pointer, &info) != 0,
                  let path = info.dli_fname, let base = info.dli_fbase else {
                return Frame(index: index, address: address, imagePath: nil, imageBase: 0, imageOffset: 0, symbol: nil)
            }
            return Frame(
                index: index, address: address, imagePath: String(cString: path), imageBase: UInt(bitPattern: base),
                imageOffset: lookup &- UInt(bitPattern: base), symbol: info.dli_sname.map { String(cString: $0) }
            )
        }
    }

    /// One line per frame. Swift names stay mangled; pipe them through `xcrun swift-demangle`.
    static func describe(_ addresses: [UInt]) -> [String] {
        symbolicate(addresses).map(\.line)
    }

    /// One line per image in `frames`, with its UUID and load address, so the frames can be
    /// matched to a dSYM and symbolicated with `atos -l`.
    static func imageLines(for frames: [Frame]) -> [String] {
        var seen = Set<UInt>()
        return frames.compactMap { frame in
            guard let path = frame.imagePath, seen.insert(frame.imageBase).inserted else { return nil }
            let name = path.split(separator: "/").last.map(String.init) ?? path
            let uuid = imageUUID(at: frame.imageBase) ?? "unknown UUID"
            return "\(name) \(uuid) load 0x\(String(frame.imageBase, radix: 16))"
        }
    }

    /// Reads `LC_UUID` from the Mach-O header loaded at `base`.
    static func imageUUID(at base: UInt) -> String? {
        guard let header = UnsafeRawPointer(bitPattern: base),
              header.loadUnaligned(as: mach_header_64.self).magic == MH_MAGIC_64 else { return nil }
        let commandCount = header.loadUnaligned(as: mach_header_64.self).ncmds
        var command = header + MemoryLayout<mach_header_64>.size
        for _ in 0..<commandCount {
            let load = command.loadUnaligned(as: load_command.self)
            if load.cmd == LC_UUID {
                return UUID(uuid: command.loadUnaligned(as: uuid_command.self).uuid).uuidString
            }
            guard load.cmdsize > 0 else { return nil }
            command += Int(load.cmdsize)
        }
        return nil
    }

    /// The innermost frame whose image lives inside the app bundle at `appPath`: the app's own
    /// code nearest to where the main thread was stuck, rather than the system code it called.
    static func firstAppFrame(in frames: [Frame], appPath: String) -> Frame? {
        let directory = appPath.hasSuffix("/") ? appPath : appPath + "/"
        return frames.first { $0.imagePath?.hasPrefix(directory) == true }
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
