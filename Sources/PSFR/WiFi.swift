import CoreWLAN

/// The Mac's own Wi-Fi link, for Diagnostics. Empty when the Mac is on a cable.
enum WiFi {
    static var summary: String? {
        guard let i = CWWiFiClient.shared().interface(), let channel = i.wlanChannel(), i.transmitRate() > 0 else { return nil }
        let band = [CWChannelBand.band2GHz: "2.4 GHz", .band5GHz: "5 GHz", .band6GHz: "6 GHz"][channel.channelBand] ?? ""
        let width = [CWChannelWidth.width20MHz: 20, .width40MHz: 40, .width80MHz: 80, .width160MHz: 160][channel.channelWidth]
        return "\(band) channel \(channel.channelNumber)\(width.map { ", \($0) MHz" } ?? ""), signal \(i.rssiValue()) dBm, \(Int(i.transmitRate())) Mbit/s"
    }
}
