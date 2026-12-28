import CryptoKit
import Darwin
import Foundation
import UIKit

/// Companion en el panel, traducción de `companion/*` del original
/// 0.2.3 a una sola pantalla: el paquete `.dsmod.zip` (formato de
/// Eden Duo) se valida entero como `CompanionFile.java` (CRC de cada
/// entrada vía el lector zip, title ID de package.json y del
/// manifiesto, SHA-256 de la librería del módulo, runtime mínimo),
/// el catálogo es el de releases de eden-duo-companions y solo se
/// lee cuando el jugador lo pide, y el panel dibuja el frame RGBA
/// del runtime ya enlazado en el motor (`nxhost_peanuts_frame*`,
/// `rt_state`, `touch`, `panel`, `present`, `haptic`, por `dlsym`
/// como KitsPnk).
///
/// Lo que iOS no puede: el módulo nativo de un companion es una
/// librería `android-arm64-v8a` dentro del paquete; el runtime del
/// motor no tiene plataforma para ella en iOS (`Platform()` en
/// mod_module.cpp devuelve vacío fuera de Android/Linux), así que
/// un companion que la necesita no carga aquí y se dice tal cual.
/// Instalar sí se hace aquí: `instalar` extrae el paquete validado
/// a `packs/peanuts/<paquete>/`, la raíz que escanea
/// `rt_find_package`, con el intercambio .new/.old del original.
enum CompanionRuntime {
    /// Runtime que implementa el motor (DualScreenRuntimeVersion).
    static let versionRuntime = 25
    static let urlReleases = "https://api.github.com/repos/igawa6"
        + "/eden-duo-companions/releases?per_page=100"
    static let urlNombres = "https://raw.githubusercontent.com/igawa6"
        + "/eden-duo-companions/main/catalog.json"

    struct Info: Equatable {
        let titleID: String
        let version: String
        let nombre: String
        let paqueteArchivo: String?
        let runtimeMinimo: Int
        let traeModuloAndroid: Bool
    }

    enum Rechazo: Error {
        case noEsCompanion
        case danado(String)
        case otroJuego(String)
        case necesitaAppNueva(Int)
        var texto: String {
            switch self {
            case .noEsCompanion:
                return "Eso no es un companion de segunda pantalla. "
                    + "Elige un archivo .dsmod.zip."
            case .danado(let porque):
                return "Este archivo de companion está dañado "
                    + "(\(porque)). Descárgalo otra vez."
            case .otroJuego(let titleID):
                return "Este companion es para otro juego "
                    + "(title ID \(titleID)), no para este."
            case .necesitaAppNueva(let runtime):
                return "Este companion necesita una versión más nueva "
                    + "de la app (runtime \(runtime), esta app tiene "
                    + "\(CompanionRuntime.versionRuntime))."
            }
        }
    }

