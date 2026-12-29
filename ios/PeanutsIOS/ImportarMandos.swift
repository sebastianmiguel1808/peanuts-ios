import Foundation

/// Importar mandos de RetroArch y ARMSX2, como el original 0.2.3-1
/// (`touch/OverlayImport.java` + `touch/Armsx2Import.java`, leídos por
/// `Pnc.read`): el formato ajeno se convierte a nuestra disposición y
/// no se guarda ni se exporta tal cual. Lo que no tiene botón de
/// Switch queda fuera y se lista, igual que en el original. Un
/// control que el archivo no trae queda oculto en su sitio por
/// defecto.
enum ImportarMandos {
    struct Resultado {
        let disposicion: DisposicionTactil
        let fuera: [String]
        let origen: String   // «RetroArch» / «ARMSX2»
    }

    /// nil si no es ni un overlay de RetroArch ni un perfil ARMSX2
    /// (entonces manda el lector `.pnc`).
    static func convertir(_ datos: Data) -> Resultado? {
        guard datos.count <= 4 << 20 else { return nil }
        // Con reemplazo U+FFFD, como Pnc.one del original
        // (`new String(bytes, UTF_8)`): un acento Latin-1
        // en un comentario del .cfg o en el nombre del
        // perfil ARMSX2 rechazaba aquí el archivo entero
        // y allí importaba (gemelo de env.txt, r52).
        var texto = ModKits.textoJavaUTF8(datos)
        if texto.hasPrefix("\u{FEFF}") { texto.removeFirst() }
        if let armsx2 = armsx2(texto) { return armsx2 }
        return retroArch(texto)
    }

    // MARK: Común

    /// id nuestro (ElementoTactil) por id del original (ControlsDoc).
    private static let nuestro: [String: String] = [
        "a": "A", "b": "B", "x": "X", "y": "Y", "l": "L", "r": "R",
        "zl": "ZL", "zr": "ZR", "l3": "L3", "r3": "R3",
        "plus": "mas", "minus": "menos", "dpad": "cruceta",
        "stick_l": "stickL", "stick_r": "stickR",
        "home": "home", "capture": "capture",
    ]
    private static let etiqueta: [String: String] = [
        "A": "A", "B": "B", "X": "X", "Y": "Y", "L": "L", "R": "R",
        "ZL": "ZL", "ZR": "ZR", "L3": "L3", "R3": "R3",
        "mas": "+", "menos": "−", "cruceta": "✚",
        "stickL": "◉", "stickR": "◉", "home": "⌂", "capture": "▣",
    ]

    private static func disposicion(
        colocados: [String: (x: Double, y: Double, escala: Double, visible: Bool)],
        combinados: [String]
    ) -> DisposicionTactil {
        var d = DisposicionTactil()
        d.elementos = DisposicionTactil.elementosPorDefecto.map { defecto in
            guard let c = colocados[defecto.id] else {
                var oculto = defecto
                oculto.visible = false
                return oculto
            }
            // Multiplicar rect×desc enormes daba inf/NaN y el
            // clamp no lo arregla (max(NaN,0) es NaN): botón
            // invisible/muerto y estado que no se podía guardar.
            // La escala importada es tamaño exterior entre
            // la base del botón (46 pt); sticks y cruceta
            // se dibujan sobre base 62 y salían 62/46
            // veces mayores que un botón del mismo tamaño
            // exterior (el original divide por el
            // baseRadius de cada control, ControlsDoc).
            let factor = defecto.id.hasPrefix("stick")
                || defecto.id == "cruceta" ? 46.0 / 62.0 : 1
            return ElementoTactil(
                id: defecto.id, etiqueta: defecto.etiqueta,
                x: c.x.isFinite ? min(max(c.x, 0), 1) : defecto.x,
                y: c.y.isFinite ? min(max(c.y, 0), 1) : defecto.y,
                escala: c.escala.isFinite
                    ? min(max(c.escala * factor, 0.5), 4.0)
                    : defecto.escala,
                visible: c.visible)
        }
        // Sin repetidos: id del ForEach de píldoras.
        d.botonesCombinados = sinDuplicados(combinados)
        return d
    }

    /// Float.parseFloat del original: admite sufijo
    /// f/F/d/D («0.5f» en un rect/desc importaba allí y
    /// Double() lo rechazaba aquí, botón fuera) y exige
    /// exponente p en hexadecimal. NaN/Infinity los
    /// rechaza el isFinite del llamador, como allí.
    private static func numeroJava(_ texto: String) -> Double? {
        var t = ModKits.recortarJava(texto)
        if let ultimo = t.last, "fFdD".contains(ultimo),
           t.count > 1 {
            t = String(t.dropLast())
        }
        let sinSigno = t.hasPrefix("+") || t.hasPrefix("-")
            ? String(t.dropFirst()) : t
        if sinSigno.lowercased().hasPrefix("0x"),
           !sinSigno.lowercased().contains("p") {
            return nil
        }
        // Float, no Double: «1e39» desborda a Infinity
        // en parseFloat y el desc se salta; en Double era
        // finito y el botón entraba pegado al borde (r57).
        return Float(t).map(Double.init)
    }

    // MARK: RetroArch (overlay .cfg)

