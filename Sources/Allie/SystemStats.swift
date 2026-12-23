import Darwin
import Foundation
import SwiftUI
import UserNotifications

/// Reads CPU, memory, disk, battery, and network use.
final class SystemSampler {
    static let shared = SystemSampler()

    struct Reading: Equatable {
        var cpu: Double = 0             // 0...1 across all cores
        var memory: Double = 0          // used / installed
        var memoryUsedGB: Double = 0
        var memoryTotalGB: Double = 0
        var disk: Double = 0            // used / capacity of startup disk
        var battery: Double?            // 0...1, nil without a battery
        var networkKBps: Double = 0     // combined RX+TX KB/s
        var cpuHistory: [Double] = []
        var memoryHistory: [Double] = []
    }

    private var previousTicks: [UInt64]?
    private var previousNetBytes: UInt64?
    private var lastDate: Date?
    private var last = Reading()
    private var cpuHistory: [Double] = Array(repeating: 0, count: 24)
    private var memoryHistory: [Double] = Array(repeating: 0, count: 24)
    private var lastOverheatAlert: Date = .distantPast
    private var lastDiskDate: Date = .distantPast
    private var cachedDisk: Double = 0

    func reading(at date: Date) -> Reading {
        if date == lastDate { return last }
        let dt = lastDate.map { max(0.5, date.timeIntervalSince($0)) } ?? 2.0
        lastDate = date

        let c = cpu()
        let (m, usedGB, totalGB) = memory()
        let d: Double
        if date.timeIntervalSince(lastDiskDate) >= 30 || lastDiskDate == .distantPast {
            d = disk()
            cachedDisk = d
            lastDiskDate = date
        } else {
            d = cachedDisk
        }
        let b = BatteryMonitor.read().map { Double($0.level) / 100 }
        let net = networkKBps(dt: dt)

        cpuHistory.removeFirst()
        cpuHistory.append(c)
        memoryHistory.removeFirst()
        memoryHistory.append(m)

        last = Reading(
            cpu: c,
            memory: m,
            memoryUsedGB: usedGB,
            memoryTotalGB: totalGB,
            disk: d,
            battery: b,
            networkKBps: net,
            cpuHistory: cpuHistory,
            memoryHistory: memoryHistory
        )

        checkCPUOverheat(cpu: c, at: date)
        return last
    }

    private func checkCPUOverheat(cpu: Double, at date: Date) {
        let settings = AppSettings.shared.systemStatusSettings
        guard settings.cpuOverheatAlert else { return }
        let percent = cpu * 100
        guard percent >= settings.cpuThresholdPercent else { return }
        guard date.timeIntervalSince(lastOverheatAlert) > 120 else { return }
        lastOverheatAlert = date

        let content = UNMutableNotificationContent()
        content.title = "Mac is busy"
        content.body = "CPU usage is at \(Int(percent.rounded()))%."
        content.sound = .default
        let req = UNNotificationRequest(identifier: "allie.cpu.overheat", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    private func cpu() -> Double {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return last.cpu }
        let ticks = [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3].map(UInt64.init)
        defer { previousTicks = ticks }
        guard let previous = previousTicks else { return 0 }
        let delta = zip(ticks, previous).map { $0 &- $1 }
        let total = delta.reduce(0, +)
        guard total > 0 else { return last.cpu }
        let idle = delta[Int(CPU_STATE_IDLE)]
        return Double(total - idle) / Double(total)
    }

    private func memory() -> (Double, Double, Double) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let totalGB = totalBytes / 1_073_741_824
        guard result == KERN_SUCCESS else { return (last.memory, last.memoryUsedGB, totalGB) }
        let page = UInt64(vm_kernel_page_size)
        let appPages = UInt64(stats.internal_page_count) - UInt64(min(stats.purgeable_count, stats.internal_page_count))
        let usedBytes = Double((appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page)
        let usedGB = usedBytes / 1_073_741_824
        return (min(usedBytes / totalBytes, 1), usedGB, totalGB)
    }

    private func disk() -> Double {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: keys),
              let total = values.volumeTotalCapacity, total > 0,
              let available = values.volumeAvailableCapacityForImportantUsage else { return last.disk }
        return min(max(1 - Double(available) / Double(total), 0), 1)
    }

    private func networkKBps(dt: TimeInterval) -> Double {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0, let first = addrs else { return 0 }
        defer { freeifaddrs(addrs) }
        var totalBytes: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            if let data = current.pointee.ifa_data,
               current.pointee.ifa_addr.pointee.sa_family == UInt8(AF_LINK) {
                let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                totalBytes &+= UInt64(ifData.ifi_ibytes) &+ UInt64(ifData.ifi_obytes)
            }
            ptr = current.pointee.ifa_next
        }
        defer { previousNetBytes = totalBytes }
        guard let prev = previousNetBytes, totalBytes >= prev else { return 0 }
        return Double(totalBytes - prev) / 1024.0 / dt
    }
}

