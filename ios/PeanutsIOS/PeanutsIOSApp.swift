import SwiftUI

/// Peanuts Native para iOS: traducción del original 0.2.3-1, en español.
/// El motor (engine/host + NVN sobre Metal de nxnative/DmIOS) se enlaza en la
/// fase del motor; esta app es el menú y la funcionalidad: setup, biblioteca
/// escaneada de la carpeta del jugador, página de juego, ajustes, importar y
/// menú en el juego. Nada se finge: sin motor no se construye ni se juega.
@main
struct PeanutsIOSApp: App {
    @StateObject private var tienda = Tienda()
    @State private var preguntandoQuienJuega = false
    @State private var pestanaInicial: String?
    @Environment(\.scenePhase) private var faseEscena

    init() {
        // BGTask del feed de kits: se registra antes de que la app
        // termine de arrancar, como exige BGTaskScheduler. Solo
        // actúa si el jugador permitió buscar kits (FeedKits).
        FeedKits.registrarTareaFondo()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if tienda.configuracion.completada {
                    TabView(selection: Binding(
                        get: { pestanaInicial ?? (tienda.ajustes.pantallaInicio == "Importar" ? "Importar" : "Biblioteca") },
                        set: { pestanaInicial = $0 })) {
                        BibliotecaView()
                            .tabItem { Label("Biblioteca", systemImage: "square.grid.2x2") }
                            .tag("Biblioteca")
                        ImportarView()
                            .tabItem { Label("Importar", systemImage: "square.and.arrow.down") }
                            .tag("Importar")
                        AjustesView()
                            .tabItem { Label("Ajustes", systemImage: "gearshape") }
                            .tag("Ajustes")
                    }
                } else {
                    // Primera vez: bienvenida y los 5 pasos del original.
                    ConfiguracionInicialView()
                }
            }
            .temaFormulario()
            .environmentObject(tienda)
            .transaction { transaccion in
                // «Movimiento reducido»: sin animaciones de la app.
                if tienda.ajustes.movimientoReducido {
                    transaccion.animation = nil
                }
            }
            .onChange(of: faseEscena) { _, nueva in
                // Al pasar a segundo plano, el estado se escribe ya,
                // sin esperar a la pausa del guardado normal.
                if nueva == .background {
                    tienda.guardarEstadoAhora()
                    FeedKits.programarTareaFondo()
                }
            }
            .task {
                // packs/saves visibles en Archivos + migración.
                RutasJuego.prepararCarpetasVisibles()
                fijarConfianzaKits()
                // Feed de kits: solo si el jugador lo permitió, una
                // vez al día y en Wi-Fi (FeedKits lo comprueba).
                await FeedKits.comprobarSiToca()
                tienda.escanearSiHaceFalta()
                if tienda.configuracion.completada,
                   tienda.superficie.preguntarQuienJuega,
                   tienda.superficie.usuarios.count > 1 {
                    preguntandoQuienJuega = true
                }
            }
            // Sheet y alerta cuelgan del mismo Group: si el
            // aviso global llega con «¿Quién juega?» abierto,
            // SwiftUI puede no presentar la alerta. El sheet
            // espera a que no haya aviso y aparece al cerrarlo.
            .sheet(isPresented: Binding(
                get: { preguntandoQuienJuega && tienda.aviso == nil },
                set: { if !$0 { preguntandoQuienJuega = false } })) {
                QuienJuegaView().environmentObject(tienda)
            }
            // Un solo aviso para toda la app: un fallo al registrar
            // claves, firmware o carpeta se ve estés donde estés,
            // nunca queda silencioso en otra pestaña.
            .alert("Peanuts Native", isPresented: Binding(
                        get: { tienda.aviso != nil },
                        set: { if !$0 { tienda.aviso = nil } })) {
                Button("Vale", role: .cancel) {}
            } message: { Text(tienda.aviso ?? "") }
        }
    }

    /// Al arrancar: si el bundle trae las claves raíz de kits
    /// (`root_keys.toml`, lo añade otro frente), se fijan en el
    /// verificador. Si no está, no pasa nada: todo kit queda tier 2
    /// y pide el «sí» del jugador, como en el original.
    private func fijarConfianzaKits() {
        guard let url = Bundle.main.url(forResource: "root_keys",
                                        withExtension: "toml"),
              let datos = try? Data(contentsOf: url) else { return }
        _ = KitsPnk.fijarConfianza(clavesRaiz: datos,
                                   delegaciones: nil,
                                   revocaciones: nil)
    }
}

/// Estado guardado en un JSON propio en el contenedor (LiveContainer), como
/// pide la auditoría: biblioteca encontrada, ajustes por juego y ajustes de
/// la app. El setup va aparte en UserDefaults con sus bookmarks.
private struct EstadoGuardado: Codable {
    var biblioteca: [JuegoBiblioteca] = []
    var ajustes = AjustesApp()
    var superficie = EstadoSuperficie()
    /// IDs no detectados en el último escaneo (huérfanos ocultos,
    /// como los «hidden» del original): se conservan con sus ajustes
    /// hasta que el jugador los muestra y los quita, o reaparecen.
    var huerfanos: [String] = []

