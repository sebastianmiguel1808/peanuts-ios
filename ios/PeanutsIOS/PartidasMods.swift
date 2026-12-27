import SwiftUI
import UniformTypeIdentifiers

/// Partidas por juego y por usuario, traducción de `app/Save*` del
/// original: copia de seguridad con fecha, restaurar, importar, copiar a
/// otro usuario y borrar. Los archivos son del jugador (selector +
/// bookmark); aplicar una restauración sobre la partida viva lo hace el
/// motor y se declara. Nada sale del dispositivo.
struct PartidasJuegoView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @State private var importando = false
    @State private var aviso: String?
    @State private var confirmarBorrar: CopiaPartida?

    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }
    private var usuario: Usuario? {
        tienda.superficie.usuarioActivo(paraJuego: juegoID)
    }
    private var copias: [CopiaPartida] {
        tienda.superficie.copiasPartida
            .filter { $0.juegoID == juegoID && $0.usuarioID == usuario?.id }
            .sorted { $0.fecha > $1.fecha }
    }

    var body: some View {
        Form {
            Section("Usuario de este juego") {
                Picker("Usuario", selection: Binding(
                    get: { tienda.superficie.usuarioPorJuego[juegoID] ?? "" },
                    set: { tienda.superficie.usuarioPorJuego[juegoID] =
                        $0.isEmpty ? nil : $0 })) {
                    Text("El global (\(tienda.superficie.usuarioActivo()?.nombre ?? "Jugador 1"))")
                        .tag("")
                    ForEach(tienda.superficie.usuarios) { u in
                        Text(u.nombre).tag(u.id)
                    }
                }
                NavigationLink("Usuarios y Miis") { UsuariosView() }
                Text("Partidas separadas por usuario, como en el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Copias de seguridad") {
                if copias.isEmpty {
                    Text("Sin copias todavía para \(usuario?.nombre ?? "este usuario"). "
                         + "Importa tu partida o crea la primera copia al jugar "
                         + "con el motor.")
                        .foregroundStyle(.secondary)
                }
                ForEach(copias) { copia in filaCopia(copia) }
            }
            Section {
                Button("Copia de seguridad de la partida") {
                    aviso = "Todavía no hay partida viva de "
                        + "«\(juego?.catalogo.nombre ?? "este juego")» en este "
                        + "iPhone: la copia en caliente se crea al jugar con el "
                        + "motor. Mientras tanto puedes importar tu partida."
                }
                Button("Importar partida (archivo o carpeta)") {
                    importando = true
                }
                Text("También valen partidas de emuladores: se registran con su "
                     + "fecha y su archivo; la comparación/migración de formato "
                     + "la hace el motor al restaurar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Carpeta de partidas") {
                LabeledContent("Dónde viven",
                               value: "Archivos › Peanuts › saves")
                Text("Una subcarpeta por title ID (saves/"
                     + "\(juego?.catalogo.titleID ?? "…")), visible en "
                     + "Archivos como la carpeta de partidas del original; "
                     + "sin Syncthing nativo, esa carpeta hace el mismo "
                     + "papel. Elegir otra carpeta externa con selector "
                     + "aún no está: la ruta del motor es esta.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Partidas")
        .fileImporter(isPresented: $importando,
                      allowedContentTypes: [.item, .folder, .zip],
                      allowsMultipleSelection: true) { resultado in
            guard case .success(let urls) = resultado, let usuario else { return }
            var copiadas = 0
            var fallos: [String] = []
            for url in urls {
                let accediendo = url.startAccessingSecurityScopedResource()
                let tamano = (try? url.resourceValues(forKeys: [.fileSizeKey]))?
                    .fileSize
                // Copia real a Documents/Peanuts/saves/<title ID>/
                // importadas/<usuario>/ (visible en Archivos), sin
                // pisar una anterior del mismo nombre.
                var destino: URL?
                if let saves = RutasJuego.saves(titleID: juegoID) {
                    RutasJuego.prepararCarpetasVisibles()
                    let carpeta = saves
                        .appendingPathComponent("importadas/\(usuario.id)",
                                                isDirectory: true)
                    try? FileManager.default.createDirectory(
                        at: carpeta, withIntermediateDirectories: true)
                    var candidato = carpeta.appendingPathComponent(
                        url.lastPathComponent)
                    var n = 2
                    while FileManager.default.fileExists(atPath: candidato.path) {
                        candidato = carpeta.appendingPathComponent(
                            "\(url.deletingPathExtension().lastPathComponent) (\(n))"
                            + (url.pathExtension.isEmpty
                               ? "" : ".\(url.pathExtension)"))
                        n += 1
                    }
                    do {
                        try FileManager.default.copyItem(at: url, to: candidato)
                        destino = candidato
                        copiadas += 1
                    } catch {
                        fallos.append("\(url.lastPathComponent): "
                                      + error.localizedDescription)
                    }
                } else {
                    fallos.append("\(url.lastPathComponent): sin carpeta de documentos")
                }
                if accediendo { url.stopAccessingSecurityScopedResource() }
                tienda.superficie.copiasPartida.append(CopiaPartida(
                    juegoID: juegoID, usuarioID: usuario.id,
                    nombre: url.deletingPathExtension().lastPathComponent,
                    origen: destino == nil ? "Importada (solo registro)"
                                           : "Importada a Archivos",
                    nombreArchivo: destino?.lastPathComponent
                        ?? url.lastPathComponent,
                    bookmark: tienda.bookmark(de: destino ?? url),
                    tamanoBytes: tamano))
            }
            aviso = fallos.isEmpty
                ? "Partida importada a Archivos › Peanuts › saves › "
                    + "\(juegoID) › importadas, y registrada con fecha de hoy."
                : "Copiadas \(copiadas) de \(urls.count). No se pudo copiar: "
                    + fallos.joined(separator: "; ")
                    + ". El registro queda igualmente."
        }
        .alert("Partidas", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .confirmationDialog("¿Borrar esta copia de la lista?",
                            isPresented: Binding(
                                get: { confirmarBorrar != nil },
                                set: { if !$0 { confirmarBorrar = nil } }),
                            titleVisibility: .visible) {
            Button("Seguir sin borrar", role: .cancel) {}
            Button("Borrar registro", role: .destructive) {
                if let copia = confirmarBorrar {
                    tienda.superficie.copiasPartida.removeAll { $0.id == copia.id }
                }
                confirmarBorrar = nil
            }
        } message: {
            Text("Se quita el registro de Peanuts; tu archivo original no se toca.")
        }
    }

    private func filaCopia(_ copia: CopiaPartida) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(copia.nombre).font(.subheadline.bold())
                    Text(detalle(copia)).font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    Button("Restaurar") { restaurar(copia) }
                    Menu("Copiar a otro usuario") {
                        ForEach(tienda.superficie.usuarios.filter {
                            $0.id != copia.usuarioID }) { otro in
                            Button(otro.nombre) { copiar(copia, a: otro) }
                        }
                    }
                    Button("Borrar", role: .destructive) {
                        confirmarBorrar = copia
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
            if let restaurada = copia.restauradaEl {
                Label("Restauración pedida el \(fecha(restaurada))",
                      systemImage: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func detalle(_ copia: CopiaPartida) -> String {
        var partes = [fecha(copia.fecha), copia.origen]
        if let archivo = copia.nombreArchivo { partes.append(archivo) }
        if let tamano = copia.tamanoBytes {
            partes.append(ByteCountFormatter.string(
                fromByteCount: Int64(tamano), countStyle: .file))
        }
        return partes.joined(separator: " · ")
    }

    private func fecha(_ fecha: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "es_ES")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: fecha)
    }

    private func restaurar(_ copia: CopiaPartida) {
        if let i = tienda.superficie.copiasPartida
            .firstIndex(where: { $0.id == copia.id }) {
            tienda.superficie.copiasPartida[i].restauradaEl = Date()
        }
        aviso = "Restauración registrada. Aplicarla sobre la partida viva lo "
            + "hace el motor al jugar; tu copia queda intacta."
    }

    private func copiar(_ copia: CopiaPartida, a otro: Usuario) {
        var nueva = copia
        nueva.id = UUID().uuidString
        nueva.usuarioID = otro.id
        nueva.fecha = Date()
        nueva.origen = "Copiada de otro usuario"
        nueva.restauradaEl = nil
        tienda.superficie.copiasPartida.append(nueva)
        aviso = "Copia registrada para \(otro.nombre)."
    }
}

/// Mods y trucos por juego, traducción de `mods/*` del original: añadir
/// desde archivo/zip/carpeta con su disposición detectada (Atmosphère,
/// Yuzu/Eden, Ryujinx, SD, DLC; `.pchtxt`, IPS, `.mncf`, trucos),
/// interruptor por mod, orden (cuál gana) por arrastre, trucos con
/// interruptores y campos numéricos, «Get mods» (la página del mod en
/// el navegador; la app nunca descarga un mod) y mod kits firmados
/// solo con permiso. Aplicarlos y construir los mods de código lo
/// hace el motor y se declara.
struct ModsJuegoView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @State private var selector: SelectorMods?
    enum SelectorMods { case mods, trucos, kit }
    @State private var aviso: String?
    @State private var kitsPermitidos = ModKits.permitido
    @State private var comprobandoKits = false
    @State private var libroKits: ModKits.Libro? = ModKits.libroGuardado()

    private var mods: [ModJuego] {
        tienda.superficie.mods.filter { $0.juegoID == juegoID }
    }
    private var trucos: [TrucoJuego] {
        tienda.superficie.trucos.filter { $0.juegoID == juegoID }
    }

    var body: some View {
        Form {
            Section {
                if let ajustes = tienda.ajustesDeJuego(id: juegoID) {
                    Toggle("Trucos activados", isOn: ajustes.trucosActivados)
                }
            }
            Section("Mods (en orden: el de arriba gana)") {
                if mods.isEmpty {
                    Text("Ningún mod añadido todavía.")
                        .foregroundStyle(.secondary)
                }
                ForEach(mods) { mod in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mod.nombre)
                            Text(detalleMod(mod))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding<Bool>(
                            get: { tienda.superficie.mods
                                .first { $0.id == mod.id }?.activado ?? false },
                            set: { nuevo in
                                if let i = tienda.superficie.mods
                                    .firstIndex(where: { $0.id == mod.id }) {
                                    tienda.superficie.mods[i].activado = nuevo
                                }
                            }))
                        .labelsHidden()
                    }
                }
                .onDelete { indices in
                    let ids = indices.map { mods[$0].id }
                    tienda.superficie.mods.removeAll { ids.contains($0.id) }
                }
                .onMove { origen, destino in moverMods(origen, destino) }
                Button("Añadir mod (archivo, zip o carpeta)") {
                    selector = .mods
                }
                Text("Formatos comunes: Atmosphère (romfs/exefs), parches "
                     + ".pchtxt, IPS y .mncf. Se aplican al construir/jugar "
                     + "con el motor; nada se descarga sin tu permiso.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Trucos") {
                if trucos.isEmpty {
                    Text("Sin trucos. Importa un archivo de trucos y cada "
                         + "sección [Nombre] entra con su interruptor.")
                        .foregroundStyle(.secondary)
                }
                ForEach(trucos) { truco in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(truco.nombre)
                            if let archivo = truco.nombreArchivo {
                                Text(archivo).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        TextField("Valor", text: Binding<String>(
                            get: { tienda.superficie.trucos
                                .first { $0.id == truco.id }?.valorNumerico ?? "" },
                            set: { nuevo in
                                if let i = tienda.superficie.trucos
                                    .firstIndex(where: { $0.id == truco.id }) {
                                    tienda.superficie.trucos[i].valorNumerico = nuevo
                                }
                            }))
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                        Toggle("", isOn: Binding<Bool>(
                            get: { tienda.superficie.trucos
                                .first { $0.id == truco.id }?.activado ?? false },
                            set: { nuevo in
                                if let i = tienda.superficie.trucos
                                    .firstIndex(where: { $0.id == truco.id }) {
                                    tienda.superficie.trucos[i].activado = nuevo
                                }
                            }))
                        .labelsHidden()
                    }
                }
                .onDelete { indices in
                    let ids = indices.map { trucos[$0].id }
                    tienda.superficie.trucos.removeAll { ids.contains($0.id) }
                }
                Button("Importar trucos (archivo .txt)") {
                    selector = .trucos
                }
                if !trucos.isEmpty {
                    ShareLink(item: textoTrucos()) {
                        Label("Exportar trucos (formato Atmosphère)",
                              systemImage: "square.and.arrow.up")
                    }
                    Button("Apagar todos los trucos") {
                        for i in tienda.superficie.trucos.indices
                        where tienda.superficie.trucos[i].juegoID == juegoID {
                            tienda.superficie.trucos[i].activado = false
                        }
                    }
                }
                Text("En vivo y tras actualizar el juego los reaplica el motor, "
                     + "verificando antes de escribir, como el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Get mods") {
                let entradas = libroKits.map {
                    ModKits.catalogo(de: $0).filter {
                        $0.titleID == juegoID.uppercased()
                    }
                } ?? []
                if entradas.isEmpty {
                    Text(libroKits == nil
                         ? "Sin lista de mod kits todavía: el catálogo viene "
                           + "en esa lista firmada. Permite las descargas y "
                           + "comprueba una vez."
                         : "El catálogo no tiene mods probados para este juego.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(entradas) { entrada in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entrada.nombre).font(.subheadline.bold())
                        Text("De \(entrada.por)"
                             + (entrada.kit != nil
                                ? " · se convierte con su mod kit" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(Array(entrada.estados.enumerated()),
                                id: \.offset) { _, estado in
                            Text("\(estado.mod) en el juego \(estado.juego): "
                                 + "\(textoEstadoCatalogo(estado.estado)) — "
                                 + "\(estado.dice) (\(estado.dispositivo), "
                                 + "\(estado.fecha))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let pagina = entrada.paginaDescarga,
                           let url = URL(string: pagina) {
                            Link("Obtener (página del mod)", destination: url)
                        }
                    }
                    .padding(.vertical, 2)
                }
                Text("Peanuts nunca descarga un mod: «Obtener» abre su "
                     + "página en tu navegador y el archivo vuelve por "
                     + "«Añadir mod», como el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Mod kits") {
                Toggle("Descargar mod kits", isOn: $kitsPermitidos)
                    .onChange(of: kitsPermitidos) { _, nuevo in
                        ModKits.permitido = nuevo
                    }
                Button(comprobandoKits ? "Comprobando…" : "Comprobar ahora") {
                    comprobarKits()
                }
                .disabled(!kitsPermitidos || comprobandoKits)
                Button("Usar un archivo de kit…") { selector = .kit }
                if let libroKits {
                    let deEsteJuego = libroKits.kits.filter {
                        $0.titleID == juegoID.uppercased()
                    }
                    if deEsteJuego.isEmpty {
                        Text("La lista firmada no trae mod kit para este juego.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(deEsteJuego) { kit in
                        LabeledContent(
                            "Mod kit \(kit.port) \(kit.version)",
                            value: !kit.corre
                                ? "necesita una app más nueva"
                                : ModKits.estaAqui(kit)
                                    ? "en este iPhone" : "sin descargar")
                    }
                }
                Text("Un mod kit convierte un mod hecho para otra versión "
                     + "del juego; trae solo la receta, nunca el mod. La "
                     + "lista va firmada y cada kit se comprueba por su "
                     + "huella antes de guardarse.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Mods y trucos")
        .toolbar { EditButton() }
        .onAppear { migrarLegado() }
        .fileImporter(isPresented: Binding(
                        get: { selector != nil },
                        set: { if !$0 { selector = nil } }),
                      allowedContentTypes: selector == .mods
                          ? [.item, .folder, .zip] : [.item],
                      allowsMultipleSelection: true) { resultado in
            let destino = selector
            selector = nil
            guard case .success(let urls) = resultado else { return }
            if destino == .kit {
                if let url = urls.first { importarKit(url) }
            } else if destino == .mods {
                for url in urls { registrarMod(url) }
            } else {
                var leidos = 0
                for url in urls { leidos += registrarTrucos(url) }
                aviso = leidos > 0
                    ? "\(leidos) truco(s) importados con su interruptor."
                    : "No se encontraron secciones [Nombre] en ese archivo."
            }
        }
        .alert("Mods y trucos", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
    }

    /// Los nombres guardados por la versión anterior entran como mods.
    private func migrarLegado() {
        guard mods.isEmpty,
              let ajustes = tienda.ajustesDeJuego(id: juegoID),
              !ajustes.wrappedValue.mods.isEmpty else { return }
        for nombre in ajustes.wrappedValue.mods {
            tienda.superficie.mods.append(ModJuego(
                juegoID: juegoID,
                nombre: (nombre as NSString).deletingPathExtension,
                tipo: Self.tipo(deNombre: nombre),
                nombreArchivo: nombre))
        }
        ajustes.wrappedValue.mods = []
    }

    static func tipo(deNombre nombre: String) -> String {
        let bajo = nombre.lowercased()
        if bajo.contains("romfs") { return "romfs" }
        if bajo.contains("exefs") { return "exefs" }
        if bajo.hasSuffix(".pchtxt") { return ".pchtxt" }
        if bajo.hasSuffix(".ips") { return "IPS" }
        if bajo.hasSuffix(".mncf") { return ".mncf" }
        if bajo.hasSuffix(".zip") { return "zip" }
        if bajo.hasSuffix(".txt") { return "Trucos" }
        return "Carpeta"
    }

    private func detalleMod(_ mod: ModJuego) -> String {
        var partes = [mod.tipo]
        if let disposicion = mod.disposicion { partes.append(disposicion) }
        if let kit = mod.kitPort {
            partes.append("mod kit \(kit)"
                + (mod.kitVersion.map { " \($0)" } ?? ""))
        }
        if mod.tocaCodigo {
            partes.append("toca código: su construcción llega con el motor")
        }
        return partes.joined(separator: " · ")
    }

    private func textoEstadoCatalogo(_ estado: String) -> String {
        switch estado {
        case "works": return "funciona"
        case "broken": return "no funciona"
        case "port": return "funciona convertido con su mod kit"
        case "build": return "funciona con construcción con mods"
        default: return "sin probar"
        }
    }

    private func comprobarKits() {
        comprobandoKits = true
        Task {
            do {
                libroKits = try await ModKits.actualizar()
                aviso = "Lista de mod kits comprobada y verificada."
            } catch let error as ModKits.ErrorKits {
                aviso = error.texto
            } catch {
                aviso = "No se pudo comprobar: \(error.localizedDescription)"
            }
            comprobandoKits = false
        }
    }

    private func importarKit(_ url: URL) {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let datos = try? Data(contentsOf: url),
              datos.count <= ModKits.maxKit else {
            aviso = "Ese archivo no se pudo leer o es demasiado grande "
                + "para un mod kit."
            return
        }
        do {
            let kit = try ModKits.importarArchivo(datos)
            aviso = "Mod kit \(kit.port) \(kit.version) guardado y "
                + "comprobado contra la lista firmada."
        } catch let error as ModKits.ErrorKits {
            aviso = error.texto
        } catch {
            aviso = "No se guardó el kit: \(error.localizedDescription)"
        }
    }

    /// Nombres de un mod elegido: de un zip por su directorio
    /// central (sin descomprimir) o enumerando la carpeta.
    private func nombresDelMod(_ url: URL) -> [String] {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        var esCarpeta: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path,
                                          isDirectory: &esCarpeta),
           esCarpeta.boolValue {
            let base = url.path.hasSuffix("/") ? url.path : url.path + "/"
            let enumerador = FileManager.default.enumerator(atPath: url.path)
            var nombres: [String] = []
            while let relativo = enumerador?.nextObject() as? String {
                nombres.append(relativo)
                if nombres.count > 200_000 { break }
            }
            _ = base
            return nombres
        }
        if url.pathExtension.lowercased() == "zip",
           let datos = try? Data(contentsOf: url),
           let nombres = ModKits.nombresEnZip(datos) {
            return nombres
        }
        return [url.lastPathComponent]
    }

    private func registrarMod(_ url: URL) {
        if tienda.superficie.mods.contains(where: {
            $0.juegoID == juegoID && $0.nombreArchivo == url.lastPathComponent
        }) { return }
        let nombres = nombresDelMod(url)
        let disposicion = ModKits.disposicion(nombres: nombres,
                                              titleID: juegoID)
        if let otro = disposicion?.otroJuego {
            aviso = "Ese mod es para otro juego (title ID \(otro)), no "
                + "para este. No se ha añadido."
            return
        }
        var mod = ModJuego(
            juegoID: juegoID,
            nombre: url.deletingPathExtension().lastPathComponent,
            tipo: Self.tipo(deNombre: url.lastPathComponent),
            nombreArchivo: url.lastPathComponent,
            bookmark: tienda.bookmark(de: url))
        mod.disposicion = disposicion?.resumen
        if disposicion?.tocaCodigo == true, mod.tipo == "Carpeta" {
            mod.tipo = "exefs"
        }
        if let conKit = ModKits.modConKit(titleID: juegoID,
                                          nombres: nombres) {
            mod.kitPort = conKit.port
            mod.nombre = conKit.nombre
            if let libroKits,
               let kit = ModKits.masNuevo(titleID: juegoID,
                                          port: conKit.port,
                                          en: libroKits) {
                mod.kitVersion = kit.version
                aviso = "«\(conKit.nombre)» se convierte con su mod kit "
                    + "\(kit.version)"
                    + (ModKits.estaAqui(kit)
                       ? ", que ya está en este iPhone."
                       : kitsPermitidos
                           ? "; se descarga al comprobar los mod kits."
                           : ". Permite las descargas de mod kits o usa "
                             + "un archivo de kit; sin kit no se añade "
                             + "convertido.")
            }
        }
        tienda.superficie.mods.append(mod)
    }

    /// Lee un archivo de trucos: cada sección [Nombre] es un truco.
    private func registrarTrucos(_ url: URL) -> Int {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let datos = try? Data(contentsOf: url), datos.count <= 1024 * 1024,
              let texto = String(data: datos, encoding: .utf8) else { return 0 }
        var leidos = 0
        var actual: String? = nil
        var codigo: [String] = []
        func cerrar() {
            guard let nombre = actual else { return }
            if !tienda.superficie.trucos.contains(where: {
                $0.juegoID == juegoID && $0.nombre == nombre }) {
                tienda.superficie.trucos.append(TrucoJuego(
                    juegoID: juegoID, nombre: nombre,
                    nombreArchivo: url.lastPathComponent,
                    codigo: codigo.isEmpty ? nil : codigo.joined(separator: "\n")))
                leidos += 1
            }
            actual = nil; codigo = []
        }
        for linea in texto.split(separator: "\n", omittingEmptySubsequences: false) {
            let limpia = linea.trimmingCharacters(in: .whitespaces)
            if limpia.hasPrefix("["), limpia.hasSuffix("]"), limpia.count > 2 {
                cerrar()
                actual = String(limpia.dropFirst().dropLast())
            } else if actual != nil, !limpia.isEmpty {
                codigo.append(limpia)
            }
        }
        cerrar()
        return leidos
    }

    private func textoTrucos() -> String {
        trucos.map { truco in
            var texto = "[\(truco.nombre)]\n"
            if let codigo = truco.codigo, !codigo.isEmpty {
                texto += codigo + "\n"
            } else if !truco.valorNumerico.isEmpty {
                texto += truco.valorNumerico + "\n"
            }
            return texto
        }.joined(separator: "\n")
    }

    private func moverMods(_ origen: IndexSet, _ destino: Int) {
        var deEsteJuego = mods
        deEsteJuego.move(fromOffsets: origen, toOffset: destino)
        let otros = tienda.superficie.mods.filter { $0.juegoID != juegoID }
        tienda.superficie.mods = deEsteJuego + otros
    }
}
