import Foundation
import CLibUSB

/// Direct `libusb-1.0` USB driver for the Dallas/Maxim DS9490R# (DS2490 bridge, VID 0x04FA, PID 0x2490).
public final class DS2490USBTransport: OneWireTransport, @unchecked Sendable {
    public let adapterLabel = "DS9490 USB1"
    public private(set) var isConnected = false

    private var context: OpaquePointer?
    private var handle: OpaquePointer?

    public init() {}

    deinit {
        if handle != nil || context != nil {
            closeSync()
        }
    }

    public func open() async throws {
        if isConnected { return }
        var ctx: OpaquePointer?
        let initRc = libusb_init(&ctx)
        guard initRc == 0, let ctx else {
            throw OneWireError.usbError("libusb_init failed (\(initRc))")
        }

        guard let devHandle = libusb_open_device_with_vid_pid(
            ctx,
            DS2490Constants.vendorID,
            DS2490Constants.productID
        ) else {
            libusb_exit(ctx)
            throw OneWireError.adapterNotFound
        }

        _ = libusb_set_auto_detach_kernel_driver(devHandle, 1)

        let claimRc = libusb_claim_interface(devHandle, DS2490Constants.interfaceNumber)
        guard claimRc == 0 else {
            libusb_close(devHandle)
            libusb_exit(ctx)
            throw OneWireError.usbError("libusb_claim_interface failed (\(claimRc))")
        }

        let altRc = libusb_set_interface_alt_setting(
            devHandle,
            DS2490Constants.interfaceNumber,
            DS2490Constants.altSetting
        )
        guard altRc == 0 else {
            libusb_release_interface(devHandle, DS2490Constants.interfaceNumber)
            libusb_close(devHandle)
            libusb_exit(ctx)
            throw OneWireError.usbError("libusb_set_interface_alt_setting(3) failed (\(altRc))")
        }

        self.context = ctx
        self.handle = devHandle
        self.isConnected = true

        try sendControl(.control(.resetDevice))
        try sendControl(.control(.flushDataRcvBuffer))
        try sendControl(.control(.flushDataXmtBuffer))
        try sendControl(.control(.flushCommCmds))
        try sendControl(.control(.startExecution))
        _ = try waitUntilIdle()
    }

    public func close() async {
        closeSync()
    }

    private func closeSync() {
        if let handle {
            libusb_release_interface(handle, DS2490Constants.interfaceNumber)
            libusb_close(handle)
            self.handle = nil
        }
        if let context {
            libusb_exit(context)
            self.context = nil
        }
        isConnected = false
    }

    public func resetBus() async throws -> Bool {
        try sendControl(.control(.flushDataRcvBuffer))
        try sendControl(.control(.flushDataXmtBuffer))
        try sendControl(.commReset())
        let status = try waitUntilIdle()
        // Result code 0x00 (or empty) means presence pulse detected; bit 0x01/0x02 indicates no presence or short.
        if let code = status.resultCodes.last {
            return (code & 0x01) == 0
        }
        return true
    }

    public func searchDevices(alarmingOnly: Bool) async throws -> [ROMAddress] {
        var found: [ROMAddress] = []
        var currentROM = [UInt8](repeating: 0, count: 8)
        var lastDiscrepancy = 0

        // Standard 1-Wire Search ROM loop using DS2490 hardware COMM_SEARCH_ACCESS
        for _ in 0..<64 {
            let presence = try await resetBus()
            if !presence { break }

            try sendControl(.control(.flushDataRcvBuffer))
            try sendControl(.control(.flushDataXmtBuffer))
            try bulkWrite(currentROM)
            try sendControl(.commSearchAccess(alarmingOnly: alarmingOnly))
            _ = try waitUntilIdle()

            let response = try bulkRead(exactOrMax: 16)
            guard response.count >= 8 else { break }

            let romBytes = Array(response[0..<8])
            if romBytes.allSatisfy({ $0 == 0xFF }) || romBytes.allSatisfy({ $0 == 0x00 }) {
                break
            }

            let rom = try ROMAddress(wireBytes: romBytes)
            if rom.isValidCRC && !found.contains(rom) {
                found.append(rom)
            }

            // If DS2490 returned discrepancy bytes (bytes 8..15), compute next branch
            if response.count >= 16 {
                let discrepancyBytes = Array(response[8..<16])
                var nextBranchBit = 0
                for bitIdx in 1...64 {
                    let byteIdx = (bitIdx - 1) / 8
                    let bitMask: UInt8 = 1 << ((bitIdx - 1) % 8)
                    let isDiscrepancy = (discrepancyBytes[byteIdx] & bitMask) != 0
                    let romBit = (romBytes[byteIdx] & bitMask) != 0
                    if isDiscrepancy && !romBit {
                        nextBranchBit = bitIdx
                    }
                }
                if nextBranchBit == 0 || nextBranchBit == lastDiscrepancy {
                    break
                }
                lastDiscrepancy = nextBranchBit
                // Prepare next starting ROM: keep bits < nextBranchBit, set bit at nextBranchBit to 1, clear > nextBranchBit
                currentROM = romBytes
                for bitIdx in 1...64 {
                    let byteIdx = (bitIdx - 1) / 8
                    let bitMask: UInt8 = 1 << ((bitIdx - 1) % 8)
                    if bitIdx == nextBranchBit {
                        currentROM[byteIdx] |= bitMask
                    } else if bitIdx > nextBranchBit {
                        currentROM[byteIdx] &= ~bitMask
                    }
                }
            } else {
                break
            }
        }

        return found
    }

