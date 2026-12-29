import Darwin
import Foundation

/// Puente Swift <-> verificador Rust de kits `.pnk`
/// (`engine/kits/include/PeanutsKits.h`, fork sin JNI del
/// `android-pack-jni` del original sobre los crates `pnk`).
///
/// Veraz por construcción: los símbolos `pnk_*` se buscan en runtime
/// (`dlsym`), así la app compila y corre igual antes y después de que CI
/// enlace `libpeanuts_kits.a` en PeanutsMotor (engine/kits/CI.md). Si la
/// librería aún no está enlazada, cada llamada devuelve
/// `{"ok":false,"code":"no_enlazado",…}` en español; nunca finge que un
/// kit se verificó o se instaló. Cuando la `.a` entre con `-force_load`,
/// este mismo código llama al verificador real sin cambiar una línea.
///
/// Reglas del original: un kit es solo datos, nunca código; nada se
/// descarga aquí (cada función trabaja sobre archivos locales que el
/// jugador ya permitió bajar o importó a mano); un kit sin firmar solo se
/// instala con el «sí» explícito del jugador en su ficha.
enum KitsPnk {
    struct Resultado {
        /// El JSON tal cual lo responde el verificador (o el error
        /// `no_enlazado` de esta capa).
        let json: String

        var esCorrecto: Bool {
            guard let datos = json.data(using: .utf8),
                  let objeto = try? JSONSerialization.jsonObject(with: datos),
                  let diccionario = objeto as? [String: Any] else { return false }
            return KitsPnk.esBoolJSON(diccionario["ok"], true)
        }

        /// Por el campo `code`, no por subcadena: un error
        /// que menciona «no_enlazado» en su texto contaba
        /// como verificador ausente y la confianza guardada
        /// no se exigía al encolar el kit local.
        var noEnlazado: Bool {
            guard let datos = json.data(using: .utf8),
                  let objeto = try? JSONSerialization.jsonObject(with: datos),
                  let diccionario = objeto as? [String: Any] else { return false }
            return diccionario["code"] as? String == "no_enlazado"
        }

        /// El `error` del JSON, si lo trae, para decirlo tal cual.
        var errorTexto: String? {
            guard let datos = json.data(using: .utf8),
                  let objeto = try? JSONSerialization.jsonObject(with: datos),
                  let diccionario = objeto as? [String: Any],
                  let error = diccionario["error"] as? String,
                  !error.isEmpty else { return nil }
            return KitsPnk.textoFicha(error, maximo: 512)
        }
    }

    /// Texto de ficha saneado y acotado: `textoAcotado` solo
    /// truncaba bytes y un nombre/versión con saltos o bidi
    /// (U+202E…) falsificaba líneas de la ficha y de la
    /// tarjeta de consentimiento, pese al comentario que
    /// decía «saneados, no solo truncados» (r49). Espejo de
    /// `ConstructorJuego.textoSeguro`, que vive en una clase
    /// @MainActor y no se puede llamar desde aquí.
    static func textoFicha(_ texto: String, maximo: Int) -> String {
        var limpio = ""
        for escalar in textoAcotado(texto, maximo: maximo).unicodeScalars {
            if escalar.value < 0x20 || (0x7f...0x9f).contains(escalar.value)
                || (0x200b...0x200f).contains(escalar.value)
                || [0x00ad, 0x180e, 0x2060, 0xfeff].contains(escalar.value)
                || (0x202a...0x202e).contains(escalar.value)
                || (0x2066...0x2069).contains(escalar.value)
                // r50: ALM bidi, invisibles U+2061-2064,
                // formato obsoleto U+206A-206F, tags
                // U+E0001/E0020-E007F y demás invisibles
                // que escapaban a la lista común.
                || (0x180b...0x180d).contains(escalar.value)
                || (0x2061...0x2064).contains(escalar.value)
                || (0x206a...0x206f).contains(escalar.value)
                || (0xfff9...0xfffb).contains(escalar.value)
                || (0xe0020...0xe007f).contains(escalar.value)
                || [0x034f, 0x061c, 0x115f, 0x1160, 0x17b4,
                    0x17b5, 0x3164, 0xffa0, 0xe0001]
                    .contains(escalar.value)
                || escalar.value == 0x2028 || escalar.value == 0x2029 {
                limpio.unicodeScalars.append(Unicode.Scalar(UInt8(0x20)))
            } else {
                limpio.unicodeScalars.append(escalar)
            }
        }
        return limpio
    }

