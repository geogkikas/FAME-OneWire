import OneWireCore
import SwiftUI

struct ClockTabView: View {
    @ObservedObject var vm: OneWireViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("DS1923 Real-Time Clock (RTC)") {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("iButton RTC Time:")
                            .foregroundStyle(.secondary)
                        Text(vm.deviceClock?.formatted(date: .abbreviated, time: .standard) ?? "—")
                            .font(.system(.body, design: .monospaced))
                    }
                    GridRow {
                        Text("Mac System Time:")
                            .foregroundStyle(.secondary)
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            Text(context.date.formatted(date: .abbreviated, time: .standard))
                                .font(.system(.body, design: .monospaced))
                        }
                    }
                    GridRow {
                        Text("Oscillator (EOSC):")
                            .foregroundStyle(.secondary)
                        Text(vm.missionData?.status.isOscillatorEnabled == true ? "Running" : "Halted (Battery Saver)")
                            .foregroundStyle(vm.missionData?.status.isOscillatorEnabled == true ? .green : .orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }

            HStack(spacing: 12) {
                Button("Refresh Clock") {
                    Task { await vm.refreshClock() }
                }
                Button("Synchronize Clock to Mac Time") {
                    Task { await vm.syncClock() }
                }
                .buttonStyle(.borderedProminent)
                Button("Halt Real-Time Clock") {
                    Task { await vm.haltClock() }
                }
                .tint(.orange)
            }
            .disabled(vm.isBusy)

            Text("Tip: After disabling a completed mission and exporting your CSV, halting the Real-Time Clock minimizes battery consumption during storage.")
                .font(.caption)
                .foregroundStyle(.secondary)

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
