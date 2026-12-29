import Foundation

/// Puente Swift <-> motor (engine/puente/PeanutsMotor.h).
///
/// El motor real (núcleo Peanuts 0.2.3 + mitad Apple/Metal de
/// nxnative) enlaza en la app y el arranque real es
/// `ArranqueJuego.preparar` (VentanaJuego.swift → ArranqueHost.c):
/// ahí el env.txt se aplica con setenv antes de la precarga del
/// host, así que los DM_* llegan a los getenv del motor. Este
/// puente da estado/sonda/registro y,
/// con el juego en marcha, aplica en vivo lo que el motor relee
/// (`aplicarEnVivo`) y lee los contadores reales de fotogramas
/// (`fotogramasPresentados`, `tiemposFotograma`). Construir y
/// lanzar con solo el title ID siguen devolviendo el motivo en
/// español sin fingir nada: les faltan las rutas del contenedor.
enum PuenteMotor {
    struct Resultado {
        let codigo: Int32
        let mensaje: String
        var esCorrecto: Bool { codigo == PN_MOTOR_OK.rawValue }
        /// Enlazado, pero el arranque aún no está cableado.
        var sinArranque: Bool { codigo == PN_MOTOR_SIN_ARRANQUE.rawValue }
        var noEnlazado: Bool { codigo == PN_MOTOR_NO_ENLAZADO.rawValue }
    }

    static var versionOriginal: String {
        String(cString: pn_motor_version_original())
    }

    static var estadoTexto: String {
        String(cString: pn_motor_estado_texto())
    }

    /// El motor enlaza en la app (aunque el arranque no esté cableado).
    static var enlazado: Bool {
        pn_motor_estado() != PN_MOTOR_ESTADO_NO_ENLAZADO
    }

    /// Sonda JIT/memoria del puente: veredicto en español, sin matar
    /// el proceso si el JIT no está disponible.
    struct Sonda {
        let jitEjecutable: Bool
        let aliasRW: Bool
        let memoriaDisponible: UInt64
        let huellaFisica: UInt64
        let texto: String
    }

    static func sonda() -> Sonda {
        var cruda = pn_motor_sonda_t()
        _ = pn_motor_sonda(&cruda)
        // Redactado como el registro: el detalle se enseña y
        // se comparte desde Ayuda (sonda JIT/memoria).
        let detalle = redactar(
            withUnsafeBytes(of: &cruda.detalle) { crudo in
                textoDeBufferC(Array(crudo.bindMemory(to: CChar.self)))
            })
        let jit = cruda.ejecutar != 0
        let alias = cruda.alias_rw != 0
        let texto = detalle.isEmpty
            ? "Sonda sin veredicto: el puente no devolvió detalle."
            : detalle
        return Sonda(jitEjecutable: jit,
                     aliasRW: alias,
                     memoriaDisponible: cruda.memoria_disponible,
                     huellaFisica: cruda.huella_fisica,
                     texto: texto)
    }

    /// Construir un juego; titleID nil = «Construir todo» del original.
    static func construir(titleID: String?,
                          envTxt: String? = nil) -> Resultado {
        conCStringOpcional(titleID) { titulo in
            conCStringOpcional(envTxt) { env in
                llamar { error, capacidad in
                    pn_motor_construir(titulo, nil, env, error, capacidad)
                }
            }
        }
    }

    static func lanzar(titleID: String,
                       envTxt: String? = nil) -> Resultado {
        titleID.withCString { titulo in
            conCStringOpcional(envTxt) { env in
                llamar { error, capacidad in
                    pn_motor_lanzar(titulo, nil, env, error, capacidad)
                }
            }
        }
    }

    static func parar() -> Resultado {
        llamar { error, capacidad in
            pn_motor_parar(error, capacidad)
        }
    }

    // Sin aplicarEnv (r26, decisión con evidencia): sus
    // únicos llamadores salieron con la integración Codex y
    // el símbolo C del puente solo guardaba el env en una
    // lista que nadie consulta, devolviendo SIN_ARRANQUE;
    // el env real viaja en el envTxt de
    // ArranqueJuego.preparar (VentanaJuego.swift) y lo aplica
    // ArranqueHost con setenv. En r27 se retiraron también
    // el símbolo C (engine/puente) y su raíz/exportado en
    // project.yml, el generador y la trie del workflow.

