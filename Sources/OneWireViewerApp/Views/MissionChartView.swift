import Charts
import OneWireCore
import SwiftUI

struct MissionChartPoint: Identifiable {
    let id: Int
    let date: Date
    let value: Double
}

enum ChartTimeWindow: String, CaseIterable, Identifiable {
    case all = "All"
    case sevenDays = "7d"
    case twentyFourHours = "24h"
    case sixHours = "6h"

    var id: String { rawValue }

    var interval: TimeInterval? {
        switch self {
        case .all: return nil
        case .sevenDays: return 7 * 86_400
        case .twentyFourHours: return 86_400
        case .sixHours: return 6 * 3600
        }
    }
}

private let chartTooltipFormatter: DateFormatter = {
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return df
}()

private func filteredPoints(_ points: [MissionChartPoint], window: ChartTimeWindow) -> [MissionChartPoint] {
    guard let interval = window.interval, let lastDate = points.last?.date else {
        return points
    }
    let cutoff = lastDate.addingTimeInterval(-interval)
    return points.filter { $0.date >= cutoff }
}

private func nearestPoint(in points: [MissionChartPoint], to date: Date) -> MissionChartPoint? {
    guard !points.isEmpty else { return nil }
    var low = 0
    var high = points.count - 1
    while low < high {
        let mid = (low + high) / 2
        if points[mid].date < date {
            low = mid + 1
        } else {
            high = mid
        }
    }
    if low == 0 { return points[0] }
    let prev = points[low - 1]
    let curr = points[low]
    return abs(prev.date.timeIntervalSince(date)) <= abs(curr.date.timeIntervalSince(date)) ? prev : curr
}

struct MissionChartView: View {
    let title: String
    let yAxisLabel: String
    let unitSuffix: String
    let points: [MissionChartPoint]
    let lineColor: Color
    let onExportCSV: () -> Void
    let onExportCombinedCSV: () -> Void

    @State private var autoScaleToData: Bool = true
    @State private var timeWindow: ChartTimeWindow = .all
    @State private var hoveredDate: Date?

    private var visiblePoints: [MissionChartPoint] {
        filteredPoints(points, window: timeWindow)
    }

    private var hoveredPoint: MissionChartPoint? {
        guard let hoveredDate else { return nil }
        return nearestPoint(in: visiblePoints, to: hoveredDate)
    }

    private var yDomain: ClosedRange<Double> {
        guard autoScaleToData,
              let minVal = visiblePoints.map(\.value).min(),
              let maxVal = visiblePoints.map(\.value).max() else {
            return 0...100
        }
        let pad = max(0.5, (maxVal - minVal) * 0.1)
        return (minVal - pad)...(maxVal + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.headline)

                if let pt = hoveredPoint {
                    HStack(spacing: 6) {
                        Text(chartTooltipFormatter.string(from: pt.date))
                        Text("·")
                        Text(String(format: "%.2f %@", pt.value, unitSuffix))
                            .fontWeight(.semibold)
                            .foregroundStyle(lineColor)
                    }
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                }

                Spacer()

                Picker("Window", selection: $timeWindow) {
                    ForEach(ChartTimeWindow.allCases) { win in
                        Text(win.rawValue).tag(win)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)

                Toggle("Auto Y", isOn: $autoScaleToData)
                    .toggleStyle(.button)
                    .controlSize(.small)

                Button {
                    onExportCSV()
                } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .controlSize(.small)
                .fixedSize()
            }

            if visiblePoints.isEmpty {
                Spacer()
                ContentUnavailableView(
                    "No Data Points",
                    systemImage: "chart.xyaxis.line",
                    description: Text("No samples recorded for this channel.")
                )
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                let domain = yDomain
                Chart {
                    ForEach(visiblePoints) { pt in
                        AreaMark(
                            x: .value("Time", pt.date),
                            yStart: .value("Base", domain.lowerBound),
                            yEnd: .value(yAxisLabel, pt.value)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [lineColor.opacity(0.18), lineColor.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.linear)

                        LineMark(
                            x: .value("Time", pt.date),
                            y: .value(yAxisLabel, pt.value)
                        )
                        .foregroundStyle(lineColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                        .interpolationMethod(.linear)
                    }
                    if let pt = hoveredPoint {
                        RuleMark(x: .value("Hover", pt.date))
                            .foregroundStyle(.secondary.opacity(0.6))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        PointMark(x: .value("Hover", pt.date), y: .value(yAxisLabel, pt.value))
                            .foregroundStyle(lineColor)
                            .symbolSize(48)
                    }
                }
                .chartYScale(domain: domain)
                .chartYAxisLabel(yAxisLabel)
                .chartYAxis {
                    AxisMarks { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(.separator.opacity(0.4))
                        AxisValueLabel()
                    }
                }
                .chartXAxis {
                    AxisMarks { _ in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(.separator.opacity(0.35))
                        AxisValueLabel()
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geo in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    guard let plotFrame = proxy.plotFrame else { return }
                                    let origin = geo[plotFrame].origin
                                    let x = location.x - origin.x
                                    if let date: Date = proxy.value(atX: x) {
                                        hoveredDate = date
                                    }
                                case .ended:
                                    hoveredDate = nil
                                }
                            }
                    }
                }
                .padding(.vertical, 6)
                .contextMenu {
                    Button("Save data to .csv file...") { onExportCSV() }
                    Button("Export Combined Temp & RH CSV...") { onExportCombinedCSV() }
                    Divider()
                    Button(autoScaleToData ? "Reset Y-Axis Scale (0–100)" : "Rescale Graph to Data") {
                        autoScaleToData.toggle()
                    }
                }
            }
        }
        .padding(14)
    }
}

