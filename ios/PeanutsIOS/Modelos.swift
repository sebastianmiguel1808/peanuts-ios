import Foundation

/// Un juego del catálogo de perfiles de Peanuts Native (`games/<titleID>/game.tsv`).
struct JuegoCatalogo: Codable, Identifiable, Hashable {
    let titleID: String
    let nombre: String
    let versiones: [String]
    var id: String { titleID }
}

/// Estado de un juego en la biblioteca del iPhone, como el original:
/// listo (marca verde), falta construir, versión no probada o construyendo.
enum EstadoJuego: String, Codable {
    case sinImportar = "Sin importar"
    case importado = "Importado"
    case versionNoProbada = "Versión no probada"
    case construyendo = "Construyendo"
    case listo = "Listo para jugar"
    case error = "Error"
}

/// Tipo de archivo encontrado en la carpeta de juegos.
enum TipoArchivoJuego: String, Codable {
    case base = "Base"
    case actualizacion = "Actualización"
    case dlc = "DLC"
    case construido = "Construido"
    case carpeta = "Carpeta"
}

/// Un archivo (o carpeta) real encontrado al escanear la carpeta de juegos.
/// Solo se guarda la ruta relativa a esa carpeta: nada sale del dispositivo.
struct ArchivoJuego: Codable, Equatable, Identifiable {
    var nombre: String
    var rutaRelativa: String
    var formato: String            // NSP, XCI, NSZ, XCZ, NUP o carpeta
    var tipo: TipoArchivoJuego
    var versionDetectada: String?  // del nombre, p. ej. [v1.2.0]
    var id: String { rutaRelativa }
}

/// Reescalador. En Android: Nearest/Bilinear/FSR 1/SGSR 1/Native…; en iOS el
/// equivalente fiel es MetalFX, sin fingir SGSR/FSR ni drivers Turnip.
enum Reescalador: String, Codable, CaseIterable {
    case metalFX = "MetalFX"
    case nativo = "Nativo"
    case bilineal = "Bilineal"
    case vecino = "Vecino más cercano"
}

/// Ajustes por juego, espejo de la página de juego de Peanuts Native.
/// Calidad original/máxima por defecto; todo cambiable en el launcher.
/// Un valor `nil` significa «Predeterminado»: sigue a Ajustes globales
/// (herencia juego > recomendación del perfil > global, como el original),
/// y en los diálogos la opción «Predeterminado (…)» va primera.
struct AjustesJuego: Codable, Equatable {
    // Gráficos
    var modoConsola: ModoConsola? = nil
    var escalaResolucion: Double? = nil       // 0.5x ... 2x
    var reescalador: Reescalador? = nil
    var nitidez: Double = 0.5
    var relacionAspecto: String? = nil        // nil = la del juego
    var limiteFps: Int? = nil                 // nil = predeterminado, 0 = el del juego
    var mantener60: Bool = false
    var velocidadCompleta: Bool = true
    var resolucionDinamica: Bool? = nil
    var generacionFotogramas: Bool = false
    // Companion (panel en una pantalla)
    var panelCompanion: Bool = true
    var companionMuestra: String = "Automático"
    var companionPaquete: String? = nil
    var companionBookmark: Data? = nil
    var panelTamano: Double = 0.38
    var panelTransparencia: Double = 0.92
    // Controles
    var controlesTactiles: Bool = true
    var opacidadControles: Double = 0.85
    var vibracion: Bool = true
    var sensibilidadMovimiento: Double = 1.0
    var etiquetasXbox: Bool = false
    // Opciones del juego
    var trucosActivados: Bool = true
    /// amiibo tri-estado, como `AmiiboSwitch` del original: la
    /// elección de este juego manda y, si no hay elección (nil),
    /// manda el interruptor global. `amiiboActivado` es solo la
    /// clave vieja para migrar estados guardados (ver decode).
    var amiiboEleccion: Bool? = nil
    var amiiboActivado: Bool = true

