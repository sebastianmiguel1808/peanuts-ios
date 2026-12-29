import BackgroundTasks
import CryptoKit
import Foundation
import Network

/// Feed de kits `.pnk` firmados, como el original
/// (`dev.peanuts.build.PnkFeedClient` + `KitsAhead`): nada se descarga
/// sin el sí del jugador.
///
/// - Permiso: apagado hasta que el jugador responde en la
///   configuración inicial (paso 5) o en Ajustes › App › Kits de
///   construcción. Un «ahora no» cuenta como no. (El original en
///   compilaciones no-release lo trae encendido hasta responder; esta
///   traducción es la que juega Sebastián, así que nace apagado y se
///   declara.)
/// - Solo HTTPS, también en cada redirección; topes de tamaño del
///   original (feed 16 MiB, firma 4 KiB, delegaciones/revocaciones
///   4 MiB, kit 64 MiB); reintentos 2; anti-rollback por serial y por
///   fecha; la firma la verifica el verificador Rust ya enlazado
///   (`KitsPnk.verificarFeed`) contra las claves raíz del bundle y las
///   delegaciones/revocaciones descargadas.
/// - La comprobación diaria del original (JobScheduler, Wi-Fi salvo
///   «Usar datos móviles») en iOS es un BGAppRefreshTask declarado
///   en Info.plist (`BGTaskSchedulerPermittedIdentifiers` +
///   `UIBackgroundModes: fetch`): se programa solo con el sí del
///   jugador, iOS decide cuándo corre (en LiveContainer puede no
///   correr nunca: por eso también se comprueba al abrir la app si
///   toca, una vez al día) y con «Buscar ahora». Solo se bajan
///   archivos de kit; ningún juego cambia hasta que el jugador lo
///   actualiza o lo construye, y un kit descargado no se instala solo.
enum FeedKits {
    static let urlBasePorDefecto =
        "https://github.com/davdxpx/peanuts-kits/releases/latest/download/"
    static let maxFeed = 16 << 20
    static let maxFirma = 4096
    static let maxConfianza = 4 << 20
    static let maxKit = 64 << 20

    private static let preferencias = UserDefaults.standard
    private enum Clave {
        static let permitido = "pnk_feed.feed_allowed"
        static let respondido = "pnk_feed.feed_prompt_seen"
        static let urlBase = "pnk_feed.feed_base_url"
        static let ultimoSerial = "pnk_feed.last_feed_serial"
        static let ultimaFecha = "pnk_feed.last_generated_at"
        static let ultimaBusqueda = "pnk_feed.last_fetched_ms"
        static let ultimoError = "pnk_feed.last_error"
        static let datosMoviles = "pnk_feed.kits_mobile"
        static let modo = "pnk_feed.kits_ahead"   // mine / all / build
    }

    // MARK: Permiso del jugador

    /// Booleano de verdad, no convertido: `bool(forKey:)`
    /// da true para la cadena «true»/«YES» y para el
    /// número 1, así que una preferencia restaurada o
    /// tocada con otro tipo encendía el permiso sin el
    /// sí del jugador (r83). En el plist el booleano es
    /// un tipo propio y se distingue del entero/cadena.
    private static func boolEstricto(_ clave: String) -> Bool {
        guard let numero = preferencias.object(forKey: clave)
                as? NSNumber,
              ["c", "B"].contains(
                  String(cString: numero.objCType))
        else { return false }
        return numero.boolValue
    }

    /// Cadena de verdad, no convertida: `string(forKey:)`
    /// da el texto de un número guardado («20260101» como
    /// fecha suelo, que no parsea y se saltaba) y una
    /// preferencia restaurada/tocada con otro tipo no es
    /// la que esta app escribió (r84, gemelo del booleano
    /// estricto de r83 en los suelos anti-rollback).
    private static func cadenaEstricta(_ clave: String)
        -> String? {
        preferencias.object(forKey: clave) as? String
    }

    /// Entero de verdad para el serial suelo:
    /// `integer(forKey:)` convierte la cadena «0», el
    /// booleano true (1) y un doble truncado, así que el
    /// suelo anti-rollback caía a casi nada con solo
    /// cambiar el tipo en la preferencia restaurada.
    /// nil si está presente con otro tipo: eso no es
    /// «sin suelo», es un suelo que no se puede juzgar.
    private static func serialGuardado() -> Int64? {
        guard let objeto = preferencias.object(
                forKey: Clave.ultimoSerial) else { return 0 }
        guard let numero = objeto as? NSNumber,
              !["c", "B", "d", "f"].contains(
                  String(cString: numero.objCType))
        else { return nil }
        if String(cString: numero.objCType) == "Q",
           numero.uint64Value > UInt64(Int64.max) {
            return Int64.max
        }
        return numero.int64Value
    }

    /// ¿Puede la app buscar kits nuevos? Solo con el sí del jugador.
    static var permitido: Bool {
        boolEstricto(Clave.permitido)
    }

    /// ¿Ya respondió sí o no (configuración inicial o Ajustes)?
    static var respondido: Bool {
        boolEstricto(Clave.respondido)
    }

    /// La respuesta del jugador, sí o no; queda guardada.
    static func permitir(_ si: Bool) {
        preferencias.set(si, forKey: Clave.permitido)
        preferencias.set(true, forKey: Clave.respondido)
        if si { programarTareaFondo() }
        else { BGTaskScheduler.shared.cancel(
            taskRequestWithIdentifier: identificadorTareaFondo) }
    }

    /// «Ahora no» en el paso 5: cuenta como no, como el original.
    /// Usar datos móviles además de Wi-Fi (apagado por defecto).
    static var datosMoviles: Bool {
        get { boolEstricto(Clave.datosMoviles) }
        set { preferencias.set(newValue, forKey: Clave.datosMoviles) }
    }

    /// Qué kits se guardan por adelantado: «mine» (los de mis juegos),
    /// «all» (todos) o «build» (solo al construir), como el original.
    static var modo: String {
        get {
            let guardado = cadenaEstricta(Clave.modo) ?? "mine"
            return ["mine", "all", "build"].contains(guardado) ? guardado : "mine"
        }
        set { preferencias.set(newValue, forKey: Clave.modo) }
    }

    static var urlBase: String {
        // Y trim() de Java (r59): un U+0001 pegado se
        // guardaba, urlHTTPS lo recortaba al validar y
        // el anfitrión del jugador salía nil de la base
        // cruda, así que su feed privado se rechazaba.
        // Sin copiar megas (r85): una preferencia
        // restaurada enorme se copiaba entera en cada
        // lectura; pasada la longitud que fijarUrlBase
        // admite no es una base suya y manda la oficial,
        // no una truncada a otro destino.
        let cruda = cadenaEstricta(Clave.urlBase) ?? ""
        let guardada = cruda.utf8.count > 2048 ? ""
            : ModKits.recortarJava(
                cruda.trimmingCharacters(
                    in: CharacterSet.whitespacesAndNewlines
                        .union(CharacterSet(
                            charactersIn: "\u{FEFF}"))))
        let base = guardada.isEmpty ? urlBasePorDefecto : guardada
        return base.hasSuffix("/") ? base : base + "/"
    }

    /// Cambia la dirección del feed; solo HTTPS.
    static func fijarUrlBase(_ texto: String) throws {
        // Tope antes de recortar (r91): pegar megas
        // —aunque fuera relleno alrededor de una URL
        // válida— se copiaba y transformaba entero
        // antes del rechazo por longitud, como el
        // getter ya evita con la preferencia guardada.
        guard texto.utf8.count <= 8192 else {
            throw ErrorFeed.mensaje(
                "La dirección del feed es demasiado larga.")
        }
        // Pegada con salto/BOM al final o al principio:
        // la URL no casaba y el feed propio se rechazaba.
        let limpia = ModKits.recortarJava(
            texto.trimmingCharacters(
                in: CharacterSet.whitespacesAndNewlines
                    .union(CharacterSet(
                        charactersIn: "\u{FEFF}"))))
        let base = limpia.isEmpty ? urlBasePorDefecto
            : (limpia.hasSuffix("/") ? limpia : limpia + "/")
        // Sin megas en la preferencia (r85): se leía y
        // copiaba en cada búsqueda.
        guard base.utf8.count <= 2048 else {
            throw ErrorFeed.mensaje(
                "La dirección del feed es demasiado larga.")
        }
        _ = try urlHTTPS(base)
        preferencias.set(base, forKey: Clave.urlBase)
    }

    static var ultimoError: String? {
        // Acotado al enseñar (r85): una preferencia
        // restaurada de megas se pintaba entera.
        let error = textoAcotado(
            cadenaEstricta(Clave.ultimoError) ?? "",
            maximo: 512)
        return error.isEmpty ? nil : error
    }

    static var ultimaBusqueda: Date? {
        // Doble de verdad: double(forKey:) convierte una
        // cadena con un epoch y bloqueaba la comprobación
        // diaria un día sin búsqueda real (r84).
        guard let numero = preferencias.object(
                forKey: Clave.ultimaBusqueda) as? NSNumber,
              !["c", "B"].contains(
                  String(cString: numero.objCType))
        else { return nil }
        let ms = numero.doubleValue
        guard ms.isFinite, ms > 0 else { return nil }
        let fecha = Date(timeIntervalSince1970: ms / 1000)
        // Una fecha futura (reloj adelantado al guardar y
        // corregido después, o preferencia tocada) dejaba
        // la comprobación diaria bloqueada hasta ese día:
        // el intervalo negativo siempre era «< 24 h» y el
        // BGTask se pedía para dentro de meses. Pasada una
        // hora de margen, no cuenta como búsqueda.
        guard fecha <= Date().addingTimeInterval(3600)
        else { return nil }
        return fecha
    }

    // MARK: Lo que el feed dice

    struct Entrada: Identifiable, Equatable, Sendable {
        let titleID: String
        let nombre: String
        let version: String
        let urlDescarga: String
        let sha256: String
        let tamano: Int64
        let usable: Bool
        let versionMinimaApp: String?
        /// Nivel que el feed firmado declara (`tier` del original):
        /// 0 oficial, 1 creador de confianza, 2 sin firmar. Es lo que
        /// el diálogo enseña antes de descargar; el que manda al
        /// instalar es el del verificador sobre el archivo bajado.
        let nivelConfianza: Int
        /// `action` del verificador: install / update / up_to_date /
        /// downgrade_blocked / requires_newer_app / incompatible_epoch.
        let accion: String
        let versionInstalada: String?
        var id: String { titleID }
    }

    struct Instantanea: Sendable {
        let firmaVerificada: Bool
        let canal: String
        let generadoEl: String
        let serial: Int64
        let entradas: [Entrada]
        let error: String?
    }

    /// La última instantánea verificada guardada, sin red.
    /// La firma se reverifica al leerla, como la lista de
    /// mod kits: se confiaba en el «signature_verified»
    /// del eval guardado, así que un feed/eval sustituido
    /// o restaurado de una copia vieja (o la pareja a
    /// medias de un corte entre las escrituras de
    /// guardarCache) salía como verificado y ofrecía
    /// descargar sus kits, y el anti-rollback de serial/
    /// fecha solo corría al bajar, nunca sobre lo
    /// guardado. Sin reverificar, la instantánea se
    /// enseña pero no manda descargar nada.
    private static let cerrojoFirmaGuardada = NSLock()
    private static var selloFirmaVerificada = ""

    static func instantaneaGuardada() -> Instantanea? {
        // Mantenimiento de la caché al abrir Ajustes/kits:
        // la preparación vieja de Application Support y
        // los temporales de instalación abandonados se
        // podan aquí, y la caché del feed queda fuera de
        // la copia (abajo).
        podarTemporalesKits()
        // kits-feed como enlace: podar la preparación
        // vieja borraba dentro de la carpeta apuntada y
        // excluirDeCopia marcaba sus feed.json/.sig/.eval
        // fuera de la copia; la confianza guardada también
        // saldría de ahí. Sin instantánea hasta quitarlo.
        guard !PartidasJuegoView.esEnlace(carpetaCache())
        else { return nil }
        podarPreparacionVieja()
        // feed.json/.sig/.eval son caché regenerable
        // buscando de nuevo (el suelo anti-rollback vive
        // en las preferencias, que sí se copian): fuera
        // de la copia, también los que ya hubiera de
        // antes. Las delegaciones/revocaciones NO: son
        // el suelo de confianza y sin ellas un kit
        // revocado volvería a salir de confianza tras
        // restaurar.
        for nombre in ["feed.json", "feed.json.sig",
                       "feed.eval.json"]
        where !PartidasJuegoView.esEnlace(
            archivoCache(nombre)) {
            // Como enlace, excluirDeCopia marcaba el
            // archivo apuntado fuera de la copia.
            RutasJuego.excluirDeCopia(archivoCache(nombre))
        }
        // Con tope: una caché enorme se cargaba entera en
        // cada apertura de Ajustes/kits.
        guard let eval = archivoCache("feed.eval.json")
                  .datosSiNoPasaDe(maxFeed),
              let feed = archivoCache("feed.json")
                  .datosSiNoPasaDe(maxFeed)
        else { return nil }
        let instantanea = analizar(
            feed: feed, evaluacion: eval,
            serial: serialDe(feed: feed))
        guard instantanea.firmaVerificada,
              rechazoRollback(
                  serial: instantanea.serial,
                  generadoEl: instantanea.generadoEl) == nil,
              firmaGuardadaValida(feed: feed, evaluacion: eval,
                                  instantanea: instantanea)
        else {
            return Instantanea(
                firmaVerificada: false,
                canal: instantanea.canal,
                generadoEl: instantanea.generadoEl,
                serial: instantanea.serial,
                entradas: instantanea.entradas,
                error: instantanea.error
                    ?? "La instantánea guardada del feed ya "
                    + "no se puede reverificar (firma, serial "
                    + "o fecha): busca kits de nuevo.")
        }
        return instantanea
    }

