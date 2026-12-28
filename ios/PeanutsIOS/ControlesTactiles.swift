import SwiftUI
import UniformTypeIdentifiers

/// Editor del mando táctil, traducción de `touch/*` del original 0.2.3:
/// cada botón/stick/cruceta por separado (arrastrar, 0,5×–4×, ocultar,
/// resetear), editor sobre rejilla con fondo, modo probar, botones
/// mostrados, Home/Capture opcionales, botones combinados, sticks que
/// nacen bajo el pulgar o giran la cámara, invertir stick derecho,
/// sensibilidad, opacidad/color por botón, cruceta en cruz o separada,
/// háptica con fuerza, ocultar tras no tocar, botón mostrar/ocultar,
/// ajustar a pantalla, espaciado/desplazamiento, rejilla y snap.
/// Layout por juego o global con herencia, compartir `.pnc`, skins.
struct EditorTactilView: View {
    @EnvironmentObject var tienda: Tienda
    /// nil = disposición global; con id = la de ese juego.
    let juegoID: String?
    @State private var seleccionado: String?
    @State private var probando = false
    @State private var aviso: String?
    @State private var selector: SelectorEditor?
    @State private var urlExportacion: URL?
    enum SelectorEditor { case pnc, fondo }

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var esGlobal: Bool { juegoID == nil }
    private var usaGlobal: Bool {
        guard let juegoID else { return false }
        return tienda.superficie.disposicionesPorJuego[juegoID] == nil
    }

    private var disposicion: Binding<DisposicionTactil> {
        Binding(
            get: { tienda.superficie.disposicion(paraJuego: juegoID) },
            set: { nueva in
                if let juegoID {
                    tienda.superficie.disposicionesPorJuego[juegoID] = nueva
                } else {
                    tienda.superficie.disposicionGlobal = nueva
                }
            })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !esGlobal {
                    Toggle("Usar la disposición global", isOn: Binding(
                        get: { usaGlobal },
                        set: { usar in
                            guard let juegoID else { return }
                            if usar {
                                tienda.superficie.disposicionesPorJuego[juegoID] = nil
                            } else {
                                tienda.superficie.disposicionesPorJuego[juegoID] =
                                    tienda.superficie.disposicionGlobal
                            }
                        }))
                    Text(usaGlobal
                         ? "Este juego hereda el mando global, como en el original."
                         : "Este juego tiene su propia disposición.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                lienzo
                HStack {
                    Text(disposicion.wrappedValue.textoMostrados)
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(probando ? "Dejar de probar" : "Probar") {
                        probando.toggle()
                    }
                    Button("Ajustar a pantalla") { ajustarAPantalla() }
                }
                Text("Esta disposición se aplica en el juego real: "
                     + "botones, sticks, cruceta, combinados, tamaño, "
                     + "opacidad y color inyectan en el motor donde "
                     + "los dejes, y los toques fuera de los controles "
                     + "van a la pantalla táctil del juego. Con un mando "
                     + "físico conectado se esconde entero y vuelve al "
                     + "desconectarlo. Inicio abre el menú de sesión y "
                     + "Captura hace la captura: son de la app y no "
                     + "llegan al juego, como en el original. Aún no "
                     + "llega: el aspecto con imágenes (solo Plano/Negrita), "
                     + "turbo/macro/interruptor de un .pnc (se avisa al "
                     + "importar), deslizar el dedo entre botones de la "
                     + "cara sin levantar (cada botón queda bloqueado al "
                     + "bajar), el toque corto sobre un stick flotante "
                     + "como toque de pantalla, y «Ocultar tras no tocar» "
                     + "sin el botón mostrar/ocultar (sin ojo no habría "
                     + "cómo traerlos de vuelta).")
                    .font(.caption).foregroundStyle(.secondary)
                if let seleccionado,
                   let indice = disposicion.wrappedValue.elementos
                       .firstIndex(where: { $0.id == seleccionado }) {
                    editorElemento(indice: indice)
                } else if !probando {
                    Text("Toca un botón para moverlo y cambiarlo. Arrástralo sobre la rejilla.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ajustesGenerales
            }
            .padding(16)
        }
        .background(tema.fondo)
        .navigationTitle(esGlobal ? "Mando en pantalla" : "Editar mando táctil")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Mando táctil", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .fileImporter(isPresented: Binding(
                        get: { selector != nil },
                        set: { if !$0 { selector = nil } }),
                      allowedContentTypes: selector == .fondo ? [.image] : [.item],
                      allowsMultipleSelection: false) { resultado in
            let destino = selector
            selector = nil
            if destino == .fondo {
                let urls: [URL]
                switch resultado {
                case .success(let elegidas): urls = elegidas
                case .failure(let error):
                    // Cancelar no avisa; un fallo real del selector, sí.
                    aviso = mensajeErrorSelector(error, que: "la foto de fondo")
                    return
                }
                guard let url = urls.first else { return }
                let accediendo = url.startAccessingSecurityScopedResource()
                defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
                if let datos = url.datosSiNoPasaDe(5 * 1024 * 1024) {
                    if tienda.guardarFotoFondoEditor(datos: datos) {
                        disposicion.wrappedValue.fondoEditor =
                            "Foto propia"
                    } else {
                        aviso = "La foto se ve ahora, pero no se "
                            + "pudo guardar en el iPhone: al reabrir "
                            + "la app no estará. Comprueba que queda "
                            + "espacio libre."
                    }
                } else {
                    aviso = "Esa imagen no se pudo leer o pesa más de 5 MB."
                }
            } else {
                importar(resultado)
            }
        }
    }

    // MARK: Lienzo del editor

