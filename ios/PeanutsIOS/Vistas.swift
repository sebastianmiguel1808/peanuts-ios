import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Señal del escaneo en la pantalla desde la que se
/// pidió (r93): progreso, error y aviso solo vivían
/// en Biblioteca, así que escanear desde Importar,
/// Ajustes o el área Archivos/Ayuda de un juego y
/// quedarse ahí no enseñaba ni que trabajaba ni por
/// qué la carpeta no se pudo abrir.
struct SenalEscaneo: View {
    @EnvironmentObject var tienda: Tienda
    var body: some View {
        Group {
        if tienda.escaneando {
            HStack(spacing: 8) {
                ProgressView()
                Text("Escaneando tu carpeta de juegos…")
                    .foregroundStyle(.secondary)
            }
        }
        if let error = tienda.errorEscaneo {
            // Aviso del tema (r94): el rojo del
            // sistema sobre tarjeta clara no llega
            // a 4,5:1 en texto normal.
            Text(error).foregroundStyle(TemaPeanuts.aviso)
        }
        if let aviso = tienda.avisoEscaneo {
            Text(aviso).foregroundStyle(.secondary)
        }
        }
    }
}

/// Juegos encontrados en la carpeta (r94): los
/// huérfanos siguen en la biblioteca con sus ajustes
/// pero el último escaneo no los encontró, y los
/// cinco contadores «Juegos encontrados» (Ayuda,
/// Importar, Ajustes y sus dos informes) los contaban
/// como encontrados aunque Biblioteca los oculta.
func juegosEncontrados(_ tienda: Tienda) -> Int {
    max(0, tienda.biblioteca.count
        - tienda.idsHuerfanos.count)
}

// MARK: - Biblioteca

