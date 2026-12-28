import Foundation
import UIKit

extension KeyedDecodingContainer {
    /// Como decodeIfPresent pero un valor de otro tipo o un
    /// enum con un raw que esta versión ya no conoce lee
    /// como ausente en vez de tumbar todo el estado guardado
    /// (biblioteca y ajustes) a la copia .bak o a cero.
    func decodeTolerante<T: Decodable>(_ type: T.Type,
                                       forKey key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

extension URL {
    /// Los datos del archivo solo si no pasa del tope,
    /// comprobando el tamaño en disco ANTES de cargarlo
    /// entero en memoria: elegir por error un archivo de
    /// gigabytes para una foto o un kit no debe tumbar la
    /// app por memoria (LiveContainer) antes de rechazarlo.
    func datosSiNoPasaDe(_ maximo: Int) -> Data? {
        if let tamano = (try? resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize,
           tamano > maximo {
            return nil
        }
        guard let datos = try? Data(contentsOf: self),
              datos.count <= maximo else { return nil }
        return datos
    }
}

/// Un valor guardado de picker, ya dentro de sus opciones:
/// fuera de la lista el picker se quedaba en blanco y el
/// valor crudo viajaba al motor.
func opcionValida(_ guardada: String, en opciones: [String],
                  defecto: String) -> String {
    opciones.contains(guardada) ? guardada : defecto
}

/// Sin repetidos, conservando el orden: una lista guardada
/// con ids duplicados rompe la identidad de los ForEach
/// (filas que se pisan, toques que van a otra fila).
func sinDuplicados<T: Identifiable>(_ lista: [T]) -> [T]
where T.ID: Hashable {
    var vistos: Set<T.ID> = []
    return lista.filter { vistos.insert($0.id).inserted }
}

/// «1 archivo» / «3 archivos», sin «truco(s)».
func textoCantidad(_ n: Int, _ singular: String,
                   _ plural: String) -> String {
    "\(n) \(n == 1 ? singular : plural)"
}

func sinDuplicados(_ lista: [String]) -> [String] {
    var vistos: Set<String> = []
    return lista.filter { vistos.insert($0).inserted }
}

/// Un juego del catálogo de perfiles de Peanuts Native (`games/<titleID>/game.tsv`).
struct JuegoCatalogo: Codable, Identifiable, Hashable {
    let titleID: String
    let nombre: String
    let versiones: [String]
    var id: String { titleID }

    init(titleID: String, nombre: String, versiones: [String]) {
        self.titleID = titleID
        self.nombre = nombre
        self.versiones = versiones
    }

    // Tolerante: una entrada sin versiones no tumba el
    // catálogo entero ni la biblioteca guardada.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        titleID = c.decodeTolerante(String.self, forKey: .titleID)
            ?? ""
        nombre = c.decodeTolerante(String.self, forKey: .nombre)
            ?? titleID
        versiones = c.decodeTolerante([String].self,
                                      forKey: .versiones) ?? []
    }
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
    /// Un tipo guardado que esta versión no conoce: se lista
    /// como tal y no se finge que es la base al construir.
    case desconocido = "Desconocido"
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

    init(nombre: String, rutaRelativa: String, formato: String,
         tipo: TipoArchivoJuego, versionDetectada: String?) {
        self.nombre = nombre
        self.rutaRelativa = rutaRelativa
        self.formato = formato
        self.tipo = tipo
        self.versionDetectada = versionDetectada
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? ""
        rutaRelativa = c.decodeTolerante(String.self,
                                         forKey: .rutaRelativa) ?? ""
        formato = c.decodeTolerante(String.self, forKey: .formato)
            ?? ""
        tipo = c.decodeTolerante(TipoArchivoJuego.self, forKey: .tipo)
            ?? .desconocido
        versionDetectada = c.decodeTolerante(String.self,
                                             forKey: .versionDetectada)
    }
}

/// Reescalador. En Android: Nearest/Bilinear/FSR 1/SGSR 1/Native…; en iOS el
/// equivalente fiel es MetalFX, sin fingir SGSR/FSR ni drivers Turnip.
enum Reescalador: String, Codable, CaseIterable {
    case metalFX = "MetalFX"
    case nativo = "Nativo"
    case bilineal = "Bilineal"
    case vecino = "Vecino más cercano"
}

/// Pasos exactos de la escala de resolución del original
/// (`ResScale.QUARTERS`: 0,5 / 0,75 / 1 / 1,25 / 1,5 / 2; no hay
/// 1,75). Un valor guardado fuera de los pasos (el deslizador
/// antiguo daba 1,75) se acerca al paso más cercano al leerlo.
enum EscalaResolucion {
    static let pasos: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    static func ajustada(_ valor: Double) -> Double {
        var mejor = pasos[0]
        for paso in pasos where abs(paso - valor) < abs(mejor - valor) {
            mejor = paso
        }
        return mejor
    }
    static func texto(_ valor: Double) -> String {
        String(format: "%.2gx", locale: Locale(identifier: "es_ES"),
               ajustada(valor))
    }
}

/// Filtro CRT del original (`CrtFilter.MODES`, en su orden; el
/// índice es el valor de DM_VK_CRT): 6 modos, no un interruptor.
/// El present de iOS (Metal) aún no tiene lector de DM_VK_CRT: el
/// modo se guarda, viaja en el env como en Android y la pantalla
/// lo declara, sin fingir el efecto.
enum FiltroCRT {
    static let modos: [String] = [
        "Apagado",
        "Líneas de escaneo",
        "CRT (líneas, máscara y viñeta)",
        "CRT curvo (como CRT, con pantalla curva)",
        "Matriz de puntos (puntos de una LCD portátil)",
        "LCD3x (subpíxeles RGB de una LCD)",
    ]
    static func valido(_ indice: Int) -> Int {
        indice >= 0 && indice < modos.count ? indice : 0
    }
    static func texto(_ indice: Int) -> String { modos[valido(indice)] }
}

/// Resolución dinámica por rango, como el original
/// (`Prefs.DRS`/`DRS_NAMES`): el tamaño de render más bajo, en %
/// de la ventana, siempre hasta el 100 %. El índice 0 es
/// apagada (tamaño nativo) y el defecto global es el 5
/// (40 % a 100 %, `Prefs.DRS_DEFAULT`). Viaja como
/// DM_DRS=<mín>,100; el lector (probe.c) solo actúa en juegos
/// con filas drs_ctl, igual que en Android.
enum ResolucionDinamica {
    static let minimos: [Int] = [100, 80, 70, 60, 50, 40, 30]
    static let indicePorDefecto: Int = 5
    static func valido(_ indice: Int) -> Int {
        indice >= 0 && indice < minimos.count
            ? indice : indicePorDefecto
    }
    /// «Apagada (tamaño nativo)» o «40 % a 100 %»
    /// (`DrsSlider.title`, sin el título).
    static func texto(_ indice: Int) -> String {
        let i: Int = valido(indice)
        return i == 0 ? "Apagada (tamaño nativo)"
            : "\(minimos[i]) % a 100 %"
    }
    static func textoCorto(_ indice: Int) -> String {
        let i: Int = valido(indice)
        return i == 0 ? "Apagada" : "\(minimos[i]) %"
    }
}

/// Hora del día de la consola, como el original (`TimeOfDay`):
/// una fecha y hora concretas en formato DM_TIME
/// (yyyy-MM-ddTHH:mm) o el reloj del teléfono. No hay presets
/// (Mañana/Noche eran de esta traducción) ni hora por juego:
/// es un ajuste global y el reloj del juego corre desde ahí.
enum HoraConsola {
    static let relojTelefono: String = "Hora real"

    /// ¿Es una fecha y hora concretas y reales? (2026-02-30 no.)
    static func esConcreta(_ valor: String) -> Bool {
        fecha(de: valor) != nil
    }

    static func fecha(de valor: String) -> Date? {
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.dateFormat = "yyyy-MM-dd'T'HH:mm"
        formato.isLenient = false
        guard let fecha = formato.date(from: valor),
              formato.string(from: fecha) == valor else { return nil }
        return fecha
    }

    static func texto(de fecha: Date) -> String {
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formato.string(from: fecha)
    }

    /// Lo que muestra la fila: la fecha y hora elegidas o
    /// «El reloj del teléfono» (`TimeOfDay.label`).
    static func etiqueta(_ valor: String) -> String {
        guard let fecha = fecha(de: valor) else {
            return "El reloj del teléfono"
        }
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "es_ES")
        formato.dateStyle = .medium
        formato.timeStyle = .short
        return formato.string(from: fecha)
    }
}

/// Idiomas de consola del original (`GameLanguage.CODES`, en su
/// orden) con su nombre en español: la misma lista en Ajustes
/// globales y en la página de cada juego (antes el juego solo
/// ofrecía cuatro).
enum IdiomasConsola {
    static let lista: [(String, String)] = [
        ("en-US", "Inglés (EE. UU.)"), ("en-GB", "Inglés (Reino Unido)"),
        ("ja", "Japonés"), ("fr", "Francés"),
        ("fr-CA", "Francés (Canadá)"), ("de", "Alemán"),
        ("it", "Italiano"), ("es", "Español (España)"),
        ("es-419", "Español (Latinoamérica)"), ("nl", "Neerlandés"),
        ("pt", "Portugués"), ("pt-BR", "Portugués (Brasil)"),
        ("ru", "Ruso"), ("ko", "Coreano"),
        ("zh-Hans", "Chino (simplificado)"),
        ("zh-Hant", "Chino (tradicional)"), ("pl", "Polaco"),
        ("th", "Tailandés"),
    ]
    static func nombre(_ codigo: String) -> String {
        lista.first { $0.0 == codigo }?.1 ?? codigo
    }
    /// Nombre guardado por la versión anterior -> código.
    static func codigo(deGuardado guardado: String?) -> String? {
        guard let guardado else { return nil }
        if lista.contains(where: { $0.0 == guardado }) { return guardado }
        return ["Español": "es", "Español (Latinoamérica)": "es-419",
                "Inglés": "en-US", "Francés": "fr", "Alemán": "de",
                "Italiano": "it", "Portugués": "pt",
                "Japonés": "ja"][guardado]
    }
}

/// Nitidez del reescalador del original (`GameUpscaler.SHARPS`):
/// pasos con nombre, no un deslizador libre 0...1 (0,25 es
/// «Predeterminada», 0 la máxima y -1 apagada).
enum Nitidez {
    static let pasos: [(valor: Double, nombre: String)] = [
        (-1, "Apagada"), (1, "Más suave"), (0.5, "Suave"),
        (0.25, "Predeterminada"), (0, "Máxima"),
    ]
    static func ajustada(_ valor: Double) -> Double {
        pasos.min { abs($0.valor - valor) < abs($1.valor - valor) }?
            .valor ?? 0.25
    }
}

/// Sensibilidad de movimiento del original (`Prefs.MOTION_PCT`):
/// pasos de porcentaje, 50 % por defecto, no un deslizador libre.
enum SensibilidadMovimiento {
    static let pasos: [Double] = [0.10, 0.20, 0.30, 0.40, 0.50,
                                  0.60, 0.75, 1.00, 1.25, 1.50]
    static func ajustada(_ valor: Double) -> Double {
        pasos.min { abs($0 - valor) < abs($1 - valor) } ?? 0.5
    }
    static func texto(_ valor: Double) -> String {
        "\(Int((ajustada(valor) * 100).rounded())) %"
    }
}

/// Orden y condicionalidad de las pestañas del menú rápido en
/// el juego, como el original (`ModsPanel.opening`): Peanuts
/// primero, Rendimiento y Pantalla después; Trucos y Mods solo
/// cuando hay algo que mostrar (y sin que Ajustes › Pestaña de
/// mods ni el «mostrar en el juego» del juego los escondan);
/// amiibo solo en juegos que lo usan; Jugadores mientras la
/// partida tiene sala local u online ofrecido; Controles y
/// Ajustes del menú (General) al final. Lo aplica EnJuego.swift
/// (otro frente); aquí queda la regla pura, en un solo sitio.
enum PestanasEnJuego {
    static func orden(trucos: Bool, mods: Bool, amiibo: Bool,
                      jugadores: Bool) -> [String] {
        var nombres: [String] = ["Peanuts", "Rendimiento", "Pantalla"]
        if trucos { nombres.append("Trucos") }
        if mods { nombres.append("Mods") }
        if amiibo { nombres.append("amiibo") }
        if jugadores { nombres.append("Jugadores") }
        nombres.append("Controles")
        nombres.append("Ajustes del menú")
        return nombres
    }
}

/// Líneas de arranque de estos ajustes, en el orden de
/// `GameActivity.settingsEnv`: van antes de las líneas del
/// jugador (catálogo, env.txt, entorno extra), que ganan si
/// repiten clave. Las antepone PaginaJuego al env que pasa a
/// ArranqueJuego; la vía de la biblioteca (Vistas.swift, otro
/// frente) debe anteponer las mismas.
enum LineasArranqueParidad {
    static func lineas(juego: AjustesJuego,
                       global: AjustesApp) -> [String] {
        var lineas: [String] = []
        // Hora concreta global (DM_TIME); con el reloj del
        // teléfono no se escribe nada, como el original.
        if HoraConsola.esConcreta(global.horaDelDiaGlobal) {
            lineas.append("DM_TIME=\(global.horaDelDiaGlobal)")
        }
        // CRT: la elección del juego, si no la global
        // (CrtFilter.line; sin lector en el present Metal).
        let crt: Int = FiltroCRT.valido(
            juego.filtroCRTModo ?? global.filtroCRTModo)
        lineas.append("DM_VK_CRT=\(crt)")
        // DRS por rango: la elección del juego, si no la
        // global; apagada es 100,100 (Prefs.DRS[0]).
        let drs: Int = ResolucionDinamica.valido(
            juego.resolucionDinamicaIndice
                ?? global.resolucionDinamicaIndiceGlobal)
        lineas.append(
            "DM_DRS=\(ResolucionDinamica.minimos[drs]),100")
        return lineas
    }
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
    var nitidez: Double = 0.25
    var relacionAspecto: String? = nil        // nil = la del juego
    var limiteFps: Int? = nil                 // nil = predeterminado, 0 = el del juego
    var mantener60: Bool = false
    var velocidadCompleta: Bool = true
    /// Resolución dinámica por rango (ResolucionDinamica): la
    /// elección de este juego o nil = la global. El interruptor
    /// viejo (`resolucionDinamica` Bool) queda como acceso
    /// compatible para las pantallas que ya lo leen/escriben:
    /// encendido = 40 % a 100 % (el defecto del original) y
    /// apagado = índice 0. Una elección Bool guardada por la
    /// versión anterior no se migra: pasa a seguir a la global,
    /// como ya pasó con modo consola y frame generation.
    var resolucionDinamicaIndice: Int? = nil
    var resolucionDinamica: Bool? {
        get { resolucionDinamicaIndice.map { $0 != 0 } }
        set {
            resolucionDinamicaIndice = newValue.map {
                $0 ? ResolucionDinamica.indicePorDefecto : 0
            }
        }
    }
    /// Filtro CRT de este juego (FiltroCRT, 0...5) o nil = el
    /// global, como `CrtFilter.mode(context, titleId)`.
    var filtroCRTModo: Int? = nil
    /// Generación de fotogramas tri-estado, como el original: la
    /// elección de este juego manda (un apagado expreso gana al
    /// global encendido) y sin elección (nil) manda el global.
    /// `generacionFotogramas` queda como acceso Bool compatible
    /// para los interruptores que ya lo leen/escriben tal cual:
    /// escribirlo fija la elección; leerlo da la elección o
    /// apagado (el efectivo con global lo calcula la emisión).
    var generacionFotogramasEleccion: Bool? = nil
    var generacionFotogramas: Bool {
        get { generacionFotogramasEleccion ?? false }
        set { generacionFotogramasEleccion = newValue }
    }
    // Companion (panel en una pantalla)
    var panelCompanion: Bool = true
    var companionMuestra: String = "Automático"
    var companionPaquete: String? = nil
    var companionBookmark: Data? = nil
    var panelTamano: Double = 0.38
    var panelTransparencia: Double = 0.92
    // Controles
    var controlesTactiles: Bool = true
    var opacidadControles: Double = 0.45
    var vibracion: Bool = true
    var sensibilidadMovimiento: Double = 0.5
    var etiquetasXbox: Bool = false
    // Opciones del juego
    var trucosActivados: Bool = false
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
    /// Solo para estados guardados viejos: el original no tiene
    /// hora por juego (es global, HoraConsola) y al leer se
    /// descarta; ningún preset guardado llega al arranque.
    var horaDelDia: String? = nil
    /// Nota de la pestaña Peanuts en el juego, por juego, como
    /// el original (`note_<titleId>` de InGamePeanuts).
    var notaPeanuts: String = ""
    // Avanzado
    var ahorroRAM: Bool = false               // RAM saver
    var nucleosRapidos: Bool = false          // Use fast cores
    var temporizacionGPU: Bool = false
    var dibujosInstanciados: Bool = false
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
        modoConsola = c.decodeTolerante(ModoConsola.self, forKey: .modoConsola)
        escalaResolucion = c.decodeTolerante(Double.self, forKey: .escalaResolucion).map(EscalaResolucion.ajustada)
        reescalador = c.decodeTolerante(Reescalador.self, forKey: .reescalador)
        nitidez = Nitidez.ajustada(c.decodeTolerante(Double.self, forKey: .nitidez) ?? 0.25)
        let aspectoGuardado = c.decodeTolerante(
            String.self, forKey: .relacionAspecto)
        relacionAspecto = aspectoGuardado.flatMap {
            ["16:9", "4:3", "21:9"].contains($0) ? $0 : nil
        }
        // Solo los pasos del original; otro valor guardado pasa
        // a «Predeterminado» en vez de llegar crudo a DM_FPS_LIMIT.
        limiteFps = c.decodeTolerante(Int.self, forKey: .limiteFps)
            .flatMap { [0, 15, 20, 30, 40, 45, 60, 90, 120].contains($0) ? $0 : nil }
        mantener60 = c.decodeTolerante(Bool.self, forKey: .mantener60) ?? false
        velocidadCompleta = c.decodeTolerante(Bool.self, forKey: .velocidadCompleta) ?? true
        resolucionDinamicaIndice = c.decodeTolerante(Int.self, forKey: .resolucionDinamicaIndice)
            .map(ResolucionDinamica.valido)
        filtroCRTModo = c.decodeTolerante(Int.self, forKey: .filtroCRTModo)
            .map(FiltroCRT.valido)
        generacionFotogramasEleccion = c.decodeTolerante(Bool.self, forKey: .generacionFotogramasEleccion)
        panelCompanion = c.decodeTolerante(Bool.self, forKey: .panelCompanion) ?? true
        companionMuestra = c.decodeTolerante(String.self, forKey: .companionMuestra) ?? "Automático"
        companionPaquete = c.decodeTolerante(String.self, forKey: .companionPaquete)
        companionBookmark = c.decodeTolerante(Data.self, forKey: .companionBookmark)
        panelTamano = min(0.7, max(0.25, c.decodeTolerante(Double.self, forKey: .panelTamano) ?? 0.38))
        panelTransparencia = min(1, max(0.4, c.decodeTolerante(Double.self, forKey: .panelTransparencia) ?? 0.92))
        controlesTactiles = c.decodeTolerante(Bool.self, forKey: .controlesTactiles) ?? true
        opacidadControles = min(1, max(0.1, c.decodeTolerante(Double.self, forKey: .opacidadControles) ?? 0.45))
        vibracion = c.decodeTolerante(Bool.self, forKey: .vibracion) ?? true
        sensibilidadMovimiento = SensibilidadMovimiento.ajustada(c.decodeTolerante(Double.self, forKey: .sensibilidadMovimiento) ?? 0.5)
        etiquetasXbox = c.decodeTolerante(Bool.self, forKey: .etiquetasXbox) ?? false
        trucosActivados = c.decodeTolerante(Bool.self, forKey: .trucosActivados) ?? false
        amiiboActivado = c.decodeTolerante(Bool.self, forKey: .amiiboActivado) ?? true
        // Migración del interruptor viejo (global Y juego, juego
        // encendido por defecto): un false guardado era un apagado
        // expreso y sigue mandando; un true era el defecto (o un
        // encendido que solo valía con el global) y pasa a «sigue
        // al global», con el mismo resultado efectivo de antes.
        // La elección nueva se guarda en su propia clave, así un
        // true expreso de ahora no se confunde al releer.
        if c.contains(.amiiboEleccion) {
            amiiboEleccion = c.decodeTolerante(Bool.self,
                                                   forKey: .amiiboEleccion)
        } else {
            amiiboEleccion = amiiboActivado ? nil : false
        }
        linkPlay = c.decodeTolerante(Bool.self, forKey: .linkPlay) ?? false
        idiomaJuego = IdiomasConsola.codigo(deGuardado: c.decodeTolerante(String.self, forKey: .idiomaJuego))
        // Hora por juego: no existe en el original; se descarta.
        horaDelDia = nil
        notaPeanuts = c.decodeTolerante(String.self, forKey: .notaPeanuts) ?? ""
        ahorroRAM = c.decodeTolerante(Bool.self, forKey: .ahorroRAM) ?? false
        nucleosRapidos = c.decodeTolerante(Bool.self, forKey: .nucleosRapidos) ?? false
        temporizacionGPU = c.decodeTolerante(Bool.self, forKey: .temporizacionGPU) ?? false
        dibujosInstanciados = c.decodeTolerante(Bool.self, forKey: .dibujosInstanciados) ?? false
        pasadasClasicas = c.decodeTolerante(Bool.self, forKey: .pasadasClasicas) ?? false
        pipelinesFondo = c.decodeTolerante(Bool.self, forKey: .pipelinesFondo) ?? true
        pausaAlVolver = c.decodeTolerante(Bool.self, forKey: .pausaAlVolver) ?? true
        entornoExtra = c.decodeTolerante(String.self, forKey: .entornoExtra) ?? ""
        interruptores = c.decodeTolerante([String: String].self, forKey: .interruptores) ?? [:]
        mods = c.decodeTolerante([String].self, forKey: .mods) ?? []
        amiiboVirtual = c.decodeTolerante(String.self, forKey: .amiiboVirtual)
        informeFuncionamiento = c.decodeTolerante(String.self, forKey: .informeFuncionamiento)
    }
}