    /// Lee y comprueba el paquete entero, como `CompanionFile.read`.
    static func leer(_ zip: Data, nombreArchivo: String?) throws -> Info {
        guard let entradas = try? ZipPnc.leer(zip) else {
            throw Rechazo.noEsCompanion
        }
        var packageJson: String?
        var manifiesto: String?
        var huellas: [String: String] = [:]
        for entrada in entradas where !entrada.nombre.hasSuffix("/") {
            // Duplicada: la huella comprobada sería la de una
            // y la instalada la otra (la última al extraer).
            // También por mayúsculas, normalización Unicode
            // y barra invertida: al extraer son la misma ruta.
            let claveEntrada = entrada.nombre
                .replacingOccurrences(of: "\\", with: "/")
                .lowercased().precomposedStringWithCanonicalMapping
            guard !huellas.keys.contains(where: {
                $0.replacingOccurrences(of: "\\", with: "/")
                    .lowercased()
                    .precomposedStringWithCanonicalMapping
                    == claveEntrada
            }) else {
                throw Rechazo.danado(
                    "trae \(entrada.nombre) dos veces")
            }
            huellas[entrada.nombre] = ModKits.sha256Hex(entrada.datos)
            if entrada.nombre == "package.json"
                || entrada.nombre == "dualscreen/manifest.json" {
                guard entrada.datos.count <= 64 << 20 else {
                    throw Rechazo.danado("\(entrada.nombre) es enorme")
                }
                let texto = String(decoding: entrada.datos, as: UTF8.self)
                if entrada.nombre == "package.json" {
                    packageJson = texto
                } else {
                    manifiesto = texto
                }
            }
        }
        guard let packageJson, let manifiesto else {
            throw Rechazo.noEsCompanion
        }
        func tituloValido(_ texto: String?) -> String? {
            guard var t = texto else { return nil }
            if t.hasPrefix("0x") { t = String(t.dropFirst(2)) }
            return t.range(of: "^[0-9A-Fa-f]{16}$",
                           options: .regularExpression) != nil
                ? t.uppercased() : nil
        }
        // JSON de verdad para los campos: la regex cogía la
        // primera clave que apareciera, también dentro de
        // otro objeto o de una cadena, y el runtime lee otra.
        guard let paqueteObj = objetoJSON(packageJson),
              let manifiestoObj = objetoJSON(manifiesto) else {
            throw Rechazo.danado("su package.json o su manifiesto "
                + "no es JSON válido")
        }
        let tituloPaquete = tituloValido(
            paqueteObj["title_id"] as? String)
        let tituloManifiesto = tituloValido(
            campo(String(manifiesto.prefix(4095)), "title_id"))
        let tituloManifiestoEntero = tituloValido(
            manifiestoObj["title_id"] as? String)
        if let entero = tituloManifiestoEntero,
           tituloManifiesto != entero {
            throw Rechazo.danado(
                "el title_id del manifiesto no está en sus "
                + "primeros 4 KiB, donde lo busca el runtime")
        }
        guard tituloPaquete != nil || tituloManifiesto != nil else {
            throw Rechazo.danado("no nombra ningún juego")
        }
        if let a = tituloPaquete, let b = tituloManifiesto, a != b {
            throw Rechazo.danado(
                "su package.json y su manifiesto nombran juegos distintos")
        }
        let titleID = tituloManifiesto ?? tituloPaquete ?? ""
        // Nombre de catálogo: <TITLEID>-<Nombre>-<versión>.dsmod.zip
        var paqueteArchivo: String?
        var versionArchivo: String?
        if let nombreArchivo {
            let patron = "^([0-9A-Fa-f]{16})(?:-([A-Za-z0-9]+)"
                + "-([0-9][0-9A-Za-z.\\-]*))?\\.dsmod\\.zip$"
            if let regex = try? NSRegularExpression(pattern: patron),
               let m = regex.firstMatch(
                   in: nombreArchivo,
                   range: NSRange(nombreArchivo.startIndex...,
                                  in: nombreArchivo)),
               m.numberOfRanges == 4,
               let rTitulo = Range(m.range(at: 1), in: nombreArchivo),
               String(nombreArchivo[rTitulo]).uppercased() == titleID {
                if let r = Range(m.range(at: 2), in: nombreArchivo) {
                    paqueteArchivo = String(nombreArchivo[r])
                }
                if let r = Range(m.range(at: 3), in: nombreArchivo) {
                    versionArchivo = String(nombreArchivo[r])
                }
            }
        }
        let version = (paqueteObj["version"] as? String)
            ?? versionArchivo
        guard let version,
              version.range(of: "^[0-9A-Za-z.\\-]{1,32}$",
                            options: .regularExpression) != nil,
              !version.contains("..")
        else { throw Rechazo.danado("no nombra ninguna versión") }
        // La librería del módulo para Android: su SHA-256 tiene que
        // ser el del manifiesto, como en el original. En iOS no se
        // carga (ver cabecera), pero un paquete dañado se rechaza
        // igual antes de guardarlo.
        var traeModulo = false
        if let bloque = buscarModuloAndroid(manifiestoObj) {
            traeModulo = true
            guard let ruta = bloque["path"] as? String,
                  let quiere = bloque["sha256"] as? String,
                  !ruta.hasPrefix("/"), !ruta.contains("\\"),
                  !ruta.split(separator: "/").contains(".."),
                  quiere.range(of: "^[0-9A-Fa-f]{64}$",
                               options: .regularExpression) != nil
            else {
                throw Rechazo.danado(
                    "su módulo Android no nombra ruta y huella")
            }
            guard let tiene = huellas["dualscreen/" + ruta] else {
                throw Rechazo.danado("falta \(ruta)")
            }
            guard tiene.lowercased() == quiere.lowercased() else {
                throw Rechazo.danado(
                    "\(ruta) no coincide con su huella")
            }
        }
        guard let minimoPaquete = numeroJSON(
                paqueteObj, "min_runtime"),
              let minimoManifiesto = numeroJSON(
                manifiestoObj, "min_runtime") else {
            throw Rechazo.danado("su min_runtime no es un entero")
        }
        let minimo = max(minimoPaquete, minimoManifiesto)
        return Info(titleID: titleID, version: version,
                    nombre: paqueteObj["name"] as? String ?? "",
                    paqueteArchivo: paqueteArchivo,
                    runtimeMinimo: minimo,
                    traeModuloAndroid: traeModulo)
    }

