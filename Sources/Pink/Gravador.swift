import AVFoundation
import Foundation

/// Grava m4a/AAC em _fora-do-cofre/audios. Reunião grava em pedaços de 5 min pra não perder nada se cair.
@MainActor
final class Gravador: NSObject, ObservableObject {
    static let shared = Gravador()

    @Published private(set) var gravando = false
    @Published private(set) var nivel: Float = 0
    @Published private(set) var inicio: Date?

    private var recorder: AVAudioRecorder?
    private var medidor: Timer?
    private var pedacos: [URL] = []
    private var base = ""
    private var emPedacos = false
    private var trocaPedaco: Timer?

    static let duracaoPedaco: TimeInterval = 300

    func permissao() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
    }

    private var ajustes: [String: Any] {
        [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
         AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue, AVEncoderBitRateKey: 64000]
    }

    /// Começa a gravar. `sufixo` é "voz" ou "reuniao".
    func comecar(sufixo: String, pedacos: Bool) async throws {
        guard await permissao() else {
            Permissoes.shared.atualizar()
            if Permissoes.shared.microfone == .negado { Permissoes.shared.abrirAjustesMicrofone() }
            throw NSError(domain: "pink", code: 1, userInfo: [NSLocalizedDescriptionKey: "Sem acesso ao microfone. Libere em Ajustes, Privacidade, Microfone; se já liberou, reabra o Pink pelo menu."])
        }
        try FileManager.default.createDirectory(atPath: Prefs.shared.audios, withIntermediateDirectories: true)
        base = "\(Hoje.formatar(Date(), "yyyy-MM-dd-HH-mm"))-\(sufixo)"
        emPedacos = pedacos
        self.pedacos = []
        try abrirPedaco()
        gravando = true
        inicio = Date()
        medidor = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.medir() }
        }
        if pedacos {
            trocaPedaco = Timer.scheduledTimer(withTimeInterval: Gravador.duracaoPedaco, repeats: true) { [weak self] _ in
                Task { @MainActor in try? self?.abrirPedaco() }
            }
        }
    }

    private func abrirPedaco() throws {
        recorder?.stop()
        let nome = emPedacos ? "\(base)-parte\(String(format: "%02d", pedacos.count + 1)).m4a" : "\(base).m4a"
        let url = URL(fileURLWithPath: Prefs.shared.audios).appendingPathComponent(nome)
        let r = try AVAudioRecorder(url: url, settings: ajustes)
        r.isMeteringEnabled = true
        guard r.record() else { throw NSError(domain: "pink", code: 2, userInfo: [NSLocalizedDescriptionKey: "Não consegui começar a gravar."]) }
        recorder = r
        pedacos.append(url)
    }

    private func medir() {
        guard let r = recorder else { return }
        r.updateMeters()
        let db = r.averagePower(forChannel: 0) // -160...0
        let n = max(0, min(1, (db + 50) / 50))
        nivel = nivel * 0.6 + n * 0.4
        Estado.shared.nivel = nivel
    }

    /// Para e devolve o arquivo final (pedaços juntados com ffmpeg quando é reunião).
    func parar() async -> URL? {
        medidor?.invalidate(); trocaPedaco?.invalidate()
        recorder?.stop(); recorder = nil
        gravando = false
        nivel = 0
        guard !pedacos.isEmpty else { return nil }
        if pedacos.count == 1 {
            if emPedacos {
                let final = URL(fileURLWithPath: Prefs.shared.audios).appendingPathComponent("\(base).m4a")
                try? FileManager.default.moveItem(at: pedacos[0], to: final)
                return final
            }
            return pedacos[0]
        }
        let final = URL(fileURLWithPath: Prefs.shared.audios).appendingPathComponent("\(base).m4a")
        let lista = URL(fileURLWithPath: Prefs.shared.audios).appendingPathComponent("\(base)-lista.txt")
        let conteudo = pedacos.map { "file '\($0.path.replacingOccurrences(of: "'", with: "'\\''"))'" }.joined(separator: "\n")
        try? conteudo.write(to: lista, atomically: true, encoding: .utf8)
        let s = await Shell.rodar("ffmpeg", ["-y", "-loglevel", "error", "-f", "concat", "-safe", "0", "-i", lista.path, "-c", "copy", final.path])
        try? FileManager.default.removeItem(at: lista)
        if s.ok {
            for p in pedacos { try? FileManager.default.removeItem(at: p) }
            return final
        }
        return pedacos.first // não perde nada: os pedaços ficam na pasta
    }

    func cancelar() {
        medidor?.invalidate(); trocaPedaco?.invalidate()
        recorder?.stop(); recorder = nil
        gravando = false
        nivel = 0
    }
}

enum Transcricao {
    enum Erro: LocalizedError {
        case semFFmpeg, semWhisper(String), falhou(String)
        var errorDescription: String? {
            switch self {
            case .semFFmpeg: return "Falta o ffmpeg. Rode no Terminal brew install ffmpeg"
            case .semWhisper(let cmd): return "Falta o faster-whisper. Rode no Terminal \(cmd)"
            case .falhou(let m): return m
            }
        }
    }

    /// Roda transcrever.py, tentando os pythons até achar um com faster-whisper.
    static func transcrever(_ audio: URL) async throws -> String {
        let script = Prefs.shared.cofre + "/_sistema/transcrever.py"
        var candidatos = [Prefs.shared.python] + Prefs.candidatosPython
        var visto = Set<String>()
        candidatos = candidatos.filter { visto.insert(Shell.resolver($0)).inserted }
        for py in candidatos where FileManager.default.isExecutableFile(atPath: Shell.resolver(py)) {
            let s = await Shell.rodar(py, [script, audio.path], cwd: Prefs.shared.cofre, env: ["WHISPER_MODELO": Prefs.shared.whisper])
            switch s.codigo {
            case 0: return s.out.trimmingCharacters(in: .whitespacesAndNewlines)
            case 3: throw Erro.semFFmpeg
            case 4: continue
            default: throw Erro.falhou(String(s.tudo.suffix(300)))
            }
        }
        throw Erro.semWhisper("python3 -m pip install --user faster-whisper")
    }
}