    private static func retroArch(_ texto: String) -> Resultado? {
        // Como OverlayImport.looksLike: lo nuestro/ARMSX2 es JSON.
        // El recorte es el trim() de Java (≤ U+0020): con
        // .whitespaces un NBSP inicial se quitaba aquí y
        // un .cfg con «{» tras NBSP se juzgaba JSON.
        guard !ModKits.recortarJava(texto)
            .hasPrefix("{") else { return nil }
        var kv: [String: String] = [:]
        // Como keys() del original: parte solo por «\n»
        // y recorta con trim() de Java, que se lleva el
        // «\r» de un .cfg de Windows. Partir también por
        // CR suelto importaba aquí un .cfg que allí es
        // una sola línea y se rechaza; y .whitespaces
        // quitaba NBSP que allí queda en la clave.
        for linea in texto.split(separator: "\n",
                                 omittingEmptySubsequences: false) {
            let t = ModKits.recortarJava(String(linea))
            if t.isEmpty || t.hasPrefix("#") { continue }
            guard let eq = t.firstIndex(of: "="), eq > t.startIndex
            else { continue }
            var v = ModKits.recortarJava(
                String(t[t.index(after: eq)...]))
            if v.hasPrefix("\"") {
                let resto = v.dropFirst()
                v = resto.firstIndex(of: "\"").map { String(resto[..<$0]) }
                    ?? String(resto)
            } else if let hash = v.firstIndex(of: "#") {
                v = ModKits.recortarJava(String(v[..<hash]))
            }
            kv[ModKits.recortarJava(String(t[..<eq]))
                .lowercased()] = v
        }
        func cuenta(_ clave: String, _ maximo: Int) -> Int {
            // Integer.parseInt: fuera de Int32 es 0, no
            // el tope — «overlays 9999999999» importaba
            // aquí y allí se rechaza el archivo (r57).
            // Y Character.digit acepta dígitos Nd de
            // otros alfabetos («overlays ５» vale allí);
            // Int32 solo ASCII (r58).
            guard let crudo = kv[clave] else { return 0 }
            var ascii = ""
            for escalar in ModKits.recortarJava(crudo)
                .unicodeScalars {
                if escalar.properties.generalCategory
                    == .decimalNumber,
                   let n = Character(escalar).wholeNumberValue {
                    ascii += String(n)
                } else {
                    ascii.unicodeScalars.append(escalar)
                }
            }
            guard let n = Int32(ascii) else { return 0 }
            return min(max(Int(n), 0), maximo)
        }
        func numeros(_ texto: String?, _ n: Int) -> [Double]? {
            guard let texto else { return nil }
            // split(",") de Java conserva los vacíos de
            // dentro y tira los de cola: «0.5,,0.5,0.5,0.5»
            // son 5 allí (rect/desc fuera) y aquí el split
            // de Swift omitía el vacío y lo aceptaba como
            // 4 (gemelo de la clase split de r51-datos).
            var partes = texto.split(
                separator: ",", omittingEmptySubsequences: false)
                .map(String.init)
            while partes.last?.isEmpty == true {
                partes.removeLast()
            }
            guard partes.count == n else { return nil }
            var salida: [Double] = []
            for parte in partes {
                guard let v = numeroJava(parte),
                      v.isFinite else { return nil }
                salida.append(v)
            }
            return salida
        }
        let overlays = cuenta("overlays", 16)
        guard overlays > 0 else { return nil }

        var mejor: (colocados: [String: (Double, Double, Double, Bool)],
                    combinados: [String], fuera: [String], tomados: Int)?
        var algunoNormalizado = false
        for i in 0..<overlays {
            let o = "overlay\(i)_"
            let descs = cuenta(o + "descs", 128)
            if descs > 0, kv[o + "normalized"]?.lowercased() != "true" {
                continue
            }
            algunoNormalizado = true
            var rect = numeros(kv[o + "rect"], 4) ?? [0, 0, 1, 1]
            if rect[2] <= 0 || rect[3] <= 0 { rect = [0, 0, 1, 1] }
            var colocados: [String: (Double, Double, Double, Bool)] = [:]
            var combinados: [String] = []
            var fuera: [String] = []
            var tomados = 0
            var extras = 0
            var pad: (Double, Double, Double, Double)?  // l, t, r, b
            for j in 0..<descs {
                guard let d = kv[o + "desc\(j)"] else { continue }
                let f = d.split(separator: ",", omittingEmptySubsequences: false)
                guard f.count >= 6,
                      let n = numeros("\(f[1]),\(f[2]),\(f[4]),\(f[5])", 4)
                else { continue }
                let x = rect[0] + n[0] * rect[2]
                let y = rect[1] + n[1] * rect[3]
                let rx = abs(n[2] * rect[2]), ry = abs(n[3] * rect[3])
                var pulsaciones: [String] = []
                var propio: String?
                var direcciones = true
                for crudo in f[0].lowercased().split(separator: "|") {
                    let nombre = ModKits.recortarJava(String(crudo))
                    let id = idRetroArch(nombre)
                    if id == nil {
                        let seguro = textoSeguroAcotado(
                            nombre, maximo: 64)
                        if !seguro.isEmpty, seguro != "null",
                           !fuera.contains(seguro) {
                            fuera.append(seguro)
                        }
                        continue
                    }
                    if id != "dpad" { direcciones = false }
                    if let pulsa = pulsacionRetroArch(nombre) {
                        pulsaciones.append(pulsa)
                    }
                    if propio == nil { propio = id }
                }
                guard let propio else { continue }
                if direcciones {
                    let a = (x - rx, y - ry, x + rx, y + ry)
                    pad = pad.map {
                        (min($0.0, a.0), min($0.1, a.1),
                         max($0.2, a.2), max($0.3, a.3))
                    } ?? a
                    continue
                }
                // Diámetro como fracción de pantalla → escala 0,5×–4×
                // (un botón por defecto ocupa ~0,10 de ancho).
                let escala = (2 * (rx * ry).squareRoot()) / 0.10
                guard let idNuestro = nuestro[propio] else { continue }
                if pulsaciones.count <= 1, colocados[idNuestro] == nil {
                    colocados[idNuestro] = (x, y, escala, true)
                    tomados += 1
                } else if !pulsaciones.isEmpty {
                    let combo = pulsaciones
                        .compactMap { nuestro[$0] ?? $0 }
                        .map { etiqueta[$0] ?? $0 }
                        .joined(separator: "+")
                    // HOST_MAX del original: 15 de serie
                    // de anfitrión + 9 extra; el resto
                    // queda fuera y se lista, y un extra
                    // repetido cuenta como tomado aunque
                    // la píldora se deduplique — sin esto
                    // ganaba otro overlay y entraban
                    // decenas de píldoras (r57).
                    if extras < 9 {
                        extras += 1
                        tomados += 1
                        if !combinados.contains(combo) {
                            combinados.append(combo)
                        }
                    } else if !fuera.contains(combo) {
                        fuera.append(combo)
                    }
                }
            }
            if let pad, let idPad = nuestro["dpad"] {
                let ancho = pad.2 - pad.0, alto = pad.3 - pad.1
                colocados[idPad] = ((pad.0 + pad.2) / 2, (pad.1 + pad.3) / 2,
                                    max(ancho, alto) / 0.13, true)
                tomados += 1
            }
            if tomados > (mejor?.tomados ?? -1) {
                mejor = (colocados, combinados, fuera, tomados)
            }
        }
        guard algunoNormalizado, let mejor, mejor.tomados > 0 else {
            return nil
        }
        return Resultado(
            disposicion: disposicion(colocados: mejor.colocados,
                                     combinados: mejor.combinados),
            fuera: mejor.fuera, origen: "RetroArch")
    }

    private static func idRetroArch(_ nombre: String) -> String? {
        switch nombre {
        case "a", "b", "x", "y", "l", "r", "l3", "r3": return nombre
        case "l2": return "zl"
        case "r2": return "zr"
        case "start": return "plus"
        case "select": return "minus"
        case "up", "down", "left", "right", "dpad_area": return "dpad"
        case "analog_left": return "stick_l"
        case "analog_right": return "stick_r"
        case "menu_toggle": return "home"
        case "screenshot": return "capture"
        default: return nil
        }
    }

    private static func pulsacionRetroArch(_ nombre: String) -> String? {
        guard let id = idRetroArch(nombre) else { return nil }
        switch nombre {
        case "up", "down", "left", "right": return nombre
        case "dpad_area", "analog_left", "analog_right",
             "menu_toggle", "screenshot": return nil
        default: return id
        }
    }

    // MARK: ARMSX2 (perfil .touch.json)

