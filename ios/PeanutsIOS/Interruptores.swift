import SwiftUI

/// Un interruptor avanzado del original (`advanced_settings.tsv` +
/// `env_switches.tsv`, 662 filas). La clave DM_ queda tal cual;
/// la etiqueta, el área y la explicación se muestran en español
/// (el texto inglés del original no se enseña crudo).
struct InterruptorAvanzado: Codable, Identifiable {
    let nombre: String
    let nivel: String        // friendly / advanced / developer / internal
    let area: String
    let etiqueta: String
    let pruebaSi: String
    let tipo: String         // toggle / choice / number / text
    let opciones: [String]
    let defecto: String
    let ambito: String       // both / game (solo por juego)
    let aviso: String
    let significado: String
    var id: String { nombre }

    /// Etiquetas conocidas del original, en español. El resto no
    /// trae etiqueta: el título es el nombre DM_, como en el
    /// original.
    private static let etiquetasEs: [String: String] = [
        "Frame rate cap": "Límite de fotogramas",
        "Game language": "Idioma del juego",
        "Frame generation floor": "Suelo de generación de fotogramas",
        "RAM saver": "Ahorro de RAM",
        "Motion sensitivity": "Sensibilidad de movimiento",
        "GPU timing": "Temporización de GPU",
        "Rumble": "Vibración",
        "Classic render passes": "Pasadas de render clásicas",
        "GPU driver": "Driver de GPU",
        "Texture cache limit": "Límite de caché de texturas",
        "Memory pressure guard": "Guardia de presión de memoria",
        "Instanced draws": "Dibujos instanciados",
        "Mesh prepass workaround": "Arreglo de la prepasada de mallas",
        "Background pipelines": "Pipelines en segundo plano",
        "Soft textures": "Texturas suaves",
        "Soft texture levels": "Niveles de textura suave",
        "Full vegetation": "Vegetación completa",
    ]
    var titulo: String {
        if let traducida = Self.etiquetasEs[etiqueta] { return traducida }
        return etiqueta.isEmpty ? nombre : etiqueta
    }

    var areaEs: String {
        ["Diagnostics": "Diagnóstico", "Graphics": "Gráficos",
         "Game": "Juego", "Performance": "Rendimiento",
         "Memory": "Memoria", "Packing": "Construcción",
         "Input": "Controles", "Audio": "Audio"][area] ?? area
    }

    /// Explicación genérica en español según el área, en vez del
    /// significado en inglés del original.
    var explicacionEs: String {
        switch area {
        case "Graphics":
            return "Interruptor de gráficos del motor. En Auto decide la app o el perfil del juego; fijarlo solo tiene sentido si buscas un efecto concreto de dibujo o de shaders."
        case "Performance":
            return "Interruptor de rendimiento del motor (ritmo de fotogramas, hilos o tiempos). En Auto decide la app o el perfil del juego."
        case "Memory":
            return "Interruptor de memoria del motor (reservas, cachés o límites). Un valor malo puede cerrar el juego; en Auto decide la app."
        case "Input":
            return "Interruptor de controles del motor (mando, táctil o movimiento). En Auto decide la app."
        case "Audio":
            return "Interruptor de audio del motor. En Auto decide la app."
        case "Packing":
            return "Interruptor de la construcción del juego (el packer), no del juego en marcha: en iPhone normalmente no hace nada al jugar."
        case "Game":
            return "Interruptor propio del juego o de su perfil. En Auto decide el perfil; fijarlo pisa lo que el perfil diga."
        default:
            return "Interruptor de diagnóstico del motor (registros y trazas para depurar). No cambia el juego; en Auto no se escribe nada."
        }
    }

    // MARK: Opciones del original, parseadas
    //
    // En el catálogo vienen como «Off=0;On=1» (etiqueta=valor,
    // separados por ;) o como rango con valores de ejemplo:
    // «0..120 fps» y «0,30,45,60» (también «min..max|presets»
    // en una sola entrada). Se guarda solo el valor; en
    // pantalla se muestra la etiqueta en español.
    struct Opcion: Identifiable {
        let etiqueta: String
        let valor: String
        var id: String { valor + "|" + etiqueta }
    }