    /// Bool de un JSON sin que un número se lea como bool:
    /// `NSNumber(1) as? Bool` es true por bridging, y un
    /// `ok: 1` del verificador contaba como correcto aquí
    /// mientras el packer exige `ok is True` exacto.
    static func esBoolJSON(_ valor: Any?, _ esperado: Bool) -> Bool {
        guard let numero = valor as? NSNumber,
              String(cString: numero.objCType) == "c" else {
            return false
        }
        return numero.boolValue == esperado
    }

    /// Entero de un JSON sin que un booleano se lea como
    /// número: `false` como tier_level valía 0 (oficial) y
    /// un kit sin firmar se instalaba sin el sí del jugador.
    static func enteroJSON(_ valor: Any?) -> Int64? {
        // Ni bool ("c") ni double/float ("d"/"f"): un
        // tier_level 0.0 concedía oficial aquí y el packer
        // (type int exacto) lo leía tier 2; el JSON del
        // verificador trae enteros de verdad.
        guard let numero = valor as? NSNumber,
              !["c", "d", "f"].contains(
                  String(cString: numero.objCType)) else {
            return nil
        }
        let doble = numero.doubleValue
        guard doble.isFinite,
              doble == doble.rounded(),
              doble >= -9_007_199_254_740_992,
              doble <= 9_007_199_254_740_992 else { return nil }
        return Int64(doble)
    }

    /// La ficha de un kit ya leída por el verificador (`pnk_verificar`),
    /// con los campos que la instalación necesita decidir: de qué juego
    /// es, su nivel de confianza y lo que pide y esta app no tiene.
    struct Verificacion {
        let correcto: Bool
        let titleID: String
        let nombre: String
        let version: String
        /// 0 oficial, 1 creador de confianza, 2 local o sin firmar.
        /// Ante la duda, 2: el nivel que pide el sí del jugador.
        let nivelConfianza: Int
        let faltan: [String]
        let error: String?
    }

    /// Nivel de confianza de un texto/número del verificador o del
    /// feed (`tier`/`tier_level` del original): `official` 0,
    /// `trusted_creator`/`trusted` 1, cualquier otra cosa 2.
    static func nivelConfianza(texto: String?, nivel: Int?) -> Int {
        // Solo espacio/tab, espejo exacto del packer: con
        // .whitespaces un NBSP concedía aquí y no allí.
        let limpio = texto?.trimmingCharacters(
            in: CharacterSet(charactersIn: " \t")).lowercased()
        let porTexto: Int
        switch limpio {
        case "official", "tier0": porTexto = 0
        case "trusted_creator", "trusted", "tier1": porTexto = 1
        default: porTexto = 2
        }
        guard let nivel, (0...2).contains(nivel) else {
            return porTexto
        }
        // Si texto y número discrepan manda el peor: un
        // «unsigned» con tier_level 0 se instalaba como
        // oficial sin el sí del jugador.
        return (limpio?.isEmpty ?? true) ? nivel
            : max(nivel, porTexto)
    }