/// Biblioteca del original 0.2.3-1, traducida: cabecera Buscar / Ordenar /
/// Vista / Construir todo / Ayuda / Ajustes, filtros disjuntos Todos /
/// Construyendo / Listos / Falta construir / Sin perfil con los chips de
/// `HomeFilters`, orden persistente (`library_sort`, agrupado por defecto
/// como `library_sort_grouped`), las 5 vistas (Cuadrícula, Fila, Compacta,
/// Carrusel, Carátulas), Continuar con el último listo, marca Nuevo de
/// menos de 14 días (`HomeOrder.isNew`) y rail de letras desde 24 juegos
/// en orden A-Z sin búsqueda. Toque = jugar o construir; mantener
/// pulsado = página del juego, como el original. Sin carpeta, estado
/// vacío fiel. Los huérfanos (no detectados en el último escaneo) se
/// ocultan tras su interruptor, como los «hidden» del original.
struct BibliotecaView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dynamicTypeSize) private var tamanoTexto
    /// La construcción se sigue desde aquí (r92): su
    /// tarjeta solo vivía en la página del juego, área
    /// Construir, y un permiso de kit esperando desde
    /// Biblioteca/Construir todo bloqueaba la cola sin
    /// decirlo en ninguna pantalla de paso.
    @ObservedObject private var constructor =
        ConstructorJuego.compartido
    @State private var busqueda = ""
    @State private var buscando = false
    @FocusState private var focoBuscador: Bool
    /// Foco pedido al abrir el buscador, consumido al
    /// aparecer: el onAppear a secas reenfocaba y
    /// reabría el teclado al volver de otra pestaña o
    /// de la página de un juego con la búsqueda aún
    /// abierta (r90).
    @State private var enfoqueBuscadorPendiente = false
    /// Orden guardado, como `PeanutsPrefs.librarySort` («last» por
    /// defecto); agrupado guardado y encendido por defecto, como
    /// `librarySortGrouped`: en Todos, Listos / Falta construir / Sin
    /// perfil van apartados y el orden manda dentro de cada grupo.
    @AppStorage("peanuts.biblioteca.orden") private var ordenGuardado = "last"
    @AppStorage("peanuts.biblioteca.agrupado") private var agrupado = true
    /// Huérfanos ocultos hasta que el jugador los muestra (el
    /// «N hidden · Show» del original); la elección se recuerda.
    @AppStorage("peanuts.biblioteca.mostrarHuerfanos")
    private var mostrarHuerfanos = false
    @State private var vista: Vista = .cuadricula
    @State private var filtro: Filtro = .todos
    @State private var mostrandoAyuda = false
    @State private var mostrandoAjustes = false
    @State private var aviso: String?
    @State private var confirmarConstruirIgualmente: JuegoBiblioteca?
    @State private var paginaJuegoID: String?
    @State private var eligiendoCarpeta = false
    @State private var seleccionadoID: String?
    @State private var jugando = false
    @State private var confirmarQuitar: JuegoBiblioteca?

    /// `LibrarySort.MODES`/`LABELS`, en su orden y traducidos.
    enum Orden: String, CaseIterable {
        case jugado = "last"
        case nombre = "az"
        case anadidos = "added"
        case tiempo = "time"

        var etiqueta: String {
            switch self {
            case .jugado: return "Último jugado"
            case .nombre: return "Nombre A-Z"
            case .anadidos: return "Añadidos recientemente"
            case .tiempo: return "Tiempo jugado"
            }
        }
    }

    private var orden: Orden { Orden(rawValue: ordenGuardado) ?? .jugado }

    enum Vista: String, CaseIterable {
        case cuadricula = "Cuadrícula"
        case fila = "Fila"
        case compacta = "Compacta"
        case carrusel = "Carrusel"
        case caratulas = "Carátulas"
    }

    enum Filtro: String, CaseIterable {
        case todos = "Todos"
        case construyendo = "Construyendo"
        case listos = "Listos"
        case faltaConstruir = "Falta construir"
        case sinPerfil = "Sin perfil"
    }

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

    /// Juegos que se ven: los huérfanos solo con su interruptor
    /// encendido, como el original (sus contadores tampoco los cuentan).
    private var visibles: [JuegoBiblioteca] {
        mostrarHuerfanos
            ? tienda.biblioteca
            : tienda.biblioteca.filter { !tienda.idsHuerfanos.contains($0.id) }
    }

    /// Estados disjuntos, como el reparto de `Library.render`: quien
    /// construye no sale en ningún otro filtro, y Sin perfil no cuenta
    /// como Falta construir.
    private func enFiltro(_ juego: JuegoBiblioteca, _ filtro: Filtro) -> Bool {
        switch filtro {
        case .todos: return true
        case .construyendo: return juego.estado == .construyendo
        case .listos: return juego.estado == .listo
        case .faltaConstruir:
            return juego.tienePerfil && juego.estado != .listo
                && juego.estado != .construyendo
        case .sinPerfil:
            // Disjunto con Listos, como el status() del
            // original: un listo sin perfil (kit instalado)
            // se juega y cuenta solo como listo; contarlo
            // también aquí inflaba los chips (Listos + Sin
            // perfil > Todos) y lo duplicaba en Todos (r34).
            return !juego.tienePerfil && juego.estado != .construyendo
                && juego.estado != .listo
        }
    }

    /// Comparador de `LibrarySort.order`: el valor mayor primero y los
    /// empates A-Z por nombre sin importar mayúsculas.
    private func antes(_ a: JuegoBiblioteca, _ b: JuegoBiblioteca) -> Bool {
        switch orden {
        case .nombre:
            break
        case .jugado:
            let x = a.ultimoJugado ?? .distantPast
            let y = b.ultimoJugado ?? .distantPast
            if x != y { return x > y }
        case .anadidos:
            if a.fechaAnadido != b.fechaAnadido {
                return a.fechaAnadido > b.fechaAnadido
            }
        case .tiempo:
            if a.tiempoJugadoSegundos != b.tiempoJugadoSegundos {
                return a.tiempoJugadoSegundos > b.tiempoJugadoSegundos
            }
        }
        return antesNombreJava(a.catalogo.nombre,
                               b.catalogo.nombre)
    }

    /// Todo lo derivado de la biblioteca, calculado UNA vez
    /// por render: antes `juegos` se ordenaba (comparador
    /// localizado) en cada acceso —contenido, rail, vista
    /// actual— y cada chip recalculaba cuentas filtrando
    /// los visibles, con biblioteca de hasta 10.000 juegos
    /// y la Tienda publicando durante escaneo/construcción.
    private struct Resumen {
        var juegos: [JuegoBiblioteca]
        var visiblesVacio: Bool
        var huerfanosOcultos: Int
        var chips: [Filtro]
        var cuentas: [Filtro: Int]
        var filtro: Filtro
        var continuar: JuegoBiblioteca?
    }

    private var resumen: Resumen {
        let visiblesAhora = visibles
        var cuentas: [Filtro: Int] = [:]
        for juego in visiblesAhora {
            for filtro in Filtro.allCases
            where enFiltro(juego, filtro) {
                cuentas[filtro, default: 0] += 1
            }
        }
        // Chips de HomeFilters.chips y filtro mostrado
        // (HomeFilters.shown): un filtro cuyo chip
        // desapareció vuelve a Todos.
        let estados = [Filtro.listos, .faltaConstruir, .sinPerfil]
            .filter { (cuentas[$0] ?? 0) > 0 }.count
        let chips: [Filtro] =
            (cuentas[.construyendo] ?? 0) == 0 && estados < 2
            ? []
            : Filtro.allCases.filter {
                $0 == .todos || (cuentas[$0] ?? 0) > 0
            }
        let filtroMostrado = chips.contains(filtro) ? filtro : .todos
        // Buscar es solo por nombre, como el Find del
        // original: trim() de Java y contains sobre
        // toLowerCase(ROOT), literal — el recorte Unicode
        // quitaba un NBSP que allí queda y la búsqueda
        // localizada casaba acentos/caja de otro locale
        // que allí no casan (r57).
        let texto = ModKits.recortarJava(
            consultaAcotada(busqueda)).lowercased()
        let base = visiblesAhora.filter {
            texto.isEmpty
                || $0.catalogo.nombre.lowercased()
                    .range(of: texto, options: .literal) != nil
        }
        let juegos: [JuegoBiblioteca]
        if filtroMostrado != .todos {
            juegos = base.filter { enFiltro($0, filtroMostrado) }
                .sorted(by: antes)
        } else {
            // Todos (LibrarySort.all): construyendo primero,
            // tal cual vienen; después Listos, Falta construir
            // y Sin perfil, cada grupo ordenado si agrupado,
            // o una sola lista ordenada si no.
            let construyendo = base.filter {
                enFiltro($0, .construyendo)
            }
            let listos = base.filter { enFiltro($0, .listos) }
                .sorted(by: antes)
            let falta = base.filter { enFiltro($0, .faltaConstruir) }
                .sorted(by: antes)
            let sinPerfil = base.filter { enFiltro($0, .sinPerfil) }
                .sorted(by: antes)
            // Los grupos ya son disjuntos (enFiltro); el
            // dedup queda de red por si un estado nuevo
            // volviera a solaparlos con la misma identidad.
            let unicos = sinDuplicados(
                listos + falta + sinPerfil)
            let resto = agrupado
                ? unicos
                : unicos.sorted(by: antes)
            juegos = construyendo + resto
        }
        // Continuar (Library.lastPlayed): el listo jugado más
        // recientemente, solo en Todos y sin búsqueda.
        let continuar: JuegoBiblioteca? =
            filtroMostrado == .todos && texto.isEmpty
            ? visiblesAhora
                .filter { $0.estado == .listo && $0.ultimoJugado != nil }
                .max { ($0.ultimoJugado ?? .distantPast)
                    < ($1.ultimoJugado ?? .distantPast) }
            : nil
        return Resumen(
            juegos: juegos,
            visiblesVacio: visiblesAhora.isEmpty,
            huerfanosOcultos: tienda.biblioteca.filter {
                tienda.idsHuerfanos.contains($0.id)
            }.count,
            chips: chips, cuentas: cuentas,
            filtro: filtroMostrado, continuar: continuar)
    }

    var body: some View {
        let r = resumen
        return NavigationStack {
            ScrollViewReader { lector in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        cabecera
                        if buscando { buscador }
                        if tienda.escaneando {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Escaneando tu carpeta de juegos…")
                                    .foregroundStyle(tema.texto2)
                            }
                        }
                        if constructor.esperandoPermiso
                            || constructor.enMarcha {
                            tarjetaConstruccion
                        }
                        if let error = tienda.errorEscaneo {
                            Text(error)
                                .font(.subheadline)
                                .foregroundStyle(tema.peligro)
                        }
                        if let avisoEscaneo = tienda.avisoEscaneo {
                            Text(avisoEscaneo)
                                .font(.subheadline)
                                .foregroundStyle(tema.texto2)
                        }
                        if tienda.configuracion.carpetaElegida {
                            filtros(r)
                        }
                        contenido(r)
                    }
                    .padding(16)
                }
                // El buscador propio no es searchable: sin
                // esto, desplazar la lista no plegaba el
                // teclado y solo «Cancelar» lo cerraba,
                // perdiendo la búsqueda (r91).
                .scrollDismissesKeyboard(.interactively)
                .overlay(alignment: .trailing) {
                    // Rail del original: orden A-Z, 24 juegos o más,
                    // sin búsqueda, en vistas que desplazan (no las
                    // de tira) y no en Todos agrupado, que son tres
                    // tandas A-Z seguidas y el rail no se leería.
                    if orden == .nombre, r.juegos.count >= 24,
                       // trim() de Java como la búsqueda: un
                       // NBSP solo es búsqueda allí y el
                       // rail salía sobre la lista filtrada
                       // (r60).
                       ModKits.recortarJava(busqueda).isEmpty,
                       vista == .cuadricula || vista == .compacta
                            || vista == .caratulas,
                       r.filtro != .todos || !agrupado {
                        railLetras(lector: lector, juegos: r.juegos)
                    }
                }
            }
            .background(tema.fondo)
            .navigationBarHidden(true)
            .navigationDestination(item: $paginaJuegoID) { id in
                JuegoView(juegoID: id).id(id) // estado por juego (r67)
            }
            .onAppear {
                if let guardada = Vista(rawValue: tienda.ajustes.vistaInicio) {
                    vista = guardada
                }
            }
            .onChange(of: vista) { _, nueva in
                tienda.ajustes.vistaInicio = nueva.rawValue
            }
            .onChange(of: tienda.ajustes.vistaInicio) { _, nueva in
                // Elegida en Ajustes (hoja sobre la
                // biblioteca): el original la enseña al
                // momento (Library.chooseView) y aquí
                // onAppear no vuelve a correr al cerrar
                // la hoja, así que el selector parecía
                // no hacer nada hasta reabrir la app.
                if let elegida = Vista(rawValue: nueva),
                   elegida != vista {
                    vista = elegida
                }
            }
            .onChange(of: r.chips) { _, chips in
                // Si el chip elegido desaparece (p. ej. ya
                // no queda ninguno por construir), el
                // filtro mostrado era Todos pero el estado
                // seguía puesto: al reaparecer el chip se
                // reaplicaba solo, sin toque del jugador
                // (r35).
                if !chips.contains(filtro) { filtro = .todos }
            }
            .fullScreenCover(isPresented: $jugando) { VentanaJuegoView() }
            .onChange(of: jugando) { _, ahora in
                // Al cerrar la ventana, la sesión se guarda entera
                // (TiempoJugado), igual que desde la página del juego.
                if !ahora { TiempoJugado.compartido.detener() }
            }
            .alert("Quitar de la biblioteca",
                   isPresented: Binding(
                        get: { confirmarQuitar != nil },
                        set: { if !$0 { confirmarQuitar = nil } })) {
                Button("Cancelar", role: .cancel) {}
                Button("Quitar", role: .destructive) {
                    if let juego = confirmarQuitar {
                        tienda.quitarDeBiblioteca(id: juego.id)
                    }
                    confirmarQuitar = nil
                }
            } message: {
                Text("«\(confirmarQuitar?.catalogo.nombre ?? "")» ya no se "
                     + "encontró en tu carpeta. Se quita de la biblioteca "
                     + "con sus ajustes y su escenificado de mods/trucos; "
                     + "no se borra ningún archivo tuyo ni su partida "
                     + "guardada: sus copias en importadas y su kit .pnk "
                     + "registrado quedan en el iPhone, y al quitarlo se "
                     + "te dirá exactamente qué queda.")
            }
            .sheet(isPresented: $mostrandoAyuda) { AyudaBibliotecaView() }
            .sheet(isPresented: $mostrandoAjustes) { AjustesView(esHoja: true) }
            .alert("Peanuts Native", isPresented: Binding(
                        get: { aviso != nil },
                        set: { if !$0 { aviso = nil } })) {
                Button("Vale", role: .cancel) {}
            } message: { Text(aviso ?? "") }
            .alert("Construir igualmente",
                   isPresented: Binding(
                        get: { confirmarConstruirIgualmente != nil },
                        set: { if !$0 { confirmarConstruirIgualmente = nil } })) {
                Button("Cancelar", role: .cancel) {}
                Button("Construir igualmente") { avisoMotor(confirmarConstruirIgualmente) }
            } message: {
                Text(mensajeVersionNoProbada)
            }
            .fileImporter(isPresented: $eligiendoCarpeta,
                          allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { resultado in
                switch resultado {
                case .success(let urls):
                    if let url = urls.first {
                        tienda.registrarCarpetaJuegos(url)
                    } else {
                        aviso = "El selector no devolvió ninguna carpeta. "
                            + "Inténtalo de nuevo."
                    }
                case .failure(let error):
                    aviso = mensajeErrorSelector(error, que: "la carpeta de juegos")
                }
            }
            .refreshable { tienda.escanear() }
            // Error/aviso de escaneo en línea: aparecían
            // en silencio y con VoiceOver solo se
            // encontraban recorriendo la pantalla tras
            // el escaneo (r88). La alerta global ya se
            // anuncia sola; esto es lo que no es alerta.
            .onChange(of: tienda.errorEscaneo) { _, nuevo in
                if let nuevo {
                    AccessibilityNotification
                        .Announcement(nuevo).post()
                }
            }
            .onChange(of: tienda.avisoEscaneo) { _, nuevo in
                if let nuevo {
                    AccessibilityNotification
                        .Announcement(nuevo).post()
                }
            }
        }
    }

    private var mensajeVersionNoProbada: String {
        guard let juego = confirmarConstruirIgualmente else { return "" }
        let probada = juego.catalogo.versionesPantalla.isEmpty
            ? "no hay una versión probada registrada"
            : "la probada es "
                + juego.catalogo.versionesPantalla.joined(separator: ", ")
        return "Tu copia de «\(juego.catalogo.nombre)» es la versión "
            + "\(juego.versionDetectada ?? "desconocida") y \(probada). "
            + "Puede que no arranque o que dibuje mal."
    }

    /// Construcción en marcha o esperando el sí del kit,
    /// visible en Biblioteca (r92): antes solo se veía
    /// entrando en la página del juego y su área
    /// Construir, así que encolar desde aquí y quedarse
    /// en la biblioteca dejaba la cola parada en un
    /// permiso que nadie enseñaba. El sí/no se responde
    /// aquí con la misma guarda de trabajo mostrado de
    /// la tarjeta; el detalle y cancelar siguen en el
    /// área Construir de su página.
    private var tarjetaConstruccion: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(constructor.esperandoPermiso
                      ? "La construcción espera tu permiso"
                      : "Construyendo en este iPhone",
                  systemImage: "hammer.fill")
                .font(.headline)
                .foregroundStyle(tema.texto)
            if !constructor.nombreJuego.isEmpty {
                Text(constructor.nombreJuego)
                    .foregroundStyle(tema.texto2)
            }
            if constructor.enMarcha {
                ProgressView(
                    value: Double(constructor.porcentaje),
                    total: 100)
                Text("\(constructor.porcentaje) %"
                     + (constructor.enCola > 0
                        ? " · en cola: \(constructor.enCola)"
                        : ""))
                    .font(.caption)
                    .foregroundStyle(tema.texto2)
                    .monospacedDigit()
            }
            if constructor.esperandoPermiso {
                Text("Hace falta descargar el kit de "
                     + "construcción de este juego. Sin tu "
                     + "sí, la cola no sigue.")
                    .font(.subheadline)
                    .foregroundStyle(tema.texto2)
                Button("Permitir descargar kits de construcción") {
                    constructor.responderPermisoKit(permitir: true)
                }
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                Button("No descargar nada", role: .cancel) {
                    constructor.responderPermisoKit(permitir: false)
                }
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tema.tarjeta,
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16)
            .stroke(tema.bordeTarjeta))
    }

    // MARK: Cabecera (Find / Sort / View / Build all / FAQ / Settings)

    private var cabecera: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(tema.primario)
                    Image(systemName: "leaf.fill")
                        .foregroundStyle(tema.hoja)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Peanuts Native")
                        .font(.headline)
                        .foregroundStyle(tema.texto)
                    Text("peanuts-native-0.2.3-1")
                        .font(.caption)
                        .foregroundStyle(tema.texto2)
                }
                Spacer()
                if tienda.configuracion.carpetaElegida {
                    Button {
                        tienda.escanear()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(tema.acento)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Volver a escanear")
                }
            }
            // HomeViews.tools (r68): sin juegos no hay
            // Buscar/Ordenar/Vista/Construir todo (eran
            // botones muertos o que solo avisaban);
            // Buscar/Ordenar desde dos juegos, Buscar
            // también con texto que limpiar, Construir
            // todo solo si construiría algo.
            let hayJuegos = !visibles.isEmpty
            let varios = visibles.count > 1
            let puedeConstruirTodo = visibles.contains {
                enFiltro($0, .faltaConstruir)
                    && $0.estado != .versionNoProbada
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if hayJuegos && (varios || !busqueda.isEmpty) {
                        botonCabecera("Buscar", icono: "magnifyingglass") {
                            buscando = true
                            // El campo nacía sin foco y había
                            // que tocarlo otra vez para teclear.
                            enfoqueBuscadorPendiente = true
                            focoBuscador = true
                        }
                    }
                    if hayJuegos && varios {
                    Menu {
                        ForEach(Orden.allCases, id: \.self) { opcion in
                            Button { ordenGuardado = opcion.rawValue } label: {
                                if opcion == orden {
                                    Label(opcion.etiqueta, systemImage: "checkmark")
                                } else { Text(opcion.etiqueta) }
                            }
                            .accessibilityAddTraits(
                                opcion == orden
                                    ? AccessibilityTraits(
                                        [.isButton, .isSelected])
                                    : .isButton)
                        }
                        Divider()
                        // El interruptor del diálogo Sort del original.
                        Toggle("Mantener Listos, Falta construir y Sin perfil aparte",
                               isOn: $agrupado)
                    } label: { etiquetaCabecera("Ordenar", icono: "arrow.up.arrow.down") }
                    }
                    if hayJuegos {
                    Menu {
                        ForEach(Vista.allCases, id: \.self) { opcion in
                            Button { vista = opcion } label: {
                                if opcion == vista {
                                    Label(opcion.rawValue, systemImage: "checkmark")
                                } else { Text(opcion.rawValue) }
                            }
                            .accessibilityAddTraits(
                                opcion == vista
                                    ? AccessibilityTraits(
                                        [.isButton, .isSelected])
                                    : .isButton)
                        }
                        // Las columnas solo se cambiaban
                        // pellizcando la cuadrícula: sin
                        // pellizco (VoiceOver, una mano,
                        // motricidad) no había forma de
                        // llegar a ellas (r88). El pellizco
                        // del original se queda.
                        if vista == .cuadricula
                            || vista == .caratulas {
                            // Carátulas dibuja base+2 (r95):
                            // «ahora N» enseñaba la base y
                            // en pantalla había N+2.
                            let columnasVista =
                                vista == .caratulas
                                ? columnas + 2 : columnas
                            Divider()
                            Button {
                                tienda.ajustes
                                    .columnasBiblioteca =
                                    max(2, columnas - 1)
                            } label: {
                                Label("Menos columnas "
                                      + "(ahora \(columnasVista))",
                                      systemImage: "minus")
                            }
                            .disabled(columnas <= 2)
                            Button {
                                tienda.ajustes
                                    .columnasBiblioteca =
                                    min(6, columnas + 1)
                            } label: {
                                Label("Más columnas "
                                      + "(ahora \(columnasVista))",
                                      systemImage: "plus")
                            }
                            .disabled(columnas >= 6)
                        }
                    } label: { etiquetaCabecera("Vista", icono: "square.grid.2x2") }
                    }
                    if hayJuegos && puedeConstruirTodo {
                        botonCabecera("Construir todo", icono: "hammer") { construirTodo() }
                    }
                    botonCabecera("Ayuda", icono: "questionmark.circle") {
                        mostrandoAyuda = true
                    }
                    botonCabecera("Ajustes", icono: "gearshape") {
                        mostrandoAjustes = true
                    }
                }
            }
        }
    }

    private var buscador: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(tema.texto2)
            // Find del original: «A game's name», solo el nombre.
            TextField("El nombre de un juego", text: $busqueda)
                .focused($focoBuscador)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: busqueda) { _, nuevo in
                    if nuevo.utf8.count > 256 {
                        busqueda = textoAcotado(nuevo, maximo: 256)
                    }
                }
            if !busqueda.isEmpty {
                Button {
                    busqueda = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(tema.texto2)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Limpiar búsqueda")
            }
            Button("Cancelar") {
                busqueda = ""
                buscando = false
            }
            .foregroundStyle(tema.acento)
            // Objetivo 44 pt (r90): texto plano fuera de
            // Form medía ~22 pt de alto.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .padding(10)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tema.bordeTarjeta))
        .onAppear {
            if enfoqueBuscadorPendiente {
                enfoqueBuscadorPendiente = false
                focoBuscador = true
            }
        }
    }

    private func etiquetaCabecera(_ titulo: String, icono: String) -> some View {
        Label(titulo, systemImage: icono)
            .font(.subheadline.bold())
            .foregroundStyle(tema.texto)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tema.tarjeta, in: Capsule())
            .overlay(Capsule().stroke(tema.bordeTarjeta))
            // Objetivo 44 pt de alto (r89): la
            // píldora medía ~36 y es la navegación
            // principal; la cápsula se queda igual.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }

    private func botonCabecera(_ titulo: String, icono: String,
                               accion: @escaping () -> Void) -> some View {
        Button(action: accion) { etiquetaCabecera(titulo, icono: icono) }
    }

    /// Build all del original: encola cada juego con perfil que
    /// falta construir, uno tras otro en la cola del constructor.
    /// Sin claves/firmware avisa primero; los sin perfil y los de
    /// versión no probada no entran solos y se cuentan en el aviso.
    private func construirTodo() {
        // Disjuntos: Falta construir más Sin perfil (se cuentan como
        // saltados); quien ya construye no se reencola, y los
        // huérfanos ocultos no entran.
        // Un listo sin perfil (kit instalado) ya se juega:
        // contarlo como pendiente lo saltaba como «sin
        // perfil» y el aviso decía «Encolados: 0 de 1» de
        // un juego que no falta construir (r33).
        let pendientes = visibles.filter {
            enFiltro($0, .faltaConstruir)
                || (enFiltro($0, .sinPerfil) && !$0.estaListo)
        }
        if !tienda.configuracion.carpetaElegida {
            aviso = "Elige primero tu carpeta de juegos."
            return
        }
        if !tienda.clavesImportadas || !tienda.firmwareImportado {
            aviso = "Antes de construir hacen falta tus claves (prod.keys) "
                + "y tu firmware. Añádelos en Importar."
            return
        }
        if pendientes.isEmpty {
            aviso = visibles.isEmpty
                ? "No se encontró ningún juego en tu carpeta."
                : "No falta construir ningún juego."
            return
        }
        var encolados = 0
        var saltados: [String] = []
        var primerMotivo: String?
        for juego in pendientes {
            if !juego.tienePerfil {
                saltados.append("\(juego.catalogo.nombre) (sin perfil)")
                continue
            }
            if juego.estado == .versionNoProbada {
                saltados.append("\(juego.catalogo.nombre) (versión no probada: "
                                + "constrúyelo desde su página)")
                continue
            }
            if let motivo = encolarConstruccion(juego) {
                primerMotivo = primerMotivo ?? motivo
                saltados.append(juego.catalogo.nombre)
            } else {
                encolados += 1
            }
        }
        aviso = "Encolados para construir: \(encolados) de "
            + "\(pendientes.count). Los pasos están en el área Construir "
            + "de cada juego."
            // Acotado: con miles de juegos sin perfil el
            // aviso era una alerta de megabytes con todos
            // los nombres, que congelaba al presentarse.
            + (saltados.isEmpty ? ""
               : " No entraron: "
                 + saltados.prefix(20).joined(separator: "; ")
                 + (saltados.count > 20
                    ? " y \(saltados.count - 20) más" : "")
                 + ".")
            + (primerMotivo.map { " Motivo: \($0)" } ?? "")
    }

    /// Encola un juego en el constructor real (el mismo de la página
    /// del juego); nil si entró, el motivo en español si no.
    @discardableResult
    private func encolarConstruccion(_ juego: JuegoBiblioteca) -> String? {
        // Solo Jugar necesita el entorno. Guardarlo en el puente
        // para cada juego retenía todas las copias durante el
        // proceso, aunque el constructor no las consulta.
        return ConstructorJuego.compartido.construir(
            juego: juego, tienda: tienda)
    }

    private func avisoMotor(_ juego: JuegoBiblioteca? = nil) {
        guard let juego else {
            aviso = "Elige un juego de tu biblioteca para construirlo."
            return
        }
        aviso = encolarConstruccion(juego)
            ?? "Construcción en cola en este iPhone. Los pasos están en "
                + "el área Construir de su página."
    }

    /// Toque en una tarjeta, como el original: jugar o construir.
    private func accionPrincipal(_ juego: JuegoBiblioteca) {
        // Doble toque mientras la ventana se presenta: el
        // segundo resincronizaba mods/trucos y dejaba un
        // aviso falso («ya está preparado») bajo la ventana.
        guard !jugando else { return }
        if juego.estaListo {
            // Jugar de verdad, igual que en la página del juego:
            // sincronizar mods/trucos/companion antes de leer el
            // entorno (antes la biblioteca arrancaba con el
            // overlay viejo y sin filtrar el internet de Local),
            // y no arrancar si esa sincronización falló.
            let sincronizado = [
                ModsYTrucosAplicados.sincronizarMods(
                    tienda: tienda, juegoID: juego.id),
                ModsYTrucosAplicados.sincronizarTrucos(
                    tienda: tienda, juegoID: juego.id),
                CompanionRuntime.sincronizarLineaArranque(
                    tienda: tienda, juegoID: juego.id),
            ]
            if let motivo = ModsYTrucosAplicados
                .motivoNoAplicado(sincronizado) {
                aviso = motivo
                return
            }
            let juegoFresco = tienda.biblioteca.first {
                $0.id == juego.id
            } ?? juego
            let env: String = CatalogoInterruptores.fusionando(
                entornoExtra: juegoFresco.ajustes.entornoExtra,
                sobre: CatalogoInterruptores.envTxt(
                    global: tienda.ajustes.interruptoresGlobales,
                    juego: juegoFresco.ajustes.interruptores),
                amiibo: juegoFresco.ajustes.amiiboEfectivo(
                    global: tienda.ajustes.amiiboGlobal),
                titleID: juegoFresco.catalogo.titleID)
            // Hora concreta, CRT y DRS por rango antes de las líneas
            // del jugador, que ganan (settingsEnv), igual que en la
            // página del juego.
            let envParidad: String = (
                LineasArranqueParidad.lineas(
                    juego: juegoFresco.ajustes, global: tienda.ajustes)
                + [env]).filter { !$0.isEmpty }
                .joined(separator: "\n")
            // Ready (r79): idJugador asegurado y
            // localPlay (ausente = "") dentro de
            // ArranqueJuego.lineasLocal; el consumo
            // solo si el armado casa con este juego.
            let localArranque = ArranqueJuego.lineasLocal(
                tienda: tienda, juego: juegoFresco)
            let resultado = ArranqueJuego.preparar(
                juego: juegoFresco,
                carpetaJuegos: tienda.urlCarpetaJuegosParaJugar(),
                envTxt: envParidad,
                ajustesGlobales: tienda.ajustes,
                lineasLocal: localArranque.lineas,
                consumirLocal: localArranque.consumir)
            if resultado.correcto {
                // El tiempo jugado empieza a contar con el juego en
                // pantalla (TiempoJugado, PlayTime); al cerrar la
                // ventana lo para el onChange de `jugando`.
                TiempoJugado.compartido.empezar(juegoID: juegoFresco.id)
                jugando = true
            } else {
                aviso = resultado.mensaje
            }
        } else if !juego.tienePerfil {
            paginaJuegoID = juego.id
        } else if !tienda.clavesImportadas || !tienda.firmwareImportado {
            aviso = "Antes de construir hacen falta tus claves (prod.keys) y tu "
                + "firmware. Añádelos en Importar."
        } else if juego.estado == .versionNoProbada {
            confirmarConstruirIgualmente = juego
        } else {
            avisoMotor(juego)
        }
    }

    // MARK: Filtros (All / Building / Ready / Build needed / Sin perfil)

    @ViewBuilder
    private func filtros(_ r: Resumen) -> some View {
        // Chips de HomeFilters y, si hay huérfanos, su interruptor
        // «N ocultos · Mostrar/Ocultar» en la misma fila, como el
        // original; sin chips ni huérfanos no hay fila.
        if !r.chips.isEmpty || r.huerfanosOcultos > 0 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(r.chips, id: \.self) { opcion in
                        Button { filtro = opcion } label: {
                            Text("\(opcion.rawValue) \(r.cuentas[opcion] ?? 0)")
                                .font(.subheadline.bold())
                                .foregroundStyle(r.filtro == opcion
                                                 ? tema.sobrePrimario : tema.texto)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(r.filtro == opcion
                                            ? tema.primario : tema.tarjeta,
                                            in: Capsule())
                                .overlay(Capsule().stroke(tema.bordeTarjeta))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        // Elegido solo por color: a
                        // VoiceOver ningún chip decía
                        // ser el filtro puesto (r42/r43).
                        .accessibilityAddTraits(
                            r.filtro == opcion
                                ? AccessibilityTraits(
                                    [.isButton, .isSelected])
                                : .isButton)
                    }
                    if r.huerfanosOcultos > 0 {
                        Button { mostrarHuerfanos.toggle() } label: {
                            Text(textoCantidad(r.huerfanosOcultos,
                                           "oculto", "ocultos")
                             + " · "
                                 + (mostrarHuerfanos ? "Ocultar" : "Mostrar"))
                                .font(.subheadline.bold())
                                .foregroundStyle(tema.acento)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(tema.tarjeta, in: Capsule())
                                .overlay(Capsule().stroke(tema.bordeTarjeta))
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityAddTraits(
                            mostrarHuerfanos
                                ? AccessibilityTraits(
                                    [.isButton, .isSelected])
                                : .isButton)
                    }
                }
            }
        }
    }

    // MARK: Salto por letra

    /// Letra bajo la que se archiva un nombre (`HomeOrder.letter`): la
    /// primera letra o dígito; A-Z en mayúscula sin acento, y dígitos y
    /// todo lo demás bajo «#».
    private func letra(de nombre: String) -> String {
        // HomeOrder.letter tal cual (r28): recorre
        // unidades UTF-16 como charAt de Java, dígito solo
        // decimal (Character.isDigit) y NFD canónico, no
        // folding. Antes «²…» caía en # sin mirar la letra
        // siguiente (isNumber incluye superíndices) y
        // æ/ø/ﬁ se archivaban distinto que en el original.
        for unidad in nombre.utf16 {
            guard let escalar = Unicode.Scalar(UInt32(unidad))
            else { continue }
            if CharacterSet.decimalDigits.contains(escalar) {
                return "#"
            }
            // isLetter de Java es solo L: letters de
            // Foundation es L+M y una marca inicial
            // archivaba en # (U+0301, r57) o, si era Mc
            // (U+093E, que nonBaseCharacters no quita),
            // también, donde allí se salta y manda la
            // letra siguiente (r59).
            if [.uppercaseLetter, .lowercaseLetter,
                .titlecaseLetter, .modifierLetter,
                .otherLetter].contains(
                    escalar.properties.generalCategory) {
                let descompuesta = String(escalar)
                    .decomposedStringWithCanonicalMapping
                guard let primero = descompuesta
                    .unicodeScalars.first
                else { return "#" }
                let mayuscula = String(primero).uppercased()
                if mayuscula.count == 1,
                   let valor = mayuscula.unicodeScalars
                       .first?.value,
                   valor >= 65, valor <= 90 {
                    return mayuscula
                }
                return "#"
            }
        }
        return "#"
    }

    private func railLetras(lector: ScrollViewProxy,
                            juegos: [JuegoBiblioteca]) -> some View {
        // Las letras que hay, en el orden de la lista (HomeOrder.letters).
        var letras: [String] = []
        for juego in juegos {
            let letra = letra(de: juego.catalogo.nombre)
            if !letras.contains(letra) { letras.append(letra) }
        }
        // LetterRail.show lo retira con menos de tres
        // letras: 24 juegos de una o dos letras enseñaban
        // aquí un rail que salta a donde ya estás.
        guard letras.count >= 3 else {
            return AnyView(EmptyView())
        }
        // Desplazable y acotado: 27 letras en horizontal
        // (o Dynamic Type enorme) pasaban del alto y las
        // de los extremos quedaban fuera e intocables.
        return AnyView(ScrollView(showsIndicators: false) {
        VStack(spacing: 2) {
            ForEach(letras, id: \.self) { letra in
                Button(letra) {
                    if let destino = juegos.first(where: {
                        self.letra(de: $0.catalogo.nombre) == letra
                    }) {
                        withAnimation {
                            lector.scrollTo("juego-\(destino.id)", anchor: .top)
                        }
                    }
                }
                .font(.caption2.bold())
                .foregroundStyle(tema.acento)
                .frame(minWidth: 24, minHeight: 24)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        }
        .containerRelativeFrame(.vertical) { alto, _ in
            alto * 0.92
        }
        .fixedSize(horizontal: true, vertical: false)
        .background(tema.tarjeta.opacity(0.85), in: Capsule())
        .padding(.trailing, 4))
    }

    // MARK: Contenido

    @ViewBuilder
    private func contenido(_ r: Resumen) -> some View {
        if !tienda.configuracion.carpetaElegida {
            estadoVacio(
                titulo: "Elige tu carpeta de juegos",
                texto: "La carpeta donde guardas tus juegos, con una subcarpeta "
                    + "por juego o los archivos NSP, XCI, NSZ o XCZ dentro. "
                    + "La app los leerá de ahí para tu biblioteca.",
                boton: "Elegir carpeta") { eligiendoCarpeta = true }
        } else if tienda.biblioteca.isEmpty && !tienda.escaneando {
            estadoVacio(
                titulo: "No se encontró ningún juego",
                texto: "En «\(tienda.configuracion.nombreCarpetaJuegos ?? "tu carpeta")» "
                    + "no hay archivos NSP, XCI, NSZ, XCZ ni .nup, ni "
                    + "subcarpetas por ID del juego. Revisa la carpeta "
                    + "o elige otra.",
                boton: "Elegir otra carpeta") { eligiendoCarpeta = true }
        } else if tienda.biblioteca.isEmpty && tienda.escaneando {
            // Primer escaneo: el aviso «Escaneando…» de
            // arriba ya lo dice; sin esta rama caía en el
            // vacío de abajo y enseñaba «Ningún juego
            // está en este filtro» mientras aún buscaba
            // (r98).
            EmptyView()
        } else if r.visiblesVacio && r.huerfanosOcultos > 0 {
            // Todo lo que hay son huérfanos ocultos: se dice y se
            // ofrece mostrarlos, no una biblioteca vacía a secas.
            VStack(alignment: .leading, spacing: 10) {
                Text("Ningún juego de tu carpeta está a la vista. "
                     + "Hay \(r.huerfanosOcultos) que ya no se encontraron "
                     + "en el último escaneo y están ocultos.")
                    .foregroundStyle(tema.texto2)
                Button("Mostrar los ocultos") { mostrarHuerfanos = true }
                    .foregroundStyle(tema.acento)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .padding(.top, 24)
        } else if r.juegos.isEmpty {
            // Sin resultados: una frase y Limpiar, como el noHit del
            // original, no una página vacía.
            VStack(alignment: .leading, spacing: 10) {
                // Búsqueda y filtro a la vez (r94): el
                // texto solo miraba la búsqueda y decía
                // «Ningún juego se llama así» de un
                // juego que sí existe pero está fuera
                // del filtro puesto (el Catálogo ya lo
                // distinguía; Biblioteca no).
                Text(ModKits.recortarJava(busqueda).isEmpty
                     ? (r.filtro == .listos
                        ? "Todavía no hay juegos listos. Construye uno y aparecerá aquí con su marca verde."
                        : "Ningún juego está en este filtro.")
                     : r.filtro != .todos
                        ? "Ningún juego de esta búsqueda está en el filtro «\(r.filtro.rawValue)»."
                        : "Ningún juego se llama así.")
                    .foregroundStyle(tema.texto2)
                if !busqueda.isEmpty {
                    Button("Limpiar búsqueda") { busqueda = "" }
                        .foregroundStyle(tema.acento)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                if r.filtro != .todos {
                    Button("Ver todos los juegos") {
                        filtro = .todos
                    }
                    .foregroundStyle(tema.acento)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }
            .padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                if vista != .fila && vista != .carrusel,
                   let ultimo = r.continuar {
                    estante(titulo: "Continuar", juegos: [ultimo])
                }
                vistaActual(r.juegos)
            }
        }
    }

    private func estadoVacio(titulo: String, texto: String, boton: String,
                             accion: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "folder.badge.questionmark")
                .font(.largeTitle)
                .foregroundStyle(tema.acento)
            Text(titulo).font(.title3.bold()).foregroundStyle(tema.texto)
            Text(texto).foregroundStyle(tema.texto2)
            Button(action: accion) {
                Label(boton, systemImage: "folder")
                    .font(.headline)
                    .foregroundStyle(tema.sobrePrimario)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(tema.primario, in: Capsule())
            }
            if tienda.configuracion.carpetaElegida {
                Button("Volver a escanear") { tienda.escanear() }
                    .foregroundStyle(tema.acento)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(tema.bordeTarjeta))
        .padding(.top, 12)
    }

    private func estante(titulo: String, juegos: [JuegoBiblioteca]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(titulo).font(.headline).foregroundStyle(tema.texto)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(juegos) { juego in
                        tarjetaTactil(juego, compacta: true)
                            .frame(width: 120)
                    }
                }
            }
        }
    }

    /// Columnas de Cuadrícula/Carátulas; el pellizco las cambia, como el
    /// HomePinch del original, y se recuerda en ajustes.
    private var columnas: Int { min(6, max(2, tienda.ajustes.columnasBiblioteca)) }

    private var pellizcoColumnas: some Gesture {
        MagnificationGesture().onEnded { escala in
            if escala > 1.15 {
                tienda.ajustes.columnasBiblioteca = max(2, columnas - 1)
            } else if escala < 0.87 {
                tienda.ajustes.columnasBiblioteca = min(6, columnas + 1)
            }
        }
    }

    @ViewBuilder
    private func vistaActual(_ juegos: [JuegoBiblioteca]) -> some View {
        switch vista {
        case .cuadricula:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14),
                                     count: columnas),
                      spacing: 14) {
                ForEach(juegos) { juego in
                    tarjetaTactil(juego).id("juego-\(juego.id)")
                }
            }
            .simultaneousGesture(pellizcoColumnas)
        case .caratulas:
            // Covers del original: muchas carátulas pequeñas, sin nombre.
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8),
                                     count: columnas + 2),
                      spacing: 8) {
                ForEach(juegos) { juego in
                    CaratulaJuego(juego: juego)
                        .onTapGesture { accionPrincipal(juego) }
                        .onLongPressGesture { paginaJuegoID = juego.id }
                    .contextMenu {
                        Button("Página del juego") { paginaJuegoID = juego.id }
                        // La acción principal también aquí,
                        // como en la cuadrícula: en
                        // Carátulas/Carrusel/Compacta el menú
                        // no dejaba jugar ni construir.
                        Button(juego.estaListo ? "Jugar"
                               : juego.tienePerfil ? "Construir" : "Abrir") {
                            accionPrincipal(juego)
                        }
                        if tienda.idsHuerfanos.contains(juego.id) {
                            Button("Quitar de la biblioteca", role: .destructive) {
                                confirmarQuitar = juego
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(juego.catalogo.nombre)
                    .accessibilityValue(juego.textoEstado)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(
                        "Toca dos veces para jugar o construir; "
                        + "mantén pulsado para la página del juego")
                    .id("juego-\(juego.id)")
                }
            }
            .simultaneousGesture(pellizcoColumnas)
        case .compacta:
            LazyVStack(spacing: 8) {
                ForEach(juegos) { juego in
                    filaTactil(juego).id("juego-\(juego.id)")
                }
            }
        case .fila:
            vistaFila(juegos)
        case .carrusel:
            vistaCarrusel(juegos)
        }
    }

    /// Row del original: tira horizontal con el elegido grande.
    private func vistaFila(_ juegos: [JuegoBiblioteca]) -> some View {
        let elegido = juegos.first { $0.id == seleccionadoID } ?? juegos.first
        return VStack(alignment: .leading, spacing: 14) {
            if let elegido {
                // Dynamic Type enorme: carátula de 150 y
                // textos en columna; en fila, en pantalla
                // pequeña, el nombre y los tres botones se
                // aplastaban en la franja que quedaba.
                let disposicion = tamanoTexto.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading,
                                             spacing: 16))
                    : AnyLayout(HStackLayout(alignment: .top,
                                             spacing: 16))
                disposicion {
                    CaratulaJuego(juego: elegido)
                        .frame(width: 150, height: 150)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(elegido.catalogo.nombre)
                            .font(.title3.bold()).foregroundStyle(tema.texto)
                        Text(elegido.textoEstado)
                            .font(.subheadline.bold())
                            .foregroundStyle(elegido.estaListo ? tema.hoja : tema.texto)
                        Text(elegido.textoVersion)
                            .font(.subheadline).foregroundStyle(tema.texto2)
                        let botones = tamanoTexto.isAccessibilitySize
                            ? AnyLayout(VStackLayout(
                                alignment: .leading, spacing: 10))
                            : AnyLayout(HStackLayout(spacing: 10))
                        botones {
                            Button(elegido.estaListo ? "Jugar"
                                   : elegido.tienePerfil
                                       ? "Construir" : "Abrir") {
                                accionPrincipal(elegido)
                            }
                            .font(.headline)
                            .foregroundStyle(tema.sobrePrimario)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(tema.primario, in: Capsule())
                            // Objetivo 44 pt (r91): la
                            // píldora medía ~42 y los dos
                            // botones de texto ~22; no hay
                            // fila de Form que los cubra.
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            Button("Página del juego") { paginaJuegoID = elegido.id }
                                .foregroundStyle(tema.acento)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            if tienda.idsHuerfanos.contains(elegido.id) {
                                Button("Quitar de la biblioteca",
                                       role: .destructive) {
                                    confirmarQuitar = elegido
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                        }
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(juegos) { juego in
                        Button { seleccionadoID = juego.id } label: {
                            CaratulaJuego(juego: juego)
                                .frame(width: 76, height: 76)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10)
                                        .stroke(juego.id == elegido?.id
                                                ? tema.primario : Color.clear,
                                                lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(juego.catalogo.nombre)
                        // Estado y elegido también a
                        // VoiceOver: iban solo por el
                        // marco de color (r42) y quien
                        // no lo ve no sabía cuál estaba
                        // elegido ni si estaba listo.
                        .accessibilityValue(juego.textoEstado)
                        .accessibilityAddTraits(
                            juego.id == elegido?.id
                                ? AccessibilityTraits(
                                    [.isButton, .isSelected])
                                : .isButton)
                    }
                }
            }
        }
    }

    /// Carousel del original: elegido grande en el centro, con snap.
    private func vistaCarrusel(_ juegos: [JuegoBiblioteca]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 16) {
                ForEach(juegos) { juego in
                    VStack(spacing: 10) {
                        CaratulaJuego(juego: juego)
                            .frame(width: 220, height: 220)
                        Text(juego.catalogo.nombre)
                            .font(.headline).foregroundStyle(tema.texto)
                            .multilineTextAlignment(.center)
                            // Accesible (r92): a 2 líneas
                            // el nombre se cortaba justo
                            // a quien más grande lo lee.
                            .lineLimit(tamanoTexto
                                .isAccessibilitySize ? nil : 2)
                        Text(juego.textoEstado)
                            .font(.subheadline.bold())
                            .foregroundStyle(juego.estaListo ? tema.hoja : tema.texto2)
                    }
                    .frame(width: 240)
                    .onTapGesture { accionPrincipal(juego) }
                    .onLongPressGesture { paginaJuegoID = juego.id }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(juego.catalogo.nombre)
                    .accessibilityValue(juego.textoEstado)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(
                        "Toca dos veces para jugar o construir; "
                        + "mantén pulsado para la página del juego")
                    .contextMenu {
                        Button("Página del juego") { paginaJuegoID = juego.id }
                        // La acción principal también aquí,
                        // como en la cuadrícula: en
                        // Carátulas/Carrusel/Compacta el menú
                        // no dejaba jugar ni construir.
                        Button(juego.estaListo ? "Jugar"
                               : juego.tienePerfil ? "Construir" : "Abrir") {
                            accionPrincipal(juego)
                        }
                        if tienda.idsHuerfanos.contains(juego.id) {
                            Button("Quitar de la biblioteca", role: .destructive) {
                                confirmarQuitar = juego
                            }
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 40)
        }
        .scrollTargetBehavior(.viewAligned)
    }

    private func tarjetaTactil(_ juego: JuegoBiblioteca,
                               compacta: Bool = false) -> some View {
        TarjetaJuego(juego: juego, compacta: compacta)
            .contentShape(Rectangle())
            .onTapGesture { accionPrincipal(juego) }
            .onLongPressGesture { paginaJuegoID = juego.id }
            // Un solo elemento botón para VoiceOver: sin
            // esto la tarjeta eran carátula, nombre, estado
            // y versión sueltos y nada decía que se puede
            // tocar (ni que mantener abre la página).
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(juego.catalogo.nombre)
            .accessibilityValue(juego.textoEstado)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(
                "Toca dos veces para jugar o construir; "
                + "mantén pulsado para la página del juego")
        .contextMenu {
            Button("Página del juego") { paginaJuegoID = juego.id }
            Button(juego.estaListo ? "Jugar"
                   : juego.tienePerfil ? "Construir" : "Abrir") {
                accionPrincipal(juego)
            }
            if tienda.idsHuerfanos.contains(juego.id) {
                Button("Quitar de la biblioteca", role: .destructive) {
                    confirmarQuitar = juego
                }
            }
        }
    }

    private func filaTactil(_ juego: JuegoBiblioteca) -> some View {
        FilaJuego(juego: juego)
            .contentShape(Rectangle())
            .onTapGesture { accionPrincipal(juego) }
            .onLongPressGesture { paginaJuegoID = juego.id }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(juego.catalogo.nombre)
            .accessibilityValue(juego.textoEstado)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(
                "Toca dos veces para jugar o construir; "
                + "mantén pulsado para la página del juego")
        .contextMenu {
            Button("Página del juego") { paginaJuegoID = juego.id }
            Button(juego.estaListo ? "Jugar"
                   : juego.tienePerfil ? "Construir" : "Abrir") {
                accionPrincipal(juego)
            }
            if tienda.idsHuerfanos.contains(juego.id) {
                Button("Quitar de la biblioteca", role: .destructive) {
                    confirmarQuitar = juego
                }
            }
        }
    }
}

/// Carátula real leída de la carpeta del jugador; si no trae ninguna,
/// marcador con el tema y las iniciales, como el hueco del original.
struct CaratulaJuego: View {
    @EnvironmentObject var tienda: Tienda
    let juego: JuegoBiblioteca

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

    /// Nuevo (`HomeOrder.isNew` + `Library.isNew`): visto hace menos
    /// de 14 días, nunca arrancado, con perfil y sin construir; la
    /// marca va hasta su primer arranque.
    private var esNuevo: Bool {
        guard juego.tienePerfil, juego.estado != .construyendo,
              juego.ultimoJugado == nil else { return false }
        let edad = Date().timeIntervalSince(juego.fechaAnadido)
        return edad >= 0 && edad < 14 * 24 * 60 * 60
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let datos = tienda.caratulas[juego.id],
               let imagen = AmiiboBase.imagenAcotada(
                datos, maximoLado: 512) {
                RoundedRectangle(cornerRadius: 10)
                    .fill(tema.tinte)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        Image(uiImage: imagen)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(tema.tinte)
                    .aspectRatio(1, contentMode: .fit)
                VStack(spacing: 4) {
                    Image(systemName: "gamecontroller.fill")
                        .font(.title)
                        .foregroundStyle(tema.acento)
                    Text(iniciales)
                        .font(.caption.bold())
                        .foregroundStyle(tema.texto2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if juego.estaListo {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(tema.hoja)
                    .background(Circle().fill(tema.tarjeta))
                    .padding(6)
            } else if juego.estado == .versionNoProbada {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(tema.peligro)
                    .background(Circle().fill(tema.tarjeta))
                    .padding(6)
            }
        }
        .overlay(alignment: .topLeading) {
            if esNuevo {
                Text("Nuevo")
                    .font(.caption2.bold())
                    .foregroundStyle(tema.sobrePrimario)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(tema.primario, in: Capsule())
                    .padding(6)
            }
        }
    }

    private var iniciales: String {
        juego.catalogo.nombre
            .split(separator: " ")
            .prefix(2)
            .compactMap { $0.first.map(String.init) }
            .joined()
            .uppercased()
    }
}

/// Tarjeta de la biblioteca: carátula, nombre, estado y versión.
struct TarjetaJuego: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dynamicTypeSize) private var tamanoTexto
    let juego: JuegoBiblioteca
    var compacta: Bool = false

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CaratulaJuego(juego: juego)
            Text(juego.catalogo.nombre)
                .font(compacta ? .caption.bold() : .subheadline.bold())
                .foregroundStyle(tema.texto)
                .lineLimit(tamanoTexto.isAccessibilitySize
                           ? nil : 2)
                .multilineTextAlignment(.leading)
            if !compacta {
                HStack(spacing: 6) {
                    Image(systemName: juego.estaListo
                          ? "checkmark.circle.fill" : "hammer.circle")
                        .foregroundStyle(juego.estaListo ? tema.hoja : tema.peligro)
                    Text(juego.textoEstado)
                        .font(.caption.bold())
                        .foregroundStyle(juego.estaListo ? tema.hoja : tema.texto2)
                }
                Text(juego.textoVersion)
                    .font(.caption)
                    .foregroundStyle(tema.texto2)
                    .lineLimit(tamanoTexto.isAccessibilitySize
                               ? nil : 2)
                if juego.tiempoJugadoSegundos > 0 {
                    Text("Jugado: \(textoTiempo(juego.tiempoJugadoSegundos))")
                        .font(.caption)
                        .foregroundStyle(tema.texto2)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(tema.bordeTarjeta))
    }
}

/// Fila de la vista compacta: carátula pequeña, nombre, estado, tiempo jugado.
struct FilaJuego: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dynamicTypeSize) private var tamanoTexto
    let juego: JuegoBiblioteca

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

    var body: some View {
        HStack(spacing: 12) {
            CaratulaJuego(juego: juego)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(juego.catalogo.nombre)
                    .font(.subheadline.bold())
                    .foregroundStyle(tema.texto)
                    // Accesible (r92): 1 línea cortaba
                    // nombre y estado en Compacta.
                    .lineLimit(tamanoTexto.isAccessibilitySize
                               ? nil : 1)
                Text("\(juego.textoEstado) · \(juego.textoVersion)")
                    .font(.caption)
                    .foregroundStyle(tema.texto2)
                    .lineLimit(tamanoTexto.isAccessibilitySize
                               ? nil : 1)
                if juego.tiempoJugadoSegundos > 0 {
                    Text("Jugado: \(textoTiempo(juego.tiempoJugadoSegundos))")
                        .font(.caption)
                        .foregroundStyle(tema.texto2)
                }
            }
            Spacer()
            Image(systemName: juego.estaListo
                  ? "checkmark.circle.fill" : "chevron.right")
                .foregroundStyle(juego.estaListo ? tema.hoja : tema.texto2)
        }
        .padding(10)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(tema.bordeTarjeta))
    }
}

