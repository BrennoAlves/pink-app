import AppKit
import AVFoundation
import CoreAudio
import Foundation

/// Grava m4a/AAC em _fora-do-cofre/audios. Reunião grava em pedaços de 5 min pra não perder nada se cair.
/// Pausar não fecha o arquivo; marcar põe um alfinete no tempo gravado (sem contar as pausas).
@MainActor
final class Gravador: NSObject, ObservableObject {
    static let shared = Gravador()

    @Published private(set) var gravando = false
    @Published private(set) var pausado = false
    @Published private(set) var nivel: Float = 0
    @Published private(set) var inicio: Date?
    @Published private(set) var marcas: [Marca] = []
    /// Tempo já gravado antes da pausa atual (o cronômetro soma com o trecho corrente).
    @Published private(set) var acumulado: TimeInterval = 0
    @Published private(set) var trechoDesde: Date?
    /// Base do arquivo da gravação em andamento (ex. 2026-11-25-11-01-reuniao).
    @Published private(set) var base = ""
    /// Avisos pra quem mostra (ex. "parei por silêncio").
    var aoParadaAutomatica: (String) -> Void = { _ in }

    private var recorder: AVAudioRecorder?
    private var medidor: Timer?
    private var pedacos: [URL] = []
    private var emPedacos = false
    private var trocaPedaco: Timer?
    private var silencioDesde: Date?

    static let duracaoPedaco: TimeInterval = 300
    /// Reunião para sozinha depois disso em silêncio.
    static let limiteSilencio: TimeInterval = 15 * 60

    var tempo: TimeInterval { acumulado + (trechoDesde.map { Date().timeIntervalSince($0) } ?? 0) }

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
        base = "\(Hoje.formatar(Date(), "yyyy-MM-dd-HH-mm-ss"))-\(sufixo)"
        emPedacos = pedacos
        self.pedacos = []
        marcas = []
        acumulado = 0
        silencioDesde = nil
        try abrirPedaco()
        gravando = true
        pausado = false
        inicio = Date()
        trechoDesde = Date()
        medidor = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.medir() }
        }
        if pedacos {
            trocaPedaco = Timer.scheduledTimer(withTimeInterval: Gravador.duracaoPedaco, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.pausado else { return }
                    try? self.abrirPedaco()
                }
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

    func pausar() {
        guard gravando, !pausado else { return }
        recorder?.pause()
        acumulado = tempo
        trechoDesde = nil
        pausado = true
        nivel = 0
    }

    func retomar() {
        guard gravando, pausado else { return }
        recorder?.record()
        trechoDesde = Date()
        pausado = false
        silencioDesde = nil
    }

    func alternarPausa() { pausado ? retomar() : pausar() }

    func marcar(_ texto: String = "") {
        guard gravando else { return }
        marcas.append(Marca(t: tempo, texto: texto.trimmingCharacters(in: .whitespaces)))
    }

    private func medir() {
        guard let r = recorder, !pausado else { return }
        r.updateMeters()
        let db = r.averagePower(forChannel: 0) // -160...0
        let n = max(0, min(1, (db + 50) / 50))
        nivel = nivel * 0.6 + n * 0.4
        // reunião em silêncio por muito tempo: para e avisa
        guard emPedacos else { return }
        if n < 0.08 {
            if silencioDesde == nil { silencioDesde = Date() }
            if let s = silencioDesde, Date().timeIntervalSince(s) > Gravador.limiteSilencio {
                silencioDesde = nil
                aoParadaAutomatica("Fiquei 15 minutos sem ouvir nada e parei a gravação.")
            }
        } else {
            silencioDesde = nil
        }
    }

    /// Para e devolve o arquivo final (pedaços juntados com ffmpeg quando é reunião).
    func parar() async -> URL? {
        let duracao = tempo
        medidor?.invalidate(); trocaPedaco?.invalidate()
        recorder?.stop(); recorder = nil
        gravando = false
        pausado = false
        nivel = 0
        acumulado = duracao
        trechoDesde = nil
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

    /// Para sem guardar nada: apaga os pedaços gravados.
    func descartar() {
        let arquivos = pedacos
        cancelar()
        for p in arquivos { try? FileManager.default.removeItem(at: p) }
        pedacos = []
        marcas = []
        acumulado = 0
    }

    func cancelar() {
        medidor?.invalidate(); trocaPedaco?.invalidate()
        recorder?.stop(); recorder = nil
        gravando = false
        pausado = false
        trechoDesde = nil
        nivel = 0
    }
}

/// Percebe quando uma chamada (Meet, Teams, Zoom, WhatsApp...) liga o microfone, pra perguntar se grava.
/// Não fica checando: o macOS avisa quando qualquer microfone liga ou desliga (inclusive fone e câmera,
/// não só o microfone padrão). Não grava nada sozinho.
@MainActor
final class DetectorChamada: ObservableObject {
    static let shared = DetectorChamada()
    @Published private(set) var microfoneEmUso = false
    /// App de chamada na frente quando o microfone ligou, pra pergunta dizer qual é.
    @Published private(set) var app: String?
    var aoComecarChamada: () -> Void = {}
    var aoAcabarChamada: () -> Void = {}
    /// Quando a última gravação do Pink acabou (o microfone ainda aparece "em uso" por uns segundos).
    var ultimaGravacao = Date.distantPast

    private var ouvidos: Set<AudioObjectID> = []
    private var confirmar: DispatchWorkItem?
    private var avisou = false
    /// Quanto o microfone tem que ficar ligado pra contar como chamada (ditado e áudio de WhatsApp não contam).
    var espera: TimeInterval = 8

    func ligar() {
        var end = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        // fone ou câmera conectou: passa a escutar o aparelho novo também
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &end, DispatchQueue.main) { _, _ in
            MainActor.assumeIsolated { DetectorChamada.shared.escutarAparelhos(); DetectorChamada.shared.mudou() }
        }
        escutarAparelhos()
        mudou()
    }

    private func escutarAparelhos() {
        for id in DetectorChamada.entradas() where !ouvidos.contains(id) {
            var end = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            let ok = AudioObjectAddPropertyListenerBlock(id, &end, DispatchQueue.main) { _, _ in
                MainActor.assumeIsolated { DetectorChamada.shared.mudou() }
            }
            if ok == noErr { ouvidos.insert(id) }
        }
    }

    /// Algum microfone ligou ou desligou.
    func mudou() {
        if Gravador.shared.gravando { ultimaGravacao = Date() }
        let ligado = DetectorChamada.algumMicrofoneLigado()
        let emUso = ligado && !Gravador.shared.gravando && Date().timeIntervalSince(ultimaGravacao) > 20
        confirmar?.cancel()
        if emUso {
            guard !avisou else { return }
            let w = DispatchWorkItem { [weak self] in
                guard let self, DetectorChamada.algumMicrofoneLigado(), !Gravador.shared.gravando else { return }
                self.avisou = true
                self.microfoneEmUso = true
                self.app = DetectorChamada.appDeChamada()
                self.aoComecarChamada()
            }
            confirmar = w
            DispatchQueue.main.asyncAfter(deadline: .now() + espera, execute: w)
        } else if !ligado || Gravador.shared.gravando {
            if avisou || microfoneEmUso { aoAcabarChamada() }
            avisou = false
            microfoneEmUso = false
            app = nil
        }
    }

    /// Todos os aparelhos com entrada de som (microfone do Mac, fone, câmera, interface).
    nonisolated static func entradas() -> [AudioObjectID] {
        var end = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var tam = UInt32(0)
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &end, 0, nil, &tam) == noErr, tam > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(tam) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &end, 0, nil, &tam, &ids) == noErr else { return [] }
        return ids.filter { id in
            var e = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams,
                                               mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var t = UInt32(0)
            return AudioObjectGetPropertyDataSize(id, &e, 0, nil, &t) == noErr && t > 0
        }
    }

    nonisolated static func algumMicrofoneLigado() -> Bool {
        entradas().contains { id in
            var end = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var rodando = UInt32(0)
            var tam = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(id, &end, 0, nil, &tam, &rodando) == noErr && rodando != 0
        }
    }

    static let appsDeChamada: [String: String] = [
        "us.zoom.xos": "Zoom", "com.microsoft.teams2": "Teams", "com.microsoft.teams": "Teams", "com.apple.FaceTime": "FaceTime",
        "net.whatsapp.WhatsApp": "WhatsApp", "desktop.WhatsApp": "WhatsApp", "com.tinyspeck.slackmacgap": "Slack",
        "com.cisco.webexmeetingsapp": "Webex", "com.hnc.Discord": "Discord", "com.google.Chrome.app.kjgfgldnnfoeklkmfkjfagphfepbbdan": "Meet",
    ]

    /// O app de chamada que está na frente, se for um conhecido.
    static func appDeChamada() -> String? {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return nil }
        return appsDeChamada[id]
    }
}

