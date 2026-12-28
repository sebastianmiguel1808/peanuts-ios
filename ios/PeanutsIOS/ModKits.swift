import CryptoKit
import Foundation

/// «Get mods», mod kits y disposiciones de mod, traducción de
/// `mods/ModCatalog.java`, `mods/ModSource.java`,
/// `build/ModKits.java`, `mods/ModPort.java` y el detector de
/// `mods/ModImporter.java` del original 0.2.3.
///
/// - Peanuts no tiene catálogo de mods que descargue mods: «Get
///   mods» enseña los probados y **Obtener** abre la página de
///   descarga del mod en el navegador. La app nunca descarga un
///   mod ni un truco.
/// - Lo único que baja para mods es el mod kit (la receta que
///   convierte un mod de otra versión), de las releases del
///   original, solo tras el sí del jugador, con la lista firmada
///   (ECDSA P-256, la clave pública de `kits/signing-key.pub`) y
///   el SHA-256 de cada kit comprobado. Un kit es solo datos.
/// - La receta se analiza y se planifica aquí (qué archivos van
///   dónde); aplicar sus ediciones sobre los archivos del juego
///   (texto, texturas, paneles) necesita la RomFS del juego y la
///   instalación de mods del motor, y se declara.
enum ModKits {
    /// Nivel de receta que esta app sabe leer (ModPort.LEVEL).
    static let nivelReceta = 2
    static let maxKit = 1 << 20
    static let maxLista = 1 << 20
    /// La release de kits de la línea 0.2 (Kits.tag del original).
    static let base = "https://github.com/igawa6/peanuts-native"
        + "/releases/download/kits-0.2/"
    private static let anfitriones = ["github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com"]
    /// Clave pública de las releases (kits/signing-key.pub del
    /// original, SPKI en base64): con ella se verifica la lista.
    private static let clavePublicaSPKI =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEqiFdh7Ic5uuyMd0tgHXulOuZ6wxe"
        + "m+5QKSmoWn/CqFn4naBB2gByWWcYMVR2Ot5JiLeIFB4pKC32Puf2FTp31g=="

    // MARK: Permiso del jugador

    /// Descargas de mod kits: apagadas hasta el sí del jugador
    /// (Kits.allowed del original; un archivo `allowed` allí, una
    /// preferencia aquí).
    static var permitido: Bool {
        get { UserDefaults.standard.bool(forKey: "modkits.allowed") }
        set { UserDefaults.standard.set(newValue, forKey: "modkits.allowed") }
    }

    // MARK: La lista firmada (modkits.tsv)

    struct Kit: Identifiable, Equatable {
        let titleID: String
        let port: String
        let version: String
        let fecha: String
        let necesita: Int
        let archivo: String
        let tamano: Int
        let sha256: String
        var id: String { "\(titleID)/\(port)/\(version)" }
        var corre: Bool { necesita <= ModKits.nivelReceta }
    }

    struct ModConKit: Equatable {
        let titleID: String
        let port: String
        let nombre: String
        var coincide: [String] = []
    }

    struct Nota: Equatable {
        let titleID: String
        let port: String
        let version: String
        let tipo: String
        let texto: String
    }

    struct Libro {
        var kits: [Kit] = []
        var mods: [ModConKit] = []
        var notas: [Nota] = []
        var entradas: [[String]] = []   // filas del catálogo, tal cual
    }