/// Ayuda (FAQ) de la cabecera, con las respuestas del original traducidas.
struct AyudaBibliotecaView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dismiss) private var cerrar

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

    var body: some View {
        NavigationStack {
            List {
                Section("Primeros pasos") {
                    Text("Añade tus claves (prod.keys), tu firmware y tu carpeta de juegos en la configuración inicial. Solo tus propios archivos, volcados de tu consola: la app no contiene ni descarga claves, firmware ni juegos.")
                    Text("Cada juego se construye una vez en el propio iPhone: la app reescribe su código y traduce sus shaders a Metal. En Android tarda de 5 a 40 minutos según el juego; al terminar, la carátula lleva la marca verde de Listo.")
                }
                Section("Versiones") {
                    Text("Cada juego tiene una versión con perfil, la que la app sabe construir. Si tu copia es otra versión, la app te avisa antes de construir igualmente.")
                }
                Section("Espacio") {
                    Text("Al construir se crea una segunda copia del juego y durante el proceso conviven las dos. Cuando esté listo puedes borrar el archivo original y quedarte con el construido.")
                }
                Section("Comprobación") {
                    LabeledContent("Claves", value: tienda.clavesImportadas ? "Añadidas" : "Faltan")
                    LabeledContent("Firmware", value: tienda.firmwareImportado ? "Añadido" : "Falta")
                    LabeledContent("Carpeta de juegos",
                                   value: tienda.configuracion.nombreCarpetaJuegos ?? "Sin elegir")
                    LabeledContent("Juegos encontrados", value: "\(juegosEncontrados(tienda))")
                    Text("Para jugar hará falta el JIT de LiveContainer y la memoria ampliada activada.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.temaFormulario()
            .navigationTitle("Ayuda")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { cerrar() }
                }
            }
        }
        .tint(tema.acento)
    }
}

