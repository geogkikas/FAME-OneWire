import Charts
import OneWireCore
import SwiftUI

struct RealTimeHumidityTabView: View {
    @ObservedObject var vm: OneWireViewModel
    @State private var resolution: DS1923Resolution = .low8Bit
    @State private var autoScale = false

    private var latestRH: Double? {
        vm.liveHumidityHistory.last?.value
    }

    private var yDomain: ClosedRange<Double> {
        if autoScale, let minV = vm.liveHumidityHistory.map(\.value).min(), let maxV = vm.liveHumidityHistory.map(\.value).max() {
            let pad = max(1.0, (maxV - minV) * 0.1)
            return (minV - pad)...(maxV + pad)
        }
        return 0...100
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("Info") {
                VStack(spacing: 0) {
                    HStack {
                        Text("Humidity (uncorrected for temperature)")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text(latestRH.map { String(format: "%.2f %%RH", $0) } ?? "")
                            .font(.system(.body, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 5)
                    Divider()
                    HStack {
                        Text("Resolution")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Picker("", selection: $resolution) {
                            Text("0.6").tag(DS1923Resolution.low8Bit)
                            Text("0.04").tag(DS1923Resolution.high11Or12Bit)
                        }
                        .labelsHidden()
                        .frame(width: 90, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 5)
                }
                .padding(.horizontal, 8)
            }

            HStack(spacing: 10) {
                GroupBox("Graph") {
                    VStack(alignment: .leading, spacing: 4) {
                        Chart(vm.liveHumidityHistory) { pt in
                            LineMark(x: .value("Time", pt.date), y: .value("RH", pt.value))
                                .foregroundStyle(.blue)
                        }
                        .chartYScale(domain: yDomain)
                        .padding(6)
                        .contextMenu {
                            Button("Read Humidity Now") {
                                Task { await vm.pollRealTimeHumidity() }
                            }
                            Button(autoScale ? "Default Scale (0..100)" : "Rescale Graph to Data") {
                                autoScale.toggle()
                            }
                            Divider()
                            Button("Clear Graph") {
                                vm.liveHumidityHistory.removeAll()
                            }
                        }

                        Text("Right-Click on Graph for more options")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                    }
                }

                VerticalGaugeView(
                    title: "Humidity",
                    value: latestRH,
                    range: 0...100,
                    tickCount: 14
                )
            }
        }
        .padding(10)
        .task(id: vm.selectedROM) {
            while !Task.isCancelled {
                if !vm.isBusy {
                    await vm.pollRealTimeHumidity()
                }
                let ns = UInt64(max(2.0, vm.pollingIntervalSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
            }
        }
    }
}