    /// Qué haría instalarlo para este juego, o el rechazo.
    static func decidir(_ info: Info, para titleID: String) throws {
        guard info.titleID == titleID.uppercased() else {
            throw Rechazo.otroJuego(info.titleID)
        }
        guard info.runtimeMinimo <= versionRuntime else {
            throw Rechazo.necesitaAppNueva(info.runtimeMinimo)
        }
    }

    private static func campo(_ json: String, _ clave: String) -> String? {
        let patron = "\"\(NSRegularExpression.escapedPattern(for: clave))\""
            + "\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\""
        guard let regex = try? NSRegularExpression(pattern: patron),
              let m = regex.firstMatch(
                  in: json, range: NSRange(json.startIndex..., in: json)),
              let r = Range(m.range(at: 1), in: json)
        else { return nil }
        let valor = String(json[r])
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\/", with: "/")
            .replacingOccurrences(of: "\\\\", with: "\\")
            .trimmingCharacters(in: .whitespaces)
        return valor.isEmpty ? nil : valor
    }

    private static func numero(_ json: String, _ clave: String) -> Int {
        let patron = "\"\(NSRegularExpression.escapedPattern(for: clave))\""
            + "\\s*:\\s*([0-9]{1,9})\\b"
        guard let regex = try? NSRegularExpression(pattern: patron),
              let m = regex.firstMatch(
                  in: json, range: NSRange(json.startIndex..., in: json)),
              let r = Range(m.range(at: 1), in: json)
        else { return 0 }
        return Int(json[r]) ?? 0
    }

    private static func objetoJSON(_ texto: String)
        -> [String: Any]? {
        (try? JSONSerialization.jsonObject(
            with: Data(texto.utf8))) as? [String: Any]
    }

    /// min_runtime entero o ausente (0); negativo, decimal,
    /// cadena o booleano es paquete dañado, no «0».
    private static func numeroJSON(_ objeto: [String: Any],
                                   _ clave: String) -> Int? {
        guard let valor = objeto[clave] else { return 0 }
        guard let numero = valor as? NSNumber,
              String(cString: numero.objCType) != "c" else {
            return nil
        }
        let doble = numero.doubleValue
        guard doble >= 0, doble <= 1_000_000,
              doble == doble.rounded() else { return nil }
        return Int(doble)
    }

    private static func buscarModuloAndroid(
        _ objeto: [String: Any]) -> [String: Any]? {
        if let bloque = objeto["android-arm64-v8a"]
            as? [String: Any] {
            return bloque
        }
        for valor in objeto.values {
            if let hijo = valor as? [String: Any],
               let bloque = buscarModuloAndroid(hijo) {
                return bloque
            }
        }
        return nil
    }

    // MARK: Catálogo (solo cuando el jugador lo pide)

    struct EntradaCatalogo: Identifiable, Equatable {
        let titleID: String
        let paquete: String
        let version: String
        let url: String
        let tamano: Int
        let sha256: String?
        var id: String { "\(titleID)-\(paquete)-\(version)" }
    }

    /// El catálogo de eden-duo-companions para un juego. Red solo
    /// tras el toque del jugador que lo pide; sin eso no se lee.
    static func catalogo(titleID: String) async throws -> [EntradaCatalogo] {
        guard let url = URL(string: urlReleases) else { return [] }
        var peticion = URLRequest(url: url)
        peticion.timeoutInterval = 30
        peticion.setValue("PeanutsNative-iOS",
                          forHTTPHeaderField: "User-Agent")
        let (datos, respuesta) = try await URLSession.shared
            .data(for: peticion)
        guard (respuesta as? HTTPURLResponse)?.statusCode == 200,
              let releases = try? JSONSerialization.jsonObject(with: datos)
                as? [[String: Any]]
        else {
            throw Rechazo.danado("el catálogo no respondió")
        }
        var salida: [EntradaCatalogo] = []
        for release in releases {
            for activo in release["assets"] as? [[String: Any]] ?? [] {
                guard let nombre = activo["name"] as? String,
                      let descarga = activo["browser_download_url"]
                        as? String,
                      descarga.hasPrefix("https://github.com/")
                else { continue }
                let patron = "^([0-9A-Fa-f]{16})(?:-([A-Za-z0-9]+)"
                    + "-([0-9][0-9A-Za-z.\\-]*))?\\.dsmod\\.zip$"
                guard let regex = try? NSRegularExpression(pattern: patron),
                      let m = regex.firstMatch(
                          in: nombre,
                          range: NSRange(nombre.startIndex..., in: nombre)),
                      let rTitulo = Range(m.range(at: 1), in: nombre),
                      String(nombre[rTitulo]).uppercased()
                        == titleID.uppercased()
                else { continue }
                let paquete = Range(m.range(at: 2), in: nombre)
                    .map { String(nombre[$0]) } ?? "DualScreen-\(titleID.uppercased())"
                let version = Range(m.range(at: 3), in: nombre)
                    .map { String(nombre[$0]) } ?? ""
                var sha: String?
                if let digest = activo["digest"] as? String,
                   digest.hasPrefix("sha256:") {
                    sha = String(digest.dropFirst(7)).lowercased()
                }
                salida.append(EntradaCatalogo(
                    titleID: titleID.uppercased(), paquete: paquete,
                    version: version, url: descarga,
                    tamano: activo["size"] as? Int ?? 0, sha256: sha))
            }
        }
        return salida.sorted {
            ModKits.compararVersiones($0.version, $1.version) > 0
        }
    }

