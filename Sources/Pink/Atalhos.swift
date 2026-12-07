import AppKit
import Carbon.HIToolbox

/// Atalhos globais pelo Carbon RegisterEventHotKey (não precisa de Acessibilidade).
final class AtalhosGlobais {
    static let shared = AtalhosGlobais()

    var aoJanela: () -> Void = {}
    var aoGravar: () -> Void = {}
    var aoVoz: () -> Void = {}

    private var refs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?

    func instalar() {
        if handler == nil {
            var tipos = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                         EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
            InstallEventHandler(GetApplicationEventTarget(), { _, evento, _ in
                var id = EventHotKeyID()
                GetEventParameter(evento, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                let solto = GetEventKind(evento) == UInt32(kEventHotKeyReleased)
                DispatchQueue.main.async { AtalhosGlobais.shared.disparar(id.id, solto: solto) }
                return noErr
            }, tipos.count, &tipos, nil, &handler)
        }
        registrar()
        NotificationCenter.default.addObserver(forName: .atalhosMudaram, object: nil, queue: .main) { [weak self] _ in
            self?.registrar()
        }
    }

    private func registrar() {
        for r in refs { if let r { UnregisterEventHotKey(r) } }
        refs = []
        let assinatura = OSType(0x50494E4B) // 'PINK'
        for (i, a) in [Prefs.shared.atalhoJanela, Prefs.shared.atalhoGravar, Prefs.shared.atalhoVoz].enumerated() {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(a.tecla, a.mods, EventHotKeyID(signature: assinatura, id: UInt32(i + 1)),
                                GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
        }
    }

    private func disparar(_ id: UInt32, solto: Bool) {
        switch (id, solto) {
        case (1, false): aoJanela()
        case (2, false): aoGravar()
        case (3, false): aoVoz()
        default: break
        }
    }
}
