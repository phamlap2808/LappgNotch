// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 LappgNotch contributors

import Darwin
import Foundation
import IOKit
import IOKit.ps

public struct MemoryUsage: Equatable, Sendable {
    public var usedBytes: UInt64
    public var totalBytes: UInt64
    public var fraction: Double { totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) }
}

public struct NetworkRate: Equatable, Sendable {
    public var downBytesPerSecond: Double
    public var upBytesPerSecond: Double
}

public struct BatteryStatus: Equatable, Sendable {
    public var fraction: Double
    public var isCharging: Bool
    public var isPluggedIn: Bool
    /// Số phút còn lại (đến khi cạn hoặc đầy); nil khi hệ thống chưa tính xong.
    public var minutesRemaining: Int?
}

public struct SystemSnapshot: Equatable, Sendable {
    /// 0...1; nil khi chưa có đủ hai mẫu.
    public var cpu: Double?
    /// 0...1; nil khi driver GPU không công bố số liệu.
    public var gpu: Double?
    public var memory: MemoryUsage?
    public var network: NetworkRate?
    /// nil trên máy không có pin.
    public var battery: BatteryStatus?

    public init() {}
}

/// Đo tải hệ thống. CPU và mạng là hiệu giữa hai lần gọi `sample()` liên tiếp.
public actor SystemSampler {
    private struct NetworkCounters { var received: UInt64; var sent: UInt64; var time: ContinuousClock.Instant }

    private var lastCPU: (busy: UInt64, total: UInt64)?
    private var lastNetwork: NetworkCounters?

    public init() {}

    public func sample() -> SystemSnapshot {
        var snapshot = SystemSnapshot()
        snapshot.cpu = sampleCPU()
        snapshot.gpu = Self.gpuUtilization()
        snapshot.memory = Self.memoryUsage()
        snapshot.network = sampleNetwork()
        snapshot.battery = Self.batteryStatus()
        return snapshot
    }

    // MARK: CPU

    private func sampleCPU() -> Double? {
        // mach_host_self() cấp một send right mỗi lần gọi nên phải trả lại.
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        // Bộ đếm theo lõi là UInt32 và có thể tràn; cộng hiệu &- từng lõi thì phức tạp hơn
        // mức cần thiết, nên chỉ bỏ mẫu nào có tổng đi lùi.
        var count: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            let size = vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var busy: UInt64 = 0
        var total: UInt64 = 0
        for core in 0 ..< Int(count) {
            let base = core * Int(CPU_STATE_MAX)
            func ticks(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[base + Int(state)])) }
            let active = ticks(CPU_STATE_USER) + ticks(CPU_STATE_SYSTEM) + ticks(CPU_STATE_NICE)
            busy += active
            total += active + ticks(CPU_STATE_IDLE)
        }

        defer { lastCPU = (busy, total) }
        guard let last = lastCPU, total > last.total, busy >= last.busy else { return nil }
        return min(1, Double(busy - last.busy) / Double(total - last.total))
    }

    // MARK: GPU

    static func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var highest: Double?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(
                service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? [String: Any] else { continue }
            let percent = (stats["Device Utilization %"] ?? stats["GPU Activity(%)"]) as? NSNumber
            if let percent {
                highest = max(highest ?? 0, min(1, percent.doubleValue / 100))
            }
        }
        return highest
    }

    // MARK: RAM

    /// Cách tính giống "Memory Used" của Activity Monitor: app + wired + nén.
    static func memoryUsage() -> MemoryUsage? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        var pageSize: vm_size_t = 0
        guard result == KERN_SUCCESS, host_page_size(host, &pageSize) == KERN_SUCCESS else { return nil }

        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = min(UInt64(stats.purgeable_count), internalPages)
        let pages = internalPages - purgeable + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return MemoryUsage(usedBytes: pages * UInt64(pageSize), totalBytes: ProcessInfo.processInfo.physicalMemory)
    }

    // MARK: Mạng

    private func sampleNetwork() -> NetworkRate? {
        guard let totals = Self.interfaceTotals() else { return nil }
        let now = NetworkCounters(received: totals.received, sent: totals.sent, time: .now)
        defer { lastNetwork = now }
        guard let last = lastNetwork else { return nil }
        let elapsed = last.time.duration(to: now.time) / .seconds(1)
        // Bộ đếm lùi khi một giao diện mạng biến mất: bỏ mẫu đó.
        guard elapsed > 0, now.received >= last.received, now.sent >= last.sent else { return nil }
        return NetworkRate(
            downBytesPerSecond: Double(now.received - last.received) / elapsed,
            upBytesPerSecond: Double(now.sent - last.sent) / elapsed
        )
    }

    /// Chỉ cộng các cổng vật lý `en*`. Lưu lượng VPN (`utun*`) vốn đã đi qua chúng.
    static func interfaceTotals() -> (received: UInt64, sent: UInt64)? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        length += 4096 // danh sách có thể dài ra giữa hai lần gọi
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, u_int(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil,
                       name[0] == CChar(UInt8(ascii: "e")), name[1] == CChar(UInt8(ascii: "n")) {
                        received += message.ifm_data.ifi_ibytes
                        sent += message.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (received, sent)
    }

    // MARK: Pin

    static func batteryStatus() -> BatteryStatus? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in sources {
            guard let details = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  details[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = details[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = details[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let charging = details[kIOPSIsChargingKey] as? Bool ?? false
            let minutes = details[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            return BatteryStatus(
                fraction: min(1, Double(current) / Double(maximum)),
                isCharging: charging,
                isPluggedIn: details[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue,
                minutesRemaining: minutes.flatMap { $0 > 0 ? $0 : nil }
            )
        }
        return nil
    }
}