    /// PN_AMIIBO efectivo de este juego (AmiiboSwitch.on).
    func amiiboEfectivo(global: Bool) -> Bool {
        amiiboEleccion ?? global
    }
    var linkPlay: Bool = false
    var idiomaJuego: String? = nil            // nil = el de la consola
    var horaDelDia: String? = nil             // nil = la real
    // Avanzado
    var ahorroRAM: Bool = false               // RAM saver
    var nucleosRapidos: Bool = false          // Use fast cores
    var temporizacionGPU: Bool = false
    var dibujosInstanciados: Bool = true
    var pasadasClasicas: Bool = false
    var pipelinesFondo: Bool = true
    var pausaAlVolver: Bool = true
    var entornoExtra: String = ""
    /// Interruptores avanzados fijados para este juego (clave DM_* → valor).
    /// Ausente = «Auto»: no se escribe en env.txt, decide app/perfil.
    var interruptores: [String: String] = [:]
    // Mods, trucos y amiibo importados por el jugador (solo nombres)
    var mods: [String] = []
    var amiiboVirtual: String? = nil
    var informeFuncionamiento: String? = nil

    enum ModoConsola: String, Codable, CaseIterable {
        case sobremesa = "Sobremesa"
        case portatil = "Portátil"
    }

    init() {}

    // Decodificación tolerante: un estado guardado por una versión anterior
    // de la app no debe perderse al añadir ajustes nuevos.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modoConsola = try c.decodeIfPresent(ModoConsola.self, forKey: .modoConsola)
        escalaResolucion = try c.decodeIfPresent(Double.self, forKey: .escalaResolucion)
        reescalador = try c.decodeIfPresent(Reescalador.self, forKey: .reescalador)
        nitidez = try c.decodeIfPresent(Double.self, forKey: .nitidez) ?? 0.5
        relacionAspecto = try c.decodeIfPresent(String.self, forKey: .relacionAspecto)
        limiteFps = try c.decodeIfPresent(Int.self, forKey: .limiteFps)
        mantener60 = try c.decodeIfPresent(Bool.self, forKey: .mantener60) ?? false
        velocidadCompleta = try c.decodeIfPresent(Bool.self, forKey: .velocidadCompleta) ?? true
        resolucionDinamica = try c.decodeIfPresent(Bool.self, forKey: .resolucionDinamica)
        generacionFotogramas = try c.decodeIfPresent(Bool.self, forKey: .generacionFotogramas) ?? false
        panelCompanion = try c.decodeIfPresent(Bool.self, forKey: .panelCompanion) ?? true
        companionMuestra = try c.decodeIfPresent(String.self, forKey: .companionMuestra) ?? "Automático"
        companionPaquete = try c.decodeIfPresent(String.self, forKey: .companionPaquete)
        companionBookmark = try c.decodeIfPresent(Data.self, forKey: .companionBookmark)
        panelTamano = try c.decodeIfPresent(Double.self, forKey: .panelTamano) ?? 0.38
        panelTransparencia = try c.decodeIfPresent(Double.self, forKey: .panelTransparencia) ?? 0.92
        controlesTactiles = try c.decodeIfPresent(Bool.self, forKey: .controlesTactiles) ?? true
        opacidadControles = try c.decodeIfPresent(Double.self, forKey: .opacidadControles) ?? 0.85
        vibracion = try c.decodeIfPresent(Bool.self, forKey: .vibracion) ?? true
        sensibilidadMovimiento = try c.decodeIfPresent(Double.self, forKey: .sensibilidadMovimiento) ?? 1.0
        etiquetasXbox = try c.decodeIfPresent(Bool.self, forKey: .etiquetasXbox) ?? false
        trucosActivados = try c.decodeIfPresent(Bool.self, forKey: .trucosActivados) ?? true
        amiiboActivado = try c.decodeIfPresent(Bool.self, forKey: .amiiboActivado) ?? true
        // Migración del interruptor viejo (global Y juego, juego
        // encendido por defecto): un false guardado era un apagado
        // expreso y sigue mandando; un true era el defecto (o un
        // encendido que solo valía con el global) y pasa a «sigue
        // al global», con el mismo resultado efectivo de antes.
        // La elección nueva se guarda en su propia clave, así un
        // true expreso de ahora no se confunde al releer.
        if c.contains(.amiiboEleccion) {
            amiiboEleccion = try c.decodeIfPresent(Bool.self,
                                                   forKey: .amiiboEleccion)
        } else {
            amiiboEleccion = amiiboActivado ? nil : false
        }
        linkPlay = try c.decodeIfPresent(Bool.self, forKey: .linkPlay) ?? false
        idiomaJuego = try c.decodeIfPresent(String.self, forKey: .idiomaJuego)
        horaDelDia = try c.decodeIfPresent(String.self, forKey: .horaDelDia)
        ahorroRAM = try c.decodeIfPresent(Bool.self, forKey: .ahorroRAM) ?? false
        nucleosRapidos = try c.decodeIfPresent(Bool.self, forKey: .nucleosRapidos) ?? false
        temporizacionGPU = try c.decodeIfPresent(Bool.self, forKey: .temporizacionGPU) ?? false
        dibujosInstanciados = try c.decodeIfPresent(Bool.self, forKey: .dibujosInstanciados) ?? true
        pasadasClasicas = try c.decodeIfPresent(Bool.self, forKey: .pasadasClasicas) ?? false
        pipelinesFondo = try c.decodeIfPresent(Bool.self, forKey: .pipelinesFondo) ?? true
        pausaAlVolver = try c.decodeIfPresent(Bool.self, forKey: .pausaAlVolver) ?? true
        entornoExtra = try c.decodeIfPresent(String.self, forKey: .entornoExtra) ?? ""
        interruptores = try c.decodeIfPresent([String: String].self, forKey: .interruptores) ?? [:]
        mods = try c.decodeIfPresent([String].self, forKey: .mods) ?? []
        amiiboVirtual = try c.decodeIfPresent(String.self, forKey: .amiiboVirtual)
        informeFuncionamiento = try c.decodeIfPresent(String.self, forKey: .informeFuncionamiento)
    }
}

