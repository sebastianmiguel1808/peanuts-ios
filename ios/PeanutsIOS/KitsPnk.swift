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
            return diccionario["ok"] as? Bool == true
        }

        var noEnlazado: Bool { json.contains("\"no_enlazado\"") }

        /// El `error` del JSON, si lo trae, para decirlo tal cual.
        var errorTexto: String? {
            guard let datos = json.data(using: .utf8),
                  let objeto = try? JSONSerialization.jsonObject(with: datos),
                  let diccionario = objeto as? [String: Any],
                  let error = diccionario["error"] as? String,
                  !error.isEmpty else { return nil }
            return error
        }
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
        if let nivel, (0...2).contains(nivel) { return nivel }
        switch texto?.trimmingCharacters(in: .whitespaces).lowercased() {
        case "official", "tier0": return 0
        case "trusted_creator", "trusted", "tier1": return 1
        default: return 2
        }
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
        return String(cString: texto)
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
        guard let funcion = simbolo("pnk_verificar", como: FnJson1.self)
        else { return noEnlazado }
        return ruta.withCString { recoger(funcion($0)) }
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
        let faltan: [String]
        if let lista = diccionario["missing"] as? [Any] {
            faltan = lista.map { String(describing: $0) }
        } else if let texto = diccionario["missing"] as? String,
                  !texto.isEmpty {
            faltan = [texto]
        } else {
            faltan = []
        }
        return Verificacion(
            correcto: diccionario["ok"] as? Bool == true,
            titleID: diccionario["title_id"] as? String ?? "",
            nombre: diccionario["name"] as? String ?? "",
            version: diccionario["version"] as? String
                ?? diccionario["kit_version"] as? String ?? "",
            nivelConfianza: nivelConfianza(
                texto: diccionario["tier"] as? String,
                nivel: (diccionario["tier_level"] as? NSNumber)?.intValue),
            faltan: faltan,
            error: resultado.errorTexto)
    }

    /// Comprueba y desempaqueta el kit en `destino`.
    /// `permitirSinFirmar` solo puede ser true tras el «sí» explícito del
    /// jugador a un kit tier 2 en su ficha; el sí es para datos, nunca
    /// para código. La ruta ya está en local: esto no descarga nada.
    static func instalar(ruta: String,
                         destino: String,
                         permitirSinFirmar: Bool) -> Resultado {
        guard let funcion = simbolo("pnk_instalar", como: FnInstalar.self)
        else { return noEnlazado }
        return ruta.withCString { rutaC in
            destino.withCString { destinoC in
                recoger(funcion(rutaC, destinoC, permitirSinFirmar ? 1 : 0))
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
        return conDosCadenas(ruta, packActual, funcion)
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
        return conBytes(clavesRaiz) { raiz, raizLen in
            conBytes(delegaciones) { del, delLen in
                conBytes(revocaciones) { rev, revLen in
                    recoger(funcion(raiz, raizLen, del, delLen, rev, revLen,
                                    minSerialDelegaciones, minSerialRevocaciones))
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
        guard let funcion = simbolo("pnk_verificar_feed", como: FnFeed.self)
        else { return noEnlazado }
        return feedJson.withCString { feed in
            firmaHex.withCString { firma in
                clavePublicaHex.withCString { clave in
                    instaladosJson.withCString { instalados in
                        recoger(funcion(feed, firma, clave, instalados))
                    }
                }
            }
        }
    }

    /// La GPU Apple y Metal bajo los nombres de los informes de prueba.
    static func gpuMetal(nombre: String) -> Resultado {
        guard let funcion = simbolo("pnk_gpu_metal", como: FnJson1.self)
        else { return noEnlazado }
        return nombre.withCString { recoger(funcion($0)) }
    }

    // MARK: - Runtime

    private static func simbolo<T>(_ nombre: String, como tipo: T.Type) -> T? {
        guard let proceso = dlopen(nil, RTLD_NOW),
              let direccion = dlsym(proceso, nombre) else { return nil }
        return unsafeBitCast(direccion, to: tipo)
    }

    /// Copia el JSON devuelto y lo libera con `pnk_liberar` de la propia
    /// librería. Un puntero nulo es un error, no un «ok» vacío.
    private static func recoger(_ puntero: UnsafeMutablePointer<CChar>?) -> Resultado {
        guard let puntero else {
            return Resultado(
                json: "{\"ok\":false,\"code\":\"sin_respuesta\","
                    + "\"error\":\"El verificador de kits no devolvió respuesta.\"}"
            )
        }
        let json = String(cString: puntero)
        simbolo("pnk_liberar", como: FnLiberar.self)?(puntero)
        return Resultado(json: json)
    }

    private static func conDosCadenas(_ una: String,
                                      _ otra: String,
                                      _ funcion: FnJson2) -> Resultado {
        una.withCString { unaC in
            otra.withCString { otraC in recoger(funcion(unaC, otraC)) }
        }
    }

    private static func conBytes<T>(_ datos: Data?,
                                    _ cuerpo: (UnsafePointer<UInt8>?, Int) -> T) -> T {
        guard let datos, !datos.isEmpty else { return cuerpo(nil, 0) }
        return datos.withUnsafeBytes { buffer in
            cuerpo(buffer.baseAddress?.assumingMemoryBound(to: UInt8.self),
                   buffer.count)
        }
    }
}
