import Foundation

public enum DS2490Constants {
    public static let vendorID: UInt16 = 0x04FA
    public static let productID: UInt16 = 0x2490
    public static let interfaceNumber: Int32 = 0
    public static let altSetting: Int32 = 3

    public static let endpointStatusIn: UInt8 = 0x81
    public static let endpointBulkOut: UInt8 = 0x02
    public static let endpointBulkIn: UInt8 = 0x83

    public static let controlRequestTypeOut: UInt8 = 0x40
    public static let defaultTimeoutMs: UInt32 = 3000
}

public enum DS2490Request: UInt8, Sendable {
    case control = 0x00
    case comm = 0x01
    case mode = 0x02
}

public enum DS2490ControlCommand: UInt16, Sendable {
    case resetDevice = 0x0000
    case startExecution = 0x0001
    case resumeExecution = 0x0002
    case haltExecutionWhenIdle = 0x0003
    case haltExecutionWhenDone = 0x0004
    case flushCommCmds = 0x0007
    case flushDataRcvBuffer = 0x0008
    case flushDataXmtBuffer = 0x0009
    case getCommCmds = 0x000A
}

public enum DS2490CommFlag {
    public static let immediate: UInt16 = 0x0001       // IM
    public static let flushOnError: UInt16 = 0x0002    // F
    public static let resetBefore: UInt16 = 0x0004     // RST
    public static let bitData: UInt16 = 0x0008         // D (Bit I/O data bit)
    public static let smSearch: UInt16 = 0x0400        // SM (Search ROM accelerator)
    public static let rts: UInt16 = 0x4000             // RTS (Return discrepancy info)
}

public enum DS2490ResultCode {
    public static let detect: UInt8 = 0xA5             // RR_DETECT: device detected / presence
    public static let noPresence: UInt8 = 0x01         // RR_NRS: Reset no presence
    public static let short: UInt8 = 0x02              // RR_SH: Short on 1-Wire bus
}

public struct DS2490SetupPacket: Equatable, Sendable {
    public let requestType: UInt8
    public let request: UInt8
    public let value: UInt16
    public let index: UInt16

    public static func control(_ cmd: DS2490ControlCommand, index: UInt16 = 0) -> DS2490SetupPacket {
        DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.control.rawValue,
            value: cmd.rawValue,
            index: index
        )
    }

    public static func mode(_ subCmd: UInt16, value: UInt16) -> DS2490SetupPacket {
        DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.mode.rawValue,
            value: subCmd,
            index: value
        )
    }

    public static func commReset() -> DS2490SetupPacket {
        // COMM_1_WIRE_RESET = 0x0042 | IM (0x0001) = 0x0043
        DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x0042 | DS2490CommFlag.immediate,
            index: 0x0000
        )
    }

    public static func commBitIO(bit: Bool) -> DS2490SetupPacket {
        // COMM_BIT_IO = 0x0020 | IM (0x0001) | (D = 0x0008 if bit == 1)
        let dFlag: UInt16 = bit ? DS2490CommFlag.bitData : 0
        return DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x0020 | DS2490CommFlag.immediate | dFlag,
            index: 0x0000
        )
    }

    public static func commBlockIO(length: UInt16, resetBefore: Bool = false) -> DS2490SetupPacket {
        // COMM_BLOCK_IO = 0x0074 | IM (0x0001)
        let rst: UInt16 = resetBefore ? 0x0004 : 0x0000
        return DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x0074 | DS2490CommFlag.immediate | rst,
            index: length
        )
    }

    public static func commSearchAccess(alarmingOnly: Bool, maxDevices: UInt8 = 1) -> DS2490SetupPacket {
        // COMM_SEARCH_ACCESS = 0x00F4 | IM | F | RST | SM | RTS = 0x44F7
        // wIndex high byte = max devices to return, low byte = 1-Wire Search command (0xF0 or 0xEC)
        let romCmd: UInt16 = alarmingOnly ? 0x00EC : 0x00F0
        return DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x00F4 | DS2490CommFlag.immediate | DS2490CommFlag.flushOnError | DS2490CommFlag.resetBefore | DS2490CommFlag.smSearch | DS2490CommFlag.rts,
            index: (UInt16(maxDevices) << 8) | romCmd
        )
    }

    public static func commSetDuration(spu: Bool = true, durationUnits: UInt8 = 0) -> DS2490SetupPacket {
        // COMM_SET_DURATION = 0x0012 | IM (0x0001); duration in 16ms units is passed in wIndex (wLength = 0)
        let typeFlag: UInt16 = spu ? 0x0000 : 0x0100
        return DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x0012 | DS2490CommFlag.immediate | typeFlag,
            index: UInt16(durationUnits)
        )
    }

    public static func commPulse(spu: Bool = true) -> DS2490SetupPacket {
        // COMM_PULSE = 0x0030 | IM (0x0001)
        let typeFlag: UInt16 = spu ? 0x0000 : 0x0100
        return DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x0030 | DS2490CommFlag.immediate | typeFlag,
            index: 0x0000
        )
    }
}

public struct DS2490Status: Sendable {
    public let enableFlags: UInt8
    public let speed: UInt8
    public let pullupDuration: UInt8
    public let commCmdBufferCount: UInt8
    public let dataOutBufferCount: UInt8
    public let dataInBufferCount: UInt8
    public let deviceStatusFlags: UInt8
    public let resultCodes: [UInt8]

    public var isStrongPullupActive: Bool { (deviceStatusFlags & 0x01) != 0 }
    public var isHalted: Bool { (deviceStatusFlags & 0x10) != 0 }
    public var isIdle: Bool { (deviceStatusFlags & 0x20) != 0 }

    /// 0xA5 (RR_DETECT) indicates presence detected; only non-0xA5 codes with NRS (0x01) or SH (0x02) mean no presence.
    public var hasPresencePulse: Bool {
        for code in resultCodes {
            if code == DS2490ResultCode.detect { continue }
            if (code & (DS2490ResultCode.noPresence | DS2490ResultCode.short)) != 0 {
                return false
            }
        }
        return true
    }

    public init(bytes: [UInt8]) throws {
        guard bytes.count >= 16 else {
            throw OneWireError.usbError("DS2490 status packet too short (\(bytes.count) bytes)")
        }
        self.enableFlags = bytes[0]
        self.speed = bytes[1]
        self.pullupDuration = bytes[2]
        self.commCmdBufferCount = bytes[11]
        self.dataOutBufferCount = bytes[12]
        self.dataInBufferCount = bytes[13]
        self.deviceStatusFlags = bytes[8]
        self.resultCodes = bytes.count > 16 ? Array(bytes[16...]) : []
    }
}