    private typealias FnVersion = @convention(c) () -> UnsafePointer<CChar>?
    private typealias FnJson = @convention(c) () -> UnsafeMutablePointer<CChar>?
    private typealias FnJson1 = @convention(c) (UnsafePointer<CChar>?)
        -> UnsafeMutablePointer<CChar>?
    private typealias FnJson2 = @convention(c) (UnsafePointer<CChar>?,
                                                UnsafePointer<CChar>?)
        -> UnsafeMutablePointer<CChar>?
    private typealias FnInstalar = @convention(c) (UnsafePointer<CChar>?,
                                                   UnsafePointer<CChar>?,
                                                   Int32)
        -> UnsafeMutablePointer<CChar>?
    private typealias FnConfianza = @convention(c) (UnsafePointer<UInt8>?, Int,
                                                    UnsafePointer<UInt8>?, Int,
                                                    UnsafePointer<UInt8>?, Int,
                                                    Int64, Int64)
        -> UnsafeMutablePointer<CChar>?
    private typealias FnFeed = @convention(c) (UnsafePointer<CChar>?,
                                               UnsafePointer<CChar>?,
                                               UnsafePointer<CChar>?,
                                               UnsafePointer<CChar>?)
        -> UnsafeMutablePointer<CChar>?
    private typealias FnLiberar = @convention(c) (UnsafeMutablePointer<CChar>?) -> Void

    private static let argumentoInvalido = Resultado(
        json: "{\"ok\":false,\"code\":\"argumento_invalido\","
            + "\"error\":\"La ruta o el texto trae un carácter NUL y no se usa.\"}"
    )

    /// withCString truncaría en el NUL en silencio y se
    /// verificaría/instalaría otra ruta de la mostrada.
    private static func sinNUL(_ textos: String...) -> Bool {
        textos.allSatisfy { !$0.contains("\0") }
    }

    private static let noEnlazado = Resultado(
        json: "{\"ok\":false,\"code\":\"no_enlazado\","
            + "\"error\":\"El verificador de kits .pnk aún no está enlazado en esta compilación.\"}"
    )

    /// ¿Está `libpeanuts_kits.a` enlazada en esta compilación?
    static var enlazado: Bool { simbolo("pnk_version", como: FnVersion.self) != nil }

    /// Versión de la librería de kits, o nil si aún no está enlazada.
    static var version: String? {
        guard let funcion = simbolo("pnk_version", como: FnVersion.self),
              let texto = funcion() else { return nil }
        // Acotada como recoger: String(cString:) escaneaba
        // sin tope una respuesta desbocada o sin NUL.
        let longitud = strnlen(texto, 257)
        guard longitud <= 256 else { return nil }
        let bytes = UnsafeBufferPointer(
            start: UnsafeRawPointer(texto)
                .assumingMemoryBound(to: UInt8.self),
            count: longitud)
        return String(bytes: bytes, encoding: .utf8)
    }

    /// Qué declara esta app: versión, baselines y FEATURES iOS (Metal y
    /// panel companion; sin Vulkan/Turnip/LSFG ni segunda pantalla).
    static func caracteristicas() -> Resultado {
        guard let funcion = simbolo("pnk_caracteristicas", como: FnJson.self)
        else { return noEnlazado }
        return recoger(funcion())
    }

    /// Qué es este `.pnk` y si se puede usar, sin instalarlo. Incluye
    /// `missing`: lo que el kit pide y esta app no tiene.
    static func verificar(ruta: String) -> Resultado {
        guard sinNUL(ruta) else { return argumentoInvalido }
        guard let funcion = simbolo("pnk_verificar", como: FnJson1.self)
        else { return noEnlazado }
        return conCerrojoConfianza {
            ruta.withCString { recoger(funcion($0)) }
        }
    }