    private static func armsx2(_ texto: String) -> Resultado? {
        // Anidamiento acotado antes de parsear (r68).
        guard !ValorJSON.anidamientoExcesivo(texto),
              let datos = texto.data(using: .utf8),
              let raiz = try? JSONSerialization.jsonObject(with: datos)
                as? [String: Any],
              let layout = raiz["layout"] as? [String: Any],
              let botonesCrudos = layout["buttons"] as? [Any]
        else { return nil }
        var colocados: [String: (Double, Double, Double, Bool)] = [:]
        var fuera: [String] = []
        // El original salta el botón que no es un objeto;
        // el cast a [[String: Any]] tumbaba el perfil
        // entero por un null en la lista (r52).
        for botonCrudo in botonesCrudos.prefix(128) {
            guard let boton = botonCrudo as? [String: Any]
            else { continue }
            let suyo = boton["id"] as? String ?? ""
            guard let id = idArmsx2(suyo), let idNuestro = nuestro[id]
            else {
                if !suyo.isEmpty {
                    let nombre = textoSeguroAcotado(
                        nombreArmsx2(suyo), maximo: 64)
                    if !fuera.contains(nombre) { fuera.append(nombre) }
                }
                continue
            }
            if colocados[idNuestro] != nil { continue }
            // NSNumber puentea Bool y número: sin separar,
            // «x»: true colocaba en 1 (original: no es
            // Number, defecto 0.5) y «on»: 0 ocultaba el
            // botón (original: solo Boolean.FALSE oculta).
            func esBool(_ valor: Any?) -> Bool? {
                guard let n = valor as? NSNumber,
                      String(cString: n.objCType) == "c"
                else { return nil }
                return n.boolValue
            }
            func numero(_ clave: String, _ defecto: Double) -> Double {
                guard esBool(boton[clave]) == nil,
                      let v = (boton[clave] as? NSNumber)?
                        .doubleValue
                else { return defecto }
                // floatValue del original: 1e39 es
                // Infinity y manda el defecto; en Double
                // era finito y pegaba el botón al borde
                // o la escala al tope (r57).
                let f = Float(v)
                return f.isFinite ? Double(f) : defecto
            }
            // size en dp; 64 dp = escala 1, como el original.
            colocados[idNuestro] = (
                min(max(numero("x", 0.5), 0), 1),
                min(max(numero("y", 0.5), 0), 1),
                numero("size", 64) / 64,
                esBool(boton["on"]) != false)
            if esBool(boton["hold"]) == true {
                let nota = "mantener con un toque en "
                    + textoSeguroAcotado(nombreArmsx2(suyo),
                                         maximo: 64)
                if !fuera.contains(nota) { fuera.append(nota) }
            }
            if numero("turbo", 0) > 0 {
                let nota = "fuego rápido en "
                    + textoSeguroAcotado(nombreArmsx2(suyo),
                                         maximo: 64)
                if !fuera.contains(nota) { fuera.append(nota) }
            }
        }
        guard !colocados.isEmpty else { return nil }
        // Como el original: vertical solo si trae su
        // lista de botones; un portraitLayout vacío o
        // sin buttons no dejaba nada fuera.
        if let vertical = raiz["portraitLayout"]
            as? [String: Any],
           vertical["buttons"] is [Any] {
            fuera.append("la disposición vertical (aquí manda la horizontal)")
        }
        return Resultado(
            disposicion: disposicion(colocados: colocados, combinados: []),
            fuera: fuera, origen: "ARMSX2")
    }

    private static func idArmsx2(_ suyo: String) -> String? {
        switch suyo {
        case "CIRCLE": return "a"
        case "CROSS": return "b"
        case "TRIANGLE": return "x"
        case "SQUARE": return "y"
        case "L1": return "l"
        case "R1": return "r"
        case "L2": return "zl"
        case "R2": return "zr"
        case "START": return "plus"
        case "SELECT": return "minus"
        case "L3": return "l3"
        case "R3": return "r3"
        case "DPAD": return "dpad"
        case "L_STICK": return "stick_l"
        case "R_STICK": return "stick_r"
        case "SCREENSHOT": return "capture"
        default: return nil
        }
    }

    private static func nombreArmsx2(_ suyo: String) -> String {
        if suyo.range(of: "^[LR][1-3]\\z",
                      options: .regularExpression) != nil {
            return suyo
        }
        // Como name() del original: MACRO1 → «Macro 1»
        // (espacio letra-dígito) y trim() de Java.
        let s = ModKits.recortarJava(
            suyo.lowercased()
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(
                    of: "([a-z])([0-9])", with: "$1 $2",
                    options: .regularExpression))
        // Character.toUpperCase de un char: ß/ﬀ no se
        // expanden a SS/FF como uppercased() (r57).
        guard let primero = s.unicodeScalars.first else { return s }
        let alta = String(primero).uppercased()
        return (alta.utf16.count == 1 ? alta : String(primero))
            + String(String.UnicodeScalarView(
                s.unicodeScalars.dropFirst()))
    }
}

// MARK: - Arte de mandos físicos (controller-art.txt)

/// Los seis dibujos grandes de mando del original
/// (`controllers/PadArt.java` + asset
/// `assets/controller-art.txt`, 328.106 B): planos en el
/// espacio en orden de dibujo (el más profundo primero),
/// colores noche/día, degradados, etiquetas por
/// disposición y qué muestran las partes vivas según la
/// entrada. Aquí solo el lector y el modelo, como
/// `PadArt.read(...).ready()`: dibujarlo es de la vista
/// de mandos, que aún no existe en iOS.
///
/// El recurso NO va en el árbol ni en `ci-repo` (328 KB
/// no caben en el margen): se lee de la raíz del bundle
/// (`controller-art.txt`) solo si CI lo genera allí. Sin
/// recurso —o con uno roto, como el `catch` de
/// `PadView.load`— `compartido` es nil y la app degrada
/// exactamente como hoy, sin dibujo de mando físico.
struct ArteMandos {
    /// Partes vivas; lt/rt solo nombran las tapas L1/R1
    /// del Thor. `conteoVivo` es el COUNT del original:
    /// las dos últimas no tienen estado propio.
    static let partes = [
        "north", "east", "south", "west", "l", "r", "zl",
        "zr", "ls", "rs", "dup", "ddown", "dleft",
        "dright", "minus", "plus", "home", "capture",
        "back", "ayn", "mute", "heart", "lt", "rt",
    ]
    static let parteL = 4, parteR = 5, parteZL = 6
    static let parteZR = 7, parteLS = 8, parteRS = 9
    static let parteAyn = 19, parteLT = 22, parteRT = 23
    static let conteoVivo = 22
    static let dibujosConocidos = [
        "xbox", "ps", "pro", "joycon", "thor", "generic",
    ]
    /// Tipos de plano.
    static let frente = 0, arriba = 1, tapa = 2, bisagra = 3
    /// Cómo se da un relleno o un trazo; `sinLuz` es la
    /// pintura viva que es el degradado propio sin
    /// encender (la tapa de un stick, el bumper).
    static let ninguna = 0, color = 1, degradado = 2
    static let argb = 3, viva = 4, sinLuz = -1
    /// La caja de vista de cada plano, la distancia del
    /// ojo y la inclinación con un botón de hombro.
    static let anchoVista: Float = 520
    static let altoVista: Float = 360
    static let ojo: Float = 2000
    static let inclinacionHombro: Float = 25