    /// ¿El feed guardado casa con su firma, con la
    /// confianza guardada y con el eval que lo acompaña?
    /// Cacheado por sello con la huella del contenido:
    /// tamaño y fecha no bastan, porque sustituir el
    /// eval (o la firma/confianza) conservándolos
    /// reutilizaba el «válido» de otro contenido.
    private static func firmaGuardadaValida(
        feed: Data, evaluacion: Data,
        instantanea: Instantanea) -> Bool {
        func selloDe(_ nombre: String, maximo: Int) -> String {
            let archivo = archivoCache(nombre)
            let valores = try? archivo
                .resourceValues(forKeys: [
                    .fileSizeKey, .contentModificationDateKey])
            let huella = archivo.datosSiNoPasaDe(maximo)
                .map { sha256Hex($0) } ?? "ilegible"
            return "\(valores?.fileSize ?? -1)\u{1}"
                + "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
                + "\u{1}\(huella)"
        }
        let sello = sha256Hex(feed) + "\u{1}"
            + sha256Hex(evaluacion) + "\u{1}"
            + selloDe("feed.json.sig", maximo: maxFirma)
            + "\u{1}" + selloDe("delegations.toml",
                                maximo: maxConfianza)
            + "\u{1}" + selloDe("revocations.toml",
                                maximo: maxConfianza)
            + "\u{1}\(instantanea.serial)"
            + "\u{1}\(instantanea.generadoEl)"
        cerrojoFirmaGuardada.lock()
        if selloFirmaVerificada == sello {
            cerrojoFirmaGuardada.unlock()
            return true
        }
        cerrojoFirmaGuardada.unlock()
        // El eval tiene que ser de este feed: un corte
        // entre escribir feed/firma y eval dejaba las
        // entradas del anterior con el serial del nuevo.
        func objeto(_ datos: Data) -> [String: Any]? {
            guard jsonAcotado(datos) else { return nil }
            return (try? JSONSerialization.jsonObject(with: datos))
                as? [String: Any]
        }
        guard let objetoFeed = objeto(feed),
              let objetoEval = objeto(evaluacion)
        else { return false }
        if let generadoFeed = textoOpt(objetoFeed["generated_at"]),
           generadoFeed != instantanea.generadoEl {
            return false
        }
        if let serialEval = KitsPnk.enteroJSON(
            objetoEval["serial"])
            ?? KitsPnk.enteroJSON(objetoEval["version"]),
           serialEval != instantanea.serial {
            return false
        }
        guard let firmaCruda = archivoCache("feed.json.sig")
                  .datosSiNoPasaDe(maxFirma),
              let firmaHex = try? normalizarFirma(firmaCruda),
              let feedTexto = String(data: feed,
                                     encoding: .utf8)
        else { return false }
        // Aplicar la guardada y verificar, en la misma
        // sección (KitsPnk.cerrojoConfianza): una
        // sincronización concurrente no puede cambiar
        // la confianza global entre medias.
        let resultado: KitsPnk.Resultado
        do {
            resultado = try { () throws -> KitsPnk.Resultado in
                KitsPnk.cerrojoConfianza.lock()
                defer { KitsPnk.cerrojoConfianza.unlock() }
                let confianza = try aplicarConfianzaGuardada()
                guard confianza.esCorrecto else {
                    throw ErrorFeed.mensaje(
                        confianza.errorTexto
                        ?? "No se pudo aplicar la confianza guardada.")
                }
                return KitsPnk.verificarFeed(
                    feedJson: feedTexto, firmaHex: firmaHex,
                    clavePublicaHex: "", instaladosJson: "[]")
            }()
        } catch { return false }
        guard let datos = resultado.json.data(using: .utf8),
              let objetoResultado = objeto(datos),
              // Booleano exacto, no `as? Bool`: un 1 JSON
              // puentea a true y la reverificación daba
              // por firmado lo que el verificador no
              // firmó (la clase que KitsPnk ya cerró).
              KitsPnk.esBoolJSON(
                  objetoResultado["signature_verified"], true),
              KitsPnk.esBoolJSON(objetoResultado["ok"], true),
              textoOpt(objetoResultado["generated_at"])
                  .map({ $0 == instantanea.generadoEl })
                  ?? true
        else { return false }
        if let serialResultado = KitsPnk.enteroJSON(
                objetoResultado["serial"])
                ?? KitsPnk.enteroJSON(objetoResultado["version"]),
           serialResultado != instantanea.serial {
            return false
        }
        // El eval guardado tiene que decir lo mismo que
        // la reverificación de este feed: serial y fecha
        // iguales no atan las entradas, y un eval
        // sustituido ofrecía otra URL/huella/versión (un
        // kit viejo firmado, por ejemplo) como si el
        // feed firmado lo dijera. Solo difieren acción y
        // versión instalada, que dependen de los
        // instalados con los que se evaluó al guardar.
        let reverificada = analizar(
            feed: feed, evaluacion: datos,
            serial: instantanea.serial)
        func esenciales(_ entradas: [Entrada]) -> [Entrada] {
            entradas.map {
                Entrada(titleID: $0.titleID, nombre: $0.nombre,
                        version: $0.version,
                        urlDescarga: $0.urlDescarga,
                        sha256: $0.sha256, tamano: $0.tamano,
                        usable: $0.usable,
                        versionMinimaApp: $0.versionMinimaApp,
                        nivelConfianza: $0.nivelConfianza,
                        accion: "", versionInstalada: nil)
            }
        }
        guard reverificada.canal == instantanea.canal,
              esenciales(reverificada.entradas)
                == esenciales(instantanea.entradas)
        else { return false }
        cerrojoFirmaGuardada.lock()
        selloFirmaVerificada = sello
        cerrojoFirmaGuardada.unlock()
        return true
    }

    // MARK: Sincronizar (solo con permiso, o a petición expresa)

    /// Busca kits nuevos. Sin permiso no toca la red, salvo que el
    /// jugador lo pida ahora mismo (`aPeticionDelJugador`, el botón
    /// «Buscar ahora» de Ajustes, como `syncFeedManual` del original).
    /// `instaladosJSON` es la lista de kits instalados en el formato
    /// del verificador; vacía si aún no hay ninguno.
    // Una sincronización a la vez: al abrir, BGTask y el
    // botón manual podían solaparse y la vieja terminar
    // después pisando caché/confianza/serial de la nueva.
    private static let cerrojoSincronizar = NSLock()
    private static var sincronizando = false
    private static var kitsDescargando: Set<String> = []
    // La confianza del verificador es estado global
    // (KitsPnk.fijarConfianza): aplicar y juzgar tienen
    // que ir en la misma sección crítica, y esa sección
    // es KitsPnk.cerrojoConfianza, el compartido: con un
    // cerrojo propio de este archivo, un llamador de
    // fuera (aplicarConfianzaGuardada + verificar en
    // otra pantalla, o el constructor eligiendo kit)
    // podía colarse entre aplicar la confianza nueva
    // aquí y verificar el feed, y la sincronización
    // juzgaba con la guardada en vez de la nueva (y al
    // revés: una instalación juzgaba con delegaciones
    // aún sin aceptar que luego se restauraban). Es
    // recursivo: fijarConfianza/verificarFeed/instalar
    // lo vuelven a tomar dentro. Nunca se mantiene a
    // través de una descarga: la sincronización baja
    // todo primero y solo lo toma para aplicar,
    // verificar y guardar o restaurar.

    static func sincronizar(aPeticionDelJugador: Bool = false,
                            instaladosJSON: String = "[]") async -> Instantanea {
        cerrojoSincronizar.lock()
        if sincronizando {
            cerrojoSincronizar.unlock()
            if let guardada = instantaneaGuardada() {
                return Instantanea(
                    firmaVerificada: guardada.firmaVerificada,
                    canal: guardada.canal,
                    generadoEl: guardada.generadoEl,
                    serial: guardada.serial,
                    entradas: guardada.entradas,
                    error: "Ya hay una búsqueda de kits en curso.")
            }
            return Instantanea(
                firmaVerificada: false, canal: "", generadoEl: "",
                serial: 0, entradas: [],
                error: "Ya hay una búsqueda de kits en curso.")
        }
        sincronizando = true
        cerrojoSincronizar.unlock()
        defer {
            cerrojoSincronizar.lock()
            sincronizando = false
            cerrojoSincronizar.unlock()
        }
        return await sincronizarInterno(
            aPeticionDelJugador: aPeticionDelJugador,
            instaladosJSON: instaladosJSON)
    }

    private static func sincronizarInterno(
        aPeticionDelJugador: Bool,
        instaladosJSON: String) async -> Instantanea {
        guard permitido || aPeticionDelJugador else {
            return Instantanea(firmaVerificada: false, canal: "",
                               generadoEl: "", serial: 0, entradas: [],
                               error: "La búsqueda de kits nuevos está apagada.")
        }
        do {
            // Apagar el permiso a mitad detiene lo automático
            // antes de la siguiente descarga y antes de
            // guardar; la petición expresa del jugador sigue.
            func permisoSigue() throws {
                // Cancelada (expiración BGTask o salir de
                // la pantalla) tampoco sigue ni guarda.
                try Task.checkCancellation()
                guard permitido || aPeticionDelJugador else {
                    throw ErrorFeed.mensaje(
                        "La búsqueda de kits nuevos se apagó "
                        + "mientras buscaba: no se ha guardado nada.")
                }
            }
            let base = try urlHTTPS(urlBase)
            // Delegaciones y revocaciones: solo un 404 es
            // «no hay». Otro fallo aborta la búsqueda
            // (abajo): seguir con la confianza guardada
            // evaluaba y guardaba el feed nuevo con las
            // revocaciones viejas —un kit revocado en el
            // servidor salía de confianza y el serial
            // avanzaba— y con delegaciones que el
            // servidor ya hubiera retirado (r61).
            var notaConfianza: String?
            var delegaciones: Data?
            var revocaciones: Data?
            do {
                delegaciones = try await descargarOpcional(
                    base.appendingPathComponent("delegations.toml"),
                    maximo: maxConfianza)
            } catch {
                // Cancelar no es «no se pudieron bajar»:
                // sin esto se pedían también las
                // revocaciones ya cancelado (r72).
                if Task.isCancelled { throw CancellationError() }
                notaConfianza = "No se pudieron bajar las delegaciones: \(texto(error))"
            }
            do {
                revocaciones = try await descargarOpcional(
                    base.appendingPathComponent("revocations.toml"),
                    maximo: maxConfianza)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                let nota = "No se pudieron bajar las revocaciones: \(texto(error))"
                notaConfianza = notaConfianza.map { $0 + "; " + nota } ?? nota
            }
            if let notaConfianza {
                throw ErrorFeed.mensaje(
                    notaConfianza + ": no se ha aceptado "
                    + "esta búsqueda, para no verificar "
                    + "kits con la confianza vieja. Se "
                    + "queda la instantánea anterior.")
            }
            try permisoSigue()
            // El feed y su firma también se bajan ANTES de
            // tocar la confianza global: aplicarla antes de
            // descargar (como se hacía) dejaba las
            // delegaciones aún sin aceptar vigentes durante
            // toda la descarga, y una instalación en otro
            // hilo juzgaba su kit con ellas aunque luego
            // este feed se rechazara.
            let feed = try await descargarConReintentos(
                base.appendingPathComponent("feed.json"), maximo: maxFeed)
            let firmaCruda = try await descargarConReintentos(
                base.appendingPathComponent("feed.json.sig"), maximo: maxFirma)
            let firmaHex = try normalizarFirma(firmaCruda)
            guard let feedTexto = String(data: feed, encoding: .utf8) else {
                throw ErrorFeed.mensaje("El feed no es texto legible.")
            }
            try permisoSigue()
            // Aplicar, verificar y guardar en la misma
            // sección (KitsPnk.cerrojoConfianza), sin
            // descargas
            // dentro: nadie juzga un kit con la confianza
            // a medias de esta búsqueda, y si el feed se
            // rechaza la anterior se restaura antes de
            // soltar el cerrojo.
            return try { () throws -> Instantanea in
                KitsPnk.cerrojoConfianza.lock()
                defer { KitsPnk.cerrojoConfianza.unlock() }
                // Confianza anterior a esta búsqueda: la
                // nueva se aplica en memoria para verificar
                // el feed, pero solo se guarda si el feed
                // pasa (firma y rollback). Si algo falla
                // antes, se reaplica la anterior: sin esto
                // un feed rechazado dejaba la confianza
                // nueva guardada y en memoria, y un kit
                // firmado por un delegado de ese feed
                // rechazado salía de confianza en sesiones
                // siguientes.
                var confianzaAnterior: (Data?, Data?)?
                do {
                    // Siempre, también con 404 o fallo en
                    // los dos documentos: sin aplicar la
                    // guardada, el feed se verificaba con la
                    // confianza que hubiera en memoria (solo
                    // raíces al arrancar) y un kit revocado
                    // en disco salía de confianza en la
                    // instantánea devuelta y en la caché
                    // guardada.
                    // Un 404 («no hay») no borra lo guardado
                    // de antes, tampoco en memoria: aplicar
                    // nil en ese lado limpiaba las
                    // revocaciones vigentes y el feed se
                    // evaluaba sin ellas (un kit revocado
                    // salía de confianza en la lista).
                    // Y si el verificador rechaza los
                    // documentos, no se sigue ni se guardan:
                    // antes el resultado se descartaba y se
                    // verificaba con la confianza anterior
                    // fingiendo la nueva.
                    let guardada = try confianzaGuardada()
                    confianzaAnterior = guardada
                    let aplicada = aplicarConfianza(
                        delegaciones: delegaciones ?? guardada.0,
                        revocaciones: revocaciones ?? guardada.1)
                    guard aplicada.esCorrecto else {
                        throw ErrorFeed.mensaje(
                            "El verificador de kits rechazó las "
                            + "delegaciones/revocaciones del feed: "
                            + (aplicada.errorTexto
                               ?? "no se ha aceptado esta búsqueda."))
                    }
                    // Todavía no se guardan: primero el feed
                    // tiene que pasar su firma y el rollback
                    // (abajo). Guardarlas aquí dejaba la
                    // confianza nueva en disco aunque el feed
                    // luego se rechazara.
                    let resultado = KitsPnk.verificarFeed(
                        feedJson: feedTexto, firmaHex: firmaHex,
                        clavePublicaHex: "",
                        instaladosJson: instaladosJSON)
                    guard let evaluacion = resultado.json
                              .data(using: .utf8),
                          // Como en analizar (r85): este
                          // parseo del eval no llevaba la
                          // guarda de profundidad.
                          jsonAcotado(evaluacion),
                          let objeto = try? JSONSerialization
                              .jsonObject(with: evaluacion)
                              as? [String: Any]
                    else {
                        throw ErrorFeed.mensaje(
                            "Respuesta del verificador ilegible.")
                    }
                    // Exactos, como arriba: `ok: 1` no es
                    // el sí del verificador.
                    let verificada = KitsPnk.esBoolJSON(
                        objeto["signature_verified"], true)
                    let correcto = KitsPnk.esBoolJSON(
                        objeto["ok"], true)
                    guard verificada && correcto else {
                        let motivo = textoAcotado(
                            textoOpt(objeto["error"])
                                ?? "La firma del feed no se pudo verificar.",
                            maximo: 512)
                        throw ErrorFeed.mensaje(motivo)
                    }
                    // trim() de Java, como el original: un
                    // generated_at con U+0001 delante vale
                    // allí y aquí la fecha no casaba; con
                    // NBSP, al revés.
                    // Acotado antes de recortar (r85):
                    // recortarJava copia la cadena entera
                    // y un generated_at de megas del eval
                    // se copiaba para quedarse en 64.
                    let generadoEl = textoAcotado(
                        ModKits.recortarJava(textoAcotado(
                            textoOpt(objeto["generated_at"])
                                ?? "", maximo: 8192)),
                        maximo: 64)
                    let serial = serialDe(feed: feed)
                    if let rechazo = rechazoRollback(
                        serial: serial, generadoEl: generadoEl) {
                        throw ErrorFeed.mensaje(rechazo)
                    }
                    try permisoSigue()
                    if delegaciones != nil || revocaciones != nil {
                        // El feed ya pasó: quedan guardadas,
                        // porque instalar un kit de la
                        // instantánea en otra sesión necesita
                        // las mismas delegaciones/revocaciones,
                        // no solo las claves raíz (si no, un
                        // kit firmado por delegado saldría
                        // tier 2). Si no se pueden guardar, se
                        // dice y no se sigue: en otra sesión se
                        // aplicarían las revocaciones viejas y
                        // un kit revocado volvería a salir de
                        // confianza. Desde aquí ya no se
                        // restaura la anterior en memoria: el
                        // guardado puede haber dejado las
                        // revocaciones nuevas en disco (van
                        // primero) y memoria y disco no deben
                        // divergir a favor del revocado.
                        confianzaAnterior = nil
                        try guardarConfianza(
                            delegaciones: delegaciones,
                            revocaciones: revocaciones)
                    }
                    try guardarCache(feed: feed,
                                     firmaHex: firmaHex,
                                     evaluacion: evaluacion)
                    preferencias.set(
                        max(serialGuardado() ?? serial,
                            serial),
                        forKey: Clave.ultimoSerial)
                    preferencias.set(generadoEl,
                                     forKey: Clave.ultimaFecha)
                    preferencias.set(
                        Date().timeIntervalSince1970 * 1000,
                        forKey: Clave.ultimaBusqueda)
                    preferencias.set("", forKey: Clave.ultimoError)
                    return analizar(
                        feed: feed, evaluacion: evaluacion,
                        serial: serial,
                        objetoEvaluacion: objeto)
                } catch {
                    // Feed rechazado o búsqueda cortada: la
                    // confianza en memoria vuelve a la
                    // guardada, que es la que sigue en
                    // disco, antes de soltar el cerrojo.
                    if let confianzaAnterior {
                        _ = aplicarConfianza(
                            delegaciones: confianzaAnterior.0,
                            revocaciones: confianzaAnterior.1)
                    }
                    throw error
                }
            }()
        } catch {
            let mensaje = texto(error)
            preferencias.set(mensaje, forKey: Clave.ultimoError)
            if let guardada = instantaneaGuardada() {
                return Instantanea(firmaVerificada: guardada.firmaVerificada,
                                   canal: guardada.canal,
                                   generadoEl: guardada.generadoEl,
                                   serial: guardada.serial,
                                   entradas: guardada.entradas, error: mensaje)
            }
            return Instantanea(firmaVerificada: false, canal: "",
                               generadoEl: "", serial: 0, entradas: [],
                               error: mensaje)
        }
    }

