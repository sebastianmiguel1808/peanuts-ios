import SwiftUI
import UniformTypeIdentifiers

/// Ajustes globales completos, fieles al original 0.2.3: 10 secciones con
/// barra lateral, un buscador para todo, explicación bajo las filas y
/// diálogos con «Predeterminado (…)» primero donde el original hereda.
/// Adaptaciones forzadas: GPU = fila informativa Metal (sin Turnip),
/// MetalFX en vez de SGSR/FSR, Online (Apagado también en Android: Nextendo cerró sus servidores), actualización
/// = comprobar + descargar IPA (sin autoactualización fingida).
/// Trabajo de kits del feed compartido entre las dos
/// instancias de Ajustes (pestaña y hoja desde
/// Biblioteca, r96): con el estado por instancia, bajar
/// un kit en la pestaña y abrir la hoja dejaba bajar el
/// mismo kit otra vez en paralelo —dos descargas, dos
/// segundos sí y dos instalaciones pisándose— y buscar
/// en una enseñaba «Buscando…» solo ahí. El kit sin
/// firmar pendiente sigue en su instancia (su diálogo
/// la atrapa si es hoja); aquí solo va que hay trabajo
/// y que un sí está esperando, para que la otra
/// instancia no arranque otro.
final class TrabajoKitsUI: ObservableObject {
    static let compartido = TrabajoKitsUI()
    @Published var buscando = false
    @Published var instalando: String?
    @Published var esperandoSi = false
}