    struct Elemento {
        var texto = false
        // Una clave de color, un degradado, un ARGB
        // (bits en el Int, como el int de Java) o una
        // referencia viva (tabla << 16 | índice).
        var rellenoTipo = ArteMandos.ninguna, relleno = 0
        var trazoTipo = ArteMandos.ninguna, trazo = 0
        var ancho: Float = 1, alfa: Float = 1
        var union: Character = "m", extremo: Character = "b"
        var guiones: [Float]?
        var ops: [Int] = []          // opacidades vivas
        var mvx = 0, mvy = 0         // movimiento vivo
        var cr: [Float]?             // recorte x, y, w, h
        var crRef: [Int]?            // valores vivos del recorte
        var bb: [Float]?             // caja del degradado
        var verbos: [Character] = [] // M, L, C, Z
        var puntos: [Float] = []
        var x: Float = 0, y: Float = 0, tamano: Float = 0
        var yRef = 0                 // altura viva (0: y)
        var etiqueta = -1            // parte de la etiqueta
    }

    final class Plano {
        let tipo: Int
        // frente: en = z; arriba: en = y; tapa/bisagra:
        // el eje de la bisagra en (y en, z), el ángulo y
        // la altura de la tapa.
        let en: Float, z: Float, angulo: Float, altura: Float
        var hunde = false   // baja al inclinarse el dibujo
        var elementos: [Elemento] = []
        init(tipo: Int, en: Float, z: Float,
             angulo: Float, altura: Float) {
            self.tipo = tipo; self.en = en; self.z = z
            self.angulo = angulo; self.altura = altura
        }
    }

    final class Dibujo {
        let nombre: String
        let oy: Float, oz: Float, fondo: Float
        // Dónde corren los frentes de ZL y ZR, arriba y
        // abajo: el tirón los llena desde abajo.
        var gatillos: [Float] = [0, 0, 0, 0]
        // Cuánto ha bajado el botón trasero grande a 30°.
        var hundimiento: Float = 0
        var planos: [Plano] = []
        init(nombre: String, oy: Float, oz: Float,
             fondo: Float) {
            self.nombre = nombre; self.oy = oy
            self.oz = oz; self.fondo = fondo
        }
    }

    struct Degradado {
        let radial: Bool
        let geo: [Float]  // en la caja: x1 y1 x2 y2, o cx cy r
        let desplazamientos: [Float], alfas: [Float]
        let claves: [Int]
    }

    let clavesColor: [String]
    let colores: [[UInt32]]       // noche, día (ARGB)
    let nombresDegradado: [String]
    let degradados: [Degradado]
    let etiquetas: [String: [String]]
    let dibujos: [String: Dibujo]

    func claveColor(_ clave: String) -> Int? {
        clavesColor.firstIndex(of: clave)
    }

    /// Las claves que usan las partes vivas: `analizar`
    /// ya exigió que existan (el `ready()` del original
    /// lanza si falta una y el arte entero se descarta).
    private func claveSegura(_ clave: String) -> Int {
        claveColor(clave) ?? 0
    }
    var claveSuelo: Int { claveSegura("floor") }

    static func parte(_ nombre: String) -> Int {
        partes.firstIndex(of: nombre) ?? -1
    }

    // MARK: Carga desde el bundle

    /// Una sola vez y perezoso: sin recurso en la raíz
    /// del bundle es nil sin coste de arranque, y con
    /// recurso se analiza al primer uso, no al abrir.
    static let compartido: ArteMandos? = cargar()

    static func cargar() -> ArteMandos? {
        guard let url = Bundle.main.url(
                  forResource: "controller-art",
                  withExtension: "txt"),
              let datos = try? Data(contentsOf: url),
              // El asset real son 328 KB; un recurso de
              // varios MB no es este arte y no se analiza.
              datos.count <= 4 << 20,
              let texto = String(data: datos, encoding: .utf8)
        else { return nil }
        return analizar(texto)
    }

    // MARK: Análisis (PadArt.read)

