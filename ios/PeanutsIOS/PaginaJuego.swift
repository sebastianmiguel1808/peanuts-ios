import SwiftUI
import UniformTypeIdentifiers

/// Página de un juego, traducción de GamePage/GameAreas del original 0.2.3:
/// carátula, nombre y estado, botón Jugar amarillo y rejilla de las 12 áreas
/// en el orden del original. Sin perfil: solo Partidas y Almacenamiento con
/// aviso, como el original. Sin motor aún, Jugar/Construir avisan con verdad
/// (y «Construir igualmente» cuando la versión no es la probada).
struct JuegoView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @State private var aviso: String?
    @State private var confirmarConstruirIgualmente = false
    @State private var jugando = false

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }

    var body: some View {
        Group {
            if let juego {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        cabecera(juego)
                        botonJugar(juego)
                        if juego.tienePerfil {
                            rejillaAreas(juego)
                        } else {
                            Text("Este juego no está en esta versión de Peanuts Native: "
                                 + "no tiene perfil, así que no se puede construir todavía.")
                                .foregroundStyle(tema.texto2)
                            rejillaSinPerfil(juego)
                        }
                    }
                    .padding(16)
                }
                .background(tema.fondo)
                .navigationTitle(juego.catalogo.nombre)
                .navigationBarTitleDisplayMode(.inline)
            } else {
                Text("Este juego ya no está en la biblioteca.")
                    .foregroundStyle(tema.texto2)
                    .padding()
                    .background(tema.fondo)
            }
        }
        .alert("Peanuts Native", isPresented: Binding(
                    get: { aviso != nil },
                    set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: {
            Text(aviso ?? "")
        }
        .fullScreenCover(isPresented: $jugando) {
            VentanaJuegoView()
        }
        .alert("Construir igualmente", isPresented: $confirmarConstruirIgualmente) {
            Button("Cancelar", role: .cancel) {}
            Button("Construir igualmente") {
                if let juego { avisoConstruccion(juego) }
            }
        } message: {
            Text(mensajeVersionNoProbada)
        }
    }

    private var mensajeVersionNoProbada: String {
        guard let juego else { return "" }
        return "Tu copia es la versión \(juego.versionDetectada ?? "desconocida") y "
            + "la probada es \(juego.catalogo.versiones.joined(separator: ", ")). "
            + "Puede que no arranque o que dibuje mal."
    }

    // MARK: Cabecera y Jugar

    private func cabecera(_ juego: JuegoBiblioteca) -> some View {
        HStack(alignment: .top, spacing: 16) {
            CaratulaJuego(juego: juego)
                .frame(width: 120, height: 120)
            VStack(alignment: .leading, spacing: 6) {
                Text(juego.catalogo.nombre)
                    .font(.title3.bold())
                    .foregroundStyle(tema.texto)
                HStack(spacing: 6) {
                    Image(systemName: juego.estaListo
                          ? "checkmark.circle.fill" : "hammer.circle")
                        .foregroundStyle(juego.estaListo ? tema.hoja : tema.peligro)
                    Text(juego.textoEstado)
                        .font(.subheadline.bold())
                        .foregroundStyle(juego.estaListo ? tema.hoja : tema.texto)
                }
                Text(juego.textoVersion)
                    .font(.subheadline)
                    .foregroundStyle(tema.texto2)
                if juego.tiempoJugadoSegundos > 0 {
                    Text("Jugado: \(textoTiempo(juego.tiempoJugadoSegundos))")
                        .font(.caption)
                        .foregroundStyle(tema.texto2)
                }
                Text(juego.catalogo.titleID)
                    .font(.caption.monospaced())
                    .foregroundStyle(tema.texto2)
            }
            Spacer()
        }
    }

    private func botonJugar(_ juego: JuegoBiblioteca) -> some View {
        HStack(spacing: 12) {
            Button {
                accionPrincipal(juego)
            } label: {
                Label(juego.estaListo ? "Jugar" : "Construir",
                      systemImage: juego.estaListo ? "play.fill" : "hammer.fill")
                    .font(.headline)
                    .foregroundStyle(tema.sobrePrimario)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(tema.primario, in: Capsule())
            }
            if juego.estaListo {
                Button("Construir de nuevo") { avisoConstruccion(juego) }
                    .font(.subheadline.bold())
                    .foregroundStyle(tema.acento)
            }
        }
    }

    /// Toque principal, como el original: jugar si está listo, construir si
    /// falta. Jugar prepara el arranque real del host (ArranqueHost) y
    /// presenta la ventana del juego; si algo falta, el aviso dice qué.
    private func accionPrincipal(_ juego: JuegoBiblioteca) {
        if juego.estaListo {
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
        } else if !tienda.clavesImportadas || !tienda.firmwareImportado {
            aviso = "Antes de construir hacen falta tus claves (prod.keys) y tu "
                + "firmware. Añádelos en Importar."
        } else if juego.estado == .versionNoProbada {
            confirmarConstruirIgualmente = true
        } else {
            avisoConstruccion(juego)
        }
    }

    private func avisoConstruccion(_ juego: JuegoBiblioteca) {
        let env: String = CatalogoInterruptores.fusionando(
            entornoExtra: juego.ajustes.entornoExtra,
            sobre: CatalogoInterruptores.envTxt(
                global: tienda.ajustes.interruptoresGlobales,
                juego: juego.ajustes.interruptores),
            amiibo: juego.ajustes.amiiboEfectivo(
                global: tienda.ajustes.amiiboGlobal))
        _ = PuenteMotor.aplicarEnv(titleID: juego.catalogo.titleID,
                                  envTxt: env)
        if let motivo = ConstructorJuego.compartido.construir(
            juego: juego, tienda: tienda) {
            aviso = motivo
        } else {
            aviso = "Construcción en cola en este iPhone. Los pasos están "
                + "en el área Construir de esta página."
        }
    }

    // MARK: Rejilla de áreas

    private struct Area: Identifiable {
        let titulo: String
        let icono: String
        let subtitulo: String
        var id: String { titulo }
    }

    private func areas(_ juego: JuegoBiblioteca) -> [Area] {
        [
            Area(titulo: "Gráficos", icono: "display",
                 subtitulo: subtituloGraficos(juego)),
            Area(titulo: "Mods y trucos", icono: "puzzlepiece.extension",
                 subtitulo: subtituloMods(juego)),
            Area(titulo: "Partidas", icono: "externaldrive",
                 subtitulo: "Copia, restaurar, importar"),
            Area(titulo: "Opciones del juego", icono: "slider.horizontal.3",
                 subtitulo: juego.ajustes.idiomaJuego ?? "Idioma de la consola"),
            Area(titulo: "Controles", icono: "gamecontroller",
                 subtitulo: juego.ajustes.controlesTactiles
                    ? "Táctiles activados" : "Solo mando"),
            Area(titulo: "amiibo", icono: "figure.stand",
                 subtitulo: juego.ajustes.amiiboVirtual ?? "Sin amiibo virtual"),
            Area(titulo: "Companion", icono: "rectangle.on.rectangle",
                 subtitulo: juego.ajustes.panelCompanion
                    ? "Panel en el juego" : "Oculto"),
            Area(titulo: "Construir", icono: "hammer",
                 subtitulo: juego.textoEstado),
            Area(titulo: "Archivos", icono: "folder",
                 subtitulo: "\(juego.archivos.count) archivos"),
            Area(titulo: "Ayuda", icono: "questionmark.circle",
                 subtitulo: "Tiempo, registros, informar"),
            Area(titulo: "Peanuts Online", icono: "globe",
                 subtitulo: "Apagado también en Android: Nextendo cerró sus servidores"),
            Area(titulo: "Avanzado", icono: "wrench.and.screwdriver",
                 subtitulo: subtituloAvanzado(juego)),
        ]
    }

    private func subtituloMods(_ juego: JuegoBiblioteca) -> String {
        let cuenta = tienda.superficie.mods.filter { $0.juegoID == juego.id }.count
        return cuenta == 0 ? "Ningún mod añadido" : "\(cuenta) añadidos"
    }

    private func subtituloGraficos(_ juego: JuegoBiblioteca) -> String {
        let modo = (juego.ajustes.modoConsola ?? tienda.ajustes.modoConsolaGlobal).rawValue
        let escala = juego.ajustes.escalaResolucion ?? tienda.ajustes.escalaResolucionGlobal
        return "\(modo) · \(String(format: "%.2gx", locale: Locale(identifier: "es_ES"), escala))"
    }

    private func subtituloAvanzado(_ juego: JuegoBiblioteca) -> String {
        var activos: [String] = []
        if juego.ajustes.ahorroRAM { activos.append("Ahorro de RAM") }
        if juego.ajustes.nucleosRapidos { activos.append("Núcleos rápidos") }
        return activos.isEmpty ? "Valores del perfil" : activos.joined(separator: " · ")
    }

    private func rejillaAreas(_ juego: JuegoBiblioteca) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(areas(juego)) { area in
                NavigationLink {
                    destino(area.titulo, juego: juego)
                } label: {
                    tarjetaArea(area)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func rejillaSinPerfil(_ juego: JuegoBiblioteca) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            NavigationLink { AreaPartidas(juegoID: juego.id) } label: {
                tarjetaArea(Area(titulo: "Partidas", icono: "externaldrive",
                                 subtitulo: "Copia, restaurar, importar"))
            }
            .buttonStyle(.plain)
            NavigationLink { AreaArchivos(juegoID: juego.id) } label: {
                tarjetaArea(Area(titulo: "Almacenamiento", icono: "internaldrive",
                                 subtitulo: "\(juego.archivos.count) archivos"))
            }
            .buttonStyle(.plain)
        }
    }

    private func tarjetaArea(_ area: Area) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: area.icono)
                .font(.title3)
                .foregroundStyle(tema.acento)
            Text(area.titulo)
                .font(.subheadline.bold())
                .foregroundStyle(tema.texto)
                .multilineTextAlignment(.leading)
            Text(area.subtitulo)
                .font(.caption)
                .foregroundStyle(tema.texto2)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(tema.bordeTarjeta))
    }

    @ViewBuilder
    private func destino(_ titulo: String, juego: JuegoBiblioteca) -> some View {
        switch titulo {
        case "Gráficos": AreaGraficos(juegoID: juego.id)
        case "Mods y trucos": AreaMods(juegoID: juego.id)
        case "Partidas": AreaPartidas(juegoID: juego.id)
        case "Opciones del juego": AreaOpciones(juegoID: juego.id)
        case "Controles": AreaControles(juegoID: juego.id)
        case "amiibo": AreaAmiibo(juegoID: juego.id)
        case "Companion": AreaCompanion(juegoID: juego.id)
        case "Construir": AreaConstruir(juegoID: juego.id)
        case "Archivos": AreaArchivos(juegoID: juego.id)
        case "Ayuda": AreaAyuda(juegoID: juego.id)
        case "Peanuts Online": AreaOnline(juegoID: juego.id)
        default: AreaAvanzado(juegoID: juego.id)
        }
    }
}