    /// La ficha del kit ya interpretada: `verificar` + parseo de
    /// `title_id`/`version`/`tier`/`missing`. Si el verificador no
    /// está enlazado o responde mal, `correcto` es false y `error`
    /// dice por qué; nunca se finge un nivel firmado.
    static func verificarDetallado(ruta: String) -> Verificacion {
        let resultado = verificar(ruta: ruta)
        guard let datos = resultado.json.data(using: .utf8),
              let objeto = try? JSONSerialization.jsonObject(with: datos),
              let diccionario = objeto as? [String: Any] else {
            return Verificacion(
                correcto: false, titleID: "", nombre: "", version: "",
                nivelConfianza: 2, faltan: [],
                error: "El verificador de kits no devolvió un resultado legible.")
        }
        // Campos del verificador con tope: una lista
        // «missing» de cien mil filas o un nombre de MiB
        // congelaban la ficha al pintarla.
        let faltan: [String]
        if let lista = diccionario["missing"] as? [Any] {
            faltan = lista.prefix(64).map { elemento in
                // Sin describir objetos enteros: un elemento
                // anidado enorme se construía entero para
                // quedarse con 256 caracteres.
                if let texto = elemento as? String {
                    return textoFicha(texto, maximo: 256)
                }
                if let numero = enteroJSON(elemento) {
                    return String(numero)
                }
                return "elemento no legible"
            }
        } else if let texto = diccionario["missing"] as? String,
                  !texto.isEmpty {
            faltan = [textoFicha(texto, maximo: 256)]
        } else {
            // Ausente o de otro tipo (0, {}, "") no es «no
            // falta nada», espejo del packer (missing == []):
            // el verificador siempre emite la lista, y sin
            // ella el kit se encolaba/instalaba como completo.
            faltan = ["respuesta del verificador sin missing"]
        }
        let titleFicha = diccionario["title_id"] as? String ?? ""
        return Verificacion(
            // Title de verdad: una ficha ok con title_id
            // basura contaba como correcta hasta compararla.
            correcto: esBoolJSON(diccionario["ok"], true)
                && diccionario["missing"] is [Any]
                && titleFicha.count == 16
                && titleFicha.allSatisfy {
                    $0.isASCII && $0.isHexDigit
                },
            // Saneados, no solo truncados: un nombre con
            // saltos/bidi falsificaba líneas de la ficha.
            titleID: textoFicha(
                diccionario["title_id"] as? String ?? "",
                maximo: 64),
            nombre: textoFicha(
                diccionario["name"] as? String ?? "",
                maximo: 128),
            // 128, no 64: la selección entre kits compara
            // esta versión y truncarla a 64 invertía el orden
            // de núcleos enormes que el packer sí admite
            // (hasta 80: 1 seguido de 70 ceros perdía contra
            // 65 nueves ya truncados). Más de 80 cuenta como
            // no-versión en versionMayor, como en el packer.
            version: textoFicha(
                diccionario["version"] as? String
                ?? diccionario["kit_version"] as? String ?? "",
                maximo: 128),
            nivelConfianza: nivelConfianza(
                texto: diccionario["tier"] as? String,
                nivel: enteroJSON(diccionario["tier_level"])
                    .map { Int(clamping: $0) }),
            faltan: faltan,
            error: resultado.errorTexto)
    }

    /// Cerrojo de la confianza global del verificador: aplicar
    /// delegaciones/revocaciones (`fijarConfianza`) y juzgar un
    /// kit (`verificar`/`instalar`/`verificarFeed`/`diferencia`)
    /// son dos llamadas y entre medias una sincronización del
    /// feed podía fijar delegaciones aún sin aceptar (o quitar
    /// una revocación) y el kit se juzgaba con esa confianza a
    /// medias. Cada llamada suelta toma el cerrojo, y quien
    /// aplica y juzga en secuencia (ConstructorJuego al elegir
    /// el kit local) lo mantiene durante las dos: recursivo,
    /// porque las llamadas de dentro lo vuelven a tomar. El
    /// cerrojo propio de FeedKits sigue protegiendo sus
    /// secciones entre sí; este es el que comparte con los
    /// llamadores de fuera de ese archivo.
    static let cerrojoConfianza = NSRecursiveLock()

    /// Ejecuta `cuerpo` con el cerrojo de confianza tomado.
    static func conCerrojoConfianza<T>(
        _ cuerpo: () throws -> T
    ) rethrows -> T {
        cerrojoConfianza.lock()
        defer { cerrojoConfianza.unlock() }
        return try cuerpo()
    }