    // MARK: En vivo (juego en marcha) y contadores reales
    //
    // Símbolos del motor ya enlazados, declarados con @_silgen_name
    // porque no están en la cabecera puente: dm_gfx_ctl_env es la
    // tabla de control en vivo de front_adaptador.m (la misma que
    // lee vka_env_str/nxhost_env_str, tanda 39: guarda el valor,
    // hace setenv y sube vka_env_gen para que los lectores con
    // caché relean); dm_setting_live es lo que el front iOS aplica
    // al instante (DM_OPMODE, DM_VIEWPORT_*, DM_SHOW_FPS,
    // DM_RUMBLE…); nxhost_fps_* y dm_motion_sens son los ajustes
    // que el panel en el juego del original cambia en vivo
    // (hle_fpslock.c, hle_hid.c). Lo que el motor solo lee al
    // arrancar (la mayoría de DM_*) no se vuelve vivo por pasar
    // por aquí: queda en el entorno y manda en el próximo arranque.

    /// Aplica una clave en vivo: tabla de control + setenv, el
    /// ajuste instantáneo del front si lo tiene, y el setter
    /// específico de fps/movimiento si la clave es una de esas.
    /// Devuelve true si algo lo aplica al instante (front o
    /// setter); false = queda fijado en el entorno, sin lector
    /// en vivo conocido.
    @discardableResult
    static func aplicarEnVivo(clave: String, valor: String) -> Bool {
        clave.withCString { c in
            valor.withCString { v in dm_gfx_ctl_env(c, v) }
        }
        var alInstante = clave.withCString { c in
            valor.withCString { v in dm_setting_live(c, v) }
        }
        switch clave {
        case "DM_FPS_LIMIT":
            nxhost_fps_limit_set(Int32(valor) ?? 0); alInstante = true
        case "DM_FPS_HOLD60":
            nxhost_fps_hold60_set((Int32(valor) ?? 0) != 0 ? 1 : 0)
            alInstante = true
        case "DM_FPS_DECOUPLE":
            nxhost_fps_decouple_set((Int32(valor) ?? 1) != 0 ? 1 : 0)
            alInstante = true
        case "DM_MOTION_SENS":
            // Coma decimal aceptada, como el lector del
            // motor al arrancar (r21): un valor guardado
            // «0,75» de una versión anterior llegaba aquí
            // y Float() lo rechazaba, sin aplicar nada en
            // vivo aunque se dijera al instante (r50).
            let conPunto = valor.contains(".") ? valor
                : valor.replacingOccurrences(of: ",", with: ".")
            if let f = Float(conPunto), f.isFinite, f > 0 {
                dm_motion_sens(f)
            }
            alInstante = true
        default:
            break
        }
        return alInstante
    }

    /// Fotogramas presentados de verdad (nvn_mtl.m
    /// mtl_present_count: los que llegaron a pantalla, no los
    /// que el display link fusionó). 0 antes del primer present.
    static var fotogramasPresentados: UInt64 { mtl_present_count() }

    /// Fotogramas del guest (hle_os.c dm_guest_frame: +1 por
    /// present del host). Sirve de respaldo si el present de
    /// Metal aún no contó ninguno.
    static var fotogramasGuest: UInt64 { dm_guest_frame() }

    /// Intervalos entre fotogramas presentados del anillo del
    /// host (peanuts_frametime.c pn_ft_read, el mismo que lee el
    /// overlay del original por Bridge.frameTimes), en ms, del
    /// más viejo al más nuevo. El present de Metal lo alimenta
    /// con peanuts_tick por fotograma del juego mostrado
    /// (nvn_mtl.m; pn_ft_note va dentro del tick), así que tras
    /// los primeros presents trae el frametime real y manda
    /// sobre el muestreo del overlay.
    static func tiemposFotograma(maximo: Int = 512) -> [Float] {
        // Un máximo negativo o mayor que Int32 atrapaba
        // al reservar/convertir (r55).
        let maximo = min(max(maximo, 0), 65_536)
        guard maximo > 0 else { return [] }
        var bufer = [Float](repeating: 0, count: maximo)
        let n = bufer.withUnsafeMutableBufferPointer { puntero in
            pn_ft_read(puntero.baseAddress, Int32(maximo))
        }
        guard n > 0 else { return [] }
        // Un intervalo NaN/infinito/negativo del anillo llegaba
        // a la píldora y Int(inf.rounded()) crasheaba al pintar
        // el 1 % más bajo: solo intervalos reales de fotograma.
        return Array(bufer.prefix(min(Int(n), maximo)))
            .filter { $0.isFinite && $0 > 0 && $0 < 1000 }
    }