    init() {}
    init(biblioteca: [JuegoBiblioteca], ajustes: AjustesApp,
         superficie: EstadoSuperficie, huerfanos: [String] = []) {
        self.biblioteca = biblioteca; self.ajustes = ajustes
        self.superficie = superficie; self.huerfanos = huerfanos
    }
    // Tolerante: un JSON de una tanda anterior no debe perder la biblioteca.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        biblioteca = c.decodeTolerante([JuegoBiblioteca].self, forKey: .biblioteca) ?? []
        ajustes = c.decodeTolerante(AjustesApp.self, forKey: .ajustes) ?? AjustesApp()
        superficie = c.decodeTolerante(EstadoSuperficie.self, forKey: .superficie) ?? EstadoSuperficie()
        huerfanos = c.decodeTolerante([String].self, forKey: .huerfanos) ?? []
    }
}

/// Estado de la app.
@MainActor
final class Tienda: ObservableObject {
    /// La tienda viva de la app, si ya existe: el constructor y el
    /// arranque del juego la usan para sincronizar la biblioteca y
    /// guardar el estado sin que cada vista tenga que pasársela.
    private(set) static weak var compartida: Tienda?

    /// Catálogo completo de perfiles (Acerca de › Juegos).
    let catalogoCompleto: [JuegoCatalogo]
    /// Solo los juegos encontrados en la carpeta del jugador.
    @Published var biblioteca: [JuegoBiblioteca] = [] { didSet { guardarEstado() } }
    @Published var ajustes = AjustesApp() { didSet { guardarEstado() } }
    /// Editor táctil, usuarios/Miis, amiibo, partidas, mods/trucos y Local.
    @Published var superficie = EstadoSuperficie() { didSet { guardarEstado() } }
    /// Fotos de usuario elegidas por el jugador, en el contenedor.
    @Published var fotosUsuarios: [String: Data] = [:]
    /// Foto de fondo del editor táctil, en el contenedor.
    @Published var fotoFondoEditor: Data?
    @Published var clavesImportadas = false      // prod.keys propios
    @Published var firmwareImportado = false     // firmware propio
    @Published var escaneando = false
    @Published var errorEscaneo: String?
    /// Aviso no fatal del escaneo (subcarpetas ilegibles): el escaneo
    /// vale, pero esos juegos no aparecen y se dice por qué.
    @Published var avisoEscaneo: String?
    /// Huérfanos del último escaneo: ocultos tras su interruptor en
    /// la biblioteca, con sus ajustes intactos.
    @Published var idsHuerfanos: Set<String> = [] { didSet { guardarEstado() } }
    @Published var ultimoEscaneo: Date?
    /// Carátulas reales leídas de la carpeta, por title ID. Solo en memoria.
    @Published var caratulas: [String: Data] = [:]
    /// Carátulas elegidas a mano: ganan a las de la carpeta y sobreviven
    /// al reescaneo y al reinicio (archivos en el contenedor, no en el JSON).
    private var caratulasPropias: [String: Data] = [:]
    /// Aviso veraz para diálogos (errores de selector, etc.).
    @Published var aviso: String?

    /// Setup en 4 pasos; se guarda en cada cambio para no volver a salir
    /// una vez completado o saltado, y para reanudar en el paso que iba.
    @Published var configuracion = ConfiguracionInicial() {
        didSet { guardarConfiguracion() }
    }

    private static let claveConfiguracion = "peanuts.configuracionInicial.v1"
    private var cargando = true
    private var tareaEscaneo: Task<Void, Never>?

    init() {
        catalogoCompleto = Catalogo.cargar()
        if let datos = UserDefaults.standard.data(forKey: Self.claveConfiguracion) {
            if let guardada = try? JSONDecoder()
                .decode(ConfiguracionInicial.self, from: datos) {
                configuracion = guardada
            } else if let copia = UserDefaults.standard
                .data(forKey: Self.claveConfiguracion + ".bak"),
                      let guardada = try? JSONDecoder()
                .decode(ConfiguracionInicial.self, from: copia) {
                // Principal roto pero .bak bueno: se carga el .bak y
                // el roto se conserva aparte, como abajo.
                configuracion = guardada
                UserDefaults.standard.set(
                    datos, forKey: Self.claveConfiguracion + ".roto")
                UserDefaults.standard.removeObject(
                    forKey: Self.claveConfiguracion)
            } else {
                // JSON que no decodifica: se conserva como .roto en vez
                // de perderlo al guardar la configuración nueva.
                UserDefaults.standard.set(
                    datos, forKey: Self.claveConfiguracion + ".roto")
                UserDefaults.standard.removeObject(
                    forKey: Self.claveConfiguracion)
            }
        }
        clavesImportadas = configuracion.clavesImportadas
        firmwareImportado = configuracion.firmwareImportado
        if let estado = Self.cargarEstado() {
            // Ids repetidos romperían la identidad de las
            // tarjetas y los ajustes por juego.
            biblioteca = sinDuplicados(estado.biblioteca)
            ajustes = estado.ajustes
            superficie = estado.superficie
            idsHuerfanos = Set(estado.huerfanos)
                .intersection(Set(biblioteca.map(\.id)))
        }
        caratulasPropias = Self.cargarCaratulasPropias()
        caratulas = caratulasPropias
        fotosUsuarios = Self.cargarFotosUsuarios()
        fotoFondoEditor = Self.cargarFotoFondoEditor()
        cargando = false
        Self.compartida = self
        if superficie.local.idJugador.isEmpty {
            // Tras cargando=false para que el ID generado se persista.
            superficie.local.idJugador = "PN-" + String(UUID().uuidString.prefix(8))
        }
    }

    func indice(de juego: JuegoBiblioteca) -> Int? {
        biblioteca.firstIndex { $0.id == juego.id }
    }

