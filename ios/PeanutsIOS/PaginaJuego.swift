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
        .onChange(of: jugando) { _, ahora in
            // Al cerrar la ventana, la sesión se guarda entera;
            // si el proceso muere con el juego, queda lo
            // guardado cada 15 s (TiempoJugado).
            if !ahora { TiempoJugado.compartido.detener() }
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
        let probada = juego.catalogo.versiones.isEmpty
            ? "no hay una versión probada registrada"
            : "la probada es "
                + juego.catalogo.versiones.joined(separator: ", ")
        return "Tu copia es la versión \(juego.versionDetectada ?? "desconocida") y "
            + "\(probada). Puede que no arranque o que dibuje mal."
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
                    // PlayTime.line: total y última vez.
                    Text("Jugado: \(textoTiempo(juego.tiempoJugadoSegundos))"
                         + textoUltimaVez(juego))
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
            if !juego.tienePerfil {
                // Sin perfil no hay Construir que ofrecer, como
                // el original: solo Partidas y Almacenamiento.
                Label("Sin perfil todavía", systemImage: "hammer")
                    .font(.headline)
                    .foregroundStyle(tema.texto2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(tema.tinte, in: Capsule())
            } else {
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
    }

    /// Toque principal, como el original: jugar si está listo, construir si
    /// falta. Jugar prepara el arranque real del host (ArranqueHost) y
    /// presenta la ventana del juego; si algo falta, el aviso dice qué.
    private func accionPrincipal(_ juego: JuegoBiblioteca) {
        if juego.estaListo {
            // Mods, trucos y companion se sincronizan antes de
            // leer el entorno: overlay DM_ROMFS_OVERLAY, DM_CHEATS
            // y PN_COMPANION=off salen de lo activado ahora, no de
            // la última visita a cada pantalla.
            _ = ModsYTrucosAplicados.sincronizarMods(
                tienda: tienda, juegoID: juego.id)
            _ = ModsYTrucosAplicados.sincronizarTrucos(
                tienda: tienda, juegoID: juego.id)
            _ = CompanionRuntime.sincronizarLineaArranque(
                tienda: tienda, juegoID: juego.id)
            let juegoFresco = tienda.biblioteca.first {
                $0.id == juego.id
            } ?? juego
            // Local es solo LAN: ninguna línea manual de internet
            // (DM_COOP_INTERNET/ROOM/RELAY) llega al arranque; las
            // del arranque armado ya emiten internet apagado.
            let entornoExtra = juegoFresco.ajustes.entornoExtra
                .split(separator: "\n").map(String.init)
                .filter { linea in
                    let limpia = linea.trimmingCharacters(
                        in: .whitespaces)
                    return !limpia.hasPrefix("DM_COOP_INTERNET=")
                        && !limpia.hasPrefix("DM_COOP_ROOM=")
                        && !limpia.hasPrefix("DM_COOP_RELAY=")
                }.joined(separator: "\n")
            let env: String = CatalogoInterruptores.fusionando(
                entornoExtra: entornoExtra,
                sobre: CatalogoInterruptores.envTxt(
                    global: tienda.ajustes.interruptoresGlobales,
                    juego: juegoFresco.ajustes.interruptores),
                amiibo: juegoFresco.ajustes.amiiboEfectivo(
                    global: tienda.ajustes.amiiboGlobal),
                titleID: juegoFresco.catalogo.titleID)
            // Hora concreta, CRT y DRS por rango antes de las
            // líneas del jugador, que ganan (settingsEnv).
            let envParidad: String = (
                LineasArranqueParidad.lineas(
                    juego: juegoFresco.ajustes, global: tienda.ajustes)
                + [env]).filter { !$0.isEmpty }
                .joined(separator: "\n")
            let resultado = ArranqueJuego.preparar(
                juego: juegoFresco,
                carpetaJuegos: tienda.urlCarpetaJuegosParaJugar(),
                envTxt: envParidad,
                ajustesGlobales: tienda.ajustes,
                lineasLocal: LocalRed.lineasEntornoArmado(
                    local: tienda.superficie.local,
                    trucos: tienda.superficie.trucos,
                    juegoID: juegoFresco.id))
            if resultado.correcto {
                // El tiempo jugado empieza a contar con el
                // juego en pantalla (TiempoJugado, PlayTime).
                TiempoJugado.compartido.empezar(juegoID: juegoFresco.id)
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
                global: tienda.ajustes.amiiboGlobal),
            titleID: juego.catalogo.titleID)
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
                 subtitulo: juego.ajustes.idiomaJuego.map(IdiomasConsola.nombre)
                    ?? "Idioma de la consola"),
            Area(titulo: "Controles", icono: "gamecontroller",
                 subtitulo: juego.ajustes.controlesTactiles
                    ? "Táctiles activados" : "Solo mando"),
            Area(titulo: "amiibo", icono: "figure.stand",
                 subtitulo: juego.ajustes.amiiboVirtual ?? "Sin amiibo virtual"),
            Area(titulo: "Pantalla compañera", icono: "rectangle.on.rectangle",
                 subtitulo: juego.ajustes.panelCompanion
                    ? "Panel en el juego" : "Oculto"),
            Area(titulo: "Construir", icono: "hammer",
                 subtitulo: juego.textoEstado),
            Area(titulo: "Archivos", icono: "folder",
                 subtitulo: textoCantidad(juego.archivos.count,
                                             "archivo", "archivos")),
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
        // Sin elección en ningún sitio manda el perfil, no
        // Sobremesa: se dice tal cual.
        let modo = juego.ajustes.modoConsola?.rawValue
            ?? tienda.ajustes.modoConsolaGlobalEleccion?.rawValue
            ?? "El de cada juego"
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
                                 subtitulo: textoCantidad(juego.archivos.count,
                                             "archivo", "archivos")))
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
        case "Pantalla compañera": AreaCompanion(juegoID: juego.id)
        case "Construir": AreaConstruir(juegoID: juego.id)
        case "Archivos": AreaArchivos(juegoID: juego.id)
        case "Ayuda": AreaAyuda(juegoID: juego.id)
        case "Peanuts Online": AreaOnline(juegoID: juego.id)
        default: AreaAvanzado(juegoID: juego.id)
        }
    }
}