/// Ajustes generales de la app (Ajustes de Peanuts Native, traducidos).
/// Son los valores «Predeterminado» que hereda cada juego sin fijar.
struct AjustesApp: Codable, Equatable {
    var modoConsolaGlobal: AjustesJuego.ModoConsola = .sobremesa
    var escalaResolucionGlobal: Double = 1.0
    var reescaladorGlobal: Reescalador = .metalFX
    var limiteFpsGlobal: Int = 0              // 0 = el del juego
    var resolucionDinamicaGlobal: Bool = true
    var movimientoReducido: Bool = false
    var mostrarFps: Bool = true
    var carpetaSavesPropia: Bool = false
    var tema: String = "Clásico"   // Ajustes › App › Aspecto › Tema
    var kitsImportados: [String] = []
    // Biblioteca
    var soloCargando: Bool = false
    var construirNocturno: Bool = false
    var ignorarPCs: Bool = false
    var directoNSP: Bool = true
    var columnasBiblioteca: Int = 3
    // Consola
    var idiomaConsola: String = "Español"
    var horaDelDiaGlobal: String = "Hora real"
    // Gráficos
    var nitidezGlobal: Double = 0.5
    var filtroCRT: Bool = false
    var filtroCRTCompanion: Bool = false
    var generacionFotogramasGlobal: Bool = false
    var nucleosRapidosGlobal: Bool = false
    var aprenderShaders: Bool = true
    var overlay: String = "Normal"
    // Controles
    var panelEnJuego: Bool = true
    var botonMenuRapido: String = "Deslizar desde el borde"
    // Pantallas
    var companionJuntoAlJuego: Bool = true
    var rotacionPantalla: String = "Automática"
    var pantallaEncendidaPreparando: Bool = true
    var juegoSinCompanion: String = "Estadísticas en vivo"
    // Usuarios
    var amiiboGlobal: Bool = false
    // App
    var vistaInicio: String = "Cuadrícula"
    var temaFondoPersonalizado: String = "Carbón"
    var temaAcentoPersonalizado: String = "Amarillo"
    var vibracionApp: Bool = true
    var sonidosMenu: Bool = false
    var avisosEmergentes: Bool = true
    var avisosEnJuegos: String = "Arriba"
    var tiempoAviso: Double = 4
    var tamanoAviso: String = "Normal"
    var avisosALaVez: Int = 2
    var sonidoAviso: Bool = false
    var pestanaMods: Bool = true
    var actualizacionesBeta: Bool = false
    var experienciaSuave: Bool = false
    var pantallaInicio: String = "Biblioteca"
    var avisoGraficosPreparando: Bool = true
    var avisoDriverGraficos: Bool = true
    var sonidoOtrasApps: Bool = true
    // Desarrollador
    var vistaDesarrollador: Bool = false
    var mostrarOpcionesDesarrollador: Bool = false
    /// Interruptores avanzados globales (clave DM_* → valor; ausente = Auto).
    var interruptoresGlobales: [String: String] = [:]
    // Menú rápido: Pantalla y Ajustes del menú
    var formaPantalla: String = "Ajustar"
    var tamanoPantalla: Double = 1.0
    var posicionPantalla: String = "Centro"
    var tamanoMenu: String = "Normal"
    var textoMenu: String = "Normal"
    var menuAbreComo: String = "Dos menús"
    var empezarPausado: Bool = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modoConsolaGlobal = try c.decodeIfPresent(AjustesJuego.ModoConsola.self, forKey: .modoConsolaGlobal) ?? .sobremesa
        escalaResolucionGlobal = try c.decodeIfPresent(Double.self, forKey: .escalaResolucionGlobal) ?? 1.0
        reescaladorGlobal = try c.decodeIfPresent(Reescalador.self, forKey: .reescaladorGlobal) ?? .metalFX
        limiteFpsGlobal = try c.decodeIfPresent(Int.self, forKey: .limiteFpsGlobal) ?? 0
        resolucionDinamicaGlobal = try c.decodeIfPresent(Bool.self, forKey: .resolucionDinamicaGlobal) ?? true
        movimientoReducido = try c.decodeIfPresent(Bool.self, forKey: .movimientoReducido) ?? false
        mostrarFps = try c.decodeIfPresent(Bool.self, forKey: .mostrarFps) ?? true
        carpetaSavesPropia = try c.decodeIfPresent(Bool.self, forKey: .carpetaSavesPropia) ?? false
        tema = try c.decodeIfPresent(String.self, forKey: .tema) ?? "Clásico"
        kitsImportados = try c.decodeIfPresent([String].self, forKey: .kitsImportados) ?? []
        soloCargando = try c.decodeIfPresent(Bool.self, forKey: .soloCargando) ?? false
        construirNocturno = try c.decodeIfPresent(Bool.self, forKey: .construirNocturno) ?? false
        ignorarPCs = try c.decodeIfPresent(Bool.self, forKey: .ignorarPCs) ?? false
        directoNSP = try c.decodeIfPresent(Bool.self, forKey: .directoNSP) ?? true
        columnasBiblioteca = try c.decodeIfPresent(Int.self, forKey: .columnasBiblioteca) ?? 3
        idiomaConsola = try c.decodeIfPresent(String.self, forKey: .idiomaConsola) ?? "Español"
        horaDelDiaGlobal = try c.decodeIfPresent(String.self, forKey: .horaDelDiaGlobal) ?? "Hora real"
        nitidezGlobal = try c.decodeIfPresent(Double.self, forKey: .nitidezGlobal) ?? 0.5
        filtroCRT = try c.decodeIfPresent(Bool.self, forKey: .filtroCRT) ?? false
        filtroCRTCompanion = try c.decodeIfPresent(Bool.self, forKey: .filtroCRTCompanion) ?? false
        generacionFotogramasGlobal = try c.decodeIfPresent(Bool.self, forKey: .generacionFotogramasGlobal) ?? false
        nucleosRapidosGlobal = try c.decodeIfPresent(Bool.self, forKey: .nucleosRapidosGlobal) ?? false
        aprenderShaders = try c.decodeIfPresent(Bool.self, forKey: .aprenderShaders) ?? true
        overlay = try c.decodeIfPresent(String.self, forKey: .overlay) ?? "Normal"
        panelEnJuego = try c.decodeIfPresent(Bool.self, forKey: .panelEnJuego) ?? true
        botonMenuRapido = try c.decodeIfPresent(String.self, forKey: .botonMenuRapido) ?? "Deslizar desde el borde"
        companionJuntoAlJuego = try c.decodeIfPresent(Bool.self, forKey: .companionJuntoAlJuego) ?? true
        rotacionPantalla = try c.decodeIfPresent(String.self, forKey: .rotacionPantalla) ?? "Automática"
        pantallaEncendidaPreparando = try c.decodeIfPresent(Bool.self, forKey: .pantallaEncendidaPreparando) ?? true
        juegoSinCompanion = try c.decodeIfPresent(String.self, forKey: .juegoSinCompanion) ?? "Estadísticas en vivo"
        amiiboGlobal = try c.decodeIfPresent(Bool.self, forKey: .amiiboGlobal) ?? false
        vistaInicio = try c.decodeIfPresent(String.self, forKey: .vistaInicio) ?? "Cuadrícula"
        temaFondoPersonalizado = try c.decodeIfPresent(String.self, forKey: .temaFondoPersonalizado) ?? "Carbón"
        temaAcentoPersonalizado = try c.decodeIfPresent(String.self, forKey: .temaAcentoPersonalizado) ?? "Amarillo"
        vibracionApp = try c.decodeIfPresent(Bool.self, forKey: .vibracionApp) ?? true
        sonidosMenu = try c.decodeIfPresent(Bool.self, forKey: .sonidosMenu) ?? false
        avisosEmergentes = try c.decodeIfPresent(Bool.self, forKey: .avisosEmergentes) ?? true
        avisosEnJuegos = try c.decodeIfPresent(String.self, forKey: .avisosEnJuegos) ?? "Arriba"
        tiempoAviso = try c.decodeIfPresent(Double.self, forKey: .tiempoAviso) ?? 4
        tamanoAviso = try c.decodeIfPresent(String.self, forKey: .tamanoAviso) ?? "Normal"
        avisosALaVez = try c.decodeIfPresent(Int.self, forKey: .avisosALaVez) ?? 2
        sonidoAviso = try c.decodeIfPresent(Bool.self, forKey: .sonidoAviso) ?? false
        pestanaMods = try c.decodeIfPresent(Bool.self, forKey: .pestanaMods) ?? true
        actualizacionesBeta = try c.decodeIfPresent(Bool.self, forKey: .actualizacionesBeta) ?? false
        experienciaSuave = try c.decodeIfPresent(Bool.self, forKey: .experienciaSuave) ?? false
        pantallaInicio = try c.decodeIfPresent(String.self, forKey: .pantallaInicio) ?? "Biblioteca"
        avisoGraficosPreparando = try c.decodeIfPresent(Bool.self, forKey: .avisoGraficosPreparando) ?? true
        avisoDriverGraficos = try c.decodeIfPresent(Bool.self, forKey: .avisoDriverGraficos) ?? true
        sonidoOtrasApps = try c.decodeIfPresent(Bool.self, forKey: .sonidoOtrasApps) ?? true
        vistaDesarrollador = try c.decodeIfPresent(Bool.self, forKey: .vistaDesarrollador) ?? false
        mostrarOpcionesDesarrollador = try c.decodeIfPresent(Bool.self, forKey: .mostrarOpcionesDesarrollador) ?? false
        interruptoresGlobales = try c.decodeIfPresent([String: String].self, forKey: .interruptoresGlobales) ?? [:]
        formaPantalla = try c.decodeIfPresent(String.self, forKey: .formaPantalla) ?? "Ajustar"
        tamanoPantalla = try c.decodeIfPresent(Double.self, forKey: .tamanoPantalla) ?? 1.0
        posicionPantalla = try c.decodeIfPresent(String.self, forKey: .posicionPantalla) ?? "Centro"
        tamanoMenu = try c.decodeIfPresent(String.self, forKey: .tamanoMenu) ?? "Normal"
        textoMenu = try c.decodeIfPresent(String.self, forKey: .textoMenu) ?? "Normal"
        menuAbreComo = try c.decodeIfPresent(String.self, forKey: .menuAbreComo) ?? "Dos menús"
        empezarPausado = try c.decodeIfPresent(Bool.self, forKey: .empezarPausado) ?? false
    }
}

