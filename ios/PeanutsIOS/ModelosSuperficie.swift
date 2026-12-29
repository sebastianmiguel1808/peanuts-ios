import Foundation

// MARK: - Mando táctil (touch/* del original)

/// Un botón, stick o cruceta del mando en pantalla. Posición relativa
/// (0…1) sobre la zona de juego, como los layouts del original.
struct ElementoTactil: Codable, Equatable, Identifiable {
    var id: String            // L, ZL, R, ZR, L3, R3, A, B, X, Y, stickL, stickR, cruceta, menos, mas, home, capture
    var etiqueta: String
    var x: Double
    var y: Double
    var escala: Double = 1.0  // 0,5×–4×, como el original
    var visible: Bool = true
    var opacidad: Double = 1.0
    /// Opacidad propia («As the others» = nil, como el
    /// original): sustituye a la global, no multiplica
    /// (r62). Lo guardado antes con opacidad < 1 era la
    /// propia que el editor enseñaba.
    var opacidadPropia: Double? = nil
    var color: String = "Blanco"

    init(id: String, etiqueta: String, x: Double, y: Double,
         escala: Double = 1.0, visible: Bool = true,
         opacidad: Double = 1.0, color: String = "Blanco",
         opacidadPropia: Double? = nil) {
        self.id = id; self.etiqueta = etiqueta; self.x = x; self.y = y
        self.escala = escala; self.visible = visible
        self.opacidad = opacidad; self.color = color
        self.opacidadPropia = opacidadPropia
    }

    // Tolerante: un JSON de una tanda anterior no pierde el elemento
    // por un campo nuevo que aún no traía.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let idDecodificado = c.decodeTolerante(String.self, forKey: .id)
            ?? UUID().uuidString
        id = textoAcotado(idDecodificado, maximo: 128)
        // Id de serie: la etiqueta es la suya; una ajena
        // guardada pintaba «B» y pulsaba A (r75).
        etiqueta = DisposicionTactil.elementosPorDefecto
            .first { $0.id == id }?.etiqueta
            ?? textoAcotado(
                c.decodeTolerante(String.self, forKey: .etiqueta)
                    ?? idDecodificado, maximo: 128)
        // En los rangos del editor: un valor guardado fuera
        // (importado o de otra versión) dejaba el botón
        // fuera de pantalla o con tamaño imposible.
        x = min(0.98, max(0.02,
            c.decodeTolerante(Double.self, forKey: .x) ?? 0.5))
        y = min(0.96, max(0.04,
            c.decodeTolerante(Double.self, forKey: .y) ?? 0.5))
        escala = min(4, max(0.5,
            c.decodeTolerante(Double.self, forKey: .escala) ?? 1.0))
        visible = c.decodeTolerante(Bool.self, forKey: .visible) ?? true
        // Mínimo 0,1 como el editor/importación: el 0,2
        // subía un botón al 10 % a 20 al reabrir (r60).
        opacidad = min(1, max(0.1,
            c.decodeTolerante(Double.self, forKey: .opacidad) ?? 1.0))
        opacidadPropia = c.decodeTolerante(
            Double.self, forKey: .opacidadPropia)
            .map { min(1, max(0.1, $0)) }
            ?? (opacidad < 1 ? opacidad : nil)
        color = opcionValida(
            c.decodeTolerante(String.self, forKey: .color)
                ?? "Blanco",
            en: ["Blanco", "Amarillo", "Verde", "Azul", "Rosa"],
            defecto: "Blanco")
    }
}

/// Sensación al pulsar (PressFeel del original): presets
/// y pasos propios de hasta 4, cada uno tipo, fuerza
/// 1–100 % y espera 0–300 ms antes de él (el primero sin
/// espera). Un paso que no se lee queda fuera, como allí.
enum SensacionVibracion {
    static let presets: [(String, String)] = [
        ("system", "El toque del teléfono (por defecto)"),
        ("tick", "Toque ligero"), ("soft", "Toque suave"),
        ("click", "Clic nítido"), ("heavy", "Golpe fuerte"),
        ("double", "Doble clic"), ("pop", "Pop"),
        ("own", "La tuya"),
    ]
    static let tipos: [(String, String)] = [
        ("tick", "Toque"), ("low_tick", "Toque suave"),
        ("click", "Clic"), ("thud", "Golpe"),
        ("quick_rise", "Subida rápida"),
        ("slow_rise", "Subida lenta"),
        ("quick_fall", "Bajada rápida"), ("spin", "Giro"),
    ]
    private static let pasosPreset: [String: String] = [
        "tick": "tick:100:0", "soft": "low_tick:100:0",
        "click": "click:100:0", "heavy": "thud:100:0",
        "double": "click:100:0,click:80:60",
        "pop": "quick_rise:50:0,click:100:0",
    ]
    struct Paso: Equatable {
        var tipo: String
        var fuerza: Int
        var espera: Int
    }
    static func pasosPropios(_ texto: String) -> [Paso] {
        var salida: [Paso] = []
        for parte in texto.split(separator: ",") {
            if salida.count == 4 { break }
            // PressFeel.parse: trim() de Java (con
            // .whitespaces un NBSP delante sonaba y un
            // U+0001 no), split(":") con vacíos de en
            // medio («:click:100:0» son 4 campos y queda
            // fuera; la cola vacía sí se tira, como
            // Java) y la espera del primer paso ni se
            // lee: «click:100:abc» suena allí y aquí el
            // paso se perdía. parseInt lee dígitos Nd.
            var campos = ModKits.recortarJava(String(parte))
                .split(separator: ":",
                       omittingEmptySubsequences: false)
                .map(String.init)
            while campos.count > 1, campos.last == "" {
                campos.removeLast()
            }
            guard campos.count == 3,
                  tipos.contains(where: { $0.0 == campos[0] }),
                  let fuerza = ModKits.enteroJava(
                      campos[1], bits: 32),
                  let espera = salida.isEmpty
                      ? 0 : ModKits.enteroJava(
                          campos[2], bits: 32)
            else { continue }
            salida.append(Paso(
                tipo: campos[0],
                fuerza: min(100, max(1, Int(fuerza))),
                espera: min(300, max(0, Int(espera)))))
        }
        return salida
    }
    static func escribir(_ pasos: [Paso]) -> String {
        pasos.isEmpty ? "click:100:0" : pasos.map {
            "\($0.tipo):\($0.fuerza):\($0.espera)"
        }.joined(separator: ",")
    }
    /// Pasos que suenan: nil = el toque del teléfono.
    static func pasos(sensacion: String,
                      propia: String) -> [Paso]? {
        if sensacion == "own" {
            let propios = pasosPropios(propia)
            return propios.isEmpty
                ? pasosPropios("click:100:0") : propios
        }
        guard let preset = pasosPreset[sensacion]
        else { return nil }
        return pasosPropios(preset)
    }
    static func describir(_ pasos: [Paso]) -> String {
        pasos.enumerated().map { i, paso in
            var texto = tipos.first { $0.0 == paso.tipo }?.1
                ?? paso.tipo
            if i > 0 { texto = texto.lowercased() }
            if paso.fuerza < 100 {
                texto += " \(paso.fuerza) %"
            }
            if paso.espera > 0 {
                texto += " tras \(paso.espera) ms"
            }
            return texto
        }.joined(separator: ", luego ")
    }
}

