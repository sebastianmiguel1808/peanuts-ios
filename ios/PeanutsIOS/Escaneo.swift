import Foundation

/// Escaneo real de la carpeta de juegos, como el LibraryScanner del original:
/// detecta NSP/XCI/NSZ/XCZ (y `.nup` ya construidos), subcarpetas por title ID
/// y carpetas de juego volcadas (romfs/exefs), y lo cruza con el catálogo de
/// perfiles. Solo lee nombres y la carátula si la carpeta la trae; no abre
/// los juegos ni descarga nada. Las claves y el firmware no se tocan aquí.
enum EscaneoBiblioteca {

    struct Detectado {
        var titleID: String?          // nil si el nombre no lo trae
        var nombreVisible: String
        var archivos: [ArchivoJuego] = []
        var rutaCaratulaRelativa: String? = nil
        var datosCaratula: Data? = nil
    }

    struct Resultado {
        var detectados: [Detectado] = []
        var archivosIgnorados: Int = 0
        /// La raíz no se pudo leer (permiso caducado, carpeta movida…):
        /// quien aplica NO debe tocar la biblioteca con este resultado,
        /// porque «no detectado» aquí no significa «ya no existe».
        var errorRaiz: String? = nil
    }

    private static let extensionesJuego: Set<String> = ["nsp", "xci", "nsz", "xcz", "nup"]
    private static let extensionesImagen: Set<String> = ["jpg", "jpeg", "png"]
    private static let nombresCaratula: Set<String> = [
        "cover", "caratula", "carátula", "icon", "icono", "banner", "artwork", "front"
    ]
    private static let profundidadMaxima = 6
    private static let tamanoMaximoCaratula = 5 * 1024 * 1024

    /// Escanea `carpeta` (ya con acceso de seguridad activo si hacía falta).
    static func escanear(carpeta: URL) -> Resultado {
        var resultado = Resultado()
        // Raíz ilegible = error, no biblioteca vacía: sin esto, un
        // bookmark caducado borraba todas las entradas y sus ajustes.
        var esCarpeta: ObjCBool = false
        guard FileManager.default.fileExists(atPath: carpeta.path,
                                             isDirectory: &esCarpeta),
              esCarpeta.boolValue else {
            resultado.errorRaiz = "La carpeta de juegos ya no está donde "
                + "estaba. Vuelve a elegirla en Importar; tu biblioteca "
                + "y tus ajustes se han conservado."
            return resultado
        }
        do {
            _ = try FileManager.default.contentsOfDirectory(
                at: carpeta, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles])
        } catch {
            resultado.errorRaiz = "No se pudo leer la carpeta de juegos ("
                + error.localizedDescription + "). Vuelve a elegirla en "
                + "Importar; tu biblioteca y tus ajustes se han conservado."
            return resultado
        }
        var porClave: [String: Int] = [:]   // clave -> índice en detectados
        var visitadas: Set<String> = []     // carpetas canónicas ya recorridas

        func registrar(_ detectado: Detectado, archivo: ArchivoJuego,
                       caratula: (ruta: String, datos: Data?)?) {
            let clave = detectado.titleID ?? "sin-id:\(archivo.rutaRelativa.lowercased())"
            if let i = porClave[clave] {
                if !resultado.detectados[i].archivos.contains(archivo) {
                    resultado.detectados[i].archivos.append(archivo)
                }
                if resultado.detectados[i].rutaCaratulaRelativa == nil, let caratula {
                    resultado.detectados[i].rutaCaratulaRelativa = caratula.ruta
                    resultado.detectados[i].datosCaratula = caratula.datos
                }
            } else {
                var nuevo = detectado
                nuevo.archivos = [archivo]
                if let caratula {
                    nuevo.rutaCaratulaRelativa = caratula.ruta
                    nuevo.datosCaratula = caratula.datos
                }
                porClave[clave] = resultado.detectados.count
                resultado.detectados.append(nuevo)
            }
        }

