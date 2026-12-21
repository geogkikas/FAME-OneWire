import Charts
import OneWireCore
import SwiftUI

struct RealTimeTemperatureTabView: View {
    @ObservedObject var vm: OneWireViewModel
    @State private var resolution: DS1923Resolution = .high11Or12Bit
    @State private var autoScale = false

    private var latestDisplayValue: Double? {
        guard let c = vm.liveTempHistory.last?.value else { return nil }
        return vm.temperatureUnit.convert(fromCelsius: c)
    }

    private var chartPoints: [MissionChartPoint] {
        vm.liveTempHistory.map {
            MissionChartPoint(id: $0.id, date: $0.date, value: vm.temperatureUnit.convert(fromCelsius: $0.value))
        }
    }

    private var yDomain: ClosedRange<Double> {
        if autoScale, let minV = chartPoints.map(\.value).min(), let maxV = chartPoints.map(\.value).max() {
            let pad = max(0.5, (maxV - minV) * 0.1)
            return (minV - pad)...(maxV + pad)
        }
        return vm.temperatureUnit == .celsius ? (-35)...80 : (-31)...176
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GroupBox("Info") {
                VStack(spacing: 0) {
                    HStack {
                        Text("Temperature")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Text(latestDisplayValue.map { String(format: "%.2f %@", $0, vm.temperatureUnit.label) } ?? "")
                            .font(.system(.body, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 5)
                    Divider()
                    HStack {
                        Text("Units")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        HStack(spacing: 12) {
                            Toggle("Fahrenheit", isOn: Binding(
                                get: { vm.temperatureUnit == .fahrenheit },
                                set: { if $0 { vm.temperatureUnit = .fahrenheit } }
                            ))
                            Toggle("Celsius", isOn: Binding(
                                get: { vm.temperatureUnit == .celsius },
                                set: { if $0 { vm.temperatureUnit = .celsius } }
                            ))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 5)
                    Divider()
                    HStack {
                        Text("Resolution")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        Picker("", selection: $resolution) {
                            Text("0.5").tag(DS1923Resolution.low8Bit)
                            Text("0.0625").tag(DS1923Resolution.high11Or12Bit)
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
                        Chart(chartPoints) { pt in
                            LineMark(x: .value("Time", pt.date), y: .value("Temp", pt.value))
                                .foregroundStyle(.red)
                        }
                        .chartYScale(domain: yDomain)
                        .padding(6)
                        .contextMenu {
                            Button("Read Temperature Now") {
                                Task { await vm.pollRealTimeTemperature() }
                            }
                            Button(autoScale ? "Default Scale (-35..80)" : "Rescale Graph to Data") {
                                autoScale.toggle()
                            }
                            Divider()
                            Button("Clear Graph") {
                                vm.liveTempHistory.removeAll()
                            }
                        }

                        Text("Right-Click on Graph for more options")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                    }
                }

                VerticalGaugeView(
                    title: "Thermometer",
                    value: latestDisplayValue,
                    range: vm.temperatureUnit == .celsius ? (-40)...85 : (-40)...185,
                    tickCount: 14
                )
            }
        }
        .padding(10)
        .task(id: vm.selectedROM) {
            while !Task.isCancelled {
                if !vm.isBusy {
                    await vm.pollRealTimeTemperature()
                }
                let ns = UInt64(max(2.0, vm.pollingIntervalSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
            }
        }
    }
}