    private var lienzo: some View {
        GeometryReader { geo in
            let fondoOjo: Color = Color.black.opacity(0.45)
            ZStack {
                fondoLienzo
                if disposicion.wrappedValue.rejilla { rejilla(geo.size) }
                ForEach(disposicion.wrappedValue.elementos.filter { $0.visible }) { elemento in
                    botonTactil(elemento, en: geo.size)
                }
                if !disposicion.wrappedValue.botonesCombinados.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(disposicion.wrappedValue.botonesCombinados, id: \.self) {
                            let fondo: Color = Color.black.opacity(0.45)
                            let borde: Color = Color.white.opacity(0.8)
                            Text($0).font(.caption.bold())
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(fondo, in: Capsule())
                                .overlay(Capsule().stroke(borde))
                        }
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height - 24)
                }
                if disposicion.wrappedValue.botonMostrarOcultar {
                    Image(systemName: "eye")
                        .padding(8)
                        .background(fondoOjo, in: Circle())
                        .foregroundStyle(Color.white)
                        .position(x: geo.size.width / 2, y: 22)
                }
            }
            .coordinateSpace(name: "lienzo")
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(tema.bordeTarjeta))
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
    }

    @ViewBuilder private var fondoLienzo: some View {
        switch disposicion.wrappedValue.fondoEditor {
        case "Foto propia":
            if let fotoFondo = tienda.fotoFondoEditor,
               let imagen = UIImage(data: fotoFondo) {
                Image(uiImage: imagen).resizable().scaledToFill()
            } else { Color.black }
        case "Último juego":
            if let juegoID, let datos = tienda.caratulas[juegoID],
               let imagen = UIImage(data: datos) {
                Image(uiImage: imagen).resizable().scaledToFill()
                    .overlay(Color.black.opacity(0.35))
            } else {
                LinearGradient(colors: [.black, tema.tinte],
                               startPoint: .top, endPoint: .bottom)
            }
        default:
            LinearGradient(colors: [.black, tema.tinte],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private func rejilla(_ tamano: CGSize) -> some View {
        Path { camino in
            let pasoX = tamano.width / 12, pasoY = tamano.height / 8
            for i in 1..<12 {
                camino.move(to: CGPoint(x: pasoX * CGFloat(i), y: 0))
                camino.addLine(to: CGPoint(x: pasoX * CGFloat(i), y: tamano.height))
            }
            for i in 1..<8 {
                camino.move(to: CGPoint(x: 0, y: pasoY * CGFloat(i)))
                camino.addLine(to: CGPoint(x: tamano.width, y: pasoY * CGFloat(i)))
            }
        }
        .stroke(Color.white.opacity(0.14), lineWidth: 1)
    }

    private func botonTactil(_ elemento: ElementoTactil, en tamano: CGSize) -> some View {
        let base: CGFloat = elemento.id.hasPrefix("stick") || elemento.id == "cruceta" ? 62 : 46
        let lado = base * CGFloat(elemento.escala)
            * CGFloat(disposicion.wrappedValue.espaciado)
        let x = (CGFloat(elemento.x) + CGFloat(disposicion.wrappedValue.desplazamientoX) * 0.05)
            * tamano.width
        let y = (CGFloat(elemento.y) + CGFloat(disposicion.wrappedValue.desplazamientoY) * 0.05)
            * tamano.height
        // Tipos explícitos y cadena partida (CI #71): la expresión
        // entera atascaba el type-checker de Swift.
        let tamanoFuente: CGFloat = max(CGFloat(11), lado * CGFloat(0.34))
        let peso: Font.Weight = disposicion.wrappedValue.skin == "Negrita"
            ? .heavy : .semibold
        let fuente: Font = .system(size: tamanoFuente, weight: peso)
        let fondo: Color = Color.black.opacity(0.42)
        let elegido: Bool = seleccionado == elemento.id
        let borde: Color = elegido ? tema.primario : colorElemento(elemento)
        let grosor: CGFloat = elegido ? 3 : 1.5
        let opacidad: Double = elemento.opacidad
            * disposicion.wrappedValue.opacidadGlobal
        let posX: CGFloat = min(max(x, lado / 2),
                                max(tamano.width - lado / 2, lado / 2))
        let posY: CGFloat = min(max(y, lado / 2),
                                max(tamano.height - lado / 2, lado / 2))
        let texto = Text(elemento.etiqueta)
            .font(fuente)
            .foregroundStyle(Color.white)
        let circulo = texto
            .frame(width: lado, height: lado)
            .background(fondo, in: Circle())
            .overlay(Circle().stroke(borde, lineWidth: grosor))
        return circulo
            .opacity(opacidad)
            .position(x: posX, y: posY)
            .onTapGesture {
                if probando { vibrarSiToca() } else { seleccionado = elemento.id }
            }
            .gesture(DragGesture(minimumDistance: 2,
                                 coordinateSpace: .named("lienzo"))
                .onChanged { valor in
                    if !probando { mover(elemento.id, a: valor.location, en: tamano) }
                })
    }

    private func colorElemento(_ elemento: ElementoTactil) -> Color {
        switch elemento.color {
        case "Amarillo": return tema.primario
        case "Verde": return tema.hoja
        case "Azul": return .blue
        case "Rosa": return .pink
        default: return .white.opacity(0.8)
        }
    }

    private func mover(_ id: String, a punto: CGPoint, en tamano: CGSize) {
        guard tamano.width > 0, tamano.height > 0,
              let i = disposicion.wrappedValue.elementos.firstIndex(where: { $0.id == id })
        else { return }
        // El dibujo suma el desplazamiento: al guardar hay
        // que restarlo, si no cada arrastre derivaba el botón
        // otro tanto en esa dirección.
        var nx = Double(punto.x / tamano.width)
            - disposicion.wrappedValue.desplazamientoX * 0.05
        var ny = Double(punto.y / tamano.height)
            - disposicion.wrappedValue.desplazamientoY * 0.05
        if disposicion.wrappedValue.snap {
            nx = (nx * 24).rounded() / 24
            ny = (ny * 16).rounded() / 16
        }
        seleccionado = id
        disposicion.wrappedValue.elementos[i].x = min(max(nx, 0.02), 0.98)
        disposicion.wrappedValue.elementos[i].y = min(max(ny, 0.04), 0.96)
    }

    private func vibrarSiToca() {
        guard disposicion.wrappedValue.vibracion, tienda.ajustes.vibracionApp else { return }
        let estilo: UIImpactFeedbackGenerator.FeedbackStyle =
            disposicion.wrappedValue.fuerzaVibracion > 0.66 ? .heavy
            : disposicion.wrappedValue.fuerzaVibracion > 0.33 ? .medium : .light
        UIImpactFeedbackGenerator(style: estilo).impactOccurred()
    }

    private func ajustarAPantalla() {
        disposicion.wrappedValue.espaciado = 1.0
        disposicion.wrappedValue.desplazamientoX = 0
        disposicion.wrappedValue.desplazamientoY = 0
        aviso = "Disposición ajustada a la pantalla."
    }

    // MARK: Editor del elemento elegido

    private func editorElemento(indice: Int) -> some View {
        let elemento = disposicion.wrappedValue.elementos[indice]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Botón \(elemento.etiqueta)").font(.headline)
                Spacer()
                Button("Restablecer") {
                    if let original = DisposicionTactil.elementosPorDefecto
                        .first(where: { $0.id == elemento.id }) {
                        disposicion.wrappedValue.elementos[indice] = original
                    }
                }
                Button("Ocultar") {
                    disposicion.wrappedValue.elementos[indice].visible = false
                    seleccionado = nil
                }
            }
            HStack {
                Text("Tamaño")
                Slider(value: Binding(
                    get: { disposicion.wrappedValue.elementos[indice].escala },
                    set: { disposicion.wrappedValue.elementos[indice].escala = $0 }),
                       in: 0.5...4.0, step: 0.1)
                Text(String(format: "%.1f×", locale: Locale(identifier: "es_ES"),
                            elemento.escala)).monospacedDigit()
            }
            HStack {
                Text("Opacidad")
                Slider(value: Binding(
                    get: { disposicion.wrappedValue.elementos[indice].opacidad },
                    set: { disposicion.wrappedValue.elementos[indice].opacidad = $0 }),
                       in: 0.2...1.0)
            }
            Picker("Color", selection: Binding(
                get: { disposicion.wrappedValue.elementos[indice].color },
                set: { disposicion.wrappedValue.elementos[indice].color = $0 })) {
                ForEach(["Blanco", "Amarillo", "Verde", "Azul", "Rosa"], id: \.self) {
                    Text($0).tag($0)
                }
            }
        }
        .padding(14)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 16))
    }

    // MARK: Ajustes generales del mando

    private var ajustesGenerales: some View {
        VStack(alignment: .leading, spacing: 18) {
            Section("Botones mostrados") {
                ForEach(disposicion.wrappedValue.elementos) { elemento in
                    Toggle(elemento.etiqueta == "−" ? "Botón −"
                           : elemento.etiqueta == "+" ? "Botón +"
                           : elemento.id == "stickL" ? "Stick izquierdo"
                           : elemento.id == "stickR" ? "Stick derecho"
                           : elemento.id == "cruceta" ? "Cruceta"
                           : elemento.id == "home" ? "Inicio"
                           : elemento.id == "capture" ? "Captura"
                           : "Botón \(elemento.etiqueta)",
                           isOn: Binding(
                            get: { disposicion.wrappedValue.elementos
                                .first { $0.id == elemento.id }?.visible ?? false },
                            set: { nuevo in
                                if let i = disposicion.wrappedValue.elementos
                                    .firstIndex(where: { $0.id == elemento.id }) {
                                    disposicion.wrappedValue.elementos[i].visible = nuevo
                                }
                            }))
                }
                Toggle("Cruceta separada", isOn: disposicion.crucetaSeparada)
                Toggle("Botón mostrar/ocultar", isOn: disposicion.botonMostrarOcultar)
            }
            Section("Sticks") {
                Toggle("Los sticks nacen bajo el pulgar",
                       isOn: disposicion.sticksNacenBajoPulgar)
                Toggle("El stick derecho gira la cámara al deslizar",
                       isOn: disposicion.stickDerechoCamara)
                Toggle("Invertir stick derecho", isOn: disposicion.invertirStickDerecho)
                HStack {
                    Text("Sensibilidad de deslizar")
                    Slider(value: disposicion.sensibilidadDeslizar, in: 0.25...2.0)
                }
            }
            Section("Aspecto y háptica") {
                HStack {
                    Text("Opacidad general")
                    Slider(value: disposicion.opacidadGlobal, in: 0.2...1.0)
                }
                Picker("Aspecto", selection: disposicion.skin) {
                    ForEach(["Plano", "Negrita"], id: \.self) { Text($0).tag($0) }
                }
                Text("Aspecto con imágenes (zip o dentro de un .pnc, "
                     + "como en el original): aún no se instala ni se "
                     + "dibuja aquí; si importas un .pnc con imágenes, "
                     + "se te avisa y no se guardan. Plano/Negrita sí "
                     + "mandan ya.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Vibración al pulsar", isOn: disposicion.vibracion)
                if disposicion.wrappedValue.vibracion {
                    HStack {
                        Text("Fuerza")
                        Slider(value: disposicion.fuerzaVibracion, in: 0...1)
                    }
                }
                Picker("Ocultar tras no tocar", selection: disposicion.ocultarTrasSegundos) {
                    Text("Nunca").tag(0)
                    Text("3 segundos").tag(3)
                    Text("5 segundos").tag(5)
                    Text("10 segundos").tag(10)
                }
            }
            Section("Editor") {
                Picker("Fondo", selection: disposicion.fondoEditor) {
                    ForEach(["Oscuro", "Último juego", "Foto propia"], id: \.self) {
                        Text($0).tag($0)
                    }
                }
                Button("Elegir foto de fondo") { selector = .fondo }
                Toggle("Rejilla", isOn: disposicion.rejilla)
                Toggle("Ajustar a la rejilla (snap)", isOn: disposicion.snap)
                HStack {
                    Text("Espaciado")
                    Slider(value: disposicion.espaciado, in: 0.7...1.4)
                }
                HStack {
                    Text("Desplazamiento horizontal")
                    Slider(value: disposicion.desplazamientoX, in: -1...1)
                }
                HStack {
                    Text("Desplazamiento vertical")
                    Slider(value: disposicion.desplazamientoY, in: -1...1)
                }
                Button("Restablecer disposición", role: .destructive) {
                    disposicion.wrappedValue = DisposicionTactil()
                    seleccionado = nil
                }
            }
            Section("Botones combinados") {
                if disposicion.wrappedValue.botonesCombinados.isEmpty {
                    Text("Ninguno. Un botón combinado pulsa varios a la vez.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(disposicion.wrappedValue.botonesCombinados, id: \.self) {
                        Text($0)
                    }
                    .onDelete { disposicion.wrappedValue.botonesCombinados
                        .remove(atOffsets: $0) }
                }
                Menu("Añadir botón combinado") {
                    ForEach(["ZL+ZR", "L+R", "−++", "A+B", "X+Y"], id: \.self) { combo in
                        Button(combo) {
                            if !disposicion.wrappedValue.botonesCombinados.contains(combo) {
                                disposicion.wrappedValue.botonesCombinados.append(combo)
                            }
                        }
                    }
                }
            }
            Section("Compartir disposición (.pnc)") {
                if let urlExportacion {
                    ShareLink(item: urlExportacion) {
                        Label("Compartir como .pnc", systemImage: "square.and.arrow.up")
                    }
                }
                Button("Importar disposición (.pnc, RetroArch o ARMSX2)") { selector = .pnc }
                Text("El .pnc es el del original: zip v2 con controls.json, "
                     + "el mismo que exporta e importa Peanuts Native en Android. "
                     + "También se lee el .pnc de texto de la versión 1, un "
                     + "capa de RetroArch (.cfg normalizado) y un perfil "
                     + "de ARMSX2 (.touch.json), convertidos a nuestra "
                     + "disposición como en el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .onAppear { prepararExportacion() }
            .onChange(of: disposicion.wrappedValue) { _, _ in
                prepararExportacion()
            }
        }
        .padding(14)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 16))
    }

    /// El .pnc v2 listo para compartir, en un archivo temporal con su
    /// nombre; se rehace cuando la disposición cambia.
    private func prepararExportacion() {
        let paquete = FormatoPncV2.paquete(de: disposicion.wrappedValue)
        guard let datos = try? FormatoPncV2.escribir(paquete) else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Mi disposición.pnc")
        guard (try? datos.write(to: url, options: .atomic)) != nil else { return }
        urlExportacion = url
    }

    private func importar(_ resultado: Result<[URL], Error>) {
        let urls: [URL]
        switch resultado {
        case .success(let elegidas): urls = elegidas
        case .failure(let error):
            // Cancelar no avisa; un fallo real del selector, sí.
            aviso = mensajeErrorSelector(error, que: "la disposición")
            return
        }
        guard let url = urls.first else { return }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        let tamano = (try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard tamano <= 64 << 20,
              let datos = try? Data(contentsOf: url) else {
            aviso = "No se pudo leer ese archivo o pesa más de "
                + "64 MB: una disposición no pesa eso."
            return
        }
        if let convertido = ImportarMandos.convertir(datos) {
            disposicion.wrappedValue = convertido.disposicion
            seleccionado = nil
            aviso = convertido.fuera.isEmpty
                ? "Disposición de \(convertido.origen) importada y convertida."
                : "Disposición de \(convertido.origen) importada y convertida. "
                    + "Queda fuera, porque no tiene botón de Switch o esta "
                    + "traducción aún no lo tiene: "
                    + convertido.fuera.joined(separator: "; ") + "."
            return
        }
        do {
            let paquete = try FormatoPncV2.leer(datos)
            let (nueva, quedaFuera) = FormatoPncV2.disposicion(de: paquete)
            disposicion.wrappedValue = nueva
            seleccionado = nil
            aviso = quedaFuera.isEmpty
                ? "Disposición importada."
                : "Disposición importada. Queda fuera, porque esta "
                    + "traducción aún no lo tiene: "
                    + quedaFuera.joined(separator: "; ") + "."
            return
        } catch let error as FormatoPncV2.ErrorPnc {
            // Legado: el JSON propio que compartía esta traducción
            // antes del .pnc v2 se sigue leyendo.
            if let nueva = try? JSONDecoder().decode(DisposicionTactil.self,
                                                     from: datos) {
                disposicion.wrappedValue = nueva
                seleccionado = nil
                aviso = "Disposición importada (formato propio anterior)."
                return
            }
            aviso = error.texto
        } catch {
            aviso = "Ese archivo no es una disposición del mando en pantalla."
        }
    }
}