/// Entrada de la biblioteca: un juego ENCONTRADO en la carpeta del jugador,
/// cruzado con el catálogo de perfiles. Sin carpeta o sin juegos la
/// biblioteca está vacía, como el original; el catálogo completo vive en
/// Acerca de › Juegos, no como juegos fingidos en la biblioteca.
struct JuegoBiblioteca: Codable, Identifiable, Equatable {
    var catalogo: JuegoCatalogo
    var tienePerfil: Bool = true
    var estado: EstadoJuego = .importado
    var ajustes = AjustesJuego()
    var tiempoJugadoSegundos: Int = 0
    var ultimoJugado: Date? = nil
    var fechaAnadido: Date = Date()
    var archivos: [ArchivoJuego] = []
    var versionDetectada: String? = nil
    var rutaCaratulaRelativa: String? = nil
    var id: String { catalogo.titleID }

    /// Filtro «Listos» de la biblioteca del original.
    var estaListo: Bool { estado == .listo }
    /// Filtro «Falta construir» (Build needed): todo lo que aún no está listo,
    /// incluido lo que se está construyendo y la versión no probada.
    var faltaConstruir: Bool { estado != .listo }
    /// Texto de estado de la tarjeta, como en el original.
    var textoEstado: String {
        switch estado {
        case .listo: return "Listo"
        case .construyendo: return "Construyendo…"
        case .error: return "Error al construir"
        case .versionNoProbada: return "Versión no probada"
        case .sinImportar, .importado: return "Falta construir"
        }
    }
    /// Subtítulo de la tarjeta: versión encontrada frente a la del perfil.
    var textoVersion: String {
        if !tienePerfil { return "Sin perfil en esta versión" }
        let perfil = catalogo.versiones.joined(separator: ", ")
        if let detectada = versionDetectada {
            return estado == .versionNoProbada
                ? "Tu copia: \(detectada) · con perfil: \(perfil)"
                : "Versión \(detectada)"
        }
        return "Versión con perfil: \(perfil)"
    }
    var archivoBase: ArchivoJuego? { archivos.first { $0.tipo == .base || $0.tipo == .carpeta } }
    var archivoActualizacion: ArchivoJuego? { archivos.first { $0.tipo == .actualizacion } }
    var archivosDLC: [ArchivoJuego] { archivos.filter { $0.tipo == .dlc } }

