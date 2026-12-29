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

    /// Lista tolerante por elemento: una fila rota (un
    /// número donde va un juego, una variante sin etiqueta)
    /// tumbaba la lista entera —la biblioteca guardada o
    /// el catálogo completo— y no solo esa fila (r29).
    func decodeListaTolerante<T: Decodable>(
        _ elemento: T.Type, forKey key: Key) -> [T] {
        decodeTolerante(ListaTolerante<T>.self,
                        forKey: key)?.elementos ?? []
    }

    /// Diccionario tolerante por valor: un valor de otro
    /// tipo (interruptores guardados tocados) vaciaba el
    /// diccionario entero, no solo esa clave (r38 nombrado).
    func decodeDiccionarioTolerante(
        forKey key: Key) -> [String: String] {
        let crudo = decodeTolerante(
            [String: ValorTolerante<String>].self,
            forKey: key) ?? [:]
        var salida: [String: String] = [:]
        for (clave, valor) in crudo {
            if let valor = valor.valor { salida[clave] = valor }
        }
        return salida
    }
}

struct ValorTolerante<T: Decodable>: Decodable {
    var valor: T?
    init(from decoder: Decoder) throws {
        valor = try? T(from: decoder)
    }
}

struct ListaTolerante<T: Decodable>: Decodable {
    var elementos: [T] = []

    private struct Elemento: Decodable {
        var valor: T?
        init(from decoder: Decoder) throws {
            valor = try? T(from: decoder)
        }
    }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        // Tope de filas EXAMINADAS, no solo guardadas:
        // millones de filas rotas mínimas se recorrían
        // enteras aunque ninguna entrara (r38 nombrado).
        var examinadas = 0
        while !c.isAtEnd, examinadas < 100_000 {
            examinadas += 1
            let elemento = try c.decode(Elemento.self)
            if let valor = elemento.valor {
                elementos.append(valor)
            }
        }
    }
}

extension URL {
    /// Los datos del archivo solo si no pasa del tope,
    /// comprobando el tamaño en disco ANTES de cargarlo
    /// entero en memoria: elegir por error un archivo de
    /// gigabytes para una foto o un kit no debe tumbar la
    /// app por memoria (LiveContainer) antes de rechazarlo.
    func datosSiNoPasaDe(_ maximo: Int) -> Data? {
        // Solo archivo regular y lectura por trozos hasta el
        // tope: mirar el tamaño y luego Data(contentsOf:)
        // dejaba pasar un FIFO (tamaño 0, lectura que bloquea
        // para siempre) y un archivo que crece entre la
        // comprobación y la carga (se cargaba entero).
        guard maximo >= 0,
              (try? resourceValues(
                  forKeys: [.isRegularFileKey]))?.isRegularFile
                  == true,
              let lector = try? FileHandle(forReadingFrom: self)
        else { return nil }
        defer { try? lector.close() }
        var datos = Data()
        do {
            while true {
                // Un byte más distingue el límite exacto de un
                // archivo demasiado grande sin sumar 1 a Int.max.
                let quedan = maximo - datos.count
                let pedido = min(quedan, (1 << 20) - 1) + 1
                guard let trozo = try lector.read(upToCount: pedido),
                      !trozo.isEmpty else { return datos }
                guard trozo.count <= quedan else { return nil }
                datos.append(trozo)
            }
        } catch {
            // Un error del proveedor después de leer un bloque
            // no es fin de archivo. Descarta también el prefijo.
            return nil
        }
    }
}

/// Un valor guardado de picker, ya dentro de sus opciones:
/// fuera de la lista el picker se quedaba en blanco y el
/// valor crudo viajaba al motor.
/// Ruta relativa guardada, solo si de verdad es relativa y
/// no sale de su carpeta: sin «..» ni «.», sin barra inicial
/// ni invertida y sin caracteres de control. Si no, vacía.
func rutaRelativaSegura(_ ruta: String) -> String {
    guard !ruta.isEmpty, !ruta.hasPrefix("/"),
          !ruta.contains("\\"),
          ruta.unicodeScalars.allSatisfy({
              !CharacterSet.controlCharacters.contains($0)
          }),
          !ruta.split(separator: "/", omittingEmptySubsequences: false)
              .contains(where: { $0 == ".." || $0 == "." || $0.isEmpty })
    else { return "" }
    return ruta
}

/// Texto de un buffer C rellenado por el puente: hasta el
/// primer cero DENTRO del buffer. String(cString:) leía
/// fuera del array si el C lo llenaba sin terminador.
func textoDeBufferC(_ buffer: [CChar]) -> String {
    let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
    return String(decoding: bytes, as: UTF8.self)
}

/// Texto guardado/importado con tope de bytes UTF-8: una
/// sola cadena de decenas de MiB dentro del JSON de estado
/// se pintaba, se buscaba y se re-codificaba en cada
/// guardado. Los topes de quien llama van muy por encima
/// de cualquier valor real de ese campo.
func textoAcotado(_ texto: String, maximo: Int) -> String {
    guard maximo > 0 else { return "" }
    guard texto.utf8.count > maximo else { return texto }
    // Los editores comprueban bytes, pero prefix(n) contaba
    // caracteres. Un solo carácter puede tener miles de marcas
    // combinadas. Cortar siempre antes del carácter completo.
    var quedan = maximo
    return String(texto.prefix { caracter in
        let bytes = caracter.utf8.count
        guard bytes <= quedan else { return false }
        quedan -= bytes
        return true
    })
}

/// Texto externo para un aviso/error: acotado por
/// bytes y sin invisibles/bidi/controles, que si no
/// un nombre de MiB o con U+202E se pintaba entero o
/// disfrazado en el mensaje (r54).
func textoSeguroAcotado(_ texto: String,
                        maximo: Int) -> String {
    ModsYTrucosAplicados.nombreVisibleSeguro(
        textoAcotado(texto, maximo: maximo))
}

/// Fecha guardada sin futuro: con el reloj adelantado
/// y luego corregido, un ultimoJugado/fechaAnadido
/// futuro ganaba siempre el orden y «Continuar» y
/// «última vez» decía hoy (r74).
func fechaAcotada(_ fecha: Date?) -> Date? {
    fecha.map { min($0, Date()) }
}

func textoAcotado(_ texto: String?, maximo: Int) -> String? {
    texto.map { textoAcotado($0, maximo: maximo) }
}

/// Mayúsculas/minúsculas solo ASCII, para identidad y
/// marcadores de máquina (title ID, «.pnk», «:base/»):
/// `uppercased()` expande ligaduras («ﬀ»→«FF» fabricaba
/// el prefijo de un kit de otro juego y desregistraba el
/// suyo al instalar el del feed), `lowercased()` baja el
/// signo Kelvin a «k» («.pnK» pasaba por kit .pnk) y la
/// búsqueda `caseInsensitive` de NSString pliega «ſ» a
/// «s» («:baſe/» cortaba la ruta como marcador de
/// montaje). Donde el original también sube primero
/// (claves games del .pnc, usos amiibo) se deja
/// `uppercased()` tal cual, por paridad (r53).
func mayusculasASCII(_ texto: String) -> String {
    var vista = String.UnicodeScalarView()
    for escalar in texto.unicodeScalars {
        if (97...122).contains(escalar.value),
           let mayuscula = UnicodeScalar(escalar.value - 32) {
            vista.append(mayuscula)
        } else {
            vista.append(escalar)
        }
    }
    return String(vista)
}

/// Plegado de APFS (ſ→s, ß→ss, K→k), para identidad de
/// carpetas: `lowercased()` dejaba «importadaſ» e
/// «importadas» como distintas siendo la misma (r56).
func plegadoAPFS(_ texto: String) -> String {
    texto.folding(options: [.caseInsensitive], locale: nil)
        .precomposedStringWithCanonicalMapping
}

func minusculasASCII(_ texto: String) -> String {
    var vista = String.UnicodeScalarView()
    for escalar in texto.unicodeScalars {
        if (65...90).contains(escalar.value),
           let minuscula = UnicodeScalar(escalar.value + 32) {
            vista.append(minuscula)
        } else {
            vista.append(escalar)
        }
    }
    return String(vista)
}

/// Id desde su nombre de archivo en base64 seguro para
/// URL, solo si es la codificación canónica: los bits de
/// relleno del último carácter no se comprueban al
/// decodificar y «QR.img»/«QS.img»/«QT.img» decodifican
/// el mismo id que «QQ.img», así que un archivo plantado
/// con la forma no canónica pisaba la carátula/foto real
/// según el orden de nombres al cargar (r53).
func idDesdeNombreBase64(_ codificado: String) -> String? {
    var base64 = codificado
        .replacingOccurrences(of: "-", with: "+")
        .replacingOccurrences(of: "_", with: "/")
    while base64.count % 4 != 0 { base64 += "=" }
    guard let datos = Data(base64Encoded: base64),
          let id = String(data: datos, encoding: .utf8),
          datos.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
            == codificado
    else { return nil }
    return id
}

/// Primera aparición de un marcador ASCII sin distinguir
/// mayúsculas ASCII: el plegado conserva escalares y
/// longitudes UTF-16, así que el rango de la copia vale
/// en el original.
func rangoMarcadorASCII(_ marcador: String,
                        en texto: String) -> Range<String.Index>? {
    let plegado = minusculasASCII(texto)
    guard let rango = plegado.range(
        of: minusculasASCII(marcador)) else { return nil }
    return Range(NSRange(rango, in: plegado), in: texto)
}

/// Bookmark guardado con tope: uno real ocupa KiB; uno de
/// MiB no resuelve y viajaba entero en cada guardado.
func bookmarkAcotado(_ datos: Data?) -> Data? {
    guard let datos, datos.count <= 1 << 20 else { return nil }
    return datos
}

/// Diccionario guardado con tope de filas y de clave/valor
/// (interruptores: el catálogo real tiene 662 claves).
/// Orden determinista al recortar, como EstadoSuperficie.
func diccionarioAcotado(_ dict: [String: String],
                        maximoFilas: Int = 4096,
                        prioritarias: Set<String> = [])
    -> [String: String] {
    // Filtrar antes de recortar y las claves reales
    // primero, como envTxt (r31): miles de claves basura
    // tempranas o de más de 128 bytes (estado editado o
    // importado) empujaban fuera interruptores reales
    // fijados, y al guardar se perdían para siempre (r32).
    // No recortar una clave hasta convertirla en otra ya
    // válida.
    let claves = dict.keys
        .filter { !$0.isEmpty && $0.utf8.count <= 128 }
        .sorted {
            let pa = prioritarias.contains($0) ? 0 : 1
            let pb = prioritarias.contains($1) ? 0 : 1
            return pa != pb ? pa < pb : antesUTF16($0, $1)
        }
        .prefix(maximoFilas)
    var salida: [String: String] = [:]
    for clave in claves {
        salida[clave] = textoAcotado(dict[clave] ?? "", maximo: 4096)
    }
    return salida
}

/// Hijos directos examinados con tope, sin asignar ni
/// ordenar todos: contentsOfDirectory(...).prefix(n)
/// cargaba millones de hijos antes del corte. Devuelve
/// nil ante errores de lectura. El indicador de truncado
/// distingue un listado limitado de uno completo.
func hijosSuperficiales(
    _ url: URL, maximo: Int, saltarOcultos: Bool = false
) -> (hijos: [URL], truncado: Bool)? {
    guard maximo >= 0,
          (try? url.resourceValues(forKeys: [.isDirectoryKey]))?
              .isDirectory == true else { return nil }
    var opciones: FileManager.DirectoryEnumerationOptions = [
        .skipsSubdirectoryDescendants]
    if saltarOcultos { opciones.insert(.skipsHiddenFiles) }
    var lecturaIncompleta = false
    guard let enumerador = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: nil,
        options: opciones, errorHandler: { _, _ in
            lecturaIncompleta = true
            return false
        }) else { return nil }
    var hijos: [URL] = []
    // Hasta 200.000 hijos en una tarea detached: los
    // temporales ObjC del enumerador se acumulaban
    // hasta acabar el trabajo (el pool de la tarea
    // drena al final, no por vuelta).
    while true {
        let sigue = autoreleasepool { () -> Bool in
            guard let hijo = enumerador.nextObject()
                as? URL else { return false }
            if hijos.count == maximo {
                hijos.append(hijo)
                return false
            }
            hijos.append(hijo)
            return true
        }
        if !sigue { break }
    }
    if hijos.count > maximo {
        hijos.removeLast()
        return (hijos, true)
    }
    return lecturaIncompleta ? nil : (hijos, false)
}