/// Geometría y bits compartidos por la vista previa y el mando
/// real en el juego: la misma disposición guardada, en el mismo
/// sitio y con el mismo tamaño en las dos. El editor dibuja sobre
/// su lienzo 16:9 con la base sin factor de pantalla; en pantalla
/// completa el factor crece con el alto (nunca encoge bajo la
/// base del editor), como el `u` del front (DmGamepad.m).
enum GeometriaTactil {
    static func lado(_ elemento: ElementoTactil,
                     disposicion: DisposicionTactil,
                     en tamano: CGSize) -> CGFloat {
        let base: CGFloat = elemento.id.hasPrefix("stick")
            || elemento.id == "cruceta" ? 62 : 46
        let factor: CGFloat = min(max(tamano.height / 360, 1), 1.4)
        return base * CGFloat(elemento.escala)
            * CGFloat(disposicion.espaciado) * factor
    }

    static func centro(_ elemento: ElementoTactil,
                       disposicion: DisposicionTactil,
                       en tamano: CGSize) -> CGPoint {
        let lado = lado(elemento, disposicion: disposicion, en: tamano)
        let x = (CGFloat(elemento.x)
            + CGFloat(disposicion.desplazamientoX) * 0.05) * tamano.width
        let y = (CGFloat(elemento.y)
            + CGFloat(disposicion.desplazamientoY) * 0.05) * tamano.height
        return CGPoint(x: min(max(x, lado / 2), max(tamano.width - lado / 2, lado / 2)),
                       y: min(max(y, lado / 2), max(tamano.height - lado / 2, lado / 2)))
    }