enum Transcricao {
    enum Erro: LocalizedError {
        case semFFmpeg, semWhisper(String), falhou(String), pausada
        var errorDescription: String? {
            switch self {
            case .semFFmpeg: return "Falta o ffmpeg. Rode no Terminal brew install ffmpeg"
            case .semWhisper(let cmd): return "Falta o faster-whisper. Rode no Terminal \(cmd)"
            case .falhou(let m): return m
            case .pausada: return "Transcrição pausada. Continua de onde parou."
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
            var env = ["WHISPER_MODELO": Prefs.shared.whisper, "WHISPER_DICAS": Prefs.shared.dicionario]
            var semWhisper = false
            // 6 = um bloco travou: tenta de novo no modo estrito, a partir desse bloco (os prontos ficam)
            tentativas: for tentativa in 0..<3 {
                let s = await Shell.rodar(py, [script, audio.path], cwd: Prefs.shared.cofre, env: env)
                switch s.codigo {
                case 0: return s.out.trimmingCharacters(in: .whitespacesAndNewlines)
                case 3: throw Erro.semFFmpeg
                case 4: semWhisper = true; break tentativas
                case 5: throw Erro.pausada
                case 6 where tentativa < 2: env["WHISPER_ESTRITO"] = "1"
                default: throw Erro.falhou(String(s.tudo.suffix(300)))
                }
            }
            if semWhisper { continue }
            throw Erro.falhou("A transcrição travou três vezes no mesmo trecho. Os trechos prontos ficaram guardados; tente de novo.")
        }
        throw Erro.semWhisper("python3 -m pip install --user faster-whisper")
    }
}
