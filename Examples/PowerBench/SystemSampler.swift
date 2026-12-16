// SystemSampler.swift
// What the process and the machine did over a measurement window: CPU time and CPU energy of the
// process, power source, thermal state, Low Power Mode, and on macOS the GPU's energy counter and
// per-process GPU time (both readable without root).

import Darwin
import Foundation

#if os(macOS)
    import IOKit
    import IOKit.ps
#else
    import UIKit
#endif

/// Counters read at one instant.
struct SystemSnapshot {
    var wall: Double
    /// User plus system CPU time of this process, in seconds.
    var cpuSeconds: Double
    /// CPU energy billed to this process, in nanojoules (`TASK_POWER_INFO_V2`).
    var cpuEnergyNJ: UInt64
    /// Whole-GPU energy counter, in nanojoules; macOS only.
    var gpuEnergyNJ: Double?
    /// Accumulated GPU time per process, in nanoseconds; macOS only.
    var gpuTimeByProcess: [String: UInt64] = [:]

    @MainActor static func take() -> SystemSnapshot {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        let seconds = { (time: timeval) in Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        var info = task_power_info_v2_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_power_info_v2_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO_V2), $0, &count)
            }
        }
        var snapshot = SystemSnapshot(
            wall: CFAbsoluteTimeGetCurrent(),
            cpuSeconds: seconds(usage.ru_utime) + seconds(usage.ru_stime),
            cpuEnergyNJ: result == KERN_SUCCESS ? info.task_energy : 0)
        #if os(macOS)
            snapshot.gpuEnergyNJ = IOReportGPUEnergy.shared?.readNanojoules()
            snapshot.gpuTimeByProcess = GPUClients.accumulatedTime()
        #endif
        return snapshot
    }
}

extension SystemSnapshot {
    /// GPU time other processes used between two snapshots, per second: the window server's, and
    /// everyone else's. `nil` where the system does not list it (iOS).
    static func otherGPUMsPerSecond(
        from before: SystemSnapshot, to after: SystemSnapshot
    ) -> (server: Double, others: Double)? {
        let seconds = after.wall - before.wall
        guard !after.gpuTimeByProcess.isEmpty, seconds > 0 else { return nil }
        let own = "pid \(ProcessInfo.processInfo.processIdentifier),"
        var server = 0.0
        var others = 0.0
        for (name, time) in after.gpuTimeByProcess where !name.hasPrefix(own) {
            // A client that closed in the window lowers its process's total: count nothing.
            // One that appeared in it has done all its work inside the window.
            let earlier = min(before.gpuTimeByProcess[name] ?? 0, time)
            let delta = Double(time - earlier) / 1e6 / seconds
            if name.contains("WindowServer") { server += delta } else { others += delta }
        }
        return (server, others)
    }
}

/// Instructions and cycles this process has retired, from the kernel's usage record for it.
///
/// An instruction count does not move with the CPU's clock, which on a lightly loaded machine
/// moves a CPU time by up to 40% between identical runs. It is the figure to compare builds by;
/// time says what a person waits. `proc_pid_rusage` is not in the iOS SDK's headers, so it is found
/// by name, and every use must allow for it being missing or refused: `read()` returns `nil` then.
struct RetiredCounters {
    var instructions: UInt64
    var cycles: UInt64

    private typealias Call = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32

    private static let call: Call? = {
        guard let image = dlopen(nil, RTLD_NOW), let symbol = dlsym(image, "proc_pid_rusage")
        else { return nil }
        return unsafeBitCast(symbol, to: Call.self)
    }()

    /// The counts so far, or `nil` when the system does not give them.
    static func read() -> RetiredCounters? {
        guard let call else { return nil }
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) {
            call(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer($0))
        }
        guard status == 0, info.ri_instructions > 0 else { return nil }
        return RetiredCounters(instructions: info.ri_instructions, cycles: info.ri_cycles)
    }
}

/// CPU time of the calling thread, in milliseconds.
func threadCPUMilliseconds() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6
}

/// Memory the process holds, in megabytes: what the kernel bills it (`phys_footprint`).
func processFootprintMegabytes() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

/// The one-minute load average, or nil where it means nothing: on iOS the figure is not the
/// device's load (it read 18.5 on an idle phone).
func loadAverage() -> Double? {
    #if os(iOS)
        return nil
    #else
        var loads = [Double](repeating: 0, count: 3)
        return getloadavg(&loads, 3) > 0 ? loads[0] : nil
    #endif
}

/// Machine state that labels every result.
struct MachineState {
    var lowPowerMode: Bool
    var thermal: String
    var power: String
    var battery: Double?

