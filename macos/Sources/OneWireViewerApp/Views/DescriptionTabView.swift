import OneWireCore
import SwiftUI

struct DescriptionTabView: View {
    @Environment(\.colorScheme) private var colorScheme
    let rom: ROMAddress

    var body: some View {
        unsupportedDeviceView
    }

    private var unsupportedDeviceView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.title3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Unsupported / Untested iButton Model (Family 0x\(String(format: "%02X", rom.familyCode)))")
                            .font(.subheadline.weight(.semibold))
                        Text("FAME OneWire supports Family 0x41 (DS1923, DS1922L/T/E), Family 0x21 (DS1921G/H/Z), and Family 0x53 (DS1925) loggers, one sensor at a time. Mission, clock, and calibration controls are disabled for other iButton models.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.orange.opacity(0.35), lineWidth: 0.75)
                )

                GroupBox("1-Wire Device Description") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Device Address:")
                                .foregroundStyle(.secondary)
                            Text("\(rom.hexString) (\(rom.wireBytesHexString))")
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Name:")
                                .foregroundStyle(.secondary)
                            Text(rom.partName)
                        }

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("Alternate Names:")
                                .foregroundStyle(.secondary)
                            Text(rom.alternateNames)
                        }

                        HStack(alignment: .top, spacing: 6) {
                            Text("Description:")
                                .foregroundStyle(.secondary)
                            Text(rom.descriptionText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                }
            }
            .padding()
        }
    }
}
