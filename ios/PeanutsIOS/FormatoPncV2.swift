import Foundation

/// Formato `.pnc` del original (Peanuts Native 0.2.3,
/// `app/src/main/java/dev/peanuts/touch/Pnc.java` + `ControlsDoc.java`),
/// portado a Swift sin dependencias: zip v2 de verdad, no el JSON propio
/// que la traducción compartía hasta ahora.
///
/// - Versión 2: un zip con `controls.json`
///   (`{"format":"peanuts-controls","version":2,"revision":4,
///   "layout":…,"settings":{…},"games":{"<titleID>":{…}},
///   "source":{…},"pictures":{…},"designs":[…]}`), las skins en uso bajo
///   `skins/<carpeta>/` y el fondo propio del editor en
///   `editor/backdrop.jpg`. Una versión mayor se rechaza; una revisión
///   mayor se lee y lo que esta versión no conoce se conserva (`keep`,
///   hasta 64 KiB) y vuelve a salir al exportar, nunca se aplica.
/// - Versión 1 (0.2.0): el layout como texto JSON (`ControlsDoc`), con su
///   opacidad y tamaño dentro de `look`. Se sigue leyendo, como el
///   original; al exportar siempre sale v2.
/// - Límites del original: archivo ≤ 64 MiB, desempaquetado ≤ 96 MiB,
///   texto ≤ 4 MiB por entrada (una imagen, el tope de skin), ≤ 1024
///   entradas, ≤ 16 skins. Los nombres de entrada no se usan jamás como
///   ruta en disco aquí: todo vive en memoria hasta que la app decide.
///
/// El zip se escribe con entradas «stored» (sin comprimir): cualquier
/// lector zip —incluido el `ZipInputStream` del original— lo lee igual,
/// y un `.pnc` de controles pesa unos pocos KB. Al leer se acepta
/// también «deflate», que es lo que escribe el original.
enum FormatoPncV2 {
    static let version = 2
    static let revision = 4
    static let entrada = "controls.json"
    static let carpetaSkins = "skins/"
    static let fondoEditor = "editor/backdrop.jpg"
    static let maxSkins = 16
    static let maxEntradas = 1024
    static let maxArchivo = 64 << 20
    static let maxDesempaquetado = 96 << 20
    static let maxTexto = 4 << 20
    /// Tope de una imagen de skin (`SkinZip.MAX_PICTURE` del original).
    static let maxImagen = 8 << 20
    static let maxKeep = 64 << 10

    /// Errores con las palabras para el jugador, en español, como el
    /// original los dice en inglés («This file is not…»).
    enum ErrorPnc: Error, Equatable {
        case noEsDisposicion
        case versionMasNueva
        case danado(String)
        case zipIlegible
        case demasiadosArchivos
        case demasiadoGrande(String)

        var texto: String {
            switch self {
            case .noEsDisposicion:
                return "Este archivo no es una disposición del mando en pantalla."
            case .versionMasNueva:
                return "Esta disposición la hizo una versión más nueva de Peanuts. Actualiza la app para usarla."
            case .danado(let que):
                return "Esta disposición no se puede usar: \(que)."
            case .zipIlegible:
                return "Este zip no se puede leer."
            case .demasiadosArchivos:
                return "Este zip guarda más de \(FormatoPncV2.maxEntradas) archivos: no es de un mando."
            case .demasiadoGrande(let que):
                return que
            }
        }
    }

    /// Todo lo que guarda un `.pnc`, en la forma del `Bundle` original.
    struct Paquete {
        /// Layout para todos los juegos; nil si el archivo no trae.
        var layout: DocumentoControles?
        /// Ajustes del mando para todos los juegos, ya tipados
        /// (solo claves conocidas de `ajustesConocidos`).
        var ajustes: [String: ValorJSON] = [:]
        /// Layout propio de cada juego, por title ID en mayúsculas.
        var juegos: [String: DocumentoControles] = [:]
        /// Ajustes propios de cada juego (claves `porJuego`).
        var ajustesJuego: [String: [String: ValorJSON]] = [:]
        /// Otras disposiciones con nombre de cada juego.
        var preajustes: [String: [DocumentoControles]] = [:]
        /// De dónde se convirtió (`from`/`file`), si lo dice.
        var origen: [String: String] = [:]
        /// Skins por carpeta: nombre de archivo → bytes.
        var skins: [String: [String: Data]] = [:]
        /// Lo que venía y no tiene sitio aquí, nombrado para el jugador.
        var quedaFuera: [String] = []
        /// Un `.pnc` entero v2: los ajustes que no trae vuelven a su
        /// valor por defecto al aplicarlo (lo decide quien aplica).
        var entero: Bool = false
        var revisionArchivo: Int = FormatoPncV2.revision
        /// Lo que el archivo traía y esta versión no conoce, con la
        /// forma del propio archivo; se conserva y se reexporta.
        var keep: [String: ValorJSON] = [:]
        /// Sitio de la foto del juego por forma de pantalla, {x, y} 0…1.
        var fotos: [String: (x: Double, y: Double)] = [:]
        /// Diseños de color guardados, por nombre y en su orden.
        var disenos: [(nombre: String, look: DocumentoControles.Look)] = []
        /// Fondo propio del editor (JPEG/PNG), si venía y es imagen.
        var fondo: Data?
    }

    /// Ajustes del mando que un archivo puede traer, con su tipo
    /// (`Pnc.SETTINGS`): f decimal, i entero, b sí/no, s texto.
    static let ajustesConocidos: [String: Character] = {
        var m: [String: Character] = [
            "mode": "i", "button": "b", "hide_after": "i", "scale": "f",
            "opacity": "f", "fit": "b", "haptics": "b", "haptic_feel": "s",
            "haptic_own": "s", "haptic_strength": "f", "beside": "b",
            "stick_l": "s", "stick_r": "s", "invert_y": "b",
            "invert_x": "b", "swipe": "f", "skin": "s", "grid": "b",
            "grid_size": "i", "backdrop": "s",
        ]
        for base in ["spacing_x", "spacing_y", "offset_x", "offset_y"] {
            m[base + "@landscape"] = "f"
            m[base + "@portrait"] = "f"
        }
        return m
    }()

    /// Los ajustes que un juego puede tener propios
    /// (`ControllerSettings.PER_GAME`).
    static let ajustesPorJuego: [String] = [
        "mode", "button", "hide_after", "scale", "opacity", "fit",
        "haptics", "haptic_feel", "haptic_own", "haptic_strength", "beside",
        "stick_l", "stick_r", "invert_y", "invert_x", "swipe", "skin",
    ]

    private static let camposRaiz: Set<String> = [
        "format", "version", "revision", "layout", "settings", "games",
        "source", "pictures", "designs",
    ]
    private static let camposJuego: Set<String> = ["layout", "settings", "presets"]

    // MARK: - Leer

    /// Un archivo elegido por el jugador: zip v2 o texto v1.
    /// RetroArch/ARMSX2 los convierte ImportarMandos antes de aquí;
    /// un zip sin `controls.json` se rechaza con las palabras del
    /// original para «no es una disposición», sin fingir que se leyó.
    static func leer(_ datos: Data) throws -> Paquete {
        guard datos.count <= maxArchivo else {
            throw ErrorPnc.demasiadoGrande(
                "Este archivo pasa de \(maxArchivo >> 20) MB: no es de un mando.")
        }
        if esZip(datos) {
            let entradas = try entradasZip(datos)
            guard let controles = entradas[entrada] else {
                throw ErrorPnc.noEsDisposicion
            }
            return try version2(controles: controles, entradas: entradas)
        }
        var texto = String(decoding: datos, as: UTF8.self)
        if texto.hasPrefix("\u{FEFF}") { texto.removeFirst() }
        var paquete = Paquete()
        paquete.layout = try DocumentoControles.leer(texto: texto)
        return paquete
    }

    static func esZip(_ datos: Data) -> Bool {
        datos.count >= 4 && datos[0] == 0x50 && datos[1] == 0x4B
            && datos[2] == 0x03 && datos[3] == 0x04
    }