    @MainActor static func current() -> MachineState {
        let info = ProcessInfo.processInfo
        let thermal =
            switch info.thermalState {
            case .nominal: "nominal"
            case .fair: "fair"
            case .serious: "serious"
            case .critical: "critical"
            @unknown default: "unknown"
            }
        var state = MachineState(
            lowPowerMode: info.isLowPowerModeEnabled, thermal: thermal, power: "unknown")
        #if os(macOS)
            if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
                let source = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue()
            {
                state.power = (source as String) == kIOPMBatteryPowerKey ? "battery" : "ac"
            }
        #else
            let device = UIDevice.current
            device.isBatteryMonitoringEnabled = true
            state.power =
                switch device.batteryState {
                case .unplugged: "battery"
                case .charging: "charging"
                case .full: "full"
                default: "unknown"
                }
            if device.batteryLevel >= 0 { state.battery = Double(device.batteryLevel) }
        #endif
        return state
    }

    static var model: String {
        var size = 0
        #if os(macOS)
            let key = "hw.model"
        #else
            let key = "hw.machine"
        #endif
        sysctlbyname(key, nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname(key, &bytes, &size, nil, 0)
        return String(
            decoding: bytes.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

#if os(macOS)

    /// The GPU energy counter of the private IOReport library, loaded at run time.
    ///
    /// It needs no privileges; `powermetrics` reads the same family of counters but wants root.
    final class IOReportGPUEnergy: @unchecked Sendable {
        static let shared = IOReportGPUEnergy()

        private typealias CopyChannels =
            @convention(c) (
                CFString, CFString?, UInt64, UInt64, UInt64
            ) -> Unmanaged<CFMutableDictionary>?
        private typealias Subscribe =
            @convention(c) (
                UnsafeRawPointer?, CFMutableDictionary,
                UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?
            ) -> OpaquePointer?
        private typealias Samples =
            @convention(c) (
                OpaquePointer, CFMutableDictionary, CFTypeRef?
            ) -> Unmanaged<CFDictionary>?
        private typealias ChannelString = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
        private typealias ChannelValue = @convention(c) (CFDictionary, Int32) -> Int64

        private let samples: Samples
        private let name: ChannelString
        private let value: ChannelValue
        private let subscription: OpaquePointer
        private let channels: CFMutableDictionary

        private init?() {
            guard let library = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
            func symbol<T>(_ symbolName: String, _ type: T.Type) -> T? {
                dlsym(library, symbolName).map { unsafeBitCast($0, to: type) }
            }
            guard
                let copy = symbol("IOReportCopyChannelsInGroup", CopyChannels.self),
                let subscribe = symbol("IOReportCreateSubscription", Subscribe.self),
                let samples = symbol("IOReportCreateSamples", Samples.self),
                let name = symbol("IOReportChannelGetChannelName", ChannelString.self),
                let value = symbol("IOReportSimpleGetIntegerValue", ChannelValue.self),
                let wanted = copy("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue()
            else { return nil }
            var subscribed: Unmanaged<CFMutableDictionary>?
            guard let subscription = subscribe(nil, wanted, &subscribed, 0, nil),
                let channels = subscribed?.takeRetainedValue()
            else { return nil }
            self.samples = samples
            self.name = name
            self.value = value
            self.subscription = subscription
            self.channels = channels
        }

        /// The counter's current value, or `nil` when it cannot be read.
        func readNanojoules() -> Double? {
            guard
                let sample = samples(subscription, channels, nil)?.takeRetainedValue()
                    as? [String: Any],
                let list = sample["IOReportChannels"] as? [CFDictionary]
            else { return nil }
            for channel in list
            where (name(channel)?.takeUnretainedValue() as String?) == "GPU Energy" {
                return Double(value(channel, 0))
            }
            return nil
        }
    }

    /// Accumulated GPU time of every process, from the GPU driver's user-client registry entries.
    enum GPUClients {
        static func accumulatedTime() -> [String: UInt64] {
            var iterator = io_iterator_t()
            guard
                IOServiceGetMatchingServices(
                    kIOMainPortDefault, IOServiceMatching("AGXAccelerator"), &iterator)
                    == KERN_SUCCESS
            else { return [:] }
            defer { IOObjectRelease(iterator) }
            var totals: [String: UInt64] = [:]
            while case let accelerator = IOIteratorNext(iterator), accelerator != 0 {
                var children = io_iterator_t()
                if IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &children)
                    == KERN_SUCCESS
                {
                    while case let child = IOIteratorNext(children), child != 0 {
                        add(child, to: &totals)
                        IOObjectRelease(child)
                    }
                    IOObjectRelease(children)
                }
                IOObjectRelease(accelerator)
            }
            return totals
        }

        private static func add(_ entry: io_registry_entry_t, to totals: inout [String: UInt64]) {
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue()
            }
            guard let creator = property("IOUserClientCreator") as? String,
                let usage = property("AppUsage") as? [[String: Any]]
            else { return }
            for item in usage {
                totals[creator, default: 0] += (item["accumulatedGPUTime"] as? UInt64) ?? 0
            }
        }
    }

#endif
