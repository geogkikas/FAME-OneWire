import AppKit
import Charts
import OneWireCore
import SwiftUI

struct MissionChartPoint: Identifiable, Equatable {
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

enum ChartLayoutMode: String, CaseIterable, Identifiable {
    case overlay = "Overlay"
    case stacked = "Stacked"
    case tempOnly = "Temp"
    case rhOnly = "RH"

    var id: String { rawValue }
}

private func mapValue(_ value: Double, from src: ClosedRange<Double>, to dst: ClosedRange<Double>) -> Double {
    let srcSpan = src.upperBound - src.lowerBound
    guard srcSpan > 0 else { return (dst.lowerBound + dst.upperBound) / 2.0 }
    let t = (value - src.lowerBound) / srcSpan
    return dst.lowerBound + t * (dst.upperBound - dst.lowerBound)
}

private func evenAxisTicks(in domain: ClosedRange<Double>, count: Int = 5) -> [Double] {
    guard count >= 2 else { return [domain.lowerBound] }
    let step = (domain.upperBound - domain.lowerBound) / Double(count - 1)
    return (0..<count).map { domain.lowerBound + Double($0) * step }
}

private struct ChartCacheKey: Equatable {
    let timeWindow: ChartTimeWindow
    let showDewPoint: Bool
    let tempUnit: TemperatureUnit
    let tempCount: Int
    let rhCount: Int
    let dewCount: Int
    let tempChecksum: Double
    let rhChecksum: Double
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
    let dewPointPoints: [MissionChartPoint]
    let tempUnit: TemperatureUnit
    var tempAlarmLow: Double? = nil
    var tempAlarmHigh: Double? = nil
    var rhAlarmLow: Double? = nil
    var rhAlarmHigh: Double? = nil
    var isMissionActive: Bool = false
    var isLoading: Bool = false
    var canExport: Bool = false
    var onCopyImage: (() -> Void)? = nil
    var onExportTemp: (() -> Void)? = nil
    var onExportHum: (() -> Void)? = nil
    var onExportCombined: (() -> Void)? = nil
    var onExportTemplateXLSX: (() -> Void)? = nil

    @State private var timeWindow: ChartTimeWindow = .all
    @State private var layoutMode: ChartLayoutMode = .overlay
    @State private var showAlarms: Bool = true
    @State private var showDewPoint: Bool = false
    @State private var hoveredDate: Date?

    @State private var cachedTemp: [MissionChartPoint] = []
    @State private var cachedRH: [MissionChartPoint] = []
    @State private var cachedMappedRH: [MissionChartPoint] = []
    @State private var cachedDewPoint: [MissionChartPoint] = []
    @State private var cachedTempDomain: ClosedRange<Double> = 0...50
    @State private var cachedRHDomain: ClosedRange<Double> = 0...100
    @State private var cachedAxisTicks: [Double] = [0, 12.5, 25, 37.5, 50]

    private var hasAnyAlarms: Bool {
        tempAlarmLow != nil || tempAlarmHigh != nil || rhAlarmLow != nil || rhAlarmHigh != nil
    }

    private var cacheKey: ChartCacheKey {
        ChartCacheKey(
            timeWindow: timeWindow,
            showDewPoint: showDewPoint,
            tempUnit: tempUnit,
            tempCount: tempPoints.count,
            rhCount: rhPoints.count,
            dewCount: dewPointPoints.count,
            tempChecksum: tempPoints.reduce(0.0) { $0 + $1.value },
            rhChecksum: rhPoints.reduce(0.0) { $0 + $1.value }
        )
    }

    private var hoveredTemp: MissionChartPoint? {
        guard let hoveredDate else { return nil }
        return nearestPoint(in: cachedTemp, to: hoveredDate)
    }

    private var hoveredRH: MissionChartPoint? {
        guard let hoveredDate else { return nil }
        return nearestPoint(in: cachedRH, to: hoveredDate)
    }

    private var hoveredMappedRH: MissionChartPoint? {
        guard let hoveredDate else { return nil }
        return nearestPoint(in: cachedMappedRH, to: hoveredDate)
    }

    private var hoveredDewPoint: MissionChartPoint? {
        guard showDewPoint, let hoveredDate else { return nil }
        return nearestPoint(in: cachedDewPoint, to: hoveredDate)
    }

