import CryptoKit
import Darwin
import Foundation
import ImageIO
import UIKit

/// Base de datos amiibo offline y soporte virtual, traducción de
/// `amiibo/AmiiboDb.java`, `AmiiboBin.java`, `AmiiboStore.java`,
/// `AmiiboPictures.java` y `AmiiboSwitch.java` del original 0.2.3.
///
/// - La tabla es la del original (`amiibo_db.tsv` en el bundle):
///   AmiiboAPI (MIT, Copyright (c) 2017 Nevin Vu), commit que nombra
///   su primera línea. Redistribuible con esa atribución (NOTICE);
///   no trae datos, claves ni volcados de amiibo.
/// - Un `.bin` importado da su ID (en claro en 0x54) y su UID; un
///   volcado descifrado da además su área de aplicación. Nada se
///   descifra y ninguna clave se pide ni se guarda.
/// - Colocar en el soporte llama al motor ya enlazado
///   (`nxhost_peanuts_amiibo_place/status/remove`, peanuts_amiibo.c)
///   por `dlsym`, como KitsPnk: si el símbolo no está en esta
///   compilación se dice, no se finge colocado.
enum AmiiboBase {
    struct Entrada: Identifiable, Equatable {
        let id: String          // 16 hex en minúscula
        let nombre: String      // nombre de AmiiboAPI («Link - Archer»)
        let conocido: Bool
        var titulo: String { AmiiboBase.mostrar(nombre) }
        var apodo: String { AmiiboBase.apodo(nombre) }
        var codigoTipo: String { String(id.dropFirst(6).prefix(2)) }
        var codigoSerie: String { String(id.dropFirst(12).prefix(2)) }
        var codigoSerieJuego: String { String(id.prefix(3)) }
    }

    private(set) static var fuente = ""
    private static var porID: [String: Entrada] = [:]
    private static var series: [String: String] = [:]
    private static var seriesJuego: [String: String] = [:]
    private static var tipos: [String: String] = [:]
    private static var juegos: [String: String] = [:]
    private static var palabras: [String] = []
    /// title ID -> amiibo ID -> [(palabra, guardaDatos)]
    private static var usos: [String: [String: [(Int, Bool)]]] = [:]
    private static var titulosDe: [String: Set<String>] = [:]
    private static var cargada = false
    // La tabla se lee desde la vista y desde el panel en
    // juego (otro hilo): sin cerrojo, el segundo veía
    // cargada=true con los diccionarios a medio llenar y
    // mutar/leer a la vez crasheaba. Recursivo porque
    // paraJuego llama a entrada y todo llama a cargar.
    private static let cerrojoBase = NSRecursiveLock()
    /// Listas ya ordenadas: `todos()`/`paraJuego` se pedían en
    /// cada render de la colección (ordenar 1.332 entradas con
    /// `lowercased()` por comparación, tres veces por render).
    private static var todosCache: [Entrada]?
    private static var paraJuegoCache: [String: [Entrada]] = [:]
    /// Índice de búsqueda en minúsculas por id
    /// (r93): buscar bajaba título/serie/serie de
    /// juego de las 1.332 entradas y tomaba el
    /// cerrojo dos veces por entrada en cada
    /// render y cada tecla.
    private static var indiceBusqueda:
        [String: (titulo: String, serie: String,
                  serieJuego: String)]?

    static func cargar() {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        guard !cargada else { return }
        cargada = true
        guard let url = Bundle.main.url(forResource: "amiibo_db",
                                        withExtension: "tsv"),
              let texto = try? String(contentsOf: url, encoding: .utf8)
        else { return }
        analizar(texto)
    }

    /// El mismo análisis que `AmiiboDb.parse`: filas A/S/G/T/N/W/U.
    static func analizar(_ texto: String) {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        porID = [:]; series = [:]; seriesJuego = [:]; tipos = [:]
        juegos = [:]; palabras = []; usos = [:]; titulosDe = [:]
        todosCache = nil; paraJuegoCache = [:]
        indiceBusqueda = nil
        // CRLF/CR: «\r\n» es un solo Character y
        // split(separator: "\n") no cortaba una tabla
        // guardada en Windows: quedaba una sola línea y
        // la base no cargaba.
        let textoLineas = texto
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        for linea in textoLineas.split(separator: "\n", omittingEmptySubsequences: false) {
            if linea.hasPrefix("# The amiibo of") {
                fuente = String(linea.dropFirst(2))
            }
            if linea.isEmpty || linea.first == "#" { continue }
            let f = linea.split(separator: "\t", omittingEmptySubsequences: false)
                .map(String.init)
            guard f.count >= 3 else { continue }
            switch f[0] {
            case "A": porID[f[1]] = Entrada(id: f[1], nombre: f[2], conocido: true)
            case "S": series[f[1]] = f[2]
            case "G": seriesJuego[f[1]] = f[2]
            case "T": tipos[f[1]] = f[2]
            case "N": juegos[f[1]] = f[2]
            case "W":
                // Un índice negativo crasheaba y uno enorme
                // colgaba rellenando palabras: la tabla real
                // trae unos cientos.
                if let n = Int(f[1]), n >= 0, n <= 100_000 {
                    while palabras.count <= n { palabras.append("") }
                    palabras[n] = f[2]
                }
            case "U":
                guard f.count >= 5, let w = Int(f[2]), w >= 0
                else { continue }
                let titulo = mayusculasASCII(f[1])
                for id in f[4].split(separator: ",").map(String.init) {
                    usos[titulo, default: [:]][id, default: []]
                        .append((w, f[3] == "1"))
                    titulosDe[id, default: []].insert(titulo)
                }
            default: break
            }
        }
    }

    static var total: Int { cerrojoBase.lock(); defer { cerrojoBase.unlock() }; cargar(); return porID.count }

    /// BY_NAME del original: título en minúsculas y
    /// desempate por id, comparados como
    /// String.compareTo, por unidades UTF-16. El «<» de
    /// Swift ordena por escalares y da por iguales las
    /// formas canónicamente equivalentes: un título
    /// fuera del BMP (primer surrogate D800) va antes
    /// que uno en U+E000–U+FFFF allí y después aquí.
    private static func antesPorNombre(
        _ a: (String, Entrada), _ b: (String, Entrada)
    ) -> Bool {
        // Sin materializar [UInt16] por comparación
        // (r85): ordenar la colección asignaba dos
        // arrays por pareja comparada.
        if a.0.utf16.lexicographicallyPrecedes(b.0.utf16) {
            return true
        }
        if b.0.utf16.lexicographicallyPrecedes(a.0.utf16) {
            return false
        }
        return a.1.id.utf16.lexicographicallyPrecedes(b.1.id.utf16)
    }