    /// Comprueba y desempaqueta el kit en `destino`.
    /// `permitirSinFirmar` solo puede ser true tras el «sí» explícito del
    /// jugador a un kit tier 2 en su ficha; el sí es para datos, nunca
    /// para código. La ruta ya está en local: esto no descarga nada.
    static func instalar(ruta: String,
                         destino: String,
                         permitirSinFirmar: Bool) -> Resultado {
        guard sinNUL(ruta, destino) else { return argumentoInvalido }
        guard let funcion = simbolo("pnk_instalar", como: FnInstalar.self)
        else { return noEnlazado }
        return conCerrojoConfianza {
            ruta.withCString { rutaC in
                destino.withCString { destinoC in
                    recoger(funcion(rutaC, destinoC,
                                    permitirSinFirmar ? 1 : 0))
                }
            }
        }
    }

    /// Compila el `profile/runtime.toml` de un kit a `profile.bin`.
    static func compilarPerfil(runtimeToml: String, salida: String) -> Resultado {
        guard let funcion = simbolo("pnk_compilar_perfil", como: FnJson2.self)
        else { return noEnlazado }
        return conDosCadenas(runtimeToml, salida, funcion)
    }

    /// Qué pasos de build pediría este kit sobre el pack ya desempaquetado.
    static func diferencia(ruta: String, packActual: String) -> Resultado {
        guard let funcion = simbolo("pnk_diferencia", como: FnJson2.self)
        else { return noEnlazado }
        return conCerrojoConfianza {
            conDosCadenas(ruta, packActual, funcion)
        }
    }

    /// Un kit zip viejo ya desempaquetado -> `.pnk` sin firmar, en el
    /// propio iPhone.
    static func desdeCarpeta(directorio: String, salida: String) -> Resultado {
        guard let funcion = simbolo("pnk_desde_carpeta", como: FnJson2.self)
        else { return noEnlazado }
        return conDosCadenas(directorio, salida, funcion)
    }

    /// Carga claves raíz y documentos firmados de delegaciones y
    /// revocaciones. Sin esto todo kit es tier 2 y pide el «sí» del
    /// jugador, como en el original.
    static func fijarConfianza(clavesRaiz: Data?,
                               delegaciones: Data?,
                               revocaciones: Data?,
                               minSerialDelegaciones: Int64 = 0,
                               minSerialRevocaciones: Int64 = 0) -> Resultado {
        guard let funcion = simbolo("pnk_fijar_confianza", como: FnConfianza.self)
        else { return noEnlazado }
        return conCerrojoConfianza {
            conBytes(clavesRaiz) { raiz, raizLen in
                conBytes(delegaciones) { del, delLen in
                    conBytes(revocaciones) { rev, revLen in
                        recoger(funcion(
                            raiz, raizLen, del, delLen, rev, revLen,
                            minSerialDelegaciones,
                            minSerialRevocaciones))
                    }
                }
            }
        }
    }

    /// Verifica la firma del feed ya descargado con permiso del jugador y
    /// lo filtra contra las FEATURES iOS. Esto no descarga nada: el JSON
    /// lo trae la app solo si el jugador permitió el feed.
    static func verificarFeed(feedJson: String,
                              firmaHex: String,
                              clavePublicaHex: String,
                              instaladosJson: String) -> Resultado {
        guard sinNUL(feedJson, firmaHex, clavePublicaHex,
                     instaladosJson) else { return argumentoInvalido }
        guard let funcion = simbolo("pnk_verificar_feed", como: FnFeed.self)
        else { return noEnlazado }
        return conCerrojoConfianza {
            feedJson.withCString { feed in
                firmaHex.withCString { firma in
                    clavePublicaHex.withCString { clave in
                        instaladosJson.withCString { instalados in
                            // El feed filtrado sí puede ser grande.
                            recoger(funcion(feed, firma, clave,
                                            instalados),
                                    limite: 32 << 20)
                        }
                    }
                }
            }
        }
    }

