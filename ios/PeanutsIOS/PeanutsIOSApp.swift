import CryptoKit
import SwiftUI
import UIKit

/// Peanuts Native para iOS: traducción del original 0.2.3-1, en español.
/// El motor (engine/host + NVN sobre Metal de nxnative/DmIOS) se enlaza en la
/// fase del motor; esta app es el menú y la funcionalidad: setup, biblioteca
/// escaneada de la carpeta del jugador, página de juego, ajustes, importar y
/// menú en el juego. Nada se finge: sin motor no se construye ni se juega.
@main
struct PeanutsIOSApp: App {
    @StateObject private var tienda = Tienda()
    /// Para el distintivo de Biblioteca cuando una
    /// construcción espera el permiso del kit (r92):
    /// en Importar/Ajustes no había señal ninguna y la
    /// cola quedaba parada sin que se viera.
    @ObservedObject private var constructor =
        ConstructorJuego.compartido
    @State private var preguntandoQuienJuega = false
    @State private var quienJuegaPreguntado = false
    @State private var pestanaInicial: String?
    /// Aviso de migración esperando a que el aviso
    /// global quede libre: si ya había uno al arrancar,
    /// el de la migración se perdía (r35/r38 nombrado).
    @State private var avisoMigracionPendiente: String?
    @Environment(\.scenePhase) private var faseEscena
    @Environment(\.accessibilityReduceMotion)
    private var movimientoReducidoSistema

    init() {
        // BGTask del feed de kits: se registra antes de que la app
        // termine de arrancar, como exige BGTaskScheduler. Solo
        // actúa si el jugador permitió buscar kits (FeedKits).
        FeedKits.registrarTareaFondo()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if tienda.configuracion.completada {
                    TabView(selection: Binding(
                        get: { pestanaInicial ?? (tienda.ajustes.pantallaInicio == "Importar" ? "Importar" : "Biblioteca") },
                        set: { pestanaInicial = $0 })) {
                        BibliotecaView()
                            .tabItem { Label("Biblioteca", systemImage: "square.grid.2x2") }
                            .badge(constructor.esperandoPermiso
                                   ? "!" : nil)
                            .tag("Biblioteca")
                        ImportarView()
                            .tabItem { Label("Importar", systemImage: "square.and.arrow.down") }
                            .tag("Importar")
                        AjustesView()
                            .tabItem { Label("Ajustes", systemImage: "gearshape") }
                            .tag("Ajustes")
                    }
                } else {
                    // Primera vez: bienvenida y los 5 pasos del original.
                    ConfiguracionInicialView()
                }
            }
            .temaFormulario()
            .environmentObject(tienda)
            .onAppear {
                // La pantalla de inicio se fija al arrancar:
                // antes el get leía pantallaInicio en vivo y
                // cambiarla en Ajustes cambiaba la pestaña
                // de debajo al momento si aún no se había
                // tocado ninguna, en vez de en el próximo
                // arranque (r35).
                if pestanaInicial == nil {
                    pestanaInicial =
                        tienda.ajustes.pantallaInicio == "Importar"
                        ? "Importar" : "Biblioteca"
                }
                // El onChange de abajo no corre al nacer:
                // un «construyendo» restaurado (o un juego
                // ya en marcha) dejaba el autobloqueo
                // puesto hasta el primer cambio de estado.
                // «Mantener pantalla encendida preparando»
                // manda: apagado, construir/escanear ya no
                // desactiva el autobloqueo (r72; antes el
                // interruptor no lo leía nadie y la nota lo
                // daba por sin efecto mientras siempre
                // estaba encendido).
                UIApplication.shared.isIdleTimerDisabled =
                    tienda.ajustes.pantallaEncendidaPreparando
                    && (tienda.escaneando
                        || tienda.biblioteca.contains(
                            where: { $0.estado == .construyendo }))
                    || ArranqueJuego.juegoEnMarchaID != nil
            }
            .onChange(of: tienda.aviso) { _, ahora in
                if ahora == nil,
                   let pendiente = avisoMigracionPendiente {
                    avisoMigracionPendiente = nil
                    tienda.aviso = pendiente
                }
            }
            .onChange(of: tienda.configuracion.completada) {
                _, completada in
                // Completar el asistente en este mismo
                // proceso también pregunta quién juega:
                // antes solo se programaba en el .task de
                // arranque y el primer juego salía con el
                // usuario anterior hasta reabrir la app
                // (r35). Una vez por proceso: reabrir el
                // asistente desde Ajustes no repregunta.
                if completada, !quienJuegaPreguntado,
                   tienda.superficie.preguntarQuienJuega,
                   tienda.superficie.usuarios.count > 1 {
                    quienJuegaPreguntado = true
                    preguntandoQuienJuega = true
                }
            }
            .transaction { transaccion in
                // «Movimiento reducido»: sin animaciones de la
                // app. También manda el del sistema (r86):
                // con el de iOS encendido y el de la app
                // apagado, el salto del raíl de letras seguía
                // animado contra lo que el jugador pidió.
                if tienda.ajustes.movimientoReducido
                    || movimientoReducidoSistema {
                    transaccion.animation = nil
                }
            }
            // Autobloqueo: durante el primer pack (construir
            // puede tardar minutos sin tocar la pantalla) y
            // el escaneo, la pantalla no se apaga ni la app
            // se suspende a medias; en juego manda front_ios
            // y aquí no se le quita. Al terminar vuelve el
            // autobloqueo de siempre en los menús.
            .onChange(of: tienda.ajustes
                          .pantallaEncendidaPreparando
                      && (tienda.escaneando
                          || tienda.biblioteca.contains(
                              where: { $0.estado == .construyendo }))) {
                _, trabajando in
                UIApplication.shared.isIdleTimerDisabled =
                    trabajando
                    || ArranqueJuego.juegoEnMarchaID != nil
            }
            .onChange(of: faseEscena) { _, nueva in
                // Al pasar a segundo plano, el estado se escribe ya,
                // sin esperar a la pausa del guardado normal.
                if nueva == .background {
                    tienda.guardarEstadoAhora()
                    FeedKits.programarTareaFondo()
                }
            }
            .task {
                // packs/saves visibles en Archivos + migración.
                // Sus avisos se enseñan aquí, una vez al
                // arrancar: los cuatro llamadores los
                // descartaban y una migración a medias (la
                // copia vieja quedaba en datos internos, o
                // no se pudo mover) no se decía nunca.
                let avisosMigracion =
                    RutasJuego.prepararCarpetasVisibles()
                if !avisosMigracion.isEmpty {
                    let texto = avisosMigracion.prefix(3)
                        .joined(separator: " ")
                        + (avisosMigracion.count > 3
                           ? " Y " + textoCantidad(
                               avisosMigracion.count - 3,
                               "aviso", "avisos")
                             + " más de la migración a Archivos."
                           : "")
                    if tienda.aviso == nil {
                        tienda.aviso = texto
                    } else {
                        avisoMigracionPendiente = texto
                    }
                }
                fijarConfianzaKits()
                // «¿Quién juega?» y el escaneo, antes de
                // esperar a la red: la comprobación del feed
                // puede tardar segundos y en ese hueco se
                // podía arrancar un juego con el usuario
                // anterior (su partida, no la de quien iba a
                // elegir) y la hoja ya no llegaba, porque el
                // proceso queda comprometido con ese juego.
                tienda.escanearSiHaceFalta()
                if tienda.configuracion.completada,
                   tienda.superficie.preguntarQuienJuega,
                   tienda.superficie.usuarios.count > 1 {
                    quienJuegaPreguntado = true
                    preguntandoQuienJuega = true
                }
                // Feed de kits: solo si el jugador lo permitió, una
                // vez al día y en Wi-Fi (FeedKits lo comprueba).
                await FeedKits.comprobarSiToca()
            }
            // Sheet y alerta cuelgan del mismo Group: si el
            // aviso global llega con «¿Quién juega?» abierto,
            // SwiftUI puede no presentar la alerta. El sheet
            // espera a que no haya aviso y aparece al cerrarlo.
            .sheet(isPresented: Binding(
                get: { preguntandoQuienJuega && tienda.aviso == nil },
                set: { presentado in
                    // Solo el cierre de verdad apaga la
                    // pregunta: si un aviso llega con la hoja
                    // abierta, el get pasa a false y SwiftUI
                    // llama aquí — apagarla perdía «¿Quién
                    // juega?» y quedaba el usuario anterior
                    // sin elegir (r34). Con aviso presente la
                    // hoja espera y vuelve al cerrarlo.
                    if !presentado, tienda.aviso == nil {
                        preguntandoQuienJuega = false
                    }
                })) {
                QuienJuegaView().environmentObject(tienda)
            }
            // Un solo aviso para toda la app: un fallo al registrar
            // claves, firmware o carpeta se ve estés donde estés,
            // nunca queda silencioso en otra pestaña.
            .alert("Peanuts Native", isPresented: Binding(
                        get: { tienda.aviso != nil },
                        set: { if !$0 { tienda.aviso = nil } })) {
                Button("Vale", role: .cancel) {}
            } message: { Text(tienda.aviso ?? "") }
        }
    }

    /// Al arrancar: la confianza guardada entera (claves raíz
    /// del bundle `root_keys.toml` más delegaciones y
    /// revocaciones del feed), como la reaplica cada juicio.
    /// Antes solo se fijaban las raíces con delegaciones y
    /// revocaciones a nil, y eso las limpia en memoria: si
    /// esta tarea corría tras una sincronización concurrente
    /// (tarea de fondo, o importar un kit mientras la
    /// migración de carpetas tardaba), las revocaciones
    /// quedaban borradas hasta la próxima reaplicación y un
    /// kit revocado podía salir de confianza. Si la guardada
    /// no se puede leer no se aplica nada (tier 2, pide el
    /// «sí», como sin claves raíz en el original) en vez de
    /// limpiar las revocaciones fijando solo las raíces.
    private func fijarConfianzaKits() {
        // Sin claves raíz en el bundle no se toca nada,
        // como antes: aplicar con todo a nil limpiaría
        // una confianza concurrente sin dar ninguna.
        guard Bundle.main.url(forResource: "root_keys",
                              withExtension: "toml") != nil
        else { return }
        _ = try? FeedKits.aplicarConfianzaGuardada()
    }
}

/// Estado guardado en un JSON propio en el contenedor (LiveContainer), como
/// pide la auditoría: biblioteca encontrada, ajustes por juego y ajustes de
/// la app. El setup va aparte en UserDefaults con sus bookmarks.
private struct EstadoGuardado: Codable {
    var biblioteca: [JuegoBiblioteca] = []
    var ajustes = AjustesApp()
    var superficie = EstadoSuperficie()
    /// IDs no detectados en el último escaneo (huérfanos ocultos,
    /// como los «hidden» del original): se conservan con sus ajustes
    /// hasta que el jugador los muestra y los quita, o reaparecen.
    var huerfanos: [String] = []

    init() {}
    init(biblioteca: [JuegoBiblioteca], ajustes: AjustesApp,
         superficie: EstadoSuperficie, huerfanos: [String] = []) {
        self.biblioteca = biblioteca; self.ajustes = ajustes
        self.superficie = superficie; self.huerfanos = huerfanos
    }
    // Tolerante: un JSON de una tanda anterior no debe perder la biblioteca.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Topes de filas: el JSON ya tiene tope de bytes,
        // pero 64 MiB de filas mínimas son cientos de miles
        // de juegos que congelaban la biblioteca y hacían
        // cada guardado carísimo. 10k va muy por encima de
        // una biblioteca real.
        // Sin ids repetidos ni vacíos, como el catálogo:
        // el id es la identidad de las tarjetas y la
        // clave de packs/saves, y un duplicado guardado
        // (estado editado/importado) pisaba filas y
        // ajustes entre copias. Dedup antes de recortar,
        // la primera copia manda como en la fusión del
        // escaneo (r32).
        biblioteca = Array(sinDuplicados(
            c.decodeListaTolerante(
                JuegoBiblioteca.self, forKey: .biblioteca)
                .filter { !$0.id.isEmpty })
            .prefix(10_000))
        ajustes = c.decodeTolerante(AjustesApp.self, forKey: .ajustes) ?? AjustesApp()
        superficie = c.decodeTolerante(EstadoSuperficie.self, forKey: .superficie) ?? EstadoSuperficie()
        huerfanos = Array(sinDuplicados(
            c.decodeListaTolerante(
                String.self, forKey: .huerfanos)
                .filter { !$0.isEmpty })
            .prefix(10_000))
    }
}