    static func todos() -> [Entrada] {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar()
        if let todosCache { return todosCache }
        // Clave en minúsculas una vez por entrada, no por
        // comparación del ordenamiento.
        let ordenados = porID.values
            .map { ($0.titulo.lowercased(), $0) }
            .sorted(by: antesPorNombre)
            .map(\.1)
        todosCache = ordenados
        return ordenados
    }

    /// La entrada de un ID; una hecha del ID si la tabla no lo conoce
    /// (un archivo de una figura más nueva), como el original.
    static func entrada(id: String) -> Entrada {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar()
        // ID de forma real antes de transformarlo
        // (r87): uno guardado de megas se bajaba a
        // minúsculas entero y el nombre de la
        // entrada desconocida era «amiibo» más el
        // resto entero, que luego se pintaba y se
        // guardaba como nombre del amiibo.
        guard esHex(id, 16) else {
            let corto = minusculasASCII(
                textoAcotado(id, maximo: 16))
            return Entrada(id: corto,
                           nombre: "amiibo \(corto)",
                           conocido: false)
        }
        let clave = minusculasASCII(id)
        if let e = porID[clave] { return e }
        return Entrada(id: clave,
                       nombre: "amiibo \(clave.prefix(8)) \(clave.dropFirst(8))",
                       conocido: false)
    }

    // Identidad solo ASCII (r83): uppercased() expandía
    // una ligadura («0100…\u{FB00}», 15 caracteres) al
    // title ID «…FF» de otro juego y su lista/usos de
    // amiibo salían en este, el gemelo del arreglo de
    // compatibilidad/partidas (r54) que aquí faltaba.
    static func usaAmiibo(titleID: String?) -> Bool {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar()
        // Longitud real antes de copiar (r90): las
        // claves de usos son title ID hex16 del
        // bundle y un juegoID guardado de megas se
        // copiaba escalar a escalar en cada render
        // (y por fila en detalleLista vía usosEn/
        // guardaDatos) para no casar nunca.
        guard let titleID, titleID.utf8.count == 16
        else { return false }
        return usos[mayusculasASCII(titleID)] != nil
    }

    /// Los amiibo que hacen algo en este juego, por nombre.
    static func paraJuego(titleID: String?) -> [Entrada] {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar()
        guard let titleID, titleID.utf8.count == 16
        else { return [] }
        let clave = mayusculasASCII(titleID)
        guard let por = usos[clave] else { return [] }
        if let guardada = paraJuegoCache[clave] { return guardada }
        let ordenados = por.keys.map { entrada(id: $0) }
            .map { ($0.titulo.lowercased(), $0) }
            .sorted(by: antesPorNombre)
            .map(\.1)
        if paraJuegoCache.count > 64 { paraJuegoCache = [:] }
        paraJuegoCache[clave] = ordenados
        return ordenados
    }

    /// Qué hace un amiibo en este juego, cada uso una vez.
    static func usosEn(titleID: String?, id: String) -> [String] {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar()
        guard let titleID, titleID.utf8.count == 16,
              id.utf8.count == 16,
              let lista = usos[mayusculasASCII(titleID)]?[minusculasASCII(id)]
        else { return [] }
        var salida: [String] = []
        for (w, _) in lista where w >= 0 && w < palabras.count {
            if !salida.contains(palabras[w]) { salida.append(palabras[w]) }
        }
        return salida
    }

    static func guardaDatos(titleID: String?, id: String) -> Bool {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar()
        guard let titleID, titleID.utf8.count == 16,
              id.utf8.count == 16,
              let lista = usos[mayusculasASCII(titleID)]?[minusculasASCII(id)]
        else { return false }
        return lista.contains { $0.1 }
    }

    static func serie(_ e: Entrada) -> String? { cerrojoBase.lock(); defer { cerrojoBase.unlock() }; cargar(); return series[e.codigoSerie] }
    static func tipo(_ e: Entrada) -> String? { cerrojoBase.lock(); defer { cerrojoBase.unlock() }; cargar(); return tipos[e.codigoTipo] }
    static func serieJuego(_ e: Entrada) -> String? {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar(); return seriesJuego[e.codigoSerieJuego]
    }

    /// «Link - Archer» como «Link (Archer)», como el original.
    static func mostrar(_ nombre: String) -> String {
        guard let r = nombre.range(of: " - ") else { return nombre }
        return String(nombre[..<r.lowerBound]) + " ("
            + String(nombre[r.upperBound...]) + ")"
    }

    /// El apodo que lee el juego: el personaje sin la variante, ≤10.
    /// Acepta el nombre crudo («Link - Archer») y el ya
    /// mostrado («Link (Archer)», que es lo que guarda la
    /// colección): sin esto el apodo salía «Link (Arch».
    /// Sin saltos ni controles: viaja en una línea clave=valor
    /// de la descripción y un salto inyectaría otra clave.
    static func apodo(_ nombre: String) -> String {
        // Solo el principio: buscar « - » en un nombre
        // guardado de megas lo recorría entero.
        // Por bytes (r56): prefix(4096) por grafemas
        // copiaba entero un grafema de marcas enorme.
        let nombre = textoAcotado(nombre, maximo: 4096)
        var base = nombre.range(of: " - ").map {
            String(nombre[..<$0.lowerBound])
        } ?? nombre
        if let parentesis = base.range(of: " (") {
            base = String(base[..<parentesis.lowerBound])
        }
        // Solo el principio útil (el apodo son 10): un
        // nombre guardado enorme se transformaba entero en
        // cada colocación.
        var limpio = ""
        var examinados = 0
        for caracter in base {
            examinados += caracter.unicodeScalars.count
            if examinados > 8192 { break }
            let trozo = ModsYTrucosAplicados
                .nombreVisibleSeguro(String(caracter))
            // trim() de Java, como AmiiboDb.nick: un NBSP
            // inicial se conserva y un U+0001 se recorta;
            // con .whitespaces el apodo salía otro.
            if limpio.isEmpty,
               ModKits.recortarJava(trozo).isEmpty {
                continue
            }
            limpio += trozo
            if limpio.count > 16 { break }
        }
        // Diez puntos de código, como AmiiboDb.nick (no
        // diez grafemas: un emoji con ZWJ pasaba de los 40
        // bytes que el motor guarda en name[41]), y recorte
        // tras cortar: «123456789 X» no queda «123456789 ».
        let recortado = ModKits.recortarJava(limpio)
        let corto = ModKits.recortarJava(
            String(String.UnicodeScalarView(
                recortado.unicodeScalars.prefix(10))))
        // Nombre guardado solo invisible/espacios: un
        // «name=» vacío en la descripción y el soporte
        // lo rechazaba sin decir por qué.
        return corto.isEmpty ? "amiibo" : corto
    }