// MARK: - Importar / construir

struct ImportarView: View {
    @EnvironmentObject var tienda: Tienda
    /// Kit del feed en curso en Ajustes (r97): abrir
    /// la configuración inicial cambia la raíz y
    /// destruye Ajustes, y el segundo sí de un kit
    /// sin firmar se perdería con los kits bloqueados.
    @ObservedObject private var trabajoKits =
        TrabajoKitsUI.compartido
    @State private var eligiendo: Selector?
    @State private var aviso: String?
    @State private var confirmarQuitarKit: String?

    enum Selector: String, Identifiable {
        case carpeta, kit
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Primera vez") {
                    LabeledContent("Claves (prod.keys)",
                                   value: tienda.configuracion.nombreClaves ?? "Faltan")
                    LabeledContent("Firmware",
                                   value: tienda.configuracion.nombreFirmware ?? "Falta")
                    LabeledContent("Carpeta de juegos",
                                   value: tienda.configuracion.nombreCarpetaJuegos ?? "Sin elegir")
                    Button("Abrir la configuración inicial") {
                        tienda.reabrirConfiguracion()
                    }
                    .disabled(trabajoKits.instalando != nil
                              || trabajoKits.esperandoSi)
                    if trabajoKits.instalando != nil
                        || trabajoKits.esperandoSi {
                        Text("Un kit se está descargando o espera tu sí en Ajustes: termina eso antes de abrir la configuración inicial, o ese sí se perdería.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Solo tus propios archivos, volcados de tu consola. La app no contiene ni descarga claves, firmware ni juegos.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Juegos") {
                    Button("Elegir carpeta de juegos") { eligiendo = .carpeta }
                    Button("Volver a escanear la carpeta") { tienda.escanear() }
                        .disabled(!tienda.configuracion.carpetaElegida || tienda.escaneando)
                    SenalEscaneo()
                    LabeledContent("Juegos encontrados",
                                   value: "\(juegosEncontrados(tienda))")
                    Text("Se detectan NSP, XCI, NSZ, XCZ y .nup, subcarpetas por ID del juego y carpetas volcadas (romfs/exefs). Al construir, la app reescribe el código del juego y traduce sus shaders a Metal en el propio iPhone.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Kits de construcción (.pnk)") {
                    if tienda.ajustes.kitsImportados.isEmpty {
                        Text("Ningún kit importado todavía.")
                            .foregroundStyle(.secondary)
                    } else {
                        // Quitar de la lista (r93): un kit
                        // importado por error quedaba
                        // registrado para siempre y el
                        // constructor podía elegirlo; solo
                        // se podía sustituir por otro con
                        // el mismo nombre.
                        ForEach(tienda.ajustes.kitsImportados, id: \.self) { kit in
                            HStack {
                                Text(URL(fileURLWithPath: kit)
                                    .lastPathComponent)
                                Spacer()
                                Button(role: .destructive) {
                                    confirmarQuitarKit = kit
                                } label: {
                                    Image(systemName: "trash")
                                        .frame(minWidth: 44,
                                               minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel(
                                    "Quitar de la lista el kit "
                                    + URL(fileURLWithPath: kit)
                                        .lastPathComponent)
                            }
                        }
                    }
                    Button("Importar kit firmado") { eligiendo = .kit }
                    Text("Los kits dicen cómo construir y ejecutar cada juego y van firmados; un juego puede recibir arreglo sin esperar a una versión nueva de la app. Nada se descarga sin tu permiso.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.temaFormulario()
            .navigationTitle("Importar")
            .fileImporter(isPresented: Binding(
                            get: { eligiendo != nil },
                            set: { if !$0 { eligiendo = nil } }),
                          allowedContentTypes: eligiendo == .carpeta ? [.folder] : [.item],
                          allowsMultipleSelection: false) { resultado in
                let destino = eligiendo
                eligiendo = nil
                switch resultado {
                case .success(let urls):
                    guard let url = urls.first else {
                        aviso = "El selector no devolvió ningún archivo. "
                            + "Inténtalo de nuevo."
                        return
                    }
                    switch destino {
                    case .carpeta:
                        tienda.registrarCarpetaJuegos(url)
                    case .kit:
                        aviso = Self.importarKit(url, tienda: tienda).mensaje
                    case nil:
                        aviso = "No se supo qué ibas a importar. "
                            + "Elige de nuevo la carpeta o el kit."
                    }
                case .failure(let error):
                    aviso = mensajeErrorSelector(
                        error,
                        que: destino == .kit ? "el kit" : "la carpeta de juegos")
                }
            }
            .alert("Importar", isPresented: Binding(
                        get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
                Button("Vale", role: .cancel) {}
            } message: { Text(aviso ?? "") }
            .confirmationDialog(
                "¿Quitar este kit de la lista?",
                isPresented: Binding(
                    get: { confirmarQuitarKit != nil },
                    set: { if !$0 { confirmarQuitarKit = nil } }),
                titleVisibility: .visible) {
                Button("Seguir con el kit", role: .cancel) {}
                Button("Quitar de la lista", role: .destructive) {
                    if let kit = confirmarQuitarKit {
                        tienda.ajustes.kitsImportados
                            .removeAll { $0 == kit }
                    }
                    confirmarQuitarKit = nil
                }
            } message: {
                Text("«\(confirmarQuitarKit.map {
                    URL(fileURLWithPath: $0).lastPathComponent
                } ?? "")» deja de estar registrado y el "
                     + "constructor ya no lo elegirá. El "
                     + "archivo sigue en la app: importarlo "
                     + "otra vez lo vuelve a registrar.")
            }
        }
    }

    /// Importa un kit `.pnk`: lo copia a Application Support/kits con el
    /// acceso de seguridad del selector, lo verifica con el verificador
    /// de kits (tier y lo que falte, `missing`) y registra su ruta.
    /// Si ya existe el mismo kit (mismos bytes), avisa y
    /// no lo copia de nuevo; si es otro con el mismo
    /// nombre, lo sustituye: sin eso, actualizar un kit
    /// a mano era imposible (no hay borrar kit) y el
    /// viejo seguía registrado como si fuera el nuevo.
    /// Compartido con el área Construir de la página del
    /// juego («Usar un archivo de kit…» de la tarjeta):
    /// devuelve el aviso para que cada pantalla lo enseñe.
    static func importarKit(_ url: URL, tienda: Tienda)
        -> (mensaje: String, registrado: Bool) {
        guard minusculasASCII(url.pathExtension) == "pnk" else {
            return ("Eso no es un kit .pnk.", false)
        }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let base = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask).first
        else {
            return ("No se pudo abrir la carpeta de la app para guardar el kit.", false)
        }
        let carpeta = base.appendingPathComponent("kits", isDirectory: true)
        // kits/ como enlace: importar escribía el .pnk en la
        // carpeta apuntada (FeedKits ya lo rechazaba al
        // instalar; esta vía manual no lo miraba).
        guard !PartidasJuegoView.esEnlace(carpeta) else {
            return ("En la app, kits/ es un enlace simbólico: "
                + "no se ha importado ni registrado el kit. "
                + "Quita el enlace y deja una carpeta de verdad.", false)
        }
        let destino = carpeta.appendingPathComponent(url.lastPathComponent)
        // Mismo tope que un kit del feed: copiar sin límite
        // llenaba el disco con cualquier archivo renombrado
        // a .pnk y bloqueaba la app mientras tanto.
        guard let datosKit = url.datosSiNoPasaDe(64 << 20) else {
            return ("Ese kit pesa más de 64 MiB o no se pudo "
                + "leer: no se ha copiado.", false)
        }
        var sustituyendo = false
        if FileManager.default.fileExists(atPath: destino.path) {
            // Una carpeta o un enlace con ese nombre no es
            // un kit: registrarlo dejaba un kit fantasma
            // que al construir se descartaba en silencio.
            var esDirectorio: ObjCBool = false
            _ = FileManager.default.fileExists(
                atPath: destino.path, isDirectory: &esDirectorio)
            guard !esDirectorio.boolValue,
                  !PartidasJuegoView.esEnlace(destino) else {
                return ("En la app ya hay algo llamado "
                    + "«\(url.lastPathComponent)» que no es un "
                    + "archivo de kit, así que no se ha "
                    + "importado ni registrado.", false)
            }
            if destino.datosSiNoPasaDe(datosKit.count) == datosKit {
                // El mismo kit: su ruta queda registrada
                // (sustituye un registro viejo solo con el
                // nombre) y se avisa sin recopiar.
                tienda.ajustes.kitsImportados.removeAll {
                    $0 == url.lastPathComponent
                }
                tienda.ajustes.registrarKitImportado(destino.path)
                return ("Ese kit ya existe en la app: "
                    + "\(url.lastPathComponent). "
                    + "No se ha copiado de nuevo.", true)
            }
            // Otro kit con el mismo nombre: abajo se
            // verifica el nuevo en un temporal y solo
            // sustituye al de antes si verifica entero.
            sustituyendo = true
        }
        let resumen: String
        if sustituyendo {
            // Un kit corrupto (o sin verificar: confianza
            // ilegible, verificador sin enlazar) con el
            // mismo nombre pisaba y registraba encima del
            // bueno que ya había: se perdía el kit que
            // funcionaba por importar uno roto, y el
            // aviso lo daba por copiado. El original
            // sondea el archivo antes de instalar nada
            // (KitFile.probeKit). Sin kit previo se
            // conserva el trato de siempre (copiar y
            // registrar a la espera de verificar).
            // Sin .pnk: si la app muere verificando, el
            // temporal que quede no se confunde con un
            // kit importado al escanear kits/.
            let temporal = carpeta.appendingPathComponent(
                ".importando-\(UUID().uuidString).tmp")
            do {
                try FileManager.default.createDirectory(
                    at: carpeta, withIntermediateDirectories: true)
                try datosKit.write(to: temporal, options: .atomic)
            } catch {
                try? FileManager.default.removeItem(at: temporal)
                return (mensajeErrorArchivo(
                    error,
                    accion: "copiar el kit «\(url.lastPathComponent)» a la app",
                    consejo: "Revisa que el archivo sigue donde estaba y que "
                        + "queda espacio libre, y vuelve a importarlo."), false)
            }
            let verificacion = verificarKit(ruta: temporal.path)
            guard verificacion.correcto else {
                try? FileManager.default.removeItem(at: temporal)
                return ("No se ha sustituido el kit que ya "
                    + "tenías («\(url.lastPathComponent)»): el "
                    + "nuevo no ha verificado entero y el de "
                    + "antes queda como estaba. "
                    + verificacion.resumen, false)
            }
            do {
                _ = try FileManager.default.replaceItemAt(
                    destino, withItemAt: temporal)
            } catch {
                try? FileManager.default.removeItem(at: temporal)
                return (mensajeErrorArchivo(
                    error,
                    accion: "sustituir el kit «\(url.lastPathComponent)» en la app",
                    consejo: "Revisa que queda espacio libre y "
                        + "vuelve a importarlo; el kit de antes "
                        + "no se ha tocado."), false)
            }
            resumen = verificacion.resumen
        } else {
            do {
                try FileManager.default.createDirectory(
                    at: carpeta, withIntermediateDirectories: true)
                try datosKit.write(to: destino, options: .atomic)
            } catch {
                return (mensajeErrorArchivo(
                    error,
                    accion: "copiar el kit «\(url.lastPathComponent)» a la app",
                    consejo: "Revisa que el archivo sigue donde estaba y que "
                        + "queda espacio libre, y vuelve a importarlo."), false)
            }
            resumen = verificarKit(ruta: destino.path).resumen
        }
        // Ruta registrada (sustituye un registro viejo solo con el nombre).
        tienda.ajustes.kitsImportados.removeAll { $0 == url.lastPathComponent }
        tienda.ajustes.registrarKitImportado(destino.path)
        return ("Kit copiado a la app: \(url.lastPathComponent). "
            + resumen, true)
    }

    /// Verificar con la confianza guardada reaplicada:
    /// sin ella el nivel enseñado era el de solo claves
    /// raíz y un kit revocado salía firmado en el aviso.
    /// Si no se puede aplicar (y hay verificador), no se
    /// finge un nivel: se dice y al construir no se
    /// encolará. `correcto` exige además `missing`
    /// vacío y title ID de verdad, como la ficha de
    /// verificarDetallado: es lo que deja sustituir un
    /// kit que ya había.
    private static func verificarKit(ruta: String)
        -> (resumen: String, correcto: Bool) {
        do {
            // Aplicar y verificar en la misma sección
            // (KitsPnk.cerrojoConfianza, residual datos
            // r36): sin mantenerlo, una sincronización
            // concurrente del feed podía fijar delegaciones
            // aún sin aceptar entre aplicar la guardada y
            // verificar, y el aviso enseñaba el nivel de esa
            // confianza a medias (o al revés: la guardada
            // pisaba la nueva de la sincronización, que
            // juzgaba el feed con la vieja).
            return try KitsPnk.conCerrojoConfianza {
                () throws -> (resumen: String, correcto: Bool) in
                let aplicada =
                    try FeedKits.aplicarConfianzaGuardada()
                guard aplicada.esCorrecto || aplicada.noEnlazado
                else {
                    return ("Verificación: no se pudo aplicar la "
                        + "confianza guardada del feed, así que su "
                        + "nivel no es fiable y no se usará al "
                        + "construir hasta buscar kits de nuevo.",
                        false)
                }
                let resultado = KitsPnk.verificar(ruta: ruta)
                var correcto = false
                if resultado.esCorrecto,
                   let datos = resultado.json.data(using: .utf8),
                   !ValorJSON.anidamientoExcesivo(datos),
                   let objeto = try? JSONSerialization
                       .jsonObject(with: datos),
                   let diccionario = objeto as? [String: Any],
                   let faltan = diccionario["missing"] as? [Any],
                   faltan.isEmpty,
                   let title = diccionario["title_id"] as? String,
                   title.count == 16,
                   title.allSatisfy({
                       $0.isASCII && $0.isHexDigit
                   }) {
                    correcto = true
                }
                return (resumenVerificacion(resultado), correcto)
            }
        } catch {
            return ("Verificación: la confianza guardada del "
                + "feed no se pudo leer, así que su nivel no "
                + "es fiable y no se usará al construir hasta "
                + "buscar kits de nuevo.", false)
        }
    }

    /// Tier y `missing` del JSON del verificador, en español y sin
    /// fingir: si el verificador no está enlazado, se dice su motivo.
    private static func resumenVerificacion(_ resultado: KitsPnk.Resultado) -> String {
        guard let datos = resultado.json.data(using: .utf8),
              !ValorJSON.anidamientoExcesivo(datos),
              let objeto = try? JSONSerialization.jsonObject(with: datos),
              let diccionario = objeto as? [String: Any] else {
            return "El verificador de kits no devolvió un resultado legible."
        }
        if let error = diccionario["error"] as? String,
           diccionario["tier"] == nil {
            return "Verificación: \(textoSeguroAcotado(error, maximo: 512))"
        }
        let tier: String
        if let numero = KitsPnk.enteroJSON(diccionario["tier"]) {
            tier = String(numero)
        } else if let texto = diccionario["tier"] as? String {
            tier = textoSeguroAcotado(texto, maximo: 64)
        } else {
            tier = "sin determinar"
        }
        // var, no let: con más de 64 faltantes se le
        // añade el «y N más» y un let no compila (r33).
        var faltan: [String]
        if let lista = diccionario["missing"] as? [Any] {
            // Acotado como en verificarDetallado: el JSON del
            // verificador no pinta un aviso de MiB.
            faltan = lista.prefix(64).map { elemento in
                if let texto = elemento as? String {
                    return textoSeguroAcotado(texto, maximo: 256)
                }
                if let numero = KitsPnk.enteroJSON(elemento) {
                    return String(numero)
                }
                return "elemento no legible"
            }
            if lista.count > 64 {
                faltan.append("y \(lista.count - 64) más")
            }
        } else if let texto = diccionario["missing"] as? String,
                  !texto.isEmpty {
            faltan = [textoSeguroAcotado(texto, maximo: 512)]
        } else {
            faltan = []
        }
        return "Nivel: \(tier). "
            + (faltan.isEmpty
               ? "No falta nada."
               : "Falta: \(faltan.joined(separator: ", ")).")
    }
}

// Ajustes globales: ver AjustesGlobales.swift (10 secciones + buscador).

/// Acerca de › Juegos del original: catálogo completo con buscador y
/// contadores. No es la biblioteca: aquí están todos los perfiles.
struct CatalogoView: View {
    @EnvironmentObject var tienda: Tienda
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    @Environment(\.dismiss) private var cerrar
    @State private var busqueda = ""
    @State private var filtro = "Todos"

    private var buscando: Bool {
        // trim() de Java (r68): un NBSP solo es
        // búsqueda sin resultados allí; el recorte
        // Unicode enseñaba el catálogo entero.
        !ModKits.recortarJava(
            consultaAcotada(busqueda)).isEmpty
    }

    private var encontrados: [JuegoCatalogo] {
        // GameSearch del original: sin acentos, palabras
        // en cualquier orden, iniciales, aka y title ID
        // (también el de actualización/DLC), ordenado
        // por rango y luego por orden del catálogo. Una
        // consulta de solo signos («!!!») no encuentra
        // nada, como el fold vacío del original: antes
        // enseñaba el catálogo entero (r30).
        let q = consultaAcotada(busqueda)
        if ModKits.recortarJava(q).isEmpty {
            return tienda.catalogoCompleto
        }
        if JuegoCatalogo.textoBusquedaPlano(q).isEmpty {
            return []
        }
        return tienda.catalogoCompleto.enumerated()
            .compactMap { indice, juego in
                juego.rangoBusquedaCatalogo(consulta: q)
                    .map { (rango: $0, indice: indice,
                            juego: juego) }
            }
            .sorted {
                ($0.rango, $0.indice) < ($1.rango, $1.indice)
            }
            .map { $0.juego }
    }

    private func juegos(
        de encontrados: [JuegoCatalogo]) -> [JuegoCatalogo] {
        switch filtro {
        case "Nuevos": return encontrados.filter(\.esNuevo)
        case "Companion": return encontrados.filter(\.companion)
        default: return encontrados
        }
    }

    private var idsBiblioteca: Set<String> {
        Set(tienda.biblioteca.map(\.id))
    }

    /// Versión de los «nuevos» según el catálogo
    /// (`nuevoEn`, el VERSION del generador): la etiqueta
    /// iba fija en 0.2.3 y al subir de versión mentía
    /// aunque `esNuevo` saliera bien (r32 lo nombró; r33
    /// lo cierra). Catálogo viejo sin el campo: 0.2.3.
    private var versionNuevos: String {
        tienda.catalogoCompleto.first(where: \.esNuevo)?
            .nuevoEn ?? "0.2.3"
    }

    var body: some View {
        // Una vez por render: `encontrados` buscaba en
        // los 282 juegos en cada acceso (chips, conteos,
        // lista) y el cuerpo lo tocaba nueve veces (r31).
        let encontrados = self.encontrados
        let juegos = juegos(de: encontrados)
        // Una vez por render: cada fila reconstruía el
        // conjunto de ids de la biblioteca (hasta 10 000)
        // para pintar «En tu biblioteca» (r32).
        let ids = idsBiblioteca
        NavigationStack {
            List {
                // Chips de About › Games del original, con
                // su conteo dentro de la búsqueda; el de
                // nuevos/companion solo sale si el catálogo
                // tiene juegos para ese filtro (`has` del
                // original: buscando se queda con su conteo,
                // también 0, pero no aparece de la nada —con
                // ningún nuevo en 0.2.3 salía «Nuevos (0)»
                // en cada búsqueda, r31—).
                Section {
                    // Desplazables como los chips de la
                    // biblioteca: «Nuevos en 0.2.3 (n)» +
                    // «Con companion (n)» no cabían en
                    // pantalla pequeña o texto grande y
                    // se aplastaban/recortaban.
                    ScrollView(.horizontal,
                               showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("Todos", "Todos",
                             encontrados.count)
                        if tienda.catalogoCompleto
                            .contains(where: \.esNuevo) {
                            chip("Nuevos en \(versionNuevos)", "Nuevos",
                                 encontrados.filter(\.esNuevo)
                                     .count)
                        }
                        if tienda.catalogoCompleto
                            .contains(where: \.companion) {
                            chip("Con companion", "Companion",
                                 encontrados.filter(\.companion)
                                     .count)
                        }
                    }
                    }
                }
                if juegos.isEmpty {
                    // El vacío de la búsqueda manda sobre el
                    // del filtro: si la búsqueda encontró
                    // juegos y el chip los deja fuera, no es
                    // «ningún juego se llama así» ni salen
                    // parecidos por errata (el original solo
                    // los enseña sin resultados, r31).
                    if buscando, !encontrados.isEmpty {
                        Text("Ningún juego de esta búsqueda "
                             + "pasa este filtro.")
                            .foregroundStyle(.secondary)
                    } else if buscando,
                       JuegoCatalogo
                           .consultaEsTitleIDDesconocido(
                               consultaAcotada(busqueda),
                               en: tienda.catalogoCompleto) {
                        Text("Ningún juego de esta app tiene "
                             + "ese title ID. Puede ser de un "
                             + "juego que aún no tiene perfil.")
                            .foregroundStyle(.secondary)
                    } else if buscando {
                        Text("Ningún juego con perfil se llama "
                             + "así. Prueba con su nombre corto "
                             + "o su title ID.")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Ningún juego con este filtro.")
                            .foregroundStyle(.secondary)
                    }
                    // Salida en pantalla (r93): el vacío
                    // no ofrecía limpiar y el «Cancelar»
                    // de searchable solo sale con el
                    // campo enfocado.
                    if buscando {
                        Button("Limpiar búsqueda") {
                            busqueda = ""
                        }
                    }
                    if filtro != "Todos" {
                        Button("Ver todos los juegos") {
                            filtro = "Todos"
                        }
                    }
                    // Parecidos por errata, apartados como
                    // en el original, solo sin resultados.
                    let parecidos = buscando
                        && encontrados.isEmpty
                        ? JuegoCatalogo.parecidosCatalogo(
                            tienda.catalogoCompleto,
                            consulta: consultaAcotada(busqueda))
                        : []
                    if !parecidos.isEmpty {
                        Section("Parecidos") {
                            ForEach(parecidos) { juego in
                                fila(juego, ids: ids)
                            }
                        }
                    }
                }
                ForEach(juegos) { juego in
                    fila(juego, ids: ids)
                }
            }.temaFormulario()
            .searchable(text: $busqueda, prompt: "Buscar por nombre o ID del juego")
        .onChange(of: busqueda) { _, nuevo in
            if nuevo.utf8.count > 256 {
                busqueda = textoAcotado(nuevo, maximo: 256)
            }
        }
            .navigationTitle("Juegos (\(tienda.catalogoCompleto.count))")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { cerrar() }
                }
            }
        }
    }

