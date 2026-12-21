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
    public static let smSearch: UInt16 = 0x0400        // SM (Search ROM accelerator)
    public static let rts: UInt16 = 0x4000             // RTS (Return discrepancy info)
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

    public static func commSearchAccess(alarmingOnly: Bool) -> DS2490SetupPacket {
        // COMM_SEARCH_ACCESS = 0x00F4 | IM (0x0001) | SM (0x0400)
        let romCmd: UInt16 = alarmingOnly ? 0x00EC : 0x00F0
        return DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x00F4 | DS2490CommFlag.immediate | DS2490CommFlag.smSearch,
            index: romCmd
        )
    }

    public static func commSetDuration(spu: Bool = true) -> DS2490SetupPacket {
        // COMM_SET_DURATION = 0x0012 | IM (0x0001)
        let typeFlag: UInt16 = spu ? 0x0000 : 0x0100
        return DS2490SetupPacket(
            requestType: DS2490Constants.controlRequestTypeOut,
            request: DS2490Request.comm.rawValue,
            value: 0x0012 | DS2490CommFlag.immediate | typeFlag,
            index: 0x0000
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

    public init(bytes: [UInt8]) throws {
        guard bytes.count >= 16 else {
            throw OneWireError.usbError("DS2490 status packet too short (\(bytes.count) bytes)")
        }
        self.enableFlags = bytes[0]
        self.speed = bytes[1]
        self.pullupDuration = bytes[2]
        self.commCmdBufferCount = bytes[4]
        self.dataOutBufferCount = bytes[5]
        self.dataInBufferCount = bytes[6]
        self.deviceStatusFlags = bytes[8]
        self.resultCodes = bytes.count > 16 ? Array(bytes[16...]) : []
    }
}
