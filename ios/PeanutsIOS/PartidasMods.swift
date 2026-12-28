import Darwin
import SwiftUI
import UniformTypeIdentifiers

/// Partidas por juego y por usuario, traducción de `app/Save*` del
/// original: copia de seguridad con fecha, restaurar, importar, copiar a
/// otro usuario y borrar. Todo es copia real de archivos: la viva es
/// saves/<title ID>_user_<uid> (hermana de DM_SAVE, como
/// dm_account_save_dir; la raíz saves/<title ID> antigua solo se
/// lee si aún no se migró) y, para el primer usuario, la de
/// dispositivo saves/<title ID>_device en la misma copia
/// (main/ + device/, como SaveStore del original); las
/// copias e importadas viven fuera de DM_SAVE, en
/// importadas/<title ID>/<usuario>/, para que el motor no las monte
/// como parte de la partida. Restaurar hace antes una copia
/// automática de la viva. Nada sale del dispositivo.
struct PartidasJuegoView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @State private var importando = false
    @State private var aviso: String?
    @State private var confirmarBorrar: CopiaPartida?
    @State private var confirmarRestaurar: CopiaPartida?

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
                         + "Crea una de la partida viva o importa la tuya.")
                        .foregroundStyle(.secondary)
                }
                ForEach(copias) { copia in filaCopia(copia) }
            }
            Section {
                Button("Copia de seguridad de la partida") {
                    crearCopiaSeguridad()
                }
                Button("Importar partida (archivo, zip o carpeta)") {
                    importando = true
                }
                Text("La copia se hace de verdad, archivo a archivo, a "
                     + "importadas/ fuera de la carpeta viva. También valen "
                     + "partidas de emuladores: se copian tal cual y se "
                     + "registran con su fecha; si su formato no es el de "
                     + "la consola, el juego puede no reconocerlas al "
                     + "restaurar, y eso no se disimula.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Carpeta de partidas") {
                LabeledContent("Dónde viven",
                               value: "Archivos › Peanuts › saves")
                Text("La partida viva de este juego es saves/"
                     + "\(juego?.catalogo.titleID ?? "…")_user_<uid> "
                     + "(hermana de DM_SAVE, una por usuario), visible en Archivos "
                     + "como en el original. "
                     + "Las copias e importadas van a importadas/"
                     + "\(juego?.catalogo.titleID ?? "…"), fuera de "
                     + "DM_SAVE, para que el motor no las monte como "
                     + "parte de la partida. Elegir otra carpeta externa "
                     + "con selector aún no está: la ruta del motor es esta.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Partidas")
        .fileImporter(isPresented: $importando,
                      allowedContentTypes: [.item, .folder, .zip],
                      allowsMultipleSelection: true) { resultado in
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                // Cancelar no avisa; un fallo real del selector, sí.
                aviso = mensajeErrorSelector(error, que: "la partida")
                return
            }
            guard let usuario else { return }
            var copiadas = 0
            var fallos: [String] = []
            for url in urls {
                let accediendo = url.startAccessingSecurityScopedResource()
                // Copia real a Documents/Peanuts/importadas/<title ID>/
                // <usuario>/, fuera de DM_SAVE (saves/<title ID> es la
                // partida viva que monta el motor), sin pisar una
                // anterior del mismo nombre. Solo se registra lo que
                // se copió de verdad.
                if let carpeta = carpetaImportadas(usuarioID: usuario.id) {
                    do {
                        try validarImportada(url)
                        try FileManager.default.createDirectory(
                            at: carpeta, withIntermediateDirectories: true)
                        let destino = try copiarAtomico(
                            url, en: carpeta,
                            nombre: url.lastPathComponent)
                        copiadas += 1
                        tienda.superficie.copiasPartida.append(CopiaPartida(
                            juegoID: juegoID, usuarioID: usuario.id,
                            nombre: esCarpeta(url)
                                ? url.lastPathComponent
                                : url.deletingPathExtension()
                                    .lastPathComponent,
                            origen: "Importada",
                            nombreArchivo: destino.lastPathComponent,
                            bookmark: tienda.bookmark(de: destino),
                            tamanoBytes: tamanoRecursivo(destino)))
                    } catch {
                        fallos.append("\(url.lastPathComponent): "
                                      + motivoErrorArchivo(error))
                    }
                } else {
                    fallos.append("\(url.lastPathComponent): "
                                  + "sin carpeta de documentos")
                }
                if accediendo { url.stopAccessingSecurityScopedResource() }
            }
            aviso = fallos.isEmpty
                ? "Partida importada a Archivos › Peanuts › importadas › "
                    + "\(juegoID), fuera de la carpeta viva, y registrada "
                    + "con fecha de hoy. Para jugarla, Restaurar."
                : "Copiadas \(copiadas) de \(urls.count). No se pudo "
                    + "copiar: " + fallos.joined(separator: "; ")
                    + ". Lo no copiado no se ha registrado."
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
            Button("Borrar copia", role: .destructive) {
                if let copia = confirmarBorrar { borrarCopia(copia) }
                confirmarBorrar = nil
            }
        } message: {
            Text("Se borra la copia que Peanuts guarda en importadas/ y su registro; tu archivo original, fuera de Peanuts, no se toca.")
        }
        .confirmationDialog("¿Restaurar esta copia?",
                            isPresented: Binding(
                                get: { confirmarRestaurar != nil },
                                set: { if !$0 { confirmarRestaurar = nil } }),
                            titleVisibility: .visible) {
            Button("Seguir sin restaurar", role: .cancel) {}
            Button("Restaurar", role: .destructive) {
                if let copia = confirmarRestaurar { restaurar(copia) }
                confirmarRestaurar = nil
            }
        } message: {
            Text("Sustituye la partida viva de "
                 + "\(usuario?.nombre ?? "este usuario") por «"
                 + "\(confirmarRestaurar?.nombre ?? "")». Antes se guarda "
                 + "una copia automática de la viva, por si quieres volver.")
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
                    Button("Restaurar") { confirmarRestaurar = copia }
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
                Label("Restaurada el \(fecha(restaurada))",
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

    // MARK: Rutas y copia real de archivos

    /// importadas/<title ID>/<usuario>/ en Documents/Peanuts, fuera
    /// de DM_SAVE. Ahí viven copias e importadas.
    /// Un componente de ruta guardado (title ID, usuario,
    /// nombre de archivo de una copia): ni separadores ni
    /// «.»/«..» ni controles. Sin esto, un registro viejo o
    /// tocado con «../../» salía de importadas/ al localizar
    /// y al borrar (el prefijo léxico lo dejaba pasar).
    static func componenteSeguro(_ texto: String) -> Bool {
        !texto.isEmpty && texto != "." && texto != ".."
            && !texto.contains("/") && !texto.contains("\\")
            && texto.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0)
            }
    }

    private func carpetaImportadas(usuarioID: String) -> URL? {
        guard Self.componenteSeguro(juegoID),
              Self.componenteSeguro(usuarioID) else { return nil }
        RutasJuego.prepararCarpetasVisibles()
        return RutasJuego.visible?
            .appendingPathComponent("importadas", isDirectory: true)
            .appendingPathComponent(juegoID, isDirectory: true)
            .appendingPathComponent(usuarioID, isDirectory: true)
    }

    private func esCarpeta(_ url: URL) -> Bool {
        var carpeta: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path,
                                              isDirectory: &carpeta)
            && carpeta.boolValue
    }

    private func tieneArchivos(_ url: URL) -> Bool {
        guard esCarpeta(url) else {
            return FileManager.default.fileExists(atPath: url.path)
        }
        let hijos = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil)) ?? []
        // La raíz antigua puede traer importadas/ y las subcarpetas
        // de los usuarios: eso solo no es una partida.
        let noPartida = Set(tienda.superficie.usuarios.map(\.id)
                            + ["importadas"])
        return hijos.contains { !noPartida.contains($0.lastPathComponent) }
    }

    /// Algún archivo regular de verdad dentro (una carpeta
    /// con solo subcarpetas vacías no es una partida).
    private func tieneArchivosReales(_ url: URL) -> Bool {
        if !esCarpeta(url) {
            return FileManager.default.fileExists(atPath: url.path)
        }
        let enumerador = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey])
        while let hijo = enumerador?.nextObject() as? URL {
            if (try? hijo.resourceValues(
                forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                return true
            }
        }
        return false
    }

    /// La carpeta viva de un usuario si ya existe:
    /// saves/<title ID>_user_<uid>. Solo para el primer
    /// usuario se acepta además la raíz saves/<title ID> antigua, de
    /// antes de separar por usuario y aún sin migrar al arrancar.
    private func carpetaVivaExistente(_ usuario: Usuario) -> URL? {
        guard let propia = RutasJuego.saves(titleID: juegoID,
                                            usuarioID: usuario.id)
        else { return nil }
        if esCarpeta(propia), tieneArchivos(propia) { return propia }
        let esPrimero = tienda.superficie.usuarios.first?.id == usuario.id
        if esPrimero,
           let raiz = RutasJuego.saves(titleID: juegoID),
           esCarpeta(raiz), tieneArchivos(raiz) {
            return raiz
        }
        return esCarpeta(propia) ? propia : nil
    }

    /// Dónde se restaura: saves/<title ID>_user_<uid>, que es
    /// lo que el arranque monta para ese usuario.
    private func carpetaVivaDestino(_ usuario: Usuario) -> URL? {
        RutasJuego.saves(titleID: juegoID, usuarioID: usuario.id)
    }

    /// La de dispositivo, común a todos los usuarios
    /// (`<DM_SAVE>_device`, hle_fs.c): solo entra en la copia
    /// del primer usuario y solo se restaura para él, como
    /// SaveStore (la de otro usuario es solo su cuenta).
    private func carpetaDispositivo() -> URL? {
        RutasJuego.saves(titleID: juegoID).map {
            URL(fileURLWithPath: $0.path + "_device", isDirectory: true)
        }
    }

    private func esPrimero(_ usuario: Usuario) -> Bool {
        tienda.superficie.usuarios.first?.id == usuario.id
    }

    /// Antes de registrar una importada: carpeta con archivos,
    /// archivo no vacío o zip legible y no vacío. Una vacía o
    /// ilegible registrada solo fallaba al restaurar.
    private func validarImportada(_ url: URL) throws {
        func fallo(_ texto: String) -> NSError {
            NSError(domain: "Partidas", code: 3, userInfo: [
                NSLocalizedDescriptionKey: texto])
        }
        if esCarpeta(url) {
            guard tieneArchivos(url) else {
                throw fallo("esa carpeta está vacía: no es una partida")
            }
            return
        }
        let tamano = (try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard tamano > 0 else {
            throw fallo("ese archivo está vacío: no es una partida")
        }
        if url.pathExtension.lowercased() == "zip" {
            // Solo el directorio central, leído por trozos:
            // cargar y descomprimir un zip de gigas para
            // validarlo mataba la app en LiveContainer.
            guard tamano <= 4 << 30, Self.zipConArchivos(url)
            else {
                throw fallo("ese zip no se puede leer como partida "
                            + "o está vacío")
            }
        }
    }

    /// ¿El zip trae algún archivo? Lee la cola (fin del
    /// directorio) y el directorio central con topes, sin
    /// cargar el zip ni descomprimir nada.
    static func zipConArchivos(_ url: URL) -> Bool {
        guard let lector = try? FileHandle(forReadingFrom: url),
              let tamano = try? lector.seekToEnd(), tamano >= 22
        else { return false }
        defer { try? lector.close() }
        func leer(_ desde: UInt64, _ cuanto: Int) -> [UInt8]? {
            guard cuanto >= 0, cuanto <= 16 << 20,
                  (try? lector.seek(toOffset: desde)) != nil,
                  let datos = try? lector.read(upToCount: cuanto),
                  datos.count == cuanto else { return nil }
            return [UInt8](datos)
        }
        func u16(_ b: [UInt8], _ en: Int) -> Int {
            Int(b[en]) | Int(b[en + 1]) << 8
        }
        func u32(_ b: [UInt8], _ en: Int) -> Int {
            Int(b[en]) | Int(b[en + 1]) << 8
                | Int(b[en + 2]) << 16 | Int(b[en + 3]) << 24
        }
        let cola = Int(min(tamano, UInt64(22 + 65535)))
        guard let fin = leer(tamano - UInt64(cola), cola) else {
            return false
        }
        var eocd: Int?
        var cursor = cola - 22
        while cursor >= 0 {
            if u32(fin, cursor) == 0x0605_4B50 { eocd = cursor; break }
            cursor -= 1
        }
        guard let eocd else { return false }
        let entradas = u16(fin, eocd + 10)
        let centralBytes = u32(fin, eocd + 12)
        let centralEn = u32(fin, eocd + 16)
        guard entradas > 0, entradas <= 100_000,
              centralBytes <= 16 << 20,
              UInt64(centralEn + centralBytes) <= tamano,
              let central = leer(UInt64(centralEn), centralBytes)
        else { return false }
        var en = 0
        for _ in 0..<entradas {
            guard en + 46 <= central.count,
                  u32(central, en) == 0x0201_4B50 else { return false }
            let nombreLargo = u16(central, en + 28)
            let extraLargo = u16(central, en + 30)
            let comentarioLargo = u16(central, en + 32)
            guard en + 46 + nombreLargo <= central.count
            else { return false }
            let nombre = String(
                decoding: central[(en + 46)..<(en + 46 + nombreLargo)],
                as: UTF8.self)
            if !nombre.hasSuffix("/") { return true }
            en += 46 + nombreLargo + extraLargo + comentarioLargo
        }
        return false
    }

    /// Borra la copia guardada en importadas/ y su registro.
    /// Si el archivo ya no está, el registro se va igual y se
    /// dice; el original del jugador nunca se toca.
    private func borrarCopia(_ copia: CopiaPartida) {
        var borrado = false
        if let fuente = localizar(copia),
           let carpeta = carpetaImportadas(usuarioID: copia.usuarioID),
           fuente.standardizedFileURL.path.hasPrefix(
               carpeta.standardizedFileURL.path + "/") {
            borrado = (try? FileManager.default.removeItem(
                at: fuente)) != nil
        }
        tienda.superficie.copiasPartida.removeAll { $0.id == copia.id }
        aviso = borrado
            ? "Copia borrada de importadas/ y de la lista."
            : "Registro borrado. El archivo de la copia ya no "
                + "estaba en importadas/ o no se pudo borrar."
    }

    private func destinoLibre(en carpeta: URL, nombre: String) -> URL {
        var candidato = carpeta.appendingPathComponent(nombre)
        let base = (nombre as NSString).deletingPathExtension
        let ext = (nombre as NSString).pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: candidato.path) {
            candidato = carpeta.appendingPathComponent(
                "\(base) (\(n))" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return candidato
    }

    /// Copia a un escenificado «.parcial-<uuid>» en la misma
    /// carpeta y renombra al destino libre solo al completar:
    /// un corte o un disco lleno no deja una copia a medias
    /// con nombre bueno que luego se restaura como entera.
    private func copiarAtomico(_ origen: URL, en carpeta: URL,
                               nombre: String) throws -> URL {
        let fm = FileManager.default
        let parcial = carpeta.appendingPathComponent(
            ".parcial-\(UUID().uuidString)")
        do {
            try fm.copyItem(at: origen, to: parcial)
            let destino = destinoLibre(en: carpeta, nombre: nombre)
            try fm.moveItem(at: parcial, to: destino)
            return destino
        } catch {
            try? fm.removeItem(at: parcial)
            throw error
        }
    }

    private func tamanoRecursivo(_ url: URL) -> Int {
        if !esCarpeta(url) {
            return (try? url.resourceValues(forKeys: [.fileSizeKey]))?
                .fileSize ?? 0
        }
        var total = 0
        let enumerador = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey])
        while let hijo = enumerador?.nextObject() as? URL {
            total += (try? hijo.resourceValues(forKeys: [.fileSizeKey]))?
                .fileSize ?? 0
        }
        return total
    }

    /// Fecha del archivo más reciente dentro, para elegir
    /// entre usuarios del emulador como EmulatorSave.
    private func fechaReciente(_ url: URL) -> Date {
        var fecha = Date.distantPast
        let enumerador = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [
                .contentModificationDateKey, .isRegularFileKey])
        while let hijo = enumerador?.nextObject() as? URL {
            let valores = try? hijo.resourceValues(forKeys: [
                .contentModificationDateKey, .isRegularFileKey])
            if valores?.isRegularFile == true,
               let suya = valores?.contentModificationDate {
                fecha = max(fecha, suya)
            }
        }
        return fecha
    }

    /// Copia recursiva de una carpeta a otra nueva, saltando los
    /// nombres dados. De la raíz antigua se saltan importadas/ y las
    /// subcarpetas de los usuarios: copiarlas sería copiar las
    /// copias (y las partidas ajenas) dentro de la copia.
    private func copiarCarpeta(_ origen: URL, a destino: URL,
                               saltar: Set<String> = []) throws {
        try FileManager.default.createDirectory(
            at: destino, withIntermediateDirectories: true)
        let hijos = try FileManager.default.contentsOfDirectory(
            at: origen, includingPropertiesForKeys: nil)
        for hijo in hijos {
            if saltar.contains(hijo.lastPathComponent) {
                continue
            }
            try FileManager.default.copyItem(
                at: hijo,
                to: destino.appendingPathComponent(hijo.lastPathComponent))
        }
    }

    private func marcaFecha(_ fecha: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.string(from: fecha)
    }

    /// Copia de seguridad real de la viva a
    /// importadas/<title ID>/<usuario>/copia-<fecha> y su registro.
    /// Devuelve la copia registrada o el motivo de no hacerla.
    private func hacerCopiaSeguridad(usuario: Usuario, origen: String)
        -> (copia: CopiaPartida?, error: String?) {
        guard let viva = carpetaVivaExistente(usuario), tieneArchivos(viva)
        else {
            return (nil, "Todavía no hay partida viva de "
                + "«\(juego?.catalogo.nombre ?? "este juego")» para "
                + "\(usuario.nombre) en este iPhone: juega una vez o "
                + "importa tu partida y restaura.")
        }
        guard let carpeta = carpetaImportadas(usuarioID: usuario.id) else {
            return (nil, "Sin carpeta de documentos: no se pudo copiar.")
        }
        let ahora = Date()
        do {
            try FileManager.default.createDirectory(
                at: carpeta, withIntermediateDirectories: true)
            let parcial = carpeta.appendingPathComponent(
                ".parcial-\(UUID().uuidString)", isDirectory: true)
            // Si algo falla a mitad, el parcial se tira: no
            // queda una copia incompleta con nombre bueno.
            defer { try? FileManager.default.removeItem(at: parcial) }
            let destino = destinoLibre(
                en: carpeta, nombre: "copia-\(marcaFecha(ahora))")
            let esRaiz = RutasJuego.saves(titleID: juegoID)?.path == viva.path
            let saltar: Set<String> = esRaiz
                ? Set(tienda.superficie.usuarios.map(\.id) + ["importadas"])
                : []
            // Con partida de dispositivo (solo primer usuario):
            // main/ + device/, como SaveStore; sin ella, la
            // carpeta tal cual, como las copias de siempre.
            let dispositivo = esPrimero(usuario)
                ? carpetaDispositivo() : nil
            if let dispositivo, esCarpeta(dispositivo),
               tieneArchivos(dispositivo) {
                try copiarCarpeta(
                    viva,
                    a: parcial.appendingPathComponent(
                        "main", isDirectory: true),
                    saltar: saltar)
                try copiarCarpeta(
                    dispositivo,
                    a: parcial.appendingPathComponent(
                        "device", isDirectory: true))
            } else {
                try copiarCarpeta(viva, a: parcial, saltar: saltar)
            }
            try FileManager.default.moveItem(at: parcial, to: destino)
            let copia = CopiaPartida(
                juegoID: juegoID, usuarioID: usuario.id, fecha: ahora,
                nombre: "Copia \(fecha(ahora))", origen: origen,
                nombreArchivo: destino.lastPathComponent,
                bookmark: tienda.bookmark(de: destino),
                tamanoBytes: tamanoRecursivo(destino))
            tienda.superficie.copiasPartida.append(copia)
            return (copia, nil)
        } catch {
            return (nil, "No se pudo copiar la partida: "
                + motivoErrorArchivo(error))
        }
    }

    private func crearCopiaSeguridad() {
        guard let usuario else {
            aviso = "No hay usuario activo para este juego."
            return
        }
        let resultado = hacerCopiaSeguridad(usuario: usuario,
                                            origen: "Copia de seguridad")
        aviso = resultado.error
            ?? "Copia guardada en importadas/\(juegoID), fuera de la "
                + "carpeta viva, y registrada con fecha de hoy."
    }

    /// El archivo/carpeta de una copia registrada: primero donde la
    /// app la deja hoy, luego donde la dejaban versiones anteriores
    /// (saves/<title ID>/importadas/<usuario>/, dentro de DM_SAVE) y
    /// por último su bookmark.
    private func localizar(_ copia: CopiaPartida) -> URL? {
        if let nombre = copia.nombreArchivo,
           Self.componenteSeguro(nombre) {
            var candidatas: [URL] = []
            if let carpeta = carpetaImportadas(usuarioID: copia.usuarioID) {
                candidatas.append(carpeta.appendingPathComponent(nombre))
            }
            if Self.componenteSeguro(copia.usuarioID),
               let saves = RutasJuego.saves(titleID: juegoID) {
                candidatas.append(saves
                    .appendingPathComponent("importadas",
                                            isDirectory: true)
                    .appendingPathComponent(copia.usuarioID,
                                            isDirectory: true)
                    .appendingPathComponent(nombre))
            }
            for candidata in candidatas
            where FileManager.default.fileExists(atPath: candidata.path) {
                return candidata
            }
        }
        if let bookmark = copia.bookmark {
            var caducado = false
            if let url = try? URL(resolvingBookmarkData: bookmark,
                                  options: [.withoutUI], relativeTo: nil,
                                  bookmarkDataIsStale: &caducado),
               let visible = RutasJuego.visible,
               url.standardizedFileURL.path.hasPrefix(
                   visible.standardizedFileURL.path + "/"),
               FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    /// Restauración real: copia previa automática de la viva y
    /// sustitución de su contenido por el de la copia (carpeta tal
    /// cual; zip descomprimido; archivo suelto dentro de la viva).
    /// Si algo falla a mitad, la viva anterior sigue en su copia
    /// automática y se dice.
    private func restaurar(_ copia: CopiaPartida) {
        guard let usuario = tienda.superficie.usuarios
            .first(where: { $0.id == copia.usuarioID }) else {
            aviso = "Esa copia es de un usuario que ya no existe."
            return
        }
        guard let fuente = localizar(copia) else {
            aviso = "No se encuentra el archivo de «\(copia.nombre)» "
                + "en importadas/ ni por su marcador: no se ha tocado "
                + "la partida viva."
            return
        }
        let accediendo = fuente.startAccessingSecurityScopedResource()
        defer { if accediendo { fuente.stopAccessingSecurityScopedResource() } }
        guard let destino = carpetaVivaDestino(usuario) else {
            aviso = "Sin carpeta de documentos: no se pudo restaurar."
            return
        }
        // Copia previa automática, solo si hay viva que perder. Si
        // falla, no se restaura encima de nada.
        var previa: CopiaPartida?
        if let viva = carpetaVivaExistente(usuario), tieneArchivos(viva) {
            let resultado = hacerCopiaSeguridad(
                usuario: usuario, origen: "Automática antes de restaurar")
            if let error = resultado.error {
                aviso = "No se restauró: la copia previa de la viva "
                    + "falló. " + error
                return
            }
            previa = resultado.copia
        }
        do {
            // Primero a temporal: si la fuente vive dentro de
            // la viva (importadas/ viejo) o el zip está mal, la
            // viva aún no se ha tocado. Después intercambio por
            // renombrado en la misma carpeta (viva -> .old,
            // nueva -> viva) con vuelta atrás si algo falla:
            // nunca queda la viva a medias como al borrar y
            // copiar encima.
            let temporal = FileManager.default.temporaryDirectory
                .appendingPathComponent("restaurar-\(UUID().uuidString)",
                                        isDirectory: true)
            defer { try? FileManager.default.removeItem(at: temporal) }
            try prepararContenido(fuente: fuente, en: temporal)
            let fm = FileManager.default
            var partes: [(nueva: URL, destino: URL)] = []
            let hijosTemporal = (try? fm.contentsOfDirectory(
                at: temporal, includingPropertiesForKeys: nil)) ?? []
            // «Main»/«DEVICE» también es el layout: en el
            // sistema de archivos no se distingue y tratarlo
            // como partida normal metía las carpetas dentro.
            let mainTemporal = hijosTemporal.first {
                $0.lastPathComponent.lowercased() == "main"
            } ?? temporal.appendingPathComponent(
                "main", isDirectory: true)
            let deviceTemporal = hijosTemporal.first {
                $0.lastPathComponent.lowercased() == "device"
            } ?? temporal.appendingPathComponent(
                "device", isDirectory: true)
            let esLayout = esCarpeta(mainTemporal)
                && hijosTemporal.allSatisfy {
                    ["main", "device"].contains(
                        $0.lastPathComponent.lowercased())
                }
            var notaDevice = ""
            if esLayout {
                partes.append((mainTemporal, destino))
                if esCarpeta(deviceTemporal) {
                    if esPrimero(usuario),
                       let dispositivo = carpetaDispositivo() {
                        partes.append((deviceTemporal, dispositivo))
                    } else {
                        notaDevice = " Su partida de dispositivo "
                            + "no se ha restaurado: es común a "
                            + "todos los usuarios y solo entra con "
                            + "la copia del primer usuario."
                    }
                } else if esPrimero(usuario),
                          let dispositivo = carpetaDispositivo(),
                          esCarpeta(dispositivo),
                          tieneArchivos(dispositivo) {
                    notaDevice = " La copia no trae partida de "
                        + "dispositivo: la de ahora se queda."
                }
            } else {
                partes.append((temporal, destino))
            }
            // Nada vacío sustituye a la viva: una copia sin
            // archivos (carpeta vacía, envoltorio sin nada)
            // dejaba la partida en blanco diciendo «restaurada».
            for parte in partes where !tieneArchivosReales(parte.nueva) {
                throw NSError(domain: "Partidas", code: 7, userInfo: [
                    NSLocalizedDescriptionKey:
                        "esa copia no trae archivos de partida: "
                        + "no se ha tocado la viva"])
            }
            // Escenificar cada parte junto a su destino (misma
            // carpeta, renombrado atómico) antes de tocar nada.
            var escenificadas: [(nueva: URL, destino: URL)] = []
            for parte in partes {
                try fm.createDirectory(
                    at: parte.destino.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                let escena = parte.destino.deletingLastPathComponent()
                    .appendingPathComponent(
                        ".restaurar-\(UUID().uuidString)",
                        isDirectory: true)
                try copiarCarpeta(parte.nueva, a: escena)
                escenificadas.append((escena, parte.destino))
            }
            defer {
                for parte in escenificadas {
                    try? fm.removeItem(at: parte.nueva)
                }
            }
            var apartadas: [(vieja: URL, destino: URL)] = []
            do {
                for parte in escenificadas {
                    if fm.fileExists(atPath: parte.destino.path) {
                        let apartada = parte.destino
                            .deletingLastPathComponent()
                            .appendingPathComponent(
                                ".antes-\(UUID().uuidString)",
                                isDirectory: true)
                        try fm.moveItem(at: parte.destino, to: apartada)
                        apartadas.append((apartada, parte.destino))
                    }
                    try fm.moveItem(at: parte.nueva, to: parte.destino)
                }
            } catch {
                // Vuelta atrás: fuera lo nuevo que entró y de
                // vuelta cada viva apartada.
                for parte in escenificadas
                where fm.fileExists(atPath: parte.destino.path)
                    && !apartadas.contains(where: {
                        $0.destino.path == parte.destino.path
                    }) {
                    try? fm.removeItem(at: parte.destino)
                }
                for apartada in apartadas {
                    try? fm.removeItem(at: apartada.destino)
                    try? fm.moveItem(at: apartada.vieja,
                                     to: apartada.destino)
                }
                throw error
            }
            for apartada in apartadas {
                try? fm.removeItem(at: apartada.vieja)
            }
            if let i = tienda.superficie.copiasPartida
                .firstIndex(where: { $0.id == copia.id }) {
                tienda.superficie.copiasPartida[i].restauradaEl = Date()
            }
            aviso = "«\(copia.nombre)» restaurada sobre la partida de "
                + "\(usuario.nombre)."
                + (previa == nil ? ""
                   : " La anterior quedó en su copia automática.")
                + notaDevice
        } catch {
            aviso = "No se pudo restaurar: \(motivoErrorArchivo(error))"
                + (previa == nil ? ""
                   : " La partida anterior está en su copia automática "
                     + "de la lista.")
        }
    }

    /// Deja en `temporal` el contenido a restaurar: la carpeta
    /// tal cual, el zip descomprimido o el archivo suelto.
    /// Envoltorios que se deshacen, como SaveZip/EmulatorSave
    /// del original: main/ (+device/) de una copia, save/ de un
    /// paquete de sincronización, la única carpeta raíz, y el
    /// árbol de un emulador (…/<usuario>/<title ID>/) buscando
    /// la carpeta de este juego hasta 6 niveles; un árbol con
    /// partidas de otros juegos y ninguna de este se rechaza
    /// en vez de restaurar carpetas ajenas en la viva.
    private func prepararContenido(fuente: URL, en temporal: URL) throws {
        try FileManager.default.createDirectory(
            at: temporal, withIntermediateDirectories: true)
        if esCarpeta(fuente) {
            try copiarCarpeta(fuente, a: temporal)
            try desenvolver(temporal)
            return
        }
        if fuente.pathExtension.lowercased() == "zip" {
            // El lector carga el zip y descomprime en memoria:
            // por encima de esto, en LiveContainer la app muere
            // sin decir nada. Mejor rechazarlo con el motivo.
            let tamanoZip = (try? fuente.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard tamanoZip <= 512 << 20 else {
                throw NSError(domain: "Partidas", code: 6, userInfo: [
                    NSLocalizedDescriptionKey:
                        "ese zip pesa más de 512 MiB y restaurarlo "
                        + "lo cargaría entero en memoria: impórtalo "
                        + "descomprimido como carpeta"])
            }
            let datos = try Data(contentsOf: fuente)
            let entradas: [(nombre: String, datos: Data)]
            do {
                entradas = try ZipPnc.leer(datos)
            } catch {
                throw NSError(domain: "Partidas", code: 2, userInfo: [
                    NSLocalizedDescriptionKey:
                        "ese zip no se puede leer como partida "
                        + "(¿demasiados archivos o método no soportado?)"])
            }
            // Zip slip como SaveZip.safeName: nada absoluto, con
            // «..», «.», componentes vacíos, barra invertida ni
            // unidad; duplicados (también por mayúsculas, el
            // sistema de archivos no las distingue) fuera.
            var vistas: Set<String> = []
            var rutasArchivo: Set<String> = []
            var archivos = 0
            var bytes = 0
            for entrada in entradas {
                let nombre = entrada.nombre
                let sinBarra = nombre.hasSuffix("/")
                    ? String(nombre.dropLast()) : nombre
                let partes = sinBarra.split(
                    separator: "/", omittingEmptySubsequences: false)
                    .map(String.init)
                guard !sinBarra.isEmpty, !nombre.contains("\\"),
                      !nombre.hasPrefix("/"),
                      nombre.range(of: "^[A-Za-z]:",
                                   options: .regularExpression) == nil,
                      partes.allSatisfy({
                          !$0.isEmpty && $0 != "." && $0 != ".."
                      }),
                      vistas.insert(sinBarra.lowercased()
                          .precomposedStringWithCanonicalMapping).inserted
                else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae una ruta insegura o "
                            + "repetida: " + nombre])
                }
                if nombre.hasSuffix("/") { continue }
                // «a» archivo y «a/b» no pueden convivir: al
                // escribir, uno pisaba o rompía al otro.
                let claveRuta = sinBarra.lowercased()
                    .precomposedStringWithCanonicalMapping
                let ancestros = (1..<partes.count).map {
                    partes[..<$0].joined(separator: "/").lowercased()
                        .precomposedStringWithCanonicalMapping
                }
                guard !ancestros.contains(where: {
                          rutasArchivo.contains($0) }),
                      !rutasArchivo.contains(where: {
                          $0.hasPrefix(claveRuta + "/") })
                else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae una ruta que es archivo y "
                            + "carpeta a la vez: " + nombre])
                }
                rutasArchivo.insert(claveRuta)
                archivos += 1
                bytes += entrada.datos.count
                guard archivos <= 100_000, bytes <= 4 << 30 else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae demasiados archivos o "
                            + "pesa demasiado para una partida"])
                }
                let salida = partes.reduce(temporal) {
                    $0.appendingPathComponent($1)
                }
                try FileManager.default.createDirectory(
                    at: salida.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                try entrada.datos.write(to: salida, options: .atomic)
            }
            guard archivos > 0 else {
                throw NSError(domain: "Partidas", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "ese zip está vacío"])
            }
            try desenvolver(temporal)
            return
        }
        try FileManager.default.copyItem(
            at: fuente,
            to: temporal.appendingPathComponent(fuente.lastPathComponent))
    }

    /// Deshace el envoltorio en `temporal` (ver arriba).
    private func desenvolver(_ temporal: URL) throws {
        let fm = FileManager.default
        func hijos(_ url: URL) -> [URL] {
            (try? fm.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil)) ?? []
        }
        func subir(_ envoltorio: URL) throws {
            // Mover a un temporal hermano: subir en sitio
            // pisaría un archivo del mismo nombre de fuera.
            let paso = temporal.appendingPathComponent(
                ".subir-\(UUID().uuidString)", isDirectory: true)
            try fm.moveItem(at: envoltorio, to: paso)
            for hijo in hijos(temporal)
            where hijo.lastPathComponent != paso.lastPathComponent {
                try fm.removeItem(at: hijo)
            }
            for hijo in hijos(paso) {
                try fm.moveItem(
                    at: hijo,
                    to: temporal.appendingPathComponent(
                        hijo.lastPathComponent))
            }
            try fm.removeItem(at: paso)
        }
        // Árbol de emulador: carpeta de este title ID bajo
        // nand/user/save/000…/<usuario>/ (EmulatorSave).
        let titulo = juegoID.uppercased()
        func esTitulo(_ nombre: String) -> Bool {
            nombre.range(of: "^[0-9A-Fa-f]{16}$",
                         options: .regularExpression) != nil
                && nombre != "0000000000000000"
        }
        func esCamino(_ nombre: String) -> Bool {
            let bajo = nombre.lowercased()
            return ["nand", "user", "save", "saves"].contains(bajo)
                || nombre == "0000000000000000"
                || nombre.range(of: "^[0-9A-Fa-f]{32}$",
                                options: .regularExpression) != nil
        }
        var encontradas: [URL] = []
        var otrosJuegos = 0
        func buscar(_ carpeta: URL, _ profundidad: Int) {
            guard profundidad < 6 else { return }
            for hijo in hijos(carpeta) where esCarpeta(hijo) {
                if hijo.lastPathComponent.uppercased() == titulo {
                    if tieneArchivos(hijo) { encontradas.append(hijo) }
                } else if esTitulo(hijo.lastPathComponent) {
                    otrosJuegos += 1
                } else if esCamino(hijo.lastPathComponent) {
                    buscar(hijo, profundidad + 1)
                }
            }
        }
        buscar(temporal, 0)
        // La de dispositivo del emulador (usuario todo ceros)
        // no es la de un usuario: fuera de las candidatas
        // (EmulatorSave no la ofrece). Entre usuarios, la
        // tocada más recientemente, como el original.
        let candidatas = encontradas.filter {
            $0.deletingLastPathComponent().lastPathComponent
                != String(repeating: "0", count: 32)
        }
        if let primera = candidatas.max(by: {
            fechaReciente($0) < fechaReciente($1)
        }) {
            try subir(primera)
            return
        }
        if !encontradas.isEmpty, candidatas.isEmpty {
            throw NSError(domain: "Partidas", code: 5, userInfo: [
                NSLocalizedDescriptionKey:
                    "esa carpeta solo trae la partida de "
                    + "dispositivo del emulador (usuario todo "
                    + "ceros), no la de un usuario: elige la "
                    + "carpeta \(titulo) de tu usuario"])
        }
        if encontradas.isEmpty, otrosJuegos > 0,
           hijos(temporal).allSatisfy({ esCarpeta($0) }) {
            throw NSError(domain: "Partidas", code: 4, userInfo: [
                NSLocalizedDescriptionKey:
                    "esa carpeta trae partidas de otros juegos "
                    + "y ninguna de este (\(titulo)): elige la "
                    + "carpeta llamada \(titulo) del usuario que "
                    + "jugó en el emulador"])
        }
        let lista = hijos(temporal)
        // main/ (+device/) ya es el layout de copia: se queda.
        if lista.contains(where: {
            $0.lastPathComponent.lowercased() == "main" && esCarpeta($0)
        }), lista.allSatisfy({
            ["main", "device"].contains($0.lastPathComponent.lowercased())
                && esCarpeta($0)
        }) {
            return
        }
        if let save = lista.first(where: {
            $0.lastPathComponent.lowercased() == "save" && esCarpeta($0)
        }) {
            try subir(save)
        } else if lista.count == 1, esCarpeta(lista[0]) {
            try subir(lista[0])
        }
    }

    /// Copia real a la carpeta de importadas del otro usuario y su
    /// registro; sin archivo no hay registro fingido.
    private func copiar(_ copia: CopiaPartida, a otro: Usuario) {
        guard let fuente = localizar(copia) else {
            aviso = "No se encuentra el archivo de «\(copia.nombre)»: "
                + "no se ha copiado nada a \(otro.nombre)."
            return
        }
        guard let carpeta = carpetaImportadas(usuarioID: otro.id) else {
            aviso = "Sin carpeta de documentos: no se pudo copiar."
            return
        }
        let accediendo = fuente.startAccessingSecurityScopedResource()
        defer { if accediendo { fuente.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.createDirectory(
                at: carpeta, withIntermediateDirectories: true)
            let destino = try copiarAtomico(
                fuente, en: carpeta,
                nombre: fuente.lastPathComponent)
            var nueva = copia
            nueva.id = UUID().uuidString
            nueva.usuarioID = otro.id
            nueva.fecha = Date()
            nueva.origen = "Copiada de otro usuario"
            nueva.nombreArchivo = destino.lastPathComponent
            nueva.bookmark = tienda.bookmark(de: destino)
            nueva.tamanoBytes = tamanoRecursivo(destino)
            nueva.restauradaEl = nil
            tienda.superficie.copiasPartida.append(nueva)
            aviso = "Copia guardada para \(otro.nombre) en importadas/."
        } catch {
            aviso = "No se pudo copiar a \(otro.nombre): "
                + motivoErrorArchivo(error)
        }
    }
}

