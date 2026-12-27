import Metal
import SwiftUI
import UIKit

/// Ventana de juego desde SwiftUI (frente 1/5: arranque real del host).
///
/// No es un MTKView nuevo: el backend Metal presenta en la CAMetalLayer
/// que front_ios.m guarda en `g_layer` al crear su DmGameView dentro
/// de DmRootVC (layout 16:9/forma del juego, mando táctil, teclado
/// software, foco, thermal, Hz de pantalla: todo el front del
/// original). Una capa propia de SwiftUI nunca recibiría frames
/// (`front_metal_layer()` seguiría siendo NULL) y duplicaría ese
/// layout peor. Aquí se presenta ese controlador tal cual con
/// UIViewControllerRepresentable, tras preparar el arranque en
/// engine/puente/ArranqueHost.c (env, log, precarga e hilo host).
///
/// 120 Hz: CADisableMinimumFrameDurationOnPhone ya está en el
/// Info.plist; front_ios lee maximumFramesPerSecond de la pantalla
/// del juego (60 en Low Power Mode) y nvn_mtl.m pone el
/// preferredFrameRateRange del CAMetalDisplayLink (60–120 solo en
/// modo 120). Swift no crea su propio display link: dos ritmos
/// peleando por la misma capa es justo lo que el original evita.
///
/// Un juego por proceso, como Android (`:game` aparte) y nxnative
/// (una app por juego): al terminar o parar, el proceso termina con
/// la salida limpia del host. No hay «volver a la biblioteca» en el
/// mismo proceso y no se finge.

// MARK: - Rutas canónicas del juego construido en iOS