/// Disposición completa del mando táctil: global o por juego, con herencia
/// global → juego igual que el original. Se comparte como `.pnc` en el
/// formato propio de esta traducción (JSON); importar el `.pnc` zip v2
/// del original queda pendiente.
struct DisposicionTactil: Codable, Equatable {
    var elementos: [ElementoTactil] = DisposicionTactil.elementosPorDefecto
    /// Opacidad del original (ControllerSettings.OPACITY
    /// 45 %): era 85 % y la de cada juego multiplicaba,
    /// así que el editor enseñaba 85 y el juego 38 (r63).
    var opacidadGlobal: Double = 0.45
    /// Marca de migración r63: sin ella un 85 % guardado
    /// era el defecto inventado y pasa a 45 %; con ella
    /// un 85 % elegido/importado se queda.
    var opacidadGlobalFijada: Bool = true
    var vibracion: Bool = true
    var fuerzaVibracion: Double = 1.0   // PressFeel.STRENGTH_DEFAULT (r60)
    var crucetaSeparada: Bool = false
    var sticksNacenBajoPulgar: Bool = false
    var stickDerechoCamara: Bool = false
    var invertirStickDerecho: Bool = false
    var sensibilidadDeslizar: Double = 1.0
    var ocultarTrasSegundos: Int = 0        // 0 = nunca
    var botonMostrarOcultar: Bool = true
    var rejilla: Bool = true
    var snap: Bool = true
    // «espaciado» guardado es el Tamaño global del
    // original (scale 60–250 %): escalaba el lado, no
    // separaba centros; se conserva tal cual (sin mover
    // disposiciones) y el espaciado de verdad va aparte
    // (spacing ±20 %, r61).
    var espaciado: Double = 1.0
    var espaciadoX: Double = 0
    var espaciadoY: Double = 0
    var desplazamientoX: Double = 0
    var desplazamientoY: Double = 0
    var tamanoRejilla: Int = 16
    var invertirStickDerechoX: Bool = false
    var toqueJuntoBotones: Bool = true
    /// Mostrar (AutoHide.mode): Automático se esconde
    /// con mando físico, Siempre no, Nunca no sale (r62).
    var mostrarMando: String = "Automático"
    /// Ajustar a pantalla (fit del original, defecto sí):
    /// en ventana corta (<340 pt de alto) todo encoge
    /// con ella; antes quedaba fuera al importar (r63).
    var ajustarPantalla: Bool = true
    /// Sensación al pulsar (PressFeel del original):
    /// preset y pasos propios «kind:fuerza:espera»;
    /// antes haptic_feel/own quedaban fuera (r63).
    var sensacionVibracion: String = "system"
    var vibracionPropia: String = "click:100:0"
    /// Spacing/offset verticales (@portrait del
    /// original): se guardan, viajan en el .pnc y mandan
    /// si la ventana va en vertical; antes fuera (r63).
    var espaciadoXVertical: Double = 0
    var espaciadoYVertical: Double = 0
    var desplazamientoXVertical: Double = 0
    var desplazamientoYVertical: Double = 0
    var skin: String = "Plano"              // Plano / Negrita
    var fondoEditor: String = "Oscuro"      // Oscuro / Último juego / Foto propia
    var botonesCombinados: [String] = []    // p. ej. "ZL+ZR"

    static let elementosPorDefecto: [ElementoTactil] = [
        ElementoTactil(id: "ZL", etiqueta: "ZL", x: 0.07, y: 0.10),
        ElementoTactil(id: "L", etiqueta: "L", x: 0.16, y: 0.10),
        ElementoTactil(id: "menos", etiqueta: "−", x: 0.30, y: 0.08),
        ElementoTactil(id: "mas", etiqueta: "+", x: 0.70, y: 0.08),
        ElementoTactil(id: "R", etiqueta: "R", x: 0.84, y: 0.10),
        ElementoTactil(id: "ZR", etiqueta: "ZR", x: 0.93, y: 0.10),
        ElementoTactil(id: "L3", etiqueta: "L3", x: 0.10, y: 0.54),
        ElementoTactil(id: "stickL", etiqueta: "◉", x: 0.10, y: 0.72, escala: 1.4),
        ElementoTactil(id: "cruceta", etiqueta: "✚", x: 0.22, y: 0.88, escala: 1.3),
        ElementoTactil(id: "capture", etiqueta: "▣", x: 0.34, y: 0.92, visible: false),
        ElementoTactil(id: "home", etiqueta: "⌂", x: 0.66, y: 0.92, visible: false),
        ElementoTactil(id: "R3", etiqueta: "R3", x: 0.68, y: 0.72),
        ElementoTactil(id: "stickR", etiqueta: "◉", x: 0.78, y: 0.88, escala: 1.4),
        ElementoTactil(id: "X", etiqueta: "X", x: 0.90, y: 0.58),
        ElementoTactil(id: "Y", etiqueta: "Y", x: 0.84, y: 0.70),
        ElementoTactil(id: "A", etiqueta: "A", x: 0.96, y: 0.70),
        ElementoTactil(id: "B", etiqueta: "B", x: 0.90, y: 0.82),
    ]

    init() {}