    /// nil ante cualquier línea que el original no
    /// aceptaría: allí lanza y `PadView` se queda sin
    /// arte; aquí degrada igual, nunca a medias.
    static func analizar(_ texto: String) -> ArteMandos? {
        let a = AnalizadorArte()
        // BufferedReader corta por LF, CRLF y CR suelto.
        let lineas = texto
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n",
                   omittingEmptySubsequences: false)
        // El asset real trae 1.047 líneas y 854
        // elementos; topes con mucho aire contra un
        // recurso patológico generado por error.
        guard lineas.count <= 20_000 else { return nil }
        var elementos = 0
        for linea in lineas {
            if linea.isEmpty || linea.first == "#" { continue }
            // split(" ") de Java: conserva vacíos de
            // dentro (un doble espacio rompe la línea,
            // como allí) y tira los de cola.
            var t = linea.split(separator: " ",
                                omittingEmptySubsequences: false)
                .map(String.init)
            while t.last?.isEmpty == true { t.removeLast() }
            guard let cabeza = t.first else { continue }
            switch cabeza {
            case "version":
                guard t.count > 1, t[1] == "1" else { return nil }
            case "theme":
                guard t.count > 1,
                      a.analizarTema(t) else { return nil }
            case "grad":
                guard a.analizarDegradado(t) else { return nil }
            case "labels":
                guard t.count > 1,
                      a.analizarEtiquetas(t) else { return nil }
            case "kind":
                guard t.count > 2,
                      a.analizarDibujo(t) else { return nil }
            case "plane":
                guard a.analizarPlano(t) else { return nil }
            case "p", "t":
                elementos += 1
                guard elementos <= 20_000,
                      a.analizarElemento(t) else { return nil }
            default:
                return nil
            }
        }
        return a.terminar()
    }

    // MARK: Dónde se sienta un plano

    /// La matriz 3×3 (orden de `android.graphics.Matrix`)
    /// que pone las coordenadas del plano en la vista de
    /// 520×360 con una inclinación: el plano en el
    /// espacio, el dibujo girado sobre su centro (y oy,
    /// z oz) con lo de arriba hacia el espectador y
    /// visto desde `ojo` frente al centro.
    static func matriz(_ d: Dibujo, _ p: Plano,
                       inclinacion: Float) -> [Float] {
        let th = Double(inclinacion) * .pi / 180
        var oy: Double, oz: Double, ey: Double, ez: Double
        switch p.tipo {
        case arriba:   // tumbado: su y corre hacia atrás
            oy = Double(p.en); oz = 0; ey = 0; ez = -1
        case tapa:
            let a = Double(p.angulo) * .pi / 180
            oy = Double(p.en) - Double(p.altura) * cos(a)
            oz = Double(p.z) - Double(p.altura) * sin(a)
            ey = cos(a); ez = sin(a)
        case bisagra:  // girada atrás: mira al espectador
            oy = Double(p.en) - Double(p.en) * cos(th)
            oz = Double(p.z) - Double(p.en) * sin(th)
            ey = cos(th); ez = sin(th)
        default:
            oy = 0; oz = Double(p.z); ey = 1; ez = 0
        }
        if p.hunde { oy += Double(hundido(d, inclinacion)) }
        // Giro de -inclinación sobre el eje x por (oy, oz)
        let c = cos(-th), s = sin(-th)
        let y0 = oy - Double(d.oy), z0 = oz - Double(d.oz)
        let wy0 = Double(d.oy) + y0 * c - z0 * s
        let wz0 = Double(d.oz) + y0 * s + z0 * c
        let wyy = ey * c - ez * s, wzy = ey * s + ez * c
        // Visto desde el ojo: sx = (ojo·x − 260·z)/(ojo − z)
        let e = Double(ojo), w = Double(anchoVista)
        let h = Double(altoVista)
        return [
            1, Float(-w / 2 * wzy / e), Float(-w / 2 * wz0 / e),
            0, Float((e * wyy - h / 2 * wzy) / e),
            Float((e * wy0 - h / 2 * wz0) / e),
            0, Float(-wzy / e), Float((e - wz0) / e),
        ]
    }

    /// Cuánto ha bajado el botón trasero grande: nada de
    /// frente, todo su hundimiento desde 30°, en paso.
    static func hundido(_ d: Dibujo,
                        _ inclinacion: Float) -> Float {
        d.hundimiento * max(0, min(1, inclinacion / 30))
    }

    /// Dónde se sienta el centro de la sombra del suelo
    /// bajo el dibujo, y su semiancho.
    static func sueloY(_ d: Dibujo,
                       _ inclinacion: Float) -> Float {
        let th = Double(inclinacion) * .pi / 180
        return Float(Double(d.oy)
            + (Double(d.fondo) - Double(d.oy)) * cos(th)
            - Double(d.oz) * sin(th) + 6)
    }
    static func sueloRx(_ inclinacion: Float) -> Float {
        240 - inclinacion
    }

    // MARK: Qué muestran las partes vivas

    /// La entrada mostrada y lo que hace de los nombres
    /// vivos del dibujo (`PadArt.Live`).
    struct Vivo {
        var encendido = [Bool](repeating: false,
                               count: ArteMandos.partes.count)
        var lx: Float = 0, ly: Float = 0
        var rx: Float = 0, ry: Float = 0
        var lt: Float = 0, rt: Float = 0
        var ps = false        // formas PlayStation en la cara
        var lidO: Float = 1
        var hundimiento: Float = 0  // el de la inclinación
        var onda: Float = 1         // brillo del pulso
        private var pulsoParte = -1, pulsoDir = -1
        private var pulsoExacto = false

        /// La parte buscada («north», «zl», «ls»,
        /// «ls-right»); nil o vacío, ninguna.
        mutating func pulsar(_ p: String?) {
            pulsoParte = -1; pulsoDir = -1
            pulsoExacto = false
            guard let p, !p.isEmpty else { return }
            let guion = p.firstIndex(of: "-")
            pulsoParte = ArteMandos.parte(
                guion.map { String(p[..<$0]) } ?? p)
            pulsoExacto = guion == nil
            if let guion, guion > p.startIndex {
                let dirs = ["up", "down", "left", "right"]
                pulsoDir = dirs.firstIndex(
                    of: String(p[p.index(after: guion)...]))
                    ?? -1
            }
        }

        func pulsando() -> Bool { pulsoParte >= 0 }

        /// Un botón de hombro mantenido, tirado o
        /// buscado: el dibujo se inclina a 25°.
        func hombro() -> Bool {
            encendido[ArteMandos.parteL] || encendido[ArteMandos.parteR]
                || encendido[ArteMandos.parteZL] || encendido[ArteMandos.parteZR]
                || lt > 0.1 || rt > 0.1
                || pulsoExacto && (pulsoParte == ArteMandos.parteL
                    || pulsoParte == ArteMandos.parteR
                    || pulsoParte == ArteMandos.parteZL
                    || pulsoParte == ArteMandos.parteZR)
        }

        private func gatillo(_ n: Int) -> Float {
            max(encendido[n] ? 1 : 0,
                max(0, min(1, n == ArteMandos.parteZL ? lt : rt)))
        }
        private static func acotar(_ v: Float) -> Float {
            max(-1, min(1, v))
        }

        /// Un número vivo (opacidad, movimiento, altura
        /// de relleno) por su referencia.
        func numero(_ ref: Int, _ d: Dibujo) -> Float {
            let i = ref & 0xFFFF
            switch ref >> 16 {
            case 5:   // g: el resplandor de lo buscado
                return (i == ArteMandos.parteLS || i == ArteMandos.parteRS
                    ? pulsoParte == i
                    : pulsoExacto && pulsoParte == i) ? 1 : 0
            case 6:   // p: lo pulsado se hunde
                return i < ArteMandos.conteoVivo && encendido[i] ? 1.4 : 0
            case 7:   // a: la flecha del paso de stick
                return pulsoParte
                    == (i >> 2 == 0 ? ArteMandos.parteLS : ArteMandos.parteRS)
                    && pulsoDir == (i & 3) ? 1 : 0
            case 8:   // m: la tapa del stick se mueve
                let st = i >> 2 == 0 ? ArteMandos.parteLS : ArteMandos.parteRS
                let x = Self.acotar(st == ArteMandos.parteLS ? lx : rx)
                let y = Self.acotar(st == ArteMandos.parteLS ? ly : ry)
                switch i & 3 {
                case 0: return x * 6
                case 1: return y * 6
                    + (encendido[st] ? 1.5 : 0)
                case 2: return min(1, hypotf(x, y))
                default: return encendido[st] ? 0 : 1
                }
            case 9:   // tr: el frente del gatillo se llena
                let n = (i & 8) == 0 ? ArteMandos.parteZL : ArteMandos.parteZR
                // Ambos saltan lo que se hundió de la vista.
                let v = gatillo(n), cara = 16 - hundimiento
                let recorrido = (cara + 30) * v
                let sube = min(cara, recorrido)
                let y0 = d.gatillos[n == ArteMandos.parteZL ? 0 : 2]
                let y1 = d.gatillos[n == ArteMandos.parteZL ? 1 : 3]
                    - hundimiento
                switch i & 7 {
                case 0: return 60 - hundimiento - sube
                case 1: return v > 0
                    ? sube + 12 + hundimiento : 0
                case 2: return max(0, recorrido - cara)
                case 3: return y1 - (y1 - y0) * v
                default: return (y1 - y0) * v
                }
            case 10:  // k: la etiqueta L2 del Thor sube
                return i == 1 ? 54 - 0.55 * hundimiento : lidO
            case 11:  // ps
                return ps ? 1 : 0
            case 12:  // an: la onda del pulso
                return onda
            default:
                return 1
            }
        }

        /// Una pintura viva: la clave de color del tema
        /// a usar, o `ArteMandos.sinLuz` para el degradado propio.
        func pintura(_ ref: Int, _ d: Dibujo,
                     _ arte: ArteMandos) -> Int {
            let i = ref & 0xFFFF
            switch ref >> 16 {
            case 1:   // f
                if i == ArteMandos.parteLT || i == ArteMandos.parteRT {
                    return encendido[i == ArteMandos.parteLT
                        ? ArteMandos.parteL : ArteMandos.parteR]
                        ? arte.claveSegura("lit")
                        : arte.claveSegura("l1top")
                }
                if i < ArteMandos.conteoVivo, encendido[i] {
                    return arte.claveSegura("lit")
                }
                if i == ArteMandos.parteLS || i == ArteMandos.parteRS { return ArteMandos.sinLuz }
                if i == ArteMandos.parteL || i == ArteMandos.parteR {
                    return d.nombre == "thor"
                        ? arte.claveSegura("l1front") : ArteMandos.sinLuz
                }
                return arte.claveSegura(
                    i == ArteMandos.parteAyn ? "chin1" : "dim")
            case 2:   // s
                if i < ArteMandos.conteoVivo, encendido[i] {
                    return arte.claveSegura("litEdge")
                }
                return i != ArteMandos.parteLS && i != ArteMandos.parteRS
                    && pulsoExacto && pulsoParte == i
                    ? arte.claveSegura("lit")
                    : arte.claveSegura("dimEdge")
            case 3:   // t
                if i == ArteMandos.parteZL || i == ArteMandos.parteZR {
                    return gatillo(i) > 0.3
                        ? arte.claveSegura("onLit")
                        : arte.claveSegura("ink")
                }
                return i < ArteMandos.conteoVivo && encendido[i]
                    ? arte.claveSegura("onLit")
                    : arte.claveSegura("ink")
            case 4:   // fs: las rebanadas tras el gatillo
                let n = i >> 2, s = i & 3
                let encendida = n == ArteMandos.parteL || n == ArteMandos.parteR
                    ? encendido[n]
                    : gatillo(n) > Float(s) / 4
                return encendida
                    ? arte.claveSegura("litSide")
                    : arte.claveSegura(s == 1 ? "side1" : "side2")
            default:
                return arte.claveSegura("dim")
            }
        }
    }

    /// El degradado que usa un relleno vivo sin encender
    /// en este dibujo; -1 para un color llano.
    func degradadoSinLuz(_ ref: Int, _ d: Dibujo) -> Int {
        let i = ref & 0xFFFF
        guard ref >> 16 == 1 else { return -1 }
        if i == parteLS || i == parteRS {
            return nombresDegradado.firstIndex(of: "cap") ?? -1
        }
        if (i == parteL || i == parteR), d.nombre != "thor" {
            return nombresDegradado.firstIndex(of: "paddle")
                ?? -1
        }
        return -1
    }

    // MARK: El tema de la app

    /// Noche (mando negro) sobre fondo oscuro, día
    /// (blanco) sobre claro, por el fondo del tema.
    static func esNoche(fondo: UInt32) -> Bool {
        0.299 * Double(fondo >> 16 & 0xFF)
            + 0.587 * Double(fondo >> 8 & 0xFF)
            + 0.114 * Double(fondo & 0xFF) < 128
    }

    /// Los colores para un tema de la app: los del mando
    /// del asset y la luz del amarillo del tema (el
    /// primario de noche, el profundo de día), su borde,
    /// sus lados y su resplandor hechos de ese amarillo.
    func paleta(noche: Bool, primario: UInt32,
                primarioProfundo: UInt32,
                sobrePrimario: UInt32) -> [UInt32] {
        var c = colores[noche ? 0 : 1]
        let y = (noche ? primario : primarioProfundo)
            | 0xFF00_0000
        c[claveSegura("lit")] = y
        c[claveSegura("litEdge")] = noche
            ? Self.mezclar(y, 0xFFFF_FFFF, 0.38)
            : Self.mezclar(y, 0xFF00_0000, 0.24)
        c[claveSegura("litSide")] = Self.mezclar(
            y, 0xFF00_0000, noche ? 0.3 : 0.175)
        c[claveSegura("glow")] = (y & 0x00FF_FFFF)
            | UInt32((255 * (noche ? 0.34 : 0.36)).rounded())
                << 24
        c[claveSegura("onLit")] = sobrePrimario
        return c
    }

    private static func mezclar(_ a: UInt32, _ b: UInt32,
                                _ t: Float) -> UInt32 {
        func canal(_ desplaza: UInt32) -> UInt32 {
            // Math.round de Java: floor(x + 0,5).
            let v = Float(a >> desplaza & 0xFF) * (1 - t)
                + Float(b >> desplaza & 0xFF) * t
            return UInt32((v + 0.5).rounded(.down))
                << desplaza
        }
        return 0xFF00_0000 | canal(16) | canal(8) | canal(0)
    }

    // MARK: Qué dibujo y etiquetas le tocan a un mando

    /// El dibujo para una clase de mando (`PadArt.kind`
    /// por nombre de `PadKind`); lo portátil sin Thor
    /// —en iOS no hay Thor— cae al genérico.
    static func dibujo(para clase: String) -> String {
        switch clase {
        case "xbox_360", "xbox_one", "xbox_series", "xbox":
            return "xbox"
        case "ps4", "ps5", "ps": return "ps"
        case "switch_pro", "wiiu_pro", "pro": return "pro"
        case "joycon": return "joycon"
        case "thor": return "thor"
        default: return "generic"
        }
    }

    /// Las etiquetas para una disposición (`PadSetup`:
    /// 1 Xbox, 2 Nintendo, 3 PlayStation, otro ninguna);
    /// el Thor lleva sus nombres en sus botones Nintendo.
    static func nombreEtiquetas(disposicion: Int,
                          dibujo: String) -> String {
        switch disposicion {
        case 1: return "xbox"
        case 2: return dibujo == "thor" ? "thor" : "nintendo"
        case 3: return "ps"
        default: return "none"
        }
    }
}