    private var bottomCursorStatsBar: some View {
        let tVals = cachedTemp.map(\.value)
        let hVals = cachedRH.map(\.value)
        let tMin = tVals.min()
        let tMax = tVals.max()
        let hMin = hVals.min()
        let hMax = hVals.max()

        return HStack(spacing: 12) {
            if let refDate = hoveredTemp?.date ?? hoveredRH?.date {
                Text("Cursor: \(chartTooltipFormatter.string(from: refDate))")
                    .foregroundStyle(.primary)
                if let t = hoveredTemp {
                    Text(String(format: "T %.2f %@", t.value, tempUnit.label))
                        .foregroundStyle(.red)
                }
                if let h = hoveredRH {
                    Text(String(format: "RH %.1f%%", h.value))
                        .foregroundStyle(.blue)
                }
                if let dp = hoveredDewPoint {
                    Text(String(format: "Dew %.1f %@", dp.value, tempUnit.label))
                        .foregroundStyle(.teal)
                }
            } else {
                if let lo = tMin, let hi = tMax {
                    Text(String(format: "Temp Min %.2f / Max %.2f %@", lo, hi, tempUnit.label))
                        .foregroundStyle(.secondary)
                }
                if let lo = hMin, let hi = hMax {
                    Text("/")
                        .foregroundStyle(.tertiary)
                    Text(String(format: "RH Min %.1f / Max %.1f%%", lo, hi))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Text("\(cachedTemp.count) pts")
                .foregroundStyle(.tertiary)
        }
        .font(.system(size: 11).monospacedDigit())
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.16))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 1)
        }
    }

    private func computeDomain(for points: [MissionChartPoint], extraPoints: [MissionChartPoint] = [], fallback: ClosedRange<Double>) -> ClosedRange<Double> {
        let primaryMin = points.map(\.value).min()
        let primaryMax = points.map(\.value).max()
        let extraMin = extraPoints.map(\.value).min()
        let extraMax = extraPoints.map(\.value).max()
        guard let minVal = [primaryMin, extraMin].compactMap({ $0 }).min(),
              let maxVal = [primaryMax, extraMax].compactMap({ $0 }).max() else {
            return fallback
        }
        let pad = max(0.5, (maxVal - minVal) * 0.1)
        return (minVal - pad)...(maxVal + pad)
    }

    private func recomputeCache() {
        let t = filteredPoints(tempPoints, window: timeWindow)
        let h = filteredPoints(rhPoints, window: timeWindow)
        let d = filteredPoints(dewPointPoints, window: timeWindow)
        let tDomain = computeDomain(
            for: t,
            extraPoints: showDewPoint ? d : [],
            fallback: 0...50
        )
        let hDomain = computeDomain(for: h, fallback: 0...100)

        cachedTemp = t
        cachedRH = h
        cachedDewPoint = d
        cachedTempDomain = tDomain
        cachedRHDomain = hDomain
        cachedMappedRH = h.map {
            MissionChartPoint(id: $0.id, date: $0.date, value: mapValue($0.value, from: hDomain, to: tDomain))
        }
        cachedAxisTicks = evenAxisTicks(in: tDomain, count: 5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Row 1: Title & Hover Readout
            HStack(spacing: 10) {
                Text(!rhPoints.isEmpty || tempPoints.isEmpty ? "Temperature & Humidity" : "Temperature")
                    .font(.subheadline.weight(.semibold))

                Spacer()

                if let refDate = hoveredTemp?.date ?? hoveredRH?.date {
                    HStack(spacing: 6) {
                        Text(chartTooltipFormatter.string(from: refDate))
                        if let t = hoveredTemp {
                            Text("·")
                            Text(String(format: "%.2f %@", t.value, tempUnit.label))
                                .fontWeight(.semibold)
                                .foregroundStyle(.red)
                        }
                        if let dp = hoveredDewPoint {
                            Text("·")
                            Text(String(format: "Dew %.1f %@", dp.value, tempUnit.label))
                                .fontWeight(.semibold)
                                .foregroundStyle(.teal)
                        }
                        if let h = hoveredRH {
                            Text("·")
                            Text(String(format: "%.2f %%RH", h.value))
                                .fontWeight(.semibold)
                                .foregroundStyle(.blue)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.regularMaterial, in: Capsule())
                } else {
                    Text("Hover chart to inspect values")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 24)

            // Row 2: Chart & Interval Controls
            HStack(spacing: 10) {
                if !cachedTemp.isEmpty && !cachedRH.isEmpty {
                    Picker("Layout", selection: $layoutMode) {
                        ForEach(ChartLayoutMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 235)
                }

                if hasAnyAlarms {
                    Toggle("Alarms", isOn: $showAlarms)
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .fixedSize()
                        .help("Show or hide configured alarm threshold lines")
                }

                if !dewPointPoints.isEmpty {
                    Toggle("Dew Pt", isOn: $showDewPoint)
                        .toggleStyle(.button)
                        .controlSize(.small)
                        .fixedSize()
                        .help("Overlay Dew Point on Temperature chart")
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

                if !cachedTemp.isEmpty || !cachedRH.isEmpty {
                    Button {
                        copyChartToClipboard()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "doc.on.doc")
                            Text("Copy")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help("Copy chart image to clipboard")

                    if onExportTemp != nil || onExportHum != nil || onExportCombined != nil || onExportTemplateXLSX != nil {
                        Menu {
                            if let onExportTemp {
                                Button("Export Temperature CSV…", action: onExportTemp)
                            }
                            if let onExportHum {
                                Button("Export Humidity CSV…", action: onExportHum)
                            }
                            if let onExportCombined {
                                Button("Export Combined CSV…", action: onExportCombined)
                            }
                            if let onExportTemplateXLSX {
                                Divider()
                                Button("Export Template Workbook (.xlsx)…", action: onExportTemplateXLSX)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "square.and.arrow.up")
                                Text("Export")
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                        .disabled(!canExport)
                        .help("Export mission readings to CSV or Template (.xlsx)")
                    }
                }
            }
            .controlSize(.small)
            .padding(.horizontal, 16)

            if cachedTemp.isEmpty && cachedRH.isEmpty {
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
                chartsStack(interactive: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }

            // Docked bottom cursor / statistics bar (Option 3 signature)
            if !cachedTemp.isEmpty || !cachedRH.isEmpty {
                bottomCursorStatsBar
            }
        }
        .padding(.top, 12)
        .onAppear {
            recomputeCache()
        }
        .onChange(of: cacheKey) { _, _ in
            recomputeCache()
        }
        .contextMenu {
            if !cachedTemp.isEmpty || !cachedRH.isEmpty {
                Button("Copy Chart Image") {
                    copyChartToClipboard()
                }
            }
        }
    }

    @ViewBuilder
    private func chartsStack(interactive: Bool) -> some View {
        if layoutMode == .overlay && !cachedTemp.isEmpty && !cachedRH.isEmpty {
            dualAxisChart(interactive: interactive)
        } else {
            VStack(spacing: 14) {
                if !cachedTemp.isEmpty && layoutMode != .rhOnly {
                    stackedChart(
                        points: cachedTemp,
                        secondaryPoints: showDewPoint ? cachedDewPoint : [],
                        secondaryLabel: "Dew Point",
                        secondaryColor: .teal,
                        hovered: interactive ? hoveredTemp : nil,
                        yLabel: "Temperature (\(tempUnit.label))",
                        color: .red,
                        domain: cachedTempDomain,
                        alarmLow: showAlarms ? tempAlarmLow : nil,
                        alarmHigh: showAlarms ? tempAlarmHigh : nil,
                        alarmUnit: tempUnit.label,
                        interactive: interactive
                    )
                }
                if !cachedRH.isEmpty && layoutMode != .tempOnly {
                    stackedChart(
                        points: cachedRH,
                        secondaryPoints: [],
                        secondaryLabel: "",
                        secondaryColor: .clear,
                        hovered: interactive ? hoveredRH : nil,
                        yLabel: "Humidity (%RH)",
                        color: .blue,
                        domain: cachedRHDomain,
                        alarmLow: showAlarms ? rhAlarmLow : nil,
                        alarmHigh: showAlarms ? rhAlarmHigh : nil,
                        alarmUnit: "%RH",
                        interactive: interactive
                    )
                }
            }
        }
    }

    private func dualAxisChart(interactive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                HStack(spacing: 5) {
                    Circle().fill(.red).frame(width: 7, height: 7)
                    Text("Temperature (\(tempUnit.label))")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                }

                if showDewPoint && !cachedDewPoint.isEmpty {
                    HStack(spacing: 5) {
                        Capsule().fill(.teal).frame(width: 12, height: 2)
                        Text("Dew Point (\(tempUnit.label))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.teal)
                    }
                }

                Spacer()

                HStack(spacing: 5) {
                    Circle().fill(.blue).frame(width: 7, height: 7)
                    Text("Humidity (%RH)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.blue)
                }
            }

            Chart {
                ForEach(cachedTemp) { pt in
                    LineMark(
                        x: .value("Time", pt.date),
                        y: .value("Value", pt.value),
                        series: .value("Series", "Temperature")
                    )
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineJoin: .round))
                    .interpolationMethod(.linear)
                }

                ForEach(cachedMappedRH) { pt in
                    LineMark(
                        x: .value("Time", pt.date),
                        y: .value("Value", pt.value),
                        series: .value("Series", "Humidity")
                    )
                    .foregroundStyle(.blue)
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineJoin: .round))
                    .interpolationMethod(.linear)
                }

                if showDewPoint && !cachedDewPoint.isEmpty {
                    ForEach(cachedDewPoint) { pt in
                        LineMark(
                            x: .value("Time", pt.date),
                            y: .value("Value", pt.value),
                            series: .value("Series", "Dew Point")
                        )
                        .foregroundStyle(.teal.opacity(0.85))
                        .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
                        .interpolationMethod(.linear)
                    }
                }

                if showAlarms {
                    if let low = tempAlarmLow, cachedTempDomain.contains(low) {
                        RuleMark(y: .value("Temp Low", low))
                            .foregroundStyle(.red.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1.1, dash: [5, 4]))
                    }
                    if let high = tempAlarmHigh, cachedTempDomain.contains(high) {
                        RuleMark(y: .value("Temp High", high))
                            .foregroundStyle(.red.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1.1, dash: [5, 4]))
                    }
                    if let low = rhAlarmLow, cachedRHDomain.contains(low) {
                        let mapped = mapValue(low, from: cachedRHDomain, to: cachedTempDomain)
                        RuleMark(y: .value("RH Low", mapped))
                            .foregroundStyle(.blue.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1.1, dash: [5, 4]))
                    }
                    if let high = rhAlarmHigh, cachedRHDomain.contains(high) {
                        let mapped = mapValue(high, from: cachedRHDomain, to: cachedTempDomain)
                        RuleMark(y: .value("RH High", mapped))
                            .foregroundStyle(.blue.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 1.1, dash: [5, 4]))
                    }
                }

                if interactive, let refDate = hoveredTemp?.date ?? hoveredMappedRH?.date {
                    RuleMark(x: .value("Hover", refDate))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))

                    if let t = hoveredTemp {
                        PointMark(x: .value("Hover", t.date), y: .value("Value", t.value))
                            .foregroundStyle(.red)
                            .symbolSize(48)
                    }
                    if let h = hoveredMappedRH {
                        PointMark(x: .value("Hover", h.date), y: .value("Value", h.value))
                            .foregroundStyle(.blue)
                            .symbolSize(48)
                    }
                    if showDewPoint, let dp = hoveredDewPoint {
                        PointMark(x: .value("Hover", dp.date), y: .value("Value", dp.value))
                            .foregroundStyle(.teal)
                            .symbolSize(40)
                    }
                }
            }
            .chartYScale(domain: cachedTempDomain)
            .chartYAxis {
                AxisMarks(position: .leading, values: cachedAxisTicks) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(.separator.opacity(0.4))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(String(format: "%.1f", v))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.red.opacity(0.9))
                        }
                    }
                }
                AxisMarks(position: .trailing, values: cachedAxisTicks) { value in
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            let rhVal = mapValue(v, from: cachedTempDomain, to: cachedRHDomain)
                            Text(String(format: "%.0f%%", rhVal))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.blue.opacity(0.9))
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(.separator.opacity(0.35))
                    AxisValueLabel()
                }
            }
            .chartPlotStyle { plotArea in
                plotArea.clipped()
            }
            .padding(.top, 4)
            .chartOverlay { proxy in
                if interactive {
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
    }

    @MainActor
    private func copyChartToClipboard() {
        let snapshotView = VStack(alignment: .leading, spacing: 10) {
            Text(!rhPoints.isEmpty || tempPoints.isEmpty ? "FAME OneWire — Temperature & Humidity" : "FAME OneWire — Temperature")
                .font(.headline)
            chartsStack(interactive: false)
        }
        .padding(20)
        .frame(width: 960, height: 560)
        .background(Color(nsColor: .windowBackgroundColor))

        let renderer = ImageRenderer(content: snapshotView)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(pngData, forType: .png)
        onCopyImage?()
    }

    private func stackedChart(
        points: [MissionChartPoint],
        secondaryPoints: [MissionChartPoint],
        secondaryLabel: String,
        secondaryColor: Color,
        hovered: MissionChartPoint?,
        yLabel: String,
        color: Color,
        domain: ClosedRange<Double>,
        alarmLow: Double?,
        alarmHigh: Double?,
        alarmUnit: String,
        interactive: Bool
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

            if !secondaryPoints.isEmpty {
                ForEach(secondaryPoints) { pt in
                    LineMark(
                        x: .value("Time", pt.date),
                        y: .value(secondaryLabel, pt.value),
                        series: .value("Series", secondaryLabel)
                    )
                    .foregroundStyle(secondaryColor.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
                    .interpolationMethod(.linear)
                }
            }

            if let low = alarmLow, domain.contains(low) {
                RuleMark(y: .value("Low Alarm", low))
                    .foregroundStyle(.orange.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text(String(format: "Low %.0f %@", low, alarmUnit))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 4)
                    }
            }

            if let high = alarmHigh, domain.contains(high) {
                RuleMark(y: .value("High Alarm", high))
                    .foregroundStyle(.orange.opacity(0.75))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text(String(format: "High %.0f %@", high, alarmUnit))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 4)
                    }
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
        .clipped()
        .chartOverlay { proxy in
            if interactive {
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
}
