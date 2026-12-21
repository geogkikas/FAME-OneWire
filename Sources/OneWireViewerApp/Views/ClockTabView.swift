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

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("Info") {
                TimelineView(.periodic(from: .now, by: 1.0)) { context in
                    let diffSeconds = vm.deviceClock.map { Int(round(context.date.timeIntervalSince($0))) }
                    VStack(spacing: 0) {
                        HStack {
                            Text("Current Time")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(vm.deviceClock.map { Self.windowsClockFormatter.string(from: $0) } ?? "—")
                                .font(.system(.body, design: .monospaced))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)

                        Divider()

                        HStack {
                            Text("Difference from PC Time")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            Text(diffSeconds.map { "\(abs($0)) seconds\($0 < 0 ? " ahead" : "")" } ?? "—")
                                .font(.system(.body, design: .monospaced))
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
