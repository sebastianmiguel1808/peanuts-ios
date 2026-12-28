import SwiftUI
import UniformTypeIdentifiers

/// Ajustes globales completos, fieles al original 0.2.3: 10 secciones con
/// barra lateral, un buscador para todo, explicación bajo las filas y
/// diálogos con «Predeterminado (…)» primero donde el original hereda.
/// Adaptaciones forzadas: GPU = fila informativa Metal (sin Turnip),
/// MetalFX en vez de SGSR/FSR, Online (Apagado también en Android: Nextendo cerró sus servidores), actualización
/// = comprobar + descargar IPA (sin autoactualización fingida).
struct AjustesView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dismiss) private var cerrar
    var esHoja: Bool = false
    @State private var seccion = "Biblioteca"
    @State private var busqueda = ""
    @State private var aviso: String?
    @State private var mostrandoAyuda = false
    @State private var resultadoSonda: PuenteMotor.Sonda?
    @State private var buscandoKits = false
    @State private var feedKits: FeedKits.Instantanea?
    /// Kit del feed a la espera del sí del diálogo de descarga, kit
    /// tier 2 ya bajado a la espera de su sí, y el que se está
    /// bajando/instalando ahora (uno cada vez, como KitWork).
    @State private var kitPendiente: FeedKits.Entrada?
    @State private var kitSinFirmarPendiente: FeedKits.KitPreparado?
    @State private var instalandoKit: String?
    @State private var mostrandoCatalogo = false
    @State private var mostrandoCambios = false
    @State private var importandoTema = false
    @State private var muestraAvisos = false
    /// `kits_next` (encendido por defecto) y
    /// `companions_auto` (apagado) del original: se guardan
    /// con las mismas claves que usa el feed; el motor de
    /// descarga de iOS aún no los lee y la fila lo declara.
    @State private var kitsSiguientes =
        UserDefaults.standard.object(forKey: "pnk_feed.kits_next")
            as? Bool ?? true
    @State private var companionsAutomaticos =
        UserDefaults.standard.bool(forKey: "pnk_feed.companions_auto")

    static let secciones = ["Biblioteca", "Consola", "Gráficos", "Controles",
                            "Pantallas", "Usuarios", "App", "Ayuda",
                            "Desarrollador", "Acerca de"]
    private static let iconos = ["books.vertical", "gamecontroller", "display",
                                 "hand.tap", "rectangle.on.rectangle", "person.2",
                                 "app", "questionmark.circle", "hammer", "info.circle"]

    /// Índice del buscador global: fila → sección, como SettingsSearch.
    private static let indice: [(String, String)] = [
        ("Carpeta de juegos", "Biblioteca"), ("Carpeta de partidas", "Biblioteca"),
        ("Volver a escanear", "Biblioteca"),
        ("Solo mientras carga", "Biblioteca"), ("Construir de noche", "Biblioteca"),
        ("Ignorar PC", "Biblioteca"), ("Cargar NSP/XCI directamente", "Biblioteca"),
        ("Almacenamiento", "Biblioteca"),
        ("Tiempo jugado", "Biblioteca"),
        ("Claves", "Consola"), ("Firmware", "Consola"),
        ("Idioma de la consola", "Consola"), ("Hora del día", "Consola"),
        ("Driver de GPU", "Gráficos"), ("Modo consola", "Gráficos"),
        ("Escala de resolución", "Gráficos"),
        ("Reescalador", "Gráficos"), ("Nitidez", "Gráficos"),
        ("Filtro CRT", "Gráficos"), ("Resolución dinámica", "Gráficos"),
        ("Límite de fps", "Gráficos"), ("Generación de fotogramas", "Gráficos"),
        ("Usar núcleos rápidos", "Gráficos"), ("Aprender shaders jugando", "Gráficos"),
        ("Superposición", "Gráficos"),
        ("Mandos", "Controles"), ("Mando en pantalla", "Controles"),
        ("Panel en el juego", "Controles"), ("Botón de menú rápido", "Controles"),
        ("Juegos sin companion", "Pantallas"),
        ("Companion junto al juego", "Pantallas"), ("Rotación de pantalla", "Pantallas"),
        ("Mantener pantalla encendida preparando", "Pantallas"),
        ("Usuarios", "Usuarios"), ("Miis", "Usuarios"), ("amiibo", "Usuarios"),
        ("Editor táctil", "Controles"), ("Disposición táctil", "Controles"),
        ("¿Quién juega?", "Usuarios"),
        ("Kits de construcción", "App"), ("Companions", "App"),
        ("Kits para la próxima versión", "App"),
        ("Companions automáticos", "App"),
        ("Usar datos móviles", "App"),
        ("Forma de la imagen", "Pantallas"),
        ("Tamaño de la imagen", "Pantallas"),
        ("Posición de la imagen", "Pantallas"),
        ("Tamaño del menú", "Controles"),
        ("Texto del menú", "Controles"),
        ("Se abre como", "Controles"),
        ("Empezar en pausa", "Controles"),
        ("Cuando un juego busca un amiibo", "Usuarios"),
        ("Vista de inicio", "App"), ("Tema", "App"), ("Vibración", "App"),
        ("Movimiento reducido", "App"), ("Sonidos de menú", "App"),
        ("Avisos emergentes", "App"), ("Pestaña de mods", "App"),
        ("Comprobar actualizaciones", "App"),
        ("Novedades", "App"), ("Actualizaciones beta", "App"),
        ("Experiencia suave", "App"), ("Pantalla de inicio", "App"),
        ("Comprobación de preparación", "Ayuda"), ("Autoprueba de gráficos", "Ayuda"),
        ("Sonda JIT y memoria", "Ayuda"), ("Buscar kits nuevos", "App"),
        ("Preguntas y respuestas", "Ayuda"), ("Compartir registro", "Ayuda"),
        ("Avanzado", "Desarrollador"), ("Interruptores DM_", "Desarrollador"),
        ("Vista de desarrollador", "Desarrollador"),
        ("Mostrar fps", "Gráficos"), ("Filtro CRT en el panel companion", "Gráficos"),
        ("Sonido del aviso", "App"), ("Lugar en los juegos", "App"),
        ("Tiempo del aviso", "App"), ("Tamaño del aviso", "App"),
        ("Avisos a la vez", "App"), ("Importar tema", "App"),
        ("Color de fondo", "App"), ("Atenuación", "App"),
        ("Jugar con el sonido de otras apps", "App"),
        ("Cuenta", "App"), ("Mandos conectados", "Controles"),
        ("Juegos con perfil", "Acerca de"), ("Versión", "Acerca de"),
        ("Créditos", "Acerca de"), ("Licencias", "Acerca de"),
    ]

    var body: some View {
        NavigationStack {
            NavigationSplitView {
                List {
                    ForEach(Array(Self.secciones.enumerated()), id: \.offset) { i, nombre in
                        Button {
                            seccion = nombre; busqueda = ""
                        } label: {
                            Label(nombre, systemImage: Self.iconos[i])
                                .foregroundStyle(seccion == nombre && busqueda.isEmpty
                                                 ? Color.accentColor : .primary)
                        }
                    }
                }.temaFormulario()
                .navigationTitle("Ajustes")
            } detail: {
                if busqueda.isEmpty {
                    Form { contenido(seccion) }.temaFormulario()
                        .navigationTitle(seccion)
                } else {
                    List(Array(resultados.enumerated()), id: \.offset) { _, fila in
                        Button {
                            seccion = fila.1; busqueda = ""
                        } label: {
                            VStack(alignment: .leading) {
                                Text(fila.0).foregroundStyle(.primary)
                                Text(fila.1).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .temaFormulario()
                    .navigationTitle("Buscar ajustes")
                    .overlay {
                        if resultados.isEmpty {
                            Text("Sin resultados para «\(busqueda)»")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .searchable(text: $busqueda, prompt: "Buscar en todos los ajustes")
            .toolbar {
                if esHoja {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Cerrar") { cerrar() }
                    }
                }
            }
            .sheet(isPresented: $mostrandoAyuda) { AyudaBibliotecaView() }
            .sheet(isPresented: $mostrandoCatalogo) { CatalogoView() }
            .sheet(isPresented: $mostrandoCambios) { novedades }
            .alert("Ajustes", isPresented: Binding(
                        get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
                Button("Vale", role: .cancel) {}
            } message: { Text(aviso ?? "") }
            .onChange(of: tienda.ajustes.avisosEmergentes) { _, _ in
                muestraAvisos = true
            }
            .onChange(of: tienda.ajustes.avisosEnJuegos) { _, _ in
                muestraAvisos = true
            }
            .onChange(of: tienda.ajustes.tiempoAviso) { _, _ in
                muestraAvisos = true
            }
            .onChange(of: tienda.ajustes.tamanoAviso) { _, _ in
                muestraAvisos = true
            }
            .onChange(of: tienda.ajustes.avisosALaVez) { _, _ in
                muestraAvisos = true
            }
            .onChange(of: tienda.ajustes.sonidoAviso) { _, _ in
                muestraAvisos = true
            }
            .fileImporter(isPresented: $importandoTema,
                          allowedContentTypes: [.zip, .item],
                          allowsMultipleSelection: false) { resultado in
                let url: URL
                switch resultado {
                case .failure(let error):
                    aviso = mensajeErrorSelector(
                        error, que: "el archivo del tema")
                    return
                case .success(let urls):
                    guard let primera = urls.first else {
                        aviso = "El selector no devolvió ningún "
                            + "archivo. Inténtalo de nuevo."
                        return
                    }
                    url = primera
                }
                let accediendo = url.startAccessingSecurityScopedResource()
                defer {
                    if accediendo { url.stopAccessingSecurityScopedResource() }
                }
                let datos = try? Data(contentsOf: url)
                if let datos,
                   let nombre = TemaPeanuts.temaDesbloqueado(
                    porArchivo: datos) {
                    tienda.ajustes.temaInviernoDesbloqueado = true
                    tienda.ajustes.tema = nombre
                    aviso = "\(nombre) está desbloqueado. ¡Felices fiestas!"
                } else {
                    aviso = "Ese archivo no desbloquea ningún tema."
                }
            }
        }
    }

    /// Códigos de consola del original (`GameLanguage.CODES`,
    /// en su orden) con su nombre en español.
    private static let idiomasConsola = IdiomasConsola.lista

    /// Como `SettingsSearch.find`: cada palabra de la consulta
    /// tiene que estar en la fila (título o sección), sin
    /// importar acentos («graficos» encuentra Gráficos); primero
    /// las que empiezan por la consulta, luego las que la tienen
    /// en el título y después el resto, en orden de Ajustes.
    private var resultados: [(String, String)] {
        func plano(_ texto: String) -> String {
            texto.folding(options: [.diacriticInsensitive,
                                    .caseInsensitive], locale: nil)
        }
        let palabras = plano(busqueda)
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !palabras.isEmpty else { return [] }
        let consulta = palabras.joined(separator: " ")
        var empiezan: [(String, String)] = []
        var enTitulo: [(String, String)] = []
        var resto: [(String, String)] = []
        for fila in Self.indice {
            let titulo = plano(fila.0)
            let todo = titulo + " " + plano(fila.1)
            guard palabras.allSatisfy({ todo.contains($0) })
            else { continue }
            if titulo.hasPrefix(consulta) {
                empiezan.append(fila)
            } else if palabras.allSatisfy({ titulo.contains($0) }) {
                enTitulo.append(fila)
            } else {
                resto.append(fila)
            }
        }
        return empiezan + enTitulo + resto
    }

    private var novedades: some View {
        NavigationStack {
            List {
                Section("Peanuts Native 0.2.3") {
                    Text("Kits de construcción firmados (.pnk), menú en el juego nuevo y generación de fotogramas sin archivo extra en Android. Esta traducción a iOS sigue la v0.2.3-1, la última versión.")
                }
            }.temaFormulario()
            .navigationTitle("Novedades")
        }
    }

    /// Botón de menú guardado, ya en las opciones del
    /// original: los valores inventados de la versión
    /// anterior leen como «Ambos», el defecto del original.
    private static func botonMenuValido(_ guardado: String) -> String {
        switch guardado {
        case "Inicio del mando", "Home del mando":
            return "Inicio del mando"
        case "− y + mantenidos":
            return "− y + mantenidos"
        default:
            return "Ambos (como el original)"
        }
    }

    private func nota(_ texto: String) -> some View {
        Text(texto).font(.caption).foregroundStyle(.secondary)
    }

    // MARK: Kits del feed: descargar e instalar con permiso

    /// Una fila del feed con su botón, como la fila del original
    /// (Get/Update): el botón solo abre el diálogo de permiso; sin
    /// ese sí no se descarga nada, y un kit ya instalado o que pide
    /// una app más nueva no ofrece descarga.
    @ViewBuilder
    private func filaKitFeed(_ entrada: FeedKits.Entrada,
                             firmaVerificada: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(entrada.nombre)
                Text(detalleKitFeed(entrada))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(textoBotonKitFeed(entrada)) { kitPendiente = entrada }
                .disabled(!puedeDescargarKitFeed(entrada,
                                                 firmaVerificada: firmaVerificada))
        }
    }

    private func detalleKitFeed(_ entrada: FeedKits.Entrada) -> String {
        if !entrada.usable || entrada.accion == "requires_newer_app"
            || entrada.accion == "incompatible_epoch" {
            return entrada.versionMinimaApp.map {
                "kit \(entrada.version) · necesita la app \($0) o más nueva"
            } ?? "kit \(entrada.version) · necesita una app más nueva"
        }
        let nivel = entrada.nivelConfianza == 0 ? "oficial"
            : entrada.nivelConfianza == 1 ? "de confianza" : "sin firmar"
        var detalle = "kit \(entrada.version) · \(nivel)"
        if entrada.tamano > 0 {
            detalle += " · " + ByteCountFormatter.string(
                fromByteCount: entrada.tamano, countStyle: .file)
        }
        if let instalada = entrada.versionInstalada, !instalada.isEmpty,
           instalada != entrada.version {
            detalle += " · instalado \(instalada)"
        }
        return detalle
    }

    /// ¿Este kit exacto ya está en la app y registrado para construir?
    private func kitFeedYaInstalado(_ entrada: FeedKits.Entrada) -> Bool {
        tienda.ajustes.kitsImportados.contains {
            URL(fileURLWithPath: $0).lastPathComponent
                == FeedKits.nombreArchivo(entrada)
        }
    }

    private func puedeDescargarKitFeed(_ entrada: FeedKits.Entrada,
                                       firmaVerificada: Bool) -> Bool {
        firmaVerificada && entrada.usable && instalandoKit == nil
            && !kitFeedYaInstalado(entrada)
            && entrada.accion != "downgrade_blocked"
            && entrada.accion != "requires_newer_app"
            && entrada.accion != "incompatible_epoch"
            && !entrada.urlDescarga.isEmpty && entrada.sha256.count == 64
    }

    private func textoBotonKitFeed(_ entrada: FeedKits.Entrada) -> String {
        if instalandoKit == entrada.titleID { return "Descargando…" }
        if kitFeedYaInstalado(entrada) { return "Instalado" }
        if !entrada.usable || entrada.accion == "requires_newer_app"
            || entrada.accion == "incompatible_epoch" {
            return "No disponible"
        }
        if entrada.accion == "downgrade_blocked" {
            return "Versión anterior"
        }
        let hayOtro = tienda.ajustes.kitsImportados.contains {
            let nombre = URL(fileURLWithPath: $0).lastPathComponent
            return nombre.uppercased().hasPrefix(
                entrada.titleID.uppercased() + "-")
                && nombre.lowercased().hasSuffix(".pnk")
        }
        return hayOtro || entrada.accion == "update"
            ? "Actualizar" : "Descargar e instalar"
    }

    /// El motivo del feed ya viene en español; un fallo de red
    /// del sistema no se enseña crudo.
    private static func textoErrorKit(_ error: Error) -> String {
        if let feed = error as? FeedKits.ErrorFeed,
           let texto = feed.errorDescription {
            return texto
        }
        return "la descarga no llegó entera; comprueba tu conexión "
            + "y vuelve a pedirlo."
    }

    private func textoPermisoKit(_ entrada: FeedKits.Entrada?) -> String {
        guard let entrada else { return "" }
        var texto = "«\(entrada.nombre)», kit \(entrada.version)"
        if entrada.tamano > 0 {
            texto += " (" + ByteCountFormatter.string(
                fromByteCount: entrada.tamano, countStyle: .file) + ")"
        }
        texto += ". Se descarga por HTTPS desde el feed firmado y se "
            + "comprueban su firma y su huella SHA-256 antes de "
            + "instalarlo. Ningún juego cambia hasta que lo construyas."
        if !FeedKits.permitido {
            texto += " La búsqueda automática de kits sigue apagada: "
                + "esto descarga solo este kit."
        }
        return texto
    }

    /// El sí del diálogo: baja y verifica el kit; firmado se instala,
    /// tier 2 espera su segundo sí. Todo fuera del hilo principal.
    private func descargarKitDelFeed(_ entrada: FeedKits.Entrada) {
        instalandoKit = entrada.titleID
        let firmaVerificada = feedKits?.firmaVerificada ?? false
        Task {
            do {
                let preparado = try await Task.detached(priority: .userInitiated) {
                    try await FeedKits.descargarYVerificarKit(
                        entrada, firmaFeedVerificada: firmaVerificada,
                        aPeticionDelJugador: true)
                }.value
                if preparado.nivelConfianza >= 2 {
                    kitSinFirmarPendiente = preparado
                    instalandoKit = nil
                } else {
                    await instalarKitDelFeed(preparado,
                                             permitirSinFirmar: false)
                }
            } catch {
                aviso = "No se ha instalado el kit de \(entrada.nombre): "
                    + Self.textoErrorKit(error)
                instalandoKit = nil
            }
        }
    }

    private func instalarKitDelFeed(_ preparado: FeedKits.KitPreparado,
                                    permitirSinFirmar: Bool) async {
        instalandoKit = preparado.entrada.titleID
        do {
            let archivo = try await Task.detached(priority: .userInitiated) {
                try FeedKits.instalarKitPreparado(
                    preparado, permitirSinFirmar: permitirSinFirmar)
            }.value
            // Registrado para construir; un kit del feed anterior del
            // mismo juego deja de estar registrado (su archivo queda).
            let prefijo = preparado.entrada.titleID.uppercased() + "-"
            tienda.ajustes.kitsImportados.removeAll {
                let nombre = URL(fileURLWithPath: $0).lastPathComponent
                return $0 != archivo.path
                    && nombre.uppercased().hasPrefix(prefijo)
                    && nombre.lowercased().hasSuffix(".pnk")
            }
            if !tienda.ajustes.kitsImportados.contains(archivo.path) {
                tienda.ajustes.kitsImportados.append(archivo.path)
            }
            let nivel = preparado.nivelConfianza == 0 ? "oficial"
                : preparado.nivelConfianza == 1 ? "de confianza"
                : "sin firmar, con tu sí"
            aviso = "Kit instalado: \(preparado.entrada.nombre), versión "
                + "\(preparado.versionKit) (\(nivel)). El juego no cambia "
                + "hasta que lo construyas."
        } catch {
            aviso = "No se ha instalado el kit de "
                + "\(preparado.entrada.nombre): "
                + Self.textoErrorKit(error)
        }
        instalandoKit = nil
    }

    @ViewBuilder
    private func contenido(_ seccion: String) -> some View {
        switch seccion {
        case "Biblioteca": biblioteca
        case "Consola": consola
        case "Gráficos": graficos
        case "Controles": controles
        case "Pantallas": pantallas
        case "Usuarios": usuarios
        case "App": app
        case "Ayuda": ayuda
        case "Desarrollador": desarrollador
        default: acercaDe
        }
    }

    @ViewBuilder private var biblioteca: some View {
        Section("Carpetas") {
            LabeledContent("Carpeta de juegos",
                           value: tienda.configuracion.nombreCarpetaJuegos ?? "Sin elegir")
            Button("Configuración inicial (carpetas, claves, firmware)") {
                tienda.reabrirConfiguracion()
            }
            Button("Volver a escanear") { tienda.escanear() }
                .disabled(!tienda.configuracion.carpetaElegida || tienda.escaneando)
            LabeledContent("Packs construidos",
                           value: "Archivos › Peanuts › packs")
            LabeledContent("Carpeta de partidas",
                           value: "Archivos › Peanuts › saves")
            nota("Visibles en Archivos, una subcarpeta por ID del juego. Elegir otra carpeta externa de partidas con selector aún no está: la ruta del motor es esa.")
            nota("Carpetas de actualizaciones/DLC, construcción e imágenes del frontend: en iOS cada una entra por su selector; se eligen desde la configuración inicial y desde cada juego. Nada se lee fuera de lo que elijas.")
        }
        Section("Construcción") {
            Toggle("Solo mientras carga", isOn: $tienda.ajustes.soloCargando)
            Toggle("Construir de noche", isOn: $tienda.ajustes.construirNocturno)
            nota("Sin efecto en iOS todavía: la construcción va en primer plano y es reanudable; estos ajustes se guardan y se aplicarán con el motor de construcción.")
        }
        Section("PC") {
            Toggle("Ignorar PC", isOn: $tienda.ajustes.ignorarPCs)
            nota("Sin efecto en iOS todavía: se guarda; se aplicará cuando la construcción lea los PC de cada juego.")
        }
        Section("Espacio") {
            Toggle("Cargar NSP/XCI directamente", isOn: $tienda.ajustes.directoNSP)
            nota("Sin efecto en iOS todavía: se guarda, pero hoy construir y jugar no leen tu NSP/XCI directamente sin segunda copia.")
            LabeledContent("Juegos encontrados", value: "\(tienda.biblioteca.count)")
            LabeledContent("Almacenamiento",
                           value: textoCantidad(
                        tienda.biblioteca.filter { $0.estaListo }.count,
                        "listo", "listos"))
        }
        // PlayTime.totalLine: la fila solo sale una vez se ha
        // jugado a algo («86 h en 7 juegos»).
        if let tiempoTotal {
            Section("Tiempo jugado") {
                LabeledContent("Jugado", value: tiempoTotal)
            }
        }
    }

    /// La muestra de avisos (Popups.SAMPLE_*): tantos como
    /// caben a la vez y uno más que espera su turno.
    private var muestraPopups: [(String, String?, String)] {
        let todas: [(String, String?, String)] = [
            ("Los avisos se ven así", nil, "info.circle"),
            ("Algo salió bien", nil, "checkmark.circle"),
            ("Un aviso se queda más tiempo", nil,
             "exclamationmark.circle"),
            ("Un aviso puede tener segunda línea",
             "Más tranquila, debajo", "info.circle"),
        ]
        let caben: Int = tienda.ajustes.avisosALaVez
        return Array(todas.prefix(min(todas.count, caben + 1)))
    }

    /// La línea de la fila de Experiencia suave
    /// (SmoothItems.rowLine, en español).
    private var lineaSuave: String {
        let a = tienda.ajustes
        guard a.experienciaSuave else {
            return "Apagada. Enciéndela para un inicio y un juego sin registros ni avisos."
        }
        let elegidas: Int = [a.suavePantallaInicio,
                             a.suavePreparandoGraficos,
                             a.suaveDriverGraficos]
            .filter { $0 }.count
        if elegidas == 3 {
            return "Encendida. Un inicio tranquilo y sin avisos sobre el juego. Elige cada parte debajo."
        }
        if elegidas == 0 {
            return "Encendida, pero no hay nada elegido debajo."
        }
        return "Encendida. \(elegidas) de 3 partes de debajo elegidas."
    }

    private var tiempoTotal: String? {
        let segundos: Int = tienda.biblioteca.reduce(0) {
            $0 + $1.tiempoJugadoSegundos
        }
        guard segundos > 0 else { return nil }
        let juegos: Int = tienda.biblioteca.filter {
            $0.tiempoJugadoSegundos > 0
        }.count
        return TiempoJugado.texto(segundos: segundos)
            + " en \(juegos) \(juegos == 1 ? "juego" : "juegos")"
    }

    @ViewBuilder private var consola: some View {
        Section("Claves y firmware") {
            LabeledContent("Claves (prod.keys)",
                           value: tienda.configuracion.nombreClaves ?? "Faltan")
            LabeledContent("Firmware",
                           value: tienda.configuracion.nombreFirmware ?? "Falta")
            Button("Cambiar en la configuración inicial") {
                tienda.reabrirConfiguracion()
            }
            nota("Solo tus propios archivos, volcados de tu consola. Nunca salen del iPhone.")
        }
        Section("Idioma") {
            // «Idioma del teléfono» es el defecto del original
            // (GameLanguage: se mapea al código de consola más
            // cercano; si la consola no lo tiene, inglés EE. UU.);
            // el resto son sus 18 códigos, guardados como código.
            Picker("Idioma de la consola", selection: $tienda.ajustes.idiomaConsola) {
                Text("Idioma del teléfono").tag("Idioma del teléfono")
                ForEach(Array(Self.idiomasConsola.enumerated()),
                        id: \.offset) { _, idioma in
                    Text(idioma.1).tag(idioma.0)
                }
            }
        }
        Section {
            nota("Son los valores «Predeterminado» de cada juego: al arrancar se escriben en el env (DM_LANG y DM_TIME) si el juego no fija los suyos; una línea DM_LANG o DM_TIME de tu env.txt o del entorno extra gana.")
        }
        Section("Reloj") {
            // TimeOfDay: una fecha y hora concretas o el reloj
            // del teléfono; el reloj del juego corre desde ahí
            // en el próximo arranque (DM_TIME). Sin presets.
            Picker("Hora del día", selection: Binding<String>(
                get: { HoraConsola.esConcreta(tienda.ajustes.horaDelDiaGlobal)
                    ? "concreta" : "telefono" },
                set: { nuevo in
                    tienda.ajustes.horaDelDiaGlobal = nuevo == "concreta"
                        ? HoraConsola.texto(de: Date())
                        : HoraConsola.relojTelefono
                })) {
                Text("Elegir fecha y hora…").tag("concreta")
                Text("El reloj del teléfono").tag("telefono")
            }
            if HoraConsola.esConcreta(tienda.ajustes.horaDelDiaGlobal) {
                DatePicker("Fecha y hora", selection: Binding<Date>(
                    get: { HoraConsola.fecha(
                        de: tienda.ajustes.horaDelDiaGlobal) ?? Date() },
                    set: { tienda.ajustes.horaDelDiaGlobal =
                        HoraConsola.texto(de: $0) }))
                nota("El próximo juego arranca con su reloj en esa fecha y hora y sigue corriendo desde ahí. El reloj del teléfono no se toca.")
            }
        }
    }

    @ViewBuilder private var graficos: some View {
        Section("Driver") {
            LabeledContent("Driver de GPU", value: "Metal")
            nota("En iOS no hay drivers Turnip descargables: los gráficos van directos a Metal. Sin fingir drivers.")
        }
        Section("Imagen") {
            // Sin elección global manda el perfil de cada juego,
            // como el original (ScreenMode.global = -1).
            Picker("Modo consola", selection: Binding<String>(
                get: { tienda.ajustes.modoConsolaGlobalEleccion?.rawValue
                    ?? "El de cada juego" },
                set: { tienda.ajustes.modoConsolaGlobalEleccion =
                    AjustesJuego.ModoConsola(rawValue: $0) })) {
                Text("El de cada juego").tag("El de cada juego")
                ForEach(AjustesJuego.ModoConsola.allCases, id: \.self) {
                    Text($0.rawValue).tag($0.rawValue)
                }
            }
            // Pasos exactos del original, sin 1,75 (ResScale).
            Picker("Escala de resolución",
                   selection: $tienda.ajustes.escalaResolucionGlobal) {
                ForEach(EscalaResolucion.pasos, id: \.self) { paso in
                    Text(paso == 1.0 ? "1x (el del juego)"
                         : EscalaResolucion.texto(paso)).tag(paso)
                }
            }
            nota("Bajar de 1x manda en el arranque (DM_RENDER_SCALE). Subir de 1x no tiene lector en iOS: se guarda, sin efecto en iOS.")
            Picker("Reescalador", selection: $tienda.ajustes.reescaladorGlobal) {
                ForEach(Reescalador.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            nota("MetalFX es el equivalente en iOS de SGSR/FSR del original.")
            Picker("Nitidez", selection: $tienda.ajustes.nitidezGlobal) {
                ForEach(Array(Nitidez.pasos.enumerated()),
                        id: \.offset) { _, paso in
                    Text(paso.nombre).tag(paso.valor)
                }
            }
            nota("Sin efecto en iOS todavía: la nitidez del original es del reescalador Vulkan; el present Metal aún no la lee.")
            // Los 6 modos del original (CrtFilter.MODES): el
            // valor por defecto de cada juego.
            Picker("Filtro CRT", selection: $tienda.ajustes.filtroCRTModo) {
                ForEach(Array(FiltroCRT.modos.enumerated()),
                        id: \.offset) { indice, nombre in
                    Text(nombre).tag(indice)
                }
            }
            Toggle("Filtro CRT en el panel companion",
                   isOn: $tienda.ajustes.filtroCRTCompanion)
            nota("Sin efecto en iOS todavía: el modo se guarda y viaja como DM_VK_CRT, como en Android, pero el present de iOS (Metal) aún no lo lee y no cambia la imagen; el del panel companion tampoco. Cada juego puede fijar el suyo en su página, en Gráficos.")
            // Por rango (Prefs.DRS): el defecto de cada juego.
            Picker("Resolución dinámica",
                   selection: $tienda.ajustes.resolucionDinamicaIndiceGlobal) {
                ForEach(Array(ResolucionDinamica.minimos.enumerated()),
                        id: \.offset) { indice, _ in
                    Text(ResolucionDinamica.texto(indice)).tag(indice)
                }
            }
            nota("El tamaño de render más bajo, hasta el 100 %; viaja como DM_DRS y solo actúa en los juegos con filas de resolución dinámica en su perfil, como en el original.")
        }
        Section("Velocidad") {
            Picker("Límite de fps", selection: $tienda.ajustes.limiteFpsGlobal) {
                Text("El del juego").tag(0)
                ForEach([15, 20, 30, 40, 45, 60], id: \.self) {
                    Text("\($0)").tag($0)
                }
                Text("90 (experimental)").tag(90)
                Text("120 (experimental)").tag(120)
            }
            Toggle("Generación de fotogramas",
                   isOn: $tienda.ajustes.generacionFotogramasGlobal)
            nota("Sin Lossless.dll: en iOS viaja como DM_FRAMEGEN al arranque, el método sobre Metal; cada juego puede apagarlo en su página.")
            Toggle("Usar núcleos rápidos", isOn: $tienda.ajustes.nucleosRapidosGlobal)
            Toggle("Aprender shaders jugando", isOn: $tienda.ajustes.aprenderShaders)
            nota("Sin efecto en iOS todavía: los núcleos rápidos ya van por la prioridad del motor y la caché Metal no lee el aprendizaje de shaders de Android; se guardan como valores «Predeterminado» de cada juego.")
            Picker("Superposición", selection: $tienda.ajustes.overlay) {
                ForEach(OverlaySuperficie.presets, id: \.self) {
                    Text($0).tag($0)
                }
            }
            Toggle("Mostrar fps", isOn: $tienda.ajustes.mostrarFps)
            nota("La píldora, como en el original: Mínimo solo fps; Normal añade la temperatura; Completo añade gráfico, 1 % más bajo, batería y RAM (el consumo no tiene fuente en iOS y el tiempo por fotograma va en la tabla, no en la píldora). Personalizado son tus líneas propias: en iOS aún no tiene interruptores por línea y enseña lo de Completo. «Mostrar fps» apaga solo la línea de fps, no la píldora entera; Apagado conserva el ajuste elegido. Estos son los valores «Predeterminado» de cada juego; en sus diálogos van primero. Calidad original por defecto.")
        }
    }

    @ViewBuilder private var controles: some View {
        Section("Mandos") {
            LabeledContent("Mandos conectados",
                           value: "Ajustes de iOS")
            nota("Los mandos Bluetooth/USB se gestionan en Ajustes de iOS. La asignación de botones por juego aún no está en iOS: en la página de cada juego, en Controles, se declara.")
        }
        Section("Táctil") {
            NavigationLink("Mando en pantalla (disposición global)") {
                EditorTactilView(juegoID: nil)
            }
            nota("La disposición global se hereda por juego; cada juego puede tener la suya en su página, en Controles.")
        }
        Section("En el juego") {
            Toggle("Panel en el juego", isOn: $tienda.ajustes.panelEnJuego)
            Picker("Botón de menú rápido", selection: Binding(
                get: { Self.botonMenuValido(tienda.ajustes.botonMenuRapido) },
                set: { tienda.ajustes.botonMenuRapido = $0 })) {
                ForEach(["Inicio del mando", "− y + mantenidos",
                         "Ambos (como el original)"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            nota("Como el original: el panel se abre con Inicio del mando o con − y + mantenidos, ambos por defecto. Sin efecto en iOS todavía: se guarda, pero ningún mando lo lee aún; el panel sí manda en la vista previa y sobre el juego real.")
            Toggle("Empezar en pausa", isOn: $tienda.ajustes.empezarPausado)
            nota("Al abrir un juego empieza en pausa, en la vista previa y sobre el juego real.")
        }
        Section("Menú en el juego") {
            Picker("Tamaño del menú", selection: $tienda.ajustes.tamanoMenu) {
                ForEach(["Pequeño", "Normal", "Grande"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Picker("Texto del menú", selection: $tienda.ajustes.textoMenu) {
                ForEach(["Pequeño", "Normal", "Grande"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Picker("Se abre como", selection: $tienda.ajustes.menuAbreComo) {
                ForEach(["Dos menús", "Un menú a la derecha"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            nota("Sin efecto en iOS todavía: tamaño y texto del menú existen en el original pero el menú de iOS aún no los aplica, y en iOS los menús son siempre dos (sesión a la izquierda, rápido a la derecha); «Un menú a la derecha» se guarda sin cambiar nada.")
        }
    }

    @ViewBuilder private var pantallas: some View {
        Section("Companion") {
            Toggle("Companion junto al juego",
                   isOn: $tienda.ajustes.companionJuntoAlJuego)
            nota("Sin efecto en iOS todavía: una sola pantalla en el iPhone, el companion es un panel deslizable sobre el juego y no una segunda pantalla fingida; este ajuste se guarda pero nada lo lee aún. El tamaño del panel de cada juego sí manda en la vista previa y sobre el juego real.")
            Picker("Juegos sin companion", selection: $tienda.ajustes.juegoSinCompanion) {
                ForEach(["Estadísticas en vivo", "Carátula", "Nada"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            nota("Sin efecto en iOS todavía: sin companion el panel enseña estadísticas en vivo, como el original; elegir carátula o nada se guarda sin cambiarlo.")
        }
        Section("Imagen") {
            Picker("Forma", selection: $tienda.ajustes.formaPantalla) {
                ForEach(["Ajustar", "Estirar"], id: \.self) {
                    Text($0).tag($0)
                }
                if tienda.ajustes.formaPantalla == "Rellenar" {
                    Text("Rellenar (guardado, sin efecto en iOS)")
                        .tag("Rellenar")
                }
            }
            HStack {
                Text("Tamaño")
                Slider(value: Binding(
                    get: { TamanoImagen.normalizado(
                        tienda.ajustes.tamanoPantalla) },
                    set: { tienda.ajustes.tamanoPantalla =
                        TamanoImagen.normalizado($0) }),
                       in: TamanoImagen.minimo...TamanoImagen.maximo,
                       step: TamanoImagen.paso)
                Text("\(Int(TamanoImagen.normalizado(
                    tienda.ajustes.tamanoPantalla) * 100))%")
                    .monospacedDigit()
            }
            Picker("Posición", selection: $tienda.ajustes.posicionPantalla) {
                ForEach(["Centro", "Arriba", "Abajo"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            nota("Tamaño en los pasos del original (50–100 % de 5 en 5) y posición mandan en vivo y al arrancar; por debajo del 60 % el front lo deja en 60 %. La forma no tiene lector en iOS (sin efecto en iOS): Estirar se guarda sin cambiar la imagen, y Rellenar solo existe en el original en juegos con plan de aspecto en su perfil, así que aquí no se ofrece.")
        }
        Section("Pantalla") {
            // Las 4 del original (Prefs.ROTATION_NAMES), en su
            // orden; Horizontal es el defecto.
            Picker("Rotación de pantalla", selection: $tienda.ajustes.rotacionPantalla) {
                ForEach(["Horizontal", "Horizontal fija",
                         "Horizontal invertida fija", "Automática"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Toggle("Mantener pantalla encendida preparando",
                   isOn: $tienda.ajustes.pantallaEncendidaPreparando)
            nota("Sin efecto en iOS todavía: la rotación y la pantalla encendida se guardan; se aplicarán con la ventana de juego. Intercambiar pantallas y TV como tal no existen en iOS; AirPlay es espejo.")
        }
    }

    @ViewBuilder private var usuarios: some View {
        Section("Usuarios") {
            NavigationLink("Usuarios (\(tienda.superficie.usuarios.count))") {
                UsuariosView()
            }
            NavigationLink("Miis (\(tienda.superficie.miis.count))") {
                MiisView()
            }
            Toggle("Preguntar «¿Quién juega?» al abrir",
                   isOn: $tienda.superficie.preguntarQuienJuega)
        }
        Section("amiibo") {
            Toggle("amiibo", isOn: $tienda.ajustes.amiiboGlobal)
            NavigationLink("Colección amiibo (\(tienda.superficie.amiibos.count))") {
                AmiiboColeccionView()
            }
            nota("Apagado por defecto, como el original. amiibo virtual por juego, sin NFC fingido.")
        }
    }

    @ViewBuilder private var app: some View {
        Section("Para tus juegos") {
            LabeledContent("Kits de construcción (.pnk)",
                           value: textoCantidad(
                        tienda.ajustes.kitsImportados.count,
                        "importado", "importados"))
            Toggle("Buscar kits nuevos", isOn: Binding(
                get: { FeedKits.permitido },
                set: { FeedKits.permitir($0) }))
            nota("Una vez al día en Wi-Fi, desde peanuts-kits en GitHub: en segundo plano si iOS lo permite (BGTask; en LiveContainer puede no correr) y al abrir la app si toca. Cada kit viene firmado y la app lo comprueba antes de usarlo. Apagado: no se descarga nada. También se importan desde la pestaña Importar.")
            if FeedKits.permitido {
                Picker("Kits por adelantado", selection: Binding(
                    get: { FeedKits.modo },
                    set: { FeedKits.modo = $0 })) {
                    Text("Para mis juegos").tag("mine")
                    Text("Para todos los juegos").tag("all")
                    Text("Solo al construir").tag("build")
                }
            }
            Toggle("Kits para la próxima versión", isOn: $kitsSiguientes)
                .onChange(of: kitsSiguientes) { _, nuevo in
                    UserDefaults.standard.set(
                        nuevo, forKey: "pnk_feed.kits_next")
                }
            Toggle("Companions automáticos",
                   isOn: $companionsAutomaticos)
                .onChange(of: companionsAutomaticos) { _, nuevo in
                    UserDefaults.standard.set(
                        nuevo, forKey: "pnk_feed.companions_auto")
                }
            if FeedKits.permitido || companionsAutomaticos {
                Toggle("Usar datos móviles", isOn: Binding(
                    get: { FeedKits.datosMoviles },
                    set: { FeedKits.datosMoviles = $0 }))
            }
            nota("Como el original: los kits que esperan a la próxima versión de la app también se bajan por adelantado (encendido por defecto), y los companions se instalan y actualizan solos una vez al día. Sin efecto en iOS todavía: se guardan, pero la descarga de iOS aún no los lee. «Usar datos móviles» es la puerta de ambos: apagado, lo automático solo va por Wi-Fi, también los companions.")
            Button(buscandoKits ? "Buscando…" : "Buscar kits ahora") {
                buscandoKits = true
                Task {
                    feedKits = await FeedKits.sincronizar(
                        aPeticionDelJugador: true)
                    buscandoKits = false
                }
            }
            .disabled(buscandoKits)
            .onAppear {
                if feedKits == nil { feedKits = FeedKits.instantaneaGuardada() }
            }
            if let feed = feedKits {
                if let error = feed.error {
                    nota(error)
                }
                if feed.entradas.isEmpty {
                    if feed.error == nil {
                        nota("El feed no trae kits para esta app todavía.")
                    }
                } else {
                    ForEach(feed.entradas) { entrada in
                        filaKitFeed(entrada, firmaVerificada: feed.firmaVerificada)
                    }
                    nota("Solo se bajan archivos de kit; ningún juego cambia hasta que lo actualizas o lo construyes. Nada se descarga sin tu sí en cada kit.")
                }
            }
            nota("Los companions se instalan desde archivo en la página de cada juego, en Pantalla compañera; el panel ya está en cada juego. Los automáticos se guardan arriba, aún sin efecto en iOS.")
        }
        // Permiso antes de descargar: sin este sí no se toca la red
        // para este kit, esté el feed permitido o no.
        .confirmationDialog("¿Descargar e instalar este kit?",
                            isPresented: Binding(
                                get: { kitPendiente != nil },
                                set: { if !$0 { kitPendiente = nil } }),
                            titleVisibility: .visible) {
            Button("Descargar e instalar") {
                if let entrada = kitPendiente {
                    kitPendiente = nil
                    descargarKitDelFeed(entrada)
                }
            }
            Button("Cancelar", role: .cancel) { kitPendiente = nil }
        } message: {
            Text(textoPermisoKit(kitPendiente))
        }
        // Tier 2: el kit bajado no está firmado; solo se instala con
        // este sí explícito, como el «Confío en este archivo» del
        // original. Decir no descarta la descarga.
        .confirmationDialog("Este kit no está firmado",
                            isPresented: Binding(
                                get: { kitSinFirmarPendiente != nil },
                                set: {
                                    // Cerrar sin responder también es
                                    // un no: la descarga se descarta.
                                    if !$0, let preparado = kitSinFirmarPendiente {
                                        FeedKits.descartarKitPreparado(preparado)
                                        kitSinFirmarPendiente = nil
                                    }
                                }),
                            titleVisibility: .visible) {
            Button("Confío en este archivo: instalar") {
                if let preparado = kitSinFirmarPendiente {
                    kitSinFirmarPendiente = nil
                    Task {
                        await instalarKitDelFeed(preparado,
                                                 permitirSinFirmar: true)
                    }
                }
            }
            Button("No instalar", role: .cancel) {
                if let preparado = kitSinFirmarPendiente {
                    FeedKits.descartarKitPreparado(preparado)
                    aviso = "No se ha instalado el kit de "
                        + "\(preparado.entrada.nombre) y la descarga "
                        + "se ha descartado."
                }
                kitSinFirmarPendiente = nil
            }
        } message: {
            Text("«\(kitSinFirmarPendiente?.entrada.nombre ?? "")», kit "
                 + "\(kitSinFirmarPendiente?.versionKit ?? ""). Puede "
                 + "cambiar los ajustes y las listas de shaders de este "
                 + "juego. No puede cambiar el código del juego: la app "
                 + "lo rechaza sin firma. Solo este archivo; la app "
                 + "pregunta por cada uno.")
        }
        Section("Aspecto") {
            Picker("Vista de inicio", selection: $tienda.ajustes.vistaInicio) {
                ForEach(["Cuadrícula", "Fila", "Compacta", "Carrusel", "Carátulas"],
                        id: \.self) { Text($0).tag($0) }
            }
            // Orden del original (Themes.shown): Invierno
            // primero si está desbloqueado, Personalizado al
            // final. Sin desbloquear, Invierno no sale.
            // Invierno sin desbloquear (o un nombre desconocido)
            // lee como Clásico: el selector enseña el efectivo,
            // no una selección vacía.
            Picker("Tema", selection: Binding<String>(
                get: { TemaPeanuts.nombreVisible(tienda.ajustes) },
                set: { tienda.ajustes.tema = $0 })) {
                ForEach(TemaPeanuts.nombresEnOrden(
                    inviernoDesbloqueado:
                        tienda.ajustes.temaInviernoDesbloqueado),
                        id: \.self) { nombre in
                    Text(nombre).tag(nombre)
                }
            }
            nota(TemaPeanuts.descripcion(TemaPeanuts.nombreVisible(tienda.ajustes)))
            if tienda.ajustes.tema == "Personalizado" {
                Picker("Fondo", selection: $tienda.ajustes.temaFondoPersonalizado) {
                    ForEach(TemaPeanuts.fondosPersonalizados, id: \.self) {
                        Text($0).tag($0)
                    }
                }
                Picker("Color de fondo",
                       selection: $tienda.ajustes.temaColorPersonalizado) {
                    ForEach(Array(TemaPeanuts.coloresPersonalizados
                                    .enumerated()),
                            id: \.offset) { _, color in
                        Text(color.nombre).tag(color.nombre)
                    }
                }
                HStack {
                    Text("Atenuación")
                    Slider(value: $tienda.ajustes.temaAtenuacionPersonalizado,
                           in: 0...0.95, step: 0.05)
                    Text("\(Int((tienda.ajustes.temaAtenuacionPersonalizado * 100).rounded())) %")
                        .monospacedDigit()
                }
                nota("El color se atenúa hacia el fondo al menos lo que el texto necesita para leerse; la atenuación solo puede subir desde ahí, como en el original. La imagen de fondo y los paneles/esquinas/foco del personalizado aún no están en iOS.")
                Picker("Acento", selection: $tienda.ajustes.temaAcentoPersonalizado) {
                    ForEach(TemaPeanuts.acentosPersonalizados, id: \.self) {
                        Text($0).tag($0)
                    }
                }
            }
            Button("Importar tema…") { importandoTema = true }
            nota("Importar toma el archivo que desbloquea el tema limitado (Invierno), como en el original. Exportar e importar el tema personalizado aún no están.")
        }
        Section("Sensación") {
            Toggle("Vibración", isOn: $tienda.ajustes.vibracionApp)
            Toggle("Movimiento reducido", isOn: $tienda.ajustes.movimientoReducido)
            Toggle("Sonidos de menú", isOn: $tienda.ajustes.sonidosMenu)
            nota("La vibración y el movimiento reducido ya mandan en la app. Los sonidos de menú, sin efecto en iOS todavía: se guardan y aún no hay sonidos que reproducir.")
        }
        Section("Avisos emergentes") {
            Toggle("Avisos emergentes", isOn: $tienda.ajustes.avisosEmergentes)
            // Los 6 lugares del original (Popups.PLACES), en su
            // orden; Centro arriba es el defecto.
            Picker("Lugar en los juegos", selection: $tienda.ajustes.avisosEnJuegos) {
                ForEach(["Centro arriba", "Arriba a la izquierda",
                         "Arriba a la derecha", "Abajo a la izquierda",
                         "Centro abajo", "Abajo a la derecha"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            // Tiempos del original (Popups.TIMES): 2, 3, 5 u
            // 8 segundos, no un deslizador libre.
            Picker("Tiempo del aviso",
                   selection: $tienda.ajustes.tiempoAviso) {
                ForEach([2.0, 3.0, 5.0, 8.0], id: \.self) { segundos in
                    Text("\(Int(segundos)) segundos").tag(segundos)
                }
            }
            Picker("Tamaño del aviso", selection: $tienda.ajustes.tamanoAviso) {
                ForEach(["Pequeño", "Normal", "Grande"], id: \.self) { Text($0).tag($0) }
            }
            // A la vez (Popups.AT_ONCE): hasta cuatro, hasta
            // dos o de uno en uno.
            Picker("Avisos a la vez",
                   selection: $tienda.ajustes.avisosALaVez) {
                Text("Hasta cuatro").tag(4)
                Text("Hasta dos").tag(2)
                Text("De uno en uno").tag(1)
            }
            Toggle("Sonido del aviso", isOn: $tienda.ajustes.sonidoAviso)
            nota("Sin efecto en iOS todavía sobre el juego: al cambiar un ajuste se muestra la muestra de aquí abajo, como en el original, pero ningún aviso se dibuja aún sobre el juego en marcha ni en la app, y el sonido del aviso tampoco suena; todo se guarda.")
            if muestraAvisos && tienda.ajustes.avisosEmergentes {
                // La muestra del original (Popups.sample): cada
                // tipo una vez, uno con segunda línea y el que
                // espera su turno, según cuántos caben a la vez.
                ForEach(Array(muestraPopups.enumerated()),
                        id: \.offset) { _, fila in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(fila.0, systemImage: fila.2)
                        if let segunda = fila.1 {
                            Text(segunda).font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .font(tienda.ajustes.tamanoAviso == "Pequeño"
                          ? .caption
                          : tienda.ajustes.tamanoAviso == "Grande"
                            ? .body : .subheadline)
                }
            }
        }
        Section("Panel en el juego") {
            Toggle("Pestaña de mods", isOn: $tienda.ajustes.pestanaMods)
            nota("Manda en la vista previa y en el menú rápido sobre el juego real.")
        }
        Section("Actualizaciones") {
            Button("Comprobar actualizaciones") {
                aviso = "Sin efecto en iOS todavía: este botón aún no comprueba nada. En LiveContainer un IPA no se autoactualiza como el APK; cuando haya una versión nueva se reinstala el IPA sin perder tus datos. Nada se descarga sin tu permiso."
            }
            Button("Novedades") { mostrandoCambios = true }
            Toggle("Actualizaciones beta", isOn: $tienda.ajustes.actualizacionesBeta)
            nota("Sin efecto en iOS todavía: se guarda; en LiveContainer no hay autoactualización que pueda usarlo.")
        }
        Section("Cuenta") {
            nota("Sin cuenta obligatoria: peanuts-native.dev, tus informes y sus avisos llegan con su pieza; nada se envía sin tu permiso.")
        }
        Section("Extras") {
            // Experiencia suave (SmoothItems): un interruptor y,
            // encendido, una parte por cosa que quita, todas
            // elegidas por defecto. Apagado no cambia nada.
            Toggle("Experiencia suave", isOn: $tienda.ajustes.experienciaSuave)
            nota(lineaSuave)
            if tienda.ajustes.experienciaSuave {
                Toggle("Pantalla de inicio",
                       isOn: $tienda.ajustes.suavePantallaInicio)
                nota("La carátula del juego y un cacahuete en vez de líneas de registro, hasta que el juego se ve.")
                Toggle("Aviso de preparación de gráficos",
                       isOn: $tienda.ajustes.suavePreparandoGraficos)
                nota("Sin aviso mientras el juego hace gráficos en segundo plano. En la primera partida puede faltar parte de la imagen un momento.")
                Toggle("Aviso del driver de gráficos",
                       isOn: $tienda.ajustes.suaveDriverGraficos)
                nota("Sin aviso cuando el driver dejó fuera parte de la imagen.")
            }
            Picker("Pantalla de inicio", selection: $tienda.ajustes.pantallaInicio) {
                ForEach(["Biblioteca", "Importar"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Toggle("Jugar con el sonido de otras apps",
                   isOn: $tienda.ajustes.sonidoOtrasApps)
            nota("La pantalla de inicio (Biblioteca o Importar) ya manda al abrir. La experiencia suave y el sonido de otras apps, sin efecto en iOS todavía: se guardan y se aplicarán con la pantalla de arranque y el audio del motor.")
        }
    }

    @ViewBuilder private var ayuda: some View {
        Section("Comprobaciones") {
            Button("Comprobación de preparación") {
                let claves: String = tienda.configuracion.clavesImportadas
                    ? "sí" : "faltan"
                let firmware: String = tienda.configuracion.firmwareImportado
                    ? "sí" : "falta"
                let carpeta: String = tienda.configuracion.carpetaElegida
                    ? "elegida" : "sin elegir"
                aviso = "Claves: \(claves) · Firmware: \(firmware) · "
                    + "Carpeta: \(carpeta) · Juegos: \(tienda.biblioteca.count). "
                    + "Motor: \(PuenteMotor.estadoTexto). La memoria ampliada "
                    + "y el JIT se comprueban en LiveContainer al jugar."
            }
            Button("Autoprueba de gráficos") {
                aviso = "Autoprueba de gráficos: \(PuenteMotor.estadoTexto) "
                    + "(original \(PuenteMotor.versionOriginal)). "
                    + "No se finge un resultado."
            }
        }
        Section("Sonda JIT y memoria") {
            Button("Sonda JIT y memoria") {
                resultadoSonda = PuenteMotor.sonda()
            }
            if let sonda = resultadoSonda {
                LabeledContent("JIT ejecutable",
                               value: sonda.jitEjecutable ? "Sí" : "No")
                LabeledContent("Alias escribible (vm_remap)",
                               value: sonda.aliasRW ? "Sí" : "No")
                LabeledContent("Memoria disponible",
                               value: Self.megas(sonda.memoriaDisponible))
                LabeledContent("Huella física",
                               value: Self.megas(sonda.huellaFisica))
                Text(sonda.texto)
                    .font(.caption).foregroundStyle(.secondary)
                ShareLink(item: textoSonda(sonda)) {
                    Label("Compartir resultado de la sonda",
                          systemImage: "square.and.arrow.up")
                }
            } else {
                nota("Comprueba en este iPhone, dentro de LiveContainer, si el código reescrito se puede ejecutar (JIT) y cuánta memoria hay. Sin matar la app si el JIT no está.")
            }
        }
        Section("Preguntas y registros") {
            Button("Preguntas y respuestas") { mostrandoAyuda = true }
            ShareLink(item: textoRegistro) {
                Label("Compartir registro", systemImage: "square.and.arrow.up")
            }
            nota("El registro de cada juego está en su página, en Ayuda. Nada se envía sin tu permiso.")
        }
    }

    private static func megas(_ bytes: UInt64) -> String {
        bytes == 0 ? "—"
            : String(format: "%.0f MB", locale: Locale(identifier: "es_ES"),
                     Double(bytes) / 1_048_576)
    }

    private func textoSonda(_ sonda: PuenteMotor.Sonda) -> String {
        """
        Peanuts Native iOS 0.2.3 — Sonda JIT y memoria
        JIT ejecutable: \(sonda.jitEjecutable ? "sí" : "no")
        Alias escribible (vm_remap): \(sonda.aliasRW ? "sí" : "no")
        Memoria disponible: \(Self.megas(sonda.memoriaDisponible))
        Huella física: \(Self.megas(sonda.huellaFisica))
        Motor: \(PuenteMotor.estadoTexto)

        \(sonda.texto)
        """
    }

    private var textoRegistro: String {
        let registroMotor = PuenteMotor.registro()
        return """
        Peanuts Native iOS 0.2.3
        Juegos encontrados: \(tienda.biblioteca.count)
        Motor: \(PuenteMotor.estadoTexto)

        Registro del motor:
        \(registroMotor.isEmpty ? "Sin registro del motor." : registroMotor)
        """
    }

    @ViewBuilder private var desarrollador: some View {
        Section("Pruebas") {
            NavigationLink("Avanzado (interruptores DM_)") {
                InterruptoresView(titulo: "Avanzado",
                                  valores: $tienda.ajustes.interruptoresGlobales,
                                  mostrarDesarrollador: tienda.ajustes.mostrarOpcionesDesarrollador,
                                  esGlobal: true)
            }
            Toggle("Mostrar opciones de desarrollador",
                   isOn: $tienda.ajustes.mostrarOpcionesDesarrollador)
            Toggle("Vista de desarrollador", isOn: Binding(
                get: { tienda.ajustes.vistaDesarrollador },
                set: { nuevo in
                    tienda.ajustes.vistaDesarrollador = nuevo
                    if nuevo { tienda.ajustes.mostrarOpcionesDesarrollador = true }
                }))
            nota("La vista de desarrollador enciende también las opciones de desarrollador de cada juego; por sí sola, sin efecto en iOS todavía: nada más la lee.")
            nota("El control por ADB de Android no existe en iOS: será control por red local. Peanuts Online: Apagado también en Android: Nextendo cerró sus servidores.")
        }
    }

    @ViewBuilder private var acercaDe: some View {
        Section("Peanuts Native") {
            LabeledContent("Versión", value: "peanuts-native-0.2.3")
            Button("Juegos con perfil (\(tienda.catalogoCompleto.count))") {
                mostrandoCatalogo = true
            }
            nota("Juegos de Switch 1 que ya tienes, reescritos para correr nativos en tu iPhone con gráficos Metal. No es un emulador. Solo tus propios archivos; la app no contiene ni descarga claves, firmware ni juegos.")
        }
        Section("Créditos y licencias") {
            nota("Peanuts Native (GPL-3.0), sobre nxnative/DmIOS. Traducción a iOS con los mismos menús y comportamiento, textos en español.")
        }
    }
}
