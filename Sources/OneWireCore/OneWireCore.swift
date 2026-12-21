import CLibUSB

public enum OneWireCoreInfo {
    public static var libusbVersion: String {
        let v = libusb_get_version()
        guard let v else { return "unknown" }
        return "\(v.pointee.major).\(v.pointee.minor).\(v.pointee.micro)"
    }
}