    public func matchROM(_ rom: ROMAddress) async throws {
        let present = try await resetBus()
        guard present else { throw OneWireError.noPresencePulse }
        try await writeBytes([0x55] + rom.wireBytes)
    }

    public func writeBytes(_ bytes: [UInt8]) async throws {
        guard !bytes.isEmpty else { return }
        var offset = 0
        while offset < bytes.count {
            let chunkLen = min(64, bytes.count - offset)
            let chunk = Array(bytes[offset..<(offset + chunkLen)])
            try sendControl(.control(.flushDataRcvBuffer))
            try sendControl(.control(.flushDataXmtBuffer))
            try bulkWrite(chunk)
            try sendControl(.commBlockIO(length: UInt16(chunkLen)))
            _ = try waitUntilIdle()
            _ = try bulkRead(exactOrMax: chunkLen) // Drain echo
            offset += chunkLen
        }
    }

    public func readBytes(count: Int) async throws -> [UInt8] {
        guard count > 0 else { return [] }
        var result: [UInt8] = []
        result.reserveCapacity(count)

        var remaining = count
        while remaining > 0 {
            let chunkLen = min(64, remaining)
            let ffPayload = [UInt8](repeating: 0xFF, count: chunkLen)
            try sendControl(.control(.flushDataRcvBuffer))
            try sendControl(.control(.flushDataXmtBuffer))
            try bulkWrite(ffPayload)
            try sendControl(.commBlockIO(length: UInt16(chunkLen)))
            _ = try waitUntilIdle()
            let chunk = try bulkRead(exactOrMax: chunkLen)
            result.append(contentsOf: chunk.prefix(chunkLen))
            remaining -= chunkLen
        }
        return result
    }

    public func strongPullup(milliseconds: Int) async throws {
        // Set SPU duration in 16ms increments (0x00 = infinite until stopped; 1..254 * 16ms)
        let units = UInt16(max(1, min(254, (milliseconds + 15) / 16)))
        try sendControl(.commSetDuration(spu: true), data: [UInt8(units & 0xFF)])
        try sendControl(.commPulse(spu: true))
        _ = try waitUntilIdle()
    }

    // MARK: - Low-level libusb Helpers

    private func sendControl(_ packet: DS2490SetupPacket, data: [UInt8] = []) throws {
        guard let handle else { throw OneWireError.adapterNotFound }
        var mutableData = data
        let rc: Int32 = mutableData.withUnsafeMutableBytes { buf in
            let ptr = buf.baseAddress?.assumingMemoryBound(to: UInt8.self)
            return libusb_control_transfer(
                handle,
                packet.requestType,
                packet.request,
                packet.value,
                packet.index,
                ptr,
                UInt16(data.count),
                DS2490Constants.defaultTimeoutMs
            )
        }
        if rc < 0 {
            throw OneWireError.usbError("Control transfer failed (\(rc)) for req=0x\(String(packet.request, radix: 16))")
        }
    }

    private func bulkWrite(_ bytes: [UInt8]) throws {
        guard let handle else { throw OneWireError.adapterNotFound }
        var mutableBytes = bytes
        var transferred: Int32 = 0
        let rc = mutableBytes.withUnsafeMutableBytes { buf in
            let ptr = buf.baseAddress?.assumingMemoryBound(to: UInt8.self)
            return libusb_bulk_transfer(
                handle,
                DS2490Constants.endpointBulkOut,
                ptr,
                Int32(bytes.count),
                &transferred,
                DS2490Constants.defaultTimeoutMs
            )
        }
        if rc != 0 {
            throw OneWireError.usbError("Bulk write failed (\(rc))")
        }
    }

    private func bulkRead(exactOrMax length: Int) throws -> [UInt8] {
        guard let handle else { throw OneWireError.adapterNotFound }
        var buffer = [UInt8](repeating: 0, count: max(64, length))
        var transferred: Int32 = 0
        let rc = buffer.withUnsafeMutableBytes { buf in
            let ptr = buf.baseAddress?.assumingMemoryBound(to: UInt8.self)
            return libusb_bulk_transfer(
                handle,
                DS2490Constants.endpointBulkIn,
                ptr,
                Int32(length),
                &transferred,
                DS2490Constants.defaultTimeoutMs
            )
        }
        if rc != 0 && rc != Int32(LIBUSB_ERROR_TIMEOUT.rawValue) {
            throw OneWireError.usbError("Bulk read failed (\(rc))")
        }
        return Array(buffer.prefix(Int(transferred)))
    }

    private func readStatus() throws -> DS2490Status {
        guard let handle else { throw OneWireError.adapterNotFound }
        var buffer = [UInt8](repeating: 0, count: 32)
        var transferred: Int32 = 0
        let rc = buffer.withUnsafeMutableBytes { buf in
            let ptr = buf.baseAddress?.assumingMemoryBound(to: UInt8.self)
            return libusb_interrupt_transfer(
                handle,
                DS2490Constants.endpointStatusIn,
                ptr,
                32,
                &transferred,
                DS2490Constants.defaultTimeoutMs
            )
        }
        if rc != 0 {
            throw OneWireError.usbError("Interrupt status read failed (\(rc))")
        }
        return try DS2490Status(bytes: Array(buffer.prefix(Int(transferred))))
    }

    private func waitUntilIdle(maxPolls: Int = 50) throws -> DS2490Status {
        for _ in 0..<maxPolls {
            let status = try readStatus()
            if status.isIdle || !status.resultCodes.isEmpty {
                return status
            }
            usleep(2000)
        }
        return try readStatus()
    }
}
