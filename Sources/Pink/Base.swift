import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - Cores

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xff) / 255,
                  green: Double((hex >> 8) & 0xff) / 255,
                  blue: Double(hex & 0xff) / 255,
                  opacity: opacity)
    }
}

enum Tema {
    static let rosa = Color(hex: 0xef6f93)
    static func fundo(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0x1c1b1e) : Color(hex: 0xfbfaf9) }
    static func tinta(_ s: ColorScheme) -> Color { s == .dark ? Color(hex: 0xf2efec) : Color(hex: 0x221f24) }
    static func sutil(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05) }
    static func linha(_ s: ColorScheme) -> Color { s == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08) }
    static let fala = Font.system(size: 13, weight: .medium, design: .rounded)
}

// MARK: - Atalho

struct Atalho: Codable, Equatable {
    var tecla: UInt32
    var mods: UInt32 // Carbon (optionKey, shiftKey, cmdKey, controlKey)

    static let barra = Atalho(tecla: UInt32(kVK_Space), mods: UInt32(optionKey))
    /// O atalho antigo da barra, trocado por ⌥Espaço em 2026-11-25.
    static let barraAntiga = Atalho(tecla: UInt32(kVK_ANSI_P), mods: UInt32(optionKey | shiftKey))
    static let voz = Atalho(tecla: UInt32(kVK_ANSI_V), mods: UInt32(optionKey | shiftKey))

    var texto: String {
        var s = ""
        if mods & UInt32(controlKey) != 0 { s += "⌃" }
        if mods & UInt32(optionKey) != 0 { s += "⌥" }
        if mods & UInt32(shiftKey) != 0 { s += "⇧" }
        if mods & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + Atalho.nomeTecla(tecla)
    }

    static func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        return m
    }

    static func nomeTecla(_ k: UInt32) -> String {
        let mapa: [Int: String] = [
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
            kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
            kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
            kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_Space: "Espaço", kVK_Return: "↩", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
            kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_ANSI_Period: ".", kVK_ANSI_Comma: ",",
            kVK_ANSI_Slash: "/", kVK_ANSI_Semicolon: ";",
        ]
        return mapa[Int(k)] ?? "#\(k)"
    }
}

// MARK: - Preferências

final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    @Published var cofre: String { didSet { d.set(cofre, forKey: "cofre") } }
    @Published var claude: String { didSet { d.set(claude, forKey: "claude") } }
    @Published var python: String { didSet { d.set(python, forKey: "python") } }
    @Published var mostrarIlha: Bool { didSet { d.set(mostrarIlha, forKey: "mostrarIlha") } }
    @Published var whisper: String { didSet { d.set(whisper, forKey: "whisper") } }
    @Published var mascote: Bool { didSet { d.set(mascote, forKey: "mascote") } }
    @Published var atalhoBarra: Atalho { didSet { salvar(atalhoBarra, "atalhoBarra"); NotificationCenter.default.post(name: .atalhosMudaram, object: nil) } }
    @Published var atalhoVoz: Atalho { didSet { salvar(atalhoVoz, "atalhoVoz"); NotificationCenter.default.post(name: .atalhosMudaram, object: nil) } }
    /// Pink fixo na Dock (app normal), além do ícone na barra de menu.
    @Published var dock: Bool { didSet { d.set(dock, forKey: "dock") } }
    /// Nomes que o whisper erra, separados por vírgula (Joana, Torre A 505, Horizonte...).
    @Published var dicionario: String { didSet { d.set(dicionario, forKey: "dicionario") } }
    /// Quantas vezes por dia o mascote pode aparecer sem ser chamado.
    @Published var avisosPorDia: Int { didSet { d.set(avisosPorDia, forKey: "avisosPorDia") } }
    @Published var boletimManha: Int { didSet { d.set(boletimManha, forKey: "boletimManha") } }   // hora
    @Published var boletimTarde: Int { didSet { d.set(boletimTarde, forKey: "boletimTarde") } }
    /// Perguntar se grava quando o Meet, Teams ou Zoom liga o microfone.
    @Published var perguntarChamada: Bool { didSet { d.set(perguntarChamada, forKey: "perguntarChamada") } }
    /// A Conversa responde em voz também.
    @Published var falarRespostas: Bool { didSet { d.set(falarRespostas, forKey: "falarRespostas") } }
    /// Modelo das respostas, atas e fichas do Pink. Sonnet por padrão; o Opus custa umas 3 vezes mais.
    @Published var modeloIA: String { didSet { d.set(modeloIA, forKey: "modeloIA") } }

    private init() {
        let home = NSHomeDirectory()
        cofre = d.string(forKey: "cofre") ?? home + "/memoria/Memória"
        claude = d.string(forKey: "claude") ?? Prefs.acharClaude()
        python = d.string(forKey: "python") ?? Prefs.acharPython()
        mostrarIlha = d.object(forKey: "mostrarIlha") as? Bool ?? true
        whisper = d.string(forKey: "whisper") ?? "small"
        mascote = d.bool(forKey: "mascote")
        atalhoBarra = Prefs.ler(d, "atalhoBarra") ?? .barra
        atalhoVoz = Prefs.ler(d, "atalhoVoz") ?? .voz
        dock = d.object(forKey: "dock") as? Bool ?? true
        dicionario = d.string(forKey: "dicionario") ?? ""
        avisosPorDia = d.object(forKey: "avisosPorDia") as? Int ?? 3
        boletimManha = d.object(forKey: "boletimManha") as? Int ?? 9
        boletimTarde = d.object(forKey: "boletimTarde") as? Int ?? 18
        perguntarChamada = d.object(forKey: "perguntarChamada") as? Bool ?? true
        falarRespostas = d.bool(forKey: "falarRespostas")
        modeloIA = d.string(forKey: "modeloIA") ?? "sonnet"
        if atalhoBarra == .barraAntiga { atalhoBarra = .barra; salvar(.barra, "atalhoBarra") }
    }

    private func salvar(_ a: Atalho, _ k: String) { d.set(try? JSONEncoder().encode(a), forKey: k) }
    private static func ler(_ d: UserDefaults, _ k: String) -> Atalho? {
        guard let data = d.data(forKey: k) else { return nil }
        return try? JSONDecoder().decode(Atalho.self, from: data)
    }

    /// Pasta irmã do cofre, onde ficam áudios e transcrições.
    var foraDoCofre: String { (cofre as NSString).deletingLastPathComponent + "/_fora-do-cofre" }
    var audios: String { foraDoCofre + "/audios" }

    static let candidatosClaude = [NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    static let candidatosPython = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"]

    static func acharClaude() -> String {
        if let p = Shell.which("claude") { return p }
        return candidatosClaude.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/opt/homebrew/bin/claude"
    }
    static func acharPython() -> String {
        candidatosPython.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"
    }
}

