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

    /// ¿Puede la app buscar kits nuevos? Solo con el sí del jugador.
    static var permitido: Bool {
        preferencias.bool(forKey: Clave.permitido)
    }

    /// ¿Ya respondió sí o no (configuración inicial o Ajustes)?
    static var respondido: Bool {
        preferencias.bool(forKey: Clave.respondido)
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
    static func ahoraNo() {
        preferencias.set(false, forKey: Clave.permitido)
        preferencias.set(true, forKey: Clave.respondido)
        BGTaskScheduler.shared.cancel(
            taskRequestWithIdentifier: identificadorTareaFondo)
    }

    /// Usar datos móviles además de Wi-Fi (apagado por defecto).
    static var datosMoviles: Bool {
        get { preferencias.bool(forKey: Clave.datosMoviles) }
        set { preferencias.set(newValue, forKey: Clave.datosMoviles) }
    }

    /// Qué kits se guardan por adelantado: «mine» (los de mis juegos),
    /// «all» (todos) o «build» (solo al construir), como el original.
    static var modo: String {
        get {
            let guardado = preferencias.string(forKey: Clave.modo) ?? "mine"
            return ["mine", "all", "build"].contains(guardado) ? guardado : "mine"
        }
        set { preferencias.set(newValue, forKey: Clave.modo) }
    }

    static var urlBase: String {
        let guardada = preferencias.string(forKey: Clave.urlBase)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let base = guardada.isEmpty ? urlBasePorDefecto : guardada
        return base.hasSuffix("/") ? base : base + "/"
    }

    /// Cambia la dirección del feed; solo HTTPS.
    static func fijarUrlBase(_ texto: String) throws {
        let limpia = texto.trimmingCharacters(in: .whitespaces)
        let base = limpia.isEmpty ? urlBasePorDefecto
            : (limpia.hasSuffix("/") ? limpia : limpia + "/")
        _ = try urlHTTPS(base)
        preferencias.set(base, forKey: Clave.urlBase)
    }

    static var ultimoError: String? {
        let error = preferencias.string(forKey: Clave.ultimoError) ?? ""
        return error.isEmpty ? nil : error
    }

    static var ultimaBusqueda: Date? {
        let ms = preferencias.double(forKey: Clave.ultimaBusqueda)
        return ms > 0 ? Date(timeIntervalSince1970: ms / 1000) : nil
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
    static func instantaneaGuardada() -> Instantanea? {
        guard let eval = try? Data(contentsOf: archivoCache("feed.eval.json")),
              let feed = try? Data(contentsOf: archivoCache("feed.json"))
        else { return nil }
        return analizar(feed: feed, evaluacion: eval,
                        serial: serialDe(feed: feed))
    }

    // MARK: Sincronizar (solo con permiso, o a petición expresa)

    /// Busca kits nuevos. Sin permiso no toca la red, salvo que el
    /// jugador lo pida ahora mismo (`aPeticionDelJugador`, el botón
    /// «Buscar ahora» de Ajustes, como `syncFeedManual` del original).
    /// `instaladosJSON` es la lista de kits instalados en el formato
    /// del verificador; vacía si aún no hay ninguno.
    static func sincronizar(aPeticionDelJugador: Bool = false,
                            instaladosJSON: String = "[]") async -> Instantanea {
        guard permitido || aPeticionDelJugador else {
            return Instantanea(firmaVerificada: false, canal: "",
                               generadoEl: "", serial: 0, entradas: [],
                               error: "La búsqueda de kits nuevos está apagada.")
        }
        do {
            let base = try urlHTTPS(urlBase)
            // Delegaciones y revocaciones: solo un 404 es «no hay»;
            // otro fallo se dice, no se esconde.
            var notaConfianza: String?
            var delegaciones: Data?
            var revocaciones: Data?
            do {
                delegaciones = try await descargarOpcional(
                    base.appendingPathComponent("delegations.toml"),
                    maximo: maxConfianza)
            } catch {
                notaConfianza = "No se pudieron bajar las delegaciones: \(texto(error))"
            }
            do {
                revocaciones = try await descargarOpcional(
                    base.appendingPathComponent("revocations.toml"),
                    maximo: maxConfianza)
            } catch {
                let nota = "No se pudieron bajar las revocaciones: \(texto(error))"
                notaConfianza = notaConfianza.map { $0 + "; " + nota } ?? nota
            }
            if delegaciones != nil || revocaciones != nil {
                aplicarConfianza(delegaciones: delegaciones,
                                 revocaciones: revocaciones)
                // Quedan guardadas: instalar un kit de la instantánea
                // en otra sesión del app necesita las mismas
                // delegaciones/revocaciones, no solo las claves raíz
                // (si no, un kit firmado por delegado saldría tier 2).
                guardarConfianza(delegaciones: delegaciones,
                                 revocaciones: revocaciones)
            }

            let feed = try await descargarConReintentos(
                base.appendingPathComponent("feed.json"), maximo: maxFeed)
            let firmaCruda = try await descargarConReintentos(
                base.appendingPathComponent("feed.json.sig"), maximo: maxFirma)
            let firmaHex = try normalizarFirma(firmaCruda)
            guard let feedTexto = String(data: feed, encoding: .utf8) else {
                throw ErrorFeed.mensaje("El feed no es texto legible.")
            }
            let resultado = KitsPnk.verificarFeed(
                feedJson: feedTexto, firmaHex: firmaHex,
                clavePublicaHex: "", instaladosJson: instaladosJSON)
            guard let evaluacion = resultado.json.data(using: .utf8),
                  let objeto = try? JSONSerialization.jsonObject(with: evaluacion)
                    as? [String: Any]
            else {
                throw ErrorFeed.mensaje("Respuesta del verificador ilegible.")
            }
            let verificada = objeto["signature_verified"] as? Bool ?? false
            let correcto = objeto["ok"] as? Bool ?? false
            guard verificada && correcto else {
                let motivo = objeto["error"] as? String
                    ?? "La firma del feed no se pudo verificar."
                throw ErrorFeed.mensaje(motivo)
            }
            let generadoEl = (objeto["generated_at"] as? String ?? "")
                .trimmingCharacters(in: .whitespaces)
            let serial = serialDe(feed: feed)
            if let rechazo = rechazoRollback(serial: serial,
                                             generadoEl: generadoEl) {
                throw ErrorFeed.mensaje(rechazo)
            }
            try guardarCache(feed: feed, firmaHex: firmaHex,
                             evaluacion: evaluacion)
            preferencias.set(max(preferencias.integer(forKey: Clave.ultimoSerial),
                                 Int(serial)), forKey: Clave.ultimoSerial)
            preferencias.set(generadoEl, forKey: Clave.ultimaFecha)
            preferencias.set(Date().timeIntervalSince1970 * 1000,
                             forKey: Clave.ultimaBusqueda)
            preferencias.set(notaConfianza ?? "", forKey: Clave.ultimoError)
            var instantanea = analizar(feed: feed, evaluacion: evaluacion,
                                       serial: serial)
            if let notaConfianza {
                instantanea = Instantanea(
                    firmaVerificada: instantanea.firmaVerificada,
                    canal: instantanea.canal,
                    generadoEl: instantanea.generadoEl,
                    serial: instantanea.serial,
                    entradas: instantanea.entradas, error: notaConfianza)
            }
            return instantanea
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
        return await withCheckedContinuation { continuacion in
            let respuesta = RespuestaRed()
            respuesta.monitor.pathUpdateHandler = { camino in
                respuesta.responder(continuacion,
                                    camino.status == .satisfied
                                        && !camino.isExpensive)
            }
            respuesta.monitor.start(
                queue: DispatchQueue(label: "pnk_feed.red"))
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
        let destino = carpetaPreparacion()
            .appendingPathComponent(nombreArchivo(entrada))
        if let datos = try? Data(contentsOf: destino),
           sha256Hex(datos) == entrada.sha256.lowercased() {
            return destino
        }
        var ultimoError: Error?
        for _ in 0...2 {
            do {
                let datos = try await descargar(url, maximo: maxKit)
                guard sha256Hex(datos) == entrada.sha256.lowercased() else {
                    throw ErrorFeed.mensaje(
                        "El kit descargado no coincide con su huella; se ha descartado.")
                }
                try FileManager.default.createDirectory(
                    at: destino.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try datos.write(to: destino, options: .atomic)
                return destino
            } catch {
                ultimoError = error
            }
        }
        throw ultimoError ?? ErrorFeed.mensaje("No se pudo descargar el kit.")
    }

    static func nombreArchivo(_ entrada: Entrada) -> String {
        let id = entrada.titleID.lowercased() == "fixes"
            ? "fixes" : entrada.titleID.uppercased()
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
        let archivo = try await descargarKit(
            entrada, aPeticionDelJugador: aPeticionDelJugador)
        aplicarConfianzaGuardada()
        let ficha = KitsPnk.verificarDetallado(ruta: archivo.path)
        func rechazar(_ motivo: String) -> ErrorFeed {
            // Como el staged del original: lo que no pasa, fuera.
            try? FileManager.default.removeItem(at: archivo)
            return ErrorFeed.mensaje(motivo)
        }
        guard ficha.correcto else {
            throw rechazar(ficha.error
                ?? "El verificador de kits rechazó este kit.")
        }
        let esFixes = entrada.titleID.lowercased() == "fixes"
        let esDeEsteJuego = esFixes
            ? ficha.titleID.lowercased() == "fixes"
            : ficha.titleID.uppercased() == entrada.titleID.uppercased()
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
                                ? entrada.version : ficha.version)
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
        guard preparado.nivelConfianza < 2 || permitirSinFirmar else {
            throw ErrorFeed.mensaje(
                "Este kit no está firmado: hace falta tu sí para instalarlo.")
        }
        // La huella se recasa justo antes de instalar: entre la
        // descarga y el sí del jugador el archivo no pudo cambiar.
        guard let datos = try? Data(contentsOf: preparado.archivo),
              sha256Hex(datos) == preparado.entrada.sha256.lowercased()
        else {
            throw ErrorFeed.mensaje(
                "El kit descargado ya no coincide con su huella; se ha descartado.")
        }
        aplicarConfianzaGuardada()
        let fm = FileManager.default
        let id = preparado.entrada.titleID.lowercased() == "fixes"
            ? "fixes" : preparado.entrada.titleID.uppercased()
        let carpetaInstalados = carpetaKitsInstalados()
        let destino = carpetaInstalados.appendingPathComponent(id, isDirectory: true)
        let temporal = carpetaInstalados.appendingPathComponent(
            ".tmp-\(id)-\(preparado.entrada.sha256.lowercased().prefix(12))",
            isDirectory: true)
        try? fm.removeItem(at: temporal)
        try fm.createDirectory(at: temporal, withIntermediateDirectories: true)
        let resultado = KitsPnk.instalar(
            ruta: preparado.archivo.path, destino: temporal.path,
            permitirSinFirmar: permitirSinFirmar)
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
        if let datosMeta = try? JSONSerialization.data(withJSONObject: meta) {
            try? datosMeta.write(
                to: temporal.appendingPathComponent(".installed.json"),
                options: .atomic)
        }
        // Sustitución con respaldo: antes se borraba el anterior y
        // si el movimiento fallaba no quedaba ningún kit instalado.
        let respaldo = carpetaInstalados.appendingPathComponent(
            ".bak-\(id)", isDirectory: true)
        try? fm.removeItem(at: respaldo)
        let habiaAnterior = fm.fileExists(atPath: destino.path)
        if habiaAnterior {
            do { try fm.moveItem(at: destino, to: respaldo) } catch {
                try? fm.removeItem(at: temporal)
                throw ErrorFeed.mensaje(
                    "No se pudo dejar el kit en su sitio: \(error.localizedDescription)")
            }
        }
        do {
            try fm.moveItem(at: temporal, to: destino)
        } catch {
            if habiaAnterior { try? fm.moveItem(at: respaldo, to: destino) }
            try? fm.removeItem(at: temporal)
            throw ErrorFeed.mensaje(
                "No se pudo dejar el kit en su sitio: \(error.localizedDescription)")
        }
        try? fm.removeItem(at: respaldo)
        // El .pnk, junto a los importados a mano: es el que el
        // constructor toma al construir este juego.
        let carpeta = carpetaKits()
        try fm.createDirectory(at: carpeta, withIntermediateDirectories: true)
        let archivoFinal = carpeta.appendingPathComponent(
            nombreArchivo(preparado.entrada))
        let copiaTemporal = carpeta.appendingPathComponent(
            ".tmp-\(nombreArchivo(preparado.entrada))")
        try? fm.removeItem(at: copiaTemporal)
        do {
            try datos.write(to: copiaTemporal, options: .atomic)
            if fm.fileExists(atPath: archivoFinal.path) {
                _ = try fm.replaceItemAt(archivoFinal, withItemAt: copiaTemporal)
            } else {
                try fm.moveItem(at: copiaTemporal, to: archivoFinal)
            }
        } catch {
            try? fm.removeItem(at: copiaTemporal)
            throw ErrorFeed.mensaje(
                "No se pudo guardar el kit en la app: \(error.localizedDescription)")
        }
        try? fm.removeItem(at: preparado.archivo)
        return archivoFinal
    }

    /// El jugador dijo no (p. ej. al diálogo tier 2): la descarga se
    /// descarta y no queda nada instalado a medias.
    static func descartarKitPreparado(_ preparado: KitPreparado) {
        try? FileManager.default.removeItem(at: preparado.archivo)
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
        default: return (error as NSError).localizedDescription
        }
    }

    private static func urlHTTPS(_ texto: String) throws -> URL {
        guard let url = URL(string: texto), url.scheme == "https",
              url.host != nil, url.user == nil, url.password == nil else {
            throw ErrorFeed.mensaje("La dirección del feed tiene que ser HTTPS.")
        }
        return url
    }

    private static func esHex64(_ texto: String) -> Bool {
        texto.count == 64 && texto.allSatisfy { $0.isHexDigit }
    }

    private static func sha256Hex(_ datos: Data) -> String {
        SHA256.hash(data: datos).map { String(format: "%02x", $0) }.joined()
    }

    /// La firma tal cual o en hexadecimal, como la normaliza el
    /// original: texto hex de 128 caracteres o los 64 bytes crudos.
    private static func normalizarFirma(_ datos: Data) throws -> String {
        // 64 bytes crudos que no son todo hex: la firma tal cual.
        if datos.count == 64,
           !datos.allSatisfy({ byte in
               let caracter = Character(UnicodeScalar(byte))
               return caracter.isHexDigit
           }) {
            return datos.map { String(format: "%02x", $0) }.joined()
        }
        if let texto = String(data: datos, encoding: .utf8) {
            let limpia = texto.trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if limpia.count == 128, limpia.allSatisfy({ $0.isHexDigit }) {
                return limpia
            }
        }
        throw ErrorFeed.mensaje("La firma del feed no es una firma Ed25519 válida de 64 bytes.")
    }

    private static func serialDe(feed: Data) -> Int64 {
        guard let objeto = try? JSONSerialization.jsonObject(with: feed)
                as? [String: Any] else { return 0 }
        if let numero = objeto["serial"] as? NSNumber {
            return numero.int64Value
        }
        // Sin serial, el original lee «version» como serial.
        if let numero = objeto["version"] as? NSNumber {
            return numero.int64Value
        }
        return 0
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
        let ultimoSerial = Int64(preferencias.integer(forKey: Clave.ultimoSerial))
        if serial < ultimoSerial {
            return "Feed anterior al ya aceptado (\(serial) < \(ultimoSerial)): rechazado."
        }
        let ultimaFecha = preferencias.string(forKey: Clave.ultimaFecha) ?? ""
        if !ultimaFecha.isEmpty, let anterior = fechaFeed(ultimaFecha),
           fecha < anterior {
            return "Feed con fecha anterior al ya aceptado: rechazado."
        }
        return nil
    }

    /// Fecha del feed como OffsetDateTime.parse del original:
    /// con o sin fracción de segundo y con Z u offset.
    private static func fechaFeed(_ texto: String) -> Date? {
        let conFraccion = ISO8601DateFormatter()
        conFraccion.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return conFraccion.date(from: texto)
            ?? ISO8601DateFormatter().date(from: texto)
    }

    private static func analizar(feed: Data, evaluacion: Data,
                                 serial: Int64) -> Instantanea {
        guard let objeto = try? JSONSerialization.jsonObject(with: evaluacion)
                as? [String: Any] else {
            return Instantanea(firmaVerificada: false, canal: "",
                               generadoEl: "", serial: serial, entradas: [],
                               error: "Respuesta del verificador ilegible.")
        }
        var entradas: [Entrada] = []
        for elemento in objeto["entries"] as? [[String: Any]] ?? [] {
            guard let tid = (elemento["title_id"] as? String)?
                    .trimmingCharacters(in: .whitespaces), !tid.isEmpty
            else { continue }
            let esFixes = tid.lowercased() == "fixes"
            guard esFixes || FormatoPncV2.esTitleID(tid.uppercased()) else {
                continue
            }
            entradas.append(Entrada(
                titleID: esFixes ? "fixes" : tid.uppercased(),
                nombre: elemento["name"] as? String ?? tid,
                version: elemento["kit_version"] as? String ?? "",
                urlDescarga: elemento["download_url"] as? String ?? "",
                sha256: (elemento["sha256"] as? String ?? "").lowercased(),
                tamano: (elemento["size"] as? NSNumber)?.int64Value ?? 0,
                usable: elemento["usable"] as? Bool ?? false,
                versionMinimaApp: elemento["min_app_version"] as? String,
                nivelConfianza: KitsPnk.nivelConfianza(
                    texto: elemento["tier"] as? String ?? "unsigned",
                    nivel: (elemento["tier_level"] as? NSNumber)?.intValue),
                accion: elemento["action"] as? String ?? "",
                versionInstalada: elemento["installed_version"] as? String))
        }
        return Instantanea(
            firmaVerificada: objeto["signature_verified"] as? Bool ?? false,
            canal: objeto["channel"] as? String ?? "",
            generadoEl: objeto["generated_at"] as? String ?? "",
            serial: serial, entradas: entradas,
            error: objeto["error"] as? String)
    }

    /// Claves raíz del bundle + delegaciones/revocaciones bajadas, al
    /// verificador. Sin claves raíz todo kit queda tier 2, como antes.
    private static func aplicarConfianza(delegaciones: Data?,
                                         revocaciones: Data?) {
        let raiz = Bundle.main.url(forResource: "root_keys",
                                   withExtension: "toml")
            .flatMap { try? Data(contentsOf: $0) }
        _ = KitsPnk.fijarConfianza(clavesRaiz: raiz,
                                   delegaciones: delegaciones,
                                   revocaciones: revocaciones)
    }

    /// Las delegaciones/revocaciones de la última sincronización,
    /// guardadas junto al feed. Un 404 («no hay») no borra las de
    /// antes, como el `applyRemote` del original.
    private static func guardarConfianza(delegaciones: Data?,
                                         revocaciones: Data?) {
        try? FileManager.default.createDirectory(
            at: carpetaCache(), withIntermediateDirectories: true)
        if let delegaciones {
            try? delegaciones.write(to: archivoCache("delegations.toml"),
                                    options: .atomic)
        }
        if let revocaciones {
            try? revocaciones.write(to: archivoCache("revocations.toml"),
                                    options: .atomic)
        }
    }

    /// Reaplica la confianza guardada antes de verificar/instalar un
    /// kit bajado: claves raíz + delegaciones/revocaciones de la
    /// última sincronización. Sin red; si nunca se sincronizó, solo
    /// las claves raíz del bundle.
    static func aplicarConfianzaGuardada() {
        aplicarConfianza(
            delegaciones: try? Data(contentsOf: archivoCache("delegations.toml")),
            revocaciones: try? Data(contentsOf: archivoCache("revocations.toml")))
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
        let monitor = NWPathMonitor()
        func responder(_ continuacion: CheckedContinuation<Bool, Never>,
                       _ valor: Bool) {
            cerrojo.lock()
            let primera = !respondido
            respondido = true
            cerrojo.unlock()
            guard primera else { return }
            monitor.cancel()
            continuacion.resume(returning: valor)
        }
    }

    private final class SoloHTTPS: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme == "https" ? request : nil)
        }
    }

    private static func descargar(_ url: URL, maximo: Int) async throws -> Data {
        var peticion = URLRequest(url: url)
        peticion.timeoutInterval = 30
        let sesion = URLSession(configuration: .ephemeral,
                                delegate: SoloHTTPS(), delegateQueue: nil)
        defer { sesion.finishTasksAndInvalidate() }
        let (datos, respuesta) = try await sesion.data(for: peticion)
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
            catch { ultimoError = error }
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

    private static func carpetaPreparacion() -> URL {
        carpetaCache().appendingPathComponent("preparacion", isDirectory: true)
    }

    private static func archivoCache(_ nombre: String) -> URL {
        carpetaCache().appendingPathComponent(nombre)
    }

    private static func guardarCache(feed: Data, firmaHex: String,
                                     evaluacion: Data) throws {
        try FileManager.default.createDirectory(at: carpetaCache(),
                                                withIntermediateDirectories: true)
        try feed.write(to: archivoCache("feed.json"), options: .atomic)
        try Data(firmaHex.utf8).write(to: archivoCache("feed.json.sig"),
                                      options: .atomic)
        try evaluacion.write(to: archivoCache("feed.eval.json"),
                             options: .atomic)
    }
}