    static func color(_ elemento: ElementoTactil) -> Color {
        switch elemento.color {
        case "Amarillo": return .yellow
        case "Verde": return .green
        case "Azul": return .blue
        case "Rosa": return .pink
        default: return .white.opacity(0.8)
        }
    }

    /// Bits nn::hid::NpadButton (dm_input.h) de un elemento o de
    /// un combinado («ZL+ZR», «−++», extra importado con esa
    /// etiqueta). Home/Capture no tienen bit: son del launcher,
    /// como en el original, y nunca llegan al juego.
    static func bits(id: String, etiqueta: String) -> UInt64 {
        switch id {
        case "A": return 1 << 0
        case "B": return 1 << 1
        case "X": return 1 << 2
        case "Y": return 1 << 3
        case "L3": return 1 << 4
        case "R3": return 1 << 5
        case "L": return 1 << 6
        case "R": return 1 << 7
        case "ZL": return 1 << 8
        case "ZR": return 1 << 9
        case "mas": return 1 << 10
        case "menos": return 1 << 11
        case "home", "capture", "stickL", "stickR", "cruceta": return 0
        default: return bitsCombinado(etiqueta)
        }
    }

    static func bitsCombinado(_ texto: String) -> UInt64 {
        var mascara: UInt64 = 0
        for parte in texto.split(separator: "+",
                                 omittingEmptySubsequences: false) {
            let nombre = parte.trimmingCharacters(in: .whitespaces)
                .uppercased()
            switch nombre {
            case "A": mascara |= 1 << 0
            case "B": mascara |= 1 << 1
            case "X": mascara |= 1 << 2
            case "Y": mascara |= 1 << 3
            case "L3": mascara |= 1 << 4
            case "R3": mascara |= 1 << 5
            case "L": mascara |= 1 << 6
            case "R": mascara |= 1 << 7
            case "ZL": mascara |= 1 << 8
            case "ZR": mascara |= 1 << 9
            case "", "PLUS": mascara |= 1 << 10
            case "−", "-", "MINUS": mascara |= 1 << 11
            case "LEFT", "←": mascara |= 1 << 12
            case "UP", "↑": mascara |= 1 << 13
            case "RIGHT", "→": mascara |= 1 << 14
            case "DOWN", "↓": mascara |= 1 << 15
            default: break
            }
        }
        return mascara
    }

    /// Combinados sin elemento propio (los añadidos en el editor):
    /// van en píldoras abajo en el centro, como en el lienzo. Los
    /// importados ya son elementos `extra` con su sitio y no se
    /// duplican.
    static func combinadosSinSitio(
        _ disposicion: DisposicionTactil) -> [String] {
        let etiquetasExtra = Set(disposicion.elementos
            .filter { $0.id.hasPrefix("extra") }.map(\.etiqueta))
        return disposicion.botonesCombinados
            .filter { !etiquetasExtra.contains($0) }
    }
}