    // Tolerante a campos nuevos; los elementos por defecto que falten
    // en un JSON guardado (p. ej. L3/R3) se añaden sin tocar los demás.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Tope de filas: el mando real tiene 17 elementos
        // (24 por pantalla en el .pnc); millones de filas
        // mínimas en una disposición importada congelaban
        // el editor y el mando. 239 + los 17 por defecto.
        // Por elemento, como la biblioteca: una fila que no
        // es un objeto tumbaba la disposición entera a la
        // de por defecto y se perdía la del jugador. Sin
        // filas (ausente o de otro tipo) el bucle de abajo
        // añade los 17 por defecto, como antes.
        // Dedup antes de recortar, como biblioteca/archivos
        // (r32): 239 copias del mismo botón empujaban los
        // elementos extra reales fuera del tope y se
        // perdían al reabrir (r49).
        var elementosDecodificados = Array(sinDuplicados(
            c.decodeListaTolerante(ElementoTactil.self,
                                   forKey: .elementos))
            .prefix(239))
        for defecto in DisposicionTactil.elementosPorDefecto
        where !elementosDecodificados.contains(where: { $0.id == defecto.id }) {
            elementosDecodificados.append(defecto)
        }
        elementos = sinDuplicados(elementosDecodificados)
        opacidadGlobalFijada = c.decodeTolerante(
            Bool.self, forKey: .opacidadGlobalFijada) ?? false
        let opacidadGuardada = min(1, max(0.1,
            c.decodeTolerante(Double.self, forKey: .opacidadGlobal)
                ?? 0.45))
        opacidadGlobal = !opacidadGlobalFijada
            && opacidadGuardada == 0.85 ? 0.45 : opacidadGuardada
        vibracion = c.decodeTolerante(Bool.self, forKey: .vibracion) ?? true
        fuerzaVibracion = min(1, max(0.1,
            c.decodeTolerante(Double.self, forKey: .fuerzaVibracion)
                ?? 1.0))
        crucetaSeparada = c.decodeTolerante(Bool.self, forKey: .crucetaSeparada) ?? false
        sticksNacenBajoPulgar = c.decodeTolerante(Bool.self, forKey: .sticksNacenBajoPulgar) ?? false
        stickDerechoCamara = c.decodeTolerante(Bool.self, forKey: .stickDerechoCamara) ?? false
        invertirStickDerecho = c.decodeTolerante(Bool.self, forKey: .invertirStickDerecho) ?? false
        // Sin clamp, una sensibilidad enorme importada daba
        // un eje NaN en modo cámara y Int32(NaN) crasheaba.
        sensibilidadDeslizar = min(3, max(0.25,
            c.decodeTolerante(Double.self,
                              forKey: .sensibilidadDeslizar) ?? 1.0))
        let ocultarGuardado = c.decodeTolerante(
            Int.self, forKey: .ocultarTrasSegundos) ?? 0
        // AutoHide.AFTER (0, 5, 10, 30); el 3 guardado por
        // la versión anterior se conserva tal cual.
        ocultarTrasSegundos = [0, 3, 5, 10, 30].contains(ocultarGuardado)
            ? ocultarGuardado : 0
        botonMostrarOcultar = c.decodeTolerante(Bool.self, forKey: .botonMostrarOcultar) ?? true
        rejilla = c.decodeTolerante(Bool.self, forKey: .rejilla) ?? true
        snap = c.decodeTolerante(Bool.self, forKey: .snap) ?? true
        espaciado = min(2.5, max(0.6,
            c.decodeTolerante(Double.self, forKey: .espaciado)
                ?? 1.0))
        espaciadoX = min(0.2, max(-0.2,
            c.decodeTolerante(Double.self, forKey: .espaciadoX)
                ?? 0))
        espaciadoY = min(0.2, max(-0.2,
            c.decodeTolerante(Double.self, forKey: .espaciadoY)
                ?? 0))
        // Guardado en unidades de 5 %: el rango nuevo
        // ±4 llega al ±20 % del original sin mover lo
        // ya guardado (±1 era ±5 %).
        desplazamientoX = min(4, max(-4,
            c.decodeTolerante(Double.self, forKey: .desplazamientoX)
                ?? 0))
        desplazamientoY = min(4, max(-4,
            c.decodeTolerante(Double.self, forKey: .desplazamientoY)
                ?? 0))
        let rejillaGuardada = c.decodeTolerante(
            Int.self, forKey: .tamanoRejilla) ?? 16
        tamanoRejilla = [8, 12, 16, 24, 32]
            .contains(rejillaGuardada) ? rejillaGuardada : 16
        invertirStickDerechoX = c.decodeTolerante(
            Bool.self, forKey: .invertirStickDerechoX) ?? false
        toqueJuntoBotones = c.decodeTolerante(
            Bool.self, forKey: .toqueJuntoBotones) ?? true
        mostrarMando = opcionValida(
            c.decodeTolerante(String.self, forKey: .mostrarMando)
                ?? "Automático",
            en: ["Automático", "Siempre", "Nunca"],
            defecto: "Automático")
        ajustarPantalla = c.decodeTolerante(
            Bool.self, forKey: .ajustarPantalla) ?? true
        sensacionVibracion = opcionValida(
            c.decodeTolerante(String.self,
                              forKey: .sensacionVibracion)
                ?? "system",
            en: SensacionVibracion.presets.map(\.0),
            defecto: "system")
        vibracionPropia = SensacionVibracion.escribir(
            SensacionVibracion.pasosPropios(
                c.decodeTolerante(String.self,
                                  forKey: .vibracionPropia)
                    ?? "click:100:0"))
        espaciadoXVertical = min(0.2, max(-0.2,
            c.decodeTolerante(Double.self,
                              forKey: .espaciadoXVertical) ?? 0))
        espaciadoYVertical = min(0.2, max(-0.2,
            c.decodeTolerante(Double.self,
                              forKey: .espaciadoYVertical) ?? 0))
        desplazamientoXVertical = min(4, max(-4,
            c.decodeTolerante(Double.self,
                              forKey: .desplazamientoXVertical)
                ?? 0))
        desplazamientoYVertical = min(4, max(-4,
            c.decodeTolerante(Double.self,
                              forKey: .desplazamientoYVertical)
                ?? 0))
        skin = opcionValida(
            c.decodeTolerante(String.self, forKey: .skin) ?? "Plano",
            en: ["Plano", "Negrita"], defecto: "Plano")
        fondoEditor = opcionValida(
            c.decodeTolerante(String.self, forKey: .fondoEditor)
                ?? "Oscuro",
            en: ["Oscuro", "Último juego", "Foto propia"],
            defecto: "Oscuro")
        // Vacío fuera y dedup antes de recortar (r32/r49):
        // un «» guardado salía como píldora sin texto que
        // robaba toques sin pulsar nada, y 128 repetidos
        // empujaban los combinados reales fuera del tope.
        botonesCombinados = Array(sinDuplicados(
            c.decodeListaTolerante(String.self,
                                   forKey: .botonesCombinados)
                .map { textoAcotado($0, maximo: 64) }
                .filter { !$0.isEmpty })
            .prefix(128))
    }

    /// Nombre visible de un elemento, en español: los id
    /// internos `home`/`capture` no se enseñan tal cual
    /// (Inicio/Captura, como los botones de la consola).
    static func nombreVisible(id: String) -> String {
        switch id {
        case "home": return "Inicio"
        case "capture": return "Captura"
        case "menos": return "−"
        case "mas": return "+"
        case "stickL": return "Stick izquierdo"
        case "stickR": return "Stick derecho"
        case "cruceta": return "Cruceta"
        default: return id
        }
    }

    /// Cuántos botones se muestran de cuántos hay («15 de 17» del original).
    var textoMostrados: String {
        // shownLabel del original: con Inicio y Captura
        // apagados lo dice, no solo el recuento (r65).
        let base = "\(elementos.filter { $0.visible }.count) de \(elementos.count) botones mostrados"
        let inicio = elementos.first { $0.id == "home" }?.visible ?? true
        let captura = elementos.first { $0.id == "capture" }?.visible ?? true
        return !inicio && !captura
            ? base + ". Inicio y Captura están apagados" : base
    }
}

// MARK: - Usuarios y Miis (users/*, mii/*)

struct Usuario: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var nombre: String
    var color: String = "Ámbar"
    var miiID: String? = nil
    var tieneFoto: Bool = false

    init(id: String = UUID().uuidString, nombre: String,
         color: String = "Ámbar", miiID: String? = nil,
         tieneFoto: Bool = false) {
        self.id = id; self.nombre = nombre; self.color = color
        self.miiID = miiID; self.tieneFoto = tieneFoto
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = textoAcotado(
            c.decodeTolerante(String.self, forKey: .id)
                ?? UUID().uuidString, maximo: 128)
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Jugador 1"
        color = Usuario.colorValido(
            c.decodeTolerante(String.self, forKey: .color)
                ?? "Ámbar")
        miiID = textoAcotado(
            c.decodeTolerante(String.self, forKey: .miiID),
            maximo: 128)
        tieneFoto = c.decodeTolerante(Bool.self, forKey: .tieneFoto) ?? false
    }
}

extension Usuario {
    /// Los 8 fondos de foto del original
    /// (`UserPictures.BACKGROUND_NAMES`, en su orden), en
    /// español y con su tono exacto (RGB del original).
    static let colores: [(nombre: String, rojo: Double,
                          verde: Double, azul: Double)] = [
        ("Azul", 0x2E / 255, 0x4A / 255, 0x6B / 255),
        ("Verde", 0x2F / 255, 0x42 / 255, 0x28 / 255),
        ("Rosa", 0x5A / 255, 0x2A / 255, 0x37 / 255),
        ("Ámbar", 0x5A / 255, 0x40 / 255, 0x16 / 255),
        ("Violeta", 0x3B / 255, 0x35 / 255, 0x50 / 255),
        ("Marrón", 0x3A / 255, 0x2D / 255, 0x17 / 255),
        ("Turquesa", 0x1F / 255, 0x4A / 255, 0x4A / 255),
        ("Óxido", 0x4A / 255, 0x2F / 255, 0x20 / 255),
    ]

    /// Nombre de color guardado, ya en la lista de 8: los
    /// nombres de la versión anterior se traducen al fondo
    /// más cercano (Amarillo→Ámbar, Naranja→Óxido).
    static func colorValido(_ guardado: String) -> String {
        if colores.contains(where: { $0.nombre == guardado }) {
            return guardado
        }
        switch guardado {
        case "Amarillo": return "Ámbar"
        case "Naranja": return "Óxido"
        default: return "Ámbar"
        }
    }

