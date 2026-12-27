import SwiftUI

/// Un interruptor avanzado del original (`advanced_settings.tsv` +
/// `env_switches.tsv`, 662 filas). Clave interna en inglés tal cual;
/// la etiqueta y la explicación son las del original.
struct InterruptorAvanzado: Codable, Identifiable {
    let nombre: String
    let nivel: String        // friendly / advanced / developer / internal
    let area: String
    let etiqueta: String
    let pruebaSi: String
    let tipo: String         // toggle / choice / number / text
    let opciones: [String]
    let defecto: String
    let ambito: String
    let aviso: String
    let significado: String
    var id: String { nombre }
    var titulo: String { etiqueta.isEmpty ? nombre : etiqueta }
}

enum CatalogoInterruptores {
    static let todos: [InterruptorAvanzado] = {
        guard let url = Bundle.main.url(forResource: "interruptores", withExtension: "json"),
              let datos = try? Data(contentsOf: url),
              let lista = try? JSONDecoder().decode([InterruptorAvanzado].self, from: datos)
        else { return [] }
        return lista
    }()

    /// env.txt equivalente: una línea CLAVE=valor por interruptor fijado.
    /// «Auto» (ausente) no se escribe: decide la app o el perfil, como el original.
    /// Un valor con saltos de línea no puede colar claves extra: se
    /// aplana a espacios (las claves extra van en «Entorno extra»,
    /// donde el arranque ya filtra protegidas y online).
    static func envTxt(_ valores: [String: String]) -> String {
        valores.keys.sorted().map { clave in
            let valor = (valores[clave] ?? "")
                .components(separatedBy: .newlines).joined(separator: " ")
            return "\(clave)=\(valor)"
        }.joined(separator: "\n")
    }

    /// env.txt efectivo de un juego: global heredado, el juego gana,
    /// como la herencia de ajustes del original.
    static func envTxt(global: [String: String],
                       juego: [String: String]) -> String {
        envTxt(global.merging(juego) { _, delJuego in delJuego })
    }

    /// El «Entorno extra» del juego se fusiona al final del env.txt:
    /// lo último escrito gana sobre el catálogo, como en el original.
    /// Después va PN_AMIIBO, que manda la app y ningún archivo:
    /// vale 1 si el amiibo está encendido para este juego, con la
    /// elección del juego mandando sobre la global si la hay
    /// (`AmiiboSwitch.on` del original, tri-estado; apagado por
    /// defecto). El llamador pasa ya el efectivo
    /// (`ajustes.amiiboEfectivo(global:)`). Así la tabla pnamiibo
    /// del motor responde solo en ese juego.
    static func fusionando(entornoExtra: String, sobre env: String,
                           amiibo: Bool = false) -> String {
        let extra = entornoExtra.trimmingCharacters(in: .whitespacesAndNewlines)
        var salida = extra.isEmpty ? env
            : (env.isEmpty ? extra : env + "\n" + extra)
        let linea = "PN_AMIIBO=\(amiibo ? 1 : 0)"
        salida = salida.isEmpty ? linea : salida + "\n" + linea
        return salida
    }

    // MARK: ¿Lo honra el motor iOS?
    //
    // Cadena real: lo fijado aquí forma el env.txt que
    // ArranqueJuego.preparar pasa a ArranqueHost.c, que lo aplica
    // con setenv (la última línea gana) antes de la precarga del
    // host; el motor lo lee con getenv/vka_env_str al arrancar o
    // al primer uso. Pero no todo el catálogo tiene lector en el
    // motor iOS compilado (493 fuentes de
    // engine/manifests/fuentes-motor.txt): la mayoría de DM_VK_*
    // es del backend Vulkan/Android/Turnip, que aquí no se
    // compila (Metal), y otro tanto es del packer de escritorio.
    // Esas claves se pasan igual en el env.txt —como en el
    // original, que también las escribe— pero la pantalla dice
    // que en iPhone no hacen nada y por qué, sin fingir.
    // `conLector` es la lista medida el 2026-12-27 buscando el
    // literal "CLAVE" en las fuentes compiladas y sus cabeceras:
    // 229 de 662. Regenerarla es repetir esa búsqueda; si el
    // motor gana un lector, su clave entra aquí.