/// Borra solo un archivo regular o un enlace, nunca una
/// carpeta: `removeItem` sobre el nombre donde se espera
/// un archivo (foto vieja, carátula, estado `.roto`, zip
/// de caché) borraba recursiva una carpeta plantada con
/// ese nombre y todo lo que llevara dentro (r55; la poda
/// de fotos amiibo ya miraba `isRegularFile`). Devuelve
/// false si queda algo en su sitio.
@discardableResult
func borrarSoloArchivo(_ url: URL) -> Bool {
    let valores = try? url.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey])
    guard valores?.isRegularFile == true
            || valores?.isSymbolicLink == true
    else {
        return !FileManager.default.fileExists(
            atPath: url.path)
    }
    return (try? FileManager.default.removeItem(at: url))
        != nil
        && !FileManager.default.fileExists(atPath: url.path)
}

/// Consulta de buscador acotada: pegar un texto enorme
/// hacía folding/lowercased/contains sobre las listas en
/// cada tecla y se pintaba entero en «sin resultados».
func consultaAcotada(_ texto: String) -> String {
    textoAcotado(texto, maximo: 256)
}

/// Orden como `String.compareTo`/`TreeMap` de Java: por
/// unidades UTF-16. El «<» de Swift ordena por escalares
/// (y da por iguales las formas canónicamente
/// equivalentes): un nombre fuera del BMP (primer
/// surrogate D800) va antes que uno en U+E000–U+FFFF
/// allí y después aquí, y con dos carpetas/archivos
/// gemelos ganaba otro al escanear, instalar o recortar
/// un diccionario a su tope (r53 nombrado, r54).
func antesUTF16(_ a: String, _ b: String) -> Bool {
    a.utf16.lexicographicallyPrecedes(b.utf16)
}

/// Orden como `compareToIgnoreCase` de Java (LibrarySort/
/// LibraryScanner): por unidad UTF-16 con
/// toUpperCase/toLowerCase de un solo char, no colación
/// localizada — «Ábaco» va tras «Zoo» allí y antes aquí
/// con localizedCaseInsensitiveCompare, y ß/ﬀ no se
/// expanden (r57).
func antesNombreJava(_ a: String, _ b: String) -> Bool {
    func clave(_ s: String) -> [UInt16] {
        s.utf16.map { unidad in
            guard let escalar = Unicode.Scalar(UInt32(unidad))
            else { return unidad }
            func una(_ t: String, _ siNo: UInt16) -> UInt16 {
                t.utf16.count == 1 ? t.utf16.first! : siNo
            }
            let alta = una(String(escalar).uppercased(), unidad)
            guard let escalarAlta = Unicode.Scalar(UInt32(alta))
            else { return alta }
            return una(String(escalarAlta).lowercased(), alta)
        }
    }
    return clave(a).lexicographicallyPrecedes(clave(b))
}

/// `%.Nf` de Java (Formatter: mitad hacia arriba sobre el
/// decimal corto), no el de C que usa String(format:):
/// mitad a par sobre el binario exacto. 1,25 MB salía
/// «1,2 MB» aquí y «1.3 MB» en BuildLogBundle.size, y
/// 0,125 con %.2f «0.12» contra «0.13» (r59).
func formatoJava(_ valor: Double, decimales: Int,
                 coma: Bool = true) -> String {
    guard valor.isFinite, abs(valor) < 1e15 else {
        return String(format: "%.\(decimales)f",
                      locale: Locale(identifier:
                          coma ? "es_ES" : "en_US_POSIX"), valor)
    }
    let redondeado = NSDecimalNumber(string: String(abs(valor)))
        .rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .plain, scale: Int16(decimales),
            raiseOnExactness: false, raiseOnOverflow: false,
            raiseOnUnderflow: false, raiseOnDivideByZero: false))
    var texto = redondeado.stringValue
    if texto.contains("e") || texto.contains("E") {
        return String(format: "%.\(decimales)f",
                      locale: Locale(identifier:
                          coma ? "es_ES" : "en_US_POSIX"), valor)
    }
    if decimales > 0 {
        if let punto = texto.firstIndex(of: ".") {
            while texto.distance(from: punto,
                                 to: texto.endIndex) - 1
                < decimales { texto += "0" }
        } else {
            texto += "." + String(repeating: "0",
                                  count: decimales)
        }
    }
    if valor < 0 || (valor == 0 && valor.sign == .minus) {
        texto = "-" + texto
    }
    return coma ? texto.replacingOccurrences(
        of: ".", with: ",") : texto
}

/// Tamaño de archivo en español, como el resto de la UI:
/// ByteCountFormatter sigue el idioma del teléfono y con
/// el iPhone en inglés salía «1.5 MB»/«bytes» en medio
/// del texto español, igual que las fechas de r42 (r57).
/// La magnitud es la de BuildLogBundle.size del original
/// (binaria: 1 500 000 B son «1,4 MB», no «1,5 MB» de
/// dividir por 1000; 1500 B, «1 KB») (r58).
func textoTamanoArchivo(_ bytes: Int64) -> String {
    if bytes >= 10_737_418_240 {
        return "\(Int((Double(bytes) / 1_073_741_824).rounded())) GB"
    }
    if bytes >= 1_073_741_824 {
        return formatoJava(Double(bytes) / 1_073_741_824, 1)
            + " GB"
    }
    if bytes >= 1_048_576 {
        return formatoJava(Double(bytes) / 1_048_576, 1)
            + " MB"
    }
    if bytes >= 1024 { return "\(bytes >> 10) KB" }
    return "\(bytes) bytes"
}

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

/// Filtrar/transformar, deduplicar y recortar parando
/// al llegar al tope: la cadena
/// `.map{}.filter{}.prefix(n)` sobre una lista guardada
/// tocada recorría y transformaba las 100 000 filas de
/// ListaTolerante para quedarse con 16/32/64 (regex de
/// aspectos incluido) y colgaba el arranque. El
/// resultado es el mismo: solo viajan `maximo`.
func primerosUnicos(_ lista: [String], maximo: Int,
                    transformar: (String) -> String?)
    -> [String] {
    var vistos: Set<String> = []
    var salida: [String] = []
    for cruda in lista {
        if salida.count >= maximo { break }
        guard let valor = transformar(cruda),
              vistos.insert(valor).inserted else { continue }
        salida.append(valor)
    }
    return salida
}