    // MARK: Instalar donde el runtime lo busca (Installer.java)

    /// Raíz que escanea `rt_find_package` del motor: el pack vive
    /// en Documents/Peanuts/packs/<title ID> y el companion activo
    /// en su carpeta hermana `packs/peanuts/<paquete>/` (el
    /// `<pack>/../peanuts` de peanuts.c). Sin esto el paquete
    /// validado nunca cargaba y el panel solo daba estadísticas.
    static var raizInstalacion: URL? {
        RutasJuego.visible?.appendingPathComponent(
            "packs/peanuts", isDirectory: true)
    }

    /// Carpeta del paquete, como CompanionFile.packageName:
    /// la que este juego ya tiene activa (una por juego), si
    /// no la del nombre de archivo del catálogo, si no
    /// DualScreen-<title ID>. Antes salía del nombre visible
    /// y dos companions con el mismo nombre para juegos
    /// distintos se pisaban la carpeta, y una actualización
    /// con otro nombre dejaba dos activos para un juego.
    private static func nombrePaquete(_ info: Info) -> String {
        if let activo = instaladoEnDisco(titleID: info.titleID) {
            return activo.carpeta.lastPathComponent
        }
        if let paquete = info.paqueteArchivo, !paquete.isEmpty {
            return paquete
        }
        return "DualScreen-\(info.titleID)"
    }

    private static func versionInstalada(en carpeta: URL) -> String? {
        for nombre in ["installed.json", "package.json"] {
            if let texto = try? String(
                contentsOf: carpeta.appendingPathComponent(nombre),
                encoding: .utf8),
               let version = campo(texto, "version") {
                return version
            }
        }
        return nil
    }