    /// Análisis estricto como `ModKits.parse`: una fila mal formada
    /// anula la lista entera; una clase que esta app no conoce se
    /// salta (una lista sirve a toda la línea).
    static func analizarLista(_ texto: String) -> Libro? {
        let cabecera = "# mod kits\tformat 1"
        guard texto.hasPrefix(cabecera + "\n") else { return nil }
        var libro = Libro()
        for linea in texto.dropFirst(cabecera.count + 1)
            .split(separator: "\n", omittingEmptySubsequences: false) {
            if linea.isEmpty { continue }
            let c = linea.split(separator: "\t",
                                omittingEmptySubsequences: false)
                .map(String.init)
            guard c.count >= 4,
                  c[0].range(of: "^[a-z]{1,16}$",
                             options: .regularExpression) != nil,
                  c[1].range(of: "^[0-9A-F]{16}$",
                             options: .regularExpression) != nil,
                  c[2].range(of: "^[a-z0-9-]{1,32}$",
                             options: .regularExpression) != nil,
                  !c[3].isEmpty else { return nil }
            if c[0] == "mod", c.count == 4 {
                libro.mods.append(ModConKit(titleID: c[1], port: c[2],
                                            nombre: c[3]))
                continue
            }
            if c[0] == "match", c.count == 4 {
                guard var ultimo = libro.mods.last,
                      ultimo.titleID == c[1], ultimo.port == c[2],
                      !c[3].hasPrefix("/"), !c[3].contains("..")
                else { return nil }
                ultimo.coincide.append(c[3])
                libro.mods[libro.mods.count - 1] = ultimo
                continue
            }
            if c[0] == "entry" {
                if c.count >= 5 { libro.entradas.append(c) }
                continue
            }
            guard ["kit", "note", "mod", "match"].contains(c[0])
            else { continue }
            guard c[3].range(of: "^(0|[1-9]\\d{0,2})\\.(0|[1-9]\\d{0,2})\\.(0|[1-9]\\d{0,2})$",
                             options: .regularExpression) != nil
            else { return nil }
            if c[0] == "kit", c.count == 9 {
                guard c[4].range(of: "^\\d{4}-\\d{2}-\\d{2}$",
                                 options: .regularExpression) != nil,
                      let necesita = Int(c[5]), necesita >= 1,
                      c[8].range(of: "^[0-9a-f]{64}$",
                                 options: .regularExpression) != nil,
                      let tamano = Int(c[7]), tamano >= 1,
                      tamano <= maxKit,
                      c[6] == "modkit-\(c[1])-\(c[2])-\(c[8].prefix(12)).zip",
                      !libro.kits.contains(where: {
                          $0.titleID == c[1] && $0.port == c[2]
                              && $0.version == c[3]
                      })
                else { return nil }
                libro.kits.append(Kit(
                    titleID: c[1], port: c[2], version: c[3],
                    fecha: c[4], necesita: necesita, archivo: c[6],
                    tamano: tamano, sha256: c[8]))
            } else if c[0] == "note", c.count >= 6 {
                libro.notas.append(Nota(titleID: c[1], port: c[2],
                                        version: c[3], tipo: c[4],
                                        texto: c[5]))
            } else {
                return nil
            }
        }
        return libro
    }

    /// ¿La clave de las releases firmó estos bytes? ECDSA P-256
    /// sobre SHA-256, firma DER (Kits.signed del original).
    static func firmado(_ datos: Data, firma: Data) -> Bool {
        guard let spki = Data(base64Encoded: clavePublicaSPKI),
              spki.count >= 65,
              let clave = try? P256.Signing.PublicKey(
                  x963Representation: spki.suffix(65)),
              let firmaECDSA = try? P256.Signing.ECDSASignature(
                  derRepresentation: firma)
        else { return false }
        return clave.isValidSignature(firmaECDSA, for: datos)
    }