    /// Nombre como lo guarda la consola (`Users.clean` del
    /// original): sin saltos ni tabuladores, recortado y de
    /// 32 bytes UTF-8 como mucho, cortado por carácter.
    /// Vacío queda vacío: quien crea o renombra lo rechaza.
    static func nombreLimpio(_ texto: String) -> String {
        // En flujo parando a los 32 bytes: un nombre
        // guardado enorme se transformaba entero y el
        // recorte recalculaba su largo en cada carácter
        // (cuadrático) en cada pantalla que lo enseña.
        var limpio = ""
        var bytes = 0
        var examinados = 0
        // Por escalares, como Users.clean (trim() de
        // Java y corte a 32 bytes soltando el último
        // punto de código): por grafemas un «e» +
        // marca combinante a caballo del tope se
        // perdía entera aquí y allí queda la «e», y
        // .whitespaces recortaba el NBSP que allí se
        // conserva (un nombre solo NBSP vale allí)
        // (r69).
        for escalar in texto.unicodeScalars {
            // Megas de espacios/controles al principio
            // se recorrían enteros en cada pantalla:
            // pasado esto no hay nombre útil.
            examinados += 1
            if examinados > 8192 { break }
            // Invisibles/bidi también, como el nombre de
            // Mii: un nombre solo BOM/ZWJ pasaba el
            // «no vacío» y se pintaba vacío en «¿Quién
            // juega?» y en la sala, y un U+202E disfrazaba
            // el nombre de otro jugador.
            let trozo = CharacterSet.controlCharacters
                    .contains(escalar)
                    || ModsYTrucosAplicados.esInvisible(escalar)
                ? " " : String(escalar)
            if limpio.isEmpty, trozo == " " { continue }
            if bytes + trozo.utf8.count > 32 { break }
            limpio += trozo
            bytes += trozo.utf8.count
        }
        return ModKits.recortarJava(limpio)
    }

    /// Contador del original (`NameHint`): «5 de 10». Los
    /// juegos enseñan hasta 10 caracteres; un nombre más
    /// largo se guarda igual (hasta 32 bytes) y el juego
    /// puede cortarlo.
    // Puntos de código, no grafemas: un emoji con ZWJ
    // contaba 1 de 10 y el juego lo corta mucho antes
    // (como el apodo amiibo, r59). Y como NameHint:
    // trim() de Java sobre el texto crudo, sin el
    // tope de 32 bytes de clean —un nombre de 40
    // contaba «32 de 10» aquí y «40 de 10» allí, y
    // uno con NBSP en los bordes contaba de menos
    // (r69).
    private static func caracteresNombre(
        _ texto: String) -> Int {
        ModKits.recortarJava(texto).unicodeScalars.count
    }

    static func contadorNombre(_ texto: String) -> String {
        "\(caracteresNombre(texto)) de 10"
    }

    static func nombreLargoParaJuegos(_ texto: String) -> Bool {
        caracteresNombre(texto) > 10
    }
}

/// Mii editable. El dibujo desde el firmware propio y el render exacto de
/// consola llegan con esa pieza; aquí van las opciones del editor y una
/// vista previa dibujada por la app, sin fingir el render del firmware.
struct Mii: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var nombre: String
    var piel: String = "Clara"
    var peloEstilo: String = "Corto"
    var peloColor: String = "Negro"
    var ojos: String = "Normales"
    var cejas: String = "Normales"
    var nariz: String = "Normal"
    var boca: String = "Sonrisa"
    var gafas: String = "Sin gafas"
    var barba: String = "Sin barba"
    var altura: Double = 0.5
    var complexion: Double = 0.5
    var colorFavorito: String = "Verde"
    var origen: String = "Creado aquí"   // Creado aquí / Importado
    /// CharInfo real (MiiStore del original): ID de creación en hex y los
    /// campos por clave; vacío = aún solo las opciones de la vista previa.
    var createID: String = ""
    var campos: [String: Int] = [:]

    init(id: String = UUID().uuidString, nombre: String,
         piel: String = "Clara", peloEstilo: String = "Corto",
         peloColor: String = "Negro", ojos: String = "Normales",
         cejas: String = "Normales", nariz: String = "Normal",
         boca: String = "Sonrisa", gafas: String = "Sin gafas",
         barba: String = "Sin barba", altura: Double = 0.5,
         complexion: Double = 0.5, colorFavorito: String = "Verde",
         origen: String = "Creado aquí") {
        self.id = id; self.nombre = nombre; self.piel = piel
        self.peloEstilo = peloEstilo; self.peloColor = peloColor
        self.ojos = ojos; self.cejas = cejas; self.nariz = nariz
        self.boca = boca; self.gafas = gafas; self.barba = barba
        self.altura = altura; self.complexion = complexion
        self.colorFavorito = colorFavorito; self.origen = origen
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = textoAcotado(
            c.decodeTolerante(String.self, forKey: .id)
                ?? UUID().uuidString, maximo: 128)
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Mii"
        // Campos de la vista previa ya en sus opciones,
        // como colorFavorito abajo: un valor guardado fuera
        // de la lista dejaba su selector en blanco (r49).
        piel = opcionValida(
            c.decodeTolerante(String.self, forKey: .piel)
                ?? "Clara",
            en: ["Muy clara", "Clara", "Media", "Morena", "Oscura"], defecto: "Clara")
        peloEstilo = opcionValida(
            c.decodeTolerante(String.self, forKey: .peloEstilo)
                ?? "Corto",
            en: ["Corto", "Largo", "Rizado", "Cresta", "Calvo", "Coleta"], defecto: "Corto")
        peloColor = opcionValida(
            c.decodeTolerante(String.self, forKey: .peloColor)
                ?? "Negro",
            en: ["Negro", "Castaño", "Rubio", "Rojo", "Gris", "Azul", "Rosa"], defecto: "Negro")
        ojos = opcionValida(
            c.decodeTolerante(String.self, forKey: .ojos)
                ?? "Normales",
            en: ["Normales", "Grandes", "Pequeños", "Cerrados", "Guiño"], defecto: "Normales")
        cejas = opcionValida(
            c.decodeTolerante(String.self, forKey: .cejas)
                ?? "Normales",
            en: ["Normales", "Gruesas", "Finas", "Arqueadas"], defecto: "Normales")
        nariz = opcionValida(
            c.decodeTolerante(String.self, forKey: .nariz)
                ?? "Normal",
            en: ["Normal", "Pequeña", "Grande", "Redonda"], defecto: "Normal")
        boca = opcionValida(
            c.decodeTolerante(String.self, forKey: .boca)
                ?? "Sonrisa",
            en: ["Sonrisa", "Abierta", "Seria", "Pequeña"], defecto: "Sonrisa")
        gafas = opcionValida(
            c.decodeTolerante(String.self, forKey: .gafas)
                ?? "Sin gafas",
            en: ["Sin gafas", "Redondas", "Cuadradas", "De sol"], defecto: "Sin gafas")
        barba = opcionValida(
            c.decodeTolerante(String.self, forKey: .barba)
                ?? "Sin barba",
            en: ["Sin barba", "Bigote", "Barba corta", "Barba larga"], defecto: "Sin barba")
        altura = min(1, max(0,
            c.decodeTolerante(Double.self, forKey: .altura) ?? 0.5))
        complexion = min(1, max(0,
            c.decodeTolerante(Double.self, forKey: .complexion)
                ?? 0.5))
        // Los 12 del CharInfo; los nombres viejos eran los
        // 8 fondos de avatar y se traducen al favorito
        // cercano (sin esto, «Rojo» guardado volvía «Ámbar»
        // al reabrir y el selector quedaba en blanco).
        let favoritoGuardado = c.decodeTolerante(
            String.self, forKey: .colorFavorito) ?? "Verde"
        colorFavorito = MiiCharInfo.coloresFavoritos
            .contains(favoritoGuardado) ? favoritoGuardado
            : ["Ámbar": "Naranja", "Violeta": "Morado",
               "Turquesa": "Azul claro",
               "Óxido": "Rojo"][favoritoGuardado] ?? "Verde"
        origen = c.decodeTolerante(String.self, forKey: .origen) ?? "Creado aquí"
        createID = textoAcotado(
            c.decodeTolerante(String.self, forKey: .createID)
                ?? "", maximo: 64)
        // Por valor: un campo de otro tipo vaciaba todos
        // los campos CharInfo del Mii, no solo esa clave.
        campos = [:]
        for (clave, valor) in c.decodeTolerante(
            [String: ValorTolerante<Int>].self,
            forKey: .campos) ?? [:] {
            if let valor = valor.valor { campos[clave] = valor }
        }
    }
}

// MARK: - amiibo virtual (amiibo/*)