    private static func version2(controles: Data,
                                 entradas: [String: Data]) throws -> Paquete {
        guard let raiz = try? ValorJSON.decodificar(controles),
              case .objeto(let m) = raiz,
              m["format"]?.texto == DocumentoControles.formato
        else { throw ErrorPnc.noEsDisposicion }
        guard let v = m["version"]?.entero, v >= 2 else {
            throw ErrorPnc.danado("su versión no es una")
        }
        guard v <= version else { throw ErrorPnc.versionMasNueva }

        var paquete = Paquete()
        paquete.entero = true
        paquete.revisionArchivo = m["revision"]?.entero ?? 2
        for (clave, valor) in m where !camposRaiz.contains(clave) {
            paquete.keep[clave] = valor
        }
        if case .objeto(let layout)? = m["layout"] {
            paquete.layout = try DocumentoControles.leer(objeto: layout)
        }
        if case .objeto(let ajustes)? = m["settings"] {
            paquete.ajustes = tipados(ajustes, claves: Set(ajustesConocidos.keys))
            let otros = desconocidos(ajustes, claves: Set(ajustesConocidos.keys))
            if !otros.isEmpty { paquete.keep["settings"] = .objeto(otros) }
        }
        if case .objeto(let juegos)? = m["games"] {
            for (clave, valor) in juegos {
                let tid = clave.uppercased()
                guard esTitleID(tid), case .objeto(let juego) = valor else { continue }
                var keepJuego: [String: ValorJSON] = [:]
                for (campo, dato) in juego where !camposJuego.contains(campo) {
                    keepJuego[campo] = dato
                }
                if case .objeto(let ajustes)? = juego["settings"] {
                    let otros = desconocidos(ajustes, claves: Set(ajustesPorJuego))
                    if !otros.isEmpty { keepJuego["settings"] = .objeto(otros) }
                    paquete.ajustesJuego[tid] = tipados(ajustes, claves: Set(ajustesPorJuego))
                }
                if !keepJuego.isEmpty {
                    var keepJuegos: [String: ValorJSON] = [:]
                    if case .objeto(let previos)? = paquete.keep["games"] {
                        keepJuegos = previos
                    }
                    keepJuegos[tid] = .objeto(keepJuego)
                    paquete.keep["games"] = .objeto(keepJuegos)
                }
                if let preajustes = juego["presets"] {
                    guard case .lista(let lista) = preajustes else {
                        throw ErrorPnc.danado("las disposiciones de un juego no son una lista")
                    }
                    var docs: [DocumentoControles] = []
                    for elemento in lista {
                        guard case .objeto(let doc) = elemento else {
                            throw ErrorPnc.danado("una disposición con nombre de un juego no es una disposición")
                        }
                        docs.append(try DocumentoControles.leer(objeto: doc))
                    }
                    if docs.count > 32 {
                        paquete.quedaFuera.append(
                            "\(docs.count - 32) disposiciones con nombre más de un juego (se guardan 32)")
                        docs = Array(docs.prefix(32))
                    }
                    if !docs.isEmpty { paquete.preajustes[tid] = docs }
                }
                if case .objeto(let layout)? = juego["layout"] {
                    let doc = try DocumentoControles.leer(objeto: layout)
                    if !doc.pantallas.isEmpty { paquete.juegos[tid] = doc }
                }
            }
        }
        if case .objeto(let origen)? = m["source"] {
            for (clave, valor) in origen where paquete.origen.count < 8 {
                if let texto = valor.texto { paquete.origen[clave] = texto }
            }
        }
        if let fotos = m["pictures"] {
            guard case .objeto(let mapa) = fotos else {
                throw ErrorPnc.danado("los sitios de su foto no son una lista de pantallas")
            }
            for (forma, valor) in mapa {
                guard DocumentoControles.esForma(forma),
                      case .objeto(let xy) = valor,
                      let x = xy["x"]?.numero, let y = xy["y"]?.numero
                else {
                    throw ErrorPnc.danado("el sitio de la foto en la pantalla \(forma) no es uno")
                }
                guard (0...1).contains(x), (0...1).contains(y) else {
                    throw ErrorPnc.danado("el sitio de la foto en la pantalla \(forma) está fuera de la pantalla")
                }
                paquete.fotos[forma] = (x, y)
            }
        }
        if let disenos = m["designs"] {
            guard case .lista(let lista) = disenos else {
                throw ErrorPnc.danado("sus diseños guardados no son una lista")
            }
            for elemento in lista {
                guard case .objeto(let diseno) = elemento,
                      let nombre = diseno["name"]?.texto?
                        .trimmingCharacters(in: .whitespaces),
                      !nombre.isEmpty, nombre.count <= 64,
                      case .objeto(let look)? = diseno["look"]
                else {
                    throw ErrorPnc.danado("un diseño guardado no tiene nombre o no tiene colores")
                }
                paquete.disenos.append((nombre, try DocumentoControles.leerLook(look)))
            }
        }
        if let fondo = entradas[fondoEditor] {
            let esImagen = fondo.count >= 4
                && ((fondo[0] == 0xFF && fondo[1] == 0xD8)
                    || (fondo[0] == 0x89 && fondo[1] == 0x50
                        && fondo[2] == 0x4E && fondo[3] == 0x47))
            if esImagen && fondo.count <= maxImagen {
                paquete.fondo = fondo
            } else {
                paquete.quedaFuera.append(
                    "su foto de fondo del editor (no es una imagen que esta versión lea)")
            }
        }
        if !paquete.keep.isEmpty,
           (try? ValorJSON.codificar(.objeto(paquete.keep)))?.count ?? 0 > maxKeep {
            paquete.keep = [:]
            paquete.quedaFuera.append(
                "lo que esta versión no conoce del archivo (demasiado grande para guardarlo)")
        }
        for (nombre, bytes) in entradas where nombre.hasPrefix(carpetaSkins) {
            let partes = nombre.dropFirst(carpetaSkins.count)
                .split(separator: "/", omittingEmptySubsequences: false)
            guard partes.count == 2,
                  esNombreLlano(String(partes[0])),
                  esNombreLlano(String(partes[1])) else { continue }
            let carpeta = String(partes[0])
            if paquete.skins[carpeta] == nil && paquete.skins.count >= maxSkins {
                throw ErrorPnc.demasiadoGrande(
                    "Este archivo guarda más de \(maxSkins) skins.")
            }
            paquete.skins[carpeta, default: [:]][String(partes[1])] = bytes
        }
        let bytesSkins = paquete.skins.values
            .flatMap { $0.values }.reduce(0) { $0 + $1.count }
        guard bytesSkins <= maxDesempaquetado else {
            throw ErrorPnc.demasiadoGrande(
                "Sus skins pasan de \(maxDesempaquetado >> 20) MB juntas: no son de un mando.")
        }
        if paquete.layout == nil && paquete.skins.isEmpty
            && paquete.ajustes.isEmpty && paquete.juegos.isEmpty {
            throw ErrorPnc.noEsDisposicion
        }
        return paquete
    }

    /// Un valor con el tipo de su ajuste, o nil si no lo es
    /// (`Pnc.typed`): f decimal finito, i entero, b sí/no, s texto ≤ 256.
    static func tipado(_ clave: String, _ valor: ValorJSON) -> ValorJSON? {
        guard let tipo = ajustesConocidos[clave] else { return nil }
        switch tipo {
        case "f":
            guard let n = valor.numero, n.isFinite else { return nil }
            return .numero(n)
        case "i":
            guard let n = valor.numero, n == n.rounded(), abs(n) < 1e9
            else { return nil }
            return .numero(n)
        case "b":
            guard case .booleano = valor else { return nil }
            return valor
        default:
            guard let texto = valor.texto, texto.count <= 256 else { return nil }
            return valor
        }
    }

    private static func tipados(_ mapa: [String: ValorJSON],
                                claves: Set<String>) -> [String: ValorJSON] {
        var salida: [String: ValorJSON] = [:]
        for (clave, valor) in mapa where claves.contains(clave) {
            if let tipado = tipado(clave, valor) { salida[clave] = tipado }
        }
        return salida
    }

    private static func desconocidos(_ mapa: [String: ValorJSON],
                                     claves: Set<String>) -> [String: ValorJSON] {
        mapa.filter { !claves.contains($0.key) }
    }

    static func esTitleID(_ texto: String) -> Bool {
        texto.count == 16 && texto.allSatisfy { $0.isHexDigit }
    }

    /// Nombre llano de skin/archivo (`SkinZip.plain`): sin rutas, sin
    /// puntos de carpeta, sin caracteres de control.
    static func esNombreLlano(_ nombre: String) -> Bool {
        !nombre.isEmpty && !nombre.hasPrefix(".")
            && !nombre.contains("/") && !nombre.contains("\\")
            && !nombre.contains(":") && !nombre.contains("..")
    }

    // MARK: - Escribir

