import Foundation
import Observation
import OneWireCore

@Observable
@MainActor
final class SensorAliasStore {
    private static let storageKey = "OneWireViewer.sensorAliases"
    private(set) var aliases: [String: String]

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: Self.storageKey) as? [String: String] {
            self.aliases = saved
        } else {
            self.aliases = [:]
        }
    }

    func alias(for romHex: String) -> String? {
        guard let value = aliases[romHex]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    func setAlias(_ alias: String?, for romHex: String) {
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            aliases.removeValue(forKey: romHex)
        } else {
            aliases[romHex] = trimmed
        }
        UserDefaults.standard.set(aliases, forKey: Self.storageKey)
    }

    func displayName(for rom: ROMAddress) -> String {
        alias(for: rom.hexString) ?? rom.partName
    }
}
