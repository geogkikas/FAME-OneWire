import OneWireCore
import SwiftUI

struct PasswordTabView: View {
    @ObservedObject var vm: OneWireViewModel

    @State private var showSetSoftwareSheet = false
    @State private var showSetDeviceSheet = false
    @State private var showToggleProtectionAlert = false

    @State private var roInput = ""
    @State private var faInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GroupBox("Info") {
                VStack(spacing: 0) {
                    infoRow("Has Read-Only Password?", boolText(vm.passwordStatus?.hasReadOnlyPassword))
                    Divider()
                    infoRow("Has Full-Access Password?", boolText(vm.passwordStatus?.hasFullAccessPassword))
                    Divider()
                    infoRow("Is Software Read-Only Password Set?", vm.passwordConfig.isSoftwareReadOnlySet ? "TRUE" : "FALSE")
                    Divider()
                    infoRow("Is Software Full-Access Password Set?", vm.passwordConfig.isSoftwareFullAccessSet ? "TRUE" : "FALSE")
                }
            }

            GroupBox("Config") {
                HStack(spacing: 12) {
                    Spacer()
                    Button("Set Software Passwords") {
                        roInput = ""
                        faInput = ""
                        showSetSoftwareSheet = true
                    }
                    Button("Set Device Passwords") {
                        roInput = ""
                        faInput = ""
                        showSetDeviceSheet = true
                    }
                    Button("Enable/Disable Passwords on Device") {
                        showToggleProtectionAlert = true
                    }
                    Spacer()
                }
                .padding(.vertical, 12)
                .disabled(vm.isBusy)
            }

            Spacer()
        }
        .padding()
        .sheet(isPresented: $showSetSoftwareSheet) {
            passwordEntrySheet(
                title: "Set Software Passwords",
                subtitle: "Enter up to 8 ASCII characters or 16 hex digits for FAME Hygrochron Classic to use when communicating with this device.",
                onSave: { ro, fa in
                    vm.setSoftwarePasswords(readOnlyText: ro, fullAccessText: fa)
                }
            )
        }
        .sheet(isPresented: $showSetDeviceSheet) {
            passwordEntrySheet(
                title: "Set Device Passwords",
                subtitle: "Writes new 8-byte Read-Only and Full-Access passwords to the DS1923.",
                onSave: { ro, fa in
                    Task { await vm.setDevicePasswords(readOnlyText: ro, fullAccessText: fa) }
                }
            )
        }
        .alert("Toggle Password Protection on Device?", isPresented: $showToggleProtectionAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Enable") {
                Task { await vm.setDevicePasswordProtection(enabled: true) }
            }
            Button("Disable") {
                Task { await vm.setDevicePasswordProtection(enabled: false) }
            }
        } message: {
            Text("Choose whether to enable or disable hardware password protection on the connected DS1923.")
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text(value)
                .font(.system(.body, design: .monospaced))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func boolText(_ value: Bool?) -> String {
        guard let value else { return "—" }
        return value ? "TRUE" : "FALSE"
    }

    private func passwordEntrySheet(
        title: String,
        subtitle: String,
        onSave: @escaping (String, String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
            TextField("Read-Only Password (1–8 ASCII or 16 hex)", text: $roInput)
                .textFieldStyle(.roundedBorder)
            TextField("Full-Access Password (1–8 ASCII or 16 hex)", text: $faInput)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") {
                    showSetSoftwareSheet = false
                    showSetDeviceSheet = false
                }
                Button("OK") {
                    onSave(roInput, faInput)
                    showSetSoftwareSheet = false
                    showSetDeviceSheet = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}
