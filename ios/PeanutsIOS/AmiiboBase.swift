import Darwin
import Foundation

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

    static func cargar() {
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
        porID = [:]; series = [:]; seriesJuego = [:]; tipos = [:]
        juegos = [:]; palabras = []; usos = [:]; titulosDe = [:]
        for linea in texto.split(separator: "\n", omittingEmptySubsequences: false) {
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
                let titulo = f[1].uppercased()
                for id in f[4].split(separator: ",").map(String.init) {
                    usos[titulo, default: [:]][id, default: []]
                        .append((w, f[3] == "1"))
                    titulosDe[id, default: []].insert(titulo)
                }
            default: break
            }
        }
    }

    static var total: Int { cargar(); return porID.count }

    static func todos() -> [Entrada] {
        cargar()
        return porID.values.sorted {
            $0.titulo.lowercased() == $1.titulo.lowercased()
                ? $0.id < $1.id
                : $0.titulo.lowercased() < $1.titulo.lowercased()
        }
    }

    /// La entrada de un ID; una hecha del ID si la tabla no lo conoce
    /// (un archivo de una figura más nueva), como el original.
    static func entrada(id: String) -> Entrada {
        cargar()
        let clave = id.lowercased()
        if let e = porID[clave] { return e }
        return Entrada(id: clave,
                       nombre: "amiibo \(clave.prefix(8)) \(clave.dropFirst(8))",
                       conocido: false)
    }

    static func usaAmiibo(titleID: String?) -> Bool {
        cargar()
        guard let titleID else { return false }
        return usos[titleID.uppercased()] != nil
    }

    /// Los amiibo que hacen algo en este juego, por nombre.
    static func paraJuego(titleID: String?) -> [Entrada] {
        cargar()
        guard let titleID, let por = usos[titleID.uppercased()]
        else { return [] }
        return por.keys.map { entrada(id: $0) }.sorted {
            $0.titulo.lowercased() < $1.titulo.lowercased()
        }
    }

    /// Qué hace un amiibo en este juego, cada uso una vez.
    static func usosEn(titleID: String?, id: String) -> [String] {
        cargar()
        guard let titleID,
              let lista = usos[titleID.uppercased()]?[id.lowercased()]
        else { return [] }
        var salida: [String] = []
        for (w, _) in lista where w >= 0 && w < palabras.count {
            if !salida.contains(palabras[w]) { salida.append(palabras[w]) }
        }
        return salida
    }

    static func guardaDatos(titleID: String?, id: String) -> Bool {
        cargar()
        guard let titleID,
              let lista = usos[titleID.uppercased()]?[id.lowercased()]
        else { return false }
        return lista.contains { $0.1 }
    }

    static func serie(_ e: Entrada) -> String? { cargar(); return series[e.codigoSerie] }
    static func tipo(_ e: Entrada) -> String? { cargar(); return tipos[e.codigoTipo] }
    static func serieJuego(_ e: Entrada) -> String? {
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
        var base = nombre.range(of: " - ").map {
            String(nombre[..<$0.lowerBound])
        } ?? nombre
        if let parentesis = base.range(of: " (") {
            base = String(base[..<parentesis.lowerBound])
        }
        let limpio = base.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0)
                ? " " : String($0)
        }.joined().trimmingCharacters(in: .whitespaces)
        return String(limpio.prefix(10))
    }

    static func esHex(_ texto: String, _ largo: Int) -> Bool {
        texto.count == largo
            && texto.allSatisfy { $0.isHexDigit }
    }

    static func buscar(_ texto: String, en lista: [Entrada]) -> [Entrada] {
        let q = texto.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return lista }
        return lista.filter {
            $0.titulo.lowercased().contains(q) || $0.id.contains(q)
                || (serie($0)?.lowercased().contains(q) ?? false)
        }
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
        bytes.map { String(format: "%02x", $0) }.joined()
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
            "amiibo/own/\(id.lowercased())-\(uid.lowercased())",
            isDirectory: true)
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        return carpeta
    }

    /// La descripción en líneas `clave=valor` que lee
    /// `peanuts_amiibo.c` (key/id/uid/name/mii/dir/title/area…).
    /// `miiHex` es el CharInfo del dueño (0x58 bytes en hex).
    static func descripcion(amiibo: AmiiboVirtual, titleID: String?,
                            miiHex: String) -> String? {
        guard let idCrudo = amiibo.amiiboID, esHex(idCrudo, 16),
              let uidCrudo = amiibo.uid, esHex(uidCrudo, 14),
              titleID == nil || esHex(titleID ?? "", 16),
              esHex(miiHex, 0x58 * 2)
        else { return nil }
        let id = idCrudo.lowercased()
        let uid = uidCrudo.lowercased()
        guard let carpeta = carpetaPropia(id: id, uid: uid)
        else { return nil }
        var lineas = [
            "key=\(id)-\(uid)",
            "id=\(id)",
            "uid=\(uid)",
            "name=\(apodo(amiibo.nombre))",
            "mii=\(miiHex)",
            "dir=\(carpeta.path)",
        ]
        if let titleID { lineas.append("title=\(titleID.uppercased())") }
        let hoy = DateFormatter()
        hoy.locale = Locale(identifier: "en_US_POSIX")
        hoy.dateFormat = "yyyy-MM-dd"
        lineas.append("today=\(hoy.string(from: Date()))")
        // Áreas que el motor ya guardó en la carpeta, y la que traía
        // el volcado descifrado si el motor aún no tiene la suya
        // (nunca se reemplaza la de Peanuts por reimportar, como el
        // original).
        var vistas: Set<String> = []
        let archivos = (try? FileManager.default.contentsOfDirectory(
            atPath: carpeta.path)) ?? []
        for archivo in archivos.sorted()
        where archivo.hasPrefix("area-") && archivo.hasSuffix(".bin") {
            let access = String(archivo.dropFirst(5).dropLast(4))
                .lowercased()
            guard esHex(access, 8),
                  !vistas.contains(access),
                  let datos = try? Data(contentsOf:
                      carpeta.appendingPathComponent(archivo)),
                  datos.count == 0xD8 else { continue }
            lineas.append("area=\(access):\(hex([UInt8](datos)))")
            vistas.insert(access)
        }
        if let access = amiibo.areaAccess, let area = amiibo.areaHex,
           esHex(access, 8), esHex(area, 0xD8 * 2),
           !vistas.contains(access.lowercased()) {
            lineas.append(
                "area=\(access.lowercased()):\(area.lowercased())")
        }
        return lineas.joined(separator: "\n") + "\n"
    }

    // MARK: - Soporte del motor (dlsym)

    private typealias FnColocar = @convention(c) (UnsafePointer<CChar>?) -> Int32
    private typealias FnEstado = @convention(c)
        (UnsafeMutablePointer<CChar>?, Int) -> Int
    private typealias FnQuitar = @convention(c) () -> Void

    private static func simbolo<T>(_ nombre: String, como tipo: T.Type) -> T? {
        guard let proceso = dlopen(nil, RTLD_NOW),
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

    static func quitar() {
        simbolo("nxhost_peanuts_amiibo_remove", como: FnQuitar.self)?()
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
        _ = buffer.withUnsafeMutableBufferPointer {
            funcion($0.baseAddress, $0.count)
        }
        var estado = EstadoSoporte()
        for linea in String(cString: buffer).split(separator: "\n") {
            let partes = linea.split(separator: "=", maxSplits: 1)
                .map(String.init)
            guard partes.count == 2 else { continue }
            switch partes[0] {
            case "enabled": estado.activado = partes[1] == "1"
            case "lib": estado.libreriaAbierta = partes[1] == "1"
            case "state": estado.buscando = partes[1] == "1"
            case "search": estado.busquedas = Int(partes[1]) ?? 0
            case "searching_ms": estado.buscandoMs = Int(partes[1]) ?? 0
            case "on": estado.enSoporte = partes[1]
            case "ready": estado.listo = partes[1]
            case "reads": estado.lecturas = Int(partes[1]) ?? 0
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
        get { UserDefaults.standard.bool(forKey: "amiibo.pictures") }
        set { UserDefaults.standard.set(newValue, forKey: "amiibo.pictures") }
    }

    private static func carpetaFotos() -> URL? {
        guard let base = FileManager.default.urls(
            for: .cachesDirectory, in: .userDomainMask).first
        else { return nil }
        let carpeta = base.appendingPathComponent("amiibo", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        return carpeta
    }

    private static func esPNG(_ datos: Data) -> Bool {
        datos.count > 8
            && [UInt8](datos.prefix(8))
                == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    }

    /// La foto guardada, o la baja si hay permiso y amiibo está
    /// encendido en algún sitio. Sin respuesta de red se pausa todo
    /// 5 minutos; una foto que AmiiboAPI no tiene se anota un día.
    static func foto(id: String, amiiboEncendido: Bool) async -> Data? {
        guard fotosPermitidas, amiiboEncendido, esHex(id, 16),
              let carpeta = carpetaFotos() else { return nil }
        let id = id.lowercased()
        let archivo = carpeta.appendingPathComponent("\(id).png")
        if let datos = try? Data(contentsOf: archivo) {
            if esPNG(datos) { return datos }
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
        do {
            var peticion = URLRequest(url: url)
            peticion.timeoutInterval = 15
            let (descargado, respuesta) = try await URLSession.shared
                .download(for: peticion)
            defer { try? FileManager.default.removeItem(at: descargado) }
            let tamanoDescarga = (try? descargado.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
            guard tamanoDescarga <= 4 * 1024 * 1024,
                  let datos = try? Data(contentsOf: descargado)
            else { return nil }
            if let http = respuesta as? HTTPURLResponse,
               http.statusCode == 404 {
                try? Data().write(to: sinFoto)
                return nil
            }
            guard esPNG(datos),
                  (respuesta as? HTTPURLResponse)?.statusCode == 200
            else { return nil }
            try? datos.write(to: archivo, options: .atomic)
            return datos
        } catch {
            try? Data().write(to: pausa)
            return nil
        }
    }
}