    private static func etiquetaEs(_ etiqueta: String) -> String {
        switch etiqueta {
        case "Off": return "Apagado"
        case "On": return "Encendido"
        default:
            return etiqueta
                .replacingOccurrences(of: " levels", with: " niveles")
                .replacingOccurrences(of: " level", with: " nivel")
        }
    }

    private var trozosOpciones: [String] {
        var trozos: [String] = []
        for entrada in opciones {
            for trozo in entrada.split(separator: ";") {
                for parte in trozo.split(separator: "|") {
                    let limpio = parte.trimmingCharacters(in: .whitespaces)
                    if !limpio.isEmpty { trozos.append(limpio) }
                }
            }
        }
        return trozos
    }

    /// Rango «min..max unidad», si el original lo declara.
    var rango: (minimo: String, maximo: String, unidad: String)? {
        for trozo in trozosOpciones where trozo.contains("..") {
            let lados = trozo.components(separatedBy: "..")
            guard lados.count == 2 else { continue }
            let resto = lados[1].split(separator: " ",
                                       maxSplits: 1).map(String.init)
            guard let maximo = resto.first else { continue }
            return (lados[0].trimmingCharacters(in: .whitespaces),
                    maximo, resto.count > 1 ? resto[1] : "")
        }
        return nil
    }