/// amiibo virtual por software, sin NFC fingido: importado del jugador o
/// añadido por nombre. El área de aplicación la lee el juego con el motor.
struct AmiiboVirtual: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var nombre: String
    var serie: String = ""
    var origen: String = "Por nombre"    // Por nombre / Importado
    var nombreArchivo: String? = nil
    var bookmark: Data? = nil
    var tieneFoto: Bool = false
    /// ID de amiibo (16 hex, AmiiboDb) y UID de la etiqueta (14 hex):
    /// de la lista offline o de un .bin importado (AmiiboBin).
    var amiiboID: String? = nil
    var uid: String? = nil
    /// Área de aplicación que traía un volcado descifrado (access ID
    /// de 8 hex y sus 0xD8 bytes en hex); nil si no traía.
    var areaAccess: String? = nil
    var areaHex: String? = nil

    init(id: String = UUID().uuidString, nombre: String,
         serie: String = "", origen: String = "Por nombre",
         nombreArchivo: String? = nil, bookmark: Data? = nil,
         tieneFoto: Bool = false) {
        self.id = id; self.nombre = nombre; self.serie = serie
        self.origen = origen; self.nombreArchivo = nombreArchivo
        self.bookmark = bookmark; self.tieneFoto = tieneFoto
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = textoAcotado(
            c.decodeTolerante(String.self, forKey: .id)
                ?? UUID().uuidString, maximo: 128)
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "amiibo"
        serie = c.decodeTolerante(String.self, forKey: .serie) ?? ""
        origen = c.decodeTolerante(String.self, forKey: .origen) ?? "Por nombre"
        nombreArchivo = c.decodeTolerante(String.self, forKey: .nombreArchivo)
        bookmark = c.decodeTolerante(Data.self, forKey: .bookmark)
        tieneFoto = c.decodeTolerante(Bool.self, forKey: .tieneFoto) ?? false
        amiiboID = c.decodeTolerante(String.self, forKey: .amiiboID)
        uid = c.decodeTolerante(String.self, forKey: .uid)
        areaAccess = c.decodeTolerante(String.self, forKey: .areaAccess)
        areaHex = c.decodeTolerante(String.self, forKey: .areaHex)
    }
}

// MARK: - Partidas, mods y trucos (app/Save*, mods/*)

/// Copia de partida registrada con fecha, por juego y por usuario.
/// El archivo es del jugador (selector + bookmark); restaurarla sobre la
/// partida viva lo hace el motor, y la pantalla lo declara.
struct CopiaPartida: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var juegoID: String
    var usuarioID: String
    var fecha: Date = Date()
    var nombre: String
    var origen: String = "Importada"     // Importada / Copia manual / Copiada de otro usuario
    var nombreArchivo: String? = nil
    var bookmark: Data? = nil
    var tamanoBytes: Int? = nil
    var restauradaEl: Date? = nil

    init(id: String = UUID().uuidString, juegoID: String,
         usuarioID: String, fecha: Date = Date(), nombre: String,
         origen: String = "Importada", nombreArchivo: String? = nil,
         bookmark: Data? = nil, tamanoBytes: Int? = nil,
         restauradaEl: Date? = nil) {
        self.id = id; self.juegoID = juegoID; self.usuarioID = usuarioID
        self.fecha = fecha; self.nombre = nombre; self.origen = origen
        self.nombreArchivo = nombreArchivo; self.bookmark = bookmark
        self.tamanoBytes = tamanoBytes; self.restauradaEl = restauradaEl
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = textoAcotado(
            c.decodeTolerante(String.self, forKey: .id)
                ?? UUID().uuidString, maximo: 128)
        juegoID = textoAcotado(
            c.decodeTolerante(String.self, forKey: .juegoID) ?? "",
            maximo: 128)
        usuarioID = textoAcotado(
            c.decodeTolerante(String.self, forKey: .usuarioID)
                ?? "", maximo: 128)
        // Sin fecha es la más vieja, no la de hoy: una
        // copia sin fecha se ordenaba como la más
        // reciente y era la candidata a restaurar (r71,
        // gemelo de fechaAnadido).
        // Futura tampoco: ganaba siempre como la más
        // reciente a restaurar (r74).
        fecha = fechaAcotada(c.decodeTolerante(
            Date.self, forKey: .fecha)) ?? .distantPast
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Copia"
        origen = c.decodeTolerante(String.self, forKey: .origen) ?? "Importada"
        nombreArchivo = c.decodeTolerante(String.self, forKey: .nombreArchivo)
        bookmark = c.decodeTolerante(Data.self, forKey: .bookmark)
        tamanoBytes = c.decodeTolerante(Int.self, forKey: .tamanoBytes)
            .map { max(0, $0) }
        restauradaEl = fechaAcotada(
            c.decodeTolerante(Date.self, forKey: .restauradaEl))
    }
}

struct ModJuego: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var juegoID: String
    var nombre: String
    var tipo: String                     // romfs / exefs / .pchtxt / IPS / Trucos / .mncf / zip / Carpeta
    var activado: Bool = true
    var nombreArchivo: String? = nil
    var bookmark: Data? = nil
    /// Disposición detectada al añadirlo (ModImporter del original):
    /// Atmosphère / Yuzu-Eden / Ryujinx / carpeta propia / SD / DLC.
    var disposicion: String? = nil
    /// Mod kit que lo convierte (ModKits) y su versión, si lo hay.
    var kitPort: String? = nil
    var kitVersion: String? = nil
    /// Entrada del catálogo «Get mods» del que vino, si vino de ahí.
    var catalogoID: String? = nil
    /// Un mod que toca código tiene su propia construcción en el original.
    var tocaCodigo: Bool { tipo == "exefs" || tipo == "IPS" || tipo == ".mncf" }

    init(id: String = UUID().uuidString, juegoID: String,
         nombre: String, tipo: String, activado: Bool = true,
         nombreArchivo: String? = nil, bookmark: Data? = nil) {
        self.id = id; self.juegoID = juegoID; self.nombre = nombre
        self.tipo = tipo; self.activado = activado
        self.nombreArchivo = nombreArchivo; self.bookmark = bookmark
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = textoAcotado(
            c.decodeTolerante(String.self, forKey: .id)
                ?? UUID().uuidString, maximo: 128)
        juegoID = textoAcotado(
            c.decodeTolerante(String.self, forKey: .juegoID) ?? "",
            maximo: 128)
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Mod"
        tipo = c.decodeTolerante(String.self, forKey: .tipo) ?? "Carpeta"
        activado = c.decodeTolerante(Bool.self, forKey: .activado) ?? true
        nombreArchivo = c.decodeTolerante(String.self, forKey: .nombreArchivo)
        bookmark = c.decodeTolerante(Data.self, forKey: .bookmark)
        disposicion = c.decodeTolerante(String.self, forKey: .disposicion)
        kitPort = c.decodeTolerante(String.self, forKey: .kitPort)
        kitVersion = c.decodeTolerante(String.self, forKey: .kitVersion)
        catalogoID = c.decodeTolerante(String.self, forKey: .catalogoID)
    }
}

struct TrucoJuego: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var juegoID: String
    var nombre: String
    var activado: Bool = false
    var valorNumerico: String = ""
    var nombreArchivo: String? = nil
    var codigo: String? = nil   // líneas bajo [Nombre], para exportar igual

    init(id: String = UUID().uuidString, juegoID: String,
         nombre: String, activado: Bool = false,
         valorNumerico: String = "", nombreArchivo: String? = nil,
         codigo: String? = nil) {
        self.id = id; self.juegoID = juegoID; self.nombre = nombre
        self.activado = activado; self.valorNumerico = valorNumerico
        self.nombreArchivo = nombreArchivo; self.codigo = codigo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = textoAcotado(
            c.decodeTolerante(String.self, forKey: .id)
                ?? UUID().uuidString, maximo: 128)
        juegoID = textoAcotado(
            c.decodeTolerante(String.self, forKey: .juegoID) ?? "",
            maximo: 128)
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Truco"
        activado = c.decodeTolerante(Bool.self, forKey: .activado) ?? false
        valorNumerico = c.decodeTolerante(String.self, forKey: .valorNumerico) ?? ""
        nombreArchivo = c.decodeTolerante(String.self, forKey: .nombreArchivo)
        codigo = c.decodeTolerante(String.self, forKey: .codigo)
    }
}