    static func esHex(_ texto: String, _ largo: Int) -> Bool {
        // Bytes primero (r87): contar grafemas
        // recorría entero un ID guardado de megas
        // en cada comprobación; el hex válido es
        // ASCII y ocupa un byte por dígito.
        texto.utf8.count == largo
            && texto.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    static func buscar(_ texto: String, en lista: [Entrada]) -> [Entrada] {
        buscar(texto, en: lista, limite: Int.max).entradas
    }

    /// Buscar con límite (r94): la vista pinta 120
    /// filas y el total, pero buscar devolvía el
    /// array entero de coincidencias —1.332
    /// entradas copiadas por render y tecla—.
    static func buscar(
        _ texto: String, en lista: [Entrada], limite: Int
    ) -> (entradas: [Entrada], total: Int) {
        // trim() de Java, como la búsqueda del original, y
        // también la serie del juego (AmiiboPage.matches):
        // buscar por ella no encontraba nada aquí, y una
        // consulta de solo NBSP enseñaba todo en vez de
        // buscar el NBSP.
        let q = ModKits.recortarJava(consultaAcotada(texto))
            .lowercased()
        guard !q.isEmpty else {
            return (Array(lista.prefix(limite)), lista.count)
        }
        cerrojoBase.lock()
        cargar()
        if indiceBusqueda == nil {
            var indice: [String: (titulo: String,
                                  serie: String,
                                  serieJuego: String)] = [:]
            indice.reserveCapacity(porID.count)
            for e in porID.values {
                indice[e.id] = (
                    e.titulo.lowercased(),
                    series[e.codigoSerie]?.lowercased()
                        ?? "",
                    seriesJuego[e.codigoSerieJuego]?
                        .lowercased() ?? "")
            }
            indiceBusqueda = indice
        }
        let indice = indiceBusqueda ?? [:]
        cerrojoBase.unlock()
        // contains literal, como el de Java: el de Swift
        // casa formas canónicamente equivalentes y una
        // consulta descompuesta encontraba aquí lo que
        // allí no (gemelo del Find de r57) (r58).
        func contiene(_ texto: String) -> Bool {
            texto.range(of: q, options: .literal) != nil
        }
        var entradas: [Entrada] = []
        var total = 0
        for entrada in lista {
            let casa: Bool
            if let fila = indice[entrada.id] {
                casa = contiene(fila.titulo)
                    || contiene(entrada.id)
                    || contiene(fila.serie)
                    || contiene(fila.serieJuego)
            } else {
                // Entrada fuera de la tabla: como antes.
                casa = contiene(entrada.titulo.lowercased())
                    || contiene(entrada.id)
                    || (serie(entrada).map {
                            contiene($0.lowercased())
                        } ?? false)
                    || (serieJuego(entrada).map {
                            contiene($0.lowercased())
                        } ?? false)
            }
            if casa {
                total += 1
                if entradas.count < limite {
                    entradas.append(entrada)
                }
            }
        }
        return (entradas, total)
    }

    /// Serie, tipo, usos y guarda-datos de una fila
    /// de la lista en una sola pasada con cerrojo
    /// (r93): detalleLista llamaba a serie, tipo,
    /// usosEn y guardaDatos por fila —cuatro
    /// cerrojos, cargas y copias de titleID/id en
    /// mayúsculas/minúsculas por fila y render,
    /// 120 filas—.
    static func partesDetalle(_ e: Entrada,
                              titleID: String?) -> [String] {
        cerrojoBase.lock(); defer { cerrojoBase.unlock() }
        cargar()
        var partes: [String] = []
        if let serie = series[e.codigoSerie] {
            partes.append(serie)
        }
        if let tipo = tipos[e.codigoTipo] {
            partes.append(tipo)
        }
        if let titleID, titleID.utf8.count == 16,
           e.id.utf8.count == 16,
           let lista = usos[mayusculasASCII(titleID)]?[
               minusculasASCII(e.id)] {
            var salida: [String] = []
            for (w, _) in lista
            where w >= 0 && w < palabras.count {
                if !salida.contains(palabras[w]) {
                    salida.append(palabras[w])
                }
            }
            if !salida.isEmpty {
                partes.append(salida.joined(separator: "; "))
            }
            if lista.contains(where: { $0.1 }) {
                partes.append("el juego guarda datos en él")
            }
        }
        return partes
    }

    // MARK: - Volcado .bin (AmiiboBin)

    struct Volcado {
        let id: String
        let uid: String
        let descifrado: Bool
        let areaAccess: String?
        let areaHex: String?
    }

    /// Lo que un volcado dice sin claves; nil si no es de un amiibo.
    /// 532, 540 o 572 bytes (NTAG215 con o sin últimas páginas).
    static func leerVolcado(_ datos: Data) -> Volcado? {
        let b = [UInt8](datos)
        guard [532, 540, 572].contains(b.count) else { return nil }
        let descifrado = b[4] == 0xF1 && b[5] == 0x10 && b[6] == 0xFF
            && b[7] == 0xEE && b[0x28] == 0xA5
        let u = descifrado ? 0x1D4 : 0
        let en = descifrado ? 0x1DC : 0x54
        guard b[u] == 0x04 else { return nil }   // NXP
        let ultimo = b[en + 7]
        guard ultimo == 0x02 || ultimo == 0x03 else { return nil }
        let uid = hex([b[u], b[u + 1], b[u + 2], b[u + 4],
                       b[u + 5], b[u + 6], b[u + 7]])
        let id = hex(Array(b[en..<(en + 8)]))
        var access: String?
        var area: String?
        if descifrado, b[0x2C] & 0x20 != 0 {
            let acc = hex(Array(b[0xB6..<(0xB6 + 4)]))
            if acc != "00000000" {
                access = acc
                area = hex(Array(b[0xDC..<(0xDC + 0xD8)]))
            }
        }
        return Volcado(id: id, uid: uid, descifrado: descifrado,
                       areaAccess: access, areaHex: area)
    }

    static func hex(_ bytes: [UInt8]) -> String {
        ModKits.hexMinusculas(bytes)
    }

    /// Un UID nuevo de la lista, como el original: 7 bytes, el
    /// primero 0x04 (NXP, el fabricante de cada figura).
    static func uidNuevo() -> String {
        var bytes = (0..<7).map { _ in UInt8.random(in: 0...255) }
        bytes[0] = 0x04
        return hex(bytes)
    }

    // MARK: - Carpeta propia y descripción para el motor

    /// `Application Support/amiibo/own/<ID>-<UID>/`, como el original
    /// (`files/amiibo/own/`): ahí escribe el motor las áreas.
    static func carpetaPropia(id: String, uid: String) -> URL? {
        // ID/UID vienen de datos guardados: sin comprobarlos,
        // un «../» saldría de amiibo/own/.
        guard esHex(id, 16), esHex(uid, 14),
              let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let carpeta = base.appendingPathComponent(
            "amiibo/own/\(minusculasASCII(id))"
            + "-\(minusculasASCII(uid))",
            isDirectory: true)
        // Como enlace, el motor escribiría las áreas en la
        // carpeta apuntada y borrar el amiibo no las tocaría
        // (o resucitarían al reimportar).
        guard !PartidasJuegoView.esEnlace(carpeta),
              !PartidasJuegoView.esEnlace(base
                  .appendingPathComponent("amiibo/own",
                                          isDirectory: true)),
              !PartidasJuegoView.esEnlace(base
                  .appendingPathComponent("amiibo",
                                          isDirectory: true))
        else { return nil }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        // Y otra vez tras crear, como carpetaFotos: lo
        // creado no puede ser un enlace al que el motor
        // escriba las áreas. Y tiene que ser carpeta de
        // verdad: con un archivo en su sitio (o en
        // amiibo/own) crear fallaba en silencio y la
        // descripción mandaba al motor a escribir las
        // áreas en un archivo, sin persistir nada.
        guard !PartidasJuegoView.esEnlace(carpeta),
              (try? carpeta.resourceValues(
                  forKeys: [.isDirectoryKey]))?.isDirectory == true
        else { return nil }
        return carpeta
    }

    /// La descripción en líneas `clave=valor` que lee
    /// `peanuts_amiibo.c`, en el orden de AmiiboTag.describe
    /// (key/id/uid/name/mii/created/writes/written/today/
    /// dir/title/area…). Sin created/writes/written el
    /// motor ponía creado hoy, 0 escrituras y escrito hoy
    /// en cada colocación, y el common.txt que él mismo
    /// guarda en la carpeta no se leía de vuelta: el juego
    /// veía un amiibo recién registrado siempre.
    /// `miiHex` es el CharInfo del dueño (0x58 bytes en hex).
    // Formateador una vez con cerrojo (r94): se
    // creaba un DateFormatter por colocación;
    // DateFormatter no es seguro entre hilos, de
    // ahí el cerrojo al usarlo.
    private static let cerrojoFechaDescripcion = NSLock()
    private static let formateadorDescripcion: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static func fechaDescripcion(_ fecha: Date) -> String {
        cerrojoFechaDescripcion.lock()
        defer { cerrojoFechaDescripcion.unlock() }
        return formateadorDescripcion.string(from: fecha)
    }

    static func descripcion(amiibo: AmiiboVirtual, titleID: String?,
                            miiHex: String) -> String? {
        guard let idCrudo = amiibo.amiiboID, esHex(idCrudo, 16),
              let uidCrudo = amiibo.uid, esHex(uidCrudo, 14),
              titleID == nil || esHex(titleID ?? "", 16),
              esHex(miiHex, 0x58 * 2)
        else { return nil }
        // Hex ASCII ya validado: minúsculas por
        // bytes (r94).
        let id = minusculasASCII(idCrudo)
        let uid = minusculasASCII(uidCrudo)
        guard let carpeta = carpetaPropia(id: id, uid: uid)
        else { return nil }
        let ahora = Date()
        // Creado: cuando su carpeta propia nació (la primera
        // colocación; el original guarda el día en tag.txt).
        let creada = (try? carpeta.resourceValues(
            forKeys: [.creationDateKey]))?.creationDate ?? ahora
        // Escrituras y último día, del common.txt que el
        // motor guarda en la carpeta (AmiiboStore.common);
        // validado, que la carpeta es del jugador.
        var escrituras = 0
        var escrito: String?
        // props() del original decodifica con reemplazo:
        // un byte no UTF-8 en otra línea de common.txt
        // no puede tumbar writes/written y dejar el
        // amiibo como recién registrado.
        if let datos = carpeta.appendingPathComponent("common.txt")
            .datosSiNoPasaDe(65536) {
            let textoCrudo = ModKits.textoJavaUTF8(datos)
            // BOM/CRLF si la carpeta pasó por Windows:
            // writes/written no se leían y el juego veía
            // el amiibo recién registrado en cada colocación.
            let texto = textoCrudo.hasPrefix("\u{FEFF}")
                ? String(textoCrudo.dropFirst()) : textoCrudo
            // Trozos sin copiar línea y campos
            // (r94): lineasFisicas+split+map copiaba
            // cada línea de common.txt dos veces.
            for linea in ModKits.trozosFisicos(texto) {
                let par = linea.split(separator: "=",
                                      maxSplits: 1)
                guard par.count == 2 else { continue }
                // El valor recortado, como props() del
                // original (la clave no): «writes= 5» de
                // un common.txt editado/traído se leía
                // como 0 y el juego veía el amiibo recién
                // registrado (r44).
                // trim() de Java, como props(): un valor
                // con U+0001 delante vale allí y aquí se
                // leía como 0; con NBSP, al revés (r48).
                let valor = String(
                    ModKits.recortarJavaTrozo(par[1]))
                // props() del original pasa writes y
                // written tal cual al motor: aquí un
                // writes de más de 7 dígitos (o negativo)
                // volvía a 0 y una fecha anterior a 2000
                // se tiraba, y el juego veía el amiibo
                // recién registrado (r71). Se acota al
                // Int32 que lee el atoi del motor y
                // written viaja si es una línea sana.
                if par[0] == "writes" {
                    // atoi del motor: signo y dígitos,
                    // acotado a Int32; lo demás, 0.
                    var resto = valor[...]
                    let negativo = resto.first == "-"
                    if negativo || resto.first == "+" {
                        resto = resto.dropFirst()
                    }
                    escrituras = !resto.isEmpty
                        && resto.allSatisfy({
                            $0.isASCII && $0.isNumber
                        })
                        ? (negativo ? -1 : 1)
                            * min(Int(Int32.max),
                                  Int(resto.prefix(18)) ?? Int.max)
                        : 0
                } else if par[0] == "written",
                          !valor.isEmpty, valor.count <= 64,
                          valor.allSatisfy({
                              !$0.isNewline
                                  && $0.unicodeScalars.allSatisfy({
                                      $0.value >= 0x20
                                          && $0.value != 0x7F
                                  })
                          }) {
                    escrito = valor
                }
            }
        }
        var lineas = [
            "key=\(id)-\(uid)",
            "id=\(id)",
            "uid=\(uid)",
            "name=\(apodo(amiibo.nombre))",
            "mii=\(miiHex)",
            "created=\(fechaDescripcion(creada))",
            "writes=\(escrituras)",
        ]
        if let escrito { lineas.append("written=\(escrito)") }
        lineas.append("today=\(fechaDescripcion(ahora))")
        lineas.append("dir=\(carpeta.path)")
        if let titleID {
            lineas.append("title=\(mayusculasASCII(titleID))")
        }
        // Áreas que el motor ya guardó en la carpeta, y la que traía
        // el volcado descifrado si el motor aún no tiene la suya
        // (nunca se reemplaza la de Peanuts por reimportar, como el
        // original).
        var vistas: Set<String> = []
        // Candidatas filtradas al enumerar: cortar a
        // 4.096 hijos antes de filtrar dejaba fuera el
        // area-<access>.bin si enumeraba tras 4.096
        // archivos ajenos en la carpeta propia, y el
        // juego veía el amiibo sin sus datos (la clase
        // de los cheats de r44). El tope de examinados
        // acota una carpeta patológica.
        var archivos: [String] = []
        var examinadosArea = 0
        let enumeradorArea = FileManager.default.enumerator(
            at: carpeta, includingPropertiesForKeys: nil)
        // Hasta 100.000 examinados: pool por vuelta,
        // como en hijosSuperficiales/packExportable.
        while examinadosArea < 100_000 {
            let sigue = autoreleasepool { () -> Bool in
                guard let hijo = enumeradorArea?
                    .nextObject() as? URL
                else { return false }
                examinadosArea += 1
                enumeradorArea?.skipDescendants()
                let nombre = hijo.lastPathComponent
                // Prefiltro por bytes (r92): se plegaba
                // APFS cada uno de los hasta 100.000
                // hijos y se ordenaban todos los
                // area-*.bin, también los de access
                // inválido que el bucle final salta.
                // ASCII solo pliega la caja: prefijo,
                // sufijo, largo (5+8+4) y access hex
                // se deciden por bytes. Con no-ASCII
                // se pliega como antes (ſ y afines) y
                // el access se juzga igual que abajo,
                // antes de ordenar: las 64 válidas y
                // su orden no cambian.
                // Sin Array(nombre.utf8) ni arrays
                // de prefijo/sufijo por hijo (r94).
                if nombre.utf8.allSatisfy({ $0 < 128 }) {
                    func baja(_ b: UInt8) -> UInt8 {
                        (65...90).contains(b) ? b + 32 : b
                    }
                    if nombre.utf8.count == 17,
                       zip(nombre.utf8.prefix(5),
                           "area-".utf8).allSatisfy {
                           baja($0) == $1
                       },
                       zip(nombre.utf8.suffix(4),
                           ".bin".utf8).allSatisfy {
                           baja($0) == $1
                       },
                       ModKits.esHexASCII(
                           String(nombre.dropFirst(5)
                               .dropLast(4)),
                           minimo: 8, maximo: 8) {
                        archivos.append(nombre)
                    }
                } else {
                    let bajo = ModKits.plegadoAPFS(nombre)
                    if bajo.hasPrefix("area-"),
                       bajo.hasSuffix(".bin"),
                       esHex(String(nombre.dropFirst(5)
                           .dropLast(4)).lowercased(), 8) {
                        archivos.append(nombre)
                    }
                }
                return true
            }
            if !sigue { break }
        }
        // Tope de áreas: miles de area-*.bin metidos en la
        // carpeta propia hacían una descripción de megas
        // para el motor en cada colocación.
        for archivo in archivos.sorted(by: antesUTF16)
        where vistas.count < 64 {
            let access = minusculasASCII(
                String(archivo.dropFirst(5).dropLast(4)))
            guard esHex(access, 8),
                  !vistas.contains(access),
                  // Enlace dentro de la carpeta propia: su
                  // área salía de un archivo de fuera y el
                  // motor podía escribir a través de él.
                  !PartidasJuegoView.esEnlace(
                      carpeta.appendingPathComponent(archivo)),
                  // Con tope antes de cargar: un area-*.bin
                  // enorme en la carpeta se cargaba entero
                  // en memoria solo para contar sus bytes.
                  let datos = carpeta
                      .appendingPathComponent(archivo)
                      .datosSiNoPasaDe(0xD8),
                  // Corta también vale (AmiiboTag pasa de 1
                  // a 0xD8 bytes y el motor rellena ceros):
                  // exigir 0xD8 tiraba el área entera si el
                  // archivo quedó truncado, y el juego la
                  // veía sin datos.
                  !datos.isEmpty else { continue }
            lineas.append(
                "area=\(access):\(ModKits.hexMinusculas(datos))")
            vistas.insert(access)
        }
        if let access = amiibo.areaAccess, let area = amiibo.areaHex,
           esHex(access, 8), esHex(area, 0xD8 * 2),
           !vistas.contains(minusculasASCII(access)) {
            lineas.append(
                "area=\(minusculasASCII(access)):"
                + "\(minusculasASCII(area))")
        }
        return lineas.joined(separator: "\n") + "\n"
    }

    // MARK: - Soporte del motor (dlsym)

    private typealias FnColocar = @convention(c) (UnsafePointer<CChar>?) -> Int32
    private typealias FnEstado = @convention(c)
        (UnsafeMutablePointer<CChar>?, Int) -> Int
    private typealias FnQuitar = @convention(c) () -> Void

    /// Handle del proceso, abierto una vez: dlopen sin
    /// dlclose en cada estado/colocación sumaba una
    /// referencia por llamada.
    nonisolated(unsafe) private static let procesoDlopen:
        UnsafeMutableRawPointer? = dlopen(nil, RTLD_NOW)

    private static func simbolo<T>(_ nombre: String, como tipo: T.Type) -> T? {
        guard let proceso = procesoDlopen,
              let direccion = dlsym(proceso, nombre) else { return nil }
        return unsafeBitCast(direccion, to: T.self)
    }

    /// ¿Está el soporte del motor en esta compilación?
    static var soporteEnlazado: Bool {
        simbolo("nxhost_peanuts_amiibo_place", como: FnColocar.self) != nil
    }

    /// Coloca en el soporte: 1 el juego buscaba, 2 listo para la
    /// próxima búsqueda, 0 no se pudo (apagado para este juego, o
    /// descripción incompleta), -1 sin símbolo en esta compilación.
    static func colocar(_ descripcion: String) -> Int32 {
        guard let funcion = simbolo("nxhost_peanuts_amiibo_place",
                                    como: FnColocar.self) else { return -1 }
        return descripcion.withCString { funcion($0) }
    }

    /// Quita del soporte; false si el símbolo no está en
    /// esta compilación (quien llama no debe fingir que
    /// se quitó).
    @discardableResult
    static func quitar() -> Bool {
        guard let funcion = simbolo(
            "nxhost_peanuts_amiibo_remove", como: FnQuitar.self)
        else { return false }
        funcion()
        return true
    }

    struct EstadoSoporte {
        var activado = false
        var libreriaAbierta = false
        var buscando = false
        var busquedas = 0
        var buscandoMs = 0
        var enSoporte = ""
        var listo = ""
        var lecturas = 0
    }

    /// Estado del soporte (`nxhost_peanuts_amiibo_status`), o nil si
    /// el símbolo no está en esta compilación.
    static func estado() -> EstadoSoporte? {
        guard let funcion = simbolo("nxhost_peanuts_amiibo_status",
                                    como: FnEstado.self) else { return nil }
        var buffer = [CChar](repeating: 0, count: 1024)
        let largo = buffer.withUnsafeMutableBufferPointer {
            funcion($0.baseAddress, $0.count)
        }
        // El largo manda, como en salaDelMotor (r98):
        // ignorarlo parseaba un buffer a medias cuando
        // el motor devolvía error (<= 0) y fingía un
        // estado («vacío») que nadie había dicho; al
        // borrar, ese estado fingido no casaba el
        // amiibo en el soporte y se borraba sin quitarlo.
        guard largo > 0 else { return nil }
        var estado = EstadoSoporte()
        // Hasta el primer cero, sin fiarse de que el motor
        // termine en cero dentro del buffer: String(cString:)
        // leía fuera del array si lo llenaba entero.
        let textoEstado = String(decoding: buffer
            .prefix(min(largo, buffer.count))
            .prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
            as: UTF8.self)
        for lineaCruda in textoEstado.split(separator: "\n") {
            // CRLF (r98): «on=<id>\r» no casaba la clave
            // del borrado y «enabled=1\r» salía apagado.
            let linea = lineaCruda.hasSuffix("\r")
                ? lineaCruda.dropLast() : lineaCruda
            let partes = linea.split(separator: "=", maxSplits: 1)
                .map(String.init)
            guard partes.count == 2 else { continue }
            switch partes[0] {
            case "enabled": estado.activado = partes[1] == "1"
            case "lib": estado.libreriaAbierta = partes[1] == "1"
            case "state": estado.buscando = partes[1] == "1"
            case "search":
                estado.busquedas = min(max(Int(partes[1]) ?? 0, 0),
                                       1_000_000)
            case "searching_ms":
                estado.buscandoMs = min(max(Int(partes[1]) ?? 0, 0),
                                        86_400_000)
            case "on": estado.enSoporte = partes[1]
            case "ready": estado.listo = partes[1]
            case "reads":
                estado.lecturas = min(max(Int(partes[1]) ?? 0, 0),
                                      1_000_000)
            default: break
            }
        }
        return estado
    }

    // MARK: - Fotos (AmiiboPictures, solo con permiso)

    /// Fotos de amiibo: apagado por defecto; encendido, se baja la
    /// foto de AmiiboAPI cuando una página la muestra y se guarda.
    /// Solo si amiibo está encendido en algún sitio, como el original.
    static var fotosPermitidas: Bool {
        // Booleano de verdad, como FeedKits/ModKits
        // (r83): bool(forKey:) convierte «true»/1 en
        // sí y una preferencia restaurada/tocada con
        // otro tipo encendía la descarga de fotos sin
        // el sí del jugador.
        get {
            guard let numero = UserDefaults.standard
                    .object(forKey: "amiibo.pictures")
                    as? NSNumber,
                  ["c", "B"].contains(
                      String(cString: numero.objCType))
            else { return false }
            return numero.boolValue
        }
        set { UserDefaults.standard.set(newValue, forKey: "amiibo.pictures") }
    }

    private static func carpetaFotos() -> URL? {
        guard let base = FileManager.default.urls(
            for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        let carpeta = base.appendingPathComponent("amiibo", isDirectory: true)
        // Como enlace, la caché de fotos leía/borraba/
        // escribía en la carpeta apuntada; y crear antes
        // de mirar hacía nacer el destino de un enlace
        // colgante fuera de su sitio.
        guard !PartidasJuegoView.esEnlace(carpeta) else { return nil }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        // Carpeta de verdad, no un archivo en su sitio:
        // sin esto cada foto fallaba al guardarse y se
        // volvía a bajar en cada aparición de la fila.
        guard !PartidasJuegoView.esEnlace(carpeta),
              (try? carpeta.resourceValues(
                  forKeys: [.isDirectoryKey]))?.isDirectory == true
        else { return nil }
        return carpeta
    }

    /// ¿Imagen decodificable sin bomba de píxeles? El tope
    /// de bytes no basta: un PNG de 5 MiB puede declarar
    /// 30000×30000 y al decodificarlo para el avatar la app
    /// muere por memoria en cada arranque. Se miran las
    /// dimensiones en la cabecera, sin decodificar.
    static func esFotoSegura(_ datos: Data) -> Bool {
        guard let fuente = CGImageSourceCreateWithData(
                datos as CFData, nil)
        else { return false }
        // Todos los frames, no solo el primero: un APNG/GIF
        // de 5 MiB con cientos de frames de 25 Mpx pasaba
        // el tope mirando uno y al decodificar el avatar
        // la app moría por memoria en cada arranque.
        let frames = CGImageSourceGetCount(fuente)
        guard frames >= 1, frames <= 100 else { return false }
        var pixeles = 0
        for i in 0..<frames {
            guard let propiedades =
                    CGImageSourceCopyPropertiesAtIndex(
                        fuente, i, nil) as? [CFString: Any],
                  let ancho = propiedades[
                      kCGImagePropertyPixelWidth] as? Int,
                  let alto = propiedades[
                      kCGImagePropertyPixelHeight] as? Int,
                  ancho >= 1, alto >= 1,
                  ancho <= 8192, alto <= 8192
            else { return false }
            pixeles += ancho * alto
            guard pixeles <= 25_000_000 else { return false }
        }
        return true
    }

    /// La imagen decodificada solo a tamaño de pantalla:
    /// `UIImage(data:)` de una foto segura de 25 Mpx
    /// reservaba ~100 MB de bitmap para un avatar de 44 pt
    /// o una carátula de la cuadrícula, y varias visibles
    /// a la vez mataban la app por memoria. La miniatura
    /// de ImageIO decodifica ya reducida (primer frame si
    /// es animada, como la pinta `Image(uiImage:)`).
    /// Miniaturas ya decodificadas, por huella de los datos y
    /// lado: `imagenAcotada` se llama en el `body` (cuadrícula,
    /// avatares, fondo del editor, fondo en juego) y sin caché
    /// cada render re-parseaba la cabecera y re-decodificaba la
    /// foto entera reducida — al arrastrar un botón del editor
    /// o con el panel actualizándose cada 100 ms eso era
    /// decodificar un 1024 en cada tick, y en la cuadrícula
    /// todas las carátulas visibles en cada tecla de búsqueda.
    /// También se cachea el «no es foto segura» (una carátula
    /// de escaneo no validada se re-parseaba en cada render).
    /// NSCache es seguro entre hilos y suelta bajo presión de
    /// memoria; el coste es el bitmap aproximado.
    private final class CajaImagen {
        let imagen: UIImage?
        init(_ imagen: UIImage?) { self.imagen = imagen }
    }
    private static let cacheImagenes: NSCache<NSString, CajaImagen> = {
        let cache = NSCache<NSString, CajaImagen>()
        cache.totalCostLimit = 32 << 20
        cache.countLimit = 128
        return cache
    }()

    static func imagenAcotada(_ datos: Data,
                              maximoLado: Int) -> UIImage? {
        let lado = max(1, maximoLado)
        // La clave no hashea la foto entera: eso era el
        // trabajo que la caché venía a ahorrar, repetido en
        // cada render por cada carátula visible (hasta
        // 5 MiB × las de la cuadrícula en cada tecla de
        // búsqueda). Tamaño + principio, centro y final
        // (16 KiB cada uno) distinguen las fotos reales;
        // dos archivos distintos con esos tres trozos y el
        // tamaño idénticos compartirían miniatura.
        var huella = SHA256()
        let trozo = 16 * 1024
        huella.update(data: datos.prefix(trozo))
        if datos.count > trozo {
            // dropFirst, no subíndice entero: con un
            // Data rebanado (startIndex != 0) el centro
            // caía fuera de rango y crasheaba.
            let centro = datos.count / 2
            huella.update(data: datos.dropFirst(centro)
                .prefix(trozo))
            huella.update(data: datos.suffix(trozo))
        }
        let clave = ("\(datos.count)-"
            + ModKits.hexMinusculas(huella.finalize())
            + "-\(lado)") as NSString
        if let caja = cacheImagenes.object(forKey: clave) {
            return caja.imagen
        }
        var imagen: UIImage?
        if esFotoSegura(datos),
           let fuente = CGImageSourceCreateWithData(
               datos as CFData, nil),
           let miniatura = CGImageSourceCreateThumbnailAtIndex(
               fuente, 0, [
                   kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceCreateThumbnailWithTransform: true,
                   kCGImageSourceThumbnailMaxPixelSize: lado,
               ] as CFDictionary) {
            imagen = UIImage(cgImage: miniatura)
        }
        let coste = imagen.map {
            Int($0.size.width * $0.scale)
                * Int($0.size.height * $0.scale) * 4
        } ?? 64
        cacheImagenes.setObject(CajaImagen(imagen), forKey: clave,
                                cost: max(coste, 64))
        return imagen
    }

    /// Fotos amiibo ya leídas de la caché en disco, por ID: la
    /// fila se re-presenta al hacer scroll y cada vez se releía
    /// el PNG (hasta 4 MiB) y se re-validaba. Solo positivos y
    /// tras el permiso: apagar las fotos sigue sin enseñarlas.
    private final class CajaDatos {
        let datos: Data
        init(_ datos: Data) { self.datos = datos }
    }
    private static let cacheFotos: NSCache<NSString, CajaDatos> = {
        let cache = NSCache<NSString, CajaDatos>()
        cache.totalCostLimit = 16 << 20
        cache.countLimit = 64
        return cache
    }()

    private static func esPNG(_ datos: Data) -> Bool {
        datos.count > 8
            && [UInt8](datos.prefix(8))
                == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    }

    /// Una descarga por amiibo, como los LOCKS de
    /// AmiiboPictures: la misma foto pedida a la vez por
    /// varias filas bajaba varias veces (y un límite de
    /// GitHub ponía la pausa de 5 minutos para todas).
    private static let cerrojoFoto = NSLock()
    private static var fotosEnCurso:
        [String: (token: UUID, tarea: Task<Data?, Never>)] = [:]
    // Tope de descargas de foto distintas a la vez:
    // la coalescencia era por id y la tarea no se
    // cancela al desaparecer la fila, así que
    // recorrer la colección acumulaba una sesión
    // efímera (hasta 4 MiB de buffer) por fila vista
    // con red lenta (r71). La caché en disco no espera.
    private static var fotosBajando = 0
    private static var esperaFoto:
        [CheckedContinuation<Void, Never>] = []

    /// true con turno; false si la cola ya va llena.
    /// Sin tope, recorrer la colección con red lenta
    /// encolaba miles de continuaciones que seguían
    /// bajando fotos de filas ya fuera de pantalla
    /// durante horas (la tarea de la fila no se
    /// cancela al desaparecer): con tope, la fila que
    /// vuelva a verse lo pide de nuevo (r73).
    private static func esperarTurnoFoto() async -> Bool {
        cerrojoFoto.lock()
        if fotosBajando < 4 {
            fotosBajando += 1
            cerrojoFoto.unlock()
            return true
        }
        guard esperaFoto.count < 32 else {
            cerrojoFoto.unlock()
            return false
        }
        await withCheckedContinuation { continuacion in
            esperaFoto.append(continuacion)
            cerrojoFoto.unlock()
        }
        return true
    }

    private static func soltarTurnoFoto() {
        cerrojoFoto.lock()
        if esperaFoto.isEmpty {
            fotosBajando -= 1
            cerrojoFoto.unlock()
        } else {
            // El turno pasa al siguiente: fotosBajando
            // no cambia.
            let siguiente = esperaFoto.removeFirst()
            cerrojoFoto.unlock()
            siguiente.resume()
        }
    }

    /// La foto guardada, o la baja si hay permiso y amiibo está
    /// encendido en algún sitio. Sin respuesta de red se pausa todo
    /// 5 minutos; una foto que AmiiboAPI no tiene se anota un día.
    static func foto(id: String, amiiboEncendido: Bool) async -> Data? {
        guard fotosPermitidas, amiiboEncendido, esHex(id, 16)
        else { return nil }
        let clave = minusculasASCII(id)
        cerrojoFoto.lock()
        if let enCurso = fotosEnCurso[clave] {
            cerrojoFoto.unlock()
            return await enCurso.tarea.value
        }
        let token = UUID()
        let tarea = Task {
            await fotoSinCoalescer(id: clave,
                                   amiiboEncendido: amiiboEncendido)
        }
        fotosEnCurso[clave] = (token, tarea)
        cerrojoFoto.unlock()
        let datos = await tarea.value
        cerrojoFoto.lock()
        if fotosEnCurso[clave]?.token == token {
            fotosEnCurso[clave] = nil
        }
        cerrojoFoto.unlock()
        return datos
    }

    private static func fotoSinCoalescer(
        id: String, amiiboEncendido: Bool) async -> Data? {
        guard fotosPermitidas, amiiboEncendido, esHex(id, 16),
              let carpeta = carpetaFotos() else { return nil }
        let id = id.lowercased()
        if let caja = cacheFotos.object(forKey: id as NSString) {
            return caja.datos
        }
        let archivo = carpeta.appendingPathComponent("\(id).png")
        if let datos = archivo.datosSiNoPasaDe(4 * 1024 * 1024) {
            if esPNG(datos), esFotoSegura(datos) {
                cacheFotos.setObject(CajaDatos(datos),
                                     forKey: id as NSString,
                                     cost: datos.count)
                return datos
            }
            try? FileManager.default.removeItem(at: archivo)
        }
        let sinFoto = carpeta.appendingPathComponent("\(id).sin-foto")
        if let fecha = (try? FileManager.default.attributesOfItem(
                atPath: sinFoto.path))?[.modificationDate] as? Date,
           fecha <= Date(),
           Date().timeIntervalSince(fecha) < 24 * 3600 { return nil }
        let pausa = carpeta.appendingPathComponent(".offline")
        if let fecha = (try? FileManager.default.attributesOfItem(
                atPath: pausa.path))?[.modificationDate] as? Date,
           fecha <= Date(),
           Date().timeIntervalSince(fecha) < 5 * 60 { return nil }
        let urlTexto = "https://raw.githubusercontent.com/N3evin/AmiiboAPI"
            + "/master/images/icon_\(id.prefix(8))-\(id.dropFirst(8)).png"
        guard let url = URL(string: urlTexto) else { return nil }
        guard await esperarTurnoFoto() else { return nil }
        defer { soltarTurnoFoto() }
        // Permiso y pausa se miraron antes de encolar:
        // con la cola de r71, apagar las fotos o el
        // primer fallo (que escribe .offline) dejaba a
        // cientos de tareas ya encoladas bajando igual
        // al llegar su turno, justo lo que la pausa de
        // 5 minutos venía a evitar (r72).
        guard fotosPermitidas, amiiboEncendido else {
            return nil
        }
        if let fecha = (try? FileManager.default.attributesOfItem(
                atPath: pausa.path))?[.modificationDate] as? Date,
           fecha <= Date(),
           Date().timeIntervalSince(fecha) < 5 * 60 { return nil }
        do {
            var peticion = URLRequest(url: url)
            peticion.timeoutInterval = 15
            // Corte durante la transferencia, no después de
            // bajarla entera a disco.
            let (datos, respuesta) = try await ModKits
                .descargarAcotado(
                    peticion, maximo: 4 * 1024 * 1024,
                    anfitriones: ["raw.githubusercontent.com"])
            if let http = respuesta as? HTTPURLResponse,
               http.statusCode == 404 {
                // Atómico: sin él, un marcador enlace truncaba su destino.
                try? Data().write(to: sinFoto, options: .atomic)
                return nil
            }
            guard esPNG(datos), esFotoSegura(datos),
                  (respuesta as? HTTPURLResponse)?.statusCode == 200
            else {
                // Un 403/429/500 o una imagen que no vale
                // tampoco se reintenta en cada aparición de
                // la fila: sin pausa, recorrer la lista
                // bajaba la misma foto fallida una y otra
                // vez (y un límite de GitHub se hacía peor).
                try? Data().write(to: pausa, options: .atomic)
                return nil
            }
            try? datos.write(to: archivo, options: .atomic)
            cacheFotos.setObject(CajaDatos(datos),
                                 forKey: id as NSString,
                                 cost: datos.count)
            podarCacheFotos(carpeta)
            return datos
        } catch {
            try? Data().write(to: pausa, options: .atomic)
            return nil
        }
    }

    /// La caché de fotos vive en Caches (iOS puede purgarla
    /// y se vuelve a bajar), pero sin poda crecía sin tope:
    /// miles de amiibo a hasta 4 MiB llenaban el iPhone y
    /// la purga del sistema no llega hasta que falta
    /// espacio. Se conservan las más recientes hasta
    /// 64 MiB; borrar una solo cuesta volver a bajarla.
    private static func podarCacheFotos(_ carpeta: URL) {
        guard let hijos = hijosSuperficiales(
            carpeta, maximo: 10_000)?.hijos else { return }
        var fotos: [(url: URL, bytes: Int, fecha: Date)] = []
        var total = 0
        for hijo in hijos
        where hijo.pathExtension.lowercased() == "png" {
            // Solo archivos regulares: una carpeta llamada
            // «algo.png» en la caché se borraba entera,
            // recursiva, al podar por tamaño.
            let valores = try? hijo.resourceValues(forKeys: [
                .fileSizeKey, .contentModificationDateKey,
                .isRegularFileKey, .isSymbolicLinkKey])
            guard valores?.isRegularFile == true,
                  valores?.isSymbolicLink != true else { continue }
            let bytes = max(valores?.fileSize ?? 0, 0)
            // Saturar, como revisarArbolPartida: dos
            // sparse enormes en la caché sumaban más que
            // Int.max y la poda crasheaba al bajar una
            // foto, en cada foto nueva (r63).
            total = bytes > Int.max - total
                ? Int.max : total + bytes
            fotos.append((hijo, bytes,
                          valores?.contentModificationDate
                            ?? .distantPast))
        }
        guard total > 64 << 20 else { return }
        for foto in fotos.sorted(by: { $0.fecha < $1.fecha }) {
            guard total > 48 << 20 else { break }
            if (try? FileManager.default
                    .removeItem(at: foto.url)) != nil {
                total -= foto.bytes
            }
        }
    }
}
