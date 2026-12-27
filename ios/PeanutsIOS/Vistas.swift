import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Biblioteca

/// Biblioteca del original 0.2.3, traducida: cabecera Buscar / Ordenar /
/// Vista / Construir todo / Ayuda / Ajustes, filtros Todos / Listos / Falta
/// construir con contadores reales del escaneo, las 5 vistas (Cuadrícula,
/// Fila, Compacta, Carrusel, Carátulas), secciones Continuar y Nuevos y
/// salto por letra. Toque = jugar o construir; mantener pulsado = página
/// del juego, como el original. Sin carpeta, estado vacío fiel.
struct BibliotecaView: View {
    @EnvironmentObject var tienda: Tienda
    @State private var busqueda = ""
    @State private var buscando = false
    @State private var orden: Orden = .nombre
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

    enum Orden: String, CaseIterable {
        case jugado = "Último jugado"
        case nombre = "Nombre"
        case anadidos = "Añadidos recientemente"
        case tiempo = "Tiempo jugado"
    }

    enum Vista: String, CaseIterable {
        case cuadricula = "Cuadrícula"
        case fila = "Fila"
        case compacta = "Compacta"
        case carrusel = "Carrusel"
        case caratulas = "Carátulas"
    }

    enum Filtro: String, CaseIterable {
        case todos = "Todos"
        case listos = "Listos"
        case faltaConstruir = "Falta construir"
    }

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

    private func cuenta(_ filtro: Filtro) -> Int {
        switch filtro {
        case .todos: return tienda.biblioteca.count
        case .listos: return tienda.biblioteca.filter(\.estaListo).count
        case .faltaConstruir: return tienda.biblioteca.filter(\.faltaConstruir).count
        }
    }

    var juegos: [JuegoBiblioteca] {
        var resultado = tienda.biblioteca
        switch filtro {
        case .todos: break
        case .listos: resultado = resultado.filter(\.estaListo)
        case .faltaConstruir: resultado = resultado.filter(\.faltaConstruir)
        }
        if !busqueda.isEmpty {
            resultado = resultado.filter {
                $0.catalogo.nombre.localizedCaseInsensitiveContains(busqueda)
                    || $0.catalogo.titleID.localizedCaseInsensitiveContains(busqueda)
            }
        }
        switch orden {
        case .nombre:
            resultado.sort {
                $0.catalogo.nombre.localizedCaseInsensitiveCompare($1.catalogo.nombre)
                    == .orderedAscending
            }
        case .jugado:
            resultado.sort { ($0.ultimoJugado ?? .distantPast) > ($1.ultimoJugado ?? .distantPast) }
        case .anadidos:
            resultado.sort { $0.fechaAnadido > $1.fechaAnadido }
        case .tiempo:
            resultado.sort { $0.tiempoJugadoSegundos > $1.tiempoJugadoSegundos }
        }
        return resultado
    }

    private var continuar: [JuegoBiblioteca] {
        tienda.biblioteca
            .filter { $0.ultimoJugado != nil }
            .sorted { ($0.ultimoJugado ?? .distantPast) > ($1.ultimoJugado ?? .distantPast) }
            .prefix(10).map { $0 }
    }

    private var nuevos: [JuegoBiblioteca] {
        let limite = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? Date()
        return tienda.biblioteca
            .filter { $0.fechaAnadido >= limite && $0.ultimoJugado == nil }
            .sorted { $0.fechaAnadido > $1.fechaAnadido }
            .prefix(10).map { $0 }
    }

