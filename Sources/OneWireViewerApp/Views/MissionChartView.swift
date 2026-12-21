import Charts
import OneWireCore
import SwiftUI

struct MissionChartPoint: Identifiable {
    let id: Int
    let date: Date
    let value: Double
}

struct MissionChartView: View {
    let title: String
    let yAxisLabel: String
    let points: [MissionChartPoint]
    let lineColor: Color
    let onExportCSV: () -> Void
    let onExportCombinedCSV: () -> Void

    @State private var autoScaleToData: Bool = true

    private var yDomain: ClosedRange<Double> {
        guard autoScaleToData,
              let minVal = points.map(\.value).min(),
              let maxVal = points.map(\.value).max() else {
            return 0...100
        }
        let pad = max(0.5, (maxVal - minVal) * 0.1)
        return (minVal - pad)...(maxVal + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer()
                Text("Right-click graph to export CSV or rescale")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if points.isEmpty {
                ContentUnavailableView(
                    "No Data Points",
                    systemImage: "chart.xyaxis.line",
                    description: Text("No samples recorded for this channel.")
                )
            } else {
                Chart(points) { pt in
                    LineMark(
                        x: .value("Time", pt.date),
                        y: .value(yAxisLabel, pt.value)
                    )
                    .foregroundStyle(lineColor)
                    .interpolationMethod(.linear)
                }
                .chartYScale(domain: yDomain)
                .chartYAxisLabel(yAxisLabel)
                .chartXAxisLabel("Date / Time")
                .padding(.vertical, 8)
                .contextMenu {
                    Button("Save data to .csv file...") {
                        onExportCSV()
                    }
                    Button("Export Combined Temp & RH CSV...") {
                        onExportCombinedCSV()
                    }
                    Divider()
                    Button(autoScaleToData ? "Reset Y-Axis Scale (0–100)" : "Rescale Graph to Data") {
                        autoScaleToData.toggle()
                    }
                }
            }
        }
        .padding()
    }
}
