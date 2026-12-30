import OneWireCore
import SwiftUI

struct OnboardingSetupView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var vm: OneWireViewModel
    let adapterROM: ROMAddress?

    private var isAdapterConnected: Bool { adapterROM != nil }

    var body: some View {
        VStack {
            Spacer()

            VStack(spacing: 22) {
                VStack(spacing: 6) {
                    Text("Connect Your iButton Logger")
                        .font(.title2.weight(.semibold))
                    Text("Follow the two steps below to start reading and configuring sensors.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 14) {
                    step1Card
                    connectorBadge
                    step2Card
                }

                HStack(spacing: 10) {
                    if !isAdapterConnected {
                        Button {
                            Task { await vm.reconnectTransport() }
                        } label: {
                            Label("Retry Connection", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)
                    }

                    #if DEBUG
                    if !vm.isSimulatorMode {
                        Button("Enable Simulator Mode") {
                            vm.isSimulatorMode = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.regular)
                    }
                    #endif
                }
            }
            .frame(maxWidth: 920)
            .padding(24)
            .animation(AppTheme.fluidSpring(reduceMotion: reduceMotion, duration: 0.36), value: isAdapterConnected)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var step1Card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if isAdapterConnected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(.green)
                } else {
                    Text("1")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Color.accentColor, in: Circle())
                }

                Text(isAdapterConnected ? "USB Reader Connected" : "Connect USB Reader")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer()

                statusPill(
                    text: isAdapterConnected ? "Connected" : "Active",
                    color: isAdapterConnected ? .green : .accentColor
                )
            }

            OnboardingArtworkView(
                kind: .connectUSBReader,
                mode: isAdapterConnected ? .seated : .animating
            )
            .accessibilityHidden(true)

            HStack(spacing: 6) {
                if let rom = adapterROM {
                    Circle()
                        .fill(.green)
                        .frame(width: 7, height: 7)
                    Text("Adapter ID: \(rom.hexString)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Listening for DS9490R# USB adapter…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(height: 20)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(AppTheme.card(colorScheme), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    isAdapterConnected ? Color.green.opacity(0.45) : Color.accentColor.opacity(0.55),
                    lineWidth: 1.5
                )
        )
        .shadow(
            color: isAdapterConnected ? .clear : Color.accentColor.opacity(0.12),
            radius: 10,
            x: 0,
            y: 2
        )
        .opacity(isAdapterConnected ? 0.90 : 1.0)
    }

    private var connectorBadge: some View {
        Image(systemName: "arrow.right")
            .font(.caption.weight(.bold))
            .foregroundStyle(isAdapterConnected ? Color.green : Color.secondary.opacity(0.6))
            .frame(width: 28, height: 28)
            .background(
                (isAdapterConnected ? Color.green.opacity(0.14) : Color.secondary.opacity(0.12)),
                in: Circle()
            )
        .accessibilityHidden(true)
    }

    private var step2Card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("2")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(isAdapterConnected ? .white : .secondary)
                    .frame(width: 20, height: 20)
                    .background(
                        isAdapterConnected ? Color.accentColor : Color.secondary.opacity(0.22),
                        in: Circle()
                    )

                Text("Place iButton on Probe")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Spacer()

                statusPill(
                    text: isAdapterConnected ? "Waiting" : "Next",
                    color: isAdapterConnected ? .accentColor : .secondary
                )
            }

            OnboardingArtworkView(
                kind: .placeIButton,
                mode: isAdapterConnected ? .animating : .poised
            )
            .accessibilityHidden(true)

            HStack(spacing: 6) {
                if isAdapterConnected {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Scanning for iButton…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Connect the USB reader first")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(height: 20)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(AppTheme.card(colorScheme), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(
                    isAdapterConnected ? Color.accentColor.opacity(0.55) : AppTheme.border(colorScheme),
                    lineWidth: isAdapterConnected ? 1.5 : 0.75
                )
        )
        .shadow(
            color: isAdapterConnected ? Color.accentColor.opacity(0.12) : .clear,
            radius: 10,
            x: 0,
            y: 2
        )
        .opacity(isAdapterConnected ? 1.0 : 0.48)
    }

    private func statusPill(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
    }
}