    private func chip(_ texto: String, _ valor: String,
                      _ conteo: Int) -> some View {
        Button {
            filtro = valor
        } label: {
            Text("\(texto) (\(conteo))")
                .font(.caption.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    // Elegido como los chips de Biblioteca
                    // (primario/sobrePrimario): el acento del
                    // sistema es azul, no el acento del
                    // tema, y blanco sobre el acento oscuro
                    // (amarillo) no se leía (r85).
                    filtro == valor
                        ? tema.primario
                        : Color.secondary.opacity(0.15),
                    in: Capsule())
                .foregroundStyle(
                    filtro == valor ? tema.sobrePrimario : Color.primary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .buttonStyle(.plain)
        // Como los chips de la biblioteca: el elegido
        // iba solo por color (r42).
        .accessibilityAddTraits(
            filtro == valor
                ? AccessibilityTraits([.isButton, .isSelected])
                : .isButton)
    }

    @ViewBuilder
    private func fila(_ juego: JuegoCatalogo,
                      ids: Set<String>) -> some View {
        NavigationLink {
            DetalleCatalogoView(juego: juego).id(juego.titleID) // (r67)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(juego.nombreParaCatalogo)
                Text("\(juego.titleID) · versión con perfil "
                     + (juego.versionesPantalla.isEmpty
                        ? "sin registrar"
                        : juego.versionesPantalla
                            .joined(separator: ", ")))
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    // Una etiqueta, como la tarjeta del
                    // original: nuevo manda sobre companion.
                    if juego.esNuevo {
                        etiqueta("Nuevo en \(juego.nuevoEn ?? "0.2.3")")
                    } else if juego.companion {
                        etiqueta("Companion")
                    }
                    if ids.contains(juego.titleID) {
                        etiqueta("En tu biblioteca")
                    }
                }
                if buscando,
                   let motivo = juego.motivoBusquedaCatalogo(
                       consulta: consultaAcotada(busqueda)) {
                    Text(motivo)
                        .font(.caption.bold())
                        .foregroundStyle(tema.acento)
                }
            }
        }
    }

