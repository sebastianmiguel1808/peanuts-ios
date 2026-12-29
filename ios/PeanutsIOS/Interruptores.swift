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

    /// Claves que el catálogo declara `toggle` pero cuyo
    /// lector no es booleano (r21-motor): ofrecer solo
    /// Apagado/Encendido emitía `DM_FPS_LIMIT=1` (1 fps),
    /// `DM_LANG=1` (caía a en-US), `DM_NVN_GPU_TS=1`
    /// (segmento con aviso) o `DM_MOTION_SENS=0` (ignorado),
    /// y esa línea va tras la amable y la pisaba. Sus
    /// opciones reales son estas; el valor propio se valida
    /// contra el mismo formato y un valor guardado que no
    /// lo cumple no sale en el env.txt (ver `envTxt`).
    var opcionesDelMotor: [Opcion]? {
        func ops(_ pares: [(String, String)]) -> [Opcion] {
            pares.map { Opcion(etiqueta: $0.0, valor: $0.1) }
        }
        switch nombre {
        case "DM_FPS_LIMIT", "DM_FPS_TARGET":
            return ops(CatalogoInterruptores.valoresFps(clave: nombre).map {
                ($0 == "0" ? "El del juego" : "\($0) fps", $0)
            })
        case "DM_LANG":
            return IdiomasConsola.lista.map {
                Opcion(etiqueta: "\($0.1) (\($0.0))", valor: $0.0)
            }
        case "DM_MOTION_SENS":
            // Valor de máquina, con punto siempre: sin locale
            // «%.2f» sigue el idioma del teléfono («0,75» en
            // español) y el setter en vivo de PuenteMotor
            // parseaba con Float(), que solo acepta punto:
            // la sensibilidad en vivo no se aplicaba (r50).
            // El motor acepta la coma al arrancar (r21), pero
            // lo guardado/emitido va con punto, como el editor
            // ya normalizaba al guardar a mano.
            return SensibilidadMovimiento.pasos.map {
                Opcion(etiqueta: SensibilidadMovimiento.texto($0),
                       valor: formatoJava($0, 2, coma: false)) }
        case "DM_NVN_GPU_TS":
            return ops([("Por segmento", "segment"),
                        ("Por envío", "submission")])
        case "DM_VK_PSO_ASYNC":
            return ops([("Apagado", "0")]
                + [1, 2, 3, 4].map {
                    ($0 == 1 ? "1 hilo" : "\($0) hilos", "\($0)") })
        case "DM_VK_DRIVER":
            return ops([("Del sistema", "system")])
        default:
            return nil
        }
    }

    /// Nota de formato para el editor, solo en las claves
    /// de arriba: el tipo del catálogo miente y hay que
    /// decir qué espera el lector de verdad.
    var notaValorEs: String? {
        switch nombre {
        case "DM_FPS_LIMIT":
            return "No es un interruptor: es un límite en fps. "
                + "Un 1 guardado por una versión anterior no "
                + "se emite; elige un valor de la lista o Auto."
        case "DM_FPS_TARGET":
            return "Elige un objetivo compatible con el perfil. "
                + "Los juegos con paso de fotograma fijo solo "
                + "admiten 0, 30 o 60 para ese paso."
        case "DM_LANG":
            return "No es un interruptor: es el código de "
                + "idioma de la consola (es, en-US, ja…)."
        case "DM_MOTION_SENS":
            return "Escribe un factor de giro positivo que quepa en "
                + "31 caracteres y se pueda representar en precisión "
                + "simple. El 50 % equivale a 0,50."
        case "DM_NVN_GPU_TS":
            return "No es un interruptor: segment (por "
                + "segmento) o submission (por envío)."
        case "DM_VK_PSO_ASYNC":
            return "No es un interruptor: hilos de pipelines "
                + "en segundo plano, de 0 a 4 (sin lector en "
                + "iOS, como el resto de DM_VK_*)."
        case "DM_VK_DRIVER":
            return "No es un interruptor: la carpeta o el "
                + ".so de un driver Vulkan, o system (sin "
                + "lector en iOS: Metal no usa drivers)."
        default:
            return nil
        }
    }

    /// Cómo se muestra un valor guardado: su etiqueta, no el
    /// valor crudo, cuando el original la declara. En las
    /// claves no booleanas un valor fuera de formato se
    /// marca no válido en vez de fingir «Encendido».
    func textoValor(_ valor: String) -> String {
        if let delMotor = opcionesDelMotor {
            if let opcion = delMotor.first(where: { $0.valor == valor }) {
                return opcion.etiqueta
            }
            return CatalogoInterruptores.valorDelMotor(
                clave: nombre, valor: valor) == nil
                ? "\(valor) (no válido)" : valor
        }
        let comparable = tipo == "number"
            ? valor.replacingOccurrences(of: ",", with: ".")
            : valor
        if let opcion = opcionesParseadas.first(
            where: { $0.valor == comparable }) {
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
              // Por elemento, como el catálogo de juegos: una
              // fila rota no vacía los 662 interruptores (con
              // la lista vacía el editor no enseña nada y
              // envTxt pierde la prioridad y los numéricos).
              let lista = try? JSONDecoder().decode(
                  ListaTolerante<InterruptorAvanzado>.self,
                  from: datos).elementos
        else { return [] }
        // Sin nombres repetidos ni vacíos: nombre es la
        // identidad del ForEach y la clave del diccionario
        // de búsqueda, como en Catalogo.cargar (r32).
        return sinDuplicados(lista.filter { !$0.nombre.isEmpty })
    }()

    /// Nombres del catálogo, una vez: la prioridad de
    /// envTxt y del decode de interruptores (r31/r32).
    static let nombres: Set<String> = Set(todos.map { $0.nombre })

    /// Texto de búsqueda sin acentos ni mayúsculas por
    /// interruptor, una vez: «graficos» encuentra
    /// «Gráficos», como el buscador de Ajustes. Plegar
    /// 662 filas en cada tecla y render era el coste.
    static let busquedaPlana: [String: String] = {
        var salida: [String: String] = [:]
        for i in todos {
            // El hay de AdvancedTable.visible (nombre,
            // etiqueta, pruebaSi y área) más el título y
            // el área en español: sin pruebaSi, buscar por
            // el síntoma («black screen») no encontraba
            // aquí lo que allí sí (r58).
            salida[i.nombre] = [i.nombre, i.titulo, i.etiqueta,
                                i.pruebaSi, i.area, i.areaEs]
                .joined(separator: " ")
                .folding(options: [.diacriticInsensitive,
                                   .caseInsensitive],
                         locale: nil)
        }
        return salida
    }()

    /// env.txt equivalente: una línea CLAVE=valor por interruptor fijado.
    /// «Auto» (ausente) no se escribe: decide la app o el perfil, como el original.
    /// Un valor con saltos de línea no puede colar claves extra: se
    /// aplana a espacios (las claves extra van en «Entorno extra»,
    /// donde el arranque ya filtra protegidas y online).
    /// Interruptores de tipo número, para la coma decimal.
    private static let numericos: Set<String> = Set(
        todos.filter { $0.tipo == "number" }.map { $0.nombre })

    /// Las `toggle` cuyo lector no es booleano (ver
    /// `InterruptorAvanzado.opcionesDelMotor`).
    static let clavesNoBooleanas: Set<String> = [
        "DM_FPS_LIMIT", "DM_FPS_TARGET", "DM_LANG",
        "DM_MOTION_SENS", "DM_NVN_GPU_TS", "DM_VK_PSO_ASYNC",
        "DM_VK_DRIVER",
    ]

    // Los dos lectores de hle_fpslock.c admiten listas distintas.
    // El selector y la validación deben aceptar los mismos valores.
    static func valoresFps(clave: String) -> [String] {
        let comunes = ["0", "15", "20", "30", "40", "45", "60"]
        return clave == "DM_FPS_LIMIT" ? comunes + ["90", "120"] : comunes
    }

    /// Valor normalizado de una clave no booleana, o nil si
    /// no cumple el formato de su lector. Las demás claves
    /// devuelven nil también: quien llama distingue con
    /// `clavesNoBooleanas`.
    static func valorDelMotor(clave: String,
                              valor: String) -> String? {
        // Con saltos también: un valor guardado «60\n»
        // (estado editado/importado) lo aplanaba envTxt a
        // «60 » y salía, pero la fusión global+juego y el
        // aviso «manual» de la página lo leían crudo, lo
        // daban por fuera de formato y el global ganaba
        // en silencio (r33). El editor sigue sin dejar
        // escribir saltos.
        // trim() de Java: con .whitespaces un valor
        // guardado «\u{00A0}60» valía aquí y salía al
        // env, donde el lector lo lee como 0.
        let v = ModKits.recortarJava(valor)
        switch clave {
        case "DM_FPS_LIMIT", "DM_FPS_TARGET":
            return valoresFps(clave: clave).contains(v) ? v : nil
        case "DM_LANG":
            // Código de consola o etiqueta BCP-47, que el
            // lector mapea (fr-FR es fr); 0/1 no es idioma.
            let etiqueta = v.replacingOccurrences(of: "_", with: "-")
            let partes = etiqueta.split(separator: "-", omittingEmptySubsequences: false)
            guard etiqueta.utf8.count <= 31, let primera = partes.first,
                  (2...3).contains(primera.count),
                  primera.allSatisfy({ $0.isASCII && $0.isLetter }),
                  partes.dropFirst().allSatisfy({
                      (2...8).contains($0.count)
                          && $0.allSatisfy({
                              $0.isASCII && ($0.isLetter || $0.isNumber) })
                  })
            else { return nil }
            // Una etiqueta desconocida haría que el lector saltara
            // a en-US y pisase una elección válida de la pantalla.
            return codigoTelefono(etiqueta)
        case "DM_MOTION_SENS":
            let conPunto = v.replacingOccurrences(
                of: ",", with: ".")
            // hle_hid.c usa un búfer de 32 bytes y un float.
            // Un Double finito aún puede convertirse en infinito
            // o cero al llegar al sensor.
            guard conPunto.utf8.count <= 31,
                  let factor = Float(conPunto),
                  factor.isFinite, factor > 0
            else { return nil }
            return conPunto
        case "DM_NVN_GPU_TS":
            return ["segment", "submission", "segment_gaps",
                    "segment_submit_gaps"].contains(v) ? v : nil
        case "DM_VK_PSO_ASYNC":
            return ["0", "1", "2", "3", "4"].contains(v)
                ? v : nil
        case "DM_VK_DRIVER":
            // 0/1 era el «Apagado/Encendido» de la versión
            // anterior, no una carpeta de driver.
            return v.isEmpty || v == "0" || v == "1" ? nil : v
        default:
            return nil
        }
    }

    private static let clavesInternet: Set<String> = [
        "DM_COOP_INTERNET", "DM_COOP_ROOM", "DM_COOP_RELAY",
    ]

    private static func claveDeJugador(_ clave: String) -> Bool {
        !clave.isEmpty && clave.utf8.count <= 128
            && clave.allSatisfy {
                $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_")
            }
            && !protegidas.contains(clave)
            && !clavesInternet.contains(clave)
            && !clave.hasPrefix("PN_ONLINE")
            && !clave.hasPrefix("PN_NEXTENDO_")
    }

    static func envTxt(_ valores: [String: String]) -> String {
        // Una clave guardada por una versión anterior no puede
        // colar líneas: solo claves [A-Z0-9_] y nunca las que
        // pone el launcher ni las online (ArranqueHost también
        // las salta, pero no deben ni salir de aquí).
        // Topes: el diccionario guardado puede traer miles
        // de claves o un valor de MiB y el env.txt entero
        // viajaba al arranque y a compartir. El catálogo
        // real tiene 662 interruptores, y sus claves van
        // primero: con el orden alfabético a secas, miles
        // de claves basura tempranas (estado editado o
        // importado) empujaban fuera del tope interruptores
        // reales fijados por el jugador (r31).
        // Filtrar antes de recortar, no solo priorizar
        // el catálogo: claves protegidas, en línea o con
        // valor fuera de formato ocupaban hueco del tope
        // y empujaban fuera claves válidas que no son
        // del catálogo (r32, continuación de r31).
        let claves = valores.keys.filter { clave in
            guard claveDeJugador(clave),
                  let crudo = valores[clave],
                  !crudo.utf8.contains(0)
            else { return false }
            return !clavesNoBooleanas.contains(clave)
                || valorDelMotor(clave: clave,
                                 valor: textoAcotado(
                                     crudo, maximo: 4096)
                                     .components(
                                         separatedBy: .newlines)
                                     .joined(separator: " "))
                    != nil
        }.sorted {
            (nombres.contains($0) ? 0 : 1, $0)
                < (nombres.contains($1) ? 0 : 1, $1)
        }
        return claves.prefix(4096).compactMap {
            clave -> String? in
            guard let crudo = valores[clave] else { return nil }
            var valor = textoAcotado(crudo, maximo: 4096)
                .components(separatedBy: .newlines).joined(separator: " ")
            // Toggle no booleano con valor fuera de formato
            // (el «Encendido»=1 de una versión anterior):
            // no sale. Emitirlo pisaba la línea amable y el
            // lector lo rechazaba o lo leía como otra cosa.
            if let normalizado = Self.valorDelMotor(
                clave: clave, valor: valor) {
                valor = normalizado
            } else if Self.clavesNoBooleanas.contains(clave) {
                return nil
            }
            // Un número guardado con coma decimal por una
            // versión anterior llegaba al motor como su
            // parte entera («1,5» = 1): con punto al salir.
            if Self.numericos.contains(clave) {
                valor = valor.replacingOccurrences(
                    of: ",", with: ".")
            }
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
        // Un «Encendido» antiguo en una opción que ya no es
        // booleana tampoco debe tapar la elección global válida.
        let juegoValido = juego.filter { clave, valor in
            !valor.utf8.contains(0) && (!clavesNoBooleanas.contains(clave)
                || valorDelMotor(clave: clave, valor: valor) != nil)
        }
        return envTxt(globalValido.merging(juegoValido) { _, delJuego in delJuego })
    }

    /// Líneas CLAVE=valor de un archivo env del jugador en
    /// Documents/Peanuts, como `GameActivity.envLines` del
    /// original: sin líneas vacías, sin comentarios (#) y solo
    /// con «=» tras la clave. Si el archivo no existe, nada.
    private static func lineasArchivoEnv(_ nombreArchivo: String) -> [String] {
        // Con tope y solo archivo regular: un env.txt de
        // gigas (o un FIFO) en Documents/Peanuts tumbaba o
        // colgaba cada arranque del juego.
        guard let documentos = FileManager.default.urls(
                for: .documentDirectory, in: .userDomainMask).first
        else { return [] }
        let carpeta = documentos.appendingPathComponent(
            "Peanuts", isDirectory: true)
        let archivo = carpeta.appendingPathComponent(nombreArchivo)
        // Peanuts/ o el env enlazados: las líneas salían
        // de otra carpeta/archivo como si fueran del
        // jugador (r28 lo nombró; r29 lo cierra).
        guard !PartidasJuegoView.esEnlace(carpeta),
              !PartidasJuegoView.esEnlace(archivo),
              let datos = archivo.datosSiNoPasaDe(1 << 20)
        else { return [] }
        // Con reemplazo U+FFFD, como el envLines del
        // original (`new String(bytes, UTF_8)`): un byte
        // Latin-1 en un comentario tiraba aquí las líneas
        // manuales enteras y en Android corrían (r51-
        // datos). Los detectores de la huella Local
        // (paresEnvManual y valoresEnv) decodifican igual
        // desde r52-datos: si uno volviera a estricto, la
        // huella contaría otra cosa que lo que corre.
        // Sin quitar el BOM, como allí y en los
        // detectores: su primera línea no manda.
        return lineasManuales(ModKits.textoJavaUTF8(datos))
    }

    /// Claves que los env.txt del jugador (general y de
    /// este juego) dejan pasar al motor, con el mismo
    /// filtro que fusionando: la página del juego las
    /// necesita para no prometer su límite/forma encima
    /// de una línea manual de archivo, que manda igual
    /// que la del entorno extra (r35 solo miraba esa).
    static func clavesManualesEnArchivos(
        titleID: String) -> Set<String> {
        var claves: Set<String> = []
        var nombres = ["env.txt"]
        if !titleID.isEmpty,
           // Solo ASCII: un title ID con letras Unicode
           // se interpolaba en el nombre y dos ids que
           // solo difieren en normalización caían en el
           // mismo env-<id>.txt en APFS (env de otro
           // juego); los reales y SINID-… son ASCII.
           titleID.allSatisfy({
               $0.isASCII && ($0.isLetter || $0.isNumber
                   || $0 == "-" || $0 == "_")
           }) {
            nombres.append("env-\(titleID).txt")
        }
        for nombre in nombres {
            for linea in lineasArchivoEnv(nombre) {
                if let corte = linea.firstIndex(of: "=") {
                    // Recorte explícito también aquí:
                    // lineasManuales ya reescribe
                    // «CLAVE =valor» sin el espacio, pero
                    // esta función no debe depender de
                    // eso —insertar «CLAVE » dejaba a la
                    // página prometiendo su límite/forma
                    // encima del manual que sí manda al
                    // arrancar (r43-datos, r44).
                    claves.insert(ModKits.recortarJava(
                        String(linea[..<corte])))
                }
            }
        }
        return claves
    }

    // Mismo filtro para archivos, texto pegado y todas las vías
    // de arranque. Un NUL cortaría el resto de env.txt al pasar a C.
    private static func lineasManuales(_ texto: String) -> [String] {
        // Solo \n y trim() de Java, como envLines del
        // original: isNewline partía también por CR
        // suelto/VT/FF/NEL/U+2028/U+2029 (una segunda
        // clave dentro del valor corría aquí y no
        // allí) y .whitespaces recortaba el NBSP
        // inicial (la clave mandaba aquí y no allí)
        // pero no U+0001 (al revés) (r69).
        texto.split(separator: "\n").compactMap { linea in
            let limpia = ModKits.recortarJava(String(linea))
            guard !limpia.utf8.contains(0), !limpia.hasPrefix("#"),
                  let corte = limpia.firstIndex(of: "=")
            else { return nil }
            // «CLAVE =valor» vale en el original (envLines
            // pasa la línea y has() recorta la clave): aquí
            // la clave con el espacio final no pasaba
            // claveDeJugador y la línea se tiraba en
            // silencio, p. ej. un env.txt traído de Android
            // (r35). Se reescribe sin el espacio; el valor
            // va tal cual tras el «=», como en el original.
            let clave = ModKits.recortarJava(
                String(limpia[..<corte]))
            guard claveDeJugador(clave) else { return nil }
            return clave + String(limpia[corte...])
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
        let extra = lineasManuales(entornoExtra)
        if !extra.isEmpty { partes.append(extra.joined(separator: "\n")) }
        if let titleID,
           !titleID.isEmpty,
           // También SINID-… (con guion): su env-<id>.txt
           // nunca se leía. Sin barra ni puntos: el nombre
           // no sale de Documents/Peanuts.
           // Solo ASCII: un title ID con letras Unicode
           // se interpolaba en el nombre y dos ids que
           // solo difieren en normalización caían en el
           // mismo env-<id>.txt en APFS (env de otro
           // juego); los reales y SINID-… son ASCII.
           titleID.allSatisfy({
               $0.isASCII && ($0.isLetter || $0.isNumber
                   || $0 == "-" || $0 == "_")
           }) {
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
    // `conLector` es la lista medida buscando el literal
    // "CLAVE" en las fuentes compiladas
    // (engine/manifests/fuentes-motor.txt) y sus cabeceras,
    // menos las que solo salen en la lista de protegidas de
    // ArranqueHost.c, que nadie lee (r22: DM_GUEST_VULKAN y
    // DM_PROFILE_PAIRS/MANIFEST/PROGRAMS salieron por eso;
    // su veredicto ya era el de protegida). 225 de 662.
    // Regenerarla es repetir esa búsqueda; si el motor gana
    // un lector, su clave entra aquí. Ojo con las 24 de
    // r21-motor (DM_AUDIO_FEED/STALL_MS, DM_AV1_MC_FAIL,
    // DM_DAV1D_*, 13 DM_DBFZ_*, DM_DIRTY_BLOCK_AT/KB,
    // DM_DIRTY_FAULT_RUN_KB/SITES, DM_MOVIE_RGBA_NEON,
    // DM_SPARSE3D_STD): sus lectores están en los duplicados
    // Android excluidos del manifiesto (hle_audio.c,
    // hle_movie*.c, nvn_dirty.c, nvn_tex.c de peanuts/) o en
    // mods/dbfz, que no se compila; la pieza Apple que entra
    // no las lee, así que «sin efecto en iOS» es lo veraz y
    // no entran hasta que un lector compilado las lea.

    /// Claves que solo pone el launcher (ArranqueHost.c
    /// clave_protegida, como GameActivity.PROTECTED y más): una
    /// línea del jugador no las pisa, se salta con nota en el log.
    static let protegidas: Set<String> = [
        "DM_SAVE", "DM_ROMFS", "DM_TEMP", "DM_ROOT", "DM_AOC_DIR",
        "DM_GUEST_VULKAN", "HOME", "DM_PROFILE_PATH",
        "DM_PROFILE_SEED", "DM_PROFILE_PAIRS", "DM_PROFILE_PROGRAMS",
        "DM_PROFILE_MANIFEST", "DM_NX_KEYS", "DM_MSL_DIR",
        "DM_NVN_SHMAP", "PN_SPV_DIR", "TMPDIR",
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
        DM_HITCH_DUMP DM_HLECOUNT DM_HLECOUNT_AT DM_IMPORTS DM_KBD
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
        DM_PROBE_LIVE DM_PROBE_POLL DM_PROBE_WATCH DM_PROFILE_PATH DM_PROFILE_SEED DM_PROGRAM_ID
        DM_QOS_EDGES DM_QOS_MAP DM_REC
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
        if clavesInternet.contains(nombre) {
            return "Local solo admite partidas en la red local. "
                + "La app omite esta clave de juego por internet."
        }
        if protegidas.contains(nombre) {
            return "La pone la app (ruta del pack/contenedor): "
                + "tu línea no la pisa, se salta al arrancar."
        }
        if nombre.hasPrefix("PN_ONLINE") || nombre.hasPrefix("PN_NEXTENDO_") {
            return "Clave en línea: solo la pone la app con una "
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
        if ["DM_AUDIO_FEED", "DM_AUDIO_STALL_MS",
            "DM_AV1_MC_FAIL", "DM_DAV1D_FRAME_DELAY",
            "DM_DAV1D_THREADS", "DM_DIRTY_BLOCK_AT",
            "DM_DIRTY_BLOCK_KB", "DM_DIRTY_FAULT_RUN_KB",
            "DM_DIRTY_FAULT_SITES", "DM_MOVIE_RGBA_NEON",
            "DM_SPARSE3D_STD"].contains(nombre) {
            return "La lee la pieza Android de esa parte del "
                + "motor; en iPhone entra la pieza Apple "
                + "equivalente, que no lee esta clave."
        }
        if nombre.hasPrefix("DM_DBFZ_") {
            return "De un mod de juego concreto que en iOS aún no "
                + "se compila como librería aparte."
        }
        if nombre.hasPrefix("DM_MEM_FILEBACK") {
            return "Ahorro de RAM de Android (pools en archivo, "
                + "vka_mem.c): en iOS esa pieza está vacía."
        }
        if nombre == "DM_RES_SCALE" || nombre == "DM_RES_SCALE_POT" {
            return "Escala de resolución de Android (vka_resscale): "
                + "en iOS bajar de 1× es DM_RENDER_SCALE (0,5–1) y "
                + "subir de 1× no tiene lector."
        }
        if nombre == "DM_OVERLAY" {
            return "La lee esta app, no el motor: 0 esconde la "
                + "superposición sobre el juego y 1 la muestra, "
                + "por encima del ajuste «Superposición» "
                + "(también con el ajuste Personalizado)."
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

    /// Líneas de fps de un estado de ajustes, tal cual
    /// salen al arrancar. El menú en el juego las reusa
    /// en vivo: aplicar solo DM_FPS_LIMIT dejaba el
    /// present/target/hz del arranque anterior (volver a
    /// «El del juego» en Animal Crossing quitaba el
    /// límite pero dejaba el present a tick de pantalla
    /// sin tope, el fallo que r23 cerró al arrancar).
    static func lineasFps(juego: AjustesJuego,
                          catalogo: JuegoCatalogo?,
                          global: AjustesApp,
                          hzPantalla: Int)
        -> [(clave: String, valor: String)] {
        var lineas: [(clave: String, valor: String)] = []
        func pon(_ clave: String, _ valor: String) {
            lineas.append((clave, valor))
        }
        // Límite de fps: DM_FPS_LIMIT (hle_fpslock.c). Sin
        // elección manda el defecto del perfil (fps_limit,
        // o 60 en los solo-presenta/fps_owned_default, como
        // Prefs.paceCap): en iOS el motor ignora el
        // fps_limit del perfil (solo Android lo aplica) y
        // sin esta línea 111 juegos limitados arrancaban
        // sin su límite y Animal Crossing sin su variante
        // 60 por defecto. El perfil gana al global, como en
        // el original. Sin defecto de perfil ni global no
        // se escribe: manda fps_target de profile.bin o el
        // juego tal cual. 90/120 necesitan present y vsync
        // a ese ritmo, capados a la pantalla.
        let limite = catalogo?.limiteFpsEfectivo(
            eleccion: juego.limiteFps,
            global: global.limiteFpsGlobal)
            ?? juego.limiteFps ?? global.limiteFpsGlobal
        if let limite, limite > 0 {
            // FrameRateCaps.onScreen del original: un 90/120
            // guardado corre a lo que la pantalla da (120 en
            // una de 60 corre a 60); antes DM_FPS_LIMIT salía
            // 120 con present/vsync a 60 y el ritmo interno
            // paceaba contra un límite imposible (r62).
            let limite = limite > 60 && hzPantalla > 0
                ? max(60, min(limite, hzPantalla)) : limite
            pon("DM_FPS_LIMIT", "\(limite)")
            if limite > 60 {
                pon("DM_PRESENT_HZ", "\(limite)")
                pon("DM_VSYNC_HZ", "\(limite)")
            }
            // Solo-presenta: presents al tick de pantalla,
            // como el original (optInPresentRate); sin esto
            // el intervalo del juego paceaba contra el
            // límite y el ritmo salía a saltos.
            if let catalogo, catalogo.fpsSoloPresenta,
               catalogo.fpsLimitePerfil == 0 {
                pon("DM_PRESENT_INTERVAL", "display")
            }
            // Modos nativos sin plan locker: el objetivo del
            // motor sigue al modo (fpsModeTarget), si no el
            // paso interno quedaba al fps_target del perfil
            // contra un límite de otro ritmo.
            if let catalogo, !catalogo.fpsModos.isEmpty,
               !catalogo.tienePlanFpsLocker {
                pon("DM_FPS_TARGET",
                    limite == 120 ? "0"
                        : limite == 30 ? "30" : "60")
            }
        } else if limite == 0, let catalogo,
                  catalogo.esLimitadoPerfil
                    || catalogo.fpsObjetivoPerfil > 0
                    || catalogo.fpsSoloPresenta {
            // «El del juego» efectivo (elección del juego o
            // global, o defecto ownedBefore sin modos) es el
            // Game owned del original: sin límite ni
            // objetivo y presents como el juego los pide.
            // No escribir nada dejaba el present_interval
            // display del perfil sin límite que lo capara, y
            // en un no limitado con fps_target el objetivo
            // del perfil seguía paceando contra el «El del
            // juego» expreso.
            pon("DM_FPS_LIMIT", "0")
            pon("DM_FPS_TARGET", "0")
            pon("DM_PRESENT_INTERVAL", "game")
            pon("DM_PRESENT_HZ", "60")
            pon("DM_VSYNC_HZ", "60")
            pon("DM_FPS_DECOUPLE", "0")
        } else if limite == nil,
                  (catalogo?.fpsObjetivoPerfil ?? 0) == 0 {
            // Juego de objetivo sin elección, sin global
            // y sin fps_target de perfil: el original
            // emite DM_FPS_TARGET=60 (targetDefault);
            // aquí no salía nada y el host quedaba a su
            // defecto sin decirlo (r63). Con fps_target
            // de perfil no se emite: manda el perfil.
            pon("DM_FPS_TARGET", "60")
        }
        return lineas
    }

    static func lineasAjustes(juego: AjustesJuego,
                              catalogo: JuegoCatalogo? = nil,
                              global: AjustesApp,
                              hzPantalla: Int) -> [String] {
        var lineas: [String] = []
        func pon(_ clave: String, _ valor: String) {
            lineas.append("\(clave)=\(valor)")
        }
        // Modo consola (ScreenMode.env): sin línea si
        // el efectivo es el del perfil o el juego es
        // portátil fijo; el defecto always/low_ram sí
        // escribe, y una elección Sobremesa ya no pisa
        // un juego que necesita portátil (r71).
        if let catalogo {
            let modo = catalogo.modoConsolaEfectivo(
                eleccion: juego.modoConsola,
                global: global.modoConsolaGlobalEleccion)
            if modo != catalogo.modoConsolaDelPerfil {
                pon("DM_OPMODE", modo == .sobremesa ? "1" : "0")
            }
        } else if let modo = juego.modoConsola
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
                formatoJava(max(0.5, escala), 2,
                            coma: false))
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
        // Relación de aspecto: la honran los juegos con
        // aspect_plan en su perfil (loader.c asp_shape, que
        // lee DM_ASPECT_PLAN: sin emitirlo la forma elegida
        // no hacía nada en los 39 juegos con plan), los de
        // cámara del host (filas aspect) y la variante
        // nativa; para el resto la línea queda sin efecto,
        // como en el original sin variante. Solo una forma
        // de las ofrecidas: una guardada fuera de la lista
        // no se emite a ciegas con su plan.
        let aspecto = catalogo?.relacionAspectoValida(
            juego.relacionAspecto)
            ?? juego.relacionAspecto.flatMap {
                ["16:9", "4:3", "21:9"].contains($0) ? $0 : nil
            }
        // «screen» sale como la forma real de la ventana
        // (ScreenShape.ratio); cerca de 16:9 no sale nada
        // y el juego queda tal cual, como el original (r62).
        let aspectoReal = aspecto == "screen"
            ? JuegoCatalogo.formaPantalla() : aspecto
        if let aspectoReal {
            pon("DM_VK_PICTURE_ASPECT", aspectoReal)
        }
        // El plan viaja siempre que el perfil lo trae,
        // como el original: sin elección, con 16:9 o con
        // una forma manual en env.txt (que gana después)
        // antes no salía y la forma manual no actuaba
        // en los juegos con plan (r63).
        if let plan = catalogo?.planAspecto, !plan.isEmpty {
            pon("DM_ASPECT_PLAN", plan)
        }
        for (clave, valor) in lineasFps(juego: juego,
                                        catalogo: catalogo,
                                        global: global,
                                        hzPantalla: hzPantalla) {
            pon(clave, valor)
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
        // Temporización de GPU (nvn_mtl.m): la elección de
        // este juego, por segmento o por envío; sin elección
        // no se escribe y manda el perfil, como Prefs.gpuTs.
        if let ts = juego.temporizacionGPUEleccion {
            pon("DM_NVN_GPU_TS", ts)
        }
        // Vibración y sensibilidad de movimiento (hle_hid.c,
        // haptics_apple.m; ambas también en vivo).
        pon("DM_RUMBLE", juego.vibracion ? "1" : "0")
        // Etiquetas Xbox: fila eliminada upstream; un valor
        // guardado antiguo ya no se emite (paridad 100p).
        pon("DM_MOTION_SENS",
            formatoJava(juego.sensibilidadMovimiento, 2,
                        coma: false))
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
        // Display por juego (PictureFit): su elección o el
        // Predeterminado global de Ajustes › Pantallas.
        let tamanoImagen = TamanoImagen.normalizado(
            juego.tamanoPantallaEleccion ?? global.tamanoPantalla)
        let posicionImagen = juego.posicionPantallaEleccion
            ?? global.posicionPantalla
        if tamanoImagen < 1 || posicionImagen != "Centro" {
            pon("DM_VIEWPORT_CUSTOM", "1")
            pon("DM_VIEWPORT_SCALE",
                formatoJava(max(0.6, tamanoImagen), 2,
                            coma: false))
            pon("DM_VIEWPORT_Y", posicionImagen == "Arriba"
                ? "-1" : posicionImagen == "Abajo" ? "1" : "0")
        }
        return lineas
    }

    /// Códigos de consola del original (`GameLanguage.CODES`).
    private static let codigosIdioma: Set<String> = [
        "en-US", "en-GB", "ja", "fr", "fr-CA", "de", "it", "es",
        "es-419", "nl", "pt", "pt-BR", "ru", "ko", "zh-Hans",
        "zh-Hant", "pl", "th",
    ]

    /// Etiqueta de «Idioma del teléfono» con el idioma ya
    /// resuelto, como `GameLanguage.label` del original: sin
    /// él no se sabía si el juego saldría en español o en
    /// inglés por no ser idioma de consola (r62).
    static var etiquetaTelefono: String {
        if let codigo = codigoIdioma("Idioma del teléfono") {
            return "Idioma del teléfono · "
                + IdiomasConsola.nombre(codigo)
        }
        return "Idioma del teléfono · no es de consola, "
            + "Inglés (EE. UU.)"
    }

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

    /// env completo de arranque: ajustes amables primero,
    /// líneas de paridad (DM_TIME, DM_VK_CRT, DM_DRS),
    /// luego PN_AMIIBO, catálogo global+juego, env.txt,
    /// entorno extra y el env del juego (lo último gana,
    /// como settingsEnv + líneas del jugador en el
    /// original). Sin las de paridad esta vía perdía la
    /// hora, el CRT y la resolución dinámica que las
    /// vías reales de Vistas/PaginaJuego sí anteponen
    /// (r30).
    static func envArranque(juego: JuegoBiblioteca, global: AjustesApp,
                            hzPantalla: Int) -> String {
        let ajustes = (lineasAjustes(juego: juego.ajustes,
                                     catalogo: juego.catalogo,
                                     global: global,
                                     hzPantalla: hzPantalla)
            + LineasArranqueParidad.lineas(juego: juego.ajustes,
                                           global: global))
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
    @State private var exportandoEnv = false
    @State private var confirmarRestablecer = false

    /// Lista enseñada y total de coincidencias: el
    /// corte en 50 era mudo (r94) y una búsqueda
    /// ancha parecía no tener la fila buscada.
    private var visibles: (lista: [InterruptorAvanzado],
                           total: Int) {
        // AdvancedTable.visible: trim() de Java, palabras
        // por \s ASCII y cada palabra en el hay (aquí
        // plegado, por el español), no la frase entera;
        // un NBSP entre palabras no parte allí y aquí
        // partía con .whitespaces/isWhitespace. Nombre
        // exacto encuentra su fila developer sin el
        // interruptor, y la búsqueda para en 50
        // (SEARCH_MAX) (r58).
        let q = ModKits.recortarJava(
            consultaAcotada(busqueda)).lowercased()
        let palabras = q.split(whereSeparator: {
            " \t\n\u{B}\u{C}\r".contains($0)
        }).map {
            String($0).folding(
                options: [.diacriticInsensitive,
                          .caseInsensitive], locale: nil)
        }
        let lista = CatalogoInterruptores.todos.filter { i in
            if i.nivel == "internal" { return false }
            // PN_* y NX* los pone la app o el packer, no el
            // jugador: fuera del editor, como en el original.
            if i.nombre.hasPrefix("PN_") || i.nombre.hasPrefix("NX") {
                return false
            }
            if esGlobal && i.ambito == "game" { return false }
            if i.nivel == "developer" && !mostrarDesarrollador
                && q != i.nombre.lowercased() { return false }
            if palabras.isEmpty { return true }
            let hay = CatalogoInterruptores
                .busquedaPlana[i.nombre] ?? ""
            return palabras.allSatisfy { hay.contains($0) }
        }
        return palabras.isEmpty
            ? (lista, lista.count)
            : (Array(lista.prefix(50)), lista.count)
    }

    var body: some View {
        // Una vez por render: visibles se calculaba por
        // grupo y al final, filtrando 662 filas cada vez.
        let resultado = visibles
        let visiblesAhora = resultado.lista
        return List {
            Section {
                Text("Valor «Auto» por defecto: no se escribe nada y decide la app o el perfil del juego. Lo que fijes forma el env.txt y al jugar se aplica al motor antes de que cargue (la última línea gana; después van tu env.txt de Documents/Peanuts, el entorno extra del juego y env-<ID del juego>.txt). Las claves PN_ y NX las pone la app y no se editan aquí. Las marcadas «Sin efecto en iOS» se pasan igual, pero en iPhone nadie las lee: toca una para ver el motivo.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Fijados", value: "\(valores.count)")
                LabeledContent("Motor", value: PuenteMotor.estadoTexto)
                if !valores.isEmpty {
                    // Bajo demanda: envTxt de miles de valores
                    // (hasta ~16 MB con los topes) se construía
                    // entero en cada render y cada tecla.
                    Button {
                        exportandoEnv = true
                    } label: {
                        Label("Compartir env.txt",
                              systemImage: "square.and.arrow.up")
                    }
                    // AdvancedPage del original confirma
                    // (confirmDanger): aquí un toque borraba
                    // todos los interruptores fijados, global
                    // o de este juego, sin vuelta atrás.
                    Button("Restablecer todo", role: .destructive) {
                        confirmarRestablecer = true
                    }
                    .confirmationDialog(
                        "¿Restablecer todo?",
                        isPresented: $confirmarRestablecer,
                        titleVisibility: .visible) {
                        Button("Seguir sin restablecer",
                               role: .cancel) {}
                        Button("Restablecer todo",
                               role: .destructive) { valores = [:] }
                    } message: {
                        // También caen las claves sin fila
                        // (protegidas o fuera de catálogo que
                        // vinieran en el estado): el texto de
                        // antes solo hablaba de las filas de
                        // Avanzado y «Fijados» las cuenta
                        // todas (r35).
                        Text(esGlobal
                             ? "Cada fila que fijaste en Avanzado vuelve a Auto, para todos los juegos, y también se quitan las claves fijadas que no tienen fila."
                             : "Cada fila que fijaste para este juego vuelve a Auto, y también se quitan las claves fijadas que no tienen fila.")
                    }
                }
            }
            ForEach(["friendly", "advanced", "developer"], id: \.self) { nivel in
                let grupo = visiblesAhora.filter { $0.nivel == nivel }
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
                                                .foregroundStyle(TemaPeanuts.aviso)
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
            if resultado.total > visiblesAhora.count {
                Text("Se enseñan los \(visiblesAhora.count) primeros de \(resultado.total): afina la búsqueda para ver el resto.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if visiblesAhora.isEmpty {
                Text("Sin resultados. Los de desarrollador se muestran con «Mostrar opciones de desarrollador» en Ajustes › Desarrollador.")
                    .foregroundStyle(.secondary)
                if !busqueda.isEmpty {
                    Button("Limpiar búsqueda") { busqueda = "" }
                }
            }
        }.temaFormulario()
        .navigationTitle(titulo)
        .searchable(text: $busqueda, prompt: "Nombre o DM_…")
        .onChange(of: busqueda) { _, nuevo in
            if nuevo.utf8.count > 256 {
                busqueda = textoAcotado(nuevo, maximo: 256)
            }
        }
        .sheet(item: $editando) { i in
            EditorInterruptor(interruptor: i, valores: $valores)
        }
        .sheet(isPresented: $exportandoEnv) {
            NavigationStack {
                Form {
                    // Sin ID/nombre ni coop/nextendo: el env
                    // de arranque sí los lleva si el jugador
                    // los fijó, pero el compartido no los
                    // necesita para diagnosticar nada. Sin
                    // distinguir caja y con DM_COOP_JOIN:
                    // claveDeJugador acepta minúsculas y el
                    // filtro exacto dejaba salir dm_uid o la
                    // dirección de unión (r74).
                    ShareLink(
                        item: CatalogoInterruptores.envTxt(
                            valores.filter {
                                !["DM_UID", "DM_USER", "DM_USERS",
                                  "DM_COOP_JOIN", "DM_COOP_ROOM",
                                  "DM_COOP_RELAY"].contains(
                                    mayusculasASCII($0.key))
                                // Todo PN_NEXTENDO_* (r80):
                                // SERVER/COUNTRY/NAT salían
                                // con solo token/pin/pid.
                                && !mayusculasASCII($0.key)
                                    .hasPrefix("PN_NEXTENDO_")
                                // DM_COOP=join:<IP> lleva la
                                // dirección del anfitrión (r77).
                                && !(mayusculasASCII($0.key)
                                     == "DM_COOP" && $0.value
                                     .trimmingCharacters(
                                         in: .whitespaces)
                                     .lowercased()
                                     .hasPrefix("join:"))
                            })) {
                        Label("Compartir env.txt",
                              systemImage: "square.and.arrow.up")
                    }
                    Text("Lleva los interruptores que fijaste, sin "
                         + "tu ID ni tu nombre de jugador. "
                         + "Compártelo solo con quien quieras que "
                         + "lo vea.")
                        .font(.caption).foregroundStyle(.secondary)
                }.temaFormulario()
                .navigationTitle("Compartir env.txt")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Cerrar") { exportandoEnv = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}

private struct EditorInterruptor: View {
    let interruptor: InterruptorAvanzado
    @Binding var valores: [String: String]
    @Environment(\.dismiss) private var cerrar
    @FocusState private var editandoValor: Bool
    @State private var texto: String

    init(interruptor: InterruptorAvanzado,
         valores: Binding<[String: String]>) {
        self.interruptor = interruptor
        self._valores = valores
        // Sembrado al nacer, no en onAppear: si la hoja
        // reaparecía (p. ej. tras un aviso) el onAppear
        // pisaba lo que el jugador ya había tecleado con
        // el valor guardado (r35; menor nombrado en r34).
        self._texto = State(
            initialValue: valores.wrappedValue[interruptor.nombre] ?? "")
    }

    /// Valor guardado comparable con las opciones: un
    /// DM_MOTION_SENS guardado con coma decimal por una
    /// versión anterior («0,75») es la opción «0.75» de
    /// ahora y sin normalizar perdía su checkmark (r50).
    private var valorComparable: String? {
        guard let v = valores[interruptor.nombre] else { return nil }
        // Y en toda fila number: una guardada «1,5» por
        // una versión anterior perdía su checkmark
        // contra la opción «1.5» (r60).
        return interruptor.nombre == "DM_MOTION_SENS"
            || interruptor.tipo == "number"
            ? v.replacingOccurrences(of: ",", with: ".") : v
    }

    var body: some View {
        // Una vez por render: errorValor escaneaba el texto
        // entero tres veces (disabled, aviso y Guardar).
        // trim() de Java, como el edit() del original:
        // .whitespaces quitaba un NBSP alrededor que allí
        // queda y el valor no se acepta (r59).
        let errorActual = errorValor(
            ModKits.recortarJava(texto))
        return NavigationStack {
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
                            .foregroundStyle(TemaPeanuts.aviso)
                    }
                    LabeledContent("Ámbito", value: interruptor.ambito == "game"
                                   ? "Solo por juego en el original"
                                   : "Global o por juego")
                    if let motivo = CatalogoInterruptores
                        .motivoNoHonrado(interruptor.nombre) {
                        Label(motivo, systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(TemaPeanuts.aviso)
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
                    // Elegido solo por el checkmark:
                    // VoiceOver no lo decía (r44).
                    .accessibilityAddTraits(
                        valores[interruptor.nombre] == nil
                            ? AccessibilityTraits(
                                [.isButton, .isSelected])
                            : .isButton)
                    if let nota = interruptor.notaValorEs {
                        Text(nota)
                            .font(.caption).foregroundStyle(.secondary)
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
                                if valorComparable == opcion.valor {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .accessibilityAddTraits(
                            valorComparable == opcion.valor
                                ? AccessibilityTraits(
                                    [.isButton, .isSelected])
                                : .isButton)
                    }
                    HStack {
                        TextField("Valor propio", text: $texto)
                            .focused($editandoValor)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            // Fila number: teclado numérico
                            // decimal, como el
                            // TYPE_CLASS_NUMBER|DECIMAL del
                            // original; con el de texto se
                            // tecleaban letras que luego el
                            // error rechazaba (r59).
                            .keyboardType(
                                interruptor.tipo == "number"
                                    ? .decimalPad : .default)
                            .font(.body.monospaced())
                            .onChange(of: texto) { _, nuevo in
                                if nuevo.utf8.count > 4096 {
                                    texto = textoAcotado(nuevo, maximo: 4096)
                                }
                            }
                        Button("Guardar") {
                            var v = textoAcotado(
                                ModKits.recortarJava(texto),
                                maximo: 4096)
                            // La coma decimal se acepta al
                            // validar (teclado en español),
                            // pero guardada tal cual el motor
                            // leía «1,5» como 1: se guarda con
                            // punto, que es lo que lee.
                            if interruptor.tipo == "number"
                                || interruptor.nombre
                                    == "DM_MOTION_SENS" {
                                v = v.replacingOccurrences(
                                    of: ",", with: ".")
                            }
                            if errorValor(v) == nil {
                                valores[interruptor.nombre] = v; cerrar()
                            }
                        }
                        // Objetivo 44 pt (r91): junto al
                        // campo en el HStack, solo el texto.
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .disabled(errorActual != nil)
                    }
                    if let error = errorActual, !texto.isEmpty {
                        Text(error).font(.caption).foregroundStyle(TemaPeanuts.aviso)
                    }
                }
                Section("Qué hace") {
                    Text(interruptor.explicacionEs).font(.caption)
                }
            }.temaFormulario()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(interruptor.titulo)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cerrar") { cerrar() }
                }
                // El teclado decimal no trae tecla de
                // cierre y en horizontal tapaba Guardar:
                // sin esto solo quedaba cerrar la hoja
                // perdiendo lo tecleado (r87).
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Hecho") { editandoValor = false }
                }
            }
        }
    }

    /// Valor propio válido según el tipo del original: un
    /// interruptor solo 0/1, un número dentro de su rango si lo
    /// declara y una elección entre sus opciones. nil = vale.
    private func errorValor(_ v: String) -> String? {
        if v.isEmpty { return "Escribe un valor o deja Auto." }
        if v.contains(where: {
            $0.isNewline
                || $0.unicodeScalars.contains {
                    CharacterSet.controlCharacters.contains($0)
                }
        }) {
            return "El valor no puede llevar saltos de línea ni controles."
        }
        if CatalogoInterruptores.clavesNoBooleanas
            .contains(interruptor.nombre) {
            return CatalogoInterruptores.valorDelMotor(
                clave: interruptor.nombre, valor: v) == nil
                ? (interruptor.notaValorEs
                   ?? "Valor fuera del formato del lector.")
                : nil
        }
        switch interruptor.tipo {
        case "toggle":
            return v == "0" || v == "1"
                ? nil : "Solo vale 0 (apagado) o 1 (encendido)."
        case "number":
            // Double.parseDouble del accepts() original:
            // sufijo f/F/d/D («60d» vale allí y Double()
            // lo rechazaba aquí) y hexadecimal solo con
            // exponente p. Double("nan")/("inf") parsean
            // y el rango no los caza (NaN no es < ni >):
            // iban crudos al motor (r59).
            var crudo = v.replacingOccurrences(
                of: ",", with: ".")
            if let ultimo = crudo.last,
               "fFdD".contains(ultimo), crudo.count > 1 {
                crudo = String(crudo.dropLast())
            }
            let sinSigno = crudo.hasPrefix("+")
                || crudo.hasPrefix("-")
                ? String(crudo.dropFirst()) : crudo
            guard !sinSigno.lowercased().hasPrefix("0x")
                    || sinSigno.lowercased().contains("p"),
                  let n = Double(crudo), n.isFinite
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
        if let delMotor = interruptor.opcionesDelMotor {
            return delMotor
        }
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
