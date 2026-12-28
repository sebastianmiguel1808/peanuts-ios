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
    var color: String = "Blanco"

    init(id: String, etiqueta: String, x: Double, y: Double,
         escala: Double = 1.0, visible: Bool = true,
         opacidad: Double = 1.0, color: String = "Blanco") {
        self.id = id; self.etiqueta = etiqueta; self.x = x; self.y = y
        self.escala = escala; self.visible = visible
        self.opacidad = opacidad; self.color = color
    }

    // Tolerante: un JSON de una tanda anterior no pierde el elemento
    // por un campo nuevo que aún no traía.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let idDecodificado = c.decodeTolerante(String.self, forKey: .id)
            ?? UUID().uuidString
        id = idDecodificado
        etiqueta = c.decodeTolerante(String.self, forKey: .etiqueta)
            ?? idDecodificado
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
        opacidad = min(1, max(0.2,
            c.decodeTolerante(Double.self, forKey: .opacidad) ?? 1.0))
        color = opcionValida(
            c.decodeTolerante(String.self, forKey: .color)
                ?? "Blanco",
            en: ["Blanco", "Amarillo", "Verde", "Azul", "Rosa"],
            defecto: "Blanco")
    }
}

/// Disposición completa del mando táctil: global o por juego, con herencia
/// global → juego igual que el original. Se comparte como `.pnc` en el
/// formato propio de esta traducción (JSON); importar el `.pnc` zip v2
/// del original queda pendiente.
struct DisposicionTactil: Codable, Equatable {
    var elementos: [ElementoTactil] = DisposicionTactil.elementosPorDefecto
    var opacidadGlobal: Double = 0.85
    var vibracion: Bool = true
    var fuerzaVibracion: Double = 0.6
    var crucetaSeparada: Bool = false
    var sticksNacenBajoPulgar: Bool = false
    var stickDerechoCamara: Bool = false
    var invertirStickDerecho: Bool = false
    var sensibilidadDeslizar: Double = 1.0
    var ocultarTrasSegundos: Int = 0        // 0 = nunca
    var botonMostrarOcultar: Bool = true
    var rejilla: Bool = true
    var snap: Bool = true
    var espaciado: Double = 1.0
    var desplazamientoX: Double = 0
    var desplazamientoY: Double = 0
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
        var elementosDecodificados =
            c.decodeTolerante([ElementoTactil].self, forKey: .elementos)
            ?? DisposicionTactil.elementosPorDefecto
        for defecto in DisposicionTactil.elementosPorDefecto
        where !elementosDecodificados.contains(where: { $0.id == defecto.id }) {
            elementosDecodificados.append(defecto)
        }
        elementos = sinDuplicados(elementosDecodificados)
        opacidadGlobal = min(1, max(0.2,
            c.decodeTolerante(Double.self, forKey: .opacidadGlobal)
                ?? 0.85))
        vibracion = c.decodeTolerante(Bool.self, forKey: .vibracion) ?? true
        fuerzaVibracion = min(1, max(0,
            c.decodeTolerante(Double.self, forKey: .fuerzaVibracion)
                ?? 0.6))
        crucetaSeparada = c.decodeTolerante(Bool.self, forKey: .crucetaSeparada) ?? false
        sticksNacenBajoPulgar = c.decodeTolerante(Bool.self, forKey: .sticksNacenBajoPulgar) ?? false
        stickDerechoCamara = c.decodeTolerante(Bool.self, forKey: .stickDerechoCamara) ?? false
        invertirStickDerecho = c.decodeTolerante(Bool.self, forKey: .invertirStickDerecho) ?? false
        // Sin clamp, una sensibilidad enorme importada daba
        // un eje NaN en modo cámara y Int32(NaN) crasheaba.
        sensibilidadDeslizar = min(2, max(0.25,
            c.decodeTolerante(Double.self,
                              forKey: .sensibilidadDeslizar) ?? 1.0))
        let ocultarGuardado = c.decodeTolerante(
            Int.self, forKey: .ocultarTrasSegundos) ?? 0
        ocultarTrasSegundos = [0, 3, 5, 10].contains(ocultarGuardado)
            ? ocultarGuardado : 0
        botonMostrarOcultar = c.decodeTolerante(Bool.self, forKey: .botonMostrarOcultar) ?? true
        rejilla = c.decodeTolerante(Bool.self, forKey: .rejilla) ?? true
        snap = c.decodeTolerante(Bool.self, forKey: .snap) ?? true
        espaciado = min(1.4, max(0.7,
            c.decodeTolerante(Double.self, forKey: .espaciado)
                ?? 1.0))
        desplazamientoX = min(1, max(-1,
            c.decodeTolerante(Double.self, forKey: .desplazamientoX)
                ?? 0))
        desplazamientoY = min(1, max(-1,
            c.decodeTolerante(Double.self, forKey: .desplazamientoY)
                ?? 0))
        skin = opcionValida(
            c.decodeTolerante(String.self, forKey: .skin) ?? "Plano",
            en: ["Plano", "Negrita"], defecto: "Plano")
        fondoEditor = opcionValida(
            c.decodeTolerante(String.self, forKey: .fondoEditor)
                ?? "Oscuro",
            en: ["Oscuro", "Último juego", "Foto propia"],
            defecto: "Oscuro")
        botonesCombinados = sinDuplicados(
            c.decodeTolerante([String].self,
                              forKey: .botonesCombinados) ?? [])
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
        "\(elementos.filter { $0.visible }.count) de \(elementos.count) botones mostrados"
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
        id = c.decodeTolerante(String.self, forKey: .id) ?? UUID().uuidString
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Jugador 1"
        color = c.decodeTolerante(String.self, forKey: .color) ?? "Ámbar"
        miiID = c.decodeTolerante(String.self, forKey: .miiID)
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
        var limpio = texto.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0)
                ? " " : String($0)
        }.joined().trimmingCharacters(in: .whitespaces)
        while limpio.utf8.count > 32, !limpio.isEmpty {
            limpio.removeLast()
        }
        return limpio.trimmingCharacters(in: .whitespaces)
    }

    /// Contador del original (`NameHint`): «5 de 10». Los
    /// juegos enseñan hasta 10 caracteres; un nombre más
    /// largo se guarda igual (hasta 32 bytes) y el juego
    /// puede cortarlo.
    static func contadorNombre(_ texto: String) -> String {
        "\(nombreLimpio(texto).count) de 10"
    }

    static func nombreLargoParaJuegos(_ texto: String) -> Bool {
        nombreLimpio(texto).count > 10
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
    var colorFavorito: String = "Ámbar"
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
         complexion: Double = 0.5, colorFavorito: String = "Ámbar",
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
        id = c.decodeTolerante(String.self, forKey: .id) ?? UUID().uuidString
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Mii"
        piel = c.decodeTolerante(String.self, forKey: .piel) ?? "Clara"
        peloEstilo = c.decodeTolerante(String.self, forKey: .peloEstilo) ?? "Corto"
        peloColor = c.decodeTolerante(String.self, forKey: .peloColor) ?? "Negro"
        ojos = c.decodeTolerante(String.self, forKey: .ojos) ?? "Normales"
        cejas = c.decodeTolerante(String.self, forKey: .cejas) ?? "Normales"
        nariz = c.decodeTolerante(String.self, forKey: .nariz) ?? "Normal"
        boca = c.decodeTolerante(String.self, forKey: .boca) ?? "Sonrisa"
        gafas = c.decodeTolerante(String.self, forKey: .gafas) ?? "Sin gafas"
        barba = c.decodeTolerante(String.self, forKey: .barba) ?? "Sin barba"
        altura = min(1, max(0,
            c.decodeTolerante(Double.self, forKey: .altura) ?? 0.5))
        complexion = min(1, max(0,
            c.decodeTolerante(Double.self, forKey: .complexion)
                ?? 0.5))
        colorFavorito = Usuario.colorValido(c.decodeTolerante(String.self, forKey: .colorFavorito) ?? "Ámbar")
        origen = c.decodeTolerante(String.self, forKey: .origen) ?? "Creado aquí"
        createID = c.decodeTolerante(String.self, forKey: .createID) ?? ""
        campos = c.decodeTolerante([String: Int].self, forKey: .campos) ?? [:]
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
        id = c.decodeTolerante(String.self, forKey: .id) ?? UUID().uuidString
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
        id = c.decodeTolerante(String.self, forKey: .id) ?? UUID().uuidString
        juegoID = c.decodeTolerante(String.self, forKey: .juegoID) ?? ""
        usuarioID = c.decodeTolerante(String.self, forKey: .usuarioID) ?? ""
        fecha = c.decodeTolerante(Date.self, forKey: .fecha) ?? Date()
        nombre = c.decodeTolerante(String.self, forKey: .nombre) ?? "Copia"
        origen = c.decodeTolerante(String.self, forKey: .origen) ?? "Importada"
        nombreArchivo = c.decodeTolerante(String.self, forKey: .nombreArchivo)
        bookmark = c.decodeTolerante(Data.self, forKey: .bookmark)
        tamanoBytes = c.decodeTolerante(Int.self, forKey: .tamanoBytes)
            .map { max(0, $0) }
        restauradaEl = c.decodeTolerante(Date.self, forKey: .restauradaEl)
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
        id = c.decodeTolerante(String.self, forKey: .id) ?? UUID().uuidString
        juegoID = c.decodeTolerante(String.self, forKey: .juegoID) ?? ""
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
        id = c.decodeTolerante(String.self, forKey: .id) ?? UUID().uuidString
        juegoID = c.decodeTolerante(String.self, forKey: .juegoID) ?? ""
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
        maxJugadores = c.decodeTolerante(Int.self, forKey: .maxJugadores) ?? 8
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

    // Tolerante a campos nuevos, como el resto del estado guardado.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        disposicionGlobal = c.decodeTolerante(DisposicionTactil.self, forKey: .disposicionGlobal) ?? DisposicionTactil()
        disposicionesPorJuego = c.decodeTolerante([String: DisposicionTactil].self, forKey: .disposicionesPorJuego) ?? [:]
        // Máximo 8 y nunca cero: sin primer usuario no hay
        // partida ni «¿Quién juega?» que valga.
        let usuariosGuardados = sinDuplicados(
            c.decodeTolerante([Usuario].self, forKey: .usuarios)
                ?? [Usuario(nombre: "Jugador 1")])
        usuarios = usuariosGuardados.isEmpty
            ? [Usuario(nombre: "Jugador 1")]
            : Array(usuariosGuardados.prefix(8))
        usuarioActivoID = c.decodeTolerante(String.self, forKey: .usuarioActivoID)
        usuarioPorJuego = c.decodeTolerante([String: String].self, forKey: .usuarioPorJuego) ?? [:]
        preguntarQuienJuega = c.decodeTolerante(Bool.self, forKey: .preguntarQuienJuega) ?? false
        miis = Array(sinDuplicados(
            c.decodeTolerante([Mii].self, forKey: .miis) ?? [])
            .prefix(100))
        amiibos = sinDuplicados(
            c.decodeTolerante([AmiiboVirtual].self, forKey: .amiibos) ?? [])
        amiiboPorJuego = c.decodeTolerante([String: String].self, forKey: .amiiboPorJuego) ?? [:]
        amiiboCuando = min(2, max(0,
            c.decodeTolerante(Int.self, forKey: .amiiboCuando) ?? 0))
        copiasPartida = sinDuplicados(
            c.decodeTolerante([CopiaPartida].self, forKey: .copiasPartida) ?? [])
        mods = sinDuplicados(
            c.decodeTolerante([ModJuego].self, forKey: .mods) ?? [])
        trucos = sinDuplicados(
            c.decodeTolerante([TrucoJuego].self, forKey: .trucos) ?? [])
        local = c.decodeTolerante(AjustesLocal.self, forKey: .local) ?? AjustesLocal()
        // Saneado de datos viejos que sinDuplicados no cubre:
        // nombres con controles, referencias a usuarios o
        // amiibo que ya no están, create ID de Mii repetido
        // (la base del motor lo listaba dos veces) y hex de
        // amiibo en mayúsculas (su carpeta propia es la
        // misma y la colección lo duplicaba al reimportar).
        for i in usuarios.indices {
            let limpio = Usuario.nombreLimpio(usuarios[i].nombre)
            usuarios[i].nombre = limpio.isEmpty
                ? "Jugador \(i + 1)" : limpio
            usuarios[i].color = Usuario.colorValido(usuarios[i].color)
        }
        let idsUsuarios = Set(usuarios.map(\.id))
        usuarioPorJuego = usuarioPorJuego.filter {
            idsUsuarios.contains($0.value)
        }
        var createIDs: Set<String> = []
        miis = miis.filter { mii in
            let create = mii.createID.lowercased()
            return create.isEmpty || createIDs.insert(create).inserted
        }
        for i in miis.indices {
            miis[i].altura = min(1, max(0,
                miis[i].altura.isFinite ? miis[i].altura : 0.5))
            miis[i].complexion = min(1, max(0,
                miis[i].complexion.isFinite ? miis[i].complexion : 0.5))
        }
        for i in amiibos.indices {
            amiibos[i].amiiboID = amiibos[i].amiiboID?.lowercased()
            amiibos[i].uid = amiibos[i].uid?.lowercased()
            amiibos[i].areaAccess = amiibos[i].areaAccess?.lowercased()
            amiibos[i].areaHex = amiibos[i].areaHex?.lowercased()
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
            return ["fps", "gráfico", "1% low", "temperatura",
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
