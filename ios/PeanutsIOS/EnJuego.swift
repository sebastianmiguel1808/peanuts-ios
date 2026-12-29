import SwiftUI
import UIKit

/// Área segura real de la ventana. La ventana del juego va a
/// pantalla completa ignorando el área segura (el juego manda),
/// así que el overlay no la recibe de SwiftUI: sin leerla de la
/// ventana, en horizontal la Dynamic Island quedaba sobre el
/// botón de sesión o el de menú rápido (centrados en el borde
/// corto) y en vertical sobre el botón de mostrar/ocultar
/// controles, dejándolos inalcanzables.
enum AreaSeguraVentana {
    static var insets: EdgeInsets {
        let ventana = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
        guard let insets = ventana?.safeAreaInsets else {
            return EdgeInsets()
        }
        return EdgeInsets(top: insets.top, leading: insets.left,
                          bottom: insets.bottom,
                          trailing: insets.right)
    }
}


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
    /// Mediana de la ventana (FrameStats.median): el
    /// objetivo contra el que se pintan las barras.
    @Published private(set) var objetivoMs: Double?
    /// Últimos intervalos (ms) para el gráfico de barras.
    @Published private(set) var intervalos: [Double] = []

    private var enlace: CADisplayLink?
    private var ultimoConteo: UInt64 = 0
    private var ultimoPresent: CFTimeInterval = 0
    private var muestras: [(CFTimeInterval, UInt64)] = []
    private var ventana: [Double] = []
    private var ultimaPublicacion: CFTimeInterval = 0
    private var ultimoAnillo: CFTimeInterval = 0

    func arrancar(escenaActiva: Bool = false) {
        // Fuera de activa no se crea el enlace: el tick
        // tras la suspensión metía el hueco de fondo
        // como intervalo (300 ms de Control Center =
        // frametime de 300 y 1 % bajo hundido) y las
        // muestras cruzaban el fondo. Al volver a
        // activa lo rearranca EnJuegoRealView, que es
        // el dueño; el menú rápido comparte medidor.
        guard enlace == nil,
              escenaActiva
                  || UIApplication.shared
                      .applicationState == .active
        else { return }
        // Al volver a abrir el menú, el estado del display link
        // anterior ya no describe la partida en curso.
        muestras.removeAll(keepingCapacity: true)
        ventana.removeAll(keepingCapacity: true)
        ultimoPresent = 0
        ultimaPublicacion = 0
        ultimoAnillo = 0
        fps = nil
        frametimeMs = nil
        bajo1 = nil
        objetivoMs = nil
        intervalos = []
        ultimoConteo = PuenteMotor.fotogramasPresentados
        let link = CADisplayLink(target: self,
                                 selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        enlace = link
    }

    func parar() {
        enlace?.invalidate()
        enlace = nil
        // Sin cifras rancias en la foto del conmutador
        // ni ventana de antes del fondo al volver.
        muestras.removeAll(keepingCapacity: true)
        ventana.removeAll(keepingCapacity: true)
        ultimoPresent = 0
        fps = nil
        frametimeMs = nil
        bajo1 = nil
        objetivoMs = nil
        intervalos = []
    }

    @objc private func tick(_ link: CADisplayLink) {
        let ahora = link.timestamp
        let conteo = PuenteMotor.fotogramasPresentados
        if conteo < ultimoConteo {
            ultimoConteo = conteo
            ultimoPresent = 0
            muestras.removeAll(keepingCapacity: true)
            ventana.removeAll(keepingCapacity: true)
            fps = nil
            frametimeMs = nil
            bajo1 = nil
            objetivoMs = nil
            intervalos = []
        }
        if conteo > ultimoConteo {
            if ultimoPresent > 0 {
                let delta = Double(conteo - ultimoConteo)
                let intervalo = (ahora - ultimoPresent) * 1000 / delta
                // Intervalos de más de 1 s son pausa/carga: el
                // original los descarta del gráfico (pn_ft_push).
                if intervalo < 1000 {
                    // Tope en Double ANTES de convertir: un salto
                    // enorme del contador pasaba el filtro de
                    // intervalo y Int(delta) crasheaba.
                    for _ in 0..<Int(min(delta, 8)) {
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
            let nuevoFps = Double(conteo - primera.1)
                / (ahora - primera.0)
            // Un salto del contador no debe pintar un fps
            // imposible (ni Int(inf) al formatearlo).
            fps = nuevoFps.isFinite && nuevoFps <= 1000
                ? nuevoFps : nil
        } else if ultimoPresent > 0, ahora - ultimoPresent > 1.5 {
            // Pausa o carga sin presents: «—», como el original
            // (Session.java: pausado no da cifras del momento).
            fps = nil
            frametimeMs = nil
            bajo1 = nil
            objetivoMs = nil
            intervalos = []
            return
        }
        frametimeMs = ventana.last
        if ventana.count >= 10 {
            let ordenados = ventana.sorted()
            let n = ordenados.count
            objetivoMs = n % 2 == 1 ? ordenados[n / 2]
                : (ordenados[n / 2 - 1] + ordenados[n / 2]) / 2
            // Índice de FrameStats: ceil(0,99n)-1 entero.
            // Int(n*0,99) con n=100/200/… daba el peor
            // fotograma y un solo tirón hundía el 1 %
            // bajo (10 en vez de 59,9) (r60).
            let indice = (99 * n + 99) / 100 - 1
            let peor = ordenados[indice]
            // Sin cota inferior un intervalo diminuto del
            // anillo (o un salto enorme del contador) daba
            // un 1 % astronómico/infinito e Int(rounded())
            // crasheaba al pintarlo: mismo tope que fps.
            let calculado = peor > 0 ? 1000 / peor : 0
            bajo1 = calculado.isFinite && calculado <= 1000
                ? calculado : nil
        } else {
            bajo1 = nil
            objetivoMs = nil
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

/// Tamaño/texto del menú en el juego (PanelLook del
/// original): ancho 340/420/520 con tope de la parte de
/// pantalla 0,45/0,55/0,7 (en vertical manda el ajuste a
/// la ventana) y texto un paso por debajo/encima del del
/// sistema. Nadie los leía: los menús medían siempre
/// 320/340 y el texto era el del sistema (r72).
func anchoMenuEnJuego(_ tamanoMenu: String,
                      en tamano: CGSize) -> CGFloat {
    let (tope, parte): (CGFloat, CGFloat) =
        tamanoMenu == "Pequeño" ? (340, 0.45)
        : tamanoMenu == "Grande" ? (520, 0.7) : (420, 0.55)
    return min(tope,
               max(tamano.width, tamano.height) * parte,
               tamano.width * 0.86)
}

func textoMenuEnJuego(_ textoMenu: String,
                      sistema: DynamicTypeSize)
    -> DynamicTypeSize {
    let pasos = DynamicTypeSize.allCases
    guard let i = pasos.firstIndex(of: sistema) else {
        return sistema
    }
    let j = textoMenu == "Pequeño" ? i - 1
        : textoMenu == "Grande" ? i + 1 : i
    return pasos[min(max(j, 0), pasos.count - 1)]
}

/// Píldora del overlay, presets del original (HudSettings):
/// Mínimo = fps; Normal = fps + térmico; Completo = fps,
/// gráfico, 1% low, frametime, térmico, batería y RAM.
/// Personalizado enseña las líneas elegidas en Ajustes
/// (r72). GPU,
/// reloj de CPU y driver no tienen fuente en iOS y no se fingen.
/// Sin datos (vista previa o antes del primer present): «—».
/// Monitorización de batería con cuentas:
/// isBatteryMonitoringEnabled es global del proceso y
/// hay dos píldoras (vista previa y juego real); si
/// coexistieran, el onDisappear de una apagaba la de
/// la otra y su bucle de 30 s no la reencendía hasta
/// cambiar el preset (r37 nombrado). Solo se apaga
/// cuando la última que la encendió se va.
private enum MonitorBateria {
    private static var cuentas = 0
    static func encender() {
        cuentas += 1
        UIDevice.current.isBatteryMonitoringEnabled = true
    }
    static func apagar() {
        cuentas = max(0, cuentas - 1)
        if cuentas == 0 {
            UIDevice.current.isBatteryMonitoringEnabled = false
        }
    }
}

struct PildoraOverlay: View {
    let preset: String
    let mostrarFps: Bool
    var fps: Double?
    var frametimeMs: Double?
    var bajo1: Double?
    var objetivoMs: Double?
    var intervalos: [Double] = []
    var generacionFotogramas = false
    /// Líneas del Personalizado (AjustesApp.overlay*).
    var lineasPersonalizadas: [Bool] = [true, true, true,
                                        true, true]
    @State private var bateriaTexto: String?
    @State private var bateriaNivel: Double?
    @State private var bateriaEncendida = false

    var body: some View {
        // «Mostrar fps» apaga solo la línea de fps, no la
        // píldora entera; en Mínimo sin fps no queda nada y no
        // se dibuja una píldora vacía. La píldora del original
        // (HudSettings.PILL_*) no lleva frametime ni FG: eso va
        // en la tabla de Rendimiento.
        Group {
        if preset != "Apagado" && hayAlgo {
            // Completo son seis datos en fila: en vertical,
            // pantalla pequeña o Dynamic Type enorme la
            // píldora salía por los dos lados y se cortaba;
            // si no cabe en fila, va en columna.
            ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if mostrarFps {
                    Label(fps.map { "\(Int($0.rounded())) fps" }
                            ?? "— fps",
                          systemImage: "gauge.with.dots.needle.33percent")
                }
                if muestraGrafico && intervalos.count >= 4 {
                    barras
                }
                if muestraBajo1 {
                    Text("1 % bajo " + (bajo1.map {
                        "\(Int($0.rounded()))" } ?? "—"))
                }
                if muestraTermico {
                    Label(textoTermicoOverlay(),
                          systemImage: "thermometer.medium")
                }
                if muestraBateria, let bateria = bateriaTexto {
                    Label(bateria, systemImage: iconoBateria)
                }
                if muestraRAM, let ram = ramTexto {
                    Text("RAM \(ram)")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.55), in: Capsule())
            .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 4) {
                if mostrarFps {
                    Label(fps.map { "\(Int($0.rounded())) fps" }
                            ?? "— fps",
                          systemImage: "gauge.with.dots.needle.33percent")
                }
                if muestraGrafico && intervalos.count >= 4 {
                    barras
                }
                if muestraBajo1 {
                    Text("1 % bajo " + (bajo1.map {
                        "\(Int($0.rounded()))" } ?? "—"))
                }
                if muestraTermico {
                    Label(textoTermicoOverlay(),
                          systemImage: "thermometer.medium")
                }
                if muestraBateria, let bateria = bateriaTexto {
                    Label(bateria, systemImage: iconoBateria)
                }
                if muestraRAM, let ram = ramTexto {
                    Text("RAM \(ram)")
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.55), in: Capsule())
            .allowsHitTesting(false)
            }
            // Un solo elemento para VoiceOver (r93):
            // cada dato era una parada suelta sobre el
            // juego y los fps cambian cada segundo.
            .accessibilityElement(children: .combine)
        }
        }
        // La monitorización de batería se enciende al
        // aparecer y se apaga al irse, no en el body:
        // bateriaTexto era una propiedad calculada que
        // ponía isBatteryMonitoringEnabled = true en
        // cada render (dos veces, ViewThatFits) y nadie
        // lo apagaba nunca (r34/r35 nombrado).
        .task(id: muestraBateria) {
            guard muestraBateria else {
                if bateriaEncendida {
                    MonitorBateria.apagar()
                    bateriaEncendida = false
                }
                bateriaTexto = nil
                bateriaNivel = nil
                return
            }
            if !bateriaEncendida {
                MonitorBateria.encender()
                bateriaEncendida = true
            }
            while !Task.isCancelled {
                let nivel = UIDevice.current.batteryLevel
                bateriaNivel = nivel >= 0 ? Double(nivel) : nil
                bateriaTexto = nivel >= 0
                    ? "\(Int((nivel * 100).rounded()))%" : nil
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onDisappear {
            if bateriaEncendida {
                MonitorBateria.apagar()
                bateriaEncendida = false
            }
            bateriaTexto = nil
            bateriaNivel = nil
        }
    }

    /// Icono según el nivel real: fijo en 75 % decía
    /// tres cuartos con la batería al 5 % (r85).
    private var iconoBateria: String {
        switch bateriaNivel ?? 0.75 {
        case ..<0.125: return "battery.0percent"
        case ..<0.375: return "battery.25percent"
        case ..<0.625: return "battery.50percent"
        case ..<0.875: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    private var completo: Bool {
        preset == "Completo" || preset == "Personalizado"
    }

    private func linea(_ i: Int) -> Bool {
        preset != "Personalizado"
            || (lineasPersonalizadas.indices.contains(i)
                && lineasPersonalizadas[i])
    }
    private var muestraGrafico: Bool {
        completo && linea(0)
    }
    private var muestraBajo1: Bool { completo && linea(1) }
    private var muestraTermico: Bool {
        preset != "Mínimo" && preset != "Apagado"
            && linea(2)
    }
    private var muestraBateria: Bool {
        completo && linea(3)
    }
    private var muestraRAM: Bool { completo && linea(4) }
    private var hayAlgo: Bool {
        // Solo líneas que de verdad se dibujan (r95):
        // gráfico sin intervalos, batería sin nivel y
        // RAM sin huella dejaban una cápsula vacía
        // sobre el juego en Personalizado.
        mostrarFps
            || (muestraGrafico && intervalos.count >= 4)
            || muestraBajo1 || muestraTermico
            || (muestraBateria && bateriaTexto != nil)
            || (muestraRAM && ramTexto != nil)
    }

    private var barras: some View {
        HStack(alignment: .bottom, spacing: 1) {
            ForEach(Array(intervalos.enumerated()), id: \.offset) { _, ms in
                // Nivel y altura contra la mediana, como
                // FrameStats.level/bucket: con umbrales
                // fijos 17/34 un juego a 30 fps pintaba
                // todas las barras amarillas y uno a
                // 120, blancas las de 16 ms (r60).
                let objetivo = objetivoMs ?? 16.7
                let nivel = ms <= objetivo * 1.15 ? 0
                    : ms >= objetivo * 2 ? 2 : 1
                let cubo = objetivo > 0 && ms > 0
                    ? min(7, Int(ms / (objetivo * 2) * 8)) : 0
                Rectangle()
                    .fill(nivel == 0 ? Color.white.opacity(0.85)
                          : nivel == 1 ? Color.yellow : Color.red)
                    .frame(width: 2,
                           height: max(2, CGFloat(cubo + 1) * 14 / 8))
            }
        }
        .frame(height: 14, alignment: .bottom)
    }

    private var ramTexto: String? {
        let huella = PuenteMotor.huellaFisica()
        guard huella > 0 else { return nil }
        let gb = Double(huella) / 1_073_741_824
        return formatoJava(gb, 1) + " GB"
    }
}

/// Toque en el frame companion, en píxeles del panel:
/// recortado al rectángulo realmente dibujado. El gesto
/// puede salir del frame (arrastrar fuera) y el
/// scaledToFit deja bandas cuando el alto tiene tope
/// (panel real en horizontal): sin recortar, el runtime
/// recibía coordenadas negativas, pasadas del frame o
/// desplazadas por la banda, y el toque caía en otro
/// sitio de la página companion (r35 lo nombró).
@discardableResult
private func toquePanelCompanion(_ punto: CGPoint,
                                 en tamano: CGSize,
                                 frame: UIImage,
                                 abajo: Bool) -> CGPoint? {
    guard tamano.width > 0, tamano.height > 0,
          frame.size.width > 0, frame.size.height > 0
    else { return nil }
    let escala = min(tamano.width / frame.size.width,
                     tamano.height / frame.size.height)
    let dibujado = CGSize(width: frame.size.width * escala,
                          height: frame.size.height * escala)
    let origen = CGPoint(x: (tamano.width - dibujado.width) / 2,
                         y: (tamano.height - dibujado.height) / 2)
    let x = min(max(punto.x - origen.x, 0), dibujado.width)
    let y = min(max(punto.y - origen.y, 0), dibujado.height)
    CompanionRuntime.panel(ancho: Int(frame.size.width),
                           alto: Int(frame.size.height))
    let enFrame = CGPoint(
        x: x / dibujado.width * frame.size.width,
        y: y / dibujado.height * frame.size.height)
    CompanionRuntime.toque(
        x: Float(enFrame.x), y: Float(enFrame.y),
        abajo: abajo)
    return enFrame
}

/// Suelta un toque del panel que quedó abajo sin su
/// onEnded (gesto cancelado, panel cerrado, frame
/// rancio retirado o app a segundo plano con el dedo
/// puesto): el runtime lo seguía viendo pulsado, como
/// el botón/stick de r81; el mando táctil ya soltaba
/// en todos esos casos y el panel companion no.
private func soltarToquePanel(_ puesto: inout CGPoint?) {
    guard let puesto else { return }
    CompanionRuntime.toque(x: Float(puesto.x),
                           y: Float(puesto.y), abajo: false)
    puesto = nil
}

/// Velo CRT sobre el frame companion (CrtFilter.bottom
/// del original): líneas/máscara/viñeta según el modo,
/// dibujado sobre la imagen del panel. El present
/// principal sigue sin lector Metal; el panel sí puede
/// pintarlo y el interruptor no lo leía nadie (r72).
struct VeloCRT: View {
    let modo: Int
    var body: some View {
        Canvas { ctx, tamano in
            guard modo > 0, tamano.width > 0,
                  tamano.height > 0 else { return }
            // Un Path por color, no un fill por punto/
            // franja: el panel repinta a 10 fps y la
            // matriz de puntos eran miles de fills por
            // frame sobre el juego (r73). Sin solapes
            // dentro de cada color, se pinta igual.
            let oscuro = Color.black.opacity(0.22)
            if modo == 4 {
                var puntos = Path()
                var y: CGFloat = 2
                while y < tamano.height {
                    var x: CGFloat = 2
                    while x < tamano.width {
                        puntos.addEllipse(in: CGRect(
                            x: x, y: y, width: 2, height: 2))
                        x += 4
                    }
                    y += 4
                }
                ctx.fill(puntos, with: .color(oscuro))
                return
            }
            if modo == 5 {
                let colores = [Color.red, Color.green,
                               Color.blue]
                for (i, color) in colores.enumerated() {
                    var franjas = Path()
                    var x = CGFloat(i * 3)
                    while x < tamano.width {
                        franjas.addRect(CGRect(
                            x: x, y: 0, width: 1,
                            height: tamano.height))
                        x += 9
                    }
                    ctx.fill(franjas, with: .color(
                        color.opacity(0.16)))
                }
                return
            }
            var lineas = Path()
            var y: CGFloat = 0
            while y < tamano.height {
                lineas.addRect(CGRect(
                    x: 0, y: y, width: tamano.width,
                    height: 1))
                y += 3
            }
            ctx.fill(lineas, with: .color(oscuro))
            if modo >= 2 {
                var mascara = Path()
                var x: CGFloat = 0
                while x < tamano.width {
                    mascara.addRect(CGRect(
                        x: x, y: 0, width: 1,
                        height: tamano.height))
                    x += 3
                }
                ctx.fill(mascara, with: .color(
                    Color.black.opacity(0.12)))
                // Viñeta (el curvado del modo 3 no se
                // finge: misma viñeta, más fuerte).
                let radio = max(tamano.width,
                                tamano.height) * 0.75
                ctx.fill(Path(CGRect(origin: .zero,
                                     size: tamano)),
                         with: .radialGradient(
                            Gradient(colors: [
                                .clear,
                                Color.black.opacity(
                                    modo >= 3 ? 0.45 : 0.3)]),
                            center: CGPoint(
                                x: tamano.width / 2,
                                y: tamano.height / 2),
                            startRadius: radio * 0.55,
                            endRadius: radio))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
    @Environment(\.dynamicTypeSize) private var textoSistema
    @Environment(\.dismiss) private var cerrar
    @Environment(\.scenePhase) private var faseEscena
    let juegoID: String
    @State private var sesionAbierta = false
    @State private var rapidoAbierto = false
    @State private var panelAbierto = false
    @State private var pausado = false
    @State private var pausaInicialDecidida = false
    @State private var frameCompanion: UIImage?
    @State private var toquePanelPuesto: CGPoint?
    @State private var sinFrameCompanion = 0
    @State private var aviso: String?
    @State private var confirmarParar = false
    @State private var exportandoRegistro = false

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
                if panelAbierto && tienda.ajustes.panelEnJuego
                    && juego?.ajustes.panelCompanion == true { panelCompanion(geo.size) }
                if sesionAbierta {
                    menuSesion(geo.size)
                        .dynamicTypeSize(textoMenuEnJuego(
                            tienda.ajustes.textoMenu,
                            sistema: textoSistema))
                }
                if rapidoAbierto {
                    menuRapido(geo.size)
                        .dynamicTypeSize(textoMenuEnJuego(
                            tienda.ajustes.textoMenu,
                            sistema: textoSistema))
                }
                if pausado {
                    Label("Pausa (vista previa)", systemImage: "pause.circle.fill")
                        .font(.headline).foregroundStyle(.white)
                        .padding(12)
                        .background(.black.opacity(0.55), in: Capsule())
                }
            }
        }
        .onAppear {
            // «Empezar en pausa» solo al nacer, como en
            // el juego real (pausaInicialDecidida): al
            // reaparecer tras una hoja volvía a pausar
            // aunque el jugador ya hubiera reanudado
            // (r69). «Panel en el juego» manda siempre.
            if !pausaInicialDecidida {
                pausaInicialDecidida = true
                if tienda.ajustes.empezarPausado {
                    pausado = true
                }
            }
            if !tienda.ajustes.panelEnJuego { panelAbierto = false }
        }
        .task(id: panelAbierto && tienda.ajustes.panelEnJuego
                    && juego?.ajustes.panelCompanion == true) {
            // El panel lee el frame del runtime mientras está
            // abierto de verdad (con «Panel en el juego»
            // apagado no se presenta nada al runtime); sin
            // paquete cargado no hay frame y quedan estadísticas.
            let visible = panelAbierto && tienda.ajustes.panelEnJuego
                    && juego?.ajustes.panelCompanion == true
            // Pulso de antes de abrir (o de cerrado):
            // el host lo guarda hasta que se lee y
            // vibraba rancio al abrir el panel (r66).
            _ = CompanionRuntime.hapticoPendiente()
            CompanionRuntime.presente(
                visible && faseEscena == .active)
            guard visible else {
                // Al cerrar, el frame no queda guardado:
                // al reabrir se pintaba y tocaba el de
                // antes de cerrar hasta que llegaba uno
                // nuevo o pasaban los ~2 s de rancio.
                frameCompanion = nil
                sinFrameCompanion = 0
                return
            }
            while !Task.isCancelled {
                guard UIApplication.shared.applicationState == .active
                else {
                    // En fondo el frame envejece sin que la
                    // cuenta de rancio corra: al volver se
                    // pintaba el de antes de salir.
                    frameCompanion = nil
                    sinFrameCompanion = 0
                    soltarToquePanel(&toquePanelPuesto)
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                if let nuevo = CompanionRuntime.frame() {
                    frameCompanion = nuevo
                    sinFrameCompanion = 0
                } else {
                    // Frame rancio: si el runtime deja de
                    // dar frame (paquete parado), el último
                    // se quedaba pintado y tocable como si
                    // siguiera vivo (r36/r37 nombrado). A
                    // los ~2 s sin frame, fuera.
                    sinFrameCompanion += 1
                    if sinFrameCompanion > 20 {
                        frameCompanion = nil
                        soltarToquePanel(&toquePanelPuesto)
                    }
                }
                CompanionRuntime.tocarHaptico(
                    vibracionApp: tienda.ajustes.vibracionApp)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onDisappear {
            soltarToquePanel(&toquePanelPuesto)
            CompanionRuntime.presente(false)
        }
        .onChange(of: panelAbierto) { _, abierto in
            if !abierto { soltarToquePanel(&toquePanelPuesto) }
        }
        .onChange(of: juegoID) { _, _ in
            soltarToquePanel(&toquePanelPuesto)
            // Menús/frame/aviso del juego anterior (r67).
            sesionAbierta = false; rapidoAbierto = false
            panelAbierto = false
            // El juego nuevo nace como al abrir su
            // previa: con «Empezar en pausa» pausado,
            // no siempre reanudado (r69).
            pausaInicialDecidida = true
            pausado = tienda.ajustes.empezarPausado
            frameCompanion = nil; sinFrameCompanion = 0
            aviso = nil; confirmarParar = false
            exportandoRegistro = false
        }
        .onChange(of: faseEscena) { antes, nueva in
            // Al salir de activa, fuera el frame: el
            // bucle de 100 ms puede quedar suspendido
            // en fondo sin iterar y al volver pintaba
            // y tocaba el frame de antes de salir
            // hasta 2 s (la limpieza en fondo del
            // bucle solo corría si llegaba a iterar).
            if nueva != .active {
                frameCompanion = nil
                sinFrameCompanion = 0
                soltarToquePanel(&toquePanelPuesto)
            }
            // El frame se limpiaba pero el runtime
            // seguía con el panel «presente» en fondo
            // (renderizando una página invisible);
            // al volver se repone solo si sigue abierto.
            CompanionRuntime.presente(
                nueva == .active && panelAbierto
                    && tienda.ajustes.panelEnJuego
                    && juego?.ajustes.panelCompanion == true)
            // «Pausa al volver», como en real (r72).
            if antes == .background, nueva == .inactive,
               juego?.ajustes.pausaAlVolver == true {
                pausado = true
            }
        }
        .sheet(isPresented: $exportandoRegistro) {
            NavigationStack {
                Form {
                    if let juego {
                        ShareLink(item: registro(juego)) {
                            Label("Compartir registro",
                                  systemImage: "square.and.arrow.up")
                        }
                        Text("Incluye el registro del motor. Las rutas de tu "
                             + "iPhone y tu ID de jugador van ocultos; "
                             + "compártelo solo con quien quieras que "
                             + "lo vea.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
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
           let imagen = AmiiboBase.imagenAcotada(
            datos, maximoLado: 1024) {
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
                    generacionFotogramas: juego?.ajustes
                        .generacionFotogramasEleccion
                        ?? tienda.ajustes.generacionFotogramasGlobal,
                    lineasPersonalizadas: tienda.ajustes
                        .lineasOverlayPersonalizadas)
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
                    // Objetivo táctil 44 pt (r86): el círculo
                    // visual no crece; sin el marco, fallar el
                    // botón mandaba el toque al juego.
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Menú de sesión")
            .accessibilityValue(sesionAbierta ? "Abierto" : "Cerrado")
            Spacer()
            VStack(spacing: 10) {
                Button { rapidoAbierto.toggle(); sesionAbierta = false } label: {
                    Image(systemName: "sidebar.trailing")
                        .padding(10).background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(.white)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Menú rápido")
                .accessibilityValue(rapidoAbierto ? "Abierto" : "Cerrado")
                // Sin «Panel en el juego» el botón no abría nada
                // y en el juego real además escondía el mando
                // táctil (activo = !panelAbierto).
                if juego?.ajustes.panelCompanion == true,
                   tienda.ajustes.panelEnJuego {
                    Button { panelAbierto.toggle() } label: {
                        Image(systemName: "rectangle.on.rectangle")
                            .padding(10).background(.black.opacity(0.5), in: Circle())
                            .foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Pantalla compañera")
                    .accessibilityValue(panelAbierto ? "Abierto" : "Cerrado")
                }
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: Menú de sesión (izquierda)

    private func menuSesion(_ tamano: CGSize) -> some View {
        HStack(spacing: 0) {
            // Desplazable: en horizontal (o Dynamic Type
            // enorme, o nombre larguísimo) el menú no
            // cabía en el alto y «Parar el juego» quedaba
            // fuera de la pantalla, sin forma de llegar.
            ScrollView {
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
                // Fila companion también en previa (r67).
                botonSesion("Pantalla compañera",
                            "rectangle.on.rectangle") {
                    if juego?.ajustes.panelCompanion == true,
                       tienda.ajustes.panelEnJuego {
                        sesionAbierta = false; panelAbierto = true
                    } else {
                        aviso = "El panel companion está "
                            + "apagado para este juego o en "
                            + "Ajustes › Controles."
                    }
                }
                botonSesion("Copia de la partida", "externaldrive.badge.plus") {
                    aviso = ultimaCopiaTexto
                }
                botonSesion("Asignación de botones", "gamecontroller") {
                    aviso = "La asignación botón a botón llega con el mando "
                        + "conectado y el motor; el editor táctil ya está en "
                        + "Controles de la página del juego."
                }
                if juego != nil {
                    // Bajo demanda: el registro (hasta 4 MB)
                    // no se copia en cada render del menú.
                    Button {
                        exportandoRegistro = true
                    } label: {
                        Label("Compartir registro",
                              systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity,
                                   minHeight: 44,
                                   alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
                Spacer()
                Button(role: .destructive) { confirmarParar = true } label: {
                    Label("Parar el juego", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity, minHeight: 44,
                               alignment: .leading)
                        .contentShape(Rectangle())
                }
                Text("En esta vista previa solo se ve el menú; al jugar, pausa y parar actúan sobre el motor real.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(minHeight: max(0, tamano.height - 32),
                   alignment: .topLeading)
            }
            .frame(width: anchoMenuEnJuego(
                tienda.ajustes.tamanoMenu, en: tamano))
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(tema.tarjeta)
            // Tocar fuera cierra: el fondo oscurecido tapaba
            // los botones de borde que alternan los menús y
            // no dejaba pasar el toque a ninguno.
            Color.black.opacity(0.35)
                .onTapGesture { sesionAbierta = false }
                .accessibilityHidden(true)
        }
        // Modal para VoiceOver: sin esto el foco salía a
        // los botones de borde y al mando táctil de debajo
        // del fondo oscurecido (r87).
        .accessibilityAddTraits(.isModal)
    }

    private func botonSesion(_ titulo: String, _ icono: String,
                             accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(titulo, systemImage: icono)
                // Objetivo 44 pt (r91): la etiqueta
                // medía ~22 y el menú no es un Form.
                .frame(maxWidth: .infinity, minHeight: 44,
                       alignment: .leading)
                .contentShape(Rectangle())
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
            f.calendar =
                Calendar(identifier: .gregorian)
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
            Color.black.opacity(0.35)
                .onTapGesture { rapidoAbierto = false }
                .accessibilityHidden(true)
            MenuRapidoView(juegoID: juegoID,
                           // Cerrar el menú al abrir el
                           // panel: el panel va debajo del
                           // menú en el ZStack y «Abrir
                           // panel companion» no enseñaba
                           // nada hasta cerrar a mano
                           // (r97; en sesión ya cerraba).
                           abrirCompanion: {
                               rapidoAbierto = false
                               panelAbierto = true
                           },
                           cerrar: { rapidoAbierto = false })
                .frame(width: anchoMenuEnJuego(
                    tienda.ajustes.tamanoMenu, en: tamano))
                .frame(maxHeight: .infinity)
                .background(tema.tarjeta)
        }
        .accessibilityAddTraits(.isModal)
    }

    // MARK: Panel companion deslizable

    private func panelCompanion(_ tamano: CGSize) -> some View {
        let fraccion: Double = juego?.ajustes.panelTamano ?? 0.38
        let altoPanel: CGFloat = tamano.height * CGFloat(fraccion)
        let transparencia: Double = juego?.ajustes.panelTransparencia ?? 0.92
        let fondoPanel: Color = tema.tarjeta.opacity(transparencia)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            // Desplazable: con el panel bajo (0,25) o en
            // horizontal, cabecera + frame + estadísticas +
            // deslizadores no caben en el alto fijo y el
            // contenido desbordaba por arriba, con el botón
            // de cerrar fuera de la pantalla.
            ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Pantalla compañera", systemImage: "rectangle.on.rectangle")
                        .font(.headline)
                    Spacer()
                    Button { panelAbierto = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .accessibilityLabel(
                                "Cerrar panel de pantalla compañera")
                    }
                }
                if let frameCompanion {
                    GeometryReader { geo in
                        Image(uiImage: frameCompanion)
                            .resizable().scaledToFit()
                            // Interactiva y sin etiqueta
                            // (r94): con VoiceOver era una
                            // imagen muda que además se
                            // toca; gemelo en el panel real.
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(
                                "Pantalla compañera del juego")
                            .accessibilityHint(
                                "Tócala para pasar el toque al panel companion")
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
                    .overlay {
                        if tienda.ajustes.filtroCRTCompanion {
                            VeloCRT(modo: juego?.ajustes
                                .filtroCRTModo
                                ?? tienda.ajustes.filtroCRTModo)
                        }
                    }
                } else {
                    Text(contenidoPanel)
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text(CompanionRuntime.textoEstadoRuntime())
                    .font(.caption2).foregroundStyle(.secondary)
                // Sin frame manda «Juegos sin companion»
                // (r72: carátula/nada se guardaban y
                // siempre salían estadísticas).
                if frameCompanion == nil {
                    switch tienda.ajustes.juegoSinCompanion {
                    case "Carátula":
                        if let juego {
                            CaratulaJuego(juego: juego)
                                .frame(maxWidth: 180)
                        }
                    case "Nada":
                        EmptyView()
                    default:
                        HStack(spacing: 16) {
                            estadistica("fps", "—")
                            estadistica("Fotograma", "—")
                            estadistica("Jugado", textoTiempo(juego?.tiempoJugadoSegundos ?? 0))
                            estadistica("Estado térmico",
                                        estadoTermico.replacingOccurrences(
                                            of: "Térmico: ", with: ""))
                        }
                    }
                }
                if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                    HStack {
                        Text("Tamaño del panel").font(.caption)
                        Slider(value: ajustes.panelTamano,
                               in: 0.25...0.7, step: 0.01)
                            .accessibilityLabel("Tamaño del panel")
                            .accessibilityValue(
                                "\(Int((ajustes.wrappedValue.panelTamano * 100).rounded())) %")
                        Text("\(Int((ajustes.wrappedValue.panelTamano * 100).rounded())) %")
                            .font(.caption).monospacedDigit()
                    }
                    HStack {
                        Text("Transparencia").font(.caption)
                        Slider(value: ajustes.panelTransparencia,
                               in: 0.4...1.0, step: 0.02)
                            .accessibilityLabel("Transparencia del panel")
                            .accessibilityValue(
                                "\(Int((ajustes.wrappedValue.panelTransparencia * 100).rounded())) %")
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
            .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(height: altoPanel)
            .background(fondoPanel)
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
        }
    }

    private func tocarPanel(_ punto: CGPoint, en tamano: CGSize,
                            frame: UIImage, abajo: Bool) {
        let enFrame = toquePanelCompanion(
            punto, en: tamano, frame: frame, abajo: abajo)
        toquePanelPuesto = abajo ? enFrame : nil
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
        return "Sin companion instalado en disco: se enseña lo "
            + "elegido en Ajustes › Pantallas › Juegos sin "
            + "companion, como el original."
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
    @Environment(\.dynamicTypeSize) private var textoSistema
    @Environment(\.scenePhase) private var faseEscena
    let juegoID: String
    @StateObject private var medidor = MedidorFotogramas()
    @State private var sesionAbierta = false
    @State private var rapidoAbierto = false
    @State private var panelAbierto = false
    /// La pausa vive en la ventana: al volver de segundo
    /// plano, los eventos de foco del front reabren la
    /// puerta gráfica y devuelven el foco al juego, y la
    /// ventana reaplica la pausa manual después de ellos
    /// en el mismo manejador (el orden entre dos onChange
    /// de vistas distintas no está garantizado).
    @Binding var pausado: Bool
    @State private var confirmarParar = false
    @State private var aviso: String?
    @State private var exportandoRegistro = false
    /// «Empezar en pausa» solo al nacer la vista: si
    /// reaparecía (hoja, ventana) con el juego ya en
    /// marcha, volvía a pausar solo (r37 nombrado).
    @State private var pausaInicialDecidida = false
    /// Episodio de sala anfitriona ready ya tratado
    /// por el vigilante de anuncio (r79): anunciar
    /// una vez por sala abierta, no en cada tick
    /// —resucitaría un anuncio cerrado a mano— y
    /// parar el propio al cerrarse la sala.
    @State private var anuncioReadyTratado = false
    @State private var anuncioReadyPropio = false

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }
    /// Panel companion de la partida en curso: manda
    /// el PN_COMPANION efectivo del arranque (r80),
    /// no «Mostrar el companion» de la página —un
    /// manual «off» lo apagaba en el motor y el
    /// botón abría un panel sin paquete, y un
    /// manual con otro valor lo cargaba sin botón—.
    private var panelPermitido: Bool {
        tienda.ajustes.panelEnJuego
            && ArranqueJuego.companionEnArranque != "off"
    }

    // Solo una línea manual de DM_OVERLAY tiene prioridad sobre
    // lo que el jugador acaba de elegir en el menú.
    private var presetOverlay: String {
        let elegido = tienda.ajustes.overlay
        guard let manual = ArranqueJuego.overlayManual else { return elegido }
        if !manual { return "Apagado" }
        return elegido == "Apagado" ? "Completo" : elegido
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Píldora: no captura toques, el juego los recibe.
                VStack {
                    HStack {
                        if presetOverlay != "Apagado" {
                            PildoraOverlay(
                                preset: presetOverlay,
                                mostrarFps: tienda.ajustes.mostrarFps,
                                fps: medidor.fps,
                                frametimeMs: medidor.frametimeMs,
                                bajo1: medidor.bajo1,
                                objetivoMs: medidor.objetivoMs,
                                intervalos: medidor.intervalos,
                                generacionFotogramas: juego?.ajustes
                                    .generacionFotogramasEleccion
                                    ?? tienda.ajustes
                                        .generacionFotogramasGlobal,
                                lineasPersonalizadas: tienda
                                    .ajustes
                                    .lineasOverlayPersonalizadas)
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(12)
                .padding(.top, AreaSeguraVentana.insets.top)
                .padding(.leading, AreaSeguraVentana.insets.leading)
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
                    .padding(.leading, max(
                        0, AreaSeguraVentana.insets.leading - 10))
                    .padding(.trailing, max(
                        0, AreaSeguraVentana.insets.trailing - 10))
                if panelAbierto && panelPermitido {
                    PanelCompanionRealView(
                        juegoID: juegoID,
                        cerrar: { panelAbierto = false },
                        medidor: medidor)
                }
                if sesionAbierta {
                    menuSesion(geo.size)
                        .dynamicTypeSize(textoMenuEnJuego(
                            tienda.ajustes.textoMenu,
                            sistema: textoSistema))
                }
                if rapidoAbierto {
                    menuRapido(geo.size)
                        .dynamicTypeSize(textoMenuEnJuego(
                            tienda.ajustes.textoMenu,
                            sistema: textoSistema))
                }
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
            medidor.arrancar(
                escenaActiva: faseEscena == .active)
            // La disposición guardada gobierna el mando en
            // pantalla de este proceso, también con «Mando en
            // pantalla» apagado (sin dibujo y todo toque a la
            // pantalla táctil del juego): el pad fijo del front
            // y su engranaje se esconden y no duplican botones.
            PuenteTactil.gobernar()
            if !pausaInicialDecidida {
                pausaInicialDecidida = true
                if tienda.ajustes.empezarPausado && !pausado {
                    alternarPausa()
                }
            }
        }
        .onDisappear { medidor.parar() }
        .onChange(of: faseEscena) { _, nueva in
            // El display link no corre en fondo ni el
            // hueco cuenta como fotograma (ver arrancar).
            if nueva == .active {
                medidor.arrancar(escenaActiva: true)
            } else {
                medidor.parar()
            }
        }
        .task { await vigilarSalaReady() }
        .sheet(isPresented: $exportandoRegistro) {
            NavigationStack {
                Form {
                    if let juego {
                        ShareLink(item: registro(juego)) {
                            Label("Compartir registro",
                                  systemImage: "square.and.arrow.up")
                        }
                        Text("Incluye el registro del motor. Las rutas de tu "
                             + "iPhone y tu ID de jugador van ocultos; "
                             + "compártelo solo con quien quieras que "
                             + "lo vea.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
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
                aviso = resultado.mensaje.isEmpty
                    ? (resultado.esCorrecto
                       ? "El juego se ha parado."
                       : "No se pudo parar el juego. Sigue en "
                         + "marcha: guarda dentro del juego y "
                         + "cierra la app.")
                    : resultado.mensaje
            }
        }
    }

    /// Anuncio de la sala ready (r79): el arranque
    /// normal de un juego ofrecido va DM_COOP=auto
    /// y la sala se abre dentro del juego sin pasar
    /// por Peanuts Local; sin este vigilante nadie
    /// la anunciaba y no salía en la lista de los
    /// demás. Cada 2 s, como el refresco del
    /// anuncio: sala anfitriona en curso y sin
    /// cancelación manual se anuncia una vez por
    /// episodio (el refresco de RedLocalBonjour
    /// mantiene cuenta/puerto/build/huella y
    /// reintenta si el anuncio cae); al cerrarse,
    /// se para el anuncio propio. Una sala
    /// preparada (salaPreparada) no se para aquí:
    /// su anuncio es para el próximo arranque.
    /// Con DM_COOP manual no-«auto» no hay anuncio
    /// y se para el que quedara del armado, salvo
    /// sala preparada ajena que el ready no consume.
    private func vigilarSalaReady() async {
        while !Task.isCancelled {
            let sala = LocalRed.salaDelMotor()
            let anfitriona = sala?.rol == "host"
                && sala?.fase != "closed"
                && sala?.fase != "left"
            let ofrecido = juego.map {
                LocalRed.ofreceLocal(
                    juegoID: juegoID,
                    localPlay: $0.catalogo.localPlay)
            } ?? false
            let manualAuto = ArranqueJuego.coopManual?
                .hasPrefix("auto") == true
            if anfitriona, let sala, let juego,
               !ArranqueJuego.coopManualCancelaLocal,
               ofrecido || manualAuto {
                if !anuncioReadyTratado {
                    anuncioReadyTratado = true
                    anuncioReadyPropio =
                        AnuncioSalaLocal.anunciar(
                            tienda: tienda, juego: juego,
                            sala: sala)
                }
            } else {
                if anuncioReadyPropio,
                   tienda.superficie.local.salaPreparada,
                   LocalRed.hayAnfitrionArmado(
                       excluyendo: juegoID),
                   let preparada = tienda.biblioteca
                       .first(where: {
                           $0.id != juegoID
                               && LocalRed
                                   .anfitrionArmado(
                                       titleID: $0.id)
                       }) {
                    // La sala preparada de otro juego
                    // seguía armada y el anuncio era
                    // el ready de este: al cerrarse,
                    // el refresco lo paraba y limpiaba
                    // salaPreparada por no casar el
                    // TXT con su armado (r80). Se
                    // reanuncia la preparada, que es
                    // la que queda.
                    _ = AnuncioSalaLocal.anunciar(
                        tienda: tienda, juego: preparada,
                        sala: nil)
                } else if anuncioReadyPropio
                    || ArranqueJuego
                        .coopManualCancelaLocal,
                   !tienda.superficie.local
                        .salaPreparada {
                    RedLocalBonjour.compartida
                        .pararAnuncio()
                }
                anuncioReadyTratado = false
                anuncioReadyPropio = false
            }
            try? await Task.sleep(for: .seconds(2))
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
                    // Objetivo táctil 44 pt (r86): el círculo
                    // visual no crece; sin el marco, fallar el
                    // botón mandaba el toque al juego.
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Menú de sesión")
            .accessibilityValue(sesionAbierta ? "Abierto" : "Cerrado")
            Spacer()
            VStack(spacing: 10) {
                Button { rapidoAbierto.toggle(); sesionAbierta = false } label: {
                    Image(systemName: "sidebar.trailing")
                        .padding(10).background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(.white)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Menú rápido")
                .accessibilityValue(rapidoAbierto ? "Abierto" : "Cerrado")
                // Sin «Panel en el juego» el botón no abría nada
                // y en el juego real además escondía el mando
                // táctil (activo = !panelAbierto).
                if panelPermitido {
                    Button { panelAbierto.toggle() } label: {
                        Image(systemName: "rectangle.on.rectangle")
                            .padding(10).background(.black.opacity(0.5), in: Circle())
                            .foregroundStyle(.white)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Pantalla compañera")
                    .accessibilityValue(panelAbierto ? "Abierto" : "Cerrado")
                }
            }
        }
        .padding(.horizontal, 10)
    }

    private func menuSesion(_ tamano: CGSize) -> some View {
        HStack(spacing: 0) {
            // Desplazable: en horizontal (o Dynamic Type
            // enorme, o nombre larguísimo) el menú no
            // cabía en el alto y «Parar el juego» quedaba
            // fuera de la pantalla, sin forma de llegar.
            ScrollView {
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
                // Filas del menú de sesión del original
                // que la previa sí enseñaba y el real no:
                // companion, copia y mandos (r66).
                botonSesion("Pantalla compañera",
                            "rectangle.on.rectangle") {
                    if panelPermitido {
                        sesionAbierta = false
                        panelAbierto = true
                    } else {
                        aviso = "El panel companion está "
                            + "apagado para este juego o en "
                            + "Ajustes › Controles."
                    }
                }
                botonSesion("Copia de la partida",
                            "externaldrive.badge.plus") {
                    aviso = "La copia en caliente se hace "
                        + "desde Partidas en la página del "
                        + "juego; con el juego en marcha no "
                        + "se copia su partida."
                }
                botonSesion("Asignación de botones",
                            "gamecontroller") {
                    aviso = "La asignación botón a botón "
                        + "llega con el mando conectado y el "
                        + "motor; el editor táctil ya está "
                        + "en Controles del menú rápido."
                }
                if juego != nil {
                    Button {
                        exportandoRegistro = true
                    } label: {
                        Label("Compartir registro",
                              systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity,
                                   minHeight: 44,
                                   alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
                Spacer()
                Button(role: .destructive) { confirmarParar = true } label: {
                    Label("Parar el juego", systemImage: "stop.circle")
                        .frame(maxWidth: .infinity, minHeight: 44,
                               alignment: .leading)
                        .contentShape(Rectangle())
                }
                Text("Pausa real: foco fuera, audio/gráficos suspendidos, reloj e hilos del juego parados, como el panel del original. Parar es la salida limpia del motor y cierra la app.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            .padding(16)
            .padding(.leading, AreaSeguraVentana.insets.leading)
            .padding(.top, AreaSeguraVentana.insets.top)
            .padding(.bottom, AreaSeguraVentana.insets.bottom)
            .frame(minHeight: max(0, tamano.height - 32),
                   alignment: .topLeading)
            }
            .frame(width: anchoMenuEnJuego(
                tienda.ajustes.tamanoMenu, en: tamano))
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(tema.tarjeta)
            // Tocar fuera cierra: el fondo oscurecido tapaba
            // los botones de borde que alternan los menús y
            // no dejaba pasar el toque a ninguno.
            Color.black.opacity(0.35)
                .onTapGesture { sesionAbierta = false }
                .accessibilityHidden(true)
        }
        // Modal para VoiceOver: sin esto el foco salía a
        // los botones de borde y al mando táctil de debajo
        // del fondo oscurecido (r87).
        .accessibilityAddTraits(.isModal)
    }

    private func botonSesion(_ titulo: String, _ icono: String,
                             accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            Label(titulo, systemImage: icono)
                // Objetivo 44 pt (r91): la etiqueta
                // medía ~22 y el menú no es un Form.
                .frame(maxWidth: .infinity, minHeight: 44,
                       alignment: .leading)
                .contentShape(Rectangle())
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
            Color.black.opacity(0.35)
                .onTapGesture { rapidoAbierto = false }
                .accessibilityHidden(true)
            MenuRapidoView(juegoID: juegoID,
                           // Como en la previa (r97): sin
                           // cerrar el menú, el panel se
                           // abría debajo de él y el botón
                           // parecía muerto.
                           abrirCompanion: {
                               rapidoAbierto = false
                               panelAbierto = true
                           },
                           enMarcha: true,
                           cerrar: { rapidoAbierto = false },
                           medidor: medidor)
                .padding(.trailing, AreaSeguraVentana.insets.trailing)
                .padding(.top, AreaSeguraVentana.insets.top)
                .padding(.bottom, AreaSeguraVentana.insets.bottom)
                .frame(width: anchoMenuEnJuego(
                    tienda.ajustes.tamanoMenu, en: tamano))
                .frame(maxHeight: .infinity)
                .background(tema.tarjeta)
        }
        .accessibilityAddTraits(.isModal)
    }
}


/// Panel companion sobre el juego en marcha: frame del runtime con
/// toque en píxeles del panel; sin paquete cargado, el estado exacto
/// y las estadísticas, como el original sin companion.
struct PanelCompanionRealView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.scenePhase) private var faseEscena
    let juegoID: String
    var cerrar: () -> Void
    /// El medidor del overlay: sin frame, las
    /// estadísticas en vivo son las reales (r72; el
    /// panel real no enseñaba ninguna).
    @ObservedObject var medidor = MedidorFotogramas()
    @State private var frame: UIImage?
    @State private var sinFrame = 0
    @State private var toquePuesto: CGPoint?

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }

    var body: some View {
        // El alto real de esta ventana, no UIScreen: en
        // LiveContainer la ventana puede no ser la
        // pantalla entera y el panel se dimensionaba
        // contra otra altura (r36/r37 nombrado).
        GeometryReader { ventana in
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            // Desplazable, como la vista previa: en
            // horizontal o Dynamic Type enorme cabecera +
            // frame + estado pasaban del alto del panel y
            // el botón de cerrar salía por arriba.
            ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Pantalla compañera", systemImage: "rectangle.on.rectangle")
                        .font(.headline)
                    Spacer()
                    Button { cerrar() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                            .accessibilityLabel(
                                "Cerrar panel de pantalla compañera")
                    }
                }
                if let frame {
                    GeometryReader { geo in
                        Image(uiImage: frame).resizable().scaledToFit()
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(
                                "Pantalla compañera del juego")
                            .accessibilityHint(
                                "Tócala para pasar el toque al panel companion")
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
                    // Tope de alto: el frame manda en el
                    // ancho, así que en horizontal su alto
                    // (ancho/aspecto) pasaba de la pantalla
                    // y el panel tapaba los botones de borde
                    // con su botón de cerrar fuera por
                    // arriba: no había forma de cerrarlo.
                    // Con el tope encoge entero, aspecto y
                    // toque incluidos.
                    .frame(maxHeight: max(
                        80, ventana.size.height
                            * 0.92 - 110))
                    .overlay {
                        if tienda.ajustes.filtroCRTCompanion {
                            VeloCRT(modo: juego?.ajustes
                                .filtroCRTModo
                                ?? tienda.ajustes.filtroCRTModo)
                        }
                    }
                } else {
                    // «Juegos sin companion» manda (r72).
                    switch tienda.ajustes.juegoSinCompanion {
                    case "Carátula":
                        if let juego {
                            CaratulaJuego(juego: juego)
                                .frame(maxWidth: 180)
                        }
                    case "Nada":
                        EmptyView()
                    default:
                        HStack(spacing: 16) {
                            Text(medidor.fps.map {
                                "\(Int($0.rounded())) fps"
                            } ?? "— fps")
                            Text(medidor.frametimeMs.map {
                                formatoJava($0, 1) + " ms"
                            } ?? "— ms")
                            Text(textoTiempo(
                                juego?.tiempoJugadoSegundos
                                    ?? 0))
                            Text(textoTermicoOverlay())
                        }
                        .font(.subheadline.monospacedDigit())
                    }
                }
                Text(CompanionRuntime.textoEstadoRuntime())
                    .font(.caption).foregroundStyle(.secondary)
                // Tamaño/transparencia también en real,
                // como en la previa (r67).
                if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                    HStack {
                        Text("Tamaño del panel").font(.caption)
                        Slider(value: ajustes.panelTamano,
                               in: 0.25...0.7, step: 0.01)
                            .accessibilityLabel("Tamaño del panel")
                            .accessibilityValue(
                                "\(Int((ajustes.wrappedValue.panelTamano * 100).rounded())) %")
                        Text("\(Int((ajustes.wrappedValue.panelTamano * 100).rounded())) %")
                            .font(.caption).monospacedDigit()
                    }
                    HStack {
                        Text("Transparencia").font(.caption)
                        Slider(value: ajustes.panelTransparencia,
                               in: 0.4...1.0, step: 0.02)
                            .accessibilityLabel("Transparencia del panel")
                            .accessibilityValue(
                                "\(Int((ajustes.wrappedValue.panelTransparencia * 100).rounded())) %")
                        Text("\(Int((ajustes.wrappedValue.panelTransparencia * 100).rounded())) %")
                            .font(.caption).monospacedDigit()
                    }
                }
            }
            .padding(16)
            }
            // El tamaño del panel de este juego manda también
            // sobre el juego real, no solo en la vista previa.
            .frame(maxWidth: .infinity,
                   minHeight: ventana.size.height
                       * CGFloat(juego?.ajustes.panelTamano ?? 0.38),
                   maxHeight: ventana.size.height * 0.92,
                   alignment: .topLeading)
            .background(tema.tarjeta.opacity(
                juego?.ajustes.panelTransparencia ?? 0.92))
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .padding(.leading, 10 + AreaSeguraVentana.insets.leading)
            .padding(.trailing, 10 + AreaSeguraVentana.insets.trailing)
            .padding(.bottom, 10 + AreaSeguraVentana.insets.bottom)
        }
        }
        .task {
            _ = CompanionRuntime.hapticoPendiente()
            CompanionRuntime.presente(
                faseEscena == .active)
            while !Task.isCancelled {
                guard UIApplication.shared.applicationState == .active
                else {
                    frame = nil
                    sinFrame = 0
                    soltarToquePanel(&toquePuesto)
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                if let nuevo = CompanionRuntime.frame() {
                    frame = nuevo
                    sinFrame = 0
                } else {
                    // Como en la vista previa: a los ~2 s
                    // sin frame del runtime, el último no
                    // se queda pintado ni tocable.
                    sinFrame += 1
                    if sinFrame > 20 {
                        frame = nil
                        soltarToquePanel(&toquePuesto)
                    }
                }
                CompanionRuntime.tocarHaptico(
                    vibracionApp: tienda.ajustes.vibracionApp)
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        .onDisappear {
            soltarToquePanel(&toquePuesto)
            CompanionRuntime.presente(false)
        }
        .onChange(of: juegoID) { _, _ in
            soltarToquePanel(&toquePuesto)
            frame = nil; sinFrame = 0 // (r67)
        }
        .onChange(of: faseEscena) { _, nueva in
            // Como en la vista previa: sin esperar a
            // que el bucle itere en fondo (puede
            // quedar suspendido), el frame de antes
            // de salir no se pinta ni se toca al
            // volver.
            if nueva != .active {
                frame = nil
                sinFrame = 0
                soltarToquePanel(&toquePuesto)
            }
            // Como en la previa: presente solo en activa.
            CompanionRuntime.presente(nueva == .active)
        }
    }

    private func tocar(_ punto: CGPoint, en tamano: CGSize,
                       frame: UIImage, abajo: Bool) {
        let enFrame = toquePanelCompanion(
            punto, en: tamano, frame: frame, abajo: abajo)
        toquePuesto = abajo ? enFrame : nil
    }
}

/// Menú rápido con raíl de pestañas del original, en el orden de
/// PestanasEnJuego.orden: Peanuts, Rendimiento, Pantalla,
/// [Trucos], [Mods], [amiibo], [Jugadores], Controles y Ajustes
/// del menú (General). Trucos/Mods solo si hay algo que mostrar
/// y ni el global «Pestaña de mods» ni el «Mostrar en el
/// juego» de este juego lo esconden (ModsTab.wanted), amiibo
/// solo encendido en un juego que lo usa (AmiiboTab.wanted) y
/// Jugadores con sala local en curso o juego enlazado.
struct MenuRapidoView: View {
    @EnvironmentObject var tienda: Tienda
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    let juegoID: String
    var abrirCompanion: () -> Void = {}
    /// true sobre la ventana real: los cambios que el motor
    /// relee se aplican en vivo (PuenteMotor.aplicarEnVivo) y
    /// Rendimiento muestra los contadores reales. En la vista
    /// previa todo queda guardado para el arranque, sin fingir.
    var enMarcha = false
    /// Cierra el menú: sin esto, sobre el juego real no
    /// había forma de salir de él (los botones de borde
    /// quedan bajo la zona oscurecida y el menú no traía
    /// cierre propio); tocar fuera también cierra.
    var cerrar: () -> Void = {}
    @State private var pestana = "Peanuts"
    @State private var notaTrucos: String?
    @State private var notaMods: String?
    @State private var notaJugadores: String?
    @State private var notaAmiibo: String?
    /// Sobre el juego real es el medidor del overlay
    /// (compartido): dos MedidorFotogramas eran dos
    /// display links leyendo el mismo contador y
    /// publicando por separado con el menú abierto
    /// (r34; nombrado en r33). En la vista previa es
    /// uno propio que nunca arranca («—»).
    @ObservedObject var medidor = MedidorFotogramas()
    @ObservedObject private var redLocal = RedLocalBonjour.compartida
    /// Destino abierto en hoja: sobre el juego real no hay
    /// pila de navegación (la ventana es una pantalla
    /// completa sin NavigationStack) y los NavigationLink
    /// de Local/editor/colección eran botones muertos;
    /// en la vista previa empujaban y aquí no hacían nada.
    @State private var destinoHoja: DestinoHoja?

    enum DestinoHoja: String, Identifiable {
        case local, editorTactil, coleccionAmiibo
        var id: String { rawValue }
    }

    /// Soporte amiibo y sala son del proceso (r68):
    /// desde la previa/segunda ventana de otro juego
    /// se colocaba/quitaba/expulsaba en la partida
    /// que corre, como ya guardaba la colección.
    private var otroJuegoEnMarcha: Bool {
        if let enMarcha = ArranqueJuego.juegoEnMarchaID {
            return enMarcha != juegoID
        }
        return false
    }

    /// Puerta exacta (r79): imports nn::ldn y fila
    /// local_play != "0" (LocalRed.ofreceLocal).
    private var ofreceLocal: Bool {
        guard let juego = tienda.biblioteca.first(
            where: { $0.id == juegoID }) else {
            return false
        }
        return LocalRed.ofreceLocal(
            juegoID: juegoID,
            localPlay: juego.catalogo.localPlay)
    }

    /// DM_COOP manual no-«auto» en el arranque de
    /// este juego: cancela el ready (sin pestaña
    /// Jugadores ni entrada Local en este menú).
    /// Solo del juego en marcha: la previa de otro
    /// no hereda la cancelación del que corre.
    private var coopCancela: Bool {
        ArranqueJuego.juegoEnMarchaID == juegoID
            && ArranqueJuego.coopManualCancelaLocal
    }

    private var listoLocal: Bool {
        ofreceLocal && !coopCancela
    }

    /// Sala preparada DE ESTE juego (r80): el estado
    /// es global y la previa de otro juego heredaba
    /// pestaña Jugadores y cartel de anfitrión de la
    /// sala ajena. Armado vigente de este título, o
    /// ninguno vigente (preparada propia caducada,
    /// que Local limpia al abrirse).
    private var salaPreparadaDeEsteJuego: Bool {
        tienda.superficie.local.salaPreparada
            && (LocalRed.anfitrionArmado(titleID: juegoID)
                || !LocalRed.hayAnfitrionArmado())
    }

    private var pestanas: [String] {
        // ModsTab.wanted del original: el global «Pestaña de
        // mods» Y el «Mostrar en el juego» de este juego
        // mandan sobre las dos mitades (Trucos y Mods); sin
        // eso, apagar el global escondía Mods pero Trucos
        // seguía en el menú rápido y se podía tocar en el
        // juego contra lo apagado.
        let mostrarTrucosMods = tienda.ajustes.pestanaMods
            && (tienda.biblioteca.first { $0.id == juegoID }?
                .ajustes.mostrarTrucosModsEnJuego ?? true)
        let hayTrucos = mostrarTrucosMods
            && tienda.superficie.trucos.contains {
                $0.juegoID == juegoID
            }
        let hayMods = mostrarTrucosMods
            && tienda.superficie.mods.contains { $0.juegoID == juegoID }
        // «unirse» guardado de una sesión anterior no basta:
        // la unión armada caduca a los 2 minutos y es por
        // título; sin vigencia no hay pestaña Jugadores.
        // Ready (r79): este juego en marcha y
        // ofrecido ya tiene pestaña Jugadores sin
        // sala preparada, como el original; y la
        // cancelación manual la quita entera,
        // también con sala/unión/linkPlay.
        let listoReady = ArranqueJuego
                .juegoEnMarchaID == juegoID && ofreceLocal
        let hayJugadores = !coopCancela
            && (salaPreparadaDeEsteJuego
            || (tienda.superficie.local.rol == "unirse"
                && LocalRed.hayUnionArmada(
                    titleID: juegoID,
                    endpointTexto:
                        tienda.superficie.local.endpointUnion))
            || (!otroJuegoEnMarcha
                && LocalRed.salaDelMotor() != nil)
            || listoReady
            || (tienda.biblioteca.first { $0.id == juegoID }?
                .ajustes.linkPlay ?? false))
        // AmiiboTab.wanted: la pestaña amiibo solo sale con
        // amiibo encendido para este juego (elección o
        // global) y en un juego que lo usa; apagado, la
        // pestaña seguía ofreciendo la colección y el
        // soporte contra lo apagado. Encenderlo va desde
        // la página del juego, como en el original.
        // En marcha manda el PN_AMIIBO efectivo del
        // arranque (r80): cambiar la elección en el
        // menú es para el próximo arranque y no
        // esconde el soporte en curso, y un manual
        // «=1»/«=0» manda sobre el toggle. En la
        // previa, la elección guardada.
        let amiiboEncendido = enMarcha
            && ArranqueJuego.juegoEnMarchaID == juegoID
            ? ArranqueJuego.amiiboEnArranque == "1"
            : (tienda.biblioteca.first { $0.id == juegoID }?
                .ajustes.amiiboEfectivo(
                    global: tienda.ajustes.amiiboGlobal)
                ?? false)
        let hayAmiibo = AmiiboBase.usaAmiibo(titleID: juegoID)
            && amiiboEncendido
        return PestanasEnJuego.orden(
            trucos: hayTrucos, mods: hayMods,
            amiibo: hayAmiibo,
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
            // Desplazable: con todas las pestañas el raíl
            // mide ~512 pt y en horizontal (el juego va en
            // horizontal) Controles y Ajustes del menú
            // quedaban fuera, intocables.
            ScrollView(showsIndicators: false) {
            VStack(spacing: 4) {
                Button { cerrar() } label: {
                    Image(systemName: "xmark")
                        .frame(width: 62)
                        .frame(minHeight: 44)
                        .foregroundStyle(.secondary)
                }
                .accessibilityLabel("Cerrar menú rápido")
                ForEach(pestanas, id: \.self) { nombre in
                    Button {
                        pestana = nombre
                        // Solo el toque guarda la última
                        // pestaña: el onChange también
                        // disparaba con el repliegue a
                        // Peanuts cuando la guardada no
                        // existía en este juego y la
                        // preferencia se perdía (r35).
                        tienda.ajustes.ultimaPestanaEnJuego = nombre
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: Self.iconos[nombre] ?? "circle")
                            // caption2 sigue a Dynamic Type;
                            // el 8 fijo no crecía nunca.
                            Text(nombre).font(.caption2)
                                .multilineTextAlignment(.center)
                        }
                        .frame(width: 62)
                        .frame(minHeight: 52)
                        .foregroundStyle(pestana == nombre
                                         ? tema.acento : .secondary)
                        .background(pestana == nombre
                                    ? tema.acento.opacity(0.15)
                                    : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityAddTraits(
                        pestana == nombre
                            ? AccessibilityTraits(
                                [.isButton, .isSelected])
                            : .isButton)
                }
            }
            .padding(.vertical, 10)
            }
            .fixedSize(horizontal: true, vertical: false)
            Divider()
            Form { contenido }.temaFormulario()
                .scrollDismissesKeyboard(.interactively)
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
        .onChange(of: pestanas) { _, nuevas in
            if !nuevas.contains(pestana) { pestana = "Peanuts" }
        }
        // Sin parar al desaparecer: en marcha el medidor
        // es del overlay y sigue con la píldora tras
        // cerrar el menú; en la previa nunca arrancó.
        .onChange(of: juegoID) { _, _ in
            // Notas/hoja del juego anterior (r67).
            notaTrucos = nil; notaMods = nil
            notaJugadores = nil; notaAmiibo = nil
            destinoHoja = nil
        }
        .sheet(item: $destinoHoja) { destino in
            NavigationStack {
                Group {
                    switch destino {
                    case .local:
                        LocalView(juegoID: juegoID)
                    case .editorTactil:
                        EditorTactilView(juegoID: juegoID)
                    case .coleccionAmiibo:
                        AmiiboColeccionView(juegoID: juegoID)
                    }
                }
                // Identidad por juego (r69): la hoja se
                // identifica solo por destino y al cambiar
                // de juego con ella abierta el contenido
                // se re-renderizaba con el juego nuevo y
                // el estado del anterior (el borrador de
                // nombre de Local se confirmaba sobre el
                // usuario del otro juego al salir); el
                // onChange que la cierra corre después.
                .id(juegoID)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Cerrar") { destinoHoja = nil }
                    }
                }
            }
            .environmentObject(tienda)
        }
        .onChange(of: tienda.biblioteca.first { $0.id == juegoID }?.ajustes) {
            antes, despues in
            guard enMarcha, let antes, let despues else { return }
            aplicarEnVivo(antes: antes, despues: despues)
        }
        .onChange(of: tienda.ajustes) { antes, despues in
            guard enMarcha else { return }
            if antes.tamanoPantalla != despues.tamanoPantalla
                || antes.posicionPantalla != despues.posicionPantalla {
                // El Predeterminado global solo manda si este
                // juego no fijó su Display.
                let propio = tienda.biblioteca
                    .first { $0.id == juegoID }?.ajustes
                aplicarViewport(
                    tamano: propio?.tamanoPantallaEleccion
                        ?? despues.tamanoPantalla,
                    posicion: propio?.posicionPantallaEleccion
                        ?? despues.posicionPantalla)
            }
            if antes.overlay != despues.overlay,
               ArranqueJuego.overlayManual == nil {
                PuenteMotor.aplicarEnVivo(
                    clave: "DM_OVERLAY",
                    valor: despues.overlay == "Apagado" ? "0" : "1")
            }
        }
    }

    private func aplicarViewport(tamano: Double, posicion: String) {
        let personalizado = tamano < 1 || posicion != "Centro"
        PuenteMotor.aplicarEnVivo(
            clave: "DM_VIEWPORT_CUSTOM",
            valor: personalizado ? "1" : "0")
        PuenteMotor.aplicarEnVivo(
            clave: "DM_VIEWPORT_SCALE",
            valor: formatoJava(max(0.6, tamano), 2,
                               coma: false))
        PuenteMotor.aplicarEnVivo(
            clave: "DM_VIEWPORT_Y",
            valor: posicion == "Arriba" ? "-1"
                : posicion == "Abajo" ? "1" : "0")
    }

    /// Lo que el motor relee con el juego en marcha, al instante;
    /// el resto de campos se guarda y manda en el próximo
    /// arranque (la pantalla lo dice en cada sección).
    private func aplicarEnVivo(antes: AjustesJuego,
                               despues: AjustesJuego) {
        if antes.limiteFps != despues.limiteFps {
            // Volver a Predeterminado en vivo es el defecto
            // del perfil, no «sin límite»: si no, tocar el
            // menú y deshacer dejaba Animal Crossing a 30
            // hasta el próximo arranque. Y no solo el
            // límite: las líneas compañeras del arranque
            // (present, objetivo, hz, desacoplado del Game
            // owned) se reaplican con el estado nuevo y
            // las que el estado nuevo ya no emite se
            // devuelven a su valor de arranque; aplicar
            // solo DM_FPS_LIMIT dejaba, p. ej., el present
            // a tick de pantalla sin tope al pasar a «El
            // del juego» en un solo-presenta.
            let catalogo = tienda.biblioteca
                .first { $0.id == juegoID }?.catalogo
            let hz = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first?.screen.maximumFramesPerSecond ?? 0
            let lineasAntes = CatalogoInterruptores.lineasFps(
                juego: antes, catalogo: catalogo,
                global: tienda.ajustes, hzPantalla: hz)
            let lineasDespues = CatalogoInterruptores
                .lineasFps(juego: despues, catalogo: catalogo,
                           global: tienda.ajustes,
                           hzPantalla: hz)
            var aplicadas: Set<String> = []
            for (clave, valor) in lineasDespues {
                PuenteMotor.aplicarEnVivo(clave: clave,
                                          valor: valor)
                aplicadas.insert(clave)
            }
            // Sin línea nueva de límite (Predeterminado sin
            // defecto ni global): el del juego, como al
            // arrancar no se escribiría nada y mandaría el
            // objetivo del perfil.
            if !aplicadas.contains("DM_FPS_LIMIT") {
                PuenteMotor.aplicarEnVivo(clave: "DM_FPS_LIMIT",
                                          valor: "0")
                aplicadas.insert("DM_FPS_LIMIT")
            }
            for (clave, _) in lineasAntes
            where !aplicadas.contains(clave) {
                let restaurado: String
                switch clave {
                case "DM_FPS_TARGET":
                    restaurado = "\(catalogo?.fpsObjetivoPerfil ?? 0)"
                case "DM_PRESENT_INTERVAL":
                    restaurado = catalogo?.fpsSoloPresenta
                        == true ? "display" : "game"
                case "DM_PRESENT_HZ", "DM_VSYNC_HZ":
                    restaurado = "60"
                case "DM_FPS_DECOUPLE":
                    restaurado = despues.velocidadCompleta
                        ? "1" : "0"
                default:
                    continue
                }
                PuenteMotor.aplicarEnVivo(clave: clave,
                                          valor: restaurado)
            }
        }
        if antes.mantener60 != despues.mantener60 {
            PuenteMotor.aplicarEnVivo(clave: "DM_FPS_HOLD60",
                                      valor: despues.mantener60 ? "1" : "0")
        }
        if antes.velocidadCompleta != despues.velocidadCompleta {
            // Con «El del juego» efectivo manda el Game
            // owned (DM_FPS_DECOUPLE=0 de lineasFps):
            // encender velocidad completa en vivo lo
            // deshacía y el juego quedaba desacoplado sin
            // límite hasta el próximo arranque.
            let catalogo = tienda.biblioteca
                .first { $0.id == juegoID }?.catalogo
            let owned = catalogo.map {
                $0.limiteFpsEfectivo(
                    eleccion: despues.limiteFps,
                    global: tienda.ajustes
                        .limiteFpsGlobal) == 0
                    && ($0.esLimitadoPerfil
                        || $0.fpsObjetivoPerfil > 0
                        || $0.fpsSoloPresenta)
            } ?? false
            PuenteMotor.aplicarEnVivo(
                clave: "DM_FPS_DECOUPLE",
                valor: owned || !despues.velocidadCompleta
                    ? "0" : "1")
        }
        if antes.modoConsola != despues.modoConsola {
            // Efectivo con perfil (ScreenMode): volver a
            // Predeterminado aplica global o defecto del
            // juego en vivo, y un fijo no se pisa (r71).
            let catalogo = tienda.biblioteca
                .first { $0.id == juegoID }?.catalogo
            let modo = catalogo?.modoConsolaEfectivo(
                eleccion: despues.modoConsola,
                global: tienda.ajustes
                    .modoConsolaGlobalEleccion)
                ?? despues.modoConsola
                ?? tienda.ajustes.modoConsolaGlobalEleccion
            if let modo {
                PuenteMotor.aplicarEnVivo(
                    clave: "DM_OPMODE",
                    valor: modo == .sobremesa ? "1" : "0")
            }
        }
        if antes.vibracion != despues.vibracion {
            PuenteMotor.aplicarEnVivo(clave: "DM_RUMBLE",
                                      valor: despues.vibracion ? "1" : "0")
        }
        if antes.tamanoPantallaEleccion
            != despues.tamanoPantallaEleccion
            || antes.posicionPantallaEleccion
                != despues.posicionPantallaEleccion {
            aplicarViewport(
                tamano: despues.tamanoPantallaEleccion
                    ?? tienda.ajustes.tamanoPantalla,
                posicion: despues.posicionPantallaEleccion
                    ?? tienda.ajustes.posicionPantalla)
        }
        if antes.sensibilidadMovimiento != despues.sensibilidadMovimiento {
            PuenteMotor.aplicarEnVivo(
                clave: "DM_MOTION_SENS",
                valor: formatoJava(
                    despues.sensibilidadMovimiento, 2,
                    coma: false))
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
                    formatoJava($0, 1) + " ms"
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
                // Predeterminado de verdad (-1 = sin
                // elección): el picker enseñaba el efectivo
                // como si fuera elección expresa y no dejaba
                // volver a Predeterminado desde el menú; una
                // elección vieja fuera de lo ofrecido salía
                // en blanco. Sin elección, o con una ya no
                // ofrecida, marca Predeterminado.
                Picker("Límite de fps", selection: Binding<Int>(
                    get: { tienda.biblioteca
                            .first { $0.id == juegoID }?.catalogo
                            .limiteFpsValido(
                                ajustes.wrappedValue.limiteFps)
                        ?? (tienda.biblioteca
                                .first { $0.id == juegoID }
                                == nil
                            ? ajustes.wrappedValue.limiteFps
                            : nil)
                        ?? -1 },
                    set: { ajustes.wrappedValue.limiteFps =
                        $0 < 0 ? nil : $0 })) {
                    Text("Predeterminado ("
                         + (tienda.biblioteca
                                .first { $0.id == juegoID }?
                                .catalogo
                                .limiteFpsEfectivo(
                                    eleccion: nil,
                                    global: tienda.ajustes
                                        .limiteFpsGlobal)
                                .map {
                                    $0 == 0 ? "el del juego"
                                        : "\($0)"
                                }
                            // Sin defecto ni global manda
                            // el objetivo del perfil, o 60
                            // (targetDefault, r63): el menú
                            // decía «el del juego» donde la
                            // página ya decía 60 (r64).
                            // Con el número, como la página:
                            // «el del juego» a secas escondía
                            // el objetivo del perfil (r65).
                            ?? ((tienda.biblioteca
                                    .first { $0.id == juegoID }?
                                    .catalogo.fpsObjetivoPerfil
                                    ?? 0) > 0
                                ? "el del juego (\(tienda.biblioteca.first { $0.id == juegoID }?.catalogo.fpsObjetivoPerfil ?? 0) fps de su perfil)"
                                : "60"))
                         + ")").tag(-1)
                    Text("El del juego").tag(0)
                    ForEach(tienda.biblioteca
                                .first { $0.id == juegoID }?
                                .catalogo.limitesFpsOfrecidos
                            ?? [15, 20, 30, 40, 45, 60],
                            id: \.self) { limite in
                        Text(JuegoCatalogo.etiquetaLimite(
                            limite,
                            hz: UIScreen.main
                                .maximumFramesPerSecond))
                            .tag(limite)
                    }
                }
                Toggle("Mantener 60 fps", isOn: ajustes.mantener60)
                Toggle("Velocidad completa", isOn: ajustes.velocidadCompleta)
                // Predeterminado propio en estos pickers,
                // como el de fps de r24 y el SidePanel del
                // original: enseñaban el efectivo global
                // como elección expresa y tocarlo la fijaba
                // sin vuelta atrás desde el menú.
                if tienda.biblioteca
                    .first(where: { $0.id == juegoID })?
                    .catalogo.modoConsolaFijo == true {
                    LabeledContent(
                        "Modo consola",
                        value: "Portátil (lo necesita)")
                } else {
                    Picker("Modo consola",
                           selection: Binding<String>(
                        get: { ajustes.wrappedValue.modoConsola?
                            .rawValue ?? "" },
                        set: { ajustes.wrappedValue.modoConsola =
                            AjustesJuego.ModoConsola(
                                rawValue: $0)
                        })) {
                        Text("Predeterminado ("
                             + (tienda.ajustes
                                    .modoConsolaGlobalEleccion?
                                    .rawValue
                                ?? tienda.biblioteca
                                    .first {
                                        $0.id == juegoID
                                    }?.catalogo
                                    .modoConsolaDefecto.rawValue
                                ?? "el de cada juego")
                             + ")").tag("")
                        ForEach(AjustesJuego.ModoConsola
                                    .allCases, id: \.self) {
                            Text($0.rawValue).tag($0.rawValue)
                        }
                    }
                }
                Picker("Escala", selection: Binding<Double>(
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
                Picker("Reescalador", selection: Binding<String>(
                    get: { ajustes.wrappedValue.reescalador?
                        .rawValue ?? "" },
                    set: { ajustes.wrappedValue.reescalador =
                        Reescalador(rawValue: $0) })) {
                    Text("Predeterminado ("
                         + tienda.ajustes.reescaladorGlobal
                             .rawValue
                         + ")").tag("")
                    ForEach(Reescalador.allCases, id: \.self) {
                        Text($0.rawValue).tag($0.rawValue)
                    }
                }
                Picker("Nitidez", selection: Binding<Double>(
                    get: { ajustes.wrappedValue.nitidezEleccion
                        ?? -2 },
                    set: { ajustes.wrappedValue
                        .nitidezEleccion = $0 == -2 ? nil : $0 })) {
                    Text("Predeterminado ("
                         + (Nitidez.pasos.first {
                                $0.valor == tienda.ajustes
                                    .nitidezGlobal
                            }?.nombre ?? "Predeterminada")
                         + ")").tag(-2.0)
                    ForEach(Array(Nitidez.pasos.enumerated()),
                            id: \.offset) { _, paso in
                        Text(paso.nombre).tag(paso.valor)
                    }
                }
                // Por rango, como el original, no un interruptor.
                Picker("Resolución dinámica", selection: Binding<Int>(
                    get: { ajustes.wrappedValue
                        .resolucionDinamicaIndice ?? -1 },
                    set: { ajustes.wrappedValue
                        .resolucionDinamicaIndice =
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
                Toggle("Generación de fotogramas",
                       isOn: Binding<Bool>(
                        get: { ajustes.wrappedValue
                            .generacionFotogramasEleccion
                            ?? tienda.ajustes
                                .generacionFotogramasGlobal },
                        set: { ajustes.wrappedValue
                            .generacionFotogramasEleccion = $0 }))
                if ajustes.wrappedValue
                    .generacionFotogramasEleccion != nil {
                    Button("Generación: Predeterminado ("
                           + (tienda.ajustes
                                  .generacionFotogramasGlobal
                              ? "activada" : "apagada")
                           + " en todos los juegos)") {
                        ajustes.wrappedValue
                            .generacionFotogramasEleccion = nil
                    }
                }
                Toggle("Ahorro de RAM", isOn: ajustes.ahorroRAM)
                Toggle("Usar núcleos rápidos",
                       isOn: Binding<Bool>(
                        get: { ajustes.wrappedValue
                            .nucleosRapidosEleccion
                            ?? tienda.ajustes.nucleosRapidosGlobal },
                        set: { ajustes.wrappedValue
                            .nucleosRapidosEleccion = $0 }))
                if ajustes.wrappedValue
                    .nucleosRapidosEleccion != nil {
                    Button("Núcleos rápidos: Predeterminado ("
                           + (tienda.ajustes.nucleosRapidosGlobal
                              ? "activado" : "apagado")
                           + " en todos los juegos)") {
                        ajustes.wrappedValue
                            .nucleosRapidosEleccion = nil
                    }
                }
                Text(enMarcha
                     ? "En vivo: límite de fps con su present/objetivo (90/120 necesitan reiniciar para el ritmo de pantalla), mantener 60, velocidad completa y modo consola. La variante de fps/aspecto del pack, la escala, el reescalador, la resolución dinámica y la generación de fotogramas mandan en el próximo arranque. Escala mayor de 1×, bilineal interno y vecino más cercano no tienen lector en iOS; ahorro de RAM tampoco (sin lector en iOS) y los núcleos rápidos ya van por la prioridad del motor."
                     : "Al jugar: límite de fps, mantener 60, velocidad completa y modo consola aplican en vivo; escala (solo bajar de 1×), reescalador MetalFX, resolución dinámica y generación de fotogramas se escriben en el env de arranque. Escala mayor de 1×, bilineal interno, vecino más cercano y ahorro de RAM no tienen lector en iOS.")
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
            if enMarcha, let manual = ArranqueJuego.overlayManual {
                Text(manual
                     ? "DM_OVERLAY=1 mantiene la superposición activa. Si eliges Apagado, se usa Completo en esta partida."
                     : "DM_OVERLAY=0 mantiene la superposición oculta en esta partida.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
            Text("Píldora sobre el juego real: Mínimo fps; Normal añade estado térmico; Completo añade gráfico, 1 % más bajo, batería y RAM (el tiempo por fotograma va en Rendimiento, no en la píldora). «Mostrar fps» apaga solo la línea de fps. Personalizado enseña las líneas elegidas arriba. DM_OVERLAY=0 en el catálogo la esconde. iOS no da grados del procesador ni carga de GPU.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Imagen") {
            // Display y CRT de este juego, como el original:
            // antes esta pestaña cambiaba los globales y el
            // tamaño elegido para un juego encogía todos.
            // Sin elección manda el Predeterminado de Ajustes.
            Picker("Forma", selection: Binding<String>(
                get: { tienda.biblioteca.first { $0.id == juegoID }?
                    .ajustes.formaPantallaEleccion ?? "" },
                set: { nuevo in
                    if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                        ajustes.wrappedValue
                            .formaPantallaEleccion =
                            nuevo.isEmpty ? nil : nuevo
                    } else if !nuevo.isEmpty {
                        tienda.ajustes.formaPantalla = nuevo
                    }
                })) {
                Text("Predeterminado ("
                     + tienda.ajustes.formaPantalla
                     + ")").tag("")
                ForEach(["Ajustar", "Estirar"], id: \.self) {
                    Text($0).tag($0)
                }
                // Rellenar solo existe en juegos con plan de
                // aspecto: no se ofrece, como en Ajustes.
                if (tienda.biblioteca.first { $0.id == juegoID }?
                    .ajustes.formaPantallaEleccion
                    ?? tienda.ajustes.formaPantalla) == "Rellenar" {
                    Text("Rellenar (guardado, sin efecto en iOS)")
                        .tag("Rellenar")
                }
            }
            HStack {
                Text("Tamaño")
                Slider(value: Binding<Double>(
                    get: { TamanoImagen.normalizado(
                        tienda.biblioteca.first { $0.id == juegoID }?
                            .ajustes.tamanoPantallaEleccion
                            ?? tienda.ajustes.tamanoPantalla) },
                    set: { nuevo in
                        let valor = TamanoImagen.normalizado(nuevo)
                        if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                            ajustes.wrappedValue
                                .tamanoPantallaEleccion = valor
                        } else {
                            tienda.ajustes.tamanoPantalla = valor
                        }
                    }), in: 0.5...1.0, step: 0.05)
                    .accessibilityLabel("Tamaño de la imagen")
                    .accessibilityValue(
                        "\(Int(TamanoImagen.normalizado(tienda.biblioteca.first { $0.id == juegoID }?.ajustes.tamanoPantallaEleccion ?? tienda.ajustes.tamanoPantalla) * 100))%")
                Text("\(Int(TamanoImagen.normalizado(tienda.biblioteca.first { $0.id == juegoID }?.ajustes.tamanoPantallaEleccion ?? tienda.ajustes.tamanoPantalla) * 100))%")
                    .monospacedDigit()
            }
            if tienda.biblioteca.first { $0.id == juegoID }?
                .ajustes.tamanoPantallaEleccion != nil {
                Button("Predeterminado ("
                       + "\(Int(TamanoImagen.normalizado(tienda.ajustes.tamanoPantalla) * 100))%)") {
                    if let ajustes = tienda
                        .ajustesDeJuego(id: juegoID) {
                        ajustes.wrappedValue
                            .tamanoPantallaEleccion = nil
                    }
                }
            }
            Picker("Posición", selection: Binding<String>(
                get: { tienda.biblioteca.first { $0.id == juegoID }?
                    .ajustes.posicionPantallaEleccion ?? "" },
                set: { nuevo in
                    if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                        ajustes.wrappedValue
                            .posicionPantallaEleccion =
                            nuevo.isEmpty ? nil : nuevo
                    } else if !nuevo.isEmpty {
                        tienda.ajustes.posicionPantalla = nuevo
                    }
                })) {
                Text("Predeterminado ("
                     + tienda.ajustes.posicionPantalla
                     + ")").tag("")
                ForEach(["Centro", "Arriba", "Abajo"], id: \.self) {
                    Text($0).tag($0)
                }
            }
            Picker("Filtro CRT", selection: Binding<Int>(
                get: { tienda.biblioteca.first { $0.id == juegoID }?
                    .ajustes.filtroCRTModo ?? -1 },
                set: { nuevo in
                    if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                        ajustes.wrappedValue.filtroCRTModo =
                            nuevo < 0 ? nil : nuevo
                    } else if nuevo >= 0 {
                        tienda.ajustes.filtroCRTModo = nuevo
                    }
                })) {
                Text("Predeterminado ("
                     + FiltroCRT.texto(
                         tienda.ajustes.filtroCRTModo)
                     + ")").tag(-1)
                ForEach(Array(FiltroCRT.modos.enumerated()),
                        id: \.offset) { indice, nombre in
                    Text(nombre).tag(indice)
                }
            }
            Text("Forma, tamaño, posición y filtro CRT son de este juego; sin elección manda el Predeterminado de Ajustes. Tamaño y posición aplican en vivo (viewport del front, escala 0,6–1). Forma Estirar/Rellenar y filtro CRT son del present Vulkan de Android (DM_VK_CRT): en iOS no tienen lector y no cambian la imagen; rellenar de verdad es «Forma de la pantalla» en Relación de aspecto de su página, en los juegos con plan o cámara.")
                .font(.caption).foregroundStyle(.secondary)
            // Misma puerta que sesión/borde (r68):
            // incondicional era botón muerto sin
            // «Panel en el juego» y abría contra el
            // companion apagado de este juego.
            if tienda.ajustes.panelEnJuego
                && (enMarcha
                    ? ArranqueJuego
                        .companionEnArranque != "off"
                    : tienda.biblioteca.first(where: {
                        $0.id == juegoID
                    })?.ajustes.panelCompanion == true) {
                Button("Abrir panel companion") {
                    abrirCompanion()
                }
            } else {
                Text("El panel companion está apagado "
                     + "para este juego o en Ajustes › "
                     + "Controles.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
                    // El valor de la fila ya viene de la
                    // lista de este render; buscarlo otra
                    // vez escaneaba hasta 10.000 trucos por
                    // fila visible en cada publicación del
                    // medidor (4/s con el menú abierto).
                    Toggle(truco.nombre, isOn: Binding<Bool>(
                        get: { truco.activado },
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
            // La clave del archivo fusionado, no el nombre
            // crudo: con nombres que se limpian igual, el
            // puente encendía otro truco en vivo.
            let codigo = ModsYTrucosAplicados.claveEnVivo(
                trucoID: truco.id, tienda: tienda,
                juegoID: juegoID).map {
                ModsYTrucosAplicados.aplicarTrucoEnVivo(
                    nombre: $0, activado: activado)
            } ?? -1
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
                    get: { mod.activado },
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
            let sala = otroJuegoEnMarcha
                ? nil : LocalRed.salaDelMotor()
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
                            // Objetivo 44 pt (r91): en el
                            // HStack de la fila, caption.
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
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
            } else if salaPreparadaDeEsteJuego {
                Label("\(tienda.superficie.usuarioActivo(paraJuego: juegoID)?.nombre ?? "Jugador 1") (anfitrión)",
                      systemImage: "crown")
                // Veraz: salaPreparada guardada no es anuncio
                // vivo (reapertura de la app, anuncio fallido).
                Text(redLocal.anunciando
                     ? "Sala «\(tienda.superficie.local.nombreSala)» anunciada "
                       + "en tu Wi-Fi. La sala del juego se abre desde su "
                       + "juego local inalámbrico, como en una consola."
                     : "Sala preparada, pero aún no anunciada en tu "
                       + "Wi-Fi: entra en Peanuts Local para anunciarla.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if listoLocal {
                Text("Listo para juego local: crea o únete a una sala en "
                     + "Peanuts Local, o desde el propio juego.")
                    .foregroundStyle(.secondary)
            } else if coopCancela {
                Text("Peanuts Local está cancelado en este arranque "
                     + "por tu línea DM_COOP manual.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Este juego no ofrece Peanuts Local.")
                    .foregroundStyle(.secondary)
            }
            if listoLocal {
                Button("Peanuts Local") { destinoHoja = .local }
            }
        }
    }

    private func expulsarJugador(_ nodo: LocalRed.Nodo) {
        guard !otroJuegoEnMarcha else {
            notaJugadores = "Hay otro juego en marcha "
                + "en este proceso: no se ha expulsado "
                + "a nadie de su sala."
            return
        }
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
            }
            Button("Editar disposición táctil") {
                destinoHoja = .editorTactil
            }
            Text("Vibración y sensibilidad de movimiento aplican en vivo. El mando en pantalla es la disposición guardada del editor, aplicada sobre el juego real e inyectando en el motor; apagado, no se dibuja y todo toque va a la pantalla táctil del juego. La opacidad de aquí sustituye a la de la disposición. Con un mando físico conectado el mando en pantalla se esconde y vuelve al desconectarlo, salvo con Mostrar en Siempre en su disposición. Asignación de botones del mando físico: aún no está en iOS; llega con el mando conectado y el motor, como dice el menú de sesión.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var peanuts: some View {
        // La nota por juego del original (`note_<titleId>`):
        // estaba guardada y decodificada (notaPeanuts) pero
        // ninguna pantalla la enseñaba ni dejaba escribirla,
        // así que una nota traída de Android era invisible
        // y no se podía crear ninguna en iOS (r35).
        if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
            Section("Nota de este juego") {
                TextEditor(text: Binding(
                    get: { ajustes.wrappedValue.notaPeanuts },
                    set: { nuevo in
                        // Mismo tope que al decodificar: pegar
                        // un texto enorme no debe inflar el
                        // estado guardado en cada tecla.
                        // Bytes, como el decode: prefix
                        // contaba caracteres y una nota de
                        // marcas combinadas inflaba el
                        // estado muy por encima del tope.
                        ajustes.wrappedValue.notaPeanuts =
                            textoAcotado(nuevo, maximo: 65_536)
                    }))
                    .frame(minHeight: 80)
                    .accessibilityLabel("Nota de este juego")
                Text("Se guarda solo para este juego, como la nota de la pestaña Peanuts del original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if listoLocal {
            Section("Peanuts Local") {
                Button("Crear o unirse a una sala") {
                    destinoHoja = .local
                }
                Text("Misma Wi-Fi, desde el propio juego, como el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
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
            Button("Colección amiibo") {
                destinoHoja = .coleccionAmiibo
            }
            if otroJuegoEnMarcha {
                Text("Hay otro juego en marcha en este "
                     + "proceso: su soporte amiibo no se "
                     + "toca desde este juego.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if let estado = AmiiboBase.estado() {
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
                    Button("Quitar del soporte") {
                        // Sin nota, el botón era mudo y la
                        // línea «Soporte» seguía diciendo
                        // «con un amiibo» hasta re-renderizar.
                        notaAmiibo = AmiiboBase.quitar()
                            ? "Amiibo quitado del soporte."
                            : "El soporte amiibo del motor no "
                              + "está en esta compilación; no se "
                              + "ha quitado nada."
                    }
                }
            } else {
                Text("El soporte amiibo del motor no está en esta "
                     + "compilación.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let notaAmiibo {
                Text(notaAmiibo)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Cuando el juego busca un amiibo, esta tarjeta lo coloca "
                 + "por software, sin NFC fingido.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func colocarAmiibo(_ amiibo: AmiiboVirtual) {
        guard !otroJuegoEnMarcha else {
            notaAmiibo = "Hay otro juego en marcha en "
                + "este proceso: no se ha colocado nada "
                + "en su soporte."
            return
        }
        let usuario = tienda.superficie.usuarioActivo(paraJuego: juegoID)
        let mii = usuario?.miiID.flatMap { id in
            tienda.superficie.miis.first { $0.id == id }
        }
        // Mismo dueño que en la colección (Amiibo.swift):
        // Mii(nombre:) a secas llevaba otro create ID (o
        // ninguno) y sin campos, y el juego veía otro
        // dueño según desde dónde se colocara.
        let miiHex = MiiCharInfo.hex(MiiCharInfo.charInfo(
            de: mii ?? MiiCharInfo.dueno(
                nombre: usuario?.nombre ?? "Jugador 1",
                usuarioID: usuario?.id)))
        guard let descripcion = AmiiboBase.descripcion(
            amiibo: amiibo, titleID: juegoID, miiHex: miiHex)
        else {
            notaAmiibo = "«\(amiibo.nombre)» no tiene ID de "
                + "amiibo: elige uno de la lista o importa tu "
                + ".bin para colocarlo."
            return
        }
        // El código manda, como en la colección: sin esto
        // el botón no decía nada si no se colocaba.
        switch AmiiboBase.colocar(descripcion) {
        case 1:
            notaAmiibo = "«\(amiibo.nombre)» está en el "
                + "soporte y el juego lo lee."
        case 2:
            notaAmiibo = "«\(amiibo.nombre)» queda listo en "
                + "el soporte para cuando el juego lo busque."
        case -1:
            notaAmiibo = "El soporte amiibo del motor no "
                + "está en esta compilación; no se ha "
                + "colocado nada."
        default:
            notaAmiibo = "No se colocó: amiibo tiene que "
                + "estar encendido para este juego desde su "
                + "arranque."
        }
    }

    @ViewBuilder private var ajustesMenu: some View {
        Section("Ajustes del menú") {
            Toggle("Panel en el juego", isOn: $tienda.ajustes.panelEnJuego)
            Toggle("Pestaña de mods", isOn: $tienda.ajustes.pestanaMods)
            Picker("Botón de menú rápido", selection: $tienda.ajustes.botonMenuRapido) {
                ForEach(["Inicio del mando", "− y + mantenidos",
                         "Ambos (como el original)", "Apagado"],
                        id: \.self) {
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
                 + "derecha, en una sola pantalla. Tamaño y texto del "
                 + "menú mandan aquí. Sin efecto en iOS todavía: botón "
                 + "de menú rápido, sonidos de menú y «Un menú a la "
                 + "derecha» se guardan y nada los lee aún.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
