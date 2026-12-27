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
                guard case .success(let urls) = resultado, let url = urls.first
                else { return }
                let accediendo = url.startAccessingSecurityScopedResource()
                defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
                if let datos = try? Data(contentsOf: url),
                   datos.count <= 5 * 1024 * 1024 {
                    tienda.guardarFotoFondoEditor(datos: datos)
                    disposicion.wrappedValue.fondoEditor = "Foto propia"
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
        let posX: CGFloat = min(max(x, lado / 2), tamano.width - lado / 2)
        let posY: CGFloat = min(max(y, lado / 2), tamano.height - lado / 2)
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
        var nx = Double(punto.x / tamano.width)
        var ny = Double(punto.y / tamano.height)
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
                           : elemento.id == "home" ? "Home"
                           : elemento.id == "capture" ? "Capture"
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
                Picker("Aspecto (skin)", selection: disposicion.skin) {
                    ForEach(["Plano", "Negrita"], id: \.self) { Text($0).tag($0) }
                }
                Text("Skin de imágenes (zip o dentro de un .pnc, como en "
                     + "el original): aún no se instala ni se dibuja aquí; "
                     + "si importas un .pnc con skin, se te avisa y la "
                     + "skin no se guarda. Plano/Negrita sí mandan ya.")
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
                     + "overlay de RetroArch (.cfg normalizado) y un perfil "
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
        guard case .success(let urls) = resultado, let url = urls.first else { return }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let datos = try? Data(contentsOf: url) else {
            aviso = "No se pudo leer ese archivo."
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

/// Vista previa no editable del mando, para el menú en el juego.
struct MandoTactilVista: View {
    let disposicion: DisposicionTactil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(disposicion.elementos.filter { $0.visible }) { elemento in
                    elementoVista(elemento, en: geo.size)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func elementoVista(_ elemento: ElementoTactil,
                               en tamano: CGSize) -> some View {
        // Tipos explícitos y cadena partida (CI #71), como botonTactil.
        let base: CGFloat = elemento.id.hasPrefix("stick")
            || elemento.id == "cruceta" ? 62 : 46
        let lado: CGFloat = base * CGFloat(elemento.escala)
            * CGFloat(disposicion.espaciado)
        let tamanoFuente: CGFloat = max(CGFloat(11), lado * CGFloat(0.34))
        let fuente: Font = .system(size: tamanoFuente, weight: .semibold)
        let fondo: Color = Color.black.opacity(0.42)
        let borde: Color = Color.white.opacity(0.8)
        let opacidad: Double = elemento.opacidad * disposicion.opacidadGlobal
        let posX: CGFloat = (CGFloat(elemento.x)
            + CGFloat(disposicion.desplazamientoX) * 0.05) * tamano.width
        let posY: CGFloat = (CGFloat(elemento.y)
            + CGFloat(disposicion.desplazamientoY) * 0.05) * tamano.height
        let texto = Text(elemento.etiqueta)
            .font(fuente)
            .foregroundStyle(Color.white)
        let circulo = texto
            .frame(width: lado, height: lado)
            .background(fondo, in: Circle())
            .overlay(Circle().stroke(borde))
        return circulo
            .opacity(opacidad)
            .position(x: posX, y: posY)
    }
}
