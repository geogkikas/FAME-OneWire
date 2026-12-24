import Foundation

/// Copies saved study presets, sensor aliases, and turnaround preferences from the
/// legacy `gr.famelab.hygrochron` bundle domain on first launch after renaming to `FAME OneWire`.
enum LegacyDefaultsMigrator {
    private static let migrationFlagKey = "gr.famelab.onewire.migratedFromHygrochron.v1"

    static func migrateIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: migrationFlagKey) else { return }

        #if DEBUG
        let legacyDomainName = "gr.famelab.hygrochron.dev"
        #else
        let legacyDomainName = "gr.famelab.hygrochron"
        #endif

        if let legacyValues = defaults.persistentDomain(forName: legacyDomainName) {
            for (key, value) in legacyValues where defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }

        defaults.set(true, forKey: migrationFlagKey)
    }
}