/// Un juego del catálogo de perfiles de Peanuts Native (`games/<titleID>/game.tsv`).
/// Además de nombre y versiones viajan los datos de perfil
/// que la UI consume (tools/generar_catalogo.py): el defecto
/// de fps/variante, modos y topes, plan de aspecto, aspectos
/// de cámara, escenas y UI a otra forma. Sin ellos el
/// defecto del perfil no llegaba al iPhone: el motor iOS
/// ignora `fps_limit` del perfil (solo Android lo aplica,
/// hle_fpslock.c) y nadie emitía DM_ASPECT_PLAN.
struct JuegoCatalogo: Codable, Identifiable, Hashable {
    struct Variante: Codable, Hashable {
        var nombre: String
        var etiqueta: String
    }
    struct Escena: Codable, Hashable {
        var nombre: String
        var etiqueta: String
    }
    let titleID: String
    let nombre: String
    let versiones: [String]
    /// Versiones numéricas de Switch (262144 = la 1.3.0):
    /// el nombre de un volcado trae [v262144], no la de
    /// pantalla, y compararla solo con `versiones` marcaba
    /// «versión no probada» una copia con perfil.
    var versionesNumero: [String] = []
    /// También conocido como (release/games.tsv): FE3H,
    /// BDSP… para la búsqueda del catálogo (GameSearch).
    var aka: [String] = []
    /// Nombre del jugador (release/games.tsv) cuando
    /// difiere del del perfil: manda en «Juegos con
    /// perfil» y su búsqueda, como en About del
    /// original; la biblioteca sigue con el del perfil.
    var nombreCatalogo: String?
    /// Tiene companion de doble pantalla (games.tsv).
    var companion: Bool = false
    /// Llegó en esta versión de la app (since == VERSION).
    var esNuevo: Bool = false
    /// Esa versión (el VERSION del generador), para la
    /// etiqueta «Nuevo en X»: fija en la UI, al subir de
    /// versión mentía (r33). nil en catálogos viejos.
    var nuevoEn: String?
    /// Cuentas de GitHub de quienes lo trajeron.
    var colaboradores: [String] = []
    var nombreParaCatalogo: String { nombreCatalogo ?? nombre }
    /// Versiones de pantalla como `Entry.versions` del
    /// original: un build sin display y con número > 0 se
    /// lee v<número>>16> (o v<número>), no «sin registrar»
    /// —Disco Elysium enseñaba eso en la fila y la ficha
    /// mientras «Qué volcar» decía v13 (r31)—. La base
    /// sin versión (número 0, display "") sigue fuera.
    /// Sin números alineados (estado viejo) manda el
    /// display tal cual, como antes.
    var versionesPantalla: [String] {
        guard versiones.count == versionesNumero.count
        else { return versiones.filter { !$0.isEmpty } }
        return zip(versiones, versionesNumero).compactMap {
            display, numeroTexto in
            if !display.isEmpty { return display }
            guard let numero = Int(numeroTexto), numero > 0
            else { return nil }
            return numero % 65536 == 0
                ? "v\(numero / 65536)" : "v\(numero)"
        }
    }
    var fpsLimitePerfil: Int = 0        // fps_limit, 0 = sin fila
    var fpsSoloPresenta: Bool = false   // fps_limit_present
    var fpsDefectoDelJuego: Bool = false // fps_owned_default
    var fpsDesacoplado: Bool = false    // fps_decouple
    var fpsModos: [Int] = []            // fps_modes
    var fpsLimiteMax: Int = 60          // fps_limit_max
    var fpsLimiteMin: Int = 20          // fps_limit_min
    var fpsObjetivoPerfil: Int = 0      // fps_target (viaja en profile.bin)
    var tienePlanFpsLocker: Bool = false
    /// Solo divisores enteros de 60 (FrameRateCaps.paceCaps:
    /// paso entero o locker vsync_u32): sus caps son
    /// {el del juego, 60, 30, 20}, sin 40/45. Lo emite
    /// tools/generar_catalogo.py (r26); sin fps_modes solo
    /// afecta a Advance Wars 1+2 y Fire Emblem Engage.
    var fpsSoloDivisores: Bool = false
    var variantes: [Variante] = []
    var aspectosCamara: [String] = []   // filas aspect
    var planAspecto: String = ""        // aspect_plan, formato DM_ASPECT_PLAN
    /// Plan nunca corrido en un dispositivo
    /// (aspectUntestedOf: release/aspect-tested.tsv no
    /// lo lista): Fill lo dice en el original y aquí
    /// «Forma de la pantalla» se ofrecía sin aviso en
    /// 35 de los 39 juegos con plan (r71).
    var planSinProbar: Bool = false
    var escenas: [Escena] = []          // scene_scale/scene_arg
    var uiOtraForma: Bool = false       // ue_ui_layout
    /// Modo consola del perfil (ScreenMode): fijo,
    /// portatil-perfil, portatil-defecto o poca-ram;
    /// vacío = sobremesa. Sin esto se ofrecía
    /// Sobremesa en juegos que necesitan portátil
    /// (r71).
    var modoConsolaPerfil: String = ""
    var modoConsolaNota: String = ""
    /// Fila local_play del perfil (LdnGames del
    /// original): "" sin fila, "0" sin Peanuts Local,
    /// "tested …" probado y las palabras del juego
    /// tras él. La puerta (imports nn::ldn + fila),
    /// el chip y las palabras los lee LocalRed
    /// (ofreceLocal/localProbado/palabrasLocal, r79);
    /// aquí solo viaja la fila, ausente = "".
    var localPlay: String = ""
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
        // Solo componente seguro: el title ID se interpola
        // en rutas (packs/, saves/, temp/, logs/…) y uno
        // guardado con «../» salía de su carpeta. Los
        // internos SINID-… siguen valiendo. Un title ID de
        // 16 hex se normaliza a mayúsculas: en APFS de iOS
        // (sensible a mayúsculas) packs/<id en minúsculas>
        // es otra carpeta que la que crea el constructor y
        // el juego parecía sin construir para siempre.
        let crudo = c.decodeTolerante(String.self, forKey: .titleID)
            ?? ""
        // Tope amplio: un SINID-<nombre> de un archivo con
        // nombre largo pasa de 128 bytes y con el tope
        // anterior se vaciaba al recargar el estado (la
        // entrada quedaba con id vacío y se fundía con
        // cualquier otra igual).
        let seguro = crudo.utf8.count <= 1024
            && !crudo.contains("/")
            && rutaRelativaSegura(crudo) == crudo ? crudo : ""
        titleID = seguro.count == 16
            && seguro.allSatisfy({ $0.isASCII && $0.isHexDigit })
            ? seguro.uppercased() : seguro
        // Nombre visible: bidi/invisibles fuera, como el
        // resto (r74); el generador ya los rechaza, pero
        // un estado restaurado los pintaba disfrazados.
        nombre = textoSeguroAcotado(
            c.decodeTolerante(String.self, forKey: .nombre)
                ?? titleID, maximo: 256)
        // Builds emparejados (r30): versiones[i] es el
        // display de versionesNumero[i], con "" para la
        // base sin versión. Deduplicar cada lista por su
        // lado rompía el emparejamiento y el «por qué lo
        // encontró» de una búsqueda [v<número>] enseñaba
        // la versión de otro build. Un estado viejo, con
        // las listas desalineadas, se lee como antes.
        // Sin mapear las 100 000 filas por adelantado:
        // el recorte a 64 bytes se hace por fila dentro
        // de cada bucle, que para al llegar a 64.
        let versionesCrudas = c.decodeListaTolerante(
            String.self, forKey: .versiones)
        let numerosCrudos = c.decodeListaTolerante(
            String.self, forKey: .versionesNumero)
        if versionesCrudas.count == numerosCrudos.count,
           !versionesCrudas.isEmpty {
            var pares: [(String, String)] = []
            for (displayCrudo, numero) in zip(versionesCrudas,
                                              numerosCrudos) {
                let display = textoSeguroAcotado(displayCrudo,
                                                 maximo: 64)
                // Solo viajan 64: seguir deduplicando
                // hasta 100 000 filas con contains
                // lineal era cuadrático y colgaba el
                // arranque con un estado/catálogo
                // tocado; el resultado no cambia.
                if pares.count >= 64 { break }
                let numeroValido = numero.count <= 12
                    && numero.allSatisfy({
                        $0.isASCII && $0.isNumber
                    }) ? numero : ""
                if !pares.contains(where: {
                    $0.0 == display && $0.1 == numeroValido
                }) {
                    pares.append((display, numeroValido))
                }
            }
            versiones = Array(pares.map(\.0).prefix(64))
            versionesNumero = Array(pares.map(\.1).prefix(64))
        } else {
            // Filtrar antes de recortar: filas inválidas
            // al principio desplazaban las válidas.
            versiones = primerosUnicos(
                versionesCrudas, maximo: 64) {
                let display = textoSeguroAcotado($0, maximo: 64)
                return display.isEmpty ? nil : display
            }
            versionesNumero = primerosUnicos(
                numerosCrudos, maximo: 64) {
                !$0.isEmpty && $0.count <= 12
                    && $0.allSatisfy({
                        $0.isASCII && $0.isNumber
                    }) ? $0 : nil
            }
        }
        aka = primerosUnicos(
            c.decodeListaTolerante(String.self, forKey: .aka),
            maximo: 16) {
            let nombre = textoSeguroAcotado($0, maximo: 64)
            return nombre.isEmpty ? nil : nombre
        }
        let nombreCatalogoCrudo = textoSeguroAcotado(
            c.decodeTolerante(String.self,
                              forKey: .nombreCatalogo) ?? "",
            maximo: 256)
        nombreCatalogo = nombreCatalogoCrudo.isEmpty
            || nombreCatalogoCrudo == nombre
            ? nil : nombreCatalogoCrudo
        companion = c.decodeTolerante(
            Bool.self, forKey: .companion) ?? false
        esNuevo = c.decodeTolerante(
            Bool.self, forKey: .esNuevo) ?? false
        // Solo una versión como la del generador
        // (0.2.3): otra cosa guardada no se pinta como
        // versión en la etiqueta «Nuevo en …». \z y no
        // $: el $ de ICU casa antes de un salto final y
        // «0.2.3\n»/«4:3\n» pasaban como válidos (r52).
        nuevoEn = c.decodeTolerante(
            String.self, forKey: .nuevoEn).flatMap {
            $0.count <= 32 && $0.range(
                of: "^[0-9]+(\\.[0-9]+){1,3}\\z",
                options: .regularExpression) != nil
                ? $0 : nil
        }
        colaboradores = primerosUnicos(
            c.decodeListaTolerante(String.self,
                                   forKey: .colaboradores),
            maximo: 32) {
            !$0.isEmpty && $0.count <= 39
                && $0.allSatisfy({
                    $0.isASCII
                        && ($0.isLetter || $0.isNumber
                            || $0 == "-")
                }) ? $0 : nil
        }
        func fps(_ clave: CodingKeys, _ validos: [Int],
                 _ defecto: Int) -> Int {
            let v = c.decodeTolerante(Int.self, forKey: clave)
                ?? defecto
            return validos.contains(v) ? v : defecto
        }
        fpsLimitePerfil = fps(.fpsLimitePerfil,
                              [0, 15, 20, 30, 40, 45, 60, 90, 120], 0)
        fpsSoloPresenta = c.decodeTolerante(
            Bool.self, forKey: .fpsSoloPresenta) ?? false
        fpsDefectoDelJuego = c.decodeTolerante(
            Bool.self, forKey: .fpsDefectoDelJuego) ?? false
        fpsDesacoplado = c.decodeTolerante(
            Bool.self, forKey: .fpsDesacoplado) ?? false
        let modos = c.decodeListaTolerante(Int.self,
                                           forKey: .fpsModos)
        fpsModos = modos.count <= 7
            && modos.allSatisfy({
                [20, 30, 40, 45, 60, 90, 120].contains($0)
            }) && modos.contains(60)
            && modos == modos.sorted()
            && Set(modos).count == modos.count ? modos : []
        fpsLimiteMax = fps(.fpsLimiteMax, [60, 90, 120], 60)
        fpsLimiteMin = fps(.fpsLimiteMin, [20, 30], 20)
        fpsObjetivoPerfil = fps(.fpsObjetivoPerfil,
                                [0, 15, 20, 30, 40, 45, 60], 0)
        tienePlanFpsLocker = c.decodeTolerante(
            Bool.self, forKey: .tienePlanFpsLocker) ?? false
        fpsSoloDivisores = c.decodeTolerante(
            Bool.self, forKey: .fpsSoloDivisores) ?? false
        // Bucle con parada al tope, como primerosUnicos:
        // filtrar y mapear las 100 000 filas para
        // quedarse con 16 colgaba el arranque.
        var nombresVariante: Set<String> = []
        var variantesValidas: [Variante] = []
        for variante in c.decodeListaTolerante(
            Variante.self, forKey: .variantes) {
            if variantesValidas.count >= 16 { break }
            guard !variante.nombre.isEmpty,
                  variante.nombre.count <= 64,
                  variante.nombre.allSatisfy({
                      $0.isASCII && ($0.isLetter
                          || $0.isNumber
                          || $0 == "_" || $0 == "-")
                  }),
                  // Gemela por caja fuera, como el
                  // generador (r54): «Foo»/«foo» son la
                  // misma carpeta de variante en APFS.
                  nombresVariante.insert(
                      minusculasASCII(variante.nombre)).inserted
            else { continue }
            // Etiqueta vacía: fila en blanco en el
            // picker; manda el nombre, como el
            // generador sin columna de etiqueta.
            let etiqueta = textoSeguroAcotado(variante.etiqueta,
                                              maximo: 64)
            variantesValidas.append(Variante(
                nombre: variante.nombre,
                etiqueta: etiqueta.isEmpty
                    ? variante.nombre : etiqueta))
        }
        variantes = variantesValidas
        aspectosCamara = primerosUnicos(
            c.decodeListaTolerante(String.self,
                                   forKey: .aspectosCamara),
            maximo: 16) {
            // Tope antes del regex: «999:999» son 7 y
            // una fila de MiB no entra al motor regex.
            $0.count <= 7 && $0.range(
                of: "^[1-9][0-9]{0,2}:[1-9][0-9]{0,2}\\z",
                options: .regularExpression) != nil
                ? $0 : nil
        }
        // El plan va crudo a DM_ASPECT_PLAN: solo el alfabeto
        // de aspectPlanOf (hex, comas, punto y coma, guiones
        // bajos y la m de m0x…), con tope.
        let plan = c.decodeTolerante(String.self,
                                     forKey: .planAspecto) ?? ""
        planAspecto = plan.count <= 8192 && plan.allSatisfy({
            $0.isASCII && ($0.isLetter || $0.isNumber
                || $0 == "," || $0 == ";" || $0 == "_")
        }) ? plan : ""
        planSinProbar = !planAspecto.isEmpty
            && (c.decodeTolerante(
                Bool.self, forKey: .planSinProbar) ?? false)
        var nombresEscena: Set<String> = []
        var escenasValidas: [Escena] = []
        for escena in c.decodeListaTolerante(
            Escena.self, forKey: .escenas) {
            if escenasValidas.count >= 32 { break }
            guard !escena.nombre.isEmpty,
                  escena.nombre.count <= 64,
                  escena.nombre.allSatisfy({
                      $0.isASCII && ($0.isLetter
                          || $0.isNumber
                          || $0 == "_" || $0 == "-")
                  }),
                  nombresEscena.insert(
                      minusculasASCII(escena.nombre)).inserted
            else { continue }
            let etiqueta = textoSeguroAcotado(escena.etiqueta,
                                              maximo: 128)
            // Etiqueta vacía tal cual (r68): el
            // clean() del original la deja así y
            // rellenarla con el nombre enseñaba
            // otra fila en el picker.
            escenasValidas.append(Escena(
                nombre: escena.nombre,
                etiqueta: etiqueta))
        }
        escenas = escenasValidas
        uiOtraForma = c.decodeTolerante(
            Bool.self, forKey: .uiOtraForma) ?? false
        let modoPerfil = c.decodeTolerante(
            String.self, forKey: .modoConsolaPerfil) ?? ""
        modoConsolaPerfil = ["fijo", "portatil-perfil",
                             "portatil-defecto", "poca-ram"]
            .contains(modoPerfil) ? modoPerfil : ""
        modoConsolaNota = textoSeguroAcotado(
            c.decodeTolerante(
                String.self, forKey: .modoConsolaNota),
            maximo: 256) ?? ""
        // Como el nombre: las palabras se pintan en
        // los pasos de Local y un estado tocado no
        // las disfraza con bidi/invisibles (r78).
        localPlay = textoSeguroAcotado(
            c.decodeTolerante(
                String.self, forKey: .localPlay) ?? "",
            maximo: 256)
    }

    /// La lista de límite de fps del original
    /// (FrameRateCaps.limited): desacoplado, fps_limit,
    /// solo-presenta sin fps_limit, o fps_owned_default.
    var esLimitadoPerfil: Bool {
        fpsDesacoplado || fpsLimitePerfil > 0
            || (fpsSoloPresenta && fpsLimitePerfil == 0)
            || fpsDefectoDelJuego
    }
    /// FrameRateCaps.ownedBefore: arrancaba «el del juego»
    /// antes de 0.1.8 y ahora arranca a su defecto (60).
    var defectoAntesDelJuego: Bool {
        (fpsSoloPresenta && fpsLimitePerfil == 0
            && !fpsDesacoplado) || fpsDefectoDelJuego
    }
    /// Límites que el perfil ofrece (paceCaps sin pantalla):
    /// los modos si los hay; si no, hasta fps_limit_max y
    /// desde fps_limit_min. Sin lista de límite, la de
    /// siempre de esta app.
    var limitesFpsOfrecidos: [Int] {
        if !fpsModos.isEmpty {
            // paceCaps devuelve los modos; targetCaps los
            // recorta a 60: el objetivo del host no pasa
            // de 60 (target_ok) y un 90/120 elegido en un
            // juego sin lista de límite no hacía nada y
            // dejaba el log en rojo (r29).
            return esLimitadoPerfil
                ? fpsModos : fpsModos.filter { $0 <= 60 }
        }
        if fpsSoloDivisores && esLimitadoPerfil {
            // paceCaps del original: {el del juego, 60, 30,
            // 20}; 40/45 no son divisores enteros de 60 y
            // su paso entero/locker vsync no los sostiene.
            return [20, 30, 60]
        }
        if esLimitadoPerfil {
            // paceMax del original: fps_limit_max solo
            // para limitado no desacoplado con fps_limit
            // o solo-presenta; desacoplado y
            // fps_owned_default a secas topan a 60.
            let maximo = !fpsDesacoplado
                && (fpsLimitePerfil > 0
                    || (fpsSoloPresenta && fpsLimitePerfil == 0))
                ? fpsLimiteMax : 60
            return [20, 30, 40, 45, 60, 90, 120].filter {
                $0 <= maximo && $0 >= fpsLimiteMin
            }
        }
        // Lista objetivo (targetCaps): 15 a 60, nunca
        // 90/120 (target_ok del host los rechaza).
        return [15, 20, 30, 40, 45, 60]
    }
    /// El límite sin elección del jugador ni global
    /// (Prefs.paceCap): el defecto de ownedBefore (60, o
    /// 30 sin 60 en sus modos, o 0 = el del juego), si no
    /// el fps_limit del perfil; nil = el perfil no pone
    /// límite (manda fps_target de profile.bin o el juego).
    /// El perfil gana al global, como en el original.
    var limiteFpsDefectoPerfil: Int? {
        if defectoAntesDelJuego {
            if limitesFpsOfrecidos.contains(60) { return 60 }
            if limitesFpsOfrecidos.contains(30) { return 30 }
            return 0
        }
        if fpsLimitePerfil > 0 {
            // fpsMode: un límite fuera de los modos cae a 60.
            if !fpsModos.isEmpty,
               !fpsModos.contains(fpsLimitePerfil) { return 60 }
            return fpsLimitePerfil
        }
        // Desacoplado sin fps_limit: el perfil no pone
        // límite y manda el global de pantalla principal
        // (Prefs.paceCap cae a fps_cap); antes salía 60
        // fijo y un global 30/20/15 nunca mandaba (r62).
        return nil
    }
    /// ¿Este límite lo ofrece el perfil? 0 («el del
    /// juego») siempre; el resto, solo si está entre los
    /// ofrecidos. Antes de r23 la página ofrecía 15–120 a
    /// todos: una elección guardada de entonces (120 en un
    /// juego con modos 30/60, 15 en uno con mínimo 30)
    /// seguía emitiéndose tal cual, sin fila que la
    /// enseñara en la página ni tag en el menú en el
    /// juego, y pisaba el tope del perfil.
    func limiteFpsValido(_ limite: Int?) -> Int? {
        guard let limite else { return nil }
        return limite == 0 || limitesFpsOfrecidos.contains(limite)
            ? limite : nil
    }
    /// Límite efectivo: elección del juego, defecto del
    /// perfil, global; nil = no escribir límite. Una
    /// elección (o un global, p. ej. 15 en un juego con
    /// modos 20/30/60 sin defecto de perfil) fuera de lo
    /// ofrecido no manda: cae al siguiente escalón, como
    /// si no estuviera fijada.
    func limiteFpsEfectivo(eleccion: Int?,
                           global: Int?) -> Int? {
        if let eleccion = limiteFpsValido(eleccion) {
            return eleccion
        }
        if let defecto = limiteFpsDefectoPerfil {
            return defecto
        }
        // Desacoplado sin fps_limit: el global en la lista
        // pace del original (FrameRateCaps.paceOf: sin
        // fijar o 0 = 60, 15 se lee 20); fuera de los
        // modos del perfil cae a 60, como fpsMode (r62).
        if fpsDesacoplado, fpsLimitePerfil == 0,
           !defectoAntesDelJuego {
            let mapeado = global.map {
                $0 == 0 ? 60 : $0 < 30 ? 20 : $0
            } ?? 60
            return limitesFpsOfrecidos.contains(mapeado)
                ? mapeado : 60
        }
        return limiteFpsValido(global)
    }
    /// FrameRateCaps.limitRate(onScreen) del original:
    /// un 90/120 guardado corre a lo que la pantalla da
    /// (120 en 60 Hz corre a 60); hz desconocido, tal cual.
    static func capadoPantalla(_ limite: Int?,
                               hz: Int) -> Int? {
        guard let limite else { return nil }
        return limite > 60 && hz > 0
            ? max(60, min(limite, hz)) : limite
    }
    /// Etiqueta de un límite en los pickers, con la nota
    /// del original si esta pantalla no lo da (r63): el
    /// valor guardado no se borra, corre capado.
    static func etiquetaLimite(_ limite: Int, hz: Int) -> String {
        guard limite > 60 else { return "\(limite)" }
        let corre = capadoPantalla(limite, hz: hz) ?? limite
        return corre < limite
            ? "\(limite) (experimental; corre a \(corre) "
                + "en esta pantalla)"
            : "\(limite) (experimental)"
    }
    /// Formas que la página ofrece para este juego:
    /// 16:9, las que actúan y 4:3/21:9 (guardadas sin
    /// efecto donde no actúan, como en el original).
    var aspectosOfrecidos: [String] {
        var formas = ["16:9"]
        for f in aspectosQueActuan + ["4:3", "21:9"]
        where !formas.contains(f) {
            formas.append(f)
        }
        // ScreenShape del original: con cámaras que siguen
        // la forma, «Forma de la pantalla» al final; sin
        // ella la imagen nunca llenaba un iPhone 20:9 (r62).
        // Y con plan de aspecto también (Display › Fill,
        // Profile.fillable): 39 juegos con plan y sin
        // cámara no podían rellenar pese a viajar su
        // plan y la forma real (r64).
        if !aspectosCamara.isEmpty || !planAspecto.isEmpty {
            formas.append("screen")
        }
        return formas
    }
    /// `ScreenShape.ratio` del original para la ventana
    /// apaisada del juego: reducida por el mcd, nada si
    /// está a menos del 4 % de 16:9, recortada a
    /// 4:5–399:100 (r62).
    static func formaPantalla() -> String? {
        // La ventana, como ScreenShape del original
        // (getCurrentWindowMetrics), no la pantalla
        // entera: en LiveContainer/ventana partida la
        // forma real es la de la ventana (r63).
        let escena = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first
        let ventana = escena?.windows.first {
            $0.isKeyWindow
        } ?? escena?.windows.first
        let pantalla = escena?.screen ?? UIScreen.main
        let limites = ventana?.bounds ?? pantalla.bounds
        let w = Int((limites.width
                     * pantalla.scale).rounded())
        let h = Int((limites.height
                     * pantalla.scale).rounded())
        guard w > 0, h > 0 else { return nil }
        let ancho = max(w, h), alto = min(w, h)
        let a = Double(ancho) / Double(alto)
        if abs(a / (16.0 / 9.0) - 1) < 0.04 { return nil }
        if a < 0.8 { return "4:5" }
        if a > 3.99 { return "399:100" }
        func mcd(_ x: Int, _ y: Int) -> Int {
            y == 0 ? x : mcd(y, x % y)
        }
        let g = mcd(ancho, alto)
        return "\(ancho / g):\(alto / g)"
    }
    /// La relación guardada si es una de las ofrecidas;
    /// otra (un 32:9 de un estado viejo o editado a mano)
    /// no se emite: salía como DM_VK_PICTURE_ASPECT y
    /// DM_ASPECT_PLAN sin fila que la enseñara y la nota
    /// decía que la forma actuaba. Una línea manual del
    /// jugador sigue mandando entera, como siempre.
    func relacionAspectoValida(_ guardada: String?) -> String? {
        guard let guardada,
              aspectosOfrecidos.contains(guardada) else {
            return nil
        }
        return guardada
    }
    /// Formas que actúan en este juego: cámara del host,
    /// variante nativa (etiqueta w:h) y, con plan de
    /// aspecto, las de siempre.
    var aspectosQueActuan: [String] {
        var formas = aspectosCamara
        for v in variantes
        where v.etiqueta.range(
            of: "^[1-9][0-9]{0,2}:[1-9][0-9]{0,2}\\z",
            options: .regularExpression) != nil
            && !formas.contains(v.etiqueta) {
            formas.append(v.etiqueta)
        }
        if !planAspecto.isEmpty {
            for f in ["4:3", "21:9"] where !formas.contains(f) {
                formas.append(f)
            }
        }
        return formas
    }
    /// Versión punteada sin ceros finales: «1.2» y
    /// «1.2.0» son la misma; «1.20» es otra.
    private static func versionNormal(_ v: String) -> [Int]? {
        let partes = v.split(separator: ".",
                             omittingEmptySubsequences: false)
            .map { Int($0) }
        guard !partes.isEmpty,
              partes.allSatisfy({ $0 != nil }) else { return nil }
        var numeros = partes.compactMap { $0 }
        while numeros.count > 1, numeros.last == 0 {
            numeros.removeLast()
        }
        return numeros
    }

    /// ¿La versión detectada es una con perfil? Vale la de
    /// pantalla, la numérica de Switch y la punteada
    /// equivalente: el nombre del volcado trae «1.2» y
    /// el display del perfil «1.2.0» y salía «versión
    /// no probada» con perfil (r71).
    func versionConPerfil(_ version: String) -> Bool {
        if versiones.contains(version)
            || versionesNumero.contains(version) {
            return true
        }
        guard let buscada = Self.versionNormal(version)
        else { return false }
        return versiones.contains {
            Self.versionNormal($0) == buscada
        }
    }

    /// Número de build de una versión detectada, para
    /// ordenar actualizaciones: el del perfil si la
    /// nombra (display, equivalente o número). Comparar
    /// partes punteadas ponía [v65536] por encima de
    /// [v2.0.0] (327680 en el perfil) y se construía
    /// la actualización vieja (r71).
    func numeroDeVersion(_ version: String?) -> Int? {
        guard let version else { return nil }
        if versionesNumero.contains(version) {
            return Int(version)
        }
        let buscada = Self.versionNormal(version)
        for (i, display) in versiones.enumerated()
        where i < versionesNumero.count
            && (display == version
                || (buscada != nil
                    && Self.versionNormal(display) == buscada)) {
            return Int(versionesNumero[i])
        }
        return nil
    }

    /// ScreenMode.fixed: portátil sin elección.
    var modoConsolaFijo: Bool { modoConsolaPerfil == "fijo" }
    /// El modo del perfil sin línea (op_mode).
    var modoConsolaDelPerfil: AjustesJuego.ModoConsola {
        modoConsolaPerfil == "fijo"
            || modoConsolaPerfil == "portatil-perfil"
            ? .portatil : .sobremesa
    }
    /// ScreenMode.own/ownMode: defecto sin elección
    /// ni global (poca RAM = 12 GiB o menos).
    var modoConsolaDefecto: AjustesJuego.ModoConsola {
        switch modoConsolaPerfil {
        case "fijo", "portatil-perfil", "portatil-defecto":
            return .portatil
        case "poca-ram":
            return ProcessInfo.processInfo.physicalMemory
                <= 12 << 30 ? .portatil : .sobremesa
        default:
            return .sobremesa
        }
    }
    func modoConsolaEfectivo(
        eleccion: AjustesJuego.ModoConsola?,
        global: AjustesJuego.ModoConsola?
    ) -> AjustesJuego.ModoConsola {
        modoConsolaFijo ? .portatil
            : eleccion ?? global ?? modoConsolaDefecto
    }

    // MARK: Búsqueda del catálogo (GameSearch del original)
    //
    // «pokemon» encuentra Pokémon, las palabras valen en
    // cualquier orden, las iniciales (SMO, BotW, FF7) y
    // el aka (FE3H) encuentran su juego, y un title ID
    // —el suyo, el de su actualización (…800) o el de un
    // DLC (…+0x1000)— encuentra solo ese. Antes era una
    // subcadena tal cual: sin acento o con las palabras
    // al revés no salía nada (r29). El rango ordena como
    // el original; dentro de cada rango manda el orden
    // del catálogo. Los «parecidos» por errata, el
    // porqué y el title ID desconocido van abajo (r30).

    /// GameSearch.fold: minúsculas, sin acentos ni
    /// apóstrofos, & como «and», el resto a espacios.
    static func textoBusquedaPlano(_ texto: String) -> String {
        // \p{M} de Java es Mn+Mc+Me; nonBaseCharacters
        // deja las Mc (p. ej. U+093E) y partían la
        // palabra aquí donde allí se quitan (r58).
        let sinMarcas = texto
            .decomposedStringWithCanonicalMapping
            .unicodeScalars.filter {
                !CharacterSet.nonBaseCharacters.contains($0)
                    && $0.properties.generalCategory
                        != .spacingMark
            }
        var vista = String.UnicodeScalarView()
        vista.append(contentsOf: sinMarcas)
        var plano = String(vista).lowercased()
        plano = plano.replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "\u{2019}", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "&", with: " and ")
        // Por escalar, como el [^a-z0-9]+ de Java: el
        // grafema «a\u{200D}» es un solo Character no
        // ASCII y el split por grafemas se comía la a
        // («a\u{200D}b» -> «b», allí «a b») (r71).
        return plano.unicodeScalars.split(whereSeparator: {
            !((97...122).contains($0.value)
                || (65...90).contains($0.value)
                || (48...57).contains($0.value))
        }).map { String(String.UnicodeScalarView($0)) }
            .joined(separator: " ")
    }

    /// Iniciales de un nombre y de sus partes tras «:» o
    /// « - » (GameSearch.shortNames), en plano y sin
    /// espacios: MK8D, TLoZBotW y BotW, FFVII y FF7.
    private var nombresCortosPlanos: [String] {
        func romano(_ palabra: String) -> Int {
            let patron = "^(X{0,3})(IX|IV|V?I{0,3})$"
            guard palabra.range(of: patron,
                                options: .regularExpression)
                    != nil, !palabra.isEmpty else { return 0 }
            var valor = 0, ultimo = 0
            for c in palabra.reversed() {
                let v = c == "X" ? 10 : c == "V" ? 5 : 1
                valor += v < ultimo ? -v : v
                ultimo = max(ultimo, v)
            }
            return valor
        }
        func iniciales(_ parte: String) -> [String] {
            var letras = "", numeros = "", hayRomano = false
            let mixto = parte != parte.uppercased()
            // El split de Java es por escalar no L/N: una
            // marca parte la palabra («E\u{301}clair» da
            // E+clair); el grafema de Swift la fundía en
            // una y el nombre corto salía otro (r58).
            let palabras = parte
                .replacingOccurrences(of: "'", with: "")
                .replacingOccurrences(of: "\u{2019}", with: "")
                .replacingOccurrences(
                    of: "\\p{M}+", with: " ",
                    options: .regularExpression)
                // Por escalar, no por grafema: «a\u{200D}b»
                // son dos palabras allí y una aquí, y la
                // inicial salía otra (r71, gemelo de fold).
                .unicodeScalars.split(whereSeparator: {
                    let c = Character($0)
                    return !(c.isLetter || c.isNumber)
                }).map { String(String.UnicodeScalarView($0)) }
            for palabra in palabras {
                let conNumero = palabra.contains(where: {
                    $0.isASCII && $0.isNumber
                })
                // w.length() de Java (UTF-16): dos letras
                // astrales son 2 grafemas y 4 unidades;
                // como abreviatura entraban enteras aquí
                // y allí solo su inicial (r69).
                let abreviatura = mixto
                    && (2...3).contains(palabra.utf16.count)
                    && palabra == palabra.uppercased()
                    && romano(palabra) == 0
                if conNumero || abreviatura {
                    letras += palabra
                    numeros += palabra
                    continue
                }
                let r = palabra.count > 1
                    || palabra == "I" || palabra == "V"
                    ? romano(palabra) : 0
                if r > 0 {
                    letras += palabra
                    numeros += String(r)
                    hayRomano = true
                    continue
                }
                if let primera = palabra.first {
                    letras.append(primera)
                    numeros.append(primera)
                }
            }
            return hayRomano ? [letras, numeros] : [letras]
        }
        var cortos: [String] = []
        // Partes como GameSearch: «:», «–» y «—» con o
        // sin espacios, y « - » con espacios; antes
        // «Juego–Subtítulo» no partía y su nombre corto
        // no salía (r30). El nombre es el del catálogo
        // (jugador), como en About del original.
        // \s ASCII, como el split de Java: con NBSP
        // alrededor del guión aquí partía en dos partes
        // y allí es una, con otro nombre corto (r58).
        let blanco = "[ \\t\\n\\x0B\\f\\r]"
        // El split de Java conserva los vacíos
        // iniciales e interiores y tira los de cola:
        // «: Breath of the Wild» son dos partes allí
        // (y sale BotW) y con split(separator:) una
        // aquí, sin su nombre corto (r69).
        var partes = nombreParaCatalogo
            .replacingOccurrences(
                of: blanco + "*[:\u{2013}\u{2014}]" + blanco
                    + "*|" + blanco + "+-" + blanco + "+",
                with: ":", options: .regularExpression)
            .components(separatedBy: ":")
        while partes.last?.isEmpty == true {
            partes.removeLast()
        }
        for parte in [nombreParaCatalogo]
            + (partes.count > 1 ? partes : []) {
            // s.length() de Java: una sola letra astral
            // es corto de 2 allí y de 1 grafema aquí.
            for corto in iniciales(parte)
            where corto.utf16.count >= 2 {
                let plano = Self.textoBusquedaPlano(corto)
                    .replacingOccurrences(of: " ", with: "")
                if !plano.isEmpty, !cortos.contains(plano) {
                    cortos.append(plano)
                }
            }
        }
        return cortos
    }

    /// ¿`buscado` es un DLC de `propio` (el siguiente
    /// 0x1000 y un número)? Sin sumar a `propio`: un
    /// title ID guardado cerca de UInt64.max (estado
    /// editado/importado, el decode admite 16 hex
    /// cualesquiera) desbordaba la suma y cerraba la
    /// app al buscar por title ID (r31); en Java el
    /// long desborda en silencio y no casa.
    static func esDLC(buscado: UInt64, de propio: UInt64) -> Bool {
        (buscado & 0xFFF) != 0
            && (buscado & ~UInt64(0xFFF)) >= 0x1000
            && (buscado & ~UInt64(0xFFF)) - 0x1000 == propio
    }

    /// Rango de esta entrada para la consulta (0 title
    /// ID, 1 el nombre empieza, 2 cada palabra empieza
    /// una del nombre, 3 nombre corto/aka, 4 el nombre
    /// lo contiene); nil si no la encuentra. Consulta
    /// vacía en plano: rango 4 para todas (sin buscar).
    func rangoBusquedaCatalogo(consulta: String) -> Int? {
        let cruda = consulta.trimmingCharacters(
            in: .whitespacesAndNewlines).lowercased()
        let q = Self.textoBusquedaPlano(consulta)
        if q.isEmpty { return 4 }
        let compacta = q.replacingOccurrences(of: " ", with: "")
        // Un title ID en la consulta (solo o en un nombre
        // de archivo): ese juego y nada más.
        if let rangoID = cruda.range(
            of: "(?<![0-9a-f])01[0-9a-f]{14}(?![0-9a-f])",
            options: .regularExpression) {
            guard let buscado = UInt64(
                    cruda[rangoID], radix: 16),
                  let propio = UInt64(titleID, radix: 16)
            else { return nil }
            return buscado == propio
                || buscado == (propio | 0x800)
                || Self.esDLC(buscado: buscado, de: propio)
                ? 0 : nil
        }
        let palabras = q.split(separator: " ").map(String.init)
        if compacta.range(of: "^01[0-9a-f]{4,13}$",
                          options: .regularExpression) != nil,
           titleID.lowercased().hasPrefix(compacta) {
            return 0
        }
        let nombrePlano = Self.textoBusquedaPlano(
            nombreParaCatalogo)
        if nombrePlano.hasPrefix(q) { return 1 }
        let palabrasNombre = nombrePlano.split(separator: " ")
            .map(String.init)
        if palabras.allSatisfy({ palabra in
            palabrasNombre.contains { $0.hasPrefix(palabra) }
        }) { return 2 }
        func cortoCoincide(_ corto: String) -> Bool {
            corto == compacta
                || (compacta.count >= 3
                    && corto.hasPrefix(compacta))
        }
        if nombresCortosPlanos.contains(where: cortoCoincide) {
            return 3
        }
        for otro in aka {
            let plano = Self.textoBusquedaPlano(otro)
            let compactoOtro = plano.replacingOccurrences(
                of: " ", with: "")
            if cortoCoincide(compactoOtro)
                || plano.hasPrefix(q)
                || palabras.allSatisfy({ palabra in
                    plano.split(separator: " ").contains {
                        $0.hasPrefix(palabra)
                    }
                }) { return 3 }
        }
        if palabras.allSatisfy({ nombrePlano.contains($0) })
            || (compacta.count >= 3
                && nombrePlano.replacingOccurrences(
                    of: " ", with: "").contains(compacta)) {
            return 4
        }
        return nil
    }

    /// Display de un build por su número, como
    /// GameCatalog.Entry.version: el del perfil, o
    /// v<número>>16> si no trae display y es múltiplo
    /// de 65536, o v<número>. nil si no lo construye.
    func versionPantalla(numero: Int) -> String? {
        for (display, n) in zip(versiones, versionesNumero)
        where Int(n) == numero {
            if !display.isEmpty { return display }
            if numero == 0 { return "" }
            return numero % 65536 == 0
                ? "v\(numero / 65536)" : "v\(numero)"
        }
        return nil
    }

    /// Actualizaciones que construye, más antigua
    /// primero (GameCatalog.Entry.updates).
    var actualizacionesPantalla: [String] {
        zip(versiones, versionesNumero).reversed()
            .compactMap { display, n in
                guard let numero = Int(n), numero > 0
                else { return nil }
                return display.isEmpty
                    ? versionPantalla(numero: numero)
                    : display
            }
    }

    /// ¿Construye también el juego base solo, sin
    /// actualización? (baseAlone del original).
    var construyeBaseSolo: Bool {
        versionesNumero.contains("0")
    }

    /// Por qué la búsqueda encontró este juego cuando
    /// su nombre no lo dice (AboutPage.why del
    /// original), en español; nil si fue por el nombre.
    func motivoBusquedaCatalogo(consulta: String) -> String? {
        let cruda = consulta.trimmingCharacters(
            in: .whitespacesAndNewlines).lowercased()
        let q = Self.textoBusquedaPlano(consulta)
        guard !q.isEmpty else { return nil }
        let compacta = q.replacingOccurrences(of: " ", with: "")
        if let rangoID = cruda.range(
            of: "(?<![0-9a-f])01[0-9a-f]{14}(?![0-9a-f])",
            options: .regularExpression),
           let buscado = UInt64(cruda[rangoID], radix: 16),
           let propio = UInt64(titleID, radix: 16) {
            let esDLC = Self.esDLC(buscado: buscado, de: propio)
            // Versión del archivo [v<número>], como
            // GameSearch: manda sobre el title ID salvo
            // que sea un DLC.
            if !esDLC,
               let rangoV = cruda.range(
                   of: "(?<![a-z0-9])v([0-9]{1,10})(?![0-9])",
                   options: .regularExpression),
               let numero = Int(cruda[rangoV].dropFirst()) {
                let pantalla = versionPantalla(numero: numero)
                if numero == 0 {
                    return pantalla != nil
                        || actualizacionesPantalla.isEmpty
                        ? "Este archivo es el juego base. "
                            + "Esta app lo construye."
                        : "Este archivo es el juego base."
                }
                if let pantalla, !pantalla.isEmpty {
                    return "Este archivo es la actualización "
                        + "\(pantalla). Esta app la construye."
                }
                let cuales = actualizacionesPantalla
                let texto = cuales.count <= 1
                    ? (cuales.first ?? "una con perfil")
                    : cuales.dropLast().joined(separator: ", ")
                        + " o " + (cuales.last ?? "")
                return "Este archivo es una actualización que "
                    + "esta app no construye. Vuelca la "
                    + "actualización \(texto)."
            }
            if buscado == propio {
                return "Encontrado por su title ID"
            }
            if buscado == (propio | 0x800) {
                return "Este title ID es su actualización"
            }
            if esDLC {
                return "Este title ID es un DLC suyo"
            }
            return nil
        }
        if compacta.range(of: "^01[0-9a-f]{4,13}$",
                          options: .regularExpression) != nil,
           titleID.lowercased().hasPrefix(compacta) {
            return "Encontrado por su title ID"
        }
        // Nombre corto o aka solo si el nombre no lo
        // encontraba ya (rangos 1, 2 y 4 del original
        // son «por el nombre», sin porqué).
        guard rangoBusquedaCatalogo(consulta: consulta) == 3
        else { return nil }
        func cortoCoincide(_ corto: String) -> Bool {
            corto == compacta
                || (compacta.count >= 3
                    && corto.hasPrefix(compacta))
        }
        for otro in aka {
            let plano = Self.textoBusquedaPlano(otro)
            let compactoOtro = plano.replacingOccurrences(
                of: " ", with: "")
            let palabras = q.split(separator: " ").map(String.init)
            if cortoCoincide(compactoOtro)
                || plano.hasPrefix(q)
                || palabras.allSatisfy({ palabra in
                    plano.split(separator: " ").contains {
                        $0.hasPrefix(palabra)
                    }
                }) {
                return "También conocido como \(otro)"
            }
        }
        return "Encontrado por su nombre corto"
    }

    /// ¿La consulta trae un title ID que ningún juego
    /// del catálogo tiene? (idUnknown del original: el
    /// mensaje vacío no es el de «no se llama así»).
    static func consultaEsTitleIDDesconocido(
        _ consulta: String,
        en catalogo: [JuegoCatalogo]) -> Bool {
        let cruda = consulta.trimmingCharacters(
            in: .whitespacesAndNewlines).lowercased()
        guard let rangoID = cruda.range(
            of: "(?<![0-9a-f])01[0-9a-f]{14}(?![0-9a-f])",
            options: .regularExpression),
              let buscado = UInt64(cruda[rangoID], radix: 16)
        else { return false }
        return !catalogo.contains { juego in
            guard let propio = UInt64(juego.titleID, radix: 16)
            else { return false }
            return buscado == propio
                || buscado == (propio | 0x800)
                || esDLC(buscado: buscado, de: propio)
        }
    }

    /// «Parecidos» por errata (GameSearch.close): solo
    /// cuando nada coincide; distancia con vecinos
    /// cambiados como una edición, hasta 5.
    static func parecidosCatalogo(
        _ catalogo: [JuegoCatalogo],
        consulta: String) -> [JuegoCatalogo] {
        let q = textoBusquedaPlano(consulta)
        let palabras = q.split(separator: " ").map(String.init)
        guard !palabras.isEmpty else { return [] }
        func distancia(_ a: String, _ b: String) -> Int {
            let x = Array(a), y = Array(b)
            // Lo permitido es como mucho 2: con más de 2
            // de diferencia de longitud la distancia ya
            // pasa, y montar la matriz entera (consulta
            // de 256 contra nombres de 256, por juego y
            // candidata, en cada tecla) colgaba la
            // búsqueda. 3 vale como «más de lo permitido»
            // y no cambia vale/puntos: solo se suman
            // distancias <= 2, que se calculan exactas.
            if abs(x.count - y.count) > 2 { return 3 }
            var d = Array(repeating: Array(
                repeating: 0, count: y.count + 1),
                          count: x.count + 1)
            for i in 0...x.count { d[i][0] = i }
            for j in 0...y.count { d[0][j] = j }
            for i in 1...max(x.count, 1) where i <= x.count {
                for j in 1...max(y.count, 1) where j <= y.count {
                    let coste = x[i - 1] == y[j - 1] ? 0 : 1
                    d[i][j] = min(d[i - 1][j] + 1,
                                  d[i][j - 1] + 1,
                                  d[i - 1][j - 1] + coste)
                    if i > 1, j > 1, x[i - 1] == y[j - 2],
                       x[i - 2] == y[j - 1] {
                        d[i][j] = min(d[i][j],
                                      d[i - 2][j - 2] + 1)
                    }
                }
            }
            return d[x.count][y.count]
        }
        var puntuados: [(puntos: Int, indice: Int,
                          juego: JuegoCatalogo)] = []
        for (indice, juego) in catalogo.enumerated() {
            var contra = textoBusquedaPlano(
                juego.nombreParaCatalogo)
                .split(separator: " ").map(String.init)
            contra += juego.nombresCortosPlanos
            contra += juego.aka.map {
                textoBusquedaPlano($0)
                    .replacingOccurrences(of: " ", with: "")
            }
            var puntos = 0, vale = true, errata = false
            for palabra in palabras {
                var mejor = Int.max
                for candidata in contra {
                    if mejor == 0 { break }
                    mejor = min(mejor,
                                distancia(palabra, candidata))
                    if candidata.count > palabra.count {
                        mejor = min(mejor, distancia(
                            palabra,
                            String(candidata.prefix(
                                palabra.count))))
                    }
                }
                let permitido = palabra.count < 3 ? 0
                    : palabra.count <= 4 ? 1 : 2
                if mejor > permitido { vale = false; break }
                if mejor > 0 { errata = true }
                puntos += mejor
            }
            if vale && errata {
                puntuados.append((puntos, indice, juego))
            }
        }
        return puntuados
            .sorted { ($0.puntos, $0.indice)
                < ($1.puntos, $1.indice) }
            .prefix(5).map(\.juego)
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
        nombre = textoAcotado(
            c.decodeTolerante(String.self, forKey: .nombre) ?? "",
            maximo: 512)
        // Una ruta guardada con «..», absoluta o con
        // controles apuntaba fuera de la carpeta de juegos
        // al construir/arrancar: queda vacía, sin inventar
        // archivo (el escaneo la vuelve a encontrar).
        let rutaCruda = c.decodeTolerante(String.self,
                                          forKey: .rutaRelativa)
            ?? ""
        rutaRelativa = rutaCruda.utf8.count <= 4096
            ? rutaRelativaSegura(rutaCruda) : ""
        formato = textoSeguroAcotado(
            c.decodeTolerante(String.self, forKey: .formato) ?? "",
            maximo: 64)
        tipo = c.decodeTolerante(TipoArchivoJuego.self, forKey: .tipo)
            ?? .desconocido
        versionDetectada = c.decodeTolerante(
            String.self, forKey: .versionDetectada)
            .map { textoSeguroAcotado($0, maximo: 64) }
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
        // ResScale.index: un valor fuera de la lista es
        // 1×, no el paso más cercano (1,4 guardado salía
        // 1,5× aquí y 1× allí, r61).
        pasos.contains(valor) ? valor : 1.0
    }
    static func texto(_ valor: Double) -> String {
        // %.2g son dos cifras significativas: el paso 1,25
        // salía «1,2x» y el SHORT del original es «1.25x»
        // (r59). Dos decimales sin ceros de cola, con coma.
        var texto = formatoJava(ajustada(valor), 2)
        while texto.hasSuffix("0") { texto.removeLast() }
        if texto.hasSuffix(",") { texto.removeLast() }
        return texto + "x"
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

    /// Componentes de un DM_TIME válido, como
    /// TimeOfDay.valid: forma exacta (con segundos
    /// también, r31) y fecha que existe. Por componentes
    /// y no por ida-y-vuelta con DateFormatter: una hora
    /// en el hueco del cambio de hora (02:30 del último
    /// domingo de marzo) el SimpleDateFormat del original
    /// la acepta y la corre a las 03:30, y aquí el
    /// ida-y-vuelta no casaba y al decodificar se perdía
    /// la hora elegida y volvía el reloj del teléfono
    /// (r59). Calendario gregoriano siempre (r58).
    private static func componentes(
        _ valor: String) -> DateComponents? {
        let c = Array(valor.utf8)
        guard c.count == 16 || c.count == 19,
              c[4] == 45, c[7] == 45, c[10] == 84, c[13] == 58,
              c.count == 16 || c[16] == 58 else { return nil }
        func numero(_ desde: Int, _ cifras: Int) -> Int? {
            var n = 0
            for i in desde..<(desde + cifras) {
                guard (48...57).contains(c[i]) else { return nil }
                n = n * 10 + Int(c[i]) - 48
            }
            return n
        }
        guard let ano = numero(0, 4), let mes = numero(5, 2),
              let dia = numero(8, 2), let hora = numero(11, 2),
              let minuto = numero(14, 2),
              let segundo = c.count == 19 ? numero(17, 2) : 0,
              (1...12).contains(mes), hora <= 23,
              minuto <= 59, segundo <= 59 else { return nil }
        let bisiesto = ano % 4 == 0
            && (ano % 100 != 0 || ano % 400 == 0)
        let diasMes = [31, bisiesto ? 29 : 28, 31, 30, 31, 30,
                       31, 31, 30, 31, 30, 31][mes - 1]
        guard (1...diasMes).contains(dia) else { return nil }
        var componentes = DateComponents()
        componentes.year = ano
        componentes.month = mes
        componentes.day = dia
        componentes.hour = hora
        componentes.minute = minuto
        componentes.second = segundo
        return componentes
    }

    static func fecha(de valor: String) -> Date? {
        guard let componentes = componentes(valor) else {
            return nil
        }
        return Calendar(identifier: .gregorian)
            .date(from: componentes)
    }

    static func texto(de fecha: Date) -> String {
        let formato = DateFormatter()
        formato.calendar =
            Calendar(identifier: .gregorian)
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return formato.string(from: fecha)
    }

    /// Lo que muestra la fila: la fecha y hora elegidas o
    /// «El reloj del teléfono» (`TimeOfDay.label`).
    static func etiqueta(_ valor: String) -> String {
        // La hora de pared guardada, como el label del
        // original (el texto tal cual): en UTC para que
        // una hora del hueco DST no se enseñe corrida a
        // las 03:30 cuando lo guardado dice 02:30 (r59).
        guard let componentes = componentes(valor) else {
            return "El reloj del teléfono"
        }
        var calendario = Calendar(identifier: .gregorian)
        calendario.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let fecha = calendario.date(from: componentes)
        else { return "El reloj del teléfono" }
        let formato = DateFormatter()
        formato.calendar = calendario
        formato.timeZone = calendario.timeZone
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
        // GameUpscaler.sharpIndex: fuera de la lista
        // lee como el primero (Apagada), no el más
        // cercano (0,3 salía Predeterminada, r61).
        pasos.contains { $0.valor == valor } ? valor : -1
    }
}