    /// Claves que solo pone el launcher (ArranqueHost.c
    /// clave_protegida, como GameActivity.PROTECTED y más): una
    /// línea del jugador no las pisa, se salta con nota en el log.
    static let protegidas: Set<String> = [
        "DM_SAVE", "DM_ROMFS", "DM_TEMP", "DM_ROOT", "DM_AOC_DIR",
        "DM_GUEST_VULKAN", "HOME", "DM_PROFILE_PATH",
        "DM_PROFILE_SEED", "DM_PROFILE_PAIRS", "DM_PROFILE_PROGRAMS",
        "DM_PROFILE_MANIFEST", "DM_NX_KEYS", "DM_MSL_DIR",
        "DM_NVN_SHMAP", "DM_FONT_DIR", "TMPDIR",
    ]

    /// Claves con lector literal en el motor iOS compilado.
    static let conLector: Set<String> = Set("""
        DM_ALIAS_SIZE DM_ALIAS_WINDOWS DM_ALLOC_BIG_ALIGN DM_AOC_DIR DM_AOC_OWNED DM_APP_POOL_MB
        DM_ASPECT_PLAN DM_AUDIO DM_AUDIO_CLOCK DM_AUDIO_DUMP DM_AUDIO_MUTE DM_AUDREN_TRACE
        DM_AUDREN_WAIT DM_AV1_DAV1D DM_AVC_LOW_LATENCY DM_BOOTPROF DM_CHEATS DM_CHEATS_ANY_BUILD
        DM_CHEATS_DEBUG DM_CHEATS_ON DM_CODEC_STATS DM_CODEC_THREAD DM_COOP DM_COOP_DISCOVERY
        DM_COOP_INTERNET DM_COOP_JOIN DM_COOP_MODS DM_COOP_RELAY DM_COOP_ROOM DM_COOP_TCP
        DM_CORE_LOCK_SECS DM_CORE_PREEMPT DM_CTL DM_DBG DM_DBG_AU_FRAMES DM_DETCLOCK
        DM_DETCLOCK_PACE DM_DEVTOOLS DM_DRS DM_DRS_FLOOR_ROWS DM_DYNAMIC_RESOLUTION DM_EOS_STANDIN
        DM_FASTBOOT DM_FD_LOG DM_FIXED_TIME DM_FONT_DIR DM_FORCE_STRICT DM_FPSLOCKER
        DM_FPSLOCKER_INTERVAL DM_FPSLOCKER_OWNED DM_FPSLOCKER_PLAN DM_FPS_DECOUPLE DM_FPS_ELAPSED_STEP DM_FPS_HOLD
        DM_FPS_HOLD60 DM_FPS_LIMIT DM_FPS_LOCK_ROWS DM_FPS_TARGET DM_FS DM_FSLOG
        DM_FSLOG_HASH DM_GAME_ARGS_ADD DM_GAME_ENV DM_GLSLC_CAPTURE DM_GRAPHICS_SCALE DM_GUEST_SPAWN_TEST
        DM_GUEST_VULKAN DM_HITCH_DUMP DM_HLECOUNT DM_HLECOUNT_AT DM_IMPORTS DM_KBD
        DM_KEYS DM_LANG DM_LAUNCH_PARAM DM_LOADHASH DM_LONGFRAME DM_MAIN_HANDOFF_NOTIFY
        DM_MARK_DRAWS DM_MARK_KEYS_STOP DM_MEM_CAP_GB DM_MEM_MAP_LIMIT DM_MII_DB DM_MII_MODEL
        DM_MODULE_ARENA DM_MOD_INIT_ARRAY DM_MOD_LIBS DM_MOTION DM_MOTION_ACC_SIGN DM_MOTION_AXES
        DM_MOTION_LOG DM_MOTION_SENS DM_MOVIE_SKIP DM_MOVIE_TRACE DM_NRO DM_NSP_ROMFS
        DM_NUP_CACHE_MB DM_NUP_DISK_MB DM_NVN_API DM_NVN_CAPTURE DM_NVN_CBLOG DM_NVN_CMDSTAT
        DM_NVN_FRAMES DM_NVN_GPU_TS DM_NVN_LOG DM_NVN_POOLS DM_NVN_PROF DM_NVN_PROGTRACE
        DM_NVN_REPORT_VALUE_TS DM_NVN_SHDUMP DM_NVN_TEXINFO DM_NVN_TEXPOOL_RANGE DM_NVN_TSV DM_NVN_TSV_CALLS
        DM_NVN_VLOG DM_NX_KEYS DM_OE_SCRIPT DM_OODLE_JOB DM_OODLE_SERVE DM_OPMODE
        DM_OPTION_PATCHES DM_OPUS_DUMP DM_OPUS_SDK DM_PAD_LABELLED DM_PAD_MAP DM_PATCH_VARIANT
        DM_PHONE_MOTION DM_PRELOAD DM_PRESENT_HZ DM_PRESENT_INTERVAL DM_PREV_PROGRAM DM_PROBE
        DM_PROBE_DUMP DM_PROBE_EVERY DM_PROBE_HEAP DM_PROBE_HEAPFRAME DM_PROBE_HEAPNAME DM_PROBE_LIMIT
        DM_PROBE_LIVE DM_PROBE_POLL DM_PROBE_WATCH DM_PROFILE_MANIFEST DM_PROFILE_PAIRS DM_PROFILE_PATH
        DM_PROFILE_PROGRAMS DM_PROFILE_SEED DM_PROGRAM_ID DM_QOS_EDGES DM_QOS_MAP DM_REC
        DM_REGIONS DM_RENDER_COND DM_RENDER_SCALE DM_ROMFS DM_ROMFS_OVERLAY DM_ROMFS_SUBST
        DM_ROMFS_ZSTD_CHECK DM_ROOT DM_RT DM_RT_VALUES DM_RUMBLE DM_RUMBLE_GAIN
        DM_RUMBLE_LOG DM_SAVE DM_SAVE_DUMP_AFTER DM_SAVE_SYNC DM_SAVE_WATCH DM_SDCARD
        DM_SDCARD_OVERLAY DM_SF_TRACE DM_SHAKE_G DM_SHARED_FONT DM_SHARED_FONT_EXT DM_SLOWFRAME
        DM_SPIN DM_STALL_DUMP DM_SVC DM_SWKBD_INLINE_DELAY DM_SYMCHECK DM_TEMP
        DM_TEST_FS_FAIL DM_TEST_FS_FAILAT DM_TEST_KEYRACE DM_TEST_KILL_AT DM_TEST_PRESENT_LAG DM_TEST_SWKBD_HOLD_MS
        DM_TEST_SWKBD_LAG_MS DM_THERMAL_CAP DM_THR DM_TIME DM_TIME_OFFSET DM_TOUCH_LOG
        DM_UE_FREE_CHECK DM_UE_MALLOC DM_UE_TEXTURE_POOL DM_UID DM_USER DM_USERS
        DM_USER_IMAGES DM_VK_B2T_MIRROR DM_VK_PICTURE_ASPECT DM_VK_PLACE_SHADER_POOLS DM_VK_SHPOOL_LOG DM_VK_TBUF
        DM_VSYNC_HZ DM_WATCH DM_WATCH_STALL DM_WINDOW_SIZE DM_XBOX_LABELS NXIMPORT_THREADS
        NXIMPORT_TMPDIR NX_AES_PORTABLE NX_DEBUG NX_SHA_PORTABLE PN_AMIIBO PN_AUDIO_FOLLOW
        PN_BUILD_ID PN_COMPANION PN_GPU_FLOOR_BEAT PN_GPU_FLOOR_BEAT_MS PN_LOCK_SPIN PN_NET_TRACE
        PN_NEXTENDO_COUNTRY PN_NEXTENDO_NAT PN_NEXTENDO_PID PN_NEXTENDO_PIN PN_NEXTENDO_SERVER PN_NEXTENDO_TOKEN
        PN_ONLINE
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    /// Veredicto en español de una clave, para la fila y el editor.
    /// nil = se aplica al arrancar sin más que decir.
    static func motivoNoHonrado(_ nombre: String) -> String? {
        if protegidas.contains(nombre) {
            return "La pone el launcher (ruta del pack/contenedor): "
                + "tu línea no la pisa, se salta al arrancar."
        }
        if nombre.hasPrefix("PN_ONLINE") || nombre.hasPrefix("PN_NEXTENDO_") {
            return "Clave online: solo la pone el launcher con una "
                + "cuenta Nextendo; de un archivo no se toma."
        }
        if conLector.contains(nombre) { return nil }
        if nombre.hasPrefix("DM_VK_") || nombre.hasPrefix("DMSH_VK_")
            || nombre == "NXHOST_VK_SELFTEST" {
            return "Del backend Vulkan/Android (Turnip): en iPhone el "
                + "motor dibuja con Metal y nadie lee esta clave."
        }
        if nombre.hasPrefix("DM_LSFG") || nombre == "DM_FG_BACKEND" {
            return "Generación de fotogramas con Lossless.dll "
                + "(Android/Windows): en iOS es DM_FRAMEGEN, el "
                + "interruptor «Generación de fotogramas» del juego."
        }
        if nombre.hasPrefix("DMSH_") || nombre.hasPrefix("NXPACK")
            || nombre.hasPrefix("NXIMPORT") || nombre.hasPrefix("DM_SPLIT_")
            || nombre.hasPrefix("DM_REWRITE") || nombre.hasPrefix("DM_OODLE")
            || nombre.hasPrefix("DM_UE_") || nombre.hasPrefix("DM_NRO")
            || nombre.hasPrefix("DM_GAME") || nombre.hasPrefix("DM_PACK")
            || nombre == "DM_CRA_LIB" || nombre == "DM_ZBIC_LIB"
            || nombre == "DM_NUP_FD" || nombre == "DM_NVN_SHDUMP_DIR"
            || nombre == "DM_TABLES_STORE" || nombre == "DM_BUILD_COMMIT"
            || nombre == "DM_IN_PROCESS" || nombre.hasPrefix("DM_TEST_")
            || nombre == "NX_EXIT_RECORD" {
            return "Del packer/construcción (escritorio o Android): "
                + "el motor iOS en marcha no la lee."
        }
        if nombre.hasPrefix("DM_DBFZ_") {
            return "De un mod de juego concreto que en iOS aún no "
                + "se compila como librería aparte."
        }
        if nombre.hasPrefix("DM_MEM_FILEBACK") {
            return "Ahorro de RAM de Android (pools en archivo, "
                + "vka_mem.c): en iOS esa pieza es un stub vacío."
        }
        if nombre == "DM_RES_SCALE" || nombre == "DM_RES_SCALE_POT" {
            return "Escala de resolución de Android (vka_resscale): "
                + "en iOS bajar de 1× es DM_RENDER_SCALE (0,5–1) y "
                + "subir de 1× no tiene lector."
        }
        if nombre == "DM_OVERLAY" {
            return "La lee esta app, no el motor: 0 esconde el "
                + "overlay sobre el juego y 1 lo muestra, por "
                + "encima del ajuste «Overlay»."
        }
        if nombre == "PN_SHADERWATCH" {
            return "Aprender shaders de Android: en iOS la caché "
                + "Metal (DM_MSL_DIR/PSO) no lee esta clave."
        }
        return "Sin lector en el motor iOS compilado: se pasa en "
            + "el env.txt, pero nada la lee en iPhone (en Android "
            + "sí puede tener efecto)."
    }

    /// true si fijarla cambia algo en iPhone (o lo decide la app).
    static func seHonra(_ nombre: String) -> Bool {
        motivoNoHonrado(nombre) == nil || nombre == "DM_OVERLAY"
    }

    // MARK: Ajustes amables → env (settingsEnv del original)
    //
    // En Android GameActivity.settingsEnv traduce los ajustes de
    // la página del juego a líneas DM_* ANTES del env.txt del
    // jugador, que gana si repite clave. Aquí igual: estas líneas
    // van primero y el catálogo/entorno extra las pisan. Solo se
    // emite lo que un lector del motor iOS honra de verdad; lo
    // que no tiene lector en iPhone no se emite fingiendo y se
    // declara en pantalla (menú rápido y audit):
    // escala >1× (DM_RES_SCALE es Android), nitidez (DM_VK_NDSR_
    // SHARP), vecino más cercano, ahorro de RAM (DM_MEM_FILEBACK
    // stub), núcleos rápidos (el host ya pone QoS interactivo,
    // hle_thread.c), dibujos instanciados/pasadas clásicas/
    // pipelines (DM_VK_*), filtro CRT (DM_VK_CRT).
    // `hzPantalla` capa DM_PRESENT_HZ/DM_VSYNC_HZ de un límite
    // 90/120 a lo que la pantalla da, como limitRate del original.

    static func lineasAjustes(juego: AjustesJuego, global: AjustesApp,
                              hzPantalla: Int) -> [String] {
        var lineas: [String] = []
        func pon(_ clave: String, _ valor: String) {
            lineas.append("\(clave)=\(valor)")
        }
        // Modo consola (ScreenMode.env): solo una elección expresa
        // pisa el op_mode del perfil; el global por defecto
        // (Sobremesa) no, o un juego de perfil portátil arrancaría
        // en sobremesa sin que nadie lo pidiera.
        if let modo = juego.modoConsola {
            pon("DM_OPMODE", modo == .sobremesa ? "1" : "0")
        } else if global.modoConsolaGlobal == .portatil {
            pon("DM_OPMODE", "0")
        }
        // Escala de resolución: bajar es DM_RENDER_SCALE (loader.c,
        // 0,5–1, vistas 3D a esa fracción); 1× no escribe nada y
        // >1× no tiene lector en iOS (declarado en pantalla).
        let escala = juego.escalaResolucion ?? global.escalaResolucionGlobal
        if escala < 1 {
            pon("DM_RENDER_SCALE",
                String(format: "%.2f", max(0.5, escala)))
        }
        // Reescalador: MetalFX es DM_PRESENT_UPSCALE (present) y
        // DM_UPSCALER (sustituye el upscaler propio del juego si
        // su mapa de shaders lo trae); Nativo/Bilineal dejan el
        // present bilineal del motor y el upscaler del juego.
        switch juego.reescalador ?? global.reescaladorGlobal {
        case .metalFX:
            pon("DM_PRESENT_UPSCALE", "metalfx")
            pon("DM_UPSCALER", "metalfx")
        case .nativo, .bilineal, .vecino:
            pon("DM_PRESENT_UPSCALE", "off")
            pon("DM_UPSCALER", "game")
        }
        // Relación de aspecto: solo la honran los juegos con
        // aspect_plan en su perfil (loader.c asp_shape); para el
        // resto la línea queda sin efecto, como en el original
        // sin variante.
        if let aspecto = juego.relacionAspecto {
            pon("DM_VK_PICTURE_ASPECT", aspecto)
        }
        // Límite de fps: DM_FPS_LIMIT (hle_fpslock.c); 0 = el del
        // juego, no se escribe. 90/120 necesitan present y vsync
        // a ese ritmo (fpsModeEnv), capados a la pantalla.
        let limite = juego.limiteFps ?? global.limiteFpsGlobal
        if limite > 0 {
            pon("DM_FPS_LIMIT", "\(limite)")
            if limite > 60 {
                let hz = hzPantalla > 0 ? min(limite, hzPantalla) : limite
                pon("DM_PRESENT_HZ", "\(hz)")
                pon("DM_VSYNC_HZ", "\(hz)")
            }
        }
        if juego.mantener60 { pon("DM_FPS_HOLD60", "1") }
        // Velocidad completa apagada = sin desacoplar la velocidad
        // del intervalo de present (DM_FPS_DECOUPLE, defecto 1).
        if !juego.velocidadCompleta { pon("DM_FPS_DECOUPLE", "0") }
        // Resolución dinámica: solo actúa en juegos con filas
        // drs_floor verificadas (hle_fpslock.c); en el resto la
        // línea no cambia nada.
        let dinamica = juego.resolucionDinamica
            ?? global.resolucionDinamicaGlobal
        pon("DM_DYNAMIC_RESOLUTION", dinamica ? "1" : "0")
        // Generación de fotogramas de Metal (nvn_fg.inc): fotograma
        // intermedio en juegos a 30 fps; sin Lossless.dll.
        if juego.generacionFotogramas || global.generacionFotogramasGlobal {
            pon("DM_FRAMEGEN", "1")
        }
        // Temporización de GPU por segmento (nvn_mtl.m; es también
        // el defecto del motor, se escribe para que conste).
        if juego.temporizacionGPU { pon("DM_NVN_GPU_TS", "segment") }
        // Vibración y sensibilidad de movimiento (hle_hid.c,
        // haptics_apple.m; ambas también en vivo).
        pon("DM_RUMBLE", juego.vibracion ? "1" : "0")
        pon("DM_MOTION_SENS",
            String(format: "%.2f", juego.sensibilidadMovimiento))
        // Idioma: sin DM_LANG el host da en-US (hle_oe.c), así que
        // el idioma de consola se escribe siempre.
        let idioma = juego.idiomaJuego ?? global.idiomaConsola
        let codigo: String
        switch idioma {
        case "Inglés": codigo = "en-US"
        case "Francés": codigo = "fr"
        case "Japonés": codigo = "ja"
        default: codigo = "es"
        }
        pon("DM_LANG", codigo)
        // Hora del día: DM_TIME quiere fecha y hora; los presets
        // de la UI son hoy a esa hora (hle_time.c).
        if let hora = juego.horaDelDia {
            let horas = ["Mañana": 9, "Mediodía": 13,
                         "Tarde": 18, "Noche": 22]
            if let h = horas[hora] {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd"
                pon("DM_TIME",
                    "\(f.string(from: Date()))T\(String(format: "%02d", h)):00")
            }
        }
        // Overlay: DM_OVERLAY lo lee esta app al presentar la
        // ventana (0 lo esconde aunque el ajuste lo muestre); el
        // contador propio del front (DM_SHOW_FPS) queda apagado
        // para no duplicar la píldora, salvo que el jugador lo
        // encienda en el catálogo/entorno extra, que van después.
        pon("DM_OVERLAY", global.overlay == "Apagado" ? "0" : "1")
        pon("DM_SHOW_FPS", "0")
        // Tamaño/posición de imagen: viewport personalizado del
        // front (DmLayout.h, escala 0,6–1, Y -1 arriba/1 abajo).
        // La forma Estirar/Rellenar no tiene lector en iOS.
        if global.tamanoPantalla < 1 || global.posicionPantalla != "Centro" {
            pon("DM_VIEWPORT_CUSTOM", "1")
            pon("DM_VIEWPORT_SCALE",
                String(format: "%.2f", max(0.6, global.tamanoPantalla)))
            pon("DM_VIEWPORT_Y", global.posicionPantalla == "Arriba"
                ? "-1" : global.posicionPantalla == "Abajo" ? "1" : "0")
        }
        return lineas
    }

    /// env completo de arranque: ajustes amables primero, luego
    /// catálogo global+juego, entorno extra y PN_AMIIBO (lo último
    /// gana, como settingsEnv + env.txt en el original).
    static func envArranque(juego: JuegoBiblioteca, global: AjustesApp,
                            hzPantalla: Int) -> String {
        let ajustes = lineasAjustes(juego: juego.ajustes,
                                    global: global,
                                    hzPantalla: hzPantalla)
            .joined(separator: "\n")
        let resto = fusionando(
            entornoExtra: juego.ajustes.entornoExtra,
            sobre: envTxt(global: global.interruptoresGlobales,
                          juego: juego.ajustes.interruptores),
            amiibo: juego.ajustes.amiiboEfectivo(global: global.amiiboGlobal))
        return ajustes.isEmpty ? resto : ajustes + "\n" + resto
    }
}

/// Editor de interruptores avanzados, global o por juego, como el original:
/// buscador por nombre llano o por nombre DM_, valor «Auto» por defecto,
/// grupos Experimental (advanced) y Desarrollador tras su interruptor,
/// Restablecer todo. Lo fijado forma el env.txt que al jugar se aplica
/// al motor antes de la precarga (ArranqueHost); las claves sin lector
/// en iPhone se marcan «Sin efecto en iOS» con el motivo exacto.
struct InterruptoresView: View {
    let titulo: String
    @Binding var valores: [String: String]
    var mostrarDesarrollador: Bool = false
    @State private var busqueda = ""
    @State private var editando: InterruptorAvanzado?

    private var visibles: [InterruptorAvanzado] {
        CatalogoInterruptores.todos.filter { i in
            if i.nivel == "internal" { return false }
            if i.nivel == "developer" && !mostrarDesarrollador
                && valores[i.nombre] == nil { return false }
            if busqueda.isEmpty { return true }
            let q = busqueda.lowercased()
            return i.nombre.lowercased().contains(q)
                || i.etiqueta.lowercased().contains(q)
                || i.area.lowercased().contains(q)
        }
    }

    var body: some View {
        List {
            Section {
                Text("Valor «Auto» por defecto: no se escribe nada y decide la app o el perfil del juego. Lo que fijes forma el env.txt y al jugar se aplica al motor antes de que cargue (la última línea gana; el entorno extra del juego va después). Las marcadas «Sin efecto en iOS» se pasan igual, pero en iPhone nadie las lee: toca una para ver el motivo.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Fijados", value: "\(valores.count)")
                LabeledContent("Motor", value: PuenteMotor.estadoTexto)
                if !valores.isEmpty {
                    ShareLink(item: CatalogoInterruptores.envTxt(valores)) {
                        Label("Compartir env.txt", systemImage: "square.and.arrow.up")
                    }
                    Button("Restablecer todo", role: .destructive) { valores = [:] }
                }
            }
            ForEach(["friendly", "advanced", "developer"], id: \.self) { nivel in
                let grupo = visibles.filter { $0.nivel == nivel }
                if !grupo.isEmpty {
                    Section(nivel == "developer" ? "Desarrollador"
                            : nivel == "advanced" ? "Experimental" : "Principales") {
                        ForEach(grupo) { i in
                            Button { editando = i } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(i.titulo).foregroundStyle(.primary)
                                        Text(i.nombre)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                        if !CatalogoInterruptores.seHonra(i.nombre) {
                                            Text("Sin efecto en iOS")
                                                .font(.caption2)
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                    Spacer()
                                    Text(valores[i.nombre] ?? "Auto")
                                        .foregroundStyle(valores[i.nombre] == nil
                                                         ? .secondary : .primary)
                                        .font(.callout.monospaced())
                                }
                            }
                        }
                    }
                }
            }
            if visibles.isEmpty {
                Text("Sin resultados. Los de desarrollador se muestran con «Mostrar opciones de desarrollador» en Ajustes › Desarrollador.")
                    .foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle(titulo)
        .searchable(text: $busqueda, prompt: "Nombre o DM_…")
        .sheet(item: $editando) { i in
            EditorInterruptor(interruptor: i, valores: $valores)
        }
    }
}

private struct EditorInterruptor: View {
    let interruptor: InterruptorAvanzado
    @Binding var valores: [String: String]
    @Environment(\.dismiss) private var cerrar
    @State private var texto = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Clave", value: interruptor.nombre)
                    if !interruptor.area.isEmpty {
                        LabeledContent("Área", value: interruptor.area)
                    }
                    if !interruptor.pruebaSi.isEmpty {
                        Text("Pruébalo si… \(interruptor.pruebaSi)")
                    }
                    if !interruptor.aviso.isEmpty {
                        Text(interruptor.aviso).foregroundStyle(.orange)
                    }
                    LabeledContent("Ámbito", value: interruptor.ambito == "game"
                                   ? "Solo por juego en el original"
                                   : "Global o por juego")
                    if let motivo = CatalogoInterruptores
                        .motivoNoHonrado(interruptor.nombre) {
                        Label(motivo, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        Label("Se aplica al motor al arrancar el juego.",
                              systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Valor") {
                    Button {
                        valores[interruptor.nombre] = nil; cerrar()
                    } label: {
                        HStack {
                            Text("Auto (predeterminado)")
                            Spacer()
                            if valores[interruptor.nombre] == nil {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    ForEach(opcionesRapidas, id: \.self) { opcion in
                        Button {
                            valores[interruptor.nombre] = opcion; cerrar()
                        } label: {
                            HStack {
                                Text(opcion).font(.body.monospaced())
                                Spacer()
                                if valores[interruptor.nombre] == opcion {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    HStack {
                        TextField("Valor propio", text: $texto)
                            .autocorrectionDisabled()
                            .font(.body.monospaced())
                        Button("Guardar") {
                            let v = texto.trimmingCharacters(in: .whitespaces)
                            if !v.isEmpty {
                                valores[interruptor.nombre] = v; cerrar()
                            }
                        }
                        .disabled(texto.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if !interruptor.significado.isEmpty {
                    Section("Qué hace (texto del original)") {
                        Text(interruptor.significado).font(.caption)
                    }
                }
            }.temaFormulario()
            .navigationTitle(interruptor.titulo)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { cerrar() }
                }
            }
            .onAppear { texto = valores[interruptor.nombre] ?? "" }
        }
    }

    private var opcionesRapidas: [String] {
        if !interruptor.opciones.isEmpty { return interruptor.opciones }
        if interruptor.tipo == "toggle" { return ["1", "0"] }
        return []
    }
}
