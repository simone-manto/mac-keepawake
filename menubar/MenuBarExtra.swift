import SwiftUI
import AppKit

// keepawake-menubar — versione moderna con MenuBarExtra (macOS 13+).
// Su macOS 26 (Tahoe) NSStatusItem viene creato ma piazzato fuori schermo
// (screen=nil): MenuBarExtra e' l'API corretta e registra l'item in barra.

@MainActor
final class KeepAwakeModel: ObservableObject {
    @Published var active = false

    init() {
        refresh()
        Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = ["-g"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(data: data, encoding: .utf8) ?? ""
            p.waitUntilExit()
            var state = 0
            for line in text.split(separator: "\n") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).filter { !$0.isEmpty }
                if parts.count >= 2, parts[0] == "SleepDisabled" {
                    state = String(parts[1]) == "1" ? 1 : 0
                }
            }
            active = (state == 1)
            if active { ensureCaffeinate() }
        } catch {
            log("pmset errore: \(error)")
        }
    }

    // SleepDisabled sopravvive a tutto, il `caffeinate -dimsu` del toggle no:
    // se muore (kill, riavvio di Karabiner...) resta un ⚡️ che mente, con lo
    // schermo che si spegne e si blocca. Se manca, lo si riavvia.
    func ensureCaffeinate() {
        let check = Process()
        check.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        check.arguments = ["-f", "caffeinate -dimsu"]
        check.standardOutput = Pipe()
        check.standardError = Pipe()
        guard (try? check.run()) != nil else { return }
        check.waitUntilExit()
        if check.terminationStatus == 0 { return }

        // stessa riga di comando del toggle, cosi' il suo pkill la trova
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "nohup caffeinate -dimsu >/dev/null 2>&1 &"]
        do {
            try p.run()
            p.waitUntilExit()
            log("caffeinate -dimsu assente con SleepDisabled=1: riavviato")
        } catch {
            log("riavvio caffeinate errore: \(error)")
        }
    }

    func toggle() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/Users/simone/.local/bin/keepawake-toggle")
        try? p.run()
        p.waitUntilExit()
        refresh()
    }
}

@main
struct KeepAwakeApp: App {
    @StateObject private var model = KeepAwakeModel()

    var body: some Scene {
        MenuBarExtra {
            Button(action: { model.toggle() }) {
                Text(model.active ? "Disattiva KeepAwake (F5)" : "Attiva KeepAwake (F5)")
            }
            Divider()
            Text(model.active ? "⚡️ Stato: ATTIVO — il Mac non dorme" : "☕️ Stato: spento — sonno normale")
            Divider()
            Button("Esci") { NSApp.terminate(nil) }
        } label: {
            Text(model.active ? "⚡️" : "")
        }
        .menuBarExtraStyle(.menu)
    }
}

let LOGPATH = "/tmp/keepawake-menubar.log"
func log(_ msg: String) {
    let line = "\(Date()) \(msg)\n"
    if let data = line.data(using: .utf8),
       let h = FileHandle(forWritingAtPath: LOGPATH) {
        h.seekToEndOfFile()
        h.write(data)
    } else {
        try? line.write(toFile: LOGPATH, atomically: false, encoding: .utf8)
    }
}