    /// Pausa real del panel, la secuencia suspend_apply del
    /// original (input_android.c nxhost_lifecycle 4/5) con las
    /// piezas que iOS ya enlaza: foco fuera→fondo, audio y
    /// gráficos suspendidos, reloj guest congelado (motivo 5,
    /// propio del panel: 1 es segundo plano y el front lo
    /// descongela al volver, 2 teclado, 3/4 gráficos), hilos
    /// guest parados en su próximo SVC, watchdog en espera y
    /// aviso al runtime companion. Reanudar es la inversa.
    /// No es un «volver a la biblioteca»: el proceso sigue con
    /// este juego, como en Android.
    static func pausar() {
        dm_focus_set(2); dm_focus_set(3)
        dm_audio_suspend(1)
        guest_clock_freeze_for(5, 1)
        dm_gfx_suspend(1)
        dm_guest_suspend(1)
        crash_watch_hold(1)
        peanuts_lifecycle(1)
        "pausa desde el panel en el juego".withCString {
            pn_arranque_nota($0)
        }
    }

    static func reanudar() {
        peanuts_lifecycle(0)
        crash_watch_hold(0)
        dm_guest_suspend(0)
        dm_gfx_suspend(0)
        guest_clock_freeze_for(5, 0)
        dm_audio_suspend(0)
        dm_focus_set(2); dm_focus_set(1)
        "reanudar desde el panel en el juego".withCString {
            pn_arranque_nota($0)
        }
    }

    /// Huella física del proceso (para la píldora del overlay),
    /// cacheada 5 s: la sonda completa mapea/ejecuta una página
    /// y deja línea en el registro, no es para cada redibujo.
    private static var huellaCache: (Date, UInt64)?
    private static let cerrojoHuella = NSLock()
    static func huellaFisica() -> UInt64 {
        // Sin cerrojo, dos hilos leían/escribían la
        // tupla a la vez (r55).
        cerrojoHuella.lock()
        defer { cerrojoHuella.unlock() }
        if let (cuando, valor) = huellaCache,
           Date().timeIntervalSince(cuando) < 5 {
            return valor
        }
        let valor = sonda().huellaFisica
        huellaCache = (Date(), valor)
        return valor
    }

    static func registro() -> String {
        let necesarios = pn_motor_registro(nil, 0)
        guard necesarios > 0 else { return "" }
        // Tope de reserva: un tamaño absurdo del puente
        // intentaba reservar gigabytes desde un menú.
        let tope = 4 << 20
        var buffer = [CChar](repeating: 0,
                             count: min(necesarios, tope) + 1)
        _ = pn_motor_registro(&buffer, buffer.count)
        let texto = redactar(textoDeBufferC(buffer))
        return necesarios > tope
            ? texto + "\n[registro truncado a 4 MB]"
            : texto
    }