/// Sensibilidad de movimiento del original (`Prefs.MOTION_PCT`):
/// pasos de porcentaje, 50 % por defecto, no un deslizador libre.
enum SensibilidadMovimiento {
    static let pasos: [Double] = [0.10, 0.20, 0.30, 0.40, 0.50,
                                  0.60, 0.75, 1.00, 1.25, 1.50]
    static func ajustada(_ valor: Double) -> Double {
        // Como Prefs.motionSens: el mejor nace en el
        // defecto (50 %) y solo lo desbanca un paso
        // estrictamente más cerca; en el empate 45 %
        // el min de Swift daba 40 y allí 50 (r60).
        var mejor = 4
        for i in pasos.indices
        where abs(pasos[i] - valor) < abs(pasos[mejor] - valor) {
            mejor = i
        }
        return pasos[mejor]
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
    /// Nitidez tri-estado, como `GameUpscaler.sharp(c, id)`:
    /// la elección de este juego o nil = la global.
    var nitidezEleccion: Double? = nil
    var relacionAspecto: String? = nil        // nil = la del juego
    var limiteFps: Int? = nil                 // nil = predeterminado, 0 = el del juego
    /// Escena 3D elegida (`Prefs.sceneRes` del original): el
    /// nombre de una fila `scene_res` del pack, cuyo overlay
    /// de RomFS entra en DM_ROMFS_OVERLAY al arrancar; nil =
    /// la paleta del juego. La fila solo sale en la página
    /// si el pack trae filas `scene_res` (sin perfil en el
    /// catálogo iOS, los nombres salen del propio pack).
    var escenaResolucion: String? = nil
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
    /// Opacidad propia de este juego (TouchPage por juego
    /// del original): sustituye a la de la disposición,
    /// no la multiplica; nil = la de la disposición.
    /// Antes era un multiplicador con defecto 45 % sobre
    /// una disposición al 85 % (r63).
    var opacidadControles: Double? = nil
    var opacidadControlesFijada: Bool = true
    var vibracion: Bool = true
    var sensibilidadMovimiento: Double = 0.5
    var etiquetasXbox: Bool = false
    // Opciones del juego
    var trucosActivados: Bool = false
    /// «Show in the game» del original (PeanutsPrefs.modsTab
    /// por título, encendido por defecto): con el global
    /// «Pestaña de mods», manda si las pestañas Trucos y
    /// Mods salen en el menú rápido de este juego. Apagado
    /// las esconde; los trucos encendidos siguen corriendo.
    var mostrarTrucosModsEnJuego: Bool = true
    /// amiibo tri-estado, como `AmiiboSwitch` del original: la
    /// elección de este juego manda y, si no hay elección (nil),
    /// manda el interruptor global.
    var amiiboEleccion: Bool? = nil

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
    /// Display por juego, como el original (`Prefs.stretch`,
    /// `picture_size` y la posición del panel): la elección
    /// de este juego o nil = el Predeterminado de Ajustes ›
    /// Pantallas. Antes solo existía el global y cambiar el
    /// tamaño en el menú de un juego lo cambiaba en todos.
    var formaPantallaEleccion: String? = nil
    var tamanoPantallaEleccion: Double? = nil
    var posicionPantallaEleccion: String? = nil
    // Avanzado
    var ahorroRAM: Bool = false               // RAM saver
    /// Núcleos rápidos tri-estado, como `Prefs.pinThreads(c,
    /// id)`: la elección de este juego o nil = la global.
    var nucleosRapidosEleccion: Bool? = nil
    /// Temporización de GPU tri-estado, como `Prefs.gpuTs`:
    /// "segment", "submission" o nil = el defecto del juego
    /// (su perfil). El Bool viejo solo podía decir segmento
    /// o nada, y nada también era segmento en el motor iOS:
    /// «por envío» no existía y apagado mentía.
    var temporizacionGPUEleccion: String? = nil
    var dibujosInstanciados: Bool = false
    var pasadasClasicas: Bool = false
    var pipelinesFondo: Bool = true
    var pausaAlVolver: Bool = true
    var entornoExtra: String = "" {
        didSet {
            if entornoExtra.utf8.contains(13) {
                entornoExtra = Self.normalizarSaltos(entornoExtra)
            }
        }
    }

    // Swift trata CRLF como un solo Character, distinto de LF.
    // Tanto la sincronización de ajustes como el motor deben ver
    // las mismas líneas al pegar un texto de otro sistema.
    private static func normalizarSaltos(_ texto: String) -> String {
        texto.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }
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

    // Claves de solo lectura para migrar el estado anterior. Si
    // se guardan otra vez, al elegir «Predeterminado» el encoder
    // omite la elección nil y al reabrir resucita el valor viejo.
    private enum ClavesAnteriores: String, CodingKey {
        case nitidez, amiiboActivado, nucleosRapidos, temporizacionGPU
    }

    // Decodificación tolerante: un estado guardado por una versión anterior
    // de la app no debe perderse al añadir ajustes nuevos.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let anteriores = try decoder.container(keyedBy: ClavesAnteriores.self)
        modoConsola = c.decodeTolerante(ModoConsola.self, forKey: .modoConsola)
        escalaResolucion = c.decodeTolerante(Double.self, forKey: .escalaResolucion).map(EscalaResolucion.ajustada)
        reescalador = c.decodeTolerante(Reescalador.self, forKey: .reescalador)
        // Sin elección guardada, un valor distinto del
        // defecto era una elección de este juego; el defecto
        // pasa a seguir a la global, como el original.
        if c.contains(.nitidezEleccion) {
            nitidezEleccion = c.decodeTolerante(
                Double.self, forKey: .nitidezEleccion)
                .map(Nitidez.ajustada)
        } else {
            let nitidez = Nitidez.ajustada(anteriores.decodeTolerante(
                Double.self, forKey: .nitidez) ?? 0.25)
            nitidezEleccion = nitidez == 0.25 ? nil : nitidez
        }
        let aspectoGuardado = c.decodeTolerante(
            String.self, forKey: .relacionAspecto)
        relacionAspecto = aspectoGuardado.flatMap {
            // «screen» es la Forma de la pantalla (r62).
            $0 == "screen"
                || $0.range(
                    of: "^[1-9][0-9]{0,2}:[1-9][0-9]{0,2}\\z",
                    options: .regularExpression) != nil
                ? $0 : nil
        }
        // Solo los pasos del original; otro valor guardado pasa
        // a «Predeterminado» en vez de llegar crudo a DM_FPS_LIMIT.
        limiteFps = c.decodeTolerante(Int.self, forKey: .limiteFps)
            .flatMap { [0, 15, 20, 30, 40, 45, 60, 90, 120].contains($0) ? $0 : nil }
        // Nombre de preset de escena: el mismo alfabeto que
        // SceneRes.parse del original; otro valor guardado
        // pasa a la paleta del juego, no a una carpeta.
        escenaResolucion = c.decodeTolerante(
            String.self, forKey: .escenaResolucion).flatMap {
            !$0.isEmpty && $0.count <= 64 && $0.allSatisfy({
                $0.isASCII && ($0.isLetter || $0.isNumber
                    || $0 == "_" || $0 == "-")
            }) ? $0 : nil
        }
        mantener60 = c.decodeTolerante(Bool.self, forKey: .mantener60) ?? false
        velocidadCompleta = c.decodeTolerante(Bool.self, forKey: .velocidadCompleta) ?? true
        // Fuera de rango = Predeterminado (nil), como
        // limiteFps: valido() lo convertía en elección
        // expresa (CRT 99 apagaba el global, DRS 99 lo
        // pisaba con 40 %) (r75).
        resolucionDinamicaIndice = c.decodeTolerante(
            Int.self, forKey: .resolucionDinamicaIndice)
            .flatMap { ResolucionDinamica.minimos.indices
                .contains($0) ? $0 : nil }
        filtroCRTModo = c.decodeTolerante(
            Int.self, forKey: .filtroCRTModo)
            .flatMap { FiltroCRT.modos.indices
                .contains($0) ? $0 : nil }
        generacionFotogramasEleccion = c.decodeTolerante(Bool.self, forKey: .generacionFotogramasEleccion)
        panelCompanion = c.decodeTolerante(Bool.self, forKey: .panelCompanion) ?? true
        companionMuestra = textoAcotado(
            c.decodeTolerante(String.self, forKey: .companionMuestra)
                ?? "Automático", maximo: 64)
        companionPaquete = c.decodeTolerante(
            String.self, forKey: .companionPaquete)
            .map { textoSeguroAcotado($0, maximo: 512) }
        companionBookmark = bookmarkAcotado(
            c.decodeTolerante(Data.self, forKey: .companionBookmark))
        panelTamano = min(0.7, max(0.25, c.decodeTolerante(Double.self, forKey: .panelTamano) ?? 0.38))
        panelTransparencia = min(1, max(0.4, c.decodeTolerante(Double.self, forKey: .panelTransparencia) ?? 0.92))
        controlesTactiles = c.decodeTolerante(Bool.self, forKey: .controlesTactiles) ?? true
        opacidadControlesFijada = c.decodeTolerante(
            Bool.self, forKey: .opacidadControlesFijada) ?? false
        let opacidadGuardada = c.decodeTolerante(
            Double.self, forKey: .opacidadControles)
            .map { min(1, max(0.1, $0)) }
        // Migración r63: sin marca era el multiplicador
        // viejo; su defecto (45 %) pasa a seguir a la
        // disposición y otro valor conserva lo visto con
        // la disposición por defecto de entonces (85 %).
        opacidadControles = opacidadControlesFijada
            ? opacidadGuardada
            : opacidadGuardada.flatMap {
                $0 == 0.45 ? nil : min(1, $0 * 0.85)
            }
        vibracion = c.decodeTolerante(Bool.self, forKey: .vibracion) ?? true
        sensibilidadMovimiento = SensibilidadMovimiento.ajustada(c.decodeTolerante(Double.self, forKey: .sensibilidadMovimiento) ?? 0.5)
        etiquetasXbox = c.decodeTolerante(Bool.self, forKey: .etiquetasXbox) ?? false
        trucosActivados = c.decodeTolerante(Bool.self, forKey: .trucosActivados) ?? false
        mostrarTrucosModsEnJuego = c.decodeTolerante(Bool.self, forKey: .mostrarTrucosModsEnJuego) ?? true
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
            let amiiboActivado = anteriores.decodeTolerante(
                Bool.self, forKey: .amiiboActivado) ?? true
            amiiboEleccion = amiiboActivado ? nil : false
        }
        linkPlay = c.decodeTolerante(Bool.self, forKey: .linkPlay) ?? false
        idiomaJuego = IdiomasConsola.codigo(deGuardado: c.decodeTolerante(String.self, forKey: .idiomaJuego))
        // Hora por juego: no existe en el original; se descarta.
        horaDelDia = nil
        notaPeanuts = textoAcotado(
            c.decodeTolerante(String.self, forKey: .notaPeanuts)
                ?? "", maximo: 65_536)
        formaPantallaEleccion = c.decodeTolerante(
            String.self, forKey: .formaPantallaEleccion)
            .flatMap { ["Ajustar", "Estirar", "Rellenar"]
                .contains($0) ? $0 : nil }
        tamanoPantallaEleccion = c.decodeTolerante(
            Double.self, forKey: .tamanoPantallaEleccion)
            .map(TamanoImagen.normalizado)
        posicionPantallaEleccion = c.decodeTolerante(
            String.self, forKey: .posicionPantallaEleccion)
            .flatMap { ["Centro", "Arriba", "Abajo"]
                .contains($0) ? $0 : nil }
        ahorroRAM = c.decodeTolerante(Bool.self, forKey: .ahorroRAM) ?? false
        // Sin elección guardada, encendido era elección de
        // este juego y apagado era el defecto: pasa a seguir
        // a la global (la fila enseñaba apagado aunque la
        // global estuviera encendida).
        if c.contains(.nucleosRapidosEleccion) {
            nucleosRapidosEleccion = c.decodeTolerante(
                Bool.self, forKey: .nucleosRapidosEleccion)
        } else {
            let nucleosRapidos = anteriores.decodeTolerante(
                Bool.self, forKey: .nucleosRapidos) ?? false
            nucleosRapidosEleccion = nucleosRapidos ? true : nil
        }
        if c.contains(.temporizacionGPUEleccion) {
            temporizacionGPUEleccion = c.decodeTolerante(
                String.self, forKey: .temporizacionGPUEleccion)
                .flatMap { ["segment", "submission"]
                    .contains($0) ? $0 : nil }
        } else {
            let temporizacionGPU = anteriores.decodeTolerante(
                Bool.self, forKey: .temporizacionGPU) ?? false
            temporizacionGPUEleccion = temporizacionGPU
                ? "segment" : nil
        }
        dibujosInstanciados = c.decodeTolerante(Bool.self, forKey: .dibujosInstanciados) ?? false
        pasadasClasicas = c.decodeTolerante(Bool.self, forKey: .pasadasClasicas) ?? false
        pipelinesFondo = c.decodeTolerante(Bool.self, forKey: .pipelinesFondo) ?? true
        pausaAlVolver = c.decodeTolerante(Bool.self, forKey: .pausaAlVolver) ?? true
        // Entorno manual con tope amplio: env.txt ya capa
        // líneas y valores al emitir; megas de texto solo
        // inflaban el estado y cada escaneo de variante.
        entornoExtra = Self.normalizarSaltos(textoAcotado(
            c.decodeTolerante(String.self, forKey: .entornoExtra)
                ?? "", maximo: 1 << 20))
        interruptores = diccionarioAcotado(
            c.decodeDiccionarioTolerante(forKey: .interruptores),
            prioritarias: CatalogoInterruptores.nombres)
        // Dedup y vacíos antes de recortar: mil filas
        // repetidas o vacías empujaban los mods reales
        // fuera del tope (r32, como envTxt en r31).
        mods = Array(sinDuplicados(
            c.decodeListaTolerante(String.self, forKey: .mods)
                .map { textoAcotado($0, maximo: 256) }
                .filter { !$0.isEmpty }).prefix(1000))
        amiiboVirtual = textoAcotado(
            c.decodeTolerante(String.self, forKey: .amiiboVirtual),
            maximo: 256)
        // Solo las opciones del picker: otro valor guardado
        // lo dejaba en blanco sin fila elegida (r28).
        informeFuncionamiento = c.decodeTolerante(
            String.self, forKey: .informeFuncionamiento)
            .flatMap { ["Perfecto", "Bien", "Con fallos",
                        "No arranca"].contains($0) ? $0 : nil }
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
    /// Límite de fps global, como `Prefs.fpsCap`: nil =
    /// Predeterminado (cada juego, su perfil o su
    /// recomendación; el defecto del original), 0 = el del
    /// juego y 60/30/20/15 los únicos valores globales que
    /// ofrece el original (`Prefs.FPS_CAPS`). Antes el
    /// defecto era 60 forzado para todos y la fila ofrecía
    /// 40/45/90/120 globales, que el original solo permite
    /// por juego y según su perfil.
    var limiteFpsGlobal: Int? = nil
    /// true si el valor lo fijó el jugador con esta
    /// versión: un 60 explícito se distingue así del 60
    /// forzado que guardaba la anterior.
    var limiteFpsGlobalFijado: Bool = false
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