// MARK: - Peanuts Local (local/*)

/// Superficie de Peanuts Local: sala en la misma Wi-Fi. La red real
/// (Bonjour/UDP y protocolo compatible con Android) espera al motor;
/// preparar una sala aquí no finge estar conectado.
struct AjustesLocal: Codable, Equatable {
    var nombreSala: String = "Sala de Peanuts"
    var idJugador: String = ""
    var maxJugadores: Int = 8
    var relojDelAnfitrion: Bool = true
    var paquetesGrandesPorSala: Bool = true
    /// Solo de esta sesión: no se guarda (fuera de CodingKeys) y al
    /// decodificar siempre vuelve a false, aunque un JSON viejo la trajera.
    var salaPreparada: Bool = false
    var codigoUnion: String = ""
    /// Arranque armado: "anfitrion" o "unirse" (LocalStart del
    /// original); el endpoint elegido al unirse, "a.b.c.d:puerto".
    var rol: String = "anfitrion"
    var endpointUnion: String = ""

    private enum CodingKeys: String, CodingKey {
        case nombreSala, idJugador, maxJugadores, relojDelAnfitrion
        case paquetesGrandesPorSala, codigoUnion, rol, endpointUnion
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nombreSala = c.decodeTolerante(String.self, forKey: .nombreSala) ?? "Sala de Peanuts"
        idJugador = c.decodeTolerante(String.self, forKey: .idJugador) ?? ""
        maxJugadores = min(8, max(1,
            c.decodeTolerante(Int.self, forKey: .maxJugadores) ?? 8))
        relojDelAnfitrion = c.decodeTolerante(Bool.self, forKey: .relojDelAnfitrion) ?? true
        paquetesGrandesPorSala = c.decodeTolerante(Bool.self, forKey: .paquetesGrandesPorSala) ?? true
        salaPreparada = false
        codigoUnion = c.decodeTolerante(String.self, forKey: .codigoUnion) ?? ""
        rol = c.decodeTolerante(String.self, forKey: .rol) ?? "anfitrion"
        endpointUnion = c.decodeTolerante(String.self, forKey: .endpointUnion) ?? ""
    }
}

// MARK: - Estado de superficie completo

/// Todo lo de esta tanda, persistido en el JSON propio de la app.
struct EstadoSuperficie: Codable, Equatable {
    var disposicionGlobal = DisposicionTactil()
    var disposicionesPorJuego: [String: DisposicionTactil] = [:]
    var usuarios: [Usuario] = [Usuario(nombre: "Jugador 1")]
    var usuarioActivoID: String? = nil
    var usuarioPorJuego: [String: String] = [:]
    var preguntarQuienJuega: Bool = false
    var miis: [Mii] = []
    var amiibos: [AmiiboVirtual] = []
    var amiiboPorJuego: [String: String] = [:]
    /// Cuando un juego busca un amiibo (`amiibo_when` del
    /// original): 0 sugerir uno mío, 1 solo encender la
    /// pestaña, 2 colocar el último al momento.
    var amiiboCuando: Int = 0
    var copiasPartida: [CopiaPartida] = []
    var mods: [ModJuego] = []
    var trucos: [TrucoJuego] = []
    var local = AjustesLocal()

    init() {}

    /// Diccionario por juego acotado a 10k claves en orden
    /// determinista (una biblioteca real no llega).
    private static func acotado<V>(_ dict: [String: V])
        -> [String: V] {
        guard dict.count > 10_000 else { return dict }
        return Dictionary(uniqueKeysWithValues:
            dict.keys.sorted(by: antesUTF16).prefix(10_000).map {
                ($0, dict[$0]!)
            })
    }

    /// Diccionario id→id con claves y valores acotados:
    /// una clave de MiB se comparaba en cada búsqueda.
    /// La clave larga se descarta, no se recorta:
    /// recortarla la convertía en otra clave —dos claves
    /// que solo difieren tras el byte 128 colisionaban y
    /// ganaba la que el orden del diccionario pusiera
    /// última, y una clave «<title ID>» seguida de un
    /// grafema enorme de marcas combinadas recortaba
    /// justo al title ID real y le asignaba el usuario/
    /// amiibo de otra fila—, como ya hacía
    /// diccionarioAcotado con los interruptores (r53).
    private static func acotadoIDs(
        _ dict: [String: String]) -> [String: String] {
        var salida: [String: String] = [:]
        // Tope de clave 1024, el del id de juego al
        // decodificar (un SINID-<nombre largo> pasa de
        // 128 y su fila se perdía al recargar); el valor
        // largo también fuera sin recortar: «<UUID>» más
        // un grafema enorme recortaba justo al UUID real.
        for clave in acotado(dict).keys.sorted(by: antesUTF16)
        where !clave.isEmpty && clave.utf8.count <= 1024 {
            let valor = dict[clave] ?? ""
            if valor.utf8.count <= 128 {
                salida[clave] = valor
            }
        }
        return salida
    }