/// System Status page: Minimal (CPU + RAM rings & sparklines) or Detailed (CPU hero + 6 gauges).
struct SystemSection: View {
    private let amber = Color(red: 0xF5 / 255, green: 0xA6 / 255, blue: 0x23 / 255)
    private let warmWhite = Color(red: 0xF7 / 255, green: 0xF3 / 255, blue: 0xEC / 255)
    @Environment(\.islandPageActive) private var isPageActive

    var body: some View {
        let look = AppSettings.shared.systemStatusSettings.look
        Group {
            if isPageActive {
                TimelineView(.periodic(from: .now, by: 2)) { context in
                    let reading = SystemSampler.shared.reading(at: context.date)
                    if look == .minimal {
                        minimalView(reading: reading)
                    } else {
                        detailedView(reading: reading)
                    }
                }
            } else {
                let reading = SystemSampler.shared.reading(at: .now)
                if look == .minimal {
                    minimalView(reading: reading)
                } else {
                    detailedView(reading: reading)
                }
            }
        }
    }

    private func minimalView(reading: SystemSampler.Reading) -> some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                Text("CPU")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 0.56, green: 0.62, blue: 0.98))
                HStack(spacing: 12) {
                    RingGauge(symbol: "cpu", value: reading.cpu, tint: Color(red: 0.56, green: 0.62, blue: 0.98), size: 42, lineWidth: 5)
                    Text("\(Int((reading.cpu * 100).rounded()))%")
                        .font(.system(size: 24, weight: .bold).monospacedDigit())
                        .foregroundStyle(warmWhite)
                }
                Sparkline(values: reading.cpuHistory, tint: Color(red: 0.56, green: 0.62, blue: 0.98))
                    .frame(height: 18)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 8) {
                Text("RAM")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color(red: 0.30, green: 0.85, blue: 0.68))
                HStack(spacing: 12) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(Int((reading.memory * 100).rounded()))%")
                            .font(.system(size: 24, weight: .bold).monospacedDigit())
                            .foregroundStyle(warmWhite)
                        Text(String(format: "%.1f / %.0f GB", reading.memoryUsedGB, reading.memoryTotalGB))
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(warmWhite.opacity(0.55))
                    }
                    RingGauge(symbol: "memorychip", value: reading.memory, tint: Color(red: 0.30, green: 0.85, blue: 0.68), size: 42, lineWidth: 5)
                }
                Sparkline(values: reading.memoryHistory, tint: Color(red: 0.30, green: 0.85, blue: 0.68))
                    .frame(height: 18)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private func detailedView(reading: SystemSampler.Reading) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                RingGauge(symbol: "cpu", value: reading.cpu, tint: Color(red: 0.56, green: 0.62, blue: 0.98), size: 36, lineWidth: 4.5)
                Sparkline(values: reading.cpuHistory, tint: Color(red: 0.56, green: 0.62, blue: 0.98))
                    .frame(height: 22)
                Text("\(Int((reading.cpu * 100).rounded()))%")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(warmWhite)
            }

            HStack(spacing: 0) {
                SmallGauge(label: "\(Int((reading.memory * 100).rounded()))%", symbol: "memorychip", value: reading.memory, tint: Color(red: 0.30, green: 0.85, blue: 0.68))
                SmallGauge(label: "\(Int((reading.disk * 100).rounded()))%", symbol: "internaldrive", value: reading.disk, tint: amber)
                if let battery = reading.battery {
                    SmallGauge(label: "\(Int((battery * 100).rounded()))%", symbol: "battery.100", value: battery, tint: battery <= 0.2 ? .red : .green)
                }
                let netLabel = reading.networkKBps >= 1024
                    ? String(format: "%.1fM", reading.networkKBps / 1024)
                    : "\(Int(reading.networkKBps.rounded()))K"
                SmallGauge(label: netLabel, symbol: "arrow.up.arrow.down", value: min(reading.networkKBps / 2048, 1), tint: .cyan)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private struct RingGauge: View {
        let symbol: String
        let value: Double
        let tint: Color
        let size: CGFloat
        let lineWidth: CGFloat

        var body: some View {
            ZStack {
                Circle().stroke(tint.opacity(0.20), lineWidth: lineWidth)
                Circle()
                    .trim(from: 0, to: max(value, 0.02))
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol)
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: size, height: size)
            .animation(.smooth(duration: 0.5), value: value)
        }
    }

    private struct SmallGauge: View {
        let label: String
        let symbol: String
        let value: Double
        let tint: Color

        var body: some View {
            VStack(spacing: 4) {
                Text(label)
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color(red: 0xF7 / 255, green: 0xF3 / 255, blue: 0xEC / 255))
                RingGauge(symbol: symbol, value: value, tint: tint, size: 30, lineWidth: 3.5)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private struct Sparkline: View {
        let values: [Double]
        let tint: Color

        var body: some View {
            GeometryReader { geo in
                let maxV = max(values.max() ?? 1, 0.05)
                Path { path in
                    guard values.count > 1 else { return }
                    for (idx, v) in values.enumerated() {
                        let x = geo.size.width * CGFloat(idx) / CGFloat(values.count - 1)
                        let y = geo.size.height * (1 - CGFloat(v / maxV))
                        if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
