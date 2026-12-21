import Foundation
import OneWireCore

@main
struct OneWireProbeMain {
    static func main() async {
        print("OneWireProbe (STRICTLY READ-ONLY) — libusb \(OneWireCoreInfo.libusbVersion)")
        let transport = DS2490USBTransport()
        do {
            try await transport.open()
            print("Connected to \(transport.adapterLabel)")
            let devices = try await transport.searchDevices(alarmingOnly: false)
            if devices.isEmpty {
                print("No 1-Wire devices found on bus.")
            } else {
                print("Found \(devices.count) 1-Wire device(s):")
                for rom in devices {
                    print("  - \(rom.hexString) (\(rom.partName), CRC valid: \(rom.isValidCRC))")
                    if rom.familyCode == 0x41 {
                        let driver = DS1923Driver(transport: transport, rom: rom)
                        let status = try await driver.readStatus()
                        let clock = try await driver.readClock()
                        let cal = try await driver.readCalibration()
                        print("    Status: active=\(status.isMissionActive), samples=\(status.sampleCount), rate=\(status.sampleRateSeconds)s, osc=\(status.isOscillatorEnabled)")
                        print("    Clock:  \(clock)")
                        print("    Cal:    tr2=\(cal.tr2) tc2=\(cal.tc2) tr3=\(cal.tr3) tc3=\(cal.tc3)")
                    }
                }
            }
            await transport.close()
        } catch {
            print("Hardware probe: \(error.localizedDescription)")
        }
    }
}
