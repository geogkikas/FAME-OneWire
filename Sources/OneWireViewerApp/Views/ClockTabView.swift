import OneWireCore
import SwiftUI

struct ClockTabView: View {
    @Bindable var vm: OneWireViewModel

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

struct ClockControlBar: View {
    @Bindable var vm: OneWireViewModel

    private static let clockFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    private func driftInfo(now: Date) -> (text: String, isWarning: Bool)? {
        guard vm.isClockRunning, let clock = vm.displayedDeviceClock(at: now) else { return nil }
        let diff = Int(round(now.timeIntervalSince(clock)))
        return ("\(diff >= 0 ? "+" : "")\(diff)s", abs(diff) > 5)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { context in
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: vm.isClockRunning ? "clock.fill" : "pause.circle.fill")
                        .foregroundStyle(vm.isClockRunning ? Color.green : Color.orange)
                    Text(vm.isClockRunning ? "RTC Running" : "RTC Halted")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(vm.isClockRunning ? Color.primary : Color.orange)
                }

                Divider()
                    .frame(height: 14)

                if vm.isClockRunning {
                    HStack(spacing: 6) {
                        Text("DS1923:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(vm.displayedDeviceClock(at: context.date).map { Self.clockFormatter.string(from: $0) } ?? "—")
                            .font(.callout.monospacedDigit().weight(.medium))
                            .foregroundStyle(.primary)
                    }

                    Divider()
                        .frame(height: 14)

                    let drift = driftInfo(now: context.date)
                    HStack(spacing: 5) {
                        Text("Drift:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(drift?.text ?? "—")
                            .font(.callout.monospacedDigit().weight(.medium))
                            .foregroundStyle(drift?.isWarning == true ? Color.orange : Color.secondary)
                    }
                } else {
                    Text("Low-Power Mode (oscillator off to save battery)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 12)

                if vm.isMissionActive {
                    Label("Clock locked while logging", systemImage: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help("DS1923 clock registers are hardware write-protected during an active mission (datasheet p. 28).")
                } else {
                    HStack(spacing: 8) {
                        Button {
                            Task { await vm.syncClock() }
                        } label: {
                            Label("Sync to Mac", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!vm.canSyncClock)
                        .fixedSize()
                        .help("Synchronize DS1923 RTC to Mac system time")

                        if vm.isClockRunning {
                            Button {
                                Task { await vm.haltClock() }
                            } label: {
                                Label("Halt Clock", systemImage: "pause.fill")
                            }
                            .buttonStyle(.bordered)
                            .tint(.orange)
                            .controlSize(.small)
                            .disabled(!vm.canHaltClock)
                            .fixedSize()
                            .help("Halt Real-Time Clock to preserve battery life")
                        }
                    }
                }
            }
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