/// Ajustes generales de la app (Ajustes de Peanuts Native, traducidos).
/// Son los valores «Predeterminado» que hereda cada juego sin fijar.
struct AjustesApp: Codable, Equatable {
    /// Modo consola global opcional, como `ScreenMode.global`
    /// del original: nil = el de cada juego (su perfil decide),
    /// que es el defecto. `modoConsolaGlobal` queda como acceso
    /// no opcional compatible para las pantallas que ya lo leen
    /// (subtítulo y menú en el juego): sin elección da Sobremesa
    /// solo para mostrar; la emisión usa la elección y sin ella
    /// no escribe DM_OPMODE.
    var modoConsolaGlobalEleccion: AjustesJuego.ModoConsola? = nil
    var modoConsolaGlobal: AjustesJuego.ModoConsola {
        get { modoConsolaGlobalEleccion ?? .sobremesa }
        set { modoConsolaGlobalEleccion = newValue }
    }
    var escalaResolucionGlobal: Double = 1.0
    var reescaladorGlobal: Reescalador = .metalFX
    var limiteFpsGlobal: Int = 60             // 0 = el del juego
    /// Resolución dinámica global por rango
    /// (ResolucionDinamica; defecto 40 % a 100 %). El Bool
    /// viejo queda como acceso compatible; una elección Bool
    /// guardada no se migra (pasa al defecto del original).
    var resolucionDinamicaIndiceGlobal: Int =
        ResolucionDinamica.indicePorDefecto
    var resolucionDinamicaGlobal: Bool {
        get { resolucionDinamicaIndiceGlobal != 0 }
        set {
            resolucionDinamicaIndiceGlobal = newValue
                ? ResolucionDinamica.indicePorDefecto : 0
        }
    }
    var movimientoReducido: Bool = false
    var mostrarFps: Bool = true
    var carpetaSavesPropia: Bool = false
    var tema: String = "Clásico"   // Ajustes › App › Aspecto › Tema
    var kitsImportados: [String] = []
    // Biblioteca
    var soloCargando: Bool = false
    var construirNocturno: Bool = false
    var ignorarPCs: Bool = false
    var directoNSP: Bool = false
    var columnasBiblioteca: Int = 3
    // Consola
    /// «Idioma del teléfono» (defecto del original) o un código
    /// de consola de `GameLanguage.CODES` (en-US, es, ja…).
    var idiomaConsola: String = "Idioma del teléfono"
    /// Fecha y hora concretas (yyyy-MM-ddTHH:mm) o «Hora real»
    /// = el reloj del teléfono (HoraConsola, TimeOfDay).
    var horaDelDiaGlobal: String = HoraConsola.relojTelefono
    // Gráficos
    var nitidezGlobal: Double = 0.25
    /// Filtro CRT global, 6 modos (FiltroCRT; defecto
    /// apagado). El Bool viejo queda como acceso compatible
    /// para el menú en el juego: encendido = modo CRT (2) si
    /// estaba apagado, apagado = 0. Una elección Bool guardada
    /// no se migra (pasa a apagado, el defecto del original).
    var filtroCRTModo: Int = 0
    var filtroCRT: Bool {
        get { filtroCRTModo != 0 }
        set {
            if newValue {
                if filtroCRTModo == 0 { filtroCRTModo = 2 }
            } else {
                filtroCRTModo = 0
            }
        }
    }
    var filtroCRTCompanion: Bool = false
    var generacionFotogramasGlobal: Bool = false
    var nucleosRapidosGlobal: Bool = false
    var aprenderShaders: Bool = true
    var overlay: String = "Completo"
    // Controles
    var panelEnJuego: Bool = true
    var botonMenuRapido: String = "Ambos (como el original)"
    // Pantallas
    var companionJuntoAlJuego: Bool = false
    var rotacionPantalla: String = "Horizontal"
    var pantallaEncendidaPreparando: Bool = true
    var juegoSinCompanion: String = "Estadísticas en vivo"
    // Usuarios
    var amiiboGlobal: Bool = false
    // App
    var vistaInicio: String = "Cuadrícula"
    var temaFondoPersonalizado: String = "Carbón"
    var temaAcentoPersonalizado: String = "Cian"
    /// Invierno (Winter) es el tema limitado del original: no
    /// sale en la lista hasta que un archivo lo desbloquea
    /// (ThemeUnlock) y sin desbloqueo una elección guardada
    /// lee como Clásico (Themes.current).
    var temaInviernoDesbloqueado: Bool = false
    /// Fondo de color del tema personalizado (CustomTheme
    /// COLOURS, por nombre en español) y su atenuación hacia
    /// el fondo elegido (0...0,95; nunca menos de la mínima
    /// para que el texto tranquilo se lea, Shade.least).
    var temaColorPersonalizado: String = "Pizarra"
    var temaAtenuacionPersonalizado: Double = 0
    var vibracionApp: Bool = true
    var sonidosMenu: Bool = false
    var avisosEmergentes: Bool = true
    var avisosEnJuegos: String = "Centro arriba"
    var tiempoAviso: Double = 3
    var tamanoAviso: String = "Normal"
    var avisosALaVez: Int = 4
    var sonidoAviso: Bool = true
    var pestanaMods: Bool = true
    var actualizacionesBeta: Bool = false
    var experienciaSuave: Bool = true
    var pantallaInicio: String = "Biblioteca"
    /// Experiencia suave (SmoothItems): con el interruptor
    /// encendido, cada parte elegida quita lo suyo. Las tres
    /// vienen elegidas, como el original: pantalla de inicio
    /// sin líneas de registro, sin aviso de preparación de
    /// gráficos y sin aviso del driver. Los campos viejos
    /// `aviso…` (true = mostrar el aviso) quedan como acceso
    /// compatible invertido; una elección guardada de la
    /// versión anterior no se migra (pasa a elegida, el
    /// defecto del original).
    var suavePantallaInicio: Bool = true
    var suavePreparandoGraficos: Bool = true
    var suaveDriverGraficos: Bool = true
    var avisoGraficosPreparando: Bool {
        get { !suavePreparandoGraficos }
        set { suavePreparandoGraficos = !newValue }
    }
    var avisoDriverGraficos: Bool {
        get { !suaveDriverGraficos }
        set { suaveDriverGraficos = !newValue }
    }
    /// ¿La Experiencia suave quita esta parte? (Smooth.hides:
    /// interruptor encendido y parte elegida.)
    func suaveOculta(pantallaInicio: Bool = false,
                     preparando: Bool = false,
                     driver: Bool = false) -> Bool {
        guard experienciaSuave else { return false }
        if pantallaInicio { return suavePantallaInicio }
        if preparando { return suavePreparandoGraficos }
        if driver { return suaveDriverGraficos }
        return false
    }
    var sonidoOtrasApps: Bool = false
    /// Última pestaña del menú rápido mostrada, por nombre: el
    /// menú abre en ella, como el original (ModsTab.lastTab).
    var ultimaPestanaEnJuego: String = "Peanuts"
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
        modoConsolaGlobalEleccion = c.decodeTolerante(AjustesJuego.ModoConsola.self, forKey: .modoConsolaGlobalEleccion)
        escalaResolucionGlobal = EscalaResolucion.ajustada(c.decodeTolerante(Double.self, forKey: .escalaResolucionGlobal) ?? 1.0)
        reescaladorGlobal = c.decodeTolerante(Reescalador.self, forKey: .reescaladorGlobal) ?? .metalFX
        let limiteGuardado = c.decodeTolerante(
            Int.self, forKey: .limiteFpsGlobal) ?? 60
        limiteFpsGlobal = [0, 15, 20, 30, 40, 45, 60, 90, 120]
            .contains(limiteGuardado) ? limiteGuardado : 60
        resolucionDinamicaIndiceGlobal = ResolucionDinamica.valido(
            c.decodeTolerante(Int.self, forKey: .resolucionDinamicaIndiceGlobal)
                ?? ResolucionDinamica.indicePorDefecto)
        movimientoReducido = c.decodeTolerante(Bool.self, forKey: .movimientoReducido) ?? false
        mostrarFps = c.decodeTolerante(Bool.self, forKey: .mostrarFps) ?? true
        carpetaSavesPropia = c.decodeTolerante(Bool.self, forKey: .carpetaSavesPropia) ?? false
        tema = c.decodeTolerante(String.self, forKey: .tema) ?? "Clásico"
        kitsImportados = sinDuplicados(
            c.decodeTolerante([String].self, forKey: .kitsImportados)
                ?? [])
        soloCargando = c.decodeTolerante(Bool.self, forKey: .soloCargando) ?? false
        construirNocturno = c.decodeTolerante(Bool.self, forKey: .construirNocturno) ?? false
        ignorarPCs = c.decodeTolerante(Bool.self, forKey: .ignorarPCs) ?? false
        directoNSP = c.decodeTolerante(Bool.self, forKey: .directoNSP) ?? false
        columnasBiblioteca = min(6, max(2, c.decodeTolerante(Int.self, forKey: .columnasBiblioteca) ?? 3))
        // Nombres de la versión anterior → código de consola.
        let idiomaGuardado = c.decodeTolerante(String.self, forKey: .idiomaConsola)
            ?? "Idioma del teléfono"
        let idiomaMigrado = ["Español": "es",
                         "Español (Latinoamérica)": "es-419",
                         "Inglés": "en-US", "Francés": "fr",
                         "Alemán": "de", "Italiano": "it",
                         "Portugués": "pt", "Japonés": "ja"][idiomaGuardado]
            ?? idiomaGuardado
        // Un código que el picker no ofrece lo dejaba en
        // blanco y viajaba crudo como DM_LANG.
        idiomaConsola = opcionValida(
            idiomaMigrado,
            en: ["Idioma del teléfono"]
                + IdiomasConsola.lista.map { $0.0 },
            defecto: "Idioma del teléfono")
        // Presets de la versión anterior (Mañana, Noche…): el
        // original solo guarda una fecha concreta o el reloj
        // del teléfono; un preset pasa a «Hora real».
        let horaGuardada = c.decodeTolerante(String.self, forKey: .horaDelDiaGlobal)
            ?? HoraConsola.relojTelefono
        horaDelDiaGlobal = HoraConsola.esConcreta(horaGuardada)
            ? horaGuardada : HoraConsola.relojTelefono
        nitidezGlobal = Nitidez.ajustada(c.decodeTolerante(Double.self, forKey: .nitidezGlobal) ?? 0.25)
        filtroCRTModo = FiltroCRT.valido(
            c.decodeTolerante(Int.self, forKey: .filtroCRTModo) ?? 0)
        filtroCRTCompanion = c.decodeTolerante(Bool.self, forKey: .filtroCRTCompanion) ?? false
        generacionFotogramasGlobal = c.decodeTolerante(Bool.self, forKey: .generacionFotogramasGlobal) ?? false
        nucleosRapidosGlobal = c.decodeTolerante(Bool.self, forKey: .nucleosRapidosGlobal) ?? false
        aprenderShaders = c.decodeTolerante(Bool.self, forKey: .aprenderShaders) ?? true
        overlay = opcionValida(
            c.decodeTolerante(String.self, forKey: .overlay)
                ?? "Completo",
            en: OverlaySuperficie.presets, defecto: "Completo")
        panelEnJuego = c.decodeTolerante(Bool.self, forKey: .panelEnJuego) ?? true
        let botonGuardado = c.decodeTolerante(String.self, forKey: .botonMenuRapido) ?? "Ambos (como el original)"
        // Opciones inventadas de la versión anterior -> el defecto
        // del original; «Home del mando» es «Inicio del mando».
        botonMenuRapido = botonGuardado == "Home del mando"
            ? "Inicio del mando"
            : ["Inicio del mando", "− y + mantenidos",
               "Ambos (como el original)"].contains(botonGuardado)
                ? botonGuardado : "Ambos (como el original)"
        companionJuntoAlJuego = c.decodeTolerante(Bool.self, forKey: .companionJuntoAlJuego) ?? false
        // «Vertical» era de la versión anterior; el original
        // solo tiene horizontales y automática (ROTATION_NAMES).
        let rotacionGuardada = c.decodeTolerante(String.self, forKey: .rotacionPantalla)
            ?? "Horizontal"
        rotacionPantalla = opcionValida(
            rotacionGuardada == "Vertical"
                ? "Horizontal" : rotacionGuardada,
            en: ["Horizontal", "Horizontal fija",
                 "Horizontal invertida fija", "Automática"],
            defecto: "Horizontal")
        pantallaEncendidaPreparando = c.decodeTolerante(Bool.self, forKey: .pantallaEncendidaPreparando) ?? true
        juegoSinCompanion = opcionValida(
            c.decodeTolerante(String.self, forKey: .juegoSinCompanion)
                ?? "Estadísticas en vivo",
            en: ["Estadísticas en vivo", "Carátula", "Nada"],
            defecto: "Estadísticas en vivo")
        amiiboGlobal = c.decodeTolerante(Bool.self, forKey: .amiiboGlobal) ?? false
        vistaInicio = opcionValida(
            c.decodeTolerante(String.self, forKey: .vistaInicio)
                ?? "Cuadrícula",
            en: ["Cuadrícula", "Fila", "Compacta", "Carrusel",
                 "Carátulas"],
            defecto: "Cuadrícula")
        temaFondoPersonalizado = opcionValida(
            c.decodeTolerante(String.self,
                              forKey: .temaFondoPersonalizado)
                ?? "Carbón",
            en: TemaPeanuts.fondosPersonalizados, defecto: "Carbón")
        temaAcentoPersonalizado = opcionValida(
            c.decodeTolerante(String.self,
                              forKey: .temaAcentoPersonalizado)
                ?? "Cian",
            en: TemaPeanuts.acentosPersonalizados, defecto: "Cian")
        temaInviernoDesbloqueado = c.decodeTolerante(Bool.self, forKey: .temaInviernoDesbloqueado) ?? false
        temaColorPersonalizado = opcionValida(
            c.decodeTolerante(String.self,
                              forKey: .temaColorPersonalizado)
                ?? "Pizarra",
            en: TemaPeanuts.coloresPersonalizados.map { $0.nombre },
            defecto: "Pizarra")
        temaAtenuacionPersonalizado = min(0.95, max(0,
            c.decodeTolerante(Double.self, forKey: .temaAtenuacionPersonalizado) ?? 0))
        vibracionApp = c.decodeTolerante(Bool.self, forKey: .vibracionApp) ?? true
        sonidosMenu = c.decodeTolerante(Bool.self, forKey: .sonidosMenu) ?? false
        avisosEmergentes = c.decodeTolerante(Bool.self, forKey: .avisosEmergentes) ?? true
        // Lugares de la versión anterior → los 6 del original.
        let lugarGuardado = c.decodeTolerante(String.self, forKey: .avisosEnJuegos)
            ?? "Centro arriba"
        avisosEnJuegos = opcionValida(
            ["Arriba": "Centro arriba",
             "Abajo": "Centro abajo",
             "Izquierda": "Arriba a la izquierda",
             "Derecha": "Arriba a la derecha"][lugarGuardado]
                ?? lugarGuardado,
            en: ["Centro arriba", "Arriba a la izquierda",
                 "Arriba a la derecha", "Abajo a la izquierda",
                 "Centro abajo", "Abajo a la derecha"],
            defecto: "Centro arriba")
        // Tiempos del original (Popups.TIMES): 2, 3, 5 u 8 s;
        // un valor del deslizador viejo se acerca al más cercano.
        let tiempoGuardado = c.decodeTolerante(Double.self, forKey: .tiempoAviso) ?? 3
        tiempoAviso = [2.0, 3.0, 5.0, 8.0].min {
            abs($0 - tiempoGuardado) < abs($1 - tiempoGuardado)
        } ?? 3
        tamanoAviso = opcionValida(
            c.decodeTolerante(String.self, forKey: .tamanoAviso)
                ?? "Normal",
            en: ["Pequeño", "Normal", "Grande"], defecto: "Normal")
        // A la vez, como el original (Popups.AT_ONCE): hasta
        // cuatro, hasta dos o de uno en uno.
        let aLaVezGuardado = c.decodeTolerante(Int.self, forKey: .avisosALaVez) ?? 4
        avisosALaVez = aLaVezGuardado >= 4 ? 4
            : aLaVezGuardado >= 2 ? 2 : 1
        sonidoAviso = c.decodeTolerante(Bool.self, forKey: .sonidoAviso) ?? true
        pestanaMods = c.decodeTolerante(Bool.self, forKey: .pestanaMods) ?? true
        actualizacionesBeta = c.decodeTolerante(Bool.self, forKey: .actualizacionesBeta) ?? false
        experienciaSuave = c.decodeTolerante(Bool.self, forKey: .experienciaSuave) ?? true
        let pantallaGuardada = c.decodeTolerante(String.self, forKey: .pantallaInicio) ?? "Biblioteca"
        // «Continuar» no era una pantalla: leía como Biblioteca.
        pantallaInicio = pantallaGuardada == "Importar"
            ? "Importar" : "Biblioteca"
        suavePantallaInicio = c.decodeTolerante(Bool.self, forKey: .suavePantallaInicio) ?? true
        suavePreparandoGraficos = c.decodeTolerante(Bool.self, forKey: .suavePreparandoGraficos) ?? true
        suaveDriverGraficos = c.decodeTolerante(Bool.self, forKey: .suaveDriverGraficos) ?? true
        sonidoOtrasApps = c.decodeTolerante(Bool.self, forKey: .sonidoOtrasApps) ?? false
        ultimaPestanaEnJuego = opcionValida(
            c.decodeTolerante(String.self,
                              forKey: .ultimaPestanaEnJuego)
                ?? "Peanuts",
            en: ["Peanuts", "Rendimiento", "Pantalla", "Trucos",
                 "Mods", "amiibo", "Jugadores", "Controles",
                 "Ajustes del menú"],
            defecto: "Peanuts")
        vistaDesarrollador = c.decodeTolerante(Bool.self, forKey: .vistaDesarrollador) ?? false
        mostrarOpcionesDesarrollador = c.decodeTolerante(Bool.self, forKey: .mostrarOpcionesDesarrollador) ?? false
        interruptoresGlobales = c.decodeTolerante([String: String].self, forKey: .interruptoresGlobales) ?? [:]
        formaPantalla = opcionValida(
            c.decodeTolerante(String.self, forKey: .formaPantalla)
                ?? "Ajustar",
            en: ["Ajustar", "Estirar", "Rellenar"],
            defecto: "Ajustar")
        tamanoPantalla = min(1, max(0.5, c.decodeTolerante(Double.self, forKey: .tamanoPantalla) ?? 1.0))
        posicionPantalla = opcionValida(
            c.decodeTolerante(String.self, forKey: .posicionPantalla)
                ?? "Centro",
            en: ["Centro", "Arriba", "Abajo"], defecto: "Centro")
        tamanoMenu = opcionValida(
            c.decodeTolerante(String.self, forKey: .tamanoMenu)
                ?? "Normal",
            en: ["Pequeño", "Normal", "Grande"], defecto: "Normal")
        textoMenu = opcionValida(
            c.decodeTolerante(String.self, forKey: .textoMenu)
                ?? "Normal",
            en: ["Pequeño", "Normal", "Grande"], defecto: "Normal")
        menuAbreComo = opcionValida(
            c.decodeTolerante(String.self, forKey: .menuAbreComo)
                ?? "Dos menús",
            en: ["Dos menús", "Un menú a la derecha"],
            defecto: "Dos menús")
        empezarPausado = c.decodeTolerante(Bool.self, forKey: .empezarPausado) ?? false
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
    /// Cuánto duró la última sesión (PlayLedger.lastRun): se
    /// sella en cada guardado de TiempoJugado, así queda
    /// aunque el proceso muera con el juego.
    var ultimaSesionSegundos: Int = 0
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
        // Sin versión de pantalla registrada (p. ej. Untitled
        // Goose Game): no se enseña un «con perfil: » vacío.
        let perfil = catalogo.versiones.joined(separator: ", ")
        if let detectada = versionDetectada {
            return estado == .versionNoProbada && !perfil.isEmpty
                ? "Tu copia: \(detectada) · con perfil: \(perfil)"
                : "Versión \(detectada)"
        }
        return perfil.isEmpty
            ? "Sin versión con perfil registrada"
            : "Versión con perfil: \(perfil)"
    }
    /// Versión con perfil para filas y registros, sin vacío.
    var textoVersionPerfil: String {
        catalogo.versiones.isEmpty
            ? "Sin registrar"
            : catalogo.versiones.joined(separator: ", ")
    }
    var archivoBase: ArchivoJuego? { archivos.first { $0.tipo == .base || $0.tipo == .carpeta } }
    var archivoActualizacion: ArchivoJuego? { archivos.first { $0.tipo == .actualizacion } }
    var archivoConstruido: ArchivoJuego? { archivos.first { $0.tipo == .construido } }
    var archivosDLC: [ArchivoJuego] { archivos.filter { $0.tipo == .dlc } }

    init(catalogo: JuegoCatalogo) { self.catalogo = catalogo }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        catalogo = try c.decode(JuegoCatalogo.self, forKey: .catalogo)
        tienePerfil = c.decodeTolerante(Bool.self, forKey: .tienePerfil) ?? true
        estado = c.decodeTolerante(EstadoJuego.self, forKey: .estado) ?? .importado
        ajustes = c.decodeTolerante(AjustesJuego.self, forKey: .ajustes) ?? AjustesJuego()
        tiempoJugadoSegundos = max(0,
            c.decodeTolerante(Int.self, forKey: .tiempoJugadoSegundos) ?? 0)
        ultimaSesionSegundos = max(0,
            c.decodeTolerante(Int.self, forKey: .ultimaSesionSegundos) ?? 0)
        ultimoJugado = c.decodeTolerante(Date.self, forKey: .ultimoJugado)
        fechaAnadido = c.decodeTolerante(Date.self, forKey: .fechaAnadido) ?? Date()
        archivos = c.decodeTolerante([ArchivoJuego].self, forKey: .archivos) ?? []
        versionDetectada = c.decodeTolerante(String.self, forKey: .versionDetectada)
        rutaCaratulaRelativa = c.decodeTolerante(String.self, forKey: .rutaCaratulaRelativa)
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
        pasoActual = min(5, max(1, c.decodeTolerante(Int.self, forKey: .pasoActual) ?? 1))
        accesoConfirmado = c.decodeTolerante(Bool.self, forKey: .accesoConfirmado) ?? false
        bookmarkClaves = c.decodeTolerante(Data.self, forKey: .bookmarkClaves)
        nombreClaves = c.decodeTolerante(String.self, forKey: .nombreClaves)
        bookmarkFirmware = c.decodeTolerante(Data.self, forKey: .bookmarkFirmware)
        nombreFirmware = c.decodeTolerante(String.self, forKey: .nombreFirmware)
        bookmarkCarpetaJuegos = c.decodeTolerante(Data.self, forKey: .bookmarkCarpetaJuegos)
        nombreCarpetaJuegos = c.decodeTolerante(String.self, forKey: .nombreCarpetaJuegos)
        completada = c.decodeTolerante(Bool.self, forKey: .completada) ?? false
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

