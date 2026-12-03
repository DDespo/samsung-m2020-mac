import Foundation

// WLAN-Einrichtungsprotokoll der Samsung-Drucker ueber USB.
// Rekonstruiert aus Samsungs "Wireless Setting" 1.4.25 (nur gelesen, nicht ausgefuehrt).
//
//   Befehl (8 Byte):   1B 23 <op> <sub> 00 00 00 00      (24 statt 23 bei "IDS"-Geraeten)
//   Lesen:             sub 0 -> 8 Byte, Byte 4..7 = Laenge (big endian); sub 1 -> XML
//   Schreiben (F2):    1B 23 F2 <Laenge, 3 Byte big endian> <XML>
//                      Antwort 8 Byte, Erfolg wenn Byte 5 == 2 und Byte 7 == 0

enum Op: UInt8 {
    case current = 0xF0   // aktuelle Einstellungen
    case scan = 0xF1      // Netzwerkliste
    case set = 0xF2       // neue Einstellungen
    case link = 0xF3      // Verbindungsstatus
}

struct PrinterError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

protocol PrinterLink {
    func write(_ bytes: [UInt8]) throws
    func read(_ max: Int) throws -> [UInt8]
}

final class USBLink: PrinterLink {
    private let handle: OpaquePointer
    var name: String { String(cString: usbp_name(handle)) }

    init() throws {
        var err = [CChar](repeating: 0, count: 256)
        guard let h = usbp_open(&err, 256) else { throw PrinterError(String(cString: err)) }
        handle = h
    }
    deinit { usbp_close(handle) }

    func write(_ bytes: [UInt8]) throws {
        if usbp_write(handle, bytes, Int32(bytes.count)) < 0 { throw PrinterError("Senden an den Drucker fehlgeschlagen.") }
    }
    func read(_ max: Int) throws -> [UInt8] {
        var buf = [UInt8](repeating: 0, count: max)
        let n = usbp_read(handle, &buf, Int32(max))
        if n < 0 { throw PrinterError("Der Drucker antwortet nicht.") }
        return Array(buf.prefix(Int(n)))
    }
    var deviceID: String {
        var buf = [CChar](repeating: 0, count: 1024)
        return usbp_device_id(handle, &buf, 1024) > 0 ? String(cString: buf) : ""
    }
    func vendorString(request: UInt8, value: UInt16) -> String {
        var buf = [UInt8](repeating: 0, count: 255)
        let n = usbp_vendor_in(handle, request, value, &buf, 255)
        guard n > 0 else { return "" }
        return String(decoding: buf.prefix(Int(n)).prefix { $0 != 0 }, as: UTF8.self)
    }
    /// Weckt den Drucker aus dem Energiesparmodus.
    func wakeIfNeeded() {
        var buf = [UInt8](repeating: 0, count: 8)
        if usbp_vendor_in(handle, 0x02, 0, &buf, 8) >= 2, buf[1] == 0xAA {
            _ = usbp_vendor_in(handle, 0x99, 0, &buf, 8)
            Thread.sleep(forTimeInterval: 3)
        }
    }
}

enum Security: String, CaseIterable, Identifiable {
    case wpa2 = "WPA2 (AES)"
    case mixed = "WPA/WPA2 gemischt"
    case open = "Offen (ohne Passwort)"
    var id: String { rawValue }
}

struct WifiSettings {
    var ssid: String
    var password: String
    var security: Security
    var channel: Int = 1

    func validate() throws {
        if ssid.isEmpty || ssid.utf8.count > 32 { throw PrinterError("Der Netzwerkname muss 1 bis 32 Zeichen lang sein.") }
        if security == .open { return }
        let n = password.utf8.count
        let hex64 = n == 64 && password.allSatisfy(\.isHexDigit)
        if !hex64 && !(8...63).contains(n) { throw PrinterError("Das WLAN-Passwort muss 8 bis 63 Zeichen lang sein.") }
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    var xml: String {
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><root><PRINTERSETTINGSINFO><INFORMATION>"
        func add(_ tag: String, _ value: String) { x += "<\(tag) current=\"\(value)\"/>" }
        add("SSID", Self.escape(ssid))
        add("OPMODE", "Infrastructure")
        add("CHANNEL", String(channel))
        switch security {
        case .wpa2:
            add("SECURITY", "WPA2"); add("ENCRYPTION", "AES")
            add("WPA_KEY", Self.escape(password)); add("AUTH", "WPA2-Personal")
        case .mixed:
            add("SECURITY", "WPA2"); add("ENCRYPTION", "TKIP+AES")
            add("WPA_KEY", Self.escape(password)); add("AUTH", "WPA2-Personal")
        case .open:
            add("SECURITY", "None"); add("ENCRYPTION", "None"); add("AUTH", "Open System")
        }
        add("IPSETTINGTYPE", "DHCP")
        add("SELF", "OFF")
        return x + "</INFORMATION></PRINTERSETTINGSINFO></root>"
    }
}

/// Sammelt jeden <INFORMATION>-Block als Woerterbuch Tag -> Wert.
final class InfoParser: NSObject, XMLParserDelegate {
    private(set) var blocks: [[String: String]] = []
    private var current: [String: String]?
    private var tag: String?
    private var text = ""