/// Aplicación real de mods y trucos del jugador, como
/// `mods/ModRuntime.java` + `mods/Cheats.java` del original
/// 0.2.3, adaptada a que en iOS el mod elegido vive fuera del
/// contenedor (bookmark): al sincronizar se escenifica por copia
/// en root/mods-stage/<title ID>/<mod>/ (romfs/, sdcard/,
/// exefs-patches/) y se emiten en el entorno extra del juego las
/// líneas que el motor sí lee al arrancar:
/// DM_ROMFS_OVERLAY y DM_SDCARD_OVERLAY (hle_fs.c, carpetas
/// separadas por «:», la primera que tiene el archivo gana: el
/// orden de la lista, el de arriba gana) y DM_CHEATS
/// (hle_cheats.c). Un mod de código (binarios exefs, .mncf) no
/// entra en el arranque normal tampoco en el original: necesita
/// construcción con mods; sus parches .ips/.pchtxt se
/// escenifican y se emiten como DM_EXEFS_PATCHES, pero el
/// constructor de iOS aún no lee esa variable, así que no se
/// promete que se apliquen. Una línea manual del jugador para
/// la misma clave no se pisa: manda ella y se dice.
enum ModsYTrucosAplicados {
    // MARK: Mods (romfs / SD / parches exefs)