    /// El registro solo se lee para compartirlo (sus cuatro
    /// llamadores son hojas de compartir) y el motor escribe
    /// rutas absolutas y líneas de entorno: sin esto, compartir
    /// el registro mandaba la ruta del contenedor con su UUID,
    /// la carpeta de iCloud elegida y el DM_UID/DM_USER del
    /// jugador a quien lo recibiera, sin que la hoja lo dijera
    /// ni hubiera forma de verlo antes. Se oculta eso y se
    /// conserva el resto, que es lo que sirve para diagnosticar.
    private static func redactar(_ texto: String) -> String {
        var salida = texto
        let casa = NSHomeDirectory()
        if !casa.isEmpty, salida.contains(casa) {
            salida = salida.replacingOccurrences(
                of: "/private" + casa, with: "~")
            salida = salida.replacingOccurrences(of: casa, with: "~")
        }
        if salida.contains("/var/mobile/Containers/") {
            salida = salida.replacingOccurrences(
                of: "(?:/private)?/var/mobile/Containers/"
                    // Blanco ASCII, no \\s de ICU: un NBSP
                    // en el tramo paraba la redacción y la
                    // cola de la ruta salía en claro (r53).
                    + "[^/ \\t\\r\\n]+/[^/ \\t\\r\\n]+"
                    + "/[^/ \\t\\r\\n]+",
                with: "«contenedor»", options: .regularExpression)
        }
        if salida.contains("Mobile Documents/") {
            salida = salida.replacingOccurrences(
                of: "(?:/private)?/var/mobile/Library/"
                    + "Mobile Documents/[^ \\t\\r\\n]+",
                with: "«iCloud»", options: .regularExpression)
        }
        if salida.contains("Library/CloudStorage/")
            || salida.contains("Library/LiveFiles/") {
            salida = salida.replacingOccurrences(
                of: "(?:/private)?/var/mobile/Library/"
                    + "(?:CloudStorage|LiveFiles)/[^/ \t\r\n]+"
                    + "(?:/[^/ \t\r\n]+)?",
                with: "«archivos»", options: .regularExpression)
        }
        // DM_USERS lleva TODOS los usuarios
        // («<uid>:<nombre>,…», lineasEntornoUsuario) y la
        // carpeta de partida lleva el uid en la ruta
        // (saves/<id>_user_<uid>): redactar solo
        // DM_UID/DM_USER dejaba los ID y nombres de todos
        // en el registro compartido, contra lo que dice
        // la hoja («tu ID de jugador va oculto»). Hasta
        // el fin de línea: un nombre con espacios no
        // deja el apellido fuera.
        // También entre comillas o con «:» («"DM_UID":
        // "…"», «DM_UID = …»): solo CLAVE= dejaba el
        // valor en claro en un volcado JSON o con
        // espacios (r73).
        for clave in ["DM_USERS", "DM_USER", "DM_UID",
                      "PN_NEXTENDO_TOKEN", "PN_NEXTENDO_PIN",
                      "PN_NEXTENDO_PID",
                      "PN_NEXTENDO_SERVER",
                      "PN_NEXTENDO_COUNTRY",
                      "PN_NEXTENDO_NAT", "DM_COOP_ROOM",
                      "DM_COOP_JOIN", "DM_COOP_RELAY"]
        // Sin distinguir caja (r74): «"dm_uid": "…"» o
        // dm_coop_join=… salían en claro; la puerta
        // contains también va sin caja o ni se intentaba.
        where salida.range(of: clave,
                           options: .caseInsensitive) != nil {
            salida = salida.replacingOccurrences(
                of: "\"?" + clave + "\"?[ \\t]*[:=][^\\n]*",
                with: clave + "=«oculto»",
                options: [.regularExpression,
                          .caseInsensitive])
        }
        if salida.contains("_user_") {
            salida = salida.replacingOccurrences(
                of: "_user_[0-9a-fA-F]{32}",
                with: "_user_«oculto»",
                options: .regularExpression)
        }
        // El motor no solo escribe el entorno: coop_ldn.c
        // registra en claro el código de sala vigente
        // («internet play: room code XXXX-XXXX-XXXX-XXXX» y
        // «this session's room code is …»), el Uid
        // («DM_COOP join <ip>, …, Uid <32 hex>»), la IP de
        // unión y la del relay. Redactar solo las líneas
        // CLAVE= dejaba el código vivo —quien recibiera el
        // registro podía entrar en la sala—, el ID que la
        // hoja promete oculto y ambas IP (r51).
        // Sin distinguir caja y con IPv6: «Room Code
        // abcd-…», «uid: <32 hex>» o una unión a
        // fe80::… salían en claro (r73).
        if salida.range(of: "room code",
                        options: .caseInsensitive) != nil {
            salida = salida.replacingOccurrences(
                of: "room code( is)? [0-9A-HJKMNP-TV-Z]{4}"
                    + "(-[0-9A-HJKMNP-TV-Z]{4}){3}",
                with: "room code «oculto»",
                options: [.regularExpression,
                          .caseInsensitive])
        }
        if salida.range(of: "uid",
                        options: .caseInsensitive) != nil {
            salida = salida.replacingOccurrences(
                of: "uid[ \\t]*[:=]?[ \\t]*[0-9a-fA-F]{32}",
                with: "Uid «oculto»",
                options: [.regularExpression,
                          .caseInsensitive])
        }
        let direccion = "(?:\\[[0-9a-fA-F:]+\\]"
            + "|[0-9]{1,3}(?:\\.[0-9]{1,3}){3}"
            + "|[0-9a-fA-F]{0,4}(?::[0-9a-fA-F]{0,4}){2,7})"
        if salida.contains("DM_COOP join ") {
            salida = salida.replacingOccurrences(
                of: "DM_COOP join " + direccion,
                with: "DM_COOP join «oculto»",
                options: .regularExpression)
        }
        if salida.contains("DM_COOP=join:") {
            salida = salida.replacingOccurrences(
                of: "DM_COOP=join:[^ \\t\\r\\n]*",
                with: "DM_COOP=join:«oculto»",
                options: .regularExpression)
        }
        if salida.contains("through the relay ") {
            salida = salida.replacingOccurrences(
                of: "through the relay " + direccion
                    + "(:[0-9]+)?",
                with: "through the relay «oculto»",
                options: .regularExpression)
        }
        return salida
    }