/// Dónde vive cada pieza en el contenedor. El constructor (frente 2)
/// deja el pack en `packs/<titleID>/` con main.patched.bin, pack.tsv,
/// profile.bin y shader_map.tsv; el RomFS no va en el pack (como en
/// Android): sale del .nup construido o de `romfs.txt` del pack si el
/// constructor escribió ahí la especificación DM_ROMFS exacta.
enum RutasJuego {
    /// Datos internos (trabajo, temp, logs, home): Application
    /// Support, no visibles en Archivos.
    static var base: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("peanuts", isDirectory: true)
    }

    /// Lo del jugador, visible en Archivos (decisión tanda 36):
    /// `Documents/Peanuts/` con `packs/` y `saves/`, una subcarpeta
    /// por title ID. `UIFileSharingEnabled` +
    /// `LSSupportsOpeningDocumentsInPlace` ya van en Info.plist; en
    /// LiveContainer es la carpeta de documentos de la app invitada.
    static var visible: URL? {
        FileManager.default.urls(for: .documentDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("Peanuts", isDirectory: true)
    }

    static func pack(titleID: String) -> URL? {
        visible?.appendingPathComponent("packs/\(titleID)", isDirectory: true)
    }

    static func saves(titleID: String) -> URL? {
        visible?.appendingPathComponent("saves/\(titleID)", isDirectory: true)
    }

    /// Crea `Documents/Peanuts/{packs,saves}` y migra lo que tandas
    /// anteriores dejaron en Application Support (`peanuts/packs`,
    /// `peanuts/saves`): se mueve cada title ID solo si el destino
    /// no existe; si ya existe, lo viejo se queda donde está y se
    /// devuelve el aviso, sin pisar nada del jugador.
    @discardableResult
    static func prepararCarpetasVisibles() -> [String] {
        var avisos: [String] = []
        guard let visible else {
            return ["iOS no dio la carpeta de documentos de la app."]
        }
        let fm = FileManager.default
        for nombre in ["packs", "saves"] {
            let destino = visible.appendingPathComponent(nombre, isDirectory: true)
            try? fm.createDirectory(at: destino, withIntermediateDirectories: true)
            guard let base else { continue }
            let origen = base.appendingPathComponent(nombre, isDirectory: true)
            guard let hijos = try? fm.contentsOfDirectory(
                at: origen, includingPropertiesForKeys: nil) else { continue }
            for hijo in hijos {
                let destinoHijo = destino.appendingPathComponent(
                    hijo.lastPathComponent, isDirectory: true)
                if fm.fileExists(atPath: destinoHijo.path) {
                    avisos.append(
                        "En Archivos ya había \(nombre)/\(hijo.lastPathComponent); "
                        + "la copia anterior se quedó en los datos internos sin tocar.")
                } else {
                    do { try fm.moveItem(at: hijo, to: destinoHijo) }
                    catch {
                        avisos.append(
                            "No se pudo mover \(nombre)/\(hijo.lastPathComponent) "
                            + "a Archivos: \(error.localizedDescription)")
                    }
                }
            }
        }
        let leeme = visible.appendingPathComponent("LEEME.txt")
        if !fm.fileExists(atPath: leeme.path) {
            let texto = """
            Peanuts Native — tus archivos

            packs/<title ID>/   el juego construido (pack). Puedes copiarlo
                                fuera o traer uno de otro sitio; no borres
                                archivos de dentro si quieres seguir jugando.
            saves/<title ID>/   tus partidas de ese juego. Las importadas
                                desde la app quedan en importadas/.

            Todo esto es tuyo y vive en la carpeta de documentos de la app,
            visible en Archivos. Nada sale del iPhone.
            """
            try? Data(texto.utf8).write(to: leeme, options: .atomic)
        }
        return avisos
    }

    /// Especificación DM_ROMFS: `romfs.txt` del pack si existe; si no,
    /// el .nup construido de la carpeta de juegos como
    /// `<ruta>.nup:base/romfs` (Nup.spec del original); si no, la
    /// carpeta `romfs/` del pack. nil = no hay RomFS que montar.
    static func romfs(juego: JuegoBiblioteca, carpetaJuegos: URL?) -> String? {
        if let pack = pack(titleID: juego.catalogo.titleID),
           let texto = try? String(
               contentsOf: pack.appendingPathComponent("romfs.txt"),
               encoding: .utf8) {
            let spec = texto.trimmingCharacters(in: .whitespacesAndNewlines)
            if !spec.isEmpty { return spec }
        }
        if let carpetaJuegos,
           let construido = juego.archivos.first(where: { $0.tipo == .construido }) {
            let ruta = carpetaJuegos
                .appendingPathComponent(construido.rutaRelativa).path
            if ruta.lowercased().hasSuffix(".nup") {
                return ruta + ":base/romfs"
            }
            return ruta
        }
        if let pack = pack(titleID: juego.catalogo.titleID) {
            let carpeta = pack.appendingPathComponent("romfs", isDirectory: true)
            if FileManager.default.fileExists(atPath: carpeta.path) {
                return carpeta.path
            }
        }
        return nil
    }
}

// MARK: - Preparar el arranque

enum ArranqueJuego {
    struct Resultado {
        let correcto: Bool
        let mensaje: String
    }

    /// Prepara el host para este juego (env, log, precarga). Si
    /// devuelve correcto, hay que presentar VentanaJuegoView enseguida:
    /// la precarga ya carga módulos y el proceso queda comprometido
    /// con este juego. `carpetaJuegos` debe venir con acceso de
    /// seguridad ya abierto y no se cierra: el juego lee su .nup
    /// durante todo el proceso, como el fd que Android mantiene.
    /// Juego de este proceso (un juego por proceso): lo fija
    /// preparar y lo lee la ventana para poner el overlay y los
    /// menús sobre DmRootVC con los ajustes de ese juego.
    private(set) static var juegoEnMarchaID: String?
    /// DM_OVERLAY efectivo del env de arranque (la última línea
    /// gana, como en el original): false esconde la píldora
    /// aunque el ajuste «Overlay» la muestre.
    private(set) static var overlayPermitido = true

