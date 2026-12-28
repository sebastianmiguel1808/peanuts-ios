import SwiftUI
import UIKit
import UniformTypeIdentifiers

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
    @State private var busqueda = ""
    @State private var buscando = false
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

    private var huerfanosOcultos: Int {
        tienda.biblioteca.filter { tienda.idsHuerfanos.contains($0.id) }.count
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
            return !juego.tienePerfil && juego.estado != .construyendo
        }
    }

    private func cuenta(_ filtro: Filtro) -> Int {
        visibles.filter { enFiltro($0, filtro) }.count
    }

    /// Chips de `HomeFilters.chips`: sin fila cuando un solo estado
    /// tiene todos los juegos y nada construye; si no, Todos y un chip
    /// por estado con juegos. Construyendo sale mientras algo construye.
    private var chipsVisibles: [Filtro] {
        let estados = [Filtro.listos, .faltaConstruir, .sinPerfil]
            .filter { cuenta($0) > 0 }.count
        if cuenta(.construyendo) == 0 && estados < 2 { return [] }
        return Filtro.allCases.filter { $0 == .todos || cuenta($0) > 0 }
    }

    /// `HomeFilters.shown`: un filtro cuyo chip desapareció vuelve a Todos.
    private var filtroMostrado: Filtro {
        chipsVisibles.contains(filtro) ? filtro : .todos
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
        return a.catalogo.nombre.localizedCaseInsensitiveCompare(
            b.catalogo.nombre) == .orderedAscending
    }

    var juegos: [JuegoBiblioteca] {
        // Buscar es solo por nombre, como el Find del original.
        let texto = busqueda.trimmingCharacters(in: .whitespaces)
        let base = visibles.filter {
            texto.isEmpty
                || $0.catalogo.nombre.localizedCaseInsensitiveContains(texto)
        }
        if filtroMostrado != .todos {
            return base.filter { enFiltro($0, filtroMostrado) }
                .sorted(by: antes)
        }
        // Todos (`LibrarySort.all`): construyendo primero, tal cual
        // vienen; después Listos, Falta construir y Sin perfil, cada
        // grupo ordenado si agrupado, o una sola lista ordenada si no.
        let construyendo = base.filter { enFiltro($0, .construyendo) }
        let listos = base.filter { enFiltro($0, .listos) }.sorted(by: antes)
        let falta = base.filter { enFiltro($0, .faltaConstruir) }
            .sorted(by: antes)
        let sinPerfil = base.filter { enFiltro($0, .sinPerfil) }
            .sorted(by: antes)
        let resto = agrupado
            ? listos + falta + sinPerfil
            : (listos + falta + sinPerfil).sorted(by: antes)
        return construyendo + resto
    }

    /// Continuar (`Library.lastPlayed`): el listo jugado más
    /// recientemente, solo en Todos y sin búsqueda.
    private var continuar: JuegoBiblioteca? {
        guard filtroMostrado == .todos,
              busqueda.trimmingCharacters(in: .whitespaces).isEmpty
        else { return nil }
        return visibles
            .filter { $0.estado == .listo && $0.ultimoJugado != nil }
            .max { ($0.ultimoJugado ?? .distantPast)
                < ($1.ultimoJugado ?? .distantPast) }
    }

    private var mostrarContinuar: Bool {
        continuar != nil && vista != .fila && vista != .carrusel
    }

    var body: some View {
        NavigationStack {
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
                            filtros
                        }
                        contenido
                    }
                    .padding(16)
                }
                .overlay(alignment: .trailing) {
                    // Rail del original: orden A-Z, 24 juegos o más,
                    // sin búsqueda, en vistas que desplazan (no las
                    // de tira) y no en Todos agrupado, que son tres
                    // tandas A-Z seguidas y el rail no se leería.
                    if orden == .nombre, juegos.count >= 24,
                       busqueda.trimmingCharacters(in: .whitespaces).isEmpty,
                       vista == .cuadricula || vista == .compacta
                            || vista == .caratulas,
                       filtroMostrado != .todos || !agrupado {
                        railLetras(lector: lector)
                    }
                }
            }
            .background(tema.fondo)
            .navigationBarHidden(true)
            .navigationDestination(item: $paginaJuegoID) { id in
                JuegoView(juegoID: id)
            }
            .onAppear {
                if let guardada = Vista(rawValue: tienda.ajustes.vistaInicio) {
                    vista = guardada
                }
            }
            .onChange(of: vista) { _, nueva in
                tienda.ajustes.vistaInicio = nueva.rawValue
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
                     + "con sus ajustes; no se borra ningún archivo tuyo "
                     + "ni su partida guardada.")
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
        }
    }

    private var mensajeVersionNoProbada: String {
        guard let juego = confirmarConstruirIgualmente else { return "" }
        let probada = juego.catalogo.versiones.isEmpty
            ? "no hay una versión probada registrada"
            : "la probada es "
                + juego.catalogo.versiones.joined(separator: ", ")
        return "Tu copia de «\(juego.catalogo.nombre)» es la versión "
            + "\(juego.versionDetectada ?? "desconocida") y \(probada). "
            + "Puede que no arranque o que dibuje mal."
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
                    Text("peanuts-native-0.2.3")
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
                    }
                    .accessibilityLabel("Volver a escanear")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    botonCabecera("Buscar", icono: "magnifyingglass") { buscando = true }
                    Menu {
                        ForEach(Orden.allCases, id: \.self) { opcion in
                            Button { ordenGuardado = opcion.rawValue } label: {
                                if opcion == orden {
                                    Label(opcion.etiqueta, systemImage: "checkmark")
                                } else { Text(opcion.etiqueta) }
                            }
                        }
                        Divider()
                        // El interruptor del diálogo Sort del original.
                        Toggle("Mantener Listos, Falta construir y Sin perfil aparte",
                               isOn: $agrupado)
                    } label: { etiquetaCabecera("Ordenar", icono: "arrow.up.arrow.down") }
                    Menu {
                        ForEach(Vista.allCases, id: \.self) { opcion in
                            Button { vista = opcion } label: {
                                if opcion == vista {
                                    Label(opcion.rawValue, systemImage: "checkmark")
                                } else { Text(opcion.rawValue) }
                            }
                        }
                    } label: { etiquetaCabecera("Vista", icono: "square.grid.2x2") }
                    botonCabecera("Construir todo", icono: "hammer") { construirTodo() }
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
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !busqueda.isEmpty {
                Button {
                    busqueda = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(tema.texto2)
                }
                .accessibilityLabel("Limpiar búsqueda")
            }
            Button("Cancelar") {
                busqueda = ""
                buscando = false
            }
            .foregroundStyle(tema.acento)
        }
        .padding(10)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(tema.bordeTarjeta))
    }

    private func etiquetaCabecera(_ titulo: String, icono: String) -> some View {
        Label(titulo, systemImage: icono)
            .font(.subheadline.bold())
            .foregroundStyle(tema.texto)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tema.tarjeta, in: Capsule())
            .overlay(Capsule().stroke(tema.bordeTarjeta))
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
        let pendientes = visibles.filter {
            enFiltro($0, .faltaConstruir) || enFiltro($0, .sinPerfil)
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
            + (saltados.isEmpty ? ""
               : " No entraron: " + saltados.joined(separator: "; ") + ".")
            + (primerMotivo.map { " Motivo: \($0)" } ?? "")
    }

    /// Encola un juego en el constructor real (el mismo de la página
    /// del juego); nil si entró, el motivo en español si no.
    @discardableResult
    private func encolarConstruccion(_ juego: JuegoBiblioteca) -> String? {
        let env: String = CatalogoInterruptores.fusionando(
            entornoExtra: juego.ajustes.entornoExtra,
            sobre: CatalogoInterruptores.envTxt(
                global: tienda.ajustes.interruptoresGlobales,
                juego: juego.ajustes.interruptores),
            amiibo: juego.ajustes.amiiboEfectivo(
                global: tienda.ajustes.amiiboGlobal),
            titleID: juego.catalogo.titleID)
        _ = PuenteMotor.aplicarEnv(titleID: juego.catalogo.titleID,
                                   envTxt: env)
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
        if juego.estaListo {
            // Jugar de verdad, igual que en la página del juego:
            // preparar el arranque del host y presentar su ventana.
            let env: String = CatalogoInterruptores.fusionando(
                entornoExtra: juego.ajustes.entornoExtra,
                sobre: CatalogoInterruptores.envTxt(
                    global: tienda.ajustes.interruptoresGlobales,
                    juego: juego.ajustes.interruptores),
                amiibo: juego.ajustes.amiiboEfectivo(
                    global: tienda.ajustes.amiiboGlobal),
                titleID: juego.catalogo.titleID)
            // Hora concreta, CRT y DRS por rango antes de las líneas
            // del jugador, que ganan (settingsEnv), igual que en la
            // página del juego.
            let envParidad: String = (
                LineasArranqueParidad.lineas(
                    juego: juego.ajustes, global: tienda.ajustes)
                + [env]).filter { !$0.isEmpty }
                .joined(separator: "\n")
            let resultado = ArranqueJuego.preparar(
                juego: juego,
                carpetaJuegos: tienda.urlCarpetaJuegosParaJugar(),
                envTxt: envParidad,
                ajustesGlobales: tienda.ajustes,
                lineasLocal: LocalRed.lineasEntornoArmado(
                    local: tienda.superficie.local,
                    trucos: tienda.superficie.trucos,
                    juegoID: juego.id))
            if resultado.correcto {
                // El tiempo jugado empieza a contar con el juego en
                // pantalla (TiempoJugado, PlayTime); al cerrar la
                // ventana lo para el onChange de `jugando`.
                TiempoJugado.compartido.empezar(juegoID: juego.id)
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
    private var filtros: some View {
        // Chips de HomeFilters y, si hay huérfanos, su interruptor
        // «N ocultos · Mostrar/Ocultar» en la misma fila, como el
        // original; sin chips ni huérfanos no hay fila.
        if !chipsVisibles.isEmpty || huerfanosOcultos > 0 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chipsVisibles, id: \.self) { opcion in
                        Button { filtro = opcion } label: {
                            Text("\(opcion.rawValue) \(cuenta(opcion))")
                                .font(.subheadline.bold())
                                .foregroundStyle(filtroMostrado == opcion
                                                 ? tema.sobrePrimario : tema.texto)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(filtroMostrado == opcion
                                            ? tema.primario : tema.tarjeta,
                                            in: Capsule())
                                .overlay(Capsule().stroke(tema.bordeTarjeta))
                        }
                    }
                    if huerfanosOcultos > 0 {
                        Button { mostrarHuerfanos.toggle() } label: {
                            Text("\(huerfanosOcultos) ocultos · "
                                 + (mostrarHuerfanos ? "Ocultar" : "Mostrar"))
                                .font(.subheadline.bold())
                                .foregroundStyle(tema.acento)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(tema.tarjeta, in: Capsule())
                                .overlay(Capsule().stroke(tema.bordeTarjeta))
                        }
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
        for caracter in nombre {
            if caracter.isNumber { return "#" }
            if caracter.isLetter {
                let sinAcento = String(caracter).folding(
                    options: [.diacriticInsensitive], locale: nil)
                let mayuscula = sinAcento.uppercased()
                if mayuscula.count == 1,
                   let escalar = mayuscula.unicodeScalars.first,
                   escalar.value >= 65, escalar.value <= 90 {
                    return mayuscula
                }
                return "#"
            }
        }
        return "#"
    }

    private func railLetras(lector: ScrollViewProxy) -> some View {
        // Las letras que hay, en el orden de la lista (HomeOrder.letters).
        var letras: [String] = []
        for juego in juegos {
            let letra = letra(de: juego.catalogo.nombre)
            if !letras.contains(letra) { letras.append(letra) }
        }
        return VStack(spacing: 2) {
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
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 4)
        .background(tema.tarjeta.opacity(0.85), in: Capsule())
        .padding(.trailing, 4)
    }

    // MARK: Contenido

    @ViewBuilder
    private var contenido: some View {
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
        } else if visibles.isEmpty && huerfanosOcultos > 0 {
            // Todo lo que hay son huérfanos ocultos: se dice y se
            // ofrece mostrarlos, no una biblioteca vacía a secas.
            VStack(alignment: .leading, spacing: 10) {
                Text("Ningún juego de tu carpeta está a la vista. "
                     + "Hay \(huerfanosOcultos) que ya no se encontraron "
                     + "en el último escaneo y están ocultos.")
                    .foregroundStyle(tema.texto2)
                Button("Mostrar los ocultos") { mostrarHuerfanos = true }
                    .foregroundStyle(tema.acento)
            }
            .padding(.top, 24)
        } else if juegos.isEmpty {
            // Sin resultados: una frase y Limpiar, como el noHit del
            // original, no una página vacía.
            VStack(alignment: .leading, spacing: 10) {
                Text(busqueda.trimmingCharacters(in: .whitespaces).isEmpty
                     ? (filtroMostrado == .listos
                        ? "Todavía no hay juegos listos. Construye uno y aparecerá aquí con su marca verde."
                        : "Ningún juego está en este filtro.")
                     : "Ningún juego se llama así.")
                    .foregroundStyle(tema.texto2)
                if !busqueda.isEmpty {
                    Button("Limpiar búsqueda") { busqueda = "" }
                        .foregroundStyle(tema.acento)
                }
            }
            .padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                if mostrarContinuar, let ultimo = continuar {
                    estante(titulo: "Continuar", juegos: [ultimo])
                }
                vistaActual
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
                HStack(alignment: .top, spacing: 12) {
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
    private var vistaActual: some View {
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
                        if tienda.idsHuerfanos.contains(juego.id) {
                            Button("Quitar de la biblioteca", role: .destructive) {
                                confirmarQuitar = juego
                            }
                        }
                    }
                    .accessibilityLabel(juego.catalogo.nombre)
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
            vistaFila
        case .carrusel:
            vistaCarrusel
        }
    }

    /// Row del original: tira horizontal con el elegido grande.
    private var vistaFila: some View {
        let elegido = juegos.first { $0.id == seleccionadoID } ?? juegos.first
        return VStack(alignment: .leading, spacing: 14) {
            if let elegido {
                HStack(alignment: .top, spacing: 16) {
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
                        HStack(spacing: 10) {
                            Button(elegido.estaListo ? "Jugar"
                                   : elegido.tienePerfil
                                       ? "Construir" : "Abrir") {
                                accionPrincipal(elegido)
                            }
                            .font(.headline)
                            .foregroundStyle(tema.sobrePrimario)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(tema.primario, in: Capsule())
                            Button("Página del juego") { paginaJuegoID = elegido.id }
                                .foregroundStyle(tema.acento)
                            if tienda.idsHuerfanos.contains(elegido.id) {
                                Button("Quitar de la biblioteca",
                                       role: .destructive) {
                                    confirmarQuitar = elegido
                                }
                            }
                        }
                    }
                    Spacer()
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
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
                    }
                }
            }
        }
    }

    /// Carousel del original: elegido grande en el centro, con snap.
    private var vistaCarrusel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 16) {
                ForEach(juegos) { juego in
                    VStack(spacing: 10) {
                        CaratulaJuego(juego: juego)
                            .frame(width: 220, height: 220)
                        Text(juego.catalogo.nombre)
                            .font(.headline).foregroundStyle(tema.texto)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(juego.textoEstado)
                            .font(.subheadline.bold())
                            .foregroundStyle(juego.estaListo ? tema.hoja : tema.texto2)
                    }
                    .frame(width: 240)
                    .onTapGesture { accionPrincipal(juego) }
                    .onLongPressGesture { paginaJuegoID = juego.id }
                    .contextMenu {
                        Button("Página del juego") { paginaJuegoID = juego.id }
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
        .contextMenu {
            Button("Página del juego") { paginaJuegoID = juego.id }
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
               let imagen = UIImage(data: datos) {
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
    let juego: JuegoBiblioteca
    var compacta: Bool = false

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CaratulaJuego(juego: juego)
            Text(juego.catalogo.nombre)
                .font(compacta ? .caption.bold() : .subheadline.bold())
                .foregroundStyle(tema.texto)
                .lineLimit(2)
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
                    .lineLimit(2)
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
                    .lineLimit(1)
                Text("\(juego.textoEstado) · \(juego.textoVersion)")
                    .font(.caption)
                    .foregroundStyle(tema.texto2)
                    .lineLimit(1)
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
                    LabeledContent("Juegos encontrados", value: "\(tienda.biblioteca.count)")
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
    @State private var eligiendo: Selector?
    @State private var aviso: String?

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
                    Text("Solo tus propios archivos, volcados de tu consola. La app no contiene ni descarga claves, firmware ni juegos.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Juegos") {
                    Button("Elegir carpeta de juegos") { eligiendo = .carpeta }
                    Button("Volver a escanear la carpeta") { tienda.escanear() }
                        .disabled(!tienda.configuracion.carpetaElegida || tienda.escaneando)
                    LabeledContent("Juegos encontrados",
                                   value: "\(tienda.biblioteca.count)")
                    Text("Se detectan NSP, XCI, NSZ, XCZ y .nup, subcarpetas por ID del juego y carpetas volcadas (romfs/exefs). Al construir, la app reescribe el código del juego y traduce sus shaders a Metal en el propio iPhone.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Kits de construcción (.pnk)") {
                    if tienda.ajustes.kitsImportados.isEmpty {
                        Text("Ningún kit importado todavía.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(tienda.ajustes.kitsImportados, id: \.self) {
                            Text(URL(fileURLWithPath: $0).lastPathComponent)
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
                        importarKit(url)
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
        }
    }

    /// Importa un kit `.pnk`: lo copia a Application Support/kits con el
    /// acceso de seguridad del selector, lo verifica con el verificador
    /// de kits (tier y lo que falte, `missing`) y registra su ruta.
    /// Si ya existe en la app, avisa y no lo copia de nuevo.
    private func importarKit(_ url: URL) {
        guard url.pathExtension.lowercased() == "pnk" else {
            aviso = "Eso no es un kit .pnk."
            return
        }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let base = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask).first
        else {
            aviso = "No se pudo abrir la carpeta de la app para guardar el kit."
            return
        }
        let carpeta = base.appendingPathComponent("kits", isDirectory: true)
        let destino = carpeta.appendingPathComponent(url.lastPathComponent)
        if FileManager.default.fileExists(atPath: destino.path) {
            // Ya está en la app: su ruta queda registrada (sustituye un
            // registro viejo solo con el nombre) y se avisa sin recopiar.
            tienda.ajustes.kitsImportados.removeAll {
                $0 == url.lastPathComponent
            }
            if !tienda.ajustes.kitsImportados.contains(destino.path) {
                tienda.ajustes.kitsImportados.append(destino.path)
            }
            aviso = "Ese kit ya existe en la app: \(url.lastPathComponent). "
                + "No se ha copiado de nuevo."
            return
        }
        do {
            try FileManager.default.createDirectory(
                at: carpeta, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: destino)
        } catch {
            aviso = mensajeErrorArchivo(
                error,
                accion: "copiar el kit «\(url.lastPathComponent)» a la app",
                consejo: "Revisa que el archivo sigue donde estaba y que "
                    + "queda espacio libre, y vuelve a importarlo.")
            return
        }
        let verificacion = KitsPnk.verificar(ruta: destino.path)
        // Ruta registrada (sustituye un registro viejo solo con el nombre).
        tienda.ajustes.kitsImportados.removeAll { $0 == url.lastPathComponent }
        if !tienda.ajustes.kitsImportados.contains(destino.path) {
            tienda.ajustes.kitsImportados.append(destino.path)
        }
        aviso = "Kit copiado a la app: \(url.lastPathComponent). "
            + resumenVerificacion(verificacion)
    }

    /// Tier y `missing` del JSON del verificador, en español y sin
    /// fingir: si el verificador no está enlazado, se dice su motivo.
    private func resumenVerificacion(_ resultado: KitsPnk.Resultado) -> String {
        guard let datos = resultado.json.data(using: .utf8),
              let objeto = try? JSONSerialization.jsonObject(with: datos),
              let diccionario = objeto as? [String: Any] else {
            return "El verificador de kits no devolvió un resultado legible."
        }
        if let error = diccionario["error"] as? String,
           diccionario["tier"] == nil {
            return "Verificación: \(error)"
        }
        let tier: String
        if let numero = diccionario["tier"] as? NSNumber {
            tier = numero.stringValue
        } else if let texto = diccionario["tier"] as? String {
            tier = texto
        } else {
            tier = "sin determinar"
        }
        let faltan: [String]
        if let lista = diccionario["missing"] as? [Any] {
            faltan = lista.map { String(describing: $0) }
        } else if let texto = diccionario["missing"] as? String,
                  !texto.isEmpty {
            faltan = [texto]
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
    @Environment(\.dismiss) private var cerrar
    @State private var busqueda = ""

    private var juegos: [JuegoCatalogo] {
        tienda.catalogoCompleto.filter {
            busqueda.isEmpty
                || $0.nombre.localizedCaseInsensitiveContains(busqueda)
                || $0.titleID.localizedCaseInsensitiveContains(busqueda)
        }
    }

    var body: some View {
        NavigationStack {
            List(juegos) { juego in
                VStack(alignment: .leading, spacing: 2) {
                    Text(juego.nombre)
                    Text("\(juego.titleID) · versión con perfil "
                         + (juego.versiones.isEmpty
                            ? "sin registrar"
                            : juego.versiones.joined(separator: ", ")))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.temaFormulario()
            .searchable(text: $busqueda, prompt: "Buscar por nombre o ID del juego")
            .navigationTitle("Juegos (\(tienda.catalogoCompleto.count))")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Cerrar") { cerrar() }
                }
            }
        }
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
