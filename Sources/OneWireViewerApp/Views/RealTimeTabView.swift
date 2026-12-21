import OneWireCore
import SwiftUI

struct RealTimeTabView: View {
    @ObservedObject var vm: OneWireViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if vm.missionData?.status.isMissionActive == true {
                Label(
                    "Forced temperature/humidity conversions are disabled while a mission is active.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
                .padding()
                .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            HStack(spacing: 12) {
                Button("Read Temperature & Humidity Now") {
                    Task { await vm.performForcedConversion() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isBusy || vm.missionData?.status.isMissionActive == true)

                Picker("Units", selection: $vm.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                        Text(unit.label).tag(unit)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 110)
            }

            if let reading = vm.realTimeReading {
                HStack(spacing: 20) {
                    GroupBox("Temperature") {
                        Text(String(format: "%.3f %@", vm.temperatureUnit.convert(fromCelsius: reading.temperatureC), vm.temperatureUnit.label))
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .padding()
                    }
                    GroupBox("Relative Humidity") {
                        Text(String(format: "%.2f %%RH", reading.humidityPercent))
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .padding()
                    }
                }
                Text("Measured at \(reading.timestamp.formatted(date: .abbreviated, time: .standard))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ContentUnavailableView(
                    "No Live Reading Yet",
                    systemImage: "thermometer.and.liquid.waves",
                    description: Text("Click 'Read Temperature & Humidity Now' to force an on-demand conversion.")
                )
            }

            Spacer()
        }
        .padding()
    }
}