    private func etiqueta(_ texto: String) -> some View {
        Text(texto)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tema.acento.opacity(0.15),
                        in: Capsule())
    }
}

/// Ficha de un juego del catálogo (GameCatalogPage del
/// original): versiones que construye, qué volcar,
/// companion y quién lo trajo.
struct DetalleCatalogoView: View {
    @EnvironmentObject var tienda: Tienda
    let juego: JuegoCatalogo

    /// En vivo, no la foto de al tocar la fila: con la
    /// ficha abierta un escaneo podía añadir o quitar
    /// el juego y la ficha seguía diciendo lo de antes
    /// (r35 nombrado).
    private var enBiblioteca: Bool {
        tienda.biblioteca.contains { $0.id == juego.titleID }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Title ID", value: juego.titleID)
                    .textSelection(.enabled)
                if juego.nombreParaCatalogo != juego.nombre {
                    LabeledContent("Nombre del perfil",
                                   value: juego.nombre)
                }
                LabeledContent(
                    "Versiones con perfil",
                    value: juego.versionesPantalla.isEmpty
                        ? "Sin registrar"
                        : juego.versionesPantalla
                            .joined(separator: ", "))
                if enBiblioteca {
                    LabeledContent("En tu biblioteca", value: "Sí")
                }
                if juego.esNuevo {
                    LabeledContent(
                        "Nuevo en \(juego.nuevoEn ?? "0.2.3")",
                        value: "Sí")
                }
            }
            Section("Qué volcar") {
                if juego.actualizacionesPantalla.isEmpty {
                    Text("Vuelca el juego base. Esta app lo "
                         + "construye sin actualización.")
                } else {
                    let cuales = juego.actualizacionesPantalla
                    let texto = cuales.count == 1
                        ? cuales[0]
                        : cuales.dropLast()
                            .joined(separator: ", ")
                            + " o " + (cuales.last ?? "")
                    // Solo un title ID de 16 hex tiene
                    // actualización …800: con uno corto o
                    // SINID-… el recorte inventaba un ID
                    // («800» a secas) en la ficha (r33).
                    let updateID: String? =
                        juego.titleID.count == 16
                        && juego.titleID.allSatisfy(
                            { $0.isASCII && $0.isHexDigit })
                        ? String(juego.titleID.dropLast(3))
                            + "800" : nil
                    Text("Vuelca el juego base y una de sus "
                         + "actualizaciones (\(texto)"
                         + (updateID.map {
                             "; title ID de la "
                                 + "actualización \($0)"
                           } ?? "")
                         + ")."
                         + (cuales.count > 1
                            ? " La más nueva es "
                                + "\(cuales.last ?? "")."
                            : "")
                         + (juego.construyeBaseSolo
                            ? " Sin actualización, el juego "
                                + "base también se construye."
                            : ""))
                }
            }
            if juego.companion {
                Section("Companion") {
                    Text("Tiene companion de doble pantalla: "
                         + "en iOS va como panel sobre el "
                         + "juego, desde su página, en "
                         + "Pantalla compañera.")
                }
            }
            if !juego.colaboradores.isEmpty {
                Section("Traído por") {
                    ForEach(juego.colaboradores, id: \.self) {
                        Text($0)
                    }
                }
            }
        }.temaFormulario()
            .navigationTitle(juego.nombreParaCatalogo)
    }
}

