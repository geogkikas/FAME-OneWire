import OneWireCore
import SwiftUI

struct DescriptionTabView: View {
    let rom: ROMAddress

    var body: some View {
        ScrollView {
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
            .padding()
        }
    }
}
