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
                        let p16 = try await driver.readMemoryPage(page: 16)
                        let p17 = try await driver.readMemoryPage(page: 17)
                        let p128 = try await driver.readMemoryPage(page: 128)
                        let p288 = try await driver.readMemoryPage(page: 288)
                        print("    Page 16: \(p16.map { String(format: "%02X", $0) }.joined(separator: " "))")
                        print("    Page 17: \(p17.map { String(format: "%02X", $0) }.joined(separator: " "))")
                        print("    Page 128 (0x1000): \(p128.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " "))")
                        print("    Page 288 (0x2400): \(p288.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " "))")
                        let status = try await driver.readStatus()
                        let clock = try await driver.readClock()
                        let cal = try await driver.readCalibration()
                        print("    Status: active=\(status.isMissionActive), samples=\(status.sampleCount), rate=\(status.sampleRateSeconds)s, osc=\(status.isOscillatorEnabled), rollover=\(status.rolloverEnabled), tempRes=\(status.tempHighResolution), rhRes=\(status.humidityHighResolution)")
                        print("    Start:  \(status.missionStartDate?.description ?? "nil")")
                        print("    Clock:  \(clock)")
                        print("    Cal:    tr2=\(cal.tr2) tc2=\(cal.tc2) tr3=\(cal.tr3) tc3=\(cal.tc3)")
                        let mission = try await driver.readMissionData()
                        print("    Downloaded \(mission.samples.count) sample(s):")
                        for s in mission.samples.prefix(3) {
                            print("      [\(s.index)] \(s.timestamp) T=\(s.calibratedTemperatureC.map { String(format: "%.2f", $0) } ?? "-")°C RH=\(s.rawHumidityPercent.map { String(format: "%.2f", $0) } ?? "-")%")
                        }
                        if mission.samples.count > 6 {
                            print("      ...")
                        }
                        for s in mission.samples.suffix(3) where s.index >= 3 {
                            print("      [\(s.index)] \(s.timestamp) T=\(s.calibratedTemperatureC.map { String(format: "%.2f", $0) } ?? "-")°C RH=\(s.rawHumidityPercent.map { String(format: "%.2f", $0) } ?? "-")%")
                        }
                    }
                }
            }
            await transport.close()
        } catch {
            print("Hardware probe: \(error.localizedDescription)")
        }
    }
}