/// El análisis en curso, con el estado que el original
/// lleva en campos: las claves de color se registran en
/// orden de aparición (temas, degradados y pinturas) y
/// los temas se resuelven al final, cuando ya se conocen
/// todas. Cada método devuelve false donde Java lanzaría.
private final class AnalizadorArte {
    private var clavesColor: [String] = []
    private var temas: [[String]] = []
    private var nombresDegradado: [String] = []
    private var degradados: [ArteMandos.Degradado] = []
    private var etiquetas: [String: [String]] = [:]
    private var dibujos: [String: ArteMandos.Dibujo] = [:]
    private var dibujoActual: ArteMandos.Dibujo?
    private var planoActual: ArteMandos.Plano?

    private func clave(_ k: String) -> Int {
        if let i = clavesColor.firstIndex(of: k) { return i }
        clavesColor.append(k)
        return clavesColor.count - 1
    }

    /// Float.parseFloat del asset: decimales con sufijo
    /// f/d opcional; NaN/Infinity no son coordenadas de
    /// este arte y se rechazan (allí dibujarían basura).
    private func numero(_ s: String) -> Float? {
        var t = s
        if let ultimo = t.last, "fFdD".contains(ultimo),
           t.count > 1 {
            t = String(t.dropLast())
        }
        guard let v = Float(t), v.isFinite else { return nil }
        return v
    }