/// Puente con el front real (DmGamepad.m): la disposición manda
/// sobre el pad fijo del front y su entrada entra por su misma
/// fuente dm_input_set (ver dm_touch_ext_* en DmLayout.h).
enum PuenteTactil {
    /// La disposición guardada gobierna el mando en pantalla de
    /// este proceso (un juego por proceso): el pad fijo y el
    /// engranaje del front se esconden y los toques que ningún
    /// control toma van a la pantalla táctil del juego. Con
    /// «Mando en pantalla» apagado no se dibuja nada y todo toque
    /// es de la pantalla táctil, como el Off del original.
    static func gobernar() { dm_touch_ext_active(true) }
    static func soltar() { dm_touch_ext_set(0, 0, 0, 0, 0) }
}

/// Dibujo de un elemento, idéntico en vista previa y en juego.
struct ElementoTactilDibujo: View {
    let disposicion: DisposicionTactil
    let elemento: ElementoTactil
    let tamano: CGSize
    var opacidadJuego: Double = 1
    var pulsado = false
    var eje: CGPoint = .zero        // stick: -1…1, y hacia arriba
    var centroExtra: CGPoint? = nil // stick flotante bajo el pulgar
    var crucetaBits: UInt64 = 0

    var body: some View {
        let lado = GeometriaTactil.lado(elemento,
                                        disposicion: disposicion,
                                        en: tamano)
        let centro = centroExtra ?? GeometriaTactil.centro(
            elemento, disposicion: disposicion, en: tamano)
        let opacidad = elemento.opacidad * disposicion.opacidadGlobal
            * opacidadJuego
        return contenido(lado: lado)
            .opacity(pulsado ? min(1, opacidad * 1.8 + 0.25) : opacidad)
            .position(centro)
    }

    @ViewBuilder private func contenido(lado: CGFloat) -> some View {
        if elemento.id.hasPrefix("stick") {
            ZStack {
                Circle().fill(Color.black.opacity(0.30))
                    .overlay(Circle().stroke(
                        GeometriaTactil.color(elemento), lineWidth: 1.5))
                Circle().fill(pulsado ? Color.white.opacity(0.75)
                              : Color.black.opacity(0.42))
                    .overlay(Circle().stroke(Color.white.opacity(0.8),
                                             lineWidth: 1.5))
                    .frame(width: lado * 0.46, height: lado * 0.46)
                    .offset(x: eje.x * lado * 0.27,
                            y: -eje.y * lado * 0.27)
                Text(elemento.id == "stickL" ? "L" : "R")
                    .font(.system(size: max(10, lado * 0.16),
                                  weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .offset(y: lado * 0.36)
            }
            .frame(width: lado, height: lado)
        } else if elemento.id == "cruceta" && disposicion.crucetaSeparada {
            ZStack {
                RoundedRectangle(cornerRadius: lado * 0.10)
                    .fill(Color.black.opacity(0.42))
                    .frame(width: lado, height: lado * 0.36)
                RoundedRectangle(cornerRadius: lado * 0.10)
                    .fill(Color.black.opacity(0.42))
                    .frame(width: lado * 0.36, height: lado)
                direccion("▲", bit: 1 << 13, dx: 0, dy: -lado * 0.32, lado: lado)
                direccion("▼", bit: 1 << 15, dx: 0, dy: lado * 0.32, lado: lado)
                direccion("◀", bit: 1 << 12, dx: -lado * 0.32, dy: 0, lado: lado)
                direccion("▶", bit: 1 << 14, dx: lado * 0.32, dy: 0, lado: lado)
            }
            .frame(width: lado, height: lado)
        } else {
            let fuente: Font = .system(
                size: max(10, lado * (elemento.etiqueta.count > 3
                                      ? 0.24 : 0.34)),
                weight: disposicion.skin == "Negrita" ? .heavy : .semibold)
            Text(elemento.etiqueta)
                .font(fuente)
                .foregroundStyle(pulsado ? Color.black : Color.white)
                .frame(width: lado, height: lado)
                .background(pulsado ? Color.white.opacity(0.75)
                            : Color.black.opacity(0.42), in: Circle())
                .overlay(Circle().stroke(
                    GeometriaTactil.color(elemento), lineWidth: 1.5))
        }
    }

    private func direccion(_ simbolo: String, bit: UInt64,
                           dx: CGFloat, dy: CGFloat,
                           lado: CGFloat) -> some View {
        Text(simbolo)
            .font(.system(size: max(10, lado * 0.20), weight: .bold))
            .foregroundStyle(crucetaBits & bit != 0
                             ? Color.yellow : Color.white.opacity(0.85))
            .offset(x: dx, y: dy)
    }
}

/// Vista previa no editable del mando, para el menú en el juego:
/// la misma disposición que se aplicará al jugar, sin fingir que
/// estos botones responden aquí.
struct MandoTactilVista: View {
    let disposicion: DisposicionTactil
    var opacidadJuego: Double = 1

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(disposicion.elementos.filter { $0.visible }) { elemento in
                    ElementoTactilDibujo(
                        disposicion: disposicion, elemento: elemento,
                        tamano: geo.size, opacidadJuego: opacidadJuego)
                }
                combinados(geo.size)
                if disposicion.botonMostrarOcultar {
                    Image(systemName: "eye")
                        .padding(8)
                        .background(Color.black.opacity(0.45), in: Circle())
                        .foregroundStyle(Color.white)
                        .position(x: geo.size.width / 2, y: 22)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func combinados(_ tamano: CGSize) -> some View {
        let lista = GeometriaTactil.combinadosSinSitio(disposicion)
        return HStack(spacing: 6) {
            ForEach(lista, id: \.self) { texto in
                Text(texto).font(.caption.bold())
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Color.black.opacity(0.45), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.8)))
            }
        }
        .position(x: tamano.width / 2, y: tamano.height - 24)
    }
}

/// El mando táctil real sobre el juego en marcha: la disposición
/// guardada (global o la de este juego) dibujada donde el editor
/// la dejó, y cada botón/stick/cruceta inyectando en el motor por
/// la fuente externa del front (dm_touch_ext_set → publish() →
/// dm_input_set, el mismo camino que el pad fijo de DmGamepad.m,
/// el teclado físico y el shake). Los toques que ningún control
/// toma caen a la vista del front y van a la pantalla táctil del
/// juego, como en el original. Con un mando físico conectado se
/// esconde entero (el Auto del original y lo que ya hacía el pad
/// fijo), y vuelve al desconectarlo.
/// Home abre el menú de sesión y Capture hace la captura limpia
/// del front: son del launcher y no llegan al juego, como en el
/// original. El stick derecho en modo cámara (swipe) no se dibuja
/// en su sitio, como en el original: deslizar en la mitad derecha
/// lo inclina por velocidad y vuelve al centro al parar.
struct MandoTactilEnJuegoView: View {
    let disposicion: DisposicionTactil
    let opacidadJuego: Double
    let vibracionApp: Bool
    /// false con un menú/panel abierto o en pausa: se esconde y
    /// suelta todo, para que nada quede pulsado tras el menú.
    var activo = true
    var abrirSesion: () -> Void = {}