struct AjustesView: View {
    @EnvironmentObject var tienda: Tienda
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    @Environment(\.dismiss) private var cerrar
    var esHoja: Bool = false
    /// nil al abrir: en ancho compacto (iPhone en vertical)
    /// la barra lateral manda y tocar una sección empuja su
    /// detalle; con una sección ya elegida al abrir, el
    /// detalle tapaba la lista. En ancho regular el detalle
    /// enseña Biblioteca hasta que se elige otra.
    @State private var seccion: String?
    @State private var busqueda = ""
    @State private var aviso: String?
    @State private var mostrandoAyuda = false
    @State private var resultadoSonda: PuenteMotor.Sonda?
    @ObservedObject private var trabajoKits =
        TrabajoKitsUI.compartido
    /// Esta instancia arrancó la instalación en curso:
    /// solo ella queda atrapada si es hoja; la otra
    /// instancia enseña «Descargando…» pero se puede
    /// cerrar (r96, como buscar en r95).
    @State private var instalandoAqui = false
    /// Reabrir el asistente destruye esta vista y el
    /// segundo sí de un kit sin firmar se perdería
    /// (r97): sus botones se apagan con el motivo en
    /// pantalla, porque el aviso global de la guarda
    /// quedaría retenido bajo esta hoja si es hoja.
    private var reabrirBloqueado: Bool {
        trabajoKits.instalando != nil
            || trabajoKits.esperandoSi
    }
    @State private var feedKits: FeedKits.Instantanea?
    /// Kit del feed a la espera del sí del diálogo de descarga, kit
    /// tier 2 ya bajado a la espera de su sí, y el que se está
    /// bajando/instalando ahora (uno cada vez, como KitWork).
    @State private var kitPendiente: FeedKits.Entrada?
    @State private var kitSinFirmarPendiente: FeedKits.KitPreparado?
    @State private var mostrandoCatalogo = false
    @State private var mostrandoCambios = false
    @State private var importandoTema = false
    @State private var muestraAvisos = false
    @State private var exportandoRegistro = false
    /// `kits_next` (encendido por defecto) y
    /// `companions_auto` (apagado) del original: se guardan
    /// con las mismas claves que usa el feed; el motor de
    /// descarga de iOS aún no los lee y la fila lo declara.
    @State private var kitsSiguientes =
        UserDefaults.standard.object(forKey: "pnk_feed.kits_next")
            as? Bool ?? true
    @State private var companionsAutomaticos =
        UserDefaults.standard.bool(forKey: "pnk_feed.companions_auto")
    /// Espejos del permiso del feed, como fotos amiibo y
    /// kits de mods: ligados directos a UserDefaults, el
    /// interruptor cambiaba el valor guardado pero la
    /// vista no se enteraba y «Kits por adelantado» /
    /// «Usar datos móviles» no aparecían (o no se iban)
    /// hasta salir y volver a Ajustes.
    @State private var buscarKitsFeed = FeedKits.permitido
    @State private var modoKitsFeed = FeedKits.modo
    @State private var datosMovilesFeed = FeedKits.datosMoviles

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
        ("Gráfico de fotogramas", "Gráficos"),
        ("1 % más bajo", "Gráficos"),
        ("Estado térmico", "Gráficos"), ("Batería", "Gráficos"),
        ("RAM", "Gráficos"),
        ("Sonido del aviso", "App"), ("Lugar en los juegos", "App"),
        ("Tiempo del aviso", "App"), ("Tamaño del aviso", "App"),
        ("Avisos a la vez", "App"), ("Importar tema", "App"),
        ("Color de fondo", "App"), ("Atenuación", "App"),
        ("Jugar con el sonido de otras apps", "App"),
        ("Cuenta", "App"), ("Mandos conectados", "Controles"),
        ("Juegos con perfil", "Acerca de"), ("Versión", "Acerca de"),
        ("Créditos", "Acerca de"), ("Licencias", "Acerca de"),
        ("Buscar kits ahora", "App"), ("Kits por adelantado", "App"),
        ("Acento", "App"), ("Fondo", "App"),
        ("Mostrar opciones de desarrollador", "Desarrollador"),
        // Filas reales que el buscador no encontraba:
        // avisos de Experiencia suave, colección amiibo,
        // configuración inicial y packs (r62).
        ("Aviso de preparación de gráficos", "App"),
        ("Aviso del driver de gráficos", "App"),
        ("Colección amiibo", "Usuarios"),
        ("Configuración inicial", "Biblioteca"),
        ("Cambiar en la configuración inicial", "Consola"),
        ("Packs construidos", "Biblioteca"),
        ("Fecha y hora", "Consola"),
        // Censo resto de r63: la fila de Usuarios, la
        // de Biblioteca y las de la sonda no salían
        // buscando su título (r64).
        ("Preguntar «¿Quién juega?» al abrir", "Usuarios"),
        ("Juegos encontrados", "Biblioteca"),
        ("JIT ejecutable", "Ayuda"),
        ("Alias escribible (vm_remap)", "Ayuda"),
        ("Memoria disponible", "Ayuda"),
        ("Huella física", "Ayuda"),
        // Censo resto r65: títulos reales que buscar
        // por sus palabras no encontraba.
        ("Compartir resultado de la sonda", "Ayuda"),
        ("Configuración inicial (carpetas, claves, firmware)",
         "Biblioteca"),
        // Grupos reales que buscar por su nombre no
        // encontraba: SettingsSearch busca el grupo
        // (r66).
        ("Carpetas", "Biblioteca"), ("Construcción", "Biblioteca"),
        ("Claves y firmware", "Consola"),
        ("Imagen", "Gráficos"), ("Velocidad", "Gráficos"),
        ("Táctil", "Controles"), ("Menú en el juego", "Controles"),
        ("Imagen", "Pantallas"),
        ("Para tus juegos", "App"),
        ("Aspecto", "App"), ("Sensación", "App"),
        ("Extras", "App"),
        ("Comprobaciones", "Ayuda"),
        ("Preguntas y registros", "Ayuda"),
        ("Pruebas", "Desarrollador"),
        ("Créditos y licencias", "Acerca de"),
        // Grupo Acerca de y títulos con paréntesis
        // exactos no salían (r67).
        ("Peanuts Native", "Acerca de"),
        // Grupos que faltaban y «Para tus juegos»
        // mandaba a Usuarios estando en App (r68).
        ("PC", "Biblioteca"), ("Espacio", "Biblioteca"),
        ("Idioma", "Consola"), ("Reloj", "Consola"),
        ("Driver", "Gráficos"),
        ("En el juego", "Controles"),
        ("Companion", "Pantallas"),
        ("Pantalla", "Pantallas"),
        ("Panel en el juego", "App"),
        ("Actualizaciones", "App"),
        // Censo r69: filas reales sin título en el
        // índice («Forma»/«Posición» de Pantallas solo
        // salían por su alias «…de la imagen», y
        // «Jugado» por el grupo «Tiempo jugado»).
        ("Forma", "Pantallas"), ("Posición", "Pantallas"),
        ("Jugado", "Biblioteca"),
    ]

    /// Palabras de la ayuda/valor de cada fila, como el
    /// texto que SettingsSearch del original también
    /// busca (título, sección, grupo, valor y ayuda):
    /// «prod.keys», «metal», «jit» o «invierno» no
    /// encontraban su fila buscando solo el título (r30).
    private static let clavesBusqueda: [String: String] = [
        "Claves": "prod.keys title.keys (prod.keys) claves de tu consola",
        "Firmware": "firmware de tu consola",
        "Driver de GPU": "metal turnip vulkan graficos",
        "Reescalador": "metalfx sgsr fsr bilineal vecino",
        "Nitidez": "fsr nitidez reescalador",
        "Filtro CRT": "crt pantalla antigua",
        "Resolución dinámica": "drs resolucion dinamica",
        "Límite de fps": "fps fotogramas limite velocidad",
        "Generación de fotogramas": "framegen fotogramas",
        "Superposición": "overlay pildora fps temperatura bateria ram",
        "Mostrar fps": "fps pildora overlay",
        "Companion junto al juego": "companion segunda pantalla panel",
        "Rotación de pantalla": "rotacion airplay tv espejo pantalla",
        "Juegos sin companion": "companion estadisticas caratula",
        "Kits de construcción": "pnk (.pnk) kit construir",
        "Buscar kits nuevos": "pnk kit feed github descargar",
        "Companions automáticos": "companion automatico descargar",
        "Tema": "tema invierno personalizado aspecto",
        // El título real lleva «…» («Importar tema…»,
        // «Elegir fecha y hora…»): buscarlo tal cual
        // partía la última palabra con los puntos y
        // no casaba con el título sin ellos.
        "Importar tema": "tema tema… invierno desbloquear",
        "Fecha y hora": "elegir fecha y hora… reloj el reloj del telefono",
        // Valores de picker que SettingsSearch busca
        // como valor de la fila y aquí no salían.
        "Kits por adelantado": "para mis juegos para todos los juegos solo al construir",
        "Avisos a la vez": "hasta cuatro hasta dos de uno en uno",
        "Tamaño del aviso": "pequeno normal grande",
        "Tiempo del aviso": "segundos",
        "Sonda JIT y memoria": "jit memoria livecontainer sonda",
        "Compartir registro": "registro log informe",
        // El título real lleva el conteo entre
        // paréntesis («Juegos con perfil (282)»):
        // buscar el paréntesis no lo encontraba (r69,
        // gemelo de los de r67/r68).
        "Juegos con perfil": "catalogo juegos perfil companion (282)",
        "Hora del día": "reloj hora fecha dm_time",
        "Idioma de la consola": "idioma lenguaje consola",
        "Mandos": "mando bluetooth usb gamepad",
        "Mando en pantalla": "tactil controles pantalla disposicion (disposicion global)",
        "Avisos emergentes": "avisos popups notificaciones",
        "Experiencia suave": "suave pantalla de inicio carga",
        "Comprobar actualizaciones": "actualizar version ipa",
        "Avanzado": "dm interruptores entorno env (interruptores dm_)",
        "Interruptores DM_": "dm interruptores entorno env",
        "Carpeta de juegos": "carpeta juegos archivos escanear",
        "Almacenamiento": "espacio disco almacenamiento",
        "amiibo": "amiibo nfc figura",
        "Usuarios": "usuarios quien juega partida (usuarios)",
        "Miis": "mii avatar usuario (miis)",
        "Colección amiibo": "amiibo coleccion (coleccion amiibo)",
    ]

    var body: some View {
        // Sin NavigationStack envolviendo: el split ya navega, y
        // sin selección ligada las filas-botón no empujaban el
        // detalle en ancho compacto — en el iPhone en vertical
        // tocar una sección solo la pintaba y Ajustes quedaba
        // en la lista, sin llegar a ninguna sección. El
        // buscador va en la barra lateral y sus resultados
        // ocupan la propia barra: en el detalle no se veían
        // en compacto hasta empujarlo, que es justo lo que
        // no pasaba.
            NavigationSplitView {
                List(selection: $seccion) {
                    // Solo blancos ASCII no es búsqueda
                    // (trim() de Java, r68): salía «Sin
                    // resultados para « »» sin secciones.
                    if ModKits.recortarJava(busqueda).isEmpty {
                        ForEach(Array(Self.secciones.enumerated()),
                                id: \.offset) { i, nombre in
                            Label(nombre,
                                  systemImage: Self.iconos[i])
                                .foregroundStyle(
                                    seccion == nombre
                                        ? tema.acento : .primary)
                                .tag(nombre)
                        }
                    } else if resultados.isEmpty {
                        Text("Sin resultados para «\(consultaAcotada(busqueda))»")
                            .foregroundStyle(.secondary)
                        // Salida en pantalla (r93): sin
                        // esto había que reenfocar el
                        // campo para que saliera su
                        // «Cancelar».
                        Button("Limpiar búsqueda") {
                            busqueda = ""
                        }
                    } else {
                        ForEach(Array(resultados.enumerated()),
                                id: \.offset) { _, fila in
                            Button {
                                seccion = fila.1; busqueda = ""
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(fila.0)
                                        .foregroundStyle(.primary)
                                    Text(fila.1).font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                // Objetivo 44 pt (r91).
                                .frame(minHeight: 44,
                                       alignment: .leading)
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }.temaFormulario()
                .navigationTitle("Ajustes")
                .searchable(text: $busqueda,
                            prompt: "Buscar en todos los ajustes")
            } detail: {
                Form { contenido(seccion ?? "Biblioteca") }
                    .temaFormulario()
                    .navigationTitle(seccion ?? "Biblioteca")
            }
            .onChange(of: busqueda) { _, nuevo in
                if nuevo.utf8.count > 256 {
                    busqueda = textoAcotado(nuevo, maximo: 256)
                }
            }
            .onAppear {
                // Espejos del feed releídos al aparecer: esta
                // vista vive dos veces (pestaña y hoja desde
                // Biblioteca) y el espejo de la que quedó
                // detrás enseñaba el permiso de antes —p. ej.
                // «Buscar kits» encendido ya apagado en la
                // hoja, o apagado mientras el feed bajaba—.
                // Reescribir el mismo valor no cambia nada.
                buscarKitsFeed = FeedKits.permitido
                modoKitsFeed = FeedKits.modo
                datosMovilesFeed = FeedKits.datosMoviles
                kitsSiguientes = UserDefaults.standard
                    .object(forKey: "pnk_feed.kits_next")
                    as? Bool ?? true
                companionsAutomaticos = UserDefaults.standard
                    .bool(forKey: "pnk_feed.companions_auto")
            }
            .toolbar {
                if esHoja {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Cerrar") { cerrar() }
                            .disabled((instalandoAqui
                                       && trabajoKits.instalando != nil)
                                      || kitSinFirmarPendiente != nil)
                    }
                }
            }
            // Cerrar la hoja con un kit del feed bajando
            // destruía el estado: el aviso de fin se
            // perdía y un kit tier 2 quedaba preparado
            // esperando un segundo sí que ya no se podía
            // enseñar (r35). En pestaña no aplica.
            // Buscar kits no atrapa la hoja (r95): solo
            // deja una instantánea guardada que al volver
            // se relee, y con reintentos y timeouts la
            // búsqueda podía encerrar al jugador minutos
            // sin cancelar ni salir.
            .interactiveDismissDisabled(
                esHoja && ((instalandoAqui
                            && trabajoKits.instalando != nil)
                           || kitSinFirmarPendiente != nil))
            .sheet(isPresented: $mostrandoAyuda) { AyudaBibliotecaView() }
            .sheet(isPresented: $mostrandoCatalogo) { CatalogoView() }
            .sheet(isPresented: $mostrandoCambios) { novedades }
            .sheet(isPresented: $exportandoRegistro) {
                NavigationStack {
                    Form {
                        ShareLink(item: textoRegistro) {
                            Label("Compartir registro",
                                  systemImage: "square.and.arrow.up")
                        }
                        Text("Incluye el registro del motor. Las rutas de tu "
                             + "iPhone y tu ID de jugador van ocultos; "
                             + "compártelo solo con quien quieras que "
                             + "lo vea.")
                            .font(.caption).foregroundStyle(.secondary)
                    }.temaFormulario()
                    .navigationTitle("Compartir registro")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Cerrar") {
                                exportandoRegistro = false
                            }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .alert("Ajustes", isPresented: Binding(
                        get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
                Button("Vale", role: .cancel) {}
            } message: { Text(aviso ?? "") }
            // Los dos diálogos de kit cuelgan de la raíz, no
            // de la sección App (r91): la descarga puede
            // terminar con el jugador en otra sección (o
            // buscando en la barra lateral) y el anfitrión
            // ya no estaba en pantalla; con «Cerrar»
            // deshabilitado y el gesto de cierre bloqueado
            // mientras kitSinFirmarPendiente espera, la hoja
            // quedaba atrapada sin diálogo visible. Antes se
            // forzaba seccion = "App" al terminar, que
            // arrancaba al jugador de donde estaba.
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
                                            trabajoKits.esperandoSi = false
                                        }
                                    }),
                                titleVisibility: .visible) {
                Button("Confío en este archivo: instalar") {
                    if let preparado = kitSinFirmarPendiente {
                        kitSinFirmarPendiente = nil
                        // esperandoSi se apaga al pasar a
                        // instalando: apagarlo aquí dejaba
                        // un hueco para arrancar otra
                        // descarga desde la otra instancia.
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
                    trabajoKits.esperandoSi = false
                }
            } message: {
                Text("«\(kitSinFirmarPendiente?.entrada.nombre ?? "")», kit "
                     + "\(kitSinFirmarPendiente?.versionKit ?? ""). Puede "
                     + "cambiar los ajustes y las listas de shaders de este "
                     + "juego. No puede cambiar el código del juego: la app "
                     + "lo rechaza sin firma. Solo este archivo; la app "
                     + "pregunta por cada uno.")
            }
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
            .onChange(of: tienda.ajustes.sonidoAviso) { _, nuevo in
                // El toggle del original solo muestra la
                // muestra al encender (r60).
                if nuevo { muestraAvisos = true }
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
                // La entrada de desbloqueo son 4 KB; un archivo
                // de gigas no es un tema y no se carga entero.
                let datos = url.datosSiNoPasaDe(16 * 1024 * 1024)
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
        // SettingsSearch.words parte por \s ASCII: un
        // NBSP entre palabras es una sola allí y aquí
        // partía en dos con isWhitespace (r58).
        let palabras = plano(consultaAcotada(busqueda))
            .split(whereSeparator: {
                " \t\n\u{B}\u{C}\r".contains($0)
            }).map(String.init)
        guard !palabras.isEmpty else { return [] }
        let consulta = palabras.joined(separator: " ")
        var empiezan: [(String, String)] = []
        var enTitulo: [(String, String)] = []
        var resto: [(String, String)] = []
        for fila in Self.indice {
            let titulo = plano(fila.0)
            let todo = titulo + " " + plano(fila.1) + " "
                + plano(Self.clavesBusqueda[fila.0] ?? "")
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
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { mostrandoCambios = false }
                }
            }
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
        case "Apagado":
            return "Apagado"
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
                Text(detalleKitFeed(entrada,
                                    firmaVerificada: firmaVerificada))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(textoBotonKitFeed(entrada)) { kitPendiente = entrada }
                // Objetivo 44 pt (r91): dentro del HStack
                // de la fila, el toque era solo el texto.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .disabled(!puedeDescargarKitFeed(entrada,
                                                 firmaVerificada: firmaVerificada))
        }
    }

    private func detalleKitFeed(_ entrada: FeedKits.Entrada,
                                firmaVerificada: Bool) -> String {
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
            detalle += " · " + textoTamanoArchivo(entrada.tamano)
        }
        if let instalada = entrada.versionInstalada, !instalada.isEmpty,
           instalada != entrada.version {
            detalle += " · instalado \(instalada)"
        }
        // Botón apagado con su motivo: sin firma del feed
        // verificada, sin dirección o sin huella, el botón
        // decía «Descargar e instalar» en gris y nada
        // explicaba por qué ni qué tocar para salir.
        if !firmaVerificada {
            detalle += " · firma del feed sin verificar: "
                + "busca kits de nuevo"
        } else if !direccionKitValida(entrada)
                    || !huellaKitValida(entrada) {
            detalle += " · el feed no trae dirección HTTPS o "
                + "huella válida para bajarlo"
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

    /// La misma puerta que FeedKits aplica al descargar
    /// (urlHTTPS + esHex64), antes del sí: con solo «no
    /// vacía y 64 caracteres» el botón se encendía y el
    /// diálogo afirmaba «se descarga por HTTPS… y se
    /// comprueba su huella» para una dirección http o una
    /// huella no hexadecimal que la descarga rechazaba
    /// después del consentimiento (r50).
    private func direccionKitValida(
        _ entrada: FeedKits.Entrada) -> Bool {
        // trim() de Java, como urlHTTPS al descargar y
        // requireHttpsUrl del original: sin recortar, una
        // URL firmada con un espacio alrededor salía
        // inválida y el botón moría (r74).
        guard let url = URL(string: ModKits.recortarJava(
            entrada.urlDescarga)) else { return false }
        return url.scheme == "https" && url.host != nil
            && url.user == nil && url.password == nil
    }

    private func huellaKitValida(
        _ entrada: FeedKits.Entrada) -> Bool {
        entrada.sha256.count == 64
            && entrada.sha256.allSatisfy {
                $0.isASCII && $0.isHexDigit
            }
    }

    private func puedeDescargarKitFeed(_ entrada: FeedKits.Entrada,
                                       firmaVerificada: Bool) -> Bool {
        firmaVerificada && entrada.usable
            && trabajoKits.instalando == nil
            && !trabajoKits.esperandoSi
            && !kitFeedYaInstalado(entrada)
            && entrada.accion != "downgrade_blocked"
            && entrada.accion != "requires_newer_app"
            && entrada.accion != "incompatible_epoch"
            && direccionKitValida(entrada)
            && huellaKitValida(entrada)
    }

    private func textoBotonKitFeed(_ entrada: FeedKits.Entrada) -> String {
        if trabajoKits.instalando == entrada.titleID {
            return "Descargando…"
        }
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
            return mayusculasASCII(nombre).hasPrefix(
                mayusculasASCII(entrada.titleID) + "-")
                && minusculasASCII(nombre).hasSuffix(".pnk")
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
            texto += " (" + textoTamanoArchivo(entrada.tamano) + ")"
        }
        // El anfitrión real, no «el feed»: la dirección de
        // descarga la trae el feed firmado y puede ser otro
        // servidor, que verá la petición y qué kit bajas.
        let anfitrion = URL(string: ModKits.recortarJava(
            entrada.urlDescarga))?.host
        texto += ". Se descarga por HTTPS"
            + (anfitrion.map { " desde «\($0)»" } ?? "")
            + ", la dirección que trae el feed firmado, y se "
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
        guard trabajoKits.instalando == nil,
              !trabajoKits.esperandoSi else { return }
        trabajoKits.instalando = entrada.titleID
        instalandoAqui = true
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
                    trabajoKits.esperandoSi = true
                    trabajoKits.instalando = nil
                    instalandoAqui = false
                    // El segundo sí cuelga de la raíz de
                    // Ajustes (r91): presenta esté el
                    // jugador en la sección que esté, sin
                    // arrancarlo a App como hacía r35.
                } else {
                    await instalarKitDelFeed(preparado,
                                             permitirSinFirmar: false)
                }
            } catch {
                aviso = "No se ha instalado el kit de \(entrada.nombre): "
                    + Self.textoErrorKit(error)
                trabajoKits.instalando = nil
                instalandoAqui = false
            }
        }
    }

    private func instalarKitDelFeed(_ preparado: FeedKits.KitPreparado,
                                    permitirSinFirmar: Bool) async {
        trabajoKits.instalando = preparado.entrada.titleID
        trabajoKits.esperandoSi = false
        instalandoAqui = true
        do {
            let archivo = try await Task.detached(priority: .userInitiated) {
                try FeedKits.instalarKitPreparado(
                    preparado, permitirSinFirmar: permitirSinFirmar)
            }.value
            // Registrado para construir; un kit del feed anterior del
            // mismo juego deja de estar registrado (su archivo queda).
            let prefijo = mayusculasASCII(preparado.entrada.titleID) + "-"
            tienda.ajustes.kitsImportados.removeAll {
                let nombre = URL(fileURLWithPath: $0).lastPathComponent
                return $0 != archivo.path
                    && mayusculasASCII(nombre).hasPrefix(prefijo)
                    && minusculasASCII(nombre).hasSuffix(".pnk")
            }
            tienda.ajustes.registrarKitImportado(archivo.path)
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
        trabajoKits.instalando = nil
        instalandoAqui = false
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
            .disabled(reabrirBloqueado)
            if reabrirBloqueado {
                nota("Un kit se está descargando o espera tu sí en App: termina eso antes de abrir la configuración inicial, o ese sí se perdería.")
            }
            Button("Volver a escanear") { tienda.escanear() }
                .disabled(!tienda.configuracion.carpetaElegida || tienda.escaneando)
            SenalEscaneo()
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
            LabeledContent("Juegos encontrados", value: "\(juegosEncontrados(tienda))")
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
        // PopupQueue.samples: de uno en uno enseña uno;
        // si no, los que caben y uno más que espera su
        // turno, con su texto. Aquí salían dos con «de
        // uno en uno» y nunca el que espera (r60).
        let caben: Int = tienda.ajustes.avisosALaVez
        if caben <= 1 { return Array(todas.prefix(1)) }
        return Array(todas.prefix(min(todas.count, caben)))
            + [("Este esperó su turno", nil, "info.circle")]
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
            .disabled(reabrirBloqueado)
            if reabrirBloqueado {
                nota("Un kit se está descargando o espera tu sí en App: termina eso antes de abrir la configuración inicial, o ese sí se perdería.")
            }
            nota("Solo tus propios archivos, volcados de tu consola. Nunca salen del iPhone.")
        }
        Section("Idioma") {
            // «Idioma del teléfono» es el defecto del original
            // (GameLanguage: se mapea al código de consola más
            // cercano; si la consola no lo tiene, inglés EE. UU.);
            // el resto son sus 18 códigos, guardados como código.
            Picker("Idioma de la consola", selection: $tienda.ajustes.idiomaConsola) {
                // Con el resuelto, como GameLanguage.label:
                // «Idioma del teléfono · Español (España)» (r62).
                Text(CatalogoInterruptores.etiquetaTelefono)
                    .tag("Idioma del teléfono")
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
                    // En español y gregoriano, como el resto
                    // de fechas: el picker seguía el idioma
                    // y el calendario del iPhone (año 2569
                    // con el budista) en medio de la UI
                    // española (r59, gemelo de r58).
                    .environment(\.locale,
                                 Locale(identifier: "es_ES"))
                    .environment(\.calendar,
                                 Calendar(identifier: .gregorian))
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
            nota("MetalFX es el equivalente en iOS de SGSR/FSR del original y es el único con lector propio (DM_PRESENT_UPSCALE/DM_UPSCALER). Nativo deja el reescalador del juego; Bilineal y Vecino más cercano hoy hacen lo mismo que Nativo en el arranque (present bilineal y reescalador del juego): el bilineal interno y el vecino del original no tienen lector en iOS, sin efecto en iOS.")
            Picker("Nitidez", selection: $tienda.ajustes.nitidezGlobal) {
                ForEach(Array(Nitidez.pasos.enumerated()),
                        id: \.offset) { _, paso in
                    Text(paso.nombre).tag(paso.valor)
                }
            }
            nota("Sin efecto en iOS todavía: en el original la nitidez solo sale con FSR 1 y es de su reescalador Vulkan; el present Metal aún no la lee. Cada juego puede fijar la suya en su página, en Gráficos.")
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
            nota("El modo viaja como DM_VK_CRT, como en Android, pero el present principal de iOS (Metal) aún no lo lee y no cambia la imagen del juego; sobre el frame del panel companion sí se dibuja si el interruptor de abajo está encendido. Cada juego puede fijar el suyo en su página, en Gráficos.")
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
            // Como Prefs.fpsCap: Predeterminado (cada juego,
            // su perfil) es el defecto y los únicos valores
            // globales son 60/30/20/15 o el del juego;
            // 40/45/90/120 solo existen por juego.
            Picker("Límite de fps", selection: Binding<Int>(
                get: { tienda.ajustes.limiteFpsGlobal ?? -1 },
                set: { nuevo in
                    tienda.ajustes.limiteFpsGlobal =
                        nuevo < 0 ? nil : nuevo
                    tienda.ajustes.limiteFpsGlobalFijado = true
                })) {
                Text("Predeterminado (el de cada juego)").tag(-1)
                Text("El del juego").tag(0)
                ForEach([60, 30, 20, 15], id: \.self) {
                    Text("\($0)").tag($0)
                }
            }
            nota("Predeterminado: manda el defecto del perfil de cada juego (su fps_limit, o 60 en los que solo pacean presents) y ese defecto gana a este global, como en el original; en los demás juegos este global es su límite, salvo si su perfil ofrece modos concretos y el global no está entre ellos (entonces manda el objetivo de su perfil). 40, 45, 90 y 120 solo se eligen por juego, en su página, en Gráficos, y solo si su perfil los ofrece.")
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
            if tienda.ajustes.overlay == "Personalizado" {
                Toggle("Gráfico de fotogramas",
                       isOn: $tienda.ajustes.overlayGrafico)
                Toggle("1 % más bajo",
                       isOn: $tienda.ajustes.overlayBajo1)
                Toggle("Estado térmico",
                       isOn: $tienda.ajustes.overlayTermico)
                Toggle("Batería",
                       isOn: $tienda.ajustes.overlayBateria)
                Toggle("RAM", isOn: $tienda.ajustes.overlayRAM)
            }
            nota("La píldora, como en el original: Mínimo solo fps; Normal añade la temperatura; Completo añade gráfico, 1 % más bajo, batería y RAM (el consumo no tiene fuente en iOS y el tiempo por fotograma va en la tabla, no en la píldora). Personalizado son tus líneas propias, elegidas con los interruptores de arriba. «Mostrar fps» apaga solo la línea de fps, no la píldora entera; Apagado conserva el ajuste elegido. Estos son los valores «Predeterminado» de cada juego; en sus diálogos van primero. Calidad original por defecto.")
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
                         "Ambos (como el original)", "Apagado"],
                        id: \.self) {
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
            nota("Tamaño y texto mandan en los menús en el juego (ancho y paso de texto del original). En iOS los menús son siempre dos (sesión a la izquierda, rápido a la derecha); «Un menú a la derecha» aún no tiene lector y se guarda sin cambiar nada.")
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
            nota("Sin frame companion, el panel enseña lo elegido: estadísticas en vivo, la carátula o nada, como el original.")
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
                    .accessibilityLabel("Tamaño de la imagen")
                    .accessibilityValue(
                        "\(Int(TamanoImagen.normalizado(tienda.ajustes.tamanoPantalla) * 100))%")
                Text("\(Int(TamanoImagen.normalizado(
                    tienda.ajustes.tamanoPantalla) * 100))%")
                    .monospacedDigit()
            }
            Picker("Posición", selection: $tienda.ajustes.posicionPantalla) {
                ForEach(["Centro", "Arriba", "Abajo"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            nota("Estos son los valores «Predeterminado» de cada juego: en su página, en Gráficos, cada uno puede fijar forma, tamaño y posición propios, como el Display del original. Tamaño en los pasos del original (50–100 % de 5 en 5) y posición mandan en vivo y al arrancar; por debajo del 60 % el front lo deja en 60 %. La forma no tiene lector en iOS (sin efecto en iOS): Estirar se guarda sin cambiar la imagen; rellenar de verdad es «Forma de la pantalla» en Relación de aspecto de cada juego, en los que traen plan o cámara.")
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
            nota("Mantener pantalla encendida preparando manda al construir y escanear: apagado, el autobloqueo de iOS sigue puesto. La rotación aún no tiene lector en iOS y se guarda. Intercambiar pantallas y TV como tal no existen en iOS; AirPlay es espejo.")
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
            Toggle("Buscar kits nuevos", isOn: $buscarKitsFeed)
                .onChange(of: buscarKitsFeed) { _, nuevo in
                    FeedKits.permitir(nuevo)
                }
            nota("Una vez al día en Wi-Fi, desde peanuts-kits en GitHub: en segundo plano si iOS lo permite (BGTask; en LiveContainer puede no correr) y al abrir la app si toca. Cada kit viene firmado y la app lo comprueba antes de usarlo. Apagado: no se descarga nada. También se importan desde la pestaña Importar.")
            if buscarKitsFeed {
                Picker("Kits por adelantado",
                       selection: $modoKitsFeed) {
                    Text("Para mis juegos").tag("mine")
                    Text("Para todos los juegos").tag("all")
                    Text("Solo al construir").tag("build")
                }
                .onChange(of: modoKitsFeed) { _, nuevo in
                    FeedKits.modo = nuevo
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
            if buscarKitsFeed || companionsAutomaticos {
                Toggle("Usar datos móviles",
                       isOn: $datosMovilesFeed)
                    .onChange(of: datosMovilesFeed) { _, nuevo in
                        FeedKits.datosMoviles = nuevo
                    }
            }
            nota("Como el original: los kits que esperan a la próxima versión de la app también se bajan por adelantado (encendido por defecto), y los companions se instalan y actualizan solos una vez al día. Sin efecto en iOS todavía: se guardan, pero la descarga de iOS aún no los lee. «Usar datos móviles» es la puerta de ambos: apagado, lo automático solo va por Wi-Fi, también los companions.")
            Button(trabajoKits.buscando
                   ? "Buscando…" : "Buscar kits ahora") {
                trabajoKits.buscando = true
                Task {
                    feedKits = await FeedKits.sincronizar(
                        aPeticionDelJugador: true)
                    trabajoKits.buscando = false
                }
            }
            .disabled(trabajoKits.buscando)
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
                // ThemePage: el slider nace en la mínima
                // que el texto necesita y va de 1 en 1 %;
                // desde 0 de 5 en 5 la etiqueta enseñaba
                // un % que no mandaba (r61).
                let minimaAtenuacion = TemaPeanuts
                    .atenuacionMinima(
                        fondo: tienda.ajustes
                            .temaFondoPersonalizado,
                        color: tienda.ajustes
                            .temaColorPersonalizado)
                HStack {
                    Text("Atenuación")
                    if minimaAtenuacion < 0.95 {
                        Slider(value: Binding(
                            get: { max(minimaAtenuacion,
                                       tienda.ajustes
                                        .temaAtenuacionPersonalizado) },
                            set: { tienda.ajustes
                                .temaAtenuacionPersonalizado = $0 }),
                               in: minimaAtenuacion...0.95,
                               step: 0.01)
                            .accessibilityLabel("Atenuación")
                            .accessibilityValue(
                                "\(Int((max(minimaAtenuacion, tienda.ajustes.temaAtenuacionPersonalizado) * 100).rounded())) %")
                    }
                    Text("\(Int((max(minimaAtenuacion, tienda.ajustes.temaAtenuacionPersonalizado) * 100).rounded())) %")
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
            nota("La vibración y el movimiento reducido ya mandan en la app. La vibración de aquí no apaga la del juego o el mando: esa va por juego, en su página, en Controles. Los sonidos de menú, sin efecto en iOS todavía: se guardan y aún no hay sonidos que reproducir.")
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
                    + "Carpeta: \(carpeta) · Juegos: \(juegosEncontrados(tienda)). "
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
            // Bajo demanda: ShareLink(item:) copiaba el
            // registro entero (hasta 4 MB) en cada render.
            Button {
                exportandoRegistro = true
            } label: {
                Label("Compartir registro",
                      systemImage: "square.and.arrow.up")
            }
            nota("El registro de cada juego está en su página, en Ayuda. Nada se envía sin tu permiso.")
        }
    }

    private static func megas(_ bytes: UInt64) -> String {
        bytes == 0 ? "—"
            : formatoJava(Double(bytes) / 1_048_576, 0) + " MB"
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
        Juegos encontrados: \(juegosEncontrados(tienda))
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

    /// Caducidad de la firma de esta copia: la fecha del
    /// perfil de aprovisionamiento embebido, si lo hay. En
    /// LiveContainer la invitada puede no traerlo: entonces
    /// manda la firma de LiveContainer/SideStore y se dice,
    /// sin inventar una fecha.
    /// La fecha no cambia con la copia instalada: se lee
    /// una vez, no en cada render de Acerca de (r34;
    /// nombrado en r33). Los días que quedan sí se
    /// calculan al pintar, con la fecha de hoy.
    /// Hay perfil embebido aunque no se haya podido leer
    /// su fecha (pasa de 1 MiB, plist ilegible): decir
    /// «sin perfil (LiveContainer)» mandaba a renovar
    /// donde no era.
    private static let hayPerfilEmbebido: Bool =
        Bundle.main.url(forResource: "embedded",
                        withExtension: "mobileprovision") != nil

    private static let caducidadFirma: Date? = {
        guard let url = Bundle.main.url(
                forResource: "embedded",
                withExtension: "mobileprovision"),
              let datos = url.datosSiNoPasaDe(1 << 20),
              let texto = String(data: datos, encoding: .isoLatin1),
              let inicio = texto.range(of: "<?xml"),
              // El cierre se busca tras la apertura: un
              // «</plist>» en el binario anterior hacía un
              // rango al revés y crasheaba Acerca de (r34).
              let fin = texto.range(
                  of: "</plist>",
                  range: inicio.upperBound..<texto.endIndex),
              let plist = texto[inicio.lowerBound..<fin.upperBound]
                  .data(using: .isoLatin1),
              let objeto = try? PropertyListSerialization
                  .propertyList(from: plist, format: nil),
              let dict = objeto as? [String: Any]
        else { return nil }
        return dict["ExpirationDate"] as? Date
    }()

    private var textoFirma: String {
        guard let caduca = Self.caducidadFirma else {
            if Self.hayPerfilEmbebido {
                return "Esta copia trae perfil embebido, pero "
                    + "no se ha podido leer su fecha de "
                    + "caducidad: mírala y renuévala en "
                    + "SideStore/LiveContainer antes de que "
                    + "caduque o la app dejará de abrir."
            }
            return "Sin perfil embebido (LiveContainer): la "
                + "caducidad es la de la firma de "
                + "LiveContainer/SideStore; mírala y renuévala "
                + "allí antes de que caduque o la app dejará "
                + "de abrir."
        }
        let dias = Calendar.current.dateComponents(
            [.day], from: Calendar.current.startOfDay(for: Date()),
            to: Calendar.current.startOfDay(for: caduca)).day ?? 0
        // En español como el resto de fechas de pantalla:
        // formatted(date:time:) sigue el idioma del
        // teléfono y con el iPhone en inglés esta fecha
        // salía en inglés en medio de la UI en español.
        let formatoFecha = DateFormatter()
        formatoFecha.calendar =
            Calendar(identifier: .gregorian)
        formatoFecha.locale = Locale(identifier: "es_ES")
        formatoFecha.dateStyle = .medium
        formatoFecha.timeStyle = .none
        let fecha = formatoFecha.string(from: caduca)
        // Caducada esta misma mañana: por días salía
        // «caduca hoy, renueva antes» con la firma ya
        // vencida; manda la hora, no el día.
        if caduca <= Date() {
            return "Caducó el \(fecha): renueva la firma en "
                + "SideStore/LiveContainer para seguir abriendo "
                + "la app; tus packs y partidas no se pierden."
        }
        return "Caduca el \(fecha) ("
            + (dias == 0 ? "hoy" : dias == 1 ? "mañana"
               : "quedan \(dias) días")
            + "): renueva la firma en SideStore/LiveContainer "
            + "antes de esa fecha o la app dejará de abrir; "
            + "tus packs y partidas no se pierden."
    }

    @ViewBuilder private var acercaDe: some View {
        Section("Peanuts Native") {
            LabeledContent("Versión", value: "peanuts-native-0.2.3-1")
            nota(textoFirma)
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
