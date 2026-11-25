import Foundation
@testable import Pink

/// Adaptador de teste do cérebro: responde saídas prontas e anota cada chamada.
final class CerebroFalso: ExecutorCerebro, @unchecked Sendable {
    private let trava = NSLock()
    private var _chamadas: [[String]] = []
    /// Resposta por comando (primeiro argumento). Sem resposta, sai 0 com "ok".
    var respostas: [String: Saida] = [:]

    init() { Cerebro.aoGravar = { _ in } } // teste não escreve no Histórico de verdade

    var chamadas: [[String]] { trava.lock(); defer { trava.unlock() }; return _chamadas }

    func rodar(_ args: [String]) async -> Saida {
        trava.withLock {
            _chamadas.append(args)
            return respostas[args.first ?? ""] ?? Saida(codigo: 0, out: "ok", err: "")
        }
    }
}

/// Adaptador de teste da IA: repete um stream-json gravado pelo mesmo LeitorStream da produção.
/// Como o claude de verdade, começar uma chamada cancela a anterior.
@MainActor
final class ReplayIA: @MainActor ConsultaIA {
    /// Linhas por prompt: a primeira chave contida no prompt ganha.
    var roteiros: [(contem: String, linhas: [String])] = []
    var atrasoPorLinha: Duration = .zero
    private var geracao = 0

    func rodar(_ prompt: String, aoTexto: @escaping (String) -> Void, aoFerramenta: @escaping (String) -> Void) async throws -> String {
        geracao += 1
        let minha = geracao
        let linhas = roteiros.first { prompt.contains($0.contem) }?.linhas ?? []
        var leitor = LeitorStream()
        for l in linhas {
            if atrasoPorLinha > .zero { try? await Task.sleep(for: atrasoPorLinha) }
            if geracao != minha { throw ErroIA.cancelado }
            for e in leitor.alimentar(Data((l + "\n").utf8)) {
                switch e {
                case .texto(let t): aoTexto(t)
                case .ferramenta(let f): aoFerramenta(f)
                }
            }
        }
        if geracao != minha { throw ErroIA.cancelado }
        return try leitor.desfecho(codigo: 0, stderr: "").get()
    }

    func cancelar() { geracao += 1 }
}

/// Monta um stream-json como o do `claude -p --output-format stream-json --include-partial-messages`.
enum Stream {
    static func ferramenta(_ nome: String) -> String {
        #"{"type":"stream_event","event":{"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"t1","name":"mcp__cerebro__\#(nome)","input":{}}}}"#
    }
    static func texto(_ t: String) -> String {
        let j = String(data: try! JSONSerialization.data(withJSONObject: [t]), encoding: .utf8)!.dropFirst().dropLast()
        return #"{"type":"stream_event","event":{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":\#(j)}}}"#
    }
    static func resultado(_ t: String) -> String {
        let j = String(data: try! JSONSerialization.data(withJSONObject: [t]), encoding: .utf8)!.dropFirst().dropLast()
        return #"{"type":"result","subtype":"success","is_error":false,"result":\#(j)}"#
    }
    static func erro(_ t: String) -> String {
        let j = String(data: try! JSONSerialization.data(withJSONObject: [t]), encoding: .utf8)!.dropFirst().dropLast()
        return #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":\#(j)}"#
    }
    /// Resposta completa: ferramenta, o texto em pedaços e o resultado.
    static func resposta(_ t: String, pedacos: Int = 3) -> [String] {
        let chars = Array(t)
        let n = max(1, chars.count / pedacos)
        var linhas = [ferramenta("buscar")]
        var i = 0
        while i < chars.count { linhas.append(texto(String(chars[i..<min(i + n, chars.count)]))); i += n }
        return linhas + [resultado(t)]
    }
}

/// Cofre temporário pra testes de escrita de arquivo.
func cofreTemporario() -> String {
    let p = NSTemporaryDirectory() + "pink-cofre-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
    return p
}
