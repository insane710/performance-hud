import Darwin
import Foundation

extension ScrollCheck.Conditions {
    /// The current process's power, thermal, and debugger state.
    static func current() -> Self {
        let info = ProcessInfo.processInfo
        #if os(iOS)
        let isLowPowerModeEnabled = info.isLowPowerModeEnabled
        #else
        let isLowPowerModeEnabled = false
        #endif
        return Self(
            isLowPowerModeEnabled: isLowPowerModeEnabled,
            thermalState: info.thermalState.rawValue,
            isDebuggerAttached: isBeingDebugged()
        )
    }

    /// Short labels for the conditions that make a result hard to compare, worst first.
    var warnings: [String] {
        var warnings: [String] = []
        switch thermalState {
        case 3: warnings.append("Thermal: critical")
        case 2: warnings.append("Thermal: serious")
        case 1: warnings.append("Thermal: fair")
        default: break
        }
        if isLowPowerModeEnabled { warnings.append("Low Power Mode") }
        if isDebuggerAttached { warnings.append("Debugger attached") }
        return warnings
    }

    /// Whether a debugger is attached, from the process's `P_TRACED` flag.
    private static func isBeingDebugged() -> Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0 else { return false }
        return info.kp_proc.p_flag & P_TRACED != 0
    }
}