    private struct Escenificado {
        var romfs: URL?
        var sd: URL?
        var exefs: URL?
        var codigoBinario = false
        var trucosDeMod = false
        var dlc = false
    }

    /// Escenifica los mods activados en su orden y emite el
    /// overlay en el entorno extra. Devuelve el estado veraz
    /// para la pantalla (qué se aplicará al arrancar y qué no).
    static func sincronizarMods(tienda: Tienda, juegoID: String) -> String {
        guard let base = RutasJuego.base else {
            return "Sin carpeta de datos: los mods no se pueden "
                + "escenificar para el motor."
        }
        let fm = FileManager.default
        let raiz = base.appendingPathComponent(
            "root/mods-stage/\(juegoID)", isDirectory: true)
        let todos = tienda.superficie.mods.filter { $0.juegoID == juegoID }
        // Un id repetido en datos viejos escenificaba el
        // mismo mod dos veces en el overlay.
        var idsActivados: Set<String> = []
        let activados = todos.filter {
            $0.activado && idsActivados.insert($0.id).inserted
        }
        // Lo escenificado de mods ya borrados no se queda en disco.
        let idsVivos = Set(todos.map { $0.id })
        for hijo in (try? fm.contentsOfDirectory(
            at: raiz, includingPropertiesForKeys: nil)) ?? []
        where !idsVivos.contains(hijo.lastPathComponent) {
            try? fm.removeItem(at: hijo)
        }
        var romfsDirs: [String] = []
        var sdDirs: [String] = []
        var exefsDirs: [String] = []
        var fallos: [String] = []
        var notas: [String] = []
        for mod in activados {
            do {
                let hecho = try escenificar(mod, juegoID: juegoID,
                                            en: raiz)
                if let romfs = hecho.romfs { romfsDirs.append(romfs.path) }
                if let sd = hecho.sd { sdDirs.append(sd.path) }
                if let exefs = hecho.exefs { exefsDirs.append(exefs.path) }
                if hecho.codigoBinario {
                    notas.append("«\(mod.nombre)» trae código exefs: "
                        + "no entra en el arranque normal, necesita "
                        + "construcción con mods.")
                }
                if hecho.trucosDeMod {
                    notas.append("Los trucos de «\(mod.nombre)» aún no "
                        + "se fusionan con los importados.")
                }
                if hecho.dlc {
                    notas.append("«\(mod.nombre)» trae archivos de "
                        + "un DLC y ese romfs no se aplica al juego "
                        + "base (sin índice AOC no hay DM_AOC_OVERLAY "
                        + "que emitir).")
                }
                if hecho.romfs == nil, hecho.sd == nil,
                   hecho.exefs == nil, !hecho.codigoBinario, !hecho.dlc {
                    notas.append("«\(mod.nombre)» no trae romfs, SD ni "
                        + "parches que aplicar.")
                }
            } catch let fallo as FalloMod {
                fallos.append("«\(mod.nombre)»: \(fallo.texto)")
            } catch {
                fallos.append("«\(mod.nombre)»: "
                    + motivoErrorArchivo(error))
            }
        }
        var manuales: [String] = []
        let emitidoRomfs = emitir(
            clave: "DM_ROMFS_OVERLAY", dirs: romfsDirs,
            tienda: tienda, juegoID: juegoID, manuales: &manuales)
        let emitidoSD = emitir(
            clave: "DM_SDCARD_OVERLAY", dirs: sdDirs,
            tienda: tienda, juegoID: juegoID, manuales: &manuales)
        let emitidoExefs = emitir(
            clave: "DM_EXEFS_PATCHES", dirs: exefsDirs,
            tienda: tienda, juegoID: juegoID, manuales: &manuales)
        let sinDondeEmitir = tienda.ajustesDeJuego(id: juegoID) == nil
            && (!romfsDirs.isEmpty || !sdDirs.isEmpty
                || !exefsDirs.isEmpty)
        var partes: [String] = []
        if activados.isEmpty {
            partes.append("Sin mods activados: no se emite la capa "
                          + "y el próximo arranque va sin mods.")
        } else {
            if !romfsDirs.isEmpty, emitidoRomfs {
                partes.append("RomFS de \(romfsDirs.count) mod(s) "
                    + "escenificado y emitido como DM_ROMFS_OVERLAY "
                    + "en orden (el de arriba gana): el motor lo lee "
                    + "al arrancar, desde el próximo arranque.")
            }
            if !sdDirs.isEmpty, emitidoSD {
                partes.append("Archivos de tarjeta SD de "
                    + "\(sdDirs.count) mod(s) emitidos como "
                    + "DM_SDCARD_OVERLAY para el próximo arranque.")
            }
            if !exefsDirs.isEmpty, emitidoExefs {
                partes.append("Parches exefs de \(exefsDirs.count) "
                    + "mod(s) escenificados y emitidos como "
                    + "DM_EXEFS_PATCHES, pero el constructor de iOS "
                    + "aún no lee esa variable: hoy no se aplican, "
                    + "hace falta construir con mods.")
            }
        }
        for clave in manuales {
            partes.append("Tu \(clave) manual del entorno extra no "
                          + "se ha pisado y es el que manda.")
        }
        if sinDondeEmitir {
            partes.append("Mods escenificados, pero este juego no "
                          + "está en la biblioteca y no hay entorno "
                          + "extra donde emitir el overlay: aún no "
                          + "se aplican.")
        }
        partes += notas
        if !fallos.isEmpty {
            partes.append("No aplicado: " + fallos.joined(separator: "; ")
                          + ".")
        }
        return partes.joined(separator: " ")
    }

