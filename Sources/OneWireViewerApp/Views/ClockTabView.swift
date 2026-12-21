import OneWireCore
import SwiftUI

struct ClockTabView: View {
    @ObservedObject var vm: OneWireViewModel

    private static let windowsClockFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "EEE MMM dd HH:mm:ss zzz yyyy"
        return df
    }()

    private func currentTimeText(now: Date) -> String {
        guard let clock = vm.displayedDeviceClock(at: now) else { return "—" }
        let formatted = Self.windowsClockFormatter.string(from: clock)
        return vm.isClockRunning ? formatted : "\(formatted) (Halted)"
    }

    private func differenceText(now: Date) -> String {
        guard vm.isClockRunning else { return "Clock Halted" }
        guard let clock = vm.displayedDeviceClock(at: now) else { return "—" }
        let diffSeconds = Int(round(now.timeIntervalSince(clock)))
        return "\(abs(diffSeconds)) seconds\(diffSeconds < 0 ? " ahead" : "")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("Info") {
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    VStack(spacing: 0) {
                        HStack {
                            Text("Clock Status")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            HStack(spacing: 6) {
                                Image(systemName: vm.isClockRunning ? "clock.fill" : "pause.circle.fill")
                                    .foregroundStyle(vm.isClockRunning ? .green : .orange)
                                Text(vm.isClockRunning ? "Running" : "Halted (Low-Power Mode)")
                                    .fontWeight(.medium)
                                    .foregroundStyle(vm.isClockRunning ? Color.primary : Color.orange)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)

                        Divider()

                        HStack {
                            Text("Current Time")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(currentTimeText(now: context.date))
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(vm.isClockRunning ? Color.primary : Color.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)

                        Divider()

                        HStack {
                            Text("Difference from PC Time")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(differenceText(now: context.date))
                                .font(.system(.body, design: .monospaced))
                                .foregroundStyle(vm.isClockRunning ? Color.primary : Color.orange)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }
            }

            GroupBox("Config") {
                HStack(spacing: 12) {
                    Spacer()
                    Button("Synchronize Clock to PC Time") {
                        Task { await vm.syncClock() }
                    }
                    .disabled(!vm.canSyncClock)
                    .help(vm.isMissionActive ? "Stop the active mission first — DS1923 clock registers are write-protected during a mission." : "Synchronize iButton clock to Mac time")
                    Button("Halt Real-Time Clock") {
                        Task { await vm.haltClock() }
                    }
                    .disabled(!vm.canHaltClock)
                    .help(vm.isMissionActive ? "Stop the active mission first — DS1923 clock registers are write-protected during a mission." : "Halt Real-Time Clock to save battery")
                    Spacer()
                }
                .padding(.vertical, 12)
            }

            Spacer()
        }
        .padding()
        .task(id: vm.selectedROM) {
            await vm.refreshClock(silent: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if vm.isClockRunning {
                    await vm.refreshClock(silent: true)
                }
            }
        }
    }
}

struct ClockBannerView: View {
    @ObservedObject var vm: OneWireViewModel

    private static let clockFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    private func driftText(now: Date) -> String {
        guard vm.isClockRunning else { return "Clock Halted" }
        guard let clock = vm.displayedDeviceClock(at: now) else { return "—" }
        let diff = Int(round(now.timeIntervalSince(clock)))
        return "Drift: \(diff >= 0 ? "+" : "")\(diff)s"
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: vm.isClockRunning ? "clock.fill" : "pause.circle.fill")
                        .foregroundStyle(vm.isClockRunning ? Color.green : Color.orange)
                    Text(vm.isClockRunning ? "RTC Running" : "RTC Halted")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(vm.isClockRunning ? Color.primary : Color.orange)
                }

                Divider().frame(height: 16)

                Text(vm.displayedDeviceClock(at: context.date).map { Self.clockFormatter.string(from: $0) } ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(vm.isClockRunning ? Color.primary : Color.secondary)

                Text(driftText(now: context.date))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(vm.isClockRunning ? Color.secondary : Color.orange)

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        Task { await vm.syncClock() }
                    } label: {
                        Label("Sync Clock", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(!vm.canSyncClock)
                    .help(vm.isMissionActive ? "Stop the active mission first — DS1923 clock registers are write-protected during a mission." : "Synchronize iButton clock to Mac time")

                    Button {
                        Task { await vm.haltClock() }
                    } label: {
                        Label("Halt Clock", systemImage: "pause.fill")
                    }
                    .disabled(!vm.canHaltClock)
                    .help(vm.isMissionActive ? "Stop the active mission first — DS1923 clock registers are write-protected during a mission." : "Halt Real-Time Clock to save battery")
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(.separator.opacity(0.45), lineWidth: 0.5)
            )
        }
        .task(id: vm.selectedROM) {
            if vm.deviceClock == nil {
                await vm.refreshClock(silent: true)
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if vm.isClockRunning {
                    await vm.refreshClock(silent: true)
                }
            }
        }
    }
}