/// «Menos de un minuto», «42 min», «3 h 5 min», «120 h»
/// (PlayLedger.text, en español; TiempoJugado.texto).
func textoTiempo(_ segundos: Int) -> String {
    TiempoJugado.texto(segundos: segundos)
}

/// « · última vez 20 nov 2026» para la línea de jugado
/// (PlayTime.line), o nada si nunca se jugó.
func textoUltimaVez(_ juego: JuegoBiblioteca) -> String {
    guard let ultimo = juego.ultimoJugado else { return "" }
    let formato = DateFormatter()
    formato.locale = Locale(identifier: "es_ES")
    formato.dateStyle = .medium
    formato.timeStyle = .none
    return " · última vez \(formato.string(from: ultimo))"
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
                textoPredeterminado: tienda.ajustes.modoConsolaGlobalEleccion?.rawValue
                    ?? "El de cada juego",
                opciones: AjustesJuego.ModoConsola.allCases.map { (valor: $0, texto: $0.rawValue) },
                seleccion: ajustes.modoConsola)
            Section("Imagen") {
                // Pasos exactos del original, sin la posición
                // 1,75 que el deslizador ofrecía y luego saltaba.
                Picker("Escala de resolución", selection: Binding<Double>(
                    get: { ajustes.wrappedValue.escalaResolucion
                        ?? tienda.ajustes.escalaResolucionGlobal },
                    set: { ajustes.wrappedValue.escalaResolucion = $0 })) {
                    ForEach(EscalaResolucion.pasos, id: \.self) { paso in
                        Text(paso == 1.0 ? "1x (el del juego)"
                             : EscalaResolucion.texto(paso)).tag(paso)
                    }
                }
                if ajustes.wrappedValue.escalaResolucion != nil {
                    Button("Predeterminado (\(String(format: "%.2gx", locale: Locale(identifier: "es_ES"), tienda.ajustes.escalaResolucionGlobal)))") {
                        ajustes.wrappedValue.escalaResolucion = nil
                    }
                }
                Picker("Nitidez", selection: ajustes.nitidez) {
                    ForEach(Array(Nitidez.pasos.enumerated()),
                            id: \.offset) { _, paso in
                        Text(paso.nombre).tag(paso.valor)
                    }
                }
            }
            // Los 6 modos del original (CrtFilter.MODES), con
            // «Predeterminado» primero: sin elección manda el
            // global. Viaja como DM_VK_CRT; el present Metal
            // aún no lo lee y no cambia la imagen.
            SelectorPredeterminado(
                titulo: "Filtro CRT",
                textoPredeterminado: FiltroCRT.texto(
                    tienda.ajustes.filtroCRTModo),
                opciones: FiltroCRT.modos.enumerated().map {
                    (valor: $0.offset, texto: $0.element)
                },
                seleccion: ajustes.filtroCRTModo)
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
                opciones: [(valor: 0, texto: "El del juego"), (valor: 15, texto: "15"), (valor: 20, texto: "20"), (valor: 30, texto: "30"), (valor: 40, texto: "40"), (valor: 45, texto: "45"),
                           (valor: 60, texto: "60"),
                           (valor: 90, texto: "90 (experimental)"),
                           (valor: 120, texto: "120 (experimental)")],
                seleccion: ajustes.limiteFps)
            Section("Velocidad") {
                Toggle("Mantener 60 fps", isOn: ajustes.mantener60)
                Toggle("Velocidad completa del juego", isOn: ajustes.velocidadCompleta)
                // Por rango, como el original (Prefs.DRS): el
                // tamaño de render más bajo, hasta el 100 %.
                Picker("Resolución dinámica", selection: Binding<Int>(
                    get: { ajustes.wrappedValue.resolucionDinamicaIndice
                        ?? tienda.ajustes.resolucionDinamicaIndiceGlobal },
                    set: { ajustes.wrappedValue.resolucionDinamicaIndice = $0 })) {
                    ForEach(Array(ResolucionDinamica.minimos.enumerated()),
                            id: \.offset) { indice, _ in
                        Text(ResolucionDinamica.texto(indice)).tag(indice)
                    }
                }
                if ajustes.wrappedValue.resolucionDinamicaIndice != nil {
                    Button("Predeterminado (\(ResolucionDinamica.texto(tienda.ajustes.resolucionDinamicaIndiceGlobal)))") {
                        ajustes.wrappedValue.resolucionDinamicaIndice = nil
                    }
                }
                Toggle("Generación de fotogramas", isOn: ajustes.generacionFotogramas)
                Text("Sin Lossless.dll en iOS: la generación de fotogramas se "
                     + "aplicará con el método de Metal cuando llegue el motor. "
                     + "El resto de esta área se guarda por juego; el motor "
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
                opciones: IdiomasConsola.lista.map {
                    (valor: $0.0, texto: $0.1)
                },
                seleccion: ajustes.idiomaJuego)
            Section {
                Toggle("Trucos", isOn: ajustes.trucosActivados)
                Toggle("Juego enlazado", isOn: ajustes.linkPlay)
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
            Section {
                // La hora del día es global y concreta en el
                // original (TimeOfDay): no hay hora por juego
                // ni presets de mañana/noche.
                LabeledContent(
                    "Hora del día",
                    value: HoraConsola.etiqueta(
                        tienda.ajustes.horaDelDiaGlobal))
                Text("Se elige en Ajustes › Consola › Reloj: una fecha "
                     + "y hora concretas o el reloj del teléfono, para "
                     + "todos los juegos, como en el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Text("Los interruptores propios del perfil de este juego "
                     + "aparecerán aquí con el motor, como en el original. "
                     + "Idioma, trucos, amiibo y juego enlazado se guardan "
                     + "por juego; salvo amiibo (env.txt), el motor aún no "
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
                        Slider(value: ajustes.opacidadControles,
                               in: 0.1...1.0, step: 0.05)
                        Text("\(Int((ajustes.wrappedValue.opacidadControles * 100).rounded())) %")
                            .monospacedDigit()
                    }
                }
                // Pasos del original (Prefs.MOTION_PCT); las
                // etiquetas Xbox ya no son una fila del original
                // (quedan como interruptor avanzado DM_XBOX_LABELS).
                Picker("Sensibilidad de movimiento",
                       selection: ajustes.sensibilidadMovimiento) {
                    ForEach(SensibilidadMovimiento.pasos, id: \.self) {
                        Text(SensibilidadMovimiento.texto($0)).tag($0)
                    }
                }
            }
            Section("Mando en pantalla") {
                NavigationLink("Editar disposición táctil") {
                    EditorTactilView(juegoID: juegoID)
                }
                Text("Cada botón por separado: arrastrar, tamaño, opacidad, "
                     + "color y ocultar, como el editor del original. La "
                     + "disposición guardada se dibuja y se toca sobre el "
                     + "juego real; vibración y movimiento van en vivo y "
                     + "la opacidad multiplica la de la disposición.")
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
    @State private var instalado: CompanionRuntime.InstaladoEnDisco?
    @State private var estadoLinea: String?

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Pantalla compañera") { _, ajustes in
            Section {
                // Desde el disco, no desde el registro guardado:
                // si se borró a mano o se instaló fuera, manda
                // lo que hay en packs/peanuts.
                LabeledContent("Companion instalado",
                               value: instalado?.texto
                                   ?? "Ninguno en disco")
                if instalado == nil,
                   let registro = ajustes.wrappedValue.companionPaquete {
                    Text("El registro guardado decía «\(registro)», "
                         + "pero en disco no está: no se cargará nada.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Instalar companion desde archivo (.dsmod.zip)") {
                    instalando = true
                }
                .disabled(trabajando)
                if instalado != nil
                    || ajustes.wrappedValue.companionPaquete != nil {
                    Button("Quitar companion", role: .destructive) {
                        quitarCompanion(ajustes)
                    }
                }
                Toggle("Mostrar el companion", isOn: ajustes.panelCompanion)
                    .onChange(of: ajustes.wrappedValue.panelCompanion) {
                        _, _ in
                        estadoLinea = CompanionRuntime
                            .sincronizarLineaArranque(
                                tienda: tienda, juegoID: juegoID)
                    }
                if let estadoLinea {
                    Text(estadoLinea)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Qué muestra el panel lo decide el paquete del "
                     + "companion, como en el original; no hay un "
                     + "selector de mapa/equipo que la app pueda "
                     + "imponerle.")
                    .font(.caption).foregroundStyle(.secondary)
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
                NavigationLink("Vista previa: menús, panel y superposición") {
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
            switch resultado {
            case .success(let urls):
                if let url = urls.first {
                    instalarArchivo(url)
                } else {
                    aviso = "El selector no devolvió ningún archivo. "
                        + "Inténtalo de nuevo."
                }
            case .failure(let error):
                aviso = mensajeErrorSelector(error,
                                             que: "el companion")
            }
        }
        .alert("Pantalla compañera", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .onAppear { refrescar() }
    }

    private func refrescar() {
        instalado = CompanionRuntime.instaladoEnDisco(titleID: juegoID)
        estadoLinea = CompanionRuntime.sincronizarLineaArranque(
            tienda: tienda, juegoID: juegoID)
    }

    /// Quitar veraz: el registro solo se limpia si en disco ya
    /// no queda companion (quitado ahora o ausente de antes); si
    /// la carpeta sigue ahí, se dice y el registro se queda.
    private func quitarCompanion(_ ajustes: Binding<AjustesJuego>) {
        let quitadas = CompanionRuntime.quitar(titleID: juegoID)
        instalado = CompanionRuntime.instaladoEnDisco(titleID: juegoID)
        if quitadas < 0 || instalado != nil {
            aviso = "No se pudo quitar el companion: su carpeta "
                + "sigue en packs/peanuts. El registro no se ha "
                + "limpiado."
            return
        }
        ajustes.wrappedValue.companionPaquete = nil
        ajustes.wrappedValue.companionBookmark = nil
        aviso = quitadas > 0
            ? "Companion quitado de disco. El panel mostrará las "
              + "estadísticas, como sin companion."
            : "En disco no había companion que quitar; el registro "
              + "guardado se ha limpiado."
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
                    aviso = mensajeErrorArchivo(
                        error, accion: "leer ese archivo",
                        consejo: "Comprueba que sigue donde estaba "
                            + "y vuelve a elegirlo.")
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
        instalado = CompanionRuntime.instaladoEnDisco(titleID: juegoID)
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
                // Solo .nup: es el construido, no un «Base: No
                // encontrado» cuando sí se puede construir.
                if juego.archivoBase == nil,
                   let construido = juego.archivoConstruido {
                    tarjetaArchivo("Construido (.nup)", construido)
                } else {
                    tarjetaArchivo("Base", juego.archivoBase)
                }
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
                               value: juego.textoVersionPerfil)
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
                global: tienda.ajustes.amiiboGlobal) ?? false,
            titleID: juego?.catalogo.titleID)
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
            switch resultado {
            case .failure(let error):
                aviso = mensajeErrorSelector(error, que: "la carátula")
                return
            case .success(let urls):
                guard let url = urls.first else {
                    aviso = "El selector no devolvió ninguna imagen. "
                        + "Inténtalo de nuevo."
                    return
                }
                elegirCaratula(url)
            }
        }
    }

    private func elegirCaratula(_ url: URL) {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        if let datos = url.datosSiNoPasaDe(5 * 1024 * 1024) {
            if !tienda.guardarCaratulaPropia(id: juegoID, datos: datos) {
                aviso = "La carátula se ve ahora, pero no se pudo "
                    + "guardar en el iPhone: al reabrir la app "
                    + "volverá la de la carpeta. Comprueba que "
                    + "queda espacio libre."
            }
        } else {
            aviso = "Esa imagen no se pudo leer o pesa más de 5 MB."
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
                if juego.ultimaSesionSegundos > 0 {
                    LabeledContent("Última sesión",
                                   value: textoTiempo(juego.ultimaSesionSegundos))
                }
                if let ultimo = juego.ultimoJugado {
                    LabeledContent("Última vez",
                                   value: ultimo.formatted(
                                    date: .abbreviated, time: .shortened))
                }
                LabeledContent("ID del juego", value: juego.catalogo.titleID)
                LabeledContent("Estado", value: juego.textoEstado)
                LabeledContent("Versión con perfil",
                               value: juego.textoVersionPerfil)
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
        Versión con perfil: \(juego.textoVersionPerfil)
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
                     + "original, en tu misma Wi-Fi.")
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
                Text("Usa menos memoria a cambio de cargar más a menudo.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Usar núcleos rápidos", isOn: ajustes.nucleosRapidos)
                Text("Pone el juego en los núcleos de rendimiento.")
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
                Text("Sin efecto en iOS todavía: ahorro de RAM, núcleos "
                     + "rápidos, dibujos instanciados, pasadas clásicas, "
                     + "pipelines en segundo plano y pausa al volver se "
                     + "guardan por juego y nada los lee aún; la "
                     + "temporización de GPU sí viaja al arranque "
                     + "(DM_NVN_GPU_TS). Los DM_ del catálogo viajan en "
                     + "el env.txt del arranque.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Entorno extra") {
                TextField("DM_…=valor, uno por línea", text: ajustes.entornoExtra,
                          axis: .vertical)
                    .autocorrectionDisabled()
                    .font(.caption.monospaced())
                Text("Lo que escribas aquí gana sobre el catálogo, como "
                     + "en el original. Una línea CLAVE=valor por línea: "
                     + "las líneas sin «=» y las claves que pone la app "
                     + "(rutas, claves, partida…) no se aplican.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