    private var mostrarSecciones: Bool {
        filtro == .todos && busqueda.isEmpty && vista == .cuadricula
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
                        if tienda.configuracion.carpetaElegida {
                            filtros
                        }
                        contenido
                    }
                    .padding(16)
                }
                .overlay(alignment: .trailing) {
                    if orden == .nombre, juegos.count > 12,
                       vista == .cuadricula || vista == .compacta {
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
                guard case .success(let urls) = resultado, let url = urls.first
                else { return }
                tienda.registrarCarpetaJuegos(url)
            }
            .refreshable { tienda.escanear() }
        }
    }

    private var mensajeVersionNoProbada: String {
        guard let juego = confirmarConstruirIgualmente else { return "" }
        return "Tu copia de «\(juego.catalogo.nombre)» es la versión "
            + "\(juego.versionDetectada ?? "desconocida") y la probada es "
            + "\(juego.catalogo.versiones.joined(separator: ", ")). "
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
                            Button { orden = opcion } label: {
                                if opcion == orden {
                                    Label(opcion.rawValue, systemImage: "checkmark")
                                } else { Text(opcion.rawValue) }
                            }
                        }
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
            TextField("Buscar por nombre o title ID", text: $busqueda)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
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
        let pendientes = tienda.biblioteca.filter(\.faltaConstruir)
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
            aviso = tienda.biblioteca.isEmpty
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
                global: tienda.ajustes.amiiboGlobal))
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
                    global: tienda.ajustes.amiiboGlobal))
            let resultado = ArranqueJuego.preparar(
                juego: juego,
                carpetaJuegos: tienda.urlCarpetaJuegosParaJugar(),
                envTxt: env,
                ajustesGlobales: tienda.ajustes,
                lineasLocal: LocalRed.lineasEntornoArmado(
                    local: tienda.superficie.local,
                    trucos: tienda.superficie.trucos,
                    juegoID: juego.id))
            if resultado.correcto {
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

    // MARK: Filtros (All / Ready / Build needed)

    private var filtros: some View {
        // Como el original: un chip solo aparece si hay juegos en ese estado
        // (Todos siempre; el activo no desaparece aunque quede a cero).
        let visibles = Filtro.allCases.filter {
            $0 == .todos || cuenta($0) > 0 || $0 == filtro
        }
        return HStack(spacing: 8) {
            ForEach(visibles, id: \.self) { opcion in
                Button { filtro = opcion } label: {
                    Text("\(opcion.rawValue) \(cuenta(opcion))")
                        .font(.subheadline.bold())
                        .foregroundStyle(filtro == opcion ? tema.sobrePrimario : tema.texto)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(filtro == opcion ? tema.primario : tema.tarjeta,
                                    in: Capsule())
                        .overlay(Capsule().stroke(tema.bordeTarjeta))
                }
            }
            Spacer()
        }
    }

    // MARK: Salto por letra

    private func railLetras(lector: ScrollViewProxy) -> some View {
        let letras = Array(Set(juegos.compactMap {
            $0.catalogo.nombre.uppercased().first.map(String.init)
        })).sorted()
        return VStack(spacing: 2) {
            ForEach(letras, id: \.self) { letra in
                Button(letra) {
                    if let destino = juegos.first(where: {
                        $0.catalogo.nombre.uppercased().hasPrefix(letra)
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
                boton: "Usar esta carpeta") { eligiendoCarpeta = true }
        } else if tienda.biblioteca.isEmpty && !tienda.escaneando {
            estadoVacio(
                titulo: "No se encontró ningún juego",
                texto: "En «\(tienda.configuracion.nombreCarpetaJuegos ?? "tu carpeta")» "
                    + "no hay archivos NSP, XCI, NSZ ni XCZ, ni subcarpetas por "
                    + "title ID. Revisa la carpeta o elige otra.",
                boton: "Elegir otra carpeta") { eligiendoCarpeta = true }
        } else if juegos.isEmpty {
            Text(filtro == .listos
                 ? "Todavía no hay juegos listos. Construye uno y aparecerá aquí con su marca verde."
                 : "Ningún juego coincide con la búsqueda.")
                .foregroundStyle(tema.texto2)
                .padding(.top, 24)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                if mostrarSecciones && !continuar.isEmpty {
                    estante(titulo: "Continuar", juegos: continuar)
                }
                if mostrarSecciones && !nuevos.isEmpty {
                    estante(titulo: "Nuevos", juegos: nuevos)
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
                    }
                    .accessibilityLabel(juego.catalogo.nombre)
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
                            Button(elegido.estaListo ? "Jugar" : "Construir") {
                                accionPrincipal(elegido)
                            }
                            .font(.headline)
                            .foregroundStyle(tema.sobrePrimario)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(tema.primario, in: Capsule())
                            Button("Página del juego") { paginaJuegoID = elegido.id }
                                .foregroundStyle(tema.acento)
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
            Button(juego.estaListo ? "Jugar" : "Construir") {
                accionPrincipal(juego)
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
        }
    }
}

/// Carátula real leída de la carpeta del jugador; si no trae ninguna,
/// marcador con el tema y las iniciales, como el hueco del original.
struct CaratulaJuego: View {
    @EnvironmentObject var tienda: Tienda
    let juego: JuegoBiblioteca

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }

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
                    Text("Para jugar hará falta el JIT de LiveContainer (SideInstaller) y la memoria ampliada activada, como en tus otros ports.")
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
                    Text("Se detectan NSP, XCI, NSZ y XCZ, subcarpetas por title ID y carpetas volcadas (romfs/exefs). Al construir, la app reescribe el código del juego y traduce sus shaders a Metal en el propio iPhone.")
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
                guard case .success(let urls) = resultado, let url = urls.first
                else { return }
                switch destino {
                case .carpeta:
                    tienda.registrarCarpetaJuegos(url)
                case .kit:
                    importarKit(url)
                case nil:
                    break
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
            aviso = "No se pudo copiar el kit a la app: "
                + error.localizedDescription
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
        return "Tier: \(tier). "
            + (faltan.isEmpty
               ? "No falta nada (missing: nada)."
               : "Falta (missing): \(faltan.joined(separator: ", ")).")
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
                         + juego.versiones.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.temaFormulario()
            .searchable(text: $busqueda, prompt: "Buscar por nombre o title ID")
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