    private static func carpeta() -> URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let carpeta = base.appendingPathComponent("modkits",
                                                  isDirectory: true)
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        return carpeta
    }

    /// La lista guardada de la última descarga verificada, sin red.
    static func libroGuardado() -> Libro? {
        guard let carpeta = carpeta(),
              let texto = try? String(
                  contentsOf: carpeta.appendingPathComponent("modkits.tsv"),
                  encoding: .utf8)
        else { return nil }
        return analizarLista(texto)
    }

    enum ErrorKits: Error {
        case mensaje(String)
        var texto: String {
            switch self { case .mensaje(let m): return m }
        }
    }

    /// Baja la lista firmada y el kit más nuevo utilizable de cada
    /// puerto que falte. Solo con permiso; la lista en mano se queda
    /// si la nueva no llega, no está firmada, está mal formada o es
    /// anterior (las releases solo añaden).
    static func actualizar() async throws -> Libro {
        guard permitido else {
            throw ErrorKits.mensaje(
                "Las descargas de mod kits están apagadas.")
        }
        let datos = try await bajarFirmado("modkits.tsv", maximo: maxLista)
        guard let texto = String(data: datos, encoding: .utf8),
              let nuevo = analizarLista(texto) else {
            throw ErrorKits.mensaje(
                "La lista de mod kits de las releases no es una lista: "
                + "se queda la que había.")
        }
        if let guardado = libroGuardado(),
           !cubre(nuevo, guardado) {
            throw ErrorKits.mensaje(
                "La lista de las releases es anterior a la que ya hay: "
                + "se queda la que había.")
        }
        guard let carpeta = carpeta() else {
            throw ErrorKits.mensaje("No hay dónde guardar la lista.")
        }
        do {
            try datos.write(
                to: carpeta.appendingPathComponent("modkits.tsv"),
                options: .atomic)
        } catch {
            throw ErrorKits.mensaje(
                "La lista se comprobó pero no se pudo guardar: "
                + "se queda la que había.")
        }
        for kit in nuevo.kits where esElMasNuevo(kit, en: nuevo)
            && kit.corre && !estaAqui(kit) {
            try? await descargar(kit)
        }
        return nuevo
    }

    private static func cubre(_ nuevo: Libro, _ guardado: Libro) -> Bool {
        // Kits con su huella y mods con kit: una lista
        // anterior que quite mods o cambie un sha con la
        // misma versión no es «la misma o más nueva».
        guardado.kits.allSatisfy { viejo in
            nuevo.kits.contains {
                $0.titleID == viejo.titleID && $0.port == viejo.port
                    && $0.version == viejo.version
                    && $0.sha256 == viejo.sha256
            }
        } && guardado.mods.allSatisfy { viejo in
            nuevo.mods.contains {
                $0.titleID == viejo.titleID && $0.port == viejo.port
            }
        }
    }

    static func compararVersiones(_ a: String, _ b: String) -> Int {
        // Como CompanionFile.compareVersions: trozos por
        // punto y guión, número inicial de cada trozo. Antes
        // «1.0-beta» valía 1.0 y «2a» valía 0: bajar de
        // versión podía pasar por subir.
        func trozos(_ texto: String) -> [Int] {
            texto.split(whereSeparator: { $0 == "." || $0 == "-" })
                .map { trozo in
                    Int(trozo.prefix(while: { $0.isNumber })) ?? 0
                }
        }
        let x = trozos(a)
        let y = trozos(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0
            let q = i < y.count ? y[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }

    private static func esElMasNuevo(_ kit: Kit, en libro: Libro) -> Bool {
        !libro.kits.contains {
            $0.titleID == kit.titleID && $0.port == kit.port && $0.corre
                && compararVersiones($0.version, kit.version) > 0
        }
    }

    /// El kit más nuevo que esta app puede correr, si lo hay.
    static func masNuevo(titleID: String, port: String,
                         en libro: Libro) -> Kit? {
        libro.kits.filter {
            $0.titleID == titleID.uppercased() && $0.port == port && $0.corre
        }.max { compararVersiones($0.version, $1.version) < 0 }
    }

    static func estaAqui(_ kit: Kit) -> Bool {
        bytes(kit) != nil
    }

    private static func archivoCache(_ kit: Kit) -> URL? {
        carpeta()?.appendingPathComponent("\(kit.sha256).zip")
    }

    /// Los bytes del kit si están aquí y son los que nombra la lista.
    static func bytes(_ kit: Kit) -> Data? {
        guard let url = archivoCache(kit),
              let datos = url.datosSiNoPasaDe(maxKit),
              sha256Hex(datos) == kit.sha256 else { return nil }
        return datos
    }

    static func sha256Hex(_ datos: Data) -> String {
        SHA256.hash(data: datos)
            .map { String(format: "%02x", $0) }.joined()
    }

    /// Baja un kit y lo guarda tras comprobar tamaño, huella y que
    /// dentro solo va su receta. Solo con permiso.
    static func descargar(_ kit: Kit) async throws {
        guard permitido else {
            throw ErrorKits.mensaje(
                "Las descargas de mod kits están apagadas.")
        }
        let datos = try await bajar(kit.archivo, maximo: kit.tamano)
        try guardar(datos, de: kit)
    }

    /// Un kit de un archivo traído de otro dispositivo: solo entra
    /// si una lista de confianza nombra su SHA-256.
    static func importarArchivo(_ datos: Data) throws -> Kit {
        guard let libro = libroGuardado() else {
            throw ErrorKits.mensaje(
                "Sin lista de mod kits no hay con qué comprobar ese "
                + "archivo. Permite las descargas y comprueba una vez, "
                + "o trae el kit con su lista.")
        }
        let huella = sha256Hex(datos)
        guard let kit = libro.kits.first(where: { $0.sha256 == huella })
        else {
            throw ErrorKits.mensaje(
                "Ese archivo no es un mod kit de la lista.")
        }
        guard kit.corre else {
            throw ErrorKits.mensaje(
                "La versión \(kit.version) de este mod kit necesita un "
                + "Peanuts Native más nuevo.")
        }
        try guardar(datos, de: kit)
        return kit
    }

    private static func guardar(_ datos: Data, de kit: Kit) throws {
        guard datos.count == kit.tamano, sha256Hex(datos) == kit.sha256
        else {
            throw ErrorKits.mensaje(
                "\(kit.archivo) no coincide con su huella; se ha descartado.")
        }
        _ = try receta(de: datos, kit: kit)
        guard let url = archivoCache(kit) else {
            throw ErrorKits.mensaje("No hay dónde guardar el kit.")
        }
        try datos.write(to: url, options: .atomic)
    }

    // MARK: Red (solo anfitriones de GitHub, HTTPS)

    private final class SoloAnfitriones: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            let bien = request.url?.scheme == "https"
                && ModKits.anfitriones.contains(request.url?.host ?? "")
            completionHandler(bien ? request : nil)
        }
    }

    private static func bajar(_ nombre: String, maximo: Int) async throws -> Data {
        guard let url = URL(string: base + nombre) else {
            throw ErrorKits.mensaje("Dirección de kits no válida.")
        }
        var peticion = URLRequest(url: url)
        peticion.timeoutInterval = 30
        let sesion = URLSession(configuration: .ephemeral,
                                delegate: SoloAnfitriones(),
                                delegateQueue: nil)
        defer { sesion.finishTasksAndInvalidate() }
        // A archivo primero: el tope se comprueba por tamaño
        // antes de cargar la respuesta en memoria (una
        // respuesta enorme mataba la app en LiveContainer).
        let (archivo, respuesta) = try await sesion.download(for: peticion)
        defer { try? FileManager.default.removeItem(at: archivo) }
        let tamanoArchivo = (try? archivo.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
        guard tamanoArchivo <= maximo else {
            throw ErrorKits.mensaje("La respuesta es demasiado grande: rechazada.")
        }
        let datos = try Data(contentsOf: archivo)
        if let http = respuesta as? HTTPURLResponse {
            guard (200...299).contains(http.statusCode) else {
                throw ErrorKits.mensaje(
                    "El servidor respondió \(http.statusCode).")
            }
            guard http.url?.scheme == "https",
                  anfitriones.contains(http.url?.host ?? "") else {
                throw ErrorKits.mensaje(
                    "La descarga salió de GitHub: rechazada.")
            }
        }
        guard datos.count <= maximo else {
            throw ErrorKits.mensaje("La respuesta es demasiado grande: rechazada.")
        }
        return datos
    }

    private static func bajarFirmado(_ nombre: String,
                                     maximo: Int) async throws -> Data {
        let datos = try await bajar(nombre, maximo: maximo)
        let firma = try await bajar(nombre + ".sig", maximo: 4096)
        guard firmado(datos, firma: firma) else {
            throw ErrorKits.mensaje(
                "\(nombre) no está firmado con la clave de las releases.")
        }
        return datos
    }

    // MARK: La receta (ModPort)

    struct Receta {
        let port: String
        var nombre = ""
        var coincide: [String] = []
        var filas: [[String]] = []   // filas tal cual, sin comentarios
        var nivelNecesario = 1
    }

    private static let filasNivel1: Set<String> = [
        "name", "match", "drop", "move", "text", "texture", "gamefile"]
    private static let filasNivel2: Set<String> = [
        "newtexture", "frame", "cup", "track", "pane", "textpane",
        "member", "menutext", "song"]

    /// La receta dentro de un kit, comprobada otra vez: solo
    /// `kit.tsv` y la receta de ese puerto, y kit.tsv dice lo que
    /// la lista dice.
    static func receta(de zip: Data, kit: Kit) throws -> Receta {
        guard let entradas = try? ZipPnc.leer(zip) else {
            throw ErrorKits.mensaje("El kit no es un zip que esta app lea.")
        }
        let esperada = "dm/games/\(kit.titleID)/mod_ports/\(kit.port).tsv"
        var archivos: [String: Data] = [:]
        for entrada in entradas {
            guard entrada.nombre == "kit.tsv"
                    || entrada.nombre == esperada else {
                throw ErrorKits.mensaje(
                    "El kit trae más que su receta (\(entrada.nombre)).")
            }
            guard entrada.datos.count <= maxKit,
                  archivos[entrada.nombre] == nil else {
                throw ErrorKits.mensaje("El kit está dañado.")
            }
            archivos[entrada.nombre] = entrada.datos
        }
        guard let kitTsv = archivos["kit.tsv"],
              let recetaDatos = archivos[esperada],
              let textoKit = String(data: kitTsv, encoding: .utf8),
              let textoReceta = String(data: recetaDatos, encoding: .utf8)
        else { throw ErrorKits.mensaje("Eso no es un mod kit.") }
        let quiere = "format\t1\nkind\tmod\ntitle_id\t\(kit.titleID)\n"
            + "port\t\(kit.port)\nversion\t\(kit.version)\n"
            + "needs\t\(kit.necesita)\n"
            + "file\t\(esperada)\t\(sha256Hex(recetaDatos))\n"
        guard textoKit == quiere else {
            throw ErrorKits.mensaje("El kit.tsv no es el de este kit.")
        }
        return try analizarReceta(textoReceta, port: kit.port)
    }

    static func analizarReceta(_ texto: String, port: String) throws -> Receta {
        var receta = Receta(port: port)
        for linea in texto.split(separator: "\n",
                                 omittingEmptySubsequences: false) {
            let limpia = linea.trimmingCharacters(in: .whitespaces)
            if limpia.isEmpty || limpia.hasPrefix("#") { continue }
            let c = linea.split(separator: "\t",
                                omittingEmptySubsequences: false)
                .map(String.init)
            guard let clase = c.first,
                  filasNivel1.contains(clase) || filasNivel2.contains(clase)
            else {
                throw ErrorKits.mensaje(
                    "Fila de receta que esta app no conoce: \(limpia)")
            }
            if filasNivel2.contains(clase) { receta.nivelNecesario = 2 }
            if clase == "name", c.count >= 2 { receta.nombre = c[1] }
            if clase == "match", c.count >= 2 { receta.coincide.append(c[1]) }
            receta.filas.append(c)
        }
        return receta
    }

    /// El plan de archivos de la receta sobre los nombres del mod:
    /// qué va a dónde y qué queda fuera. Las filas que editan
    /// archivos del juego (text/texture/pane/…) se cuentan y se
    /// declaran: aplicarlas necesita la RomFS del juego.
    struct Plan {
        var movimientos: [(de: String, a: String)] = []
        var quedanFuera: [String] = []
        var edicionesDelJuego = 0
    }

    static func plan(receta: Receta, archivosDelMod: [String]) -> Plan {
        var plan = Plan()
        var movidos: Set<String> = []
        let patronesFuera = receta.filas.filter { $0.first == "drop" }
            .compactMap { $0.count >= 2 ? $0[1] : nil }
        for fila in receta.filas {
            switch fila.first {
            case "move" where fila.count >= 3:
                let de = fila[1], a = fila[2]
                if de.hasSuffix("/") {
                    for archivo in archivosDelMod where archivo.hasPrefix(de) {
                        plan.movimientos.append(
                            (archivo, a + String(archivo.dropFirst(de.count))))
                        movidos.insert(archivo)
                    }
                } else if archivosDelMod.contains(de) {
                    plan.movimientos.append((de, a))
                    movidos.insert(de)
                }
            case "text", "texture", "newtexture", "frame", "pane",
                 "textpane", "member", "menutext", "song", "cup",
                 "track", "gamefile":
                plan.edicionesDelJuego += 1
            default:
                break
            }
        }
        for archivo in archivosDelMod where !movidos.contains(archivo) {
            if patronesFuera.contains(where: {
                patronCoincide($0, con: archivo)
            }) {
                plan.quedanFuera.append(archivo)
            }
        }
        return plan
    }

    /// `*` dentro de una parte de la ruta, `**` entre partes.
    static func patronCoincide(_ patron: String, con ruta: String) -> Bool {
        func partes(_ texto: String) -> [String] {
            texto.split(separator: "/", omittingEmptySubsequences: false)
                .map(String.init)
        }
        func parteCoincide(_ patron: String, _ texto: String) -> Bool {
            // Glob de una parte, sin recursión exponencial.
            let p = Array(patron), t = Array(texto)
            var pi = 0, ti = 0, estrella = -1, marca = 0
            while ti < t.count {
                if pi < p.count, p[pi] == t[ti] {
                    pi += 1; ti += 1
                } else if pi < p.count, p[pi] == "*" {
                    estrella = pi; marca = ti; pi += 1
                } else if estrella >= 0 {
                    pi = estrella + 1; marca += 1; ti = marca
                } else {
                    return false
                }
            }
            while pi < p.count, p[pi] == "*" { pi += 1 }
            return pi == p.count
        }
        let pp = partes(patron), rp = partes(ruta)
        func rec(_ i: Int, _ j: Int) -> Bool {
            if i == pp.count { return j == rp.count }
            if pp[i] == "**" {
                return (j...rp.count).contains { rec(i + 1, $0) }
            }
            guard j < rp.count, parteCoincide(pp[i], rp[j])
            else { return false }
            return rec(i + 1, j + 1)
        }
        return rec(0, 0)
    }

    // MARK: Catálogo «Get mods» (ModCatalog)

    struct EstadoCatalogo: Equatable {
        let mod: String
        let juego: String
        let estado: String   // works / broken / port / build / untested
        let fecha: String
        let dispositivo: String
        let dice: String
        let por: String?
    }

    struct EntradaCatalogo: Identifiable, Equatable {
        let titleID: String
        let id: String
        var nombre = ""
        var por = ""
        var sitio: String?
        var licencia: String?
        var kit: String?
        var paginaDescarga: String?
        var estados: [EstadoCatalogo] = []
        var clave: String { "\(titleID)/\(id)" }

        func estado(en versionJuego: String?) -> EstadoCatalogo? {
            guard let versionJuego else { return nil }
            return estados.filter { $0.juego == versionJuego }
                .max { ModKits.compararVersiones($0.mod, $1.mod) < 0 }
        }
    }

    static func httpsValida(_ texto: String) -> Bool {
        texto.range(of: "^https://[a-z0-9.-]+\\.[a-z]{2,}(/[^\\s@]*)?$",
                    options: .regularExpression) != nil
    }

    /// Las entradas del catálogo de las filas de la lista; una mal
    /// formada deja fuera esa entrada y ninguna otra.
    static func catalogo(de libro: Libro) -> [EntradaCatalogo] {
        var todas: [String: EntradaCatalogo] = [:]
        var orden: [String] = []
        var malas: Set<String> = []
        for c in libro.entradas {
            guard c.count >= 5, c[0] == "entry",
                  c[1].range(of: "^[0-9A-F]{16}$",
                             options: .regularExpression) != nil,
                  c[2].range(of: "^[a-z0-9-]{1,32}$",
                             options: .regularExpression) != nil
            else { continue }
            let clave = "\(c[1])/\(c[2])"
            if todas[clave] == nil {
                todas[clave] = EntradaCatalogo(titleID: c[1], id: c[2])
                orden.append(clave)
            }
            let v = Array(c.dropFirst(4))
            switch c[3] {
            case "name": todas[clave]?.nombre = v[0]
            case "by": todas[clave]?.por = v[0]
            case "site":
                if httpsValida(v[0]) { todas[clave]?.sitio = v[0] }
                else { malas.insert(clave) }
            case "license": todas[clave]?.licencia = v[0]
            case "kit":
                if v[0].range(of: "^[a-z0-9-]{1,32}$",
                              options: .regularExpression) != nil {
                    todas[clave]?.kit = v[0]
                } else { malas.insert(clave) }
            case "source":
                // Solo se conoce «page»: la página de descarga del
                // mod, que abre el navegador. Otro tipo se salta.
                if v.first == "page" {
                    if v.count >= 2, httpsValida(v[1]) {
                        todas[clave]?.paginaDescarga = v[1]
                    } else { malas.insert(clave) }
                }
            case "status":
                if v.count >= 6,
                   v[0].range(of: "^\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}$",
                              options: .regularExpression) != nil,
                   v[1].range(of: "^\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}$",
                              options: .regularExpression) != nil,
                   v[3].range(of: "^\\d{4}-\\d{2}-\\d{2}$",
                              options: .regularExpression) != nil {
                    todas[clave]?.estados.append(EstadoCatalogo(
                        mod: v[0], juego: v[1], estado: v[2],
                        fecha: v[3], dispositivo: v[4], dice: v[5],
                        por: v.count > 6 ? v[6] : nil))
                } else { malas.insert(clave) }
            default:
                break   // un campo de una versión posterior
            }
        }
        return orden.compactMap { clave in
            guard let e = todas[clave], !malas.contains(clave),
                  !e.nombre.isEmpty, !e.por.isEmpty,
                  e.paginaDescarga != nil, !e.estados.isEmpty
            else { return nil }
            return e
        }
    }

    static func catalogo(titleID: String) -> [EntradaCatalogo] {
        guard let libro = libroGuardado() else { return [] }
        return catalogo(de: libro)
            .filter { $0.titleID == titleID.uppercased() }
    }

    /// El mod con kit que un conjunto de nombres de archivo es, si
    /// lo es (ModKits.of): cada fila match tiene que estar.
    static func modConKit(titleID: String, nombres: [String]) -> ModConKit? {
        guard let libro = libroGuardado() else { return nil }
        return libro.mods.first { mod in
            mod.titleID == titleID.uppercased() && !mod.coincide.isEmpty
                && mod.coincide.allSatisfy { buscado in
                    nombres.contains { nombre in
                        let p = "/" + nombre
                        return p.hasSuffix("/" + buscado)
                            || p.contains("/" + buscado + "/")
                    }
                }
        }
    }

    // MARK: Disposiciones de mod (ModImporter)

    struct Disposicion {
        var nombre: String            // para la fila del mod
        var raiz: String              // prefijo dentro del zip/carpeta
        var tieneRomfs = false
        var tieneExefs = false
        var tieneTrucos = false
        var parchesExefs = false
        var archivosSD: [String] = []
        var dlc: [String] = []        // title IDs de DLC con archivos
        var soloDLC = false           // sin carpeta del juego base
        var otroJuego: String?        // title ID que no es este juego
        var tocaCodigo: Bool {
            tieneExefs || parchesExefs
                || archivosSD.contains { $0.hasSuffix(".nro") }
        }
        var resumen: String {
            var partes = [nombre]
            if tieneRomfs { partes.append("archivos") }
            if tieneTrucos { partes.append("trucos") }
            if tocaCodigo { partes.append("código: necesita construcción con mods") }
            if !dlc.isEmpty { partes.append("archivos de DLC") }
            if !archivosSD.isEmpty { partes.append("archivos de tarjeta SD") }
            return partes.joined(separator: " · ")
        }
    }

    /// Detecta la disposición por los nombres (de un zip o de una
    /// carpeta enumerada): Atmosphère, Ryujinx, Yuzu/Eden (una
    /// carpeta envoltorio), la carpeta propia con romfs/exefs, DLC
    /// por title ID y carpetas de tarjeta SD. Nil si no hay mod.
    static func disposicion(nombres: [String],
                            titleID: String) -> Disposicion? {
        let titulo = titleID.uppercased()
        let limpios = nombres.map {
            $0.replacingOccurrences(of: "\\", with: "/")
        }.filter { !$0.hasPrefix("__MACOSX/") && !$0.contains("/.") }
        func bajo(_ prefijo: String) -> [String] {
            limpios.filter { $0.hasPrefix(prefijo) }
                .map { String($0.dropFirst(prefijo.count)) }
        }
        func rellena(_ d: inout Disposicion, con relativos: [String]) {
            for r in relativos {
                if r.hasPrefix("romfs/") { d.tieneRomfs = true }
                if r.hasPrefix("exefs/") { d.tieneExefs = true }
                if r.hasPrefix("cheats/") { d.tieneTrucos = true }
            }
        }
        // Atmosphère: atmosphere/contents/<title ID>/…
        // Con base y DLC en el mismo paquete manda la base
        // (antes la primera carpeta decidía: un DLC primero
        // tapaba el mod del juego y otro juego primero lo
        // rechazaba aunque trajera también este).
        var titulosAtmosphere: [String] = []
        for nombre in limpios where nombre.hasPrefix("atmosphere/contents/") {
            let resto = String(nombre.dropFirst("atmosphere/contents/".count))
            guard let primero = resto.split(separator: "/").first
                .map(String.init),
                  primero.range(of: "^[0-9A-Fa-f]{16}$",
                                options: .regularExpression) != nil
            else { continue }
            if !titulosAtmosphere.contains(primero) {
                titulosAtmosphere.append(primero)
            }
        }
        if !titulosAtmosphere.isEmpty {
            let dlcs = titulosAtmosphere.filter {
                $0.uppercased() != titulo
                    && $0.uppercased().hasPrefix(String(titulo.prefix(13)))
            }.map { $0.uppercased() }
            if let base = titulosAtmosphere.first(where: {
                $0.uppercased() == titulo
            }) {
                var d = Disposicion(
                    nombre: "Atmosphère",
                    raiz: "atmosphere/contents/\(base)/")
                d.dlc = dlcs
                rellena(&d, con: bajo(d.raiz))
                d.parchesExefs = limpios.contains {
                    $0.hasPrefix("atmosphere/exefs_patches/")
                        && ($0.lowercased().hasSuffix(".ips")
                            || $0.lowercased().hasSuffix(".ips32")
                            || $0.lowercased().hasSuffix(".pchtxt"))
                }
                return d
            }
            if let dlc = titulosAtmosphere.first(where: {
                dlcs.contains($0.uppercased())
            }) {
                var d = Disposicion(
                    nombre: "Atmosphère",
                    raiz: "atmosphere/contents/\(dlc)/")
                d.dlc = dlcs
                d.soloDLC = true
                rellena(&d, con: bajo(d.raiz))
                return d
            }
            var d = Disposicion(nombre: "Atmosphère", raiz: "")
            d.otroJuego = titulosAtmosphere[0].uppercased()
            return d
        }
        // Ryujinx: mods/contents/<title ID>/<mod>/… Un solo
        // mod, como el original: con varios, elegir el
        // primero en silencio aplicaba otro mod.
        var ryujinx: [(titulo: String, mod: String)] = []
        for nombre in limpios where nombre.hasPrefix("mods/contents/") {
            let resto = String(nombre.dropFirst("mods/contents/".count))
            let partes = resto.split(separator: "/").map(String.init)
            guard partes.count >= 2,
                  partes[0].range(of: "^[0-9A-Fa-f]{16}$",
                                  options: .regularExpression) != nil
            else { continue }
            if !ryujinx.contains(where: {
                $0.titulo == partes[0] && $0.mod == partes[1]
            }) {
                ryujinx.append((partes[0], partes[1]))
            }
        }
        if !ryujinx.isEmpty {
            let deEste = ryujinx.filter {
                $0.titulo.uppercased() == titulo
            }
            if deEste.count == 1, let unico = deEste.first {
                var d = Disposicion(
                    nombre: "Ryujinx (\(unico.mod))",
                    raiz: "mods/contents/\(unico.titulo)/\(unico.mod)/")
                rellena(&d, con: bajo(d.raiz))
                return d
            }
            if deEste.isEmpty, let primero = ryujinx.first {
                var d = Disposicion(nombre: "Ryujinx", raiz: "")
                d.otroJuego = primero.titulo.uppercased()
                return d
            }
            return nil
        }
        // Carpeta propia o envoltorio Yuzu/Eden: romfs/exefs/cheats
        // en la raíz o bajo una sola carpeta.
        func raizConMod(_ prefijo: String) -> Bool {
            limpios.contains {
                $0.hasPrefix(prefijo + "romfs/")
                    || $0.hasPrefix(prefijo + "exefs/")
                    || $0.hasPrefix(prefijo + "cheats/")
            }
        }
        if raizConMod("") {
            var d = Disposicion(nombre: "Carpeta propia", raiz: "")
            rellena(&d, con: limpios)
            d.archivosSD = limpios.filter {
                !$0.hasPrefix("romfs/") && !$0.hasPrefix("exefs/")
                    && !$0.hasPrefix("cheats/")
                    && $0.contains("/") && !$0.hasSuffix("/")
            }
            return d
        }
        let primeras = Set(limpios.compactMap {
            $0.split(separator: "/").first.map(String.init)
        }).filter { $0 != "atmosphere" }
        // Exactamente un envoltorio, como el original: con
        // dos, el alfabético no es «el» mod.
        let envoltorios = primeras.sorted().filter {
            raizConMod($0 + "/")
        }
        if envoltorios.count == 1, let primera = envoltorios.first {
            var d = Disposicion(nombre: "Yuzu/Eden (\(primera))",
                                raiz: primera + "/")
            // Lo de fuera del envoltorio con carpeta es SD,
            // como en la carpeta propia (antes se perdía).
            d.archivosSD = limpios.filter {
                !$0.hasPrefix(d.raiz) && $0.contains("/")
                    && !$0.hasSuffix("/")
            }
            rellena(&d, con: bajo(d.raiz))
            return d
        }
        if envoltorios.count > 1 { return nil }
        // Solo carpetas de tarjeta SD (p. ej. engage/mods/<nombre>/).
        let conCarpeta = limpios.filter {
            $0.contains("/") && !$0.hasSuffix("/")
        }
        if !conCarpeta.isEmpty {
            var d = Disposicion(nombre: "Tarjeta SD", raiz: "")
            d.archivosSD = conCarpeta
            return d
        }
        // Parche suelto .ips/.pchtxt/.mncf.
        if limpios.contains(where: {
            let bajo = $0.lowercased()
            return bajo.hasSuffix(".ips") || bajo.hasSuffix(".ips32")
                || bajo.hasSuffix(".pchtxt") || bajo.hasSuffix(".mncf")
        }) {
            var d = Disposicion(nombre: "Parche", raiz: "")
            d.parchesExefs = true
            return d
        }
        return nil
    }

    /// Nombres de un zip por su directorio central, sin
    /// descomprimir (un mod puede pesar gigas).
    static func nombresEnZip(_ datos: Data) -> [String]? {
        let b = [UInt8](datos)
        func u16(_ en: Int) -> Int {
            Int(b[en]) | Int(b[en + 1]) << 8
        }
        func u32(_ en: Int) -> Int {
            Int(b[en]) | Int(b[en + 1]) << 8
                | Int(b[en + 2]) << 16 | Int(b[en + 3]) << 24
        }
        guard b.count >= 22 else { return nil }
        var fin: Int?
        var cursor = b.count - 22
        let desde = max(0, b.count - 22 - 65535)
        while cursor >= desde {
            if u32(cursor) == 0x0605_4B50 { fin = cursor; break }
            cursor -= 1
        }
        guard let fin else { return nil }
        let entradas = u16(fin + 10)
        var en = u32(fin + 16)
        var nombres: [String] = []
        for _ in 0..<entradas {
            guard en + 46 <= b.count, u32(en) == 0x0201_4B50
            else { return nil }
            let largoNombre = u16(en + 28)
            let largoExtra = u16(en + 30)
            let largoComentario = u16(en + 32)
            guard en + 46 + largoNombre <= b.count else { return nil }
            nombres.append(String(
                decoding: b[(en + 46)..<(en + 46 + largoNombre)],
                as: UTF8.self))
            en += 46 + largoNombre + largoExtra + largoComentario
        }
        return nombres
    }
}
