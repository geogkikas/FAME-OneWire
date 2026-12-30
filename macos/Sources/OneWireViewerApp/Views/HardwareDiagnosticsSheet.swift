import os
import AppKit
import OneWireCore
import SwiftUI
import UniformTypeIdentifiers

private final class AtomicSkipFlag: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: false)
    func set(_ value: Bool) { lock.withLock { $0 = value } }
    func get() -> Bool { lock.withLock { $0 } }
}

struct HardwareDiagnosticsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var vm: OneWireViewModel

    @State private var mode: DiagnosticMode = .readOnly
    @State private var confirmErase = false
    @State private var isRunning = false
    @State private var countdownSeconds = 0
    @State private var skipWaitFlag = AtomicSkipFlag()
    @State private var checks: [DiagnosticCheck] = []
    @State private var report: DiagnosticReport?
    @State private var statusMessage: String?

    private var hasDataOrActiveMission: Bool {
        (vm.missionData?.status.sampleCount ?? 0) > 0 || (vm.missionData?.status.isMissionActive ?? false)
    }

    private var canRun: Bool {
        guard !isRunning, vm.selectedDS1923Driver != nil else { return false }
        if mode == .activeFull && hasDataOrActiveMission {
            return confirmErase
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hardware Diagnostics & Capture")
                        .font(.title3.weight(.semibold))
                    Text("Inspect raw registers, verify datasheet checks, and export a replayable report.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let rom = vm.selectedROM {
                    Text("\(vm.displayName(for: rom)) · \(rom.hexString)")
                        .font(.caption.monospaced())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.16), in: Capsule())
                }
            }

            Divider()

            // Mode Picker
            Picker("Diagnostic Mode", selection: $mode) {
                Text("Safe Read-Only Snapshot").tag(DiagnosticMode.readOnly)
                Text("Full Active Self-Test").tag(DiagnosticMode.activeFull)
            }
            .pickerStyle(.segmented)
            .disabled(isRunning)

            if mode == .activeFull {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Active Self-Test takes a read-only backup first, then runs Stop → Halt → Sync → Clear → Live Check → Start Mission → Readback → Stop & Halt.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if hasDataOrActiveMission {
                        Toggle("I understand Active Self-Test will erase stored readings on this sensor.", isOn: $confirmErase)
                            .font(.caption.weight(.medium))
                            .disabled(isRunning)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            }

            // Action Row
            HStack(spacing: 10) {
                Button {
                    Task { await executeDiagnostics() }
                } label: {
                    HStack(spacing: 6) {
                        if isRunning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "stethoscope")
                        }
                        Text(isRunning ? "Running Diagnostics…" : "Run Diagnostics")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canRun)

                if isRunning && countdownSeconds > 0 {
                    Button("Skip Wait (\(countdownSeconds)s)") {
                        skipWaitFlag.set(true)
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                if let msg = statusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            // Results Checklist
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if checks.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                            Text("Click Run Diagnostics to inspect the connected sensor.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        ForEach(checks) { check in
                            HStack(alignment: .top, spacing: 10) {
                                statusIcon(for: check.status)
                                    .frame(width: 16, alignment: .center)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(check.title)
                                            .font(.subheadline.weight(.medium))
                                        Spacer()
                                        Text("\(check.durationMs) ms")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    Text(check.detail)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(AppTheme.elevated(colorScheme), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
            .frame(minHeight: 220, maxHeight: 320)

            Divider()

            // Footer
            HStack(spacing: 10) {
                Button {
                    if let report {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(report.summaryText(), forType: .string)
                        statusMessage = "Copied summary to clipboard."
                    }
                } label: {
                    Label("Copy Summary", systemImage: "doc.on.doc")
                }
                .disabled(report == nil || isRunning)

                Button {
                    saveReport()
                } label: {
                    Label("Save Report (.json)…", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .disabled(report == nil || isRunning)

                Spacer()

                Button("Close") {
                    dismiss()
                }
                .disabled(isRunning)
            }
        }
        .padding(20)
        .frame(width: 660)
    }

    @ViewBuilder
    private func statusIcon(for status: DiagnosticCheckStatus) -> some View {
        switch status {
        case .pass:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warn:
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .fail:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .skipped:
            Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }

    private func executeDiagnostics() async {
        checks.removeAll()
        report = nil
        statusMessage = nil
        skipWaitFlag.set(false)
        countdownSeconds = 0
        isRunning = true

        let flag = skipWaitFlag
        let result = await vm.runDiagnostics(
            mode: mode,
            shouldSkipWait: { flag.get() },
            onProgress: { check in
                Task { @MainActor in
                    checks.append(check)
                }
            },
            onCountdown: { remaining in
                Task { @MainActor in
                    countdownSeconds = remaining
                }
            }
        )

        report = result
        countdownSeconds = 0
        isRunning = false
        if result == nil {
            statusMessage = "No supported logger selected."
        }
    }

    private func saveReport() {
        guard let report else { return }
        do {
            let json = try report.toPrettyJSON()
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            panel.nameFieldStringValue = "FAME_DIAG_\(report.detectedModel)_\(report.romHex)_\(stamp).json"
            if panel.runModal() == .OK, let url = panel.url {
                try json.write(to: url, atomically: true, encoding: .utf8)
                statusMessage = "Saved \(url.lastPathComponent)"
            }
        } catch {
            statusMessage = "Save failed: \(error.localizedDescription)"
        }
    }
}