    static func preparar(juego: JuegoBiblioteca,
                         carpetaJuegos: URL?,
                         envTxt: String,
                         ajustesGlobales: AjustesApp? = nil,
                         lineasLocal: [String] = []) -> Resultado {
        let titleID = juego.catalogo.titleID
        RutasJuego.prepararCarpetasVisibles()
        guard let base = RutasJuego.base,
              let pack = RutasJuego.pack(titleID: titleID) else {
            return Resultado(correcto: false,
                             mensaje: "No se encontró la carpeta de la app "
                                 + "donde vive el juego construido.")
        }
        guard let romfs = RutasJuego.romfs(juego: juego,
                                           carpetaJuegos: carpetaJuegos) else {
            return Resultado(correcto: false,
                             mensaje: "«\(juego.catalogo.nombre)» está marcado "
                                 + "como construido pero no se encuentra su "
                                 + "RomFS (el .nup construido en tu carpeta "
                                 + "de juegos). Constrúyelo de nuevo.")
        }
        // Sonda JIT antes de comprometer el proceso: sin JIT el loader
        // no puede sellar el código guest y moriría sin mensaje.
        let sonda = PuenteMotor.sonda()
        guard sonda.jitEjecutable else {
            return Resultado(correcto: false,
                             mensaje: "El JIT no está activo en LiveContainer, "
                                 + "así que el juego no puede arrancar. "
                                 + sonda.texto)
        }

        let hz = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.maximumFramesPerSecond ?? 0

        // Cadena DM_* completa: primero los ajustes amables
        // traducidos (settingsEnv del original, ver
        // CatalogoInterruptores.lineasAjustes) y después el
        // envTxt del llamador (catálogo global+juego, entorno
        // extra, PN_AMIIBO), que gana si repite clave. Sin esto
        // el límite de fps, la escala, el modo consola y demás
        // ajustes de la página del juego nunca llegaban al motor.
        // Los globales vienen del llamador si los pasa; si no, del
        // estado guardado de la app (la Tienda lo escribe en cada
        // cambio, con 400 ms de pausa: un ajuste tocado en el
        // último instante puede no estar aún en el archivo, por
        // eso el parámetro es la vía exacta).
        let global = ajustesGlobales ?? ajustesGuardados() ?? AjustesApp()
        // Antes de las líneas del jugador (envTxt, que gana si
        // repite clave, como OwnEnv/LocalStart del original):
        // la base Mii si existe, el coop armado si lo hay y los
        // ajustes amables traducidos.
        var previas: [String] = []
        if let mii = MiiCharInfo.lineaEntorno() { previas.append(mii) }
        previas += lineasLocal
        previas += CatalogoInterruptores.lineasAjustes(
            juego: juego.ajustes, global: global, hzPantalla: hz)
        let envFinal = previas.isEmpty ? envTxt
            : previas.joined(separator: "\n")
                + (envTxt.isEmpty ? "" : "\n" + envTxt)
        juegoEnMarchaID = juego.id
        overlayPermitido = true
        for linea in envFinal.split(separator: "\n") {
            if linea.hasPrefix("DM_OVERLAY=") {
                overlayPermitido = linea.dropFirst("DM_OVERLAY=".count)
                    .trimmingCharacters(in: .whitespaces) != "0"
            }
        }

        // Las NSString viven durante la llamada; ArranqueHost copia todo.
        let textos: [NSString] = [
            titleID as NSString,
            pack.path as NSString,
            romfs as NSString,
            pack.appendingPathComponent("profile.bin").path as NSString,
            (RutasJuego.saves(titleID: titleID) ?? base).path as NSString,
            base.appendingPathComponent("temp/\(titleID)").path as NSString,
            base.appendingPathComponent("root").path as NSString,
            base.appendingPathComponent("aoc/\(titleID)").path as NSString,
            pack.appendingPathComponent("msl").path as NSString,
            pack.appendingPathComponent("shader_map.tsv").path as NSString,
            base.appendingPathComponent("home").path as NSString,
            NSTemporaryDirectory() as NSString,
            base.appendingPathComponent("logs/\(titleID)-log.txt").path as NSString,
            base.path as NSString,
            envFinal as NSString,
        ]
        var params = pn_arranque_params_t()
        params.title_id = textos[0].utf8String
        params.directorio_pack = textos[1].utf8String
        params.romfs = textos[2].utf8String
        params.ruta_perfil = textos[3].utf8String
        params.ruta_semilla = nil
        params.directorio_guardado = textos[4].utf8String
        params.directorio_temporal = textos[5].utf8String
        params.directorio_raiz = textos[6].utf8String
        params.directorio_aoc = textos[7].utf8String
        params.ruta_claves = nil
        params.directorio_msl = textos[8].utf8String
        params.ruta_mapa_shaders = textos[9].utf8String
        params.directorio_fuentes = nil
        params.directorio_casa = textos[10].utf8String
        params.directorio_tmp = textos[11].utf8String
        params.ruta_registro = textos[12].utf8String
        params.directorio_trabajo = textos[13].utf8String
        params.env_txt = textos[14].utf8String
        params.hz_pantalla = Int32(hz)

        try? FileManager.default.createDirectory(
            at: base.appendingPathComponent("logs", isDirectory: true),
            withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(
            at: base.appendingPathComponent("home", isDirectory: true),
            withIntermediateDirectories: true)

        var error = [CChar](repeating: 0, count: 512)
        let codigo = withExtendedLifetime(textos) {
            error.withUnsafeMutableBufferPointer { bufer in
                pn_arranque_preparar(&params, bufer.baseAddress, bufer.count)
            }
        }
        let mensaje = String(cString: error)
        return Resultado(correcto: codigo == PN_ARRANQUE_OK,
                         mensaje: mensaje)
    }

    /// Ajustes globales del estado guardado (peanuts-estado.json
    /// en Application Support, el mismo archivo que escribe la
    /// Tienda): solo el campo ajustes, tolerante a lo demás.
    private struct EstadoSoloAjustes: Decodable {
        var ajustes: AjustesApp?
    }

    private static func ajustesGuardados() -> AjustesApp? {
        guard let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask).first,
              let datos = try? Data(contentsOf: base
                .appendingPathComponent("peanuts-estado.json")),
              let estado = try? JSONDecoder()
                .decode(EstadoSoloAjustes.self, from: datos)
        else { return nil }
        return estado.ajustes
    }