    init(catalogo: JuegoCatalogo) { self.catalogo = catalogo }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        catalogo = try c.decode(JuegoCatalogo.self, forKey: .catalogo)
        tienePerfil = try c.decodeIfPresent(Bool.self, forKey: .tienePerfil) ?? true
        estado = try c.decodeIfPresent(EstadoJuego.self, forKey: .estado) ?? .importado
        ajustes = try c.decodeIfPresent(AjustesJuego.self, forKey: .ajustes) ?? AjustesJuego()
        tiempoJugadoSegundos = try c.decodeIfPresent(Int.self, forKey: .tiempoJugadoSegundos) ?? 0
        ultimoJugado = try c.decodeIfPresent(Date.self, forKey: .ultimoJugado)
        fechaAnadido = try c.decodeIfPresent(Date.self, forKey: .fechaAnadido) ?? Date()
        archivos = try c.decodeIfPresent([ArchivoJuego].self, forKey: .archivos) ?? []
        versionDetectada = try c.decodeIfPresent(String.self, forKey: .versionDetectada)
        rutaCaratulaRelativa = try c.decodeIfPresent(String.self, forKey: .rutaCaratulaRelativa)
    }
}

/// Configuración inicial como el Setup del original 0.2.3: bienvenida
/// y 5 pasos — 1 acceso a archivos, 2 claves (prod.keys), 3 firmware,
/// 4 carpeta de juegos, 5 buscar kits nuevos — y el final. Solo claves
/// y firmware se pueden dejar para más tarde; sin carpeta de juegos
/// no se puede terminar (`SetupSteps.canFinish`).
/// En iOS no hay acceso a todos los archivos: cada elección entra por el
/// selector de documentos y se guarda como bookmark con alcance de seguridad.
struct ConfiguracionInicial: Codable, Equatable {
    var pasoActual: Int = 1                 // 1...5, para reanudar donde iba
    var accesoConfirmado: Bool = false      // paso 1
    var bookmarkClaves: Data? = nil         // paso 2: prod.keys propio
    var nombreClaves: String? = nil
    var bookmarkFirmware: Data? = nil       // paso 3: carpeta o .zip propio
    var nombreFirmware: String? = nil
    var bookmarkCarpetaJuegos: Data? = nil  // paso 4
    var nombreCarpetaJuegos: String? = nil
    var completada: Bool = false            // terminada: no vuelve a salir