func textoTiempo(_ segundos: Int) -> String {
    let horas = segundos / 3600
    let minutos = (segundos % 3600) / 60
    if horas > 0 { return "\(horas) h \(minutos) min" }
    return "\(minutos) min"
}

// MARK: - Selector con «Predeterminado (…)» primero, como el original

/// Diálogo de opción única con radio: la primera opción es siempre
/// «Predeterminado (valor global)», igual que en Android.
struct SelectorPredeterminado<T: Hashable>: View {
    let titulo: String
    let textoPredeterminado: String
    let opciones: [(valor: T, texto: String)]
    @Binding var seleccion: T?   // nil = predeterminado

    var body: some View {
        Section(titulo) {
            fila(texto: "Predeterminado (\(textoPredeterminado))",
                 elegida: seleccion == nil) { seleccion = nil }
            ForEach(Array(opciones.enumerated()), id: \.offset) { _, opcion in
                fila(texto: opcion.texto, elegida: seleccion == opcion.valor) {
                    seleccion = opcion.valor
                }
            }
        }
    }

    private func fila(texto: String, elegida: Bool,
                      accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            HStack {
                Text(texto).foregroundStyle(.primary)
                Spacer()
                Image(systemName: elegida ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(elegida ? Color.accentColor : .secondary)
            }
        }
    }
}