    /// El paquete como archivo v2: `controls.json` primero, luego las
    /// skins y el fondo, como `Pnc.write`. Lo desconocido (`keep`)
    /// vuelve a su sitio sin pisar nada de esta versión.
    static func escribir(_ paquete: Paquete) throws -> Data {
        var raiz: [String: ValorJSON] = [
            "format": .texto(DocumentoControles.formato),
            "version": .numero(Double(version)),
            "revision": .numero(Double(revision)),
        ]
        if let layout = paquete.layout {
            raiz["layout"] = .objeto(layout.objetoJSON())
        }
        if !paquete.ajustes.isEmpty {
            raiz["settings"] = .objeto(paquete.ajustes)
        }
        var ids = Set(paquete.juegos.keys)
        ids.formUnion(paquete.ajustesJuego.keys)
        ids.formUnion(paquete.preajustes.keys)
        if !ids.isEmpty {
            var juegos: [String: ValorJSON] = [:]
            for id in ids.sorted() {
                var juego: [String: ValorJSON] = [:]
                if let layout = paquete.juegos[id] {
                    juego["layout"] = .objeto(layout.objetoJSON())
                }
                if let preajustes = paquete.preajustes[id] {
                    juego["presets"] = .lista(preajustes.map { .objeto($0.objetoJSON()) })
                }
                if let ajustes = paquete.ajustesJuego[id], !ajustes.isEmpty {
                    juego["settings"] = .objeto(ajustes)
                }
                juegos[id] = .objeto(juego)
            }
            raiz["games"] = .objeto(juegos)
        }
        if !paquete.origen.isEmpty {
            raiz["source"] = .objeto(paquete.origen.mapValues { .texto($0) })
        }
        if !paquete.fotos.isEmpty {
            raiz["pictures"] = .objeto(paquete.fotos.mapValues {
                .objeto(["x": .numero($0.x), "y": .numero($0.y)])
            })
        }
        if !paquete.disenos.isEmpty {
            raiz["designs"] = .lista(paquete.disenos.map {
                .objeto(["name": .texto($0.nombre),
                         "look": .objeto(DocumentoControles.objetoLook($0.look))])
            })
        }
        fusionar(keep: paquete.keep, en: &raiz)

        var entradas: [(nombre: String, datos: Data)] = [
            (entrada, try ValorJSON.codificar(.objeto(raiz))),
        ]
        for carpeta in paquete.skins.keys.sorted() {
            guard let archivos = paquete.skins[carpeta] else { continue }
            for archivo in archivos.keys.sorted() {
                guard let datos = archivos[archivo] else { continue }
                entradas.append((carpetaSkins + carpeta + "/" + archivo, datos))
            }
        }
        if let fondo = paquete.fondo {
            entradas.append((fondoEditor, fondo))
        }
        return ZipPnc.escribir(entradas)
    }

    /// `keep` dentro del archivo que se escribe: lo que falta se añade,
    /// un objeto en ambos se fusiona igual; nada propio se pisa.
    private static func fusionar(keep: [String: ValorJSON],
                                 en destino: inout [String: ValorJSON]) {
        for (clave, valor) in keep {
            if destino[clave] == nil {
                destino[clave] = valor
            } else if case .objeto(var actual)? = destino[clave],
                      case .objeto(let guardado) = valor {
                fusionar(keep: guardado, en: &actual)
                destino[clave] = .objeto(actual)
            }
        }
    }

    // MARK: - Zip (leer, con los límites del original)

    /// Las entradas de un zip por su ruta, con los límites de
    /// `Pnc.entries`: ≤ 1024, imagen ≤ 8 MiB, resto ≤ 4 MiB,
    /// desempaquetado ≤ 96 MiB. La primera entrada con un nombre gana.
    private static func entradasZip(_ datos: Data) throws -> [String: Data] {
        let crudas = try ZipPnc.leer(datos)
        var salida: [String: Data] = [:]
        var total = 0
        for (nombreCrudo, bytes) in crudas {
            var nombre = nombreCrudo.replacingOccurrences(of: "\\", with: "/")
            while nombre.hasPrefix("/") { nombre.removeFirst() }
            if nombre.hasSuffix("/") { continue }        // carpeta
            if salida[nombre] != nil { continue }
            guard salida.count < maxEntradas else {
                throw ErrorPnc.demasiadosArchivos
            }
            let esImagen = ["png", "webp", "jpg", "jpeg"].contains {
                nombre.lowercased().hasSuffix("." + $0)
            }
            let tope = esImagen ? maxImagen : maxTexto
            guard bytes.count <= tope else {
                throw ErrorPnc.demasiadoGrande(
                    "\(nombre) pasa de \(tope >> 20) MB: no es de un mando.")
            }
            total += bytes.count
            guard total <= maxDesempaquetado else {
                throw ErrorPnc.demasiadoGrande(
                    "Este zip desempaqueta a más de \(maxDesempaquetado >> 20) MB: no es de un mando.")
            }
            salida[nombre] = bytes
        }
        return salida
    }
}

/// Un valor JSON cualquiera, para conservar lo que esta versión no
/// conoce sin perder su forma. Los números viajan como `Double`; un
/// entero se escribe sin decimales, como el `Json` del original.
enum ValorJSON: Equatable {
    case nulo
    case booleano(Bool)
    case numero(Double)
    case texto(String)
    case lista([ValorJSON])
    case objeto([String: ValorJSON])

    var texto: String? {
        if case .texto(let valor) = self { return valor }
        return nil
    }
    var numero: Double? {
        if case .numero(let valor) = self { return valor }
        return nil
    }
    var entero: Int? {
        guard let valor = numero, valor == valor.rounded(),
              abs(valor) < 9e15 else { return nil }
        return Int(valor)
    }
    var booleano: Bool? {
        if case .booleano(let valor) = self { return valor }
        return nil
    }

    static func decodificar(_ datos: Data) throws -> ValorJSON {
        try JSONDecoder().decode(ValorJSON.self, from: datos)
    }

    static func codificar(_ valor: ValorJSON) throws -> Data {
        let codificador = JSONEncoder()
        codificador.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try codificador.encode(valor)
    }
}