struct CombinedMissionChartView: View {
    let tempPoints: [MissionChartPoint]
    let rhPoints: [MissionChartPoint]
    let tempUnit: TemperatureUnit
    var isLoading: Bool = false

    @State private var timeWindow: ChartTimeWindow = .all
    @State private var hoveredDate: Date?

    private var visibleTemp: [MissionChartPoint] { filteredPoints(tempPoints, window: timeWindow) }
    private var visibleRH: [MissionChartPoint] { filteredPoints(rhPoints, window: timeWindow) }

    private var hoveredTemp: MissionChartPoint? {
        guard let hoveredDate else { return nil }
        return nearestPoint(in: visibleTemp, to: hoveredDate)
    }

    private var hoveredRH: MissionChartPoint? {
        guard let hoveredDate else { return nil }
        return nearestPoint(in: visibleRH, to: hoveredDate)
    }

    private func autoDomain(for points: [MissionChartPoint], fallback: ClosedRange<Double>) -> ClosedRange<Double> {
        guard let minVal = points.map(\.value).min(),
              let maxVal = points.map(\.value).max() else {
            return fallback
        }
        let pad = max(0.5, (maxVal - minVal) * 0.1)
        return (minVal - pad)...(maxVal + pad)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Temperature & Humidity")
                    .font(.headline)

                if let refDate = hoveredTemp?.date ?? hoveredRH?.date {
                    HStack(spacing: 6) {
                        Text(chartTooltipFormatter.string(from: refDate))
                        if let t = hoveredTemp {
                            Text("·")
                            Text(String(format: "%.2f %@", t.value, tempUnit.label))
                                .fontWeight(.semibold)
                                .foregroundStyle(.red)
                        }
                        if let h = hoveredRH {
                            Text("·")
                            Text(String(format: "%.2f %%RH", h.value))
                                .fontWeight(.semibold)
                                .foregroundStyle(.blue)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                }

                Spacer()

                Picker("Window", selection: $timeWindow) {
                    ForEach(ChartTimeWindow.allCases) { win in
                        Text(win.rawValue).tag(win)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
            }

            if visibleTemp.isEmpty && visibleRH.isEmpty {
                Spacer()
                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.regular)
                        Text("Downloading mission data…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    ContentUnavailableView(
                        "No Data Points",
                        systemImage: "chart.xyaxis.line",
                        description: Text("Click Refresh to download mission readings from the DS1923.")
                    )
                    .frame(maxWidth: .infinity)
                }
                Spacer()
            } else {
                VStack(spacing: 14) {
                    if !visibleTemp.isEmpty {
                        stackedChart(
                            points: visibleTemp,
                            hovered: hoveredTemp,
                            yLabel: "Temperature (\(tempUnit.label))",
                            color: .red,
                            domain: autoDomain(for: visibleTemp, fallback: 0...50)
                        )
                    }
                    if !visibleRH.isEmpty {
                        stackedChart(
                            points: visibleRH,
                            hovered: hoveredRH,
                            yLabel: "Humidity (%RH)",
                            color: .blue,
                            domain: autoDomain(for: visibleRH, fallback: 0...100)
                        )
                    }
                }
            }
        }
        .padding(14)
    }

    private func stackedChart(
        points: [MissionChartPoint],
        hovered: MissionChartPoint?,
        yLabel: String,
        color: Color,
        domain: ClosedRange<Double>
    ) -> some View {
        Chart {
            ForEach(points) { pt in
                AreaMark(
                    x: .value("Time", pt.date),
                    yStart: .value("Base", domain.lowerBound),
                    yEnd: .value(yLabel, pt.value)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [color.opacity(0.18), color.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .interpolationMethod(.linear)

                LineMark(
                    x: .value("Time", pt.date),
                    y: .value(yLabel, pt.value)
                )
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                .interpolationMethod(.linear)
            }
            if let pt = hovered {
                RuleMark(x: .value("Hover", pt.date))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                PointMark(x: .value("Hover", pt.date), y: .value(yLabel, pt.value))
                    .foregroundStyle(color)
                    .symbolSize(48)
            }
        }
        .chartYScale(domain: domain)
        .chartYAxisLabel(yLabel)
        .chartYAxis {
            AxisMarks { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(.separator.opacity(0.4))
                AxisValueLabel()
            }
        }
        .chartXAxis {
            AxisMarks { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    .foregroundStyle(.separator.opacity(0.35))
                AxisValueLabel()
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plotFrame = proxy.plotFrame else { return }
                            let origin = geo[plotFrame].origin
                            let x = location.x - origin.x
                            if let date: Date = proxy.value(atX: x) {
                                hoveredDate = date
                            }
                        case .ended:
                            hoveredDate = nil
                        }
                    }
            }
        }
    }
}