    /// La comprobación diaria al abrir: solo con permiso, una vez al
    /// día y en Wi-Fi (salvo datos móviles permitidos). No descarga
    /// kits, solo el feed; los kits se bajan al construir o a petición.
    /// true si no tocaba o si la búsqueda terminó sin error.
    @discardableResult
    static func comprobarSiToca(instaladosJSON: String = "[]") async -> Bool {
        guard permitido, modo != "build" else { return true }
        if let ultima = ultimaBusqueda,
           Date().timeIntervalSince(ultima) < 24 * 3600 { return true }
        guard await puedeDescargarSinPedir() else { return true }
        // Expirado el BGTask mientras el monitor de red
        // respondía (hasta 5 s, no cancelable): no se
        // empieza la sincronización ya cancelada (r72).
        guard !Task.isCancelled else { return false }
        let instantanea = await sincronizar(instaladosJSON: instaladosJSON)
        return instantanea.error == nil
    }

    // MARK: BGTask (comprobación diaria en segundo plano)

    /// El mismo identificador que declara Info.plist en
    /// `BGTaskSchedulerPermittedIdentifiers`.
    static let identificadorTareaFondo = "dev.peanuts.ios.kits-feed"

    /// Se llama una vez al arrancar la app, antes de que termine de
    /// lanzarse. Registrar no descarga nada: el handler solo actúa
    /// con el sí del jugador (`comprobarSiToca` lo comprueba).
    static func registrarTareaFondo() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: identificadorTareaFondo,
            using: nil) { tarea in
            guard let refresco = tarea as? BGAppRefreshTask else {
                tarea.setTaskCompleted(success: false)
                return
            }
            // La siguiente ya queda pedida aunque esta falle.
            programarTareaFondo()
            let trabajo = Task {
                let correcto = await comprobarSiToca()
                refresco.setTaskCompleted(success: correcto)
            }
            refresco.expirationHandler = { trabajo.cancel() }
        }
    }

    /// Pide la próxima comprobación (~24 h desde la última búsqueda,
    /// o desde ahora si nunca hubo). Sin permiso, o en modo «solo al
    /// construir», no se pide nada y se cancela lo pendiente. iOS
    /// decide si/cuándo corre; en LiveContainer puede no correr.
    static func programarTareaFondo() {
        guard permitido, modo != "build" else {
            BGTaskScheduler.shared.cancel(
                taskRequestWithIdentifier: identificadorTareaFondo)
            return
        }
        let peticion = BGAppRefreshTaskRequest(
            identifier: identificadorTareaFondo)
        let desde = ultimaBusqueda ?? Date()
        peticion.earliestBeginDate = max(
            Date().addingTimeInterval(3600),
            desde.addingTimeInterval(24 * 3600))
        try? BGTaskScheduler.shared.submit(peticion)
    }

    /// ¿La red de ahora es Wi-Fi (o el jugador permitió datos móviles)?
    static func puedeDescargarSinPedir() async -> Bool {
        if datosMoviles { return true }
        let respuesta = RespuestaRed()
        // Cancelar reanuda también: al expirar el BGTask
        // el plazo de abajo no corre si el sistema
        // suspende la app (el reloj de Dispatch se para
        // dormido) y la continuación quedaba sin
        // reanudar hasta volver a primer plano, con el
        // trabajo de fondo sin cerrar.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuacion in
                respuesta.guardar(continuacion)
                respuesta.monitor.pathUpdateHandler = { camino in
                    respuesta.responder(
                        camino.status == .satisfied
                            && !camino.isExpensive)
                }
                respuesta.monitor.start(
                    queue: DispatchQueue(label: "pnk_feed.red"))
                // Sin plazo, un monitor que nunca avisa
                // (permiso de red local denegado,
                // LiveContainer) dejaba la comprobación
                // diaria colgada para siempre. Pasado el
                // plazo, no se baja sin pedir, que es el
                // lado seguro.
                DispatchQueue.global().asyncAfter(
                    deadline: .now() + 5) {
                    respuesta.responder(false)
                }
            }
        } onCancel: {
            respuesta.responder(false)
        }
    }

    // MARK: Descargar un kit (sin instalarlo)

    /// Baja el `.pnk` de una entrada a la carpeta de preparación y
    /// comprueba su SHA-256. No lo instala: eso es
    /// `descargarYVerificarKit` + `instalarKitPreparado`, tras el sí
    /// del jugador. Sin permiso del feed solo baja si el jugador lo
    /// pide ahora.
    static func descargarKit(_ entrada: Entrada,
                             aPeticionDelJugador: Bool = false) async throws -> URL {
        guard permitido || aPeticionDelJugador else {
            throw ErrorFeed.mensaje("La búsqueda de kits nuevos está apagada.")
        }
        guard entrada.usable else {
            throw ErrorFeed.mensaje("Esta versión necesita una app más nueva.")
        }
        let url = try urlHTTPS(entrada.urlDescarga)
        guard esHex64(entrada.sha256) else {
            throw ErrorFeed.mensaje("El feed no da la huella de este kit.")
        }
        podarPreparacionVieja()
        // Como enlace, la descarga (hasta 64 MiB) se
        // escribía en la carpeta apuntada.
        guard !PartidasJuegoView.esEnlace(
            carpetaPreparacion()) else {
            throw ErrorFeed.mensaje(
                "La carpeta de preparación de kits es un "
                + "enlace simbólico: no se descarga ahí.")
        }
        let destino = carpetaPreparacion()
            .appendingPathComponent(nombreArchivo(entrada))
        podarPreparacionCaducada(salvo: destino)
        cerrojoSincronizar.lock()
        // Ni mientras se instala el mismo kit: la
        // instalación borra el .pnk preparado al
        // terminar y esta descarga devolvía su ruta
        // ya sin archivo (o lo reescribía a mitad).
        guard !kitsDescargando.contains(
                "instalar:" + entrada.titleID.lowercased()),
              kitsDescargando.insert(destino.path).inserted else {
            cerrojoSincronizar.unlock()
            throw ErrorFeed.mensaje(
                "Ese kit ya se está descargando.")
        }
        cerrojoSincronizar.unlock()
        defer {
            cerrojoSincronizar.lock()
            kitsDescargando.remove(destino.path)
            cerrojoSincronizar.unlock()
        }
        if let datos = destino.datosSiNoPasaDe(maxKit),
           sha256Hex(datos) == entrada.sha256.lowercased() {
            // Recién pedido otra vez: su fecha manda en la
            // poda de caducados, y un acierto de caché de
            // hace 8 días se podaba al descargar otro kit
            // mientras este esperaba el sí del jugador.
            if !PartidasJuegoView.esEnlace(destino) {
                try? FileManager.default.setAttributes(
                    [.modificationDate: Date()],
                    ofItemAtPath: destino.path)
            }
            return destino
        }
        var ultimoError: Error?
        // El tamaño declarado manda como tope si es válido.
        let maximoKit = entrada.tamano >= 1
            && entrada.tamano <= Int64(maxKit)
            ? Int(entrada.tamano) : maxKit
        for _ in 0...2 {
            do {
                guard permitido || aPeticionDelJugador else {
                    throw ErrorFeed.mensaje(
                        "La búsqueda de kits nuevos se apagó "
                        + "mientras descargaba: no se ha guardado.")
                }
                let datos = try await descargar(url, maximo: maximoKit)
                guard entrada.tamano <= 0
                        || Int64(datos.count) == entrada.tamano,
                      permitido || aPeticionDelJugador else {
                    throw ErrorFeed.mensaje(
                        "El kit descargado no coincide con su "
                        + "tamaño o el permiso se apagó: se ha "
                        + "descartado.")
                }
                guard sha256Hex(datos) == entrada.sha256.lowercased() else {
                    throw ErrorFeed.mensaje(
                        "El kit descargado no coincide con su huella; se ha descartado.")
                }
                try Task.checkCancellation()
                try FileManager.default.createDirectory(
                    at: destino.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try datos.write(to: destino, options: .atomic)
                return destino
            } catch {
                // Cancelado no reintenta: cada reintento
                // creaba otra descarga de hasta 64 MiB
                // que solo se cancelaba al arrancar (r72).
                // Huella/tamaño que no casa o salida de
                // HTTPS tampoco, como fetchTo del
                // original (para en SHA-256/HTTPS): el
                // servidor da otro contenido que el del
                // feed firmado y redescargar hasta
                // 64 MiB dos veces más no lo arregla. Un
                // fallo de red o de la escritura final
                // sí reintenta, también como allí.
                let textoError = texto(error)
                if Task.isCancelled
                    || textoError.contains(
                        "no coincide con su huella")
                    || textoError.contains(
                        "no coincide con su tamaño")
                    || textoError.contains("salió de HTTPS") {
                    throw error
                }
                ultimoError = error
            }
        }
        throw ultimoError ?? ErrorFeed.mensaje("No se pudo descargar el kit.")
    }

    static func nombreArchivo(_ entrada: Entrada) -> String {
        let id = esFixes(entrada.titleID)
            ? "fixes" : mayusculasASCII(entrada.titleID)
        return "\(id)-\(entrada.sha256.lowercased().prefix(12)).pnk"
    }

    // MARK: Descargar e instalar un kit del feed (botón, con permiso)

    /// Un kit ya bajado y verificado, a la espera de instalarse (o del
    /// sí del jugador si salió tier 2). Nada de esto corre solo: lo
    /// pide el botón «Descargar e instalar» tras su diálogo de
    /// permiso, como el Get/Update de la fila del original
    /// (`KitRow.start` → `KitWork.bring`).
    struct KitPreparado: Identifiable, Sendable {
        let entrada: Entrada
        /// El `.pnk` en la carpeta de preparación, huella ya casada.
        let archivo: URL
        /// Nivel que el verificador dio al archivo bajado (manda este,
        /// no el que el feed declaraba).
        let nivelConfianza: Int
        let versionKit: String
        /// Cuándo se preparó: el archivo es de nombre
        /// determinista y un descarte tardío de este
        /// preparado no debe borrar el archivo de uno
        /// nuevo del mismo kit ya a la espera del sí.
        let preparadoEl: Date
        var id: String { entrada.titleID }
    }

    /// Baja el kit de una entrada y lo verifica, sin instalarlo:
    /// feed con firma Ed25519 verificada (la instantánea de la que
    /// salió la entrada), HTTPS y SHA-256 en `descargarKit`, y el
    /// verificador Rust sobre el archivo (es de este juego, qué
    /// nivel tiene, qué le falta a esta app). Un kit que no pasa se
    /// descarta de la preparación y se dice por qué.
    /// `aPeticionDelJugador` es el sí del diálogo del botón: sin él y
    /// sin permiso del feed no se toca la red.
    static func descargarYVerificarKit(
        _ entrada: Entrada,
        firmaFeedVerificada: Bool,
        aPeticionDelJugador: Bool = false
    ) async throws -> KitPreparado {
        guard firmaFeedVerificada else {
            throw ErrorFeed.mensaje(
                "La firma del feed no está verificada: no se descarga ningún kit de él.")
        }
        // El mismo kit no se descarga/verifica dos veces a
        // la vez: descargarKit solo guardaba la descarga,
        // y el rechazo de una verificación borraba el
        // archivo que la otra ya tenía preparado esperando
        // el sí del jugador.
        let claveVerificacion = "verificar:\(entrada.titleID):"
            + entrada.sha256.lowercased()
        cerrojoSincronizar.lock()
        // Ni mientras se instala: el rechazo de esta
        // verificación borraba el .pnk que la
        // instalación estaba desempaquetando, y un
        // preparado nuevo quedaba sin archivo cuando
        // la instalación borraba el suyo al terminar
        // (mismo nombre determinista).
        guard !kitsDescargando.contains(
                "instalar:" + entrada.titleID.lowercased()),
              kitsDescargando.insert(claveVerificacion).inserted
        else {
            cerrojoSincronizar.unlock()
            throw ErrorFeed.mensaje(
                "Ese kit ya se está descargando o verificando.")
        }
        cerrojoSincronizar.unlock()
        defer {
            cerrojoSincronizar.lock()
            kitsDescargando.remove(claveVerificacion)
            cerrojoSincronizar.unlock()
        }
        let archivo = try await descargarKit(
            entrada, aPeticionDelJugador: aPeticionDelJugador)
        func rechazar(_ motivo: String) -> ErrorFeed {
            // Como el staged del original: lo que no pasa, fuera.
            // Solo archivo: una carpeta con ese nombre
            // plantada se borraba recursiva (r56).
            _ = borrarSoloArchivo(archivo)
            return ErrorFeed.mensaje(motivo)
        }
        // Sin la confianza guardada aplicada de verdad no
        // se verifica: con solo las claves raíz del
        // arranque, un kit revocado salía tier 0 y se
        // instalaba sin el sí del jugador. Aplicar y
        // verificar en la misma sección
        // (KitsPnk.cerrojoConfianza):
        // una sincronización concurrente no puede colar
        // sus delegaciones aún sin aceptar entre medias.
        let ficha: KitsPnk.Verificacion
        do {
            ficha = try { () throws -> KitsPnk.Verificacion in
                KitsPnk.cerrojoConfianza.lock()
                defer { KitsPnk.cerrojoConfianza.unlock() }
                let aplicada = try aplicarConfianzaGuardada()
                guard aplicada.esCorrecto else {
                    throw ErrorFeed.mensaje(aplicada.errorTexto
                        ?? "No se pudo aplicar la confianza guardada del feed.")
                }
                return KitsPnk.verificarDetallado(
                    ruta: archivo.path)
            }()
        } catch {
            throw rechazar(texto(error))
        }
        guard ficha.correcto else {
            throw rechazar(ficha.error
                ?? "El verificador de kits rechazó este kit.")
        }
        // Un nivel fuera de 0…2 (negativo incluido) no
        // es «firmado»: instalarlo sin el sí del jugador
        // era lo que hacía el «< 2» de instalar.
        guard (0...2).contains(ficha.nivelConfianza) else {
            throw rechazar("El verificador dio un nivel de "
                + "confianza imposible para este kit: no se "
                + "instala.")
        }
        let esDeFixes = esFixes(entrada.titleID)
        let esDeEsteJuego = esDeFixes
            ? esFixes(ficha.titleID)
            // ASCII: la entrada ya es hex16 validada, pero
            // una ficha con ligadura («0100…\u{FB00}») subía a
            // «…FF» con uppercased() y el kit de otro
            // juego pasaba como de este (r54).
            : mayusculasASCII(ficha.titleID)
                == mayusculasASCII(entrada.titleID)
        guard esDeEsteJuego else {
            throw rechazar("Este kit no es el de \(entrada.nombre): "
                + "declara ser de \(ficha.titleID.isEmpty ? "otro juego" : ficha.titleID).")
        }
        guard ficha.faltan.isEmpty else {
            throw rechazar("Este kit pide algo que esta app no tiene: "
                + ficha.faltan.joined(separator: ", ")
                + ". Espera a una app más nueva.")
        }
        return KitPreparado(entrada: entrada, archivo: archivo,
                            nivelConfianza: ficha.nivelConfianza,
                            versionKit: ficha.version.isEmpty
                                ? entrada.version : ficha.version,
                            preparadoEl: Date())
    }

    /// Instala un kit preparado: el verificador lo desempaqueta (con
    /// su `profile.bin`) en `kits-instalados/<titleID>` —primero a un
    /// temporal, el kit que hubiera queda hasta que el nuevo está
    /// completo, como el original— y el `.pnk` queda en
    /// Application Support/kits, donde el constructor lo encuentra
    /// registrado. Devuelve la ruta del `.pnk` para registrarla.
    /// Tier 2 solo con `permitirSinFirmar`, el sí explícito del
    /// jugador en su diálogo; sin ese sí esto se niega aunque la
    /// vista lo llamara. Ningún juego cambia hasta construirlo.
    static func instalarKitPreparado(_ preparado: KitPreparado,
                                     permitirSinFirmar: Bool) throws -> URL {
        // El mismo kit no se instala dos veces a la vez:
        // temporal, respaldo y destino son los mismos
        // nombres deterministas y dos instalaciones
        // entrelazadas se borraban el temporal y el
        // respaldo la una a la otra, dejando la pareja
        // kits-instalados/.pnk mezclada o sin kit. La
        // verificación ya tenía su cerrojo; la
        // instalación no.
        let claveInstalacion = "instalar:"
            + preparado.entrada.titleID.lowercased()
        // Y la de verificación de este mismo .pnk:
        // registrar las dos en la misma sección deja
        // fuera a una verificación/descarga nueva del
        // mismo kit (su rechazo o su preparado nuevo
        // compartían el archivo que esta instalación
        // borra al terminar), y si ya hay una en curso
        // no se instala encima de ella.
        let claveVerificacion = "verificar:"
            + preparado.entrada.titleID + ":"
            + preparado.entrada.sha256.lowercased()
        cerrojoSincronizar.lock()
        guard !kitsDescargando.contains(claveVerificacion),
              !kitsDescargando.contains(preparado.archivo.path),
              kitsDescargando.insert(claveInstalacion).inserted
        else {
            cerrojoSincronizar.unlock()
            throw ErrorFeed.mensaje(
                "Ese kit ya se está instalando.")
        }
        kitsDescargando.insert(claveVerificacion)
        cerrojoSincronizar.unlock()
        defer {
            cerrojoSincronizar.lock()
            kitsDescargando.remove(claveInstalacion)
            kitsDescargando.remove(claveVerificacion)
            cerrojoSincronizar.unlock()
        }
        guard (0...2).contains(preparado.nivelConfianza),
              preparado.nivelConfianza < 2 || permitirSinFirmar else {
            throw ErrorFeed.mensaje(
                "Este kit no está firmado: hace falta tu sí para instalarlo.")
        }
        // La huella se recasa justo antes de instalar: entre la
        // descarga y el sí del jugador el archivo no pudo cambiar.
        guard let datos = preparado.archivo.datosSiNoPasaDe(maxKit),
              sha256Hex(datos) == preparado.entrada.sha256.lowercased()
        else {
            throw ErrorFeed.mensaje(
                "El kit descargado ya no coincide con su huella; se ha descartado.")
        }
        let fm = FileManager.default
        // kits/ o kits-instalados/ como enlace: instalar
        // movía/borraba .tmp-/.bak-/destino dentro de la
        // carpeta apuntada (p. ej. la partida viva de ese
        // juego). Antes de tocar nada, como carpeta() de
        // los mod kits y carpetaFotos de amiibo.
        guard !PartidasJuegoView.esEnlace(carpetaKits()),
              !PartidasJuegoView.esEnlace(
                  carpetaKitsInstalados()) else {
            throw ErrorFeed.mensaje(
                "La carpeta de kits de la app es un enlace "
                + "simbólico: no se instala ahí.")
        }
        let id = esFixes(preparado.entrada.titleID)
            ? "fixes"
            : mayusculasASCII(preparado.entrada.titleID)
        let carpetaInstalados = carpetaKitsInstalados()
        let destino = carpetaInstalados.appendingPathComponent(id, isDirectory: true)
        let temporal = carpetaInstalados.appendingPathComponent(
            ".tmp-\(id)-\(preparado.entrada.sha256.lowercased().prefix(12))",
            isDirectory: true)
        // El sitio de cada mitad, antes de tocar ningún
        // respaldo: destino como enlace a algo que existe
        // contaba como kit anterior, el .bak- bueno se
        // borraba y el rollback reponía el enlace; y una
        // carpeta (o enlace) en el sitio del .pnk se
        // juzgaba tras borrar su .bak-, así que el
        // rechazo dejaba la pareja sin copia que reponer
        // (r63, gemelo de la poda de r62).
        let sitioPnk = carpetaKits().appendingPathComponent(
            nombreArchivo(preparado.entrada))
        let valoresPnk = try? sitioPnk.resourceValues(
            forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard !PartidasJuegoView.esEnlace(destino),
              valoresPnk?.isSymbolicLink != true,
              !fm.fileExists(atPath: sitioPnk.path)
                  || valoresPnk?.isRegularFile == true else {
            throw ErrorFeed.mensaje(
                "Hay un enlace o una carpeta donde va el "
                + "kit; quítalo y vuelve a instalarlo.")
        }
        try? fm.removeItem(at: temporal)
        try fm.createDirectory(at: temporal, withIntermediateDirectories: true)
        // Igual que al verificar: sin confianza guardada
        // aplicada, el instalador juzgaba el tier con solo
        // las claves raíz y un revocado entraba firmado.
        // Aplicar e instalar en la misma sección
        // (KitsPnk.cerrojoConfianza): el instalador juzga
        // el tier
        // por dentro, y una sincronización concurrente no
        // puede colar delegaciones aún sin aceptar (ni
        // restaurar las anteriores a mitad).
        let resultado: KitsPnk.Resultado
        do {
            resultado = try { () throws -> KitsPnk.Resultado in
                KitsPnk.cerrojoConfianza.lock()
                defer { KitsPnk.cerrojoConfianza.unlock() }
                let aplicada = try aplicarConfianzaGuardada()
                guard aplicada.esCorrecto else {
                    throw ErrorFeed.mensaje(aplicada.errorTexto
                        ?? "No se pudo aplicar la confianza guardada del feed.")
                }
                return KitsPnk.instalar(
                    ruta: preparado.archivo.path,
                    destino: temporal.path,
                    permitirSinFirmar: permitirSinFirmar)
            }()
        } catch {
            try? fm.removeItem(at: temporal)
            throw error
        }
        guard resultado.esCorrecto else {
            try? fm.removeItem(at: temporal)
            throw ErrorFeed.mensaje(resultado.errorTexto
                ?? "El verificador de kits no pudo instalar este kit.")
        }
        // Registro de qué se instaló y con qué nivel: pack_ios.py lo
        // lee para colocar el kit con su tier real (sin esto todo
        // kit del feed construía como sin firmar o ni construía).
        let meta: [String: Any] = [
            "title_id": id, "version": preparado.versionKit,
            "tier_level": preparado.nivelConfianza,
            "sha256": preparado.entrada.sha256.lowercased(),
        ]
        // Obligatorio, no try?: sin .installed.json el
        // constructor colocaba el kit como sin firmar (o ni
        // construía) y aquí se decía «instalado» con su
        // nivel. Si no se puede escribir, no se instala.
        do {
            let datosMeta = try JSONSerialization.data(
                withJSONObject: meta)
            try datosMeta.write(
                to: temporal.appendingPathComponent(".installed.json"),
                options: .atomic)
        } catch {
            try? fm.removeItem(at: temporal)
            throw ErrorFeed.mensaje(
                "No se pudo registrar el nivel del kit "
                + "(.installed.json): no se ha instalado nada.")
        }
        // Sustitución con respaldo: antes se borraba el anterior y
        // si el movimiento fallaba no quedaba ningún kit instalado.
        let respaldo = carpetaInstalados.appendingPathComponent(
            ".bak-\(id)", isDirectory: true)
        // Reparación: un corte entre destino->respaldo y
        // temporal->destino dejaba el kit bueno solo en el
        // respaldo, y la siguiente instalación lo borraba
        // aquí sin más. Sin destino, el respaldo vuelve.
        if !fm.fileExists(atPath: destino.path),
           fm.fileExists(atPath: respaldo.path) {
            try? fm.moveItem(at: respaldo, to: destino)
        }
        // Solo con destino: si la reparación no pudo
        // reponerlo, el respaldo es el kit bueno y
        // borrarlo aquí lo perdía antes de instalar.
        if fm.fileExists(atPath: destino.path) {
            try? fm.removeItem(at: respaldo)
        }
        let habiaAnterior = fm.fileExists(atPath: destino.path)
        if habiaAnterior {
            do { try fm.moveItem(at: destino, to: respaldo) } catch {
                try? fm.removeItem(at: temporal)
                throw ErrorFeed.mensaje(
                    "No se pudo dejar el kit en su sitio: \(motivoErrorArchivo(error))")
            }
        }
        do {
            try fm.moveItem(at: temporal, to: destino)
        } catch {
            if habiaAnterior { try? fm.moveItem(at: respaldo, to: destino) }
            try? fm.removeItem(at: temporal)
            throw ErrorFeed.mensaje(
                "No se pudo dejar el kit en su sitio: \(motivoErrorArchivo(error))")
        }
        // El .pnk, junto a los importados a mano: es el que el
        // constructor toma al construir este juego. El
        // respaldo del kit anterior se conserva hasta que
        // esta segunda mitad también sale: antes se borraba
        // y, si guardar el .pnk fallaba, se decía «no se ha
        // instalado» con el kit nuevo ya en kits-instalados
        // y el anterior perdido (pareja mezclada).
        let carpeta = carpetaKits()
        let archivoFinal = carpeta.appendingPathComponent(
            nombreArchivo(preparado.entrada))
        let copiaTemporal = carpeta.appendingPathComponent(
            ".tmp-\(nombreArchivo(preparado.entrada))")
        let copiaRespaldo = carpeta.appendingPathComponent(
            ".bak-\(nombreArchivo(preparado.entrada))")
        do {
            try fm.createDirectory(at: carpeta,
                                   withIntermediateDirectories: true)
            // Solo archivo (r56): .tmp-/.bak-/.pnk son
            // archivos aquí; una carpeta plantada con
            // ese nombre se borraba recursiva al
            // instalar o en el rollback.
            _ = borrarSoloArchivo(copiaTemporal)
            try datos.write(to: copiaTemporal, options: .atomic)
            // Reparación gemela: un corte entre
            // archivoFinal->copiaRespaldo y
            // copiaTemporal->archivoFinal dejaba el .pnk
            // bueno solo en el respaldo y aquí se borraba.
            if !fm.fileExists(atPath: archivoFinal.path),
               fm.fileExists(atPath: copiaRespaldo.path) {
                try? fm.moveItem(at: copiaRespaldo,
                                 to: archivoFinal)
            }
            if fm.fileExists(atPath: archivoFinal.path) {
                _ = borrarSoloArchivo(copiaRespaldo)
            }
            // Una carpeta en el sitio del .pnk no es el
            // kit anterior: moverla a .bak- y borrar el
            // respaldo la borraba recursiva (r56).
            if fm.fileExists(atPath: archivoFinal.path),
               (try? archivoFinal.resourceValues(forKeys: [
                   .isRegularFileKey, .isSymbolicLinkKey]))
                   .map({ $0.isRegularFile != true
                       && $0.isSymbolicLink != true }) == true {
                throw ErrorFeed.mensaje(
                    "Hay una carpeta donde va el kit; "
                    + "quítala y vuelve a instalarlo.")
            }
            let habiaPnk = fm.fileExists(atPath: archivoFinal.path)
            if habiaPnk {
                try fm.moveItem(at: archivoFinal, to: copiaRespaldo)
            }
            do {
                try fm.moveItem(at: copiaTemporal, to: archivoFinal)
            } catch {
                if habiaPnk {
                    try? fm.moveItem(at: copiaRespaldo,
                                     to: archivoFinal)
                }
                throw error
            }
            _ = borrarSoloArchivo(copiaRespaldo)
        } catch {
            _ = borrarSoloArchivo(copiaTemporal)
            // Rollback de la primera mitad: el kit anterior
            // vuelve a su sitio (o ninguno, si no había).
            try? fm.removeItem(at: destino)
            if habiaAnterior {
                try? fm.moveItem(at: respaldo, to: destino)
            }
            throw ErrorFeed.mensaje(
                "No se pudo guardar el kit en la app: \(motivoErrorArchivo(error))")
        }
        try? fm.removeItem(at: respaldo)
        _ = borrarSoloArchivo(preparado.archivo)
        return archivoFinal
    }

    /// El jugador dijo no (p. ej. al diálogo tier 2): la descarga se
    /// descarta y no queda nada instalado a medias.
    static func descartarKitPreparado(_ preparado: KitPreparado) {
        // No borrar el archivo que una verificación o
        // instalación del mismo kit está usando: el
        // nombre es determinista y un descarte tardío
        // se llevaba el preparado nuevo.
        // Comprobar y borrar en la misma sección, como
        // las podas: soltando el cerrojo entre medias,
        // una verificación nueva se registraba, el
        // acierto de caché le devolvía este archivo y
        // el descarte tardío se lo borraba ya preparado.
        cerrojoSincronizar.lock()
        let enUso = kitsDescargando.contains(
            "instalar:"
                + preparado.entrada.titleID.lowercased())
            || kitsDescargando.contains(
                "verificar:\(preparado.entrada.titleID):"
                    + preparado.entrada.sha256.lowercased())
            || kitsDescargando.contains(preparado.archivo.path)
        // Ni el de un preparado nuevo ya terminado: su
        // descarga/acierto de caché tocó el archivo
        // después de prepararse este, y borrarlo dejaba
        // al nuevo sin archivo a la espera del sí.
        let tocadoDespues = (try? preparado.archivo
            .resourceValues(forKeys: [
                .contentModificationDateKey]))?
            .contentModificationDate
            .map { $0 > preparado.preparadoEl } ?? false
        if !enUso, !tocadoDespues {
            _ = borrarSoloArchivo(preparado.archivo)
        }
        cerrojoSincronizar.unlock()
    }

    /// Donde viven los `.pnk` de la app (importados y del feed).
    static func carpetaKits() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("kits", isDirectory: true)
    }

    private static func carpetaKitsInstalados() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("kits-instalados", isDirectory: true)
    }

    // MARK: Internos

    enum ErrorFeed: Error, LocalizedError {
        case mensaje(String)
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .mensaje(let mensaje): return mensaje
            case .http(let codigo): return "El servidor respondió \(codigo)."
            }
        }
    }

    private static func texto(_ error: Error) -> String {
        switch error {
        case ErrorFeed.mensaje(let mensaje): return mensaje
        case ErrorFeed.http(let codigo): return "El servidor respondió \(codigo)."
        default: return motivoErrorArchivo(error)
        }
    }

    /// «fixes» como el equalsIgnoreCase del original:
    /// casa también «fixe\u{17F}» y «f\u{131}xes»
    /// (Character.toUpperCase de \u{17F}/\u{131} es
    /// S/I), que con lowercased() no casaban y la
    /// entrada se caía del feed aquí. Por mayúsculas,
    /// como allí, pero con la longitud UTF-16 de allí
    /// (r52): uppercased() expande ligaduras y
    /// «\u{FB01}xes» salía «FIXES» aquí, mientras
    /// equalsIgnoreCase compara unidad a unidad y no
    /// casa (la entrada de fixes se fabricaba de un
    /// title_id que el original rechaza).
    private static func esFixes(_ id: String) -> Bool {
        // Bytes primero (r90): utf16.count recorría
        // entero un title_id de megas del feed/eval
        // (16 MiB, cientos de miles de filas antes
        // de reverificar la firma) en cada fila;
        // 5 unidades UTF-16 son como mucho 15 bytes.
        id.utf8.count <= 15
            && id.utf16.count == 5 && id.uppercased() == "FIXES"
    }

    private static func urlHTTPS(_ texto: String) throws -> URL {
        // trim() de Java, como requireHttpsUrl: una
        // download_url firmada con un espacio delante
        // vale allí y aquí URL(string:) la rechazaba.
        guard let url = URL(string: ModKits.recortarJava(texto)),
              url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil else {
            throw ErrorFeed.mensaje("La dirección del feed tiene que ser HTTPS.")
        }
        return url
    }

    private static func esHex64(_ texto: String) -> Bool {
        // Por bytes: contar grafemas recorría un
        // sha guardado de megas antes de rechazarlo;
        // el hex válido es ASCII, un byte por dígito.
        ModKits.esHexASCII(texto, minimo: 64, maximo: 64)
    }

    private static func sha256Hex(_ datos: Data) -> String {
        ModKits.sha256Hex(datos)
    }

    /// La firma tal cual o en hexadecimal, como la normaliza el
    /// original: texto hex de 128 caracteres o los 64 bytes crudos.
    private static func normalizarFirma(_ datos: Data) throws -> String {
        // 64 bytes crudos que no son todo hex: la firma tal cual.
        if datos.count == 64,
           !datos.allSatisfy({ byte in
               (byte >= 48 && byte <= 57)
                   || (byte >= 65 && byte <= 70)
                   || (byte >= 97 && byte <= 102)
           }) {
            return ModKits.hexMinusculas(datos)
        }
        if let texto = String(data: datos, encoding: .utf8) {
            // trim() de Java, como normalizeSignatureHex:
            // una firma hex con U+0001 delante vale allí y
            // se rechazaba aquí; con NBSP, al revés.
            let limpia = ModKits.recortarJava(texto).lowercased()
            if limpia.count == 128, limpia.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
                return limpia
            }
        }
        throw ErrorFeed.mensaje("La firma del feed no es una firma Ed25519 válida de 64 bytes.")
    }

    /// optLong de org.json, como el original: un número
    /// se trunca a entero y una cadena se lee con
    /// Long.parseLong («"5"» vale, «"5.9"» no). Con el
    /// entero estricto del verificador, un serial «"5"»
    /// o 5.9 firmado salía 0 y el feed se rechazaba por
    /// serial no positivo aquí y entraba allí.
    private static func enteroOptLong(_ valor: Any?) -> Int64? {
        if let texto = valor as? String {
            // Long.parseLong entero, dígitos Unicode Nd
            // incluidos: Int64(texto) solo ASCII y un
            // serial/tamaño firmado como cadena con
            // dígitos arábigos entraba allí y aquí el
            // feed se rechazaba (r53).
            return ModKits.enteroJava(texto, bits: 64)
        }
        guard let numero = valor as? NSNumber else {
            return nil
        }
        let tipo = String(cString: numero.objCType)
        guard tipo != "c" else { return nil }
        // Saturación como el longValue de org.json: un
        // serial/tamaño mayor que Long.MAX (o 1e30) es
        // Long.MAX allí; int64Value de un UInt64 grande
        // envuelve a negativo y el feed se rechazaba
        // por serial no positivo aquí.
        if tipo == "Q",
           numero.uint64Value > UInt64(Int64.max) {
            return Int64.max
        }
        if tipo == "d" || tipo == "f" {
            let d = numero.doubleValue
            if d >= 9.223372036854776e18 { return Int64.max }
            if d <= -9.223372036854776e18 { return Int64.min }
            if d.isNaN { return 0 }
        }
        return numero.int64Value
    }

    /// optString de org.json, como parseSnapshot: una
    /// cadena tal cual, un booleano o número como su
    /// texto («true», «42», «1.5»), un objeto/array
    /// como su JSON (optString es object.toString():
    /// `min_app_version: [1,2]` está presente allí
    /// como «[1,2]» y aquí caía al crudo o a nada), y
    /// null/ausente como nada. Con `as? String` un
    /// `name: 42` o un `min_app_version: 2` firmados
    /// salían ausentes aquí y presentes allí.
    private static func textoOpt(_ valor: Any?) -> String? {
        if let texto = valor as? String { return texto }
        if valor is [Any] || valor is [String: Any] {
            // Presupuesto de salida (r84): un array/objeto
            // de los 16 MiB de la caché (que se analiza
            // antes de reverificar la firma) se serializaba
            // entero —con escapes, varias veces el tamaño—
            // para campos que luego se acotan a ≤512 o se
            // comparan con textos cortos. El principio se
            // conserva tal cual; pasado el presupuesto se
            // corta, que ningún consumidor distingue.
            var presupuesto = 8192
            return textoJSONOrg(valor, profundidad: 0,
                                presupuesto: &presupuesto)
        }
        guard let numero = valor as? NSNumber else {
            return nil
        }
        let tipo = String(cString: numero.objCType)
        if tipo == "c" {
            return numero.boolValue ? "true" : "false"
        }
        if tipo == "d" || tipo == "f" {
            return textoDoubleJava(numero.doubleValue)
        }
        // Entero que no cabe en Long: org.json lo lee
        // como Double y su texto es el científico, no
        // el exacto de NSNumber.
        if tipo == "Q",
           numero.uint64Value > UInt64(Int64.max) {
            return textoDoubleJava(numero.doubleValue)
        }
        return numero.stringValue
    }

    /// El toString de un JSONObject/JSONArray de
    /// org.json: claves entrecomilladas con sus
    /// escapes («/» incluido), números con
    /// numberToString (1.0 sale «1», 1e7 «1.0E7») y
    /// null como «null». El orden de claves del
    /// original es el de su mapa y JSONSerialization
    /// ya lo perdió: ordenadas, que para una clave
    /// (lo firmado real) es el mismo texto. Un
    /// Double no finito dentro hace que el toString
    /// de org.json devuelva null: aquí, nada.
    private static func textoJSONOrg(_ valor: Any?,
                                     profundidad: Int,
                                     presupuesto: inout Int)
        -> String? {
        guard profundidad <= 128 else { return nil }
        // Presupuesto agotado trunca, no anula el campo.
        if presupuesto <= 0 { return "" }
        switch valor {
        case let texto as String:
            // Bytes llevados a mano (r85): salida.utf8.count
            // por escalar recorría lo ya escrito en cada
            // vuelta y el presupuesto se descontaba dos
            // veces (aquí y en el llamador lista/objeto),
            // cortando el principio útil a la mitad.
            var salida = "\""
            var bytes = 1
            for escalar in texto.unicodeScalars {
                if bytes > presupuesto { break }
                switch escalar.value {
                case 0x22: salida += "\\\""; bytes += 2
                case 0x5C: salida += "\\\\"; bytes += 2
                case 0x2F: salida += "\\/"; bytes += 2
                case 0x08: salida += "\\b"; bytes += 2
                case 0x0C: salida += "\\f"; bytes += 2
                case 0x0A: salida += "\\n"; bytes += 2
                case 0x0D: salida += "\\r"; bytes += 2
                case 0x09: salida += "\\t"; bytes += 2
                case 0..<0x20, 0x80...0x9F, 0x2000...0x20FF:
                    // JSONObject.quote también escapa
                    // U+0080–009F y U+2000–20FF (r52): sin
                    // esto, un objeto/array con ZWSP o
                    // NBSP salía con el carácter crudo
                    // aquí y con «\\u200b» allí, y el
                    // texto presente no era el mismo.
                    salida += String(
                        format: "\\u%04x", escalar.value)
                    bytes += 6
                default:
                    salida.unicodeScalars.append(escalar)
                    bytes += escalar.value < 0x80 ? 1
                        : escalar.value < 0x800 ? 2
                        : escalar.value < 0x10000 ? 3 : 4
                }
            }
            presupuesto -= bytes + 1
            return salida + "\""
        case let lista as [Any]:
            var partes: [String] = []
            for elemento in lista {
                if presupuesto <= 0 { break }
                guard let parte = textoJSONOrg(
                    elemento, profundidad: profundidad + 1,
                    presupuesto: &presupuesto)
                else { return nil }
                partes.append(parte)
            }
            // Cada parte ya descontó lo suyo; aquí solo
            // corchetes y comas.
            presupuesto -= partes.count + 1
            return "[" + partes.joined(separator: ",") + "]"
        case let objeto as [String: Any]:
            // Ordenar todas las claves antes de mirar el
            // presupuesto (r87): un objeto de cientos de
            // miles de claves en la caché de 16 MiB (que
            // se analiza antes de reverificar la firma)
            // se ordenaba entero con el comparador
            // UTF-16 para escribir como mucho 8.192
            // bytes que luego se acotan a ≤512 o se
            // comparan con textos cortos. Pasado el
            // tope basta la llave: el campo sigue
            // presente y no casa con ningún valor
            // válido, como el texto truncado de r84.
            guard objeto.count <= 4096 else {
                presupuesto = 0
                return "{"
            }
            var partes: [String] = []
            // Orden UTF-16 (r59): el «<» de Swift reordenaba
            // una clave fuera del BMP tras una en U+E000+.
            for clave in objeto.keys.sorted(by: antesUTF16) {
                if presupuesto <= 0 { break }
                guard let claveTexto = textoJSONOrg(
                        clave, profundidad: profundidad + 1,
                        presupuesto: &presupuesto),
                      let parte = textoJSONOrg(
                        objeto[clave],
                        profundidad: profundidad + 1,
                        presupuesto: &presupuesto)
                else { return nil }
                partes.append(claveTexto + ":" + parte)
            }
            presupuesto -= 2 * partes.count + 1
            return "{" + partes.joined(separator: ",") + "}"
        case is NSNull:
            presupuesto -= 4
            return "null"
        case let numero as NSNumber:
            let tipo = String(cString: numero.objCType)
            if tipo == "c" {
                presupuesto -= numero.boolValue ? 4 : 5
                return numero.boolValue ? "true" : "false"
            }
            if tipo == "d" || tipo == "f"
                || (tipo == "Q"
                    && numero.uint64Value
                        > UInt64(Int64.max)) {
                let d = numero.doubleValue
                guard d.isFinite else { return nil }
                var texto = textoDoubleJava(d)
                // numberToString recorta el «.0» plano.
                if texto.hasSuffix(".0"),
                   !texto.contains("E") {
                    texto = String(texto.dropLast(2))
                }
                presupuesto -= texto.utf8.count
                return texto
            }
            presupuesto -= numero.stringValue.utf8.count
            return numero.stringValue
        default:
            return nil
        }
    }

    /// Double.toString de Java desde la representación
    /// corta de Swift (mismos dígitos): plano entre
    /// 10^-3 y 10^7 con «.0» si es entero, y científico
    /// «d.dddE<exp>» fuera («1.0E7», «1.0E-4»), donde
    /// Swift escribe «10000000.0» y «0.0001».
    private static func textoDoubleJava(_ valor: Double)
        -> String {
        // Double.toString de los no finitos (un 1e999
        // firmado es Infinity en org.json): sin esto
        // salía «inf.0»/«nan.0».
        if valor.isNaN { return "NaN" }
        if valor.isInfinite {
            return valor > 0 ? "Infinity" : "-Infinity"
        }
        if valor == 0 {
            return valor.sign == .minus ? "-0.0" : "0.0"
        }
        var texto = String(describing: valor)
        var signo = ""
        if texto.hasPrefix("-") {
            signo = "-"
            texto = String(texto.dropFirst())
        }
        var exponente = 0
        if let corte = texto.firstIndex(of: "e") {
            exponente = Int(texto[texto.index(after: corte)...])
                ?? 0
            texto = String(texto[..<corte])
        }
        var digitos = texto.filter { $0 != "." }
        // Posición del punto: dígitos antes del punto en
        // la mantisa, más el exponente científico.
        var punto = (texto.firstIndex(of: ".")
            .map { texto.distance(from: texto.startIndex,
                                  to: $0) }
            ?? texto.count) + exponente
        while digitos.hasPrefix("0") {
            digitos = String(digitos.dropFirst())
            punto -= 1
        }
        while digitos.count > 1, digitos.hasSuffix("0") {
            digitos = String(digitos.dropLast())
        }
        if punto >= -2, punto <= 7 {
            if punto <= 0 {
                return signo + "0."
                    + String(repeating: "0", count: -punto)
                    + digitos
            }
            if punto >= digitos.count {
                return signo + digitos
                    + String(repeating: "0",
                             count: punto - digitos.count)
                    + ".0"
            }
            let corte = digitos.index(digitos.startIndex,
                                      offsetBy: punto)
            return signo + String(digitos[..<corte]) + "."
                + String(digitos[corte...])
        }
        let resto = digitos.count > 1
            ? String(digitos.dropFirst()) : "0"
        return signo + String(digitos.prefix(1)) + "."
            + resto + "E" + String(punto - 1)
    }

    /// Profundidad JSON acotada antes de parsear: la
    /// caché se parsea antes de reverificar la firma
    /// y un «[[[[» plantado recursaba (r56-31).
    private static func jsonAcotado(_ datos: Data) -> Bool {
        var profundidad = 0
        var enCadena = false
        var escape = false
        for byte in datos {
            if enCadena {
                if escape { escape = false }
                else if byte == 0x5C { escape = true }
                else if byte == 0x22 { enCadena = false }
            } else if byte == 0x22 { enCadena = true }
            else if byte == 0x5B || byte == 0x7B {
                profundidad += 1
                if profundidad > 128 { return false }
            } else if byte == 0x5D || byte == 0x7D {
                profundidad -= 1
            }
        }
        return true
    }

    private static func serialDe(feed: Data) -> Int64 {
        guard jsonAcotado(feed),
              let objeto = try? JSONSerialization.jsonObject(with: feed)
                as? [String: Any] else { return 0 }
        // extractFeedSerial: si «serial» está y no es
        // null manda él, aunque no se pueda leer (0, sin
        // caer a «version»); sin serial, «version».
        if let serial = objeto["serial"], !(serial is NSNull) {
            return enteroOptLong(serial) ?? 0
        }
        return enteroOptLong(objeto["version"]) ?? 0
    }

    /// Anti-rollback del original: serial positivo, nunca menor que el
    /// último aceptado, y fecha nunca anterior.
    private static func rechazoRollback(serial: Int64,
                                        generadoEl: String) -> String? {
        guard serial > 0 else {
            return "El serial del feed tiene que ser un entero positivo."
        }
        guard let fecha = fechaFeed(generadoEl) else {
            return "La fecha del feed no es válida."
        }
        guard let ultimoSerial = serialGuardado() else {
            return "El serial guardado del feed no es un entero: rechazado."
        }
        if serial < ultimoSerial {
            return "Feed anterior al ya aceptado (\(serial) < \(ultimoSerial)): rechazado."
        }
        // Fecha suelo presente pero no cadena o no fecha:
        // saltarla dejaba el suelo de fecha en nada con
        // solo tocar el tipo/texto guardado (r84). La que
        // esta app escribe siempre parsea (se validó
        // antes de guardarla).
        if preferencias.object(forKey: Clave.ultimaFecha)
                != nil {
            guard let ultimaFecha = cadenaEstricta(
                    Clave.ultimaFecha)
            else {
                return "La fecha guardada del feed no es válida: rechazado."
            }
            if !ultimaFecha.isEmpty {
                guard let anterior = fechaFeed(ultimaFecha)
                else {
                    return "La fecha guardada del feed no es válida: rechazado."
                }
                if fecha < anterior {
                    return "Feed con fecha anterior al ya aceptado: rechazado."
                }
            }
        }
        return nil
    }

    /// Fecha del feed como OffsetDateTime.parse del
    /// original (ISO_OFFSET_DATE_TIME): segundos
    /// opcionales, fracción de 1 a 9 dígitos tras los
    /// segundos y offset Z, ±HH, ±HH:mm o ±HH:mm:ss.
    /// ISO8601DateFormatter exigía segundos y offset con
    /// dos puntos: un «2026-01-01T00:00Z» firmado se
    /// rechazaba entero como fecha no válida aquí y
    /// entraba allí. Calendario validado (nada de
    /// 30 de febrero ni hora 24), offset ≤ 18:00.
    private static func fechaFeed(_ textoCrudo: String) -> Date? {
        // Una fecha válida ocupa decenas de caracteres
        // (r85): la suelo guardada de megas se copiaba
        // a [UInt8] entera antes de rechazarla.
        guard textoCrudo.utf8.count <= 128 else { return nil }
        // trim() de Java antes, como al sincronizar allí.
        let texto = ModKits.recortarJava(textoCrudo)
        let c = Array(texto.utf8)
        func digitos(_ desde: Int, _ cuantos: Int) -> Int? {
            guard desde + cuantos <= c.count else { return nil }
            var valor = 0
            for i in desde..<(desde + cuantos) {
                guard (48...57).contains(Int(c[i])) else { return nil }
                valor = valor * 10 + Int(c[i] - 48)
            }
            return valor
        }
        func es(_ en: Int, _ byte: UInt8) -> Bool {
            en < c.count && c[en] == byte
        }
        // Año como EXCEEDS_PAD de ISO_LOCAL_DATE: sin
        // signo, 4 dígitos; con signo, 4 a 10 y el «+»
        // solo fuera de 0000–9999 («+10000-…» y
        // «-0001-…» valen allí y aquí el feed firmado
        // se rechazaba entero como fecha no válida).
        var base = 0
        var signoAno = 1
        var conSigno = false
        if es(0, 43) || es(0, 45) {                       // + -
            conSigno = true
            signoAno = c[0] == 43 ? 1 : -1
            base = 1
        }
        var digitosAno = 0
        while base + digitosAno < c.count,
              (48...57).contains(Int(c[base + digitosAno])) {
            digitosAno += 1
        }
        guard conSigno ? (4...10).contains(digitosAno)
                       : digitosAno == 4,
              let anoCrudo = digitos(base, digitosAno),
              anoCrudo <= 999_999_999,
              !(conSigno && signoAno > 0 && anoCrudo <= 9999)
        else { return nil }
        let ano = signoAno * anoCrudo
        base += digitosAno
        guard c.count >= base + 13,
              es(base, 45),                                // -
              let mes = digitos(base + 1, 2), es(base + 3, 45),
              let dia = digitos(base + 4, 2),
              es(base + 6, 84) || es(base + 6, 116),       // T/t
              let hora = digitos(base + 7, 2), es(base + 9, 58),
              let minuto = digitos(base + 10, 2)
        else { return nil }
        var i = base + 12
        var segundo = 0
        var fraccion = 0.0
        if es(i, 58) {                                     // :ss
            guard let s = digitos(i + 1, 2) else { return nil }
            segundo = s
            i += 3
            if es(i, 46) {                                 // .fff
                var digitosFraccion = 0
                var valor = 0
                var j = i + 1
                while j < c.count, (48...57).contains(Int(c[j])) {
                    digitosFraccion += 1
                    guard digitosFraccion <= 9 else { return nil }
                    valor = valor * 10 + Int(c[j] - 48)
                    j += 1
                }
                guard digitosFraccion >= 1 else { return nil }
                fraccion = Double(valor)
                    / pow(10.0, Double(digitosFraccion))
                i = j
            }
        }
        // ISO_OFFSET_DATE_TIME es parseCaseInsensitive
        // y su offset parseLenient: «t»/«z» minúsculas
        // y offset sin dos puntos (+0100, +010000)
        // valen allí; aquí el feed entero se rechazaba
        // como fecha no válida.
        var offsetSegundos = 0
        if es(i, 90) || es(i, 122) {                       // Z/z
            i += 1
        } else if es(i, 43) || es(i, 45) {                 // + -
            let signo = c[i] == 43 ? 1 : -1
            guard let oh = digitos(i + 1, 2) else { return nil }
            i += 3
            var om = 0, os = 0
            if es(i, 58) {
                guard let m = digitos(i + 1, 2) else { return nil }
                om = m
                i += 3
                if es(i, 58) {
                    guard let s = digitos(i + 1, 2) else { return nil }
                    os = s
                    i += 3
                }
            } else if let m = digitos(i, 2) {
                om = m
                i += 2
                if let s = digitos(i, 2) {
                    os = s
                    i += 2
                }
            }
            guard om <= 59, os <= 59 else { return nil }
            offsetSegundos = signo * (oh * 3600 + om * 60 + os)
            guard abs(offsetSegundos) <= 18 * 3600 else { return nil }
        } else {
            return nil
        }
        guard i == c.count,
              (1...12).contains(mes), hora <= 23,
              minuto <= 59, segundo <= 59
        else { return nil }
        let bisiesto = ano % 4 == 0 && (ano % 100 != 0 || ano % 400 == 0)
        let diasMes = [31, bisiesto ? 29 : 28, 31, 30, 31, 30,
                       31, 31, 30, 31, 30, 31][mes - 1]
        guard dia >= 1, dia <= diasMes else { return nil }
        // Días desde 1970-01-01 (algoritmo civil de
        // Hinnant), sin depender del calendario local.
        let y = mes <= 2 ? ano - 1 : ano
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (mes + 9) % 12
        let doy = (153 * mp + 2) / 5 + dia - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let dias = era * 146097 + doe - 719468
        let epoch = Double(dias) * 86400
            + Double(hora * 3600 + minuto * 60 + segundo
                     - offsetSegundos)
            + fraccion
        return Date(timeIntervalSince1970: epoch)
    }

    /// `objetoEvaluacion` ya parseado y con la
    /// guarda de profundidad pasada (r95):
    /// sincronizar lo parseaba para juzgar
    /// firma/serial y aquí se volvía a
    /// acotar y parsear entero (hasta
    /// 16 MiB) para lo mismo.
    private static func analizar(
        feed: Data, evaluacion: Data,
        serial: Int64,
        objetoEvaluacion: [String: Any]? = nil
    ) -> Instantanea {
        let objetoParseado: [String: Any]?
        if let objetoEvaluacion {
            objetoParseado = objetoEvaluacion
        } else if jsonAcotado(evaluacion) {
            objetoParseado = try? JSONSerialization
                .jsonObject(with: evaluacion)
                as? [String: Any]
        } else {
            objetoParseado = nil
        }
        guard jsonAcotado(feed),
              let objeto = objetoParseado else {
            return Instantanea(firmaVerificada: false, canal: "",
                               generadoEl: "", serial: serial, entradas: [],
                               error: "Respuesta del verificador ilegible.")
        }
        // El kit crudo del feed firmado, como
        // parseSnapshot: el eval puede no traer size ni
        // min_app_version y salen del kit (con tamano 0
        // la descarga saltaba el chequeo de tamaño).
        // Solo el de los títulos que van a ser entrada
        // (los primeros 5.000 válidos y únicos del eval,
        // el mismo tope de abajo): en 16 MiB caben
        // ~524.000 kits mínimos y el mapa entero retenía
        // medio millón de claves/diccionarios al abrir
        // Ajustes, antes incluso de reverificar la firma
        // de la caché guardada (r83).
        // title_id objeto/array no se serializa (r86):
        // su texto JSON empieza por «{»/«[» y nunca
        // es hex16 ni «fixes», pero `textoOpt` lo
        // serializaba con presupuesto de 8.192 por
        // fila en los dos bucles sin tope de filas
        // de abajo (cientos de miles en la caché
        // antes de reverificar la firma, la clase
        // de r84 en el campo que faltaba). Cadena y
        // número sí, como optString.
        func tituloOpt(_ valor: Any?) -> String? {
            if valor is [Any] || valor is [String: Any] {
                return nil
            }
            return textoOpt(valor)
        }
        var titulosEntrada: Set<String> = []
        // Una sola pasada por entries (r93): la
        // primera recogía títulos y la segunda
        // re-escaneaba las cientos de miles de
        // filas del eval (16 MiB) repitiendo
        // tituloOpt/recorte/esFixes/uppercased por
        // fila para quedarse con los mismos
        // primeros 5.000 válidos únicos. Se guardan
        // esos (≤5.000 referencias) y la segunda
        // pasada va sobre ellos. Sin compactMap
        // ansioso (r89) y esTitleID solo con 16
        // bytes: su count de grafemas recorría
        // entero un title_id de megas por fila.
        var validos: [(clave: String, tid: String,
                       elemento: [String: Any])] = []
        for elementoCrudo in objeto["entries"] as? [Any] ?? [] {
            guard let elemento = elementoCrudo
                    as? [String: Any],
                  let tid = tituloOpt(elemento["title_id"])
                    .map(ModKits.recortarJava), !tid.isEmpty
            else { continue }
            let esDeFixes = esFixes(tid)
            guard esDeFixes
                    || (tid.utf8.count == 16
                        && FormatoPncV2.esTitleID(tid))
            else { continue }
            let clave = esDeFixes ? "fixes"
                : mayusculasASCII(tid)
            guard titulosEntrada.insert(clave).inserted
            else { continue }
            validos.append((clave, tid, elemento))
            if validos.count >= 5000 { break }
        }
        var crudoPorTitulo: [String: [String: Any]] = [:]
        // Sin títulos buscados no se parsea el feed
        // (r92): 16 MiB de JSON se materializaban
        // para un mapa que nadie podía usar.
        if !titulosEntrada.isEmpty,
           let objetoFeed = try? JSONSerialization
                .jsonObject(with: feed) as? [String: Any],
           let kits = objetoFeed["kits"] as? [Any] {
            // optJSONArray + optJSONObject del original:
            // un elemento que no es objeto se salta, no
            // tumba el array entero (con el cast a
            // [[String: Any]] un número entre los kits
            // perdía todos los crudos de respaldo).
            for kitCrudo in kits {
                guard let kit = kitCrudo as? [String: Any]
                else { continue }
                // trim() de Java, como parseSnapshot: un
                // title_id con salto vale allí y el crudo
                // no casaba aquí; con NBSP, al revés.
                guard let tid = tituloOpt(kit["title_id"])
                        .map(ModKits.recortarJava),
                      !tid.isEmpty else { continue }
                // Sin subir megas (r90): la clave solo
                // puede casar con «fixes» o un hex16
                // ya validado, y uppercased() copiaba
                // entero un title_id enorme de cada
                // kit (cientos de miles en 16 MiB)
                // antes de mirar si estaba buscado;
                // 64 bytes cubren hasta la ligadura
                // que se expande a hex16.
                let esDeFixesKit = esFixes(tid)
                guard esDeFixesKit || tid.utf8.count <= 64
                else { continue }
                let claveCrudo = esDeFixesKit
                    ? "fixes" : tid.uppercased()
                // El primero manda, como en las
                // entradas (r86): con el título
                // repetido en el feed, el crudo de
                // respaldo (tamaño/versión mínima)
                // salía del último kit y la entrada
                // del primero.
                if titulosEntrada.contains(claveCrudo),
                   crudoPorTitulo[claveCrudo] == nil {
                    crudoPorTitulo[claveCrudo] = kit
                    // Completo, fuera (r92): el bucle
                    // seguía hasta el último de los
                    // ~524.000 kits mínimos aunque los
                    // ≤5.000 buscados ya estuvieran
                    // (el primero manda, ya guardado).
                    if crudoPorTitulo.count
                        == titulosEntrada.count { break }
                }
            }
        }
        func textoNoVacio(_ valor: Any?) -> String? {
            // optNullable: número/booleano cuenta como
            // presente con su texto, vacío no.
            guard let texto = textoOpt(valor), !texto.isEmpty
            else { return nil }
            return texto
        }
        var entradas: [Entrada] = []
        // Sobre los válidos de la primera pasada
        // (r93), en el mismo orden y con la primera
        // de cada título mandando.
        for (clave, tid, elemento) in validos {
            // Fuera de 0…2 no es un nivel que esta app
            // sepa enseñar ni juzgar: como sin firmar,
            // que es el lado que pide el sí.
            let nivelCrudo = KitsPnk.nivelConfianza(
                texto: textoOpt(elemento["tier"])
                    ?? "unsigned",
                nivel: KitsPnk.enteroJSON(
                    elemento["tier_level"])
                    .map { Int(clamping: $0) })
            let crudo = crudoPorTitulo[clave]
            // optLong("size", optLong("size_bytes")) del
            // eval y, si sale 0, del kit crudo; y
            // min_app_version vacío es ausente
            // (optNullable) y también cae al crudo.
            var tamano = max(0, enteroOptLong(elemento["size"])
                ?? enteroOptLong(elemento["size_bytes"]) ?? 0)
            if tamano == 0, let crudo {
                tamano = max(0, enteroOptLong(crudo["size"])
                    ?? enteroOptLong(crudo["size_bytes"]) ?? 0)
            }
            let versionMinima = textoNoVacio(
                elemento["min_app_version"])
                ?? crudo.flatMap {
                    textoNoVacio($0["min_app_version"])
                }
            // Nombre/versión se pintan (lista y diálogo
            // de kit sin firmar): sin sanear, un U+202E
            // los disfrazaba, y prefix(n) conserva entero
            // un grafema de marcas de 200 KB (gemelo
            // r54-ui en el feed, r55). La URL y la acción
            // son de máquina: solo tope de bytes.
            entradas.append(Entrada(
                titleID: clave,
                nombre: textoSeguroAcotado(
                    textoOpt(elemento["name"]) ?? tid,
                    maximo: 128),
                version: textoSeguroAcotado(
                    textoOpt(elemento["kit_version"]) ?? "",
                    maximo: 64),
                urlDescarga: textoAcotado(
                    textoOpt(elemento["download_url"]) ?? "",
                    maximo: 2048),
                // Acotado a 65 (r56): era el único campo
                // de máquina sin tope de r55 y se guardaba
                // entero (megabytes) y se bajaba a
                // minúsculas en cada clave; 65 sigue sin
                // pasar esHex64, no fabrica un válido.
                sha256: textoAcotado(
                    textoOpt(elemento["sha256"]) ?? "",
                    maximo: 65).lowercased(),
                tamano: tamano,
                usable: KitsPnk.esBoolJSON(
                    elemento["usable"], true),
                versionMinimaApp: versionMinima.map {
                    textoAcotado($0, maximo: 64)
                },
                nivelConfianza: (0...2).contains(nivelCrudo)
                    ? nivelCrudo : 2,
                accion: textoAcotado(
                    textoOpt(elemento["action"]) ?? "",
                    maximo: 64),
                versionInstalada:
                    textoOpt(elemento["installed_version"])
                    .map {
                        textoSeguroAcotado($0, maximo: 64)
                    }))
            if entradas.count >= 5000 { break }
        }
        return Instantanea(
            firmaVerificada: KitsPnk.esBoolJSON(
                objeto["signature_verified"], true),
            canal: textoSeguroAcotado(
                textoOpt(objeto["channel"]) ?? "",
                maximo: 64),
            generadoEl: textoAcotado(
                textoOpt(objeto["generated_at"]) ?? "",
                maximo: 64),
            // Sin repetidos: titleID es el id del ForEach.
            serial: serial, entradas: sinDuplicados(entradas),
            error: textoOpt(objeto["error"])
                .map {
                    textoSeguroAcotado($0, maximo: 512)
                })
    }

    /// Claves raíz del bundle + delegaciones/revocaciones bajadas, al
    /// verificador. Sin claves raíz todo kit queda tier 2, como antes.
    /// Devuelve el resultado: quien verifica o instala tiene
    /// que mirarlo, no descartarlo.
    private static func aplicarConfianza(
        delegaciones: Data?,
        revocaciones: Data?
    ) -> KitsPnk.Resultado {
        let raiz = Bundle.main.url(forResource: "root_keys",
                                   withExtension: "toml")
            .flatMap { try? Data(contentsOf: $0) }
        return KitsPnk.fijarConfianza(clavesRaiz: raiz,
                                      delegaciones: delegaciones,
                                      revocaciones: revocaciones)
    }

    /// Delegaciones/revocaciones guardadas. Ausente = nil;
    /// presente pero ilegible o pasado de tope NO es
    /// ausente: tratarlo como nil limpiaba las
    /// revocaciones en memoria y un kit revocado volvía
    /// a salir de confianza. Eso lanza y no se aplica nada.
    private static func confianzaGuardada() throws -> (Data?, Data?) {
        // Como enlace, delegaciones/revocaciones salían
        // de la carpeta apuntada: un suelo de confianza
        // plantado ahí verificaba kits como de confianza.
        guard !PartidasJuegoView.esEnlace(carpetaCache())
        else {
            throw ErrorFeed.mensaje(
                "La carpeta de confianza del feed es un "
                + "enlace simbólico: no se verifica ningún "
                + "kit sin ella.")
        }
        func leer(_ nombre: String) throws -> Data? {
            let archivo = archivoCache(nombre)
            // El archivo mismo como enlace: la carpeta se
            // miraba, pero delegaciones/revocaciones se
            // leían de la carpeta apuntada y un suelo de
            // confianza plantado ahí verificaba kits.
            // Antes que fileExists: un enlace roto no
            // «existe» siguiéndolo y se trataba como
            // ausente, perdiendo las revocaciones en
            // silencio (r60).
            guard !PartidasJuegoView.esEnlace(archivo) else {
                throw ErrorFeed.mensaje(
                    "La confianza guardada del feed (\(nombre)) "
                    + "es un enlace simbólico: no se verifica "
                    + "ningún kit sin ella. Busca kits de nuevo "
                    + "para reponerla.")
            }
            guard FileManager.default.fileExists(
                atPath: archivo.path) else { return nil }
            guard let datos = archivo.datosSiNoPasaDe(maxConfianza)
            else {
                throw ErrorFeed.mensaje(
                    "La confianza guardada del feed (\(nombre)) "
                    + "no se pudo leer o pasa de 4 MiB: no se "
                    + "verifica ningún kit sin ella. Busca kits "
                    + "de nuevo para reponerla.")
            }
            return datos
        }
        return (try leer("delegations.toml"),
                try leer("revocations.toml"))
    }

    /// Las delegaciones/revocaciones de la última sincronización,
    /// guardadas junto al feed. Un 404 («no hay») no borra las de
    /// antes, como el `applyRemote` del original.
    private static func guardarConfianza(delegaciones: Data?,
                                         revocaciones: Data?) throws {
        guard !PartidasJuegoView.esEnlace(carpetaCache())
        else {
            throw ErrorFeed.mensaje(
                "La carpeta de confianza del feed es un "
                + "enlace simbólico: no se ha aceptado esta "
                + "búsqueda.")
        }
        do {
            try FileManager.default.createDirectory(
                at: carpetaCache(), withIntermediateDirectories: true)
            // Y otra vez tras crear, como carpeta() de
            // ModKits: lo creado no puede ser un enlace.
            guard !PartidasJuegoView.esEnlace(carpetaCache())
            else {
                throw ErrorFeed.mensaje(
                    "La carpeta de confianza del feed es un "
                    + "enlace simbólico: no se ha aceptado esta "
                    + "búsqueda.")
            }
            // Revocaciones primero: un corte entre las dos
            // dejaba delegaciones nuevas con revocaciones
            // viejas, y un kit revocado en el documento
            // nuevo seguía de confianza sin red hasta la
            // próxima búsqueda. Al revés, el corte deja
            // revocaciones nuevas con delegaciones viejas:
            // puede rechazar un kit nuevo, nunca aceptar
            // uno revocado.
            if let revocaciones {
                try revocaciones.write(
                    to: archivoCache("revocations.toml"),
                    options: .atomic)
            }
            if let delegaciones {
                try delegaciones.write(
                    to: archivoCache("delegations.toml"),
                    options: .atomic)
            }
        } catch {
            throw ErrorFeed.mensaje(
                "No se pudieron guardar las delegaciones/"
                + "revocaciones del feed: no se ha aceptado "
                + "esta búsqueda, para no verificar kits con "
                + "la confianza vieja en la próxima sesión.")
        }
    }

    /// Reaplica la confianza guardada antes de verificar/instalar un
    /// kit (del feed, importado a mano o al construir): claves raíz
    /// + delegaciones/revocaciones de la última sincronización.
    /// Sin red; si nunca se sincronizó, solo las claves raíz del
    /// bundle. Lanza si la caché guardada no se puede leer; el
    /// resultado dice si el verificador la aceptó (o si ni está
    /// enlazado, `noEnlazado`).
    /// Ojo: la confianza es global y esto solo la aplica;
    /// quien juzgue después (verificar/instalar) tiene que
    /// hacerlo manteniendo KitsPnk.cerrojoConfianza desde
    /// esta aplicación hasta el juicio, como hacen los
    /// sitios de este archivo, o una sincronización
    /// concurrente puede cambiarla entre medias.
    static func aplicarConfianzaGuardada() throws -> KitsPnk.Resultado {
        // Mismo tope que al bajarlas: una caché tocada de
        // gigas se cargaba entera en cada instalación.
        let guardada = try confianzaGuardada()
        return aplicarConfianza(delegaciones: guardada.0,
                                revocaciones: guardada.1)
    }

    // MARK: Red (HTTPS, topes, redirecciones solo HTTPS)

    /// Respuesta única del monitor de red: el handler corre en la
    /// cola del monitor y puede llegar más de una vez; va con
    /// cerrojo, sin mutar una variable capturada desde código
    /// concurrente (aviso Swift 6 y carrera real sobre el «ya
    /// respondí»).
    private final class RespuestaRed: @unchecked Sendable {
        private let cerrojo = NSLock()
        private var respondido = false
        private var continuacion:
            CheckedContinuation<Bool, Never>?
        let monitor = NWPathMonitor()
        func guardar(
            _ continuacion: CheckedContinuation<Bool, Never>) {
            cerrojo.lock()
            if respondido {
                cerrojo.unlock()
                continuacion.resume(returning: false)
                return
            }
            self.continuacion = continuacion
            cerrojo.unlock()
        }
        func responder(_ valor: Bool) {
            cerrojo.lock()
            let primera = !respondido
            respondido = true
            let continuacion = self.continuacion
            self.continuacion = nil
            cerrojo.unlock()
            // Cancelar siempre (r96): si la tarea ya
            // venía cancelada, onCancel respondía
            // antes de guardar() y de start(), y al
            // arrancar después el monitor ya nadie lo
            // paraba —la segunda respuesta salía por
            // el guard sin cancelar—: un NWPathMonitor
            // vivo por comprobación cancelada así,
            // reteniendo esta respuesta para siempre.
            // cancel() repetido es inocuo.
            monitor.cancel()
            guard primera else { return }
            continuacion?.resume(returning: valor)
        }
    }

    private static func descargar(_ url: URL, maximo: Int) async throws -> Data {
        var peticion = URLRequest(url: url)
        peticion.timeoutInterval = 30
        // Acotada DURANTE la transferencia (como los kits de
        // mods): antes se bajaba entero y se medía después, y
        // un servidor podía mandar gigas hasta matar la app.
        // Su delegado también corta redirecciones fuera de HTTPS.
        // El anfitrión de la base que el jugador escribió
        // en Ajustes vale aunque sea de su red local (su
        // feed autoalojado, como en el original); un kit
        // del feed que apunte a otro anfitrión privado
        // sigue rechazado. Y solo en el puerto de su
        // base (r87): el mismo aparato en otro puerto
        // es otro servicio, no su feed.
        let baseJugador = URL(string: urlBase)
        let (datos, respuesta) = try await ModKits.descargarAcotado(
            peticion, maximo: maximo,
            anfitrionDelJugador: baseJugador?.host,
            puertoDelJugador: baseJugador?.port)
        if let http = respuesta as? HTTPURLResponse {
            guard (200...299).contains(http.statusCode) else {
                throw ErrorFeed.http(http.statusCode)
            }
            guard http.url?.scheme == "https" else {
                throw ErrorFeed.mensaje("La descarga salió de HTTPS: rechazada.")
            }
        }
        guard datos.count <= maximo else {
            throw ErrorFeed.mensaje(
                "La respuesta pasa de \(maximo >> 20) MB: rechazada.")
        }
        return datos
    }

    private static func descargarConReintentos(_ url: URL,
                                               maximo: Int) async throws -> Data {
        var ultimoError: Error?
        for _ in 0...2 {
            do { return try await descargar(url, maximo: maximo) }
            catch {
                if Task.isCancelled { throw error }
                ultimoError = error
            }
        }
        throw ultimoError ?? ErrorFeed.mensaje("No se pudo descargar.")
    }

    /// Opcional: un 404 es «no hay», cualquier otro fallo se dice.
    private static func descargarOpcional(_ url: URL,
                                          maximo: Int) async throws -> Data? {
        do {
            return try await descargar(url, maximo: maximo)
        } catch ErrorFeed.http(404) {
            return nil
        }
    }

    // MARK: Caché atómica

    private static func carpetaCache() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("kits-feed", isDirectory: true)
    }

    /// Donde baja el .pnk antes de instalarse: Caches,
    /// no Application Support. Es una descarga
    /// regenerable (su huella va en el feed firmado y
    /// se vuelve a bajar), y en Application Support
    /// entraba en la copia de seguridad y se quedaba
    /// para siempre si la app moría entre bajarlo y
    /// instalarlo o decir que no. Si iOS purga Caches
    /// entre la descarga y el sí del jugador, instalar
    /// lo detecta por la huella y se vuelve a bajar:
    /// nada instalado vive aquí.
    private static func carpetaPreparacion() -> URL {
        let base = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(
            "preparacion-kits", isDirectory: true)
    }

    /// La preparación de antes, en Application
    /// Support/kits-feed/preparacion: ningún kit
    /// preparado en memoria puede apuntar ahí (esta
    /// versión ya baja a Caches y un preparado no
    /// sobrevive al proceso), así que lo que quede es
    /// descarga abandonada en la copia de seguridad.
    /// Si es un enlace se quita el enlace, no lo
    /// apuntado.
    private static func podarPreparacionVieja() {
        guard !PartidasJuegoView.esEnlace(carpetaCache())
        else { return }
        let vieja = carpetaCache().appendingPathComponent(
            "preparacion", isDirectory: true)
        if FileManager.default.fileExists(atPath: vieja.path) {
            try? FileManager.default.removeItem(at: vieja)
        }
    }

    /// Preparados caducados en Caches: cada versión
    /// baja a un nombre nuevo (lleva la huella) y la
    /// abandonada —app muerta con el diálogo tier 2
    /// abierto, por ejemplo— se quedaba hasta que iOS
    /// purgara, ocupando hasta 64 MiB por kit. Fuera
    /// los de más de 7 días que no se estén bajando ni
    /// sean el que se pide ahora; uno a la espera del
    /// sí del jugador es de hoy y no se toca.
    private static func podarPreparacionCaducada(
        salvo destino: URL) {
        guard !PartidasJuegoView.esEnlace(
            carpetaPreparacion()) else { return }
        let limite = Date().addingTimeInterval(-7 * 24 * 3600)
        guard let hijos = hijosSuperficiales(
            carpetaPreparacion(), maximo: 4096)?.hijos
        else { return }
        for hijo in hijos
        where hijo.path != destino.path
            // ASCII: «.pn\u{212A}» bajaba a «.pnk» con
            // lowercased() y contaba como kit preparado
            // caducado que podar, como el kit de r53-ui
            // (r54).
            && minusculasASCII(hijo.pathExtension)
                == "pnk" {
            // Comprobar y borrar bajo el cerrojo: con la
            // foto de «bajando» de antes, una descarga que
            // empezaba después (acierto de caché que toca
            // la fecha y devuelve el archivo) veía cómo la
            // poda le borraba el preparado ya devuelto.
            cerrojoSincronizar.lock()
            if !kitsDescargando.contains(hijo.path) {
                // Solo el archivo regular: una carpeta
                // «algo.pnk» caducada se borraba recursiva.
                let valoresHijo = try? hijo.resourceValues(
                    forKeys: [.contentModificationDateKey,
                              .isRegularFileKey,
                              .isSymbolicLinkKey])
                let fecha = valoresHijo?.contentModificationDate
                if let fecha, fecha < limite,
                   valoresHijo?.isRegularFile == true,
                   valoresHijo?.isSymbolicLink != true {
                    try? FileManager.default.removeItem(at: hijo)
                }
            }
            cerrojoSincronizar.unlock()
        }
    }

    // Temporales de instalación abandonados (.tmp- de
    // desempaquetar/copiar, .bak- de la sustitución con
    // respaldo): un corte a mitad los dejaba en
    // Application Support y en la copia para siempre si
    // no se instalaba otro kit de ese juego, cada uno
    // con el kit entero. No se marcan fuera de la
    // copia: al renombrarlos a su sitio la marca
    // viajaría al kit instalado y lo excluiría a él.
    // Se podan por edad (>24 h, una instalación en
    // curso es de minutos) y el .bak- solo si su sitio
    // ya tiene kit: sin él, el respaldo es la copia
    // buena que la reparación de instalarKitPreparado
    // repone.
    private static let cerrojoPodaKits = NSLock()
    private static var ultimaPodaKits: Date?

    private static func podarTemporalesKits() {
        cerrojoPodaKits.lock()
        if let ultima = ultimaPodaKits {
            // Edad con suelo (r96): un reloj movido
            // atrás daba edad negativa, siempre
            // «< 3600», y la poda de temporales no
            // volvía a correr hasta que el reloj
            // alcanzaba el sello.
            let edad = Date().timeIntervalSince(ultima)
            if edad >= 0, edad < 3600 {
                cerrojoPodaKits.unlock()
                return
            }
        }
        ultimaPodaKits = Date()
        cerrojoPodaKits.unlock()
        let limite = Date().addingTimeInterval(-24 * 3600)
        for carpeta in [carpetaKits(),
                        carpetaKitsInstalados()] {
            guard !PartidasJuegoView.esEnlace(carpeta),
                  let hijos = hijosSuperficiales(
                      carpeta, maximo: 4096)?.hijos
            else { continue }
            for hijo in hijos {
                let nombre = hijo.lastPathComponent
                let bajo = ModKits.plegadoAPFS(nombre)
                let esTemporal = bajo.hasPrefix(".tmp-")
                let esRespaldo = bajo.hasPrefix(".bak-")
                guard esTemporal || esRespaldo else { continue }
                // El title ID del nombre (.tmp-<id>-<huella>,
                // .bak-<id>, y en kits/ con .pnk): el id no
                // lleva guion (hex o «fixes»).
                let id = String(nombre.dropFirst(5)
                    .split(separator: "-").first ?? "")
                // Ni tocar lo de una instalación en curso,
                // comprobando y borrando bajo el cerrojo en
                // el que ella se registra: la poda enumeraba
                // un .bak- viejo, la instalación lo reutilizaba
                // como respaldo del kit anterior (con su fecha
                // vieja) y la poda lo borraba; si la segunda
                // mitad fallaba, el rollback ya no podía
                // reponer el kit anterior.
                cerrojoSincronizar.lock()
                if !kitsDescargando.contains(
                    "instalar:" + id.lowercased()) {
                    var podar = true
                    if esRespaldo {
                        let sitio = carpeta.appendingPathComponent(
                            String(nombre.dropFirst(5)))
                        // En kits/ el respaldo es
                        // .bak-<id>-<huella>.pnk y su sitio
                        // el .pnk sin el prefijo; en
                        // kits-instalados, .bak-<id> y su
                        // sitio <id>: la misma cuenta vale.
                        // Sitio de verdad, no enlace a algo
                        // que existe ni del tipo contrario:
                        // fileExists a secas podaba el
                        // respaldo bueno con un enlace
                        // plantado en el sitio, y después
                        // instalar fallaba por el enlace ya
                        // sin copia que reponer (r62).
                        let valoresSitio = try? sitio
                            .resourceValues(forKeys: [
                                .isSymbolicLinkKey,
                                .isRegularFileKey,
                                .isDirectoryKey])
                        podar = valoresSitio?
                            .isSymbolicLink != true
                            && (carpeta.path
                                    == carpetaKits().path
                                ? valoresSitio?
                                    .isRegularFile == true
                                : valoresSitio?
                                    .isDirectory == true)
                    }
                    let fecha = (try? hijo.resourceValues(
                        forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate
                    if podar, let fecha, fecha < limite {
                        // En kits/ el temporal es archivo y
                        // en kits-instalados carpeta: una
                        // carpeta .tmp- plantada en kits/
                        // se podaba recursiva (r56).
                        if carpeta.path == carpetaKits().path {
                            _ = borrarSoloArchivo(hijo)
                        } else {
                            try? FileManager.default
                                .removeItem(at: hijo)
                        }
                    }
                }
                cerrojoSincronizar.unlock()
            }
        }
    }

    private static func archivoCache(_ nombre: String) -> URL {
        carpetaCache().appendingPathComponent(nombre)
    }

    private static func guardarCache(feed: Data, firmaHex: String,
                                     evaluacion: Data) throws {
        // Como enlace se escribía la caché en la carpeta
        // apuntada y excluirDeCopia marcaba esos archivos
        // ajenos fuera de la copia de seguridad.
        guard !PartidasJuegoView.esEnlace(carpetaCache())
        else {
            throw ErrorFeed.mensaje(
                "La carpeta de caché del feed es un enlace "
                + "simbólico: no se ha guardado la búsqueda.")
        }
        try FileManager.default.createDirectory(at: carpetaCache(),
                                                withIntermediateDirectories: true)
        guard !PartidasJuegoView.esEnlace(carpetaCache())
        else {
            throw ErrorFeed.mensaje(
                "La carpeta de caché del feed es un enlace "
                + "simbólico: no se ha guardado la búsqueda.")
        }
        try feed.write(to: archivoCache("feed.json"), options: .atomic)
        try Data(firmaHex.utf8).write(to: archivoCache("feed.json.sig"),
                                      options: .atomic)
        try evaluacion.write(to: archivoCache("feed.eval.json"),
                             options: .atomic)
        // Caché regenerable fuera de la copia; la
        // escritura atómica estrena archivo y la marca
        // no se hereda, así que se repite aquí (las
        // delegaciones/revocaciones de al lado sí van
        // en la copia: son el suelo de confianza).
        for nombre in ["feed.json", "feed.json.sig",
                       "feed.eval.json"] {
            RutasJuego.excluirDeCopia(archivoCache(nombre))
        }
    }
}