extension ValorJSON: Codable {
    init(from decoder: Decoder) throws {
        let contenedor = try decoder.singleValueContainer()
        if contenedor.decodeNil() {
            self = .nulo
        } else if let valor = try? contenedor.decode(Bool.self) {
            self = .booleano(valor)
        } else if let valor = try? contenedor.decode(Double.self) {
            self = .numero(valor)
        } else if let valor = try? contenedor.decode(String.self) {
            self = .texto(valor)
        } else if let valor = try? contenedor.decode([ValorJSON].self) {
            self = .lista(valor)
        } else {
            self = .objeto(try contenedor.decode([String: ValorJSON].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var contenedor = encoder.singleValueContainer()
        switch self {
        case .nulo: try contenedor.encodeNil()
        case .booleano(let valor): try contenedor.encode(valor)
        case .numero(let valor):
            if valor == valor.rounded(), abs(valor) < 9e15 {
                try contenedor.encode(Int64(valor))
            } else {
                try contenedor.encode(valor)
            }
        case .texto(let valor): try contenedor.encode(valor)
        case .lista(let valor): try contenedor.encode(valor)
        case .objeto(let valor): try contenedor.encode(valor)
        }
    }
}

/// El documento de controles del original (`ControlsDoc`, versión 1):
/// un look y una lista de controles por forma de pantalla («20x9»).
/// Los campos que esta versión no conoce se conservan donde estaban
/// (`extra`) y vuelven a salir al escribir, como en el original.
struct DocumentoControles: Equatable {
    static let formato = "peanuts-controls"
    static let version = 1
    static let maxAnfitrion = 24
    /// Cada control de una disposición, en el orden del original.
    static let ids = ["zl", "l", "zr", "r", "minus", "plus", "stick_l",
                      "dpad", "l3", "a", "b", "x", "y", "stick_r", "r3",
                      "home", "capture"]
    /// Los botones de Switch que un control puede pulsar.
    static let pulsaciones = ["a", "b", "x", "y", "l3", "r3", "l", "r",
                              "zl", "zr", "plus", "minus", "left", "up",
                              "right", "down"]

    struct Look: Equatable {
        var preset: String = "default"
        var base: String?
        var colores: [String: String] = [:]
        /// Opacidad y tamaño generales; nil = no vienen (en v2 van en
        /// los ajustes, en un archivo v1 vienen aquí).
        var opacidad: Double?
        var tamano: Double?
        var extra: [String: ValorJSON] = [:]
    }

    struct Control: Equatable {
        var id: String
        var tipo: String            // button / dpad / stick / home / capture
        var pulsa: [String]?        // solo botones
        var stick: String?          // left / right
        var modo: String?           // fixed / floating / hidden / swipe
        var estilo: String?         // cruceta: round / cross
        var brazo: Double = 1
        var ancho: Double = 1
        var alto: Double = 1
        var centro: Bool = false
        var color: String?
        var opacidad: Double?
        var turbo: Int = 0
        var turboSegundos: Int = 1
        var interruptor: Bool = false
        var macro: [PasoMacro]?
        var x: Double
        var y: Double
        var tamano: Double = 1
        var mostrado: Bool = true
        var extra: [String: ValorJSON] = [:]
    }

    struct PasoMacro: Equatable {
        var pulsa: [String]
        var mantiene: Int = 80
        var pausa: Int = 50
        var extra: [String: ValorJSON] = [:]
    }

    var nombre: String = "Mi disposición"
    var look = Look()
    var pantallas: [String: [Control]] = [:]
    var extra: [String: ValorJSON] = [:]
    var extraPantalla: [String: [String: ValorJSON]] = [:]

    static func tipoDe(_ id: String) -> String? {
        switch id {
        case "dpad": return "dpad"
        case "stick_l", "stick_r": return "stick"
        case "home": return "home"
        case "capture": return "capture"
        default:
            if ids.contains(id) { return "button" }
            // extra1…extra99: un botón añadido que pulsa varios.
            if id.hasPrefix("extra") {
                let resto = id.dropFirst(5)
                if (1...2).contains(resto.count),
                   resto.allSatisfy({ $0.isNumber }),
                   resto.first != "0" { return "button" }
            }
            return nil
        }
    }

    static func esForma(_ texto: String) -> Bool {
        let partes = texto.split(separator: "x", omittingEmptySubsequences: false)
        guard partes.count == 2,
              (1...4).contains(partes[0].count),
              (1...4).contains(partes[1].count),
              let ancho = Int(partes[0]), let alto = Int(partes[1])
        else { return false }
        return ancho > 0 && alto > 0
    }

    static func esColor(_ texto: String) -> Bool {
        guard texto.hasPrefix("#") else { return false }
        let hex = texto.dropFirst()
        return (hex.count == 6 || hex.count == 8)
            && hex.allSatisfy { $0.isHexDigit }
    }

    private static let camposDoc: Set<String> = ["format", "version", "name", "look", "screens"]
    private static let camposLook: Set<String> = ["preset", "base", "colors", "opacity", "size"]
    private static let camposControl: Set<String> = [
        "id", "kind", "presses", "stick", "mode", "x", "y", "size",
        "shown", "style", "arm", "wide", "tall", "centre", "color",
        "opacity", "turbo", "turboSeconds", "toggle", "macro",
    ]
    private static let camposPaso: Set<String> = ["presses", "hold", "pause"]

    typealias ErrorPnc = FormatoPncV2.ErrorPnc

    static func leer(texto: String) throws -> DocumentoControles {
        guard let datos = texto.data(using: .utf8),
              let raiz = try? ValorJSON.decodificar(datos),
              case .objeto(let objeto) = raiz
        else { throw ErrorPnc.noEsDisposicion }
        return try leer(objeto: objeto)
    }

    static func leer(objeto m: [String: ValorJSON]) throws -> DocumentoControles {
        guard m["format"]?.texto == formato else {
            throw ErrorPnc.noEsDisposicion
        }
        guard let v = m["version"]?.entero, v >= 1 else {
            throw ErrorPnc.danado("su versión no es una")
        }
        guard v <= version else { throw ErrorPnc.versionMasNueva }
        var doc = DocumentoControles()
        if let nombre = m["name"]?.texto { doc.nombre = nombre }
        if case .objeto(let look)? = m["look"] {
            doc.look = try leerLook(look)
        }
        doc.extra = m.filter { !camposDoc.contains($0.key) }
        if let pantallas = m["screens"] {
            guard case .objeto(let mapa) = pantallas else {
                throw ErrorPnc.danado("sus pantallas no son una lista de pantallas")
            }
            for (forma, valor) in mapa {
                guard esForma(forma) else {
                    throw ErrorPnc.danado("una pantalla no tiene tamaño (\(forma))")
                }
                guard case .objeto(let pantalla) = valor,
                      case .lista(let lista)? = pantalla["controls"]
                else {
                    throw ErrorPnc.danado("la pantalla \(forma) no tiene controles")
                }
                doc.pantallas[forma] = try controles(pantalla: forma, lista: lista)
                let extra = pantalla.filter { $0.key != "controls" }
                if !extra.isEmpty { doc.extraPantalla[forma] = extra }
            }
        }
        return doc
    }

    static func leerLook(_ m: [String: ValorJSON]) throws -> Look {
        var look = Look()
        if let preset = m["preset"]?.texto { look.preset = preset }
        if let base = m["base"]?.texto {
            guard esColor(base) else {
                throw ErrorPnc.danado("un color no es un color (\(base))")
            }
            look.base = base
        }
        if case .objeto(let colores)? = m["colors"] {
            for (id, valor) in colores {
                let color = valor.texto ?? ""
                guard tipoDe(id) != nil else {
                    throw ErrorPnc.danado("un color es para un control que no tiene (\(id))")
                }
                guard esColor(color) else {
                    throw ErrorPnc.danado("un color no es un color (\(color))")
                }
                look.colores[id] = color
            }
        }
        if let opacidad = m["opacity"] {
            look.opacidad = try rango(opacidad, 0.1, 1,
                                      "la opacidad está fuera del 10 al 100 %")
        }
        if let tamano = m["size"] {
            look.tamano = try rango(tamano, 0.6, 1.5,
                                    "el tamaño general está fuera del 60 al 150 %")
        }
        look.extra = m.filter { !camposLook.contains($0.key) }
        return look
    }

    private static func rango(_ valor: ValorJSON, _ minimo: Double,
                              _ maximo: Double, _ que: String) throws -> Double {
        guard let numero = valor.numero,
              numero >= minimo - 1e-6, numero <= maximo + 1e-6
        else { throw ErrorPnc.danado(que) }
        return min(max(numero, minimo), maximo)
    }

    private static func entero(_ valor: ValorJSON, _ minimo: Int,
                               _ maximo: Int, _ que: String) throws -> Int {
        guard let numero = valor.entero,
              numero >= minimo, numero <= maximo
        else { throw ErrorPnc.danado(que) }
        return numero
    }

    private static func pulsacionesDe(_ id: String,
                                      _ lista: [ValorJSON]) throws -> [String] {
        var salida: [String] = []
        for elemento in lista {
            guard let boton = elemento.texto, pulsaciones.contains(boton) else {
                throw ErrorPnc.danado(
                    "el botón \(id) pulsa un botón que la Switch no tiene (\(elemento.texto ?? "?"))")
            }
            if !salida.contains(boton) { salida.append(boton) }
        }
        return salida
    }

    private static func controles(pantalla: String,
                                  lista: [ValorJSON]) throws -> [Control] {
        var salida: [Control] = []
        var vistos: Set<String> = []
        var anfitrion = 0
        for elemento in lista {
            guard case .objeto(let m) = elemento,
                  let id = m["id"]?.texto, let tipo = tipoDe(id)
            else {
                let id: String = { if case .objeto(let m) = elemento {
                    return m["id"]?.texto ?? "?" } else { return "?" } }()
                throw ErrorPnc.danado("tiene un control que esta versión no conoce (\(id))")
            }
            guard vistos.insert(id).inserted else {
                throw ErrorPnc.danado("el control \(id) está dos veces en una pantalla")
            }
            if let declarado = m["kind"]?.texto, declarado != tipo {
                throw ErrorPnc.danado("el control \(id) es del tipo equivocado")
            }
            var control = Control(id: id, tipo: tipo, x: 0, y: 0)
            if tipo == "button" {
                control.pulsa = pulsaciones.contains(id) ? [id] : []
            }
            if tipo == "stick" {
                control.stick = id == "stick_l" ? "left" : "right"
                control.modo = "fixed"
            }
            if tipo == "dpad" { control.estilo = "round" }
            control.x = try rango(m["x"] ?? .nulo, 0, 1,
                                  "el control \(id) está colocado fuera de la pantalla")
            control.y = try rango(m["y"] ?? .nulo, 0, 1,
                                  "el control \(id) está colocado fuera de la pantalla")
            if let tamano = m["size"] {
                control.tamano = try rango(tamano, 0.5, 4,
                                           "el control \(id) tiene un tamaño fuera de 0,5 a 4,0")
            }
            if let mostrado = m["shown"] {
                guard let valor = mostrado.booleano else {
                    throw ErrorPnc.danado("el control \(id) ni se muestra ni se oculta")
                }
                control.mostrado = valor
            }
            if tipo == "button" {
                if let pulsa = m["presses"] {
                    guard case .lista(let lista) = pulsa, !lista.isEmpty else {
                        throw ErrorPnc.danado("el botón \(id) no pulsa nada")
                    }
                    control.pulsa = try pulsacionesDe(id, lista)
                } else if !pulsaciones.contains(id) {
                    throw ErrorPnc.danado("el botón \(id) no pulsa nada")
                }
                if let turbo = m["turbo"] {
                    let segundos = try m["turboSeconds"].map {
                        try entero($0, 1, 60,
                                   "el botón \(id) cuenta su turbo en un tiempo fuera de 1 a 60 segundos")
                    } ?? 1
                    control.turbo = try entero(
                        turbo, 0, 30 * segundos,
                        "el botón \(id) tiene un turbo fuera de 0 a 30 pulsaciones por segundo")
                    if control.turbo > 0 { control.turboSegundos = segundos }
                }
                if let interruptor = m["toggle"] {
                    guard let valor = interruptor.booleano else {
                        throw ErrorPnc.danado("el botón \(id) ni se queda encendido tras un toque ni no")
                    }
                    control.interruptor = valor
                }
                if let macro = m["macro"] {
                    control.macro = try leerMacro(id, macro)
                    control.turbo = 0
                    control.turboSegundos = 1
                    control.interruptor = false
                }
            }
            if tipo == "stick", let modo = m["mode"]?.texto {
                guard ["fixed", "floating", "hidden", "swipe"].contains(modo),
                      modo != "swipe" || id == "stick_r"
                else {
                    throw ErrorPnc.danado("el stick \(id) tiene un modo que no puede tener (\(modo))")
                }
                control.modo = modo
            }
            if tipo == "dpad" {
                if m["style"]?.texto == "cross" { control.estilo = "cross" }
                let fuera = "la cruceta \(id) tiene una forma fuera del 50 al 150 %"
                if let brazo = m["arm"] {
                    control.brazo = try rango(brazo, 0.5, 1.5, fuera)
                }
                if let ancho = m["wide"] {
                    control.ancho = try rango(ancho, 0.5, 1.5, fuera)
                }
                if let alto = m["tall"] {
                    control.alto = try rango(alto, 0.5, 1.5, fuera)
                }
                if let centro = m["centre"] {
                    guard let valor = centro.booleano else {
                        throw ErrorPnc.danado("el centro de la cruceta \(id) ni está encendido ni apagado")
                    }
                    control.centro = valor
                }
            }
            if let color = m["color"] {
                guard let texto = color.texto, esColor(texto) else {
                    throw ErrorPnc.danado("el control \(id) tiene un color que no es un color (\(color.texto ?? "?"))")
                }
                control.color = texto
            }
            if let opacidad = m["opacity"] {
                control.opacidad = try rango(opacidad, 0.1, 1,
                                             "el control \(id) tiene una opacidad fuera del 10 al 100 %")
            }
            control.extra = m.filter { !camposControl.contains($0.key) }
            if tipo == "button" || tipo == "dpad" || tipo == "stick" {
                anfitrion += 1
                guard anfitrion <= maxAnfitrion else {
                    throw ErrorPnc.danado("la pantalla \(pantalla) tiene más de \(maxAnfitrion) controles")
                }
            }
            salida.append(control)
        }
        return salida
    }

    private static func leerMacro(_ id: String,
                                  _ valor: ValorJSON) throws -> [PasoMacro] {
        guard case .lista(let lista) = valor,
              !lista.isEmpty, lista.count <= 32
        else {
            throw ErrorPnc.danado("la macro del botón \(id) no tiene de 1 a 32 pasos")
        }
        return try lista.map { elemento in
            guard case .objeto(let paso) = elemento,
                  case .lista(let pulsa)? = paso["presses"], !pulsa.isEmpty
            else {
                throw ErrorPnc.danado("la macro del botón \(id) tiene un paso que no pulsa nada")
            }
            var salida = PasoMacro(pulsa: try pulsacionesDe(id, pulsa))
            if let mantiene = paso["hold"] {
                salida.mantiene = try entero(
                    mantiene, 10, 10000,
                    "la macro del botón \(id) mantiene un paso fuera de 10 a 10000 ms")
            }
            if let pausa = paso["pause"] {
                salida.pausa = try entero(
                    pausa, 0, 10000,
                    "la macro del botón \(id) tiene una pausa fuera de 0 a 10000 ms")
            }
            salida.extra = paso.filter { !camposPaso.contains($0.key) }
            return salida
        }
    }

    // MARK: Escribir

    /// 5 decimales, como el original: una centésima de píxel en una
    /// pantalla de 2400 px, para que un control vuelva donde estaba.
    private static func numero(_ valor: Double) -> ValorJSON {
        .numero((valor * 1e5).rounded() / 1e5)
    }

    static func objetoLook(_ look: Look) -> [String: ValorJSON] {
        var salida: [String: ValorJSON] = [
            "preset": .texto(look.preset),
            "base": look.base.map { .texto($0) } ?? .nulo,
            "colors": .objeto(look.colores.mapValues { .texto($0) }),
        ]
        if let opacidad = look.opacidad { salida["opacity"] = numero(opacidad) }
        if let tamano = look.tamano { salida["size"] = numero(tamano) }
        for (clave, valor) in look.extra where salida[clave] == nil {
            salida[clave] = valor
        }
        return salida
    }

    func objetoJSON() -> [String: ValorJSON] {
        var pantallasJSON: [String: ValorJSON] = [:]
        for (forma, controles) in pantallas {
            let lista: [ValorJSON] = controles.map { control in
                var objeto: [String: ValorJSON] = [
                    "id": .texto(control.id),
                    "kind": .texto(control.tipo),
                ]
                if control.tipo == "button" {
                    objeto["presses"] = .lista((control.pulsa ?? []).map { .texto($0) })
                }
                if control.turbo > 0 {
                    objeto["turbo"] = .numero(Double(control.turbo))
                    if control.turboSegundos != 1 {
                        objeto["turboSeconds"] = .numero(Double(control.turboSegundos))
                    }
                }
                if control.interruptor { objeto["toggle"] = .booleano(true) }
                if let macro = control.macro {
                    objeto["macro"] = .lista(macro.map { paso in
                        var objetoPaso: [String: ValorJSON] = [
                            "presses": .lista(paso.pulsa.map { .texto($0) }),
                            "hold": .numero(Double(paso.mantiene)),
                            "pause": .numero(Double(paso.pausa)),
                        ]
                        for (clave, valor) in paso.extra where objetoPaso[clave] == nil {
                            objetoPaso[clave] = valor
                        }
                        return .objeto(objetoPaso)
                    })
                }
                if control.tipo == "stick" {
                    objeto["stick"] = .texto(control.stick ?? "left")
                    objeto["mode"] = .texto(control.modo ?? "fixed")
                }
                if control.estilo == "cross" { objeto["style"] = .texto("cross") }
                if control.tipo == "dpad" {
                    if control.brazo != 1 { objeto["arm"] = Self.numero(control.brazo) }
                    if control.ancho != 1 { objeto["wide"] = Self.numero(control.ancho) }
                    if control.alto != 1 { objeto["tall"] = Self.numero(control.alto) }
                    if control.centro { objeto["centre"] = .booleano(true) }
                }
                objeto["x"] = Self.numero(control.x)
                objeto["y"] = Self.numero(control.y)
                objeto["size"] = Self.numero(control.tamano)
                objeto["shown"] = .booleano(control.mostrado)
                if let color = control.color { objeto["color"] = .texto(color) }
                if let opacidad = control.opacidad {
                    objeto["opacity"] = Self.numero(opacidad)
                }
                for (clave, valor) in control.extra where objeto[clave] == nil {
                    objeto[clave] = valor
                }
                return .objeto(objeto)
            }
            var pantalla: [String: ValorJSON] = ["controls": .lista(lista)]
            if let extra = extraPantalla[forma] {
                for (clave, valor) in extra where pantalla[clave] == nil {
                    pantalla[clave] = valor
                }
            }
            pantallasJSON[forma] = .objeto(pantalla)
        }
        var salida: [String: ValorJSON] = [
            "format": .texto(Self.formato),
            "version": .numero(Double(Self.version)),
            "name": .texto(nombre),
            "look": .objeto(Self.objetoLook(look)),
            "screens": .objeto(pantallasJSON),
        ]
        for (clave, valor) in extra where salida[clave] == nil {
            salida[clave] = valor
        }
        return salida
    }
}

/// Zip mínimo para el `.pnc`: escribe entradas «stored» y lee
/// «stored» y «deflate» (lo que escribe el original), comprobando el
/// CRC de cada entrada. Sin zip64: los topes del formato (64 MiB)
/// quedan muy por debajo.
enum ZipPnc {
    typealias ErrorPnc = FormatoPncV2.ErrorPnc

    static func escribir(_ entradas: [(nombre: String, datos: Data)]) -> Data {
        var salida = Data()
        var central = Data()
        for entrada in entradas {
            let nombre = Data(entrada.nombre.utf8)
            let crc = crc32(entrada.datos)
            let desplazamiento = salida.count
            salida.append(UInt32(0x0403_4B50).le)      // cabecera local
            salida.append(UInt16(20).le)               // versión necesaria
            salida.append(UInt16(0x0800).le)           // nombres en UTF-8
            salida.append(UInt16(0).le)                // stored
            salida.append(UInt16(0).le)                // hora DOS
            salida.append(UInt16(0x21).le)             // fecha DOS: 1980-01-01
            salida.append(crc.le)
            salida.append(UInt32(entrada.datos.count).le)
            salida.append(UInt32(entrada.datos.count).le)
            salida.append(UInt16(nombre.count).le)
            salida.append(UInt16(0).le)                // sin extra
            salida.append(nombre)
            salida.append(entrada.datos)

            central.append(UInt32(0x0201_4B50).le)     // directorio central
            central.append(UInt16(20).le)
            central.append(UInt16(20).le)
            central.append(UInt16(0x0800).le)
            central.append(UInt16(0).le)
            central.append(UInt16(0).le)
            central.append(UInt16(0x21).le)
            central.append(crc.le)
            central.append(UInt32(entrada.datos.count).le)
            central.append(UInt32(entrada.datos.count).le)
            central.append(UInt16(nombre.count).le)
            central.append(UInt16(0).le)               // extra
            central.append(UInt16(0).le)               // comentario
            central.append(UInt16(0).le)               // disco
            central.append(UInt16(0).le)               // atributos internos
            central.append(UInt32(0).le)               // atributos externos
            central.append(UInt32(desplazamiento).le)
            central.append(nombre)
        }
        let inicioCentral = salida.count
        salida.append(central)
        salida.append(UInt32(0x0605_4B50).le)          // fin del directorio
        salida.append(UInt16(0).le)
        salida.append(UInt16(0).le)
        salida.append(UInt16(entradas.count).le)
        salida.append(UInt16(entradas.count).le)
        salida.append(UInt32(central.count).le)
        salida.append(UInt32(inicioCentral).le)
        salida.append(UInt16(0).le)                    // sin comentario
        return salida
    }

    /// Entradas en el orden del archivo. Se lee por las cabeceras
    /// locales, como el `ZipInputStream` del original: así un zip con
    /// descriptor de datos (bit 3) también se lee si el directorio
    /// central da los tamaños.
    static func leer(_ datos: Data) throws -> [(nombre: String, datos: Data)] {
        let bytes = [UInt8](datos)
        // Directorio central: tamaños y CRC fiables por desplazamiento.
        var central: [Int: (comprimido: Int, crc: UInt32)] = [:]
        if let fin = buscarFin(bytes) {
            var cursor = fin.inicioCentral
            for _ in 0..<fin.entradas {
                guard cursor + 46 <= bytes.count,
                      u32(bytes, cursor) == 0x0201_4B50 else { break }
                let nombreLargo = Int(u16(bytes, cursor + 28))
                let extraLargo = Int(u16(bytes, cursor + 30))
                let comentarioLargo = Int(u16(bytes, cursor + 32))
                let desplazamiento = Int(u32(bytes, cursor + 42))
                central[desplazamiento] = (Int(u32(bytes, cursor + 20)),
                                           u32(bytes, cursor + 16))
                cursor += 46 + nombreLargo + extraLargo + comentarioLargo
            }
        }
        var salida: [(String, Data)] = []
        var cursor = 0
        while cursor + 30 <= bytes.count, u32(bytes, cursor) == 0x0403_4B50 {
            let banderas = u16(bytes, cursor + 6)
            let metodo = u16(bytes, cursor + 8)
            var crc = u32(bytes, cursor + 14)
            var comprimido = Int(u32(bytes, cursor + 18))
            let nombreLargo = Int(u16(bytes, cursor + 26))
            let extraLargo = Int(u16(bytes, cursor + 28))
            let inicioNombre = cursor + 30
            let inicioDatos = inicioNombre + nombreLargo + extraLargo
            guard inicioDatos <= bytes.count else { throw ErrorPnc.zipIlegible }
            let nombre = String(decoding: bytes[inicioNombre..<inicioNombre + nombreLargo],
                                as: UTF8.self)
            if banderas & 0x08 != 0 || comprimido == 0 {
                // Descriptor de datos o tamaño solo en el central.
                guard let dato = central[cursor] else { throw ErrorPnc.zipIlegible }
                comprimido = dato.comprimido
                crc = dato.crc
            }
            guard inicioDatos + comprimido <= bytes.count else {
                throw ErrorPnc.zipIlegible
            }
            let crudo = Data(bytes[inicioDatos..<inicioDatos + comprimido])
            let contenido: Data
            switch metodo {
            case 0: contenido = crudo
            case 8: contenido = try Inflar.descomprimir(crudo)
            default: throw ErrorPnc.zipIlegible
            }
            guard crc32(contenido) == crc else { throw ErrorPnc.zipIlegible }
            salida.append((nombre, contenido))
            cursor = inicioDatos + comprimido
            if banderas & 0x08 != 0 {
                // Descriptor: firma opcional + crc + tamaños (4 u 8 bytes).
                if cursor + 4 <= bytes.count, u32(bytes, cursor) == 0x0807_4B50 {
                    cursor += 4
                }
                cursor += 12
                // zip64 en el descriptor: no con los topes del formato,
                // pero si el siguiente no es cabecera ni central, se para.
            }
            if salida.count > FormatoPncV2.maxEntradas + 1 {
                throw ErrorPnc.demasiadosArchivos
            }
        }
        guard !salida.isEmpty else { throw ErrorPnc.zipIlegible }
        return salida
    }

    private static func buscarFin(_ bytes: [UInt8])
        -> (entradas: Int, inicioCentral: Int)? {
        guard bytes.count >= 22 else { return nil }
        let desde = max(0, bytes.count - 22 - 65535)
        var cursor = bytes.count - 22
        while cursor >= desde {
            if u32(bytes, cursor) == 0x0605_4B50 {
                return (Int(u16(bytes, cursor + 10)),
                        Int(u32(bytes, cursor + 16)))
            }
            cursor -= 1
        }
        return nil
    }

    private static func u16(_ bytes: [UInt8], _ posicion: Int) -> UInt16 {
        UInt16(bytes[posicion]) | UInt16(bytes[posicion + 1]) << 8
    }
    private static func u32(_ bytes: [UInt8], _ posicion: Int) -> UInt32 {
        UInt32(bytes[posicion]) | UInt32(bytes[posicion + 1]) << 8
            | UInt32(bytes[posicion + 2]) << 16 | UInt32(bytes[posicion + 3]) << 24
    }

    private static let tablaCRC: [UInt32] = (0..<256).map { inicial in
        var crc = UInt32(inicial)
        for _ in 0..<8 {
            crc = crc & 1 != 0 ? 0xEDB8_8320 ^ (crc >> 1) : crc >> 1
        }
        return crc
    }

    static func crc32(_ datos: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in datos {
            crc = tablaCRC[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension UInt16 {
    var le: Data { Data([UInt8(self & 0xFF), UInt8(self >> 8)]) }
}
private extension UInt32 {
    var le: Data {
        Data([UInt8(self & 0xFF), UInt8((self >> 8) & 0xFF),
              UInt8((self >> 16) & 0xFF), UInt8(self >> 24)])
    }
}

/// Inflate (RFC 1951) en Swift llano: bloques stored, Huffman fijo y
/// Huffman dinámico. Tope de salida: el del formato (96 MiB), para que
/// una entrada tramposa no infle sin fin antes de que el lector zip
/// aplique sus límites por entrada.
enum Inflar {
    static func descomprimir(_ datos: Data) throws -> Data {
        var lector = LectorBits(bytes: [UInt8](datos))
        var salida: [UInt8] = []
        var ultimo = false
        while !ultimo {
            ultimo = try lector.bits(1) == 1
            switch try lector.bits(2) {
            case 0:
                lector.alinearByte()
                let largo = try lector.bits(16)
                let complemento = try lector.bits(16)
                guard largo == (complemento ^ 0xFFFF) else {
                    throw FormatoPncV2.ErrorPnc.zipIlegible
                }
                for _ in 0..<largo {
                    salida.append(UInt8(try lector.bits(8)))
                }
            case 1:
                let literales = try Huffman(longitudes:
                    [UInt8](repeating: 8, count: 144)
                    + [UInt8](repeating: 9, count: 112)
                    + [UInt8](repeating: 7, count: 24)
                    + [UInt8](repeating: 8, count: 8))
                let distancias = try Huffman(longitudes:
                    [UInt8](repeating: 5, count: 30))
                try bloque(lector: &lector, literales: literales,
                           distancias: distancias, salida: &salida)
            case 2:
                let literalesN = try lector.bits(5) + 257
                let distanciasN = try lector.bits(5) + 1
                let codigoN = try lector.bits(4) + 4
                let orden = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
                var longitudesCodigo = [UInt8](repeating: 0, count: 19)
                for i in 0..<codigoN {
                    longitudesCodigo[orden[i]] = UInt8(try lector.bits(3))
                }
                let codigo = try Huffman(longitudes: longitudesCodigo)
                var longitudes: [UInt8] = []
                while longitudes.count < literalesN + distanciasN {
                    let simbolo = try codigo.decodificar(&lector)
                    switch simbolo {
                    case 0...15:
                        longitudes.append(UInt8(simbolo))
                    case 16:
                        guard let anterior = longitudes.last else {
                            throw FormatoPncV2.ErrorPnc.zipIlegible
                        }
                        let veces = try lector.bits(2) + 3
                        longitudes.append(contentsOf:
                            [UInt8](repeating: anterior, count: veces))
                    case 17:
                        let veces = try lector.bits(3) + 3
                        longitudes.append(contentsOf:
                            [UInt8](repeating: 0, count: veces))
                    case 18:
                        let veces = try lector.bits(7) + 11
                        longitudes.append(contentsOf:
                            [UInt8](repeating: 0, count: veces))
                    default:
                        throw FormatoPncV2.ErrorPnc.zipIlegible
                    }
                }
                guard longitudes.count == literalesN + distanciasN else {
                    throw FormatoPncV2.ErrorPnc.zipIlegible
                }
                let literales = try Huffman(longitudes:
                    Array(longitudes[..<literalesN]))
                let distancias = try Huffman(longitudes:
                    Array(longitudes[literalesN...]))
                try bloque(lector: &lector, literales: literales,
                           distancias: distancias, salida: &salida)
            default:
                throw FormatoPncV2.ErrorPnc.zipIlegible
            }
            guard salida.count <= FormatoPncV2.maxDesempaquetado else {
                throw FormatoPncV2.ErrorPnc.demasiadoGrande(
                    "Este zip desempaqueta a más de \(FormatoPncV2.maxDesempaquetado >> 20) MB: no es de un mando.")
            }
        }
        return Data(salida)
    }

    private static let basesLargo = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17,
                                     19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
                                     99, 115, 131, 163, 195, 227, 258]
    private static let extraLargo = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2,
                                     2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let basesDistancia = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33,
                                         49, 65, 97, 129, 193, 257, 385, 513,
                                         769, 1025, 1537, 2049, 3073, 4097,
                                         6145, 8193, 12289, 16385, 24577]
    private static let extraDistancia = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4,
                                         5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10,
                                         11, 11, 12, 12, 13, 13]

    private static func bloque(lector: inout LectorBits,
                               literales: Huffman,
                               distancias: Huffman,
                               salida: inout [UInt8]) throws {
        while true {
            let simbolo = try literales.decodificar(&lector)
            switch simbolo {
            case 0..<256:
                salida.append(UInt8(simbolo))
            case 256:
                return
            case 257...285:
                let indice = simbolo - 257
                guard indice < basesLargo.count else {
                    throw FormatoPncV2.ErrorPnc.zipIlegible
                }
                let largo = basesLargo[indice]
                    + (try lector.bits(extraLargo[indice]))
                let distanciaSimbolo = try distancias.decodificar(&lector)
                guard distanciaSimbolo < basesDistancia.count else {
                    throw FormatoPncV2.ErrorPnc.zipIlegible
                }
                let distancia = basesDistancia[distanciaSimbolo]
                    + (try lector.bits(extraDistancia[distanciaSimbolo]))
                guard distancia >= 1, distancia <= salida.count else {
                    throw FormatoPncV2.ErrorPnc.zipIlegible
                }
                var desde = salida.count - distancia
                for _ in 0..<largo {
                    salida.append(salida[desde])
                    desde += 1
                }
                guard salida.count <= FormatoPncV2.maxDesempaquetado else {
                    throw FormatoPncV2.ErrorPnc.demasiadoGrande(
                        "Este zip desempaqueta a más de \(FormatoPncV2.maxDesempaquetado >> 20) MB: no es de un mando.")
                }
            default:
                throw FormatoPncV2.ErrorPnc.zipIlegible
            }
        }
    }

    struct LectorBits {
        let bytes: [UInt8]
        var posicion = 0        // en bits

        mutating func bits(_ cantidad: Int) throws -> Int {
            var valor = 0
            for i in 0..<cantidad {
                let byte = posicion / 8
                guard byte < bytes.count else {
                    throw FormatoPncV2.ErrorPnc.zipIlegible
                }
                let bit = (bytes[byte] >> (posicion % 8)) & 1
                valor |= Int(bit) << i
                posicion += 1
            }
            return valor
        }

        mutating func alinearByte() {
            posicion = (posicion + 7) / 8 * 8
        }
    }

    /// Huffman canónico por longitudes, decodificado bit a bit (un
    /// `.pnc` pesa KB; no hace falta tabla rápida).
    struct Huffman {
        /// (código, longitud) → símbolo
        private let tabla: [Int: Int]
        private let maxLongitud: Int

        init(longitudes: [UInt8]) throws {
            var cuenta = [Int](repeating: 0, count: 16)
            for longitud in longitudes where longitud > 0 {
                guard longitud <= 15 else {
                    throw FormatoPncV2.ErrorPnc.zipIlegible
                }
                cuenta[Int(longitud)] += 1
            }
            var siguiente = [Int](repeating: 0, count: 16)
            var codigo = 0
            for longitud in 1...15 {
                codigo = (codigo + cuenta[longitud - 1]) << 1
                siguiente[longitud] = codigo
            }
            var tabla: [Int: Int] = [:]
            for (simbolo, longitud) in longitudes.enumerated() where longitud > 0 {
                let clave = (Int(longitud) << 16) | siguiente[Int(longitud)]
                tabla[clave] = simbolo
                siguiente[Int(longitud)] += 1
            }
            self.tabla = tabla
            self.maxLongitud = cuenta.lastIndex(where: { $0 > 0 }) ?? 0
        }

        func decodificar(_ lector: inout LectorBits) throws -> Int {
            var codigo = 0
            for longitud in 1...max(1, maxLongitud) {
                codigo = (codigo << 1) | (try lector.bits(1))
                if let simbolo = tabla[(longitud << 16) | codigo] {
                    return simbolo
                }
            }
            throw FormatoPncV2.ErrorPnc.zipIlegible
        }
    }
}

/// Conversión entre el documento del original y la disposición que la
/// app iOS dibuja (`DisposicionTactil`). Lo que la disposición iOS no
/// tiene (turbo, macros, diseños, skins, otras pantallas…) no se
/// pierde en silencio: vuelve nombrado en `quedaFuera`, y el paquete
/// entero sigue disponible para reexportarlo tal cual.
extension FormatoPncV2 {
    /// id del original → id de la disposición iOS.
    private static let idAIOS: [String: String] = [
        "zl": "ZL", "l": "L", "zr": "ZR", "r": "R", "minus": "menos",
        "plus": "mas", "stick_l": "stickL", "dpad": "cruceta",
        "l3": "L3", "a": "A", "b": "B", "x": "X", "y": "Y",
        "stick_r": "stickR", "r3": "R3", "home": "home", "capture": "capture",
    ]
    private static let etiquetaIOS: [String: String] = [
        "ZL": "ZL", "L": "L", "ZR": "ZR", "R": "R", "menos": "−",
        "mas": "+", "stickL": "◉", "cruceta": "✚", "L3": "L3",
        "A": "A", "B": "B", "X": "X", "Y": "Y", "stickR": "◉",
        "R3": "R3", "home": "⌂", "capture": "▣",
    ]

    /// La disposición iOS de un paquete importado: la pantalla
    /// apaisada más ancha (el iPhone juega en apaisado), los ajustes
    /// que la disposición tiene, y la lista de lo que queda fuera.
    static func disposicion(de paquete: Paquete)
        -> (disposicion: DisposicionTactil, quedaFuera: [String]) {
        var fuera = paquete.quedaFuera
        var disposicion = DisposicionTactil()
        if let layout = paquete.layout {
            aplicar(layout, a: &disposicion, fuera: &fuera)
            if let opacidad = layout.look.opacidad {
                disposicion.opacidadGlobal = opacidad
            }
        }
        aplicarAjustes(paquete.ajustes, a: &disposicion, fuera: &fuera)
        if !paquete.juegos.isEmpty {
            fuera.append("la disposición propia de \(paquete.juegos.count) juego(s)")
        }
        if !paquete.preajustes.isEmpty {
            fuera.append("las disposiciones con nombre de \(paquete.preajustes.count) juego(s)")
        }
        if !paquete.disenos.isEmpty {
            fuera.append("sus \(paquete.disenos.count) diseño(s) de color guardados")
        }
        if !paquete.skins.isEmpty {
            fuera.append("su(s) skin(s): \(paquete.skins.keys.sorted().joined(separator: ", "))")
        }
        if paquete.fondo != nil {
            fuera.append("su foto de fondo del editor")
        }
        if !paquete.fotos.isEmpty {
            fuera.append("el sitio de la foto del juego en cada pantalla")
        }
        return (disposicion, fuera)
    }

    private static func aplicar(_ layout: DocumentoControles,
                                a disposicion: inout DisposicionTactil,
                                fuera: inout [String]) {
        // La pantalla apaisada de mayor aspecto; si no hay, la primera.
        let formas = layout.pantallas.keys.sorted()
        let elegida = formas.max { aspecto($0) < aspecto($1) } ?? ""
        if formas.count > 1 {
            fuera.append("las pantallas \(formas.filter { $0 != elegida }.joined(separator: ", ")) (se usa la \(elegida))")
        }
        guard let controles = layout.pantallas[elegida] else { return }
        var elementos: [ElementoTactil] = []
        var combinados: [String] = []
        for control in controles {
            if control.turbo > 0 {
                fuera.append("el turbo del botón \(control.id.uppercased())")
            }
            if control.macro != nil {
                fuera.append("la macro del botón \(control.id.uppercased())")
            }
            if control.interruptor {
                fuera.append("el interruptor del botón \(control.id.uppercased())")
            }
            if control.id.hasPrefix("extra") {
                let nombres = (control.pulsa ?? []).map { nombreBoton($0) }
                combinados.append(nombres.joined(separator: "+"))
                elementos.append(ElementoTactil(
                    id: control.id, etiqueta: nombres.joined(separator: "+"),
                    x: control.x, y: control.y, escala: control.tamano,
                    visible: control.mostrado,
                    opacidad: control.opacidad ?? 1,
                    color: nombreColor(control.color)))
                continue
            }
            guard let idIOS = idAIOS[control.id] else { continue }
            if control.tipo == "dpad", control.estilo == "cross" {
                disposicion.crucetaSeparada = true
            }
            if control.tipo == "stick", control.modo == "floating" {
                disposicion.sticksNacenBajoPulgar = true
            }
            if control.id == "stick_r", control.modo == "swipe" {
                disposicion.stickDerechoCamara = true
            }
            elementos.append(ElementoTactil(
                id: idIOS, etiqueta: etiquetaIOS[idIOS] ?? idIOS,
                x: control.x, y: control.y, escala: control.tamano,
                visible: control.mostrado,
                opacidad: control.opacidad ?? 1,
                color: nombreColor(control.color)))
        }
        // Los que el archivo no trae quedan ocultos en su sitio, como
        // el original hace con los que una conversión no trae.
        for defecto in DisposicionTactil.elementosPorDefecto
        where !elementos.contains(where: { $0.id == defecto.id }) {
            var oculto = defecto
            oculto.visible = false
            elementos.append(oculto)
        }
        disposicion.elementos = elementos
        disposicion.botonesCombinados = combinados
        if layout.look.preset != "default" || !layout.look.colores.isEmpty {
            fuera.append("los colores de su diseño (\(layout.look.preset))")
        }
    }

    private static func aplicarAjustes(_ ajustes: [String: ValorJSON],
                                       a disposicion: inout DisposicionTactil,
                                       fuera: inout [String]) {
        for (clave, valor) in ajustes.sorted(by: { $0.key < $1.key }) {
            switch clave {
            case "opacity":
                if let n = valor.numero { disposicion.opacidadGlobal = n }
            case "haptics":
                if let b = valor.booleano { disposicion.vibracion = b }
            case "haptic_strength":
                if let n = valor.numero {
                    disposicion.fuerzaVibracion = min(max(n, 0), 1)
                }
            case "button":
                if let b = valor.booleano { disposicion.botonMostrarOcultar = b }
            case "hide_after":
                if let n = valor.entero { disposicion.ocultarTrasSegundos = n }
            case "grid":
                if let b = valor.booleano { disposicion.rejilla = b }
            case "invert_y":
                if let b = valor.booleano { disposicion.invertirStickDerecho = b }
            case "swipe":
                if let n = valor.numero { disposicion.sensibilidadDeslizar = n }
            case "stick_l", "stick_r":
                if valor.texto == "floating" {
                    disposicion.sticksNacenBajoPulgar = true
                }
                if clave == "stick_r", valor.texto == "swipe" {
                    disposicion.stickDerechoCamara = true
                }
            case "backdrop":
                switch valor.texto {
                case "own": disposicion.fondoEditor = "Foto propia"
                case "game": disposicion.fondoEditor = "Último juego"
                case "none": disposicion.fondoEditor = "Oscuro"
                default: break
                }
            case "scale", "mode", "fit", "beside", "invert_x", "skin",
                 "grid_size", "haptic_feel", "haptic_own":
                fuera.append("el ajuste «\(clave)» del mando")
            default:
                if clave.hasPrefix("spacing_") || clave.hasPrefix("offset_") {
                    fuera.append("el ajuste «\(clave)» del mando")
                }
            }
        }
    }

    private static func aspecto(_ forma: String) -> Double {
        let partes = forma.split(separator: "x")
        guard partes.count == 2, let ancho = Double(partes[0]),
              let alto = Double(partes[1]), alto > 0 else { return 0 }
        return ancho / alto
    }

    private static func nombreBoton(_ pulsa: String) -> String {
        switch pulsa {
        case "minus": return "−"
        case "plus": return "+"
        default: return pulsa.uppercased()
        }
    }

    /// El color propio de un control, al nombre más cercano de los que
    /// el editor iOS ofrece; sin color, Blanco.
    private static func nombreColor(_ hex: String?) -> String {
        guard let hex, hex.count >= 7 else { return "Blanco" }
        let valor = UInt32(hex.dropFirst().prefix(6), radix: 16) ?? 0xFFFFFF
        let r = Double((valor >> 16) & 0xFF) / 255
        let g = Double((valor >> 8) & 0xFF) / 255
        let b = Double(valor & 0xFF) / 255
        let candidatos: [(String, Double, Double, Double)] = [
            ("Blanco", 1, 1, 1), ("Amarillo", 1, 0.85, 0.2),
            ("Verde", 0.2, 0.8, 0.4), ("Azul", 0.2, 0.5, 1),
            ("Rosa", 1, 0.5, 0.8),
        ]
        return candidatos.min {
            pow($0.1 - r, 2) + pow($0.2 - g, 2) + pow($0.3 - b, 2)
                < pow($1.1 - r, 2) + pow($1.2 - g, 2) + pow($1.3 - b, 2)
        }?.0 ?? "Blanco"
    }

    /// El paquete v2 de la disposición iOS actual, para compartir:
    /// una pantalla apaisada (la forma del iPhone, 20x9 como el
    /// original nombra las suyas en pasos de 40 unidades) y los
    /// ajustes que la disposición tiene. Los botones combinados salen
    /// como `extra1`, `extra2`… pulsando los suyos.
    static func paquete(de disposicion: DisposicionTactil,
                        formaPantalla: String = "20x9") -> Paquete {
        var controles: [DocumentoControles.Control] = []
        var numeroExtra = 0
        for elemento in disposicion.elementos {
            if elemento.id.hasPrefix("extra") {
                numeroExtra += 1
                controles.append(DocumentoControles.Control(
                    id: "extra\(numeroExtra)", tipo: "button",
                    pulsa: pulsaciones(deEtiqueta: elemento.etiqueta),
                    x: elemento.x, y: elemento.y, tamano: elemento.escala,
                    mostrado: elemento.visible))
                continue
            }
            guard let id = idAIOS.first(where: { $0.value == elemento.id })?.key,
                  let tipo = DocumentoControles.tipoDe(id) else { continue }
            var control = DocumentoControles.Control(
                id: id, tipo: tipo, x: elemento.x, y: elemento.y,
                tamano: elemento.escala, mostrado: elemento.visible)
            if tipo == "button" { control.pulsa = [id] }
            if tipo == "stick" {
                control.stick = id == "stick_l" ? "left" : "right"
                control.modo = id == "stick_r" && disposicion.stickDerechoCamara
                    ? "swipe"
                    : (disposicion.sticksNacenBajoPulgar ? "floating" : "fixed")
            }
            if tipo == "dpad" {
                control.estilo = disposicion.crucetaSeparada ? "cross" : "round"
            }
            if elemento.opacidad < 1 {
                control.opacidad = max(0.1, elemento.opacidad)
            }
            controles.append(control)
        }
        for combinado in disposicion.botonesCombinados
        where !controles.contains(where: {
            $0.id.hasPrefix("extra")
                && ($0.pulsa ?? []).map { nombreBoton($0) }
                    .joined(separator: "+") == combinado
        }) {
            numeroExtra += 1
            controles.append(DocumentoControles.Control(
                id: "extra\(numeroExtra)", tipo: "button",
                pulsa: pulsaciones(deEtiqueta: combinado),
                x: 0.5, y: 0.5, mostrado: true))
        }
        var layout = DocumentoControles()
        layout.nombre = "Mi disposición"
        layout.pantallas[formaPantalla] = controles
        var paquete = Paquete()
        paquete.entero = true
        paquete.layout = layout
        paquete.ajustes = [
            "opacity": .numero(disposicion.opacidadGlobal),
            "haptics": .booleano(disposicion.vibracion),
            "haptic_strength": .numero(disposicion.fuerzaVibracion),
            "button": .booleano(disposicion.botonMostrarOcultar),
            "hide_after": .numero(Double(disposicion.ocultarTrasSegundos)),
            "grid": .booleano(disposicion.rejilla),
            "invert_y": .booleano(disposicion.invertirStickDerecho),
            "swipe": .numero(disposicion.sensibilidadDeslizar),
            "backdrop": .texto(disposicion.fondoEditor == "Foto propia"
                               ? "own"
                               : disposicion.fondoEditor == "Último juego"
                                   ? "game" : "none"),
        ]
        return paquete
    }

    /// «ZL+ZR» → ["zl", "zr"]; «−++» → ["minus", "plus"].
    private static func pulsaciones(deEtiqueta etiqueta: String) -> [String] {
        var salida: [String] = []
        for parte in etiqueta.split(separator: "+", omittingEmptySubsequences: false) {
            let nombre = parte.trimmingCharacters(in: .whitespaces)
            let pulsa: String
            switch nombre {
            case "−", "-": pulsa = "minus"
            case "": pulsa = "plus"     // el «+» de «−++» tras partir
            default: pulsa = nombre.lowercased()
            }
            if DocumentoControles.pulsaciones.contains(pulsa),
               !salida.contains(pulsa) {
                salida.append(pulsa)
            }
        }
        return salida.isEmpty ? ["a"] : salida
    }
}