    /// Valores de ejemplo de un rango («0,30,45,60»).
    var valoresEjemplo: [String] {
        var valores: [String] = []
        for trozo in trozosOpciones
        where trozo.contains(",") && !trozo.contains("=")
            && !trozo.contains("..") {
            valores += trozo.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        return valores
    }

    /// Opciones etiqueta=valor ya parseadas (sin rangos ni
    /// valores de ejemplo, que van aparte).
    var opcionesParseadas: [Opcion] {
        var lista: [Opcion] = []
        for trozo in trozosOpciones
        where !trozo.contains("..") && !trozo.contains(",") {
            if let corte = trozo.firstIndex(of: "=") {
                let etiqueta = String(trozo[..<corte])
                    .trimmingCharacters(in: .whitespaces)
                let valor = String(trozo[trozo.index(after: corte)...])
                    .trimmingCharacters(in: .whitespaces)
                if !valor.isEmpty {
                    lista.append(Opcion(etiqueta: Self.etiquetaEs(etiqueta),
                                        valor: valor))
                }
            } else {
                lista.append(Opcion(etiqueta: Self.etiquetaEs(trozo),
                                    valor: trozo))
            }
        }
        return lista
    }

    /// Cómo se muestra un valor guardado: su etiqueta, no el
    /// valor crudo, cuando el original la declara.
    func textoValor(_ valor: String) -> String {
        if let opcion = opcionesParseadas.first(where: { $0.valor == valor }) {
            return opcion.etiqueta
        }
        if tipo == "toggle" {
            if valor == "1" { return "Encendido" }
            if valor == "0" { return "Apagado" }
        }
        return valor
    }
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
        // Una clave guardada por una versión anterior no puede
        // colar líneas: solo claves [A-Z0-9_] y nunca las que
        // pone el launcher ni las online (ArranqueHost también
        // las salta, pero no deben ni salir de aquí).
        valores.keys.sorted().compactMap { clave -> String? in
            guard !clave.isEmpty,
                  clave.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }),
                  !protegidas.contains(clave),
                  !clave.hasPrefix("PN_ONLINE"),
                  !clave.hasPrefix("PN_NEXTENDO_")
            else { return nil }
            let valor = (valores[clave] ?? "")
                .components(separatedBy: .newlines).joined(separator: " ")
            return "\(clave)=\(valor)"
        }.joined(separator: "\n")
    }

    /// env.txt efectivo de un juego: global heredado, el juego gana,
    /// como la herencia de ajustes del original. Las claves de
    /// ámbito solo-por-juego (`scope=game`) no se toman del
    /// global aunque una versión anterior las fijara ahí: fuera
    /// del juego no existen, como en el original.
    static func envTxt(global: [String: String],
                       juego: [String: String]) -> String {
        let ambitoJuego = Set(todos.filter { $0.ambito == "game" }
            .map { $0.nombre })
        let globalValido = global.filter { !ambitoJuego.contains($0.key) }
        return envTxt(globalValido.merging(juego) { _, delJuego in delJuego })
    }

    /// Líneas CLAVE=valor de un archivo env del jugador en
    /// Documents/Peanuts, como `GameActivity.envLines` del
    /// original: sin líneas vacías, sin comentarios (#) y solo
    /// con «=» tras la clave. Si el archivo no existe, nada.
    private static func lineasArchivoEnv(_ nombreArchivo: String) -> [String] {
        guard let documentos = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask).first,
              let texto = try? String(
                contentsOf: documentos
                    .appendingPathComponent("Peanuts", isDirectory: true)
                    .appendingPathComponent(nombreArchivo),
                encoding: .utf8)
        else { return [] }
        return texto.components(separatedBy: .newlines).compactMap { linea in
            let limpia = linea.trimmingCharacters(in: .whitespaces)
            guard !limpia.isEmpty, !limpia.hasPrefix("#"),
                  let corte = limpia.firstIndex(of: "="),
                  corte != limpia.startIndex
            else { return nil }
            return limpia
        }
    }

    /// Env del jugador en el orden del original
    /// (`GameActivity.start`): primero PN_AMIIBO si el amiibo
    /// está encendido para este juego —solo se escribe =1, como
    /// `AmiiboSwitch.env`; apagado no escribe nada y el motor
    /// usa su bloque sin amiibo— y antes de cualquier línea del
    /// jugador, que gana si repite clave. Después el catálogo
    /// fijado (`env`, global+juego), el env.txt del jugador, el
    /// «Entorno extra» del juego y por último env-<titleID>.txt.
    /// Los archivos se leen de Documents/Peanuts solo si el
    /// llamador pasa el titleID. El llamador pasa ya el amiibo
    /// efectivo (`ajustes.amiiboEfectivo(global:)`).
    static func fusionando(entornoExtra: String, sobre env: String,
                           amiibo: Bool = false,
                           titleID: String? = nil) -> String {
        var partes: [String] = []
        if amiibo { partes.append("PN_AMIIBO=1") }
        if !env.isEmpty { partes.append(env) }
        if titleID != nil {
            let generales = lineasArchivoEnv("env.txt")
            if !generales.isEmpty {
                partes.append(generales.joined(separator: "\n"))
            }
        }
        let extra = entornoExtra.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { partes.append(extra) }
        if let titleID,
           !titleID.isEmpty,
           titleID.allSatisfy({ $0.isLetter || $0.isNumber }) {
            let delJuego = lineasArchivoEnv("env-\(titleID).txt")
            if !delJuego.isEmpty {
                partes.append(delJuego.joined(separator: "\n"))
            }
        }
        return partes.joined(separator: "\n")
    }

    // MARK: ¿Lo honra el motor iOS?
    //
    // Cadena real: lo fijado aquí forma el env.txt que
    // ArranqueJuego.preparar pasa a ArranqueHost.c, que lo aplica
    // con setenv (la última línea gana) antes de la precarga del
    // host; el motor lo lee con getenv/vka_env_str al arrancar o
    // al primer uso. Pero no todo el catálogo tiene lector en el
    // motor iOS compilado (494 fuentes de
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
        "DM_NVN_SHMAP", "TMPDIR",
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
                + "encima del ajuste «Overlay» (también con el "
                + "preset Personalizado)."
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
        // Modo consola (ScreenMode.env): solo una elección
        // expresa pisa el op_mode del perfil —la del juego, o la
        // global si la hay—; sin ninguna no se escribe nada y
        // cada juego arranca como su perfil dice.
        if let modo = juego.modoConsola
            ?? global.modoConsolaGlobalEleccion {
            pon("DM_OPMODE", modo == .sobremesa ? "1" : "0")
        }
        // Escala de resolución: bajar es DM_RENDER_SCALE (loader.c,
        // 0,5–1, vistas 3D a esa fracción); 1× no escribe nada y
        // >1× no tiene lector en iOS (declarado en pantalla).
        let escala = EscalaResolucion.ajustada(
            juego.escalaResolucion ?? global.escalaResolucionGlobal)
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
        if let aspecto = juego.relacionAspecto,
           aspecto.range(of: "^[0-9]{1,3}:[0-9]{1,3}$",
                         options: .regularExpression) != nil {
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
        // intermedio en juegos a 30 fps; sin Lossless.dll. La
        // elección del juego manda sobre la global, también para
        // apagarla en un juego con el global encendido.
        if juego.generacionFotogramasEleccion
            ?? global.generacionFotogramasGlobal {
            pon("DM_FRAMEGEN", "1")
        }
        // Temporización de GPU por segmento (nvn_mtl.m; es también
        // el defecto del motor, se escribe para que conste).
        if juego.temporizacionGPU { pon("DM_NVN_GPU_TS", "segment") }
        // Vibración y sensibilidad de movimiento (hle_hid.c,
        // haptics_apple.m; ambas también en vivo).
        pon("DM_RUMBLE", juego.vibracion ? "1" : "0")
        // Etiquetas Xbox: fila eliminada upstream; un valor
        // guardado antiguo ya no se emite (paridad 100p).
        pon("DM_MOTION_SENS",
            String(format: "%.2f", juego.sensibilidadMovimiento))
        // Idioma (GameLanguage del original): la elección del
        // juego, si la hay, manda sobre la de la consola;
        // «Idioma del teléfono» se mapea al código de consola
        // más cercano y, si la consola no tiene ese idioma, no
        // se escribe nada y el host da en-US (hle_oe.c). Una
        // línea DM_LANG del jugador va después y gana.
        if let codigo = codigoIdioma(juego.idiomaJuego
                                     ?? global.idiomaConsola) {
            pon("DM_LANG", codigo)
        }
        // Hora del día: no va aquí. La fecha concreta global la
        // emite LineasArranqueParidad (DM_TIME, TimeOfDay del
        // original) antes de las líneas del jugador; los presets
        // de la versión anterior se descartan al leer el estado.
        // Overlay: DM_OVERLAY lo lee esta app al presentar la
        // ventana (0 lo esconde aunque el ajuste lo muestre;
        // Personalizado también lo muestra). «Mostrar fps»
        // solo apaga la línea de fps de la píldora, como la
        // línea fps del original: no apaga la píldora entera
        // ni enciende el contador propio del front
        // (DM_SHOW_FPS queda apagado para no duplicarla, salvo
        // que el jugador lo encienda en el catálogo/entorno
        // extra, que van después).
        pon("DM_OVERLAY", global.overlay == "Apagado" ? "0" : "1")
        pon("DM_SHOW_FPS", "0")
        // Tamaño/posición de imagen: viewport personalizado del
        // front (DmLayout.h, escala 0,6–1, Y -1 arriba/1 abajo).
        // El tamaño va en los pasos del original (50–100 % de
        // 5 en 5, PictureFit); por debajo del 60 % el front lo
        // deja en 60 %, y la fila lo declara. La forma
        // Estirar/Rellenar no tiene lector en iOS: Rellenar
        // además solo existe en juegos con plan de aspecto.
        let tamanoImagen = TamanoImagen.normalizado(global.tamanoPantalla)
        if tamanoImagen < 1 || global.posicionPantalla != "Centro" {
            pon("DM_VIEWPORT_CUSTOM", "1")
            pon("DM_VIEWPORT_SCALE",
                String(format: "%.2f", max(0.6, tamanoImagen)))
            pon("DM_VIEWPORT_Y", global.posicionPantalla == "Arriba"
                ? "-1" : global.posicionPantalla == "Abajo" ? "1" : "0")
        }
        return lineas
    }

    /// Códigos de consola del original (`GameLanguage.CODES`).
    private static let codigosIdioma: Set<String> = [
        "en-US", "en-GB", "ja", "fr", "fr-CA", "de", "it", "es",
        "es-419", "nl", "pt", "pt-BR", "ru", "ko", "zh-Hans",
        "zh-Hant", "pl", "th",
    ]

    /// Código de consola de una elección guardada: un código tal
    /// cual, un nombre de la versión anterior, o «Idioma del
    /// teléfono» mapeado como `GameLanguage.code`. nil = no se
    /// escribe DM_LANG (el host da en-US).
    private static func codigoIdioma(_ eleccion: String) -> String? {
        if codigosIdioma.contains(eleccion) { return eleccion }
        switch eleccion {
        case "Español": return "es"
        case "Español (Latinoamérica)": return "es-419"
        case "Inglés": return "en-US"
        case "Francés": return "fr"
        case "Alemán": return "de"
        case "Italiano": return "it"
        case "Portugués": return "pt"
        case "Japonés": return "ja"
        case "Idioma del teléfono", "El de la consola":
            let etiqueta = Locale.preferredLanguages.first
                ?? Locale.current.identifier
            return codigoTelefono(etiqueta)
        default:
            return nil
        }
    }

    /// `GameLanguage.code` del original, tal cual: de una
    /// etiqueta BCP-47 (fr-FR, zh-Hant-TW) al código de consola,
    /// o nil si la consola no tiene ese idioma.
    private static func codigoTelefono(_ etiqueta: String) -> String? {
        let partes = etiqueta.replacingOccurrences(of: "_", with: "-")
            .split(separator: "-").map(String.init)
        guard let primera = partes.first else { return nil }
        let idioma = primera.lowercased()
        var escritura = ""
        var region = ""
        for parte in partes.dropFirst() {
            if parte.count == 4 && escritura.isEmpty && region.isEmpty {
                escritura = parte.lowercased()
            } else if (parte.count == 2 || parte.count == 3)
                        && region.isEmpty {
                region = parte.lowercased()
            }
        }
        switch idioma {
        case "ja": return "ja"
        case "en":
            return region.isEmpty || region == "us" || region == "ca"
                || region == "ph" ? "en-US" : "en-GB"
        case "fr": return region == "ca" ? "fr-CA" : "fr"
        case "de": return "de"
        case "it": return "it"
        case "es":
            return region.isEmpty || region == "es" ? "es" : "es-419"
        case "nl": return "nl"
        case "pt": return region == "br" ? "pt-BR" : "pt"
        case "ru": return "ru"
        case "ko": return "ko"
        case "pl": return "pl"
        case "th": return "th"
        case "zh":
            return escritura == "hant"
                || (escritura.isEmpty
                    && (region == "tw" || region == "hk" || region == "mo"))
                ? "zh-Hant" : "zh-Hans"
        default: return nil
        }
    }

    /// env completo de arranque: ajustes amables primero, luego
    /// PN_AMIIBO, catálogo global+juego, env.txt, entorno extra
    /// y el env del juego (lo último gana, como settingsEnv +
    /// líneas del jugador en el original).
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
            amiibo: juego.ajustes.amiiboEfectivo(global: global.amiiboGlobal),
            titleID: juego.catalogo.titleID)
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
    /// true en Ajustes globales: los de ámbito solo-por-juego
    /// (`scope=game`) no existen fuera de un juego y no salen.
    var esGlobal: Bool = false
    @State private var busqueda = ""
    @State private var editando: InterruptorAvanzado?

    private var visibles: [InterruptorAvanzado] {
        CatalogoInterruptores.todos.filter { i in
            if i.nivel == "internal" { return false }
            // PN_* y NX* los pone la app o el packer, no el
            // jugador: fuera del editor, como en el original.
            if i.nombre.hasPrefix("PN_") || i.nombre.hasPrefix("NX") {
                return false
            }
            if esGlobal && i.ambito == "game" { return false }
            if i.nivel == "developer" && !mostrarDesarrollador
                && valores[i.nombre] == nil { return false }
            if busqueda.isEmpty { return true }
            let q = busqueda.lowercased()
            return i.nombre.lowercased().contains(q)
                || i.titulo.lowercased().contains(q)
                || i.etiqueta.lowercased().contains(q)
                || i.areaEs.lowercased().contains(q)
                || i.area.lowercased().contains(q)
        }
    }

    var body: some View {
        List {
            Section {
                Text("Valor «Auto» por defecto: no se escribe nada y decide la app o el perfil del juego. Lo que fijes forma el env.txt y al jugar se aplica al motor antes de que cargue (la última línea gana; después van tu env.txt de Documents/Peanuts, el entorno extra del juego y env-<ID del juego>.txt). Las claves PN_ y NX las pone la app y no se editan aquí. Las marcadas «Sin efecto en iOS» se pasan igual, pero en iPhone nadie las lee: toca una para ver el motivo.")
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
                                        Text("\(i.nombre) · \(i.areaEs)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                        if !CatalogoInterruptores.seHonra(i.nombre) {
                                            Text("Sin efecto en iOS")
                                                .font(.caption2)
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                    Spacer()
                                    Text(valores[i.nombre]
                                            .map { i.textoValor($0) } ?? "Auto")
                                        .foregroundStyle(valores[i.nombre] == nil
                                                         ? .secondary : .primary)
                                        .font(.callout)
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
                        LabeledContent("Área", value: interruptor.areaEs)
                    }
                    if !interruptor.pruebaSi.isEmpty {
                        Text("El original lo recomienda solo en un caso concreto; si no es el tuyo, déjalo en Auto.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !interruptor.aviso.isEmpty {
                        Text("Aviso del original: puede afectar a la estabilidad, a la memoria o al aspecto del juego. Pruébalo solo si buscas ese efecto.")
                            .foregroundStyle(.orange)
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
                    if let rango = interruptor.rango {
                        Text("Valor entre \(rango.minimo) y \(rango.maximo)\(rango.unidad.isEmpty ? "" : " \(rango.unidad)").")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(opcionesRapidas) { opcion in
                        Button {
                            valores[interruptor.nombre] = opcion.valor
                            cerrar()
                        } label: {
                            HStack {
                                Text(opcion.etiqueta)
                                Spacer()
                                if valores[interruptor.nombre] == opcion.valor {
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
                            if errorValor(v) == nil {
                                valores[interruptor.nombre] = v; cerrar()
                            }
                        }
                        .disabled(errorValor(
                            texto.trimmingCharacters(in: .whitespaces)) != nil)
                    }
                    if let error = errorValor(
                        texto.trimmingCharacters(in: .whitespaces)),
                       !texto.isEmpty {
                        Text(error).font(.caption).foregroundStyle(.orange)
                    }
                }
                Section("Qué hace") {
                    Text(interruptor.explicacionEs).font(.caption)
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

    /// Valor propio válido según el tipo del original: un
    /// interruptor solo 0/1, un número dentro de su rango si lo
    /// declara y una elección entre sus opciones. nil = vale.
    private func errorValor(_ v: String) -> String? {
        if v.isEmpty { return "Escribe un valor o deja Auto." }
        if v.contains(where: { $0.isNewline }) {
            return "El valor no puede llevar saltos de línea."
        }
        switch interruptor.tipo {
        case "toggle":
            return v == "0" || v == "1"
                ? nil : "Solo vale 0 (apagado) o 1 (encendido)."
        case "number":
            guard let n = Double(v.replacingOccurrences(of: ",", with: "."))
            else { return "Tiene que ser un número." }
            if let rango = interruptor.rango,
               let minimo = Double(rango.minimo),
               let maximo = Double(rango.maximo),
               n < minimo || n > maximo {
                return "Fuera del rango del original (\(rango.minimo)–\(rango.maximo))."
            }
            return nil
        case "choice":
            let opciones = interruptor.opcionesParseadas
            return opciones.isEmpty
                || opciones.contains(where: { $0.valor == v })
                ? nil : "Elige una de las opciones del original."
        default:
            return nil
        }
    }

    /// Opciones rápidas con etiqueta en español; se guarda
    /// solo el valor. Los valores de ejemplo de un rango van
    /// con su unidad en la etiqueta.
    private var opcionesRapidas: [InterruptorAvanzado.Opcion] {
        var lista = interruptor.opcionesParseadas
        if lista.isEmpty && interruptor.tipo == "toggle" {
            lista = [InterruptorAvanzado.Opcion(etiqueta: "Apagado",
                                                valor: "0"),
                     InterruptorAvanzado.Opcion(etiqueta: "Encendido",
                                                valor: "1")]
        }
        let unidad = interruptor.rango?.unidad ?? ""
        for ejemplo in interruptor.valoresEjemplo
        where !lista.contains(where: { $0.valor == ejemplo }) {
            lista.append(InterruptorAvanzado.Opcion(
                etiqueta: unidad.isEmpty ? ejemplo : "\(ejemplo) \(unidad)",
                valor: ejemplo))
        }
        return lista
    }
}