    private static func conCStringOpcional<T>(
        _ texto: String?,
        _ cuerpo: (UnsafePointer<CChar>?) -> T
    ) -> T {
        guard let texto else { return cuerpo(nil) }
        return texto.withCString { cuerpo($0) }
    }

    private static func llamar(
        _ funcion: (UnsafeMutablePointer<CChar>?, Int) -> pn_motor_resultado_t
    ) -> Resultado {
        var buffer = [CChar](repeating: 0, count: 512)
        let codigo = buffer.withUnsafeMutableBufferPointer { puntero in
            funcion(puntero.baseAddress, puntero.count)
        }
        let mensaje = textoDeBufferC(buffer)
        // Mensaje vacío al fallar = alerta vacía sin qué
        // hacer (p. ej. «Parar el juego»): motivo mínimo.
        return Resultado(
            codigo: codigo.rawValue,
            mensaje: mensaje.isEmpty
                && codigo.rawValue != PN_MOTOR_OK.rawValue
                ? "El motor no devolvió el motivo "
                  + "(código \(codigo.rawValue))."
                : mensaje)
    }
}

// Declaraciones C del motor enlazado (ver aplicarEnVivo). Van fuera
// del enum porque @_silgen_name declara funciones globales.
@_silgen_name("dm_gfx_ctl_env")
private func dm_gfx_ctl_env(_ clave: UnsafePointer<CChar>,
                            _ valor: UnsafePointer<CChar>)
@_silgen_name("dm_setting_live")
private func dm_setting_live(_ clave: UnsafePointer<CChar>,
                             _ valor: UnsafePointer<CChar>?) -> Bool
@_silgen_name("nxhost_fps_limit_set")
private func nxhost_fps_limit_set(_ fps: Int32)
@_silgen_name("nxhost_fps_hold60_set")
private func nxhost_fps_hold60_set(_ encendido: Int32)
@_silgen_name("nxhost_fps_decouple_set")
private func nxhost_fps_decouple_set(_ encendido: Int32)
@_silgen_name("dm_motion_sens")
private func dm_motion_sens(_ factor: Float)
@_silgen_name("mtl_present_count")
private func mtl_present_count() -> UInt64
@_silgen_name("dm_guest_frame")
private func dm_guest_frame() -> UInt64
@_silgen_name("pn_ft_read")
private func pn_ft_read(_ salidaMs: UnsafeMutablePointer<Float>?,
                        _ maximo: Int32) -> Int32

@_silgen_name("dm_focus_set")
private func dm_focus_set(_ estado: Int32)
@_silgen_name("dm_audio_suspend")
private func dm_audio_suspend(_ encendido: Int32)
@_silgen_name("guest_clock_freeze_for")
private func guest_clock_freeze_for(_ motivo: Int32, _ encendido: Int32)
@_silgen_name("dm_gfx_suspend")
private func dm_gfx_suspend(_ encendido: Int32)
@_silgen_name("dm_guest_suspend")
private func dm_guest_suspend(_ encendido: Int32)
@_silgen_name("crash_watch_hold")
private func crash_watch_hold(_ encendido: Int32)
@_silgen_name("peanuts_lifecycle")
private func peanuts_lifecycle(_ suspendido: Int32)