    /// Quita un huérfano de la biblioteca a mano (el «Remove» del
    /// original): su entrada y sus ajustes se van; ningún archivo
    /// del jugador ni su partida guardada se toca. Si el juego
    /// reaparece en un escaneo, entra como nuevo.
    func quitarDeBiblioteca(id: String) {
        biblioteca.removeAll { $0.id == id }
        idsHuerfanos.remove(id)
        caratulas[id] = nil
        guardarEstadoAhora()
    }

    /// Enlace de escritura a los ajustes de un juego, persistido al cambiar.
    func ajustesDeJuego(id: String) -> Binding<AjustesJuego>? {
        guard biblioteca.contains(where: { $0.id == id }) else { return nil }
        // Por id en cada acceso: un reescaneo puede reordenar la biblioteca
        // con la página del juego abierta, y un índice guardado apuntaría
        // a otro juego.
        return Binding(
            get: { [weak self] in
                self?.biblioteca.first { $0.id == id }?.ajustes ?? AjustesJuego()
            },
            set: { [weak self] nuevo in
                guard let self,
                      let i = self.biblioteca.firstIndex(where: { $0.id == id })
                else { return }
                self.biblioteca[i].ajustes = nuevo
            })
    }

    // MARK: Persistencia

    private static var urlEstado: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first
        else { return nil }
        return base.appendingPathComponent("peanuts-estado.json")
    }

    private static func cargarEstado() -> EstadoGuardado? {
        guard let url = urlEstado else { return nil }
        let copia = url.appendingPathExtension("bak")
        if let datos = try? Data(contentsOf: url),
           let estado = try? JSONDecoder().decode(EstadoGuardado.self, from: datos) {
            return estado
        }
        // Principal ausente o roto: el .bak de la escritura anterior
        // es mejor que empezar de cero y perder biblioteca y ajustes.
        if let datos = try? Data(contentsOf: copia),
           let estado = try? JSONDecoder().decode(EstadoGuardado.self, from: datos) {
            if FileManager.default.fileExists(atPath: url.path) {
                // El roto se aparta ya: si se quedara, la próxima
                // escritura lo copiaría encima del .bak bueno.
                let roto = url.appendingPathExtension("roto")
                try? FileManager.default.removeItem(at: roto)
                try? FileManager.default.moveItem(at: url, to: roto)
            }
            return estado
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // El JSON existe pero no decodifica: se renombra a .roto para
        // no perderlo cuando se guarde el estado nuevo encima.
        let roto = url.appendingPathExtension("roto")
        try? FileManager.default.removeItem(at: roto)
        try? FileManager.default.moveItem(at: url, to: roto)
        return nil
    }

    private var tareaGuardado: Task<Void, Never>?

    private func guardarEstado() {
        guard !cargando else { return }
        // Pausa breve: mover un slider no debe escribir el JSON en cada tick.
        tareaGuardado?.cancel()
        tareaGuardado = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            self.escribirEstado()
        }
    }

    /// Escritura inmediata (al pasar a segundo plano): cancela la
    /// escritura en pausa y escribe ya.
    func guardarEstadoAhora() {
        guard !cargando else { return }
        tareaGuardado?.cancel()
        escribirEstado()
    }

    /// Aviso de guardado fallido ya mostrado: no se repite en
    /// cada tick de un deslizador; se rearma al guardar bien.
    private var avisoGuardadoMostrado = false

    private func escribirEstado() {
        guard let url = Self.urlEstado else {
            avisarGuardadoFallido()
            return
        }
        let estado = EstadoGuardado(biblioteca: biblioteca,
                                    ajustes: ajustes,
                                    superficie: superficie,
                                    huerfanos: idsHuerfanos.sorted())
        guard let datos = try? JSONEncoder().encode(estado) else {
            avisarGuardadoFallido()
            return
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Copia .bak de lo anterior antes de escribir encima, solo
        // si lo anterior decodifica: un principal roto no debe pisar
        // el último .bak bueno.
        if let anteriores = try? Data(contentsOf: url),
           (try? JSONDecoder().decode(EstadoGuardado.self,
                                      from: anteriores)) != nil {
            let copia = url.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: copia)
            try? FileManager.default.copyItem(at: url, to: copia)
        }
        do {
            try datos.write(to: url, options: .atomic)
            avisoGuardadoMostrado = false
        } catch {
            // Sin esto la UI enseñaba ajustes «guardados» que
            // al reabrir no estaban (disco lleno, contenedor
            // de LiveContainer sin permiso…).
            avisarGuardadoFallido()
        }
    }

    private func avisarGuardadoFallido() {
        guard !avisoGuardadoMostrado, aviso == nil else { return }
        avisoGuardadoMostrado = true
        aviso = "No se pudieron guardar tus ajustes y tu biblioteca "
            + "en el iPhone. Comprueba que queda espacio libre; "
            + "lo que cambies ahora puede no estar al reabrir la app."
    }

    private func guardarConfiguracion() {
        if let datos = try? JSONEncoder().encode(configuracion) {
            // Copia .bak de la configuración anterior antes de escribir.
            if let anterior = UserDefaults.standard
                .data(forKey: Self.claveConfiguracion) {
                UserDefaults.standard.set(
                    anterior, forKey: Self.claveConfiguracion + ".bak")
            }
            UserDefaults.standard.set(datos, forKey: Self.claveConfiguracion)
        }
        clavesImportadas = configuracion.clavesImportadas
        firmwareImportado = configuracion.firmwareImportado
    }

    // MARK: Arranque y constructor

    /// El juego arrancó de verdad: ultimoJugado = ahora y estado a
    /// disco ya (el proceso puede no volver a la biblioteca).
    func registrarArranque(juegoID: String) {
        if let i = biblioteca.firstIndex(where: { $0.id == juegoID }) {
            biblioteca[i].ultimoJugado = Date()
        }
        guardarEstadoAhora()
    }

    /// Refleja el estado del constructor en la biblioteca: listo
    /// solo si el pack está de verdad en Documents (pack.tsv +
    /// main.patched.bin) o el constructor dice listo; en marcha o
    /// en cola = construyendo; error/cancelado vuelven a falta
    /// construir salvo que el pack ya esté. Sin cambios no se toca
    /// la biblioteca (el sondeo del constructor llama cada 500 ms).
    func sincronizarEstadoConstructor(titleID: String,
                                      estado: ConstructorJuego.Estado) {
        guard let i = biblioteca.firstIndex(where: { $0.id == titleID })
        else { return }
        let packListo = RutasJuego.packListo(titleID: titleID)
        let nuevo: EstadoJuego?
        switch estado {
        case .listo:
            nuevo = .listo
        case .enMarcha, .enCola, .esperandoPermisoKit:
            nuevo = .construyendo
        case .error:
            nuevo = packListo ? .listo : .error
        case .cancelado:
            nuevo = packListo ? .listo : .importado
        case .sinTrabajo, .noEnlazado:
            nuevo = packListo ? .listo : nil
        }
        if let nuevo, biblioteca[i].estado != nuevo {
            biblioteca[i].estado = nuevo
        }
    }

    // MARK: Carátulas propias

    private static var carpetaCaratulas: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("caratulas", isDirectory: true)
    }

    private static func cargarCaratulasPropias() -> [String: Data] {
        guard let carpeta = carpetaCaratulas,
              let archivos = try? FileManager.default.contentsOfDirectory(
                at: carpeta, includingPropertiesForKeys: nil)
        else { return [:] }
        var resultado: [String: Data] = [:]
        for archivo in archivos where archivo.pathExtension == "img" {
            let codificado = archivo.deletingPathExtension().lastPathComponent
            var base64 = codificado
                .replacingOccurrences(of: "-", with: "+")
                .replacingOccurrences(of: "_", with: "/")
            while base64.count % 4 != 0 { base64 += "=" }
            if let idDatos = Data(base64Encoded: base64),
               let id = String(data: idDatos, encoding: .utf8),
               let datos = try? Data(contentsOf: archivo) {
                resultado[id] = datos
            }
        }
        return resultado
    }

    @discardableResult
    func guardarCaratulaPropia(id: String, datos: Data) -> Bool {
        caratulasPropias[id] = datos
        caratulas[id] = datos
        guard let carpeta = Self.carpetaCaratulas else { return false }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        // Nombre de archivo = id en base64 seguro para URL, reversible
        // también para juegos sin title ID (su id lleva el nombre).
        let nombreSeguro = Data(id.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let archivo = carpeta.appendingPathComponent(
            nombreSeguro + ".img")
        do {
            try datos.write(to: archivo, options: .atomic)
            return (try? Data(contentsOf: archivo)) == datos
        } catch { return false }
    }

    // MARK: Fotos de usuario

    private static var carpetaFotos: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("fotos-usuarios", isDirectory: true)
    }

    private static func cargarFotosUsuarios() -> [String: Data] {
        guard let carpeta = carpetaFotos,
              let archivos = try? FileManager.default.contentsOfDirectory(
                at: carpeta, includingPropertiesForKeys: nil)
        else { return [:] }
        var resultado: [String: Data] = [:]
        for archivo in archivos where archivo.pathExtension == "img" {
            // Nombre nuevo: «b64-<id en base64 seguro>» (un id
            // con «../» no sale de la carpeta). El nombre viejo
            // tal cual se sigue leyendo como clave.
            let nombre = archivo.deletingPathExtension()
                .lastPathComponent
            var clave = nombre
            if nombre.hasPrefix("b64-") {
                var base64 = String(nombre.dropFirst(4))
                    .replacingOccurrences(of: "-", with: "+")
                    .replacingOccurrences(of: "_", with: "/")
                while base64.count % 4 != 0 { base64 += "=" }
                if let idDatos = Data(base64Encoded: base64),
                   let id = String(data: idDatos, encoding: .utf8) {
                    clave = id
                }
            }
            if clave != "fondo-editor",
               let datos = try? Data(contentsOf: archivo) {
                resultado[clave] = datos
            }
        }
        return resultado
    }

    /// Nombre de archivo de una foto: el id en base64 seguro,
    /// como las carátulas. Antes el id iba tal cual a la ruta
    /// y un id guardado con «../» escribía fuera de la carpeta.
    private static func archivoFoto(id: String) -> URL? {
        guard let carpeta = carpetaFotos else { return nil }
        let nombreSeguro = "b64-" + Data(id.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return carpeta.appendingPathComponent(nombreSeguro + ".img")
    }

    /// Guarda y verifica byte a byte; false = no quedó en
    /// disco (quien llama no marca tieneFoto).
    @discardableResult
    func guardarFotoUsuario(id: String, datos: Data) -> Bool {
        fotosUsuarios[id] = datos
        guard let archivo = Self.archivoFoto(id: id) else {
            return false
        }
        try? FileManager.default.createDirectory(
            at: archivo.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        do {
            try datos.write(to: archivo, options: .atomic)
        } catch { return false }
        // La foto vieja con el nombre tal cual ya no manda.
        if let carpeta = Self.carpetaFotos,
           !id.contains("/"), !id.contains("..") {
            try? FileManager.default.removeItem(
                at: carpeta.appendingPathComponent(id + ".img"))
        }
        return (try? Data(contentsOf: archivo)) == datos
    }

    private static func cargarFotoFondoEditor() -> Data? {
        guard let carpeta = carpetaFotos else { return nil }
        return try? Data(contentsOf: carpeta.appendingPathComponent("fondo-editor.img"))
    }

    @discardableResult
    func guardarFotoFondoEditor(datos: Data) -> Bool {
        fotoFondoEditor = datos
        guard let carpeta = Self.carpetaFotos else { return false }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        let archivo = carpeta.appendingPathComponent(
            "fondo-editor.img")
        do {
            try datos.write(to: archivo, options: .atomic)
            return (try? Data(contentsOf: archivo)) == datos
        } catch { return false }
    }

    func borrarFotoUsuario(id: String) {
        fotosUsuarios[id] = nil
        if let archivo = Self.archivoFoto(id: id) {
            try? FileManager.default.removeItem(at: archivo)
        }
        // Y la vieja con el nombre tal cual, si era un nombre
        // seguro (sin salir de la carpeta).
        if let carpeta = Self.carpetaFotos,
           !id.contains("/"), !id.contains("..") {
            try? FileManager.default.removeItem(
                at: carpeta.appendingPathComponent(id + ".img"))
        }
    }

    // MARK: Bookmarks (acceso a archivos en iOS)

    /// Bookmark con alcance de seguridad para un archivo/carpeta elegido en
    /// el selector de iOS; es la vía equivalente al acceso a archivos de Android.
    func bookmark(de url: URL) -> Data? {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        return try? url.bookmarkData(options: .minimalBookmark,
                                     includingResourceValuesForKeys: nil,
                                     relativeTo: nil)
    }

    /// Carpeta de juegos con el acceso de seguridad abierto, para
    /// lanzar: el host lee el .nup construido durante todo el proceso
    /// (un juego por proceso), así que el acceso no se cierra.
    func urlCarpetaJuegosParaJugar() -> URL? {
        guard let marca = configuracion.bookmarkCarpetaJuegos,
              let (carpeta, caducado) = resolver(marca) else { return nil }
        if caducado, let nueva = bookmark(de: carpeta) {
            configuracion.bookmarkCarpetaJuegos = nueva
        }
        _ = carpeta.startAccessingSecurityScopedResource()
        return carpeta
    }

    /// Resuelve un bookmark guardado. Devuelve la URL y si hay que refrescarlo.
    private func resolver(_ datos: Data) -> (url: URL, caducado: Bool)? {
        var caducado = false
        guard let url = try? URL(resolvingBookmarkData: datos,
                                 options: [.withoutUI],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &caducado)
        else { return nil }
        return (url, caducado)
    }

    // MARK: Configuración inicial

    func confirmarAccesoArchivos() {
        configuracion.accesoConfirmado = true
        avanzarPaso()
    }

    func registrarClaves(_ url: URL) {
        // Como el original: un archivo que no es un prod.keys se
        // rechaza y no cambia nada («Not a prod.keys»).
        guard Self.esProdKeys(url) else {
            aviso = "No es un prod.keys. Nada ha cambiado."
            return
        }
        guard let marca = bookmark(de: url) else {
            aviso = "iOS no dejó recordar ese archivo de claves. Elígelo de nuevo."
            return
        }
        configuracion.bookmarkClaves = marca
        configuracion.nombreClaves = url.lastPathComponent
        avanzarPaso()
    }

    func registrarFirmware(_ url: URL) {
        guard Self.esFirmware(url) else {
            aviso = "No se ha leído. Elige el firmware de tu propia consola, la misma versión que tus claves."
            return
        }
        guard let marca = bookmark(de: url) else {
            aviso = "iOS no dejó recordar ese firmware. Elígelo de nuevo."
            return
        }
        configuracion.bookmarkFirmware = marca
        configuracion.nombreFirmware = url.lastPathComponent
        avanzarPaso()
    }

    func registrarCarpetaJuegos(_ url: URL) {
        guard let marca = bookmark(de: url) else {
            aviso = "iOS no dejó recordar esa carpeta. Elígela de nuevo."
            return
        }
        configuracion.bookmarkCarpetaJuegos = marca
        configuracion.nombreCarpetaJuegos = url.lastPathComponent
        // Del paso 4 se sigue al 5 (buscar kits), como el original;
        // desde Ajustes/Importar solo se guarda y se escanea.
        if !configuracion.completada && configuracion.pasoActual == 4 {
            avanzarPaso()
        }
        escanear()
    }

    /// «Más tarde» del original: solo claves y firmware se pueden
    /// dejar; harán falta antes de la primera construcción. El acceso
    /// y la carpeta de juegos no se saltan.
    func avanzarPaso() {
        if configuracion.pasoActual >= 5 {
            completarConfiguracion()
        } else {
            configuracion.pasoActual += 1
        }
    }

    func retrocederPaso() {
        configuracion.pasoActual = max(1, configuracion.pasoActual - 1)
    }

    func completarConfiguracion() {
        // Sin carpeta de juegos el setup no termina (canFinish).
        guard configuracion.carpetaElegida else {
            configuracion.pasoActual = 4
            return
        }
        configuracion.completada = true
    }

    /// Un prod.keys de verdad: líneas «clave = hex» con las claves
    /// maestras. Solo se mira la forma; las claves nunca salen.
    private static func esProdKeys(_ url: URL) -> Bool {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let datos = try? Data(contentsOf: url, options: .mappedIfSafe),
              datos.count <= 1 << 20,
              let texto = String(data: datos, encoding: .utf8)
        else { return false }
        let minusculas = texto.lowercased()
        return minusculas.contains("master_key")
            || minusculas.contains("titlekek")
            || minusculas.contains("key_area_key")
    }

    /// Firmware: un .zip, o una carpeta con archivos .nca dentro.
    /// Leer sus fuentes de verdad es del importador, con las claves.
    private static func esFirmware(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "zip" { return true }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let contenido = try? FileManager.default
            .contentsOfDirectory(atPath: url.path) else { return false }
        return contenido.contains { $0.lowercased().hasSuffix(".nca") }
    }

    /// Volver a abrir el asistente desde Ajustes/Importar sin perder lo elegido.
    func reabrirConfiguracion() {
        configuracion.completada = false
        configuracion.pasoActual = 1
    }

    // MARK: Escaneo de la carpeta de juegos

    func escanearSiHaceFalta() {
        guard configuracion.completada, configuracion.carpetaElegida,
              ultimoEscaneo == nil, !escaneando else { return }
        escanear()
    }

    /// Reescanea la carpeta elegida y cruza lo encontrado con el catálogo.
    /// Conserva ajustes, tiempo jugado y fecha de añadido de cada juego.
    func escanear() {
        guard let marca = configuracion.bookmarkCarpetaJuegos else {
            errorEscaneo = nil
            return
        }
        tareaEscaneo?.cancel()
        escaneando = true
        errorEscaneo = nil
        avisoEscaneo = nil
        tareaEscaneo = Task { [weak self] in
            guard let self else { return }
            guard let (carpeta, caducado) = self.resolver(marca) else {
                self.escaneando = false
                self.errorEscaneo = "La carpeta de juegos ya no se puede abrir. "
                    + "Vuelve a elegirla en Importar."
                return
            }
            if caducado, let nueva = self.bookmark(de: carpeta) {
                self.configuracion.bookmarkCarpetaJuegos = nueva
            }
            let trabajo = await Task.detached(priority: .userInitiated) {
                let accediendo = carpeta.startAccessingSecurityScopedResource()
                defer { if accediendo { carpeta.stopAccessingSecurityScopedResource() } }
                let resultado = EscaneoBiblioteca.escanear(carpeta: carpeta)
                // Lo que el escaneo no dice: subcarpetas que no se
                // pudieron leer (sus juegos faltarían sin explicación)
                // y juegos con title ID 04… (programa 1 de una edición
                // Switch 2), que su regex de title ID —solo 01…— deja
                // como «sin ID». Se recogen aquí y se funden al aplicar.
                let extra = Self.revisarCarpeta(carpeta)
                return (resultado, extra.ilegibles, extra.detectados04)
            }.value
            let (resultado, ilegibles, detectados04) = trabajo
            guard !Task.isCancelled else { self.escaneando = false; return }
            if let errorRaiz = resultado.errorRaiz {
                // Raíz ilegible: no se aplica nada ni se da el
                // escaneo por hecho; la biblioteca queda como estaba.
                self.errorEscaneo = errorRaiz
                self.escaneando = false
                return
            }
            self.aplicar(resultado, detectados04: detectados04)
            if !ilegibles.isEmpty {
                let nombres = ilegibles.prefix(3)
                    .map { "«\($0)»" }.joined(separator: ", ")
                let resto = ilegibles.count > 3
                    ? " y \(ilegibles.count - 3) más" : ""
                self.avisoEscaneo = "No se pudieron leer "
                    + "\(ilegibles.count) subcarpeta"
                    + (ilegibles.count == 1 ? "" : "s")
                    + " de tu carpeta de juegos (\(nombres)\(resto)): "
                    + "los juegos que haya dentro no aparecen, y los que "
                    + "ya estaban quedan ocultos como no encontrados. "
                    + "Revisa los permisos de esas carpetas o vuelve a "
                    + "elegir la carpeta en Importar."
            }
            self.escaneando = false
            self.ultimoEscaneo = Date()
        }
    }

    private func aplicar(_ resultado: EscaneoBiblioteca.Resultado,
                         detectados04: [Detectado04] = []) {
        // Defensa en profundidad: con error de raíz no se toca nada.
        guard resultado.errorRaiz == nil else {
            errorEscaneo = resultado.errorRaiz
            return
        }
        let anteriores = Dictionary(biblioteca.map { ($0.id, $0) },
                                    uniquingKeysWith: { primero, _ in primero })
        let catalogoPorID = Dictionary(catalogoCompleto.map { ($0.titleID, $0) },
                                       uniquingKeysWith: { primero, _ in primero })
        var nuevasCaratulas: [String: Data] = [:]
        var nueva: [JuegoBiblioteca] = []

        for detectado in resultado.detectados {
            // Cruce con el catálogo: exacto, o base de actualización/DLC.
            var perfil: JuegoCatalogo? = nil
            if let id = detectado.titleID {
                perfil = catalogoPorID[id]
                    ?? catalogoPorID[EscaneoBiblioteca.titleIDBase(id)]
            }
            let titleID = perfil?.titleID ?? detectado.titleID
                ?? "SINID-\(detectado.nombreVisible)"
            let catalogo = perfil ?? JuegoCatalogo(
                titleID: titleID, nombre: detectado.nombreVisible, versiones: [])
            var juego = anteriores[titleID] ?? JuegoBiblioteca(catalogo: catalogo)
            juego.catalogo = catalogo
            juego.tienePerfil = perfil != nil
            juego.archivos = detectado.archivos.sorted {
                $0.tipo.rawValue < $1.tipo.rawValue
            }
            juego.rutaCaratulaRelativa = detectado.rutaCaratulaRelativa
            if let datos = detectado.datosCaratula {
                nuevasCaratulas[titleID] = datos
            }
            // Versión detectada: la del archivo base; si no, la primera que haya.
            juego.versionDetectada = juego.archivoBase?.versionDetectada
                ?? detectado.archivos.compactMap(\.versionDetectada).first
            // Estado veraz: listo si el pack construido está en
            // Documents/Peanuts/packs/<titleID> (pack.tsv +
            // main.patched.bin, lo que deja el constructor) o si hay
            // un .nup construido en la carpeta; versión detectada
            // fuera del perfil = versión no probada (como el diálogo
            // «Construir igualmente» del original).
            if RutasJuego.packListo(titleID: titleID)
                || detectado.archivos.contains(where: { $0.tipo == .construido }) {
                juego.estado = .listo
            } else if let version = juego.versionDetectada, perfil != nil,
                      !catalogo.versiones.contains(version) {
                juego.estado = .versionNoProbada
            } else if juego.estado == .listo || juego.estado == .construyendo
                        || juego.estado == .error || juego.estado == .versionNoProbada {
                juego.estado = .importado
            }
            if let i = nueva.firstIndex(where: { $0.id == juego.id }) {
                // Base, actualización y DLC del mismo juego: una sola entrada.
                for archivo in juego.archivos
                where !nueva[i].archivos.contains(archivo) {
                    nueva[i].archivos.append(archivo)
                }
                nueva[i].archivos.sort { $0.tipo.rawValue < $1.tipo.rawValue }
                if nueva[i].rutaCaratulaRelativa == nil {
                    nueva[i].rutaCaratulaRelativa = juego.rutaCaratulaRelativa
                }
                if nueva[i].versionDetectada == nil
                    || juego.archivoBase != nil {
                    nueva[i].versionDetectada = juego.versionDetectada
                        ?? nueva[i].versionDetectada
                }
                if juego.estado == .listo { nueva[i].estado = .listo }
                else if nueva[i].estado != .listo,
                        juego.estado == .versionNoProbada {
                    nueva[i].estado = .versionNoProbada
                }
            } else {
                nueva.append(juego)
            }
        }
        // Juegos 04… que el escaneo dejó sin ID: entran con su title
        // ID de verdad. La entrada «SINID-…» que el escaneo hubiera
        // creado para el mismo archivo se retira y le pasa sus
        // ajustes, tiempo jugado y fecha de añadido.
        for detectado in detectados04 {
            let rutas = Set(detectado.archivos.map(\.rutaRelativa))
            var heredada: JuegoBiblioteca? = anteriores[detectado.titleID]
            nueva.removeAll { entrada in
                guard entrada.id.hasPrefix("SINID-"),
                      entrada.archivos.contains(
                        where: { rutas.contains($0.rutaRelativa) })
                else { return false }
                if heredada == nil { heredada = anteriores[entrada.id] ?? entrada }
                return true
            }
            if let i = nueva.firstIndex(where: { $0.id == detectado.titleID }) {
                for archivo in detectado.archivos
                where !nueva[i].archivos.contains(archivo) {
                    nueva[i].archivos.append(archivo)
                }
                continue
            }
            let perfil = catalogoPorID[detectado.titleID]
            let catalogo = perfil ?? JuegoCatalogo(
                titleID: detectado.titleID, nombre: detectado.nombre,
                versiones: [])
            var juego = heredada ?? JuegoBiblioteca(catalogo: catalogo)
            juego.catalogo = catalogo
            juego.tienePerfil = perfil != nil
            juego.archivos = detectado.archivos.sorted {
                $0.tipo.rawValue < $1.tipo.rawValue
            }
            juego.versionDetectada = detectado.archivos
                .compactMap(\.versionDetectada).first
            if RutasJuego.packListo(titleID: detectado.titleID)
                || detectado.archivos.contains(where: { $0.tipo == .construido }) {
                juego.estado = .listo
            } else if juego.estado == .listo || juego.estado == .construyendo
                        || juego.estado == .error
                        || juego.estado == .versionNoProbada {
                juego.estado = .importado
            }
            nueva.append(juego)
        }
        // Huérfanas: entradas que este escaneo no detectó (carpeta
        // movida, disco fuera, archivo renombrado) se conservan con
        // sus ajustes, tiempo jugado y carátula en vez de borrarse;
        // si su pack sigue en Documents, quedan listas para jugar.
        // Quedan ocultas tras su interruptor (los «hidden» del
        // original) y solo desaparecen si el jugador las quita a mano.
        let detectadas = Set(nueva.map(\.id))
        idsHuerfanos = Set(biblioteca.map(\.id)).subtracting(detectadas)
        for anterior in biblioteca where !detectadas.contains(anterior.id) {
            var huerfana = anterior
            if RutasJuego.packListo(titleID: huerfana.id) {
                huerfana.estado = .listo
            }
            nueva.append(huerfana)
            if let datos = caratulas[huerfana.id] {
                nuevasCaratulas[huerfana.id] = datos
            }
        }
        for (id, datos) in caratulasPropias { nuevasCaratulas[id] = datos }
        caratulas = nuevasCaratulas
        biblioteca = nueva.sorted {
            $0.catalogo.nombre.localizedCaseInsensitiveCompare($1.catalogo.nombre)
                == .orderedAscending
        }
        // Si el constructor tiene un trabajo en curso o recién
        // terminado, su estado manda sobre lo que el escaneo dedujo.
        let constructor = ConstructorJuego.compartido
        if !constructor.titleIDActual.isEmpty {
            sincronizarEstadoConstructor(titleID: constructor.titleIDActual,
                                         estado: constructor.estado)
        }
    }

    // MARK: Subcarpetas ilegibles y title ID 04…

    /// Un juego con title ID 04… encontrado en la carpeta (ver
    /// `revisarCarpeta`): entra en la biblioteca con su ID de verdad.
    struct Detectado04 {
        var titleID: String
        var nombre: String
        var archivos: [ArchivoJuego] = []
    }

    /// Recorre la carpeta como el escaneo (6 niveles, sin ocultos) y
    /// recoge lo que este no dice: las subcarpetas que no se pueden
    /// leer —sin esto sus juegos faltarían sin explicación— y los
    /// archivos y carpetas de juego cuyo nombre trae un title ID
    /// 04… de 16 hex, que la regex del escaneo (solo 01…) no acepta.
    /// La raíz no se cuenta: si ella es ilegible manda `errorRaiz`.
    nonisolated private static func revisarCarpeta(
        _ raiz: URL) -> (ilegibles: [String], detectados04: [Detectado04]) {
        var ilegibles: [String] = []
        var porID: [String: Int] = [:]
        var detectados: [Detectado04] = []
        let extensionesJuego: Set<String> = ["nsp", "xci", "nsz", "xcz", "nup"]

        func registrar(titleID: String, nombre: String,
                       archivo: ArchivoJuego) {
            if let i = porID[titleID] {
                if !detectados[i].archivos.contains(archivo) {
                    detectados[i].archivos.append(archivo)
                }
            } else {
                porID[titleID] = detectados.count
                detectados.append(Detectado04(
                    titleID: titleID,
                    nombre: EscaneoBiblioteca.nombreLimpio(nombre),
                    archivos: [archivo]))
            }
        }

        func relativa(_ url: URL) -> String {
            let ruta = url.path
            let base = raiz.path.hasSuffix("/") ? raiz.path : raiz.path + "/"
            return ruta.hasPrefix(base)
                ? String(ruta.dropFirst(base.count)) : url.lastPathComponent
        }

        /// Title ID 04… de 16 hex en el nombre, sin pegarse a más hex.
        func titleID04(en nombre: String) -> String? {
            let patron = "(?<![0-9A-Fa-f])04[0-9A-Fa-f]{14}(?![0-9A-Fa-f])"
            guard let rango = nombre.range(of: patron,
                                           options: .regularExpression)
            else { return nil }
            return String(nombre[rango]).uppercased()
        }

        func esCarpetaDeJuego(_ url: URL) -> Bool {
            let fm = FileManager.default
            if fm.fileExists(atPath: url.appendingPathComponent(
                "nsp-direct.tsv").path) { return true }
            for marca in ["romfs", "exefs", "base", "updates"] {
                var esCarpeta: ObjCBool = false
                if fm.fileExists(
                    atPath: url.appendingPathComponent(marca).path,
                    isDirectory: &esCarpeta), esCarpeta.boolValue {
                    return true
                }
            }
            return false
        }

        func recorrer(_ directorio: URL, profundidad: Int,
                      titleIDPadre: String?) {
            guard profundidad <= 6 else { return }
            let entradas: [URL]
            do {
                entradas = try FileManager.default.contentsOfDirectory(
                    at: directorio,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles])
            } catch {
                if profundidad > 0 {
                    ilegibles.append(relativa(directorio))
                }
                return
            }
            for entrada in entradas.sorted(
                by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let esCarpeta = (try? entrada.resourceValues(
                    forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let nombre = entrada.lastPathComponent
                if esCarpeta {
                    let id = titleID04(en: nombre) ?? titleIDPadre
                    if let id, esCarpetaDeJuego(entrada) {
                        registrar(
                            titleID: id, nombre: nombre,
                            archivo: ArchivoJuego(
                                nombre: nombre,
                                rutaRelativa: relativa(entrada),
                                formato: "carpeta", tipo: .carpeta,
                                versionDetectada:
                                    EscaneoBiblioteca.version(en: nombre)))
                    } else {
                        recorrer(entrada, profundidad: profundidad + 1,
                                 titleIDPadre: id)
                    }
                    continue
                }
                let ext = entrada.pathExtension.lowercased()
                guard extensionesJuego.contains(ext),
                      let id = titleID04(en: nombre) ?? titleIDPadre
                else { continue }
                registrar(
                    titleID: id,
                    nombre: entrada.deletingPathExtension().lastPathComponent,
                    archivo: ArchivoJuego(
                        nombre: nombre, rutaRelativa: relativa(entrada),
                        formato: ext.uppercased(),
                        tipo: ext == "nup" ? .construido : .base,
                        versionDetectada:
                            EscaneoBiblioteca.version(en: nombre)))
            }
        }

        recorrer(raiz, profundidad: 0, titleIDPadre: nil)
        return (ilegibles, detectados)
    }
}
