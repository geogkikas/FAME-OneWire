import OneWireCore
import SwiftUI

struct DescriptionTabView: View {
    let rom: ROMAddress

    var body: some View {
        ScrollView {
            GroupBox("1-Wire Device Description") {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text("Device Address:")
                            .foregroundStyle(.secondary)
                        Text(rom.hexString)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    GridRow {
                        Text("Family Code:")
                            .foregroundStyle(.secondary)
                        Text(String(format: "0x%02X (CRC Valid: %@)", rom.familyCode, rom.isValidCRC ? "Yes" : "No"))
                    }
                    GridRow {
                        Text("Name:")
                            .foregroundStyle(.secondary)
                        Text(rom.partName)
                            .fontWeight(.semibold)
                    }
                    GridRow {
                        Text("Alternate Names:")
                            .foregroundStyle(.secondary)
                        Text(rom.alternateNames)
                    }
                    GridRow {
                        Text("Description:")
                            .foregroundStyle(.secondary)
                        Text(rom.descriptionText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
            }
            .padding()
        }
    }
}