    @State private var cuentas: [String: Int] = [:]
    @State private var ejeL: CGPoint = .zero
    @State private var ejeR: CGPoint = .zero
    @State private var crucetaBits: UInt64 = 0
    @State private var centrosFlotantes: [String: CGPoint] = [:]
    @State private var visible = true
    @State private var mandoFisico = false
    @State private var ultimoToque = Date()

    private var mostrado: Bool { activo && visible && !mandoFisico }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if mostrado {
                    ForEach(elementosDibujados) { elemento in
                        ElementoTactilDibujo(
                            disposicion: disposicion, elemento: elemento,
                            tamano: geo.size, opacidadJuego: opacidadJuego,
                            pulsado: pulsado(elemento.id),
                            eje: elemento.id == "stickL" ? ejeL
                                : elemento.id == "stickR" ? ejeR : .zero,
                            centroExtra: centrosFlotantes[elemento.id],
                            crucetaBits: crucetaBits)
                    }
                    combinados(geo.size)
                    ToquesTactilesRepresentable(
                        controles: controles(geo.size),
                        flotantes: disposicion.sticksNacenBajoPulgar,
                        camaraDerecha: disposicion.stickDerechoCamara,
                        sensibilidad: disposicion.sensibilidadDeslizar,
                        invertirDerecho: disposicion.invertirStickDerecho,
                        alPulsar: pulsar,
                        alEje: moverEje,
                        alCruceta: moverCruceta,
                        alAccion: accion)
                }
                if activo && !mandoFisico
                    && disposicion.botonMostrarOcultar {
                    Button {
                        visible.toggle()
                        ultimoToque = Date()
                        if !visible { soltarTodo() }
                    } label: {
                        Image(systemName: visible ? "eye" : "eye.slash")
                            .padding(8)
                            .background(Color.black.opacity(0.45),
                                        in: Circle())
                            .foregroundStyle(Color.white)
                    }
                    .position(x: geo.size.width / 2, y: 22)
                }
            }
        }
        .onAppear {
            PuenteTactil.gobernar()
            publicar()
        }
        .onDisappear { soltarTodo() }
        .onChange(of: activo) { _, ahora in
            if !ahora { soltarTodo() }
        }
        .onChange(of: disposicion) { _, _ in
            // Editar la disposición en el menú rápido manda ya:
            // lo pulsado se suelta y el dibujo sigue a la nueva.
            soltarTodo()
        }
        .task {
            while !Task.isCancelled {
                let fisico = dm_touch_ext_pad_connected()
                if fisico != mandoFisico {
                    mandoFisico = fisico
                    if fisico { soltarTodo() }
                }
                if visible && disposicion.botonMostrarOcultar
                    && disposicion.ocultarTrasSegundos > 0
                    && Date().timeIntervalSince(ultimoToque)
                        > Double(disposicion.ocultarTrasSegundos) {
                    visible = false
                    soltarTodo()
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    /// En modo cámara el stick derecho no se dibuja en su sitio
    /// (el original tampoco lo dibuja en swipe).
    private var elementosDibujados: [ElementoTactil] {
        disposicion.elementos.filter {
            $0.visible
                && !($0.id == "stickR" && disposicion.stickDerechoCamara)
        }
    }

    private func pulsado(_ id: String) -> Bool {
        (cuentas[id] ?? 0) > 0
            || (id == "cruceta" && crucetaBits != 0)
            || (id == "stickL" && ejeL != .zero)
            || (id == "stickR" && ejeR != .zero)
    }

    private func combinados(_ tamano: CGSize) -> some View {
        let lista = GeometriaTactil.combinadosSinSitio(disposicion)
        return HStack(spacing: 6) {
            ForEach(lista, id: \.self) { texto in
                let pulsado = (cuentas["combo:" + texto] ?? 0) > 0
                Text(texto).font(.caption.bold())
                    .foregroundStyle(pulsado ? Color.black : Color.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(pulsado ? Color.white.opacity(0.75)
                                : Color.black.opacity(0.45),
                                in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.8)))
            }
        }
        .opacity(disposicion.opacidadGlobal * opacidadJuego)
        .position(x: tamano.width / 2, y: tamano.height - 24)
    }

    /// Controles con su geometría en puntos para la vista de
    /// toques: elementos visibles y combinados sin sitio (en la
    /// fila de píldoras de abajo, centrada como se dibuja).
    private func controles(_ tamano: CGSize) -> [ControlTactilReal] {
        var lista: [ControlTactilReal] = disposicion.elementos
            .filter { $0.visible }
            .map { elemento in
                ControlTactilReal(
                    id: elemento.id,
                    centro: GeometriaTactil.centro(
                        elemento, disposicion: disposicion, en: tamano),
                    radio: GeometriaTactil.lado(
                        elemento, disposicion: disposicion, en: tamano) / 2,
                    tipo: elemento.id == "stickL" ? .stickL
                        : elemento.id == "stickR" ? .stickR
                        : elemento.id == "cruceta" ? .cruceta
                        : elemento.id == "home" || elemento.id == "capture"
                            ? .accion : .boton)
            }
        // Cámara sin stick derecho visible: el control tiene
        // que existir igual (deslizar en la mitad derecha),
        // aunque no se dibuje; antes apagar el stick en el
        // editor mataba el modo cámara en silencio.
        if disposicion.stickDerechoCamara,
           !lista.contains(where: { $0.id == "stickR" }),
           let stickR = disposicion.elementos.first(where: {
               $0.id == "stickR"
           }) {
            lista.append(ControlTactilReal(
                id: "stickR",
                centro: GeometriaTactil.centro(
                    stickR, disposicion: disposicion, en: tamano),
                radio: GeometriaTactil.lado(
                    stickR, disposicion: disposicion, en: tamano) / 2,
                tipo: .stickR))
        }
        let combinados = GeometriaTactil.combinadosSinSitio(disposicion)
        let anchos = combinados.map { CGFloat($0.count) * 8 + 26 }
        var x = tamano.width / 2
            - (anchos.reduce(0, +) + CGFloat(max(combinados.count - 1, 0)) * 6) / 2
        for (texto, ancho) in zip(combinados, anchos) {
            lista.append(ControlTactilReal(
                id: "combo:" + texto,
                centro: CGPoint(x: x + ancho / 2, y: tamano.height - 24),
                radio: 22, tipo: .boton))
            x += ancho + 6
        }
        return lista
    }

    // MARK: Entrada → motor

    private func publicar() {
        var mascara: UInt64 = crucetaBits
        for (id, cuenta) in cuentas where cuenta > 0 {
            if id.hasPrefix("combo:") {
                mascara |= GeometriaTactil.bitsCombinado(
                    String(id.dropFirst("combo:".count)))
            } else if let elemento = disposicion.elementos
                        .first(where: { $0.id == id }) {
                mascara |= GeometriaTactil.bits(id: id,
                                                etiqueta: elemento.etiqueta)
            }
        }
        dm_touch_ext_set(
            mascara,
            Int32((ejeL.x * 32767).rounded()),
            Int32((ejeL.y * 32767).rounded()),
            Int32((ejeR.x * 32767).rounded()),
            Int32((ejeR.y * 32767).rounded()))
    }

    private func soltarTodo() {
        cuentas = [:]
        ejeL = .zero
        ejeR = .zero
        crucetaBits = 0
        centrosFlotantes = [:]
        PuenteTactil.soltar()
    }

    private func pulsar(_ id: String, _ abajo: Bool) {
        ultimoToque = Date()
        let antes = cuentas[id] ?? 0
        cuentas[id] = max(0, antes + (abajo ? 1 : -1))
        if abajo && antes == 0 { vibrar() }
        publicar()
    }

    private func moverEje(_ id: String, _ eje: CGPoint,
                          _ centroFlotante: CGPoint?) {
        ultimoToque = Date()
        if id == "stickL" { ejeL = eje } else { ejeR = eje }
        if let centroFlotante {
            centrosFlotantes[id] = centroFlotante
        } else {
            centrosFlotantes[id] = nil
        }
        publicar()
    }

    private func moverCruceta(_ bits: UInt64) {
        ultimoToque = Date()
        if bits != 0 && crucetaBits == 0 { vibrar() }
        crucetaBits = bits
        publicar()
    }

    private func accion(_ id: String) {
        ultimoToque = Date()
        vibrar()
        if id == "home" {
            soltarTodo()
            abrirSesion()
        } else if id == "capture" {
            front_screenshot_take()
        }
    }

    private func vibrar() {
        guard disposicion.vibracion, vibracionApp else { return }
        let estilo: UIImpactFeedbackGenerator.FeedbackStyle =
            disposicion.fuerzaVibracion > 0.66 ? .heavy
            : disposicion.fuerzaVibracion > 0.33 ? .medium : .light
        UIImpactFeedbackGenerator(style: estilo).impactOccurred()
    }
}

/// Un control con su sitio en puntos, para la vista de toques.
struct ControlTactilReal: Equatable {
    enum Tipo { case boton, stickL, stickR, cruceta, accion }
    let id: String
    let centro: CGPoint
    let radio: CGFloat
    let tipo: Tipo
}

/// Vista UIKit multitáctil del mando real. SwiftUI no garantiza
/// dos pulgares a la vez sobre gestos hermanos; esta vista sí:
/// cada toque tiene su control dueño hasta que se levanta, como
/// TouchControls del original y DmGamepad.m. Su hitTest solo
/// reclama toques sobre un control (grab del original: botón
/// 1,5 radios, cruceta 1,3, stick 1,4; el más cercano en radios
/// gana), la zona flotante de un stick (2,5 radios) o la mitad
/// derecha en modo cámara; el resto cae a la vista del front y
/// va a la pantalla táctil del juego.
private struct ToquesTactilesRepresentable: UIViewRepresentable {
    let controles: [ControlTactilReal]
    let flotantes: Bool
    let camaraDerecha: Bool
    let sensibilidad: Double
    let invertirDerecho: Bool
    let alPulsar: (String, Bool) -> Void
    let alEje: (String, CGPoint, CGPoint?) -> Void
    let alCruceta: (UInt64) -> Void
    let alAccion: (String) -> Void

    func makeUIView(context: Context) -> VistaToquesTactiles {
        let vista = VistaToquesTactiles()
        aplicar(vista)
        return vista
    }

    func updateUIView(_ vista: VistaToquesTactiles, context: Context) {
        aplicar(vista)
    }

    private func aplicar(_ vista: VistaToquesTactiles) {
        vista.controles = controles
        vista.flotantes = flotantes
        vista.camaraDerecha = camaraDerecha
        vista.sensibilidad = sensibilidad
        vista.invertirDerecho = invertirDerecho
        vista.alPulsar = alPulsar
        vista.alEje = alEje
        vista.alCruceta = alCruceta
        vista.alAccion = alAccion
    }
}

private final class VistaToquesTactiles: UIView {
    var controles: [ControlTactilReal] = []
    var flotantes = false
    var camaraDerecha = false
    var sensibilidad: Double = 1
    var invertirDerecho = false
    var alPulsar: (String, Bool) -> Void = { _, _ in }
    var alEje: (String, CGPoint, CGPoint?) -> Void = { _, _, _ in }
    var alCruceta: (UInt64) -> Void = { _ in }
    var alAccion: (String) -> Void = { _ in }

    private var duenos: [ObjectIdentifier: (id: String,
                                            tipo: ControlTactilReal.Tipo)] = [:]
    private var inicios: [ObjectIdentifier: CGPoint] = [:]
    private var ultimoSwipe: [ObjectIdentifier: (CGPoint, Date)] = [:]
    private var generacionSwipe: [ObjectIdentifier: Int] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        multipleTouchEnabled = true
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("sin storyboard") }

    private func control(_ id: String) -> ControlTactilReal? {
        controles.first { $0.id == id }
    }

    private func ocupado(_ id: String) -> Bool {
        duenos.values.contains { $0.id == id }
    }

    /// El control que toma un toque en `p`, o nil si es de la
    /// pantalla táctil del juego. Primero el hit del original;
    /// después la zona flotante / la mitad de cámara, solo si
    /// ningún control lo tomó (StickFloat.pick del original).
    private func controlEn(_ p: CGPoint) -> ControlTactilReal? {
        var mejor: ControlTactilReal?
        var mejorDistancia: CGFloat = .greatestFiniteMagnitude
        for control in controles {
            if (control.tipo == .stickL || control.tipo == .stickR
                || control.tipo == .cruceta) && ocupado(control.id) {
                continue
            }
            let grab: CGFloat = control.tipo == .cruceta ? 1.3
                : control.tipo == .stickL || control.tipo == .stickR
                    ? 1.4 : 1.5
            let distancia = hypot(p.x - control.centro.x,
                                  p.y - control.centro.y)
                / max(control.radio, 1)
            if distancia <= grab && distancia < mejorDistancia {
                mejor = control
                mejorDistancia = distancia
            }
        }
        if let mejor { return mejor }
        if flotantes {
            for control in controles
            where (control.tipo == .stickL || control.tipo == .stickR)
                && !ocupado(control.id)
                && !(control.tipo == .stickR && camaraDerecha) {
                let distancia = hypot(p.x - control.centro.x,
                                      p.y - control.centro.y)
                    / max(control.radio, 1)
                if distancia <= 2.5 { return control }
            }
        }
        if camaraDerecha, let derecho = control("stickR"),
           !ocupado(derecho.id), p.x >= bounds.width / 2 {
            return derecho
        }
        return nil
    }

    override func hitTest(_ point: CGPoint,
                          with event: UIEvent?) -> UIView? {
        controlEn(point) != nil ? self : nil
    }

    override func touchesBegan(_ touches: Set<UITouch>,
                               with event: UIEvent?) {
        for toque in touches {
            let p = toque.location(in: self)
            guard let control = controlEn(p) else { continue }
            let clave = ObjectIdentifier(toque)
            duenos[clave] = (control.id, control.tipo)
            inicios[clave] = p
            switch control.tipo {
            case .boton:
                alPulsar(control.id, true)
            case .accion:
                alAccion(control.id)
            case .cruceta:
                alCruceta(bitsCruceta(control, en: p))
            case .stickL, .stickR:
                ultimoSwipe[clave] = (p, Date())
                moverStick(control, clave: clave, en: p)
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>,
                               with event: UIEvent?) {
        for toque in touches {
            let clave = ObjectIdentifier(toque)
            guard let dueno = duenos[clave],
                  let control = control(dueno.id)
            else { continue }
            let p = toque.location(in: self)
            switch control.tipo {
            case .cruceta:
                alCruceta(bitsCruceta(control, en: p))
            case .stickL, .stickR:
                moverStick(control, clave: clave, en: p)
            case .boton, .accion:
                break   // bloqueado al bajar, como las teclas del front
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>,
                               with event: UIEvent?) {
        soltar(touches)
    }

    override func touchesCancelled(_ touches: Set<UITouch>,
                                   with event: UIEvent?) {
        soltar(touches)
    }

    private func soltar(_ touches: Set<UITouch>) {
        for toque in touches {
            let clave = ObjectIdentifier(toque)
            // El tipo guardado al bajar: si el control ya no
            // está en la lista (disposición editada con el
            // dedo puesto), soltar sigue avisando y nada
            // queda pulsado.
            guard let dueno = duenos.removeValue(forKey: clave)
            else { continue }
            inicios[clave] = nil
            ultimoSwipe[clave] = nil
            generacionSwipe[clave] = (generacionSwipe[clave] ?? 0) + 1
            switch dueno.tipo {
            case .boton:
                alPulsar(dueno.id, false)
            case .cruceta:
                alCruceta(0)
            case .stickL, .stickR:
                alEje(dueno.id, .zero, nil)
            case .accion:
                break
            }
        }
    }

    /// Cruceta de 8 vías (diagonales = dos bits), centro muerto
    /// de 0,25 radios: la misma regla que DmGamepad.m.
    private func bitsCruceta(_ control: ControlTactilReal,
                             en p: CGPoint) -> UInt64 {
        let dx = p.x - control.centro.x
        let dy = p.y - control.centro.y
        if hypot(dx, dy) < control.radio * 0.25 { return 0 }
        let angulo = atan2(-dy, dx) * 180 / .pi
        var bits: UInt64 = 0
        if angulo > -67.5 && angulo < 67.5 { bits |= 1 << 14 }
        if angulo > 22.5 && angulo < 157.5 { bits |= 1 << 13 }
        if angulo > 112.5 || angulo < -112.5 { bits |= 1 << 12 }
        if angulo < -22.5 && angulo > -157.5 { bits |= 1 << 15 }
        return bits
    }

    private func moverStick(_ control: ControlTactilReal,
                            clave: ObjectIdentifier, en p: CGPoint) {
        if control.tipo == .stickR && camaraDerecha {
            moverSwipe(control, clave: clave, en: p)
            return
        }
        let inicio = inicios[clave] ?? control.centro
        let centro = flotantes ? inicio : control.centro
        var eje = ejeDesde(dx: p.x - centro.x, dy: p.y - centro.y,
                           radio: control.radio)
        if control.tipo == .stickR && invertirDerecho { eje.y = -eje.y }
        alEje(control.id, eje, flotantes ? centro : nil)
    }

    /// Inclinación desde el centro: zona muerta 0,1 radios y
    /// tope a 0,8 radios, como el stick del front. y hacia
    /// arriba, como lo espera el motor.
    private func ejeDesde(dx: CGFloat, dy: CGFloat,
                          radio: CGFloat) -> CGPoint {
        let distancia = hypot(dx, dy)
        let muerta = radio * 0.1
        guard distancia > muerta, radio > 0 else { return .zero }
        let magnitud = min((distancia - muerta) / (radio * 0.8 - muerta), 1)
        return CGPoint(x: dx / distancia * magnitud,
                       y: -dy / distancia * magnitud)
    }

    /// Modo cámara (swipe del original, StickFloat.swipe): el
    /// stick sigue la velocidad del dedo, no su sitio, y vuelve
    /// al centro tras 60 ms sin moverse.
    private func moverSwipe(_ control: ControlTactilReal,
                            clave: ObjectIdentifier, en p: CGPoint) {
        let ahora = Date()
        let (antes, fechaAntes) = ultimoSwipe[clave] ?? (p, ahora)
        ultimoSwipe[clave] = (p, ahora)
        let ms = min(max(ahora.timeIntervalSince(fechaAntes) * 1000, 4), 60)
        let k = CGFloat(sensibilidad) * (1000.0 / 60.0)
            / (CGFloat(ms) * 0.15 * max(control.radio, 1))
        var eje = CGPoint(x: (p.x - antes.x) * k,
                          y: -(p.y - antes.y) * k)
        let magnitud = hypot(eje.x, eje.y)
        if magnitud > 1 {
            eje.x /= magnitud
            eje.y /= magnitud
        }
        if invertirDerecho { eje.y = -eje.y }
        alEje(control.id, eje, nil)
        let generacion = (generacionSwipe[clave] ?? 0) + 1
        generacionSwipe[clave] = generacion
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
            [weak self] in
            guard let self, self.generacionSwipe[clave] == generacion,
                  self.duenos[clave]?.id == control.id else { return }
            self.alEje(control.id, .zero, nil)
        }
    }
}

// Símbolos del front enlazado (DmGamepad.m / front_ios.m), fuera
// de la cabecera puente como los de PuenteMotor.swift.
@_silgen_name("dm_touch_ext_active")
private func dm_touch_ext_active(_ activo: Bool)
@_silgen_name("dm_touch_ext_set")
private func dm_touch_ext_set(_ botones: UInt64, _ lx: Int32,
                              _ ly: Int32, _ rx: Int32, _ ry: Int32)
@_silgen_name("dm_touch_ext_pad_connected")
private func dm_touch_ext_pad_connected() -> Bool
@_silgen_name("front_screenshot_take")
private func front_screenshot_take()