    static func parse(_ xml: String) -> [[String: String]] {
        let d = InfoParser()
        let p = XMLParser(data: Data(xml.utf8))
        p.delegate = d
        p.parse()
        return d.blocks
    }
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        if name == "INFORMATION" { current = [:]; return }
        guard current != nil else { return }
        tag = name
        text = ""
        if let v = attributes["current"] { current?[name] = v }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "INFORMATION" {
            if let c = current { blocks.append(c) }
            current = nil
        } else if name == tag {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if current?[name] == nil && !t.isEmpty { current?[name] = t }
            tag = nil
        }
    }
}

struct Network: Identifiable, Hashable {
    var id: String { ssid }
    let ssid: String
    let security: String
    let encryption: String
    let channel: Int
    var suggested: Security {
        if security.lowercased() == "none" { return .open }
        return encryption.uppercased().contains("TKIP") ? .mixed : .wpa2
    }
}

struct LinkStatus {
    let state: String
    let error: String
    var connected: Bool { state == "Connected" }
    var explanation: String {
        switch error {
        case "SSID_NOT_FOUND": return "Netzwerk nicht gefunden. Name pruefen; der Drucker kann nur 2,4 GHz."
        case "INVALID_SECURITY": return "Verschluesselung oder Passwort passt nicht."
        case "IP_NOT_ALLOCATED": return "Verbunden, aber der Router hat keine IP-Adresse vergeben."
        case "WIRED_CONNECTED": return "Es steckt ein Netzwerkkabel im Drucker."
        default: return "Status: \(state.isEmpty ? "unbekannt" : state) \(error)"
        }
    }
}

struct Session {
    let link: PrinterLink
    var ids = false

    func command(_ op: Op, _ sub: UInt8) -> [UInt8] { [0x1B, ids ? 0x24 : 0x23, op.rawValue, sub, 0, 0, 0, 0] }

    /// `sizeSub`: Unterbefehl fuer die Laengenabfrage (die Daten kommen immer mit 1).
    func readXML(_ op: Op, sizeSub: UInt8 = 0) throws -> String {
        try link.write(command(op, sizeSub))
        let head = try link.read(8)
        guard head.count == 8 else { throw PrinterError("Unerwartete Antwort vom Drucker (\(hex(head))).") }
        let size = head[4...7].reduce(0) { $0 << 8 | Int($1) }
        guard size > 0, size < 1_000_000 else { throw PrinterError("Unerwartete Datenlaenge (\(hex(head))).") }
        try link.write(command(op, 1))
        var data: [UInt8] = []
        while data.count < size {
            let part = try link.read(size - data.count)
            if part.isEmpty { break }
            data += part
        }
        return String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
    }

    func writePacket(_ xml: String) throws -> [UInt8] {
        let body = Array(xml.utf8)
        guard body.count < 1 << 24 else { throw PrinterError("Daten zu gross.") }
        let n = body.count
        return [0x1B, ids ? 0x24 : 0x23, Op.set.rawValue, UInt8(n >> 16 & 0xFF), UInt8(n >> 8 & 0xFF), UInt8(n & 0xFF)] + body
    }

    func apply(_ s: WifiSettings) throws {
        try s.validate()
        try link.write(try writePacket(s.xml))
        let reply = try link.read(8)
        guard reply.count == 8, reply[5] == 2, reply[7] == 0 else {
            throw PrinterError("Der Drucker hat die Einstellungen nicht angenommen (\(hex(reply))).")
        }
    }

    func currentSettings() throws -> [String: String] {
        InfoParser.parse(try readXML(.current)).reduce(into: [:]) { $0.merge($1) { a, _ in a } }
    }

    func linkStatus() throws -> LinkStatus {
        let d = InfoParser.parse(try readXML(.link)).first ?? [:]
        return LinkStatus(state: d["LINK_STATUS_ADV"] ?? d["LINK_STATUS"] ?? "", error: d["ERROR_CODE"] ?? "")
    }

    /// Schnellsuche: starten (F1 00), auf "Scanned" warten, Liste holen (F1 02 / F1 01).
    func scanXML(pause: TimeInterval = 2) throws -> String {
        try link.write(command(.scan, 0))
        _ = try link.read(8)
        for _ in 0..<10 {
            Thread.sleep(forTimeInterval: pause)
            if (try? linkStatus())?.state == "Scanned" { break }
        }
        return try readXML(.scan, sizeSub: 2)
    }

    func networks(pause: TimeInterval = 2) throws -> [Network] {
        var seen = Set<String>()
        return InfoParser.parse(try scanXML(pause: pause)).compactMap { d in
            guard let n = d["SSID"], !n.isEmpty, d["OPMODE"] != "Ad-hoc", seen.insert(n).inserted else { return nil }
            return Network(ssid: n, security: d["SECURITY"] ?? "", encryption: d["ENCRYPTION"] ?? "",
                           channel: Int(d["CHANNEL"] ?? "") ?? 1)
        }.sorted { $0.ssid.localizedCaseInsensitiveCompare($1.ssid) == .orderedAscending }
    }

    static func usb() throws -> (Session, USBLink) {
        let l = try USBLink()
        l.wakeIfNeeded()
        let support = l.vendorString(request: 0xE0, value: 0x100)
        return (Session(link: l, ids: support.contains("IDS")), l)
    }
}

func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }

/// Entfernt Passwoerter, bevor etwas angezeigt wird.
func redact(_ s: String) -> String {
    s.replacingOccurrences(of: "(<(WPA_KEY|WEP_KEY|SECURITYKEY)[^>]*current=\")[^\"]*", with: "$1***",
                           options: .regularExpression)
}
