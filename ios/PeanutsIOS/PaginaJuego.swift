import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Página de un juego, traducción de GamePage/GameAreas del original 0.2.3:
/// carátula, nombre y estado, botón Jugar amarillo y rejilla de las 12 áreas
/// en el orden del original. Sin perfil: solo Partidas y Almacenamiento con
/// aviso, como el original. Sin motor aún, Jugar/Construir avisan con verdad
/// (y «Construir igualmente» cuando la versión no es la probada).
struct JuegoView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dynamicTypeSize) private var tamanoTexto
    let juegoID: String
    @State private var aviso: String?
    @State private var confirmarConstruirIgualmente = false
    @State private var confirmarQuitar = false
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
                        // Huérfano: quitar también desde su
                        // página (r92). En Biblioteca solo
                        // salía en el menú contextual, que
                        // comparte la pulsación larga con
                        // abrir esta página: si la pulsación
                        // abre la página, el menú —y quitar—
                        // no se alcanzaba en 4 de las 5
                        // vistas.
                        if tienda.idsHuerfanos
                            .contains(juego.id) {
                            Button("Quitar de la biblioteca",
                                   role: .destructive) {
                                confirmarQuitar = true
                            }
                            .frame(minHeight: 44,
                                   alignment: .leading)
                            .contentShape(Rectangle())
                        }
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
        .alert("Quitar de la biblioteca",
               isPresented: $confirmarQuitar) {
            Button("Cancelar", role: .cancel) {}
            Button("Quitar", role: .destructive) {
                tienda.quitarDeBiblioteca(id: juegoID)
            }
        } message: {
            Text("«\(juego?.catalogo.nombre ?? "")» ya no se "
                 + "encontró en tu carpeta. Se quita de la "
                 + "biblioteca con sus ajustes y su "
                 + "escenificado de mods/trucos; no se borra "
                 + "ningún archivo tuyo ni su partida "
                 + "guardada: sus copias en importadas y su "
                 + "kit .pnk registrado quedan en el iPhone, "
                 + "y al quitarlo se te dirá exactamente "
                 + "qué queda.")
        }
    }

    private var mensajeVersionNoProbada: String {
        guard let juego else { return "" }
        let probada = juego.catalogo.versionesPantalla.isEmpty
            ? "no hay una versión probada registrada"
            : "la probada es "
                + juego.catalogo.versionesPantalla.joined(separator: ", ")
        return "Tu copia es la versión \(juego.versionDetectada ?? "desconocida") y "
            + "\(probada). Puede que no arranque o que dibuje mal."
    }

    // MARK: Cabecera y Jugar

    private func cabecera(_ juego: JuegoBiblioteca) -> some View {
        // Dynamic Type enorme: carátula y textos en
        // columna; en fila el nombre quedaba en una
        // franja de pocos caracteres por línea.
        let disposicion = tamanoTexto.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading,
                                     spacing: 16))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        return disposicion {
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
                    .textSelection(.enabled)
            }
        }
    }

    private func botonJugar(_ juego: JuegoBiblioteca) -> some View {
        // Enorme: Jugar y «Construir de nuevo» en columna,
        // sin aplastarse el uno al otro.
        let disposicion = tamanoTexto.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 12))
            : AnyLayout(HStackLayout(spacing: 12))
        return disposicion {
            if !juego.tienePerfil && !juego.estaListo {
                // Sin perfil no hay Construir que ofrecer, como
                // el original: solo Partidas y Almacenamiento.
                // Un listo sin perfil (kit instalado) sí se
                // juega, como ya hacía la biblioteca (r29).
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
            if juego.estaListo && juego.tienePerfil {
                Button("Construir de nuevo") {
                    construirDeNuevo(juego)
                }
                    .font(.subheadline.bold())
                    .foregroundStyle(tema.acento)
                    // Objetivo 44 pt (r91): texto
                    // plano de ~20 junto a Jugar.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            }
        }
    }

    /// Toque principal, como el original: jugar si está listo, construir si
    /// falta. Jugar prepara el arranque real del host (ArranqueHost) y
    /// presenta la ventana del juego; si algo falta, el aviso dice qué.
    private func accionPrincipal(_ juego: JuegoBiblioteca) {
        // Doble toque mientras la ventana se presenta: el
        // segundo resincronizaba mods/trucos y dejaba un
        // aviso falso («ya está preparado») bajo la ventana.
        guard !jugando else { return }
        if juego.estaListo {
            // Mods, trucos y companion se sincronizan antes de
            // leer el entorno: overlay DM_ROMFS_OVERLAY, DM_CHEATS
            // y PN_COMPANION=off salen de lo activado ahora, no de
            // la última visita a cada pantalla.
            // Si sincronizar falla, no se arranca con el
            // overlay/trucos viejos fingiendo los de pantalla.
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
            // Hora concreta, CRT y DRS por rango antes de las
            // líneas del jugador, que ganan (settingsEnv).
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

    /// Construir de nuevo pasa por las mismas puertas
    /// que Construir: claves/firmware y la confirmación
    /// de versión no probada. Un listo con la copia en
    /// otra versión reconstruía sin avisar (r29).
    private func construirDeNuevo(_ juego: JuegoBiblioteca) {
        if !tienda.clavesImportadas || !tienda.firmwareImportado {
            aviso = "Antes de construir hacen falta tus claves (prod.keys) y tu "
                + "firmware. Añádelos en Importar."
        } else if let version = juego.versionDetectada,
                  juego.tienePerfil,
                  !juego.catalogo.versionConPerfil(version) {
            confirmarConstruirIgualmente = true
        } else {
            avisoConstruccion(juego)
        }
    }

    private func avisoConstruccion(_ juego: JuegoBiblioteca) {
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
                 subtitulo: !juego.ajustes.controlesTactiles
                    ? "Solo mando"
                    : tienda.superficie
                        .disposicion(paraJuego: juego.id)
                        .mostrarMando == "Nunca"
                        ? "Táctiles nunca se muestran"
                        : "Táctiles activados"),
            Area(titulo: "amiibo", icono: "figure.stand",
                 subtitulo: juego.ajustes.amiiboVirtual ?? "Sin amiibo virtual"),
            Area(titulo: "Pantalla compañera", icono: "rectangle.on.rectangle",
                 // Efectivo, no solo el de este juego
                 // (r95): con «Panel en el juego» global
                 // apagado el subtítulo prometía panel.
                 subtitulo: !juego.ajustes.panelCompanion
                    ? "Oculto"
                    : tienda.ajustes.panelEnJuego
                        ? "Panel en el juego"
                        : "Apagado en Ajustes"),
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
        return cuenta == 0 ? "Ningún mod añadido"
            : textoCantidad(cuenta, "añadido", "añadidos")
    }

    private func subtituloGraficos(_ juego: JuegoBiblioteca) -> String {
        // Sin elección en ningún sitio manda el perfil, no
        // Sobremesa: se dice tal cual.
        let modo = juego.catalogo.modoConsolaEfectivo(
            eleccion: juego.ajustes.modoConsola,
            global: tienda.ajustes
                .modoConsolaGlobalEleccion).rawValue
        let escala = juego.ajustes.escalaResolucion ?? tienda.ajustes.escalaResolucionGlobal
        return "\(modo) · \(EscalaResolucion.texto(escala))"
    }

    private func subtituloAvanzado(_ juego: JuegoBiblioteca) -> String {
        var activos: [String] = []
        if juego.ajustes.ahorroRAM { activos.append("Ahorro de RAM") }
        if juego.ajustes.nucleosRapidosEleccion
            ?? tienda.ajustes.nucleosRapidosGlobal {
            activos.append("Núcleos rápidos")
        }
        return activos.isEmpty ? "Valores del perfil" : activos.joined(separator: " · ")
    }

    private func rejillaAreas(_ juego: JuegoBiblioteca) -> some View {
        // Dynamic Type accesible (r92): a 150 pt la
        // tarjeta partía el título en sílabas y el
        // subtítulo se cortaba a las 2 líneas; una
        // columna ancha y subtítulo entero.
        LazyVGrid(columns: [GridItem(.adaptive(
            minimum: tamanoTexto.isAccessibilitySize
                ? 260 : 150), spacing: 12)], spacing: 12) {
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
        // Dynamic Type accesible (r92): a 150 pt la
        // tarjeta partía el título en sílabas y el
        // subtítulo se cortaba a las 2 líneas; una
        // columna ancha y subtítulo entero.
        LazyVGrid(columns: [GridItem(.adaptive(
            minimum: tamanoTexto.isAccessibilitySize
                ? 260 : 150), spacing: 12)], spacing: 12) {
            // Identidad por juego, como destino (r67).
            NavigationLink { AreaPartidas(juegoID: juego.id).id(juego.id) } label: {
                tarjetaArea(Area(titulo: "Partidas", icono: "externaldrive",
                                 subtitulo: "Copia, restaurar, importar"))
            }
            .buttonStyle(.plain)
            NavigationLink { AreaArchivos(juegoID: juego.id).id(juego.id) } label: {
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
                .lineLimit(tamanoTexto.isAccessibilitySize
                           ? nil : 2)
                .multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(tema.bordeTarjeta))
    }

    @ViewBuilder
    private func destino(_ titulo: String, juego: JuegoBiblioteca) -> some View {
        // Identidad por juego: reusada con otro, el
        // estado del área (catálogo companion y su
        // registro, juego pendiente de construir,
        // claves manuales, aviso de Archivos) era del
        // anterior y actuaba sobre este (r66).
        Group {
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
        }.id(juego.id)
    }
}

/// «Menos de un minuto», «42 min», «3 h 5 min», «120 h»
/// (PlayLedger.text, en español; TiempoJugado.texto).
func textoTiempo(_ segundos: Int) -> String {
    TiempoJugado.texto(segundos: segundos)
}

/// « · última vez hoy/ayer/hace N días/20 nov 2026»
/// (HomeViews.played), o nada si nunca se jugó: la
/// fecha siempre, también hoy, no es lo que dice el
/// original (r68).
func textoUltimaVez(_ juego: JuegoBiblioteca) -> String {
    guard let ultimo = juego.ultimoJugado else { return "" }
    let calendario = Calendar.current
    let dias = calendario.dateComponents(
        [.day],
        from: calendario.startOfDay(for: ultimo),
        to: calendario.startOfDay(for: Date())).day ?? 0
    if dias <= 0 { return " · última vez hoy" }
    if dias == 1 { return " · última vez ayer" }
    if dias < 7 {
        return " · última vez hace \(dias) días"
    }
    let formato = DateFormatter()
    formato.calendar =
        Calendar(identifier: .gregorian)
    formato.locale = Locale(identifier: "es_ES")
    formato.dateStyle = .medium
    formato.timeStyle = .none
    return " · última vez \(formato.string(from: ultimo))"
}

// MARK: - Selector con «Predeterminado (…)» primero, como el original

/// Diálogo de opción única con radio: la primera opción es siempre
/// «Predeterminado (valor global)», igual que en Android.
struct SelectorPredeterminado<T: Hashable>: View {
    @EnvironmentObject var tienda: Tienda
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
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
            // Elección guardada que ya no se ofrece (un
            // límite de fps de antes de r23 fuera de los
            // modos del perfil, una forma o escena que el
            // pack ya no trae): sin esta fila ninguna
            // opción salía elegida y el valor invisible
            // seguía mandando al arrancar. Tócala para
            // volver a Predeterminado; la emisión ya la
            // trata como Predeterminado donde el perfil
            // manda (fps/aspecto).
            if let guardada = seleccion,
               !opciones.contains(where: { $0.valor == guardada }) {
                fila(texto: "Guardado: \(textoGuardado(guardada)) "
                        + "(ya no se ofrece; toca para usar "
                        + "Predeterminado)",
                     elegida: true) { seleccion = nil }
            }
        }
    }

    /// El guardado en español, no crudo: «screen»,
    /// «segment», un código de idioma, true/false o un
    /// Double con punto salían tal cual en la fila
    /// (r65).
    private func textoGuardado(_ valor: T) -> String {
        if let texto = valor as? String {
            switch texto {
            case "screen": return "Forma de la pantalla"
            case "segment": return "Por segmento"
            case "submission": return "Por envío"
            default: return IdiomasConsola.nombre(texto)
            }
        }
        if let booleano = valor as? Bool {
            return booleano ? "Activada" : "Desactivada"
        }
        if let numero = valor as? Double {
            return formatoJava(numero, 2)
        }
        return "\(valor)"
    }

    private func fila(texto: String, elegida: Bool,
                      accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            HStack {
                Text(texto).foregroundStyle(.primary)
                Spacer()
                Image(systemName: elegida ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(elegida ? tema.acento : .secondary)
            }
        }
        // La elegida iba solo por el círculo relleno:
        // VoiceOver no decía cuál manda (clase r43, r44).
        .accessibilityAddTraits(
            elegida
                ? AccessibilityTraits([.isButton, .isSelected])
                : .isButton)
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
                    .scrollDismissesKeyboard(.interactively)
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
    /// Claves manuales de los env.txt del jugador,
    /// leídas al aparecer (no en cada render: son hasta
    /// 2 MiB de archivos).
    @State private var clavesArchivo: Set<String> = []

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Gráficos") { juego, ajustes in
            // Overlays del pack (scene_res/variant/ui_shape):
            // la escena solo sale si el pack trae filas, como
            // en el original solo sale con filas de su perfil.
            let overlaysPack = RutasJuego.overlaysPack(
                titleID: juego.catalogo.titleID)
            // Línea manual que pisa lo amable al arrancar
            // (interruptores fijados, entorno extra o los
            // env.txt de Documents, leídos al aparecer):
            // la nota lo dice en vez de prometer el
            // límite/forma de esta página. DM_FPS_LIMIT
            // global no cuenta: su ámbito es solo por juego
            // y el env global lo filtra.
            func manual(_ clave: String,
                        globalVale: Bool) -> Bool {
                // Un interruptor fijado con valor fuera de
                // formato (DM_FPS_LIMIT=1 de la versión
                // anterior, o vacío) se descarta al emitir
                // el env: anunciarlo como manual que manda
                // era falso y la página dejaba de prometer
                // su propio límite sin motivo.
                func fijado(_ valores: [String: String]) -> Bool {
                    guard let valor = valores[clave]
                    else { return false }
                    if CatalogoInterruptores
                        .clavesNoBooleanas.contains(clave) {
                        return CatalogoInterruptores
                            .valorDelMotor(clave: clave,
                                           valor: valor) != nil
                    }
                    return true
                }
                if fijado(ajustes.wrappedValue.interruptores) {
                    return true
                }
                if globalVale,
                   fijado(tienda.ajustes
                       .interruptoresGlobales) {
                    return true
                }
                if clavesArchivo.contains(clave) {
                    return true
                }
                // «CLAVE =valor» también cuenta: es la línea
                // que lineasManuales deja pasar al motor
                // (r35); con hasPrefix(clave + "=") la
                // página prometía su propio límite encima
                // del manual que ya mandaba. Con NUL la
                // línea se tira al fusionar y no cuenta:
                // contarla dejaba la página sin prometer
                // su límite por una línea muerta.
                // Solo \n y trim() de Java, como
                // lineasManuales al arrancar (r69): con
                // isNewline/.whitespaces una clave tras
                // U+2028 o con NBSP contaba como manual
                // que manda sin correr, y una con U+0001
                // corría sin contar.
                return ajustes.wrappedValue.entornoExtra
                    .split(separator: "\n")
                    .contains { linea in
                        let limpia = ModKits.recortarJava(
                            String(linea))
                        guard !limpia.hasPrefix("#"),
                              !limpia.utf8.contains(0),
                              let corte = limpia.firstIndex(of: "=")
                        else { return false }
                        return ModKits.recortarJava(
                            String(limpia[..<corte])) == clave
                    }
            }
            let manualFps = manual("DM_FPS_LIMIT",
                                   globalVale: false)
            let manualAspecto = manual("DM_VK_PICTURE_ASPECT",
                                       globalVale: true)
                || manual("DM_ASPECT_PLAN", globalVale: true)
            Section("Controlador") {
                LabeledContent("Controlador gráfico", value: "Metal")
                Text("En Android se elige un driver Turnip; en iPhone los gráficos "
                     + "van directos a Metal, sin driver que elegir.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if juego.catalogo.modoConsolaFijo {
                // ScreenMode.fixed: fila sin elección.
                LabeledContent(
                    "Modo consola",
                    value: "Portátil: este juego lo necesita "
                        + "(táctil o puntero)")
            } else {
                SelectorPredeterminado(
                    titulo: "Modo consola",
                    textoPredeterminado: tienda.ajustes
                        .modoConsolaGlobalEleccion?.rawValue
                        ?? "El de cada juego ("
                        + juego.catalogo.modoConsolaDefecto
                            .rawValue + ")",
                    opciones: AjustesJuego.ModoConsola.allCases
                        .map { (valor: $0, texto: $0.rawValue) },
                    seleccion: ajustes.modoConsola)
            }
            if !juego.catalogo.modoConsolaNota.isEmpty {
                Section {
                    Text(juego.catalogo.modoConsolaNota)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Imagen") {
                // Pasos exactos del original, sin la posición
                // 1,75 que el deslizador ofrecía y luego saltaba.
                // «Predeterminado» como primera opción, como
                // en el menú en juego (r99): antes el get
                // enseñaba el valor global como elegido de
                // este juego y tocar esa misma fila no fijaba
                // nada (ya salía elegida), así que la elección
                // expresa se perdía al cambiar el global.
                Picker("Escala de resolución", selection: Binding<Double>(
                    get: { ajustes.wrappedValue.escalaResolucion
                        ?? -1 },
                    set: { ajustes.wrappedValue.escalaResolucion =
                        $0 < 0 ? nil : $0 })) {
                    Text("Predeterminado ("
                         + EscalaResolucion.texto(
                             tienda.ajustes
                                 .escalaResolucionGlobal)
                         + ")").tag(-1.0)
                    ForEach(EscalaResolucion.pasos, id: \.self) { paso in
                        Text(paso == 1.0 ? "1x (el del juego)"
                             : EscalaResolucion.texto(paso)).tag(paso)
                    }
                }
                Text("Bajar de 1x manda en el arranque (DM_RENDER_SCALE); "
                     + "subir de 1x no tiene lector en iOS y se guarda "
                     + "sin efecto en iOS, como en Ajustes › Gráficos.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Nitidez tri-estado (GameUpscaler.sharp): sin
            // elección manda la global; la fila enseñaba
            // siempre «Predeterminada» aunque la global
            // dijera otra cosa.
            SelectorPredeterminado(
                titulo: "Nitidez",
                textoPredeterminado: Nitidez.pasos.first {
                    $0.valor == tienda.ajustes.nitidezGlobal
                }?.nombre ?? "Predeterminada",
                opciones: Nitidez.pasos.map {
                    (valor: $0.valor, texto: $0.nombre)
                },
                seleccion: ajustes.nitidezEleccion)
            Section {
                Text("Sin efecto en iOS todavía: en el original la "
                     + "nitidez solo sale con FSR 1 y es de su "
                     + "reescalador Vulkan; el present Metal aún "
                     + "no la lee.")
                    .font(.caption).foregroundStyle(.secondary)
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
            Section {
                Text("Sin efecto en iOS todavía: el modo viaja como "
                     + "DM_VK_CRT, como en Android, pero el present "
                     + "Metal aún no lo lee y no cambia la imagen.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SelectorPredeterminado(
                titulo: "Reescalador",
                textoPredeterminado: tienda.ajustes.reescaladorGlobal.rawValue,
                opciones: Reescalador.allCases.map { (valor: $0, texto: $0.rawValue) },
                seleccion: ajustes.reescalador)
            Section {
                Text("Donde el original usa SGSR 1 o FSR 1, en iPhone reescala "
                     + "MetalFX, el único con lector propio. Nativo deja "
                     + "el reescalador del juego; Bilineal y Vecino más "
                     + "cercano hoy hacen lo mismo que Nativo: su "
                     + "reescalado interno no tiene lector en iOS, sin "
                     + "efecto en iOS. La calidad por defecto es la "
                     + "original, sin recortes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Display por juego, como el original: forma,
            // tamaño y posición de este juego, o el
            // Predeterminado de Ajustes › Pantallas.
            SelectorPredeterminado(
                titulo: "Forma de la imagen",
                textoPredeterminado: tienda.ajustes.formaPantalla,
                // Rellenar guardada se conserva como en el
                // menú y en Ajustes; aquí caía en «ya no
                // se ofrece» y tocarla la borraba (r65).
                opciones: [(valor: "Ajustar", texto: "Ajustar"),
                           (valor: "Estirar", texto: "Estirar")]
                    + (ajustes.wrappedValue.formaPantallaEleccion
                        == "Rellenar"
                       ? [(valor: "Rellenar",
                           texto: "Rellenar (guardado, sin efecto en iOS)")]
                       : []),
                seleccion: ajustes.formaPantallaEleccion)
            Section("Tamaño y posición de la imagen") {
                HStack {
                    Text("Tamaño")
                    Slider(value: Binding<Double>(
                        get: { TamanoImagen.normalizado(
                            ajustes.wrappedValue
                                .tamanoPantallaEleccion
                                ?? tienda.ajustes.tamanoPantalla) },
                        set: { ajustes.wrappedValue
                            .tamanoPantallaEleccion =
                            TamanoImagen.normalizado($0) }),
                           in: TamanoImagen.minimo...TamanoImagen.maximo,
                           step: TamanoImagen.paso)
                        .accessibilityLabel("Tamaño de la imagen")
                        .accessibilityValue(
                            "\(Int(TamanoImagen.normalizado(ajustes.wrappedValue.tamanoPantallaEleccion ?? tienda.ajustes.tamanoPantalla) * 100))%")
                    Text("\(Int(TamanoImagen.normalizado(ajustes.wrappedValue.tamanoPantallaEleccion ?? tienda.ajustes.tamanoPantalla) * 100))%")
                        .monospacedDigit()
                }
                if ajustes.wrappedValue.tamanoPantallaEleccion != nil {
                    Button("Predeterminado (\(Int(TamanoImagen.normalizado(tienda.ajustes.tamanoPantalla) * 100))%)") {
                        ajustes.wrappedValue
                            .tamanoPantallaEleccion = nil
                    }
                }
                Text("Tamaño (50–100 % de 5 en 5) y posición mandan "
                     + "en este juego al arrancar y en vivo desde el "
                     + "menú; por debajo del 60 % el front lo deja "
                     + "en 60 %. La forma no tiene lector en iOS: "
                     + "Estirar se guarda sin cambiar la imagen; "
                     + "rellenar de verdad es «Forma de la "
                     + "pantalla» en Relación de aspecto, en "
                     + "juegos con plan o cámara.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SelectorPredeterminado(
                titulo: "Posición de la imagen",
                textoPredeterminado: tienda.ajustes.posicionPantalla,
                opciones: [(valor: "Centro", texto: "Centro"),
                           (valor: "Arriba", texto: "Arriba"),
                           (valor: "Abajo", texto: "Abajo")],
                seleccion: ajustes.posicionPantallaEleccion)
            SelectorPredeterminado(
                titulo: "Relación de aspecto",
                textoPredeterminado: "La del juego",
                opciones: juego.catalogo.aspectosOfrecidos.map {
                    (valor: $0,
                     texto: $0 == "screen"
                        ? "Forma de la pantalla (rellena la "
                            + "ventana; al arrancar"
                            + (juego.catalogo.planSinProbar
                                ? "; sin probar en este juego"
                                : "")
                            + ")"
                        : $0)
                },
                seleccion: ajustes.relacionAspecto)
            Section {
                Text(juego.catalogo.aspectosQueActuan.isEmpty
                     ? "Este juego no trae plan de aspecto, "
                        + "cámara ni variante en su perfil: la "
                        + "forma se guarda y no cambia la "
                        + "imagen, como en el original, donde "
                        + "la fila solo sale en esos juegos."
                     : "Actúa en este juego ("
                        + (juego.catalogo.aspectosQueActuan
                           + (juego.catalogo.aspectosOfrecidos
                               .contains("screen")
                              ? ["Forma de la pantalla"] : []))
                            .joined(separator: ", ")
                        + "): su perfil trae "
                        + (juego.catalogo.planAspecto.isEmpty
                           ? "cámara o variante de aspecto."
                           : "plan de aspecto y viaja como "
                                + "DM_ASPECT_PLAN al arrancar."))
                    .font(.caption).foregroundStyle(.secondary)
                if manualAspecto {
                    Text("Tienes una línea manual de aspecto "
                         + "o de plan (DM_VK_PICTURE_ASPECT/"
                         + "DM_ASPECT_PLAN en Avanzado, en el "
                         + "entorno extra o en tu env.txt): "
                         + "manda ella al "
                         + "arrancar, por encima de esta forma.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if !overlaysPack.escenas.isEmpty
                || !juego.catalogo.escenas.isEmpty {
                SelectorPredeterminado(
                    titulo: "Escena 3D",
                    textoPredeterminado: "La paleta del juego",
                    opciones: (juego.catalogo.escenas.map {
                        ($0.nombre, $0.etiqueta)
                    } + overlaysPack.escenas.map {
                        ($0.nombre, $0.nombre)
                    }).reduce(
                        into: [(valor: String, texto: String)]()) {
                        lista, opcion in
                        if !lista.contains(where: {
                            $0.valor == opcion.0
                        }) {
                            lista.append((valor: opcion.0,
                                          texto: opcion.1))
                        }
                    },
                    seleccion: ajustes.escenaResolucion)
                Section {
                    Text(overlaysPack.escenas.isEmpty
                         ? "El perfil de este juego trae "
                            + "escenas 3D, pero este pack no "
                            + "trae sus overlays: construye de "
                            + "nuevo para usarlas; hasta "
                            + "entonces manda la paleta del "
                            + "juego."
                         : "La escena se dibuja a otra escala "
                            + "con el overlay que la "
                            + "construcción dejó en el pack; "
                            + "manda desde el próximo arranque, "
                            + "tras los mods y antes de la UI. "
                            + "Una línea DM_ROMFS_OVERLAY "
                            + "manual gana entera.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !overlaysPack.variantes.isEmpty
                || !juego.catalogo.variantes.isEmpty
                || overlaysPack.uiForma != nil
                || juego.catalogo.uiOtraForma {
                Section {
                    if !juego.catalogo.variantes.isEmpty {
                        Text("El perfil trae la variante "
                             + juego.catalogo.variantes.map {
                                 "«\($0.nombre)» (\($0.etiqueta))"
                             }.joined(separator: ", ")
                             + ": arranca su código y su RomFS "
                             + "con el límite o la forma de su "
                             + "etiqueta"
                             + (manualFps
                                ? ", y sigue a tu DM_FPS_LIMIT "
                                    + "manual"
                                : juego.catalogo.limiteFpsEfectivo(
                                    eleccion: nil,
                                    global: tienda.ajustes
                                        .limiteFpsGlobal) != nil
                                ? ", y su límite por defecto ya "
                                    + "la dispara sin que elijas "
                                    + "nada"
                                : "")
                             + ", desde el próximo arranque, "
                             + "como en el original; con otro "
                             + "valor, el juego tal cual."
                             + (overlaysPack.variantes.isEmpty
                                ? " Este pack no la trae: "
                                    + "construye de nuevo para "
                                    + "usarla."
                                : ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !overlaysPack.variantes.isEmpty {
                        Text("Este pack trae la variante "
                             + overlaysPack.variantes
                                 .map { "«\($0.nombre)»" }
                                 .joined(separator: ", ")
                             + ": con el límite de fps o la "
                             + "relación de aspecto de su nombre "
                             + "arranca su código y su RomFS "
                             + "desde el próximo arranque, como "
                             + "en el original; con otro valor, "
                             + "el juego tal cual.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if overlaysPack.uiForma != nil {
                        Text("El pack trae la UI reanclada a "
                             + "otra forma: con una relación de "
                             + "aspecto distinta de 16:9 entra "
                             + "en el overlay de RomFS al "
                             + "arrancar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if juego.catalogo.uiOtraForma {
                        Text("El perfil de este juego trae la "
                             + "UI reanclada a otra forma, pero "
                             + "este pack no trae su overlay: "
                             + "construye de nuevo para usarla "
                             + "con una relación de aspecto "
                             + "distinta de 16:9.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            SelectorPredeterminado(
                titulo: "Límite de fps",
                textoPredeterminado: juego.catalogo
                    .limiteFpsDefectoPerfil.map {
                        $0 == 0 ? "el del juego"
                            : "\($0) (perfil del juego)"
                    }
                    ?? juego.catalogo.limiteFpsEfectivo(
                        eleccion: nil,
                        global: tienda.ajustes
                            .limiteFpsGlobal).map {
                        $0 == 0 ? "El del juego" : "\($0)"
                    }
                    ?? (juego.catalogo.fpsObjetivoPerfil > 0
                        ? "el del juego "
                            + "(\(juego.catalogo.fpsObjetivoPerfil) fps de su perfil)"
                        : "60"),
                opciones: [(valor: 0, texto: "El del juego")]
                    + juego.catalogo.limitesFpsOfrecidos.map {
                        (valor: $0,
                         texto: JuegoCatalogo.etiquetaLimite(
                            $0,
                            hz: UIScreen.main
                                .maximumFramesPerSecond))
                    },
                seleccion: ajustes.limiteFps)
            if juego.catalogo.esLimitadoPerfil
                || juego.catalogo.fpsObjetivoPerfil > 0
                || manualFps {
                Section {
                    if manualFps {
                        Text("Tienes un DM_FPS_LIMIT manual "
                             + "(Avanzado, entorno extra o tu "
                             + "env.txt): "
                             + "manda él al arrancar, por "
                             + "encima de este límite, y la "
                             + "variante de fps sigue a ese "
                             + "valor manual.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if juego.catalogo.esLimitadoPerfil
                        || juego.catalogo.fpsObjetivoPerfil > 0 {
                        Text(juego.catalogo.esLimitadoPerfil
                             ? "El perfil de este juego pone su "
                                + "límite por defecto y manda "
                                + "sobre el global, como en el "
                                + "original; «El del juego» es el "
                                + "Game owned: sin límite ni "
                                + "objetivo, presents como el "
                                + "juego los pide."
                             : "Sin elección manda el objetivo "
                                + "de \(juego.catalogo.fpsObjetivoPerfil) fps "
                                + "de su perfil (profile.bin).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("Velocidad") {
                Toggle("Mantener 60 fps", isOn: ajustes.mantener60)
                Toggle("Velocidad completa del juego", isOn: ajustes.velocidadCompleta)
                // Por rango, como el original (Prefs.DRS): el
                // tamaño de render más bajo, hasta el 100 %.
                // «Predeterminado» primero, como en el menú
                // en juego (r99): sin él el global salía como
                // elegido propio y tocar su fila no fijaba
                // la elección de este juego.
                Picker("Resolución dinámica", selection: Binding<Int>(
                    get: { ajustes.wrappedValue.resolucionDinamicaIndice
                        ?? -1 },
                    set: { ajustes.wrappedValue.resolucionDinamicaIndice =
                        $0 < 0 ? nil : $0 })) {
                    Text("Predeterminado ("
                         + ResolucionDinamica.texto(
                             tienda.ajustes
                                 .resolucionDinamicaIndiceGlobal)
                         + ")").tag(-1)
                    ForEach(Array(ResolucionDinamica.minimos.enumerated()),
                            id: \.offset) { indice, _ in
                        Text(ResolucionDinamica.texto(indice)).tag(indice)
                    }
                }
            }
            // Generación tri-estado: sin elección manda la
            // global; el interruptor enseñaba apagado aunque
            // la global estuviera encendida y no dejaba
            // volver a Predeterminado.
            SelectorPredeterminado(
                titulo: "Generación de fotogramas",
                textoPredeterminado: tienda.ajustes
                    .generacionFotogramasGlobal
                    ? "activada en todos los juegos"
                    : "apagada en todos los juegos",
                opciones: [(valor: true,
                            texto: "Activada en este juego"),
                           (valor: false,
                            texto: "Apagada en este juego")],
                seleccion: ajustes.generacionFotogramasEleccion)
            Section {
                Text("Sin Lossless.dll en iOS: la generación viaja como "
                     + "DM_FRAMEGEN al arranque, el método sobre Metal. "
                     + "Mantener 60 solo actúa en juegos de pasos "
                     + "enteros por fotograma y con límite de 60 o sin "
                     + "límite, velocidad completa en los de velocidad "
                     + "desacoplada y la resolución dinámica en los "
                     + "con filas de su perfil, como en el original, "
                     + "donde esas filas solo salen en esos juegos; "
                     + "en el resto se guardan sin cambiar nada.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            let titleID = tienda.biblioteca
                .first { $0.id == juegoID }?.catalogo.titleID
                ?? juegoID
            clavesArchivo = CatalogoInterruptores
                .clavesManualesEnArchivos(titleID: titleID)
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
                // El de la consola, con el resuelto si es el
                // del teléfono (GameLanguage.label, r62).
                textoPredeterminado: tienda.ajustes.idiomaConsola
                    == "Idioma del teléfono"
                    ? CatalogoInterruptores.etiquetaTelefono
                    : IdiomasConsola.nombre(
                        tienda.ajustes.idiomaConsola),
                opciones: IdiomasConsola.lista.map {
                    (valor: $0.0, texto: $0.1)
                },
                seleccion: ajustes.idiomaJuego)
            Section {
                Toggle("Trucos", isOn: ajustes.trucosActivados)
                // «Show in the game» (CheatsPage): las
                // pestañas Trucos y Mods del menú rápido,
                // para este juego; apagado las esconde y
                // los trucos encendidos siguen corriendo.
                Toggle("Mostrar en el juego",
                       isOn: ajustes.mostrarTrucosModsEnJuego)
                Text("Las pestañas Trucos y Mods del menú rápido, para este juego. Apagado las esconde; los trucos que encendiste siguen corriendo. El interruptor global está en Ajustes › App › Panel en el juego.")
                    .font(.caption).foregroundStyle(.secondary)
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
                     + "El idioma viaja como DM_LANG y amiibo como "
                     + "PN_AMIIBO al arrancar; los trucos se sincronizan "
                     + "con su archivo. Juego enlazado en el original "
                     + "solo sale en los juegos compatibles; aquí de "
                     + "momento solo ofrece la pestaña Jugadores del "
                     + "menú rápido y el motor aún no lo lee.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct AreaControles: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Controles") { _, ajustes in
            Section {
                Toggle("Vibración", isOn: ajustes.vibracion)
                Toggle("Mando en pantalla", isOn: ajustes.controlesTactiles)
                if ajustes.wrappedValue.controlesTactiles {
                    // La de este juego sustituye a la de la
                    // disposición; sin elección manda esa
                    // (r63, antes multiplicaba).
                    let deDisposicion = tienda.superficie
                        .disposicion(paraJuego: juegoID)
                        .opacidadGlobal
                    HStack {
                        Text("Opacidad")
                        Slider(value: Binding<Double>(
                            get: { ajustes.wrappedValue
                                .opacidadControles
                                ?? deDisposicion },
                            set: { nuevo in
                                ajustes.wrappedValue
                                    .opacidadControles = nuevo
                                ajustes.wrappedValue
                                    .opacidadControlesFijada =
                                    true
                            }),
                               in: 0.1...1.0, step: 0.05)
                            .accessibilityLabel("Opacidad de los controles")
                            .accessibilityValue(
                                "\(Int(((ajustes.wrappedValue.opacidadControles ?? deDisposicion) * 100).rounded())) %")
                        Text("\(Int(((ajustes.wrappedValue.opacidadControles ?? deDisposicion) * 100).rounded())) %")
                            .monospacedDigit()
                    }
                    if ajustes.wrappedValue
                        .opacidadControles != nil {
                        Button("Predeterminado (\(Int((deDisposicion * 100).rounded())) %)") {
                            ajustes.wrappedValue
                                .opacidadControles = nil
                            ajustes.wrappedValue
                                .opacidadControlesFijada = true
                        }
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
                     + "la opacidad de este juego sustituye a la de la disposición.")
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
    @Environment(\.scenePhase) private var faseEscena
    @State private var instalando = false
    @State private var aviso: String?
    @State private var catalogo: [CompanionRuntime.EntradaCatalogo]?
    @State private var trabajando = false
    @State private var instalado: CompanionRuntime.InstaladoEnDisco?
    @State private var estadoLinea: String?
    @State private var confirmarQuitarCompanion = false
    @State private var pendienteDescarga:
        CompanionRuntime.EntradaCatalogo?
    /// Trabajo companion en curso por juego, fuera del
    /// estado de la vista: salir con el gesto atrás o
    /// cambiar de pestaña destruía `trabajando` (solo
    /// se escondía el botón) y al volver se podía
    /// lanzar otra instalación/descarga encima de la
    /// que seguía. Solo hilo principal (acciones,
    /// Task de la vista y MainActor.run).
    nonisolated(unsafe) private static var enCurso:
        Set<String> = []

    private func empezarTrabajo() -> Bool {
        guard !Self.enCurso.contains(juegoID) else {
            trabajando = true
            aviso = "Ya hay un trabajo con el companion "
                + "de este juego en marcha; espera a que "
                + "termine."
            return false
        }
        Self.enCurso.insert(juegoID)
        trabajando = true
        return true
    }

    private func terminarTrabajo() {
        Self.enCurso.remove(juegoID)
        trabajando = false
    }

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Pantalla compañera") { _, ajustes in
            Section {
                if trabajando {
                    // Sin esto, descargar/instalar (hasta
                    // 256 MB) solo apagaba los botones y
                    // escondía el atrás: la página parecía
                    // congelada y nada decía que seguía
                    // trabajando ni que había que esperar
                    // (r88; el resto de trabajos largos sí
                    // enseñan progreso o cambian su botón).
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Trabajando con el companion… "
                             + "espera a que termine.")
                    }
                }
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
                    // Borra el paquete de disco: un toque
                    // accidental junto a «Instalar» lo
                    // quitaba sin preguntar y había que
                    // volver a instalarlo desde archivo o
                    // catálogo. Como los destructivos del
                    // original, primero se confirma.
                    Button("Quitar companion", role: .destructive) {
                        confirmarQuitarCompanion = true
                    }
                    .disabled(trabajando)
                    .confirmationDialog(
                        "¿Quitar el companion?",
                        isPresented: $confirmarQuitarCompanion,
                        titleVisibility: .visible) {
                        Button("Seguir sin quitar", role: .cancel) {}
                        Button("Quitar companion",
                               role: .destructive) {
                            quitarCompanion(ajustes)
                        }
                    } message: {
                        Text("Se borra su paquete de packs/peanuts y su registro; el panel mostrará las estadísticas, como sin companion. Tu archivo original, fuera de Peanuts, no se toca.")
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
                    // Rebuscar sin salir y volver: con
                    // el catálogo ya bajado (también
                    // vacío) no había forma de pedirlo
                    // otra vez en esta página (r42).
                    Button("Volver a buscar companions") {
                        buscarCatalogo()
                    }
                    .disabled(trabajando)
                    ForEach(catalogo) { entrada in
                        // Tocar la fila no descarga: primero el
                        // sí con tamaño y fuente, como el kit
                        // del feed. Antes un toque (o uno
                        // accidental) bajaba hasta 256 MB, con
                        // datos móviles también, e instalaba
                        // sustituyendo al companion que hubiera,
                        // sin enseñar ni el tamaño que el
                        // catálogo ya traía.
                        Button {
                            // Sin huella publicada no se
                            // instala (Installer.verify):
                            // decirlo aquí, no tras bajar
                            // hasta 256 MB para rechazarlo
                            // con un «descárgalo otra vez»
                            // que daría el mismo resultado.
                            // Y la dirección, como la exige
                            // la descarga (HTTPS en GitHub):
                            // el diálogo afirma «se descarga
                            // por HTTPS desde GitHub» y con
                            // otra dirección el rechazo
                            // llegaba tras el sí (r50, gemelo
                            // del kit del feed en Ajustes).
                            let direccionValida =
                                URL(string: entrada.url).map {
                                    $0.scheme == "https"
                                        && $0.host == "github.com"
                                } ?? false
                            // La huella puede venir en el
                            // activo hermano «<zip>.sha256»
                            // (r71): exigir el digest aquí
                            // dejaba muerta esa entrada
                            // aunque descargar() la verifica
                            // igual (r73).
                            let huellaValida =
                                (entrada.sha256.map {
                                    $0.count == 64 && $0.allSatisfy({
                                        $0.isASCII && $0.isHexDigit })
                                } ?? false)
                                || (entrada.sha256URL.flatMap {
                                    URL(string: $0) }.map {
                                    $0.scheme == "https"
                                        && $0.host == "github.com"
                                } ?? false)
                            if huellaValida, direccionValida {
                                pendienteDescarga = entrada
                            } else if !direccionValida {
                                aviso = "El catálogo no da una "
                                    + "dirección HTTPS de GitHub "
                                    + "para «\(entrada.paquete)», "
                                    + "así que no se descarga. "
                                    + "Instálalo desde archivo si "
                                    + "lo tienes."
                            } else {
                                aviso = "El catálogo no publica "
                                    + "la huella SHA-256 de "
                                    + "«\(entrada.paquete)», así que "
                                    + "no se descarga ni se instala "
                                    + "sin verificar. Instálalo "
                                    + "desde archivo si lo tienes."
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(entrada.paquete)
                                    Text(textoFilaCompanion(entrada))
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
        .confirmationDialog(
            "¿Descargar e instalar este companion?",
            isPresented: Binding(
                get: { pendienteDescarga != nil },
                set: { if !$0 { pendienteDescarga = nil } }),
            titleVisibility: .visible) {
            Button("Descargar e instalar") {
                if let entrada = pendienteDescarga {
                    pendienteDescarga = nil
                    descargar(entrada)
                }
            }
            Button("Cancelar", role: .cancel) {
                pendienteDescarga = nil
            }
        } message: {
            Text(textoPermisoCompanion(pendienteDescarga))
        }
        .onAppear {
            trabajando = Self.enCurso.contains(juegoID)
            refrescar()
        }
        // Instalado en otra ventana/app con esta
        // página abierta: al volver a activa se
        // relee el disco, no solo en onAppear (r42).
        .onChange(of: faseEscena) { _, nueva in
            if nueva == .active { refrescar() }
        }
        // Sin atrás mientras instala/descarga: salir
        // destruía el estado, el aviso de fin se perdía
        // y al volver se podía lanzar otra instalación
        // encima de la que seguía en marcha (r35).
        .navigationBarBackButtonHidden(trabajando)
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
        guard empezarTrabajo() else { return }
        let marca = tienda.bookmark(de: url)
        Task.detached(priority: .userInitiated) {
            let accediendo = url.startAccessingSecurityScopedResource()
            defer {
                if accediendo { url.stopAccessingSecurityScopedResource() }
            }
            do {
                // Mismo tope que la descarga del catálogo
                // (256 MiB): elegir un archivo de gigas por
                // error no debe tumbar la app por memoria.
                guard let datos = url.datosSiNoPasaDe(256 << 20)
                else {
                    throw CompanionRuntime.Rechazo.danado(
                        "pasa de 256 MB: no es un companion")
                }
                let info = try CompanionRuntime.instalar(
                    datos: datos, nombreArchivo: url.lastPathComponent,
                    para: juegoID)
                await MainActor.run {
                    registrar(info, marca: marca)
                    aviso = "Companion instalado: \(info.paqueteArchivo ?? info.nombre) "
                        + "\(info.version). Entrará al arrancar el juego."
                    terminarTrabajo()
                }
            } catch let rechazo as CompanionRuntime.Rechazo {
                await MainActor.run {
                    aviso = rechazo.texto
                    terminarTrabajo()
                }
            } catch {
                await MainActor.run {
                    aviso = mensajeErrorArchivo(
                        error, accion: "leer ese archivo",
                        consejo: "Comprueba que sigue donde estaba "
                            + "y vuelve a elegirlo.")
                    terminarTrabajo()
                }
            }
        }
    }

    private func textoFilaCompanion(
        _ entrada: CompanionRuntime.EntradaCatalogo) -> String {
        entrada.tamano > 0
            ? "Versión \(entrada.version) · "
                + textoTamanoArchivo(Int64(entrada.tamano))
            : "Versión \(entrada.version)"
    }

    private func textoPermisoCompanion(
        _ entrada: CompanionRuntime.EntradaCatalogo?) -> String {
        guard let entrada else { return "" }
        var texto = "«\(entrada.paquete)», versión "
            + "\(entrada.version)"
        texto += entrada.tamano > 0
            ? " (" + textoTamanoArchivo(
                Int64(entrada.tamano)) + ")"
            : " (el catálogo no publica su tamaño; tope 256 MB)"
        texto += ". Se descarga por HTTPS desde GitHub "
            + "(eden-duo-companions) y se comprueba su huella "
            + "SHA-256 antes de instalarlo. Sustituye al "
            + "companion instalado de este juego, si lo hay."
        return texto
    }

    private func buscarCatalogo() {
        guard empezarTrabajo() else { return }
        Task {
            do {
                catalogo = try await CompanionRuntime.catalogo(
                    titleID: juegoID)
            } catch let rechazo as CompanionRuntime.Rechazo {
                aviso = rechazo.texto
            } catch {
                aviso = "El catálogo no respondió. Comprueba tu "
                    + "conexión y vuelve a pedirlo."
            }
            terminarTrabajo()
        }
    }

    private func descargar(_ entrada: CompanionRuntime.EntradaCatalogo) {
        guard empezarTrabajo() else { return }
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
                    + "instalado nada. Comprueba tu conexión y "
                    + "vuelve a tocar la entrada para reintentarlo."
            }
            terminarTrabajo()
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
    @State private var eligiendoKit = false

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
                // «Usar un archivo de kit…» (r26): sin asignar
                // el botón de la tarjeta no aparecía nunca y el
                // kit local solo entraba si ya estaba registrado
                // al encolar. El selector importa y registra el
                // .pnk con la misma vía que Importar; el trabajo
                // que espera permiso no lo recoge a mitad (su
                // ruta local se fijó al encolar, ConstructorJuego
                // excluido), así que el aviso dice reencolar.
                // Solo la tarjeta de ESTE juego (r98): el
                // constructor es compartido y en la página de
                // otro juego enseñaba sus etapas con «Listo
                // para jugar» y sus botones de permitir kit y
                // cancelar actuando sobre aquel trabajo.
                if constructor.titleIDActual.isEmpty
                    || constructor.titleIDActual
                        == juego.catalogo.titleID {
                    VistaConstructorJuego(
                        constructor: constructor,
                        usarArchivoDeKit: { eligiendoKit = true })
                } else {
                    Text("El trabajo de construcción que se "
                         + "sigue ahora es de «"
                         + (constructor.nombreJuego.isEmpty
                            ? "otro juego"
                            : constructor.nombreJuego)
                         + "», no de este juego: su progreso, "
                         + "su permiso de kit y cancelar están "
                         + "en Biblioteca y en la página de ese "
                         + "juego. Desde aquí no se toca ese "
                         + "trabajo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if constructor.enCola > 0 {
                        Text("En cola: \(constructor.enCola)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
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
        .fileImporter(isPresented: $eligiendoKit,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: false) { resultado in
            switch resultado {
            case .success(let urls):
                guard let url = urls.first else {
                    aviso = "El selector no devolvió ningún archivo. "
                        + "Inténtalo de nuevo."
                    return
                }
                let importado = ImportarView.importarKit(
                    url, tienda: tienda)
                // Las instrucciones de reencolar solo si
                // el kit quedó registrado: tras un fallo
                // mandaban a encolar sin kit (r29).
                aviso = importado.mensaje
                    + (importado.registrado
                       ? " Si es el kit de este juego y la tarjeta "
                           + "espera permiso, toca «No descargar nada» y "
                           + "luego Construir: se encolará con ese kit "
                           + "local sin descargar nada."
                       : "")
            case .failure(let error):
                aviso = mensajeErrorSelector(error, que: "el kit")
            }
        }
    }

    @ViewBuilder
    private func tarjetaArchivo(_ titulo: String, _ archivo: ArchivoJuego?) -> some View {
        if let archivo {
            VStack(alignment: .leading, spacing: 2) {
                Text(titulo).font(.subheadline.bold())
                Text(textoSeguroAcotado(archivo.nombre, maximo: 512)).font(.caption)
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
        } else if juego.estado == .versionNoProbada
                    || (juego.tienePerfil
                        && juego.versionDetectada.map {
                            !juego.catalogo
                                .versionConPerfil($0)
                        } == true) {
            // También listo: reconstruir la copia de otra
            // versión pide el «Construir igualmente».
            juegoPendiente = juego
            confirmarIgualmente = true
        } else {
            avisoMotor(juego)
        }
    }

    private func avisoMotor(_ juego: JuegoBiblioteca?) {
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
    @State private var confirmarQuitarCaratula = false
    /// nil = revisando; la revisión recorre el pack y no
    /// va en cada render.
    @State private var packExportable: Bool?

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Archivos") { juego, _ in
            Section("En tu carpeta de juegos") {
                if juego.archivos.isEmpty {
                    Text("Sin archivos encontrados.").foregroundStyle(.secondary)
                } else {
                    ForEach(juego.archivos) { archivo in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(textoSeguroAcotado(archivo.nombre, maximo: 512))
                            Text("\(archivo.tipo.rawValue) · \(archivo.formato) · "
                                 + archivo.rutaRelativa)
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("Volver a escanear la carpeta") { tienda.escanear() }
                    .disabled(tienda.escaneando)
                SenalEscaneo()
            }
            Section("Carátula") {
                Button("Elegir carátula propia") { eligiendoCaratula = true }
                if tienda.tieneCaratulaPropia(id: juegoID) {
                    Button("Quitar la carátula propia",
                           role: .destructive) {
                        confirmarQuitarCaratula = true
                    }
                }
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
                    if ConstructorJuego.compartido
                        .motivoSiYaEnCola(
                            titleID: juego.catalogo.titleID,
                            nombre: juego.catalogo.nombre) != nil {
                        Text("Este juego se está construyendo: "
                             + "exporta el pack cuando termine, "
                             + "para no compartirlo a medias.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if packExportable == true {
                        ShareLink(item: pack) {
                            Label("Exportar pack (compartir su carpeta)",
                                  systemImage: "square.and.arrow.up")
                        }
                        Text("Va la carpeta entera del pack: el juego "
                             + "construido, que puede pesar mucho. No "
                             + "incluye tus partidas ni tus claves, que "
                             + "viven fuera del pack.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if packExportable == false {
                        // Un enlace dentro del pack podía
                        // llevar lo compartido a tus partidas
                        // o claves: no se ofrece compartirlo
                        // con esa promesa (r29).
                        Text("Este pack no se puede exportar desde "
                             + "aquí: no es una carpeta de verdad o "
                             + "trae enlaces a otras carpetas. "
                             + "Revísalo en Archivos › Peanuts › "
                             + "packs o construye de nuevo.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Revisando el pack…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
        // Con el estado en la clave: si el pack aparece al
        // terminar de construir estando en esta pantalla,
        // la revisión de antes (sin pack: no exportable)
        // quedaba y se decía que trae enlaces hasta salir
        // y volver (r33).
        .task(id: juegoID + "|"
              + (tienda.biblioteca.first { $0.id == juegoID }?
                 .estado.rawValue ?? "")) {
            packExportable = nil
            guard let juego = tienda.biblioteca.first(
                      where: { $0.id == juegoID }),
                  let pack = RutasJuego.pack(
                      titleID: juego.catalogo.titleID)
            else { return }
            let exportable = await Task.detached(
                priority: .utility) {
                RutasJuego.packExportable(pack)
            }.value
            // La detached no se cancela con la .task: si el
            // estado cambió mientras revisaba un pack
            // grande, su resultado rancio pisaba el de la
            // revisión nueva (r34).
            if !Task.isCancelled {
                packExportable = exportable
            }
        }
        .alert("Archivos", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .confirmationDialog(
            "¿Quitar la carátula propia?",
            isPresented: $confirmarQuitarCaratula,
            titleVisibility: .visible) {
            Button("Seguir con ella", role: .cancel) {}
            Button("Quitar carátula", role: .destructive) {
                if tienda.borrarCaratulaPropia(id: juegoID) {
                    // La de la carpeta vuelve al
                    // reescanear, sin salir de aquí.
                    tienda.escanear()
                } else {
                    aviso = "La carátula propia no se pudo "
                        + "quitar del iPhone y sigue puesta."
                }
            }
        } message: {
            Text("Se borra la imagen que elegiste a mano "
                 + "para este juego. Si tu carpeta trae "
                 + "una, vuelve a usarse esa.")
        }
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
        if let datos = url.datosSiNoPasaDe(5 * 1024 * 1024),
           AmiiboBase.esFotoSegura(datos) {
            if !tienda.guardarCaratulaPropia(id: juegoID, datos: datos) {
                aviso = "La carátula no se pudo guardar en el "
                    + "iPhone y no se ha cambiado: comprueba que "
                    + "queda espacio libre."
            }
        } else {
            aviso = "Esa imagen no se pudo leer, pesa más de "
                + "5 MB o tiene unas dimensiones imposibles."
        }
    }
}

struct AreaAyuda: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @State private var exportandoRegistro = false

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Ayuda") { juego, ajustes in
            Section {
                LabeledContent("Jugado", value: textoTiempo(juego.tiempoJugadoSegundos))
                if juego.ultimaSesionSegundos > 0 {
                    LabeledContent("Última sesión",
                                   value: textoTiempo(juego.ultimaSesionSegundos))
                }
                if let ultimo = juego.ultimoJugado {
                    // En español como el resto de fechas de
                    // pantalla: formatted(date:time:) sigue
                    // el idioma del teléfono.
                    let formatoUltima = DateFormatter()
                    formatoUltima.calendar =
                        Calendar(identifier: .gregorian)
                    formatoUltima.locale =
                        Locale(identifier: "es_ES")
                    formatoUltima.dateStyle = .medium
                    formatoUltima.timeStyle = .short
                    LabeledContent("Última vez",
                                   value: formatoUltima
                                    .string(from: ultimo))
                }
                LabeledContent("ID del juego", value: juego.catalogo.titleID)
                    .textSelection(.enabled)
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
                // Bajo demanda, como en Ajustes: el registro
                // (hasta 4 MB) no se copia en cada render.
                Button {
                    exportandoRegistro = true
                } label: {
                    Label("Compartir registro",
                          systemImage: "square.and.arrow.up")
                }
                .sheet(isPresented: $exportandoRegistro) {
                    NavigationStack {
                        Form {
                            ShareLink(item: textoRegistro(juego)) {
                                Label("Compartir registro",
                                      systemImage:
                                        "square.and.arrow.up")
                            }
                            Text("Incluye el registro del motor. Las rutas de tu "
                             + "iPhone y tu ID de jugador van ocultos; "
                             + "compártelo solo con quien quieras que "
                             + "lo vea.")
                            .font(.caption).foregroundStyle(.secondary)
                        }.temaFormulario()
                        .navigationTitle("Compartir registro")
                        .toolbar {
                            ToolbarItem(
                                placement: .confirmationAction) {
                                Button("Cerrar") {
                                    exportandoRegistro = false
                                }
                            }
                        }
                    }
                    .presentationDetents([.medium])
                }
                Button("Volver a escanear") { tienda.escanear() }
                    .disabled(tienda.escaneando)
                SenalEscaneo()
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
        Archivos: \(juego.archivos.map { textoSeguroAcotado($0.nombre, maximo: 512) }.joined(separator: ", "))

        Registro del motor:
        \(registroMotor.isEmpty ? "Sin registro del motor." : registroMotor)
        """
    }
}

struct AreaOnline: View {
    let juegoID: String

    var body: some View {
        AreaBase(juegoID: juegoID, titulo: "Peanuts Online") { juego, _ in
            // Puerta exacta (r79): imports nn::ldn
            // del main y fila local_play != "0"
            // (LocalRed.ofreceLocal); sin oferta no
            // hay Peanuts Local, como la baldosa del
            // original no sale.
            if LocalRed.ofreceLocal(
                juegoID: juegoID,
                localPlay: juego.catalogo.localPlay) {
                Section("Peanuts Local") {
                    LabeledContent(
                        "Estado",
                        value: LocalRed.localProbado(
                            localPlay: juego.catalogo.localPlay)
                            ? "Probado" : "Aún sin probar")
                    NavigationLink("Crear o unirse a una sala (misma Wi-Fi)") {
                        LocalView(juegoID: juegoID)
                    }
                    if let palabras = LocalRed.palabrasLocal(
                        localPlay: juego.catalogo.localPlay) {
                        Text("En \(palabras[0]), abre \(palabras[1]) "
                             + "para crear o buscar una sala; tu "
                             + "nombre se ve en «\(palabras[2])».")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text("Juego local inalámbrico desde el propio juego, como el "
                         + "original, en tu misma Wi-Fi.")
                        .font(.caption).foregroundStyle(.secondary)
                }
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
                // Sin lector en iOS (la nota de abajo lo
                // declara): junto al interruptor no se
                // promete el ahorro que hoy no hace.
                Text("En el original usa menos memoria a cambio "
                     + "de cargar más a menudo; en iOS se guarda "
                     + "y aún no tiene efecto.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            // Núcleos tri-estado (Prefs.pinThreads): sin
            // elección manda la global; el interruptor
            // enseñaba apagado aunque la global estuviera
            // encendida.
            SelectorPredeterminado(
                titulo: "Usar núcleos rápidos",
                textoPredeterminado: tienda.ajustes
                    .nucleosRapidosGlobal
                    ? "activado en todos los juegos"
                    : "apagado en todos los juegos",
                opciones: [(valor: true,
                            texto: "Activado en este juego"),
                           (valor: false,
                            texto: "Apagado en este juego")],
                seleccion: ajustes.nucleosRapidosEleccion)
            Section("Gráficos") {
                Toggle("Dibujos instanciados", isOn: ajustes.dibujosInstanciados)
                Toggle("Pasadas de render clásicas", isOn: ajustes.pasadasClasicas)
                Toggle("Pipelines en segundo plano", isOn: ajustes.pipelinesFondo)
            }
            // Temporización tri-estado (Prefs.gpuTs): por
            // segmento, por envío o el defecto del perfil.
            SelectorPredeterminado(
                titulo: "Temporización de GPU",
                textoPredeterminado: "el defecto del juego",
                opciones: [(valor: "segment",
                            texto: "Por segmento"),
                           (valor: "submission",
                            texto: "Por envío")],
                seleccion: ajustes.temporizacionGPUEleccion)
            Section {
                Toggle("Pausa al volver", isOn: ajustes.pausaAlVolver)
            }
            Section("Interruptores avanzados") {
                NavigationLink {
                    InterruptoresView(
                        titulo: "Avanzado",
                        valores: ajustes.interruptores,
                        mostrarDesarrollador:
                            tienda.ajustes.mostrarOpcionesDesarrollador)
                } label: {
                    Text("Catálogo DM_ ("
                         + textoCantidad(
                             ajustes.interruptores
                                 .wrappedValue.count,
                             "fijado", "fijados") + ")")
                }
            }
            Section {
                Text("Sin efecto en iOS todavía: ahorro de RAM, núcleos "
                     + "rápidos, dibujos instanciados, pasadas clásicas y "
                     + "pipelines en segundo plano se "
                     + "guardan por juego y nada los lee aún; pausa al "
                     + "volver pausa al regresar de segundo plano, y la "
                     + "temporización de GPU sí viaja al arranque "
                     + "(DM_NVN_GPU_TS, por segmento o por envío; sin "
                     + "elección manda el perfil). Los DM_ del catálogo "
                     + "viajan en el env.txt del arranque.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Entorno extra") {
                TextField("DM_…=valor, uno por línea", text: ajustes.entornoExtra,
                          axis: .vertical)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .font(.caption.monospaced())
                    .onChange(of: ajustes.wrappedValue.entornoExtra) {
                        _, nuevo in
                        if nuevo.utf8.count > 1 << 20 {
                            ajustes.wrappedValue.entornoExtra =
                                textoAcotado(nuevo, maximo: 1 << 20)
                        }
                    }
                Text("Lo que escribas aquí gana sobre el catálogo, como "
                     + "en el original. Una línea CLAVE=valor por línea: "
                     + "las líneas sin «=» y las claves que pone la app "
                     + "(rutas, claves, partida…) no se aplican.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