    private struct FalloMod: Error { let texto: String }

    /// Copia lo aplicable de un mod a su carpeta escenificada.
    /// Con la firma (archivo, tamaño, fecha, disposición) ya
    /// escenificada no se vuelve a copiar: tocar el interruptor
    /// o el orden solo cambia la línea del overlay.
    private static func escenificar(_ mod: ModJuego, juegoID: String,
                                    en raiz: URL) throws -> Escenificado {
        guard let bookmark = mod.bookmark else {
            throw FalloMod(texto: "sin marcador del archivo elegido "
                + "(viene de la lista vieja); quítalo y añádelo otra "
                + "vez para que se pueda aplicar")
        }
        var caducado = false
        guard let url = try? URL(resolvingBookmarkData: bookmark,
                                 options: [.withoutUI], relativeTo: nil,
                                 bookmarkDataIsStale: &caducado) else {
            throw FalloMod(texto: "el marcador ya no resuelve; "
                + "vuelve a añadirlo")
        }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var esCarpeta: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &esCarpeta)
        else {
            throw FalloMod(texto: "ya no está donde se eligió")
        }
        // Firma antes de leer nada: si ya está escenificado tal
        // cual, ni se enumera la carpeta ni se descomprime el zip
        // en cada sincronización (interruptor, orden, arranque).
        guard PartidasJuegoView.componenteSeguro(mod.id) else {
            throw FalloMod(texto: "su identificador guardado no es "
                + "una carpeta válida; quítalo y añádelo otra vez")
        }
        let destino = raiz.appendingPathComponent(mod.id,
                                                  isDirectory: true)
        let valores = try? url.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey])
        // Carpeta: su fecha no cambia al editar un archivo de
        // dentro, así que la firma cuenta archivos, bytes y la
        // fecha más nueva de todo el árbol; si no, lo
        // escenificado quedaba viejo tras tocar el mod.
        var huellaCarpeta = ""
        if esCarpeta.boolValue {
            // Por archivo (ruta, tamaño, fecha), no solo el
            // total: renombrar o intercambiar dos archivos
            // del mismo tamaño dejaba la firma igual y lo
            // escenificado viejo.
            var lineasFirma: [String] = []
            let enumerador = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey,
                    .contentModificationDateKey, .isRegularFileKey])
            while let hijo = enumerador?.nextObject() as? URL {
                let v = try? hijo.resourceValues(
                    forKeys: [.fileSizeKey,
                        .contentModificationDateKey, .isRegularFileKey])
                if v?.isRegularFile == true {
                    let relativo = String(hijo.path.dropFirst(
                        url.path.hasSuffix("/") ? url.path.count
                                                : url.path.count + 1))
                    lineasFirma.append(
                        "\(relativo)|\(v?.fileSize ?? 0)|"
                        + "\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)")
                }
            }
            huellaCarpeta = "|" + ModKits.sha256Hex(
                Data(lineasFirma.sorted().joined(separator: "\n").utf8))
        }
        let firma = "\(url.lastPathComponent)|\(valores?.fileSize ?? 0)|"
            + "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            + huellaCarpeta
        let marca = destino.appendingPathComponent(".peanuts-firma")
        if let guardada = try? String(contentsOf: marca,
                                      encoding: .utf8),
           guardada.hasPrefix(firma + "\n") {
            let restoMarca = guardada.dropFirst(firma.count + 1)
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init)
            let marcas = (restoMarca.first ?? "")
                .split(separator: "|").map(String.init)
            // Manifiesto de lo escenificado (zona/ruta|bytes):
            // si falta un archivo, sobra otro o cambió de
            // tamaño, la caché no vale y se reescenifica. Sin
            // esto, borrar un archivo del staging dejaba el
            // overlay incompleto diciendo que estaba aplicado.
            let manifiesto = Set(restoMarca.dropFirst().filter {
                !$0.isEmpty
            })
            var enDisco: Set<String> = []
            for carpeta in ["romfs", "sdcard", "exefs-patches"] {
                let dir = destino.appendingPathComponent(
                    carpeta, isDirectory: true)
                let enumerador = fm.enumerator(
                    at: dir, includingPropertiesForKeys: [
                        .isRegularFileKey, .fileSizeKey])
                while let hijo = enumerador?.nextObject() as? URL {
                    let v = try? hijo.resourceValues(forKeys: [
                        .isRegularFileKey, .fileSizeKey])
                    guard v?.isRegularFile == true else { continue }
                    let relativo = String(hijo.path.dropFirst(
                        dir.path.count + 1))
                    enDisco.insert(
                        "\(carpeta)/\(relativo)|\(v?.fileSize ?? 0)")
                }
            }
            if marcas.count == 3, manifiesto == enDisco {
                var hecho = Escenificado()
                hecho.codigoBinario = marcas[0] == "1"
                hecho.trucosDeMod = marcas[1] == "1"
                hecho.dlc = marcas[2] == "1"
                for (clave, carpeta) in [("romfs", "romfs"),
                                         ("sd", "sdcard"),
                                         ("exefs", "exefs-patches")] {
                    let dir = destino.appendingPathComponent(
                        carpeta, isDirectory: true)
                    guard tieneArchivos(dir) else { continue }
                    if clave == "romfs" { hecho.romfs = dir }
                    if clave == "sd" { hecho.sd = dir }
                    if clave == "exefs" { hecho.exefs = dir }
                }
                return hecho
            }
        }
        // Entradas (nombre relativo, datos o archivo) y nombres.
        var entradas: [(nombre: String, datos: Data?, archivo: URL?)] = []
        if esCarpeta.boolValue {
            let enumerador = fm.enumerator(
                at: url, includingPropertiesForKeys: [.isRegularFileKey])
            while let hijo = enumerador?.nextObject() as? URL {
                let relativo = String(hijo.path.dropFirst(
                    url.path.hasSuffix("/") ? url.path.count
                                            : url.path.count + 1))
                let esArchivo = (try? hijo.resourceValues(
                    forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
                if esArchivo {
                    entradas.append((relativo, nil, hijo))
                }
                if entradas.count > 200_000 {
                    throw FalloMod(texto: "trae demasiados archivos")
                }
            }
        } else if url.pathExtension.lowercased() == "zip" {
            let tamano = (try? url.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard tamano <= 512 << 20 else {
                throw FalloMod(texto: "el zip pasa de 512 MiB y en "
                    + "iOS aún no se escenifica sin cargarlo entero; "
                    + "añádelo descomprimido como carpeta")
            }
            guard let datos = try? Data(contentsOf: url),
                  let leidas = try? ZipPnc.leer(datos) else {
                throw FalloMod(texto: "ese zip no se puede leer")
            }
            entradas = leidas.filter { !$0.nombre.hasSuffix("/") }
                .map { ($0.nombre, $0.datos, nil) }
        } else {
            entradas = [(url.lastPathComponent, nil, url)]
        }
        let nombres = entradas.map { $0.nombre }
        guard let disposicion = ModKits.disposicion(nombres: nombres,
                                                    titleID: juegoID)
        else {
            throw FalloMod(texto: "sin disposición de mod reconocida "
                + "(romfs/exefs, Atmosphère, Yuzu/Eden o Ryujinx)")
        }
        if let otro = disposicion.otroJuego {
            throw FalloMod(texto: "es para otro juego (title ID "
                + "\(otro))")
        }
        var hecho = Escenificado()
        hecho.dlc = !disposicion.dlc.isEmpty
        hecho.trucosDeMod = disposicion.tieneTrucos
        try? fm.removeItem(at: destino)
        var manifiesto: [String] = []
        var destinosVistos: Set<String> = []
        do {
            for entrada in entradas {
                let nombre = entrada.nombre
                    .replacingOccurrences(of: "\\", with: "/")
                var relativo: String?
                var zona: String?
                if nombre.hasPrefix("atmosphere/exefs_patches/")
                    || nombre.hasPrefix("exefs_patches/") {
                    relativo = String(nombre.dropFirst(
                        nombre.hasPrefix("atmosphere/")
                            ? "atmosphere/exefs_patches/".count
                            : "exefs_patches/".count))
                    zona = "exefs-patches"
                } else if nombre.hasPrefix(disposicion.raiz) {
                    let resto = String(nombre.dropFirst(
                        disposicion.raiz.count))
                    if resto.hasPrefix("romfs/") {
                        if disposicion.soloDLC { continue }
                        relativo = String(resto.dropFirst(6))
                        zona = "romfs"
                    } else if resto.hasPrefix("exefs/") {
                        let dentro = String(resto.dropFirst(6))
                        if esParche(dentro) {
                            relativo = dentro
                            zona = "exefs-patches"
                        } else {
                            hecho.codigoBinario = true
                            continue
                        }
                    } else if resto.hasPrefix("cheats/") {
                        hecho.trucosDeMod = true
                        continue
                    } else if disposicion.archivosSD.contains(nombre)
                                || disposicion.archivosSD.contains(resto) {
                        relativo = resto
                        zona = "sdcard"
                    } else if esParche(resto), !resto.contains("/") {
                        relativo = resto
                        zona = "exefs-patches"
                    }
                }
                guard let relativo, let zona, !relativo.isEmpty
                else { continue }
                let partes = relativo.split(separator: "/").map(String.init)
                guard !partes.contains(".."), !partes.contains("."),
                      !relativo.hasPrefix("/") else {
                    throw FalloMod(texto: "una ruta sale del mod: "
                        + nombre)
                }
                // Dos entradas a la misma ruta (también por
                // mayúsculas): la última pisaba a la primera
                // en silencio y la huella era de la otra.
                let claveDestino = (zona + "/" + relativo).lowercased()
                    .precomposedStringWithCanonicalMapping
                guard destinosVistos.insert(claveDestino).inserted
                else {
                    throw FalloMod(texto: "trae dos veces "
                        + zona + "/" + relativo)
                }
                var salida = destino.appendingPathComponent(
                    zona, isDirectory: true)
                for parte in partes { salida.appendPathComponent(parte) }
                try fm.createDirectory(
                    at: salida.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                if let datos = entrada.datos {
                    try datos.write(to: salida, options: .atomic)
                    manifiesto.append(
                        "\(zona)/\(relativo)|\(datos.count)")
                } else if let archivo = entrada.archivo {
                    try fm.copyItem(at: archivo, to: salida)
                    let bytes = (try? salida.resourceValues(
                        forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    manifiesto.append("\(zona)/\(relativo)|\(bytes)")
                }
            }
            // Las marcas se cierran antes de guardarlas: el
            // .mncf y el exefs sin parches se marcaban después
            // de escribir la firma y la caché los olvidaba.
            if disposicion.tieneExefs,
               !manifiesto.contains(where: {
                   $0.hasPrefix("exefs-patches/")
               }) {
                hecho.codigoBinario = true
            }
            if nombres.contains(where: {
                $0.lowercased().hasSuffix(".mncf")
            }) {
                hecho.codigoBinario = true
            }
            try fm.createDirectory(at: destino,
                                   withIntermediateDirectories: true)
            let marcas = "\(hecho.codigoBinario ? 1 : 0)|"
                + "\(hecho.trucosDeMod ? 1 : 0)|"
                + "\(hecho.dlc ? 1 : 0)"
            try (firma + "\n" + marcas + "\n"
                 + manifiesto.sorted().joined(separator: "\n")).write(
                to: marca, atomically: true, encoding: .utf8)
        } catch {
            try? fm.removeItem(at: destino)
            throw error
        }
        for (clave, carpeta) in [("romfs", "romfs"), ("sd", "sdcard"),
                                 ("exefs", "exefs-patches")] {
            let dir = destino.appendingPathComponent(
                carpeta, isDirectory: true)
            guard tieneArchivos(dir) else { continue }
            if clave == "romfs" { hecho.romfs = dir }
            if clave == "sd" { hecho.sd = dir }
            if clave == "exefs" { hecho.exefs = dir }
        }
        return hecho
    }

    private static func esParche(_ nombre: String) -> Bool {
        let bajo = nombre.lowercased()
        return bajo.hasSuffix(".ips") || bajo.hasSuffix(".ips32")
            || bajo.hasSuffix(".pchtxt")
    }

    private static func tieneArchivos(_ dir: URL) -> Bool {
        let enumerador = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey])
        while let hijo = enumerador?.nextObject() as? URL {
            if (try? hijo.resourceValues(
                forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                return true
            }
        }
        return false
    }

    /// Emite o retira nuestra línea de una clave en el entorno
    /// extra (se reconoce por root/mods-stage/<title ID>/); una
    /// manual para la misma clave manda y se anota en `manuales`.
    @discardableResult
    private static func emitir(clave: String, dirs: [String],
                               tienda: Tienda, juegoID: String,
                               manuales: inout [String]) -> Bool {
        guard let ajustes = tienda.ajustesDeJuego(id: juegoID) else {
            return false
        }
        var lineas = ajustes.wrappedValue.entornoExtra
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var manual = false
        lineas = lineas.filter { linea in
            let limpia = linea.trimmingCharacters(in: .whitespaces)
            guard limpia.hasPrefix(clave + "=") else { return true }
            let valor = String(limpia.dropFirst(clave.count + 1))
            if valor.contains("root/mods-stage/\(juegoID)/") {
                return false
            }
            manual = true
            return true
        }
        if manual {
            if !dirs.isEmpty { manuales.append(clave) }
        } else if !dirs.isEmpty {
            lineas.append("\(clave)=\(dirs.joined(separator: ":"))")
        }
        let nuevo = lineas.filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
        }.joined(separator: "\n")
        if nuevo != ajustes.wrappedValue.entornoExtra {
            ajustes.wrappedValue.entornoExtra = nuevo
        }
        return !manual && !dirs.isEmpty
    }

    // MARK: Trucos (archivo fusionado + puente en vivo)

    /// Marca de master en el código guardado (ver ModsJuegoView).
    static let marcaMaster = "{master}"

    static func esMaster(_ truco: TrucoJuego) -> Bool {
        truco.codigo?.hasPrefix(marcaMaster) ?? false
    }

    static func codigoSinMarca(_ truco: TrucoJuego) -> String {
        guard let codigo = truco.codigo else { return "" }
        if codigo.hasPrefix(marcaMaster + "\n") {
            return String(codigo.dropFirst(marcaMaster.count + 1))
        }
        return codigo == marcaMaster ? "" : codigo
    }

    /// Puente real en vivo: nxhost_cheat_set del motor
    /// (hle_cheats.c dm_cheat_set, el panel del original).
    /// 1 = aplicado en vivo; 0 = no es un truco con interruptor
    /// (master, roto o apagado en tiempo de ejecución);
    /// -1 = sin esa clave cargada o sin símbolo.
    static func aplicarTrucoEnVivo(nombre: String,
                                   activado: Bool) -> Int32 {
        typealias Fn = @convention(c) (UnsafePointer<CChar>?, Int32)
            -> Int32
        guard let proceso = dlopen(nil, RTLD_NOW),
              let direccion = dlsym(proceso, "nxhost_cheat_set")
        else { return -1 }
        let funcion = unsafeBitCast(direccion, to: Fn.self)
        return nombre.withCString { funcion($0, activado ? 1 : 0) }
    }

    /// Build principal del pack (pack.tsv, fila build main=<id>),
    /// o el del nombre del archivo importado si es un build ID, o
    /// el de pack/cheats/<build>.txt. Sin build no hay nombre de
    /// archivo que el motor reconozca: no se finge.
    private static func buildTrucos(tienda: Tienda,
                                    juegoID: String) -> String? {
        func esHex(_ texto: String, _ largos: [Int]) -> Bool {
            largos.contains(texto.count)
                && texto.allSatisfy { $0.isHexDigit }
        }
        if let pack = RutasJuego.pack(titleID: juegoID) {
            let texto = (try? String(
                contentsOf: pack.appendingPathComponent("pack.tsv"),
                encoding: .utf8)) ?? ""
            for linea in texto.split(separator: "\n") {
                let partes = linea.split(separator: "\t").map(String.init)
                if partes.count >= 2,
                   partes[0] == "build" || partes[0] == "mod_build",
                   partes[1].hasPrefix("main=") {
                    let id = String(partes[1].dropFirst("main=".count))
                    if esHex(id, [16, 32, 40, 64]) {
                        return String(id.prefix(16)).uppercased()
                    }
                }
            }
            let cheats = pack.appendingPathComponent("cheats",
                                                     isDirectory: true)
            let archivos = (try? FileManager.default.contentsOfDirectory(
                at: cheats, includingPropertiesForKeys: nil)) ?? []
            for archivo in archivos
            where archivo.pathExtension.lowercased() == "txt" {
                let stem = archivo.deletingPathExtension()
                    .lastPathComponent
                if esHex(stem, [16, 32]) {
                    return String(stem.prefix(16)).uppercased()
                }
            }
        }
        for truco in tienda.superficie.trucos
        where truco.juegoID == juegoID {
            guard let archivo = truco.nombreArchivo else { continue }
            let stem = (archivo as NSString).deletingPathExtension
            if esHex(stem, [16, 32]) {
                return String(stem.prefix(16)).uppercased()
            }
        }
        return nil
    }

    /// Escribe el archivo fusionado y su .enabled en
    /// root/cheats/<title ID>/ y emite DM_CHEATS=<esa carpeta> en
    /// el entorno extra del juego (lo último gana al arrancar).
    /// Un DM_CHEATS escrito a mano por el jugador no se pisa: se
    /// dice. Con «Trucos activados» apagado, sin trucos o sin
    /// build, la línea nuestra se retira y el estado lo declara.
    /// Lo llaman la pantalla de mods y el menú en juego al tocar
    /// un interruptor: el archivo queda siempre sincronizado.
    static func sincronizarTrucos(tienda: Tienda,
                                  juegoID: String) -> String {
        guard let base = RutasJuego.base else {
            return "Sin carpeta de datos: los trucos no se pueden "
                + "escribir para el motor."
        }
        let carpeta = base.appendingPathComponent(
            "root/cheats/\(juegoID)", isDirectory: true)
        let trucos = tienda.superficie.trucos.filter {
            $0.juegoID == juegoID
        }
        let ajustes = tienda.ajustesDeJuego(id: juegoID)
        let encendidos = ajustes?.wrappedValue.trucosActivados ?? true
        let build = buildTrucos(tienda: tienda, juegoID: juegoID)
        var quitarLinea = true
        var estado: String
        if !encendidos {
            estado = "«Trucos activados» está apagado: DM_CHEATS no se "
                + "emite y ningún truco (ni los principales) se aplica "
                + "desde el próximo arranque."
        } else if trucos.isEmpty {
            estado = "Sin trucos importados: DM_CHEATS no se emite."
        } else if build == nil {
            estado = "Trucos guardados, pero aún no se aplican: falta "
                + "el build del pack (construye el juego) para nombrar "
                + "el archivo que el motor busca."
        } else if let build {
            do {
                try FileManager.default.createDirectory(
                    at: carpeta, withIntermediateDirectories: true)
                // Masters primero, como la fusión del original;
                // claves únicas «Nombre #2» también para datos viejos.
                var usados: [String] = []
                var lineas: [String] = []
                var activos: [String] = []
                let ordenados = trucos.filter { esMaster($0) }
                    + trucos.filter { !esMaster($0) }
                for truco in ordenados {
                    // Sin corchetes ni controles: un nombre
                    // guardado con salto inyectaba otra
                    // cabecera en el .txt y otra clave en el
                    // .enabled.
                    var limpio = truco.nombre.unicodeScalars.map {
                        CharacterSet.controlCharacters.contains($0)
                            ? " " : String($0)
                    }.joined()
                        .replacingOccurrences(of: "[", with: "_")
                        .replacingOccurrences(of: "]", with: "_")
                        .replacingOccurrences(of: "{", with: "_")
                        .replacingOccurrences(of: "}", with: "_")
                        .trimmingCharacters(in: .whitespaces)
                    if limpio.isEmpty { limpio = "Truco" }
                    if limpio.count > 127 {
                        limpio = String(limpio.prefix(127))
                    }
                    var clave = limpio
                    var n = 2
                    // El motor compara claves sin mayúsculas:
                    // «Foo» y «foo» son el mismo interruptor.
                    while usados.contains(clave.lowercased()) {
                        clave = "\(limpio) #\(n)"
                        n += 1
                    }
                    usados.append(clave.lowercased())
                    lineas.append(esMaster(truco)
                        ? "{\(clave)}" : "[\(clave)]")
                    let codigo = codigoSinMarca(truco)
                    if !codigo.isEmpty { lineas.append(codigo) }
                    if !esMaster(truco), truco.activado {
                        activos.append(clave)
                    }
                }
                try (lineas.joined(separator: "\n") + "\n").write(
                    to: carpeta.appendingPathComponent("\(build).txt"),
                    atomically: true, encoding: .utf8)
                try (activos.isEmpty ? ""
                     : activos.joined(separator: "\n") + "\n").write(
                    to: carpeta.appendingPathComponent("\(build).enabled"),
                    atomically: true, encoding: .utf8)
                // Los de otro build se van, como Cheats.merge:
                // un .enabled viejo resucitaba al volver el
                // build anterior.
                for hijo in (try? FileManager.default
                    .contentsOfDirectory(
                        at: carpeta, includingPropertiesForKeys: nil))
                    ?? [] where hijo.lastPathComponent != "\(build).txt"
                    && hijo.lastPathComponent != "\(build).enabled"
                    && (hijo.pathExtension.lowercased() == "txt"
                        || hijo.pathExtension.lowercased() == "enabled") {
                    try? FileManager.default.removeItem(at: hijo)
                }
                quitarLinea = false
                estado = "DM_CHEATS apunta a los trucos de este juego "
                    + "(build \(build)): el motor los lee al arrancar, "
                    + "desde el próximo arranque."
            } catch {
                estado = "No se pudieron escribir los trucos para el "
                    + "motor: \(motivoErrorArchivo(error))"
            }
        } else {
            estado = "Los trucos no se emiten al motor."
        }
        // La línea en el entorno extra: la nuestra se reconoce por
        // acabar en root/cheats/<title ID> (la ruta del contenedor
        // puede cambiar); otra DM_CHEATS es manual y manda.
        if let ajustes {
            var lineas = ajustes.wrappedValue.entornoExtra
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map(String.init)
            var manual = false
            lineas = lineas.filter { linea in
                let limpia = linea.trimmingCharacters(in: .whitespaces)
                guard limpia.hasPrefix("DM_CHEATS=") else { return true }
                let valor = String(limpia.dropFirst("DM_CHEATS=".count))
                if valor.hasSuffix("root/cheats/\(juegoID)") {
                    return false
                }
                manual = true
                return true
            }
            if manual, !quitarLinea {
                estado = "Trucos escritos en root/cheats/\(juegoID), "
                    + "pero tu DM_CHEATS manual del entorno extra no se "
                    + "ha pisado y es el que manda al arrancar."
            } else if manual {
                estado += " Tu DM_CHEATS manual del entorno extra no "
                    + "se ha pisado y es el que manda al arrancar."
            } else if !quitarLinea {
                lineas.append("DM_CHEATS=\(carpeta.path)")
            }
            let nuevo = lineas.filter {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            }.joined(separator: "\n")
            if nuevo != ajustes.wrappedValue.entornoExtra {
                ajustes.wrappedValue.entornoExtra = nuevo
            }
        } else if !quitarLinea {
            estado = "Trucos escritos, pero este juego no está en la "
                + "biblioteca y no hay entorno extra donde emitir "
                + "DM_CHEATS: aún no se aplican."
        }
        return estado
    }
}

/// Mods y trucos por juego, traducción de `mods/*` del original: añadir
/// desde archivo/zip/carpeta con su disposición detectada (Atmosphère,
/// Yuzu/Eden, Ryujinx, SD, DLC; `.pchtxt`, IPS, `.mncf`, trucos),
/// interruptor por mod, orden (cuál gana) por arrastre, trucos con
/// interruptores (los {master} siempre activos, duplicados como
/// «Nombre #2», tope de 256 KiB por archivo, como el original),
/// «Obtener mods» (la página del mod en el navegador; la app nunca
/// descarga un mod) y kits de mods firmados solo con permiso. Los
/// trucos se escriben fusionados en root/cheats/<title ID>/ y se
/// emiten al motor con DM_CHEATS en el entorno extra del juego; si
/// falta el build del pack o hay un DM_CHEATS manual, la pantalla lo
/// dice en vez de prometer que se aplican.
struct ModsJuegoView: View {
    @EnvironmentObject var tienda: Tienda
    let juegoID: String
    @State private var selector: SelectorMods?
    enum SelectorMods { case mods, trucos, kit }
    @State private var aviso: String?
    @State private var kitsPermitidos = ModKits.permitido
    @State private var estadoTrucos: String?
    @State private var estadoMods: String?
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
                        .onChange(of: ajustes.wrappedValue.trucosActivados) {
                            _, _ in sincronizarTrucos()
                        }
                }
                if let estadoTrucos {
                    Text(estadoTrucos)
                        .font(.caption).foregroundStyle(.secondary)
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
                                sincronizarMods()
                            }))
                        .labelsHidden()
                        .accessibilityLabel("Activar mod \(mod.nombre)")
                    }
                }
                .onDelete { indices in
                    let ids = indices.map { mods[$0].id }
                    tienda.superficie.mods.removeAll { ids.contains($0.id) }
                    sincronizarMods()
                }
                .onMove { origen, destino in moverMods(origen, destino) }
                Button("Añadir mod (archivo, zip o carpeta)") {
                    selector = .mods
                }
                if let estadoMods {
                    Text(estadoMods)
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Formatos comunes: Atmosphère (romfs/exefs), parches "
                     + ".pchtxt, IPS y .mncf. El romfs y la SD de los "
                     + "mods activados se escenifican y el motor los "
                     + "lee al arrancar (DM_ROMFS_OVERLAY/"
                     + "DM_SDCARD_OVERLAY, el de arriba gana), desde "
                     + "el próximo arranque. El código exefs no entra "
                     + "en el arranque normal: necesita construcción "
                     + "con mods, como en el original. Nada se "
                     + "descarga sin tu permiso.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Trucos") {
                if trucos.isEmpty {
                    Text("Sin trucos. Importa un archivo de trucos y cada "
                         + "sección [Nombre] entra con su interruptor; las "
                         + "{Nombre} principales entran siempre activos.")
                        .foregroundStyle(.secondary)
                }
                ForEach(trucos) { truco in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(truco.nombre)
                            if esMaster(truco) {
                                Text("Principal: siempre activo con "
                                     + "«Trucos activados»")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if let archivo = truco.nombreArchivo {
                                Text(archivo).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if esMaster(truco) {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                        } else {
                            TextField("Valor", text: Binding<String>(
                                get: { tienda.superficie.trucos
                                    .first { $0.id == truco.id }?
                                    .valorNumerico ?? "" },
                                set: { nuevo in
                                    if let i = tienda.superficie.trucos
                                        .firstIndex(where: {
                                            $0.id == truco.id }) {
                                        tienda.superficie.trucos[i]
                                            .valorNumerico = nuevo
                                    }
                                }))
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                            Toggle("", isOn: Binding<Bool>(
                                get: { tienda.superficie.trucos
                                    .first { $0.id == truco.id }?
                                    .activado ?? false },
                                set: { nuevo in
                                    if let i = tienda.superficie.trucos
                                        .firstIndex(where: {
                                            $0.id == truco.id }) {
                                        tienda.superficie.trucos[i]
                                            .activado = nuevo
                                    }
                                    sincronizarTrucos()
                                }))
                            .labelsHidden()
                            .accessibilityLabel(
                                "Activar truco \(truco.nombre)")
                        }
                    }
                }
                .onDelete { indices in
                    let ids = indices.map { trucos[$0].id }
                    tienda.superficie.trucos.removeAll { ids.contains($0.id) }
                    sincronizarTrucos()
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
                        where tienda.superficie.trucos[i].juegoID == juegoID
                            && !esMaster(tienda.superficie.trucos[i]) {
                            tienda.superficie.trucos[i].activado = false
                        }
                        sincronizarTrucos()
                    }
                }
                Text("Se escriben fusionados como <build>.txt + "
                     + "<build>.enabled y el motor los lee al arrancar "
                     + "por DM_CHEATS (en el entorno extra del juego). "
                     + "El campo Valor solo se guarda: aún no se sustituye "
                     + "en el código. Los trucos del perfil en "
                     + "pack/cheats aún no se fusionan con estos.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Obtener mods") {
                let entradas = libroKits.map {
                    ModKits.catalogo(de: $0).filter {
                        $0.titleID == juegoID.uppercased()
                    }
                } ?? []
                if entradas.isEmpty {
                    Text(libroKits == nil
                         ? "Sin lista de kits de mods todavía: el catálogo viene "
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
                                ? " · se convierte con su kit de mods" : ""))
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
            Section("Kits de mods") {
                Toggle("Descargar kits de mods", isOn: $kitsPermitidos)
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
                        Text("La lista firmada no trae kit de mods para este juego.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(deEsteJuego) { kit in
                        LabeledContent(
                            "Kit de mods \(kit.port) \(kit.version)",
                            value: !kit.corre
                                ? "necesita una app más nueva"
                                : ModKits.estaAqui(kit)
                                    ? "en este iPhone" : "sin descargar")
                    }
                }
                Text("Un kit de mods convierte un mod hecho para otra versión "
                     + "del juego; trae solo la receta, nunca el mod. La "
                     + "lista va firmada y cada kit se comprueba por su "
                     + "huella antes de guardarse.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Mods y trucos")
        .toolbar { EditButton() }
        .onAppear {
            migrarLegado()
            sincronizarMods()
            sincronizarTrucos()
        }
        .fileImporter(isPresented: Binding(
                        get: { selector != nil },
                        set: { if !$0 { selector = nil } }),
                      allowedContentTypes: selector == .mods
                          ? [.item, .folder, .zip] : [.item],
                      allowsMultipleSelection: true) { resultado in
            let destino = selector
            selector = nil
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                // Cancelar no avisa; un fallo real del selector, sí.
                aviso = mensajeErrorSelector(error, que: destino == .kit ? "el kit" : destino == .mods ? "el mod" : "los trucos")
                return
            }
            if destino == .kit {
                if let url = urls.first { importarKit(url) }
            } else if destino == .mods {
                for url in urls { registrarMod(url) }
                sincronizarMods()
                if let estadoMods { aviso = estadoMods }
            } else {
                var leidos = 0
                var maestros = 0
                var yaEstaban = 0
                var fallos: [String] = []
                for url in urls {
                    let resultado = registrarTrucos(url)
                    leidos += resultado.leidos
                    maestros += resultado.maestros
                    yaEstaban += resultado.yaEstaban
                    if let error = resultado.error { fallos.append(error) }
                }
                sincronizarTrucos()
                if !fallos.isEmpty {
                    aviso = fallos.joined(separator: " ")
                        + (leidos > 0
                           ? " Entraron " + textoCantidad(leidos, "truco", "trucos")
                                + " de los demás."
                           : "")
                } else {
                    aviso = leidos > 0
                        ? textoCantidad(leidos, "truco importado",
                                            "trucos importados")
                            + (maestros > 0
                               ? ", " + textoCantidad(maestros,
                                                   "principal siempre activo",
                                                   "principales siempre activos")
                                + "."
                               : " con su interruptor.")
                            + (yaEstaban > 0
                               ? " \(yaEstaban) ya estaban y no se han duplicado."
                               : "")
                        : yaEstaban > 0
                            ? textoCantidad(yaEstaban, "truco ya estaba importado",
                                            "trucos ya estaban importados")
                                + ": no se han duplicado."
                            : "No se encontraron secciones [Nombre] ni "
                                + "{master} con código en ese archivo."
                }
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
            partes.append("kit de mods \(kit)"
                + (mod.kitVersion.map { " \($0)" } ?? ""))
        }
        if mod.tocaCodigo {
            partes.append("toca código: necesita construcción con mods")
        }
        return partes.joined(separator: " · ")
    }

    private func textoEstadoCatalogo(_ estado: String) -> String {
        switch estado {
        case "works": return "funciona"
        case "broken": return "no funciona"
        case "port": return "funciona convertido con su kit de mods"
        case "build": return "funciona con construcción con mods"
        default: return "sin probar"
        }
    }

    private func comprobarKits() {
        comprobandoKits = true
        Task {
            do {
                libroKits = try await ModKits.actualizar()
                aviso = "Lista de kits de mods comprobada y verificada."
            } catch let error as ModKits.ErrorKits {
                aviso = error.texto
            } catch {
                aviso = "No se pudo comprobar: \(motivoErrorArchivo(error))"
            }
            comprobandoKits = false
        }
    }

    private func importarKit(_ url: URL) {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let datos = url.datosSiNoPasaDe(ModKits.maxKit)
        else {
            aviso = "Ese archivo no se pudo leer o es demasiado grande "
                + "para un kit de mods."
            return
        }
        do {
            let kit = try ModKits.importarArchivo(datos)
            aviso = "Kit de mods \(kit.port) \(kit.version) guardado y "
                + "comprobado contra la lista firmada."
        } catch let error as ModKits.ErrorKits {
            aviso = error.texto
        } catch {
            aviso = "No se guardó el kit: \(motivoErrorArchivo(error))"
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
        // Mismo tope que escenificar el mod: sin él, elegir
        // un zip de gigas lo cargaba entero solo para listar
        // sus nombres.
        if url.pathExtension.lowercased() == "zip",
           let datos = url.datosSiNoPasaDe(512 << 20),
           let nombres = ModKits.nombresEnZip(datos) {
            return nombres
        }
        return [url.lastPathComponent]
    }

    private func registrarMod(_ url: URL) {
        if tienda.superficie.mods.contains(where: {
            $0.juegoID == juegoID && $0.nombreArchivo == url.lastPathComponent
        }) {
            aviso = "Ya hay un mod de «\(url.lastPathComponent)» en "
                + "este juego: no se ha añadido otra vez. Si es "
                + "otra versión con el mismo nombre de archivo, "
                + "quita primero el de la lista."
            return
        }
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
                aviso = "«\(conKit.nombre)» se convierte con su kit de mods "
                    + "\(kit.version)"
                    + (ModKits.estaAqui(kit)
                       ? ", que ya está en este iPhone."
                       : kitsPermitidos
                           ? "; se descarga al comprobar los kits de mods."
                           : ". Permite las descargas de kits de mods o usa "
                             + "un archivo de kit; sin kit no se añade "
                             + "convertido.")
            }
        }
        tienda.superficie.mods.append(mod)
    }

    // MARK: Trucos (Cheats.java / hle_cheats.c del original)

    /// Marca de master en el código guardado: TrucoJuego no tiene
    /// campo para ello y el modelo no se toca; la primera línea
    /// «{master}» no es código hex y el motor la ignoraría como
    /// prosa, pero al escribir el archivo fusionado se convierte en
    /// la cabecera {Nombre} de verdad y no viaja.
    private static let marcaMaster = "{master}"

    private func esMaster(_ truco: TrucoJuego) -> Bool {
        truco.codigo?.hasPrefix(Self.marcaMaster) ?? false
    }

    private func codigoSinMarca(_ truco: TrucoJuego) -> String {
        guard let codigo = truco.codigo else { return "" }
        if codigo.hasPrefix(Self.marcaMaster + "\n") {
            return String(codigo.dropFirst(Self.marcaMaster.count + 1))
        }
        return codigo == Self.marcaMaster ? "" : codigo
    }

    /// Lee un archivo de trucos como el original: tope de 256 KiB
    /// (Cheats.MAX_FILE), [Nombre] con interruptor, {Nombre} master
    /// siempre activo, duplicados como «Nombre #2», «#3»… (la clave
    /// del motor), etiquetas sin código y marcadores de sección de
    /// EdiZon fuera. Solo entran líneas de código (palabras hex de
    /// 8 dígitos); la prosa se queda fuera, como en la fusión.
    private func registrarTrucos(_ url: URL)
        -> (leidos: Int, maestros: Int, yaEstaban: Int,
            error: String?) {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        let tamano = (try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard tamano <= 256 * 1024 else {
            return (0, 0, 0, "«\(url.lastPathComponent)» pesa más de "
                + "256 KiB, el tope de un archivo de trucos: no se ha "
                + "importado nada de él.")
        }
        guard let datos = try? Data(contentsOf: url) else {
            return (0, 0, 0, "«\(url.lastPathComponent)» no se pudo leer.")
        }
        guard let texto = String(data: datos, encoding: .utf8) else {
            return (0, 0, 0, "«\(url.lastPathComponent)» no es texto UTF-8.")
        }
        var leidos = 0
        var maestros = 0
        var yaEstaban = 0
        var nombre: String?
        var maestro = false
        var codigo: [String] = []
        // Las etiquetas también ocupan su nombre para el
        // «#2» del original (Cheats.parse cuenta todas las
        // cabeceras): [Foo] etiqueta y luego [Foo] con código
        // es «Foo #2», no «Foo».
        var cabecerasVistas: [String: Int] = [:]
        func cerrar() {
            guard let baseCruda = nombre else { return }
            nombre = nil
            let veces = (cabecerasVistas[baseCruda] ?? 0) + 1
            cabecerasVistas[baseCruda] = veces
            let base = veces == 1 ? baseCruda : "\(baseCruda) #\(veces)"
            // Sin código es una etiqueta (créditos, secciones): no
            // es un truco con interruptor ni un master.
            guard !codigo.isEmpty else { codigo = []; return }
            // Reimportar el mismo archivo no duplica: mismo
            // nombre, mismo archivo y mismo código ya está.
            // Si cambió de [normal] a {master} (o al revés) se
            // actualiza el que hay: antes contaba como «ya
            // estaba» y el master nunca entraba.
            let cuerpoPrevio = codigo.joined(separator: "\n")
            if let i = tienda.superficie.trucos.firstIndex(where: {
                $0.juegoID == juegoID && $0.nombre == base
                    && $0.nombreArchivo == url.lastPathComponent
                    && codigoSinMarca($0) == cuerpoPrevio
            }) {
                if esMaster(tienda.superficie.trucos[i]) != maestro {
                    tienda.superficie.trucos[i].codigo = maestro
                        ? Self.marcaMaster + "\n" + cuerpoPrevio
                        : cuerpoPrevio
                    tienda.superficie.trucos[i].activado = maestro
                    leidos += 1
                    if maestro { maestros += 1 }
                } else {
                    yaEstaban += 1
                }
                codigo = []
                return
            }
            var clave = base
            var n = 2
            while tienda.superficie.trucos.contains(where: {
                $0.juegoID == juegoID && $0.nombre == clave }) {
                clave = "\(base) #\(n)"
                n += 1
            }
            let cuerpo = codigo.joined(separator: "\n")
            tienda.superficie.trucos.append(TrucoJuego(
                juegoID: juegoID, nombre: clave,
                activado: maestro,
                nombreArchivo: url.lastPathComponent,
                codigo: maestro ? Self.marcaMaster + "\n" + cuerpo
                                : cuerpo))
            leidos += 1
            if maestro { maestros += 1 }
            codigo = []
        }
        for lineaCruda in texto.split(separator: "\n",
                                      omittingEmptySubsequences: false) {
            let linea = lineaCruda.trimmingCharacters(
                in: CharacterSet(charactersIn: " \t\r"))
            var resto = linea
            if linea.hasPrefix("[") || linea.hasPrefix("{") {
                let cierre: Character = linea.hasPrefix("[") ? "]" : "}"
                if let fin = linea.firstIndex(of: cierre),
                   linea.distance(from: linea.startIndex, to: fin) > 1 {
                    cerrar()
                    var cabecera = String(
                        linea[linea.index(after: linea.startIndex)..<fin])
                    cabecera = cabecera.unicodeScalars.map {
                        CharacterSet.controlCharacters.contains($0)
                            ? " " : String($0)
                    }.joined().trimmingCharacters(in: .whitespaces)
                    if cabecera.count > 127 {
                        cabecera = String(cabecera.prefix(127))
                    }
                    if cabecera.isEmpty {
                        nombre = nil
                        maestro = false
                        resto = ""
                        continue
                    }
                    let esSeccion = cabecera.hasPrefix("--SectionStart:")
                        || cabecera.hasPrefix("--SectionEnd:")
                    nombre = esSeccion ? nil : cabecera
                    maestro = linea.hasPrefix("{")
                    resto = String(linea[linea.index(after: fin)...])
                        .trimmingCharacters(in: .whitespaces)
                }
            }
            if nombre != nil, esLineaCodigo(resto) {
                codigo.append(resto)
            }
        }
        cerrar()
        return (leidos, maestros, yaEstaban, nil)
    }

    /// Línea de código: palabras hex cuya longitud es múltiplo de 8.
    private func esLineaCodigo(_ linea: String) -> Bool {
        let palabras = linea.split(whereSeparator: {
            $0 == " " || $0 == "\t"
        })
        return !palabras.isEmpty && palabras.allSatisfy {
            $0.count % 8 == 0 && $0.allSatisfy { $0.isHexDigit }
        }
    }

    private func textoTrucos() -> String {
        trucos.map { truco in
            let codigo = codigoSinMarca(truco)
            let nombre = truco.nombre.unicodeScalars.map {
                CharacterSet.controlCharacters.contains($0)
                    ? " " : String($0)
            }.joined()
                .replacingOccurrences(of: "[", with: "_")
                .replacingOccurrences(of: "]", with: "_")
                .replacingOccurrences(of: "{", with: "_")
                .replacingOccurrences(of: "}", with: "_")
            var texto = esMaster(truco)
                ? "{\(nombre)}\n" : "[\(nombre)]\n"
            if !codigo.isEmpty {
                texto += codigo + "\n"
            } else if !truco.valorNumerico.isEmpty {
                texto += truco.valorNumerico + "\n"
            }
            return texto
        }.joined(separator: "\n")
    }

    /// El archivo fusionado y DM_CHEATS los sincroniza
    /// ModsYTrucosAplicados, la misma vía que usa el menú en
    /// juego al tocar un interruptor.
    private func sincronizarTrucos() {
        estadoTrucos = ModsYTrucosAplicados.sincronizarTrucos(
            tienda: tienda, juegoID: juegoID)
    }

    private func sincronizarMods() {
        estadoMods = ModsYTrucosAplicados.sincronizarMods(
            tienda: tienda, juegoID: juegoID)
    }

    private func moverMods(_ origen: IndexSet, _ destino: Int) {
        var deEsteJuego = mods
        deEsteJuego.move(fromOffsets: origen, toOffset: destino)
        let otros = tienda.superficie.mods.filter { $0.juegoID != juegoID }
        tienda.superficie.mods = deEsteJuego + otros
        sincronizarMods()
    }
}