    /// Valida (`leer` + `decidir`), extrae a `<paquete>.new`
    /// rechazando rutas que escapen (zip slip) y activa con el
    /// intercambio del original: el activo anterior se archiva en
    /// `.peanuts-versions/<paquete>/<versión>/` (fuera del escaneo
    /// del runtime por el punto) y el nuevo entra por renombrado.
    /// `installed.json` se escribe el último, como el original:
    /// su presencia marca una extracción completa y comprobada.
    /// Devuelve la Info instalada; lanza Rechazo con el motivo.
    @discardableResult
    static func instalar(datos: Data, nombreArchivo: String?,
                         para titleID: String,
                         verificado: Bool = false,
                         origen: String = "archivo") throws -> Info {
        let info = try leer(datos, nombreArchivo: nombreArchivo)
        try decidir(info, para: titleID)
        // Más vieja que la instalada no entra en silencio
        // (CompanionFile.decide: OLDER se pregunta; aquí no
        // hay pregunta, así que se rechaza con el motivo y
        // queda la nueva). La misma versión sí reinstala.
        if let instalada = instaladoEnDisco(titleID: info.titleID),
           let versionInstalada = instalada.version,
           ModKits.compararVersiones(info.version,
                                     versionInstalada) < 0 {
            throw Rechazo.danado(
                "es la versión \(info.version) y ya tienes la "
                + "\(versionInstalada) instalada: no se baja de "
                + "versión sin decirlo")
        }
        guard let entradas = try? ZipPnc.leer(datos) else {
            throw Rechazo.noEsCompanion
        }
        guard entradas.count <= 20000 else {
            throw Rechazo.danado("trae demasiados archivos")
        }
        guard let raiz = raizInstalacion else {
            throw Rechazo.danado("no hay dónde guardarlo")
        }
        let fm = FileManager.default
        let paquete = nombrePaquete(info)
        guard PartidasJuegoView.componenteSeguro(paquete),
              !paquete.hasPrefix(".") else {
            throw Rechazo.danado("la carpeta del paquete no es válida")
        }
        let activo = raiz.appendingPathComponent(paquete, isDirectory: true)
        let nuevo = raiz.appendingPathComponent(paquete + ".new",
                                               isDirectory: true)
        let viejo = raiz.appendingPathComponent(paquete + ".old",
                                               isDirectory: true)
        try fm.createDirectory(at: raiz, withIntermediateDirectories: true)
        // Reparación de un intercambio interrumpido, como
        // Installer.repair: sin activo, el .old usable vuelve; el
        // .new sin installed.json es extracción a medias y se tira.
        if !fm.fileExists(atPath: activo.path),
           fm.fileExists(atPath: viejo.appendingPathComponent(
               "dualscreen/manifest.json").path) {
            try? fm.moveItem(at: viejo, to: activo)
        }
        try? fm.removeItem(at: nuevo)
        if fm.fileExists(atPath: activo.path) {
            try? fm.removeItem(at: viejo)
        }
        do {
            try fm.createDirectory(at: nuevo,
                                   withIntermediateDirectories: true)
            var total = 0
            for entrada in entradas {
                let partes = entrada.nombre.split(separator: "/")
                    .map(String.init)
                guard !entrada.nombre.hasPrefix("/"),
                      !entrada.nombre.contains("\\"),
                      !partes.contains(".."), !partes.contains("."),
                      !partes.isEmpty else {
                    throw Rechazo.danado(
                        "una ruta sale del paquete: \(entrada.nombre)")
                }
                total += entrada.datos.count
                guard total <= 512 << 20 else {
                    throw Rechazo.danado("el paquete es enorme")
                }
                var destino = nuevo
                for parte in partes {
                    destino.appendPathComponent(parte)
                }
                if entrada.nombre.hasSuffix("/") {
                    try fm.createDirectory(at: destino,
                                           withIntermediateDirectories: true)
                } else {
                    try fm.createDirectory(
                        at: destino.deletingLastPathComponent(),
                        withIntermediateDirectories: true)
                    try entrada.datos.write(to: destino, options: .atomic)
                }
            }
            // JSON serializado: el origen (una URL del
            // catálogo) con comillas inyectaba claves.
            let marcaObj: [String: Any] = [
                "version": info.version, "tag": origen,
                "verified": verificado]
            let marca = try JSONSerialization.data(
                withJSONObject: marcaObj, options: [.sortedKeys])
            try marca.write(
                to: nuevo.appendingPathComponent("installed.json"),
                options: .atomic)
        } catch {
            try? fm.removeItem(at: nuevo)
            throw error
        }
        // Intercambio: activo -> .old -> archivo de versiones,
        // .new -> activo. Si el renombrado final falla, el .old
        // vuelve a su sitio: nunca queda «sin companion» por esto.
        if fm.fileExists(atPath: activo.path) {
            try fm.moveItem(at: activo, to: viejo)
        }
        do {
            try fm.moveItem(at: nuevo, to: activo)
        } catch {
            if fm.fileExists(atPath: viejo.path) {
                try? fm.moveItem(at: viejo, to: activo)
            }
            throw Rechazo.danado("no se pudo activar el paquete")
        }
        if fm.fileExists(atPath: viejo.path) {
            // La versión archivada nombra una carpeta: una
            // guardada con «../../» borraba fuera del archivo
            // al hacer removeItem del destino.
            let cruda = versionInstalada(en: viejo) ?? "anterior"
            let versionVieja = cruda.range(
                of: "^[0-9A-Za-z.\\-]{1,32}$",
                options: .regularExpression) != nil
                && !cruda.contains("..") ? cruda : "anterior"
            let archivo = raiz
                .appendingPathComponent(".peanuts-versions/\(paquete)",
                                        isDirectory: true)
                .appendingPathComponent(versionVieja, isDirectory: true)
            try? fm.createDirectory(
                at: archivo.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? fm.removeItem(at: archivo)
            try? fm.moveItem(at: viejo, to: archivo)
        }
        return info
    }

    struct InstaladoEnDisco: Equatable {
        let nombre: String
        let version: String?
        let carpeta: URL
        var texto: String {
            version.map { "\(nombre) \($0)" } ?? nombre
        }
    }

    /// El companion activo de este juego según el disco, no según
    /// el registro guardado: carpetas de packs/peanuts cuyo
    /// manifiesto nombra este title ID. Si se borró a mano o se
    /// instaló fuera de esta pantalla, esto lo dice tal cual.
    static func instaladoEnDisco(titleID: String)
        -> InstaladoEnDisco? {
        guard let raiz = raizInstalacion else { return nil }
        // Intercambio interrumpido entre los dos renombrados:
        // sin activo de este juego, su .old vuelve antes de
        // decir «sin companion» (la reparación solo corría
        // al instalar otro).
        let fm = FileManager.default
        if let hijos = try? fm.contentsOfDirectory(
            at: raiz, includingPropertiesForKeys: nil) {
            func esDeEste(_ carpeta: URL) -> Bool {
                guard let texto = try? String(
                    contentsOf: carpeta.appendingPathComponent(
                        "dualscreen/manifest.json"),
                    encoding: .utf8) else { return false }
                return campo(String(texto.prefix(4095)), "title_id")?
                    .uppercased() == titleID.uppercased()
            }
            let hayActivo = hijos.contains {
                !$0.lastPathComponent.hasPrefix(".")
                    && !$0.lastPathComponent.hasSuffix(".new")
                    && !$0.lastPathComponent.hasSuffix(".old")
                    && esDeEste($0)
            }
            if !hayActivo {
                for hijo in hijos
                where hijo.lastPathComponent.hasSuffix(".old")
                    && esDeEste(hijo) {
                    let activo = raiz.appendingPathComponent(
                        String(hijo.lastPathComponent.dropLast(4)),
                        isDirectory: true)
                    if !fm.fileExists(atPath: activo.path) {
                        try? fm.moveItem(at: hijo, to: activo)
                    }
                    break
                }
            }
        }
        guard let hijos = try? FileManager.default.contentsOfDirectory(
                  at: raiz, includingPropertiesForKeys: nil)
        else { return nil }
        for hijo in hijos.sorted(by: {
            $0.lastPathComponent < $1.lastPathComponent
        }) where !hijo.lastPathComponent.hasPrefix(".")
            && !hijo.lastPathComponent.hasSuffix(".new")
            && !hijo.lastPathComponent.hasSuffix(".old") {
            let manifiesto = hijo.appendingPathComponent(
                "dualscreen/manifest.json")
            guard let texto = try? String(contentsOf: manifiesto,
                                          encoding: .utf8),
                  campo(String(texto.prefix(4095)), "title_id")?
                      .uppercased() == titleID.uppercased()
            else { continue }
            var nombre = hijo.lastPathComponent
            if let paquete = try? String(
                contentsOf: hijo.appendingPathComponent("package.json"),
                encoding: .utf8),
               let delPaquete = campo(paquete, "name") {
                nombre = delPaquete
            }
            return InstaladoEnDisco(
                nombre: nombre,
                version: versionInstalada(en: hijo),
                carpeta: hijo)
        }
        return nil
    }

    /// Quita el companion activo de este juego (solo carpetas cuyo
    /// manifiesto nombra este title ID; las archivadas se quedan).
    /// Devuelve cuántas carpetas se quitaron de verdad
    /// (comprobado en disco); -1 si alguna sigue ahí.
    @discardableResult
    static func quitar(titleID: String) -> Int {
        guard let raiz = raizInstalacion,
              let hijos = try? FileManager.default.contentsOfDirectory(
                  at: raiz, includingPropertiesForKeys: nil)
        else { return 0 }
        var quitadas = 0
        var fallo = false
        // También .new/.old de este juego: un .old que queda
        // resucita en la reparación de la próxima instalación
        // (Installer.remove los borra). Las archivadas en
        // .peanuts-versions se quedan, como se declara.
        for hijo in hijos where !hijo.lastPathComponent.hasPrefix(".")
            || hijo.lastPathComponent.hasSuffix(".new")
            || hijo.lastPathComponent.hasSuffix(".old") {
            let manifiesto = hijo.appendingPathComponent(
                "dualscreen/manifest.json")
            guard let texto = try? String(contentsOf: manifiesto,
                                          encoding: .utf8),
                  campo(String(texto.prefix(4095)), "title_id")?
                      .uppercased() == titleID.uppercased()
            else { continue }
            try? FileManager.default.removeItem(at: hijo)
            if FileManager.default.fileExists(atPath: hijo.path) {
                fallo = true
            } else {
                quitadas += 1
            }
        }
        return fallo ? -1 : quitadas
    }

    /// «Mostrar el companion» apagado emite PN_COMPANION=off en
    /// el entorno extra (peanuts.c: sin paquete que buscar, ni
    /// página ni error de carga); encendido retira esa línea.
    /// Un PN_COMPANION manual con otro valor no se pisa: manda
    /// él y se dice. Devuelve el estado para la pantalla.
    static func sincronizarLineaArranque(tienda: Tienda,
                                         juegoID: String) -> String {
        guard let ajustes = tienda.ajustesDeJuego(id: juegoID) else {
            return "Este juego no está en la biblioteca: no hay "
                + "entorno extra donde emitir PN_COMPANION."
        }
        let mostrar = ajustes.wrappedValue.panelCompanion
        var lineas = ajustes.wrappedValue.entornoExtra
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var manual: String?
        lineas = lineas.filter { linea in
            let limpia = linea.trimmingCharacters(in: .whitespaces)
            guard limpia.hasPrefix("PN_COMPANION=") else { return true }
            let valor = String(limpia.dropFirst("PN_COMPANION=".count))
            if valor == "off" { return false }
            manual = valor
            return true
        }
        var estado: String
        if let manual {
            estado = "Tu PN_COMPANION=\(manual) manual del entorno "
                + "extra no se ha pisado y es el que manda al "
                + "arrancar."
        } else if mostrar {
            estado = "Companion permitido al arrancar: el panel lo "
                + "muestra si hay paquete instalado para este juego."
        } else {
            lineas.append("PN_COMPANION=off")
            estado = "PN_COMPANION=off emitido: al arrancar no se "
                + "busca ni se carga ningún companion, aunque haya "
                + "uno instalado."
        }
        let nuevo = lineas.filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }.joined(separator: "\n")
        if nuevo != ajustes.wrappedValue.entornoExtra {
            ajustes.wrappedValue.entornoExtra = nuevo
        }
        return estado
    }

