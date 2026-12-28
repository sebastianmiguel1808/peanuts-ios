import SwiftUI
import UIKit


// MARK: - Medidor real de fotogramas (overlay sobre el juego)
//
// Fuente real, sin cifras inventadas: mtl_present_count del
// backend Metal (fotogramas que llegaron a pantalla) muestreado
// en cada tick del display link; de ahí salen fps (presents del
// último segundo), frametime (último intervalo entre presents) y
// 1% low (percentil 99 de los intervalos de la ventana, como
// FrameStats.onePercentLowFps del original). El anillo del host
// (pn_ft_read, el Bridge.frameTimes de Android) manda en cuanto
// trae datos: el present de Metal llama a peanuts_tick por
// fotograma del juego mostrado (nvn_mtl.m, como vka_present.c;
// los generados no cuentan), así que el frametime es el real
// entre presents. El muestreo queda de respaldo hasta que el
// anillo junta 10 intervalos; su resolución es el tick de
// pantalla (8,3 ms a 120 Hz) y se declara aquí.
final class MedidorFotogramas: ObservableObject {
    @Published private(set) var fps: Double?
    @Published private(set) var frametimeMs: Double?
    @Published private(set) var bajo1: Double?
    /// Últimos intervalos (ms) para el gráfico de barras.
    @Published private(set) var intervalos: [Double] = []

    private var enlace: CADisplayLink?
    private var ultimoConteo: UInt64 = 0
    private var ultimoPresent: CFTimeInterval = 0
    private var muestras: [(CFTimeInterval, UInt64)] = []
    private var ventana: [Double] = []
    private var ultimaPublicacion: CFTimeInterval = 0
    private var ultimoAnillo: CFTimeInterval = 0

    func arrancar() {
        guard enlace == nil else { return }
        ultimoConteo = PuenteMotor.fotogramasPresentados
        let link = CADisplayLink(target: self,
                                 selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        enlace = link
    }

    func parar() {
        enlace?.invalidate()
        enlace = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let ahora = link.timestamp
        let conteo = PuenteMotor.fotogramasPresentados
        if conteo > ultimoConteo {
            if ultimoPresent > 0 {
                let delta = Double(conteo - ultimoConteo)
                let intervalo = (ahora - ultimoPresent) * 1000 / delta
                // Intervalos de más de 1 s son pausa/carga: el
                // original los descarta del gráfico (pn_ft_push).
                if intervalo < 1000 {
                    for _ in 0..<min(Int(delta), 8) {
                        ventana.append(intervalo)
                    }
                    if ventana.count > 512 {
                        ventana.removeFirst(ventana.count - 512)
                    }
                }
            }
            ultimoPresent = ahora
            ultimoConteo = conteo
        }
        muestras.append((ahora, conteo))
        muestras.removeAll { ahora - $0.0 > 1.0 }
        guard ahora - ultimaPublicacion >= 0.25 else { return }
        ultimaPublicacion = ahora
        // El anillo del host manda en cuanto trae datos.
        if ahora - ultimoAnillo >= 0.5 {
            ultimoAnillo = ahora
            let anillo = PuenteMotor.tiemposFotograma()
            if anillo.count >= 10 {
                ventana = anillo.map(Double.init)
            }
        }
        if let primera = muestras.first, ahora > primera.0,
           conteo > primera.1 {
            fps = Double(conteo - primera.1) / (ahora - primera.0)
        } else if ultimoPresent > 0, ahora - ultimoPresent > 1.5 {
            // Pausa o carga sin presents: «—», como el original
            // (Session.java: pausado no da cifras del momento).
            fps = nil
            frametimeMs = nil
            bajo1 = nil
            intervalos = []
            return
        }
        frametimeMs = ventana.last
        if ventana.count >= 10 {
            let ordenados = ventana.sorted()
            let indice = min(ordenados.count - 1,
                             Int(Double(ordenados.count) * 0.99))
            let peor = ordenados[indice]
            bajo1 = peor > 0 ? 1000 / peor : nil
        } else {
            bajo1 = nil
        }
        intervalos = Array(ventana.suffix(20))
    }
}

/// Estado térmico en palabras: iOS no da grados del SoC, así que
/// no se inventan (el original en Android lee el sensor).
func textoTermicoOverlay() -> String {
    switch ProcessInfo.processInfo.thermalState {
    case .nominal: return "normal"
    case .fair: return "templado"
    case .serious: return "caliente"
    case .critical: return "crítico"
    @unknown default: return "—"
    }
}

/// Píldora del overlay, presets del original (HudSettings):
/// Mínimo = fps; Normal = fps + térmico; Completo = fps,
/// gráfico, 1% low, frametime, térmico, batería y RAM.
/// Personalizado no tiene interruptores por línea en iOS aún:
/// muestra lo de Completo y el menú rápido lo declara. GPU,
/// reloj de CPU y driver no tienen fuente en iOS y no se fingen.
/// Sin datos (vista previa o antes del primer present): «—».
struct PildoraOverlay: View {
    let preset: String
    let mostrarFps: Bool
    var fps: Double?
    var frametimeMs: Double?
    var bajo1: Double?
    var intervalos: [Double] = []
    var generacionFotogramas = false

    var body: some View {
        // «Mostrar fps» apaga solo la línea de fps, no la
        // píldora entera; en Mínimo sin fps no queda nada y no
        // se dibuja una píldora vacía. La píldora del original
        // (HudSettings.PILL_*) no lleva frametime ni FG: eso va
        // en la tabla de Rendimiento.
        if preset != "Apagado" && (mostrarFps || preset != "Mínimo") {
            HStack(spacing: 10) {
                if mostrarFps {
                    Label(fps.map { "\(Int($0.rounded())) fps" }
                            ?? "— fps",
                          systemImage: "gauge.with.dots.needle.33percent")
                }
                if completo && intervalos.count >= 4 {
                    barras
                }
                if completo {
                    Text("1% low " + (bajo1.map {
                        "\(Int($0.rounded()))" } ?? "—"))
                }
                if preset != "Mínimo" {
                    Label(textoTermicoOverlay(),
                          systemImage: "thermometer.medium")
                }
                if completo, let bateria = bateriaTexto {
                    Label(bateria, systemImage: "battery.75percent")
                }
                if completo, let ram = ramTexto {
                    Text("RAM \(ram)")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.55), in: Capsule())
            .allowsHitTesting(false)
        }
    }

    private var completo: Bool {
        preset == "Completo" || preset == "Personalizado"
    }

    private var barras: some View {
        HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(intervalos.enumerated()), id: \.offset) { _, ms in
                Rectangle()
                    .fill(ms <= 17 ? Color.white.opacity(0.85)
                          : ms <= 34 ? Color.yellow : Color.red)
                    .frame(width: 2,
                           height: max(2, min(14, ms * 0.35)))
            }
        }
        .frame(height: 14, alignment: .bottom)
    }

    private var bateriaTexto: String? {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let nivel = UIDevice.current.batteryLevel
        guard nivel >= 0 else { return nil }
        return "\(Int((nivel * 100).rounded()))%"
    }

    private var ramTexto: String? {
        let huella = PuenteMotor.huellaFisica()
        guard huella > 0 else { return nil }
        let gb = Double(huella) / 1_073_741_824
        return String(format: "%.1f GB", locale: Locale(identifier: "es_ES"), gb)
    }
}

