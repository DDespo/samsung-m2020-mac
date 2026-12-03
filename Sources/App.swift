import SwiftUI

@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments.dropFirst()
        if args.contains("--selftest") { exit(selfTest()) }
        if args.contains("--diagnose") { exit(diagnose(scan: args.contains("--scan"))) }
        SamsungWLANApp.main()
    }
}

/// Liest nur, aendert nichts am Drucker. Passwoerter werden ausgeblendet.
func diagnose(scan: Bool) -> Int32 {
    do {
        let (session, usb) = try Session.usb()
        print("Geraet:      \(usb.name)")
        print("Device-ID:   \(usb.deviceID)")
        print("Faehigkeit:  \(usb.vendorString(request: 0xE0, value: 0x100))")
        print("Status:      \(usb.vendorString(request: 0xE0, value: 0x1010))")
        print("Aktuell:     \(redact(try session.readXML(.current)))")
        print("Verbindung:  \(redact(try session.readXML(.link)))")
        if scan { print("Netzwerke:   \(redact(try session.scanXML()))") }
        return 0
    } catch {
        print("Fehler: \(error.localizedDescription)")
        return 1
    }
}

struct SamsungWLANApp: App {
    var body: some Scene {
        Window("Samsung WLAN", id: "main") { ContentView() }
            .windowResizability(.contentSize)
    }
}

@MainActor
final class Model: ObservableObject {
    @Published var busy = false
    @Published var message = "Drucker per USB anschliessen und einschalten, dann \"Drucker lesen\"."
    @Published var failed = false
    @Published var info: [(String, String)] = []
    @Published var networks: [Network] = []

    private func run<T: Sendable>(_ text: String, _ work: @escaping @Sendable () throws -> T,
                                  done: @escaping (T) -> Void) {
        busy = true
        failed = false
        message = text
        Task {
            do {
                let result = try await Task.detached(operation: work).value
                done(result)
            } catch {
                failed = true
                message = error.localizedDescription
            }
            busy = false
        }
    }

    func readPrinter() {
        info = []
        run("Lese Drucker ...", {
            let (session, usb) = try Session.usb()
            return (usb.name, try session.currentSettings())
        }) { (name, d) in
            let labels = [("SSID", "WLAN"), ("LINK_STATUS", "Verbindung"), ("IPADDRESS", "IP-Adresse"),
                          ("LINK_QUALITY", "Signal"), ("CHANNEL", "Kanal"), ("HOST_NAME", "Gerätename")]
            self.info = [("Drucker", name)] + labels.compactMap { key, label in d[key].map { (label, $0) } }
            self.message = "Drucker gefunden."
        }
    }

    func scan() {
        run("Der Drucker sucht Netzwerke ...", {
            let (session, usb) = try Session.usb()
            return try withExtendedLifetime(usb) { try session.networks() }
        }) { list in
            self.networks = list
            self.message = list.isEmpty ? "Keine Netzwerke gemeldet. Name bitte von Hand eingeben."
                                        : "\(list.count) Netzwerke gefunden."
        }
    }

    func apply(_ settings: WifiSettings) {
        run("Sende Einstellungen und warte auf die Verbindung (bis zu 90 Sekunden) ...", {
            try settings.validate()
            let (session, usb) = try Session.usb()
            return try withExtendedLifetime(usb) {
                try session.apply(settings)
                Thread.sleep(forTimeInterval: 8)
                var last = LinkStatus(state: "", error: "")
                for _ in 0..<30 {
                    if let s = try? session.linkStatus() {
                        last = s
                        if s.connected { break }
                    }
                    Thread.sleep(forTimeInterval: 2)
                }
                let now = (try? session.currentSettings()) ?? [:]
                return (last, now["SSID"], now["IPADDRESS"])
            }
        }) { (status, ssid, ip) in
            let ok = status.connected && ssid == settings.ssid
            self.failed = !ok
            self.message = ok
                ? "Verbunden\(ip.map { " – IP \($0)" } ?? ""). Du kannst das USB-Kabel abziehen."
                : "Einstellungen gesendet, aber keine Verbindung mit \"\(settings.ssid)\". \(status.explanation)"
        }
    }
}

struct ContentView: View {
    @StateObject private var model = Model()
    @State private var ssid = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var security = Security.wpa2
    @State private var channel = 1
    @State private var confirm = false

    private var settings: WifiSettings { WifiSettings(ssid: ssid, password: password, security: security, channel: channel) }

    var body: some View {
        Form {
            Section("Drucker") {
                ForEach(model.info, id: \.0) { LabeledContent($0.0, value: $0.1) }
                Button("Drucker lesen") { model.readPrinter() }
            }
            Section("Neues WLAN (nur 2,4 GHz)") {
                if !model.networks.isEmpty {
                    Picker("Gefundene Netze", selection: Binding(
                        get: { model.networks.first { $0.ssid == ssid } },
                        set: { n in if let n { ssid = n.ssid; security = n.suggested; channel = n.channel } })) {
                        Text("Bitte wählen").tag(Network?.none)
                        ForEach(model.networks) { Text($0.ssid).tag(Network?.some($0)) }
                    }
                }
                TextField("Netzwerkname", text: $ssid)
                Picker("Sicherheit", selection: $security) {
                    ForEach(Security.allCases) { Text($0.rawValue).tag($0) }
                }
                if security != .open {
                    if showPassword { TextField("Passwort", text: $password) }
                    else { SecureField("Passwort", text: $password) }
                    Toggle("Passwort anzeigen", isOn: $showPassword)
                }
                HStack {
                    Button("Netzwerke suchen") { model.scan() }
                    Spacer()
                    Button("Auf Drucker übertragen") { confirm = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(ssid.isEmpty || (security != .open && password.count < 8))
                }
            }
            Section {
                HStack(alignment: .top) {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(model.message)
                        .foregroundStyle(model.failed ? Color.red : Color.primary)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(model.busy)
        .frame(width: 460, height: 560)
        .confirmationDialog("WLAN des Druckers auf \"\(ssid)\" umstellen?", isPresented: $confirm) {
            Button("Übertragen") { model.apply(settings) }
            Button("Abbrechen", role: .cancel) {}
        }
    }
}