    static var estadoTexto: String {
        String(cString: pn_arranque_estado_texto())
    }

    static var enMarcha: Bool {
        pn_arranque_estado() == PN_ARRANQUE_EN_MARCHA
            || pn_arranque_estado() == PN_ARRANQUE_PREPARADO
    }
}

// MARK: - La ventana (DmRootVC de front_ios.m)

private struct ControladorJuego: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        guard let puntero = pn_arranque_vista_raiz() else {
            // No debería pasar: solo se presenta tras preparar bien.
            // Si pasa, se dice en español en vez de la pantalla negra
            // con el aviso en inglés del front sin juego montado.
            let vc = UIViewController()
            vc.view.backgroundColor = .black
            let etiqueta = UILabel()
            etiqueta.text = "El juego no está preparado. "
                + String(cString: pn_arranque_mensaje())
            etiqueta.textColor = .white
            etiqueta.numberOfLines = 0
            etiqueta.textAlignment = .center
            etiqueta.translatesAutoresizingMaskIntoConstraints = false
            vc.view.addSubview(etiqueta)
            NSLayoutConstraint.activate([
                etiqueta.centerYAnchor.constraint(equalTo: vc.view.centerYAnchor),
                etiqueta.leadingAnchor.constraint(
                    equalTo: vc.view.leadingAnchor, constant: 40),
                etiqueta.trailingAnchor.constraint(
                    equalTo: vc.view.trailingAnchor, constant: -40),
            ])
            return vc
        }
        // front_ios_root devuelve el DmRootVC nuevo (+0 por ARC);
        // el representable lo retiene mientras se presenta.
        return Unmanaged<UIViewController>.fromOpaque(puntero)
            .takeUnretainedValue()
    }

    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}