    /// Registra un kit con el mismo tope que el decode
    /// (1000): en sesión la lista crecía sin tope con
    /// cada importación y solo se recortaba al releer
    /// el estado (r38 nombrado). Fuera los más viejos.
    mutating func registrarKitImportado(_ ruta: String) {
        if !kitsImportados.contains(ruta) {
            kitsImportados.append(ruta)
        }
        if kitsImportados.count > 1000 {
            kitsImportados.removeFirst(
                kitsImportados.count - 1000)
        }
    }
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
    /// Líneas de la píldora Personalizado (r72: no
    /// tenía interruptores y enseñaba lo de Completo).
    var overlayGrafico: Bool = true
    var overlayBajo1: Bool = true
    var overlayTermico: Bool = true
    var overlayBateria: Bool = true
    var overlayRAM: Bool = true
    var lineasOverlayPersonalizadas: [Bool] {
        [overlayGrafico, overlayBajo1, overlayTermico,
         overlayBateria, overlayRAM]
    }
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
        // Un 60 guardado era el defecto forzado de la
        // versión anterior (o una elección indistinguible):
        // pasa a Predeterminado, como el original. 40/45/
        // 90/120 globales tampoco existen en el original:
        // pasan a Predeterminado y siguen disponibles por
        // juego. 0/15/20/30 eran elecciones reales.
        limiteFpsGlobalFijado = c.decodeTolerante(
            Bool.self, forKey: .limiteFpsGlobalFijado) ?? false
        let limiteGuardado = c.decodeTolerante(
            Int.self, forKey: .limiteFpsGlobal)
        limiteFpsGlobal = limiteGuardado.flatMap {
            (limiteFpsGlobalFijado
                ? [0, 15, 20, 30, 60] : [0, 15, 20, 30])
                .contains($0) ? $0 : nil
        }
        resolucionDinamicaIndiceGlobal = ResolucionDinamica.valido(
            c.decodeTolerante(Int.self, forKey: .resolucionDinamicaIndiceGlobal)
                ?? ResolucionDinamica.indicePorDefecto)
        movimientoReducido = c.decodeTolerante(Bool.self, forKey: .movimientoReducido) ?? false
        mostrarFps = c.decodeTolerante(Bool.self, forKey: .mostrarFps) ?? true
        carpetaSavesPropia = c.decodeTolerante(Bool.self, forKey: .carpetaSavesPropia) ?? false
        tema = textoAcotado(
            c.decodeTolerante(String.self, forKey: .tema)
                ?? "Clásico", maximo: 64)
        kitsImportados = Array(sinDuplicados(
            c.decodeListaTolerante(
                String.self, forKey: .kitsImportados)
                .map { textoAcotado($0, maximo: 512) }
                .filter { !$0.isEmpty }).prefix(1000))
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
        overlayGrafico = c.decodeTolerante(Bool.self, forKey: .overlayGrafico) ?? true
        overlayBajo1 = c.decodeTolerante(Bool.self, forKey: .overlayBajo1) ?? true
        overlayTermico = c.decodeTolerante(Bool.self, forKey: .overlayTermico) ?? true
        overlayBateria = c.decodeTolerante(Bool.self, forKey: .overlayBateria) ?? true
        overlayRAM = c.decodeTolerante(Bool.self, forKey: .overlayRAM) ?? true
        panelEnJuego = c.decodeTolerante(Bool.self, forKey: .panelEnJuego) ?? true
        let botonGuardado = c.decodeTolerante(String.self, forKey: .botonMenuRapido) ?? "Ambos (como el original)"
        // Opciones inventadas de la versión anterior -> el defecto
        // del original; «Home del mando» es «Inicio del mando».
        botonMenuRapido = botonGuardado == "Home del mando"
            ? "Inicio del mando"
            : ["Inicio del mando", "− y + mantenidos",
               "Ambos (como el original)", "Apagado"]
                .contains(botonGuardado)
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
        interruptoresGlobales = diccionarioAcotado(
            c.decodeDiccionarioTolerante(
                forKey: .interruptoresGlobales),
            prioritarias: CatalogoInterruptores.nombres)
        formaPantalla = opcionValida(
            c.decodeTolerante(String.self, forKey: .formaPantalla)
                ?? "Ajustar",
            en: ["Ajustar", "Estirar", "Rellenar"],
            defecto: "Ajustar")
        tamanoPantalla = TamanoImagen.normalizado(c.decodeTolerante(
            Double.self, forKey: .tamanoPantalla) ?? 1.0)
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
        let perfil = catalogo.versionesPantalla.joined(separator: ", ")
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
        catalogo.versionesPantalla.isEmpty
            ? "Sin registrar"
            : catalogo.versionesPantalla.joined(separator: ", ")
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
        // Tope de 100 años: un valor guardado enorme
        // desbordaba al sumar la sesión o el total de Ajustes
        // y crasheaba cada 15 s de juego.
        tiempoJugadoSegundos = min(3_155_760_000, max(0,
            c.decodeTolerante(Int.self, forKey: .tiempoJugadoSegundos) ?? 0))
        ultimaSesionSegundos = min(3_155_760_000, max(0,
            c.decodeTolerante(Int.self, forKey: .ultimaSesionSegundos) ?? 0))
        ultimoJugado = fechaAcotada(
            c.decodeTolerante(Date.self, forKey: .ultimoJugado))
        // Sin fecha guardada es desconocida, no hoy:
        // HomeOrder.isNew dice que added 0 no es nuevo
        // y con Date() una entrada vieja sin fecha
        // salía «Nuevo» 14 días y primera en recientes;
        // el escaneo la rellena con la del archivo
        // (firstSeen) al verla (r71).
        fechaAnadido = fechaAcotada(c.decodeTolerante(
            Date.self, forKey: .fechaAnadido)) ?? .distantPast
        // Sin repetidos ni rutas vacías (una ruta que no
        // pasó rutaRelativaSegura no es un archivo y su
        // id "" pisaba filas), y dedup antes de recortar:
        // repetidos al principio empujaban archivos
        // reales fuera del tope (r32).
        archivos = Array(sinDuplicados(
            c.decodeListaTolerante(ArchivoJuego.self,
                                   forKey: .archivos)
                .filter { !$0.rutaRelativa.isEmpty })
            .prefix(4096))
        versionDetectada = c.decodeTolerante(
            String.self, forKey: .versionDetectada)
            .map { textoSeguroAcotado($0, maximo: 64) }
        rutaCaratulaRelativa = c.decodeTolerante(
            String.self, forKey: .rutaCaratulaRelativa)
            .flatMap { rutaRelativaSegura($0).isEmpty
                ? nil : rutaRelativaSegura($0) }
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
    var reabiertaManual: Bool = false       // reabierta desde Ajustes: sí sale