/// Menús en el juego + companion en panel + overlay, traducción de
/// `ingame/*`, `companion/*` y `overlay/*` del original 0.2.3 a una sola
/// pantalla: menú de sesión desde la izquierda, menú rápido desde la
/// derecha, panel companion deslizable y píldora de rendimiento.
/// Es la vista previa fiel accesible desde la página del juego: sin motor
/// los fps son «—» y nada finge estar jugando. Al jugar de verdad la
/// misma píldora y los menús viven sobre DmRootVC (EnJuegoRealView)
/// con los contadores reales del present de Metal.
struct VistaPreviaEnJuegoView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dismiss) private var cerrar
    let juegoID: String
    @State private var sesionAbierta = false
    @State private var rapidoAbierto = false
    @State private var panelAbierto = false
    @State private var pausado = false
    @State private var frameCompanion: UIImage?
    @State private var aviso: String?
    @State private var confirmarParar = false

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                fondoJuego
                if let juego, juego.ajustes.controlesTactiles {
                    MandoTactilVista(
                        disposicion: tienda.superficie.disposicion(paraJuego: juegoID),
                        opacidadJuego: juego.ajustes.opacidadControles)
                        .padding(10)
                }
                overlay
                botonesBorde
                if panelAbierto && tienda.ajustes.panelEnJuego { panelCompanion(geo.size) }
                if sesionAbierta { menuSesion(geo.size) }
                if rapidoAbierto { menuRapido(geo.size) }
                if pausado {
                    Label("Pausa (vista previa)", systemImage: "pause.circle.fill")
                        .font(.headline).foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.55), in: Capsule())
                }
            }
        }
        .onAppear {
            // «Empezar en pausa» y «Panel en el juego» mandan aquí.
            if tienda.ajustes.empezarPausado { pausado = true }
            if !tienda.ajustes.panelEnJuego { panelAbierto = false }
        }
        .task(id: panelAbierto && tienda.ajustes.panelEnJuego) {
            // El panel lee el frame del runtime mientras está
            // abierto de verdad (con «Panel en el juego»
            // apagado no se presenta nada al runtime); sin
            // paquete cargado no hay frame y quedan estadísticas.
            let visible = panelAbierto && tienda.ajustes.panelEnJuego
            CompanionRuntime.presente(visible)
            guard visible else { return }
            while !Task.isCancelled {
                guard UIApplication.shared.applicationState == .active
                else {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                if let nuevo = CompanionRuntime.frame() {
                    frameCompanion = nuevo
                }
                if CompanionRuntime.hapticoPendiente() != nil {
                    UIImpactFeedbackGenerator(style: .light)
                        .impactOccurred()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onDisappear { CompanionRuntime.presente(false) }
        .navigationTitle("En el juego (vista previa)")
        .navigationBarTitleDisplayMode(.inline)
        .alert("En el juego", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .confirmationDialog("¿Parar el juego? Se pierde lo no guardado.",
                            isPresented: $confirmarParar,
                            titleVisibility: .visible) {
            Button("Seguir jugando", role: .cancel) {}
            Button("Parar", role: .destructive) { cerrar() }
        }
    }

    // MARK: Fondo y overlay

    @ViewBuilder private var fondoJuego: some View {
        if let datos = tienda.caratulas[juegoID],
           let imagen = UIImage(data: datos) {
            Image(uiImage: imagen).resizable().scaledToFill()
                .overlay(Color.black.opacity(0.45))
                .clipped()
        } else {
            LinearGradient(colors: [.black, tema.tinte],
                           startPoint: .top, endPoint: .bottom)
        }
        VStack(spacing: 6) {
            Text(juego?.catalogo.nombre ?? "Juego")
                .font(.title3.bold()).foregroundStyle(.white)
            Text("Vista previa de los menús. El juego real se abre con "
                 + "Jugar en la biblioteca o en su página; aquí nada "
                 + "finge estar en marcha.")
                .font(.caption).foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 70)
    }

    /// La misma píldora que va sobre el juego real; en vista
    /// previa sin motor los datos son «—», no cifras inventadas.
    private var overlay: some View {
        VStack {
            HStack {
                PildoraOverlay(
                    preset: tienda.ajustes.overlay,
                    mostrarFps: tienda.ajustes.mostrarFps,
                    generacionFotogramas:
                        juego?.ajustes.generacionFotogramas ?? false)
                Spacer()
            }
            Spacer()
        }
        .padding(12)
    }

    private var estadoTermico: String {
        "Térmico: \(textoTermicoOverlay())"
    }

    private var botonesBorde: some View {
        HStack {
            Button { sesionAbierta.toggle(); rapidoAbierto = false } label: {
                Image(systemName: "sidebar.leading")
                    .padding(10).background(.black.opacity(0.5), in: Circle())
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Menú de sesión")
            Spacer()
            VStack(spacing: 10) {
                Button { rapidoAbierto.toggle(); sesionAbierta = false } label: {
                    Image(systemName: "sidebar.trailing")
                        .padding(10).background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Menú rápido")
                // Sin «Panel en el juego» el botón no abría nada
                // y en el juego real además escondía el mando
                // táctil (activo = !panelAbierto).
                if juego?.ajustes.panelCompanion == true,
                   tienda.ajustes.panelEnJuego {
                    Button { panelAbierto.toggle() } label: {
                        Image(systemName: "rectangle.on.rectangle")
                            .padding(10).background(.black.opacity(0.5), in: Circle())
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Pantalla compañera")
                }
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: Menú de sesión (izquierda)

    private func menuSesion(_ tamano: CGSize) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                if let juego {
                    HStack(spacing: 12) {
                        CaratulaJuego(juego: juego).frame(width: 54, height: 54)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(juego.catalogo.nombre).font(.headline)
                            Text("\(juego.textoVersion) · Jugado "
                                 + textoTiempo(juego.tiempoJugadoSegundos))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                botonSesion("Volver al juego", "play.fill") {
                    sesionAbierta = false; pausado = false
                }
                botonSesion(pausado ? "Seguir jugando" : "Pausar el juego",
                            pausado ? "play.circle" : "pause.circle") {
                    pausado.toggle()
                }
                botonSesion("Menú rápido", "slider.horizontal.3") {
                    sesionAbierta = false; rapidoAbierto = true
                }
                botonSesion("Copia de la partida", "externaldrive.badge.plus") {
                    aviso = ultimaCopiaTexto
                }
                botonSesion("Asignación de botones", "gamecontroller") {
                    aviso = "La asignación botón a botón llega con el mando "
                        + "conectado y el motor; el editor táctil ya está en "
                        + "Controles de la página del juego."
                }
                if let juego {
                    ShareLink(item: registro(juego)) {
                        Label("Compartir registro", systemImage: "square.and.arrow.up")
                    }
                }
                Spacer()
                Button(role: .destructive) { confirmarParar = true } label: {
                    Label("Parar el juego", systemImage: "stop.circle")
                }
                Text("En esta vista previa solo se ve el menú; al jugar, pausa y parar actúan sobre el motor real.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(width: min(CGFloat(320), tamano.width * CGFloat(0.82)))
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(tema.tarjeta)
            Spacer(minLength: 0)
        }
        .background(Color.black.opacity(0.35))
    }

    private func botonSesion(_ titulo: String, _ icono: String,
                             accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(titulo, systemImage: icono)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .foregroundStyle(tema.texto)
    }

    private var ultimaCopiaTexto: String {
        let usuario = tienda.superficie.usuarioActivo(paraJuego: juegoID)
        let ultima = tienda.superficie.copiasPartida
            .filter { $0.juegoID == juegoID && $0.usuarioID == usuario?.id }
            .sorted { $0.fecha > $1.fecha }.first
        if let ultima {
            let f = DateFormatter()
            f.locale = Locale(identifier: "es_ES")
            f.dateStyle = .medium; f.timeStyle = .short
            return "Última copia: \(f.string(from: ultima.fecha)). La copia "
                + "en caliente se hace al jugar con el motor."
        }
        return "Sin copias todavía. La copia en caliente se hace al jugar "
            + "con el motor; importa tu partida en Partidas."
    }

    private func registro(_ juego: JuegoBiblioteca) -> String {
        let registroMotor = PuenteMotor.registro()
        return """
        Peanuts Native iOS 0.2.3
        Juego: \(juego.catalogo.nombre) (\(juego.catalogo.titleID))
        Estado: \(juego.textoEstado)
        Versión con perfil: \(juego.textoVersionPerfil)

        Registro del motor:
        \(registroMotor.isEmpty ? "Sin registro del motor." : registroMotor)
        """
    }

    // MARK: Menú rápido (derecha, raíl de pestañas)

    private func menuRapido(_ tamano: CGSize) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            MenuRapidoView(juegoID: juegoID,
                           abrirCompanion: { panelAbierto = true })
                .frame(width: min(CGFloat(340), tamano.width * CGFloat(0.86)))
                .frame(maxHeight: .infinity)
                .background(tema.tarjeta)
        }
        .background(Color.black.opacity(0.35))
    }

    // MARK: Panel companion deslizable

    private func panelCompanion(_ tamano: CGSize) -> some View {
        let fraccion: Double = juego?.ajustes.panelTamano ?? 0.38
        let altoPanel: CGFloat = tamano.height * CGFloat(fraccion)
        let transparencia: Double = juego?.ajustes.panelTransparencia ?? 0.92
        let fondoPanel: Color = tema.tarjeta.opacity(transparencia)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Pantalla compañera", systemImage: "rectangle.on.rectangle")
                        .font(.headline)
                    Spacer()
                    Button { panelAbierto = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .accessibilityLabel(
                                "Cerrar panel de pantalla compañera")
                    }
                }
                if let frameCompanion {
                    GeometryReader { geo in
                        Image(uiImage: frameCompanion)
                            .resizable().scaledToFit()
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { gesto in
                                    tocarPanel(gesto.location, en: geo.size,
                                               frame: frameCompanion,
                                               abajo: true)
                                }
                                .onEnded { gesto in
                                    tocarPanel(gesto.location, en: geo.size,
                                               frame: frameCompanion,
                                               abajo: false)
                                })
                    }
                    .aspectRatio(frameCompanion.size.width
                                 / max(frameCompanion.size.height, 1),
                                 contentMode: .fit)
                } else {
                    Text(contenidoPanel)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text(CompanionRuntime.textoEstadoRuntime())
                    .font(.caption2).foregroundStyle(.secondary)
                // Sin companion instalado: estadísticas en vivo, como el original.
                HStack(spacing: 16) {
                    estadistica("fps", "—")
                    estadistica("Frametime", "—")
                    estadistica("Jugado", textoTiempo(juego?.tiempoJugadoSegundos ?? 0))
                    estadistica("Estado térmico",
                                estadoTermico.replacingOccurrences(
                                    of: "Térmico: ", with: ""))
                }
                if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                    HStack {
                        Text("Tamaño del panel").font(.caption)
                        Slider(value: ajustes.panelTamano,
                               in: 0.25...0.7, step: 0.01)
                        Text("\(Int((ajustes.wrappedValue.panelTamano * 100).rounded())) %")
                            .font(.caption).monospacedDigit()
                    }
                    HStack {
                        Text("Transparencia").font(.caption)
                        Slider(value: ajustes.panelTransparencia,
                               in: 0.4...1.0, step: 0.02)
                        Text("\(Int((ajustes.wrappedValue.panelTransparencia * 100).rounded())) %")
                            .font(.caption).monospacedDigit()
                    }
                }
                Text("En Android va en la segunda pantalla; aquí es un panel "
                     + "sobre el juego. El paquete se valida entero al "
                     + "instalarlo; su módulo nativo es de Android y en "
                     + "iOS no carga, las páginas las dibuja el runtime "
                     + "del motor cuando el paquete está junto a la "
                     + "construcción.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(height: altoPanel)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(fondoPanel)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
    }

    /// El toque va en píxeles del panel, como lo espera el runtime.
    private func tocarPanel(_ punto: CGPoint, en tamano: CGSize,
                            frame: UIImage, abajo: Bool) {
        guard tamano.width > 0, tamano.height > 0 else { return }
        CompanionRuntime.panel(ancho: Int(frame.size.width),
                               alto: Int(frame.size.height))
        CompanionRuntime.toque(
            x: Float(punto.x / tamano.width * frame.size.width),
            y: Float(punto.y / tamano.height * frame.size.height),
            abajo: abajo)
    }

    /// Sin frame del runtime no se inventa contenido (nada de
    /// mapa/equipo/objetos elegidos por la app: eso lo decide el
    /// paquete): instalado según el disco y estadísticas.
    private var contenidoPanel: String {
        if let instalado = CompanionRuntime.instaladoEnDisco(
            titleID: juegoID) {
            return "Companion instalado en disco: \(instalado.texto). "
                + "Su página la dibuja el runtime al jugar; en esta "
                + "vista previa no hay frame que enseñar."
        }
        return "Sin companion instalado en disco: estadísticas en "
            + "vivo, como el original en juegos sin companion."
    }

    private func estadistica(_ titulo: String, _ valor: String) -> some View {
        VStack(spacing: 2) {
            Text(valor).font(.headline.monospacedDigit())
            Text(titulo).font(.caption2).foregroundStyle(.secondary)
        }
    }
}


/// Overlay y menús sobre la ventana real del juego (DmRootVC,
/// ver VentanaJuegoView): píldora con datos del motor, menú de
/// sesión a la izquierda (pausa real y parada limpia del host),
/// menú rápido a la derecha con aplicación en vivo de lo que el
/// motor relee. El panel companion va también sobre el
/// juego real (PanelCompanionRealView), con su tamaño.
/// Un juego por proceso: parar termina el proceso con la salida
/// limpia del host, como en Android; no hay vuelta a la
/// biblioteca en el mismo proceso.
struct EnJuegoRealView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @StateObject private var medidor = MedidorFotogramas()
    @State private var sesionAbierta = false
    @State private var rapidoAbierto = false
    @State private var panelAbierto = false
    @State private var pausado = false
    @State private var confirmarParar = false
    @State private var aviso: String?

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Píldora: no captura toques, el juego los recibe.
                VStack {
                    HStack {
                        if ArranqueJuego.overlayPermitido {
                            PildoraOverlay(
                                preset: tienda.ajustes.overlay,
                                mostrarFps: tienda.ajustes.mostrarFps,
                                fps: medidor.fps,
                                frametimeMs: medidor.frametimeMs,
                                bajo1: medidor.bajo1,
                                intervalos: medidor.intervalos,
                                generacionFotogramas: juego?.ajustes
                                    .generacionFotogramas ?? false)
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(12)
                // La disposición táctil guardada, real sobre el
                // juego: botones que inyectan en el motor y toques
                // fuera de los controles a la pantalla táctil del
                // juego (ControlesTactiles.swift). Con un menú, el
                // panel o la pausa abiertos se esconde y suelta.
                if let juego, juego.ajustes.controlesTactiles {
                    MandoTactilEnJuegoView(
                        disposicion: tienda.superficie
                            .disposicion(paraJuego: juegoID),
                        opacidadJuego: juego.ajustes.opacidadControles,
                        vibracionApp: tienda.ajustes.vibracionApp,
                        activo: !sesionAbierta && !rapidoAbierto
                            && !panelAbierto && !pausado,
                        abrirSesion: { sesionAbierta = true })
                }
                botonesBorde
                if panelAbierto && tienda.ajustes.panelEnJuego {
                    PanelCompanionRealView(
                        juegoID: juegoID,
                        cerrar: { panelAbierto = false })
                }
                if sesionAbierta { menuSesion(geo.size) }
                if rapidoAbierto { menuRapido(geo.size) }
                if pausado && !sesionAbierta && !rapidoAbierto {
                    Button { alternarPausa() } label: {
                        Label("Pausa — toca para seguir",
                              systemImage: "pause.circle.fill")
                            .font(.headline).foregroundStyle(.white)
                            .padding(12)
                            .background(.black.opacity(0.55),
                                        in: Capsule())
                    }
                }
            }
        }
        .onAppear {
            medidor.arrancar()
            // La disposición guardada gobierna el mando en
            // pantalla de este proceso, también con «Mando en
            // pantalla» apagado (sin dibujo y todo toque a la
            // pantalla táctil del juego): el pad fijo del front
            // y su engranaje se esconden y no duplican botones.
            PuenteTactil.gobernar()
            if tienda.ajustes.empezarPausado && !pausado {
                alternarPausa()
            }
        }
        .onDisappear { medidor.parar() }
        .onChange(of: tienda.ajustes.panelEnJuego) { _, encendido in
            if !encendido { panelAbierto = false }
        }
        .alert("En el juego", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .confirmationDialog(
            "¿Parar el juego? Se pierde lo no guardado y la app se cierra: un juego por proceso, como en el original.",
            isPresented: $confirmarParar, titleVisibility: .visible) {
            Button("Seguir jugando", role: .cancel) {}
            Button("Parar", role: .destructive) {
                // Salida limpia del host; no vuelve si hay juego.
                let resultado = PuenteMotor.parar()
                aviso = resultado.mensaje
            }
        }
    }

    private func alternarPausa() {
        if pausado {
            PuenteMotor.reanudar()
            TiempoJugado.compartido.reanudar()
        } else {
            PuenteMotor.pausar()
            // El tiempo en pausa no cuenta como jugado.
            TiempoJugado.compartido.pausar()
        }
        pausado.toggle()
    }

    private var botonesBorde: some View {
        HStack {
            Button { sesionAbierta.toggle(); rapidoAbierto = false } label: {
                Image(systemName: "sidebar.leading")
                    .padding(10).background(.black.opacity(0.5), in: Circle())
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Menú de sesión")
            Spacer()
            VStack(spacing: 10) {
                Button { rapidoAbierto.toggle(); sesionAbierta = false } label: {
                    Image(systemName: "sidebar.trailing")
                        .padding(10).background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(.white)
                }
                .accessibilityLabel("Menú rápido")
                // Sin «Panel en el juego» el botón no abría nada
                // y en el juego real además escondía el mando
                // táctil (activo = !panelAbierto).
                if juego?.ajustes.panelCompanion == true,
                   tienda.ajustes.panelEnJuego {
                    Button { panelAbierto.toggle() } label: {
                        Image(systemName: "rectangle.on.rectangle")
                            .padding(10).background(.black.opacity(0.5), in: Circle())
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Pantalla compañera")
                }
            }
        }
        .padding(.horizontal, 10)
    }

    private func menuSesion(_ tamano: CGSize) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                if let juego {
                    HStack(spacing: 12) {
                        CaratulaJuego(juego: juego)
                            .frame(width: 54, height: 54)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(juego.catalogo.nombre).font(.headline)
                            Text("\(juego.textoVersion) · \(ArranqueJuego.estadoTexto)")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(medidor.fps.map {
                                "\(Int($0.rounded())) fps" } ?? "— fps")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                botonSesion("Volver al juego", "play.fill") {
                    sesionAbierta = false
                    if pausado { alternarPausa() }
                }
                botonSesion(pausado ? "Seguir jugando" : "Pausar el juego",
                            pausado ? "play.circle" : "pause.circle") {
                    alternarPausa()
                }
                botonSesion("Menú rápido", "slider.horizontal.3") {
                    sesionAbierta = false; rapidoAbierto = true
                }
                if let juego {
                    ShareLink(item: registro(juego)) {
                        Label("Compartir registro",
                              systemImage: "square.and.arrow.up")
                    }
                }
                Spacer()
                Button(role: .destructive) { confirmarParar = true } label: {
                    Label("Parar el juego", systemImage: "stop.circle")
                }
                Text("Pausa real: foco fuera, audio/gráficos suspendidos, reloj e hilos del juego parados, como el panel del original. Parar es la salida limpia del motor y cierra la app.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(width: min(CGFloat(320), tamano.width * CGFloat(0.82)))
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(tema.tarjeta)
            Spacer(minLength: 0)
        }
        .background(Color.black.opacity(0.35))
    }

    private func botonSesion(_ titulo: String, _ icono: String,
                             accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(titulo, systemImage: icono)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .foregroundStyle(tema.texto)
    }

    private func registro(_ juego: JuegoBiblioteca) -> String {
        let registroMotor = PuenteMotor.registro()
        return """
        Peanuts Native iOS 0.2.3
        Juego: \(juego.catalogo.nombre) (\(juego.catalogo.titleID))
        Estado: \(ArranqueJuego.estadoTexto)

        Registro del motor:
        \(registroMotor.isEmpty ? "Sin registro del motor." : registroMotor)
        """
    }

    private func menuRapido(_ tamano: CGSize) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            MenuRapidoView(juegoID: juegoID,
                           abrirCompanion: { panelAbierto = true },
                           enMarcha: true)
                .frame(width: min(CGFloat(340), tamano.width * CGFloat(0.86)))
                .frame(maxHeight: .infinity)
                .background(tema.tarjeta)
        }
        .background(Color.black.opacity(0.35))
    }
}


/// Panel companion sobre el juego en marcha: frame del runtime con
/// toque en píxeles del panel; sin paquete cargado, el estado exacto
/// y las estadísticas, como el original sin companion.
struct PanelCompanionRealView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    var cerrar: () -> Void
    @State private var frame: UIImage?

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Pantalla compañera", systemImage: "rectangle.on.rectangle")
                        .font(.headline)
                    Spacer()
                    Button { cerrar() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .accessibilityLabel(
                                "Cerrar panel de pantalla compañera")
                    }
                }
                if let frame {
                    GeometryReader { geo in
                        Image(uiImage: frame).resizable().scaledToFit()
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { gesto in
                                    tocar(gesto.location, en: geo.size,
                                          frame: frame, abajo: true)
                                }
                                .onEnded { gesto in
                                    tocar(gesto.location, en: geo.size,
                                          frame: frame, abajo: false)
                                })
                    }
                    .aspectRatio(frame.size.width
                                 / max(frame.size.height, 1),
                                 contentMode: .fit)
                }
                Text(CompanionRuntime.textoEstadoRuntime())
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            // El tamaño del panel de este juego manda también
            // sobre el juego real, no solo en la vista previa.
            .frame(maxWidth: .infinity,
                   minHeight: UIScreen.main.bounds.height
                       * CGFloat(juego?.ajustes.panelTamano ?? 0.38),
                   alignment: .topLeading)
            .background(tema.tarjeta.opacity(
                juego?.ajustes.panelTransparencia ?? 0.92))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
        .task {
            CompanionRuntime.presente(true)
            while !Task.isCancelled {
                guard UIApplication.shared.applicationState == .active
                else {
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                if let nuevo = CompanionRuntime.frame() { frame = nuevo }
                if CompanionRuntime.hapticoPendiente() != nil {
                    UIImpactFeedbackGenerator(style: .light)
                        .impactOccurred()
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onDisappear { CompanionRuntime.presente(false) }
    }

    private func tocar(_ punto: CGPoint, en tamano: CGSize,
                       frame: UIImage, abajo: Bool) {
        guard tamano.width > 0, tamano.height > 0 else { return }
        CompanionRuntime.panel(ancho: Int(frame.size.width),
                               alto: Int(frame.size.height))
        CompanionRuntime.toque(
            x: Float(punto.x / tamano.width * frame.size.width),
            y: Float(punto.y / tamano.height * frame.size.height),
            abajo: abajo)
    }
}

/// Menú rápido con raíl de pestañas del original, en el orden de
/// PestanasEnJuego.orden: Peanuts, Rendimiento, Pantalla,
/// [Trucos], [Mods], [amiibo], [Jugadores], Controles y Ajustes
/// del menú (General). Trucos/Mods solo si hay algo que mostrar
/// (y Mods sin que «Pestaña de mods» lo esconda), amiibo solo en
/// juegos que lo usan y Jugadores con sala local en curso o
/// juego enlazado.
struct MenuRapidoView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    var abrirCompanion: () -> Void = {}
    /// true sobre la ventana real: los cambios que el motor
    /// relee se aplican en vivo (PuenteMotor.aplicarEnVivo) y
    /// Rendimiento muestra los contadores reales. En la vista
    /// previa todo queda guardado para el arranque, sin fingir.
    var enMarcha = false
    @State private var pestana = "Peanuts"
    @State private var notaTrucos: String?
    @State private var notaMods: String?
    @State private var notaJugadores: String?
    @StateObject private var medidor = MedidorFotogramas()

    private var pestanas: [String] {
        let hayTrucos = tienda.superficie.trucos.contains {
            $0.juegoID == juegoID
        }
        let hayMods = tienda.ajustes.pestanaMods
            && tienda.superficie.mods.contains { $0.juegoID == juegoID }
        // «unirse» guardado de una sesión anterior no basta:
        // la unión armada caduca a los 2 minutos y es por
        // título; sin vigencia no hay pestaña Jugadores.
        let hayJugadores = tienda.superficie.local.salaPreparada
            || (tienda.superficie.local.rol == "unirse"
                && LocalRed.hayUnionArmada(
                    titleID: juegoID,
                    endpointTexto:
                        tienda.superficie.local.endpointUnion))
            || LocalRed.salaDelMotor() != nil
            || (tienda.biblioteca.first { $0.id == juegoID }?
                .ajustes.linkPlay ?? false)
        return PestanasEnJuego.orden(
            trucos: hayTrucos, mods: hayMods,
            amiibo: AmiiboBase.usaAmiibo(titleID: juegoID),
            jugadores: hayJugadores)
    }
    private static let iconos = [
        "Peanuts": "globe",
        "Rendimiento": "gauge.with.dots.needle.33percent",
        "Pantalla": "display",
        "Trucos": "wand.and.stars",
        "Mods": "puzzlepiece.extension",
        "amiibo": "figure.stand",
        "Jugadores": "person.2",
        "Controles": "gamecontroller",
        "Ajustes del menú": "slider.horizontal.3",
    ]

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 4) {
                ForEach(pestanas, id: \.self) { nombre in
                    Button {
                        pestana = nombre
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: Self.iconos[nombre] ?? "circle")
                            Text(nombre).font(.system(size: 8))
                                .multilineTextAlignment(.center)
                        }
                        .frame(width: 62, height: 52)
                        .foregroundStyle(pestana == nombre
                                         ? Color.accentColor : .secondary)
                        .background(pestana == nombre
                                    ? Color.accentColor.opacity(0.15)
                                    : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Spacer()
            }
            .padding(.vertical, 10)
            Divider()
            Form { contenido }.temaFormulario()
        }
        .onAppear {
            if enMarcha { medidor.arrancar() }
            // Abre en la última pestaña mostrada, como el
            // original; si ya no existe (sin trucos/mods…),
            // Peanuts.
            pestana = pestanas.contains(
                tienda.ajustes.ultimaPestanaEnJuego)
                ? tienda.ajustes.ultimaPestanaEnJuego : "Peanuts"
        }
        .onChange(of: pestana) { _, nueva in
            tienda.ajustes.ultimaPestanaEnJuego = nueva
        }
        .onChange(of: pestanas) { _, nuevas in
            if !nuevas.contains(pestana) { pestana = "Peanuts" }
        }
        .onDisappear { medidor.parar() }
        .onChange(of: tienda.biblioteca.first { $0.id == juegoID }?.ajustes) {
            antes, despues in
            guard enMarcha, let antes, let despues else { return }
            aplicarEnVivo(antes: antes, despues: despues)
        }
        .onChange(of: tienda.ajustes) { antes, despues in
            guard enMarcha else { return }
            if antes.tamanoPantalla != despues.tamanoPantalla
                || antes.posicionPantalla != despues.posicionPantalla {
                let personalizado = despues.tamanoPantalla < 1
                    || despues.posicionPantalla != "Centro"
                PuenteMotor.aplicarEnVivo(
                    clave: "DM_VIEWPORT_CUSTOM",
                    valor: personalizado ? "1" : "0")
                PuenteMotor.aplicarEnVivo(
                    clave: "DM_VIEWPORT_SCALE",
                    valor: String(format: "%.2f",
                                  max(0.6, despues.tamanoPantalla)))
                PuenteMotor.aplicarEnVivo(
                    clave: "DM_VIEWPORT_Y",
                    valor: despues.posicionPantalla == "Arriba" ? "-1"
                        : despues.posicionPantalla == "Abajo" ? "1" : "0")
            }
            if antes.overlay != despues.overlay {
                PuenteMotor.aplicarEnVivo(
                    clave: "DM_OVERLAY",
                    valor: despues.overlay == "Apagado" ? "0" : "1")
            }
        }
    }

    /// Lo que el motor relee con el juego en marcha, al instante;
    /// el resto de campos se guarda y manda en el próximo
    /// arranque (la pantalla lo dice en cada sección).
    private func aplicarEnVivo(antes: AjustesJuego,
                               despues: AjustesJuego) {
        if antes.limiteFps != despues.limiteFps {
            let limite = despues.limiteFps ?? tienda.ajustes.limiteFpsGlobal
            PuenteMotor.aplicarEnVivo(clave: "DM_FPS_LIMIT",
                                      valor: "\(limite)")
        }
        if antes.mantener60 != despues.mantener60 {
            PuenteMotor.aplicarEnVivo(clave: "DM_FPS_HOLD60",
                                      valor: despues.mantener60 ? "1" : "0")
        }
        if antes.velocidadCompleta != despues.velocidadCompleta {
            PuenteMotor.aplicarEnVivo(
                clave: "DM_FPS_DECOUPLE",
                valor: despues.velocidadCompleta ? "1" : "0")
        }
        if antes.modoConsola != despues.modoConsola,
           let modo = despues.modoConsola {
            PuenteMotor.aplicarEnVivo(
                clave: "DM_OPMODE",
                valor: modo == .sobremesa ? "1" : "0")
        }
        if antes.vibracion != despues.vibracion {
            PuenteMotor.aplicarEnVivo(clave: "DM_RUMBLE",
                                      valor: despues.vibracion ? "1" : "0")
        }
        if antes.sensibilidadMovimiento != despues.sensibilidadMovimiento {
            PuenteMotor.aplicarEnVivo(
                clave: "DM_MOTION_SENS",
                valor: String(format: "%.2f",
                              despues.sensibilidadMovimiento))
        }
    }

    @ViewBuilder private var contenido: some View {
        switch pestana {
        case "Rendimiento": rendimiento
        case "Pantalla": pantalla
        case "Trucos": trucos
        case "Mods": mods
        case "amiibo": amiibo
        case "Jugadores": jugadores
        case "Controles": controles
        case "Ajustes del menú": ajustesMenu
        default: peanuts
        }
    }

    @ViewBuilder private var rendimiento: some View {
        Section("Rendimiento") {
            if enMarcha {
                LabeledContent("fps", value: medidor.fps.map {
                    "\(Int($0.rounded()))" } ?? "—")
                LabeledContent("Tiempo por fotograma",
                               value: medidor.frametimeMs.map {
                    String(format: "%.1f ms",
                           locale: Locale(identifier: "es_ES"), $0)
                } ?? "—")
                LabeledContent("1 % más bajo", value: medidor.bajo1.map {
                    "\(Int($0.rounded()))" } ?? "—")
                LabeledContent("Estado térmico",
                               value: textoTermicoOverlay())
                Text("Contadores reales del present de Metal; iOS no da grados del SoC ni carga de GPU, y no se inventan.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                LabeledContent("fps", value: "—")
                LabeledContent("Tiempo por fotograma", value: "—")
                Text("Vista previa sin motor: no hay cifras que mostrar; no se inventan.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
            Section("Velocidad e imagen") {
                Picker("Límite de fps", selection: Binding<Int>(
                    get: { ajustes.wrappedValue.limiteFps
                        ?? tienda.ajustes.limiteFpsGlobal },
                    set: { ajustes.wrappedValue.limiteFps = $0 })) {
                    Text("El del juego").tag(0)
                    Text("15").tag(15)
                    Text("20").tag(20)
                    Text("30").tag(30)
                    Text("40").tag(40)
                    Text("45").tag(45)
                    Text("60").tag(60)
                    Text("90 (experimental)").tag(90)
                    Text("120 (experimental)").tag(120)
                }
                Toggle("Mantener 60 fps", isOn: ajustes.mantener60)
                Toggle("Velocidad completa", isOn: ajustes.velocidadCompleta)
                Picker("Modo consola", selection: Binding<AjustesJuego.ModoConsola>(
                    get: { ajustes.wrappedValue.modoConsola
                        ?? tienda.ajustes.modoConsolaGlobal },
                    set: { ajustes.wrappedValue.modoConsola = $0 })) {
                    ForEach(AjustesJuego.ModoConsola.allCases, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                Picker("Escala", selection: Binding<Double>(
                    get: { ajustes.wrappedValue.escalaResolucion
                        ?? tienda.ajustes.escalaResolucionGlobal },
                    set: { ajustes.wrappedValue.escalaResolucion = $0 })) {
                    ForEach(EscalaResolucion.pasos, id: \.self) { paso in
                        Text(paso == 1.0 ? "1x (el del juego)"
                             : EscalaResolucion.texto(paso)).tag(paso)
                    }
                }
                Picker("Reescalador", selection: Binding<Reescalador>(
                    get: { ajustes.wrappedValue.reescalador
                        ?? tienda.ajustes.reescaladorGlobal },
                    set: { ajustes.wrappedValue.reescalador = $0 })) {
                    ForEach(Reescalador.allCases, id: \.self) {
                        Text($0.rawValue).tag($0)
                    }
                }
                Picker("Nitidez", selection: ajustes.nitidez) {
                    ForEach(Array(Nitidez.pasos.enumerated()),
                            id: \.offset) { _, paso in
                        Text(paso.nombre).tag(paso.valor)
                    }
                }
                // Por rango, como el original, no un interruptor.
                Picker("Resolución dinámica", selection: Binding<Int>(
                    get: { ajustes.wrappedValue.resolucionDinamicaIndice
                        ?? tienda.ajustes.resolucionDinamicaIndiceGlobal },
                    set: { ajustes.wrappedValue.resolucionDinamicaIndice = $0 })) {
                    ForEach(Array(ResolucionDinamica.minimos.enumerated()),
                            id: \.offset) { indice, _ in
                        Text(ResolucionDinamica.texto(indice)).tag(indice)
                    }
                }
                Toggle("Generación de fotogramas",
                       isOn: ajustes.generacionFotogramas)
                Toggle("Ahorro de RAM", isOn: ajustes.ahorroRAM)
                Toggle("Usar núcleos rápidos", isOn: ajustes.nucleosRapidos)
                Text(enMarcha
                     ? "En vivo: límite de fps (90/120 necesitan reiniciar para el ritmo de pantalla), mantener 60, velocidad completa y modo consola. Escala, reescalador, resolución dinámica y generación de fotogramas mandan en el próximo arranque. Escala mayor de 1× y vecino más cercano no tienen lector en iOS; ahorro de RAM tampoco (sin lector en iOS) y los núcleos rápidos ya van por la prioridad del motor."
                     : "Al jugar: límite de fps, mantener 60, velocidad completa y modo consola aplican en vivo; escala (solo bajar de 1×), reescalador MetalFX, resolución dinámica y generación de fotogramas se escriben en el env de arranque. Escala mayor de 1×, vecino más cercano y ahorro de RAM no tienen lector en iOS.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var pantalla: some View {
        Section("Superposición") {
            Picker("Superposición", selection: $tienda.ajustes.overlay) {
                ForEach(["Apagado", "Mínimo", "Normal", "Completo", "Personalizado"],
                        id: \.self) { Text($0).tag($0) }
            }
            Toggle("Mostrar fps", isOn: $tienda.ajustes.mostrarFps)
            Text("Píldora sobre el juego real: Mínimo fps; Normal añade estado térmico; Completo añade gráfico, 1 % más bajo, batería y RAM (el tiempo por fotograma va en Rendimiento, no en la píldora). «Mostrar fps» apaga solo la línea de fps. Personalizado aún no tiene interruptores por línea: muestra lo de Completo. DM_OVERLAY=0 en el catálogo la esconde. iOS no da grados del procesador ni carga de GPU.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Imagen") {
            Picker("Forma", selection: $tienda.ajustes.formaPantalla) {
                ForEach(["Ajustar", "Estirar"], id: \.self) {
                    Text($0).tag($0)
                }
                // Rellenar solo existe en juegos con plan de
                // aspecto: no se ofrece, como en Ajustes.
                if tienda.ajustes.formaPantalla == "Rellenar" {
                    Text("Rellenar (guardado, sin efecto en iOS)")
                        .tag("Rellenar")
                }
            }
            HStack {
                Text("Tamaño")
                Slider(value: $tienda.ajustes.tamanoPantalla, in: 0.5...1.0, step: 0.05)
                Text("\(Int(tienda.ajustes.tamanoPantalla * 100))%")
                    .monospacedDigit()
            }
            Picker("Posición", selection: $tienda.ajustes.posicionPantalla) {
                ForEach(["Centro", "Arriba", "Abajo"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Picker("Filtro CRT", selection: $tienda.ajustes.filtroCRTModo) {
                ForEach(Array(FiltroCRT.modos.enumerated()),
                        id: \.offset) { indice, nombre in
                    Text(nombre).tag(indice)
                }
            }
            Text("Tamaño y posición aplican en vivo (viewport del front, escala 0,6–1). Forma Estirar/Rellenar y filtro CRT son del present Vulkan de Android (DM_VK_CRT): en iOS no tienen lector y no cambian la imagen.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Abrir panel companion") { abrirCompanion() }
        }
    }

    /// Trucos: al tocar se sincroniza el archivo fusionado
    /// siempre, y con el juego en marcha se intenta el puente
    /// real nxhost_cheat_set; solo si el motor devuelve 1 se
    /// dice «en vivo», si no, «desde el próximo arranque».
    @ViewBuilder private var trucos: some View {
        Section("Trucos") {
            if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                Toggle("Trucos activados", isOn: ajustes.trucosActivados)
                    .onChange(of: ajustes.wrappedValue.trucosActivados) {
                        _, _ in
                        notaTrucos = ModsYTrucosAplicados
                            .sincronizarTrucos(tienda: tienda,
                                               juegoID: juegoID)
                    }
            }
            let lista = tienda.superficie.trucos.filter { $0.juegoID == juegoID }
            if lista.isEmpty {
                Text("Sin trucos importados para este juego.")
                    .foregroundStyle(.secondary)
            }
            ForEach(lista) { truco in
                if ModsYTrucosAplicados.esMaster(truco) {
                    HStack {
                        Text(truco.nombre)
                        Spacer()
                        Text("Principal").font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: "lock.fill")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Toggle(truco.nombre, isOn: Binding<Bool>(
                        get: { tienda.superficie.trucos
                            .first { $0.id == truco.id }?.activado ?? false },
                        set: { nuevo in
                            tocarTruco(truco, activado: nuevo)
                        }))
                }
            }
            if lista.contains(where: {
                !ModsYTrucosAplicados.esMaster($0)
            }) {
                Button("Apagar todos") {
                    for truco in lista
                    where !ModsYTrucosAplicados.esMaster(truco)
                        && truco.activado {
                        tocarTruco(truco, activado: false,
                                   sincronizarAlFinal: false)
                    }
                    notaTrucos = ModsYTrucosAplicados.sincronizarTrucos(
                        tienda: tienda, juegoID: juegoID)
                }
            }
            if let notaTrucos {
                Text(notaTrucos)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(enMarcha
                 ? "Al tocar, el archivo de trucos se sincroniza y se "
                   + "intenta aplicar en vivo por el puente del motor "
                   + "(nxhost_cheat_set); si el motor no tiene ese "
                   + "truco cargado, manda desde el próximo arranque. "
                   + "Los principales van siempre con «Trucos activados»."
                 : "Vista previa: al tocar, el archivo de trucos se "
                   + "sincroniza y manda desde el próximo arranque; "
                   + "aquí no hay motor al que aplicarlos en vivo.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func tocarTruco(_ truco: TrucoJuego, activado: Bool,
                            sincronizarAlFinal: Bool = true) {
        if let i = tienda.superficie.trucos
            .firstIndex(where: { $0.id == truco.id }) {
            tienda.superficie.trucos[i].activado = activado
        }
        var nota: String?
        if enMarcha {
            let codigo = ModsYTrucosAplicados.aplicarTrucoEnVivo(
                nombre: truco.nombre, activado: activado)
            nota = codigo == 1
                ? "«\(truco.nombre)» \(activado ? "activado" : "apagado") "
                  + "en vivo por el puente del motor."
                : "«\(truco.nombre)» guardado; el motor no lo aplicó "
                  + "en vivo (código \(codigo)), así que manda desde "
                  + "el próximo arranque."
        }
        if sincronizarAlFinal {
            let estado = ModsYTrucosAplicados.sincronizarTrucos(
                tienda: tienda, juegoID: juegoID)
            notaTrucos = nota.map { $0 + " " + estado } ?? estado
        } else if let nota {
            notaTrucos = nota
        }
    }

    /// Mods en el juego: el overlay se lee al montar el romfs,
    /// así que tocar aquí escenifica y emite para el próximo
    /// arranque; no cambia el juego en marcha y se dice.
    @ViewBuilder private var mods: some View {
        Section("Mods") {
            let lista = tienda.superficie.mods.filter { $0.juegoID == juegoID }
            if lista.isEmpty {
                Text("Sin mods para este juego.").foregroundStyle(.secondary)
            }
            ForEach(lista) { mod in
                Toggle("\(mod.nombre) (\(mod.tipo))", isOn: Binding<Bool>(
                    get: { tienda.superficie.mods
                        .first { $0.id == mod.id }?.activado ?? false },
                    set: { nuevo in
                        if let i = tienda.superficie.mods
                            .firstIndex(where: { $0.id == mod.id }) {
                            tienda.superficie.mods[i].activado = nuevo
                        }
                        notaMods = ModsYTrucosAplicados.sincronizarMods(
                            tienda: tienda, juegoID: juegoID)
                    }))
            }
            if let notaMods {
                Text(notaMods)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("El orden y los interruptores mandan desde el "
                 + "próximo arranque (la superposición se lee al montar el "
                 + "romfs); el juego en marcha no cambia. El código "
                 + "exefs necesita construcción con mods.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var jugadores: some View {
        Section("Jugadores") {
            let sala = LocalRed.salaDelMotor()
            if let sala, !sala.nodos.isEmpty {
                ForEach(sala.nodos) { nodo in
                    HStack {
                        Label(nodo.nombre.isEmpty
                              ? "Jugador \(nodo.indice)" : nodo.nombre,
                              systemImage: nodo.indice == 0
                                  ? "crown" : "person")
                        Spacer()
                        if nodo.indice == sala.propio {
                            Text("Este dispositivo").font(.caption)
                                .foregroundStyle(.secondary)
                        } else if sala.rol == "host" {
                            Button("Expulsar", role: .destructive) {
                                expulsarJugador(nodo)
                            }
                            .font(.caption)
                        }
                    }
                }
                Text("Sala \(sala.fase == "open" ? "abierta" : sala.fase == "closed" ? "cerrada" : "en curso"): "
                     + "\(sala.cuenta) de \(sala.maximo). Expulsar es del "
                     + "anfitrión, como el original.")
                    .font(.caption).foregroundStyle(.secondary)
                if let notaJugadores {
                    Text(notaJugadores)
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if tienda.superficie.local.salaPreparada {
                Label("\(tienda.superficie.usuarioActivo(paraJuego: juegoID)?.nombre ?? "Jugador 1") (anfitrión)",
                      systemImage: "crown")
                Text("Sala «\(tienda.superficie.local.nombreSala)» anunciada "
                     + "en tu Wi-Fi. La sala del juego se abre desde su "
                     + "juego local inalámbrico, como en una consola.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Listo para juego local: crea o únete a una sala en "
                     + "Peanuts Local, o desde el propio juego.")
                    .foregroundStyle(.secondary)
            }
            NavigationLink("Peanuts Local") { LocalView(juegoID: juegoID) }
        }
    }

    private func expulsarJugador(_ nodo: LocalRed.Nodo) {
        let codigo = LocalRed.expulsar(nodo: nodo.indice)
        let nombre = nodo.nombre.isEmpty
            ? "Jugador \(nodo.indice)" : nodo.nombre
        switch codigo {
        case 0:
            notaJugadores = "\(nombre) expulsado de la sala. Puede "
                + "volver a unirse."
        case -1:
            notaJugadores = "No se pudo expulsar a \(nombre): el "
                + "módulo local del motor no está en este arranque."
        default:
            notaJugadores = "No se pudo expulsar a \(nombre): el "
                + "motor devolvió el error \(codigo)."
        }
    }

    @ViewBuilder private var controles: some View {
        Section("Controles") {
            if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                LabeledContent("Jugador 1",
                               value: tienda.superficie
                                   .usuarioActivo(paraJuego: juegoID)?.nombre
                                   ?? "Jugador 1")
                Toggle("Vibración", isOn: ajustes.vibracion)
                Picker("Sensibilidad de movimiento",
                       selection: ajustes.sensibilidadMovimiento) {
                    ForEach(SensibilidadMovimiento.pasos, id: \.self) {
                        Text(SensibilidadMovimiento.texto($0)).tag($0)
                    }
                }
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
            }
            NavigationLink("Editar disposición táctil") {
                EditorTactilView(juegoID: juegoID)
            }
            Text("Vibración y sensibilidad de movimiento aplican en vivo. El mando en pantalla es la disposición guardada del editor, aplicada sobre el juego real e inyectando en el motor; apagado, no se dibuja y todo toque va a la pantalla táctil del juego. La opacidad de aquí multiplica la de la disposición. Con un mando físico conectado el mando en pantalla se esconde y vuelve al desconectarlo. Asignación de botones del mando físico: con el mando conectado, botón a botón como el original.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var peanuts: some View {
        Section("Peanuts Local") {
            NavigationLink("Crear o unirse a una sala") {
                LocalView(juegoID: juegoID)
            }
            Text("Misma Wi-Fi, desde el propio juego, como el original.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Peanuts Online") {
            LabeledContent("Estado", value: "Apagado")
            Text("Apagado también en Android: Nextendo cerró sus servidores.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var amiibo: some View {
        Section("amiibo") {
            if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                Picker("amiibo en este juego",
                       selection: ajustes.amiiboEleccion) {
                    Text("Como el global (\(tienda.ajustes.amiiboGlobal ? "activado" : "apagado"))")
                        .tag(Bool?.none)
                    Text("Activado en este juego").tag(Bool?.some(true))
                    Text("Apagado en este juego").tag(Bool?.some(false))
                }
                Text("La elección manda sobre el global y entra en el "
                     + "próximo arranque del juego (PN_AMIIBO).")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("amiibo virtual",
                               value: ajustes.wrappedValue.amiiboVirtual ?? "Ninguno")
            }
            NavigationLink("Colección amiibo") {
                AmiiboColeccionView(juegoID: juegoID)
            }
            if let estado = AmiiboBase.estado() {
                LabeledContent("Soporte",
                               value: !estado.activado
                                   ? "apagado para este juego"
                                   : estado.buscando
                                       ? "el juego está buscando un amiibo"
                                       : estado.enSoporte.isEmpty
                                           ? "vacío" : "con un amiibo")
                if estado.activado,
                   let asignado = tienda.superficie.amiiboPorJuego[juegoID],
                   let amiibo = tienda.superficie.amiibos
                       .first(where: { $0.id == asignado }) {
                    Button("Colocar «\(amiibo.nombre)» en el soporte") {
                        colocarAmiibo(amiibo)
                    }
                    Button("Quitar del soporte") { AmiiboBase.quitar() }
                }
            } else {
                Text("El soporte amiibo del motor no está en esta "
                     + "compilación.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Cuando el juego busca un amiibo, esta tarjeta lo coloca "
                 + "por software, sin NFC fingido.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func colocarAmiibo(_ amiibo: AmiiboVirtual) {
        let usuario = tienda.superficie.usuarioActivo(paraJuego: juegoID)
        let mii = usuario?.miiID.flatMap { id in
            tienda.superficie.miis.first { $0.id == id }
        }
        let miiHex = MiiCharInfo.hex(MiiCharInfo.charInfo(
            de: mii ?? Mii(nombre: usuario?.nombre ?? "Jugador 1")))
        guard let descripcion = AmiiboBase.descripcion(
            amiibo: amiibo, titleID: juegoID, miiHex: miiHex)
        else { return }
        _ = AmiiboBase.colocar(descripcion)
    }

    @ViewBuilder private var ajustesMenu: some View {
        Section("Ajustes del menú") {
            Toggle("Panel en el juego", isOn: $tienda.ajustes.panelEnJuego)
            Toggle("Pestaña de mods", isOn: $tienda.ajustes.pestanaMods)
            Picker("Botón de menú rápido", selection: $tienda.ajustes.botonMenuRapido) {
                ForEach(["Inicio del mando", "− y + mantenidos",
                         "Ambos (como el original)"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Toggle("Vibración de la app", isOn: $tienda.ajustes.vibracionApp)
            Toggle("Sonidos de menú", isOn: $tienda.ajustes.sonidosMenu)
            Toggle("Movimiento reducido", isOn: $tienda.ajustes.movimientoReducido)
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
            Toggle("Empezar en pausa", isOn: $tienda.ajustes.empezarPausado)
            Text("Disposición: dos menús, sesión a la izquierda y rápido a la "
                 + "derecha, en una sola pantalla. Sin efecto en iOS "
                 + "todavía: botón de menú rápido, sonidos de menú, "
                 + "tamaño y texto del menú y «Un menú a la derecha» se "
                 + "guardan y nada los lee aún.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
