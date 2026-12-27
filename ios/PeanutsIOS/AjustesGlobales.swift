import SwiftUI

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
    @State private var mostrandoCatalogo = false
    @State private var mostrandoCambios = false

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
        ("Overlay", "Gráficos"),
        ("Mandos", "Controles"), ("Mando en pantalla", "Controles"),
        ("Panel en el juego", "Controles"), ("Botón de menú rápido", "Controles"),
        ("Juegos sin companion", "Pantallas"),
        ("Companion junto al juego", "Pantallas"), ("Rotación de pantalla", "Pantallas"),
        ("Mantener pantalla encendida preparando", "Pantallas"),
        ("Usuarios", "Usuarios"), ("Miis", "Usuarios"), ("amiibo", "Usuarios"),
        ("Editor táctil", "Controles"), ("Disposición táctil", "Controles"),
        ("¿Quién juega?", "Usuarios"),
        ("Kits de construcción", "App"), ("Companions", "App"),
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
        }
    }

    private var resultados: [(String, String)] {
        let q = busqueda.lowercased()
        return Self.indice.filter {
            $0.0.lowercased().contains(q) || $0.1.lowercased().contains(q)
        }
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

    private func nota(_ texto: String) -> some View {
        Text(texto).font(.caption).foregroundStyle(.secondary)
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
            nota("Visibles en Archivos, una subcarpeta por title ID. Elegir otra carpeta externa de partidas con selector aún no está: la ruta del motor es esa.")
            nota("Carpetas de actualizaciones/DLC, construcción e imágenes del frontend: en iOS cada una entra por su selector; se eligen desde la configuración inicial y desde cada juego. Nada se lee fuera de lo que elijas.")
        }
        Section("Construcción") {
            Toggle("Solo mientras carga", isOn: $tienda.ajustes.soloCargando)
            Toggle("Construir de noche", isOn: $tienda.ajustes.construirNocturno)
            nota("En iOS la construcción va en primer plano y es reanudable; estos ajustes se aplicarán con el motor de construcción.")
        }
        Section("PC") {
            Toggle("Ignorar PC", isOn: $tienda.ajustes.ignorarPCs)
            nota("Se guarda; se aplicará cuando la construcción lea los PC de cada juego.")
        }
        Section("Espacio") {
            Toggle("Cargar NSP/XCI directamente", isOn: $tienda.ajustes.directoNSP)
            nota("Sin segunda copia del juego: se lee tu NSP/XCI tal cual al construir y jugar.")
            LabeledContent("Juegos encontrados", value: "\(tienda.biblioteca.count)")
            LabeledContent("Almacenamiento",
                           value: "\(tienda.biblioteca.filter { $0.estaListo }.count) listos")
        }
        Section("Tiempo jugado") {
            LabeledContent("Jugado", value: tiempoTotal)
        }
    }

    private var tiempoTotal: String {
        let s = tienda.biblioteca.reduce(0) { $0 + $1.tiempoJugadoSegundos }
        return s < 3600 ? "\(s / 60) min"
            : String(format: "%.1f h", locale: Locale(identifier: "es_ES"),
                     Double(s) / 3600)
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
            Picker("Idioma de la consola", selection: $tienda.ajustes.idiomaConsola) {
                ForEach(["Español", "Español (Latinoamérica)", "Inglés", "Francés",
                         "Alemán", "Italiano", "Portugués", "Japonés"], id: \.self) {
                    Text($0).tag($0)
                }
            }
        }
        Section {
            nota("El idioma y la hora se guardan como valores «Predeterminado» de cada juego; el host aún no los lee al jugar, así que todavía no cambian el juego.")
        }
        Section("Reloj") {
            Picker("Hora del día", selection: $tienda.ajustes.horaDelDiaGlobal) {
                ForEach(["Hora real", "Mañana", "Mediodía", "Tarde", "Noche"], id: \.self) {
                    Text($0).tag($0)
                }
            }
        }
    }

    @ViewBuilder private var graficos: some View {
        Section("Driver") {
            LabeledContent("Driver de GPU", value: "Metal")
            nota("En iOS no hay drivers Turnip descargables: los gráficos van directos a Metal. Sin fingir drivers.")
        }
        Section("Imagen") {
            Picker("Modo consola", selection: $tienda.ajustes.modoConsolaGlobal) {
                ForEach(AjustesJuego.ModoConsola.allCases, id: \.self) {
                    Text($0.rawValue).tag($0)
                }
            }
            HStack {
                Text("Escala de resolución")
                Slider(value: $tienda.ajustes.escalaResolucionGlobal,
                       in: 0.5...2.0, step: 0.25)
                Text(String(format: "%.2gx", locale: Locale(identifier: "es_ES"),
                            tienda.ajustes.escalaResolucionGlobal))
                    .monospacedDigit()
            }
            Picker("Reescalador", selection: $tienda.ajustes.reescaladorGlobal) {
                ForEach(Reescalador.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            nota("MetalFX es el equivalente en iOS de SGSR/FSR del original.")
            HStack {
                Text("Nitidez")
                Slider(value: $tienda.ajustes.nitidezGlobal, in: 0...1)
            }
            Toggle("Filtro CRT", isOn: $tienda.ajustes.filtroCRT)
            Toggle("Filtro CRT en el panel companion",
                   isOn: $tienda.ajustes.filtroCRTCompanion)
            nota("El filtro CRT se guarda; se aplicará sobre la imagen cuando el motor presente el juego en Metal.")
            Toggle("Resolución dinámica", isOn: $tienda.ajustes.resolucionDinamicaGlobal)
        }
        Section("Velocidad") {
            Picker("Límite de fps", selection: $tienda.ajustes.limiteFpsGlobal) {
                Text("El del juego").tag(0)
                Text("30").tag(30)
                Text("60").tag(60)
                Text("90 (experimental)").tag(90)
                Text("120 (experimental)").tag(120)
            }
            Toggle("Generación de fotogramas",
                   isOn: $tienda.ajustes.generacionFotogramasGlobal)
            nota("Sin Lossless.dll: en iOS será un método sobre Metal; hasta que exista, este ajuste no inventa fotogramas.")
            Toggle("Usar núcleos rápidos", isOn: $tienda.ajustes.nucleosRapidosGlobal)
            Toggle("Aprender shaders jugando", isOn: $tienda.ajustes.aprenderShaders)
            nota("Se guardan como valores «Predeterminado» de cada juego; los aplica el motor al jugar y al construir.")
            Picker("Overlay", selection: $tienda.ajustes.overlay) {
                ForEach(["Apagado", "Mínimo", "Normal", "Completo"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Toggle("Mostrar fps", isOn: $tienda.ajustes.mostrarFps)
            nota("Estos son los valores «Predeterminado» de cada juego; en sus diálogos van primero. Calidad original por defecto.")
        }
    }

    @ViewBuilder private var controles: some View {
        Section("Mandos") {
            Button("Mandos conectados") {
                aviso = "Los mandos Bluetooth/USB se gestionan en Ajustes de iOS; su asignación de botones por juego está en la página de cada juego, en Controles."
            }
        }
        Section("Táctil") {
            NavigationLink("Mando en pantalla (disposición global)") {
                EditorTactilView(juegoID: nil)
            }
            nota("La disposición global se hereda por juego; cada juego puede tener la suya en su página, en Controles.")
        }
        Section("En el juego") {
            Toggle("Panel en el juego", isOn: $tienda.ajustes.panelEnJuego)
            Picker("Botón de menú rápido", selection: $tienda.ajustes.botonMenuRapido) {
                ForEach(["Deslizar desde el borde", "Botón flotante",
                         "Home del mando", "− y + mantenidos"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            nota("El panel ya manda en la vista previa en el juego; el botón de menú rápido se guarda y se aplicará cuando los menús vivan sobre el juego real.")
        }
    }

    @ViewBuilder private var pantallas: some View {
        Section("Companion") {
            Toggle("Companion junto al juego",
                   isOn: $tienda.ajustes.companionJuntoAlJuego)
            nota("Una sola pantalla en el iPhone: el companion es un panel deslizable sobre el juego, no una segunda pantalla fingida. Se guarda y manda en la vista previa; sobre el juego real aún no se dibuja.")
            Picker("Juegos sin companion", selection: $tienda.ajustes.juegoSinCompanion) {
                ForEach(["Estadísticas en vivo", "Carátula", "Nada"], id: \.self) {
                    Text($0).tag($0)
                }
            }
        }
        Section("Pantalla") {
            Picker("Rotación de pantalla", selection: $tienda.ajustes.rotacionPantalla) {
                ForEach(["Automática", "Horizontal", "Vertical"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Toggle("Mantener pantalla encendida preparando",
                   isOn: $tienda.ajustes.pantallaEncendidaPreparando)
            nota("La rotación y la pantalla encendida se guardan; se aplicarán con la ventana de juego. Intercambiar pantallas y TV como tal no existen en iOS; AirPlay es espejo.")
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
                           value: "\(tienda.ajustes.kitsImportados.count) importados")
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
                Toggle("Usar datos móviles", isOn: Binding(
                    get: { FeedKits.datosMoviles },
                    set: { FeedKits.datosMoviles = $0 }))
            }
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
                } else if feed.entradas.isEmpty {
                    nota("El feed no trae kits para esta app todavía.")
                } else {
                    ForEach(feed.entradas) { entrada in
                        LabeledContent(
                            entrada.nombre,
                            value: entrada.usable
                                ? "kit \(entrada.version)"
                                : "necesita una app más nueva")
                    }
                    nota("Solo se bajan archivos de kit; ningún juego cambia hasta que lo actualizas o lo construyes.")
                }
            }
            Button("Companions") {
                aviso = "Los companions se instalan desde archivo en su pieza; el panel ya está en cada juego."
            }
        }
        Section("Aspecto") {
            Picker("Vista de inicio", selection: $tienda.ajustes.vistaInicio) {
                ForEach(["Cuadrícula", "Fila", "Compacta", "Carrusel", "Carátulas"],
                        id: \.self) { Text($0).tag($0) }
            }
            Picker("Tema", selection: $tienda.ajustes.tema) {
                ForEach(TemaPeanuts.todos) { Text($0.nombre).tag($0.nombre) }
                Text("Personalizado").tag("Personalizado")
            }
            if tienda.ajustes.tema == "Personalizado" {
                Picker("Fondo", selection: $tienda.ajustes.temaFondoPersonalizado) {
                    ForEach(TemaPeanuts.fondosPersonalizados, id: \.self) {
                        Text($0).tag($0)
                    }
                }
                Picker("Acento", selection: $tienda.ajustes.temaAcentoPersonalizado) {
                    ForEach(TemaPeanuts.acentosPersonalizados, id: \.self) {
                        Text($0).tag($0)
                    }
                }
            }
        }
        Section("Sensación") {
            Toggle("Vibración", isOn: $tienda.ajustes.vibracionApp)
            Toggle("Movimiento reducido", isOn: $tienda.ajustes.movimientoReducido)
            Toggle("Sonidos de menú", isOn: $tienda.ajustes.sonidosMenu)
            nota("La vibración y el movimiento reducido ya mandan en la app. Los sonidos de menú se guardan; aún no hay sonidos que reproducir.")
        }
        Section("Avisos emergentes") {
            Toggle("Avisos emergentes", isOn: $tienda.ajustes.avisosEmergentes)
            Picker("Lugar en los juegos", selection: $tienda.ajustes.avisosEnJuegos) {
                ForEach(["Arriba", "Abajo", "Izquierda", "Derecha"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            HStack {
                Text("Tiempo del aviso")
                Slider(value: $tienda.ajustes.tiempoAviso, in: 1...10, step: 1)
                Text("\(Int(tienda.ajustes.tiempoAviso)) s").monospacedDigit()
            }
            Picker("Tamaño del aviso", selection: $tienda.ajustes.tamanoAviso) {
                ForEach(["Pequeño", "Normal", "Grande"], id: \.self) { Text($0).tag($0) }
            }
            Stepper("Avisos a la vez: \(tienda.ajustes.avisosALaVez)",
                    value: $tienda.ajustes.avisosALaVez, in: 1...5)
            Toggle("Sonido del aviso", isOn: $tienda.ajustes.sonidoAviso)
            nota("Se guardan; los avisos emergentes sobre el juego llegan con la ventana de juego.")
        }
        Section("Panel en el juego") {
            Toggle("Pestaña de mods", isOn: $tienda.ajustes.pestanaMods)
            nota("Ya manda en la vista previa del menú rápido.")
        }
        Section("Actualizaciones") {
            Button("Comprobar actualizaciones") {
                aviso = "En LiveContainer un IPA no se autoactualiza como el APK: se comprobará la versión y podrás descargar el IPA nuevo para reinstalar sin perder tus datos. Nada se descarga sin tu permiso."
            }
            Button("Novedades") { mostrandoCambios = true }
            Toggle("Actualizaciones beta", isOn: $tienda.ajustes.actualizacionesBeta)
            nota("Se guarda; en LiveContainer no hay autoactualización que pueda usarlo todavía.")
        }
        Section("Cuenta") {
            nota("Sin cuenta obligatoria: peanuts-native.dev, tus informes y sus avisos llegan con su pieza; nada se envía sin tu permiso.")
        }
        Section("Extras") {
            Toggle("Experiencia suave", isOn: $tienda.ajustes.experienciaSuave)
            Picker("Pantalla de inicio", selection: $tienda.ajustes.pantallaInicio) {
                ForEach(["Biblioteca", "Continuar", "Importar"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Toggle("Aviso de gráficos al preparar",
                   isOn: $tienda.ajustes.avisoGraficosPreparando)
            Toggle("Aviso del driver de gráficos",
                   isOn: $tienda.ajustes.avisoDriverGraficos)
            Toggle("Jugar con el sonido de otras apps",
                   isOn: $tienda.ajustes.sonidoOtrasApps)
            nota("La pantalla de inicio ya manda al abrir. El resto se guarda y se aplicará con la construcción y el audio del motor.")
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
                                  mostrarDesarrollador: tienda.ajustes.mostrarOpcionesDesarrollador)
            }
            Toggle("Mostrar opciones de desarrollador",
                   isOn: $tienda.ajustes.mostrarOpcionesDesarrollador)
            Toggle("Vista de desarrollador", isOn: Binding(
                get: { tienda.ajustes.vistaDesarrollador },
                set: { nuevo in
                    tienda.ajustes.vistaDesarrollador = nuevo
                    if nuevo { tienda.ajustes.mostrarOpcionesDesarrollador = true }
                }))
            nota("La vista de desarrollador enciende también las opciones de desarrollador de cada juego.")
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