/// Tiempo jugado acumulado, como el original (`PlayTime` +
/// `PlayLedger`): solo cuenta con el juego en pantalla —la app
/// activa; al resignar se guarda y se para el reloj—, cada
/// paso cuenta como mucho 5 s (un tick tardío tras dormir el
/// teléfono no suma todo el hueco) y se persiste cada 15 s,
/// al parar y al pasar a segundo plano, así un proceso que
/// muere con el juego pierde como mucho 15 s. Cada guardado
/// suma al total del juego, sella cuánto lleva la sesión
/// (`ultimaSesionSegundos`, el Last run) y marca
/// `ultimoJugado` a ahora, y escribe el estado ya.
///
/// Lo arranca PaginaJuego al presentar la ventana del juego y
/// lo para al cerrarla; la vía de la biblioteca (Vistas.swift,
/// otro frente) debe llamar a las mismas dos funciones. La
/// pausa dentro del juego (menú de sesión) aún cuenta: quien
/// la conoce es EnJuego.swift y puede llamar a
/// `pausar()`/`reanudar()`. La preparación de shaders es de
/// la construcción, que no arranca esto: no cuenta, como el
/// original.
@MainActor
final class TiempoJugado {
    static let compartido = TiempoJugado()

    private var juegoID: String?
    private var temporizador: Timer?
    private var observadores: [NSObjectProtocol] = []
    private var ultimoTick: Date?
    private var pendiente: Double = 0
    private var sesion: Double = 0
    private var activo: Bool = true

