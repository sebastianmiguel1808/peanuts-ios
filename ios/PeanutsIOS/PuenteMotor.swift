import Foundation

/// Puente Swift <-> motor (engine/puente/PeanutsMotor.h).
///
/// El motor real (núcleo Peanuts 0.2.3 + mitad Apple/Metal de
/// nxnative) enlaza en la app y el arranque real es
/// `ArranqueJuego.preparar` (VentanaJuego.swift → ArranqueHost.c):
/// ahí el env.txt se aplica con setenv antes de la precarga del
/// host, así que los DM_* llegan a los getenv del motor. Este
/// puente guarda el env por ámbito, da estado/sonda/registro y,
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
        let detalle = withUnsafePointer(to: &cruda.detalle) { puntero in
            puntero.withMemoryRebound(to: CChar.self, capacity: 256) {
                String(cString: $0)
            }
        }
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

    /// Aplicar env.txt (DM_* fijados); titleID nil = ámbito global.
    /// Cada ámbito guarda el suyo sin pisar los demás.
    static func aplicarEnv(titleID: String?, envTxt: String) -> Resultado {
        conCStringOpcional(titleID) { titulo in
            envTxt.withCString { env in
                llamar { error, capacidad in
                    pn_motor_aplicar_env(titulo, env, error, capacidad)
                }
            }
        }
    }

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
            if let f = Float(valor), f > 0 { dm_motion_sens(f) }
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
        var bufer = [Float](repeating: 0, count: maximo)
        let n = bufer.withUnsafeMutableBufferPointer { puntero in
            pn_ft_read(puntero.baseAddress, Int32(maximo))
        }
        guard n > 0 else { return [] }
        return Array(bufer.prefix(Int(n)))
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
    static func huellaFisica() -> UInt64 {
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
        var buffer = [CChar](repeating: 0, count: necesarios + 1)
        _ = pn_motor_registro(&buffer, buffer.count)
        return String(cString: buffer)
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
        let mensaje = String(cString: buffer)
        return Resultado(codigo: codigo.rawValue, mensaje: mensaje)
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