    private func campos(_ t: [String],
                        desde: Int) -> [String: String]? {
        var m: [String: String] = [:]
        for i in desde..<t.count {
            guard let eq = t[i].firstIndex(of: "="),
                  eq > t[i].startIndex else { return nil }
            m[String(t[i][..<eq])] =
                String(t[i][t[i].index(after: eq)...])
        }
        return m
    }

    func analizarTema(_ t: [String]) -> Bool {
        for i in 2..<t.count {
            guard let eq = t[i].firstIndex(of: "="),
                  eq > t[i].startIndex else { return false }
            _ = clave(String(t[i][..<eq]))
        }
        temas.append(t)
        return true
    }

    func analizarDegradado(_ t: [String]) -> Bool {
        guard t.count > 2 else { return false }
        let radial = t[2] == "rad"
        let n = radial ? 3 : 4
        guard t.count >= 3 + n else { return false }
        var geo: [Float] = []
        for i in 0..<n {
            guard let v = numero(t[3 + i]) else { return false }
            geo.append(v)
        }
        var desplazamientos: [Float] = [], alfas: [Float] = []
        var claves: [Int] = []
        for i in (3 + n)..<t.count {
            let s = t[i].split(separator: ":",
                               omittingEmptySubsequences: false)
            guard s.count == 3,
                  let d = numero(String(s[0])),
                  let a = numero(String(s[2]))
            else { return false }
            desplazamientos.append(d)
            claves.append(clave(String(s[1])))
            alfas.append(a)
        }
        nombresDegradado.append(t[1])
        degradados.append(.init(
            radial: radial, geo: geo,
            desplazamientos: desplazamientos,
            alfas: alfas, claves: claves))
        return true
    }

    func analizarEtiquetas(_ t: [String]) -> Bool {
        var l = [String](repeating: "",
                         count: ArteMandos.partes.count)
        for i in 2..<t.count {
            guard let eq = t[i].firstIndex(of: "=") else {
                return false
            }
            let parte = ArteMandos.parte(String(t[i][..<eq]))
            guard parte >= 0 else { return false }
            let v = String(t[i][t[i].index(after: eq)...])
            l[parte] = v == "-" ? "" : v
        }
        etiquetas[t[1]] = l
        return true
    }

    func analizarDibujo(_ t: [String]) -> Bool {
        guard let f = campos(t, desde: 2),
              let oy = f["oy"].flatMap(numero),
              let oz = f["oz"].flatMap(numero),
              let fondo = f["bottom"].flatMap(numero)
        else { return false }
        let d = ArteMandos.Dibujo(nombre: t[1], oy: oy,
                                  oz: oz, fondo: fondo)
        if let hundimiento = f["sink"] {
            guard let v = numero(hundimiento) else {
                return false
            }
            d.hundimiento = v
        }
        if let trig = f["trig"] {
            for s in trig.split(separator: ",") {
                let v = s.split(separator: ":",
                                omittingEmptySubsequences: false)
                guard v.count == 3,
                      let arriba = numero(String(v[1])),
                      let abajo = numero(String(v[2]))
                else { return false }
                let o = v[0] == "zl" ? 0 : 2
                d.gatillos[o] = arriba
                d.gatillos[o + 1] = abajo
            }
        }
        dibujos[d.nombre] = d
        dibujoActual = d
        planoActual = nil
        return true
    }

    func analizarPlano(_ t: [String]) -> Bool {
        guard let d = dibujoActual, t.count > 2,
              let en = numero(t[2]) else { return false }
        let p: ArteMandos.Plano
        switch t[1] {
        case "front":
            p = .init(tipo: ArteMandos.frente, en: en,
                      z: en, angulo: 0, altura: 0)
        case "top":
            p = .init(tipo: ArteMandos.arriba, en: en,
                      z: 0, angulo: 0, altura: 0)
        case "lid":
            guard t.count > 5, let z = numero(t[3]),
                  let angulo = numero(t[4]),
                  let altura = numero(t[5]) else { return false }
            p = .init(tipo: ArteMandos.tapa, en: en, z: z,
                      angulo: angulo, altura: altura)
        case "hinge":
            guard t.count > 3, let z = numero(t[3])
            else { return false }
            p = .init(tipo: ArteMandos.bisagra, en: en,
                      z: z, angulo: 0, altura: 0)
        default:
            return false
        }
        p.hunde = t.last == "sink"
        d.planos.append(p)
        planoActual = p
        return true
    }

    func analizarElemento(_ t: [String]) -> Bool {
        guard let plano = planoActual else { return false }
        var e = ArteMandos.Elemento()
        e.texto = t[0] == "t"
        for i in 1..<t.count {
            guard let eq = t[i].firstIndex(of: "="),
                  eq > t[i].startIndex else { return false }
            let k = String(t[i][..<eq])
            let v = String(t[i][t[i].index(after: eq)...])
            switch k {
            case "f":
                guard let p = pintura(v) else { return false }
                e.rellenoTipo = p.0; e.relleno = p.1
            case "s":
                guard let p = pintura(v) else { return false }
                e.trazoTipo = p.0; e.trazo = p.1
            case "w":
                guard let n = numero(v) else { return false }
                e.ancho = n
            case "j":
                guard let c = v.first else { return false }
                e.union = c
            case "c":
                guard let c = v.first else { return false }
                e.extremo = c
            case "dash":
                var guiones: [Float] = []
                for s in v.split(separator: ",",
                                 omittingEmptySubsequences: false) {
                    guard let n = numero(String(s))
                    else { return false }
                    guiones.append(n)
                }
                e.guiones = guiones
            case "o":
                guard let n = numero(v) else { return false }
                e.alfa = n
            case "op":
                var ops: [Int] = []
                for s in v.split(separator: "+",
                                 omittingEmptySubsequences: false) {
                    guard let r = referencia(String(s))
                    else { return false }
                    ops.append(r)
                }
                e.ops = ops
            case "mv":
                let m = v.split(separator: ",",
                                omittingEmptySubsequences: false)
                guard m.count == 2 else { return false }
                if m[0] != "0" {
                    guard let r = referencia(String(m[0]))
                    else { return false }
                    e.mvx = r
                }
                if m[1] != "0" {
                    guard let r = referencia(String(m[1]))
                    else { return false }
                    e.mvy = r
                }
            case "cr":
                let c = v.split(separator: ",",
                                omittingEmptySubsequences: false)
                guard c.count == 4 else { return false }
                var cr: [Float] = [0, 0, 0, 0]
                var crRef: [Int] = [0, 0, 0, 0]
                for j in 0..<4 {
                    if c[j].contains(":") {
                        guard let r = referencia(String(c[j]))
                        else { return false }
                        crRef[j] = r
                    } else {
                        guard let n = numero(String(c[j]))
                        else { return false }
                        cr[j] = n
                    }
                }
                e.cr = cr; e.crRef = crRef
            case "bb":
                let b = v.split(separator: ",",
                                omittingEmptySubsequences: false)
                guard b.count == 4 else { return false }
                var bb: [Float] = []
                for s in b {
                    guard let n = numero(String(s))
                    else { return false }
                    bb.append(n)
                }
                e.bb = bb
            case "d":
                guard camino(&e, v) else { return false }
            case "x":
                guard let n = numero(v) else { return false }
                e.x = n
            case "y":
                if v.contains(":") {
                    guard let r = referencia(v) else {
                        return false
                    }
                    e.yRef = r
                } else {
                    guard let n = numero(v) else { return false }
                    e.y = n
                }
            case "size":
                guard let n = numero(v) else { return false }
                e.tamano = n
            case "weight":
                break   // toda etiqueta es negrita
            case "text":
                let parte = ArteMandos.parte(v)
                guard parte >= 0 else { return false }
                e.etiqueta = parte
            default:
                return false
            }
        }
        plano.elementos.append(e)
        return true
    }

