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
            .sheet(isPresented: $preguntandoQuienJuega) {
                QuienJuegaView().environmentObject(tienda)
            }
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

    init() {}
    init(biblioteca: [JuegoBiblioteca], ajustes: AjustesApp,
         superficie: EstadoSuperficie) {
        self.biblioteca = biblioteca; self.ajustes = ajustes
        self.superficie = superficie
    }
    // Tolerante: un JSON de una tanda anterior no debe perder la biblioteca.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        biblioteca = try c.decodeIfPresent([JuegoBiblioteca].self, forKey: .biblioteca) ?? []
        ajustes = try c.decodeIfPresent(AjustesApp.self, forKey: .ajustes) ?? AjustesApp()
        superficie = try c.decodeIfPresent(EstadoSuperficie.self, forKey: .superficie) ?? EstadoSuperficie()
    }
}

/// Estado de la app.
@MainActor
final class Tienda: ObservableObject {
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
            biblioteca = estado.biblioteca
            ajustes = estado.ajustes
            superficie = estado.superficie
        }
        caratulasPropias = Self.cargarCaratulasPropias()
        caratulas = caratulasPropias
        fotosUsuarios = Self.cargarFotosUsuarios()
        fotoFondoEditor = Self.cargarFotoFondoEditor()
        cargando = false
        if superficie.local.idJugador.isEmpty {
            // Tras cargando=false para que el ID generado se persista.
            superficie.local.idJugador = "PN-" + String(UUID().uuidString.prefix(8))
        }
    }

    func indice(de juego: JuegoBiblioteca) -> Int? {
        biblioteca.firstIndex { $0.id == juego.id }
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
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let datos = try? Data(contentsOf: url),
           let estado = try? JSONDecoder().decode(EstadoGuardado.self, from: datos) {
            return estado
        }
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

    private func escribirEstado() {
        guard let url = Self.urlEstado else { return }
        let estado = EstadoGuardado(biblioteca: biblioteca,
                                    ajustes: ajustes,
                                    superficie: superficie)
        guard let datos = try? JSONEncoder().encode(estado) else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Copia .bak de lo anterior antes de escribir encima.
        if FileManager.default.fileExists(atPath: url.path) {
            let copia = url.appendingPathExtension("bak")
            try? FileManager.default.removeItem(at: copia)
            try? FileManager.default.copyItem(at: url, to: copia)
        }
        try? datos.write(to: url, options: .atomic)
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

    func guardarCaratulaPropia(id: String, datos: Data) {
        caratulasPropias[id] = datos
        caratulas[id] = datos
        guard let carpeta = Self.carpetaCaratulas else { return }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        // Nombre de archivo = id en base64 seguro para URL, reversible
        // también para juegos sin title ID (su id lleva el nombre).
        let nombreSeguro = Data(id.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try? datos.write(to: carpeta.appendingPathComponent(
            nombreSeguro + ".img"), options: .atomic)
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
            if let datos = try? Data(contentsOf: archivo) {
                resultado[archivo.deletingPathExtension().lastPathComponent] = datos
            }
        }
        return resultado
    }

    func guardarFotoUsuario(id: String, datos: Data) {
        fotosUsuarios[id] = datos
        guard let carpeta = Self.carpetaFotos else { return }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        try? datos.write(to: carpeta.appendingPathComponent(id + ".img"),
                         options: .atomic)
    }

    private static func cargarFotoFondoEditor() -> Data? {
        guard let carpeta = carpetaFotos else { return nil }
        return try? Data(contentsOf: carpeta.appendingPathComponent("fondo-editor.img"))
    }

    func guardarFotoFondoEditor(datos: Data) {
        fotoFondoEditor = datos
        guard let carpeta = Self.carpetaFotos else { return }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        try? datos.write(to: carpeta.appendingPathComponent("fondo-editor.img"),
                         options: .atomic)
    }

    func borrarFotoUsuario(id: String) {
        fotosUsuarios[id] = nil
        guard let carpeta = Self.carpetaFotos else { return }
        try? FileManager.default.removeItem(
            at: carpeta.appendingPathComponent(id + ".img"))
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
            let resultado = await Task.detached(priority: .userInitiated) {
                let accediendo = carpeta.startAccessingSecurityScopedResource()
                defer { if accediendo { carpeta.stopAccessingSecurityScopedResource() } }
                return EscaneoBiblioteca.escanear(carpeta: carpeta)
            }.value
            guard !Task.isCancelled else { self.escaneando = false; return }
            self.aplicar(resultado)
            self.escaneando = false
            self.ultimoEscaneo = Date()
        }
    }

    private func aplicar(_ resultado: EscaneoBiblioteca.Resultado) {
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
            // Estado veraz: listo solo si hay un .nup construido; versión
            // detectada fuera del perfil = versión no probada (como el
            // diálogo «Construir igualmente» del original).
            if detectado.archivos.contains(where: { $0.tipo == .construido }) {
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
        for (id, datos) in caratulasPropias { nuevasCaratulas[id] = datos }
        caratulas = nuevasCaratulas
        biblioteca = nueva.sorted {
            $0.catalogo.nombre.localizedCaseInsensitiveCompare($1.catalogo.nombre)
                == .orderedAscending
        }
    }
}