    /// Descarga un companion del catálogo a petición del jugador,
    /// lo valida entero (huella publicada y paquete), guarda el
    /// zip en Application Support/companion/<title ID>/ y lo
    /// instala activo donde el runtime lo busca.
    static func descargar(_ entrada: EntradaCatalogo) async throws -> Info {
        // La entrada nombra carpetas y el archivo: sin
        // validar, un title/paquete/versión con «../» salía
        // de companion/<title ID>/ al guardar el zip.
        guard entrada.titleID.range(
                of: "^[0-9A-Fa-f]{16}$",
                options: .regularExpression) != nil,
              entrada.paquete.range(
                of: "^[A-Za-z0-9-]{1,64}$",
                options: .regularExpression) != nil,
              entrada.version.range(
                of: "^[0-9A-Za-z.\\-]{1,32}$",
                options: .regularExpression) != nil,
              !entrada.version.contains(".."),
              let url = URL(string: entrada.url),
              url.scheme == "https",
              url.host == "github.com" else {
            throw Rechazo.danado("dirección no válida")
        }
        var peticion = URLRequest(url: url)
        peticion.timeoutInterval = 60
        let (descargado, respuesta) = try await URLSession.shared
            .download(for: peticion)
        defer { try? FileManager.default.removeItem(at: descargado) }
        let tamanoDescarga = (try? descargado.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
        guard (respuesta as? HTTPURLResponse)?.statusCode == 200,
              tamanoDescarga <= 256 << 20,
              let datos = try? Data(contentsOf: descargado) else {
            throw Rechazo.danado("la descarga no llegó entera")
        }
        // Sin huella publicada no se instala, como
        // Installer.verify: un paquete nativo sin verificar
        // no entra por el catálogo.
        guard let sha = entrada.sha256,
              sha.count == 64,
              sha.allSatisfy({ $0.isHexDigit }) else {
            throw Rechazo.danado(
                "el catálogo no publica su huella SHA-256: "
                + "no se instala sin verificar")
        }
        guard ModKits.sha256Hex(datos) == sha.lowercased() else {
            throw Rechazo.danado(
                "no coincide con la huella publicada; se ha descartado")
        }
        let nombre = "\(entrada.titleID)-\(entrada.paquete)"
            + "-\(entrada.version).dsmod.zip"
        let info = try leer(datos, nombreArchivo: nombre)
        try decidir(info, para: entrada.titleID)
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { throw Rechazo.danado("no hay dónde guardarlo") }
        let carpeta = base.appendingPathComponent(
            "companion/\(entrada.titleID)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        try datos.write(to: carpeta.appendingPathComponent(nombre),
                        options: .atomic)
        return try instalar(datos: datos, nombreArchivo: nombre,
                            para: entrada.titleID,
                            verificado: true,
                            origen: entrada.url)
    }

    // MARK: Panel del runtime (dlsym)

    private typealias FnEstado = @convention(c) () -> Int32
    private typealias FnTamano = @convention(c)
        (UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Void
    private typealias FnFrame = @convention(c)
        (UnsafeMutableRawPointer?, Int32, Int32) -> Int32
    private typealias FnToque = @convention(c)
        (Int32, Float, Float, Int32) -> Void
    private typealias FnPanel = @convention(c) (Int32, Int32) -> Void
    private typealias FnPresente = @convention(c) (Int32) -> Void
    private typealias FnHaptico = @convention(c)
        (UnsafeMutablePointer<Float>?, UnsafeMutablePointer<Int32>?,
         UnsafeMutablePointer<Int32>?, UnsafeMutablePointer<Int32>?) -> Int32
    private typealias FnTexto = @convention(c)
        (UnsafeMutablePointer<CChar>?, Int) -> Int

    private static func simbolo<T>(_ nombre: String, como tipo: T.Type) -> T? {
        guard let proceso = dlopen(nil, RTLD_NOW),
              let direccion = dlsym(proceso, nombre) else { return nil }
        return unsafeBitCast(direccion, to: T.self)
    }

    /// 0 aún decidiendo, 1 paquete cargado, 2 sin paquete para este
    /// juego, 3 paquete rechazado; -1 sin runtime en esta
    /// compilación.
    static func estadoRuntime() -> Int32 {
        simbolo("nxhost_peanuts_rt_state", como: FnEstado.self)?() ?? -1
    }

    static func textoEstadoRuntime() -> String {
        switch estadoRuntime() {
        case 0: return "El companion está cargando."
        case 1: return "Companion en el panel."
        case 2: return "Sin companion para este juego: estadísticas "
            + "en vivo, como el original."
        case 3: return "El companion no cargó (su módulo nativo es de "
            + "Android y en iOS no se puede cargar, o el paquete no "
            + "vale para esta versión del juego)."
        default: return "El runtime companion no está en esta compilación."
        }
    }

    static func panel(ancho: Int, alto: Int) {
        simbolo("nxhost_peanuts_panel", como: FnPanel.self)?(
            Int32(ancho), Int32(alto))
    }

    static func presente(_ mostrado: Bool) {
        simbolo("nxhost_peanuts_present", como: FnPresente.self)?(
            mostrado ? 1 : 0)
    }

    static func toque(x: Float, y: Float, abajo: Bool) {
        simbolo("nxhost_peanuts_touch", como: FnToque.self)?(
            0, x, y, abajo ? 1 : 0)
    }

    /// El frame nuevo del companion como imagen, o nil si no hay
    /// página o no cambió.
    static func frame() -> UIImage? {
        guard let tamano = simbolo("nxhost_peanuts_frame_size",
                                   como: FnTamano.self),
              let frame = simbolo("nxhost_peanuts_frame",
                                  como: FnFrame.self)
        else { return nil }
        var ancho: Int32 = 0
        var alto: Int32 = 0
        tamano(&ancho, &alto)
        guard ancho > 0, alto > 0, ancho <= 4096, alto <= 4096
        else { return nil }
        var pixeles = Data(count: Int(ancho) * Int(alto) * 4)
        let nuevo = pixeles.withUnsafeMutableBytes { buffer in
            frame(buffer.baseAddress, ancho, alto)
        }
        guard nuevo == 1,
              let proveedor = CGDataProvider(data: pixeles as CFData),
              let imagen = CGImage(
                  width: Int(ancho), height: Int(alto),
                  bitsPerComponent: 8, bitsPerPixel: 32,
                  bytesPerRow: Int(ancho) * 4,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGBitmapInfo(rawValue:
                      CGImageAlphaInfo.last.rawValue),
                  provider: proveedor, decode: nil,
                  shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: imagen)
    }

    /// Un pulso háptico pendiente del runtime, si lo hay.
    static func hapticoPendiente() -> (amplitud: Float, ms: Int)? {
        guard let funcion = simbolo("nxhost_peanuts_haptic",
                                    como: FnHaptico.self)
        else { return nil }
        var amplitud: Float = 0
        var ms: Int32 = 0
        var respeto: Int32 = 0
        var clase: Int32 = 0
        guard funcion(&amplitud, &ms, &respeto, &clase) == 1
        else { return nil }
        return (amplitud, Int(ms))
    }

    /// Valores en vivo del juego (snapshot del host), clave=valor.
    static func valoresEnVivo() -> [String: String] {
        guard let funcion = simbolo("nxhost_peanuts_snapshot",
                                    como: FnTexto.self)
        else { return [:] }
        var buffer = [CChar](repeating: 0, count: 8192)
        _ = buffer.withUnsafeMutableBufferPointer {
            funcion($0.baseAddress, $0.count)
        }
        var salida: [String: String] = [:]
        for linea in String(cString: buffer).split(separator: "\n") {
            let partes = linea.split(separator: "=", maxSplits: 1)
                .map(String.init)
            if partes.count == 2 { salida[partes[0]] = partes[1] }
        }
        return salida
    }
}