    /// La GPU Apple y Metal bajo los nombres de los informes de prueba.
    static func gpuMetal(nombre: String) -> Resultado {
        guard sinNUL(nombre) else { return argumentoInvalido }
        guard let funcion = simbolo("pnk_gpu_metal", como: FnJson1.self)
        else { return noEnlazado }
        return nombre.withCString { recoger(funcion($0)) }
    }

    // MARK: - Runtime

    /// Handle del proceso, abierto una vez: dlopen en cada
    /// llamada filtraba una referencia por verificación.
    nonisolated(unsafe) private static let proceso:
        UnsafeMutableRawPointer? = dlopen(nil, RTLD_NOW)

    private static func simbolo<T>(_ nombre: String, como tipo: T.Type) -> T? {
        guard let proceso,
              let direccion = dlsym(proceso, nombre) else { return nil }
        return unsafeBitCast(direccion, to: tipo)
    }

    /// Copia el JSON devuelto y lo libera con `pnk_liberar` de la propia
    /// librería. Un puntero nulo es un error, no un «ok» vacío.
    private static func recoger(_ puntero: UnsafeMutablePointer<CChar>?,
                                limite: Int = 8 << 20) -> Resultado {
        guard let puntero else {
            return Resultado(
                json: "{\"ok\":false,\"code\":\"sin_respuesta\","
                    + "\"error\":\"El verificador de kits no devolvió respuesta.\"}"
            )
        }
        // strnlen acotado antes de copiar: String(cString:)
        // escaneaba y copiaba entera una respuesta desbocada
        // o sin NUL antes de poder rechazarla por el tope.
        // 8 MiB por defecto: una respuesta de 32 MiB se
        // parseaba entera varias veces en el hilo principal
        // (esCorrecto/noEnlazado/errorTexto) para una ficha.
        let longitud = strnlen(puntero, limite + 1)
        guard longitud <= limite else {
            simbolo("pnk_liberar", como: FnLiberar.self)?(puntero)
            return Resultado(
                json: "{\"ok\":false,\"code\":\"respuesta_enorme\","
                    + "\"error\":\"El verificador de kits devolvió "
                    + "una respuesta demasiado grande.\"}")
        }
        let bytes = UnsafeBufferPointer(
            start: UnsafeRawPointer(puntero)
                .assumingMemoryBound(to: UInt8.self),
            count: longitud)
        let json = String(bytes: bytes, encoding: .utf8)
        simbolo("pnk_liberar", como: FnLiberar.self)?(puntero)
        guard let json else {
            return Resultado(
                json: "{\"ok\":false,\"code\":\"respuesta_invalida\","
                    + "\"error\":\"El verificador de kits devolvió "
                    + "una respuesta que no es texto UTF-8.\"}")
        }
        return Resultado(json: json)
    }

    private static func conDosCadenas(_ una: String,
                                      _ otra: String,
                                      _ funcion: FnJson2) -> Resultado {
        guard sinNUL(una, otra) else { return argumentoInvalido }
        return una.withCString { unaC in
            otra.withCString { otraC in recoger(funcion(unaC, otraC)) }
        }
    }

    private static func conBytes<T>(_ datos: Data?,
                                    _ cuerpo: (UnsafePointer<UInt8>?, Int) -> T) -> T {
        guard let datos else { return cuerpo(nil, 0) }
        // Un Data vacío no es «sin documento» (r45): nil+0 en
        // Rust es ausente (limpia la confianza / omite el
        // documento), así que un archivo de confianza truncado
        // a cero bytes limpiaba la raíz en silencio en vez de
        // dar error. Puntero válido con longitud 0 = documento
        // presente y vacío, y Rust lo rechaza al parsear.
        if datos.isEmpty {
            var vacio: UInt8 = 0
            return withUnsafePointer(to: &vacio) { cuerpo($0, 0) }
        }
        return datos.withUnsafeBytes { buffer in
            cuerpo(buffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                   buffer.count)
        }
    }
}
