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

    /// Nombre de paquete del catálogo, por bytes
    /// (r93): «^hex16(-[A-Za-z0-9]+-version)?\.dsmod
    /// \.zip\z» con version «[0-9][0-9A-Za-z.\-]*».
    /// La regex se compilaba por paquete leído y
    /// corría por activo del catálogo (10.000). El
    /// sufijo se quita primero: la versión voraz de
    /// la regex también puede llevar «.dsmod.zip»
    /// dentro y manda el último sufijo.
    static func analizarNombrePaquete(_ nombre: String)
        -> (titulo: String, paquete: String?,
            version: String?)? {
        guard nombre.hasSuffix(".dsmod.zip") else {
            return nil
        }
        let cuerpo = nombre.dropLast(10)
        guard cuerpo.utf8.count >= 16 else { return nil }
        let titulo = String(cuerpo.prefix(16))
        guard ModKits.esHexASCII(titulo, minimo: 16,
                                 maximo: 16) else {
            return nil
        }
        let resto = cuerpo.dropFirst(16)
        if resto.isEmpty { return (titulo, nil, nil) }
        guard resto.hasPrefix("-") else { return nil }
        let trasGuion = resto.dropFirst()
        guard let guion = trasGuion.firstIndex(of: "-")
        else { return nil }
        let paquete = trasGuion[..<guion]
        let version = trasGuion[trasGuion.index(after: guion)...]
        guard !paquete.isEmpty,
              paquete.utf8.allSatisfy({ b in
                  (48...57).contains(b)
                      || (65...90).contains(b)
                      || (97...122).contains(b)
              }),
              let primero = version.utf8.first,
              (48...57).contains(primero),
              version.utf8.allSatisfy({ b in
                  (48...57).contains(b)
                      || (65...90).contains(b)
                      || (97...122).contains(b)
                      || b == 46 || b == 45
              })
        else { return nil }
        return (titulo, String(paquete), String(version))
    }

    /// Primer 64-hex del texto (con «sha256:»
    /// delante si se pide), por bytes (r93): la
    /// regex se compilaba por activo con digest y
    /// por descarga de huella hermana. Como la
    /// regex, un «sha256:» sin 64 hex detrás no
    /// tapa uno posterior que sí los trae.
    static func shaEnTexto(_ texto: String,
                           conPrefijo: Bool) -> String? {
        let b = Array(texto.utf8)
        func esHex(_ byte: UInt8) -> Bool {
            (48...57).contains(byte)
                || (65...70).contains(byte)
                || (97...102).contains(byte)
        }
        func hex64(desde i: Int) -> String? {
            guard i + 64 <= b.count,
                  b[i..<(i + 64)].allSatisfy(esHex)
            else { return nil }
            return String(decoding: b[i..<(i + 64)],
                          as: UTF8.self).lowercased()
        }
        if conPrefijo {
            let prefijo = Array("sha256:".utf8)
            guard b.count >= prefijo.count + 64 else {
                return nil
            }
            for i in 0...(b.count - prefijo.count - 64)
            where b[i] == 115
                && Array(b[i..<(i + prefijo.count)])
                    == prefijo {
                if let sha = hex64(desde: i + prefijo.count) {
                    return sha
                }
            }
            return nil
        }
        guard b.count >= 64 else { return nil }
        for i in 0...(b.count - 64) {
            if let sha = hex64(desde: i) { return sha }
        }
        return nil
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
                // Sin «descárgalo otra vez»: varios motivos
                // (sin huella, dirección no válida, ya hay
                // una instalación en curso) darían lo mismo
                // al reintentar tal cual.
                return "No se ha instalado el companion: "
                    + "\(porque)."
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
        try leerConEntradas(zip, nombreArchivo: nombreArchivo).info
    }

    /// Como `leer`, devolviendo también las entradas ya
    /// infladas: instalar las volvía a inflar enteras
    /// (hasta 512 MiB otra copia en memoria, y descargar
    /// leía antes de instalar: tres infladas del mismo
    /// paquete en LiveContainer).
    private static func leerConEntradas(
        _ zip: Data, nombreArchivo: String?
    ) throws -> (info: Info,
                 entradas: [(nombre: String, datos: Data)]) {
        // Total descomprimido antes de inflar: el tope de
        // instalar (512 MiB) se miraba después de cargar
        // todas las entradas en memoria dos veces.
        guard ModKits.totalDescomprimidoEnZip(
                zip, maximo: 512 << 20, maximoEntradas: 20000),
              let entradas = try? ZipPnc.leer(
                  zip, maximoTotal: 512 << 20,
                  maximoEntradas: 20000) else {
            throw Rechazo.noEsCompanion
        }
        var packageJson: String?
        var manifiesto: String?
        var clavesVistas: Set<String> = []
        // Ruta imposible (megas o miles de componentes):
        // la clave de duplicados y la extracción la
        // transformaban/construían cuadrática y ningún
        // sistema de archivos la admite.
        guard entradas.allSatisfy({
            $0.nombre.utf8.count <= 1024
                && $0.nombre.split(separator: "/").count <= 64
        }) else {
            throw Rechazo.danado("trae una ruta imposible")
        }
        for entrada in entradas where !entrada.nombre.hasSuffix("/") {
            // Duplicada: la huella comprobada sería la de una
            // y la instalada la otra (la última al extraer).
            // También por mayúsculas, normalización Unicode
            // y barra invertida: al extraer son la misma ruta.
            // Con conjunto: recorrer las claves transformando
            // cada una era cuadrático con 20k entradas.
            // Componentes vacíos fuera de la clave: al
            // extraer, «dualscreen//manifest.json» cae sobre
            // «dualscreen/manifest.json» y pisaba el
            // manifiesto ya validado (otro juego, otro
            // módulo) sin salir como duplicada.
            // Plegado completo, no lowercased(): en APFS
            // «dualſcreen/manifest.json» y
            // «dualscreen/manifest.json» son la misma
            // ruta (ſ pliega a s; también ß→ss, ﬀ→ff y
            // K→k) y lowercased() los veía distintos, así
            // que la segunda entrada pisaba al extraer el
            // manifiesto ya validado (r53).
            let claveEntrada = entrada.nombre
                .replacingOccurrences(of: "\\", with: "/")
                .split(separator: "/").joined(separator: "/")
                .folding(options: [.caseInsensitive],
                         locale: nil)
                .precomposedStringWithCanonicalMapping
            guard clavesVistas.insert(claveEntrada).inserted else {
                throw Rechazo.danado(
                    "trae \(textoSeguroAcotado(entrada.nombre, maximo: 256)) dos veces")
            }
            if entrada.nombre == "package.json"
                || entrada.nombre == "dualscreen/manifest.json" {
                // El tope del original (CompanionFile
                // MAX_JSON, 64 MiB): el manifiesto más
                // grande de hoy pasa de 1 MiB (queda bajo
                // 2 MiB, dice su comentario) y con 1 MiB
                // esos companions legítimos se rechazaban
                // como enormes. Las entradas ya vienen
                // acotadas a 512 MiB en total.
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
        func tituloValido(_ texto: String?,
                          conPrefijo0x: Bool = false) -> String? {
            // trim() de Java, no .whitespaces: este dejaba
            // el salto final (el $ de la regex casa antes
            // de él y el titleID viajaba con «\n», otro
            // juego) y quitaba el NBSP que field() deja.
            // Tope antes de recortar (r91): un
            // title_id de megas con un espacio al
            // extremo se copiaba entero desde un JSON
            // de hasta 64 MiB para no ser hex16; el
            // relleno absurdo ya no nombra juego.
            guard let crudo = texto, crudo.utf8.count <= 128
            else { return nil }
            var t = ModKits.recortarJava(crudo)
            // Como CompanionFile.read: el «0x» solo se
            // quita del manifiesto; en package.json un
            // title_id con «0x» no nombra ningún juego y
            // aceptarlo instalaba un companion que el
            // runtime (que busca en el manifiesto) nunca
            // carga. El recorte es el de su field().
            if conPrefijo0x, t.hasPrefix("0x") {
                t = String(t.dropFirst(2))
            }
            // Por bytes (r93): regex compilada por
            // title_id y por paquete candidato.
            return ModKits.esHexASCII(t, minimo: 16,
                                      maximo: 16)
                ? mayusculasASCII(t) : nil
        }
        // JSON de verdad para los campos: la regex cogía la
        // primera clave que apareciera, también dentro de
        // otro objeto o de una cadena, y el runtime lee otra.
        // sinClavesDuplicadas primero (r69): es el
        // lector con guarda de profundidad (256) y
        // objetoJSON parseaba antes sin ella un
        // package.json/manifiesto de hasta 64 MiB
        // con decenas de miles de «[[[[…».
        guard sinClavesDuplicadas(packageJson),
              sinClavesDuplicadas(manifiesto),
              let paqueteObj = objetoJSON(packageJson),
              let manifiestoObj = objetoJSON(manifiesto) else {
            throw Rechazo.danado("su package.json o su manifiesto "
                + "no es JSON válido o repite una clave")
        }
        let tituloPaquete = tituloValido(
            paqueteObj["title_id"] as? String)
        let tituloManifiesto = tituloValido(
            tituloEnManifiesto(manifiesto), conPrefijo0x: true)
        let tituloManifiestoEntero = tituloValido(
            manifiestoObj["title_id"] as? String,
            conPrefijo0x: true)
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
        if let nombreArchivo,
           let nombre = analizarNombrePaquete(nombreArchivo),
           mayusculasASCII(nombre.titulo) == titleID {
            paqueteArchivo = nombre.paquete
            versionArchivo = nombre.version
        }
        // field() del original recorta el valor: una
        // versión con espacios alrededor es la misma.
        // Tope antes de recortar (r91), como el
        // title_id: una versión de megas con relleno
        // se copiaba entera; manda la del archivo.
        let version = (paqueteObj["version"] as? String)
            .flatMap {
                $0.utf8.count <= 128
                    ? ModKits.recortarJava($0) : nil
            }
            .flatMap { $0.isEmpty ? nil : $0 }
            ?? versionArchivo
        guard let version,
              ModKits.esVersionCompanion(version),
              !version.contains("..")
        else { throw Rechazo.danado("no nombra ninguna versión") }
        // La librería del módulo para Android: su SHA-256 tiene que
        // ser el del manifiesto, como en el original. En iOS no se
        // carga (ver cabecera), pero un paquete dañado se rechaza
        // igual antes de guardarlo.
        var traeModulo = false
        if let bloque = buscarModuloAndroid(manifiesto) {
            // Bloque acotado antes de `campo` (r86):
            // el manifiesto admite 64 MiB y un bloque
            // «android-arm64-v8a» de megas con miles
            // de «"path": "» sin cerrar hacía
            // retroceder la regex de `campo` por
            // cada intento al instalar un paquete
            // artesanal. El bloque real trae ruta y
            // huella; 1 MiB sobra.
            guard bloque.utf8.count <= 1 << 20 else {
                throw Rechazo.danado(
                    "su módulo Android no nombra ruta y huella")
            }
            traeModulo = true
            // field() recorta ruta y huella: con salto
            // final la regex $ casaba y la comparación
            // de huella fallaba contra la suya.
            guard let ruta = campo(bloque, "path"),
                  let quiere = campo(bloque, "sha256")
            else {
                throw Rechazo.danado(
                    "su módulo Android no nombra ruta y huella")
            }
            guard ruta.count <= 512,
                  !ruta.hasPrefix("/"), !ruta.contains("\\"),
                  !ruta.split(separator: "/").contains(".."),
                  ModKits.esHexASCII(quiere, minimo: 64,
                                     maximo: 64)
            else {
                throw Rechazo.danado(
                    "su módulo Android no nombra ruta y huella")
            }
            // Solo se hashea el módulo: hashear todas las
            // entradas (hasta 512 MiB) en cada lectura era
            // trabajo y memoria sin uso.
            guard let entradaModulo = entradas.first(where: {
                      $0.nombre == "dualscreen/" + ruta
                  }) else {
                throw Rechazo.danado(
                    "falta \(textoSeguroAcotado(ruta, maximo: 256))")
            }
            let tiene = ModKits.sha256Hex(entradaModulo.datos)
            guard tiene.lowercased() == quiere.lowercased() else {
                throw Rechazo.danado(
                    "\(textoSeguroAcotado(ruta, maximo: 256)) no coincide con su huella")
            }
        }
        guard let minimoPaquete = numeroJSON(
                paqueteObj, "min_runtime"),
              let minimoManifiesto = numeroJSON(
                manifiestoObj, "min_runtime") else {
            throw Rechazo.danado("su min_runtime no es un entero")
        }
        let minimo = max(minimoPaquete, minimoManifiesto)
        return (Info(titleID: titleID, version: version,
                    nombre: ModsYTrucosAplicados
                        .nombreVisibleSeguro(textoAcotado(
                            paqueteObj["name"] as? String ?? "",
                            maximo: 128)),
                    paqueteArchivo: paqueteArchivo,
                    runtimeMinimo: minimo,
                    traeModuloAndroid: traeModulo), entradas)
    }

    /// Qué haría instalarlo para este juego, o el rechazo.
    static func decidir(_ info: Info, para titleID: String) throws {
        // Hex16 real (r91): info.titleID es hex16 y
        // un titleID guardado de megas se copiaba
        // entero para rechazar igual.
        guard titleID.utf8.count == 16,
              info.titleID == mayusculasASCII(titleID) else {
            throw Rechazo.otroJuego(info.titleID)
        }
        guard info.runtimeMinimo <= versionRuntime else {
            throw Rechazo.necesitaAppNueva(info.runtimeMinimo)
        }
    }

    /// El title_id donde lo busca el runtime
    /// (rt_scan_root: fread de 4095 BYTES y strstr). Cortar
    /// a 4095 caracteres aceptaba un manifiesto con
    /// multibyte antes del title_id que el runtime no ve:
    /// se instalaba como de este juego y nunca cargaba, y
    /// «instalado»/quitar lo veían donde el motor no.
    private static func tituloEnManifiesto(_ texto: String)
        -> String? {
        campo(String(decoding: Data(texto.utf8.prefix(4095)),
                     as: UTF8.self), "title_id")
    }

    /// ¿El manifiesto instalado nombra este juego, como
    /// lo reconoce el escaneo del original
    /// (`CompanionSection.manifestTitle`: primera
    /// «"title_id"», siguiente comilla, blancos de Java,
    /// «0x»/«0X» opcional y hasta 16 dígitos hex leídos
    /// como número)? Comparar el texto en mayúsculas
    /// dejaba invisible —sin «instalado», sin quitar y
    /// sin freno de bajada de versión— un companion cuyo
    /// manifiesto trae «0x0100…» (que instalar acepta) o
    /// 15 dígitos con el cero inicial omitido, y en
    /// cambio contaba como de este juego, y quitar lo
    /// borraba, uno con ligadura «ﬀ» que al subir a
    /// mayúsculas fabricaba el title ID (r53).
    private static func tituloManifiestoEs(
        _ texto: String, titleID: String) -> Bool {
        guard let quiere = UInt64(titleID, radix: 16),
              quiere != 0,
              let clave = texto.range(of: "\"title_id\"")
        else { return false }
        let resto = texto[clave.upperBound...]
        guard let comilla = resto.firstIndex(of: "\"")
        else { return false }
        var escalares = Array(
            resto[resto.index(after: comilla)...].unicodeScalars)
        // Blancos alcanzables en el original: lee los
        // bytes como ISO-8859-1, así que un espacio em
        // (U+2003 en UTF-8) allí es «â€ƒ» y para la
        // lectura; aquí se saltaba y casaba (r56).
        let blancos: Set<UInt32> = [
            0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x1C, 0x1D, 0x1E,
            0x1F, 0x20]
        while let primero = escalares.first,
              blancos.contains(primero.value) {
            escalares.removeFirst()
        }
        if escalares.count >= 2, escalares[0].value == 0x30,
           (escalares[1].value == 0x78
            || escalares[1].value == 0x58) {
            escalares.removeFirst(2)
        }
        func digito(_ valor: UInt32) -> UInt64? {
            switch valor {
            case 0x30...0x39: return UInt64(valor - 0x30)
            case 0x41...0x46: return UInt64(valor - 0x41 + 10)
            case 0x61...0x66: return UInt64(valor - 0x61 + 10)
            // Sin ancho completo ni otros Nd: en
            // ISO-8859-1 esos dígitos no existen y
            // Character.digit nunca los ve (r56).
            default: return nil
            }
        }
        var valor: UInt64 = 0
        var digitos = 0
        for escalar in escalares.prefix(16) {
            guard let d = digito(escalar.value) else { break }
            valor = valor * 16 + d
            digitos += 1
        }
        return digitos > 0 && valor == quiere
    }

    /// Busca «"clave"» y devuelve el índice tras
    /// «:» y los blancos Java, como el principio
    /// de las regex de campo/numero (r93: se
    /// compilaba una por llamada y por paquete
    /// candidato al escanear instalados). Prueba
    /// cada aparición en orden, como firstMatch.
    private static func trasClave(
        _ bytes: [UInt8], _ clave: String,
        desde: Int) -> (siguiente: Int, valor: Int)? {
        let buscado = Array(("\"" + clave + "\"").utf8)
        guard bytes.count >= buscado.count else {
            return nil
        }
        var i = desde
        while i + buscado.count <= bytes.count {
            if bytes[i] == 34,
               Array(bytes[i..<(i + buscado.count)])
                   == buscado {
                var j = i + buscado.count
                while j < bytes.count,
                      [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D]
                          .contains(bytes[j]) {
                    j += 1
                }
                if j < bytes.count, bytes[j] == 58 {
                    j += 1
                    while j < bytes.count,
                          [0x20, 0x09, 0x0A, 0x0B, 0x0C,
                           0x0D].contains(bytes[j]) {
                        j += 1
                    }
                    return (i + 1, j)
                }
            }
            i += 1
        }
        return nil
    }

    private static func campo(_ json: String, _ clave: String) -> String? {
        // \s de Java ([ \t\n\x0B\f\r]), no el de ICU:
        // con NBSP entre clave y «:» campo() encontraba
        // un title_id que field() del original no ve y
        // el paquete se rechazaba por nombrar otro juego
        // (o entraba sin title en package.json) (r53).
        // Valor: "((?:[^"\\]|\\.)*)" — el «.» de ICU
        // no casa terminadores de línea tras la barra.
        let bytes = Array(json.utf8)
        var desde = 0
        while let hallazgo = trasClave(bytes, clave,
                                       desde: desde) {
            desde = hallazgo.siguiente
            var i = hallazgo.valor
            guard i < bytes.count, bytes[i] == 34
            else { continue }
            i += 1
            let inicioValor = i
            var unidadesUTF16 = 0
            var finValor: Int? = nil
            while i < bytes.count {
                let b = bytes[i]
                if b == 34 {
                    finValor = i
                    break
                }
                if b == 92 {
                    // \\. : el siguiente escalar no
                    // puede ser terminador de línea.
                    guard i + 1 < bytes.count else { break }
                    let siguiente = bytes[i + 1]
                    if siguiente == 0x0A || siguiente == 0x0D {
                        break
                    }
                    // U+0085/U+2028/U+2029 en UTF-8.
                    if siguiente == 0xC2, i + 2 < bytes.count,
                       bytes[i + 2] == 0x85 { break }
                    if siguiente == 0xE2, i + 3 < bytes.count,
                       bytes[i + 2] == 0x80,
                       bytes[i + 3] == 0xA8
                           || bytes[i + 3] == 0xA9 {
                        break
                    }
                    // La pareja entera: la comilla
                    // escapada no cierra el valor.
                    unidadesUTF16 += 1
                    i += 1
                    let escapado = bytes[i]
                    unidadesUTF16 += escapado >= 0xF0 ? 2 : 1
                    i += escapado < 0x80 ? 1
                        : escapado < 0xE0 ? 2
                        : escapado < 0xF0 ? 3 : 4
                    continue
                }
                // Unidades UTF-16 del escalar que
                // empieza aquí (continuaciones no
                // cuentan; el plano astral, dos).
                if b < 0x80 || (0xC0...0xEF).contains(b) {
                    unidadesUTF16 += 1
                } else if b >= 0xF0 {
                    unidadesUTF16 += 2
                }
                i += 1
            }
            guard let fin = finValor else { continue }
            // Valor enorme (package.json admite 64 MiB): se
            // copiaba entero y se transformaba tres veces
            // para campos que luego se acotan a ≤128 o se
            // validan cortos (versión/ruta/huella/title ID).
            // Pasado el tope, solo el nombre conserva su
            // principio; lo demás no puede validar igual.
            var corte = fin
            if unidadesUTF16 > 8192 {
                guard clave == "name" else { return nil }
                // 8.192 unidades UTF-16 sin partir un
                // par surrogate, como el rango de la
                // regex y su repliegue a 8.191.
                var unidades = 0
                var j = inicioValor
                while j < fin {
                    let b = bytes[j]
                    let suma = b < 0x80
                        || (0xC0...0xEF).contains(b) ? 1
                        : b >= 0xF0 ? 2 : 0
                    if unidades + suma > 8192 { break }
                    unidades += suma
                    j += 1
                }
                corte = j
            }
            let valorCrudo = String(
                decoding: bytes[inicioValor..<corte],
                as: UTF8.self)
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\/", with: "/")
                .replacingOccurrences(of: "\\\\", with: "\\")
            let valor = ModKits.recortarJava(valorCrudo)
            return valor.isEmpty ? nil : valor
        }
        return nil
    }

    /// Los primeros bytes de un JSON instalado, sin cargar
    /// el archivo entero: un manifiesto/package enorme en
    /// packs/peanuts (puesto a mano o dañado) se cargaba
    /// entero en cada consulta de «instalado».
    private static func textoPrefijo(_ url: URL,
                                     maximo: Int = 8192) -> String? {
        // Solo regular: un FIFO como manifest.json en
        // packs/peanuts (visible) colgaba cada consulta de
        // «instalado» al abrirlo.
        guard (try? url.resourceValues(
                forKeys: [.isRegularFileKey]))?.isRegularFile
                == true,
              let lector = try? FileHandle(forReadingFrom: url),
              let datos = try? lector.read(upToCount: maximo)
        else { return nil }
        try? lector.close()
        return String(decoding: datos, as: UTF8.self)
    }

    private static func numero(_ json: String, _ clave: String) -> Int {
        // Como campo: \s y \b de Java son ASCII; en
        // ICU «123é» no tiene boundary tras el 3 y el
        // min_runtime salía 0 donde number() lee 123.
        // «([0-9]{1,9})(?![0-9A-Za-z_])» por bytes
        // (r93): una racha de 10+ dígitos no casa en
        // esa aparición, como el backtracking.
        let bytes = Array(json.utf8)
        var desde = 0
        while let hallazgo = trasClave(bytes, clave,
                                       desde: desde) {
            desde = hallazgo.siguiente
            var i = hallazgo.valor
            var valor = 0
            var digitos = 0
            while i < bytes.count,
                  (48...57).contains(bytes[i]) {
                if digitos < 9 {
                    valor = valor * 10 + Int(bytes[i] - 48)
                }
                digitos += 1
                i += 1
            }
            guard digitos >= 1, digitos <= 9 else {
                continue
            }
            if i < bytes.count {
                let b = bytes[i]
                if (48...57).contains(b)
                    || (65...90).contains(b)
                    || (97...122).contains(b) || b == 95 {
                    continue
                }
            }
            return valor
        }
        return 0
    }

    private static func objetoJSON(_ texto: String)
        -> [String: Any]? {
        // BOM de editor de Windows fuera: field() del
        // original lo atraviesa y JSONSerialization no.
        let limpio = texto.hasPrefix("\u{FEFF}")
            ? String(texto.dropFirst()) : texto
        return (try? JSONSerialization.jsonObject(
            with: Data(limpio.utf8))) as? [String: Any]
    }


    /// Sin claves repetidas en ningún objeto: el
    /// original lee con `field()`/`number()` (la
    /// PRIMERA aparición, también anidada) y aquí
    /// JSONSerialization se queda con la ÚLTIMA, así
    /// que un package.json con «version» dos veces
    /// («9.0» y luego «1.0») se instalaba como 1.0 y
    /// «instalado» (campo, la primera) leía 9.0: la
    /// 2.0 legítima se rechazaba por bajada. Igual
    /// min_runtime (999 y luego 1: entraba en una app
    /// que no lo sostiene) y el bloque del módulo.
    /// JSON válido de verdad no repite claves (r54).
    private static func sinClavesDuplicadas(
        _ texto: String) -> Bool {
        // Por bytes UTF-8 y sin construir los valores
        // cadena (r85): Array(unicodeScalars) de un
        // package.json/manifiesto de 64 MiB eran ~256 MiB
        // y cadena() construía además cada valor entero
        // (una cadena de decenas de MiB se copiaba para
        // tirarla), en LiveContainer antes de parsear.
        // Solo las claves se decodifican, que son las que
        // se comparan; el resto se recorre validando
        // escapes y pares surrogate como antes.
        let bytes = Array(texto.utf8)
        var i = 0
        func blanco() {
            while i < bytes.count,
                  [0x20, 0x09, 0x0A, 0x0D].contains(
                      bytes[i]) { i += 1 }
        }
        func cadena(devolver: Bool) -> String? {
            guard i < bytes.count,
                  bytes[i] == 0x22 else { return nil }
            i += 1
            var salida = String.UnicodeScalarView()
            while i < bytes.count {
                let v = bytes[i]
                i += 1
                if v == 0x22 {
                    return devolver ? String(salida) : ""
                }
                if v != 0x5C {
                    if v < 0x80 {
                        if devolver {
                            salida.append(UnicodeScalar(v))
                        }
                        continue
                    }
                    // Secuencia multibyte del texto ya
                    // válido: se salta entera y solo se
                    // decodifica si es clave.
                    var valor: UInt32
                    var extra: Int
                    switch v {
                    case 0xC0...0xDF:
                        valor = UInt32(v & 0x1F); extra = 1
                    case 0xE0...0xEF:
                        valor = UInt32(v & 0x0F); extra = 2
                    default:
                        valor = UInt32(v & 0x07); extra = 3
                    }
                    for _ in 0..<extra {
                        guard i < bytes.count,
                              bytes[i] >= 0x80 && bytes[i] <= 0xBF
                        else { return nil }
                        valor = valor << 6
                            | UInt32(bytes[i] & 0x3F)
                        i += 1
                    }
                    if devolver {
                        guard let escalar =
                                UnicodeScalar(valor)
                        else { return nil }
                        salida.append(escalar)
                    }
                    continue
                }
                guard i < bytes.count else { return nil }
                let e = bytes[i]
                i += 1
                switch e {
                case 0x22: if devolver { salida.append("\"") }
                case 0x5C: if devolver { salida.append("\\") }
                case 0x2F: if devolver { salida.append("/") }
                case 0x62: if devolver { salida.append("\u{08}") }
                case 0x66: if devolver { salida.append("\u{0C}") }
                case 0x6E: if devolver { salida.append("\n") }
                case 0x72: if devolver { salida.append("\r") }
                case 0x74: if devolver { salida.append("\t") }
                case 0x75:
                    func hex4() -> UInt32? {
                        guard i + 4 <= bytes.count
                        else { return nil }
                        var valor: UInt32 = 0
                        for k in 0..<4 {
                            let d = bytes[i + k]
                            let digito: UInt32
                            switch d {
                            case 0x30...0x39:
                                digito = UInt32(d - 0x30)
                            case 0x41...0x46:
                                digito = UInt32(d - 0x41 + 10)
                            case 0x61...0x66:
                                digito = UInt32(d - 0x61 + 10)
                            default: return nil
                            }
                            valor = valor * 16 + digito
                        }
                        i += 4
                        return valor
                    }
                    guard var valor = hex4() else { return nil }
                    if (0xD800...0xDBFF).contains(valor),
                       i + 1 < bytes.count,
                       bytes[i] == 0x5C,
                       bytes[i + 1] == 0x75 {
                        i += 2
                        guard let bajo = hex4(),
                              (0xDC00...0xDFFF).contains(bajo)
                        else { return nil }
                        valor = 0x10000
                            + ((valor - 0xD800) << 10)
                            + (bajo - 0xDC00)
                    }
                    guard let escalar = UnicodeScalar(valor)
                    else { return nil }
                    if devolver { salida.append(escalar) }
                default: return nil
                }
            }
            return nil
        }
        func valor(_ profundidad: Int) -> Bool {
            guard profundidad <= 256 else { return false }
            blanco()
            guard i < bytes.count else { return false }
            switch bytes[i] {
            case 0x7B:  // {
                i += 1
                blanco()
                if i < bytes.count,
                   bytes[i] == 0x7D {
                    i += 1
                    return true
                }
                var claves: Set<String> = []
                while true {
                    blanco()
                    guard let clave = cadena(devolver: true),
                          claves.insert(clave).inserted
                    else { return false }
                    blanco()
                    guard i < bytes.count,
                          bytes[i] == 0x3A
                    else { return false }
                    i += 1
                    guard valor(profundidad + 1)
                    else { return false }
                    blanco()
                    guard i < bytes.count else {
                        return false
                    }
                    if bytes[i] == 0x7D {
                        i += 1
                        return true
                    }
                    guard bytes[i] == 0x2C
                    else { return false }
                    i += 1
                }
            case 0x5B:  // [
                i += 1
                blanco()
                if i < bytes.count,
                   bytes[i] == 0x5D {
                    i += 1
                    return true
                }
                while true {
                    guard valor(profundidad + 1)
                    else { return false }
                    blanco()
                    guard i < bytes.count else {
                        return false
                    }
                    if bytes[i] == 0x5D {
                        i += 1
                        return true
                    }
                    guard bytes[i] == 0x2C
                    else { return false }
                    i += 1
                }
            case 0x22:
                return cadena(devolver: false) != nil
            default:
                // Número o literal: hasta el separador.
                let inicio = i
                while i < bytes.count,
                      ![0x2C, 0x7D, 0x5D, 0x20, 0x09,
                        0x0A, 0x0D].contains(
                            bytes[i]) { i += 1 }
                return i > inicio
            }
        }
        if texto.hasPrefix("\u{FEFF}") { i = 3 }
        guard valor(0) else { return false }
        blanco()
        return i == bytes.count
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

    /// Bloque del módulo como la regex del original
    /// (CompanionFile.read): el primero en el texto y
    /// sin llaves dentro. Buscar en el objeto JSON
    /// iteraba `values` —con dos bloques ganaba el que
    /// diera el orden del diccionario— y aceptaba un
    /// bloque con objetos anidados que allí no casa y
    /// no se comprueba (r56).
    private static func buscarModuloAndroid(
        _ manifiesto: String) -> String? {
        // «"android-arm64-v8a"\s*:\s*\{([^{}]*)\}»
        // sin regex ni copia (r93): la regex se
        // compilaba y corría sobre el manifiesto
        // entero (hasta 64 MiB) en cada lectura de
        // paquete, y Array(utf8) lo copiaría entero.
        // Cada aparición se prueba en orden, como
        // firstMatch; un bloque con llaves dentro
        // no casa en esa aparición.
        let clave = "\"android-arm64-v8a\""
        var desde = manifiesto.startIndex
        while let rango = manifiesto.range(
            of: clave, range: desde..<manifiesto.endIndex) {
            desde = manifiesto.index(after: rango.lowerBound)
            var i = rango.upperBound
            func blancos() {
                while i < manifiesto.endIndex,
                      [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D]
                          .contains(
                              manifiesto.utf8[i]) {
                    i = manifiesto.utf8.index(after: i)
                }
            }
            blancos()
            guard i < manifiesto.endIndex,
                  manifiesto.utf8[i] == 58 else { continue }
            i = manifiesto.utf8.index(after: i)
            blancos()
            guard i < manifiesto.endIndex,
                  manifiesto.utf8[i] == 123 else { continue }
            i = manifiesto.utf8.index(after: i)
            let inicio = i
            while i < manifiesto.endIndex,
                  manifiesto.utf8[i] != 123,
                  manifiesto.utf8[i] != 125 {
                i = manifiesto.utf8.index(after: i)
            }
            guard i < manifiesto.endIndex,
                  manifiesto.utf8[i] == 125 else { continue }
            return String(manifiesto[inicio..<i])
        }
        return nil
    }

    /// «.*-([0-9][0-9.]*)$» sustituido por $1,
    /// sin regex por release (r93). El «.» no
    /// cruza terminadores y el «$» casa al final o
    /// ante el terminador final: la versión es la
    /// racha final de dígitos/puntos tras un «-»
    /// en el último tramo sin terminadores, y lo
    /// anterior a ese tramo se conserva.
    static func versionDeTag(_ tag: String) -> String {
        let escalares = Array(tag.unicodeScalars)
        var fin = escalares.count
        var sufijo = ""
        if fin >= 1 {
            let ultimo = escalares[fin - 1].value
            if ultimo == 0x0A || ultimo == 0x0D
                || ultimo == 0x85 || ultimo == 0x2028
                || ultimo == 0x2029 {
                // \r\n es un solo terminador para $.
                if ultimo == 0x0A, fin >= 2,
                   escalares[fin - 2].value == 0x0D {
                    sufijo = "\r\n"
                    fin -= 2
                } else {
                    sufijo = String(escalares[fin - 1])
                    fin -= 1
                }
            }
        }
        var i = fin
        while i > 0 {
            let v = escalares[i - 1].value
            guard (48...57).contains(v) || v == 46
            else { break }
            i -= 1
        }
        guard i < fin, i >= 1,
              escalares[i - 1].value == 45,
              (48...57).contains(escalares[i].value)
        else { return tag }
        // Inicio del tramo sin terminadores que
        // contiene el guion: el «.*» empieza ahí.
        var inicio = i - 1
        while inicio > 0 {
            let v = escalares[inicio - 1].value
            if v == 0x0A || v == 0x0D || v == 0x85
                || v == 0x2028 || v == 0x2029 {
                break
            }
            inicio -= 1
        }
        return String(String.UnicodeScalarView(
            escalares[..<inicio]))
            + String(String.UnicodeScalarView(
                escalares[i..<fin]))
            + sufijo
    }

    // MARK: Catálogo (solo cuando el jugador lo pide)

    struct EntradaCatalogo: Identifiable, Equatable {
        let titleID: String
        let paquete: String
        let version: String
        let url: String
        let tamano: Int
        let sha256: String?
        /// Activo hermano «<zip>.sha256» cuando el
        /// digest no viene (Catalog/Installer.verify
        /// del original): sin él esas entradas se
        /// listaban y siempre se rechazaban (r71).
        var sha256URL: String? = nil
        // Separador que ningún campo trae (title ID
        // hex, paquete [A-Za-z0-9-] y versión
        // [0-9A-Za-z.-]): con «-» el activo viejo
        // (paquete «DualScreen-<title ID>», versión
        // «1») y otro «DualScreen» con versión
        // «<title ID>-1» daban el mismo id y
        // sinDuplicados tiraba una de las dos
        // entradas del catálogo (r96).
        var id: String { "\(titleID)/\(paquete)/\(version)" }
    }

    /// El catálogo de eden-duo-companions para un juego. Red solo
    /// tras el toque del jugador que lo pide; sin eso no se lee.
    /// Como Catalog.fetchVersions del original: todas las
    /// páginas (Link rel=next, hasta 20), sin borradores ni
    /// prereleases, versión del tag si el activo viejo no
    /// la trae y huella del activo hermano .sha256.
    static func catalogo(titleID: String) async throws -> [EntradaCatalogo] {
        // Invariante una vez (r90) y hex16 real
        // (r91): el grupo del activo es hex16, así
        // que con otro titleID —uno guardado de
        // megas se copiaba entero— no hay entrada
        // posible y no se descarga el catálogo.
        guard titleID.utf8.count == 16 else { return [] }
        let titulo = mayusculasASCII(titleID)
        var salida: [EntradaCatalogo] = []
        // Tope de activos mirados: la respuesta admite
        // 16 MiB y cien mil assets con regex cada uno
        // colgaban la búsqueda; para un juego hay unos
        // pocos companions publicados.
        var mirados = 0
        var siguiente: String? = urlReleases
        var pagina = 0
        var paginasVistas: Set<String> = []
        busqueda: while let urlTexto = siguiente, pagina < 20 {
            // Link «next» que se repite (catálogo tocado):
            // 20 descargas de hasta 16 MiB de la misma
            // página sin activos que agoten el tope (r84).
            guard paginasVistas.insert(urlTexto).inserted
            else { break }
            pagina += 1
            siguiente = nil
            guard let url = URL(string: urlTexto),
                  url.scheme == "https",
                  url.host == "api.github.com" else {
                throw Rechazo.danado("el catálogo no respondió")
            }
            var peticion = URLRequest(url: url)
            peticion.timeoutInterval = 30
            peticion.setValue("PeanutsNative-iOS",
                              forHTTPHeaderField: "User-Agent")
            // Con tope durante la transferencia: la
            // respuesta se cargaba entera sin límite.
            let (datos, respuesta) = try await ModKits
                .descargarAcotado(peticion, maximo: 16 << 20,
                                  anfitriones: ["api.github.com"])
            guard let http = respuesta as? HTTPURLResponse,
                  http.statusCode == 200,
                  !ValorJSON.anidamientoExcesivo(datos),
                  let releasesCrudas = try? JSONSerialization
                    .jsonObject(with: datos) as? [Any]
            else {
                throw Rechazo.danado("el catálogo no respondió")
            }
            // Link: <url>; rel="next" (Catalog.nextLink).
            // Cabecera acotada (r87): no cuenta en el
            // tope de cuerpo de 16 MiB y una enorme se
            // partía y copiaba trozo a trozo, y su URL
            // quedaba guardada en paginasVistas. Una
            // página real de GitHub trae un Link corto;
            // pasado el tope se deja de paginar con lo
            // ya encontrado, sin fingir más páginas.
            if let enlace = http.value(
                forHTTPHeaderField: "Link"),
               enlace.utf8.count <= 16384 {
                for parte in enlace.split(separator: ",") {
                    let trozos = parte.split(separator: ";")
                    guard trozos.count >= 2 else { continue }
                    let u = ModKits.recortarJava(
                        String(trozos[0]))
                    guard u.hasPrefix("<"), u.hasSuffix(">"),
                          trozos.dropFirst().contains(where: {
                              ModKits.recortarJava(String($0))
                                  .replacingOccurrences(
                                      of: " ", with: "")
                                  == "rel=\"next\""
                          }) else { continue }
                    let candidata = String(
                        u.dropFirst().dropLast())
                    if candidata.utf8.count <= 8192 {
                        siguiente = candidata
                    }
                }
            }
            for releaseCruda in releasesCrudas {
                guard let release = releaseCruda
                    as? [String: Any] else { continue }
                // Borrador/prerelease no se ofrece: aquí
                // salía como una versión normal (r71).
                // Solo el booleano JSON: NSNumber puentea
                // el 1 a Bool y un draft numérico (feed
                // tocado) escondía la release (r73).
                func esCiertoJSON(_ valor: Any?) -> Bool {
                    guard let n = valor as? NSNumber,
                          String(cString: n.objCType) == "c"
                    else { return false }
                    return n.boolValue
                }
                if esCiertoJSON(release["draft"])
                    || esCiertoJSON(release["prerelease"]) {
                    continue
                }
                let activos = release["assets"] as? [Any] ?? []
                // Hermanos .sha256 solo si un candidato
                // de esta release los necesita (r94):
                // el mapa se construía recorriendo los
                // primeros 10.000 activos antes de
                // saber si alguno casaba con el título
                // —en un catálogo sin este juego, por
                // cada release y página, para nada— y
                // luego el bucle principal volvía a
                // recorrerlos. Ahora los candidatos sin
                // digest quedan pendientes y el mapa se
                // busca al final de la release, solo
                // con los nombres pedidos, entre los
                // mismos primeros 10.000 activos y con
                // el último duplicado ganando, como
                // antes.
                var pendientes: [(indice: Int,
                                   nombre: String)] = []
                var agotado = false
                // Versión del tag, una vez por release
                // (r88): se contaba en grafemas y se
                // pasaba por la regex por cada activo sin
                // versión en el nombre, y el tag es
                // compartido: uno de megas en una release
                // tocada (respuesta de 16 MiB, hasta
                // 10.000 activos mirados) se recorría
                // miles de veces. Tag acotado antes de la
                // regex (r86), por bytes: una versión
                // válida sale de un tag corto.
                let tagCrudo = release["tag_name"]
                    as? String ?? ""
                let versionTag = versionDeTag(
                    tagCrudo.utf8.count <= 256 ? tagCrudo : "")
                for activoCrudo in activos {
                    guard let activo = activoCrudo
                        as? [String: Any] else { continue }
                    mirados += 1
                    if mirados > 10_000 {
                        // No break busqueda aún: los
                        // pendientes de esta release
                        // resuelven su hermano abajo,
                        // como cuando el mapa se
                        // construía antes del bucle.
                        agotado = true
                        break
                    }
                    guard let nombre = activo["name"] as? String,
                          nombre.utf8.count <= 256,
                          let descarga = activo[
                            "browser_download_url"] as? String,
                          descarga.utf8.count <= 2048,
                          descarga.hasPrefix("https://github.com/")
                    else { continue }
                    // Por bytes (r93): la regex corría
                    // por activo mirado (10.000) y la
                    // de versión/digest se compilaba
                    // por activo que casaba.
                    guard let nombrePaquete =
                            analizarNombrePaquete(nombre),
                          mayusculasASCII(
                              nombrePaquete.titulo) == titulo
                    else { continue }
                    let paquete = nombrePaquete.paquete
                        ?? "DualScreen-\(titulo)"
                    // Activo viejo sin versión: la del tag
                    // («…-1.2» -> 1.2; si no casa, el tag
                    // entero) y se valida como allí; aquí
                    // salía «Versión · …» en blanco (r71).
                    var version = nombrePaquete.version ?? ""
                    if version.isEmpty {
                        version = versionTag
                    }
                    guard ModKits.esVersionCompanion(version),
                          !version.contains("..")
                    else { continue }
                    // digestOf: busca sha256:<64 hex> en
                    // el texto, no solo como prefijo.
                    var sha: String?
                    // Digest acotado antes de la regex
                    // (r86): el de verdad es «sha256:»
                    // + 64 hex; uno de megas se buscaba
                    // entero por activo.
                    if let digest = activo["digest"] as? String,
                       digest.utf8.count <= 512 {
                        sha = shaEnTexto(digest,
                                         conPrefijo: true)
                    }
                    if sha == nil {
                        pendientes.append(
                            (salida.count, nombre))
                    }
                    // Tamaño solo si es número entero
                    // JSON: un true puenteaba a 1 y la
                    // descarga se cortaba a 1 byte con
                    // «no llegó entera»; desconocido = 0
                    // y manda el tope de 256 MiB (r73).
                    let tamanoJSON = (activo["size"]
                        as? NSNumber).flatMap { n -> Int? in
                        let d = n.doubleValue
                        return String(cString: n.objCType) != "c"
                            && d >= 0 && d < 9e15
                            && d == d.rounded() ? Int(d) : nil
                    } ?? 0
                    salida.append(EntradaCatalogo(
                        titleID: titulo,
                        paquete: paquete,
                        version: version, url: descarga,
                        tamano: tamanoJSON,
                        sha256: sha, sha256URL: nil))
                }
                if !pendientes.isEmpty {
                    let pedidos = Set(pendientes.map {
                        $0.nombre + ".sha256"
                    })
                    var porNombre: [String: String] = [:]
                    for activoCrudo in activos.prefix(10_000) {
                        guard let activo = activoCrudo
                                as? [String: Any],
                            let nombre = activo["name"]
                                as? String,
                            nombre.utf8.count <= 512,
                            pedidos.contains(nombre),
                            let descarga = activo[
                                "browser_download_url"]
                                as? String,
                            descarga.utf8.count <= 2048
                        else { continue }
                        porNombre[nombre] = descarga
                    }
                    for pendiente in pendientes {
                        if let hermano = porNombre[
                            pendiente.nombre + ".sha256"],
                           hermano.hasPrefix(
                            "https://github.com/") {
                            salida[pendiente.indice]
                                .sha256URL = hermano
                        }
                    }
                }
                if agotado { break busqueda }
            }
        }
        // Sin repetidos: id es el del ForEach del catálogo.
        // Clave de versión una vez por entrada
        // (r94), no reparseada por comparación.
        let ordenada = salida.map {
            (clave: ModKits.claveVersion($0.version),
             entrada: $0)
        }.sorted {
            ModKits.compararClavesVersion(
                $0.clave, $1.clave) > 0
        }.map(\.entrada)
        return Array(sinDuplicados(ordenada).prefix(200))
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

    /// La raíz como enlace simbólico redirige instalar,
    /// quitar y la reparación de .old a la carpeta apuntada
    /// (packs/ es visible en Archivos): ahí se borra y se
    /// renombra, así que con enlace no se toca nada.
    private static var raizEsEnlace: Bool {
        guard let raiz = raizInstalacion else { return false }
        return PartidasJuegoView.esEnlace(raiz)
            || PartidasJuegoView.esEnlace(
                raiz.deletingLastPathComponent())
            || PartidasJuegoView.esEnlace(
                raiz.deletingLastPathComponent()
                    .deletingLastPathComponent())
    }

    /// Carpeta del paquete, como CompanionFile.packageName:
    /// la que este juego ya tiene activa (una por juego), si
    /// no la del nombre de archivo del catálogo, si no
    /// DualScreen-<title ID>. Antes salía del nombre visible
    /// y dos companions con el mismo nombre para juegos
    /// distintos se pisaban la carpeta, y una actualización
    /// con otro nombre dejaba dos activos para un juego.
    private static func nombrePaquete(
        _ info: Info,
        instalado: InstaladoEnDisco?? = nil) -> String {
        // El ya mirado al instalar (r92): sin él se
        // repetía el escaneo entero de la raíz.
        let activo = instalado
            ?? instaladoEnDiscoInterno(
                titleID: info.titleID, reparar: true)
        if let activo {
            return activo.carpeta.lastPathComponent
        }
        if let paquete = info.paqueteArchivo, !paquete.isEmpty {
            return paquete
        }
        return "DualScreen-\(info.titleID)"
    }

    private static func versionInstalada(en carpeta: URL) -> String? {
        for nombre in ["installed.json", "package.json"] {
            if let texto = textoPrefijo(
                carpeta.appendingPathComponent(nombre)),
               let version = campo(texto, "version") {
                return textoSeguroAcotado(version, maximo: 64)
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
    // Una operación de disco a la vez (instalar/descargar/
    // quitar): salir de la pantalla no cancela la tarea y
    // reentrar permitía otra instalación concurrente sobre
    // la misma raíz, o quitar a mitad de extracción y que
    // la instalación registrara después lo contrario.
    private static let cerrojoOperacion = NSLock()
    private static var operacionEnCurso = false

    private static func adquirirOperacion() -> Bool {
        cerrojoOperacion.lock()
        defer { cerrojoOperacion.unlock() }
        guard !operacionEnCurso else { return false }
        operacionEnCurso = true
        return true
    }

    private static func liberarOperacion() {
        cerrojoOperacion.lock()
        operacionEnCurso = false
        cerrojoOperacion.unlock()
    }

    @discardableResult
    static func instalar(datos: Data, nombreArchivo: String?,
                         para titleID: String,
                         verificado: Bool = false,
                         origen: String = "archivo") throws -> Info {
        guard adquirirOperacion() else {
            throw Rechazo.danado(
                "ya hay una instalación o descarga de "
                + "companion en curso; espera a que termine")
        }
        defer { liberarOperacion() }
        return try instalarInterno(
            datos: datos, nombreArchivo: nombreArchivo,
            para: titleID, verificado: verificado,
            origen: origen)
    }

    private static func instalarInterno(
        datos: Data, nombreArchivo: String?,
        para titleID: String, verificado: Bool,
        origen: String) throws -> Info {
        let (info, entradas) = try leerConEntradas(
            datos, nombreArchivo: nombreArchivo)
        try decidir(info, para: titleID)
        // Más vieja que la instalada no entra en silencio
        // (CompanionFile.decide: OLDER se pregunta; aquí no
        // hay pregunta, así que se rechaza con el motivo y
        // queda la nueva). La misma versión sí reinstala.
        let instalada = instaladoEnDiscoInterno(
            titleID: info.titleID, reparar: true)
        if let instalada,
           let versionInstalada = instalada.version,
           ModKits.compararVersiones(info.version,
                                     versionInstalada) < 0 {
            throw Rechazo.danado(
                "es la versión \(info.version) y ya tienes la "
                + "\(versionInstalada) instalada: no se baja de "
                + "versión sin decirlo")
        }
        guard entradas.count <= 20000 else {
            throw Rechazo.danado("trae demasiados archivos")
        }
        guard let raiz = raizInstalacion, !raizEsEnlace else {
            throw Rechazo.danado(
                "la carpeta packs/peanuts es un enlace "
                + "simbólico o no hay dónde guardarlo")
        }
        let fm = FileManager.default
        let paquete = nombrePaquete(info, instalado: instalada)
        // Con sitio para «.new»/«.old» (r85): una carpeta
        // activa de 252-255 bytes pasaba componenteSeguro
        // y cada actualización moría al crear el trabajo
        // con el error genérico del sistema.
        guard PartidasJuegoView.componenteSeguro(paquete),
              paquete.utf8.count <= 251,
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
        // Un .old enlace no vuelve como activo: el runtime
        // escanearía la carpeta apuntada, fuera de la raíz.
        if !fm.fileExists(atPath: activo.path),
           !PartidasJuegoView.esEnlace(viejo),
           fm.fileExists(atPath: viejo.appendingPathComponent(
               "dualscreen/manifest.json").path) {
            try? fm.moveItem(at: viejo, to: activo)
        }
        try? fm.removeItem(at: nuevo)
        if fm.fileExists(atPath: activo.path) {
            try? fm.removeItem(at: viejo)
        }
        // Extraer sobre un .new que no se pudo borrar (con
        // subcarpetas enlace dentro) escribía el paquete
        // fuera de packs/peanuts siguiendo el enlace.
        guard !fm.fileExists(atPath: nuevo.path) else {
            throw Rechazo.danado(
                "no se pudo limpiar la extracción anterior")
        }
        // Espacio para lo extraído antes de escribir: el
        // activo anterior sigue en su sitio hasta el cambio
        // y un paquete de 512 MiB llenaba el disco a mitad
        // de extracción. Sin dato del sistema no se bloquea.
        let bytesExtraidos = entradas.reduce(0) {
            $0 + $1.datos.count
        }
        if let libre = (try? raiz.resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage,
           libre < Int64(bytesExtraidos) + (16 << 20) {
            throw Rechazo.danado(
                "no hay espacio libre para extraerlo "
                + "(necesita unos \(bytesExtraidos / (1 << 20)) "
                + "MiB además del companion actual); libera "
                + "espacio y vuelve a intentarlo")
        }
        do {
            try fm.createDirectory(at: nuevo,
                                   withIntermediateDirectories: true)
            var total = 0
            // Carpetas ya creadas (r95), como al
            // escenificar: createDirectory por
            // archivo recorría la cadena hasta
            // 20.000 veces por instalación.
            var carpetasCreadas: Set<String> = [nuevo.path]
            for entrada in entradas {
                // Sin omitir vacíos: «a//b» extraía sobre
                // «a/b» y pisaba la entrada validada de ese
                // nombre. Solo vale el vacío final de una
                // carpeta («a/»).
                // Trozos sin copiar (r95): cada
                // componente se copiaba a String
                // antes de juzgarlo.
                var partes = entrada.nombre.split(
                    separator: "/",
                    omittingEmptySubsequences: false)
                if entrada.nombre.hasSuffix("/") {
                    partes.removeLast()
                }
                guard entrada.nombre.utf8.count <= 1024,
                      partes.count <= 64,
                      partes.allSatisfy({ $0.utf8.count <= 255 }),
                      !entrada.nombre.hasPrefix("/"),
                      !entrada.nombre.contains("\\"),
                      entrada.nombre.unicodeScalars.allSatisfy({
                          !CharacterSet.controlCharacters
                              .contains($0)
                      }),
                      !partes.contains(".."), !partes.contains("."),
                      !partes.contains(""),
                      !partes.isEmpty else {
                    throw Rechazo.danado(
                        "una ruta sale del paquete: \(textoSeguroAcotado(entrada.nombre, maximo: 256))")
                }
                total += entrada.datos.count
                guard total <= 512 << 20 else {
                    throw Rechazo.danado("el paquete es enorme")
                }
                var destino = nuevo
                for parte in partes {
                    destino.appendPathComponent(
                        String(parte))
                }
                let carpetaDestino =
                    entrada.nombre.hasSuffix("/")
                    ? destino
                    : destino.deletingLastPathComponent()
                if carpetasCreadas.insert(
                    carpetaDestino.path).inserted {
                    try fm.createDirectory(
                        at: carpetaDestino,
                        withIntermediateDirectories: true)
                }
                if !entrada.nombre.hasSuffix("/") {
                    try entrada.datos.write(
                        to: destino, options: .atomic)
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
            let versionVieja =
                ModKits.esVersionCompanion(cruda)
                && !cruda.contains("..") ? cruda : "anterior"
            let archivo = raiz
                .appendingPathComponent(".peanuts-versions/\(paquete)",
                                        isDirectory: true)
                .appendingPathComponent(versionVieja, isDirectory: true)
            if PartidasJuegoView.esEnlace(
                    archivo.deletingLastPathComponent())
                || PartidasJuegoView.esEnlace(
                    raiz.appendingPathComponent(
                        ".peanuts-versions", isDirectory: true)) {
                // Archivar a través del enlace borraba y
                // escribía en la carpeta apuntada.
                try? fm.removeItem(at: viejo)
            } else {
                try? fm.createDirectory(
                    at: archivo.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try? fm.removeItem(at: archivo)
                try? fm.moveItem(at: viejo, to: archivo)
            }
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
    /// Hijos de la raíz examinados con tope, sin asignar
    /// ni ordenar todos: contentsOfDirectory(...).sorted()
    /// .prefix(4096) cargaba millones de hijos antes del
    /// corte. Se examinan 4096 y se ordenan esos; un
    /// companion entre más carpetas ajenas puede quedar
    /// fuera, como ya declaraba el tope.
    private static func hijosRaiz(_ raiz: URL) -> [URL] {
        var hijos: [URL] = []
        let enumerador = FileManager.default.enumerator(
            at: raiz, includingPropertiesForKeys: nil)
        while let hijo = enumerador?.nextObject() as? URL,
              hijos.count < 4096 {
            enumerador?.skipDescendants()
            hijos.append(hijo)
        }
        return hijos.sorted {
            antesUTF16($0.lastPathComponent,
                       $1.lastPathComponent)
        }
    }

    static func instaladoEnDisco(titleID: String)
        -> InstaladoEnDisco? {
        // La reparación mueve carpetas: solo bajo el mismo
        // cerrojo que instalar/quitar. Instalar va en una
        // tarea separada y refrescar la página a mitad del
        // intercambio veía «sin activo», devolvía el .old a
        // su sitio y el renombrado del .new fallaba contra
        // él, dejando la instalación a medias. Si hay una
        // operación en curso se lee sin reparar.
        if adquirirOperacion() {
            defer { liberarOperacion() }
            return instaladoEnDiscoInterno(
                titleID: titleID, reparar: true)
        }
        return instaladoEnDiscoInterno(
            titleID: titleID, reparar: false)
    }

    /// Con `reparar`, el llamante ya tiene el cerrojo de
    /// operación (instalar/descargar o el envoltorio de
    /// arriba): nadie más mueve carpetas a la vez.
    private static func instaladoEnDiscoInterno(
        titleID: String, reparar: Bool) -> InstaladoEnDisco? {
        guard let raiz = raizInstalacion, !raizEsEnlace
        else { return nil }
        // Intercambio interrumpido entre los dos renombrados:
        // sin activo de este juego, su .old vuelve antes de
        // decir «sin companion» (la reparación solo corría
        // al instalar otro).
        let fm = FileManager.default
        // Hijos examinados con tope y orden determinista:
        // packs/peanuts es visible y miles de carpetas
        // colgaban la página al aparecer (cada una lee su
        // manifiesto). Un companion real entre miles de
        // carpetas ajenas puede quedar fuera: se prefiere
        // eso a colgar cada visita.
        // Una enumeración y un manifiesto por carpeta
        // (r92): con reparar se enumeraba y ordenaba
        // la raíz dos veces y se releía el manifiesto
        // de cada candidata —miles de aperturas por
        // visita sin companion—. La lista es la misma
        // y esDeEste se recuerda por ruta; si la
        // reparación mueve un .old, su entrada pasa a
        // ser el activo (era el único posible: no
        // había activo) y su veredicto ya se sabe.
        var hijos = hijosRaiz(raiz)
        var esDeEsteCache: [String: Bool] = [:]
        func esDeEste(_ carpeta: URL) -> Bool {
            if let sabido = esDeEsteCache[carpeta.path] {
                return sabido
            }
            // Un activo/.old enlace no es el paquete:
            // seguirlo enseñaba (y la reparación
            // activaba) la carpeta apuntada.
            let veredicto = !PartidasJuegoView
                    .esEnlace(carpeta)
                && textoPrefijo(
                    carpeta.appendingPathComponent(
                        "dualscreen/manifest.json"),
                    maximo: 4095).map {
                        tituloManifiestoEs(
                            $0, titleID: titleID)
                    } == true
            esDeEsteCache[carpeta.path] = veredicto
            return veredicto
        }
        if reparar {
            let hayActivo = hijos.contains {
                !$0.lastPathComponent.hasPrefix(".")
                    && !$0.lastPathComponent.hasSuffix(".new")
                    && !$0.lastPathComponent.hasSuffix(".old")
                    && esDeEste($0)
            }
            if !hayActivo {
                for (i, hijo) in hijos.enumerated()
                where hijo.lastPathComponent.hasSuffix(".old")
                    && esDeEste(hijo) {
                    let activo = raiz.appendingPathComponent(
                        String(hijo.lastPathComponent.dropLast(4)),
                        isDirectory: true)
                    if !fm.fileExists(atPath: activo.path) {
                        try? fm.moveItem(at: hijo, to: activo)
                        if fm.fileExists(atPath: activo.path) {
                            hijos[i] = activo
                            esDeEsteCache[activo.path] = true
                        }
                    }
                    break
                }
            }
        }
        for hijo in hijos
        where !hijo.lastPathComponent.hasPrefix(".")
            && !hijo.lastPathComponent.hasSuffix(".new")
            && !hijo.lastPathComponent.hasSuffix(".old")
            && esDeEste(hijo) {
            var nombre = ModsYTrucosAplicados
                .nombreVisibleSeguro(textoAcotado(
                    hijo.lastPathComponent, maximo: 128))
            if let paquete = textoPrefijo(
                hijo.appendingPathComponent("package.json")),
               let delPaquete = campo(paquete, "name") {
                nombre = ModsYTrucosAplicados
                    .nombreVisibleSeguro(textoAcotado(
                        delPaquete, maximo: 128))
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
        guard adquirirOperacion() else { return -1 }
        defer { liberarOperacion() }
        guard let raiz = raizInstalacion, !raizEsEnlace
        else { return 0 }
        let hijos = hijosRaiz(raiz)
        var quitadas = 0
        var fallo = false
        // También .new/.old de este juego: un .old que queda
        // resucita en la reparación de la próxima instalación
        // (Installer.remove los borra). Las archivadas en
        // .peanuts-versions se quedan, como se declara.
        for hijo in hijos
        where !hijo.lastPathComponent.hasPrefix(".")
            || hijo.lastPathComponent.hasSuffix(".new")
            || hijo.lastPathComponent.hasSuffix(".old") {
            let manifiesto = hijo.appendingPathComponent(
                "dualscreen/manifest.json")
            guard let texto = textoPrefijo(manifiesto,
                                           maximo: 4095),
                  tituloManifiestoEs(texto, titleID: titleID)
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
        var lineas = ModKits.trozosEnv(
            ajustes.wrappedValue.entornoExtra)
        var manual: String?
        let lineasAntes = lineas.count
        lineas = lineas.filter { linea in
            // trim() de Java, como lineasManuales (r69):
            // un PN_COMPANION con NBSP delante no manda
            // al arrancar y aquí contaba como manual; con
            // U+0001 manda y aquí no se veía.
            let limpia = ModKits.recortarJavaTrozo(linea)
            // «PN_COMPANION =off» también manda al
            // arrancar (lineasManuales recorta la clave
            // y lo reescribe): con hasPrefix pegado no
            // se veía aquí, «Mostrar» encendido decía
            // «permitido» con el companion apagado por
            // el manual, y apagado nuestra línea lo
            // pisaba sin decirlo (gemelo r44 de
            // clavesManualesEnArchivos). Con NUL la
            // línea se tira al fusionar: no cuenta
            // como manual, como en la página del juego.
            // El valor va tal cual tras el «=»: «= off»
            // no es el «off» exacto de peanuts.c.
            // El mismo juicio que valorEnv (r90): a
            // mano se escaneaba la línea entera (NUL y
            // primer «=») y se copiaba la clave por
            // línea, con un entorno extra de megas en
            // una línea en cada sincronización.
            guard let valor = ModsYTrucosAplicados
                    .valorEnv(limpia, clave: "PN_COMPANION")
            else { return true }
            if valor == "off" { return false }
            manual = valor
            return true
        }
        // Manual fuera del entorno extra también manda:
        // env-<title ID>.txt va después y un PN_COMPANION
        // ahí cargaba el companion con «Mostrar» apagado
        // diciendo que no se cargaba ninguno (y al revés
        // con interruptores/env.txt, que nuestra línea
        // pisaba).
        // env-<title ID>.txt va DESPUÉS del entorno
        // extra al fusionar: su manual gana también
        // a uno del entorno extra, y el estado decía
        // el del extra como si mandara él (r44).
        // Interruptores/env.txt van antes: esos solo
        // cuentan si el extra no fija la clave. Un
        // valor con NUL se tira al fusionar y no
        // manda, venga de donde venga.
        if let fuera = ModsYTrucosAplicados
               .manualFueraDelEntornoExtra(
                   clave: "PN_COMPANION", tienda: tienda,
                   juegoID: juegoID),
           !fuera.valor.utf8.contains(0),
           manual == nil || fuera.fuente.hasPrefix("env-") {
            manual = fuera.valor
        }
        var estado: String
        var cambio = lineas.count != lineasAntes
        if let manual {
            // Acotado (r92): un valor manual de megas
            // quedaba retenido e interpolado entero
            // en el estado de la pantalla.
            estado = "Tu PN_COMPANION="
                + "\(textoAcotado(manual, maximo: 128)) manual (entorno "
                + "extra, interruptores o archivo env) manda "
                + "al arrancar y no se ha pisado."
        } else if mostrar {
            estado = "Companion permitido al arrancar: el panel lo "
                + "muestra si hay paquete instalado para este juego."
        } else {
            lineas.append("PN_COMPANION=off")
            cambio = true
            estado = "PN_COMPANION=off emitido: al arrancar no se "
                + "busca ni se carga ningún companion, aunque haya "
                + "uno instalado."
        }
        // Vacía de verdad (trim() de Java): una línea
        // de solo NBSP es texto del jugador y no se
        // borra del entorno extra al sincronizar (r69).
        if let nuevo = ModKits.reescribirEnv(
            lineas, cambio: cambio,
            original: ajustes.wrappedValue.entornoExtra) {
            ajustes.wrappedValue.entornoExtra = nuevo
        }
        return estado
    }

    /// Descarga un companion del catálogo a petición del jugador,
    /// lo valida entero (huella publicada y paquete), guarda el
    /// zip en Caches/companion/<title ID>/ (la caché del
    /// original; en Application Support cada versión dejaba
    /// hasta 256 MiB para siempre y nada lo volvía a leer) y
    /// lo instala activo donde el runtime lo busca.
    static func descargar(_ entrada: EntradaCatalogo) async throws -> Info {
        guard adquirirOperacion() else {
            throw Rechazo.danado(
                "ya hay una instalación o descarga de "
                + "companion en curso; espera a que termine")
        }
        defer { liberarOperacion() }
        // La entrada nombra carpetas y el archivo: sin
        // validar, un title/paquete/versión con «../» salía
        // de companion/<title ID>/ al guardar el zip.
        guard ModKits.esHexASCII(entrada.titleID,
                                 minimo: 16, maximo: 16),
              entrada.paquete.utf8.count >= 1,
              entrada.paquete.utf8.count <= 64,
              entrada.paquete.utf8.allSatisfy({ b in
                  (48...57).contains(b)
                      || (65...90).contains(b)
                      || (97...122).contains(b) || b == 45
              }),
              // Sin versión en el nombre del activo
              // (<title ID>.dsmod.zip) el catálogo lo lista
              // igual: la versión sale del package.json al
              // leerlo, no se rechaza aquí por vacía.
              entrada.version.isEmpty
                  || ModKits.esVersionCompanion(
                      entrada.version),
              !entrada.version.contains(".."),
              // Un tamaño publicado imposible se rechaza sin
              // bajar: con el corte a 256 MiB se descargaban
              // enteros para fallar después por no coincidir.
              entrada.tamano <= 256 << 20,
              // URL de longitud real (r87): la entrada
              // puede construirse fuera del catálogo
              // acotado y una de megas se parseaba y
              // viajaba en la petición tal cual.
              entrada.url.utf8.count <= 8192,
              let url = URL(string: entrada.url),
              url.scheme == "https",
              url.host == "github.com" else {
            throw Rechazo.danado("dirección no válida")
        }
        // Sin huella publicada no se instala, como
        // Installer.verify, y se sabe antes de bajar el
        // zip: primero el digest, si no el activo
        // hermano .sha256 (parseSha256: el primer
        // 64-hex del texto); sin ninguno, rechazo.
        var sha = entrada.sha256.flatMap {
            // Bytes primero (r87), como esHex: contar
            // grafemas recorría una huella guardada
            // de megas entera.
            $0.utf8.count == 64
                && $0.allSatisfy({ $0.isASCII && $0.isHexDigit })
                ? $0.lowercased() : nil
        }
        if sha == nil, let shaURLTexto = entrada.sha256URL,
           shaURLTexto.utf8.count <= 8192,
           let shaURL = URL(string: shaURLTexto),
           shaURL.scheme == "https",
           shaURL.host == "github.com" {
            var peticionSha = URLRequest(url: shaURL)
            peticionSha.timeoutInterval = 30
            peticionSha.setValue(
                "PeanutsNative-iOS",
                forHTTPHeaderField: "User-Agent")
            if let (datosSha, respuestaSha) = try? await ModKits
                .descargarAcotado(
                    peticionSha, maximo: 65536,
                    anfitriones: ["github.com",
                                  "objects.githubusercontent.com",
                                  "release-assets.githubusercontent.com"]),
               (respuestaSha as? HTTPURLResponse)?
                   .statusCode == 200 {
                let textoSha = ModKits.textoJavaUTF8(datosSha)
                sha = shaEnTexto(textoSha, conPrefijo: false)
            }
        }
        guard let sha else {
            throw Rechazo.danado(
                "el catálogo no publica su huella SHA-256: "
                + "no se instala sin verificar")
        }
        var peticion = URLRequest(url: url)
        peticion.timeoutInterval = 60
        // Corte a los 256 MiB durante la transferencia y
        // redirecciones solo a GitHub: antes se bajaba a
        // disco sin tope y el tamaño se miraba después.
        // El tamaño publicado manda como tope si es válido:
        // bajar 256 MiB para un paquete de KiB era red y
        // memoria regaladas a un catálogo que miente.
        let maximoDescarga = (1...(256 << 20))
            .contains(entrada.tamano)
            ? entrada.tamano : 256 << 20
        let (datos, respuesta) = try await ModKits.descargarAcotado(
            peticion, maximo: maximoDescarga,
            anfitriones: ["github.com",
                          "objects.githubusercontent.com",
                          "release-assets.githubusercontent.com"])
        guard (respuesta as? HTTPURLResponse)?.statusCode == 200,
              entrada.tamano <= 0 || datos.count == entrada.tamano
        else {
            throw Rechazo.danado("la descarga no llegó entera")
        }
        guard ModKits.sha256Hex(datos) == sha.lowercased() else {
            throw Rechazo.danado(
                "no coincide con la huella publicada; se ha descartado")
        }
        let nombre = entrada.version.isEmpty
            ? "\(entrada.titleID).dsmod.zip"
            : "\(entrada.titleID)-\(entrada.paquete)"
                + "-\(entrada.version).dsmod.zip"
        // Sin pre-leer: instalarInterno lee, decide e
        // instala con las mismas entradas infladas.
        let instalada = try instalarInterno(
            datos: datos, nombreArchivo: nombre,
            para: entrada.titleID, verificado: true,
            origen: entrada.url)
        // La caché del zip, después de instalar y sin que
        // su fallo deshaga lo instalado: escribirla antes
        // ocupaba hasta 256 MiB que la extracción también
        // necesitaba, y un fallo de caché se contaba como
        // instalación fallida sin haberla intentado.
        if let base = FileManager.default.urls(
            for: .cachesDirectory, in: .userDomainMask).first {
            let carpeta = base.appendingPathComponent(
                "companion/\(entrada.titleID)", isDirectory: true)
            try? FileManager.default.createDirectory(
                at: carpeta, withIntermediateDirectories: true)
            // Enlace: no se escribe el zip (hasta 256 MiB)
            // en la carpeta apuntada. También el ancestro
            // companion/: con él enlazado, la carpeta del
            // title ID es real pero vive fuera y la poda
            // borraba zips ajenos (r55, como carpetaPropia
            // de amiibo). Y solo se conserva la última
            // versión cacheada: cada versión nueva dejaba
            // su zip en Caches para siempre.
            if !PartidasJuegoView.esEnlace(carpeta),
               !PartidasJuegoView.esEnlace(
                   carpeta.deletingLastPathComponent()) {
                if let hijos = hijosSuperficiales(
                    carpeta, maximo: 256)?.hijos {
                    for hijo in hijos
                    where hijo.lastPathComponent != nombre
                        && hijo.pathExtension.lowercased() == "zip" {
                        // Solo archivo: una carpeta «viejo.zip»
                        // se borraba recursiva al podar (r55).
                        borrarSoloArchivo(hijo)
                    }
                }
                try? datos.write(
                    to: carpeta.appendingPathComponent(nombre),
                    options: .atomic)
            }
        }
        return instalada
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

    /// Handle del proceso, abierto una vez, como en
    /// AmiiboBase/LocalRed/PartidasMods: dlopen sin
    /// dlclose en cada símbolo sumaba una referencia
    /// por llamada, y frame() se pide cada 100 ms
    /// con el panel abierto (r96, el gemelo que
    /// quedaba de r36).
    nonisolated(unsafe) private static let procesoDlopen:
        UnsafeMutableRawPointer? = dlopen(nil, RTLD_NOW)

    private static func simbolo<T>(_ nombre: String, como tipo: T.Type) -> T? {
        guard let proceso = procesoDlopen,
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
        // Int32(ancho) con un tamaño absurdo crasheaba; el
        // panel real nunca pasa de la pantalla. Sin
        // tamaño (antes del primer layout, frame a cero)
        // no se anuncia un panel de 0 o negativo al
        // motor (r98): el siguiente toque lo anuncia ya
        // con su tamaño de verdad.
        guard ancho > 0, alto > 0 else { return }
        simbolo("nxhost_peanuts_panel", como: FnPanel.self)?(
            Int32(clamping: ancho), Int32(clamping: alto))
    }

    static func presente(_ mostrado: Bool) {
        simbolo("nxhost_peanuts_present", como: FnPresente.self)?(
            mostrado ? 1 : 0)
    }

    static func toque(x: Float, y: Float, abajo: Bool) {
        // Coordenada no finita no va al motor (r98):
        // con el dibujado a cero antes del layout, el
        // llamador divide por su ancho y sale NaN/inf,
        // y ese Float entraba tal cual en el C del
        // companion. Un toque sin sitio no es un toque.
        guard x.isFinite, y.isFinite else { return }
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
        // Tope de píxeles, no solo por lado: 4096×4096 son
        // 64 MiB por frame y se pide cada 100 ms con el
        // panel abierto (OOM en LiveContainer). El panel
        // real es una fracción de la pantalla del iPhone.
        guard ancho > 0, alto > 0, ancho <= 4096, alto <= 4096,
              Int(ancho) * Int(alto) <= 4_194_304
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

    /// Un pulso háptico pendiente del runtime, si lo
    /// hay, con todo su contrato: antes se tiraban
    /// respeto y clase y los llamadores vibraban
    /// ligero siempre, también con amplitud 0 o con
    /// la vibración de la app apagada (r65).
    static func hapticoPendiente()
        -> (amplitud: Float, ms: Int, respeto: Bool,
            clase: Int)? {
        guard let funcion = simbolo("nxhost_peanuts_haptic",
                                    como: FnHaptico.self)
        else { return nil }
        var amplitud: Float = 0
        var ms: Int32 = 0
        var respeto: Int32 = 0
        var clase: Int32 = 0
        guard funcion(&amplitud, &ms, &respeto, &clase) == 1
        else { return nil }
        return (amplitud, Int(ms), respeto != 0, Int(clase))
    }

    /// Toca el pulso pendiente si toca: amplitud 0 no
    /// vibra; si el paquete pide respetar el
    /// interruptor del dispositivo, en iOS manda el
    /// de vibración de la app (sin API del sistema
    /// equivalente); Refused suena a error y Hold o
    /// un pulso largo/fuerte, pesado.
    static func tocarHaptico(vibracionApp: Bool) {
        guard let pulso = hapticoPendiente(),
              pulso.amplitud.isFinite, pulso.amplitud > 0,
              !pulso.respeto || vibracionApp else { return }
        if pulso.clase == 6 {
            UINotificationFeedbackGenerator()
                .notificationOccurred(.error)
            return
        }
        let estilo: UIImpactFeedbackGenerator.FeedbackStyle =
            pulso.clase == 7 || pulso.ms >= 80
                || pulso.amplitud >= 0.75 ? .heavy
            : pulso.amplitud >= 0.4 ? .medium : .light
        UIImpactFeedbackGenerator(style: estilo)
            .impactOccurred(intensity: CGFloat(
                min(1, pulso.amplitud)))
    }

    /// Valores en vivo del juego (snapshot del host), clave=valor.
    static func valoresEnVivo() -> [String: String] {
        guard let funcion = simbolo("nxhost_peanuts_snapshot",
                                    como: FnTexto.self)
        else { return [:] }
        var buffer = [CChar](repeating: 0, count: 8192)
        let largo = buffer.withUnsafeMutableBufferPointer {
            funcion($0.baseAddress, $0.count)
        }
        // El largo manda, como en salaDelMotor (r98):
        // con error del motor (<= 0) no hay valores, no
        // los de un buffer a medias.
        guard largo > 0 else { return [:] }
        var salida: [String: String] = [:]
        let texto = String(decoding: buffer
            .prefix(min(largo, buffer.count))
            .prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
            as: UTF8.self)
        for lineaCruda in texto.split(separator: "\n") {
            // CRLF (r98): el \r quedaba pegado al valor.
            let linea = lineaCruda.hasSuffix("\r")
                ? lineaCruda.dropLast() : lineaCruda
            let partes = linea.split(separator: "=", maxSplits: 1)
                .map(String.init)
            if partes.count == 2 { salida[partes[0]] = partes[1] }
        }
        return salida
    }
}