/// Huella del último estado escrito bien, compartida entre
/// el hilo principal y la cola de guardado.
private final class CajaHuellaEstado: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var valor: String?
    var huella: String? {
        get {
            cerrojo.lock()
            defer { cerrojo.unlock() }
            return valor
        }
        set {
            cerrojo.lock()
            valor = newValue
            cerrojo.unlock()
        }
    }
}

/// Estado de la app.
@MainActor
final class Tienda: ObservableObject {
    /// La tienda viva de la app, si ya existe: el constructor y el
    /// arranque del juego la usan para sincronizar la biblioteca y
    /// guardar el estado sin que cada vista tenga que pasársela.
    private(set) static weak var compartida: Tienda?

    /// Catálogo completo de perfiles (Acerca de › Juegos).
    let catalogoCompleto: [JuegoCatalogo]
    /// Solo los juegos encontrados en la carpeta del jugador.
    @Published var biblioteca: [JuegoBiblioteca] = [] { didSet { guardarEstado() } }
    @Published var ajustes = AjustesApp() { didSet { guardarEstado() } }
    /// Editor táctil, usuarios/Miis, amiibo, partidas, mods/trucos y Local.
    @Published var superficie = EstadoSuperficie() { didSet { guardarEstado() } }
    /// Fotos de usuario elegidas por el jugador, en el contenedor.
    @Published var fotosUsuarios: [String: Data] = [:]
    /// Foto de fondo del editor táctil, en el contenedor.
    @Published var fotoFondoEditor: Data?
    @Published var clavesImportadas = false      // prod.keys propios
    @Published var firmwareImportado = false     // firmware propio
    @Published var escaneando = false
    @Published var errorEscaneo: String?
    /// Aviso no fatal del escaneo (subcarpetas ilegibles): el escaneo
    /// vale, pero esos juegos no aparecen y se dice por qué.
    @Published var avisoEscaneo: String?
    /// Huérfanos del último escaneo: ocultos tras su interruptor en
    /// la biblioteca, con sus ajustes intactos.
    @Published var idsHuerfanos: Set<String> = [] { didSet { guardarEstado() } }
    @Published var ultimoEscaneo: Date?
    /// Carátulas reales leídas de la carpeta, por title ID. Solo en memoria.
    @Published var caratulas: [String: Data] = [:]
    /// Carátulas elegidas a mano: ganan a las de la carpeta y sobreviven
    /// al reescaneo y al reinicio (archivos en el contenedor, no en el JSON).
    private var caratulasPropias: [String: Data] = [:]
    /// Aviso veraz para diálogos (errores de selector, etc.).
    /// Un segundo aviso con el primero aún en pantalla se
    /// añade debajo en vez de pisarlo: el de antes se
    /// perdía sin leerse (r87 nombrado; p. ej. el nombre
    /// rechazado al salir con otra alerta puesta). El
    /// mismo texto repetido no se duplica.
    @Published var aviso: String? {
        didSet {
            if let antes = oldValue, let nuevo = aviso,
               nuevo != antes, !antes.contains(nuevo),
               !nuevo.contains(antes) {
                aviso = antes + "\n\n" + nuevo
            }
        }
    }

    /// Setup en 4 pasos; se guarda en cada cambio para no volver a salir
    /// una vez completado o saltado, y para reanudar en el paso que iba.
    @Published var configuracion = ConfiguracionInicial() {
        didSet { guardarConfiguracion() }
    }

    private static let claveConfiguracion = "peanuts.configuracionInicial.v1"
    private var cargando = true
    private var tareaEscaneo: Task<Void, Never>?
    private var banderaEscaneo: BanderaCancelacionEscaneo?
    /// Generación del escaneo vivo: el cancelado no debe
    /// apagar «escaneando» del que lo sustituyó.
    private var generacionEscaneo = 0

    init() {
        catalogoCompleto = Catalogo.cargar()
        // Principal ausente o roto: manda el .bak, como
        // cargarEstado. Antes sin principal el .bak bueno
        // se ignoraba: principal roto cargaba el .bak y
        // se borraba, y al reabrir sin cambios se empezaba
        // de cero perdiendo claves/firmware/carpeta (r74).
        let datosConfig = UserDefaults.standard
            .data(forKey: Self.claveConfiguracion)
        if let datosConfig,
           !ValorJSON.anidamientoExcesivo(datosConfig),
           let guardada = try? JSONDecoder()
            .decode(ConfiguracionInicial.self, from: datosConfig) {
            configuracion = guardada
        } else if let copia = UserDefaults.standard
            .data(forKey: Self.claveConfiguracion + ".bak"),
                  !ValorJSON.anidamientoExcesivo(copia),
                  let guardada = try? JSONDecoder()
            .decode(ConfiguracionInicial.self, from: copia) {
            configuracion = guardada
            if let datosConfig {
                UserDefaults.standard.set(
                    datosConfig,
                    forKey: Self.claveConfiguracion + ".roto")
                UserDefaults.standard.removeObject(
                    forKey: Self.claveConfiguracion)
            }
        } else if let datosConfig {
            // JSON que no decodifica: se conserva como .roto en vez
            // de perderlo al guardar la configuración nueva.
            UserDefaults.standard.set(
                datosConfig,
                forKey: Self.claveConfiguracion + ".roto")
            UserDefaults.standard.removeObject(
                forKey: Self.claveConfiguracion)
        }
        clavesImportadas = configuracion.clavesImportadas
        firmwareImportado = configuracion.firmwareImportado
        if let estado = Self.cargarEstado() {
            // Ids repetidos romperían la identidad de las
            // tarjetas y los ajustes por juego.
            biblioteca = sinDuplicados(estado.biblioteca)
            // El catálogo guardado en cada entrada es una
            // foto de la versión que la escaneó: sin
            // refrescarlo, un juego ya en la biblioteca
            // seguía con el catálogo viejo (sin defecto de
            // fps/variante, plan de aspecto ni modos de
            // r23) hasta el próximo escaneo que lo
            // detectara — y un huérfano listo para jugar o
            // un escaneo con error, para siempre. Manda el
            // catálogo de esta versión; ajustes, archivos
            // y estado de la entrada no se tocan. Sin
            // catálogo en el bundle no se borra nada.
            if !catalogoCompleto.isEmpty {
                let porID = Dictionary(
                    catalogoCompleto.map { ($0.titleID, $0) },
                    uniquingKeysWith: { primero, _ in primero })
                for i in biblioteca.indices {
                    if let perfil = porID[biblioteca[i].id] {
                        biblioteca[i].catalogo = perfil
                        biblioteca[i].tienePerfil = true
                    } else if biblioteca[i].tienePerfil,
                              biblioteca[i].id.count == 16,
                              biblioteca[i].id.allSatisfy(
                                  { $0.isASCII && $0.isHexDigit }) {
                        // Su perfil ya no está en el catálogo
                        // de esta versión: sin esto seguía
                        // «con perfil» para siempre (un
                        // huérfano listo no se reescanea) con
                        // los datos de la foto vieja. Se
                        // conserva el nombre guardado; el
                        // próximo escaneo lo cruza de nuevo.
                        biblioteca[i].tienePerfil = false
                        if biblioteca[i].estado
                            == .versionNoProbada {
                            biblioteca[i].estado = .importado
                        }
                    }
                }
            }
            ajustes = estado.ajustes
            superficie = estado.superficie
            idsHuerfanos = Set(estado.huerfanos)
                .intersection(Set(biblioteca.map(\.id)))
        }
        // SetupSteps.needed: con juegos ya listados el
        // asistente no vuelve y queda hecho, salvo reapertura
        // manual desde Ajustes (r77).
        if !configuracion.completada,
           !configuracion.reabiertaManual,
           !biblioteca.isEmpty {
            configuracion.completada = true
        }
        caratulasPropias = Self.cargarCaratulasPropias()
        caratulas = caratulasPropias
        fotosUsuarios = Self.cargarFotosUsuarios()
        fotoFondoEditor = Self.cargarFotoFondoEditor()
        cargando = false
        Self.compartida = self
        if !LocalRed.idJugadorValido(superficie.local.idJugador) {
            // Tras cargando=false para que el ID generado se persista.
            // Era «PN-» + 8 hex: no es un PlayerId válido
            // (32 hex) y quedaba guardado como estado
            // falso hasta que Local lo regeneraba.
            superficie.local.idJugador = LocalRed.idJugadorNuevo()
        }
    }

    func indice(de juego: JuegoBiblioteca) -> Int? {
        biblioteca.firstIndex { $0.id == juego.id }
    }