extension Notification.Name {
    static let atalhosMudaram = Notification.Name("pink.atalhosMudaram")
    static let mascoteMenu = Notification.Name("pink.mascoteMenu")
    static let pendenciasMudaram = Notification.Name("pink.pendenciasMudaram")
}

// MARK: - Processos

struct Saida {
    let codigo: Int32
    let out: String
    let err: String
    var ok: Bool { codigo == 0 }
    var tudo: String { [out, err].filter { !$0.isEmpty }.joined(separator: "\n") }
}

enum Shell {
    static var ambiente: [String: String] {
        var e = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        let atual = (e["PATH"] ?? "").split(separator: ":").map(String.init)
        var visto = Set<String>()
        e["PATH"] = (extra + atual).filter { visto.insert($0).inserted }.joined(separator: ":")
        e["PYTHONIOENCODING"] = "utf-8"
        e["LANG"] = e["LANG"] ?? "pt_BR.UTF-8"
        e["LC_ALL"] = e["LC_ALL"] ?? "pt_BR.UTF-8"
        return e
    }

    static func which(_ nome: String) -> String? {
        for dir in (ambiente["PATH"] ?? "").split(separator: ":") {
            let p = "\(dir)/\(nome)"
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    /// Resolve "python3" ou um caminho absoluto num executável.
    static func resolver(_ exe: String) -> String {
        if exe.contains("/") { return exe }
        return which(exe) ?? exe
    }

    static func rodar(_ exe: String, _ args: [String], cwd: String? = nil, env extra: [String: String] = [:]) async -> Saida {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: resolver(exe))
                p.arguments = args
                if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
                var env = ambiente
                for (k, v) in extra { env[k] = v }
                p.environment = env
                let o = Pipe(), e = Pipe()
                p.standardOutput = o
                p.standardError = e
                p.standardInput = FileHandle.nullDevice
                do { try p.run() } catch {
                    cont.resume(returning: Saida(codigo: -1, out: "", err: error.localizedDescription))
                    return
                }
                let grupo = DispatchGroup()
                let caixa = Caixa()
                grupo.enter()
                DispatchQueue.global().async { caixa.out = o.fileHandleForReading.readDataToEndOfFile(); grupo.leave() }
                grupo.enter()
                DispatchQueue.global().async { caixa.err = e.fileHandleForReading.readDataToEndOfFile(); grupo.leave() }
                p.waitUntilExit()
                grupo.wait()
                cont.resume(returning: Saida(codigo: p.terminationStatus,
                                             out: String(decoding: caixa.out, as: UTF8.self),
                                             err: String(decoding: caixa.err, as: UTF8.self)))
            }
        }
    }

    private final class Caixa: @unchecked Sendable { var out = Data(); var err = Data() }
}

// MARK: - Datas

enum Hoje {
    static var iso: String { formatar(Date()) }
    static func formatar(_ d: Date, _ f: String = "yyyy-MM-dd") -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "pt_BR")
        df.dateFormat = f
        return df.string(from: d)
    }
    static var diaDaSemana: String { formatar(Date(), "EEEE") }
}

func tempoTexto(_ s: TimeInterval) -> String {
    let t = Int(max(0, s))
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