        func recorrer(_ directorio: URL, profundidad: Int, titleIDPadre: String?) {
            guard profundidad <= profundidadMaxima else { return }
            // Sin ciclos por enlaces simbólicos ni duplicados por la
            // misma carpeta alcanzada por dos rutas.
            let canonica = directorio.resolvingSymlinksInPath().path
            guard visitadas.insert(canonica).inserted else { return }
            let fm = FileManager.default
            guard let entradas = try? fm.contentsOfDirectory(
                at: directorio,
                includingPropertiesForKeys: [.isDirectoryKey, .isHiddenKey],
                options: [.skipsHiddenFiles]) else { return }

            // Carátula de esta carpeta (cover.jpg, icon.png…), si la trae.
            var caratulaCarpeta: (ruta: String, datos: Data?)? = nil
            for entrada in entradas {
                let ext = entrada.pathExtension.lowercased()
                let base = entrada.deletingPathExtension().lastPathComponent.lowercased()
                if extensionesImagen.contains(ext), nombresCarpetaEsCaratula(base) {
                    caratulaCarpeta = (relativa(entrada, desde: carpeta), leerCaratula(entrada))
                    break
                }
            }

            for entrada in entradas.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let esCarpeta = (try? entrada.resourceValues(forKeys: [.isDirectoryKey]))?
                    .isDirectory ?? false
                let nombre = entrada.lastPathComponent
                if esCarpeta {
                    let idCarpeta = titleID(en: nombre)
                    // Carpeta de volcado del original (base/,
                    // updates/<versión>/, dlc/<title ID>/ dentro):
                    // UNA entrada, la carpeta entera, que es lo que
                    // pack_dump.scan lee. Sin esto se registraban
                    // base/, updates/… y dlc/… como carpetas sueltas
                    // y el constructor recibía base/ a secas, sin
                    // actualización ni DLC.
                    if esCarpetaDeVolcado(entrada) {
                        let id = idCarpeta ?? titleIDPadre
                        let archivo = ArchivoJuego(
                            nombre: nombre,
                            rutaRelativa: relativa(entrada, desde: carpeta),
                            formato: "carpeta",
                            tipo: .carpeta,
                            versionDetectada: version(en: nombre))
                        registrar(Detectado(titleID: id,
                                            nombreVisible: nombreLimpio(nombre)),
                                  archivo: archivo,
                                  caratula: caratulaEn(entrada, raiz: carpeta) ?? caratulaCarpeta)
                    } else if esCarpetaDeJuego(entrada) {
                        // Carpeta de juego volcada: romfs/ o exefs/ dentro.
                        let id = idCarpeta ?? titleIDPadre
                        let archivo = ArchivoJuego(
                            nombre: nombre,
                            rutaRelativa: relativa(entrada, desde: carpeta),
                            formato: "carpeta",
                            tipo: .carpeta,
                            versionDetectada: version(en: nombre))
                        registrar(Detectado(titleID: id,
                                            nombreVisible: nombreLimpio(nombre)),
                                  archivo: archivo,
                                  caratula: caratulaEn(entrada, raiz: carpeta) ?? caratulaCarpeta)
                    } else {
                        recorrer(entrada, profundidad: profundidad + 1,
                                 titleIDPadre: idCarpeta ?? titleIDPadre)
                    }
                    continue
                }

                let ext = entrada.pathExtension.lowercased()
                guard extensionesJuego.contains(ext) else {
                    if !extensionesImagen.contains(ext) { resultado.archivosIgnorados += 1 }
                    continue
                }
                let id = titleID(en: nombre) ?? titleIDPadre
                var tipo: TipoArchivoJuego
                if ext == "nup" {
                    tipo = .construido
                } else if let id {
                    tipo = tipoPorTitleID(id)
                } else {
                    tipo = .base
                }
                // Nombre típico de volcado con el title ID del base
                // pero marcador de parte: «Juego [0100…000][v65536]
                // [UPD].nsp» es la actualización y «…[DLC].nsp» un
                // DLC, aunque el ID del nombre sea el del base. El
                // importador confirma por contenido al construir;
                // aquí solo se agrupa con su juego.
                if tipo == .base {
                    let mayusculas = nombre.uppercased()
                    if mayusculas.contains("[UPD]")
                        || mayusculas.contains("(UPD)")
                        || mayusculas.contains("[UPDATE]") {
                        tipo = .actualizacion
                    } else if mayusculas.contains("[DLC]")
                        || mayusculas.contains("(DLC)") {
                        tipo = .dlc
                    }
                }
                let archivo = ArchivoJuego(
                    nombre: nombre,
                    rutaRelativa: relativa(entrada, desde: carpeta),
                    formato: ext.uppercased(),
                    tipo: tipo,
                    versionDetectada: version(en: nombre))
                // Carátula con el mismo nombre que el juego, si existe.
                var caratula = caratulaCarpeta
                for extImagen in extensionesImagen {
                    let candidata = entrada.deletingPathExtension()
                        .appendingPathExtension(extImagen)
                    if fm.fileExists(atPath: candidata.path) {
                        caratula = (relativa(candidata, desde: carpeta),
                                    leerCaratula(candidata))
                        break
                    }
                }
                registrar(Detectado(titleID: id,
                                    nombreVisible: nombreLimpio(
                                        entrada.deletingPathExtension().lastPathComponent)),
                          archivo: archivo, caratula: caratula)
            }
        }

        recorrer(carpeta, profundidad: 0, titleIDPadre: nil)
        return resultado
    }

    // MARK: Piezas

    /// Carátula en la raíz de una carpeta de juego (cover.jpg, icon.png…).
    private static func caratulaEn(_ carpetaJuego: URL, raiz: URL)
        -> (ruta: String, datos: Data?)? {
        guard let entradas = try? FileManager.default.contentsOfDirectory(
            at: carpetaJuego, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]) else { return nil }
        for entrada in entradas {
            let ext = entrada.pathExtension.lowercased()
            let base = entrada.deletingPathExtension().lastPathComponent.lowercased()
            if extensionesImagen.contains(ext), nombresCaratula.contains(base) {
                return (relativa(entrada, desde: raiz), leerCaratula(entrada))
            }
        }
        return nil
    }

    private static func nombresCarpetaEsCaratula(_ base: String) -> Bool {
        nombresCaratula.contains(base)
    }

    /// Carpeta de volcado en el formato del original: `base/` con
    /// exefs/romfs/program dentro, `updates/<versión numérica>/`, o
    /// un `nsp-direct.tsv` (directo ya importado). Su actualización
    /// y sus DLC viven dentro (`updates/`, `dlc/`).
    private static func esCarpetaDeVolcado(_ url: URL) -> Bool {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.appendingPathComponent("nsp-direct.tsv").path) {
            return true
        }
        let base = url.appendingPathComponent("base", isDirectory: true)
        for marca in ["exefs", "romfs", "program"] {
            var esCarpeta: ObjCBool = false
            if fm.fileExists(atPath: base.appendingPathComponent(marca).path,
                             isDirectory: &esCarpeta), esCarpeta.boolValue {
                return true
            }
        }
        let updates = url.appendingPathComponent("updates", isDirectory: true)
        if let versiones = try? fm.contentsOfDirectory(
            at: updates, includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]),
           versiones.contains(where: {
               !$0.lastPathComponent.isEmpty
                   && $0.lastPathComponent.allSatisfy(\.isNumber)
           }) {
            return true
        }
        return false
    }

    private static func esCarpetaDeJuego(_ url: URL) -> Bool {
        let fm = FileManager.default
        for marca in ["romfs", "exefs"] {
            var esCarpeta: ObjCBool = false
            if fm.fileExists(atPath: url.appendingPathComponent(marca).path,
                             isDirectory: &esCarpeta), esCarpeta.boolValue {
                return true
            }
        }
        return false
    }

    private static func leerCaratula(_ url: URL) -> Data? {
        guard let valores = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let tamano = valores.fileSize, tamano <= tamanoMaximoCaratula
        else { return nil }
        return try? Data(contentsOf: url)
    }

    private static func relativa(_ url: URL, desde raiz: URL) -> String {
        // Por componentes y con enlaces resueltos: el prefijo de
        // texto fallaba con /var vs /private/var y dejaba solo el
        // nombre, apuntando el constructor a una ruta que no existe.
        let destino = url.resolvingSymlinksInPath().pathComponents
        let base = raiz.resolvingSymlinksInPath().pathComponents
        guard destino.count > base.count,
              Array(destino.prefix(base.count)) == base else {
            return url.lastPathComponent
        }
        return destino.dropFirst(base.count).joined(separator: "/")
    }

    /// Title ID de 16 hex en el nombre, p. ej. `Juego [0100C49025D3E000][v1.0].nsp`.
    static func titleID(en texto: String) -> String? {
        // Con límites: 16 hex dentro de un hash más largo no es un
        // title ID.
        let patron = "(?<![0-9A-Fa-f])[0-9A-Fa-f]{16}(?![0-9A-Fa-f])"
        guard let rango = texto.range(of: patron, options: .regularExpression)
        else { return nil }
        let id = String(texto[rango]).uppercased()
        // Los title ID de Switch 1 empiezan por 01; evita confundir hashes.
        return id.hasPrefix("01") ? id : nil
    }

    /// Versión en el nombre: `[v1.2.0]`, `[v65536]` (número de versión
    /// de Switch tal cual), `v1.2.0` o `[1.2.0]`.
    static func version(en texto: String) -> String? {
        for patron in ["\\[v([0-9]+(?:\\.[0-9]+)+)\\]",
                       "\\[v([0-9]+)\\]",
                       "\\bv([0-9]+(?:\\.[0-9]+)+)\\b",
                       "\\[([0-9]+(?:\\.[0-9]+)+)\\]"] {
            if let regex = try? NSRegularExpression(pattern: patron),
               let m = regex.firstMatch(in: texto,
                                        range: NSRange(texto.startIndex..., in: texto)),
               m.numberOfRanges > 1,
               let rango = Range(m.range(at: 1), in: texto) {
                return String(texto[rango])
            }
        }
        return nil
    }

    /// Base `…000`, actualización `…800`, DLC el resto, como en
    /// Switch. Un title ID `04…` es el programa 1 de una edición
    /// Switch 2 (su DLC conserva el `01…` del base, pack_dump.py):
    /// es un juego, no un DLC.
    static func tipoPorTitleID(_ id: String) -> TipoArchivoJuego {
        if id.hasPrefix("04") { return .base }
        if id.hasSuffix("000") { return .base }
        if id.hasSuffix("800") { return .actualizacion }
        return .dlc
    }

    /// Title ID base de una actualización/DLC, para cruzar con el
    /// catálogo y agrupar las partes con su juego. La cuenta del
    /// original (pack_dump.dlc_index): DLC = base + 0x1000 + índice
    /// (índice 1…2000 en los 12 bits bajos), actualización =
    /// base + 0x800, parche de datos de un DLC = DLC + 0x800. La
    /// versión anterior (quitar los 3 últimos dígitos y poner 000)
    /// solo acertaba con la actualización: un DLC 01007EF00011F001
    /// daba base 01007EF00011F000 en vez de 01007EF00011E000 y
    /// quedaba como juego suelto sin perfil, nunca junto a su base.
    static func titleIDBase(_ id: String) -> String {
        guard id.count == 16, !id.hasPrefix("04"),
              let valor = UInt64(id, radix: 16) else { return id }
        let bajo = valor & 0xFFF
        let base: UInt64
        if bajo == 0 {
            base = valor
        } else if bajo == 0x800 {
            base = valor - 0x800                    // actualización
        } else if bajo > 0x800 {
            let dlc = valor - 0x800                 // parche de datos
            base = dlc - 0x1000 - (dlc & 0xFFF)
        } else {
            base = valor - 0x1000 - bajo            // DLC
        }
        return String(format: "%016llX", base)
    }

    /// Índice AOC de un DLC para su juego (pack_dump.dlc_index, el
    /// nombre en DM_AOC_DIR y en las filas aoc de pack.tsv), o nil
    /// si ese title ID no es un DLC de ese base (índice 1…2000).
    static func indiceDLC(_ id: String, base baseID: String) -> Int? {
        guard let tid = UInt64(id, radix: 16),
              let app = UInt64(baseID, radix: 16) else { return nil }
        let mascara: UInt64 = 0x00FF_FFFF_FFFF_FFFF
        let indice = Int64(tid & mascara)
            - Int64(app & mascara & ~UInt64(0xFF)) - 0x1000
        return (1...2000).contains(indice) ? Int(indice) : nil
    }

    /// Nombre visible sin title ID, versión ni corchetes de volcado.
    static func nombreLimpio(_ texto: String) -> String {
        var nombre = texto
        for patron in ["\\[[0-9A-Fa-f]{16}\\]", "\\[v?[0-9]+(?:\\.[0-9]+)*\\]",
                       "\\((?:USA|EUR|JPN|World|En|Es)[^)]*\\)"] {
            nombre = nombre.replacingOccurrences(of: patron, with: "",
                                                 options: .regularExpression)
        }
        nombre = nombre.replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        while nombre.contains("  ") {
            nombre = nombre.replacingOccurrences(of: "  ", with: " ")
        }
        return nombre.isEmpty ? texto : nombre
    }
}