    /// Quita un huérfano de la biblioteca a mano (el «Remove» del
    /// original): su entrada y sus ajustes se van; ningún archivo
    /// del jugador ni su partida guardada se toca. Si el juego
    /// reaparece en un escaneo, entra como nuevo.
    func quitarDeBiblioteca(id: String) {
        // En marcha no se quita nada (r27): antes la entrada
        // y sus ajustes/mods/copias se iban igual y solo se
        // declaraba el overlay; el proceso queda comprometido
        // con ese juego (un juego por proceso, juegoEnMarchaID
        // no se limpia) y el menú en vivo y TiempoJugado
        // quedaban sin su entrada. Sin distinguir mayúsculas:
        // en APFS «…abc» y «…ABC» son la misma carpeta.
        if let enMarcha = ArranqueJuego.juegoEnMarchaID,
           plegadoAPFS(enMarcha) == plegadoAPFS(id) {
            aviso = "Ese juego está preparado en este proceso: "
                + "no se ha quitado nada. Cierra Peanuts, ábrelo "
                + "de nuevo y quítalo entonces."
            return
        }
        // Construyendo de verdad tampoco: el constructor
        // sincronizaría su estado sobre una entrada que ya
        // no está y el pack quedaría huérfano sin declarar.
        // Un «construyendo» viejo sin trabajo vivo sí se
        // puede quitar (si no, el huérfano quedaba para
        // siempre tras un cierre a mitad de build).
        // La sonda es por juego y no por estado (r28): un
        // escaneo a mitad de «Construir todo» devolvía a
        // «Falta construir» a los encolados que no son el
        // actual (sincronizar solo restaura el actual) y
        // quitarlos pasaba con su trabajo vivo en la cola.
        let constructor = ConstructorJuego.compartido
        let nombreQuitar = biblioteca.first(where: { $0.id == id })?
            .catalogo.nombre ?? id
        if constructor.motivoSiYaEnCola(titleID: id,
                                       nombre: nombreQuitar) != nil
            || (biblioteca.first(where: { $0.id == id })?.estado
                    == .construyendo
                && (constructor.enMarcha
                    || constructor.esperandoPermiso
                    || constructor.enCola > 0)) {
            aviso = "Ese juego se está construyendo: no se ha "
                + "quitado nada. Espera a que termine la "
                + "construcción y quítalo entonces."
            return
        }
        // Lo que quedará en el iPhone se captura antes de
        // quitar registros: sin decirlo, el escenificado, el
        // kit y las copias quedaban huérfanos en silencio
        // (r25-datos) contra el «se quita con sus ajustes».
        let copiasRegistradas = superficie.copiasPartida
            .filter { $0.juegoID == id }.count
        // Solo el nombre que el feed/importar registra para
        // este juego («<id>-….pnk» o «<id>.pnk»): con
        // contains(id) un id corto o SINID declaraba el kit
        // de otro juego cuyo nombre lo contuviera.
        let kitRegistrado = ajustes.kitsImportados.contains {
            let nombre = URL(fileURLWithPath: $0)
                .lastPathComponent
            let nombreMayus = mayusculasASCII(nombre)
            let buscado = mayusculasASCII(id)
            return nombreMayus.hasSuffix(".PNK")
                && (nombreMayus == buscado + ".PNK"
                    || nombreMayus.hasPrefix(buscado + "-"))
        }
        let idSeguro = PartidasJuegoView.componenteSeguro(id)
        // Otra entrada que solo difiere en mayúsculas
        // comparte carpeta derivada en APFS: borrarla
        // dejaba a la otra sin escenificado/kit instalado.
        let comparteCarpeta = biblioteca.contains {
            $0.id != id && plegadoAPFS($0.id) == plegadoAPFS(id)
        }
        biblioteca.removeAll { $0.id == id }
        idsHuerfanos.remove(id)
        caratulas[id] = nil
        // Lo que el aviso promete («se quita con sus
        // ajustes»): sin esto, mods/trucos/copias/disposición/
        // asignaciones y la carátula propia resucitaban si el
        // juego reaparecía en un escaneo. La partida viva y
        // los archivos del jugador no se tocan.
        superficie.mods.removeAll { $0.juegoID == id }
        superficie.trucos.removeAll { $0.juegoID == id }
        var quedan: [String] = []
        // Carpetas derivadas que sí se borran: su
        // escenificado (root/mods-stage/<id>, root/cheats/<id>,
        // copia derivada de los mods/trucos quitados; la
        // limpieza de sincronizarMods solo corre para un juego
        // de la biblioteca) y el kit instalado
        // (kits-instalados/<id>, expansión regenerable del
        // .pnk o del feed). Con el juego en marcha no se
        // tocan: el motor lee el overlay por ruta. Sin seguir
        // enlaces ni salir de su carpeta: un id guardado con
        // «../» o una carpeta enlazada no borra nada ajeno.
        // Antes, en marcha o con id no seguro el bloque se
        // saltaba entero y en silencio; ahora lo que exista y
        // no se borre se declara en el aviso.
        func borrarDerivada(_ carpeta: URL?, ancestros: [URL],
                            que: String) {
            // Id no seguro: ni construir ni sondear la ruta
            // (antes fileExists miraba fuera de su carpeta
            // con «../» y la declaración dependía de lo que
            // hubiera allí). Se declara en condicional.
            guard idSeguro, let carpeta else {
                quedan.append(que + ", si lo había (su id "
                              + "guardado no es un componente "
                              + "de ruta seguro)")
                return
            }
            guard FileManager.default.fileExists(
                atPath: carpeta.path) else { return }
            if comparteCarpeta {
                quedan.append(que + " (otra entrada de la "
                              + "biblioteca comparte esa carpeta)")
            } else if ancestros.contains(where: {
                PartidasJuegoView.esEnlace($0)
            }) || (try? FileManager.default.removeItem(
                at: carpeta)) == nil {
                quedan.append(que)
            }
        }
        if let base = RutasJuego.base {
            for relativa in ["root/mods-stage", "root/cheats"] {
                let padre = base.appendingPathComponent(
                    relativa, isDirectory: true)
                let carpeta = idSeguro
                    ? padre.appendingPathComponent(
                        id, isDirectory: true) : nil
                borrarDerivada(
                    carpeta,
                    ancestros: [
                        carpeta ?? padre,
                        padre,
                        base.appendingPathComponent(
                            "root", isDirectory: true),
                        base,
                    ],
                    que: "su escenificado de mods/trucos en "
                        + "Application Support")
            }
        } else {
            // Sin carpeta de la app no se puede ni mirar.
            quedan.append("su escenificado de mods/trucos, si "
                          + "lo había (iOS no dio la carpeta de "
                          + "la app)")
        }
        if let soporte = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask).first {
            let instalados = soporte.appendingPathComponent(
                "kits-instalados", isDirectory: true)
            let carpeta = idSeguro
                ? instalados.appendingPathComponent(
                    id, isDirectory: true) : nil
            borrarDerivada(
                carpeta,
                ancestros: [carpeta ?? instalados, instalados,
                            soporte],
                que: "su kit instalado en kits-instalados")
        } else {
            quedan.append("su kit instalado en "
                          + "kits-instalados, si lo había (iOS "
                          + "no dio la carpeta de la app)")
        }
        if kitRegistrado {
            // El .pnk de kits/ no se borra: es un archivo
            // traído por el jugador y puede ser su única
            // copia en la app; queda registrado en
            // Importar y se reusará si el juego reaparece
            // (eso no es un ajuste, es su soporte).
            quedan.append("su kit .pnk registrado en "
                          + "Importar, que se reusará si el "
                          + "juego vuelve a aparecer")
        }
        // Las copias de partida: el registro se va con los
        // ajustes, pero los archivos de importadas/ son
        // partida del jugador y no se borran; quedan en
        // Archivos sin registro en la app, y se dice.
        let carpetaImportadas = idSeguro
            ? RutasJuego.visible?.appendingPathComponent(
                "importadas/\(id)", isDirectory: true)
            : nil
        if copiasRegistradas > 0
            || (carpetaImportadas.map {
                FileManager.default.fileExists(atPath: $0.path)
            } ?? false) {
            quedan.append("sus copias de partida en Archivos "
                          + "› Peanuts › importadas, ya sin "
                          + "registro en la app")
        }
        superficie.copiasPartida.removeAll { $0.juegoID == id }
        superficie.disposicionesPorJuego[id] = nil
        superficie.amiiboPorJuego[id] = nil
        superficie.usuarioPorJuego[id] = nil
        if caratulasPropias[id] != nil {
            caratulasPropias[id] = nil
            if let carpeta = Self.carpetaCaratulas {
                let nombreSeguro = Data(id.utf8).base64EncodedString()
                    .replacingOccurrences(of: "+", with: "-")
                    .replacingOccurrences(of: "/", with: "_")
                    .replacingOccurrences(of: "=", with: "")
                let archivo = carpeta.appendingPathComponent(
                    nombreSeguro + ".img")
                if FileManager.default.fileExists(atPath: archivo.path),
                   PartidasJuegoView.esEnlace(carpeta)
                       || !borrarSoloArchivo(archivo) {
                    // Sin decirlo, al reabrir la carátula
                    // propia resucitaba si el juego volvía
                    // a aparecer en un escaneo, contra lo
                    // que promete el aviso de quitar.
                    quedan.append("su carátula propia, que "
                                  + "seguirá si el juego vuelve "
                                  + "a aparecer")
                }
            } else {
                quedan.append("su carátula propia, que seguirá "
                              + "si el juego vuelve a aparecer")
            }
        }
        if !quedan.isEmpty {
            // Sin duplicados (mods-stage y cheats declaran
            // lo mismo) y en una sola frase.
            var vistos: Set<String> = []
            let lista = quedan.filter {
                vistos.insert($0).inserted
            }
            let texto = "El juego se quitó de la biblioteca "
                + "con sus ajustes. Queda en el iPhone: "
                + lista.joined(separator: "; ") + "."
            aviso = aviso.map { $0 + " " + texto } ?? texto
        }
        guardarEstadoAhora()
    }

    /// Enlace de escritura a los ajustes de un juego, persistido al cambiar.
    func ajustesDeJuego(id: String) -> Binding<AjustesJuego>? {
        guard biblioteca.contains(where: { $0.id == id }) else { return nil }
        // Por id en cada acceso: un reescaneo puede reordenar la biblioteca
        // con la página del juego abierta, y un índice guardado apuntaría
        // a otro juego.
        return Binding(
            get: { [weak self] in
                self?.biblioteca.first { $0.id == id }?.ajustes ?? AjustesJuego()
            },
            set: { [weak self] nuevo in
                guard let self,
                      let i = self.biblioteca.firstIndex(where: { $0.id == id })
                else { return }
                self.biblioteca[i].ajustes = nuevo
            })
    }

    // MARK: Persistencia

    /// Tope del JSON de estado: biblioteca y ajustes de
    /// verdad ocupan KiB; un archivo de gigas en el
    /// contenedor se cargaba entero (y se decodificaba)
    /// en cada arranque y en cada guardado, OOM en bucle.
    /// Si pasa, manda el .bak y el grande queda en .roto.
    private static let maxEstado = 64 << 20

    private static var urlEstado: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                                  in: .userDomainMask).first
        else { return nil }
        return base.appendingPathComponent("peanuts-estado.json")
    }

    private static func cargarEstado() -> EstadoGuardado? {
        guard let url = urlEstado else { return nil }
        let copia = url.appendingPathExtension("bak")
        if let datos = url.datosSiNoPasaDe(maxEstado),
           !ValorJSON.anidamientoExcesivo(datos),
           let estado = try? JSONDecoder().decode(EstadoGuardado.self, from: datos) {
            return estado
        }
        // Principal ausente o roto: el .bak de la escritura anterior
        // es mejor que empezar de cero y perder biblioteca y ajustes.
        if let datos = copia.datosSiNoPasaDe(maxEstado),
           !ValorJSON.anidamientoExcesivo(datos),
           let estado = try? JSONDecoder().decode(EstadoGuardado.self, from: datos) {
            if FileManager.default.fileExists(atPath: url.path) {
                // El roto se aparta ya: si se quedara, la próxima
                // escritura lo copiaría encima del .bak bueno.
                let roto = url.appendingPathExtension("roto")
                // Solo archivo: una carpeta «.roto» plantada
                // no se borra recursiva al arrancar (r55).
                borrarSoloArchivo(roto)
                try? FileManager.default.moveItem(at: url, to: roto)
            }
            return estado
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        // El JSON existe pero no decodifica: se renombra a .roto para
        // no perderlo cuando se guarde el estado nuevo encima.
        let roto = url.appendingPathExtension("roto")
        borrarSoloArchivo(roto)
        try? FileManager.default.moveItem(at: url, to: roto)
        return nil
    }

    private var tareaGuardado: Task<Void, Never>?

    private func guardarEstado() {
        guard !cargando else { return }
        // Pausa breve: mover un slider no debe escribir el JSON en cada tick.
        tareaGuardado?.cancel()
        tareaGuardado = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            self.escribirEstado()
        }
    }

    /// Escritura inmediata (al pasar a segundo plano): cancela la
    /// escritura en pausa y escribe ya.
    func guardarEstadoAhora() {
        guard !cargando else { return }
        tareaGuardado?.cancel()
        escribirEstado(sincrono: true)
    }

    /// Aviso de guardado fallido ya mostrado: no se repite en
    /// cada tick de un deslizador; se rearma al guardar bien.
    private var avisoGuardadoMostrado = false
    /// Huella del último estado que esta instancia escribió
    /// bien: si el archivo en disco es exactamente eso, ya se
    /// sabe que decodifica y no hay que decodificarlo entero
    /// (hasta 64 MiB) en cada guardado solo para copiarlo al
    /// .bak — en juego se guarda cada 15 s en el hilo
    /// principal. Si difiere (otro proceso, edición a mano),
    /// se decodifica como antes.
    private let ultimaEscrituraBuena = CajaHuellaEstado()
    /// Cola serie del guardado: codificar, hashear y
    /// escribir el estado (hasta 64 MiB) iba en el hilo
    /// principal — cada 15 s en juego y tras cada pausa de
    /// deslizador — y congelaba la interfaz con bibliotecas
    /// o listas grandes. La foto del estado se toma en el
    /// hilo principal; el trabajo pesado va aquí, en orden:
    /// una escritura vieja nunca pisa a una nueva, y
    /// guardarEstadoAhora espera en la misma cola.
    private let colaGuardado = DispatchQueue(
        label: "peanuts.guardado-estado")
    /// Generación del último guardado pedido: el aviso de
    /// uno asíncrono se entrega en el hilo principal y
    /// puede llegar después de que un guardado síncrono
    /// posterior ya haya ido bien (o al revés); sin esto
    /// salía un «no se pudieron guardar» rancio con el
    /// estado ya guardado, o un éxito viejo rearmaba el
    /// aviso tras un fallo nuevo.
    private var generacionGuardado = 0

    private nonisolated static func huellaEstado(
        _ datos: Data) -> String {
        SHA256.hash(data: datos)
            .map { String(format: "%02x", $0) }.joined()
    }

    private func escribirEstado(sincrono: Bool = false) {
        generacionGuardado += 1
        let generacion = generacionGuardado
        guard let url = Self.urlEstado else {
            avisarGuardadoFallido()
            return
        }
        let estado = EstadoGuardado(biblioteca: biblioteca,
                                    ajustes: ajustes,
                                    superficie: superficie,
                                    huerfanos: idsHuerfanos.sorted(by: antesUTF16))
        let caja = ultimaEscrituraBuena
        // nil = guardado bien; "" = fallo genérico; texto =
        // fallo con ese mensaje. Corre en colaGuardado.
        let trabajo: () -> String? = {
        guard let datos = try? JSONEncoder().encode(estado) else {
            return ""
        }
        // Lo que se escribe tiene que poder leerse: un
        // estado mayor que el tope de carga se guardaba
        // «bien» y al reabrir se rechazaba entero y se
        // volvía al .bak viejo. Se conserva el anterior
        // y se avisa, en vez de pisarlo con uno ilegible.
        guard datos.count <= Self.maxEstado else {
            return "Tus ajustes y tu biblioteca ocupan demasiado "
                + "para guardarlos de forma segura, así que se "
                + "conserva la última copia buena. Reduce el "
                + "texto o las listas enormes que hayas pegado; "
                + "lo que cambies ahora puede no estar al "
                + "reabrir la app."
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Copia .bak de lo anterior antes de escribir encima, solo
        // si lo anterior decodifica: un principal roto no debe pisar
        // el último .bak bueno.
        if let anteriores = url.datosSiNoPasaDe(Self.maxEstado),
           Self.huellaEstado(anteriores) == caja.huella
            || (!ValorJSON.anidamientoExcesivo(anteriores)
                && (try? JSONDecoder().decode(
                    EstadoGuardado.self,
                    from: anteriores)) != nil) {
            let copia = url.appendingPathExtension("bak")
            // Atómico sobre el .bak: borrarlo y copiar
            // después perdía la copia buena si la copia
            // fallaba a mitad.
            try? anteriores.write(to: copia, options: .atomic)
        }
        do {
            try datos.write(to: url, options: .atomic)
            caja.huella = Self.huellaEstado(datos)
            return nil
        } catch {
            // Sin esto la UI enseñaba ajustes «guardados» que
            // al reabrir no estaban (disco lleno, contenedor
            // de LiveContainer sin permiso…).
            return ""
        }
        }
        if sincrono {
            terminarGuardado(colaGuardado.sync(execute: trabajo))
        } else {
            colaGuardado.async { [weak self] in
                let mensaje = trabajo()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self,
                              generacion
                                  == self.generacionGuardado
                        else { return }
                        self.terminarGuardado(mensaje)
                    }
                }
            }
        }
    }

    private func terminarGuardado(_ mensaje: String?) {
        if let mensaje {
            avisarGuardadoFallido(
                mensaje.isEmpty ? nil : mensaje)
        } else {
            avisoGuardadoMostrado = false
        }
    }

    private func avisarGuardadoFallido(_ mensaje: String? = nil) {
        // Sin exigir aviso libre: con otro aviso en
        // pantalla el fallo de guardado se descartaba y
        // solo reintentaba en el siguiente fallo (r87);
        // ahora se añade debajo del que haya (r90).
        guard !avisoGuardadoMostrado else { return }
        avisoGuardadoMostrado = true
        aviso = mensaje ?? "No se pudieron guardar tus ajustes y tu biblioteca "
            + "en el iPhone. Comprueba que queda espacio libre; "
            + "lo que cambies ahora puede no estar al reabrir la app."
    }

    private func guardarConfiguracion() {
        if let datos = try? JSONEncoder().encode(configuracion) {
            // Copia .bak de la anterior solo si decodifica:
            // un principal roto en marcha pisaba el .bak
            // bueno al primer cambio (r74).
            if let anterior = UserDefaults.standard
                .data(forKey: Self.claveConfiguracion),
               !ValorJSON.anidamientoExcesivo(anterior),
               (try? JSONDecoder().decode(
                   ConfiguracionInicial.self,
                   from: anterior)) != nil {
                UserDefaults.standard.set(
                    anterior, forKey: Self.claveConfiguracion + ".bak")
            }
            UserDefaults.standard.set(datos, forKey: Self.claveConfiguracion)
        }
        clavesImportadas = configuracion.clavesImportadas
        firmwareImportado = configuracion.firmwareImportado
    }

    // MARK: Arranque y constructor

    /// El juego arrancó de verdad: ultimoJugado = ahora y estado a
    /// disco ya (el proceso puede no volver a la biblioteca).
    func registrarArranque(juegoID: String) {
        if let i = biblioteca.firstIndex(where: { $0.id == juegoID }) {
            biblioteca[i].ultimoJugado = Date()
        }
        guardarEstadoAhora()
    }

    /// Refleja el estado del constructor en la biblioteca: listo
    /// solo si el pack está de verdad en Documents (pack.tsv +
    /// main.patched.bin) o el constructor dice listo; en marcha o
    /// en cola = construyendo; error/cancelado vuelven a falta
    /// construir salvo que el pack ya esté. Sin cambios no se toca
    /// la biblioteca (el sondeo del constructor llama cada 500 ms).
    func sincronizarEstadoConstructor(titleID: String,
                                      estado: ConstructorJuego.Estado) {
        guard let i = biblioteca.firstIndex(where: { $0.id == titleID })
        else { return }
        let packListo = RutasJuego.packListo(titleID: titleID)
        let nuevo: EstadoJuego?
        switch estado {
        case .listo:
            nuevo = .listo
        case .enMarcha, .enCola, .esperandoPermisoKit:
            nuevo = .construyendo
        case .error:
            nuevo = packListo ? .listo : .error
        case .cancelado:
            nuevo = packListo ? .listo : .importado
        case .sinTrabajo, .noEnlazado:
            nuevo = packListo ? .listo : nil
        }
        if let nuevo, biblioteca[i].estado != nuevo {
            biblioteca[i].estado = nuevo
        }
    }

    /// La partida viva de una entrada SINID retirada pasa
    /// al title ID: antes solo pasaban mods/trucos/copias
    /// registrados y la viva (base antigua, por usuario y
    /// de dispositivo) quedaba en saves/SINID-…, invisible
    /// para el juego ya identificado. Solo patrones
    /// conocidos, sin enlaces y solo si el destino no
    /// existe: si ya hay partida del title ID no se mezcla
    /// ni se pisa nada, la vieja queda donde estaba.
    /// false si el listado de saves/ se truncó y alguna
    /// partida por usuario pudo quedar sin mover.
    @discardableResult
    private static func moverPartidasRetirado(
        de retirado: String, a titleID: String) -> Bool {
        guard PartidasJuegoView.componenteSeguro(retirado),
              PartidasJuegoView.componenteSeguro(titleID),
              let visible = RutasJuego.visible,
              !PartidasJuegoView.esEnlace(visible)
        else { return true }
        let fm = FileManager.default
        func mover(_ origen: URL, _ destino: URL) {
            guard !PartidasJuegoView.esEnlace(origen),
                  !PartidasJuegoView.esEnlace(
                      origen.deletingLastPathComponent()),
                  fm.fileExists(atPath: origen.path),
                  !fm.fileExists(atPath: destino.path),
                  !PartidasJuegoView.esEnlace(destino),
                  !PartidasJuegoView.esEnlace(
                      destino.deletingLastPathComponent())
            else { return }
            try? fm.createDirectory(
                at: destino.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try? fm.moveItem(at: origen, to: destino)
        }
        let saves = visible.appendingPathComponent(
            "saves", isDirectory: true)
        mover(saves.appendingPathComponent(retirado),
              saves.appendingPathComponent(titleID))
        mover(saves.appendingPathComponent(retirado + "_device"),
              saves.appendingPathComponent(titleID + "_device"))
        var completo = true
        if let listado = hijosSuperficiales(
            saves, maximo: 100_000) {
            completo = !listado.truncado
            let prefijo = retirado + "_user_"
            for hijo in listado.hijos {
                let nombre = hijo.lastPathComponent
                var resto: String?
                if nombre.hasPrefix(prefijo) {
                    resto = String(nombre.dropFirst(prefijo.count))
                }
                guard var resto else { continue }
                var marca = ""
                if resto.hasSuffix(".migracion-ok") {
                    marca = ".migracion-ok"
                    resto = String(resto.dropLast(marca.count))
                }
                guard resto.count == 32,
                      resto.allSatisfy({ $0.isASCII && $0.isHexDigit })
                else { continue }
                // El uid va en minúsculas, como lo crea
                // RutasJuego.saves: en APFS sensible a
                // mayúsculas la carpeta movida con el hex
                // en mayúsculas no era la que se juega.
                mover(hijo, saves.appendingPathComponent(
                    titleID + "_user_" + resto.lowercased()
                        + marca))
            }
        }
        let importadas = visible.appendingPathComponent(
            "importadas", isDirectory: true)
        mover(importadas.appendingPathComponent(retirado),
              importadas.appendingPathComponent(titleID))
        return completo
    }

    // MARK: Carátulas propias

    private static var carpetaCaratulas: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("caratulas", isDirectory: true)
    }

    private static func cargarCaratulasPropias() -> [String: Data] {
        // caratulas/ como enlace (residual r27): leer,
        // guardar o borrar a través de él tocaba la
        // carpeta apuntada; como kits/ y packs/, no se
        // sigue. Sin carátulas precargadas hasta que sea
        // una carpeta de verdad.
        guard let carpeta = carpetaCaratulas,
              !PartidasJuegoView.esEnlace(carpeta),
              let archivos = hijosSuperficiales(
                  carpeta, maximo: 10_000)?.hijos
        else { return [:] }
        var resultado: [String: Data] = [:]
        var total = 0
        // Presupuesto total: cada una ya tenía tope (5 MiB),
        // pero miles de archivos se cargaban enteros en
        // memoria en cada arranque. Lo que no cabe no se
        // precarga; el archivo no se toca. Orden
        // UTF-16 como el escaneo (r68): con «<» un
        // nombre fuera del BMP ganaba el presupuesto
        // a otro en U+E000–U+FFFF, al revés que allí.
        for archivo in archivos.sorted(by: {
            antesUTF16($0.lastPathComponent,
                           $1.lastPathComponent)
        }) where archivo.pathExtension == "img"
            && !PartidasJuegoView.esEnlace(archivo) {
            guard total < 64 << 20, resultado.count < 10_000
            else { break }
            let codificado = archivo.deletingPathExtension().lastPathComponent
            if let id = idDesdeNombreBase64(codificado),
               let datos = archivo.datosSiNoPasaDe(
                   min(5 * 1024 * 1024, (64 << 20) - total)) {
                resultado[id] = datos
                total += datos.count
            }
        }
        return resultado
    }

    @discardableResult
    func guardarCaratulaPropia(id: String, datos: Data) -> Bool {
        // Memoria solo tras verificar disco: si la escritura
        // falla, la carátula anterior sigue siendo la que se
        // ve y la que hay al reabrir, sin estado fingido.
        guard let carpeta = Self.carpetaCaratulas,
              !PartidasJuegoView.esEnlace(carpeta)
        else { return false }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        guard !PartidasJuegoView.esEnlace(carpeta)
        else { return false }
        // Nombre de archivo = id en base64 seguro para URL, reversible
        // también para juegos sin title ID (su id lleva el nombre).
        let nombreSeguro = Data(id.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let archivo = carpeta.appendingPathComponent(
            nombreSeguro + ".img")
        do {
            try datos.write(to: archivo, options: .atomic)
            guard archivo.datosSiNoPasaDe(datos.count) == datos
            else { return false }
            caratulasPropias[id] = datos
            caratulas[id] = datos
            return true
        } catch { return false }
    }

    /// ¿Hay carátula elegida a mano para este juego?
    /// La de la carpeta también vive en `caratulas`,
    /// así que la pantalla no puede distinguirlas.
    func tieneCaratulaPropia(id: String) -> Bool {
        caratulasPropias[id] != nil
    }

    /// Quita la carátula propia (r93): elegirla era de
    /// ida sin vuelta y una equivocada tapaba para
    /// siempre la de la carpeta. Disco primero y
    /// verificado, como al guardar: si el archivo no
    /// se va, la memoria no finge que se fue.
    @discardableResult
    func borrarCaratulaPropia(id: String) -> Bool {
        guard caratulasPropias[id] != nil else { return true }
        guard let carpeta = Self.carpetaCaratulas,
              !PartidasJuegoView.esEnlace(carpeta)
        else { return false }
        let nombreSeguro = Data(id.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let archivo = carpeta.appendingPathComponent(
            nombreSeguro + ".img")
        guard borrarSoloArchivo(archivo) else { return false }
        caratulasPropias[id] = nil
        caratulas[id] = nil
        return true
    }

    // MARK: Fotos de usuario

    private static var carpetaFotos: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("fotos-usuarios", isDirectory: true)
    }

    private static func cargarFotosUsuarios() -> [String: Data] {
        // fotos-usuarios/ como enlace: igual que
        // caratulas/, no se lee a través de él (r28).
        guard let carpeta = carpetaFotos,
              !PartidasJuegoView.esEnlace(carpeta),
              let archivos = hijosSuperficiales(
                  carpeta, maximo: 10_000)?.hijos
        else { return [:] }
        var resultado: [String: Data] = [:]
        var total = 0
        for archivo in archivos.sorted(by: {
            antesUTF16($0.lastPathComponent,
                           $1.lastPathComponent)
        }) where archivo.pathExtension == "img"
            && !PartidasJuegoView.esEnlace(archivo) {
            guard total < 64 << 20, resultado.count < 10_000
            else { break }
            // Nombre nuevo: «b64-<id en base64 seguro>» (un id
            // con «../» no sale de la carpeta). El nombre viejo
            // tal cual se sigue leyendo como clave.
            let nombre = archivo.deletingPathExtension()
                .lastPathComponent
            var clave = nombre
            if nombre.hasPrefix("b64-") {
                // No canónico: no es la foto de nadie y
                // no carga como clave falsa (r53).
                guard let id = idDesdeNombreBase64(
                    String(nombre.dropFirst(4)))
                else { continue }
                clave = id
            }
            if clave != "fondo-editor",
               let datos = archivo.datosSiNoPasaDe(
                   min(5 * 1024 * 1024, (64 << 20) - total)) {
                resultado[clave] = datos
                total += datos.count
            }
        }
        return resultado
    }

    /// Nombre de archivo de una foto: el id en base64 seguro,
    /// como las carátulas. Antes el id iba tal cual a la ruta
    /// y un id guardado con «../» escribía fuera de la carpeta.
    private static func archivoFoto(id: String) -> URL? {
        guard let carpeta = carpetaFotos else { return nil }
        let nombreSeguro = "b64-" + Data(id.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return carpeta.appendingPathComponent(nombreSeguro + ".img")
    }

    /// Guarda y verifica byte a byte; false = no quedó en
    /// disco (quien llama no marca tieneFoto).
    @discardableResult
    func guardarFotoUsuario(id: String, datos: Data) -> Bool {
        // Memoria solo tras verificar disco (ver carátula):
        // un fallo no pisa en pantalla la foto anterior.
        guard let archivo = Self.archivoFoto(id: id),
              !PartidasJuegoView.esEnlace(
                  archivo.deletingLastPathComponent())
        else {
            return false
        }
        try? FileManager.default.createDirectory(
            at: archivo.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        guard !PartidasJuegoView.esEnlace(
            archivo.deletingLastPathComponent())
        else { return false }
        // La foto vieja con el nombre tal cual se quita
        // antes y verificando: con try? tras escribir, si
        // quedaba en disco al reabrir competía con la
        // nueva en cargarFotosUsuarios y podía resucitar
        // la anterior según el orden de nombres.
        if let carpeta = Self.carpetaFotos,
           rutaRelativaSegura(id + ".img") == id + ".img" {
            let vieja = carpeta.appendingPathComponent(id + ".img")
            if FileManager.default.fileExists(atPath: vieja.path),
               !borrarSoloArchivo(vieja) {
                return false
            }
        }
        do {
            try datos.write(to: archivo, options: .atomic)
        } catch { return false }
        guard archivo.datosSiNoPasaDe(datos.count) == datos
        else { return false }
        fotosUsuarios[id] = datos
        return true
    }

    private static func cargarFotoFondoEditor() -> Data? {
        guard let carpeta = carpetaFotos,
              !PartidasJuegoView.esEnlace(carpeta),
              !PartidasJuegoView.esEnlace(
                  carpeta.appendingPathComponent(
                      "fondo-editor.img"))
        else { return nil }
        // Mismo tope que al elegirla: un archivo enorme en el
        // contenedor no debe tumbar cada arranque por memoria.
        return carpeta.appendingPathComponent("fondo-editor.img")
            .datosSiNoPasaDe(5 * 1024 * 1024)
    }

    @discardableResult
    func guardarFotoFondoEditor(datos: Data) -> Bool {
        guard let carpeta = Self.carpetaFotos,
              !PartidasJuegoView.esEnlace(carpeta)
        else { return false }
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        guard !PartidasJuegoView.esEnlace(carpeta)
        else { return false }
        let archivo = carpeta.appendingPathComponent(
            "fondo-editor.img")
        do {
            try datos.write(to: archivo, options: .atomic)
            guard archivo.datosSiNoPasaDe(datos.count) == datos
            else { return false }
            fotoFondoEditor = datos
            return true
        } catch { return false }
    }

    /// Borra la foto de memoria y de disco; false si en
    /// disco sigue (quien marca «sin foto» no debe
    /// fingirlo: al reabrir, cargarFotosUsuarios la
    /// resucitaba en el avatar aunque tieneFoto dijera
    /// que no).
    @discardableResult
    func borrarFotoUsuario(id: String) -> Bool {
        // Con fotos-usuarios/ enlazada no se borra a
        // través del enlace ni se finge el borrado.
        if let carpeta = Self.carpetaFotos,
           PartidasJuegoView.esEnlace(carpeta) {
            return false
        }
        var rutas: [URL] = []
        if let archivo = Self.archivoFoto(id: id) {
            rutas.append(archivo)
        }
        // Y la vieja con el nombre tal cual, si era un nombre
        // seguro (sin salir de la carpeta).
        if let carpeta = Self.carpetaFotos,
           rutaRelativaSegura(id + ".img") == id + ".img" {
            rutas.append(carpeta.appendingPathComponent(id + ".img"))
        }
        for ruta in rutas
        where FileManager.default.fileExists(atPath: ruta.path) {
            guard borrarSoloArchivo(ruta)
            else { return false }
        }
        fotosUsuarios[id] = nil
        return true
    }

    // MARK: Bookmarks (acceso a archivos en iOS)

    /// Bookmark con alcance de seguridad para un archivo/carpeta elegido en
    /// el selector de iOS; es la vía equivalente al acceso a archivos de Android.
    func bookmark(de url: URL) -> Data? {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        return try? url.bookmarkData(options: .minimalBookmark,
                                     includingResourceValuesForKeys: nil,
                                     relativeTo: nil)
    }

    /// Carpeta de juegos con el acceso de seguridad abierto, para
    /// lanzar: el host lee el .nup construido durante todo el proceso
    /// (un juego por proceso), así que el acceso no se cierra.
    func urlCarpetaJuegosParaJugar() -> URL? {
        guard let marca = configuracion.bookmarkCarpetaJuegos,
              let (carpeta, caducado) = resolver(marca) else { return nil }
        if caducado, let nueva = bookmark(de: carpeta) {
            configuracion.bookmarkCarpetaJuegos = nueva
        }
        _ = carpeta.startAccessingSecurityScopedResource()
        return carpeta
    }

    /// Resuelve un bookmark guardado. Devuelve la URL y si hay que refrescarlo.
    private func resolver(_ datos: Data) -> (url: URL, caducado: Bool)? {
        var caducado = false
        guard let url = try? URL(resolvingBookmarkData: datos,
                                 options: [.withoutUI],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &caducado)
        else { return nil }
        return (url, caducado)
    }

    // MARK: Configuración inicial

    func confirmarAccesoArchivos() {
        configuracion.accesoConfirmado = true
        avanzarPaso()
    }

    func registrarClaves(_ url: URL) {
        // Como el original: un archivo que no es un prod.keys se
        // rechaza y no cambia nada («Not a prod.keys»).
        guard Self.esProdKeys(url) else {
            aviso = "No es un prod.keys. Nada ha cambiado."
            return
        }
        guard let marca = bookmark(de: url) else {
            aviso = "iOS no dejó recordar ese archivo de claves. Elígelo de nuevo."
            return
        }
        configuracion.bookmarkClaves = marca
        configuracion.nombreClaves = textoSeguroAcotado(
            url.lastPathComponent, maximo: 512)
        avanzarPaso()
    }

    func registrarFirmware(_ url: URL) {
        guard Self.esFirmware(url) else {
            aviso = "No se ha leído. Elige el firmware de tu propia consola, la misma versión que tus claves."
            return
        }
        guard let marca = bookmark(de: url) else {
            aviso = "iOS no dejó recordar ese firmware. Elígelo de nuevo."
            return
        }
        configuracion.bookmarkFirmware = marca
        configuracion.nombreFirmware = textoSeguroAcotado(
            url.lastPathComponent, maximo: 512)
        avanzarPaso()
    }

    func registrarCarpetaJuegos(_ url: URL) {
        guard let marca = bookmark(de: url) else {
            aviso = "iOS no dejó recordar esa carpeta. Elígela de nuevo."
            return
        }
        configuracion.bookmarkCarpetaJuegos = marca
        configuracion.nombreCarpetaJuegos = textoSeguroAcotado(
            url.lastPathComponent, maximo: 512)
        // Del paso 4 se sigue al 5 (buscar kits), como el original;
        // desde Ajustes/Importar solo se guarda y se escanea.
        if !configuracion.completada && configuracion.pasoActual == 4 {
            avanzarPaso()
        }
        escanear()
    }

    /// «Más tarde» del original: solo claves y firmware se pueden
    /// dejar; harán falta antes de la primera construcción. El acceso
    /// y la carpeta de juegos no se saltan.
    func avanzarPaso() {
        if configuracion.pasoActual >= 5 {
            completarConfiguracion()
        } else {
            configuracion.pasoActual += 1
        }
    }

    func retrocederPaso() {
        configuracion.pasoActual = max(1, configuracion.pasoActual - 1)
    }

    func completarConfiguracion() {
        // Sin carpeta de juegos el setup no termina (canFinish).
        guard configuracion.carpetaElegida else {
            configuracion.pasoActual = 4
            return
        }
        configuracion.completada = true
        configuracion.reabiertaManual = false
    }

    /// Un prod.keys de verdad: líneas «clave = hex» con las claves
    /// maestras. Solo se mira la forma; las claves nunca salen.
    private static func esProdKeys(_ url: URL) -> Bool {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        // Por trozos con tope: mapeado y luego convertido
        // a String entero, un archivo de gigas elegido por
        // error tumbaba el asistente antes del rechazo.
        guard let datos = url.datosSiNoPasaDe(1 << 20),
              let texto = String(data: datos, encoding: .utf8)
        else { return false }
        let minusculas = texto.lowercased()
        return minusculas.contains("master_key")
            || minusculas.contains("titlekek")
            || minusculas.contains("key_area_key")
    }

    /// Firmware: un .zip, o una carpeta con archivos .nca dentro.
    /// Leer sus fuentes de verdad es del importador, con las claves.
    private static func esFirmware(_ url: URL) -> Bool {
        if url.pathExtension.lowercased() == "zip" { return true }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let contenido = hijosSuperficiales(
            url, maximo: 4096)?.hijos else { return false }
        return contenido.contains {
            $0.lastPathComponent.lowercased().hasSuffix(".nca")
        }
    }

    /// Volver a abrir el asistente desde Ajustes/Importar sin perder lo elegido.
    func reabrirConfiguracion() {
        // Abrirlo cambia la raíz entera (TabView ->
        // asistente) y destruye las dos instancias de
        // Ajustes: con un kit bajando, el segundo sí de
        // uno sin firmar caía en el estado destruido,
        // «esperandoSi» quedaba encendido en el trabajo
        // compartido y ningún kit se podía bajar hasta
        // reabrir la app, con los botones apagados sin
        // motivo en pantalla (r97). Buscar kits no
        // bloquea: deja instantánea guardada (r95).
        let trabajoKits = TrabajoKitsUI.compartido
        guard trabajoKits.instalando == nil,
              !trabajoKits.esperandoSi else {
            aviso = "Un kit se está descargando o espera "
                + "tu sí en Ajustes. Termina eso antes de "
                + "abrir la configuración inicial, o ese sí "
                + "se perdería."
            return
        }
        configuracion.completada = false
        configuracion.reabiertaManual = true
        configuracion.pasoActual = 1
    }

    // MARK: Escaneo de la carpeta de juegos

    func escanearSiHaceFalta() {
        guard configuracion.completada, configuracion.carpetaElegida,
              ultimoEscaneo == nil, !escaneando else { return }
        escanear()
    }

    /// Reescanea la carpeta elegida y cruza lo encontrado con el catálogo.
    /// Conserva ajustes, tiempo jugado y fecha de añadido de cada juego.
    func escanear() {
        guard let marca = configuracion.bookmarkCarpetaJuegos else {
            errorEscaneo = nil
            return
        }
        tareaEscaneo?.cancel()
        banderaEscaneo?.cancelar()
        let bandera = BanderaCancelacionEscaneo()
        banderaEscaneo = bandera
        generacionEscaneo += 1
        let generacion = generacionEscaneo
        escaneando = true
        errorEscaneo = nil
        avisoEscaneo = nil
        tareaEscaneo = Task { [weak self] in
            guard let self else { return }
            // Un escaneo sustituido antes de arrancar su
            // tarea no toca nada: refrescaba el bookmark
            // caducado de la carpeta vieja encima del de la
            // carpeta recién elegida (nombre nuevo, marca
            // vieja) y el siguiente escaneo volvía a ella.
            guard !Task.isCancelled,
                  generacion == self.generacionEscaneo else { return }
            guard let (carpeta, caducado) = self.resolver(marca) else {
                if generacion == self.generacionEscaneo {
                    self.escaneando = false
                    self.errorEscaneo = "La carpeta de juegos ya no se puede abrir. "
                        + "Vuelve a elegirla en Importar."
                }
                return
            }
            if caducado, let nueva = self.bookmark(de: carpeta) {
                self.configuracion.bookmarkCarpetaJuegos = nueva
            }
            let trabajo = await Task.detached(priority: .userInitiated) {
                let accediendo = carpeta.startAccessingSecurityScopedResource()
                defer { if accediendo { carpeta.stopAccessingSecurityScopedResource() } }
                let resultado = EscaneoBiblioteca.escanear(
                    carpeta: carpeta,
                    cancelado: { bandera.cancelada })
                // Lo que el escaneo no dice: subcarpetas que no se
                // pudieron leer (sus juegos faltarían sin explicación)
                // y juegos con title ID 04… (programa 1 de una edición
                // Switch 2), que su regex de title ID —solo 01…— deja
                // como «sin ID». Se recogen aquí y se funden al aplicar.
                let extra = Self.revisarCarpeta(
                    carpeta, cancelado: { bandera.cancelada })
                return (resultado, extra.ilegibles, extra.detectados04)
            }.value
            let (resultado, ilegibles, detectados04) = trabajo
            guard !Task.isCancelled,
                  generacion == self.generacionEscaneo else { return }
            if let errorRaiz = resultado.errorRaiz {
                // Raíz ilegible: no se aplica nada ni se da el
                // escaneo por hecho; la biblioteca queda como estaba.
                self.errorEscaneo = errorRaiz
                self.escaneando = false
                return
            }
            self.aplicar(resultado, detectados04: detectados04)
            if resultado.truncado {
                self.avisoEscaneo = "Tu carpeta tiene más juegos "
                    + "o archivos de los que la biblioteca admite "
                    + "(10.000 juegos, 4.096 archivos por juego), "
                    + "o juegos a más de 6 carpetas de "
                    + "profundidad: se han aplicado los primeros "
                    + "y el resto no aparece. Elige una carpeta "
                    + "más concreta o acerca esos juegos."
            }
            if !ilegibles.isEmpty {
                let nombres = ilegibles.prefix(3)
                    .map { "«\($0)»" }.joined(separator: ", ")
                let resto = ilegibles.count > 3
                    ? " y \(ilegibles.count - 3) más" : ""
                self.avisoEscaneo = (self.avisoEscaneo
                    .map { $0 + " " } ?? "")
                    + "No se pudieron leer "
                    + "\(ilegibles.count) subcarpeta"
                    + (ilegibles.count == 1 ? "" : "s")
                    + " de tu carpeta de juegos (\(nombres)\(resto)): "
                    + "los juegos que haya dentro no aparecen, y los que "
                    + "ya estaban quedan ocultos como no encontrados. "
                    + "Revisa los permisos de esas carpetas o vuelve a "
                    + "elegir la carpeta en Importar."
            }
            self.escaneando = false
            self.ultimoEscaneo = Date()
        }
    }

    private func aplicar(_ resultado: EscaneoBiblioteca.Resultado,
                         detectados04: [Detectado04] = []) {
        // Defensa en profundidad: con error de raíz no se toca nada.
        guard resultado.errorRaiz == nil else {
            errorEscaneo = resultado.errorRaiz
            return
        }
        let anteriores = Dictionary(biblioteca.map { ($0.id, $0) },
                                    uniquingKeysWith: { primero, _ in primero })
        let catalogoPorID = Dictionary(catalogoCompleto.map { ($0.titleID, $0) },
                                       uniquingKeysWith: { primero, _ in primero })
        var nuevasCaratulas: [String: Data] = [:]
        var nueva: [JuegoBiblioteca] = []
        var indiceNueva: [String: Int] = [:]
        var idsSinIDUsados: Set<String> = []

        // Orden de archivos de una entrada: base primero
        // (la de versión con perfil antes que otra copia
        // del mismo juego sin probar: archivoBase y la
        // versión detectada salen del primero, y con dos
        // bases el orden de escaneo mandaba construir la
        // no probada y marcar «versión no probada»
        // teniendo la buena al lado), carpeta, construido,
        // actualización (la más nueva primero), DLC y el
        // resto; empates por ruta, estable entre escaneos.
        func ordenArchivos(_ archivos: [ArchivoJuego],
                           perfil: JuegoCatalogo?)
            -> [ArchivoJuego] {
            func rango(_ tipo: TipoArchivoJuego) -> Int {
                switch tipo {
                case .base: return 0
                case .carpeta: return 1
                case .construido: return 2
                case .actualizacion: return 3
                case .dlc: return 4
                case .desconocido: return 5
                }
            }
            func probada(_ archivo: ArchivoJuego) -> Bool {
                guard let perfil,
                      let version = archivo.versionDetectada
                else { return false }
                return perfil.versionConPerfil(version)
            }
            func partesVersion(_ version: String?) -> [Int] {
                (version ?? "").split(separator: ".")
                    .map { Int($0) ?? 0 }
            }
            return archivos.sorted { a, b in
                if rango(a.tipo) != rango(b.tipo) {
                    return rango(a.tipo) < rango(b.tipo)
                }
                if a.tipo == .base || a.tipo == .carpeta,
                   probada(a) != probada(b) {
                    return probada(a)
                }
                if a.tipo == .actualizacion {
                    // Por número de build del perfil si
                    // lo nombra: [v65536] quedaba por
                    // encima de [v2.0.0] (327680) y se
                    // construía la vieja (r71). La que el
                    // perfil conoce manda sobre la que no.
                    let na = perfil?.numeroDeVersion(
                        a.versionDetectada)
                    let nb = perfil?.numeroDeVersion(
                        b.versionDetectada)
                    if na != nb {
                        return (na ?? -1) > (nb ?? -1)
                    }
                    if na == nil {
                        let va = partesVersion(a.versionDetectada)
                        let vb = partesVersion(b.versionDetectada)
                        if va != vb {
                            return va.lexicographicallyPrecedes(vb)
                                == false
                        }
                    }
                }
                // UTF-16 como el escaneo: el «<» de Swift
                // reordenaba un nombre fuera del BMP tras
                // uno en U+E000–U+FFFF (r58).
                return antesUTF16(a.rutaRelativa, b.rutaRelativa)
            }
        }

        for detectado in resultado.detectados {
            // Cruce con el catálogo: exacto, o base de actualización/DLC.
            var perfil: JuegoCatalogo? = nil
            if let id = detectado.titleID {
                perfil = catalogoPorID[id]
                    ?? catalogoPorID[EscaneoBiblioteca.titleIDBase(id)]
            }
            // Sin ID, el id interno era solo el nombre
            // visible: dos copias sin ID con el mismo
            // nombre en carpetas distintas (o «Juego.nsp»/
            // «juego.nsp», que el escaneo ya separa en
            // APFS) se fundían aquí en una entrada con los
            // archivos y ajustes de ambas. La primera
            // conserva el id de siempre (su pack y su
            // partida siguen donde estaban); las siguientes
            // se desambiguan por la ruta de su primer
            // archivo, estable entre escaneos.
            var titleID = perfil?.titleID ?? detectado.titleID
                ?? "SINID-\(detectado.nombreVisible)"
            if perfil == nil, detectado.titleID == nil {
                // Identidad por ruta antes que por nombre:
                // si la primera copia sin ID desaparece, la
                // segunda (con su id desambiguado) heredaba
                // el id pelado y con él los ajustes, el
                // pack y la partida de la primera, y su
                // entrada de verdad quedaba huérfana oculta.
                // Y renombrar el archivo cambiaba el id y
                // perdía ajustes/tiempo. Si una entrada
                // SINID anterior ya tenía estos archivos,
                // es la misma copia: conserva su id.
                let rutasDetectado = Set(
                    detectado.archivos.map(\.rutaRelativa))
                let mismaCopia = anteriores.values
                    .filter {
                        $0.id.hasPrefix("SINID-")
                            && !idsSinIDUsados.contains($0.id)
                            && $0.archivos.contains(where: {
                                rutasDetectado.contains(
                                    $0.rutaRelativa)
                            })
                    }
                    .sorted {
                        let a = $0.archivos.filter {
                            rutasDetectado.contains(
                                $0.rutaRelativa)
                        }.count
                        let b = $1.archivos.filter {
                            rutasDetectado.contains(
                                $0.rutaRelativa)
                        }.count
                        return a != b ? a > b : antesUTF16($0.id, $1.id)
                    }
                    .first
                if let mismaCopia {
                    titleID = mismaCopia.id
                } else if idsSinIDUsados.contains(titleID) {
                    let ruta = detectado.archivos.first?
                        .rutaRelativa ?? detectado.nombreVisible
                    let huella = SHA256.hash(
                        data: Data(ruta.utf8))
                        .prefix(6)
                        .map { String(format: "%02x", $0) }
                        .joined()
                    titleID += "-\(huella)"
                    var extra = 2
                    while idsSinIDUsados.contains(titleID) {
                        titleID += "-\(extra)"
                        extra += 1
                    }
                }
                idsSinIDUsados.insert(titleID)
            }
            let catalogo = perfil ?? JuegoCatalogo(
                titleID: titleID, nombre: detectado.nombreVisible, versiones: [])
            var juego = anteriores[titleID] ?? JuegoBiblioteca(catalogo: catalogo)
            // firstSeen del original: juego nuevo (o
            // entrada sin fecha) toma la fecha de su
            // archivo si es pasada, si no hoy; importar
            // una carpeta vieja marcaba todo «Nuevo»
            // (r71).
            if anteriores[titleID] == nil
                || juego.fechaAnadido == .distantPast {
                let ahora = Date()
                if let fecha = detectado.fechaArchivo,
                   fecha.timeIntervalSince1970 > 0,
                   fecha <= ahora {
                    juego.fechaAnadido = fecha
                } else {
                    juego.fechaAnadido = ahora
                }
            }
            juego.catalogo = catalogo
            juego.tienePerfil = perfil != nil
            juego.archivos = ordenArchivos(detectado.archivos,
                                           perfil: perfil)
            juego.rutaCaratulaRelativa = detectado.rutaCaratulaRelativa
            // Versión detectada: la del base; si no hay
            // base, la de la actualización, y solo al
            // final la de un DLC (la primera en orden de
            // escaneo podía ser la de un DLC y marcaba
            // «versión no probada» un juego con perfil).
            // Los archivos ya vienen en ordenArchivos: con
            // dos bases manda la de versión con perfil.
            func versionDe(_ archivos: [ArchivoJuego])
                -> String? {
                for tipo in [TipoArchivoJuego.base, .carpeta,
                             .actualizacion, .construido] {
                    if let version = archivos.first(where: {
                        $0.tipo == tipo
                            && $0.versionDetectada != nil
                    })?.versionDetectada {
                        return version
                    }
                }
                return archivos.compactMap(
                    \.versionDetectada).first
            }
            juego.versionDetectada = versionDe(juego.archivos)
            // Estado veraz: listo si el pack construido está en
            // Documents/Peanuts/packs/<titleID> (pack.tsv +
            // main.patched.bin, lo que deja el constructor) o si hay
            // un .nup construido en la carpeta; versión detectada
            // fuera del perfil = versión no probada (como el diálogo
            // «Construir igualmente» del original).
            if RutasJuego.packListo(titleID: titleID)
                || detectado.archivos.contains(where: { $0.tipo == .construido }) {
                juego.estado = .listo
            } else if juego.estado == .construyendo,
                      ConstructorJuego.compartido.motivoSiYaEnCola(
                          titleID: titleID,
                          nombre: catalogo.nombre) != nil {
                // Encolado de verdad (r28): el escaneo lo
                // devolvía a «Falta construir» (o a
                // «Versión no probada» en un «Construir
                // igualmente» en marcha) y solo el trabajo
                // actual se restauraba al final; los demás
                // de la cola parecían libres y se podían
                // quitar o reencolar a ciegas.
                juego.estado = .construyendo
            } else if let version = juego.versionDetectada, perfil != nil,
                      !catalogo.versionConPerfil(version) {
                juego.estado = .versionNoProbada
            } else if juego.estado == .listo || juego.estado == .construyendo
                        || juego.estado == .error || juego.estado == .versionNoProbada {
                juego.estado = .importado
            }
            if let i = indiceNueva[juego.id] {
                // Base, actualización y DLC del mismo juego: una sola entrada.
                var rutas = Set(nueva[i].archivos.map(\.rutaRelativa))
                for archivo in juego.archivos
                where rutas.insert(archivo.rutaRelativa).inserted {
                    nueva[i].archivos.append(archivo)
                }
                nueva[i].archivos = ordenArchivos(
                    nueva[i].archivos, perfil: perfil)
                // Carátula: la del base manda; la de un DLC
                // no pisa la ya puesta (antes los datos se
                // sobrescribían antes de fundir y la ruta
                // quedaba apuntando a otra imagen).
                if juego.archivoBase != nil,
                   let datos = detectado.datosCaratula {
                    nueva[i].rutaCaratulaRelativa =
                        juego.rutaCaratulaRelativa
                    nuevasCaratulas[titleID] = datos
                } else if nueva[i].rutaCaratulaRelativa == nil {
                    nueva[i].rutaCaratulaRelativa =
                        juego.rutaCaratulaRelativa
                    if let datos = detectado.datosCaratula {
                        nuevasCaratulas[titleID] = datos
                    }
                }
                nueva[i].versionDetectada =
                    versionDe(nueva[i].archivos)
                    ?? nueva[i].versionDetectada
                if juego.estado == .listo
                    || nueva[i].estado == .listo {
                    nueva[i].estado = .listo
                } else if (juego.estado == .construyendo
                           || nueva[i].estado == .construyendo),
                          ConstructorJuego.compartido
                              .motivoSiYaEnCola(
                                  titleID: titleID,
                                  nombre: catalogo.nombre)
                              != nil {
                    // Residual de r28: la primera entrada
                    // conservaba «construyendo» por estar
                    // encolada y la fusión con el DLC la
                    // pasaba a «versión no probada», como
                    // si estuviera libre para quitarla.
                    nueva[i].estado = .construyendo
                } else if let version = nueva[i].versionDetectada,
                          perfil != nil,
                          !catalogo.versionConPerfil(version) {
                    nueva[i].estado = .versionNoProbada
                } else if nueva[i].estado == .versionNoProbada
                            || nueva[i].estado == .construyendo {
                    nueva[i].estado = .importado
                }
            } else {
                if let datos = detectado.datosCaratula {
                    nuevasCaratulas[titleID] = datos
                }
                indiceNueva[juego.id] = nueva.count
                nueva.append(juego)
            }
        }
        // Juegos 04… que el escaneo dejó sin ID: entran con su title
        // ID de verdad. La entrada «SINID-…» que el escaneo hubiera
        // creado para el mismo archivo se retira y le pasa sus
        // ajustes, tiempo jugado y fecha de añadido.
        var idsRetirados04: Set<String> = []
        for detectado in detectados04 {
            let rutas = Set(detectado.archivos.map(\.rutaRelativa))
            var heredada: JuegoBiblioteca? = anteriores[detectado.titleID]
            var retirados: [String] = []
            var retiradasEntradas: [JuegoBiblioteca] = []
            let antes = nueva.count
            nueva.removeAll { entrada in
                guard entrada.id.hasPrefix("SINID-"),
                      entrada.archivos.contains(
                        where: { rutas.contains($0.rutaRelativa) })
                else { return false }
                if heredada == nil { heredada = anteriores[entrada.id] ?? entrada }
                retiradasEntradas.append(
                    anteriores[entrada.id] ?? entrada)
                retirados.append(entrada.id)
                return true
            }
            // Lo asociado al SINID (copias hechas desde su
            // página sin perfil, carátula propia, y si los
            // hubiera mods/trucos/disposición/asignaciones)
            // pasa al title ID de verdad: antes quedaba
            // colgando del SINID, que además volvía como
            // huérfano oculto con las copias dentro y el
            // juego 04… sin ellas.
            for retirado in retirados
            where retirado != detectado.titleID {
                idsRetirados04.insert(retirado)
                for i in superficie.mods.indices
                where superficie.mods[i].juegoID == retirado {
                    superficie.mods[i].juegoID = detectado.titleID
                }
                for i in superficie.trucos.indices
                where superficie.trucos[i].juegoID == retirado {
                    superficie.trucos[i].juegoID = detectado.titleID
                }
                for i in superficie.copiasPartida.indices
                where superficie.copiasPartida[i].juegoID
                    == retirado {
                    superficie.copiasPartida[i].juegoID =
                        detectado.titleID
                }
                if superficie.disposicionesPorJuego[
                    detectado.titleID] == nil {
                    superficie.disposicionesPorJuego[
                        detectado.titleID] =
                        superficie.disposicionesPorJuego[retirado]
                }
                superficie.disposicionesPorJuego[retirado] = nil
                if superficie.amiiboPorJuego[
                    detectado.titleID] == nil {
                    superficie.amiiboPorJuego[detectado.titleID] =
                        superficie.amiiboPorJuego[retirado]
                }
                superficie.amiiboPorJuego[retirado] = nil
                if superficie.usuarioPorJuego[
                    detectado.titleID] == nil {
                    superficie.usuarioPorJuego[detectado.titleID] =
                        superficie.usuarioPorJuego[retirado]
                }
                superficie.usuarioPorJuego[retirado] = nil
                if !Self.moverPartidasRetirado(
                    de: retirado, a: detectado.titleID) {
                    avisoEscaneo = "Había demasiadas carpetas "
                        + "en saves/ para mover todas las "
                        + "partidas de «\(retirado)» a su title "
                        + "ID; alguna puede seguir en Archivos "
                        + "› Peanuts › saves con el nombre viejo."
                }
                // La carátula de la carpeta también: quedaba
                // bajo el SINID retirado y el juego 04…
                // entraba sin ella hasta el próximo escaneo
                // que la volviera a leer como SINID.
                if nuevasCaratulas[detectado.titleID] == nil,
                   let datos = nuevasCaratulas[retirado] {
                    nuevasCaratulas[detectado.titleID] = datos
                }
                nuevasCaratulas[retirado] = nil
                if caratulasPropias[retirado] != nil,
                   caratulasPropias[detectado.titleID] != nil {
                    // El destino ya tiene carátula propia:
                    // la del SINID retirado quedaba en
                    // memoria y el bucle final la resucitaba
                    // en caratulas bajo un id ya fuera de
                    // la biblioteca (r30). Gana la del
                    // destino y la retirada se borra.
                    caratulasPropias[retirado] = nil
                    if let carpeta = Self.carpetaCaratulas,
                       !PartidasJuegoView.esEnlace(carpeta) {
                        let nombreSeguro = Data(retirado.utf8)
                            .base64EncodedString()
                            .replacingOccurrences(of: "+",
                                                  with: "-")
                            .replacingOccurrences(of: "/",
                                                  with: "_")
                            .replacingOccurrences(of: "=",
                                                  with: "")
                        borrarSoloArchivo(
                            carpeta.appendingPathComponent(
                                nombreSeguro + ".img"))
                    }
                } else if let datos = caratulasPropias[retirado],
                   caratulasPropias[detectado.titleID] == nil,
                   guardarCaratulaPropia(
                       id: detectado.titleID, datos: datos) {
                    caratulasPropias[retirado] = nil
                    if let carpeta = Self.carpetaCaratulas,
                       !PartidasJuegoView.esEnlace(carpeta) {
                        let nombreSeguro = Data(retirado.utf8)
                            .base64EncodedString()
                            .replacingOccurrences(of: "+",
                                                  with: "-")
                            .replacingOccurrences(of: "/",
                                                  with: "_")
                            .replacingOccurrences(of: "=",
                                                  with: "")
                        borrarSoloArchivo(
                            carpeta.appendingPathComponent(
                                nombreSeguro + ".img"))
                    }
                }
            }
            if nueva.count != antes {
                indiceNueva = Dictionary(
                    uniqueKeysWithValues: nueva.enumerated().map {
                        ($0.element.id, $0.offset)
                    })
            }
            // Si ya había entrada con el title ID, la
            // SINID retirada no le pasaba sus ajustes ni
            // su tiempo: desaparecía sin quedar huérfana
            // y se perdían (r30). Se funden: tiempo
            // sumado, fechas extremas y ajustes del SINID
            // solo si el destino nunca los tocó.
            func fundirRetiradas(en destino: inout JuegoBiblioteca) {
                for retirada in retiradasEntradas {
                    destino.tiempoJugadoSegundos +=
                        retirada.tiempoJugadoSegundos
                    if retirada.ultimaSesionSegundos > 0,
                       destino.ultimaSesionSegundos == 0 {
                        destino.ultimaSesionSegundos =
                            retirada.ultimaSesionSegundos
                    }
                    if let ultimo = retirada.ultimoJugado,
                       destino.ultimoJugado == nil
                           || ultimo > destino.ultimoJugado! {
                        destino.ultimoJugado = ultimo
                    }
                    if retirada.fechaAnadido != .distantPast,
                       destino.fechaAnadido == .distantPast
                        || retirada.fechaAnadido
                            < destino.fechaAnadido {
                        destino.fechaAnadido =
                            retirada.fechaAnadido
                    }
                    if destino.ajustes == AjustesJuego(),
                       retirada.ajustes != AjustesJuego() {
                        destino.ajustes = retirada.ajustes
                    }
                }
            }
            if let i = indiceNueva[detectado.titleID] {
                fundirRetiradas(en: &nueva[i])
                var rutasYa = Set(nueva[i].archivos.map(\.rutaRelativa))
                for archivo in detectado.archivos
                where rutasYa.insert(archivo.rutaRelativa).inserted {
                    nueva[i].archivos.append(archivo)
                }
                // Fundir sin reordenar dejaba archivoBase y
                // la versión en la copia que el escaneo
                // principal hubiera puesto primero.
                nueva[i].archivos = ordenArchivos(
                    nueva[i].archivos,
                    perfil: catalogoPorID[detectado.titleID])
                if let version = nueva[i].archivoBase?
                    .versionDetectada {
                    nueva[i].versionDetectada = version
                }
                // El estado también se recalcula con lo
                // fundido: la versión del base 04… podía
                // ser no probada y la entrada seguía
                // «Falta construir» sin aviso, o un
                // encolado perdía su «construyendo».
                let perfil04 = catalogoPorID[detectado.titleID]
                if RutasJuego.packListo(
                       titleID: detectado.titleID)
                    || nueva[i].archivos.contains(
                        where: { $0.tipo == .construido }) {
                    nueva[i].estado = .listo
                } else if nueva[i].estado == .construyendo,
                          ConstructorJuego.compartido
                              .motivoSiYaEnCola(
                                  titleID: detectado.titleID,
                                  nombre: nueva[i].catalogo
                                      .nombre) != nil {
                    nueva[i].estado = .construyendo
                } else if let version = nueva[i].versionDetectada,
                          let perfil04,
                          !perfil04.versionConPerfil(version) {
                    nueva[i].estado = .versionNoProbada
                } else if nueva[i].estado == .listo
                            || nueva[i].estado == .construyendo
                            || nueva[i].estado == .error
                            || nueva[i].estado
                                == .versionNoProbada {
                    nueva[i].estado = .importado
                }
                continue
            }
            let perfil = catalogoPorID[detectado.titleID]
            let catalogo = perfil ?? JuegoCatalogo(
                titleID: detectado.titleID, nombre: detectado.nombre,
                versiones: [])
            var juego = heredada ?? JuegoBiblioteca(catalogo: catalogo)
            // firstSeen, como la vía 01… (r71).
            if heredada == nil
                || juego.fechaAnadido == .distantPast {
                let ahora = Date()
                if let fecha = detectado.fechaArchivo,
                   fecha.timeIntervalSince1970 > 0,
                   fecha <= ahora {
                    juego.fechaAnadido = fecha
                } else {
                    juego.fechaAnadido = ahora
                }
            }
            if heredada?.id == detectado.titleID {
                fundirRetiradas(en: &juego)
            }
            juego.catalogo = catalogo
            juego.tienePerfil = perfil != nil
            juego.archivos = ordenArchivos(detectado.archivos,
                                           perfil: perfil)
            juego.versionDetectada = juego.archivoBase?
                .versionDetectada
                ?? detectado.archivos
                    .compactMap(\.versionDetectada).first
            if RutasJuego.packListo(titleID: detectado.titleID)
                || detectado.archivos.contains(where: { $0.tipo == .construido }) {
                juego.estado = .listo
            } else if juego.estado == .construyendo,
                      ConstructorJuego.compartido
                          .motivoSiYaEnCola(
                              titleID: detectado.titleID,
                              nombre: catalogo.nombre) != nil {
                // Igual que la vía 01… (r28): encolado de
                // verdad no vuelve a «Falta construir» ni
                // a «Versión no probada» por un escaneo.
                juego.estado = .construyendo
            } else if let version = juego.versionDetectada,
                      perfil != nil,
                      !catalogo.versionConPerfil(version) {
                // Igual que la vía 01…: la vía 04… no marcaba
                // la versión no probada y el juego parecía
                // listo para construir sin el aviso.
                juego.estado = .versionNoProbada
            } else if juego.estado == .listo || juego.estado == .construyendo
                        || juego.estado == .error
                        || juego.estado == .versionNoProbada {
                juego.estado = .importado
            }
            indiceNueva[juego.id] = nueva.count
            nueva.append(juego)
        }
        // Huérfanas: entradas que este escaneo no detectó (carpeta
        // movida, disco fuera, archivo renombrado) se conservan con
        // sus ajustes, tiempo jugado y carátula en vez de borrarse;
        // si su pack sigue en Documents, quedan listas para jugar.
        // Quedan ocultas tras su interruptor (los «hidden» del
        // original) y solo desaparecen si el jugador las quita a mano.
        let detectadas = Set(nueva.map(\.id))
        idsHuerfanos = Set(biblioteca.map(\.id))
            .subtracting(detectadas).subtracting(idsRetirados04)
        for anterior in biblioteca
        where !detectadas.contains(anterior.id)
            && !idsRetirados04.contains(anterior.id) {
            var huerfana = anterior
            if RutasJuego.packListo(titleID: huerfana.id) {
                huerfana.estado = .listo
            }
            nueva.append(huerfana)
            if let datos = caratulas[huerfana.id] {
                nuevasCaratulas[huerfana.id] = datos
            }
        }
        // Solo ids que siguen en la biblioteca: una
        // carátula propia de un id retirado no resucita.
        let idsNueva = Set(nueva.map(\.id))
        for (id, datos) in caratulasPropias
        where idsNueva.contains(id) {
            nuevasCaratulas[id] = datos
        }
        caratulas = nuevasCaratulas
        biblioteca = nueva.sorted {
            antesNombreJava($0.catalogo.nombre,
                            $1.catalogo.nombre)
        }
        // Si el constructor tiene un trabajo en curso o recién
        // terminado, su estado manda sobre lo que el escaneo dedujo.
        let constructor = ConstructorJuego.compartido
        if !constructor.titleIDActual.isEmpty {
            sincronizarEstadoConstructor(titleID: constructor.titleIDActual,
                                         estado: constructor.estado)
        }
    }

    // MARK: Subcarpetas ilegibles y title ID 04…

    /// Un juego con title ID 04… encontrado en la carpeta (ver
    /// `revisarCarpeta`): entra en la biblioteca con su ID de verdad.
    struct Detectado04 {
        var titleID: String
        var nombre: String
        var archivos: [ArchivoJuego] = []
        var fechaArchivo: Date? = nil
    }

    /// Recorre la carpeta como el escaneo (6 niveles, sin ocultos) y
    /// recoge lo que este no dice: las subcarpetas que no se pueden
    /// leer —sin esto sus juegos faltarían sin explicación— y los
    /// archivos y carpetas de juego cuyo nombre trae un title ID
    /// 04… de 16 hex, que la regex del escaneo (solo 01…) no acepta.
    /// La raíz no se cuenta: si ella es ilegible manda `errorRaiz`.
    nonisolated private static func revisarCarpeta(
        _ raiz: URL,
        cancelado: @escaping () -> Bool = { false })
        -> (ilegibles: [String], detectados04: [Detectado04]) {
        var ilegibles: [String] = []
        var porID: [String: Int] = [:]
        // Carpetas canónicas ya recorridas, como el escaneo:
        // enlaces simbólicos ramificados repetían subárboles
        // hasta colgar la revisión (profundidad 6 no basta).
        var visitadas: Set<String> = []
        var detectados: [Detectado04] = []
        var entradasVisitadas = 0
        var archivosVistos: Set<String> = []
        let extensionesJuego: Set<String> = ["nsp", "xci", "nsz", "xcz", "nup"]

        func registrar(titleID: String, nombre: String,
                       archivo: ArchivoJuego,
                       fecha: Date? = nil) {
            // Mismos topes que el escaneo principal.
            if let i = porID[titleID] {
                guard detectados[i].archivos.count < 4096
                else { return }
            } else {
                guard detectados.count < 10_000 else { return }
            }
            if let i = porID[titleID] {
                if archivosVistos.insert(
                    titleID + "\u{1}" + archivo.rutaRelativa).inserted {
                    detectados[i].archivos.append(archivo)
                }
                if let fecha,
                   detectados[i].fechaArchivo == nil
                    || fecha < detectados[i].fechaArchivo! {
                    detectados[i].fechaArchivo = fecha
                }
            } else {
                archivosVistos.insert(
                    titleID + "\u{1}" + archivo.rutaRelativa)
                porID[titleID] = detectados.count
                detectados.append(Detectado04(
                    titleID: titleID,
                    nombre: EscaneoBiblioteca.nombreLimpio(nombre),
                    archivos: [archivo],
                    fechaArchivo: fecha))
            }
        }

        // La misma ruta relativa que el escaneo principal:
        // con otra cuenta (/var frente a /private/var,
        // subcarpeta enlazada) la entrada SINID del mismo
        // archivo no casaba y no se retiraba, y el juego
        // 04… duplicaba al sin ID.
        func relativa(_ url: URL) -> String {
            EscaneoBiblioteca.rutaRelativa(url, desde: raiz)
        }

        /// Title ID 04… de 16 hex en el nombre, sin pegarse a más hex.
        func titleID04(en nombre: String) -> String? {
            let patron = "(?<![0-9A-Fa-f])04[0-9A-Fa-f]{14}(?![0-9A-Fa-f])"
            guard let rango = nombre.range(of: patron,
                                           options: .regularExpression)
            else { return nil }
            return String(nombre[rango]).uppercased()
        }

        func esCarpetaDeJuego(_ url: URL) -> Bool {
            let fm = FileManager.default
            if fm.fileExists(atPath: url.appendingPathComponent(
                "nsp-direct.tsv").path) { return true }
            for marca in ["romfs", "exefs", "base", "updates"] {
                var esCarpeta: ObjCBool = false
                if fm.fileExists(
                    atPath: url.appendingPathComponent(marca).path,
                    isDirectory: &esCarpeta), esCarpeta.boolValue {
                    return true
                }
            }
            return false
        }

        func recorrer(_ directorio: URL, profundidad: Int,
                      titleIDPadre: String?) {
            guard !cancelado(), profundidad <= 6 else { return }
            let canonica = directorio.resolvingSymlinksInPath()
                .standardizedFileURL.path
            guard visitadas.insert(canonica).inserted else { return }
            guard let listado = hijosSuperficiales(
                directorio,
                maximo: max(0, 200_001 - entradasVisitadas),
                saltarOcultos: true) else {
                if profundidad > 0, ilegibles.count < 50 {
                    ilegibles.append(relativa(directorio))
                }
                return
            }
            let entradas = listado.hijos
            // Mismo presupuesto que el escaneo: esta revisión
            // corre también cuando aquel aborta.
            entradasVisitadas += entradas.count
            guard !listado.truncado,
                  entradasVisitadas <= 200_000 else { return }
            for entrada in entradas.sorted(
                by: { antesUTF16($0.lastPathComponent,
                           $1.lastPathComponent) }) {
                let esCarpeta = (try? entrada.resourceValues(
                    forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                let nombre = entrada.lastPathComponent
                if esCarpeta {
                    let id = titleID04(en: nombre) ?? titleIDPadre
                    if let id, esCarpetaDeJuego(entrada) {
                        registrar(
                            titleID: id, nombre: nombre,
                            archivo: ArchivoJuego(
                                nombre: nombre,
                                rutaRelativa: relativa(entrada),
                                formato: "carpeta", tipo: .carpeta,
                                versionDetectada:
                                    EscaneoBiblioteca.version(en: nombre)),
                            fecha: (try? entrada.resourceValues(
                                forKeys: [.contentModificationDateKey]))?
                                .contentModificationDate)
                    } else {
                        recorrer(entrada, profundidad: profundidad + 1,
                                 titleIDPadre: id)
                    }
                    continue
                }
                let ext = entrada.pathExtension.lowercased()
                guard extensionesJuego.contains(ext),
                      let id = titleID04(en: nombre) ?? titleIDPadre
                else { continue }
                // Mismo marcador de parte que el escaneo
                // principal: un [UPD]/[DLC] con el ID 04…
                // del base no es otro base.
                let mayusculas = nombre.uppercased()
                let tipo: TipoArchivoJuego = ext == "nup"
                    ? .construido
                    : mayusculas.contains("[UPD]")
                        || mayusculas.contains("(UPD)")
                        || mayusculas.contains("[UPDATE]")
                        ? .actualizacion
                        : mayusculas.contains("[DLC]")
                            || mayusculas.contains("(DLC)")
                            ? .dlc : .base
                registrar(
                    titleID: id,
                    nombre: entrada.deletingPathExtension().lastPathComponent,
                    archivo: ArchivoJuego(
                        nombre: nombre, rutaRelativa: relativa(entrada),
                        formato: ext.uppercased(),
                        tipo: tipo,
                        versionDetectada:
                            EscaneoBiblioteca.version(en: nombre)),
                    fecha: (try? entrada.resourceValues(
                        forKeys: [.contentModificationDateKey]))?
                        .contentModificationDate)
            }
        }

        recorrer(raiz, profundidad: 0, titleIDPadre: nil)
        return (ilegibles, detectados)
    }
}
