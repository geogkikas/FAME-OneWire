import Foundation
import CLibUSB

/// Direct `libusb-1.0` USB driver for the Dallas/Maxim DS9490R# (DS2490 bridge, VID 0x04FA, PID 0x2490).
public final class DS2490USBTransport: OneWireTransport, @unchecked Sendable {
    public let adapterLabel = "DS9490 USB1"
    public private(set) var isConnected = false
    public var onDebugLog: (@Sendable (String) -> Void)?

    private var context: OpaquePointer?
    private var handle: OpaquePointer?
    private let usbQueue = DispatchQueue(label: "com.onewireviewer.ds2490.usb", qos: .userInitiated)

    public init() {}

    deinit {
        if handle != nil || context != nil {
            closeSync()
        }
    }

    private func runOnUSBQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            usbQueue.async {
                do {
                    continuation.resume(returning: try work())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func open() async throws {
        try await runOnUSBQueue { [self] in
            try self.openSync()
        }
    }

    private func openSync() throws {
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

        _ = libusb_clear_halt(devHandle, DS2490Constants.endpointStatusIn)
        _ = libusb_clear_halt(devHandle, DS2490Constants.endpointBulkOut)
        _ = libusb_clear_halt(devHandle, DS2490Constants.endpointBulkIn)

        self.context = ctx
        self.handle = devHandle
        self.isConnected = true

        try sendControl(.control(.resetDevice))
        try sendControl(.control(.flushDataRcvBuffer))
        try sendControl(.control(.flushDataXmtBuffer))
        try sendControl(.control(.flushCommCmds))
        try sendControl(.control(.startExecution))
        let st = try waitUntilIdle()
        onDebugLog?("open() status: idle=\(st.isIdle) flags=0x\(String(st.deviceStatusFlags, radix: 16)) results=\(st.resultCodes.map { String(format: "0x%02X", $0) })")
    }

    public func close() async {
        await withCheckedContinuation { continuation in
            usbQueue.async { [self] in
                self.closeSync()
                continuation.resume()
            }
        }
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
        try await runOnUSBQueue { [self] in
            try self.resetBusSync()
        }
    }

    private func resetBusSync() throws -> Bool {
        try sendControl(.control(.flushDataRcvBuffer))
        try sendControl(.control(.flushDataXmtBuffer))
        try sendControl(.commReset())
        let status = try waitUntilIdle()
        onDebugLog?("resetBus() status: idle=\(status.isIdle) cmdBuf=\(status.commCmdBufferCount) flags=0x\(String(status.deviceStatusFlags, radix: 16)) results=\(status.resultCodes.map { String(format: "0x%02X", $0) })")
        return status.hasPresencePulse
    }

    public func searchDevices(alarmingOnly: Bool) async throws -> [ROMAddress] {
        try await runOnUSBQueue { [self] in
            try self.searchDevicesSync(alarmingOnly: alarmingOnly)
        }
    }

    private func searchDevicesSync(alarmingOnly: Bool) throws -> [ROMAddress] {
        // Standard Maxim AN187 1-Wire Search ROM using COMM_BIT_IO (works reliably on all DS2490 revisions).
        var found: [ROMAddress] = []
        var romBytes = [UInt8](repeating: 0, count: 8)
        var lastDiscrepancy = 0
        var lastDeviceFlag = false
        let searchCommand: UInt8 = alarmingOnly ? 0xEC : 0xF0

        while !lastDeviceFlag {
            let presence = try resetBusSync()
            guard presence else { break }

            try writeBytesSync([searchCommand])

            var idBitNumber = 1
            var lastZero = 0
            var romByteNumber = 0
            var romByteMask: UInt8 = 1
            var searchAborted = false

            while romByteNumber < 8 {
                let idBit = try touchBit(true)
                let cmpIdBit = try touchBit(true)

                if idBit && cmpIdBit {
                    // No devices participating in search
                    searchAborted = true
                    break
                }

                let searchDirection: Bool
                if idBit != cmpIdBit {
                    searchDirection = idBit
                } else {
                    if idBitNumber < lastDiscrepancy {
                        searchDirection = (romBytes[romByteNumber] & romByteMask) > 0
                    } else {
                        searchDirection = (idBitNumber == lastDiscrepancy)
                    }
                    if !searchDirection {
                        lastZero = idBitNumber
                    }
                }

                if searchDirection {
                    romBytes[romByteNumber] |= romByteMask
                } else {
                    romBytes[romByteNumber] &= ~romByteMask
                }

                _ = try touchBit(searchDirection)

                idBitNumber += 1
                romByteMask <<= 1
                if romByteMask == 0 {
                    romByteNumber += 1
                    romByteMask = 1
                }
            }

            if searchAborted {
                break
            }

            lastDiscrepancy = lastZero
            if lastDiscrepancy == 0 {
                lastDeviceFlag = true
            }

            let rom = try ROMAddress(wireBytes: romBytes)
            if rom.isValidCRC && !found.contains(rom) {
                found.append(rom)
            }
        }

        return found
    }

    private func touchBit(_ sendBit: Bool) throws -> Bool {
        try sendControl(.control(.flushDataRcvBuffer))
        try sendControl(.commBitIO(bit: sendBit))
        _ = try waitUntilIdle()
        let result = try bulkRead(exactOrMax: 1)
        return (result.first ?? 1) != 0
    }

    public func matchROM(_ rom: ROMAddress) async throws {
        try await runOnUSBQueue { [self] in
            let present = try self.resetBusSync()
            guard present else { throw OneWireError.noPresencePulse }
            try self.writeBytesSync([0x55] + rom.wireBytes)
        }
    }

    public func writeBytes(_ bytes: [UInt8]) async throws {
        try await runOnUSBQueue { [self] in
            try self.writeBytesSync(bytes)
        }
    }

    private func writeBytesSync(_ bytes: [UInt8]) throws {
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
        try await runOnUSBQueue { [self] in
            try self.readBytesSync(count: count)
        }
    }

    private func readBytesSync(count: Int) throws -> [UInt8] {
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
        try await runOnUSBQueue { [self] in
            // Enable SPU pulse (MOD_PULSE_EN = 0x0000, ENABLEPULSE_SPUE = 0x0002), then set 16ms duration in wIndex.
            try self.sendControl(.mode(0x0000, value: 0x0002))
            let units = UInt8(max(1, min(254, (milliseconds + 15) / 16)))
            try self.sendControl(.commSetDuration(spu: true, durationUnits: units))
            try self.sendControl(.commPulse(spu: true))
            _ = try self.waitUntilIdle(maxPolls: max(50, (milliseconds / 2) + 50))
        }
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
            if status.isIdle && status.commCmdBufferCount == 0 && !status.isStrongPullupActive {
                return status
            }
            usleep(2000)
        }
        return try readStatus()
    }
}
