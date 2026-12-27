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
        var porClave: [String: Int] = [:]   // clave -> índice en detectados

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
                    // Carpeta de juego volcada: romfs/ o exefs/ dentro.
                    if esCarpetaDeJuego(entrada) {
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
                let tipo: TipoArchivoJuego
                if ext == "nup" {
                    tipo = .construido
                } else if let id {
                    tipo = tipoPorTitleID(id)
                } else {
                    tipo = .base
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
        let ruta = url.path
        let base = raiz.path.hasSuffix("/") ? raiz.path : raiz.path + "/"
        return ruta.hasPrefix(base) ? String(ruta.dropFirst(base.count)) : url.lastPathComponent
    }

    /// Title ID de 16 hex en el nombre, p. ej. `Juego [0100C49025D3E000][v1.0].nsp`.
    static func titleID(en texto: String) -> String? {
        let patron = "[0-9A-Fa-f]{16}"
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

    /// Base `…000`, actualización `…800`, DLC el resto, como en Switch.
    static func tipoPorTitleID(_ id: String) -> TipoArchivoJuego {
        if id.hasSuffix("000") { return .base }
        if id.hasSuffix("800") { return .actualizacion }
        return .dlc
    }

    /// Title ID base de una actualización/DLC, para cruzar con el catálogo.
    static func titleIDBase(_ id: String) -> String {
        String(id.dropLast(3)) + "000"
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