/// Base común de las áreas: acceso al juego y a sus ajustes persistidos.
struct AreaBase<Contenido: View>: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    let titulo: String
    @ViewBuilder var contenido: (JuegoBiblioteca, Binding<AjustesJuego>) -> Contenido

    var body: some View {
        Group {
            if let juego = tienda.biblioteca.first(where: { $0.id == juegoID }),
               let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                Form { contenido(juego, ajustes) }.temaFormulario()
            } else {
                Text("Este juego ya no está en la biblioteca.").padding()
            }
        }
        .navigationTitle(titulo)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Áreas

struct AreaGraficos: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Gráficos") { _, ajustes in
            Section("Controlador") {
                LabeledContent("Controlador gráfico", value: "Metal")
                Text("En Android se elige un driver Turnip; en iPhone los gráficos "
                     + "van directos a Metal, sin driver que elegir.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SelectorPredeterminado(
                titulo: "Modo consola",
                textoPredeterminado: tienda.ajustes.modoConsolaGlobal.rawValue,
                opciones: AjustesJuego.ModoConsola.allCases.map { (valor: $0, texto: $0.rawValue) },
                seleccion: ajustes.modoConsola)
            Section("Imagen") {
                HStack {
                    Text("Escala de resolución")
                    Slider(value: Binding<Double>(
                        get: { ajustes.wrappedValue.escalaResolucion
                            ?? tienda.ajustes.escalaResolucionGlobal },
                        set: { ajustes.wrappedValue.escalaResolucion = $0 }),
                           in: 0.5...2.0, step: 0.25)
                    Text(String(format: "%.2gx",
                                locale: Locale(identifier: "es_ES"),
                                ajustes.wrappedValue.escalaResolucion
                                    ?? tienda.ajustes.escalaResolucionGlobal))
                        .monospacedDigit()
                }
                if ajustes.wrappedValue.escalaResolucion != nil {
                    Button("Predeterminado (\(String(format: "%.2gx", locale: Locale(identifier: "es_ES"), tienda.ajustes.escalaResolucionGlobal)))") {
                        ajustes.wrappedValue.escalaResolucion = nil
                    }
                }
                HStack {
                    Text("Nitidez")
                    Slider(value: ajustes.nitidez, in: 0...1)
                }
            }
            SelectorPredeterminado(
                titulo: "Reescalador",
                textoPredeterminado: tienda.ajustes.reescaladorGlobal.rawValue,
                opciones: Reescalador.allCases.map { (valor: $0, texto: $0.rawValue) },
                seleccion: ajustes.reescalador)
            Section {
                Text("Donde el original usa SGSR 1 o FSR 1, en iPhone reescala "
                     + "MetalFX. La calidad por defecto es la original, sin recortes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SelectorPredeterminado(
                titulo: "Relación de aspecto",
                textoPredeterminado: "La del juego",
                opciones: [(valor: "16:9", texto: "16:9"), (valor: "4:3", texto: "4:3"),
                           (valor: "21:9", texto: "21:9")],
                seleccion: ajustes.relacionAspecto)
            SelectorPredeterminado(
                titulo: "Límite de fps",
                textoPredeterminado: tienda.ajustes.limiteFpsGlobal == 0
                    ? "El del juego" : "\(tienda.ajustes.limiteFpsGlobal)",
                opciones: [(valor: 0, texto: "El del juego"), (valor: 30, texto: "30"),
                           (valor: 60, texto: "60"),
                           (valor: 90, texto: "90 (experimental)"),
                           (valor: 120, texto: "120 (experimental)")],
                seleccion: ajustes.limiteFps)
            Section("Velocidad") {
                Toggle("Mantener 60 fps", isOn: ajustes.mantener60)
                Toggle("Velocidad completa del juego", isOn: ajustes.velocidadCompleta)
                Toggle("Resolución dinámica", isOn: Binding<Bool>(
                    get: { ajustes.wrappedValue.resolucionDinamica
                        ?? tienda.ajustes.resolucionDinamicaGlobal },
                    set: { ajustes.wrappedValue.resolucionDinamica = $0 }))
                Toggle("Generación de fotogramas", isOn: ajustes.generacionFotogramas)
                Text("Sin Lossless.dll en iOS: la generación de fotogramas se "
                     + "aplicará con el método de Metal cuando llegue el motor. "
                     + "El resto de esta área se guarda por juego; el host "
                     + "aún no lo lee al jugar, así que todavía no cambia "
                     + "la imagen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct AreaMods: View {
    let juegoID: String
    var body: some View { ModsJuegoView(juegoID: juegoID) }
}

struct AreaPartidas: View {
    let juegoID: String
    var body: some View { PartidasJuegoView(juegoID: juegoID) }
}

struct AreaOpciones: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Opciones del juego") { _, ajustes in
            SelectorPredeterminado(
                titulo: "Idioma del juego",
                textoPredeterminado: "El de la consola",
                opciones: [(valor: "Español", texto: "Español"),
                           (valor: "Inglés", texto: "Inglés"),
                           (valor: "Francés", texto: "Francés"),
                           (valor: "Japonés", texto: "Japonés")],
                seleccion: ajustes.idiomaJuego)
            Section {
                Toggle("Trucos", isOn: ajustes.trucosActivados)
                Toggle("Link Play", isOn: ajustes.linkPlay)
            }
            // Tri-estado del original: la elección de este juego
            // manda; sin elección, el interruptor global.
            SelectorPredeterminado(
                titulo: "amiibo",
                textoPredeterminado: tienda.ajustes.amiiboGlobal
                    ? "activado en todos los juegos"
                    : "apagado en todos los juegos",
                opciones: [(valor: true, texto: "Activado en este juego"),
                           (valor: false, texto: "Apagado en este juego")],
                seleccion: ajustes.amiiboEleccion)
            SelectorPredeterminado(
                titulo: "Hora del día",
                textoPredeterminado: "La real",
                opciones: [(valor: "Mañana", texto: "Mañana"),
                           (valor: "Mediodía", texto: "Mediodía"),
                           (valor: "Tarde", texto: "Tarde"),
                           (valor: "Noche", texto: "Noche")],
                seleccion: ajustes.horaDelDia)
            Section {
                Text("Los interruptores propios del perfil de este juego "
                     + "aparecerán aquí con el motor, como en el original. "
                     + "Idioma, trucos, amiibo, Link Play y hora se guardan "
                     + "por juego; salvo amiibo (env.txt), el host aún no "
                     + "los lee al jugar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct AreaControles: View {
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Controles") { _, ajustes in
            Section {
                Toggle("Vibración", isOn: ajustes.vibracion)
                Toggle("Mando en pantalla", isOn: ajustes.controlesTactiles)
                if ajustes.wrappedValue.controlesTactiles {
                    HStack {
                        Text("Opacidad")
                        Slider(value: ajustes.opacidadControles, in: 0.45...1.0)
                    }
                }
                HStack {
                    Text("Sensibilidad de movimiento")
                    Slider(value: ajustes.sensibilidadMovimiento, in: 0.25...2.0)
                }
                Toggle("Etiquetas Xbox", isOn: ajustes.etiquetasXbox)
            }
            Section("Mando en pantalla") {
                NavigationLink("Editar disposición táctil") {
                    EditorTactilView(juegoID: juegoID)
                }
                Text("Cada botón por separado: arrastrar, tamaño, opacidad, "
                     + "color y ocultar, como el editor del original. "
                     + "Vibración, opacidad, movimiento y etiquetas Xbox se "
                     + "guardan por juego; el host aún no los lee al jugar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Asignación de botones") {
                Text("Con un mando conectado se asigna aquí, botón a botón, "
                     + "como en el original; llega con el mando y el motor.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct AreaAmiibo: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "amiibo") { _, ajustes in
            SelectorPredeterminado(
                titulo: "amiibo en este juego",
                textoPredeterminado: tienda.ajustes.amiiboGlobal
                    ? "activado en todos los juegos"
                    : "apagado en todos los juegos",
                opciones: [(valor: true, texto: "Activado en este juego"),
                           (valor: false, texto: "Apagado en este juego")],
                seleccion: ajustes.amiiboEleccion)
            Section {
                Toggle("amiibo (global)", isOn: $tienda.ajustes.amiiboGlobal)
                LabeledContent("amiibo virtual",
                               value: ajustes.wrappedValue.amiiboVirtual ?? "Ninguno")
                NavigationLink("Colección y asignar a este juego") {
                    AmiiboColeccionView(juegoID: juegoID)
                }
            }
            Section {
                Text("En iPhone el amiibo es virtual, por software: no hay NFC "
                     + "de consola que fingir, igual que el modelo del original. "
                     + "Cuando el juego lo busca, la tarjeta del menú rápido "
                     + "lo coloca.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct AreaCompanion: View {
    let juegoID: String
    @EnvironmentObject private var tienda: Tienda
    @State private var instalando = false
    @State private var aviso: String?
    @State private var catalogo: [CompanionRuntime.EntradaCatalogo]?
    @State private var trabajando = false

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Companion") { _, ajustes in
            Section {
                LabeledContent("Companion instalado",
                               value: ajustes.wrappedValue.companionPaquete
                                   ?? "Ninguno todavía")
                Button("Instalar companion desde archivo (.dsmod.zip)") {
                    instalando = true
                }
                .disabled(trabajando)
                if ajustes.wrappedValue.companionPaquete != nil {
                    Button("Quitar companion", role: .destructive) {
                        CompanionRuntime.quitar(titleID: juegoID)
                        ajustes.wrappedValue.companionPaquete = nil
                        ajustes.wrappedValue.companionBookmark = nil
                        aviso = "Companion quitado. El panel mostrará "
                            + "las estadísticas, como sin companion."
                    }
                }
                Toggle("Mostrar el companion", isOn: ajustes.panelCompanion)
                Picker("Qué muestra", selection: ajustes.companionMuestra) {
                    ForEach(["Automático", "Mapa", "Equipo", "Objetos", "Misiones",
                             "Estadísticas"], id: \.self) { Text($0).tag($0) }
                }
            }
            Section("Catálogo de companions") {
                if let catalogo {
                    if catalogo.isEmpty {
                        Text("No hay companion publicado para este juego.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(catalogo) { entrada in
                        Button {
                            descargar(entrada)
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(entrada.paquete)
                                    Text("Versión \(entrada.version)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.down.circle")
                            }
                        }
                        .disabled(trabajando)
                    }
                } else {
                    Button("Buscar companions para este juego") {
                        buscarCatalogo()
                    }
                    .disabled(trabajando)
                    Text("Solo se consulta el catálogo cuando lo pides; "
                         + "nada se descarga sin tocar una entrada.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("En el juego") {
                NavigationLink("Vista previa: menús, panel y overlay") {
                    VistaPreviaEnJuegoView(juegoID: juegoID)
                }
            }
            Section {
                Text("En Android va en la segunda pantalla; en tu iPhone va en "
                     + "un panel dentro del juego, leído en vivo como el original. "
                     + "Sin companion, el panel muestra las estadísticas. "
                     + "Instalar desde archivo no necesita internet: el paquete "
                     + "se comprueba entero (juego, versión, huella de su "
                     + "módulo) y queda activo junto al pack, donde el "
                     + "runtime lo busca al arrancar. Un companion que "
                     + "necesita su módulo Android no carga en iOS y el "
                     + "panel lo dice tal cual.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .fileImporter(isPresented: $instalando, allowedContentTypes: [.item, .zip],
                      allowsMultipleSelection: false) { resultado in
            guard case .success(let urls) = resultado, let url = urls.first
            else { return }
            instalarArchivo(url)
        }
        .alert("Companion", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
    }

    /// Archivo elegido: leer + decidir + instalar de verdad
    /// (CompanionRuntime). Si se rechaza, el motivo exacto y no
    /// se registra nada como instalado.
    private func instalarArchivo(_ url: URL) {
        trabajando = true
        let marca = tienda.bookmark(de: url)
        Task.detached(priority: .userInitiated) {
            let accediendo = url.startAccessingSecurityScopedResource()
            defer {
                if accediendo { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let datos = try Data(contentsOf: url)
                let info = try CompanionRuntime.instalar(
                    datos: datos, nombreArchivo: url.lastPathComponent,
                    para: juegoID)
                await MainActor.run {
                    registrar(info, marca: marca)
                    aviso = "Companion instalado: \(info.paqueteArchivo ?? info.nombre) "
                        + "\(info.version). Entrará al arrancar el juego."
                    trabajando = false
                }
            } catch let rechazo as CompanionRuntime.Rechazo {
                await MainActor.run {
                    aviso = rechazo.texto
                    trabajando = false
                }
            } catch {
                await MainActor.run {
                    aviso = "No se pudo leer ese archivo: "
                        + error.localizedDescription
                    trabajando = false
                }
            }
        }
    }

    private func buscarCatalogo() {
        trabajando = true
        Task {
            do {
                catalogo = try await CompanionRuntime.catalogo(
                    titleID: juegoID)
            } catch {
                aviso = "El catálogo no respondió. Comprueba tu "
                    + "conexión y vuelve a pedirlo."
            }
            trabajando = false
        }
    }

    private func descargar(_ entrada: CompanionRuntime.EntradaCatalogo) {
        trabajando = true
        Task {
            do {
                let info = try await CompanionRuntime.descargar(entrada)
                registrar(info, marca: nil)
                aviso = "Companion descargado e instalado: "
                    + "\(entrada.paquete) \(info.version). Entrará al "
                    + "arrancar el juego."
            } catch let rechazo as CompanionRuntime.Rechazo {
                aviso = rechazo.texto
            } catch {
                aviso = "La descarga no llegó entera; no se ha "
                    + "instalado nada."
            }
            trabajando = false
        }
    }

    private func registrar(_ info: CompanionRuntime.Info, marca: Data?) {
        guard let ajustes = tienda.ajustesDeJuego(id: juegoID)
        else { return }
        ajustes.wrappedValue.companionPaquete =
            "\(info.paqueteArchivo ?? info.nombre) \(info.version)"
        ajustes.wrappedValue.companionBookmark = marca
    }
}

struct AreaConstruir: View {
    @EnvironmentObject var tienda: Tienda
    @ObservedObject private var constructor = ConstructorJuego.compartido
    let juegoID: String
    @State private var aviso: String?
    @State private var confirmarIgualmente = false
    @State private var juegoPendiente: JuegoBiblioteca?

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Construir") { juego, _ in
            Section("Archivos encontrados") {
                tarjetaArchivo("Base", juego.archivoBase)
                tarjetaArchivo("Actualización", juego.archivoActualizacion)
                if juego.archivosDLC.isEmpty {
                    LabeledContent("DLC", value: "Ninguno")
                } else {
                    ForEach(juego.archivosDLC) { dlc in
                        tarjetaArchivo("DLC", dlc)
                    }
                }
            }
            Section {
                LabeledContent("Estado", value: juego.textoEstado)
                LabeledContent("Versión con perfil",
                               value: juego.catalogo.versiones.joined(separator: ", "))
                if let detectada = juego.versionDetectada {
                    LabeledContent("Versión de tu copia", value: detectada)
                }
                Button(juego.estaListo ? "Construir de nuevo" : "Construir") {
                    construir(juego)
                }
                Text("Se construye en el propio iPhone, sin subir nada: tus claves "
                     + "y tu juego nunca salen del dispositivo. En Android tarda "
                     + "de 5 a 40 minutos según el juego.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Construcción en este iPhone") {
                VistaConstructorJuego(constructor: constructor)
            }
        }
        .alert("Construir", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .alert("Construir igualmente", isPresented: $confirmarIgualmente) {
            Button("Cancelar", role: .cancel) {}
            Button("Construir igualmente") { avisoMotor(juegoPendiente) }
        } message: {
            Text("La versión de tu copia no es la probada. "
                 + "Puede que no arranque o que dibuje mal.")
        }
    }

    @ViewBuilder
    private func tarjetaArchivo(_ titulo: String, _ archivo: ArchivoJuego?) -> some View {
        if let archivo {
            VStack(alignment: .leading, spacing: 2) {
                Text(titulo).font(.subheadline.bold())
                Text(archivo.nombre).font(.caption)
                Text(archivo.rutaRelativa)
                    .font(.caption2).foregroundStyle(.secondary)
            }
        } else {
            LabeledContent(titulo, value: "No encontrado")
        }
    }

    private func construir(_ juego: JuegoBiblioteca) {
        if !tienda.clavesImportadas || !tienda.firmwareImportado {
            aviso = "Antes de construir hacen falta tus claves (prod.keys) y tu "
                + "firmware. Añádelos en Importar."
        } else if juego.estado == .versionNoProbada {
            juegoPendiente = juego
            confirmarIgualmente = true
        } else {
            avisoMotor(juego)
        }
    }

    private func avisoMotor(_ juego: JuegoBiblioteca?) {
        let interruptores: [String: String] =
            juego?.ajustes.interruptores ?? [:]
        let env: String = CatalogoInterruptores.fusionando(
            entornoExtra: juego?.ajustes.entornoExtra ?? "",
            sobre: CatalogoInterruptores.envTxt(
                global: tienda.ajustes.interruptoresGlobales,
                juego: interruptores),
            amiibo: juego?.ajustes.amiiboEfectivo(
                global: tienda.ajustes.amiiboGlobal) ?? false)
        _ = PuenteMotor.aplicarEnv(titleID: juego?.catalogo.titleID,
                                  envTxt: env)
        guard let juego else {
            aviso = "Elige un juego de tu biblioteca para construirlo."
            return
        }
        if let motivo = constructor.construir(juego: juego, tienda: tienda) {
            aviso = motivo
        } else {
            aviso = "Construcción en cola en este iPhone. Los pasos y el "
                + "permiso del kit, si hace falta, están en «Construcción "
                + "en este iPhone», aquí abajo."
        }
    }
}

struct AreaArchivos: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @State private var aviso: String?
    @State private var eligiendoCaratula = false

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Archivos") { juego, _ in
            Section("En tu carpeta de juegos") {
                if juego.archivos.isEmpty {
                    Text("Sin archivos encontrados.").foregroundStyle(.secondary)
                } else {
                    ForEach(juego.archivos) { archivo in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(archivo.nombre)
                            Text("\(archivo.tipo.rawValue) · \(archivo.formato) · "
                                 + archivo.rutaRelativa)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Volver a escanear la carpeta") { tienda.escanear() }
            }
            Section("Carátula") {
                Button("Elegir carátula propia") { eligiendoCaratula = true }
                Text("Si tu carpeta trae una imagen (cover.jpg, icon.png o una con "
                     + "el nombre del juego), la biblioteca la usa sola.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Pack") {
                LabeledContent("Dónde vive",
                               value: "Archivos › Peanuts › packs › "
                                   + juego.catalogo.titleID)
                if let pack = RutasJuego.pack(titleID: juego.catalogo.titleID),
                   FileManager.default.fileExists(atPath: pack.path) {
                    ShareLink(item: pack) {
                        Label("Exportar pack (compartir su carpeta)",
                              systemImage: "square.and.arrow.up")
                    }
                } else {
                    Text("Todavía no hay pack de este juego: se crea al "
                         + "construirlo y aparecerá en esa carpeta.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Importar pack…") {
                    aviso = "Trae la carpeta del pack a Archivos › Peanuts "
                        + "› packs › \(juego.catalogo.titleID) y la app la "
                        + "usará al jugar. Importar un .zip desde aquí, con "
                        + "la comprobación de título y versión del original, "
                        + "aún no está: sin esa comprobación no se pisa un "
                        + "pack que ya tengas."
                }
                LabeledContent("Partidas",
                               value: "Archivos › Peanuts › saves › "
                                   + juego.catalogo.titleID)
            }
        }
        .alert("Archivos", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .fileImporter(isPresented: $eligiendoCaratula,
                      allowedContentTypes: [.image],
                      allowsMultipleSelection: false) { resultado in
            guard case .success(let urls) = resultado, let url = urls.first else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            if let datos = try? Data(contentsOf: url), datos.count <= 5 * 1024 * 1024 {
                tienda.guardarCaratulaPropia(id: juegoID, datos: datos)
            } else {
                aviso = "Esa imagen no se pudo leer o pesa más de 5 MB."
            }
        }
    }
}

struct AreaAyuda: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Ayuda") { juego, ajustes in
            Section {
                LabeledContent("Jugado", value: textoTiempo(juego.tiempoJugadoSegundos))
                LabeledContent("Title ID", value: juego.catalogo.titleID)
                LabeledContent("Estado", value: juego.textoEstado)
                LabeledContent("Versión con perfil",
                               value: juego.catalogo.versiones.joined(separator: ", "))
                if let detectada = juego.versionDetectada {
                    LabeledContent("Versión de tu copia", value: detectada)
                }
            }
            Section("Informar de cómo funciona") {
                Picker("Tu informe", selection: Binding(
                    get: { ajustes.wrappedValue.informeFuncionamiento ?? "Sin informar" },
                    set: { ajustes.wrappedValue.informeFuncionamiento =
                        $0 == "Sin informar" ? nil : $0 })) {
                    ForEach(["Sin informar", "Perfecto", "Bien", "Con fallos",
                             "No arranca"], id: \.self) { Text($0).tag($0) }
                }
                Text("Se guarda en tu iPhone. Nada se envía sin tu permiso.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Registros") {
                ShareLink(item: textoRegistro(juego)) {
                    Label("Compartir registro", systemImage: "square.and.arrow.up")
                }
                Button("Volver a escanear") { tienda.escanear() }
            }
        }
    }

    private func textoRegistro(_ juego: JuegoBiblioteca) -> String {
        let registroMotor = PuenteMotor.registro()
        return """
        Peanuts Native iOS 0.2.3
        Juego: \(juego.catalogo.nombre) (\(juego.catalogo.titleID))
        Estado: \(juego.textoEstado)
        Versión con perfil: \(juego.catalogo.versiones.joined(separator: ", "))
        Versión detectada: \(juego.versionDetectada ?? "sin detectar")
        Archivos: \(juego.archivos.map(\.nombre).joined(separator: ", "))

        Registro del motor:
        \(registroMotor.isEmpty ? "Sin registro del motor." : registroMotor)
        """
    }
}

struct AreaOnline: View {
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Peanuts Online") { _, _ in
            Section("Peanuts Local") {
                NavigationLink("Crear o unirse a una sala (misma Wi-Fi)") {
                    LocalView(juegoID: juegoID)
                }
                Text("Juego local inalámbrico desde el propio juego, como el "
                     + "original; la red real espera al motor.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Peanuts Online") {
                LabeledContent("Estado", value: "Apagado")
                Text("Apagado también en Android: Nextendo cerró sus servidores y el proveedor viene desactivado desde 0.2.0; el código se queda. Esta tarjeta no promete juego en línea.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct AreaAvanzado: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Avanzado") { _, ajustes in
            Section {
                Toggle("Ahorro de RAM", isOn: ajustes.ahorroRAM)
                Text("RAM saver: usa menos memoria a cambio de cargar más a menudo.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Usar núcleos rápidos", isOn: ajustes.nucleosRapidos)
                Text("Use fast cores: pone el juego en los núcleos de rendimiento.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Gráficos") {
                Toggle("Temporización de GPU", isOn: ajustes.temporizacionGPU)
                Toggle("Dibujos instanciados", isOn: ajustes.dibujosInstanciados)
                Toggle("Pasadas de render clásicas", isOn: ajustes.pasadasClasicas)
                Toggle("Pipelines en segundo plano", isOn: ajustes.pipelinesFondo)
            }
            Section {
                Toggle("Pausa al volver", isOn: ajustes.pausaAlVolver)
            }
            Section("Interruptores avanzados") {
                NavigationLink("Catálogo DM_ (\(ajustes.interruptores.wrappedValue.count) fijados)") {
                    InterruptoresView(
                        titulo: "Avanzado",
                        valores: ajustes.interruptores,
                        mostrarDesarrollador:
                            tienda.ajustes.mostrarOpcionesDesarrollador)
                }
            }
            Section {
                Text("Estos interruptores se guardan por juego; el host aún "
                     + "no los lee al jugar. Los DM_ de abajo sí viajan en "
                     + "el env.txt del arranque.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Entorno extra") {
                TextField("DM_…=valor, uno por línea", text: ajustes.entornoExtra,
                          axis: .vertical)
                    .autocorrectionDisabled()
                    .font(.caption.monospaced())
                Text("Lo que escribas aquí gana sobre el catálogo, como en "
                     + "el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