    // Tolerante a campos nuevos, como el resto del estado guardado.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        disposicionGlobal = c.decodeTolerante(DisposicionTactil.self, forKey: .disposicionGlobal) ?? DisposicionTactil()
        // Por valor: una disposición rota de un juego
        // vaciaba las disposiciones de todos los juegos.
        disposicionesPorJuego = [:]
        for (clave, disposicion) in Self.acotado(
            c.decodeTolerante(
                [String: ValorTolerante<DisposicionTactil>].self,
                forKey: .disposicionesPorJuego) ?? [:]) {
            // Clave larga fuera, no recortada a otra
            // clave (ver acotadoIDs, r53).
            if let disposicion = disposicion.valor,
               !clave.isEmpty, clave.utf8.count <= 1024 {
                disposicionesPorJuego[clave] = disposicion
            }
        }
        // Máximo 8 y nunca cero: sin primer usuario no hay
        // partida ni «¿Quién juega?» que valga.
        // Por fila en todas las listas de superficie, como
        // la biblioteca (r29) y los diccionarios (r38):
        // una fila que no es un objeto tumbaba la lista
        // entera (todos los usuarios/Miis/amiibos/copias/
        // mods/trucos) en vez de solo esa fila. Ausente o
        // de otro tipo sigue dando la lista vacía y, en
        // usuarios, el «Jugador 1» de abajo.
        let usuariosGuardados = sinDuplicados(
            c.decodeListaTolerante(Usuario.self,
                                   forKey: .usuarios))
        usuarios = usuariosGuardados.isEmpty
            ? [Usuario(nombre: "Jugador 1")]
            : Array(usuariosGuardados.prefix(8))
        usuarioActivoID = textoAcotado(
            c.decodeTolerante(String.self, forKey: .usuarioActivoID),
            maximo: 128)
        usuarioPorJuego = Self.acotadoIDs(
            c.decodeDiccionarioTolerante(
                forKey: .usuarioPorJuego))
        preguntarQuienJuega = c.decodeTolerante(Bool.self, forKey: .preguntarQuienJuega) ?? false
        miis = Array(sinDuplicados(
            c.decodeListaTolerante(Mii.self, forKey: .miis))
            .prefix(100))
        amiibos = Array(sinDuplicados(
            c.decodeListaTolerante(AmiiboVirtual.self,
                                   forKey: .amiibos))
            .prefix(10_000))
        amiiboPorJuego = Self.acotadoIDs(
            c.decodeDiccionarioTolerante(
                forKey: .amiiboPorJuego))
        amiiboCuando = min(2, max(0,
            c.decodeTolerante(Int.self, forKey: .amiiboCuando) ?? 0))
        // Topes de filas como en la biblioteca: cientos de
        // miles de filas mínimas en 64 MiB congelaban cada
        // lista y cada guardado.
        copiasPartida = Array(sinDuplicados(
            c.decodeListaTolerante(CopiaPartida.self,
                                   forKey: .copiasPartida))
            .prefix(10_000))
        mods = Array(sinDuplicados(
            c.decodeListaTolerante(ModJuego.self, forKey: .mods))
            .prefix(10_000))
        trucos = Array(sinDuplicados(
            c.decodeListaTolerante(TrucoJuego.self,
                                   forKey: .trucos))
            .prefix(10_000))
        local = c.decodeTolerante(AjustesLocal.self, forKey: .local) ?? AjustesLocal()
        // Saneado de datos viejos que sinDuplicados no cubre:
        // nombres con controles, referencias a usuarios o
        // amiibo que ya no están, create ID de Mii repetido
        // (la base del motor lo listaba dos veces) y hex de
        // amiibo en mayúsculas (su carpeta propia es la
        // misma y la colección lo duplicaba al reimportar).
        var uidsVistos: Set<String> = []
        var nombresVistos: Set<String> = []
        for i in usuarios.indices {
            let limpio = Usuario.nombreLimpio(usuarios[i].nombre)
            var nombre = limpio.isEmpty
                ? "Jugador \(i + 1)" : limpio
            // Duplicado tras limpiar (caja, recorte a
            // 32 bytes o el «Jugador N» de un vacío):
            // crear/renombrar lo prohíbe porque no se
            // distinguen en «¿Quién juega?», pero el
            // estado guardado los dejaba tal cual y
            // renombrar a cualquiera de los dos
            // chocaba con el otro (r73).
            if nombresVistos.contains(nombre.lowercased()) {
                var n = 2
                while true {
                    let sufijo = " \(n)"
                    let candidato = Usuario.nombreLimpio(
                        textoAcotado(nombre, maximo:
                            32 - sufijo.utf8.count) + sufijo)
                    if !nombresVistos.contains(
                        candidato.lowercased()) {
                        nombre = candidato
                        break
                    }
                    n += 1
                }
            }
            nombresVistos.insert(nombre.lowercased())
            usuarios[i].nombre = nombre
            usuarios[i].color = Usuario.colorValido(usuarios[i].color)
            // Un ID que no es UUID ni 32 hex no tiene carpeta
            // propia: RutasJuego lo mandaba a la partida base
            // compartida y DM_USERS lo saltaba (el motor
            // jugaba como el primer usuario). Gana uno nuevo
            // y sus referencias se remapean, no se pierden.
            // Tampoco vale repetir el UID de otro con otra
            // forma (mayúsculas o sin guiones: sinDuplicados
            // mira el texto tal cual y los dos compartían
            // carpeta de partida y el motor dejaba fuera al
            // segundo), ni el UID a cero, ni el fijo del
            // primer usuario en otro que no sea el primero
            // (su partida es la base, la del primero).
            let id = usuarios[i].id
            let hex32 = id.replacingOccurrences(of: "-", with: "")
                .lowercased()
            let canonicoValido = hex32.count == 32
                && hex32.allSatisfy({ $0.isASCII && $0.isHexDigit })
                && hex32 != String(repeating: "0", count: 32)
                && (i == 0
                    || hex32 != "78626c000000000153574e4154495645")
                && uidsVistos.insert(hex32).inserted
            if !canonicoValido {
                let nuevo = UUID().uuidString
                usuarios[i].id = nuevo
                if usuarioActivoID == id { usuarioActivoID = nuevo }
                for clave in usuarioPorJuego.keys
                where usuarioPorJuego[clave] == id {
                    usuarioPorJuego[clave] = nuevo
                }
                for j in copiasPartida.indices
                where copiasPartida[j].usuarioID == id {
                    copiasPartida[j].usuarioID = nuevo
                }
                uidsVistos.insert(nuevo.replacingOccurrences(
                    of: "-", with: "").lowercased())
            }
        }
        let idsUsuarios = Set(usuarios.map(\.id))
        usuarioPorJuego = usuarioPorJuego.filter {
            idsUsuarios.contains($0.value)
        }
        var createIDs: Set<String> = []
        for i in miis.indices {
            // Nombre como lo lee el CharInfo: uno guardado
            // con controles o larguísimo se enseñaba tal
            // cual y la base llevaba otro distinto.
            miis[i].nombre = MiiCharInfo.nombreLimpio(miis[i].nombre)
            // Solo campos CharInfo conocidos y en rango: un
            // diccionario guardado enorme viajaba entero en
            // el estado y al compartir el Mii.
            miis[i].campos = Dictionary(
                uniqueKeysWithValues: MiiCharInfo.campos
                    .compactMap { campo in
                        miis[i].campos[campo.clave].map {
                            (campo.clave,
                             max(campo.minimo,
                                 min(campo.maximo, $0)))
                        }
                    })
            // Create ID válido y único, asignado una vez al
            // decodificar: sin él, guardarBase inventaba uno
            // nuevo en cada escritura y el motor veía otro
            // Mii cada vez; duplicado, el segundo se borraba
            // de la lista en vez de ganar ID propio.
            let create = miis[i].createID.lowercased()
            if create.count == 32,
               create.allSatisfy({ $0.isASCII && $0.isHexDigit }),
               createIDs.insert(create).inserted {
                miis[i].createID = create
            } else {
                var nuevo = MiiCharInfo.createIDNuevo()
                while !createIDs.insert(nuevo).inserted {
                    nuevo = MiiCharInfo.createIDNuevo()
                }
                miis[i].createID = nuevo
            }
            miis[i].altura = min(1, max(0,
                miis[i].altura.isFinite ? miis[i].altura : 0.5))
            miis[i].complexion = min(1, max(0,
                miis[i].complexion.isFinite ? miis[i].complexion : 0.5))
        }
        for i in amiibos.indices {
            // Hex con su largo exacto o nada: un ID/UID
            // tocado hacía que colocar fallara sin motivo
            // visible y un areaHex enorme viajaba entero
            // en el estado aunque la descripción lo rechace.
            func hexValido(_ texto: String?, _ largo: Int)
                -> String? {
                guard let texto, texto.count == largo,
                      texto.allSatisfy({ $0.isASCII && $0.isHexDigit })
                else { return nil }
                return texto.lowercased()
            }
            // El ID como AmiiboDb.id del original:
            // trim() de Java, minúsculas y «0x» fuera.
            // Un estado restaurado/editado con
            // « 0x0101… » perdía aquí su amiiboID (sin
            // foto ni colocar) y allí se normaliza y
            // la figura sigue siendo la suya (r69).
            var idCrudo = amiibos[i].amiiboID.map {
                ModKits.recortarJava($0).lowercased()
            }
            if idCrudo?.hasPrefix("0x") == true {
                idCrudo = String(idCrudo!.dropFirst(2))
            }
            amiibos[i].amiiboID = hexValido(idCrudo, 16)
            amiibos[i].uid = hexValido(amiibos[i].uid, 14)
            amiibos[i].areaAccess = hexValido(
                amiibos[i].areaAccess, 8)
            amiibos[i].areaHex = hexValido(
                amiibos[i].areaHex, 0xD8 * 2)
            if amiibos[i].areaAccess == nil {
                amiibos[i].areaHex = nil
            }
        }
        // Textos y marcadores con su largo de verdad: las
        // filas tenían tope, pero un nombre/código/marcador
        // de megas en una fila viajaba entero en cada
        // guardado y cada lista que lo enseña, y el estado
        // pasaba del tope de carga (al reabrir mandaba el
        // .bak viejo y se perdía lo nuevo).
        func corto(_ texto: String, _ maximo: Int) -> String {
            // Por bytes, no por grafemas: prefix(n)
            // conserva entero un grafema de megas de
            // marcas combinadas (1 Character) y el
            // nombre viajaba entero en cada guardado
            // hasta pasar el tope de carga (r54).
            textoAcotado(texto, maximo: maximo)
        }
        func cortoOpcional(_ texto: String?,
                           _ maximo: Int) -> String? {
            texto.map { corto($0, maximo) }
        }
        // Nombre solo visible: bidi/invisibles fuera
        // (r74); ids, nombreArchivo y claves máquina
        // siguen con corto a secas.
        func cortoSeguro(_ texto: String,
                         _ maximo: Int) -> String {
            textoSeguroAcotado(texto, maximo: maximo)
        }
        func cortoSeguroOpcional(_ texto: String?,
                                 _ maximo: Int) -> String? {
            texto.map { cortoSeguro($0, maximo) }
        }
        func marcadorValido(_ datos: Data?) -> Data? {
            guard let datos, datos.count <= 64 * 1024
            else { return nil }
            return datos
        }
        for i in miis.indices {
            miis[i].piel = corto(miis[i].piel, 32)
            miis[i].peloEstilo = corto(miis[i].peloEstilo, 32)
            miis[i].peloColor = corto(miis[i].peloColor, 32)
            miis[i].ojos = corto(miis[i].ojos, 32)
            miis[i].cejas = corto(miis[i].cejas, 32)
            miis[i].nariz = corto(miis[i].nariz, 32)
            miis[i].boca = corto(miis[i].boca, 32)
            miis[i].gafas = corto(miis[i].gafas, 32)
            miis[i].barba = corto(miis[i].barba, 32)
            miis[i].origen = cortoSeguro(miis[i].origen, 32)
        }
        for i in amiibos.indices {
            amiibos[i].nombre = cortoSeguro(amiibos[i].nombre, 64)
            amiibos[i].serie = cortoSeguro(amiibos[i].serie, 64)
            amiibos[i].origen = cortoSeguro(amiibos[i].origen, 64)
            amiibos[i].nombreArchivo = cortoOpcional(
                amiibos[i].nombreArchivo, 256)
            amiibos[i].bookmark = marcadorValido(
                amiibos[i].bookmark)
        }
        for i in copiasPartida.indices {
            copiasPartida[i].nombre = cortoSeguro(
                copiasPartida[i].nombre, 128)
            copiasPartida[i].origen = cortoSeguro(
                copiasPartida[i].origen, 64)
            copiasPartida[i].nombreArchivo = cortoOpcional(
                copiasPartida[i].nombreArchivo, 256)
            copiasPartida[i].bookmark = marcadorValido(
                copiasPartida[i].bookmark)
        }
        for i in mods.indices {
            mods[i].nombre = cortoSeguro(mods[i].nombre, 128)
            mods[i].tipo = corto(mods[i].tipo, 32)
            mods[i].nombreArchivo = cortoOpcional(
                mods[i].nombreArchivo, 256)
            mods[i].bookmark = marcadorValido(mods[i].bookmark)
            mods[i].disposicion = cortoSeguroOpcional(
                mods[i].disposicion, 128)
            mods[i].kitPort = cortoOpcional(mods[i].kitPort, 32)
            mods[i].kitVersion = cortoSeguroOpcional(
                mods[i].kitVersion, 32)
            mods[i].catalogoID = cortoOpcional(
                mods[i].catalogoID, 64)
        }
        for i in trucos.indices {
            trucos[i].nombre = cortoSeguro(trucos[i].nombre, 128)
            trucos[i].valorNumerico = corto(
                trucos[i].valorNumerico, 128)
            trucos[i].nombreArchivo = cortoOpcional(
                trucos[i].nombreArchivo, 256)
            if (trucos[i].codigo?.utf8.count ?? 0) > 256 * 1024 {
                trucos[i].codigo = nil
            }
        }
        local.nombreSala = cortoSeguro(local.nombreSala, 64)
        local.idJugador = corto(local.idJugador, 64)
        local.codigoUnion = corto(local.codigoUnion, 64)
        local.endpointUnion = corto(local.endpointUnion, 64)
        if local.rol != "unirse" { local.rol = "anfitrion" }
        // Un miiID a un Mii que ya no está: la foto del
        // usuario caía a la de por defecto sin decirlo y
        // el selector enseñaba «sin Mii» con un ID guardado.
        let idsMiis = Set(miis.map(\.id))
        for i in usuarios.indices
        where usuarios[i].miiID != nil
            && !idsMiis.contains(usuarios[i].miiID ?? "") {
            usuarios[i].miiID = nil
        }
        let idsAmiibos = Set(amiibos.map(\.id))
        amiiboPorJuego = amiiboPorJuego.filter {
            idsAmiibos.contains($0.value)
        }
    }

    func usuarioActivo(paraJuego juegoID: String? = nil) -> Usuario? {
        if let juegoID, let id = usuarioPorJuego[juegoID],
           let u = usuarios.first(where: { $0.id == id }) { return u }
        if let id = usuarioActivoID,
           let u = usuarios.first(where: { $0.id == id }) { return u }
        return usuarios.first
    }

    /// ¿Otro usuario ya se llama así? (sin distinguir
    /// mayúsculas ni espacios de los extremos). Dos usuarios
    /// con el mismo nombre no se distinguen en «¿Quién
    /// juega?» ni en las partidas por usuario.
    func nombreUsuarioEnUso(_ nombre: String,
                            excepto id: String? = nil) -> Bool {
        let buscado = Usuario.nombreLimpio(nombre).lowercased()
        guard !buscado.isEmpty else { return false }
        return usuarios.contains {
            $0.id != id
                && Usuario.nombreLimpio($0.nombre).lowercased() == buscado
        }
    }

    func disposicion(paraJuego juegoID: String?) -> DisposicionTactil {
        if let juegoID, let propia = disposicionesPorJuego[juegoID] { return propia }
        return disposicionGlobal
    }
}