// Menú en el juego, companion en panel y overlay: ver EnJuego.swift.

// MARK: - Errores en español accionable

/// Un fallo del selector de documentos, en español y con qué hacer;
/// nunca el `localizedDescription` crudo del sistema. Cancelar el
/// selector no es un fallo: devuelve nil y no se avisa de nada.
func mensajeErrorSelector(_ error: Error, que: String) -> String? {
    let ns = error as NSError
    if ns.domain == NSCocoaErrorDomain,
       ns.code == NSUserCancelledError {
        return nil
    }
    if ns.domain == NSCocoaErrorDomain,
       ns.code == NSFileReadNoPermissionError {
        return "iOS no dio permiso para leer \(que). "
            + "Elígelo de nuevo en el selector; si está en iCloud, "
            + "descárgalo antes en Archivos."
    }
    return "No se pudo abrir el selector para elegir \(que). "
        + "Inténtalo de nuevo; si se repite, cierra y vuelve a abrir la app."
}

/// El motivo de un fallo, en español y en minúscula para
/// meterlo tras «No se pudo…:». Nunca el
/// `localizedDescription` crudo del sistema (en inglés en
/// muchos iPhone); los errores propios de Partidas ya traen
/// su motivo en español y se conserva.
func motivoErrorArchivo(_ error: Error) -> String {
    let ns = error as NSError
    if ns.domain == "Partidas" {
        return ns.localizedDescription
    }
    if ns.domain == NSURLErrorDomain {
        switch ns.code {
        case NSURLErrorNotConnectedToInternet,
             NSURLErrorNetworkConnectionLost,
             NSURLErrorCannotConnectToHost,
             NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return "no hay conexión o el servidor no responde"
        case NSURLErrorTimedOut:
            return "la conexión tardó demasiado"
        case NSURLErrorCancelled:
            return "se canceló"
        default:
            return "la conexión falló"
        }
    }
    if ns.domain == NSCocoaErrorDomain {
        switch ns.code {
        case NSFileWriteOutOfSpaceError:
            return "no queda espacio libre en el iPhone"
        case NSFileReadNoSuchFileError, NSFileNoSuchFileError:
            return "el archivo ya no está donde estaba"
        case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
            return "iOS no dio permiso para leerlo o escribirlo"
        case NSFileWriteFileExistsError:
            return "ya existe un archivo con ese nombre"
        case NSUserCancelledError:
            return "se canceló"
        default:
            return "iOS lo rechazó"
        }
    }
    return "iOS lo rechazó"
}

/// Un fallo de archivo, en español y con qué hacer.
func mensajeErrorArchivo(_ error: Error, accion: String,
                         consejo: String) -> String {
    "No se pudo \(accion): \(motivoErrorArchivo(error)). \(consejo)"
}