    init() {}

    // Tolerante a campos nuevos, como el resto del estado guardado.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pasoActual = try c.decodeIfPresent(Int.self, forKey: .pasoActual) ?? 1
        accesoConfirmado = try c.decodeIfPresent(Bool.self, forKey: .accesoConfirmado) ?? false
        bookmarkClaves = try c.decodeIfPresent(Data.self, forKey: .bookmarkClaves)
        nombreClaves = try c.decodeIfPresent(String.self, forKey: .nombreClaves)
        bookmarkFirmware = try c.decodeIfPresent(Data.self, forKey: .bookmarkFirmware)
        nombreFirmware = try c.decodeIfPresent(String.self, forKey: .nombreFirmware)
        bookmarkCarpetaJuegos = try c.decodeIfPresent(Data.self, forKey: .bookmarkCarpetaJuegos)
        nombreCarpetaJuegos = try c.decodeIfPresent(String.self, forKey: .nombreCarpetaJuegos)
        completada = try c.decodeIfPresent(Bool.self, forKey: .completada) ?? false
    }

    var clavesImportadas: Bool { bookmarkClaves != nil }
    var firmwareImportado: Bool { bookmarkFirmware != nil }
    var carpetaElegida: Bool { bookmarkCarpetaJuegos != nil }

    func pasoHecho(_ paso: Int) -> Bool {
        switch paso {
        case 1: return accesoConfirmado
        case 2: return clavesImportadas
        case 3: return firmwareImportado
        case 4: return carpetaElegida
        case 5: return FeedKits.respondido
        default: return false
        }
    }
}

enum Catalogo {
    static func cargar() -> [JuegoCatalogo] {
        guard let url = Bundle.main.url(forResource: "catalogo", withExtension: "json"),
              let datos = try? Data(contentsOf: url),
              let juegos = try? JSONDecoder().decode([JuegoCatalogo].self, from: datos)
        else { return [] }
        return juegos
    }
}