    /// Una pintura: tipo y valor, como el long del
    /// original partido en dos.
    private func pintura(_ v: String) -> (Int, Int)? {
        guard let c = v.firstIndex(of: ":") else { return nil }
        let a = String(v[..<c])
        let b = String(v[v.index(after: c)...])
        switch a {
        case "c":
            return (ArteMandos.color, clave(b))
        case "u":
            guard let g = nombresDegradado.firstIndex(of: b)
            else { return nil }
            return (ArteMandos.degradado, g)
        case "#":
            guard let argb = UInt32(b, radix: 16) else {
                return nil
            }
            return (ArteMandos.argb, Int(Int32(bitPattern: argb)))
        default:
            guard let r = referencia(v) else { return nil }
            return (ArteMandos.viva, r)
        }
    }

    /// Un nombre vivo («g:north», «m:lsx», «tr:zlpy»,
    /// «an») como tabla << 16 | índice.
    private func referencia(_ v: String) -> Int? {
        if v == "an" { return 12 << 16 }
        guard let c = v.firstIndex(of: ":") else { return nil }
        let tabla = String(v[..<c])
        let n = String(v[v.index(after: c)...])
        func parte(_ nombre: String) -> Int? {
            let i = ArteMandos.parte(nombre)
            return i >= 0 ? i : nil
        }
        switch tabla {
        case "f": return parte(n).map { 1 << 16 | $0 }
        case "s": return parte(n).map { 2 << 16 | $0 }
        case "t": return parte(n).map { 3 << 16 | $0 }
        case "g": return parte(n).map { 5 << 16 | $0 }
        case "p": return parte(n).map { 6 << 16 | $0 }
        case "fs":
            guard n.count > 1, let digito = n.last,
                  "0123456789".contains(digito),
                  let d = digito.wholeNumberValue,
                  let p = parte(String(n.dropLast()))
            else { return nil }
            return 4 << 16 | p << 2 | d
        case "a", "m":
            guard n.count == 3, let stick = stick(n),
                  let ultimo = n.last,
                  let dir = Array(tabla == "a" ? "udlr" : "xyod")
                      .firstIndex(of: ultimo)
            else { return nil }
            return (tabla == "a" ? 7 : 8) << 16
                | stick << 2 | dir
        case "tr":
            guard n.count > 2 else { return nil }
            let sufijos = ["y", "h", "t", "py", "ph"]
            guard let x = sufijos.firstIndex(
                      of: String(n.dropFirst(2)))
            else { return nil }
            return 9 << 16 | (n.hasPrefix("zl") ? 0 : 8) | x
        case "k":
            if n == "lidO" { return 10 << 16 }
            if n == "l2y" { return 10 << 16 | 1 }
            return nil
        case "ps":
            return n == "on" ? 11 << 16 : nil
        default:
            return nil
        }
    }

    private func stick(_ n: String) -> Int? {
        if n.hasPrefix("ls") { return 0 }
        if n.hasPrefix("rs") { return 1 }
        return nil
    }

    private func camino(_ e: inout ArteMandos.Elemento,
                        _ d: String) -> Bool {
        let caracteres = Array(d)
        var i = 0
        while i < caracteres.count {
            let ch = caracteres[i]
            if "MLCZ".contains(ch) {
                e.verbos.append(ch)
                i += 1
                continue
            }
            var j = i
            while j < caracteres.count, caracteres[j] != ",",
                  !"MLCZ".contains(caracteres[j]) {
                j += 1
            }
            guard j > i,
                  let n = numero(String(caracteres[i..<j])),
                  e.puntos.count <= 100_000
            else { return false }
            e.puntos.append(n)
            i = j < caracteres.count && caracteres[j] == ","
                ? j + 1 : j
        }
        return true
    }

    func terminar() -> ArteMandos? {
        // Las claves se conocen al leer todo; ambos temas
        // traen las mismas.
        var noche: [UInt32]?, dia: [UInt32]?
        for t in temas {
            var c = [UInt32](repeating: 0,
                             count: clavesColor.count)
            for i in 2..<t.count {
                guard let eq = t[i].firstIndex(of: "=")
                else { return nil }
                let k = clavesColor.firstIndex(
                    of: String(t[i][..<eq]))
                if let k {
                    guard let argb = UInt32(
                        t[i][t[i].index(after: eq)...],
                        radix: 16) else { return nil }
                    c[k] = argb
                }
            }
            if t[1] == "day" { dia = c } else { noche = c }
        }
        guard let noche, let dia else { return nil }
        for nombre in ArteMandos.dibujosConocidos
        where dibujos[nombre] == nil {
            return nil
        }
        // ready(): las claves de las partes vivas y los
        // degradados sin luz deben existir o no hay arte.
        for necesaria in ["lit", "litEdge", "litSide",
                          "side1", "side2", "dim", "dimEdge",
                          "onLit", "ink", "l1top", "l1front",
                          "chin1", "floor", "glow"]
        where !clavesColor.contains(necesaria) {
            return nil
        }
        for necesario in ["cap", "paddle"]
        where !nombresDegradado.contains(necesario) {
            return nil
        }
        return ArteMandos(
            clavesColor: clavesColor,
            colores: [noche, dia],
            nombresDegradado: nombresDegradado,
            degradados: degradados,
            etiquetas: etiquetas,
            dibujos: dibujos)
    }
}