    /// Segundos de esta sesión, para mostrarlos en el juego.
    var segundosSesion: Int { Int(sesion) }
    var enMarcha: Bool { juegoID != nil }

    private init() {}

    func empezar(juegoID: String) {
        if self.juegoID == juegoID, temporizador != nil {
            // La misma partida presentada otra vez: la sesión
            // sigue, como el sessionId del original.
            return
        }
        if self.juegoID != nil { detener() }
        self.juegoID = juegoID
        sesion = 0
        pendiente = 0
        activo = true
        ultimoTick = Date()
        let temporizador = Timer.scheduledTimer(
            withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Que siga contando con la ventana del juego encima y
        // durante el desplazamiento de menús.
        RunLoop.main.add(temporizador, forMode: .common)
        self.temporizador = temporizador
        let centro = NotificationCenter.default
        observadores = [
            centro.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.pausar() }
            },
            centro.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reanudar() }
            },
        ]
    }

    /// Parada de verdad (salir del juego): guarda lo que quede.
    func detener() {
        guard juegoID != nil else { return }
        guardar()
        temporizador?.invalidate()
        temporizador = nil
        for observador in observadores {
            NotificationCenter.default.removeObserver(observador)
        }
        observadores = []
        juegoID = nil
        ultimoTick = nil
        pendiente = 0
        sesion = 0
    }

    /// La app deja de estar activa (o el juego se pausa):
    /// guarda ya y el tiempo que pase no cuenta.
    func pausar() {
        guard juegoID != nil, activo else { return }
        activo = false
        guardar()
        ultimoTick = nil
    }

    func reanudar() {
        guard juegoID != nil, !activo else { return }
        activo = true
        ultimoTick = Date()
    }

    private func tick() {
        guard activo, juegoID != nil else { return }
        let ahora = Date()
        if let ultimoTick {
            // PlayLedger.step: como mucho un paso de 5 s.
            let paso: Double = min(
                max(ahora.timeIntervalSince(ultimoTick), 0), 5)
            pendiente += paso
            sesion += paso
        }
        ultimoTick = ahora
        if pendiente >= 15 { guardar() }
    }

    /// Suma lo pendiente al total persistido del juego, sella
    /// la sesión y escribe el estado ya (guardarEstadoAhora).
    private func guardar() {
        guard let juegoID, let tienda = Tienda.compartida,
              let i = tienda.biblioteca.firstIndex(
                where: { $0.id == juegoID }) else { return }
        let enteros: Int = Int(pendiente)
        if enteros > 0 {
            tienda.biblioteca[i].tiempoJugadoSegundos += enteros
            pendiente -= Double(enteros)
        }
        if sesion > 0 {
            tienda.biblioteca[i].ultimaSesionSegundos = Int(sesion)
            tienda.biblioteca[i].ultimoJugado = Date()
        }
        tienda.guardarEstadoAhora()
    }

    /// «Menos de un minuto», «42 min», «3 h 5 min», «120 h»
    /// (`PlayLedger.text`, en español).
    static func texto(segundos: Int) -> String {
        let minutos: Int = max(segundos, 0) / 60
        if minutos < 1 { return "Menos de un minuto" }
        if minutos < 60 { return "\(minutos) min" }
        let horas: Int = minutos / 60
        let resto: Int = minutos % 60
        return horas >= 100 || resto == 0
            ? "\(horas) h" : "\(horas) h \(resto) min"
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
