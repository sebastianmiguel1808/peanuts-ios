import CryptoKit
import Darwin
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

    /// Líneas físicas (CRLF/CR/LF), como el `split("\n")`
    /// tras normalizar del original. `components(
    /// separatedBy: .newlines)` también corta en
    /// U+0085/U+2028/U+2029 y en VT/FF: una nota de la
    /// lista firmada, un nombre de truco o un comentario
    /// de .pchtxt con uno de esos caracteres se partía
    /// en dos «líneas» y la segunda tumbaba el análisis
    /// entero o escondía la cabecera (r45). Los env no
    /// usan esto: al arrancar, `lineasManuales` parte
    /// solo por «\n» (r69) y sus detectores casan con
    /// eso vía `lineasEnv`, no con el original.
    static func lineasFisicas(_ texto: String) -> [String] {
        let normalizado = texto.contains("\r")
            ? texto.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
            : texto
        return normalizado.split(separator: "\n",
                                 omittingEmptySubsequences: false)
            .map(String.init)
    }

    /// lineasFisicas en trozos sin copiar (r92): el
    /// manifiesto de copia (32 MiB) copiaba cada
    /// línea y cada campo, y retenía una ruta de
    /// megas en el mapa antes de juzgar su largo.
    /// El trozo retiene el texto normalizado.
    static func trozosFisicos<S: StringProtocol>(
        _ texto: S) -> [Substring] {
        // Genérico (r95): analizarLista copiaba el
        // resto de la lista a String solo para
        // partirlo; un Substring comparte el texto.
        if texto.contains("\r") {
            return String(texto).replacingOccurrences(
                    of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r",
                                      with: "\n")
                .split(separator: "\n",
                       omittingEmptySubsequences: false)
        }
        return texto.split(
            separator: "\n",
            omittingEmptySubsequences: false)
    }

    /// Líneas env como el arranque tras r69: solo
    /// «\n», como el `envLines` del original.
    /// `isNewline` también cortaba en CR suelto,
    /// VT/FF, NEL y U+2028/U+2029: el detector veía
    /// una manual tras uno de esos caracteres que
    /// al arrancar es parte del valor anterior y no
    /// corre, y al re-unir el entorno extra con «\n»
    /// esa manual pasaba a mandar de verdad (r70).
    /// El «\r» de un CRLF queda al final de la línea
    /// y lo quita el recorte Java de cada detector,
    /// como en `lineasManuales`.
    static func lineasEnv(_ texto: String) -> [String] {
        texto.split(separator: "\n").map(String.init)
    }

    /// lineasEnv en trozos sin copiar (r94): la
    /// huella Local copiaba cada línea del
    /// entorno extra en cada render, antes de
    /// mirar su caché. Nombre propio (r95): se
    /// llamaba igual que el de vacías incluidas
    /// de abajo, con la misma firma, y eso no
    /// compila (redeclaración inválida).
    static func trozosEnvSinVacias(
        _ texto: String) -> [Substring] {
        texto.split(separator: "\n")
    }

    /// El entorno extra en trozos sin copiar (r92):
    /// emitir (tres claves), trucos y Companion
    /// copiaban cada línea a String, filtraban dos
    /// veces y unían el resultado entero para
    /// compararlo con el original en cada
    /// sincronización —un entorno guardado de megas
    /// en una línea se copiaba varias veces aunque
    /// nada cambiara—. Trozos con vacías incluidas:
    /// unidas tal cual devuelven el original.
    static func trozosEnv(_ texto: String) -> [Substring] {
        texto.split(separator: "\n",
                    omittingEmptySubsequences: false)
    }

    /// recortarJava sobre un trozo, sin copiarlo.
    static func recortarJavaTrozo(
        _ texto: Substring) -> Substring {
        let escalares = texto.unicodeScalars
        var inicio = escalares.startIndex
        while inicio < escalares.endIndex,
              escalares[inicio].value <= 0x20 {
            inicio = escalares.index(after: inicio)
        }
        var fin = escalares.endIndex
        while fin > inicio {
            let previo = escalares.index(before: fin)
            guard escalares[previo].value <= 0x20
            else { break }
            fin = previo
        }
        return texto[inicio..<fin]
    }

    /// Texto nuevo del entorno extra, o nil si no hay
    /// que tocarlo: sin cambio y sin líneas vacías
    /// (recorte Java) el unido es el original y no se
    /// construye. Con cambio se unen los trozos no
    /// vacíos, como el filtro de antes.
    static func reescribirEnv(_ lineas: [Substring],
                              cambio: Bool,
                              original: String) -> String? {
        guard cambio || lineas.contains(where: {
            recorteJavaVacio($0)
        }) else { return nil }
        let nuevo = lineas.filter {
            !recorteJavaVacio($0)
        }.joined(separator: "\n")
        return nuevo == original ? nil : nuevo
    }

    /// Recorte como el `trim()` de Java del original: solo
    /// escalares ≤ U+0020. `.whitespaces` recorta también
    /// los Zs (NBSP incluido) y deja controles como U+0001:
    /// una nota de solo NBSP anulaba la lista firmada aquí
    /// y valía allí, una de solo U+0001 al revés, y un
    /// campo de receta o una línea «@nsobid-» con U+0001
    /// delante no se juzgaba aquí y sí allí (r47).
    static func recortarJava(_ texto: String) -> String {
        // Sin nada que recortar, el mismo texto (r88):
        // reconstruirlo copiaba entero un title_id o una
        // versión de megas de un package.json/manifiesto
        // companion (hasta 64 MiB) antes de validarlos
        // contra 16/32 caracteres, y cada línea de env
        // en cada render de la huella Local. Devolver el
        // original comparte almacenamiento (CoW) y el
        // valor es idéntico.
        if let primero = texto.unicodeScalars.first,
           let ultimo = texto.unicodeScalars.last,
           primero.value > 0x20, ultimo.value > 0x20 {
            return texto
        }
        var escalares = texto.unicodeScalars[...]
        while let primero = escalares.first, primero.value <= 0x20 {
            escalares = escalares.dropFirst()
        }
        while let ultimo = escalares.last, ultimo.value <= 0x20 {
            escalares = escalares.dropLast()
        }
        return String(String.UnicodeScalarView(escalares))
    }

    /// Plegado de nombre como lo ve APFS: el plegado
    /// completo de caja (ſ→s, ς→σ, µ→μ, ß→ss, ﬀ→ff,
    /// K→k), el mismo que ya usan la identidad de
    /// carpetas de Modelos (r56) y la clave de
    /// duplicados del zip companion (r53). Aquí se
    /// hacía `lowercased()` más el trío ſ/ς/µ (r55) y
    /// «straße/…» y «strasse/…» (o «ﬀ…» y «ff…») eran
    /// claves distintas en duplicados de partidas,
    /// mods, staging y huella, siendo la misma ruta
    /// al extraer/escenificar: la segunda pisaba la
    /// ya validada (r88). Sin el trío, además,
    /// «romfſ/» no era romfs, «romfs/ſkyline/
    /// pluginſ/*.nro» no era código y se escenificaba
    /// en el overlay —en APFS esa ruta ES skyline/
    /// plugins y el cargador la lee—, un «.ipſ» no
    /// era parche para la puerta de build y la receta
    /// aceptaba «romfs/x.nſo» como datos (r55). Solo
    /// para nombres que nombran archivo/carpeta en
    /// este sistema de archivos o que el motor busca
    /// por ruta; la identidad de máquina (title ID,
    /// hex, host, tier) sigue con su plegado
    /// ASCII/Java de antes. Los llamadores que cortan
    /// el original por la longitud de un prefijo
    /// plegado («.parcial-», «.tmp-»…) no se
    /// desalinean: ninguna expansión (ß→ss, ﬀ→ff)
    /// puede formar esos prefijos, y si la hubiera
    /// dentro de la zona, el resto no parsea como
    /// UUID/id y no se toca nada.
    static func plegadoAPFS(_ texto: String) -> String {
        texto.folding(options: [.caseInsensitive],
                      locale: nil)
    }

    /// Sufijo/prefijo del plegado APFS sin plegar la
    /// ruta entera (r94): esParche, tocaCodigo y el
    /// parche suelto plegaban cada nombre de hasta
    /// 1 KiB —200.000 por mod— para mirar sus
    /// últimos bytes. Solo se pliega la cola (o la
    /// cabeza) que puede formar el sufijo: cada
    /// escalar plegado sale de uno de ≤4 bytes
    /// (ß→ss y ligaduras expanden, nunca borran),
    /// así que 4 bytes por carácter buscado bastan
    /// y un corte a mitad de escalar en el borde
    /// solo deja un reemplazo antes del sufijo.
    /// Mismo veredicto que
    /// plegadoAPFS(texto).hasSuffix(sufijo),
    /// «.ipſ» incluido.
    static func sufijoPlegadoAPFS(
        _ texto: some StringProtocol,
        _ sufijo: String) -> Bool {
        let cola = texto.utf8.suffix(4 * sufijo.utf8.count)
        return plegadoAPFS(String(decoding: cola,
                                  as: UTF8.self))
            .hasSuffix(sufijo)
    }

    static func prefijoPlegadoAPFS(
        _ texto: some StringProtocol,
        _ prefijo: String) -> Bool {
        let cabeza = texto.utf8.prefix(4 * prefijo.utf8.count)
        return plegadoAPFS(String(decoding: cabeza,
                                  as: UTF8.self))
            .hasPrefix(prefijo)
    }

    /// Alguno de varios sufijos con un solo
    /// plegado de la cola (r95): esParche y la
    /// disposición plegaban la cola tres o
    /// cuatro veces por nombre —200.000 por
    /// mod— para mirar .ips/.ips32/.pchtxt/
    /// .mncf, cada uno con su llamada ICU.
    /// La cola del sufijo más largo contiene
    /// la de los demás, como en
    /// sufijoPlegadoAPFS.
    static func algunSufijoPlegadoAPFS(
        _ texto: some StringProtocol,
        _ sufijos: [String]) -> Bool {
        guard let mayor = sufijos.map(\.utf8.count).max()
        else { return false }
        let cola = texto.utf8.suffix(4 * mayor)
        let plegada = plegadoAPFS(
            String(decoding: cola, as: UTF8.self))
        return sufijos.contains {
            plegada.hasSuffix($0)
        }
    }

    /// Contiene ASCII sin distinguir caja, por
    /// bytes (r94): el prefiltro de codigoEnRomfs
    /// hacía dos range(caseInsensitive) ICU por
    /// nombre —200.000 por mod— para buscar
    /// «kyline» y «.nro». La aguja es ASCII y sus
    /// variantes plegadas (ſkyline, sKyline) siguen
    /// conteniendo «yline» en crudo.
    static func contieneASCII(
        _ texto: String, _ aguja: String) -> Bool {
        // Sin copiar el nombre a [UInt8] (r95):
        // eran hasta 200.000 copias de 1 KiB por
        // mod para buscar «yline» y «.nro». Una
        // ventana de los últimos bytes en
        // minúscula dice lo mismo.
        let busca = Array(aguja.utf8).map {
            $0 >= 65 && $0 <= 90 ? $0 + 32 : $0
        }
        guard !busca.isEmpty else { return true }
        var ventana: [UInt8] = []
        ventana.reserveCapacity(busca.count)
        for byte in texto.utf8 {
            ventana.append(byte >= 65 && byte <= 90
                           ? byte + 32 : byte)
            if ventana.count > busca.count {
                ventana.removeFirst()
            }
            if ventana == busca { return true }
        }
        return false
    }

    /// Hex en minúsculas sin String(format:) por
    /// byte (r94): sha256Hex y los hex de amiibo/
    /// Mii/feed formateaban 32–64 cadenas por
    /// huella, miles de veces en la huella Local,
    /// la firma de carpeta y cada truco.
    private static let digitosHex: [UInt8] = Array(
        "0123456789abcdef".utf8)

    static func hexMinusculas<S: Collection>(
        _ bytes: S) -> String where S.Element == UInt8 {
        // Tabla una vez y salida reservada
        // (r95): la tabla se asignaba por
        // llamada y la salida crecía a dobles.
        var salida: [UInt8] = []
        salida.reserveCapacity(bytes.count * 2)
        for byte in bytes {
            salida.append(digitosHex[Int(byte >> 4)])
            salida.append(digitosHex[Int(byte & 0xF)])
        }
        return String(decoding: salida, as: UTF8.self)
    }

    /// Clave de duplicado APFS: plegado y forma
    /// canónica («caſa»/«casa», «café» compuesta/
    /// descompuesta y «Foo»/«foo» son el mismo
    /// archivo). Sustituye al `lowercased()` +
    /// precompuesto que las claves de duplicado de
    /// datos usaban sin el trío (r55).
    static func claveAPFS(_ texto: String) -> String {
        plegadoAPFS(texto)
            .precomposedStringWithCanonicalMapping
    }

    /// Clave APFS de un id/nombre guardado que puede
    /// ser de megas (r91): plegarlo entero y retenerlo
    /// en el conjunto de vivos/registrados en cada
    /// sincronización/render, aunque ningún
    /// componente de disco pasa de 255 bytes y el
    /// absurdo nunca casa con uno. Se resume por
    /// huella de sus bytes, como la clave presente
    /// de la migración (r89): dos absurdos iguales
    /// siguen contando como el mismo; dos que solo
    /// difieran en caja/forma ya no comparten
    /// carpeta posible, porque ninguno cabe en disco.
    static func claveAPFSResumida(_ texto: String) -> String {
        texto.utf8.count <= 1024 ? claveAPFS(texto)
            : "sha256:" + sha256Hex(Data(texto.utf8))
    }

    /// Forma ASCII exacta por bytes, sin regex (r92):
    /// analizarLista compilaba hasta nueve regex por
    /// fila —20.000 filas en la lista de 1 MiB— y el
    /// TXT Local, una por campo y sala en cada aviso
    /// de Bonjour. Las clases de esas regex son ASCII
    /// ([0-9A-Fa-f] y afines): por bytes es el mismo
    /// veredicto, también con ligaduras o ancho
    /// completo, que no son bytes de la clase.
    static func esHexASCII(_ texto: String,
                           minimo: Int, maximo: Int,
                           soloMayusculas: Bool = false,
                           soloMinusculas: Bool = false)
        -> Bool {
        let n = texto.utf8.count
        guard n >= minimo, n <= maximo else { return false }
        return texto.utf8.allSatisfy { b in
            (48...57).contains(b)
                || (!soloMinusculas && (65...70).contains(b))
                || (!soloMayusculas && (97...102).contains(b))
        }
    }

    static func esDigitosASCII(_ texto: some StringProtocol,
                               minimo: Int, maximo: Int)
        -> Bool {
        let n = texto.utf8.count
        guard n >= minimo, n <= maximo else { return false }
        return texto.utf8.allSatisfy { (48...57).contains($0) }
    }

    /// «[a-z]{1,16}» / «[a-z0-9-]{1,32}» de la lista.
    static func esClaveLista(_ texto: String,
                             maximo: Int,
                             conDigitosGuion: Bool) -> Bool {
        let n = texto.utf8.count
        guard n >= 1, n <= maximo else { return false }
        return texto.utf8.allSatisfy { b in
            (97...122).contains(b)
                || (conDigitosGuion
                    && ((48...57).contains(b) || b == 45))
        }
    }

    /// Versión de kit «x.y.z» exacta (0|[1-9][0-9]{0,2}
    /// por trozo) y sus números, sin regex por
    /// comparación (r92): compararVersionesKit la
    /// compilaba dos veces por pareja al buscar el
    /// kit más nuevo entre miles.
    static func numerosVersionKit(_ texto: String)
        -> [Int]? {
        guard texto.utf8.count <= 11 else { return nil }
        let trozos = texto.split(separator: ".",
                                 omittingEmptySubsequences: false)
        guard trozos.count == 3 else { return nil }
        var salida: [Int] = []
        for trozo in trozos {
            guard esDigitosASCII(trozo, minimo: 1, maximo: 3),
                  trozo.count == 1 || trozo.first != "0",
                  let n = Int(trozo) else { return nil }
            salida.append(n)
        }
        return salida
    }

    /// Fecha «yyyy-MM-dd» de la fila kit, por bytes.
    static func esFechaLista(_ texto: String) -> Bool {
        guard texto.utf8.count == 10 else { return false }
        let b = Array(texto.utf8)
        guard b[4] == 45, b[7] == 45
        else { return false }
        return b.enumerated().allSatisfy { i, byte in
            i == 4 || i == 7 || (48...57).contains(byte)
        }
    }

    /// «[1-9][0-9]{0,n-1}» de necesita/tamaño.
    static func esEnteroLista(_ texto: String,
                              maximoDigitos: Int) -> Bool {
        esDigitosASCII(texto, minimo: 1,
                       maximo: maximoDigitos)
            && texto.first != "0"
    }

    /// «[A-Za-z0-9_]{min,max}» por bytes (r93): la
    /// receta compilaba una regex por campo y fila
    /// —20.000 filas— y el catálogo/companion, otra
    /// por fila/activo. Clase ASCII exacta: mismo
    /// veredicto con ligaduras o ancho completo.
    static func esPalabraASCII(_ texto: String,
                               minimo: Int,
                               maximo: Int) -> Bool {
        let n = texto.utf8.count
        guard n >= minimo, n <= maximo else { return false }
        return texto.utf8.allSatisfy { b in
            (48...57).contains(b) || (65...90).contains(b)
                || (97...122).contains(b) || b == 95
        }
    }

    /// «[0-9A-Za-z.\\-]{1,32}» (versión companion).
    static func esVersionCompanion(_ texto: String)
        -> Bool {
        let n = texto.utf8.count
        guard n >= 1, n <= 32 else { return false }
        return texto.utf8.allSatisfy { b in
            (48...57).contains(b) || (65...90).contains(b)
                || (97...122).contains(b) || b == 46
                || b == 45
        }
    }

    /// «-?[0-9]{1,4}(\\.[0-9]+)?» de textpane, y con
    /// `conSigno` en false, «[0-9]{1,3}(\\.[0-9]+)?».
    static func esDecimalReceta(_ texto: String,
                                conSigno: Bool) -> Bool {
        var resto = texto.utf8[...]
        if conSigno, resto.first == 45 {
            resto = resto.dropFirst()
        }
        var enteros = 0
        while let b = resto.first,
              (48...57).contains(b) {
            enteros += 1
            resto = resto.dropFirst()
        }
        guard enteros >= 1,
              enteros <= (conSigno ? 4 : 3)
        else { return false }
        if resto.isEmpty { return true }
        guard resto.first == 46 else { return false }
        resto = resto.dropFirst()
        return !resto.isEmpty
            && resto.allSatisfy { (48...57).contains($0) }
    }

    /// Recorte Java vacío sin copiar (r92): emitir,
    /// sincronizarTrucos y Companion filtraban las
    /// líneas del entorno extra con
    /// recortarJava($0).isEmpty, que copia entera una
    /// línea de megas con un espacio al extremo en
    /// cada sincronización. Vacío tras el recorte es
    /// «ningún escalar > U+0020», y el contains corta
    /// en el primero útil.
    static func recorteJavaVacio(
        _ texto: some StringProtocol) -> Bool {
        !texto.unicodeScalars.contains { $0.value > 0x20 }
    }

    /// Texto como el `new String(bytes, UTF_8)` del
    /// original: lo malformado sale U+FFFD, no tumba el
    /// archivo entero. Con `String(data:encoding:)`
    /// estricto, una lista firmada o una receta con un
    /// byte Latin-1 en un nombre («Pok\xE9mon» de
    /// Windows) se rechazaba entera aquí y el original
    /// la leía con el reemplazo. Solo donde el original
    /// decodifica así: manifiesto de partida y
    /// pack.tsv van con `readAllLines` (estricto allí
    /// también) y los nombres de zip se quedan
    /// estrictos a propósito.
    static func textoJavaUTF8(_ datos: Data) -> String {
        String(decoding: datos, as: UTF8.self)
    }

    /// Entero como `Integer.parseInt`/`Long.parseLong`
    /// (base 10) del original: signo ASCII opcional y
    /// dígitos decimales Unicode del BMP (categoría Nd,
    /// el `Character.digit` de Java), no solo ASCII.
    /// Con `Int64(texto)`/regex `[0-9]`, un serial del
    /// feed o un `layout` de manifiesto firmado/guardado
    /// con dígitos arábigos valía allí y aquí el feed
    /// se rechazaba o la copia salía dañada (residual
    /// r52). Superíndices y numerales romanos no son Nd
    /// y Java tampoco los acepta; un dígito fuera del
    /// BMP tampoco, porque parseInt lee unidades char
    /// y las mitades surrogate no son dígitos. Ceros a
    /// la izquierda sin límite y desbordamiento exacto
    /// según 32 o 64 bits, incluido el mínimo.
    static func enteroJava<S: StringProtocol>(
        _ texto: S, bits: Int) -> Int64? {
        var negativo = false
        var primero = true
        var digitos = 0
        var magnitud: UInt64 = 0
        for escalar in texto.unicodeScalars {
            if primero {
                primero = false
                if escalar.value == 0x2B { continue }
                if escalar.value == 0x2D {
                    negativo = true
                    continue
                }
            }
            guard escalar.value <= 0xFFFF,
                  escalar.properties.generalCategory
                      == .decimalNumber,
                  let valor = escalar.properties.numericValue,
                  valor >= 0, valor <= 9,
                  valor == valor.rounded()
            else { return nil }
            digitos += 1
            // Desbordado, el veredicto ya es nil (r91):
            // se seguía recorriendo el campo entero
            // —un serial/tamaño de megas en el feed
            // firmado, un layout de manifiesto— con
            // properties por escalar, aunque ningún
            // dígito más puede des-desbordarlo y un
            // no-dígito después también da nil.
            let digito = UInt64(valor)
            let limite: UInt64 = bits == 32
                ? (negativo ? 2_147_483_648
                            : 2_147_483_647)
                : (negativo
                    ? 9_223_372_036_854_775_808
                    : 9_223_372_036_854_775_807)
            if magnitud > (limite - digito) / 10 {
                return nil
            }
            magnitud = magnitud * 10 + digito
        }
        guard digitos > 0 else { return nil }
        if negativo {
            if magnitud == 9_223_372_036_854_775_808 {
                return Int64.min
            }
            return -Int64(magnitud)
        }
        return Int64(magnitud)
    }

    // MARK: Permiso del jugador

    /// Descargas de mod kits: apagadas hasta el sí del jugador
    /// (Kits.allowed del original; un archivo `allowed` allí, una
    /// preferencia aquí).
    static var permitido: Bool {
        // Booleano de verdad, como en FeedKits (r83):
        // bool(forKey:) convierte «true»/1 en sí.
        get {
            guard let numero = UserDefaults.standard
                    .object(forKey: "modkits.allowed")
                    as? NSNumber,
                  ["c", "B"].contains(
                      String(cString: numero.objCType))
            else { return false }
            return numero.boolValue
        }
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
        // CRLF/CR también: split(separator: "\n") no
        // corta en CRLF (es un solo Character en Swift)
        // y una lista firmada servida con saltos de
        // Windows se rechazaba entera por su cabecera.
        // Trozo sin copiar (r95): el resto de
        // la lista (1 MiB) se copiaba a String
        // y cada línea otra vez al partirla.
        let resto: Substring
        if texto.hasPrefix(cabecera + "\r\n") {
            resto = texto.dropFirst(cabecera.count + 2)
        } else if texto.hasPrefix(cabecera + "\n")
                    || texto.hasPrefix(cabecera + "\r") {
            resto = texto.dropFirst(cabecera.count + 1)
        } else { return nil }
        var libro = Libro()
        var clavesKit: Set<String> = []
        var filas = 0
        for linea in trozosFisicos(resto) {
            if linea.isEmpty { continue }
            // Topes de filas/campos: 1 MiB de filas mínimas
            // (o una fila con cien mil campos) se guardaban
            // enteros en el libro y se recorrían en cada
            // pantalla de mods.
            filas += 1
            guard filas <= 20_000 else { return nil }
            // maxSplits como en el manifiesto (r66): con
            // más de 32 campos c.count da 33 y la lista
            // se rechaza igual, sin materializarlos.
            let c = linea.split(separator: "\t", maxSplits: 32,
                                omittingEmptySubsequences: false)
                .map(String.init)
            // Sin tope por campo: la lista entera ya viene
            // acotada a 1 MiB y el original no lo pone; una
            // nota o una URL de catálogo de más de 512
            // caracteres tumbaba la lista firmada entera y
            // los kits dejaban de actualizarse para siempre.
            // Lo que se enseña se corta al pintar el catálogo.
            // Por bytes (r92), no nueve regex por fila.
            guard c.count >= 4, c.count <= 32,
                  esClaveLista(c[0], maximo: 16,
                               conDigitosGuion: false),
                  esHexASCII(c[1], minimo: 16, maximo: 16,
                             soloMayusculas: true),
                  esClaveLista(c[2], maximo: 32,
                               conDigitosGuion: true),
                  !c[3].isEmpty
            else { return nil }
            if c[0] == "mod", c.count == 4 {
                guard libro.mods.count < 5000 else { return nil }
                // El nombre se enseña y se guarda en la fila
                // del mod: cortado como el del catálogo.
                libro.mods.append(ModConKit(
                    titleID: c[1], port: c[2],
                    nombre: textoSeguroAcotado(c[3], maximo: 128)))
                continue
            }
            if c[0] == "match", c.count == 4 {
                guard var ultimo = libro.mods.last,
                      ultimo.titleID == c[1], ultimo.port == c[2],
                      !c[3].hasPrefix("/"), !c[3].contains("..")
                else { return nil }
                guard ultimo.coincide.count < 128 else {
                    return nil
                }
                ultimo.coincide.append(c[3])
                libro.mods[libro.mods.count - 1] = ultimo
                continue
            }
            if c[0] == "entry" {
                if c.count >= 5 {
                    guard libro.entradas.count < 5000 else {
                        return nil
                    }
                    libro.entradas.append(c)
                }
                continue
            }
            guard ["kit", "note", "mod", "match"].contains(c[0])
            else { continue }
            guard numerosVersionKit(c[3]) != nil
            else { return nil }
            if c[0] == "kit", c.count == 9 {
                guard esFechaLista(c[4]),
                      // Formas del original ([1-9]\d? y
                      // [1-9]\d{0,6}): Int aceptaba «+5»,
                      // «005» y un necesita de tres
                      // cifras que su parse anula entero.
                      esEnteroLista(c[5], maximoDigitos: 2),
                      let necesita = Int(c[5]),
                      esHexASCII(c[8], minimo: 64, maximo: 64,
                                 soloMinusculas: true),
                      esEnteroLista(c[7], maximoDigitos: 7),
                      let tamano = Int(c[7]),
                      tamano <= maxKit,
                      c[6] == "modkit-\(c[1])-\(c[2])-\(c[8].prefix(12)).zip",
                      clavesKit.insert(
                          "\(c[1])/\(c[2])/\(c[3])").inserted
                else { return nil }
                guard libro.kits.count < 5000 else { return nil }
                libro.kits.append(Kit(
                    titleID: c[1], port: c[2], version: c[3],
                    fecha: c[4], necesita: necesita, archivo: c[6],
                    tamano: tamano, sha256: c[8]))
            } else if c[0] == "note", c.count >= 6,
                      // KitNotes.note: tipo [a-z]{1,16} y
                      // texto no vacío ya recortado; una
                      // nota imposible anula la lista en
                      // el original y aquí entraba tal cual.
                      esClaveLista(c[4], maximo: 16,
                                   conDigitosGuion: false),
                      // trim() de Java, como KitNotes.note:
                      // solo NBSP vale allí y anulaba la
                      // lista aquí; solo U+0001 al revés.
                      !recortarJava(c[5]).isEmpty {
                guard libro.notas.count < 5000 else { return nil }
                libro.notas.append(Nota(
                    titleID: c[1], port: c[2],
                    version: c[3], tipo: c[4],
                    texto: recortarJava(c[5])))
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
        // Como enlace, la lista firmada y los kits se
        // leían/escribían en la carpeta apuntada; y crear
        // antes de mirar hacía nacer el destino de un
        // enlace colgante fuera de su sitio.
        guard !PartidasJuegoView.esEnlace(carpeta) else { return nil }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        guard !PartidasJuegoView.esEnlace(carpeta) else { return nil }
        return carpeta
    }

    // La lista analizada, cacheada por fecha y tamaño:
    // modConKit la pide por cada mod registrado (500 en
    // una selección) y cada vez se releía y reanalizaba
    // entera (hasta 1 MiB, regex por fila): registrar
    // mods en lote era reanalizar la lista 500 veces.
    private static let cerrojoLibro = NSLock()
    private static var cacheLibro:
        (sello: String, libro: Libro?)?

    /// La lista guardada de la última descarga verificada, sin red.
    static func libroGuardado() -> Libro? {
        libroGuardadoConSello().libro
    }

    private static func libroGuardadoConSello()
        -> (libro: Libro?, sello: String) {
        // Con el mismo tope que la descarga: una lista
        // guardada enorme se cargaba entera en cada pantalla
        // de mods que la consulta.
        guard let carpeta = carpeta() else { return (nil, "") }
        let url = carpeta.appendingPathComponent("modkits.tsv")
        let urlFirma = carpeta
            .appendingPathComponent("modkits.tsv.sig")
        let urlFirmado = carpeta
            .appendingPathComponent("modkits.firmado")
        func selloDe(_ url: URL) -> String {
            // Fecha de creación también (r83): una
            // restauración/copia conserva tamaño y
            // mtime pero estrena archivo, y el sello
            // servía la lista verificada anterior.
            let valores = try? url.resourceValues(forKeys: [
                .fileSizeKey, .contentModificationDateKey,
                .creationDateKey])
            return "\(valores?.fileSize ?? -1)\u{1}"
                + "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
                + "\u{1}\((valores?.creationDate?.timeIntervalSince1970) ?? 0)"
        }
        // El sello lleva también la firma: cambiar solo el
        // .sig no dejaba la caché sirviendo la lista vieja.
        let sello = selloDe(urlFirmado) + "\u{1}" + selloDe(url)
            + "\u{1}" + selloDe(urlFirma)
        cerrojoLibro.lock()
        if let guardado = cacheLibro, guardado.sello == sello {
            cerrojoLibro.unlock()
            return (guardado.libro, sello)
        }
        cerrojoLibro.unlock()
        // La firma se reverifica al leer, no solo al bajar:
        // la lista guardada se analizaba tal cual, así que
        // un modkits.tsv sustituido (copia restaurada,
        // contenedor tocado) era «lista de confianza» sin
        // firma: su catálogo mandaba «Obtener» a otra
        // página y un kit ajeno entraba por su huella.
        // Sin .sig (lista de antes de guardarlo) tampoco
        // vale: se comprueba otra vez con permiso.
        // Lista y firma van en un solo archivo
        // (modkits.firmado: «PNK1» + largo de la firma +
        // firma + lista) escrito atómicamente: con la
        // pareja de archivos, un corte o un disco lleno
        // entre las dos escrituras dejaba la pareja sin
        // casar y se perdía también la lista anterior,
        // que el aviso decía que se quedaba; sin red no
        // había catálogo ni kits hasta volver a comprobar.
        // La pareja antigua solo se lee si no hay firmado
        // (contenedor de antes); si el firmado no vale,
        // no se resucita la pareja vieja.
        let libro: Libro?
        // Firmado como enlace (roto incluido): no es
        // «no hay firmado». fileExists sigue el enlace
        // y un enlace roto resucitaba la pareja antigua
        // —una lista firmada vieja, rollback— aunque
        // actualizar() la hubiera retirado (r61, gemelo
        // del enlace roto de revocaciones de r60).
        if PartidasJuegoView.esEnlace(urlFirmado) {
            libro = nil
        } else if FileManager.default.fileExists(atPath: urlFirmado.path) {
            libro = urlFirmado
                .datosSiNoPasaDe(maxLista + 4096 + 8)
                .flatMap { paquete -> Libro? in
                    guard paquete.count >= 8,
                          paquete.prefix(4) == Data("PNK1".utf8)
                    else { return nil }
                    let largoFirma = paquete[4...7].reduce(0) {
                        ($0 << 8) | Int($1)
                    }
                    guard largoFirma >= 1, largoFirma <= 4096,
                          paquete.count >= 8 + largoFirma
                    else { return nil }
                    let firma = paquete.subdata(
                        in: 8..<(8 + largoFirma))
                    let datos = paquete.subdata(
                        in: (8 + largoFirma)..<paquete.count)
                    guard datos.count <= maxLista,
                          firmado(datos, firma: firma)
                    else { return nil }
                    return analizarLista(textoJavaUTF8(datos))
                }
        } else if let datos = url.datosSiNoPasaDe(maxLista),
           let firma = urlFirma.datosSiNoPasaDe(4096),
           firmado(datos, firma: firma) {
            libro = analizarLista(textoJavaUTF8(datos))
        } else {
            libro = nil
        }
        cerrojoLibro.lock()
        cacheLibro = (sello, libro)
        cerrojoLibro.unlock()
        return (libro, sello)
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
    // Una actualización a la vez y un kit a la vez: salir
    // y reentrar creaba estado nuevo mientras la tarea
    // anterior seguía, y dos escribían lista/kits a la vez.
    private static let cerrojoActualizar = NSLock()
    private static var actualizando = false
    private static var kitsDescargando: Set<String> = []

    /// ¿Hay una comprobación en curso (de esta pantalla
    /// o de la de otro juego)? Al reentrar, el botón se
    /// pintaba libre con una comprobación corriendo y
    /// tocarlo solo daba el error de «ya hay una».
    static var actualizandoAhora: Bool {
        cerrojoActualizar.lock()
        defer { cerrojoActualizar.unlock() }
        return actualizando
    }

    static func actualizar() async throws -> Libro {
        cerrojoActualizar.lock()
        guard !actualizando else {
            cerrojoActualizar.unlock()
            throw ErrorKits.mensaje(
                "Ya hay una comprobación de kits de mods en curso.")
        }
        actualizando = true
        cerrojoActualizar.unlock()
        defer {
            cerrojoActualizar.lock()
            actualizando = false
            cerrojoActualizar.unlock()
        }
        guard permitido else {
            throw ErrorKits.mensaje(
                "Las descargas de mod kits están apagadas.")
        }
        let (datos, firma) = try await bajarFirmado(
            "modkits.tsv", maximo: maxLista)
        guard let nuevo = analizarLista(
                  textoJavaUTF8(datos)) else {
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
        guard permitido else {
            throw ErrorKits.mensaje(
                "Las descargas de mod kits se apagaron mientras "
                + "comprobaba: se queda la lista que había.")
        }
        guard let carpeta = carpeta() else {
            throw ErrorKits.mensaje("No hay dónde guardar la lista.")
        }
        do {
            // Lista y firma en un solo archivo atómico: un
            // corte o un disco lleno al guardar deja la
            // lista anterior entera, como dice el aviso de
            // abajo; con la pareja de archivos se perdía
            // también la anterior y sin red no había
            // catálogo hasta volver a comprobar.
            var paquete = Data("PNK1".utf8)
            paquete.append(contentsOf: [
                UInt8((firma.count >> 24) & 0xFF),
                UInt8((firma.count >> 16) & 0xFF),
                UInt8((firma.count >> 8) & 0xFF),
                UInt8(firma.count & 0xFF)])
            paquete.append(firma)
            paquete.append(datos)
            try paquete.write(
                to: carpeta.appendingPathComponent("modkits.firmado"),
                options: .atomic)
            // La pareja antigua ya no manda: fuera, para
            // que un firmado borrado no resucite una lista
            // vieja. Si no se puede borrar, al leer manda
            // el firmado igual. Solo archivos regulares o
            // enlaces: una carpeta con ese nombre se
            // borraba recursiva entera.
            for nombre in ["modkits.tsv", "modkits.tsv.sig"] {
                let viejo = carpeta.appendingPathComponent(nombre)
                let valores = try? viejo.resourceValues(
                    forKeys: [.isRegularFileKey,
                              .isSymbolicLinkKey])
                if valores?.isRegularFile == true
                    || valores?.isSymbolicLink == true {
                    try? FileManager.default.removeItem(at: viejo)
                }
            }
        } catch {
            throw ErrorKits.mensaje(
                "La lista se comprobó pero no se pudo guardar: "
                + "se queda la que había.")
        }
        // Kits guardados que la lista nueva ya no nombra:
        // cada versión baja a su <sha>.zip y la anterior
        // se quedaba en Application Support y en la copia
        // para siempre, aunque ningún camino la lee (solo
        // se lee el kit que nombra la lista). La lista
        // nueva cubre la guardada (cubre, arriba), así
        // que lo no nombrado no es un kit en uso ni el
        // traído de otro dispositivo, que también tiene
        // que estar en la lista para entrar.
        let huellasVivas = Set(nuevo.kits.map(\.sha256))
        if let hijos = hijosSuperficiales(
            carpeta, maximo: 4096)?.hijos {
            for hijo in hijos
            where hijo.pathExtension.lowercased() == "zip" {
                let huella = hijo.deletingPathExtension()
                    .lastPathComponent.lowercased()
                // Solo el archivo regular: una carpeta
                // «<huella>.zip» se borraba recursiva.
                let valoresHijo = try? hijo.resourceValues(
                    forKeys: [.isRegularFileKey,
                              .isSymbolicLinkKey])
                if huella.count == 64,
                   huella.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                   !huellasVivas.contains(huella),
                   valoresHijo?.isRegularFile == true,
                   valoresHijo?.isSymbolicLink != true {
                    try? FileManager.default.removeItem(at: hijo)
                }
            }
        }
        // El más nuevo por puerto en una pasada: preguntar
        // por cada kit contra toda la lista era cuadrático
        // con las miles de filas que caben en 1 MiB.
        var masNuevos: [String: Kit] = [:]
        var ordenPuertos: [String] = []
        for kit in nuevo.kits where kit.corre {
            let clave = kit.titleID + "\u{1}" + kit.port
            if let actual = masNuevos[clave] {
                if compararVersionesKit(kit.version,
                                        actual.version) > 0 {
                    masNuevos[clave] = kit
                }
            } else {
                masNuevos[clave] = kit
                ordenPuertos.append(clave)
            }
        }
        var descargados = 0
        for clave in ordenPuertos {
            // Apagar el permiso detiene las descargas que
            // quedan; y un tope por comprobación evita
            // bajar miles de kits de una lista enorme.
            // Cancelada la tarea tampoco sigue: el try?
            // tragaba la cancelación y se intentaban los
            // hasta 255 kits restantes, una petición
            // creada y cancelada al arrancar por kit (r72).
            guard permitido, !Task.isCancelled,
                  descargados < 256 else { break }
            guard let kit = masNuevos[clave],
                  !estaAqui(kit) else { continue }
            descargados += 1
            try? await descargar(kit)
        }
        return nuevo
    }

    private static func cubre(_ nuevo: Libro, _ guardado: Libro) -> Bool {
        // Kits con su huella y mods con kit: una lista
        // anterior que quite mods o cambie un sha con la
        // misma versión no es «la misma o más nueva».
        // Entero, no solo kits y puertos: una lista vieja
        // firmada con los mismos kits pero otra página de
        // catálogo, otras notas u otro «coincide» pasaba por
        // nueva y cambiaba a dónde manda «Obtener».
        // Como subsecuencia, no como conjunto (r97):
        // pertenencia a secas no veía la multiplicidad
        // ni el orden —una lista anterior con una sola
        // copia de una nota/entrada/mod que la guardada
        // trae dos veces pasaba por cubrirla, y reordenar
        // los mods cambiaba cuál casa primero en
        // modConKit sin quitar ninguno—. Las releases
        // solo añaden: cada fila guardada tiene que
        // seguir en la nueva, las veces que estaba y en
        // su orden relativo; lo nuevo se intercala donde
        // sea. Una pasada por clase, sin cuadrático.
        // Con longitudes, no solo separador: los campos
        // libres de entradas/coincide pueden traer el
        // propio «\u{1}» firmado, y una fila replay con
        // los campos desplazados («a\u{1}b»,«c» frente a
        // «a»,«b\u{1}c») producía la misma cadena y
        // pasaba por cubrir la guardada (r62).
        // Huella incremental, no la fila unida
        // retenida (r94): cubre construía la cadena
        // de cada kit/mod/nota/entrada de los dos
        // libros —miles de filas con textos— y las
        // guardaba todas para preguntar pertenencia.
        // Mismos campos con su longitud, hasheados
        // por partes; solo se retienen las huellas.
        func fila(_ campos: [String]) -> String {
            var hash = SHA256()
            for (i, campo) in campos.enumerated() {
                if i > 0 {
                    hash.update(data: Data([0x01]))
                }
                hash.update(data: Data(
                    "\(campo.utf8.count):".utf8))
                hash.update(data: Data(campo.utf8))
            }
            return hexMinusculas(hash.finalize())
        }
        func filasKit(_ kits: [Kit]) -> [String] {
            kits.map {
                fila([$0.titleID, $0.port, $0.version,
                      $0.fecha, String($0.necesita),
                      $0.archivo, String($0.tamano),
                      $0.sha256])
            }
        }
        func filasMod(_ mods: [ModConKit]) -> [String] {
            mods.map {
                fila([$0.titleID, $0.port, $0.nombre]
                     + $0.coincide)
            }
        }
        func filasNota(_ notas: [Nota]) -> [String] {
            notas.map {
                fila([$0.titleID, $0.port, $0.version,
                      $0.tipo, $0.texto])
            }
        }
        func cubreFilas(_ nuevas: [String],
                        _ viejas: [String]) -> Bool {
            var i = 0
            for nueva in nuevas where i < viejas.count {
                if nueva == viejas[i] { i += 1 }
            }
            return i == viejas.count
        }
        return cubreFilas(filasKit(nuevo.kits),
                          filasKit(guardado.kits))
            && cubreFilas(filasMod(nuevo.mods),
                          filasMod(guardado.mods))
            && cubreFilas(filasNota(nuevo.notas),
                          filasNota(guardado.notas))
            && cubreFilas(nuevo.entradas.map { fila($0) },
                          guardado.entradas.map { fila($0) })
    }

    /// Números de una versión Companion, para
    /// ordenar sin reparsear en cada comparación
    /// (r94): el catálogo ordenaba miles de
    /// entradas y compararVersiones partía y
    /// parseaba las dos versiones por pareja.
    static func claveVersion(_ texto: String) -> [Int] {
        // Como CompanionFile.compareVersions: trozos por
        // punto y guión, número inicial de cada trozo. Antes
        // «1.0-beta» valía 1.0 y «2a» valía 0: bajar de
        // versión podía pasar por subir.
        func trozos(_ texto: String) -> [Int] {
            // Sin omitir vacíos, como el split("[.-]")
            // de Java: «1..2» es [1,0,2] allí y con el
            // split de Swift era [1,2], empatado con
            // «1.2» en vez de más viejo. Los vacíos de
            // cola que Java tira valen 0, como el
            // trozo que falta.
            texto.split(whereSeparator: { $0 == "." || $0 == "-" },
                        omittingEmptySubsequences: false)
                .map { trozo in
                    // Un número enorme desbordaba Int y valía
                    // 0: «99999999999999999999.0» pasaba por
                    // más vieja que cualquier versión real.
                    // El tope cuenta dígitos significativos,
                    // no ceros a la izquierda: el parseInt
                    // del original lee «0000000001» como 1
                    // y aquí valía 999999999, así que una
                    // versión vieja con ceros pasaba por
                    // nueva frente a la instalada (r53).
                    let digitos = trozo.prefix(while: { $0.isASCII && $0.isNumber })
                        .drop(while: { $0 == "0" })
                    if digitos.count > 9 { return 999_999_999 }
                    return Int(digitos) ?? 0
                }
        }
        return trozos(texto)
    }

    static func compararClavesVersion(
        _ x: [Int], _ y: [Int]) -> Int {
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0
            let q = i < y.count ? y[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }

    static func compararVersiones(_ a: String, _ b: String) -> Int {
        compararClavesVersion(claveVersion(a),
                              claveVersion(b))
    }

    /// Versiones de kit/catálogo como `KitNotes.compare`
    /// del original: solo el formato exacto
    /// «(0|[1-9]\\d{0,2})\\.(0|[1-9]\\d{0,2})\\.(0|[1-9]\\d{0,2})»
    /// cuenta y lo demás es lo más viejo (-1,-1,-1). Con
    /// la de Companion, un estado «01.0.0» del catálogo
    /// (su fila admite \\d{1,3}) empataba con «1.0.0» y
    /// podía tapar el estado bueno; allí es el más viejo.
    /// `compararVersiones` se queda para Companion, que
    /// es la suya.
    static func compararVersionesKit(_ a: String, _ b: String) -> Int {
        func numeros(_ texto: String) -> [Int] {
            // Por bytes (r92), sin regex por pareja.
            numerosVersionKit(texto) ?? [-1, -1, -1]
        }
        let x = numeros(a), y = numeros(b)
        for i in 0..<3 where x[i] != y[i] {
            return x[i] < y[i] ? -1 : 1
        }
        return 0
    }

    /// El kit más nuevo que esta app puede correr, si lo hay.
    static func masNuevo(titleID: String, port: String,
                         en libro: Libro) -> Kit? {
        // Invariante fuera del filtro (r90):
        // mayusculasASCII copia la cadena escalar a
        // escalar y se recalculaba por kit/mods del
        // libro; con un titleID guardado de megas
        // eran miles de copias enteras por consulta.
        // Longitud real antes de copiar (r91): la
        // fila es hex16 y un titleID guardado de
        // megas se copiaba entero en cada consulta
        // para no casar nunca (r90 solo quitó la
        // copia por kit).
        guard titleID.utf8.count == 16 else { return nil }
        let titulo = mayusculasASCII(titleID)
        // Una pasada sin copiar el filtro ni
        // reparsear la versión del mejor en cada
        // comparación (r94). Empate: se queda el
        // primero, como el max de antes.
        var mejor: Kit?
        var mejorNumeros: [Int] = []
        for kit in libro.kits
        where kit.titleID == titulo
            && kit.port == port && kit.corre {
            // ASCII: la fila ya es hex16 en mayúsculas
            // (analizarLista) y un titleID con ligadura
            // fabricaba el de otro juego con uppercased()
            // y ofrecía su kit aquí (r54).
            let numeros = numerosVersionKit(kit.version)
                ?? [-1, -1, -1]
            if mejor == nil
                || numeros.lexicographicallyPrecedes(
                    mejorNumeros) == false
                    && numeros != mejorNumeros {
                mejor = kit
                mejorNumeros = numeros
            }
        }
        return mejor
    }

    // Verificación cacheada por sello (tamaño y fecha):
    // refrescar el catálogo y comprobar kits leían y
    // hasheaban enteros cada kit presente (hasta 1 MiB
    // por kit, miles en la lista) en cada aparición de
    // la pantalla. Guardar un kit invalida su entrada.
    private static let cerrojoKitAqui = NSLock()
    private static var cacheKitAqui:
        [String: (sello: String, aqui: Bool)] = [:]

    static func estaAqui(_ kit: Kit) -> Bool {
        guard let url = archivoCache(kit) else { return false }
        let valores = try? url.resourceValues(forKeys: [
            .fileSizeKey, .contentModificationDateKey,
            .creationDateKey])
        // Creación en el sello (r83, como el libro):
        // sustituir el kit conservando tamaño/mtime
        // decía «aquí» y se saltaba su descarga.
        let sello = "\(valores?.fileSize ?? -1)\u{1}"
            + "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            + "\u{1}\((valores?.creationDate?.timeIntervalSince1970) ?? 0)"
            + "\u{1}\(kit.tamano)"
        cerrojoKitAqui.lock()
        if let guardado = cacheKitAqui[kit.sha256],
           guardado.sello == sello {
            cerrojoKitAqui.unlock()
            return guardado.aqui
        }
        cerrojoKitAqui.unlock()
        let aqui = bytes(kit) != nil
        cerrojoKitAqui.lock()
        if cacheKitAqui.count > 4096 { cacheKitAqui.removeAll() }
        cacheKitAqui[kit.sha256] = (sello, aqui)
        cerrojoKitAqui.unlock()
        return aqui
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
        hexMinusculas(SHA256.hash(data: datos))
    }

    /// SHA-256 hex de líneas ya ordenadas unidas
    /// por «\n», sin construir el unido ni su Data
    /// (r94): la firma de carpeta de un mod
    /// ordenaba 200.000 líneas y luego las unía
    /// en una cadena de megas y la copiaba a Data
    /// en cada sincronización. Mismos bytes.
    static func sha256HexLineas(
        _ lineas: [String]) -> String {
        var hash = SHA256()
        for (i, linea) in lineas.enumerated() {
            if i > 0 { hash.update(data: Data([0x0A])) }
            if linea.utf8.withContiguousStorageIfAvailable({
                hash.update(bufferPointer:
                    UnsafeRawBufferPointer($0))
            }) == nil {
                hash.update(data: Data(linea.utf8))
            }
        }
        return hexMinusculas(hash.finalize())
    }

    /// Baja un kit y lo guarda tras comprobar tamaño, huella y que
    /// dentro solo va su receta. Solo con permiso.
    static func descargar(_ kit: Kit) async throws {
        guard permitido else {
            throw ErrorKits.mensaje(
                "Las descargas de mod kits están apagadas.")
        }
        cerrojoActualizar.lock()
        guard kitsDescargando.insert(kit.sha256).inserted else {
            cerrojoActualizar.unlock()
            throw ErrorKits.mensaje(
                "Ese kit de mods ya se está descargando.")
        }
        cerrojoActualizar.unlock()
        defer {
            cerrojoActualizar.lock()
            kitsDescargando.remove(kit.sha256)
            cerrojoActualizar.unlock()
        }
        let datos = try await bajar(kit.archivo, maximo: kit.tamano)
        try Task.checkCancellation()
        guard permitido else {
            throw ErrorKits.mensaje(
                "Las descargas de mod kits se apagaron mientras "
                + "descargaba: no se ha guardado.")
        }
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
        // El mismo SHA puede estar en varias filas de la
        // lista (otro título/versión): manda una que esta
        // app corra, no la primera que aparezca. Quedarse
        // con la primera rechazaba por «necesita una app
        // más nueva» un archivo que otra fila sí corre.
        let candidatos = libro.kits.filter { $0.sha256 == huella }
        guard let kit = candidatos.first(where: { $0.corre })
            ?? candidatos.first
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
        cerrojoKitAqui.lock()
        cacheKitAqui[kit.sha256] = nil
        cerrojoKitAqui.unlock()
    }

    // MARK: Red (solo anfitriones de GitHub, HTTPS)

    /// Descarga con tope durante la transferencia: en cuanto
    /// lo recibido pasa del máximo se cancela. Antes se
    /// bajaba a archivo con `download(for:)` y el tamaño se
    /// miraba después: una respuesta enorme llenaba el disco
    /// (o la memoria al cargarla) antes de rechazarse, en
    /// LiveContainer eso mata la app sin decir nada. Si se
    /// dan anfitriones, una redirección fuera de ellos (o
    /// fuera de HTTPS) se rechaza.
    final class DescargaAcotada: NSObject, URLSessionDataDelegate {
        private let maximo: Int
        private let anfitriones: [String]?
        // Anfitrión que el jugador escribió él mismo en
        // Ajustes (la base de su feed): si es de su red
        // local, es su servidor y vale; cualquier otro
        // anfitrión privado sigue fuera. Sin esto, un
        // feed autoalojado en la LAN que el original
        // acepta se guardaba en Ajustes y cada búsqueda
        // fallaba rechazada sin decir por qué.
        private let anfitrionDelJugador: String?
        // Puerto de esa base: la excepción del jugador
        // es su servidor, no cualquier servicio del
        // mismo aparato (ver urlValida, r87).
        private let puertoDelJugador: Int?
        private var datos = Data()
        private var respuesta: URLResponse?
        private var continuacion:
            CheckedContinuation<(Data, URLResponse), Error>?
        private var terminada = false

        init(maximo: Int, anfitriones: [String]?,
             anfitrionDelJugador: String? = nil,
             puertoDelJugador: Int? = nil) {
            self.maximo = maximo
            self.anfitriones = anfitriones
            self.anfitrionDelJugador = anfitrionDelJugador?
                .lowercased()
            self.puertoDelJugador = puertoDelJugador
        }

        private var tarea: URLSessionDataTask?
        private var sesionActual: URLSession?

        /// HTTPS a un anfitrión público, sin credenciales
        /// en la URL y, si hay lista, dentro de ella. La
        /// petición inicial no se miraba (solo las
        /// redirecciones y solo el esquema sin lista): una
        /// URL de un feed/catálogo ajeno a
        /// https://192.168.…/… hacía GET a un aparato de
        /// la red local, con reintentos, y una redirección
        /// a la LAN también entraba sin lista. Un nombre
        /// público que resuelva a la LAN (rebinding) no se
        /// puede fijar con URLSession: eso queda declarado.
        static func urlValida(_ url: URL?,
                              anfitriones: [String]?,
                              anfitrionDelJugador: String? = nil,
                              puertoDelJugador: Int? = nil)
            -> Bool {
            guard let url, url.scheme == "https",
                  url.user == nil, url.password == nil,
                  let hostCrudo = url.host, !hostCrudo.isEmpty,
                  // Host con % («%31%32%37.0.0.1»,
                  // «127%2e0%2e0%2e1»): las etiquetas no
                  // son numéricas y pasaba por nombre
                  // público, pero un resolvedor que
                  // decodifica el % en el host lo lee
                  // como el literal privado (r86). Un
                  // host real nunca lleva %.
                  !hostCrudo.contains("%")
            else { return false }
            var host = hostCrudo.lowercased()
            if host.hasSuffix(".") { host.removeLast() }
            // El puerto no se miraba (r87): la puerta
            // juzgaba el anfitrión y una URL de feed o
            // catálogo a https://público:2375/ (o a
            // github.com:8443 con lista, o al NAS del
            // jugador en otro puerto que el de su base)
            // hacía GET a otro servicio del mismo
            // aparato. HTTPS de verdad es el 443; la
            // base del jugador, su puerto y solo ese.
            let puerto = url.port ?? 443
            if let anfitriones {
                return puerto == 443
                    && anfitriones.contains(host)
            }
            if let anfitrionDelJugador,
               host == anfitrionDelJugador
                    || host + "." == anfitrionDelJugador {
                return puerto == (puertoDelJugador ?? 443)
            }
            return puerto == 443 && esAnfitrionPublico(host)
        }

        private static func esAnfitrionPublico(
            _ host: String) -> Bool {
            if host.contains(":") {
                // Literal IPv6 parseado a sus 8 grupos y
                // clasificado por rangos: juzgar el texto
                // dejaba pasar las formas expandidas
                // (0:0:0:0:0:0:0:1 es loopback y
                // 0:0:0:0:0:ffff:7f00:1 es 127.0.0.1
                // mapeada) y cualquier rango no global que
                // no empezara por los prefijos mirados.
                guard !host.contains("%") else { return false }
                func grupos(_ texto: String,
                            ipv4Final: Bool) -> [Int]? {
                    if texto.isEmpty { return [] }
                    let partes = texto.split(
                        separator: ":", omittingEmptySubsequences: false)
                        .map(String.init)
                    var salida: [Int] = []
                    for (i, parte) in partes.enumerated() {
                        if parte.contains(".") {
                            guard ipv4Final,
                                  i == partes.count - 1 else {
                                return nil
                            }
                            let octetos = parte.split(
                                separator: ".",
                                omittingEmptySubsequences: false)
                                .map(String.init)
                            guard octetos.count == 4 else {
                                return nil
                            }
                            var valores: [Int] = []
                            for octeto in octetos {
                                guard octeto.count <= 3,
                                      octeto == "0"
                                        || !octeto.hasPrefix("0"),
                                      octeto.allSatisfy({
                                          $0.isNumber && $0.isASCII
                                      }),
                                      let n = Int(octeto), n <= 255
                                else { return nil }
                                valores.append(n)
                            }
                            salida.append(valores[0] << 8 | valores[1])
                            salida.append(valores[2] << 8 | valores[3])
                        } else {
                            guard parte.count >= 1, parte.count <= 4,
                                  parte.allSatisfy({ $0.isASCII && $0.isHexDigit }),
                                  let n = Int(parte, radix: 16)
                            else { return nil }
                            salida.append(n)
                        }
                    }
                    return salida
                }
                let lados = host.components(separatedBy: "::")
                guard lados.count <= 2 else { return false }
                let g: [Int]
                if lados.count == 2 {
                    guard let izquierda = grupos(
                            lados[0], ipv4Final: false),
                          let derecha = grupos(
                            lados[1], ipv4Final: true),
                          izquierda.count + derecha.count < 8
                    else { return false }
                    g = izquierda
                        + Array(repeating: 0,
                                count: 8 - izquierda.count
                                    - derecha.count)
                        + derecha
                } else {
                    guard let todos = grupos(
                            host, ipv4Final: true),
                          todos.count == 8
                    else { return false }
                    g = todos
                }
                // Solo unicast global 2000::/3, sin los
                // rangos especiales que viven dentro:
                // Teredo y 6to4 (llevan una IPv4 dentro),
                // benchmarking, AMT, AS112, ORCHIDv2 y
                // documentación. Loopback, sin especificar,
                // mapeadas/compatibles, enlace local, único
                // local, multidifusión y descarte quedan
                // fuera por no ser 2000::/3.
                guard (0x2000...0x3FFF).contains(g[0]) else {
                    return false
                }
                if g[0] == 0x2001,
                   g[1] == 0 || g[1] == 2 || g[1] == 3
                    || g[1] == 0xDB8
                    // ORCHIDv1 2001:10::/28 (r83): el
                    // gemelo de ORCHIDv2 de abajo entraba
                    // como unicast global.
                    || (0x10...0x1F).contains(g[1])
                    || (0x20...0x2F).contains(g[1])
                    || (g[1] == 4 && g[2] == 0x112) {
                    return false
                }
                if g[0] == 0x2002 { return false }
                if g[0] == 0x3FFF, g[1] <= 0x0FFF {
                    return false
                }
                return true
            }
            let partes = host.split(separator: ".",
                                    omittingEmptySubsequences: false)
                .map(String.init)
            // Nombre público con punto y etiquetas no
            // vacías; localhost y los sufijos de red local
            // no son destino de una descarga.
            // Sufijos que no son TLD públicos (r85):
            // «router.lan»/«nas.home»/«server.corp» los
            // resuelve el DNS local a un aparato de la
            // LAN y pasaban la puerta de anfitrión
            // público que sí cerraba el literal privado.
            guard partes.count >= 2,
                  partes.allSatisfy({ !$0.isEmpty }),
                  host != "localhost",
                  ![".localhost", ".local", ".internal",
                    ".home.arpa", ".arpa", ".lan", ".home",
                    ".corp", ".intranet", ".private",
                    ".localdomain", ".alt", ".example",
                    ".invalid", ".test", ".onion"]
                    .contains(where: { host.hasSuffix($0) })
            else { return false }
            // Etiqueta hexadecimal (0x7f.0.0.1): algunos
            // resolvedores la leen como literal IP.
            if partes.contains(where: {
                $0.hasPrefix("0x")
                    && $0.dropFirst(2).allSatisfy { $0.isHexDigit }
            }) {
                return false
            }
            let numerico = partes.allSatisfy {
                $0.allSatisfy { $0.isNumber }
            }
            if numerico {
                // Literal IPv4 de verdad o nada: las formas
                // cortas/hexadecimales que algunos
                // resolvedores aceptan como 127.0.0.1 fuera.
                guard partes.count == 4 else { return false }
                var octetos: [Int] = []
                for parte in partes {
                    guard parte.count <= 3,
                          parte == "0" || !parte.hasPrefix("0"),
                          let n = Int(parte), n <= 255
                    else { return false }
                    octetos.append(n)
                }
                let a = octetos[0], b = octetos[1]
                if a == 0 || a == 10 || a == 127 || a >= 224
                    || (a == 169 && b == 254)
                    || (a == 172 && (16...31).contains(b))
                    || (a == 192 && b == 168)
                    || (a == 100 && (64...127).contains(b))
                    || (a == 198 && (b == 18 || b == 19))
                    || (a == 192 && b == 0 && octetos[2] <= 2)
                    // 192.88.99.0/24, relay 6to4 retirado
                    // (r83): llevaba otra IPv4 dentro.
                    || (a == 192 && b == 88 && octetos[2] == 99)
                    || (a == 198 && b == 51 && octetos[2] == 100)
                    || (a == 203 && b == 0 && octetos[2] == 113)
                    // Anycast especiales AS112/AMT (r85).
                    || (a == 192 && b == 31
                        && octetos[2] == 196)
                    || (a == 192 && b == 52
                        && octetos[2] == 193)
                    || (a == 192 && b == 12
                        && octetos[2] == 109)
                    || (a == 192 && b == 175
                        && octetos[2] == 48) {
                    return false
                }
            }
            return true
        }

        func bajar(_ peticion: URLRequest)
            async throws -> (Data, URLResponse) {
            guard Self.urlValida(
                    peticion.url, anfitriones: anfitriones,
                    anfitrionDelJugador: anfitrionDelJugador,
                    puertoDelJugador: puertoDelJugador)
            else {
                throw ErrorKits.mensaje(
                    "La dirección de descarga no es HTTPS "
                    + "pública: rechazada.")
            }
            let cola = OperationQueue()
            cola.maxConcurrentOperationCount = 1
            // Plazo total, no solo de inactividad: el
            // timeout de la petición se reinicia con
            // cada byte y un goteo de 1 B/29 s mantenía
            // la descarga y su bandera para siempre
            // (r71). Media mínima de 64 KiB/s, suelo 5 min.
            let configuracion = URLSessionConfiguration.ephemeral
            configuracion.timeoutIntervalForResource =
                max(300, Double(maximo) / 65536)
            let sesion = URLSession(configuration: configuracion,
                                    delegate: self, delegateQueue: cola)
            sesionActual = sesion
            // Cancelar la tarea Swift cancela la descarga:
            // sin esto, salir de la pantalla (o apagar el
            // permiso) dejaba bajando hasta el timeout y la
            // continuación sin reanudar.
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    continuacion in
                    self.continuacion = continuacion
                    let tarea = sesion.dataTask(with: peticion)
                    self.tarea = tarea
                    tarea.resume()
                    if Task.isCancelled { tarea.cancel() }
                }
            } onCancel: {
                tarea?.cancel()
            }
        }

        private func terminar(_ sesion: URLSession,
                              con resultado: Result<
                                  (Data, URLResponse), Error>) {
            guard !terminada else { return }
            terminada = true
            sesion.invalidateAndCancel()
            continuacion?.resume(with: resultado)
            continuacion = nil
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard !terminada else {
                completionHandler(nil)
                return
            }
            // Sin lista de anfitriones también HTTPS
            // pública: una redirección a http o a la red
            // local bajaba la foto/catálogo desde otro
            // sitio o tocaba un aparato de la LAN.
            guard Self.urlValida(
                    request.url, anfitriones: anfitriones,
                    anfitrionDelJugador: anfitrionDelJugador,
                    puertoDelJugador: puertoDelJugador)
            else {
                completionHandler(nil)
                return
            }
            var siguiente = request
            // Al cambiar de anfitrión no viajan las
            // cabeceras sensibles de la petición original.
            if request.url?.host?.lowercased()
                != response.url?.host?.lowercased() {
                siguiente.setValue(nil,
                                   forHTTPHeaderField: "Authorization")
                siguiente.setValue(nil,
                                   forHTTPHeaderField: "Cookie")
                siguiente.setValue(
                    nil, forHTTPHeaderField: "Proxy-Authorization")
            }
            completionHandler(siguiente)
        }

        func urlSession(_ session: URLSession,
                        dataTask: URLSessionDataTask,
                        didReceive response: URLResponse,
                        completionHandler: @escaping (
                            URLSession.ResponseDisposition) -> Void) {
            // Ya terminada (cancelación u otro fallo):
            // una respuesta encolada no reanuda la tarea
            // ni pisa la guardada (r53).
            guard !terminada else {
                completionHandler(.cancel)
                return
            }
            // La respuesta final también dentro de la
            // puerta (una redirección que el delegado no
            // vio no cuela otro anfitrión).
            guard Self.urlValida(
                    response.url, anfitriones: anfitriones,
                    anfitrionDelJugador: anfitrionDelJugador,
                    puertoDelJugador: puertoDelJugador)
            else {
                completionHandler(.cancel)
                terminar(session, con: .failure(ErrorKits.mensaje(
                    "La descarga salió a un anfitrión no "
                    + "permitido: rechazada.")))
                return
            }
            self.respuesta = response
            // Primero el rechazo, después la reserva
            // (r96): reservar antes hacía que un
            // servidor que anuncia más del tope —un
            // companion de 256 MiB, un kit de 64—
            // asignara el tope entero en memoria solo
            // para rechazar la respuesta acto
            // seguido, justo el pico que la descarga
            // acotada evita en LiveContainer.
            if response.expectedContentLength > Int64(maximo) {
                completionHandler(.cancel)
                terminar(session, con: .failure(ErrorKits.mensaje(
                    "La respuesta es demasiado grande: rechazada.")))
                return
            }
            // Reservar lo anunciado (acotado): sin esto el
            // buffer crecía duplicando y copiando, y bajar
            // un companion de 256 MiB movía el doble en
            // memoria en el pico, en LiveContainer.
            if response.expectedContentLength > 0 {
                datos.reserveCapacity(
                    min(Int(response.expectedContentLength),
                        maximo))
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession,
                        dataTask: URLSessionDataTask,
                        didReceive data: Data) {
            // Tras terminar no se añade nada: chunks ya
            // encolados seguían llenando el buffer de una
            // descarga cancelada/rechazada. Y el tope se
            // juzga antes de añadir: un chunk grande
            // pasaba el máximo entero en memoria antes
            // de cortarse, justo lo que esta clase evita
            // en LiveContainer (r53).
            guard !terminada else { return }
            if data.count > maximo - datos.count {
                terminar(session, con: .failure(ErrorKits.mensaje(
                    "La respuesta es demasiado grande: rechazada.")))
                return
            }
            datos.append(data)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            if let error {
                terminar(session, con: .failure(error))
            } else if let respuesta {
                terminar(session, con: .success((datos, respuesta)))
            } else {
                terminar(session, con: .failure(ErrorKits.mensaje(
                    "La descarga no llegó entera.")))
            }
        }
    }

    static func descargarAcotado(_ peticion: URLRequest, maximo: Int,
                                 anfitriones: [String]? = nil,
                                 anfitrionDelJugador: String? = nil,
                                 puertoDelJugador: Int? = nil)
        async throws -> (Data, URLResponse) {
        try await DescargaAcotada(
            maximo: maximo, anfitriones: anfitriones,
            anfitrionDelJugador: anfitrionDelJugador,
            puertoDelJugador: puertoDelJugador)
            .bajar(peticion)
    }

    private static func bajar(_ nombre: String, maximo: Int) async throws -> Data {
        guard let url = URL(string: base + nombre) else {
            throw ErrorKits.mensaje("Dirección de kits no válida.")
        }
        var peticion = URLRequest(url: url)
        peticion.timeoutInterval = 30
        let (datos, respuesta) = try await descargarAcotado(
            peticion, maximo: maximo, anfitriones: anfitriones)
        if let http = respuesta as? HTTPURLResponse {
            guard (200...299).contains(http.statusCode) else {
                throw ErrorKits.mensaje(
                    "El servidor respondió \(http.statusCode).")
            }
            // Mismo host normalizado que la puerta de
            // redirecciones (r59): «GITHUB.COM.» pasaba
            // allí y esta comprobación final lo rechazaba.
            let hostFinal = (http.url?.host ?? "").lowercased()
            guard http.url?.scheme == "https",
                  anfitriones.contains(
                      hostFinal.hasSuffix(".")
                          ? String(hostFinal.dropLast())
                          : hostFinal) else {
                throw ErrorKits.mensaje(
                    "La descarga salió de GitHub: rechazada.")
            }
        }
        return datos
    }

    /// Datos y su firma: la firma se guarda con la lista
    /// para reverificarla al leerla de disco.
    private static func bajarFirmado(_ nombre: String,
                                     maximo: Int) async throws
        -> (datos: Data, firma: Data) {
        let datos = try await bajar(nombre, maximo: maximo)
        let firma = try await bajar(nombre + ".sig", maximo: 4096)
        guard firmado(datos, firma: firma) else {
            throw ErrorKits.mensaje(
                "\(nombre) no está firmado con la clave de las releases.")
        }
        return (datos, firma)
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
        guard totalDescomprimidoEnZip(zip, maximo: maxKit * 2),
              let entradas = try? ZipPnc.leer(
                  zip, maximoTotal: maxKit * 2) else {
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
              let recetaDatos = archivos[esperada]
        else { throw ErrorKits.mensaje("Eso no es un mod kit.") }
        let textoKit = textoJavaUTF8(kitTsv)
        let textoReceta = textoJavaUTF8(recetaDatos)
        let quiere = "format\t1\nkind\tmod\ntitle_id\t\(kit.titleID)\n"
            + "port\t\(kit.port)\nversion\t\(kit.version)\n"
            + "needs\t\(kit.necesita)\n"
            + "file\t\(esperada)\t\(sha256Hex(recetaDatos))\n"
        guard textoKit == quiere else {
            throw ErrorKits.mensaje("El kit.tsv no es el de este kit.")
        }
        return try analizarReceta(textoReceta, port: kit.port)
    }

    /// ModPort.data del original, con el plegado
    /// APFS de r55 (ver plegadoAPFS): «romfs/x.nſo» y
    /// «romfs/ſkyline/…» son código en este sistema
    /// de archivos aunque el toLowerCase del original
    /// no los vea así en Android.
    static func esDatosPort(_ ruta: String) -> Bool {
        // ModPort.data: archivo del RomFS del juego,
        // nunca código (los plugins Skyline van en romfs/).
        guard ruta.hasPrefix("romfs/"),
              !ruta.contains("\\") else { return false }
        let sinBarra = ruta.hasSuffix("/")
            ? String(ruta.dropLast()) : ruta
        guard sinBarra.split(separator: "/",
                             omittingEmptySubsequences: false)
            .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { return false }
        // Sin barra final también al juzgar el sufijo
        // (r93): «romfs/evil.nro/» pasaba por datos
        // porque hasSuffix miraba la barra, y el plan
        // lo incluía como movimiento; al materializar
        // la ruta (URL/File normalizan la barra final)
        // el destino es el plugin .nro en romfs/.
        // Los componentes ya se juzgaban sin barra.
        let bajo = plegadoAPFS(sinBarra)
        // El «.*» de ModPort.data no cruza terminadores
        // de línea (U+0085/U+2028/U+2029 en una fila
        // de receta; \n no llega y \r se quita): un
        // destino «romfs/a\u{2028}b.nro» es datos
        // allí y aquí se rechazaba la receta entera
        // por hasSuffix (r52).
        let conTerminador = bajo.unicodeScalars.contains {
            $0.value == 0x85 || $0.value == 0x2028
                || $0.value == 0x2029
        }
        return bajo != "romfs/skyline"
            && !bajo.hasPrefix("romfs/skyline/")
            && (conTerminador
                || ![".nro", ".nso", ".npdm", ".nsp",
                     ".so", ".py", ".ips", ".elf",
                     ".dll"]
                    .contains(where: {
                        bajo.hasSuffix($0)
                    }))
    }

    /// Como `ModPort.parse` del original, entero: comentario
    /// desde el primer «#», campos recortados y sin «\r»
    /// (una receta CRLF dejaba el destino con «\r» y el
    /// plan no casaba ningún archivo), campos exactos por
    /// clase y sus formas, destino de datos de RomFS nunca
    /// código, y name/match obligatorios. Antes se aceptaba
    /// cualquier fila conocida con cualquier número de
    /// campos: un kit que el original rechaza al guardarlo
    /// aquí entraba y se anunciaba como kit en el iPhone.
    static func analizarReceta(_ texto: String, port: String) throws -> Receta {
        var receta = Receta(port: port)
        var filas = 0
        var menutext = 0
        func esDatos(_ ruta: String) -> Bool {
            esDatosPort(ruta)
        }
        // Sin regex por fila (r93): casa compilaba el
        // patrón en cada campo de cada fila (20.000)
        // y track/textpane concatenaban campos para
        // juzgarlos; clases ASCII por bytes, abajo.
        // Líneas físicas, no split(separator: "\n"):
        // no corta en CRLF (un solo Character) y una
        // receta CRLF entera era una sola «línea» con
        // saltos dentro de los campos, que se rechazaba
        // aunque el comentario de arriba dijera que el
        // \r se quitaba. Y no .newlines: un U+2028 en
        // un texto de la receta la partía (r45).
        // Trozos sin copiar (r93): lineasFisicas
        // copiaba cada línea de la receta (20.000) y
        // el replacingOccurrences de «\r» la
        // re-escaneaba ya normalizada; el recorte de
        // vacío copiaba la línea entera otra vez.
        for lineaCruda in trozosFisicos(texto) {
            var linea = lineaCruda
            if let corte = linea.firstIndex(of: "#") {
                linea = linea[..<corte]
            }
            // trim() de Java, como ModPort.parse: una
            // línea de solo NBSP no es blanco allí (es una
            // fila desconocida) y una de solo U+0001 sí.
            if recorteJavaVacio(linea) {
                continue
            }
            // Topes como en la lista firmada: 1 MiB de filas
            // mínimas se guardaban enteras en la receta, y
            // el error enseñaba la línea entera en el aviso.
            filas += 1
            guard filas <= 20_000 else {
                throw ErrorKits.mensaje("La receta trae demasiadas filas.")
            }
            // Sin tope por campo, como ModPort.parse: el kit
            // entero ya viene acotado a 1 MiB y un texto de
            // receta de más de 512 caracteres hacía que el
            // kit no se guardara nunca.
            // Campos recortados con trim() de Java: con
            // U+0001 delante de la clase el original la
            // lee y aquí era fila desconocida; con NBSP
            // delante, al revés.
            // maxSplits (r66): la fila más ancha es
            // textpane con 11; con más, c.count da 12 y
            // se rechaza igual sin materializarlos.
            let c = linea.split(separator: "\t", maxSplits: 11,
                                omittingEmptySubsequences: false)
                .map { String(recortarJavaTrozo($0)) }
            guard let clase = c.first,
                  filasNivel1.contains(clase)
                    || filasNivel2.contains(clase)
            else {
                throw ErrorKits.mensaje(
                    "Fila de receta que esta app no conoce: "
                    + textoSeguroAcotado(
                        String(recortarJavaTrozo(linea)), maximo: 128))
            }
            let quiere: Int
            switch clase {
            case "move", "gamefile", "member", "menutext":
                quiere = 3
            case "pane":
                quiere = 4
            case "text", "texture", "track":
                quiere = 5
            case "newtexture", "frame", "song":
                quiere = 6
            case "cup":
                quiere = 7
            case "textpane":
                quiere = c.count == 11 && c[10] == "left" ? 11 : 10
            default:
                quiere = 2
            }
            guard c.count == quiere, !c[1].isEmpty,
                  !c[1].contains(".."),
                  clase == "text" || !c[quiere - 1].isEmpty,
                  clase != "song"
                    || (esPalabraASCII(c[1], minimo: 1, maximo: 31)
                        && (c[2] == "A" || c[2] == "B")
                        && (c[3] == "N" || c[3] == "F")
                        && !c[4].isEmpty),
                  clase != "frame"
                    || esDigitosASCII(c[4], minimo: 1,
                                      maximo: 4),
                  clase != "track"
                    || (esPalabraASCII(c[1], minimo: 1,
                                       maximo: 31)
                        && esPalabraASCII(c[4], minimo: 1,
                                          maximo: 31)),
                  clase != "menutext"
                    || (esPalabraASCII(c[1], minimo: 1,
                                       maximo: 23)
                        && esDigitosASCII(c[2], minimo: 1,
                                          maximo: 9)),
                  clase != "textpane"
                    || (esDecimalReceta(c[6], conSigno: true)
                        && esDecimalReceta(c[7],
                                           conSigno: true)
                        && esDecimalReceta(c[8],
                                           conSigno: false))
            else {
                throw ErrorKits.mensaje(
                    "Fila de receta imposible: "
                    + textoSeguroAcotado(
                        String(recortarJavaTrozo(linea)), maximo: 128))
            }
            let destino: String? =
                clase == "move" || clase == "gamefile"
                ? c[2]
                : clase == "text" || clase == "texture"
                    ? c[1] : nil
            if let destino, !esDatos(destino) {
                throw ErrorKits.mensaje(
                    "La receta escribe fuera del RomFS del juego: "
                    + textoSeguroAcotado(destino,
                                         maximo: 128))
            }
            if filasNivel2.contains(clase) { receta.nivelNecesario = 2 }
            if clase == "name" { receta.nombre = c[1] }
            if clase == "match" { receta.coincide.append(c[1]) }
            if clase == "menutext" {
                menutext += 1
                guard menutext <= 1 else {
                    throw ErrorKits.mensaje(
                        "La receta trae dos filas menutext.")
                }
            }
            receta.filas.append(c)
        }
        guard !receta.nombre.isEmpty else {
            throw ErrorKits.mensaje("La receta no trae fila name.")
        }
        guard !receta.coincide.isEmpty else {
            throw ErrorKits.mensaje("La receta no trae fila match.")
        }
        // Cup/track se nombran entre sí, como el original:
        // una copa sin su track (o un track en ninguna
        // copa) es una receta que no se puede aplicar.
        var carpetas = Set<String>()
        let tracks = receta.filas.filter { $0.first == "track" }
        // Con conjunto: buscar cada hueco de copa en todas
        // las filas track era cuadrático en una receta de
        // miles de filas (el tope es 20.000).
        let nombresTrack = Set(tracks.map { $0[1] })
        for copa in receta.filas where copa.first == "cup" {
            for i in 3..<7 {
                guard carpetas.insert(copa[i]).inserted,
                      nombresTrack.contains(copa[i])
                else {
                    throw ErrorKits.mensaje(
                        "La copa "
                        + textoSeguroAcotado(copa[1],
                                             maximo: 64)
                        + " no tiene "
                        + "su fila track o la repite.")
                }
            }
        }
        var tracksVistos = Set<String>()
        for track in tracks {
            guard carpetas.contains(track[1]),
                  tracksVistos.insert(track[1]).inserted
            else {
                throw ErrorKits.mensaje(
                    "El track "
                    + textoSeguroAcotado(track[1],
                                         maximo: 64)
                    + " no está en "
                    + "ninguna copa o tiene dos filas.")
            }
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
        let archivosSet = Set(archivosDelMod)
        // Patrones compilados una vez (r93): cada
        // patronCoincide re-tokenizaba el patrón y
        // re-copiaba la ruta a escalares por pareja
        // patrón×archivo (20.000 filas drop ×
        // 200.000 nombres), con dos arrays DP nuevos
        // por pieza y pareja.
        var patronesFuera: [PatronGlob] = []
        var literalesFuera: Set<String> = []
        for fila in receta.filas
        where fila.first == "drop" && fila.count >= 2 {
            // Literal solo ASCII al conjunto: la
            // igualdad de String es canónica y un
            // patrón «é» casaría en el conjunto con
            // la ruta descompuesta, que el glob por
            // escalares no casa.
            if fila[1].contains("*")
                || !fila[1].utf8.allSatisfy({ $0 < 0x80 }) {
                patronesFuera.append(compilarGlob(fila[1]))
            } else {
                literalesFuera.insert(fila[1])
            }
        }
        // Índice por ancestro para move de carpeta
        // (r93): cada fila move recorría todos los
        // nombres (20.000 × 200.000 hasPrefix). Con
        // pocas filas el escaneo es más barato que
        // indexar; con muchas, candidatos por su
        // prefijo ancestro exacto, en orden original
        // y con el mismo hasPrefix de veredicto. Si
        // los ancestros explotan (rutas hondísimas)
        // se vuelve al escaneo, sin retener millones
        // de referencias.
        var movesCarpeta = 0
        for fila in receta.filas
        where fila.first == "move" && fila.count >= 3
            && fila[1].hasSuffix("/") {
            movesCarpeta += 1
        }
        var porAncestro: [Substring: [Int]]? = nil
        if movesCarpeta >= 16 {
            var indice: [Substring: [Int]] = [:]
            var entradas = 0
            var explotado = false
            for (i, archivo) in archivosDelMod.enumerated() {
                var desde = archivo.startIndex
                while let barra = archivo[desde...]
                    .firstIndex(of: "/") {
                    let ancestro = archivo[
                        ..<archivo.index(after: barra)]
                    indice[ancestro, default: []].append(i)
                    entradas += 1
                    if entradas > 2_000_000 {
                        explotado = true
                        break
                    }
                    desde = archivo.index(after: barra)
                }
                if explotado { break }
            }
            if !explotado { porAncestro = indice }
        }
        for fila in receta.filas {
            switch fila.first {
            case "move" where fila.count >= 3:
                let de = fila[1], a = fila[2]
                // El destino FINAL también es datos, como
                // el data(to) de ModPort.plan: mover una
                // carpeta a «romfs/» colocaba su
                // skyline/plugins/*.nro (o un .nſo) como
                // datos, porque al analizar solo se juzga
                // «a» a secas (r55).
                if de.hasSuffix("/") {
                    let candidatos: [Int]
                    if let porAncestro {
                        candidatos = porAncestro[
                            de[de.startIndex..<de.endIndex]]
                            ?? []
                    } else {
                        candidatos = Array(
                            archivosDelMod.indices)
                    }
                    for i in candidatos {
                        let archivo = archivosDelMod[i]
                        guard archivo.hasPrefix(de)
                        else { continue }
                        let destino = a + String(
                            archivo.dropFirst(de.count))
                        if esDatosPort(destino) {
                            plan.movimientos.append(
                                (archivo, destino))
                        }
                        movidos.insert(archivo)
                    }
                } else if archivosSet.contains(de) {
                    if esDatosPort(a) {
                        plan.movimientos.append((de, a))
                    }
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
            if literalesFuera.contains(archivo) {
                plan.quedanFuera.append(archivo)
                continue
            }
            if patronesFuera.isEmpty { continue }
            let escalares = Array(archivo.unicodeScalars)
            if patronesFuera.contains(where: {
                coincideGlob($0, con: escalares)
            }) {
                plan.quedanFuera.append(archivo)
            }
        }
        return plan
    }

    /// Glob como `ModPort.glob` del original: «**» en
    /// cualquier posición es «.*» (cruza partes, también
    /// en «**.txt» o «a**b», y «**/x» exige la barra: no
    /// casa «x» ni «a/**/b» casa «a/b») y «*» es «[^/]*».
    /// Antes «**» solo valía como parte entera y casaba
    /// cero partes: un drop «romfs/**.bin» no dejaba
    /// fuera lo que el original deja fuera. El «.» de
    /// Java no casa saltos de línea.
    struct PatronGlob {
        enum Pieza { case literal(UnicodeScalar), estrella, doble }
        var piezas: [Pieza] = []
        var literales = 0
    }

    static func compilarGlob(_ patron: String) -> PatronGlob {
        // Piezas con las rachas de estrellas colapsadas
        // como las tokeniza el original por parejas:
        // «**» es «.*» y la estrella que sobra en una
        // racha impar ≥3 es «[^/]*» detrás («***» =
        // «.*[^/]*»): ese «[^/]*» sí cruza saltos de
        // línea y el «.» de «.*» no, así que colapsar
        // «***» a solo «.*» dejaba fuera rutas con
        // salto que el original casa. «.*.*» es «.*» y
        // «[^/]*[^/]*» es «[^/]*». Sin colapsar, un
        // patrón de miles de estrellas era DP cuadrática
        // contra cada ruta del mod.
        var salida = PatronGlob()
        let escalares = Array(patron.unicodeScalars)
        var i = 0
        while i < escalares.count {
            if escalares[i] == "*" {
                var racha = 0
                while i < escalares.count, escalares[i] == "*" {
                    racha += 1
                    i += 1
                }
                if racha == 1 {
                    salida.piezas.append(.estrella)
                } else {
                    salida.piezas.append(.doble)
                    if racha % 2 == 1 {
                        salida.piezas.append(.estrella)
                    }
                }
            } else {
                salida.piezas.append(.literal(escalares[i]))
                salida.literales += 1
                i += 1
            }
        }
        return salida
    }

    static func coincideGlob(_ patron: PatronGlob,
                             con r: [UnicodeScalar]) -> Bool {
        // Cada literal casa un escalar de la ruta: más
        // literales que ruta no casa nunca, y acota la DP
        // de un patrón enorme contra rutas reales.
        guard patron.literales <= r.count else { return false }
        // DP iterativa por piezas y escalares: la
        // recursión con varios «**» era exponencial.
        // Dos filas reutilizadas (r93), no dos arrays
        // nuevos por pieza.
        var previa = [Bool](repeating: false, count: r.count + 1)
        var actual = [Bool](repeating: false, count: r.count + 1)
        previa[0] = true
        for pieza in patron.piezas {
            for j in actual.indices { actual[j] = false }
            switch pieza {
            case .literal(let escalar):
                if r.count >= 1 {
                    for j in 1...r.count {
                        actual[j] = previa[j - 1]
                            && r[j - 1] == escalar
                    }
                }
            case .estrella:
                actual[0] = previa[0]
                if r.count >= 1 {
                    for j in 1...r.count {
                        actual[j] = previa[j]
                            || (actual[j - 1] && r[j - 1] != "/")
                    }
                }
            case .doble:
                actual[0] = previa[0]
                if r.count >= 1 {
                    for j in 1...r.count {
                        let c = r[j - 1]
                        actual[j] = previa[j]
                            || (actual[j - 1]
                                && c != "\n" && c != "\r"
                                && c.value != 0x85
                                && c.value != 0x2028
                                && c.value != 0x2029)
                    }
                }
            }
            swap(&previa, &actual)
        }
        return previa[r.count]
    }

    static func patronCoincide(_ patron: String, con ruta: String) -> Bool {
        coincideGlob(compilarGlob(patron),
                     con: Array(ruta.unicodeScalars))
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
        // ModCatalog guarda name/by como String nullable
        // y exige que la fila exista, no que valga algo:
        // una fila «name» con valor vacío entra en el
        // original y aquí la guarda de no-vacío la
        // dejaba fuera entera.
        var tieneNombre = false
        var tienePor = false
        var sitio: String?
        var licencia: String?
        var kit: String?
        var paginaDescarga: String?
        var estados: [EstadoCatalogo] = []
        var clave: String { "\(titleID)/\(id)" }

        func estado(en versionJuego: String?) -> EstadoCatalogo? {
            guard let versionJuego else { return nil }
            // KitNotes.compare, como ModCatalog: un
            // «01.0.0» es lo más viejo, no un empate.
            return estados.filter { $0.juego == versionJuego }
                .max {
                    ModKits.compararVersionesKit($0.mod, $1.mod) < 0
                }
        }
    }

    static func httpsValida(_ texto: String) -> Bool {
        // Sin tope, un campo de catálogo de hasta 1 MiB
        // (la lista no capa campos) pasaba por la regex y
        // quedaba guardado como página en cada refresco
        // del catálogo; una URL de descarga real no pasa
        // de esto.
        // El \s de Java es solo [ \t\n\x0B\f\r]: el de
        // ICU también excluye NBSP y los Zs (queda, lado
        // seguro) pero además U+0085/U+2028/U+2029, que el
        // original acepta en la ruta y aquí tumbaban la
        // entrada entera del catálogo.
        // Sin regex (r93): se compilaba por fila
        // site/source del catálogo (20.000 filas) y
        // las etiquetas del host se copiaban a
        // [String] para juzgarlas. Mismo patrón:
        // https://[a-z0-9.-]+\.[a-z]{2,}(/ruta)? con
        // la ruta sin espacios/Zs/@ de arriba.
        guard texto.utf8.count <= 8192,
              texto.hasPrefix("https://") else { return false }
        let resto = texto.dropFirst(8)
        let host: Substring
        if let barra = resto.firstIndex(of: "/") {
            host = resto[..<barra]
            for escalar in resto[barra...].unicodeScalars {
                switch escalar.value {
                case 0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D,
                     0xA0, 0x1680, 0x2000...0x200A,
                     0x202F, 0x205F, 0x3000, 0x40:
                    return false
                default:
                    break
                }
            }
        } else {
            host = resto
        }
        // [a-z0-9.-]+\.[a-z]{2,}: todo el host en la
        // clase, un punto que no sea el primero y la
        // última etiqueta solo letras, de 2 en adelante.
        guard host.utf8.allSatisfy({ b in
                  (97...122).contains(b)
                      || (48...57).contains(b)
                      || b == 46 || b == 45
              }),
              let ultimoPunto = host.lastIndex(of: "."),
              ultimoPunto > host.startIndex
        else { return false }
        let tld = host[host.index(after: ultimoPunto)...]
        guard tld.utf8.count >= 2,
              tld.utf8.allSatisfy({ (97...122).contains($0) })
        else { return false }
        // La página se abre en el navegador al tocar
        // «Obtener»: «https://router.lan/» o
        // «https://nas.home/» casaban la regex y
        // mandaban al aparato de la LAN que el DNS
        // local resuelva, el gemelo en el catálogo
        // de la puerta de anfitrión público de
        // DescargaAcotada (r85/r86). Sufijos que no
        // son TLD públicos y host todo numérico o
        // hexadecimal (literal IP disfrazado), fuera.
        let etiquetas = host.split(
            separator: ".", omittingEmptySubsequences: false)
        guard etiquetas.count >= 2,
              etiquetas.allSatisfy({ !$0.isEmpty }),
              ![".localhost", ".local", ".internal",
                ".home.arpa", ".arpa", ".lan", ".home",
                ".corp", ".intranet", ".private",
                ".localdomain", ".alt", ".example",
                ".invalid", ".test", ".onion"]
                .contains(where: { host.hasSuffix($0) }),
              !etiquetas.allSatisfy({
                  $0.utf8.allSatisfy { (48...57).contains($0) }
              }),
              !etiquetas.contains(where: {
                  $0.hasPrefix("0x")
                      && $0.dropFirst(2).utf8.allSatisfy {
                          (48...57).contains($0)
                              || (97...102).contains($0)
                      }
              })
        else { return false }
        return true
    }

    /// «[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}» por bytes.
    private static func esVersionTres(_ texto: String) -> Bool {
        let trozos = texto.split(
            separator: ".", omittingEmptySubsequences: false)
        return trozos.count == 3 && trozos.allSatisfy {
            esDigitosASCII($0, minimo: 1, maximo: 3)
        }
    }

    /// Las entradas del catálogo de las filas de la lista; una mal
    /// formada deja fuera esa entrada y ninguna otra.
    /// Con `titulo`, solo se construyen las
    /// entradas de ese juego (r95): refrescar
    /// el catálogo de un juego construía las
    /// 5.000 entradas de todos —estados,
    /// textos, validación HTTPS— y filtraba
    /// después. El tope global de 5.000
    /// claves distintas se respeta igual:
    /// las claves de otros títulos se cuentan
    /// en `vistas` sin construir su entrada.
    static func catalogo(de libro: Libro,
                         titulo: String? = nil)
        -> [EntradaCatalogo] {
        var todas: [String: EntradaCatalogo] = [:]
        var orden: [String] = []
        var malas: Set<String> = []
        var vistas: Set<String> = []
        // Sin regex por fila (r93): hasta cinco se
        // compilaban por fila entry (20.000 en la
        // lista de 1 MiB) en cada refresco del
        // catálogo, y Array(c.dropFirst(4)) copiaba
        // los campos de cada fila.
        for c in libro.entradas {
            guard c.count >= 5, c[0] == "entry",
                  esHexASCII(c[1], minimo: 16, maximo: 16,
                             soloMayusculas: true),
                  esClaveLista(c[2], maximo: 32,
                               conDigitosGuion: true)
            else { continue }
            let clave = "\(c[1])/\(c[2])"
            if todas[clave] == nil {
                if let titulo, c[1] != titulo {
                    vistas.insert(clave)
                    continue
                }
                // Topes como en el feed: la lista admite
                // 1 MiB y miles de entradas (o un nombre de
                // MiB) colgaban «Obtener mods» al pintarla.
                // Con título manda el orden global de
                // claves distintas, como sin filtrar.
                let previas = titulo == nil
                    ? todas.count : vistas.count
                guard previas < 5000 else {
                    if titulo != nil { vistas.insert(clave) }
                    continue
                }
                todas[clave] = EntradaCatalogo(titleID: c[1], id: c[2])
                orden.append(clave)
                if titulo != nil { vistas.insert(clave) }
            }
            switch c[3] {
            case "name":
                todas[clave]?.nombre =
                    textoSeguroAcotado(c[4], maximo: 128)
                todas[clave]?.tieneNombre = true
            case "by":
                todas[clave]?.por =
                    textoSeguroAcotado(c[4], maximo: 128)
                todas[clave]?.tienePor = true
            case "site":
                if httpsValida(c[4]) { todas[clave]?.sitio = c[4] }
                else { malas.insert(clave) }
            case "license":
                todas[clave]?.licencia =
                    textoSeguroAcotado(c[4], maximo: 128)
            case "kit":
                if esClaveLista(c[4], maximo: 32,
                                conDigitosGuion: true) {
                    todas[clave]?.kit = c[4]
                } else { malas.insert(clave) }
            case "source":
                // Solo se conoce «page»: la página de descarga del
                // mod, que abre el navegador. Otro tipo se salta.
                if c[4] == "page" {
                    if c.count >= 6, httpsValida(c[5]) {
                        // ModCatalog.source() es la primera
                        // fuente conocida; una segunda fila
                        // page pisaba la página que el
                        // original abre.
                        if todas[clave] != nil,
                           todas[clave]?.paginaDescarga == nil {
                            todas[clave]?.paginaDescarga = c[5]
                        }
                    } else { malas.insert(clave) }
                }
            case "status":
                if c.count >= 10,
                   esVersionTres(c[4]),
                   esVersionTres(c[5]),
                   esFechaLista(c[7]) {
                    if (todas[clave]?.estados.count ?? 0) < 64 {
                        todas[clave]?.estados.append(EstadoCatalogo(
                            mod: c[4], juego: c[5],
                            estado: textoSeguroAcotado(
                                c[6], maximo: 32),
                            fecha: c[7],
                            dispositivo: textoSeguroAcotado(
                                c[8], maximo: 64),
                            dice: textoSeguroAcotado(
                                c[9], maximo: 512),
                            por: c.count > 10
                                ? textoSeguroAcotado(
                                    c[10], maximo: 128)
                                : nil))
                    }
                } else { malas.insert(clave) }
            default:
                break   // un campo de una versión posterior
            }
        }
        return orden.compactMap { clave in
            guard let e = todas[clave], !malas.contains(clave),
                  e.tieneNombre, e.tienePor,
                  e.paginaDescarga != nil, !e.estados.isEmpty
            else { return nil }
            return e
        }
    }

    static func catalogo(titleID: String) -> [EntradaCatalogo] {
        // Como masNuevo (r91): la entrada es hex16.
        guard titleID.utf8.count == 16,
              let libro = libroGuardado() else { return [] }
        let titulo = mayusculasASCII(titleID)
        return catalogo(de: libro, titulo: titulo)
    }

    // Mods con kit de un juego y componentes buscados,
    // cacheados por el sello de la lista: registrar 500
    // mods en lote los reconstruía 500 veces (miles de
    // mods de la lista × sus filas match, partiendo cada
    // una) aunque la lista no hubiera cambiado.
    private static let cerrojoModConKit = NSLock()
    private static var cacheModConKit:
        [String: (mods: [ModConKit], buscados: Set<String>)] = [:]

    /// El mod con kit que un conjunto de nombres de archivo es, si
    /// lo es (ModKits.of): cada fila match tiene que estar.
    static func modConKit(titleID: String, nombres: [String]) -> ModConKit? {
        // Como masNuevo (r91): sin hex16 no hay mod
        // con kit, y la clave de caché retenía el
        // titleID de megas entero.
        guard titleID.utf8.count == 16 else { return nil }
        let (libro, sello) = libroGuardadoConSello()
        guard let libro else { return nil }
        // Índice por componente: cada «coincide» de cada
        // mod recorría todos los nombres del mod elegido
        // (miles de mods × 200.000 nombres al registrar).
        // El último componente de lo buscado tiene que ser
        // un componente del nombre; solo esos candidatos
        // se comprueban enteros. Y solo se indexan los
        // componentes que algún mod de este juego busca:
        // indexar todos metía una copia del nombre por
        // cada componente suyo (200.000 nombres de decenas
        // de componentes eran millones de cadenas).
        // ASCII también en la clave: con uppercased() el
        // juego de la ligadura compartía caché (y mods con
        // kit) con el juego «…FF» (r54).
        let claveCache = sello + "\u{1}"
            + mayusculasASCII(titleID)
        cerrojoModConKit.lock()
        let enCache = cacheModConKit[claveCache]
        cerrojoModConKit.unlock()
        let modsDelJuego: [ModConKit]
        let buscados: Set<String>
        if let enCache {
            modsDelJuego = enCache.mods
            buscados = enCache.buscados
        } else {
            let titulo = mayusculasASCII(titleID)
            modsDelJuego = libro.mods.filter {
                $0.titleID == titulo
            }
            // Componente buscado de longitud real (r87):
            // una fila match de la lista firmada puede
            // traer un último componente de casi 1 MiB
            // y se copiaba al Set (y a la caché) aunque
            // ningún nombre candidato pasa de 1 KiB.
            buscados = Set(modsDelJuego
                .flatMap { $0.coincide }
                .compactMap { fila -> String? in
                    guard let ultimo = fila
                        .split(separator: "/").last,
                          ultimo.utf8.count <= 1024
                    else { return nil }
                    return String(ultimo)
                })
            cerrojoModConKit.lock()
            if cacheModConKit.count > 8 {
                cacheModConKit.removeAll()
            }
            cacheModConKit[claveCache] = (modsDelJuego, buscados)
            cerrojoModConKit.unlock()
        }
        guard !buscados.isEmpty else { return nil }
        var porComponente: [String: [String]] = [:]
        // Topes de candidatos (r68): vistos acota el
        // componente repetido, pero no los buscados
        // distintos de una misma ruta. Un zip artesanal
        // dentro de los topes de nombres (32 MiB en
        // total, 1 KiB por nombre) con decenas de
        // componentes buscados por ruta metía millones
        // de referencias al nombre entero en el índice
        // (y luego millones de contains al comprobar
        // cada mod) en el hilo principal al registrar.
        // Pasados los topes no se detecta kit: el mod
        // se juzga como normal, sin fingir conversión.
        var indexados = 0
        for nombre in nombres where nombre.utf8.count <= 1024 {
            let limpio = nombre.contains("\\")
                ? nombre.replacingOccurrences(of: "\\", with: "/")
                : nombre
            // Solo los componentes buscados ya vistos en
            // esta ruta, no un Set con todos sus
            // componentes: un componente buscado repetido
            // («a/a/a/…» de 1 KiB × 200.000 nombres)
            // metía el nombre entero una vez por
            // repetición y la lista de candidatos
            // explotaba en memoria al registrar.
            var vistos: Set<String> = []
            for componente in limpio.split(separator: "/") {
                let clave = String(componente)
                guard buscados.contains(clave),
                      vistos.insert(clave).inserted
                else { continue }
                indexados += 1
                guard indexados <= 2_000_000 else { return nil }
                porComponente[clave, default: []].append(limpio)
            }
        }
        var examinados = 0
        for mod in modsDelJuego where !mod.coincide.isEmpty {
            var casa = true
            for buscadoCrudo in mod.coincide {
                // Una fila match de carpeta
                // («romfs/skyline/») nunca casaba: los
                // nombres son de archivo, sin barra
                // final, y el kit no se detectaba (la
                // puerta juzgaba build/32 bits y el
                // mod se rechazaba sin su receta).
                var buscado = buscadoCrudo
                while buscado.hasSuffix("/") {
                    buscado.removeLast()
                }
                // Patrón de longitud real y patrones
                // hechos una vez (r87): una fila match
                // de casi 1 MiB con último componente
                // corto casaba con miles de candidatos
                // y «/»+buscado se copiaba entero por
                // candidato —el tope de examinados
                // cuenta candidatos, no bytes— aunque
                // ningún nombre pasa de 1 KiB y ese
                // patrón no puede casar nunca.
                guard !buscado.isEmpty,
                      buscado.utf8.count <= 1024,
                      let ultimo = buscado.split(separator: "/")
                        .last.map(String.init),
                      let candidatos = porComponente[ultimo]
                else { casa = false; break }
                let sufijo = "/" + buscado
                let prefijo = buscado + "/"
                let infijo = sufijo + "/"
                var hallado = false
                for nombre in candidatos {
                    examinados += 1
                    guard examinados <= 4_000_000
                    else { return nil }
                    if nombre == buscado
                        || nombre.hasSuffix(sufijo)
                        || nombre.hasPrefix(prefijo)
                        || nombre.contains(infijo) {
                        hallado = true
                        break
                    }
                }
                if !hallado { casa = false; break }
            }
            if casa { return mod }
        }
        return nil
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
        // Prefijo a quitar al escenificar la SD (la carpeta
        // envoltorio de una descarga desempaquetada dos
        // veces: dentro va atmosphere/ y engage/, y la SD
        // es engage/, no <envoltorio>/engage/).
        var prefijoSD = ""
        // Dónde van los parches exefs de esta disposición
        // (atmosphere/exefs_patches/, o bajo el envoltorio).
        var prefijoParches: String?
        var dlc: [String] = []        // title IDs de DLC con archivos
        var soloDLC = false           // sin carpeta del juego base
        var otroJuego: String?        // title ID que no es este juego
        // La carpeta que nombra el juego (contents/<title
        // ID>/, mods/contents/<title ID>/<mod>/ o el
        // envoltorio Yuzu con el title ID): su main.npdm
        // no nombra otro juego aunque diga otra cosa,
        // como byTitleId de ModImporter (Atmosphère
        // escribe el del programa encima y los mods
        // traen el de la herramienta). Sin ella, el npdm
        // sí se juzga al registrar.
        var porTitleID = false
        // Solo romfs de DLC (contents/<DLC>/, Ryujinx o
        // envoltorio DLC): el exefs y los parches de esa
        // carpeta no son del mod en el original
        // (layout.exefs es null; solo atmosphere/
        // exefs_patches/ junto a contents/ cuenta). La
        // carpeta elegida con nombre de DLC a secas no
        // es esto: su exefs/parches sí son del mod.
        var dlcSinExefs = false
        // Rechazo con motivo propio (varios mods Ryujinx
        // de este juego: el original deja elegir uno y
        // no aplica ninguno en silencio). Sin esto la
        // disposición salía nil, el envoltorio único
        // «mods/» se desenvolvía y contents/<title ID>/
        // se releía como Atmosphère: todos los mods
        // entraban como archivos de tarjeta SD.
        var rechazo: String?
        // Plugin de Skyline en el romfs
        // (romfs/skyline/plugins/*.nro, los que nombra
        // ModStore.Mod.nros del original): es código, no
        // datos. Sin esto se anunciaba «archivos» y se
        // escenificaba en el overlay como un archivo más,
        // sin el aviso de código que sí llevan exefs y la
        // SD (y en la SD un «.NRO» en mayúsculas tampoco
        // contaba). Un .nro fuera de skyline/plugins es
        // un archivo del juego que el original sirve por
        // el overlay tal cual, y el resto de
        // romfs/skyline/ son datos del cargador: tratarlos
        // como código los quitaba del overlay de un mod
        // de datos que en el original funciona.
        var codigoEnRomfs = false
        var tocaCodigo: Bool {
            tieneExefs || parchesExefs || codigoEnRomfs
                || archivosSD.contains { nombre in
                    // En la SD, switch/ en la raíz son
                    // aplicaciones homebrew que el mod trae
                    // de paso, no plugins del juego:
                    // Mod.nros las salta y van como datos.
                    // Sin plegar la ruta entera ni
                    // copiar el relativo (r94): solo
                    // el sufijo .nro y el prefijo
                    // switch/ deciden, por cada
                    // archivo SD del mod.
                    let relativo = !prefijoSD.isEmpty
                            && nombre.hasPrefix(prefijoSD)
                        ? nombre.dropFirst(prefijoSD.count)
                        : nombre[...]
                    return sufijoPlegadoAPFS(relativo, ".nro")
                        && !prefijoPlegadoAPFS(
                            relativo, "switch/")
                }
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

    /// Carpetas estructurales de una disposición en
    /// minúsculas: un mod desempaquetado en Windows o
    /// renombrado en Archivos trae «RomFS/», «Atmosphere/
    /// Contents/…» o «EXefs_Patches/» y en APFS es la misma
    /// carpeta, pero la detección por prefijo exacto lo
    /// tomaba por archivos de tarjeta SD y el romfs nunca
    /// llegaba al overlay.
    /// También se canonicaliza la caja de lo que nombra la
    /// disposición antes del contenido: el title ID tras
    /// contents/ (o suelto ante romfs/exefs/…) a
    /// mayúsculas y todo envoltorio previo al contenido
    /// (Yuzu/Eden, el nombre del mod Ryujinx y la carpeta
    /// de una descarga desempaquetada, a la profundidad
    /// que sea) a minúsculas.
    /// Sin eso, un zip con «contents/<title en
    /// mayúsculas>/romfs/…» y «contents/<title en
    /// minúsculas>/exefs/…» elegía una caja como raíz y
    /// lo de la otra se perdía en silencio al
    /// escenificar, y «Mod/romfs/…» + «mod/exefs/…»
    /// contaban como dos envoltorios (o dos mods
    /// Ryujinx) y el mod se rechazaba, aunque en APFS y
    /// en Windows es la misma carpeta.
    /// Solo en la superficie no bastaba: la disposición
    /// desenvuelve «Descarga/» y vuelve a canonicalizar
    /// lo de dentro como si estuviera en la raíz, así
    /// que «Descarga/Mod/romfs/…» devolvía raíz
    /// «Descarga/mod/» que el nombre completo
    /// canonicalizado («Descarga/Mod/romfs/…») no lleva
    /// como prefijo, y el romfs se saltaba en silencio
    /// al escenificar; igual con
    /// «Descarga/contents/<title en minúsculas>/…» y
    /// «Descarga/<title o DLC en minúsculas>/romfs/…».
    /// La regla tiene que ser la misma a cualquier
    /// profundidad previa al contenido para que quitar
    /// un envoltorio y recanonicalizar dé lo mismo.
    /// El resto (archivos y datos) se conserva tal cual.
    static func nombreCanonicoMod(_ nombre: String) -> String {
        // Sin conjuntos por llamada ni copias por
        // componente (r94): los dos Set se construían
        // por nombre —200.000 por mod, y el nombre se
        // canonicaliza varias veces al registrar y
        // escenificar—, bajoDe se recalculaba unas
        // cuatro veces por componente (inicio de
        // contenido, propio, siguiente y anterior,
        // cada una con su plegado ICU) y partes
        // copiaba cada componente a String aunque
        // nada cambiara y se devolviera el original.
        // Ahora: bajos una vez, canónico solo donde
        // cambia y salida solo si hay cambio.
        func esEstructural(_ bajo: String) -> Bool {
            switch bajo {
            case "atmosphere", "contents", "mods",
                 "romfs", "exefs", "cheats",
                 "exefs_patches":
                return true
            default:
                return false
            }
        }
        func esContenido(_ bajo: String) -> Bool {
            switch bajo {
            case "romfs", "exefs", "cheats",
                 "exefs_patches":
                return true
            default:
                return false
            }
        }
        // Solo en posición estructural, hasta que empieza
        // el contenido (romfs/exefs/cheats/exefs_patches):
        // bajar también los datos (romfs/Data/Mods/…,
        // romfs/Contents/…) escenificaba el archivo con
        // otra caja que la del mod y la huella Local ya
        // no casaba con la del mismo mod en el original.
        // Componentes «.» y vacíos fuera, como al extraer
        // el zip a una carpeta en el original: «romfs/./a»
        // y «exefs//main.npdm» son romfs/a y el npdm del
        // exefs. Sin esto el primero tumbaba el
        // escenificado entero («una ruta sale del mod») y
        // el segundo no casaba con la puerta de contenido
        // —un mod de otro juego con «exefs/./main.npdm»
        // aplicaba su romfs sin juzgar— ni con la
        // disposición («MiMod//romfs/…» no era envoltorio).
        // La barra inicial/final se conserva: «/romfs/…»
        // no se vuelve relativo ni «romfs/» un archivo.
        // Una pasada por bytes, no dos contains.
        var hayPuntoOVacio = nombre == "."
        var anterior: UInt8 = 0
        var anteanterior: UInt8 = 0
        for byte in nombre.utf8 {
            if byte == 47, anterior == 47
                || (anterior == 46
                    && anteanterior == 47) {
                hayPuntoOVacio = true
                break
            }
            anteanterior = anterior
            anterior = byte
        }
        if !hayPuntoOVacio {
            hayPuntoOVacio = nombre.hasPrefix("./")
                || nombre.hasSuffix("/.")
        }
        let partidas = nombre.split(
            separator: "/", omittingEmptySubsequences: false)
        let crudas = hayPuntoOVacio
            ? partidas.filter { !$0.isEmpty && $0 != "." }
            : partidas
        func bajoDe(_ parte: Substring) -> String {
            // Solo un componente corto puede ser estructural
            // («exefs_patches» es el más largo): el resto ni
            // se pasa a minúsculas.
            // Plegado APFS: «romfſ»/«exefſ_patcheſ»/
            // «contentſ» son la carpeta estructural en
            // este sistema de archivos (r55). El tope
            // de bytes sigue valiendo: ſ son 2 bytes y
            // «exefſ_patcheſ» 15, así que el tope sube
            // a 15 o la más larga con ſ no cabía.
            guard parte.utf8.count <= 15 else { return "" }
            // ASCII sin mayúsculas ya es su plegado:
            // sin pasar por ICU por componente.
            if parte.utf8.allSatisfy({
                $0 < 128 && !($0 >= 65 && $0 <= 90)
            }) {
                return String(parte)
            }
            return plegadoAPFS(String(parte))
        }
        func esHex16(_ parte: Substring) -> Bool {
            parte.utf8.count == 16 && parte.utf8.allSatisfy {
                ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70)
                    || ($0 >= 97 && $0 <= 102)
            }
        }
        let bajos = crudas.map(bajoDe)
        // Dónde empieza el contenido: todo lo anterior
        // nombra la disposición (envoltorios, title ID,
        // carpetas estructurales) y se canonicaliza; lo
        // de dentro son datos y se conserva.
        let inicioContenido = bajos.firstIndex(
            where: esContenido)
        var canonicos: [Int: String] = [:]
        var cambio = hayPuntoOVacio
        for (i, parte) in crudas.enumerated() {
            if let inicioContenido, i > inicioContenido {
                break
            }
            let bajo = bajos[i]
            if esEstructural(bajo) {
                if bajo[...] != parte {
                    canonicos[i] = bajo
                    cambio = true
                }
                continue
            }
            let siguienteBajo = i + 1 < bajos.count
                ? bajos[i + 1] : ""
            let anteriorBajo = i > 0 ? bajos[i - 1] : ""
            // Title ID tras contents/ o suelto ante el
            // contenido, a la profundidad que sea: bajo
            // un envoltorio de descarga la recursión de
            // la disposición lo ve en la superficie y lo
            // subía a mayúsculas solo en la raíz
            // devuelta, que ya no casaba con el nombre
            // completo.
            let esTitleID = esHex16(parte)
                && (anteriorBajo == "contents"
                    || esContenido(siguienteBajo))
            // Envoltorio previo al contenido, a la
            // profundidad que sea (Descarga/Mod/romfs,
            // Descarga/Otra/Mod/romfs, el mod Ryujinx tras
            // contents/<title ID>/): por la misma razón.
            // Sin contenido detrás, solo se baja el que
            // precede a una carpeta estructural o a una
            // raíz SD conocida (engage/switch): es lo que
            // une «Descarga/atmosphere/…» con
            // «descarga/engage/…» en un solo envoltorio
            // de descarga, que con dos cajas no se
            // desenvolvía y entraba como tarjeta SD. Una
            // carpeta de datos sin contenido detrás
            // (engage/mods/<nombre>/…, notas/…) se
            // conserva tal cual.
            let esEnvoltorio = inicioContenido != nil
                || esEstructural(siguienteBajo)
                || siguienteBajo == "engage"
                || siguienteBajo == "switch"
            if esTitleID {
                // Hex16 ASCII: mayúsculas por bytes,
                // no el uppercased Unicode.
                let canonico = mayusculasASCII(String(parte))
                if canonico[...] != parte {
                    canonicos[i] = canonico
                    cambio = true
                }
            } else if esEnvoltorio {
                // Precompuesto también: «Café» compuesto
                // y descompuesto son la misma carpeta en
                // APFS, pero solo bajando la caja contaban
                // como dos envoltorios y el mod se
                // rechazaba (o su SD entraba dos veces).
                let canonico = claveAPFS(String(parte))
                if canonico[...] != parte {
                    canonicos[i] = canonico
                    cambio = true
                }
            }
        }
        guard cambio else { return nombre }
        var salida = ""
        salida.reserveCapacity(nombre.utf8.count)
        for (i, parte) in crudas.enumerated() {
            if i > 0 { salida += "/" }
            salida += canonicos[i] ?? String(parte)
        }
        if nombre.hasPrefix("/"), !salida.hasPrefix("/") {
            salida = "/" + salida
        }
        if (nombre.hasSuffix("/") || nombre.hasSuffix("/.")),
           !salida.isEmpty, !salida.hasSuffix("/") {
            salida += "/"
        }
        return salida
    }

    /// Detecta la disposición por los nombres (de un zip o de una
    /// carpeta enumerada): Atmosphère, Ryujinx, Yuzu/Eden (una
    /// carpeta envoltorio), la carpeta propia con romfs/exefs, DLC
    /// por title ID y carpetas de tarjeta SD. Nil si no hay mod.
    /// Canónicos de una lista de nombres, una vez
    /// (r94): escenificar canonicalizaba cada
    /// nombre hasta cuatro veces —disposición,
    /// mapa de entradas, puerta de contenido y
    /// bucle principal— y registrar, otras tantas
    /// entre disposición, puerta y cada leer.
    static func canonicosMod(
        _ nombres: [String]) -> [String] {
        nombres.map {
            nombreCanonicoMod($0.contains("\\")
                ? $0.replacingOccurrences(of: "\\", with: "/")
                : $0)
        }
    }

    static func disposicion(nombres: [String],
                            titleID: String,
                            nombreElegido: String? = nil,
                            profundidad: Int = 0,
                            canonicos: [String]? = nil)
        -> Disposicion? {
        // ASCII, como el equalsIgnoreCase de ModImporter
        // (carpeta contents/<title ID> y npdm): con
        // uppercased() un juegoID «0100…\u{FB00}» nombraba el
        // juego «…FF» y su mod entraba como de este, con
        // su DLC calculado sobre el título fabricado
        // (r54).
        // Acotado (r91): se compara con componentes
        // de ruta (≤1.024 bytes en un zip, ≤255 en
        // disco) y con hex16; un titleID guardado
        // de megas se copiaba entero al registrar
        // cada mod para no casar con ninguno.
        let titulo: String? = titleID.utf8.count <= 1024
            ? mayusculasASCII(titleID) : nil
        // Una pasada (r94): map+filter copiaba el
        // array de hasta 200.000 nombres dos veces.
        var limpios: [String] = []
        limpios.reserveCapacity(nombres.count)
        for (indice, crudo) in nombres.enumerated() {
            let nombre = canonicos?[indice]
                ?? nombreCanonicoMod(
                    crudo.contains("\\")
                        ? crudo.replacingOccurrences(
                            of: "\\", with: "/")
                        : crudo)
            let pasa: Bool = {
            // Basura de zip/Mac fuera, pero un oculto bajo
            // romfs/exefs/cheats es contenido del mod: el
            // original lo recorre (walk) y aquí un mod solo
            // con romfs/.hidden/… ni se reconocía (r44).
            // Un .git/ junto al envoltorio sigue fuera, y
            // una carpeta oculta en la raíz tampoco es SD
            // (sdcardFolders del original la salta).
            var bajoContenido = false
            for parte in nombre.split(separator: "/") {
                // Solo un componente corto puede ser
                // basura o contenido (r94): plegar
                // cada componente de cada nombre
                // —200.000 rutas— con ICU y crear el
                // array literal por componente era
                // el coste del filtro. «exefſ_patcheſ»
                // son 15 bytes, el más largo.
                let bajo = parte.utf8.count <= 15
                    ? plegadoAPFS(String(parte)) : ""
                if bajo == "__macosx" || bajo == ".ds_store"
                    || parte.hasPrefix("._") {
                    return false
                }
                if parte.hasPrefix("."), parte != ".",
                   !bajoContenido {
                    return false
                }
                switch bajo {
                case "romfs", "exefs", "exefs_patches",
                     "cheats":
                    bajoContenido = true
                default:
                    break
                }
            }
            return true
            }()
            if pasa { limpios.append(nombre) }
        }
        func detectar(_ limpios: [String]) -> Disposicion? {
        // Sin copiar los relativos de toda la raíz (hasta
        // 200.000 cadenas) para poner cuatro booleanos, y
        // parando cuando ya están los cuatro.
        // Un parche de conjunto vive exactamente en
        // exefs_patches/<conjunto>/<archivo>, como
        // hasIps/buildIdProblem y los patchSets de
        // ModBuild: suelto en exefs_patches/ o más
        // hondo no lo lee ningún constructor, y
        // contarlo anunciaba código que nunca se
        // aplica (y la puerta de build lo juzgaba).
        func esParcheEnConjunto(_ nombre: String,
                                prefijo: String) -> Bool {
            guard nombre.hasPrefix(prefijo) else { return false }
            let resto = nombre.dropFirst(prefijo.count)
            // Sufijo por la cola, sin plegar el resto
            // entero por nombre (r94), y el split
            // solo si el sufijo ya casa.
            return algunSufijoPlegadoAPFS(
                    resto, [".ips", ".ips32", ".pchtxt"])
                && resto.split(separator: "/").count == 2
        }
        func rellena(_ d: inout Disposicion, raiz: String) {
            // Prefijo una vez, no concatenado por
            // nombre (r94), y «algo tras exefs/» sin
            // contar grafemas de toda la ruta:
            // dropFirst vacío dice lo mismo, marca
            // combinante tras la barra incluida.
            let prefijoParchesRaiz = raiz + "exefs_patches/"
            for nombre in limpios where nombre.hasPrefix(raiz) {
                let r = nombre.dropFirst(raiz.count)
                if r.hasPrefix("romfs/") { d.tieneRomfs = true }
                // exefs/cheats vacíos no cuentan: el
                // original exige hasFiles para copiarlos
                // y para que nombren la disposición; la
                // carpeta a secas («exefs/») anunciaba
                // código que nunca se copia. romfs sí
                // cuenta vacío (isDirectory a secas).
                if r.hasPrefix("exefs/"),
                   !r.dropFirst(6).isEmpty {
                    d.tieneExefs = true
                }
                if r.hasPrefix("cheats/"),
                   !r.dropFirst(7).isEmpty {
                    d.tieneTrucos = true
                }
                if esParcheEnConjunto(
                    nombre, prefijo: prefijoParchesRaiz) {
                    d.parchesExefs = true
                }
                if d.tieneRomfs, d.tieneExefs, d.tieneTrucos,
                   d.parchesExefs { break }
            }
        }
        // Atmosphère: atmosphere/contents/<title ID>/…,
        // o contents/<title ID>/… a secas si se eligió la
        // carpeta atmosphere misma (ModImporter: eso es
        // Atmosphère, no archivos de SD).
        // Con base y DLC en el mismo paquete manda la base
        // (antes la primera carpeta decidía: un DLC primero
        // tapaba el mod del juego y otro juego primero lo
        // rechazaba aunque trajera también este).
        // Title ID sin regex ni copias: se mira por cada
        // nombre bajo contents/ (hasta 200.000) y la regex
        // con el resto copiado entero era el coste de
        // registrar un mod grande.
        func esHex16(_ texto: Substring) -> Bool {
            texto.utf8.count == 16 && texto.utf8.allSatisfy {
                ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70)
                    || ($0 >= 97 && $0 <= 102)
            }
        }
        func titulosBajo(_ prefijo: String) -> [String] {
            var titulos: [String] = []
            var vistos: Set<String> = []
            for nombre in limpios where nombre.hasPrefix(prefijo) {
                let resto = nombre.dropFirst(prefijo.count)
                guard let primero = resto.split(separator: "/",
                                                maxSplits: 1).first,
                      esHex16(primero)
                else { continue }
                let tituloVisto = String(primero)
                if vistos.insert(tituloVisto).inserted {
                    titulos.append(tituloVisto)
                }
            }
            return titulos
        }
        // DLC de este juego, como ModStore.addOnIndex:
        // base + 0x1000 + índice (1…0xFFF en los 12 bits
        // bajos). Se comparaba el prefijo de 13 dígitos,
        // que nunca casa con un DLC real (el dígito 13 es
        // el que sube: base …11E000, DLC …11F001): un mod
        // solo-DLC se rechazaba como de otro juego y el
        // DLC junto a la base se perdía sin la nota.
        func esDLC(_ id: String) -> Bool {
            // Hex16 en los dos lados, como addOnIndex del
            // original (matches "[0-9A-Fa-f]{16}" de nombre
            // y título): sin él, una carpeta/nombre con
            // ceros a la izquierda, signo «+» o 15 dígitos
            // valía como DLC y su romfs salía de la SD o
            // dejaba de aplicarse al juego base (r54).
            guard let titulo, esHex16(Substring(id)),
                  esHex16(Substring(titulo)),
                  let v = UInt64(id, radix: 16),
                  let base = UInt64(titulo, radix: 16)
            else { return false }
            return (v & ~UInt64(0xFFF))
                == (base & ~UInt64(0xFFF)) &+ 0x1000
                && (v & 0xFFF) != 0
        }
        // Carpeta de DLC suelta junto a la disposición
        // (<DLC>/romfs/…, addOnFolders del original): es
        // del add-on en cualquier disposición, no SD. La
        // carpeta propia y el envoltorio Yuzu ya la
        // apartaban, pero junto a atmosphere/ o a un
        // exefs_patches/ de raíz entraba entera como
        // tarjeta SD y su romfs se servía desde la SD,
        // sin la nota de DLC.
        var carpetasDLCSueltas: Set<String> = []
        for nombre in limpios {
            guard let corte = nombre.firstIndex(of: "/"),
                  nombre[nombre.index(after: corte)...]
                      .hasPrefix("romfs/")
            else { continue }
            // Solo un hex16 puede ser DLC: copiar y
            // parsear la primera carpeta de cada
            // nombre sobraba (r94).
            guard nombre[..<corte].utf8.count == 16
            else { continue }
            let primera = String(nombre[..<corte])
            if esDLC(primera) {
                // En mayúsculas y sin duplicados: la misma
                // carpeta DLC en las dos cajas entraba dos
                // veces en la lista de DLC, y un archivo
                // suyo bajo la otra caja («<dlc>/engage/…»)
                // no se reconocía como de la carpeta DLC y
                // entraba como tarjeta SD.
                carpetasDLCSueltas.insert(
                    mayusculasASCII(primera))
            }
        }
        let dlcSueltos = carpetasDLCSueltas.sorted()
        func esDeCarpetaDLCSuelta(_ nombre: String) -> Bool {
            // Sin carpetas DLC no hay nada que mirar,
            // y solo un hex16 puede estar en el
            // conjunto (r94): se pregunta por nombre
            // en cada filtro SD.
            guard !carpetasDLCSueltas.isEmpty,
                  let corte = nombre.firstIndex(of: "/"),
                  nombre[..<corte].utf8.count == 16
            else { return false }
            // Solo ASCII antes de subir (r52):
            // uppercased() expande «\u{FB00}» a «FF» y
            // una carpeta con ligadura contaba como la
            // carpeta DLC suelta (sus archivos salían
            // de la SD) donde el original, que compara
            // el nombre tal cual, la ve otra carpeta.
            let primera = nombre[..<corte]
            return primera.utf8.allSatisfy { $0 < 0x80 }
                && carpetasDLCSueltas.contains(
                    mayusculasASCII(String(primera)))
        }
        // Las carpetas de la raíz de la SD junto a
        // atmosphere/ (engage/mods/… de Cobalt) son la SD
        // del mod, como sdcardFolders del original: no se
        // registraban y al escenificar se perdían en
        // silencio, con el romfs aplicado y su código sin
        // los archivos que lee de la tarjeta.
        func sdJuntoAtmosphere() -> [String] {
            limpios.filter {
                $0.contains("/") && !$0.hasSuffix("/")
                    && !$0.hasPrefix("atmosphere/")
                    && !$0.hasPrefix(".")
                    && !esDeCarpetaDLCSuelta($0)
            }
        }
        var prefijoContents = "atmosphere/contents/"
        var titulosAtmosphere = titulosBajo(prefijoContents)
        if titulosAtmosphere.isEmpty {
            let sueltos = titulosBajo("contents/")
            if !sueltos.isEmpty {
                prefijoContents = "contents/"
                titulosAtmosphere = sueltos
            }
        }
        let dentroAtmosphere = prefijoContents.hasPrefix("atmosphere/")
        let prefijoParches = dentroAtmosphere
            ? "atmosphere/exefs_patches/" : "exefs_patches/"
        if !titulosAtmosphere.isEmpty {
            // Solo DLC con romfs, como addOnFolders del
            // original: una carpeta DLC de solo trucos no
            // es un mod de DLC que aplicar ni que anunciar.
            // En una pasada: buscar el romfs de cada título
            // recorriendo todos los nombres era cuadrático
            // con miles de carpetas contents/<title ID>/ en
            // un mod de 200.000 archivos.
            var dlcConRomfs: Set<String> = []
            for nombre in limpios
            where nombre.hasPrefix(prefijoContents) {
                let resto = nombre.dropFirst(prefijoContents.count)
                guard let corte = resto.firstIndex(of: "/"),
                      resto[..<corte].utf8.count == 16,
                      resto[resto.index(after: corte)...]
                          .hasPrefix("romfs/")
                else { continue }
                let id = String(resto[..<corte])
                if esDLC(id) {
                    dlcConRomfs.insert(mayusculasASCII(id))
                }
            }
            // Mayúsculas una vez por título (r94):
            // filter+map+first las recalculaban con
            // el uppercased Unicode, y puede haber
            // 195.905 títulos bajo contents/.
            // Son hex16 ASCII: mayusculasASCII da
            // lo mismo.
            let titulosMayus = titulosAtmosphere.map(
                mayusculasASCII)
            var dlcs: [String] = []
            for mayus in titulosMayus
            where dlcConRomfs.contains(mayus) {
                dlcs.append(mayus)
            }
            if let iBase = titulosMayus.firstIndex(
                where: { $0 == titulo }) {
                let base = titulosAtmosphere[iBase]
                var d = Disposicion(
                    nombre: "Atmosphère",
                    raiz: "\(prefijoContents)\(base)/")
                d.dlc = Array(Set(dlcs + dlcSueltos)).sorted()
                d.porTitleID = true
                rellena(&d, raiz: d.raiz)
                d.prefijoParches = prefijoParches
                d.parchesExefs = limpios.contains {
                    esParcheEnConjunto($0, prefijo: prefijoParches)
                }
                if dentroAtmosphere {
                    d.archivosSD = sdJuntoAtmosphere()
                }
                return d
            }
            // Con el conjunto dlcConRomfs, no la lista
            // dlcs: contains por título ajeno era
            // cuadrático (802 M de comparaciones con
            // 195.905 títulos antes de 4.095 DLC, r71).
            if let iDlc = titulosMayus.firstIndex(
                where: { dlcConRomfs.contains($0) }) {
                let dlc = titulosAtmosphere[iDlc]
                var d = Disposicion(
                    nombre: "Atmosphère",
                    raiz: "\(prefijoContents)\(dlc)/")
                d.dlc = Array(Set(dlcs + dlcSueltos)).sorted()
                d.soloDLC = true
                d.dlcSinExefs = true
                rellena(&d, raiz: d.raiz)
                // Su exefs/cheats no son del mod; los
                // parches que cuentan son los de
                // atmosphere/exefs_patches/, abajo.
                d.tieneExefs = false
                d.tieneTrucos = false
                d.prefijoParches = prefijoParches
                d.parchesExefs = limpios.contains {
                    esParcheEnConjunto($0, prefijo: prefijoParches)
                }
                if dentroAtmosphere {
                    d.archivosSD = sdJuntoAtmosphere()
                }
                return d
            }
            var d = Disposicion(nombre: "Atmosphère", raiz: "")
            d.otroJuego = titulosMayus[0]
            return d
        }
        // Solo parches de Atmosphère (sin contents/): la
        // forma habitual de un parche de fps/resolución.
        // Caía en «Tarjeta SD» y el resumen no decía que
        // trae código, aunque al escenificar sí iban a la
        // zona de parches.
        if limpios.contains(where: {
            esParcheEnConjunto(
                $0, prefijo: "atmosphere/exefs_patches/")
        }) {
            var d = Disposicion(nombre: "Atmosphère",
                                raiz: "atmosphere/")
            d.parchesExefs = true
            d.prefijoParches = "atmosphere/exefs_patches/"
            d.dlc = dlcSueltos
            d.archivosSD = sdJuntoAtmosphere()
            return d
        }
        var variosRyujinx = false
        let rechazoVariosRyujinx = "trae varios mods Ryujinx "
            + "de este juego y hay que elegir uno: añade la "
            + "carpeta de un solo mod (mods/contents/"
            + "<title ID>/<mod>/), no el paquete entero"
        // Ryujinx: mods/contents/<title ID>/<mod>/… Un solo
        // mod, como el original: con varios, elegir el
        // primero en silencio aplicaba otro mod.
        var ryujinx: [(titulo: String, mod: String)] = []
        var ryujinxVistos: Set<String> = []
        var ryujinxDLCConRomfs: Set<String> = []
        for nombre in limpios where nombre.hasPrefix("mods/contents/") {
            // Solo los tres primeros componentes, sin copiar
            // ni partir la ruta entera de cada archivo.
            let partes = nombre.dropFirst("mods/contents/".count)
                .split(separator: "/", maxSplits: 3)
            // Solo carpetas de mod: un archivo suelto
            // bajo el title ID (mods/contents/<title
            // ID>/README.txt) no es un segundo mod, y
            // contarlo rechazaba el único mod de verdad
            // (el original lista directorios). Es carpeta
            // si hay algo dentro o el nombre la cierra.
            guard partes.count >= 2, esHex16(partes[0]),
                  partes.count >= 3 || nombre.hasSuffix("/")
            else { continue }
            let clave = String(partes[0]) + "\u{1}" + String(partes[1])
            if ryujinxVistos.insert(clave).inserted {
                ryujinx.append((String(partes[0]), String(partes[1])))
            }
            if partes.count >= 3, partes[2] == "romfs",
               partes.count >= 4 || nombre.hasSuffix("/"),
               esDLC(String(partes[0])) {
                ryujinxDLCConRomfs.insert(clave)
            }
        }
        if !ryujinx.isEmpty {
            // Mayúsculas una vez por entrada (r94):
            // deEste, modsPorTitulo, deDLC y dlcs
            // las recalculaban cada uno. Hex16
            // ASCII, como arriba.
            let ryujinxMayus = ryujinx.map {
                mayusculasASCII($0.titulo)
            }
            let deEste = ryujinx.indices.filter {
                ryujinxMayus[$0] == titulo
            }.map { ryujinx[$0] }
            // Los DLC en forma Ryujinx (mods/contents/
            // <DLC>/<mod>/romfs, addOnFolders del
            // original): solo-DLC se rechazaba como de
            // otro juego y junto a la base su romfs se
            // perdía sin nota.
            // Con el conjunto de la pasada de arriba:
            // buscar cada DLC en todos los nombres era
            // cuadrático con miles de mods Ryujinx.
            // Un DLC con varios mods bajo su title ID no
            // es un add-on que elegir en silencio: el
            // original solo toma el DLC con un solo mod
            // (mods.length == 1 por title ID). Varios
            // title ID de DLC con un mod cada uno sí.
            var modsPorTitulo: [String: Int] = [:]
            for mayus in ryujinxMayus {
                modsPorTitulo[mayus, default: 0] += 1
            }
            let deDLCIndices = ryujinx.indices.filter {
                ryujinxDLCConRomfs.contains(
                    ryujinx[$0].titulo + "\u{1}"
                        + ryujinx[$0].mod)
                    && modsPorTitulo[ryujinxMayus[$0]] == 1
            }
            let deDLC = deDLCIndices.map { ryujinx[$0] }
            let dlcsRyujinx = Array(Set(
                deDLCIndices.map { ryujinxMayus[$0] }))
                .sorted()
            if deEste.count == 1, let unico = deEste.first {
                var d = Disposicion(
                    nombre: "Ryujinx (\(unico.mod))",
                    raiz: "mods/contents/\(unico.titulo)/\(unico.mod)/")
                d.dlc = Array(Set(dlcsRyujinx + dlcSueltos)).sorted()
                d.porTitleID = true
                rellena(&d, raiz: d.raiz)
                return d
            }
            if deEste.isEmpty, let primeroDLC = deDLC.first {
                var d = Disposicion(
                    nombre: "Ryujinx (\(primeroDLC.mod))",
                    raiz: "mods/contents/\(primeroDLC.titulo)"
                        + "/\(primeroDLC.mod)/")
                d.dlc = Array(Set(dlcsRyujinx + dlcSueltos)).sorted()
                d.soloDLC = true
                d.dlcSinExefs = true
                rellena(&d, raiz: d.raiz)
                d.tieneExefs = false
                d.tieneTrucos = false
                d.parchesExefs = false
                return d
            }
            if deEste.isEmpty, let primero = ryujinx.first {
                // Solo DLC con varios mods por title ID:
                // no es otro juego, es un paquete del que
                // hay que elegir; el original sigue a las
                // demás disposiciones y si no hay otra lo
                // rechaza. Otro title ID sí es otro juego.
                if ryujinx.allSatisfy({ esDLC($0.titulo) }) {
                    variosRyujinx = true
                } else {
                    var d = Disposicion(nombre: "Ryujinx", raiz: "")
                    d.otroJuego = mayusculasASCII(
                        primero.titulo)
                    return d
                }
            }
            if deEste.count > 1 {
                // Varios mods de este juego: no se elige
                // ninguno, pero una disposición de la raíz
                // (romfs/ a secas junto a mods/) sigue
                // valiendo, como el original, que tras
                // Ryujinx prueba la carpeta propia y el
                // envoltorio. Sin otra, rechazo con motivo
                // más abajo, nunca SD ni desenvolver
                // «mods/» como si fuera Atmosphère.
                variosRyujinx = true
            }
        }
        // Carpeta propia o envoltorio Yuzu/Eden: romfs/exefs/cheats
        // en la raíz o bajo una sola carpeta.
        func raizConMod(_ prefijo: String) -> Bool {
            // Como detectHere: romfs/ vale vacío, pero
            // exefs/cheats exigen hasFiles; un zip con
            // solo «exefs/» se registraba como carpeta
            // propia y el original lo rechaza sin mod.
            // Prefijos una vez y sin contar grafemas
            // de cada nombre (r94): se concatenaban
            // tres cadenas por nombre en el contains.
            let romfs = prefijo + "romfs/"
            let exefs = prefijo + "exefs/"
            let cheats = prefijo + "cheats/"
            return limpios.contains {
                $0.hasPrefix(romfs)
                    || ($0.hasPrefix(exefs)
                        && !$0.dropFirst(exefs.count).isEmpty)
                    || ($0.hasPrefix(cheats)
                        && !$0.dropFirst(cheats.count).isEmpty)
            }
        }
        if raizConMod("") {
            var d = Disposicion(nombre: "Carpeta propia", raiz: "")
            rellena(&d, raiz: "")
            // Carpeta de DLC junto a la propia
            // (<DLC>/romfs/…): es del add-on, como en el
            // envoltorio Yuzu (addOnFolders); aquí entraba
            // entera como archivos de tarjeta SD y su
            // romfs se servía desde la SD, sin la nota de
            // DLC que sí llevan las demás disposiciones.
            d.dlc = dlcSueltos
            // exefs_patches/ no es SD: va a la zona de
            // parches al escenificar y contarlo también
            // como SD inflaba el resumen.
            d.archivosSD = limpios.filter { nombre in
                !nombre.hasPrefix("romfs/")
                    && !nombre.hasPrefix("exefs/")
                    && !nombre.hasPrefix("cheats/")
                    && !nombre.hasPrefix("exefs_patches/")
                    && !nombre.hasPrefix("atmosphere/")
                    && !esDeCarpetaDLCSuelta(nombre)
                    // El paquete Ryujinx de varios mods
                    // junto a la carpeta propia no es SD:
                    // el original lo ignora al tomar la
                    // raíz, y aquí entraba entero en la
                    // tarjeta.
                    && !(variosRyujinx
                         && nombre.hasPrefix("mods/contents/"))
                    && nombre.contains("/")
                    && !nombre.hasSuffix("/")
            }
            d.prefijoParches = "exefs_patches/"
            // La carpeta elegida se llama como un DLC del
            // juego (contents/<DLC>/ elegida a secas): su
            // romfs es del DLC, no del base (pickAddOn del
            // original); se aplicaba al juego base.
            if d.tieneRomfs, let nombreElegido,
               esDLC(nombreElegido) {
                d.dlc = [mayusculasASCII(nombreElegido)]
                d.soloDLC = true
            }
            return d
        }
        // En una pasada: probar cada primera carpeta
        // contra todos los nombres era cuadrático (decenas
        // de miles de carpetas en un zip/carpeta colgaban
        // registrar y escenificar el mod).
        // Carpetas con nombre de DLC y romfs dentro son
        // del DLC, no un envoltorio más (addOnFolders):
        // junto a un mod Yuzu hacían dos envoltorios y el
        // mod entero se rechazaba, y a secas su romfs se
        // aplicaba al juego base.
        let carpetasDLC = carpetasDLCSueltas
        var envoltoriosSet: Set<String> = []
        for nombre in limpios {
            guard let corte = nombre.firstIndex(of: "/")
            else { continue }
            let resto = nombre[nombre.index(after: corte)...]
            // También el envoltorio de solo parches
            // (<mod>/exefs_patches/<conjunto>/<archivo>,
            // hasIps del original): sin esto, junto a
            // una carpeta SD caía en «Tarjeta SD» y el
            // parche se escenificaba como archivo SD.
            guard resto.hasPrefix("romfs/")
                    || (resto.hasPrefix("exefs/")
                        && !resto.dropFirst(6).isEmpty)
                    || (resto.hasPrefix("cheats/")
                        && !resto.dropFirst(7).isEmpty)
                    // Prefiltro (r94): construir el
                    // prefijo concatenando por nombre
                    // que ni trae exefs_patches/.
                    || (resto.hasPrefix("exefs_patches/")
                        && esParcheEnConjunto(
                            nombre,
                            prefijo: String(nombre[..<corte])
                                + "/exefs_patches/"))
            else { continue }
            let primera = nombre[..<corte]
            guard primera != "atmosphere",
                  // ASCII antes de subir, como en
                  // esDeCarpetaDLCSuelta: la ligadura
                  // «\u{FB00}» no es la carpeta DLC.
                  !(primera.utf8.count == 16
                      && primera.utf8.allSatisfy { $0 < 0x80 }
                      && carpetasDLC.contains(
                          mayusculasASCII(String(primera))))
            else { continue }
            envoltoriosSet.insert(String(primera))
        }
        // ¿Cuelga de una carpeta DLC? Por el primer
        // componente, no probando cada carpeta DLC contra
        // cada nombre (miles de DLC × 200.000 nombres).
        func esDeCarpetaDLC(_ nombre: String) -> Bool {
            guard !carpetasDLC.isEmpty,
                  let corte = nombre.firstIndex(of: "/"),
                  nombre[..<corte].utf8.count == 16
            else { return false }
            // ASCII antes de subir (r52), como en
            // esDeCarpetaDLCSuelta.
            let primera = nombre[..<corte]
            return primera.utf8.allSatisfy { $0 < 0x80 }
                && carpetasDLC.contains(
                    mayusculasASCII(String(primera)))
        }
        // Exactamente un envoltorio, como el original: con
        // dos, el alfabético no es «el» mod.
        let envoltorios = envoltoriosSet.sorted()
        if envoltorios.count == 1, let primera = envoltorios.first {
            var d = Disposicion(nombre: "Yuzu/Eden (\(primera))",
                                raiz: primera + "/")
            // Lo de fuera del envoltorio con carpeta es SD,
            // como en la carpeta propia (antes se perdía).
            d.archivosSD = limpios.filter { nombre in
                !nombre.hasPrefix(d.raiz)
                    && !esDeCarpetaDLC(nombre)
                    && nombre.contains("/")
                    && !nombre.hasSuffix("/")
                    && !nombre.hasPrefix("exefs_patches/")
                    && !nombre.hasPrefix("atmosphere/")
                    && !(variosRyujinx
                         && nombre.hasPrefix("mods/contents/"))
            }
            d.dlc = dlcSueltos
            // Envoltorio con el title ID: nombra el
            // juego como contents/<title ID>/. Solo
            // ASCII (r52): «\u{FB00}» + 14 hex subía a
            // este title ID y el envoltorio nombraba
            // el juego donde el original lo ve otra
            // carpeta.
            d.porTitleID = primera.utf8.allSatisfy {
                $0 < 0x80
            }
                && mayusculasASCII(primera) == titulo
            rellena(&d, raiz: d.raiz)
            // La carpeta/zip elegido se llama como un DLC
            // y dentro va un envoltorio con romfs/: como
            // en la carpeta propia, su romfs es del DLC,
            // no del base. Sin esto, contents/<DLC>/
            // elegido a secas se apartaba y el mismo
            // contenido con una carpeta de más se aplicaba
            // al juego base.
            if d.tieneRomfs, let nombreElegido,
               esDLC(nombreElegido) {
                d.dlc = [mayusculasASCII(nombreElegido)]
                d.soloDLC = true
            }
            return d
        }
        if envoltorios.count > 1 {
            if variosRyujinx {
                var d = Disposicion(nombre: "Ryujinx", raiz: "")
                d.rechazo = rechazoVariosRyujinx
                return d
            }
            return nil
        }
        // min() y no sorted().first (r88): solo se usa
        // la primera carpeta DLC y ordenar el conjunto
        // entero al registrar el mod sobraba.
        if envoltorios.isEmpty, let carpetaDLC = carpetasDLC
            .min() {
            var d = Disposicion(
                nombre: "Yuzu/Eden (\(carpetaDLC))",
                raiz: carpetaDLC + "/")
            d.dlc = dlcSueltos
            d.soloDLC = true
            d.dlcSinExefs = true
            d.archivosSD = limpios.filter { nombre in
                !esDeCarpetaDLC(nombre)
                    && nombre.contains("/")
                    && !nombre.hasSuffix("/")
                    && !nombre.hasPrefix("exefs_patches/")
                    && !nombre.hasPrefix("atmosphere/")
                    && !(variosRyujinx
                         && nombre.hasPrefix("mods/contents/"))
            }
            rellena(&d, raiz: d.raiz)
            d.tieneExefs = false
            d.tieneTrucos = false
            d.parchesExefs = false
            return d
        }
        // Solo exefs_patches/ en la raíz (parche suelto en
        // su carpeta): caía en «Tarjeta SD» sin decir que
        // trae código.
        if limpios.contains(where: {
            esParcheEnConjunto($0, prefijo: "exefs_patches/")
        }) {
            var d = Disposicion(nombre: "Parches exefs", raiz: "")
            d.parchesExefs = true
            d.prefijoParches = "exefs_patches/"
            d.dlc = dlcSueltos
            d.archivosSD = limpios.filter {
                !$0.hasPrefix("exefs_patches/")
                    && !$0.hasPrefix("atmosphere/")
                    && !esDeCarpetaDLCSuelta($0)
                    && !(variosRyujinx
                         && $0.hasPrefix("mods/contents/"))
                    && $0.contains("/") && !$0.hasSuffix("/")
            }
            return d
        }
        if variosRyujinx {
            var d = Disposicion(nombre: "Ryujinx", raiz: "")
            d.rechazo = rechazoVariosRyujinx
            return d
        }
        // Solo carpetas de tarjeta SD (p. ej. engage/mods/<nombre>/).
        // atmosphere/ nunca es SD (sdcardFolders del
        // original la salta): un parche suelto o hondo
        // bajo atmosphere/exefs_patches/ entraba como
        // archivo SD y se servía en la tarjeta.
        let conCarpeta = limpios.filter {
            $0.contains("/") && !$0.hasSuffix("/")
                && !$0.hasPrefix("atmosphere/")
        }
        if !conCarpeta.isEmpty {
            var d = Disposicion(nombre: "Tarjeta SD", raiz: "")
            d.archivosSD = conCarpeta
            return d
        }
        // Parche suelto .ips/.pchtxt/.mncf en la raíz.
        // Bajo atmosphere/ a cualquier profundidad no
        // es un parche suelto: se registraba como
        // «Parche» y al escenificar no entraba en
        // ninguna zona.
        if limpios.contains(where: {
            // Sufijo por la cola (r94), no plegar
            // cada nombre entero.
            !$0.hasPrefix("atmosphere/")
                && algunSufijoPlegadoAPFS(
                    $0, [".ips", ".ips32", ".pchtxt",
                         ".mncf"])
        }) {
            var d = Disposicion(nombre: "Parche", raiz: "")
            d.parchesExefs = true
            return d
        }
        return nil
        }
        // Plugin de Skyline en el romfs, esté bajo el
        // envoltorio que esté: «romfs/skyline/plugins/»
        // con un .nro dentro, como Mod.nros del original.
        // Un .nro en otra parte del romfs es un archivo
        // del juego y va por el overlay como datos. Se
        // mira sobre los nombres ya canonicalizados, sin
        // distinguir mayúsculas.
        let codigoEnRomfs = limpios.contains { nombre in
            // Sin copiar en minúsculas los hasta 200.000
            // nombres de un mod sin plugins: solo se parte
            // el que nombra skyline y un .nro.
            // «kyline» y no «skyline»: «ſkyline» no
            // contiene la s y el prefiltro lo dejaba
            // fuera antes de plegar (r55).
            // Prefiltro por bytes (r94), no dos
            // range(caseInsensitive) ICU por nombre.
            // «yline» y no «skyline»: «ſkyline» y
            // «sKyline» lo contienen en crudo.
            guard contieneASCII(nombre, "yline"),
                  contieneASCII(nombre, ".nro")
            else { return false }
            let partes = plegadoAPFS(nombre)
                .split(separator: "/")
            guard let i = partes.firstIndex(of: "romfs"),
                  i + 3 < partes.count else { return false }
            return partes[i + 1] == "skyline"
                && partes[i + 2] == "plugins"
                && (partes.last?.hasSuffix(".nro") ?? false)
        }
        var exterior = detectar(limpios)
        exterior?.codigoEnRomfs = codigoEnRomfs
        if let d = exterior, d.nombre != "Tarjeta SD" {
            return d
        }
        // Descarga desempaquetada en una carpeta de más
        // (<nombre>/atmosphere/…, también junto a un
        // README): la única carpeta de dentro es el mod,
        // como ModImporter.detect. Sin esto su atmosphere/
        // entraba como archivos de SD, donde el juego no
        // lo lee, y el resumen decía «Tarjeta SD».
        // Con tope de envoltorios: a/a/a/…/romfs/x con
        // cientos de niveles (una ruta de 1 KiB) recursaba
        // cientos de veces copiando los hasta 200.000
        // nombres en cada nivel al registrar el mod, en el
        // hilo principal. Ocho envoltorios ya es de sobra
        // para una descarga desempaquetada de más.
        guard profundidad < 8 else { return exterior }
        var carpetas: Set<String> = []
        for nombre in limpios {
            guard let corte = nombre.firstIndex(of: "/")
            else { continue }
            let primera = nombre[..<corte]
            if !primera.hasPrefix(".") {
                carpetas.insert(String(primera))
                // Con dos ya no hay envoltorio único: no
                // hace falta contar las demás carpetas de
                // un mod de 200.000 nombres.
                if carpetas.count > 1 { return exterior }
            }
        }
        guard carpetas.count == 1, let envoltorio = carpetas.first
        else { return exterior }
        let prefijo = envoltorio + "/"
        let dentro = limpios.filter { $0.hasPrefix(prefijo) }
            .map { String($0.dropFirst(prefijo.count)) }
        // El nombre elegido viaja al desenvolver: un
        // <DLC>.zip con doble envoltorio
        // (Descarga/MiMod/romfs/…) perdía su nombre en la
        // recursión y su romfs se aplicaba al juego base,
        // igual que una carpeta envoltorio llamada como
        // el DLC (<DLC>/MiMod/romfs/…) a secas. La
        // disposición explícita de dentro (contents/<base>/)
        // sigue mandando: solo la carpeta propia y el
        // envoltorio Yuzu miran este nombre.
        func esDLC(_ id: String) -> Bool {
            // Hex16 en los dos lados, como en detectar
            // (addOnIndex del original, r54).
            func esHex16(_ texto: String) -> Bool {
                texto.utf8.count == 16 && texto.utf8.allSatisfy {
                    ($0 >= 48 && $0 <= 57)
                        || ($0 >= 65 && $0 <= 70)
                        || ($0 >= 97 && $0 <= 102)
                }
            }
            guard let titulo, esHex16(id), esHex16(titulo),
                  let v = UInt64(id, radix: 16),
                  let base = UInt64(titulo, radix: 16)
            else { return false }
            return (v & ~UInt64(0xFFF))
                == (base & ~UInt64(0xFFF)) &+ 0x1000
                && (v & 0xFFF) != 0
        }
        let nombreDentro = esDLC(envoltorio)
            ? envoltorio.uppercased() : nombreElegido
        guard var d = disposicion(nombres: dentro,
                                  titleID: titleID,
                                  nombreElegido: nombreDentro,
                                  profundidad: profundidad + 1),
              d.nombre != "Tarjeta SD" else {
            return exterior
        }
        d.codigoEnRomfs = d.codigoEnRomfs || codigoEnRomfs
        d.raiz = prefijo + d.raiz
        d.archivosSD = d.archivosSD.map { prefijo + $0 }
        d.prefijoSD = prefijo + d.prefijoSD
        d.prefijoParches = d.prefijoParches.map { prefijo + $0 }
        return d
    }


    // MARK: Contenido que nombra el juego/build (ModImporter)

    /// El title ID del exefs/main.npdm de un mod
    /// (npdmTitleId del original): el program ID de su
    /// ACI0, cuyo desplazamiento es el u32 de la
    /// cabecera META en 0x70 y el ID el u64 en
    /// ACI0+0x10, todo little endian. Nil si no es un
    /// npdm o pasa de 1 MiB: entonces no dice nada y
    /// no se rechaza por él.
    static func titleIDDeNpdm(_ datos: Data) -> String? {
        let b = [UInt8](datos)
        guard b.count >= 0x80, b.count <= 1 << 20,
              b[0] == 0x4D, b[1] == 0x45, b[2] == 0x54,
              b[3] == 0x41 else { return nil }
        func le(_ en: Int, _ n: Int) -> UInt64 {
            var v: UInt64 = 0
            for i in (0..<n).reversed() {
                v = v << 8 | UInt64(b[en + i])
            }
            return v
        }
        let aci = le(0x70, 4)
        guard aci >= 0x80, aci + 0x18 <= UInt64(b.count)
        else { return nil }
        let en = Int(aci)
        guard b[en] == 0x41, b[en + 1] == 0x43,
              b[en + 2] == 0x49, b[en + 3] == 0x30
        else { return nil }
        let id = le(en + 0x10, 8)
        let hex = String(id, radix: 16, uppercase: true)
        return String(repeating: "0",
                      count: max(0, 16 - hex.count)) + hex
    }

    /// Si el main.npdm es de un programa de 32 bits
    /// (npdm32 del original): el bit 0 («64-bit
    /// instructions») del byte de flags META en 0xC
    /// está apagado. Falso si no es un npdm.
    static func npdmEs32(_ datos: Data) -> Bool {
        let b = [UInt8](datos)
        guard b.count >= 0x80, b.count <= 1 << 20,
              b[0] == 0x4D, b[1] == 0x45, b[2] == 0x54,
              b[3] == 0x41 else { return false }
        return b[0xC] & 1 == 0
    }

    /// El build que un .pchtxt nombra en su línea
    /// «@nsobid-» (pchtxtBuildId del original, leído
    /// en ISO-8859-1 con el BOM de Notepad quitado y
    /// parando en «@stop»). Vacío si no nombra ninguno
    /// o pasa de 1 MiB.
    static func buildDePchtxt(_ datos: Data) -> String {
        guard datos.count <= 1 << 20,
              let texto = String(data: datos,
                                 encoding: .isoLatin1)
        else { return "" }
        // Líneas como readAllLines del original: CRLF de
        // Windows (el .pchtxt habitual de Ryujinx/Yuzu,
        // guardado en Notepad) y CR suelto también cortan.
        // split(separator: "\n") no corta en CRLF —es un
        // solo Character— y el build quedaba sin leer: un
        // mod de otra versión solo con .pchtxt CRLF pasaba
        // la puerta y se escenificaba.
        // Trozos sin copiar (r95): cada línea
        // (hasta 1 MiB) se copiaba y el BOM se
        // buscaba reconstruyéndola entera.
        for lineaCruda in trozosFisicos(texto) {
            // trim() de Java: con U+0001 delante de
            // «@nsobid-» el original juzga el build y aquí
            // la puerta no lo veía; con NBSP (0xA0 en
            // Latin-1) delante se juzgaba aquí y no allí.
            let sinBom = lineaCruda.contains(
                    "\u{00EF}\u{00BB}\u{00BF}")
                ? Substring(lineaCruda
                    .replacingOccurrences(
                        of: "\u{00EF}\u{00BB}\u{00BF}",
                        with: ""))
                : lineaCruda
            let linea = recortarJavaTrozo(sinBom)
            if linea.hasPrefix("@nsobid-") {
                // Solo el primer trozo: «@nsobid-<build>
                // // comentario» devolvía el comentario
                // pegado, no era hex y la puerta de build
                // no juzgaba ese .pchtxt.
                return String(linea.dropFirst(8)
                    .split(whereSeparator: {
                        $0 == " " || $0 == "\t"
                    }).first ?? "")
            }
            if linea.hasPrefix("@stop") { break }
        }
        return ""
    }

    /// Lector de un archivo regular sin colgar la
    /// apertura: `FileHandle(forReadingFrom:)` sobre
    /// un FIFO (un «mod.zip» que es un tubo en la
    /// carpeta elegida) bloquea hasta que alguien
    /// escriba, en el hilo principal al registrar.
    /// `O_NONBLOCK` + `fstat` regular, como
    /// `importaLdn` (r79); sin `O_NOFOLLOW`: un
    /// enlace a un regular se sigue, como antes.
    static func lectorRegular(_ url: URL) -> FileHandle? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var estado = stat()
        guard Darwin.fstat(fd, &estado) == 0,
              (estado.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            return nil
        }
        return FileHandle(fileDescriptor: fd,
                          closeOnDealloc: true)
    }

    /// El contenido de unas entradas concretas de un
    /// zip en disco, sin cargarlo ni descomprimirlo
    /// entero: al registrar un mod solo hay que leer
    /// su main.npdm y sus .pchtxt (≤1 MiB cada uno,
    /// como el original), y el zip puede pesar
    /// gigas. Por el directorio central, como
    /// nombresEnZip(url:), con los mismos topes y sin
    /// multidisco ni ZIP64. De una entrada repetida
    /// vienen todas sus variantes, en orden del
    /// central: la puerta de contenido juzga cada
    /// main.npdm/.pchtxt que el zip trae, y quedarse
    /// con la última dejaba pasar la de otro juego o
    /// de 32 bits si la buena iba después. El trabajo
    /// intentado se acota a 64 MiB (un lote de 64
    /// nombres de 1 MiB): inflar miles de variantes
    /// repetidas de 1 MiB mataba la app al registrar,
    /// y si el tope corta variantes legibles se
    /// declara `incompleto` para que la puerta no
    /// dé por juzgado lo que no leyó.
    /// La que no se puede leer, pasa del tope o no
    /// casa con su CRC no viene en el resultado: no
    /// dice nada, como un archivo ilegible allí.
    static func datosEnZip(url: URL, nombres: Set<String>,
                           maximo: Int)
        -> (datos: [String: [Data]], incompleto: Bool) {
        guard !nombres.isEmpty, maximo >= 0,
              let lector = lectorRegular(url),
              let tamano = try? lector.seekToEnd(), tamano >= 22
        else { return ([:], false) }
        defer { try? lector.close() }
        // Data tal cual, sin copiar a [UInt8]
        // (r95): el central puede pesar 64 MiB
        // y se duplicaba entero al listar o
        // juzgar un mod.
        func leer(_ desde: UInt64, _ cuanto: Int) -> Data? {
            guard cuanto >= 0, cuanto <= 64 << 20,
                  (try? lector.seek(toOffset: desde)) != nil,
                  let datos = try? lector.read(upToCount: cuanto),
                  datos.count == cuanto else { return nil }
            return datos
        }
        func u16(_ b: Data, _ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
        }
        func u32(_ b: Data, _ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
                | Int(b[b.startIndex + en + 2]) << 16
                | Int(b[b.startIndex + en + 3]) << 24
        }
        let cola = Int(min(tamano, UInt64(22 + 65535)))
        guard let fin = leer(tamano - UInt64(cola), cola)
        else { return ([:], false) }
        var eocd: Int?
        var cursor = cola - 22
        while cursor >= 0 {
            if u32(fin, cursor) == 0x0605_4B50,
               cursor + 22 + u16(fin, cursor + 20) == cola {
                eocd = cursor
                break
            }
            cursor -= 1
        }
        guard let eocd else { return ([:], false) }
        let entradas = u16(fin, eocd + 10)
        let centralBytes = u32(fin, eocd + 12)
        let centralEn = u32(fin, eocd + 16)
        guard entradas <= 200_000,
              u16(fin, eocd + 4) == 0, u16(fin, eocd + 6) == 0,
              u16(fin, eocd + 8) == entradas,
              centralBytes <= 64 << 20,
              UInt64(centralEn + centralBytes)
                  == tamano - UInt64(cola) + UInt64(eocd),
              let central = leer(UInt64(centralEn), centralBytes)
        else { return ([:], false) }
        struct Pedida {
            let metodo: Int
            let crc: UInt32
            let comprimido: Int
            let descomprimido: Int
            let desplazamiento: Int
            let banderas: Int
        }
        var pedidas: [(nombre: String, pedida: Pedida)] = []
        var en = 0
        for _ in 0..<entradas {
            guard en + 46 <= central.count,
                  u32(central, en) == 0x0201_4B50
            else { return ([:], false) }
            let largoNombre = u16(central, en + 28)
            let largoExtra = u16(central, en + 30)
            let largoComentario = u16(central, en + 32)
            guard largoNombre <= 1024,
                  en + 46 + largoNombre + largoExtra
                      + largoComentario <= central.count
            else { return ([:], false) }
            if let nombre = String(
                bytes: central[(central.startIndex + en + 46)
                    ..<(central.startIndex + en + 46
                        + largoNombre)],
                encoding: .utf8),
               nombres.contains(nombre) {
                pedidas.append((nombre, Pedida(
                    metodo: u16(central, en + 10),
                    crc: UInt32(u32(central, en + 16)),
                    comprimido: u32(central, en + 20),
                    descomprimido: u32(central, en + 24),
                    desplazamiento: u32(central, en + 42),
                    banderas: u16(central, en + 8))))
            }
            en += 46 + largoNombre + largoExtra + largoComentario
        }
        guard en == centralBytes else { return ([:], false) }
        var salida: [String: [Data]] = [:]
        // Cuenta lo intentado, no solo lo que pasó el
        // CRC: 200.000 variantes del mismo nombre
        // apuntando al mismo deflate de 1 MiB con el CRC
        // malo inflaban 200 GiB al registrar sin acercarse
        // al tope, porque el contador solo subía al pasar
        // (r62). El zip artesanal pesa unos 12 MiB.
        var bytesIntentados = 0
        var incompleto = false
        for (nombre, pedida) in pedidas {
            // Cifrada, método que no se lee, o tamaños
            // fuera del tope (el comprimido de un
            // deflate legítimo de ≤1 MiB no pasa del
            // tope más un margen pequeño): no dice nada.
            guard pedida.banderas & 0x01 == 0,
                  pedida.metodo == 0 || pedida.metodo == 8,
                  pedida.descomprimido <= maximo,
                  pedida.comprimido <= maximo + (64 << 10),
                  pedida.desplazamiento + 30 <= centralEn
            else { continue }
            // Variante legible que ya no cabe en el
            // total: incompleto, no silencio. El coste
            // es el mayor de comprimido y descomprimido:
            // cobrar solo el descomprimido declarado
            // dejaba 65.535 variantes del mismo nombre
            // (un zip de ~5 MiB, todas al mismo local)
            // declarando 1 byte y trayendo 1 MiB
            // comprimido cada una: se leían e inflaban
            // ~132 GiB en el hilo principal al registrar
            // sin acercarse al tope (r69).
            let coste = max(pedida.comprimido,
                            pedida.descomprimido)
            guard bytesIntentados + coste <= 64 << 20
            else {
                incompleto = true
                continue
            }
            bytesIntentados += coste
            guard let local = leer(
                      UInt64(pedida.desplazamiento), 30),
                  u32(local, 0) == 0x0403_4B50,
                  u16(local, 8) == pedida.metodo,
                  u16(local, 6) & 0x01 == 0
            else { continue }
            let largoNombre = u16(local, 26)
            let largoExtra = u16(local, 28)
            let inicioDatos = pedida.desplazamiento + 30
                + largoNombre + largoExtra
            guard inicioDatos + pedida.comprimido <= centralEn,
                  let nombreLocal = leer(
                      UInt64(pedida.desplazamiento + 30),
                      largoNombre),
                  String(bytes: nombreLocal, encoding: .utf8)
                      == nombre,
                  let crudo = leer(UInt64(inicioDatos),
                                   pedida.comprimido)
            else { continue }
            let contenido: Data?
            if pedida.metodo == 0 {
                contenido = crudo
            } else {
                contenido = try? Inflar.descomprimir(
                    crudo, maximo: maximo)
            }
            guard let contenido,
                  contenido.count == pedida.descomprimido,
                  ZipPnc.crc32(contenido) == pedida.crc
            else { continue }
            salida[nombre, default: []].append(contenido)
        }
        return (salida, incompleto)
    }

    /// Nombres de un zip en disco sin cargarlo: solo la
    /// cola (fin del directorio) y el directorio central
    /// acotado. Cargar el zip entero (hasta 512 MiB, y
    /// otra copia en [UInt8]) solo para listar nombres
    /// mataba la app por memoria al importar un mod
    /// grande, y en el hilo principal. Sin tope de tamaño del zip
    /// (escenificar ya pone el suyo al copiarlo).
    static func nombresEnZip(url: URL) -> [String]? {
        guard let lector = lectorRegular(url),
              let tamano = try? lector.seekToEnd(), tamano >= 22
        else { return nil }
        defer { try? lector.close() }
        // Data tal cual, sin copiar a [UInt8]
        // (r95): el central puede pesar 64 MiB
        // y se duplicaba entero al listar o
        // juzgar un mod.
        func leer(_ desde: UInt64, _ cuanto: Int) -> Data? {
            guard cuanto >= 0, cuanto <= 64 << 20,
                  (try? lector.seek(toOffset: desde)) != nil,
                  let datos = try? lector.read(upToCount: cuanto),
                  datos.count == cuanto else { return nil }
            return datos
        }
        func u16(_ b: Data, _ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
        }
        func u32(_ b: Data, _ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
                | Int(b[b.startIndex + en + 2]) << 16
                | Int(b[b.startIndex + en + 3]) << 24
        }
        let cola = Int(min(tamano, UInt64(22 + 65535)))
        guard let fin = leer(tamano - UInt64(cola), cola)
        else { return nil }
        var eocd: Int?
        var cursor = cola - 22
        while cursor >= 0 {
            if u32(fin, cursor) == 0x0605_4B50,
               cursor + 22 + u16(fin, cursor + 20) == cola {
                eocd = cursor
                break
            }
            cursor -= 1
        }
        guard let eocd else { return nil }
        let entradas = u16(fin, eocd + 10)
        let centralBytes = u32(fin, eocd + 12)
        let centralEn = u32(fin, eocd + 16)
        // El central tiene que acabar donde empieza el
        // fin, sin multidisco ni ZIP64: un zip a medias o
        // con el central apuntando a los datos daba nombres
        // inventados que la disposición anunciaba como mod.
        // Y se lee de una vez, acotado: cabecera y nombre
        // por seek eran 400.000 lecturas para un mod de
        // 200.000 archivos, en el hilo principal.
        guard entradas <= 200_000,
              u16(fin, eocd + 4) == 0, u16(fin, eocd + 6) == 0,
              u16(fin, eocd + 8) == entradas,
              centralBytes <= 64 << 20,
              UInt64(centralEn + centralBytes)
                  == tamano - UInt64(cola) + UInt64(eocd),
              let central = leer(UInt64(centralEn), centralBytes)
        else { return nil }
        var nombres: [String] = []
        nombres.reserveCapacity(entradas)
        var bytesNombres = 0
        var en = 0
        for _ in 0..<entradas {
            guard en + 46 <= central.count,
                  u32(central, en) == 0x0201_4B50
            else { return nil }
            let largoNombre = u16(central, en + 28)
            let largoExtra = u16(central, en + 30)
            let largoComentario = u16(central, en + 32)
            bytesNombres += largoNombre
            guard largoNombre <= 1024,
                  bytesNombres <= 32 << 20,
                  en + 46 + largoNombre + largoExtra
                      + largoComentario <= central.count,
                  let nombre = String(
                      bytes: central[
                          (central.startIndex + en + 46)
                          ..<(central.startIndex + en + 46
                              + largoNombre)],
                      encoding: .utf8)
            else { return nil }
            nombres.append(nombre)
            en += 46 + largoNombre + largoExtra + largoComentario
        }
        guard en == centralBytes else { return nil }
        return nombres
    }

    /// ¿El zip descomprime como mucho `maximo` bytes en
    /// total, según su directorio central? Se mira ANTES de
    /// `ZipPnc.leer`, que infla cada entrada en memoria sin
    /// tope total (una entrada puede inflar 96 MiB y hay
    /// hasta 1025): un zip bomba de pocos MiB mataba la app
    /// en LiveContainer al importar Miis, un mod, una
    /// partida o un companion. Sin directorio central
    /// legible, tamaños ZIP64 o más entradas de las que el
    /// lector acepta, no vale.
    static func totalDescomprimidoEnZip(
        _ datos: Data, maximo: Int,
        maximoEntradas: Int = 1025) -> Bool {
        // Sin copiar a [UInt8] (r95): el zip
        // puede pesar 512 MiB y se duplicaba
        // entero solo para mirar su central,
        // antes de inflarlo en ZipPnc.leer.
        // Data se indexa desde su startIndex,
        // que en una porción no es cero.
        let b = datos
        func u16(_ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
        }
        func u32(_ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
                | Int(b[b.startIndex + en + 2]) << 16
                | Int(b[b.startIndex + en + 3]) << 24
        }
        guard b.count >= 22 else { return false }
        var fin: Int?
        var cursor = b.count - 22
        let desde = max(0, b.count - 22 - 65535)
        while cursor >= desde {
            // El fin de verdad cierra el archivo (su
            // comentario llega justo al final): una firma
            // dentro del comentario no es el fin.
            if u32(cursor) == 0x0605_4B50,
               cursor + 22 + u16(cursor + 20) == b.count {
                fin = cursor
                break
            }
            cursor -= 1
        }
        guard let fin else { return false }
        let entradas = u16(fin + 10)
        // Sin multidisco ni ZIP64 en el fin: el lector no los
        // lee y aceptarlos aquí dejaba pasar lo que luego
        // inflaba por otro camino.
        guard entradas > 0, entradas <= maximoEntradas,
              u16(fin + 4) == 0, u16(fin + 6) == 0,
              u16(fin + 8) == entradas,
              u32(fin + 12) != 0xFFFF_FFFF,
              u32(fin + 16) != 0xFFFF_FFFF else { return false }
        let centralEn = u32(fin + 16)
        let centralBytes = u32(fin + 12)
        guard centralEn + centralBytes == fin else { return false }
        // El central, entrada a entrada.
        struct Central {
            // Rango del nombre en el central, sin
            // copiarlo (r95): 200.000 nombres se
            // copiaban a arrays retenidos.
            let nombreEn: Int
            let nombreLargo: Int
            let metodo: Int
            let crc: Int
            let comprimido: Int
            let descomprimido: Int
            let desplazamiento: Int
            let banderas: Int
        }
        var centrales: [Central] = []
        var en = centralEn
        var total = 0
        for _ in 0..<entradas {
            guard en + 46 <= fin, u32(en) == 0x0201_4B50
            else { return false }
            let nombreLargo = u16(en + 28)
            let extraLargo = u16(en + 30)
            let comentarioLargo = u16(en + 32)
            guard en + 46 + nombreLargo + extraLargo
                    + comentarioLargo <= fin,
                  u32(en + 20) != 0xFFFF_FFFF,
                  u32(en + 24) != 0xFFFF_FFFF,
                  u32(en + 42) != 0xFFFF_FFFF,
                  u16(en + 34) == 0,
                  // Método que el lector no lee, entrada
                  // cifrada o nombre que no es UTF-8: pasaba
                  // el tope y solo fallaba (o salía con otro
                  // nombre) al inflar/restaurar/extraer.
                  [0, 8].contains(u16(en + 10)),
                  u16(en + 8) & 0x01 == 0,
                  String(bytes: b[
                      (b.startIndex + en + 46)
                      ..<(b.startIndex + en + 46
                          + nombreLargo)],
                      encoding: .utf8) != nil
            else { return false }
            let descomprimido = u32(en + 24)
            total += descomprimido
            guard total <= maximo else { return false }
            centrales.append(Central(
                nombreEn: en + 46,
                nombreLargo: nombreLargo,
                metodo: u16(en + 10), crc: u32(en + 16),
                comprimido: u32(en + 20),
                descomprimido: descomprimido,
                desplazamiento: u32(en + 42),
                banderas: u16(en + 8)))
            en += 46 + nombreLargo + extraLargo + comentarioLargo
        }
        guard en == fin else { return false }
        // Y las cabeceras locales, que son las que el lector
        // sigue de verdad: antes solo se miraba el central y
        // un zip con el central declarando una entrada pequeña
        // y cien locales inflando 96 MiB cada una pasaba el
        // tope y mataba la app al leerlo. Cada local tiene
        // que ser la entrada del central que dice, en orden,
        // sin huecos ni entradas de más antes del central.
        var cursor = 0
        // El central no tiene por qué venir en orden de
        // archivo; las locales sí van una tras otra.
        // En sitio, sin copia ordenada (r95).
        centrales.sort {
            $0.desplazamiento < $1.desplazamiento
        }
        for central in centrales {
            guard cursor == central.desplazamiento,
                  cursor + 30 <= centralEn,
                  u32(cursor) == 0x0403_4B50,
                  (u16(cursor + 6) & 0x08)
                      == (central.banderas & 0x08),
                  u16(cursor + 6) & 0x01 == 0,
                  u16(cursor + 8) == central.metodo
            else { return false }
            let nombreLargo = u16(cursor + 26)
            let extraLargo = u16(cursor + 28)
            let inicioDatos = cursor + 30 + nombreLargo + extraLargo
            guard inicioDatos <= centralEn,
                  nombreLargo == central.nombreLargo,
                  b[(b.startIndex + cursor + 30)
                    ..<(b.startIndex + cursor + 30
                        + nombreLargo)]
                      == b[(b.startIndex
                            + central.nombreEn)
                           ..<(b.startIndex
                               + central.nombreEn
                               + nombreLargo)]
            else { return false }
            // Con descriptor (bit 3) los tamaños locales van a
            // cero y mandan los del central; sin él tienen que
            // coincidir con el central.
            if central.banderas & 0x08 == 0 {
                guard u32(cursor + 14) == central.crc,
                      u32(cursor + 18) == central.comprimido,
                      u32(cursor + 22) == central.descomprimido
                else { return false }
            }
            cursor = inicioDatos + central.comprimido
            guard cursor <= centralEn else { return false }
            if central.banderas & 0x08 != 0 {
                if cursor + 4 <= centralEn,
                   u32(cursor) == 0x0807_4B50 {
                    cursor += 4
                }
                guard cursor + 12 <= centralEn,
                      u32(cursor) == central.crc,
                      u32(cursor + 4) == central.comprimido,
                      u32(cursor + 8) == central.descomprimido
                else { return false }
                cursor += 12
            }
        }
        guard cursor == centralEn else { return false }
        return true
    }
}
