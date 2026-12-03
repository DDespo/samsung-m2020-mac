import Foundation

/// Simulierter Drucker: prueft Paketaufbau und Auswertung ohne Hardware.
final class FakePrinter: PrinterLink {
    var sent: [[UInt8]] = []
    var replies: [[UInt8]]
    init(_ replies: [[UInt8]]) { self.replies = replies }
    func write(_ bytes: [UInt8]) throws { sent.append(bytes) }
    func read(_ max: Int) throws -> [UInt8] {
        if replies.isEmpty { throw PrinterError("keine Antwort") }
        var r = replies.removeFirst()
        if r.count > max { replies.insert(Array(r[max...]), at: 0); r = Array(r[..<max]) }
        return r
    }
}

func selfTest() -> Int32 {
    var failures = 0
    func check(_ ok: Bool, _ name: String) {
        print("\(ok ? "ok  " : "FAIL") \(name)")
        if !ok { failures += 1 }
    }
    func xmlReply(_ x: String) -> [[UInt8]] {
        let n = x.utf8.count
        return [[0, 0, 0, 0, 0, 0, UInt8(n >> 8), UInt8(n & 0xFF)], Array(x.utf8)]
    }

    let s = WifiSettings(ssid: "Haus & <Hof>", password: "geheim\"'123", security: .wpa2, channel: 6)
    check(s.xml.contains("<SSID current=\"Haus &amp; &lt;Hof&gt;\"/>"), "SSID wird maskiert")
    check(s.xml.contains("<WPA_KEY current=\"geheim&quot;&apos;123\"/>"), "Passwort wird maskiert")
    check(XMLParser(data: Data(s.xml.utf8)).parse(), "XML ist wohlgeformt")
    check(InfoParser.parse(s.xml).first?["SSID"] == s.ssid, "XML-Rundlauf")
    check(!redact(s.xml).contains("geheim"), "Passwort wird in Ausgaben ausgeblendet")
    check((try? WifiSettings(ssid: "a", password: "kurz", security: .wpa2).validate()) == nil, "kurzes Passwort abgelehnt")
    check((try? WifiSettings(ssid: "a", password: "", security: .open).validate()) != nil, "offenes Netz erlaubt")

    do {
        let ok = FakePrinter([[0, 0, 0, 0, 0, 2, 0, 0]])
        try Session(link: ok).apply(s)
        let p = ok.sent[0]
        let n = Int(p[3]) << 16 | Int(p[4]) << 8 | Int(p[5])
        check(Array(p[0...2]) == [0x1B, 0x23, 0xF2], "Schreibbefehl")
        check(n == p.count - 6 && n == s.xml.utf8.count, "Laengenfeld")

        let bad = FakePrinter([[0, 0, 0, 0, 0, 1, 0, 0]])
        check((try? Session(link: bad).apply(s)) == nil, "Ablehnung wird erkannt")

        let list = "<?xml version=\"1.0\"?><root><PRINTERSETTINGSINFO>"
            + "<INFORMATION><SSID current=\"Zuhause\"/><SECURITY current=\"WPA2\"/><ENCRYPTION current=\"AES\"/><CHANNEL current=\"11\"/></INFORMATION>"
            + "<INFORMATION><SSID current=\"Gast\"/><SECURITY current=\"None\"/></INFORMATION>"
            + "<INFORMATION><SSID current=\"adhoc\"/><OPMODE current=\"Ad-hoc\"/></INFORMATION>"
            + "</PRINTERSETTINGSINFO></root>"
        let scan = FakePrinter([[0, 0, 0, 0, 0, 0, 0, 0]]
            + xmlReply("<root><INFORMATION><LINK_STATUS current=\"Scanned\"/></INFORMATION></root>") + xmlReply(list))
        let nets = try Session(link: scan).networks(pause: 0)
        check(nets.map(\.ssid) == ["Gast", "Zuhause"] && nets[1].channel == 11 && nets[0].suggested == .open, "Netzwerkliste")
        check(scan.sent.map { [$0[2], $0[3]] } == [[0xF1, 0], [0xF3, 0], [0xF3, 1], [0xF1, 2], [0xF1, 1]], "Lesebefehle")

        let st = FakePrinter(xmlReply("<root><INFORMATION><LINK_STATUS current=\"Disconnected\"/><ERROR_CODE current=\"SSID_NOT_FOUND\"/></INFORMATION></root>"))
        let status = try Session(link: st).linkStatus()
        check(!status.connected && status.error == "SSID_NOT_FOUND", "Verbindungsstatus")
    } catch {
        check(false, "Ausnahme: \(error.localizedDescription)")
    }
    print(failures == 0 ? "Alle Tests bestanden." : "\(failures) Test(s) fehlgeschlagen.")
    return failures == 0 ? 0 : 1
}
