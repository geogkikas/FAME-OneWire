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

    private func currentTimeText() -> String {
        guard let clock = vm.deviceClock else { return "—" }
        let formatted = Self.windowsClockFormatter.string(from: clock)
        return vm.isClockRunning ? formatted : "\(formatted) (Halted)"
    }

    private func differenceText(now: Date) -> String {
        guard vm.isClockRunning else { return "Clock Halted" }
        guard let clock = vm.deviceClock else { return "—" }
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
                            Text(currentTimeText())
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
                    Button("Halt Real-Time Clock") {
                        Task { await vm.haltClock() }
                    }
                    .disabled(!vm.isClockRunning)
                    Spacer()
                }
                .padding(.vertical, 12)
                .disabled(vm.isBusy)
            }

            Spacer()
        }
        .padding()
        .task(id: vm.selectedROM) {
            while !Task.isCancelled {
                if !vm.isBusy {
                    await vm.refreshClock()
                }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}