    init() {}

    // Tolerante a campos nuevos, como el resto del estado guardado.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pasoActual = min(5, max(1, c.decodeTolerante(Int.self, forKey: .pasoActual) ?? 1))
        accesoConfirmado = c.decodeTolerante(Bool.self, forKey: .accesoConfirmado) ?? false
        bookmarkClaves = bookmarkAcotado(
            c.decodeTolerante(Data.self, forKey: .bookmarkClaves))
        // Solo se pinta: bidi/invisibles fuera, como
        // el resto de nombres visibles (r57).
        // Nombre sin bookmark pintaba «añadido/elegida»
        // sin estarlo (r74).
        nombreClaves = bookmarkClaves == nil ? nil : c.decodeTolerante(
            String.self, forKey: .nombreClaves)
            .map { textoSeguroAcotado($0, maximo: 512) }
            .flatMap { $0.isEmpty ? nil : $0 }
        bookmarkFirmware = bookmarkAcotado(
            c.decodeTolerante(Data.self, forKey: .bookmarkFirmware))
        // Solo se pinta: bidi/invisibles fuera, como
        // el resto de nombres visibles (r57).
        // Nombre sin bookmark pintaba «añadido/elegida»
        // sin estarlo (r74).
        nombreFirmware = bookmarkFirmware == nil ? nil : c.decodeTolerante(
            String.self, forKey: .nombreFirmware)
            .map { textoSeguroAcotado($0, maximo: 512) }
            .flatMap { $0.isEmpty ? nil : $0 }
        bookmarkCarpetaJuegos = bookmarkAcotado(
            c.decodeTolerante(Data.self, forKey: .bookmarkCarpetaJuegos))
        // Solo se pinta: bidi/invisibles fuera, como
        // el resto de nombres visibles (r57).
        // Nombre sin bookmark pintaba «añadido/elegida»
        // sin estarlo (r74).
        nombreCarpetaJuegos = bookmarkCarpetaJuegos == nil ? nil : c.decodeTolerante(
            String.self, forKey: .nombreCarpetaJuegos)
            .map { textoSeguroAcotado($0, maximo: 512) }
            .flatMap { $0.isEmpty ? nil : $0 }
        completada = c.decodeTolerante(Bool.self, forKey: .completada) ?? false
        reabiertaManual = c.decodeTolerante(Bool.self, forKey: .reabiertaManual) ?? false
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
    /// Pausa manual del menú, aparte de la del sistema
    /// (`activo`): volver a primer plano no debe reanudar
    /// el reloj de un juego que sigue pausado a mano.
    private var pausaManual: Bool = false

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
        if self.juegoID != nil { detener(avisar: false) }
        self.juegoID = juegoID
        sesion = 0
        pendiente = 0
        // Empezar con la app ya inactiva/en fondo (la
        // ventana se presenta y el jugador sale antes
        // de que corra el onChange): willResignActive
        // ya pasó y no volverá, así que activo=true
        // contaba en inactiva y didBecomeActive no
        // resembraba ultimoTick (tope de 5 s fantasma).
        activo = UIApplication.shared.applicationState
            == .active
        pausaManual = false
        ultimoTick = activo ? Date() : nil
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
                MainActor.assumeIsolated { self?.pausarSistema() }
            },
            centro.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reanudarSistema() }
            },
        ]
    }

    /// Parada de verdad (salir del juego): guarda lo que quede.
    /// Al volver a la biblioteca, sesión de 1 min o más se
    /// anuncia una vez (`PlayTime.sessionNote`, r77); al
    /// cambiar de juego no, que no se vuelve a Home.
    func detener(avisar: Bool = true) {
        guard let id = juegoID else { return }
        guardar()
        if avisar, sesion >= 60, let tienda = Tienda.compartida,
           tienda.aviso == nil,
           let juego = tienda.biblioteca.first(
               where: { $0.id == id }) {
            let total = juego.tiempoJugadoSegundos
            tienda.aviso = juego.catalogo.nombre + ": "
                + Self.texto(segundos: Int(sesion)) + " esta vez"
                + (total > Int(sesion)
                   ? ", " + Self.texto(segundos: total)
                     + " en total" : "")
        }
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

    /// Pausa manual del menú: guarda ya y el tiempo que pase
    /// no cuenta, aunque la app salga y vuelva a primer plano.
    func pausar() {
        guard juegoID != nil, !pausaManual else { return }
        pausaManual = true
        guardar()
        ultimoTick = nil
    }

    func reanudar() {
        guard juegoID != nil, pausaManual else { return }
        pausaManual = false
        if activo { ultimoTick = Date() }
    }

    /// La app deja de estar activa: como la pausa manual,
    /// pero sin tocarla; al volver solo se reanuda si el
    /// jugador no había pausado a mano.
    private func pausarSistema() {
        guard juegoID != nil, activo else { return }
        activo = false
        guardar()
        ultimoTick = nil
    }

    private func reanudarSistema() {
        guard juegoID != nil, !activo else { return }
        activo = true
        if !pausaManual { ultimoTick = Date() }
    }

    private func tick() {
        guard activo, !pausaManual, juegoID != nil else { return }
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
            tienda.biblioteca[i].tiempoJugadoSegundos = min(
                3_155_760_000,
                tienda.biblioteca[i].tiempoJugadoSegundos + enteros)
            pendiente -= Double(enteros)
            // PlayLedger.add no sella si no suma: abrir
            // y salir en menos de un segundo marcaba
            // «jugado ahora», entraba en Continuar y
            // perdía el «Nuevo» sin sumar un segundo
            // (r71).
            tienda.biblioteca[i].ultimoJugado = Date()
        }
        // Ni la última sesión se pisa con 0 por una
        // sesión de menos de un segundo (aquí se
        // guarda en segundos enteros).
        if Int(sesion) > 0 {
            tienda.biblioteca[i].ultimaSesionSegundos = Int(sesion)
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
              // Por elemento: una entrada rota no vacía el
              // catálogo entero (todos sin perfil).
              let juegos = try? JSONDecoder().decode(
                  ListaTolerante<JuegoCatalogo>.self,
                  from: datos).elementos
        else { return [] }
        // Sin title ID repetidos ni vacíos: son la
        // identidad de ForEach y la clave del cruce con
        // la biblioteca (el generador ya lo impide; esto
        // es la defensa si el JSON llega tocado).
        return sinDuplicados(juegos.filter { !$0.titleID.isEmpty })
    }
}