/// Pantalla completa del juego: la ventana del front (DmRootVC)
/// con el overlay de Peanuts encima (píldora de rendimiento,
/// menú de sesión y menú rápido, EnJuego.swift), el ciclo de
/// vida de la escena y el estado térmico conectados al host.
/// La píldora no captura toques; los botones de borde y los
/// menús sí, como las muescas del original. La Tienda llega por
/// el entorno de la vista que presenta la pantalla completa.
struct VentanaJuegoView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.scenePhase) private var faseEscena
    @State private var faseAnterior: ScenePhase = .active
    @State private var textoTermico = ""

    var body: some View {
        ZStack {
            ControladorJuego()
            if let juegoID = ArranqueJuego.juegoEnMarchaID {
                EnJuegoRealView(juegoID: juegoID)
            }
        }
            .ignoresSafeArea()
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .onChange(of: faseEscena) { _, nueva in
                // Como el SceneDelegate de main.m: 0 resign, 1 fondo,
                // 2 primer plano, 3 activa. SwiftUI pasa
                // fondo -> inactive -> active; ese inactive es el 2.
                switch nueva {
                case .background:
                    pn_arranque_evento_foco(1)
                case .inactive:
                    pn_arranque_evento_foco(faseAnterior == .background ? 2 : 0)
                case .active:
                    pn_arranque_evento_foco(3)
                @unknown default:
                    break
                }
                faseAnterior = nueva
            }
            .onReceive(NotificationCenter.default.publisher(
                for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                // El host ya lee dm_thermal_now() y aplica DM_THERMAL_CAP
                // si el perfil lo pide; aquí solo queda en el log, sin
                // inventar un recorte de fps que el original no hace.
                let estado = ProcessInfo.processInfo.thermalState
                textoTermico = Self.texto(estado)
                "estado térmico: \(textoTermico)".withCString {
                    pn_arranque_nota($0)
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: Notification.Name.NSProcessInfoPowerStateDidChange)) { _ in
                // Low Power Mode baja la pantalla a 60 Hz: front_ios lo
                // relee (screen_refresh) y el display link se ajusta.
                let bajo = ProcessInfo.processInfo.isLowPowerModeEnabled
                "modo de bajo consumo: \(bajo ? "sí" : "no")".withCString {
                    pn_arranque_nota($0)
                }
            }
    }

    private static func texto(_ estado: ProcessInfo.ThermalState) -> String {
        switch estado {
        case .nominal: return "normal"
        case .fair: return "templado"
        case .serious: return "caliente"
        case .critical: return "crítico"
        @unknown default: return "desconocido"
        }
    }
}

// MARK: - Chequeo de dispositivo que front_ios espera de main.m

/// front_ios_device_check (main.m de nxnative): sin texturas BC el
/// juego no puede correr y se dice en pantalla en vez de abortar en
/// la primera textura. Definición fuerte que desplaza a la débil de
/// front_adaptador.m (NULL = compatible sin comprobar). El iPhone 17
/// Pro tiene BC; esto protege iPads/iPhones viejos.
private enum ChequeoDispositivo {
    // Lo llama el front (hilo principal, al crear DmRootVC) vía
    // @_cdecl, fuera de todo actor: estado global declarado tal
    // cual, sin fingir aislamiento que el callback C no tiene.
    nonisolated(unsafe) static var mensaje: UnsafeMutablePointer<CChar>?
    nonisolated(unsafe) static var comprobado = false
}

@_cdecl("front_ios_device_check")
func frontIosDeviceCheck() -> UnsafePointer<CChar>? {
    if ChequeoDispositivo.comprobado {
        return ChequeoDispositivo.mensaje.map { UnsafePointer($0) }
    }
    ChequeoDispositivo.comprobado = true
    let gpu = MTLCreateSystemDefaultDevice()
    if let gpu, gpu.supportsBCTextureCompression { return nil }
    let nombre = gpu?.name ?? "sin dispositivo Metal"
    let texto = "La GPU de este dispositivo (\(nombre)) no puede leer "
        + "las texturas BC que usan los juegos. Hace falta un iPhone "
        + "15 Pro o más nuevo (A17 Pro o posterior) o un iPad con M1 "
        + "o posterior."
    ChequeoDispositivo.mensaje = strdup(texto)
    return ChequeoDispositivo.mensaje.map { UnsafePointer($0) }
}