// MARK: - Overlay, imagen y panel (valores canónicos)

/// Presets del overlay del original (`HudSettings.LEVELS`):
/// Apagado conserva el preset; Personalizado son las líneas
/// propias del jugador. La píldora de cada preset lleva las
/// líneas de `PILL_*` del original, ni una más: el frametime
/// va en la tabla, no en la píldora, y el consumo no tiene
/// fuente en iOS y no se finge.
enum OverlaySuperficie {
    static let presets = ["Apagado", "Mínimo", "Normal",
                          "Completo", "Personalizado"]

    /// Líneas de la píldora por preset, en español.
    static func lineasPildora(_ preset: String) -> [String] {
        switch preset {
        case "Mínimo": return ["fps"]
        case "Normal": return ["fps", "temperatura"]
        case "Completo", "Personalizado":
            return ["fps", "gráfico", "1 % bajo", "temperatura",
                    "batería", "RAM"]
        default: return []
        }
    }
}

/// Tamaño de la imagen del original (`PictureFit`): del
/// 50 % al 100 % en pasos del 5 %, por juego en Android y
/// global aquí. La forma Rellenar solo existe en los juegos
/// con plan de aspecto en su perfil (`canFill`); sin ese
/// plan el original solo ofrece Ajustar y Estirar.
enum TamanoImagen {
    static let minimo = 0.5
    static let maximo = 1.0
    static let paso = 0.05

    /// Un tamaño guardado, ya en un paso del original.
    static func normalizado(_ valor: Double) -> Double {
        // PictureFit.size: 0 o más de 100 es 100 (sin
        // fijar); un 0 guardado salía al 50 % y un NaN
        // llegaba a Int(...) en la etiqueta (r61).
        guard valor.isFinite, valor > 0, valor <= maximo
        else { return maximo }
        let pasos = ((valor - minimo) / paso).rounded()
        return min(maximo, max(minimo, minimo + pasos * paso))
    }
}

/// Panel companion sobre el juego: fracción de alto que
/// ocupa (0,25–0,7; 0,38 por defecto). La aplican la vista
/// previa y el panel sobre el juego real.
enum PanelCompanionSuperficie {
    static func fraccionValida(_ valor: Double) -> Double {
        min(0.7, max(0.25, valor))
    }
}
