import CryptoKit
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
    // El usuario para el que se abrió el selector: al
    // volver, el activo puede ser otro (segunda ventana,
    // usuario borrado) y la partida entraba en la lista
    // de quien no era, o de un usuario ya inexistente.
    @State private var usuarioImportarID: String?
    @State private var aviso: String?
    @State private var confirmarBorrar: CopiaPartida?
    @State private var confirmarRestaurar: CopiaPartida?

    private var juego: JuegoBiblioteca? {
        tienda.biblioteca.first { $0.id == juegoID }
    }
    private var usuario: Usuario? {
        tienda.superficie.usuarioActivo(paraJuego: juegoID)
    }
    private var indicesCopias: [Int] {
        // Índices, no copias (r94): filter+sorted
        // copiaba las hasta 10.000 CopiaPartida en
        // cada render. Orden por fecha descendente
        // y, a igual fecha, el orden guardado,
        // como el sorted estable de antes.
        let usuarioID = usuario?.id
        let todas = tienda.superficie.copiasPartida
        var indices: [Int] = []
        for (i, copia) in todas.enumerated()
        where copia.juegoID == juegoID
            && copia.usuarioID == usuarioID {
            indices.append(i)
        }
        return indices.sorted {
            todas[$0].fecha != todas[$1].fecha
                ? todas[$0].fecha > todas[$1].fecha
                : $0 < $1
        }
    }

    var body: some View {
        // Una vez por render (r92): isEmpty y el
        // ForEach filtraban y ordenaban las hasta
        // 10.000 copias dos veces.
        let copiasActuales = indicesCopias
        return Form {
            Section("Usuario de este juego") {
                Picker("Usuario", selection: Binding(
                    get: { tienda.superficie.usuarioPorJuego[juegoID] ?? "" },
                    set: { tienda.superficie.usuarioPorJuego[juegoID] =
                        $0.isEmpty ? nil : $0 })) {
                    Text("El global (\(tienda.superficie.usuarioActivo()?.nombre ?? "Jugador 1"))")
                        .tag("")
                    // Identidad por posición: con id
                    // repetido en datos viejos SwiftUI
                    // reutilizaba la fila de otro usuario.
                    ForEach(Array(
                        tienda.superficie.usuarios.enumerated()),
                        id: \.offset) { _, u in
                        Text(u.nombre).tag(u.id)
                    }
                }
                NavigationLink("Usuarios y Miis") { UsuariosView() }
                Text("Partidas separadas por usuario, como en el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Copias de seguridad") {
                if copiasActuales.isEmpty {
                    Text("Sin copias todavía para \(usuario?.nombre ?? "este usuario"). "
                         + "Crea una de la partida viva o importa la tuya.")
                        .foregroundStyle(.secondary)
                }
                // Identidad por posición: con id repetido en
                // datos viejos SwiftUI reutilizaba la fila
                // de otra copia (restaurar/borrar por gesto).
                // Por índices (r93): Array(enumerated())
                // copiaba las hasta 10.000 copias otra
                // vez en cada render, ya filtradas y
                // ordenadas una vez.
                ForEach(copiasActuales,
                        id: \.self) { i in
                    filaCopia(
                        tienda.superficie.copiasPartida[i])
                }
            }
            Section {
                Button("Copia de seguridad de la partida") {
                    crearCopiaSeguridad()
                }
                Button("Importar partida (archivo, zip o carpeta)") {
                    usuarioImportarID = usuario?.id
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
                usuarioImportarID = nil
                // Cancelar no avisa; un fallo real del selector, sí.
                aviso = mensajeErrorSelector(error, que: "la partida")
                return
            }
            let destinoID = usuarioImportarID
            usuarioImportarID = nil
            guard let usuario = tienda.superficie.usuarios
                .first(where: { $0.id == destinoID }) else {
                aviso = "El usuario para el que ibas a importar "
                    + "ya no existe: no se ha importado nada."
                return
            }
            guard !urls.isEmpty else {
                aviso = "El selector no devolvió ningún "
                    + "archivo. Inténtalo de nuevo."
                return
            }
            var copiadas = 0
            var fallos: [String] = []
            // Tope por selección: miles de archivos se
            // copiaban en el hilo principal sin decir nada.
            if let carpeta = carpetaImportadas(
                usuarioID: usuario.id) {
                barrerHuerfanos(
                    en: carpeta, prefijo: ".parcial-",
                    proteger: nombresRegistrados(
                        usuarioID: usuario.id))
            }
            let omitidas = max(0, urls.count - 100)
            for url in urls.prefix(100) {
                // Tope del estado guardado (10.000 filas al
                // decodificar): importar más las enseñaba
                // hoy y al reabrir se perdían en silencio.
                guard tienda.superficie.copiasPartida.count < 10_000
                else {
                    fallos.append("ya hay 10.000 copias guardadas, "
                                  + "el tope del estado")
                    break
                }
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
                        let (destino, bytesCopia) = try copiarAtomico(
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
                            tamanoBytes: bytesCopia))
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
            aviso = (fallos.isEmpty
                ? "Partida importada a Archivos › Peanuts › importadas › "
                    + "\(juegoID), fuera de la carpeta viva, y registrada "
                    + "con fecha de hoy. Para jugarla, Restaurar."
                : "Copiadas \(copiadas) de \(min(urls.count, 100)). "
                    + "No se pudo copiar: "
                    + fallos.prefix(20).joined(separator: "; ")
                    + (fallos.count > 20
                       ? "; y \(fallos.count - 20) más" : "")
                    + ". Lo no copiado no se ha registrado.")
                + (omitidas > 0
                   ? " \(omitidas) archivo(s) de la selección no "
                       + "se han procesado (máximo 100 por vez); "
                       + "vuelve a elegirlos."
                   : "")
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
                    // Sin otro usuario el submenú salía
                    // vacío y tocarlo no hacía nada
                    // (r94): solo sale si hay destino.
                    if tienda.superficie.usuarios.contains(
                        where: { $0.id != copia.usuarioID }) {
                        Menu("Copiar a otro usuario") {
                            ForEach(Array(tienda.superficie.usuarios
                                .filter { $0.id != copia.usuarioID }
                                .enumerated()),
                                id: \.offset) { _, otro in
                                Button(otro.nombre) { copiar(copia, a: otro) }
                            }
                        }
                    }
                    Button("Borrar", role: .destructive) {
                        confirmarBorrar = copia
                    }
                } label: {
                    // Objetivo 44 pt (r89): el icono
                    // solo medía ~20 en su fila.
                    Image(systemName: "ellipsis.circle")
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityLabel(
                            "Opciones de la copia \(copia.nombre)")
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
            // En español fijo, como la fecha vecina y el
            // resto de la UI (r57): ByteCountFormatter
            // seguía el idioma del teléfono y con el
            // iPhone en inglés salía «1.5 MB» aquí.
            partes.append(textoTamanoArchivo(Int64(tamano)))
        }
        return partes.joined(separator: " · ")
    }

    // Formateadores una vez: crearlos por fila y render
    // con miles de copias congelaba la lista.
    private static let formateadorFecha: DateFormatter = {
        let f = DateFormatter()
        // Gregoriano (r59): heredaba el del iPhone y con
        // el budista la copia salía del año 2569.
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "es_ES")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
    private func fecha(_ fecha: Date) -> String {
        Self.formateadorFecha.string(from: fecha)
    }

    // MARK: Rutas y copia real de archivos

    /// importadas/<title ID>/<usuario>/ en Documents/Peanuts, fuera
    /// de DM_SAVE. Ahí viven copias e importadas.
    /// Un componente de ruta guardado (title ID, usuario,
    /// nombre de archivo de una copia): ni separadores ni
    /// «.»/«..» ni controles. Sin esto, un registro viejo o
    /// tocado con «../../» salía de importadas/ al localizar
    /// y al borrar (el prefijo léxico lo dejaba pasar).
    /// «^[A-Za-z]:» por bytes (r93).
    static func esLetraUnidad(_ nombre: String) -> Bool {
        let b = nombre.utf8
        guard b.count >= 2 else { return false }
        let primero = b[b.startIndex]
        let segundo = b[b.index(after: b.startIndex)]
        return segundo == 58
            && ((65...90).contains(primero)
                || (97...122).contains(primero))
    }

    static func componenteSeguro(_ texto: String) -> Bool {
        // Y que quepa como componente: 255 bytes en APFS.
        // Un id o nombre guardado más largo (o de 128
        // grafemas con marcas combinantes de sobra) no
        // puede existir en disco y cada operación fallaba
        // con el error genérico del sistema.
        !texto.isEmpty && texto.utf8.count <= 255
            && texto != "." && texto != ".."
            && !texto.contains("/") && !texto.contains("\\")
            && texto.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0)
            }
    }

    private func carpetaImportadas(usuarioID: String) -> URL? {
        guard Self.componenteSeguro(juegoID),
              Self.componenteSeguro(usuarioID) else { return nil }
        RutasJuego.prepararCarpetasVisibles()
        guard let visible = RutasJuego.visible else { return nil }
        let carpeta = visible
            .appendingPathComponent("importadas", isDirectory: true)
            .appendingPathComponent(juegoID, isDirectory: true)
            .appendingPathComponent(usuarioID, isDirectory: true)
        // importadas/ es visible en Archivos: si ella o una
        // subcarpeta es un enlace a saves/, importar, copiar
        // y borrar la copia escribían/borraban en la partida
        // viva (el prefijo resuelto de borrarCopia pasaba,
        // porque carpeta y fuente resolvían al mismo sitio).
        guard sinEnlaces(carpeta, niveles: 4) else { return nil }
        return carpeta
    }

    /// Ni la carpeta ni sus ancestros dados son enlace: la
    /// raíz visible y saves/ también son visibles en
    /// Archivos, y un enlace ahí redirige igual que uno en
    /// la carpeta final (R3 cerró importadas/, no la viva).
    private func sinEnlaces(_ url: URL, niveles: Int) -> Bool {
        var actual = url
        for _ in 0..<niveles {
            if Self.esEnlace(actual) { return false }
            actual = actual.deletingLastPathComponent()
        }
        return true
    }

    /// ¿El nombre es el patrón de un escenificado propio
    /// («.parcial-<uuid>»/«.restaurar-<uuid>»)? Una partida
    /// importada puede llamarse así de verdad: registrarla
    /// con ese nombre hacía que el barrido de la siguiente
    /// operación la borrara como huérfana, con su registro
    /// apuntando a un archivo que ya no está (y restaurar
    /// creaba antes la previa, que barría su propia fuente).
    private func esNombreReservadoCopia(_ nombre: String) -> Bool {
        // Plegado una vez (r91), no por prefijo.
        let plegado = ModKits.plegadoAPFS(nombre)
        for prefijo in [".parcial-", ".restaurar-"]
        where plegado.hasPrefix(prefijo) {
            return UUID(uuidString: String(
                nombre.dropFirst(prefijo.count))) != nil
        }
        return false
    }

    /// Nombres registrados en importadas/ de este juego y
    /// usuario: el barrido no los toca aunque casen con el
    /// patrón reservado (copias de antes de renombrarlas).
    private func nombresRegistrados(usuarioID: String)
        -> Set<String> {
        Set(tienda.superficie.copiasPartida
            .filter { $0.juegoID == juegoID
                && $0.usuarioID == usuarioID }
            // Precompuesto: el nombre registrado
            // descompuesto y el de disco compuesto son
            // el mismo archivo en APFS y el barrido lo
            // borraba como huérfano «.parcial-<uuid>».
            .compactMap {
                // Resumida (r91): un nombreArchivo
                // guardado de megas se plegaba entero
                // y quedaba retenido en el conjunto
                // en cada operación.
                $0.nombreArchivo.map(
                    ModKits.claveAPFSResumida)
            })
    }

    /// Barre escenificados huérfanos «<prefijo><uuid>» de
    /// una operación cortada (app muerta a mitad de copiar
    /// o restaurar): nadie los barría y cada corte dejaba
    /// hasta 4 GiB en importadas/ o junto a la viva, en
    /// carpetas visibles que iOS no purga. Solo el patrón
    /// exacto que esta app crea; un «.antes-» no se toca
    /// (puede ser la viva apartada) y el contenido de un
    /// «.parcial-»/«.restaurar-» siempre tiene su fuente
    /// registrada. Se llama al empezar una operación, en
    /// el hilo principal: no puede haber otro en curso.
    /// `proteger` son los nombres de copias registradas de
    /// esa carpeta: una importada llamada como el patrón
    /// no es un huérfano.
    private func barrerHuerfanos(en carpeta: URL,
                                 prefijo: String,
                                 proteger: Set<String> = []) {
        let enumerador = FileManager.default.enumerator(
            at: carpeta, includingPropertiesForKeys: nil)
        var examinados = 0
        while let hijo = enumerador?.nextObject() as? URL {
            enumerador?.skipDescendants()
            examinados += 1
            if examinados > 100_000 { break }
            let nombre = hijo.lastPathComponent
            // Prefiltro por bytes (r91): el patrón es
            // prefijo + UUID (36 ASCII) y se plegaban
            // los hasta 100.000 hijos enteros; más de
            // 4 bytes por escalar del prefijo más el
            // UUID nunca casa.
            guard nombre.utf8.count
                      <= 4 * prefijo.utf8.count + 36,
                  ModKits.plegadoAPFS(nombre)
                      .hasPrefix(prefijo),
                  !proteger.contains(
                      ModKits.claveAPFS(nombre)),
                  UUID(uuidString: String(
                      nombre.dropFirst(prefijo.count))) != nil
            else { continue }
            try? FileManager.default.removeItem(at: hijo)
        }
    }

    /// Reutiliza la misma recuperación que el arranque. Un error
    /// al recuperar impide crear o sustituir una partida encima.
    private func recuperarPartidas(_ usuario: Usuario, destino: URL) -> Bool {
        guard RutasJuego.recuperarApartada(destino) else { return false }
        if !esPrimero(usuario) { return true }
        guard let dispositivo = carpetaDispositivo() else { return false }
        return RutasJuego.recuperarApartada(dispositivo)
    }

    /// ¿Es un enlace simbólico (sin seguirlo)?
    static func esEnlace(_ url: URL) -> Bool {
        (try? url.resourceValues(
            forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true
    }

    private func esCarpeta(_ url: URL) -> Bool {
        var carpeta: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path,
                                              isDirectory: &carpeta)
            && carpeta.boolValue
    }

    /// Nombre de carpeta de usuario (UUID o su hex de 32):
    /// en la raíz antigua, la de un usuario ya borrado no
    /// es partida del primero ni entra en su copia.
    static func esNombreUsuario(_ nombre: String) -> Bool {
        // UUID de verdad (8-4-4-4-12) o su hex de 32:
        // «----<32 hex>» contaba como usuario y una
        // carpeta de datos así se excluía de la raíz
        // antigua como si fuera de otro usuario (r48,
        // residual de r47).
        // Bytes primero (r91): Array(nombre)
        // copiaba en grafemas un id guardado de
        // megas; el válido es ASCII de 32/36 bytes.
        guard nombre.utf8.count == 32
                || nombre.utf8.count == 36
        else { return false }
        let caracteres = Array(nombre)
        if caracteres.count == 32 {
            return caracteres.allSatisfy {
                $0.isASCII && $0.isHexDigit
            }
        }
        guard caracteres.count == 36 else { return false }
        return caracteres.enumerated().allSatisfy { i, c in
            [8, 13, 18, 23].contains(i)
                ? c == "-"
                : c.isASCII && c.isHexDigit
        }
    }

    /// La misma selección para detectar y para copiar la raíz antigua
    /// que usa prepararSaves al migrarla. Una carpeta con 32 dígitos
    /// hex puede ser un dato legítimo en una partida ya separada.
    private func excluirDeRaizAntigua(_ hijo: URL) -> Bool {
        let nombre = hijo.lastPathComponent
        // Plegado APFS: «importadaſ» ES importadas/ en
        // disco y contaba como dato de la raíz antigua
        // (se copiaba a la viva al migrar, r55).
        let minusculas = ModKits.plegadoAPFS(nombre)
        return minusculas == "importadas"
            || minusculas.hasPrefix(".antes-")
            || minusculas.hasPrefix(".restaurar-")
            || tienda.superficie.usuarios.contains {
                // Sin plegar megas por hijo (r91): el
                // plegado no borra escalares y el
                // nombre de disco tiene ≤255; un id
                // con más escalares nunca casa.
                $0.id.unicodeScalars.prefix(256).count
                    <= 255
                    && ModKits.plegadoAPFS($0.id)
                        == minusculas
            }
            || (Self.esNombreUsuario(nombre) && esCarpeta(hijo))
    }

    private func tieneArchivos(_ url: URL) -> Bool {
        guard esCarpeta(url) else {
            return FileManager.default.fileExists(atPath: url.path)
        }
        // La raíz antigua puede traer importadas/ y las subcarpetas
        // de los usuarios: eso solo no es una partida.
        // Enumeración superficial acotada: contentsOfDirectory
        // asignaba todos los hijos antes de mirar el primero.
        let esRaiz = RutasJuego.saves(titleID: juegoID)?.path == url.path
        // Lectura incompleta o pasada del tope no es
        // «vacía»: tratarla así dejaba la viva fuera de la
        // copia y sin previa al restaurar encima. Lo no
        // sabido cuenta como que hay archivos; quien copia
        // o restaura ya revisa el árbol entero y falla ahí.
        var lecturaIncompleta = false
        let enumerador = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: nil,
            errorHandler: { _, _ in
                lecturaIncompleta = true
                return false
            })
        var examinados = 0
        while let hijo = enumerador?.nextObject() as? URL {
            enumerador?.skipDescendants()
            examinados += 1
            if examinados > 4096 { return true }
            if esRaiz, excluirDeRaizAntigua(hijo) { continue }
            return true
        }
        return lecturaIncompleta
    }

    /// Presupuesto de una partida en carpeta, como el zip
    /// (100k entradas) y con bytes amplios pero finitos:
    /// elegir por error una carpeta enorme la enumeraba y
    /// la copiaba entera (varias veces al restaurar) en el
    /// hilo principal hasta llenar el disco. Valida de paso
    /// enlaces/especiales y cuenta archivos de verdad.
    static func revisarArbolPartida(
        _ url: URL, saltar: Set<String> = []
    ) throws -> (archivos: Int, bytes: Int) {
        func fallo(_ texto: String) -> NSError {
            NSError(domain: "Partidas", code: 11, userInfo: [
                NSLocalizedDescriptionKey: texto])
        }
        var entradas = 0
        var archivos = 0
        var bytes = 0
        var lecturaIncompleta = false
        guard let enumerador = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [
                .isSymbolicLinkKey, .isRegularFileKey,
                .isDirectoryKey, .fileSizeKey],
            errorHandler: { _, _ in
                lecturaIncompleta = true
                return false
            }) else { throw fallo("no se pudo leer la carpeta de partida") }
        while let hijo = enumerador.nextObject() as? URL {
            if !saltar.isEmpty {
                let relativo = hijo.path.hasPrefix(url.path + "/")
                    ? String(hijo.path.dropFirst(url.path.count + 1))
                    : hijo.lastPathComponent
                let primero = relativo.split(separator: "/")
                    .first.map(String.init) ?? relativo
                if saltar.contains(primero) {
                    enumerador.skipDescendants()
                    continue
                }
            }
            entradas += 1
            guard entradas <= 100_000 else {
                throw fallo("esa carpeta trae más de 100.000 "
                            + "entradas: no es una partida")
            }
            let v = try? hijo.resourceValues(forKeys: [
                .isSymbolicLinkKey, .isRegularFileKey,
                .isDirectoryKey, .fileSizeKey])
            guard v?.isSymbolicLink != true,
                  v?.isRegularFile == true
                      || v?.isDirectory == true else {
                throw fallo("la carpeta trae un enlace o un "
                            + "archivo especial ("
                            + hijo.lastPathComponent
                            + "): no es una partida de consola")
            }
            if v?.isRegularFile == true {
                archivos += 1
                // Sin recortar el tamaño de cada archivo al
                // tope: uno sparse de 100 GiB contaba como
                // 4 GiB, pasaba la revisión y la copia lo
                // materializaba entero hasta llenar el disco.
                // Saturar solo la suma, que ya se rechaza.
                let tamano = max(v?.fileSize ?? 0, 0)
                bytes = tamano > (4 << 30) - bytes
                    ? (4 << 30) + 1 : bytes + tamano
                guard bytes <= 4 << 30 else {
                    throw fallo("esa carpeta pasa de 4 GiB: "
                                + "no es una partida")
                }
            }
        }
        guard !lecturaIncompleta else {
            throw fallo("no se pudo leer la partida completa")
        }
        return (archivos, bytes)
    }

    /// Algún archivo regular de verdad dentro (una carpeta
    /// con solo subcarpetas vacías no es una partida).
    private func tieneArchivosReales(_ url: URL) -> Bool {
        if !esCarpeta(url) {
            return FileManager.default.fileExists(atPath: url.path)
        }
        // Igual que tieneArchivos: incompleta o pasada del
        // tope no es «sin archivos» (descartaba device/ y
        // rechazaba copias buenas); la revisión del árbol
        // entero es quien falla con aviso.
        var lecturaIncompleta = false
        let enumerador = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.isRegularFileKey],
            errorHandler: { _, _ in
                lecturaIncompleta = true
                return false
            })
        var examinados = 0
        while let hijo = enumerador?.nextObject() as? URL {
            examinados += 1
            if examinados > 100_000 { return true }
            if (try? hijo.resourceValues(
                forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                return true
            }
        }
        return lecturaIncompleta
    }

    /// La carpeta viva de un usuario si ya existe:
    /// saves/<title ID>_user_<uid>. Solo para el primer
    /// usuario se acepta además la raíz saves/<title ID> antigua, de
    /// antes de separar por usuario y aún sin migrar al arrancar.
    private func carpetaVivaExistente(_ usuario: Usuario) -> URL? {
        guard let propia = RutasJuego.saves(titleID: juegoID,
                                            usuarioID: usuario.id)
        else { return nil }
        // La viva como enlace (o saves/ o la raíz visible):
        // copiarla seguía el enlace y, apuntando a la raíz
        // visible, la copia se copiaba a sí misma dentro de
        // importadas/ hasta llenar el disco.
        let propiaValida = sinEnlaces(propia, niveles: 3)
        if propiaValida, esCarpeta(propia),
           tieneArchivos(propia) || FileManager.default.fileExists(
               atPath: propia.path + ".migracion-ok") {
            return propia
        }
        let esPrimero = tienda.superficie.usuarios.first?.id == usuario.id
        if esPrimero,
           let raiz = RutasJuego.saves(titleID: juegoID),
           sinEnlaces(raiz, niveles: 3),
           esCarpeta(raiz), tieneArchivos(raiz) {
            return raiz
        }
        return propiaValida && esCarpeta(propia) ? propia : nil
    }

    /// Dónde se restaura: saves/<title ID>_user_<uid>, que es
    /// lo que el arranque monta para ese usuario.
    private func carpetaVivaDestino(_ usuario: Usuario) -> URL? {
        // Exigir una cuenta identificable antes de restaurar.
        guard Self.esNombreUsuario(usuario.id),
              let destino = RutasJuego.saves(
                titleID: juegoID, usuarioID: usuario.id),
              sinEnlaces(destino, niveles: 3) else { return nil }
        return destino
    }

    /// La de dispositivo, común a todos los usuarios
    /// (`<DM_SAVE>_device`, hle_fs.c): solo entra en la copia
    /// del primer usuario y solo se restaura para él, como
    /// SaveStore (la de otro usuario es solo su cuenta).
    private func carpetaDispositivo() -> URL? {
        guard let carpeta = RutasJuego.saves(titleID: juegoID).map({
            URL(fileURLWithPath: $0.path + "_device", isDirectory: true)
        }), sinEnlaces(carpeta, niveles: 3) else { return nil }
        return carpeta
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
        // Ni enlace ni archivo especial (FIFO y demás): un
        // enlace se copiaba como enlace y la copia registrada
        // apuntaba fuera de importadas/ (al restaurar se
        // rechazaba, o peor, leía la partida viva u otra), y
        // copiar un FIFO bloquea la app para siempre.
        guard !Self.esEnlace(url) else {
            throw fallo("eso es un enlace simbólico, no una "
                        + "partida: elige la carpeta o archivo "
                        + "de verdad")
        }
        if esCarpeta(url) {
            // Archivos de verdad, no solo subcarpetas vacías,
            // y con presupuesto de entradas/bytes: una
            // carpeta de envoltorios sin nada se registraba
            // y solo fallaba al restaurar, y una enorme se
            // copiaba entera sin decir nada.
            let revision = try Self.revisarArbolPartida(url)
            guard revision.archivos > 0 else {
                throw fallo("esa carpeta está vacía: no es una partida")
            }
            return
        }
        guard (try? url.resourceValues(
                forKeys: [.isRegularFileKey]))?.isRegularFile
                == true else {
            throw fallo("eso no es un archivo de partida")
        }
        let tamano = (try? url.resourceValues(
            forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard tamano > 0 else {
            throw fallo("ese archivo está vacío: no es una partida")
        }
        guard tamano <= 4 << 30 else {
            throw fallo("ese archivo pasa de 4 GiB: no es una partida")
        }
        if url.pathExtension.lowercased() == "zip" {
            // Solo el directorio central, leído por trozos:
            // cargar y descomprimir un zip de gigas para
            // validarlo mataba la app en LiveContainer.
            guard tamano <= 512 << 20 else {
                throw fallo("ese zip pesa más de 512 MiB: "
                            + "impórtalo descomprimido como carpeta")
            }
            guard Self.zipConArchivos(url)
            else {
                throw fallo("ese zip no es una partida legible, está "
                            + "vacío o supera 512 MiB al descomprimir")
            }
        }
    }

    /// Claves APFS de los ancestros de una ruta, en orden,
    /// construidas por prefijo: unir y plegar cada prefijo
    /// entero era cuadrático en la profundidad (64 partes
    /// de 1 carácter: 63 claveAPFS sobre prefijos crecientes
    /// por entrada, y el central admite ~97.000 así; validar
    /// o restaurar ese zip congelaba la app, r64). Plegar
    /// por componente da la misma clave: «/» no compone ni
    /// cambia el plegado de lo que lo rodea (la sigma final
    /// ya la normaliza plegadoAPFS).
    /// Huellas de los ancestros y de la ruta
    /// entera, por componentes plegados como
    /// ancestrosClave (r95): las cadenas
    /// prefijo se retenían todas en
    /// rutasCarpeta —con un central de 16 MiB
    /// de nombres de 1 KiB y 64 componentes
    /// son ~1.000.000 de prefijos distintos,
    /// ~500 MB retenidos al validar, y otro
    /// tanto al restaurar—. La huella es el
    /// SHA-256 truncado a 64 bits de la misma
    /// clave por componentes: dos rutas
    /// distintas solo casan por colisión de
    /// ese truncado, y al restaurar el
    /// sistema de archivos sigue siendo el
    /// juez exacto al escribir en temporal.
    private static func huellasRutaClave(
        _ partes: [Substring]
    ) -> (ancestros: [UInt64], ruta: UInt64) {
        var contexto = SHA256()
        let barra = Data([0x2F])
        var ancestros: [UInt64] = []
        ancestros.reserveCapacity(
            max(0, partes.count - 1))
        for (i, parte) in partes.enumerated() {
            if i > 0 { contexto.update(data: barra) }
            contexto.update(data: Data(
                ModKits.claveAPFS(String(parte)).utf8))
            var copia = contexto
            var huella: UInt64 = 0
            for byte in copia.finalize().prefix(8) {
                huella = huella << 8 | UInt64(byte)
            }
            if i < partes.count - 1 {
                ancestros.append(huella)
            } else {
                return (ancestros, huella)
            }
        }
        return ([], 0)
    }

    /// ¿El zip trae algún archivo? Lee la cola (fin del
    /// directorio) y el directorio central con topes, sin
    /// cargar el zip ni descomprimir nada.
    static func zipConArchivos(_ url: URL) -> Bool {
        guard let lector = ModKits.lectorRegular(url),
              let tamano = try? lector.seekToEnd(), tamano >= 22
        else { return false }
        defer { try? lector.close() }
        // Data tal cual (r95), como en ModKits:
        // el central de hasta 16 MiB se
        // duplicaba a [UInt8] al validar.
        func leer(_ desde: UInt64, _ cuanto: Int) -> Data? {
            guard cuanto >= 0, cuanto <= 16 << 20,
                  (try? lector.seek(toOffset: desde)) != nil,
                  let datos = try? lector.read(upToCount: cuanto),
                  datos.count == cuanto else { return nil }
            return datos
        }
        func u16(_ b: Data, _ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
        }
        func u32(_ b: Data, _ en: Int) -> Int {
            Int(b[b.startIndex + en])
                | Int(b[b.startIndex + en + 1]) << 8
                | Int(b[b.startIndex + en + 2]) << 16
                | Int(b[b.startIndex + en + 3]) << 24
        }
        let cola = Int(min(tamano, UInt64(22 + 65535)))
        guard let fin = leer(tamano - UInt64(cola), cola) else {
            return false
        }
        var eocd: Int?
        var cursor = cola - 22
        while cursor >= 0 {
            // El fin de verdad cierra el archivo: una firma
            // dentro del comentario del zip no es el fin y
            // sus campos basura rechazaban un zip válido.
            if u32(fin, cursor) == 0x0605_4B50,
               cursor + 22 + u16(fin, cursor + 20) == cola {
                eocd = cursor
                break
            }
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
        var archivos = 0
        var vistas: Set<String> = []
        var rutasArchivo: Set<UInt64> = []
        var rutasCarpeta: Set<UInt64> = []
        // Para cotejar después con las cabeceras locales, que
        // son las que restaurar sigue: un central que declara
        // una cosa y unas locales que traen otra se registraba
        // como partida válida y solo fallaba (o traía otra
        // cosa) al restaurar.
        var totalDescomprimido = 0
        var centrales: [(nombre: String, banderas: Int,
                          metodo: Int, crc: Int, comprimido: Int,
                          descomprimido: Int,
                          desplazamiento: Int)] = []
        for _ in 0..<entradas {
            guard en + 46 <= central.count,
                  u32(central, en) == 0x0201_4B50 else { return false }
            let nombreLargo = u16(central, en + 28)
            let extraLargo = u16(central, en + 30)
            let comentarioLargo = u16(central, en + 32)
            guard en + 46 + nombreLargo <= central.count,
                  // Método que el lector no lee (solo stored
                  // y deflate) o entrada cifrada: se
                  // registraba como partida válida y solo
                  // fallaba al restaurar. Y nombre que no es
                  // UTF-8: al restaurar salía con caracteres
                  // de reemplazo, otro archivo para el juego.
                  [0, 8].contains(u16(central, en + 10)),
                  u16(central, en + 8) & 0x01 == 0,
                  let nombre = String(
                      bytes: central[
                          (central.startIndex + en + 46)
                          ..<(central.startIndex + en + 46
                              + nombreLargo)],
                      encoding: .utf8)
            else { return false }
            // Las mismas rutas que restaurar rechaza: un zip
            // con «../» o duplicadas se registraba como
            // partida y solo fallaba al restaurarla.
            let sinBarra = nombre.hasSuffix("/")
                ? String(nombre.dropLast()) : nombre
            let partes = sinBarra.split(
                separator: "/", omittingEmptySubsequences: false)
            // Ruta de miles de componentes o de megas: los
            // ancestros al restaurar se unían todos
            // (cuadrático) y ningún sistema de archivos la
            // admite (PATH_MAX ~1 KiB, componente 255).
            guard nombre.utf8.count <= 1024, partes.count <= 64,
                  partes.allSatisfy({ $0.utf8.count <= 255 }),
                  !sinBarra.isEmpty, !nombre.contains("\\"),
                  !nombre.hasPrefix("/"),
                  // Letra de unidad, como al restaurar:
                  // «C:/x» se registraba como partida
                  // válida y solo fallaba al restaurarla.
                  // Letra de unidad por bytes (r93):
                  // la regex se compilaba por entrada
                  // del zip (hasta 200.000).
                  !esLetraUnidad(nombre),
                  nombre.unicodeScalars.allSatisfy({
                      !CharacterSet.controlCharacters.contains($0)
                  }),
                  partes.allSatisfy({
                      !$0.isEmpty && $0 != "." && $0 != ".."
                  })
            else { return false }
            // Conflicto archivo/carpeta y carpeta con
            // datos, como al restaurar: «a» + «a/b» (también
            // por caja o forma Unicode) y «a/» con bytes se
            // registraban válidos y solo fallaban después.
            // La clave, una vez: se plegaba dos veces por
            // entrada (vistas y claveRuta, r64).
            let esDirectorio = nombre.hasSuffix("/")
            let claveRuta = ModKits.claveAPFS(sinBarra)
            guard vistas.insert(claveRuta).inserted
            else { return false }
            let huellas = huellasRutaClave(partes)
            guard !huellas.ancestros.contains(where: {
                      rutasArchivo.contains($0) }),
                  esDirectorio
                      || !rutasCarpeta.contains(huellas.ruta),
                  !esDirectorio || u32(central, en + 24) == 0
            else { return false }
            rutasCarpeta.formUnion(huellas.ancestros)
            if esDirectorio {
                rutasCarpeta.insert(huellas.ruta)
            } else {
                rutasArchivo.insert(huellas.ruta)
            }
            totalDescomprimido += u32(central, en + 24)
            guard totalDescomprimido <= 512 << 20 else { return false }
            if !nombre.hasSuffix("/") { archivos += 1 }
            centrales.append((nombre, u16(central, en + 8),
                              u16(central, en + 10),
                              u32(central, en + 16),
                              u32(central, en + 20),
                              u32(central, en + 24),
                              u32(central, en + 42)))
            en += 46 + nombreLargo + extraLargo + comentarioLargo
        }
        guard archivos > 0, en == centralBytes,
              u16(fin, eocd + 4) == 0, u16(fin, eocd + 6) == 0,
              u16(fin, eocd + 8) == entradas,
              // Sin registros ZIP64 entre el central y el fin:
              // el lector no los lee y restaurar lo rechazaría.
              UInt64(centralEn + centralBytes)
                  == tamano - UInt64(cola) + UInt64(eocd)
        else { return false }
        var cursorLocal = 0
        // En sitio, sin copia ordenada (r95):
        // hasta 100.000 tuplas con su nombre.
        centrales.sort {
            $0.desplazamiento < $1.desplazamiento
        }
        for central in centrales {
            guard cursorLocal == central.desplazamiento,
                  cursorLocal + 30 <= centralEn,
                  let cabecera = leer(UInt64(cursorLocal), 30),
                  u32(cabecera, 0) == 0x0403_4B50,
                  (u16(cabecera, 6) & 0x08)
                      == (central.banderas & 0x08),
                  u16(cabecera, 6) & 0x01 == 0,
                  u16(cabecera, 8) == central.metodo
            else { return false }
            let nombreLargo = u16(cabecera, 26)
            let extraLargo = u16(cabecera, 28)
            let inicioDatos = cursorLocal + 30 + nombreLargo + extraLargo
            // Largo primero (r95): un nombre
            // local de 64 KiB se leía y copiaba
            // entero por entrada para compararlo
            // con uno central de ≤1.024 bytes.
            guard inicioDatos <= centralEn,
                  nombreLargo
                      == central.nombre.utf8.count,
                  let nombreLocal = leer(
                      UInt64(cursorLocal + 30), nombreLargo),
                  nombreLocal.elementsEqual(
                      central.nombre.utf8)
            else { return false }
            if central.banderas & 0x08 == 0 {
                guard u32(cabecera, 14) == central.crc,
                      u32(cabecera, 18) == central.comprimido,
                      u32(cabecera, 22) == central.descomprimido
                else { return false }
            }
            cursorLocal = inicioDatos + central.comprimido
            guard cursorLocal <= centralEn else { return false }
            if central.banderas & 0x08 != 0 {
                if cursorLocal + 4 <= centralEn,
                   let firma = leer(UInt64(cursorLocal), 4),
                   u32(firma, 0) == 0x0807_4B50 {
                    cursorLocal += 4
                }
                guard cursorLocal + 12 <= centralEn,
                      let descriptor = leer(UInt64(cursorLocal), 12),
                      u32(descriptor, 0) == central.crc,
                      u32(descriptor, 4) == central.comprimido,
                      u32(descriptor, 8) == central.descomprimido
                else { return false }
                cursorLocal += 12
            }
        }
        return cursorLocal == centralEn
    }

    /// Borra la copia guardada en importadas/ y su registro.
    /// Si el archivo ya no está, el registro se va igual y se
    /// dice; el original del jugador nunca se toca.
    private func borrarCopia(_ copia: CopiaPartida) {
        var borrado = false
        if let fuente = localizar(copia) {
            // Las dos carpetas donde una copia vive de verdad:
            // la de hoy y la vieja dentro de saves/<title ID>/.
            // Solo se miraba la de hoy: una copia vieja se
            // localizaba y se restauraba, pero al borrarla el
            // prefijo no casaba, el archivo quedaba huérfano
            // dentro de la zona viva y el aviso decía que ya
            // no estaba.
            var carpetas: [URL] = []
            if let carpeta = carpetaImportadas(
                usuarioID: copia.usuarioID) {
                carpetas.append(carpeta)
            }
            if Self.componenteSeguro(juegoID),
               Self.componenteSeguro(copia.usuarioID),
               let saves = RutasJuego.saves(titleID: juegoID) {
                carpetas.append(saves
                    .appendingPathComponent("importadas",
                                            isDirectory: true)
                    .appendingPathComponent(copia.usuarioID,
                                            isDirectory: true))
            }
            // Resuelto, no solo estandarizado: un enlace
            // simbólico en importadas/ apuntando a saves/
            // pasaba el prefijo léxico y borrar la copia
            // borraba la partida viva.
            let fuenteResuelta = fuente.resolvingSymlinksInPath()
                .standardizedFileURL.path
            // O la ruta de esta copia con el id de antes
            // de migrar (importadas/SINID-…/<usuario>/…):
            // se localizaba y restauraba por el marcador,
            // pero al borrarla el prefijo de hoy no casaba
            // y el archivo quedaba huérfano diciendo que
            // ya no estaba.
            // Otro registro de este juego y usuario con el
            // mismo archivo (datos viejos duplicados): el
            // archivo es también suyo y borrarlo dejaba
            // ese registro apuntando a nada, sin forma de
            // restaurarlo. Se va solo este registro.
            // Contando, no «otra distinta»: dos registros
            // viejos idénticos en todo son gemelos, el
            // «otra != copia» no veía al segundo, el
            // archivo se borraba y ese registro quedaba
            // apuntando a nada (hueco de r41). Una sola
            // coincidencia solo es esta copia si ella
            // sigue en la lista; si ya no está, la que
            // coincide es de otro registro y se protege.
            // Clave de esta copia una vez y resumida
            // (r91): se plegaba su nombreArchivo
            // —posible de megas— por cada registro.
            let claveCopia = copia.nombreArchivo.map(
                ModKits.claveAPFSResumida)
            let coincidencias = tienda.superficie.copiasPartida
                .filter { otra in
                    otra.juegoID == copia.juegoID
                        && otra.usuarioID == copia.usuarioID
                        // Precompuesto: dos registros que
                        // solo difieren en la forma Unicode
                        // del nombre comparten archivo en
                        // APFS; sin esto, borrar uno
                        // borraba el archivo del otro.
                        && ((otra.nombreArchivo != nil
                             && otra.nombreArchivo.map(
                                 ModKits.claveAPFSResumida)
                                == claveCopia)
                            || (otra.bookmark != nil
                                && otra.bookmark
                                    == copia.bookmark))
                }.count
            let compartida = coincidencias > 1
                || (coincidencias == 1
                    && !tienda.superficie.copiasPartida
                        .contains(copia))
            if !compartida,
               esRutaCopiaPropia(fuente, copia: copia)
                || carpetas.contains(where: {
                fuenteResuelta.hasPrefix(
                    $0.resolvingSymlinksInPath()
                        .standardizedFileURL.path + "/")
            }) {
                borrado = (try? FileManager.default.removeItem(
                    at: fuente)) != nil
            }
        }
        // Una sola fila: con un id repetido en datos
        // viejos, removeAll borraba también el registro
        // de la otra copia y su archivo quedaba huérfano
        // sin forma de restaurarla desde la lista.
        if let indice = tienda.superficie.copiasPartida
            .firstIndex(of: copia)
            ?? tienda.superficie.copiasPartida
            .firstIndex(where: {
                $0.id == copia.id
                    && $0.juegoID == copia.juegoID
                    && $0.usuarioID == copia.usuarioID
            }) {
            tienda.superficie.copiasPartida.remove(at: indice)
        }
        aviso = borrado
            ? "Copia borrada de importadas/ y de la lista."
            : "Registro borrado. El archivo se queda en "
                + "importadas/ (lo comparte otra copia de la "
                + "lista, ya no estaba o no se pudo borrar)."
    }

    private func destinoLibre(en carpeta: URL, nombre: String) -> URL {
        // Un enlace roto también ocupa el nombre:
        // fileExists lo sigue y lo daba por libre, y el
        // moveItem de la copia fallaba entero (r62).
        func ocupado(_ url: URL) -> Bool {
            FileManager.default.fileExists(atPath: url.path)
                || Self.esEnlace(url)
        }
        var candidato = carpeta.appendingPathComponent(nombre)
        guard ocupado(candidato) else { return candidato }
        let base = (nombre as NSString).deletingPathExtension
        let ext = (nombre as NSString).pathExtension
        // El sufijo tiene que caber en los 255 bytes del
        // componente: importar otra vez un archivo con el
        // nombre al límite construía un destino imposible
        // y la copia fallaba entera. Se recorta la base
        // por escalares, sin partir un carácter.
        func conSufijo(_ sufijo: String) -> URL {
            // Una extensión que ya ocupa casi todo el
            // componente no deja sitio al sufijo: se queda
            // el sufijo, que es lo que distingue la copia.
            var cola = sufijo + (ext.isEmpty ? "" : ".\(ext)")
            if cola.utf8.count > 240 { cola = sufijo }
            var recortada = ""
            var bytes = 0
            for escalar in base.unicodeScalars {
                let n = String(escalar).utf8.count
                if bytes + n + cola.utf8.count > 255 { break }
                recortada.unicodeScalars.append(escalar)
                bytes += n
            }
            if recortada.isEmpty { recortada = "copia" }
            return carpeta.appendingPathComponent(recortada + cola)
        }
        var n = 2
        // Con miles de copias del mismo nombre, probar
        // desde el 2 en cada importación era miles de
        // stat por archivo; pasado esto, un sufijo único.
        while n <= 1000 {
            candidato = conSufijo(" (\(n))")
            if !ocupado(candidato) {
                return candidato
            }
            n += 1
        }
        return conSufijo(" (\(UUID().uuidString.prefix(8)))")
    }

    /// Espacio libre antes de materializar bytes nuevos en
    /// `carpeta`: importar una partida de hasta 4 GiB (o
    /// descomprimir su zip al restaurar) llenaba el disco a
    /// mitad de copia. Sin dato del sistema no se bloquea.
    /// Si el origen ya vive en el mismo volumen, APFS clona
    /// al copiar y no se exige el tamaño entero otra vez.
    private func comprobarEspacio(bytes: Int, en carpeta: URL,
                                  origen: URL? = nil) throws {
        if let origen,
           let volumenOrigen = (try? origen.resourceValues(
               forKeys: [.volumeIdentifierKey]))?.volumeIdentifier,
           let volumenDestino = (try? carpeta.resourceValues(
               forKeys: [.volumeIdentifierKey]))?.volumeIdentifier,
           volumenOrigen.isEqual(volumenDestino) {
            return
        }
        var ancestro = carpeta
        while !FileManager.default.fileExists(
                atPath: ancestro.path),
              ancestro.pathComponents.count > 1 {
            ancestro = ancestro.deletingLastPathComponent()
        }
        if let libre = (try? ancestro.resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage,
           libre < Int64(bytes) + (16 << 20) {
            throw NSError(domain: "Partidas", code: 12, userInfo: [
                NSLocalizedDescriptionKey:
                    "no hay espacio libre para esa partida "
                    + "(necesita unos \(bytes / (1 << 20)) MiB); "
                    + "libera espacio y vuelve a intentarlo"])
        }
    }

    /// Copia a un escenificado «.parcial-<uuid>» en la misma
    /// carpeta y renombra al destino libre solo al completar:
    /// un corte o un disco lleno no deja una copia a medias
    /// con nombre bueno que luego se restaura como entera.
    /// Devuelve el destino y los bytes revisados del
    /// origen: el tamaño registrado salía de re-enumerar
    /// la copia entera otra vez (hasta 100.000 archivos)
    /// solo para enseñarlo en la lista.
    private func copiarAtomico(_ origen: URL, en carpeta: URL,
                               nombre: String) throws
        -> (destino: URL, bytes: Int) {
        // «/», «..» o vacío como nombre (elegir la raíz en
        // el selector) escribía fuera de la carpeta o
        // encima de ella al renombrar el parcial.
        guard Self.componenteSeguro(nombre) else {
            throw NSError(domain: "Partidas", code: 8, userInfo: [
                NSLocalizedDescriptionKey:
                    "ese nombre no se puede guardar como copia"])
        }
        // El origen tampoco puede ser enlace ni especial,
        // venga de donde venga (importar, copiar a otro
        // usuario): copiar el enlace dejaba la copia
        // apuntando a la viva o fuera, y un FIFO bloquea.
        guard !Self.esEnlace(origen),
              esCarpeta(origen)
                  || (try? origen.resourceValues(
                      forKeys: [.isRegularFileKey]))?
                      .isRegularFile == true else {
            throw NSError(domain: "Partidas", code: 10, userInfo: [
                NSLocalizedDescriptionKey:
                    "eso es un enlace o un archivo especial: "
                    + "no se copia como partida"])
        }
        // El propio contenedor de importadas/ se puede elegir en
        // Archivos. No iniciar una copia recursiva dentro del origen.
        if esCarpeta(origen) {
            let base = origen.resolvingSymlinksInPath().standardizedFileURL.path
            let salida = carpeta.resolvingSymlinksInPath().standardizedFileURL.path
            if salida == base || salida.hasPrefix(base + "/") {
                throw NSError(domain: "Partidas", code: 10, userInfo: [
                    NSLocalizedDescriptionKey:
                        "elige la partida, no una carpeta que contenga "
                        + "el destino de la copia"])
            }
        }
        // Y dentro de la carpeta tampoco: copiar a otro
        // usuario solo miraba la raíz y copyItem se llevaba
        // el enlace interior tal cual (la copia nueva
        // apuntaba fuera) o se colgaba con un FIFO.
        let bytesOrigen: Int
        if esCarpeta(origen) {
            bytesOrigen = try Self.revisarArbolPartida(origen).bytes
        } else {
            let tamano = (try? origen.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard tamano <= 4 << 30 else {
                throw NSError(domain: "Partidas", code: 11,
                              userInfo: [
                    NSLocalizedDescriptionKey:
                        "ese archivo pasa de 4 GiB: no se copia "
                        + "como partida"])
            }
            bytesOrigen = max(tamano, 0)
        }
        try comprobarEspacio(bytes: bytesOrigen, en: carpeta,
                             origen: origen)
        let fm = FileManager.default
        let parcial = carpeta.appendingPathComponent(
            ".parcial-\(UUID().uuidString)")
        // Nombre reservado de escenificado: se guarda como
        // «copia-parcial-<uuid>», no con el patrón que el
        // barrido borra. En archivo suelto, destino !=
        // nombre ya envuelve en main/<nombre original>, así
        // que el juego sigue viendo su nombre al restaurar;
        // en carpeta el nombre de fuera no es de la partida.
        let nombreDestino = esNombreReservadoCopia(nombre)
            ? "copia-" + String(nombre.dropFirst()) : nombre
        do {
            let destino = destinoLibre(
                en: carpeta, nombre: nombreDestino)
            // Una segunda importación de «datos.sav» puede quedar
            // guardada como «datos (2).sav». El juego necesita el
            // nombre original, también al copiarla a otra cuenta.
            if !esCarpeta(origen), origen.pathExtension.lowercased() != "zip",
               destino.lastPathComponent != nombre {
                let main = parcial.appendingPathComponent(
                    "main", isDirectory: true)
                try fm.createDirectory(at: main, withIntermediateDirectories: true)
                try fm.copyItem(at: origen, to: main.appendingPathComponent(nombre))
            } else {
                try fm.copyItem(at: origen, to: parcial)
            }
            try fm.moveItem(at: parcial, to: destino)
            return (destino, bytesOrigen)
        } catch {
            try? fm.removeItem(at: parcial)
            throw error
        }
    }

    /// Una lectura fallida o truncada no es una carpeta vacía.
    private func hijosPartida(_ carpeta: URL) throws -> [URL] {
        guard let lista = hijosSuperficiales(carpeta, maximo: 100_000),
              !lista.truncado else {
            throw NSError(domain: "Partidas", code: 11, userInfo: [
                NSLocalizedDescriptionKey:
                    "no se pudo leer la carpeta completa de la partida"])
        }
        return lista.hijos
    }

    /// Copia recursiva de una carpeta a otra nueva, saltando los
    /// nombres dados. De la raíz antigua se saltan importadas/ y las
    /// subcarpetas de los usuarios: copiarlas sería copiar las
    /// copias (y las partidas ajenas) dentro de la copia.
    @discardableResult
    private func copiarCarpeta(_ origen: URL, a destino: URL,
                               saltar: Set<String> = []) throws -> Int {
        // Presupuesto y enlaces/especiales en una pasada
        // antes de copiar: sin esto, restaurar una carpeta
        // enorme la copiaba a temporal y otra vez junto al
        // destino hasta llenar el disco, y un enlace dentro
        // quedaba en la viva apuntando fuera (el motor lo
        // sigue). Una partida de consola no trae enlaces.
        let bytes = try Self.revisarArbolPartida(
            origen, saltar: saltar).bytes
        // Espacio antes de copiar, como en zip/archivo:
        // una carpeta externa de hasta 4 GiB restaurada
        // sin sitio llenaba el disco a mitad (r71). En
        // el mismo volumen comprobarEspacio no exige
        // nada (clon APFS), así que la copia de la
        // viva y el escenificado no cambian.
        try comprobarEspacio(
            bytes: bytes,
            en: destino.deletingLastPathComponent(),
            origen: origen)
        try FileManager.default.createDirectory(
            at: destino, withIntermediateDirectories: true)
        let hijos = try hijosPartida(origen)
        for hijo in hijos {
            if saltar.contains(hijo.lastPathComponent) {
                continue
            }
            try FileManager.default.copyItem(
                at: hijo,
                to: destino.appendingPathComponent(hijo.lastPathComponent))
        }
        return bytes
    }

    private func marcaFecha(_ fecha: Date) -> String {
        let f = DateFormatter()
        // Gregoriano (r59): la carpeta copia-<fecha>
        // nacía con año budista/japonés según el iPhone.
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmmss"
        return f.string(from: fecha)
    }

    /// Copia de seguridad real de la viva a
    /// importadas/<title ID>/<usuario>/copia-<fecha> y su registro.
    /// Devuelve la copia registrada o el motivo de no hacerla.
    private func hacerCopiaSeguridad(usuario: Usuario, origen: String)
        -> (copia: CopiaPartida?, error: String?) {
        guard tienda.superficie.copiasPartida.count < 10_000 else {
            return (nil, "Ya hay 10.000 copias guardadas, el tope "
                + "del estado: borra alguna antes de copiar.")
        }
        // Con el juego preparado en este proceso el motor
        // escribe la viva cuando quiere: copiarla ahora da
        // una foto a medias (archivos de dos momentos) que
        // luego se restaura como entera.
        guard ArranqueJuego.juegoEnMarchaID != juegoID else {
            return (nil, "«\(juego?.catalogo.nombre ?? "Este juego")» "
                + "está en marcha en este proceso y su partida "
                + "puede estar escribiéndose: cierra Peanuts, "
                + "ábrelo de nuevo y haz la copia antes de jugar.")
        }
        guard let destinoVivo = carpetaVivaDestino(usuario),
              recuperarPartidas(usuario, destino: destinoVivo) else {
            return (nil, "No se pudo recuperar la partida previa. "
                    + "Revisa las carpetas de partidas en Archivos.")
        }
        let viva = carpetaVivaExistente(usuario)
        let dispositivoPrevio = esPrimero(usuario)
            ? carpetaDispositivo() : nil
        let hayDispositivo = dispositivoPrevio.map {
            esCarpeta($0) && tieneArchivosReales($0)
        } ?? false
        // Una cuenta nueva puede no tener main/ y sí la
        // partida de dispositivo común: el original la
        // respalda igual (parts() lleva device/ aunque
        // main/ esté vacío). Exigir main/ hacía imposible
        // respaldarla y, al restaurar, la previa nunca se
        // creaba y device/ quedaba bloqueado para siempre.
        guard (viva.map { tieneArchivos($0) } ?? false)
                || hayDispositivo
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
            barrerHuerfanos(
                en: carpeta, prefijo: ".parcial-",
                proteger: nombresRegistrados(
                    usuarioID: usuario.id))
            let parcial = carpeta.appendingPathComponent(
                ".parcial-\(UUID().uuidString)", isDirectory: true)
            // Si algo falla a mitad, el parcial se tira: no
            // queda una copia incompleta con nombre bueno.
            defer { try? FileManager.default.removeItem(at: parcial) }
            let destino = destinoLibre(
                en: carpeta, nombre: "copia-\(marcaFecha(ahora))")
            let esRaiz = viva.map {
                RutasJuego.saves(titleID: juegoID)?.path == $0.path
            } ?? false
            // También las carpetas de usuarios ya borrados:
            // solo se saltaban los de la lista y la partida
            // de un usuario borrado entraba en la copia del
            // primero (y al restaurarla, en su viva).
            var saltar: Set<String> = []
            if esRaiz, let viva {
                for hijo in try hijosPartida(viva) where excluirDeRaizAntigua(hijo) {
                    saltar.insert(hijo.lastPathComponent)
                }
            }
            // Incluso sin device/, mantener la raíz de la cuenta en
            // main/. Si el juego solo guardó datos en una subcarpeta,
            // desenvolver() la confundiría con un envoltorio.
            let dispositivo = dispositivoPrevio
            let main = parcial.appendingPathComponent(
                "main", isDirectory: true)
            var bytesCopia = 0
            if let viva, esCarpeta(viva) {
                bytesCopia = try copiarCarpeta(
                    viva, a: main, saltar: saltar)
            } else {
                try FileManager.default.createDirectory(
                    at: main, withIntermediateDirectories: true)
            }
            guard tieneArchivosReales(main) || hayDispositivo else {
                return (nil, "La partida no contiene archivos que copiar.")
            }
            if let dispositivo, esCarpeta(dispositivo),
               tieneArchivos(dispositivo) {
                bytesCopia += try copiarCarpeta(
                    dispositivo,
                    a: parcial.appendingPathComponent(
                        "device", isDirectory: true))
            }
            // main/ y device/ se restauran juntos. Aunque cada árbol
            // quepa por separado, la copia completa también tiene
            // que cumplir los límites de entradas y bytes.
            _ = try Self.revisarArbolPartida(parcial)
            try FileManager.default.moveItem(at: parcial, to: destino)
            let copia = CopiaPartida(
                juegoID: juegoID, usuarioID: usuario.id, fecha: ahora,
                nombre: "Copia \(fecha(ahora))", origen: origen,
                nombreArchivo: destino.lastPathComponent,
                bookmark: tienda.bookmark(de: destino),
                tamanoBytes: bytesCopia)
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

    /// ¿La ruta es la de ESTA copia: importadas/<juego>/
    /// <su usuario>/…/<su archivo> o el importadas/ viejo
    /// dentro de saves/<juego>/ con el mismo usuario y
    /// archivo? El <juego> puede ser el id de antes de la
    /// migración (SINID-…): el registro pasó al title ID
    /// pero el archivo quedó en la carpeta vieja, y sin
    /// esto esa copia no se localizaba ni se borraba. Lo
    /// que no vale es otro usuario u otro archivo: el
    /// marcador solo exigía estar bajo importadas/, y un
    /// registro viejo o tocado restauraba la copia de
    /// otro usuario (o de otro juego) como si fuera esta.
    private func esRutaCopiaPropia(_ url: URL,
                                   copia: CopiaPartida) -> Bool {
        guard let visible = RutasJuego.visible else {
            return false
        }
        let ruta = url.standardizedFileURL.path
        let raiz = visible.standardizedFileURL.path
        guard ruta.hasPrefix(raiz + "/") else { return false }
        let partes = ruta.dropFirst(raiz.count + 1)
            .split(separator: "/").map(String.init)
        // En la carpeta de hoy (este juego y su usuario)
        // vale también renombrada en Archivos; con carpeta
        // de otro id solo vale el de antes de migrar
        // (SINID-…) y se exige el archivo registrado
        // como hijo directo. Aceptar cualquier otro
        // title ID con el mismo nombre de archivo (las
        // copias se llaman copia-<fecha> en todos los
        // juegos) hacía que el marcador a la copia de
        // otro juego del mismo usuario se restaurara
        // como esta, y al borrarla se borraba aquella;
        // y sin nombre registrado no hay nada que la
        // distinga de cualquier copia de ese usuario.
        let usuarioYArchivo: (String, [String]) -> Bool = {
            juego, resto in
            // Hijo directo siempre: una ruta anidada dentro
            // de otra copia (usuario/otra/main/…) también
            // pasaba en la carpeta de hoy y su marcador se
            // restauraba como esta o se borraba al borrar
            // esta, aunque renombrada sigue siendo directa.
            guard resto.count == 2,
                  resto[0] == copia.usuarioID else { return false }
            // Plegados una vez y juegoID acotado
            // (r91): se plegaba el juego de la ruta
            // dos veces y un juegoID guardado de
            // megas entero, por copia localizada; el
            // componente de la ruta tiene ≤255 bytes
            // y el plegado no borra escalares.
            let juegoPlegado = ModKits.plegadoAPFS(juego)
            if juegoID.unicodeScalars.prefix(512).count
                   <= 511,
               juegoPlegado
                   == ModKits.plegadoAPFS(juegoID) {
                return true
            }
            guard juegoPlegado.hasPrefix("sinid-"),
                  let nombre = copia.nombreArchivo
            else { return false }
            return resto[1] == nombre
        }
        // «importadaſ»/«ſaves» en la ruta del marcador
        // son la misma carpeta en APFS (r55).
        if partes.count >= 4,
           ModKits.plegadoAPFS(partes[0]) == "importadas" {
            return usuarioYArchivo(
                partes[1], Array(partes.dropFirst(2)))
        }
        if partes.count >= 5,
           ModKits.plegadoAPFS(partes[0]) == "saves",
           ModKits.plegadoAPFS(partes[2]) == "importadas" {
            return usuarioYArchivo(
                partes[1], Array(partes.dropFirst(3)))
        }
        return false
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
                // La candidata vieja (saves/<title ID>/
                // importadas/…) no pasaba por el guarda de
                // enlaces de carpetaImportadas: un enlace en
                // ese camino hacía restaurar/borrar lo
                // apuntado. Niveles hasta la raíz visible.
                let niveles = candidata.pathComponents.count
                    - (RutasJuego.visible?.pathComponents.count ?? 0)
                    + 1
                if niveles >= 1,
                   sinEnlaces(candidata, niveles: niveles) {
                    return candidata
                }
            }
        }
        if let bookmark = copia.bookmark {
            var caducado = false
            if let url = try? URL(resolvingBookmarkData: bookmark,
                                  options: [.withoutUI], relativeTo: nil,
                                  bookmarkDataIsStale: &caducado),
               let visible = RutasJuego.visible {
                // Solo la ruta de esta copia (su usuario y
                // su archivo, en importadas/ o en el
                // importadas/ viejo; el juego puede ser el
                // id de antes de migrar), y sin enlace en el
                // camino: bastaba estar bajo importadas/ y
                // un marcador a la copia de otro usuario o
                // de otro juego se restauraba como esta.
                let ruta = url.standardizedFileURL.path
                let raiz = visible.standardizedFileURL.path
                let niveles = ruta.dropFirst(raiz.count)
                    .split(separator: "/").count + 1
                if esRutaCopiaPropia(url, copia: copia),
                   sinEnlaces(url, niveles: niveles),
                   FileManager.default.fileExists(atPath: url.path) {
                    // Caducado se refresca en el registro:
                    // si no, la copia movida en Archivos se
                    // localiza hoy y un día ya no.
                    if caducado,
                       let nuevo = tienda.bookmark(de: url),
                       let i = tienda.superficie.copiasPartida
                           .firstIndex(where: {
                               $0.id == copia.id
                                   && $0.juegoID == copia.juegoID
                                   && $0.usuarioID
                                       == copia.usuarioID
                           }) {
                        tienda.superficie.copiasPartida[i]
                            .bookmark = nuevo
                    }
                    return url
                }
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
        // La copia guardada es un enlace: restaurar seguiría
        // el enlace y metería en la viva lo que haya al otro
        // lado (otra partida, otra carpeta), no la copia.
        guard !Self.esEnlace(fuente) else {
            aviso = "«\(copia.nombre)» en importadas/ es un "
                + "enlace simbólico, no la copia: no se ha tocado "
                + "la partida viva."
            return
        }
        let accediendo = fuente.startAccessingSecurityScopedResource()
        defer { if accediendo { fuente.stopAccessingSecurityScopedResource() } }
        guard let destino = carpetaVivaDestino(usuario) else {
            aviso = "Sin carpeta de documentos, o la carpeta de la "
                + "partida viva es un enlace simbólico: no se "
                + "pudo restaurar."
            return
        }
        // Restaurar sobre la viva del juego en marcha: el
        // motor la tiene montada y al guardar pisa lo
        // restaurado (o lee la carpeta cambiada a mitad).
        guard ArranqueJuego.juegoEnMarchaID != juegoID else {
            aviso = "«\(juego?.catalogo.nombre ?? "Este juego")» "
                + "está en marcha en este proceso: no se ha "
                + "restaurado nada. Cierra Peanuts, ábrelo de "
                + "nuevo y restaura antes de jugar."
            return
        }
        guard recuperarPartidas(usuario, destino: destino) else {
            aviso = "No se pudo recuperar la partida previa. "
                + "Revisa las carpetas de partidas en Archivos."
            return
        }
        // Escenificados de una restauración cortada junto
        // a la viva: su fuente sigue registrada, no son la
        // partida. Dentro de la viva NO se barre: un
        // archivo del juego llamado «.parcial-<uuid>» se
        // borraba antes de crear la copia previa, y si la
        // restauración fallaba después ya no estaba ni en
        // la viva ni en la previa. El parcial de una
        // migración cortada sale con la viva apartada al
        // intercambiar, sin tocarlo antes.
        barrerHuerfanos(
            en: destino.deletingLastPathComponent(),
            prefijo: ".restaurar-")
        var previa: CopiaPartida?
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
            // Los únicos dos orígenes que hacerCopiaSeguridad
            // recibe en esta vista, y su copia a otro
            // usuario con la marca que copiar() conserva;
            // el resto es importada. Sin la marca, una
            // copia propia antigua sin main/ copiada a otro
            // usuario se desenvolvía como importada y su
            // única subcarpeta subía a la raíz.
            let propia = copia.origen == "Copia de seguridad"
                || copia.origen == "Automática antes de restaurar"
                || copia.origen
                    == "Copiada de otro usuario (copia de seguridad)"
            try prepararContenido(fuente: fuente, en: temporal, propia: propia)
            let fm = FileManager.default
            var partes: [(nueva: URL, destino: URL)] = []
            let hijosTemporal = try hijosPartida(temporal)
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
            // Solo device/ también es layout (una copia
            // de solo partida de dispositivo): exigir
            // main/ metía device/ dentro de la viva.
            let esLayout = (esCarpeta(mainTemporal)
                                || esCarpeta(deviceTemporal))
                && !hijosTemporal.isEmpty
                && hijosTemporal.allSatisfy {
                    esCarpeta($0) && ["main", "device"].contains(
                        $0.lastPathComponent.lowercased())
                }
            // Dos carpetas que solo difieren en caja
            // («Main» y «main» de una carpeta importada o
            // de un manifiesto layout ≥2: en el zip ya se
            // rechazan por claveAPFS) son dos candidatas
            // a la misma parte: quedarse con la primera
            // que enumera restauraba media copia diciendo
            // «restaurada» y la otra se perdía. Ambiguo,
            // como las dos carpetas de un manifiesto.
            if esLayout,
               Set(hijosTemporal.map {
                   $0.lastPathComponent.lowercased()
               }).count != hijosTemporal.count {
                throw NSError(domain: "Partidas", code: 7, userInfo: [
                    NSLocalizedDescriptionKey:
                        "esa copia trae dos carpetas main/ o "
                        + "device/ que solo difieren en "
                        + "mayúsculas: deja una sola y no se "
                        + "ha restaurado nada"])
            }
            var notaDevice = ""
            var deviceEntra = false
            if esLayout {
                if esCarpeta(mainTemporal) {
                    partes.append((mainTemporal, destino))
                }
                // device/ vacío (un zip con la carpeta sin
                // archivos) no es una partida de dispositivo:
                // entraba como parte y la comprobación de
                // «nada vacío» de abajo rechazaba la copia
                // entera aunque main/ fuera válido. Se queda
                // la de ahora y se dice.
                if esCarpeta(deviceTemporal),
                   tieneArchivosReales(deviceTemporal) {
                    if esPrimero(usuario),
                       let dispositivo = carpetaDispositivo() {
                        partes.append((deviceTemporal, dispositivo))
                        deviceEntra = true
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
            // Solo device/ y no entra (no es el primer
            // usuario): sin partes no hay nada que
            // restaurar y no se dice «restaurada».
            guard !partes.isEmpty else {
                throw NSError(domain: "Partidas", code: 7, userInfo: [
                    NSLocalizedDescriptionKey:
                        "esa copia solo trae la partida de "
                        + "dispositivo, común a todos los "
                        + "usuarios: solo entra con la copia "
                        + "del primer usuario y no se ha "
                        + "restaurado nada"])
            }
            // Nada vacío sustituye a la viva: una copia sin
            // archivos (carpeta vacía, envoltorio sin nada)
            // dejaba la partida en blanco diciendo «restaurada».
            // La única excepción es el layout del original
            // con main/ vacío y device/ con archivos: esa
            // copia sí trae partida, la de dispositivo.
            for parte in partes where !tieneArchivosReales(parte.nueva)
                && !(deviceEntra
                     && parte.nueva.path == mainTemporal.path) {
                throw NSError(domain: "Partidas", code: 7, userInfo: [
                    NSLocalizedDescriptionKey:
                        "esa copia no trae archivos de partida: "
                        + "no se ha tocado la viva"])
            }
            // Destinos y marca ANTES de la copia automática:
            // revisarlos después creaba una previa nueva en
            // cada intento que abortaba aquí, contra la
            // intención de validar antes de respaldar.
            let marcaMigracion = URL(
                fileURLWithPath: destino.path + ".migracion-ok")
            if fm.fileExists(atPath: marcaMigracion.path),
               Self.esEnlace(marcaMigracion)
                || (try? marcaMigracion.resourceValues(
                        forKeys: [.isRegularFileKey]))?
                    .isRegularFile != true {
                aviso = "La marca de migración de la partida "
                    + "no es un archivo regular: no se ha "
                    + "restaurado nada. Revisa las carpetas "
                    + "de partidas en Archivos."
                return
            }
            var hayDestinoConArchivos = false
            for parte in partes
            where fm.fileExists(atPath: parte.destino.path) {
                guard esCarpeta(parte.destino),
                      !Self.esEnlace(parte.destino) else {
                    aviso = "Hay un archivo o un enlace donde "
                        + "debería estar la carpeta de partida. "
                        + "No se ha sustituido."
                    return
                }
                // En la raíz antigua, importadas/, las
                // carpetas de otros usuarios y los apartados
                // no son la partida del primero ni se pierden
                // (se conservan al escenificar): contarlos
                // como partida sin respaldar bloqueaba
                // restaurar sobre una raíz sin partida real,
                // y un enlace dentro de ellos abortaba tras
                // crear la previa.
                var saltar: Set<String> = []
                if parte.destino.path
                    == RutasJuego.saves(titleID: juegoID)?.path {
                    for hijo in try hijosPartida(parte.destino)
                    where excluirDeRaizAntigua(hijo) {
                        saltar.insert(hijo.lastPathComponent)
                    }
                }
                if try Self.revisarArbolPartida(
                        parte.destino, saltar: saltar).archivos > 0 {
                    hayDestinoConArchivos = true
                }
            }
            // Comprobar la fuente y los destinos ANTES de
            // crear la copia automática. Una importación
            // ilegible no debe añadir una copia cada vez
            // que se intenta restaurar. La previa se crea
            // si alguna parte que se sustituye tiene
            // archivos: también device/ sin main/, que
            // antes nunca la disparaba y quedaba bloqueado.
            if hayDestinoConArchivos {
                let resultado = hacerCopiaSeguridad(
                    usuario: usuario, origen: "Automática antes de restaurar")
                if let error = resultado.error {
                    aviso = "No se restauró: la copia previa de la viva "
                        + "falló. " + error
                    return
                }
                previa = resultado.copia
                guard previa != nil else {
                    aviso = "La partida actual no quedó respaldada. "
                        + "No se ha sustituido ningún archivo."
                    return
                }
            }
            // Escenificar cada parte junto a su destino (misma
            // carpeta, renombrado atómico) antes de tocar nada.
            var escenificadas: [(nueva: URL, destino: URL)] = []
            defer {
                for parte in escenificadas {
                    try? fm.removeItem(at: parte.nueva)
                }
            }
            for parte in partes {
                try fm.createDirectory(
                    at: parte.destino.deletingLastPathComponent(),
                    withIntermediateDirectories: true)
                let escena = parte.destino.deletingLastPathComponent()
                    .appendingPathComponent(
                        ".restaurar-\(UUID().uuidString)",
                        isDirectory: true)
                escenificadas.append((escena, parte.destino))
                try copiarCarpeta(parte.nueva, a: escena)
                // El UID fijo guarda en la raíz antigua. Sus carpetas
                // de importación y de otras cuentas no forman parte
                // de la copia que se restaura. Conservarlas al cambiar
                // la carpeta completa o abortar antes del intercambio.
                if parte.destino.path == RutasJuego.saves(titleID: juegoID)?.path,
                   esCarpeta(parte.destino) {
                    for hijo in try hijosPartida(parte.destino)
                    where excluirDeRaizAntigua(hijo) {
                        try fm.copyItem(at: hijo, to: escena.appendingPathComponent(
                            hijo.lastPathComponent))
                    }
                }
            }
            var apartadas: [(vieja: URL, destino: URL)] = []
            // Destinos donde lo nuevo entró de verdad: si
            // apartar la viva fallaba, su destino seguía
            // siendo la viva y la vuelta atrás anterior lo
            // borraba creyendo que era lo nuevo.
            var entraron: [URL] = []
            do {
                for parte in escenificadas {
                    if fm.fileExists(atPath: parte.destino.path) {
                        // Con su destino en el nombre: si
                        // la app muere aquí, la recuperación
                        // sabe de qué viva es sin adoptar
                        // la de otro usuario o juego.
                        let apartada = parte.destino
                            .deletingLastPathComponent()
                            .appendingPathComponent(
                                ".antes-"
                                    + parte.destino
                                        .lastPathComponent
                                    + "-\(UUID().uuidString)",
                                isDirectory: true)
                        try fm.moveItem(at: parte.destino, to: apartada)
                        apartadas.append((apartada, parte.destino))
                    }
                    try fm.moveItem(at: parte.nueva, to: parte.destino)
                    entraron.append(parte.destino)
                }
                // prepararSaves debe respetar lo restaurado incluso
                // antes del primer arranque: sin la marca mezclaría
                // los archivos ausentes de la raíz antigua con esta
                // partida. Si la marca falla, revertir el intercambio.
                let marca = URL(fileURLWithPath: destino.path + ".migracion-ok")
                if !fm.fileExists(atPath: marca.path) {
                    try Data().write(to: marca, options: .atomic)
                }
            } catch {
                // Vuelta atrás: fuera solo lo nuevo que entró
                // y de vuelta cada viva apartada.
                for destino in entraron {
                    try? fm.removeItem(at: destino)
                }
                for apartada in apartadas {
                    try? fm.moveItem(at: apartada.vieja,
                                     to: apartada.destino)
                }
                throw error
            }
            for apartada in apartadas {
                try? fm.removeItem(at: apartada.vieja)
            }
            if let i = tienda.superficie.copiasPartida
                .firstIndex(where: {
                    $0.id == copia.id
                        && $0.juegoID == copia.juegoID
                        && $0.usuarioID == copia.usuarioID
                }) {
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
    private func prepararContenido(fuente: URL, en temporal: URL,
                                    propia: Bool) throws {
        try FileManager.default.createDirectory(
            at: temporal, withIntermediateDirectories: true)
        if esCarpeta(fuente) {
            try copiarCarpeta(fuente, a: temporal)
            try desenvolver(temporal, propia: propia)
            return
        }
        if fuente.pathExtension.lowercased() == "zip" {
            // El lector carga el zip y descomprime en memoria:
            // por encima de esto, en LiveContainer la app muere
            // sin decir nada. Mejor rechazarlo con el motivo.
            let tamanoZip = (try? fuente.resourceValues(
                forKeys: [.fileSizeKey]))?.fileSize ?? Int.max
            guard tamanoZip <= 512 << 20 else {
                throw NSError(domain: "Partidas", code: 6, userInfo: [
                    NSLocalizedDescriptionKey:
                        "ese zip pesa más de 512 MiB y restaurarlo "
                        + "lo cargaría entero en memoria: impórtalo "
                        + "descomprimido como carpeta"])
            }
            // importadas/ se puede modificar desde Archivos después
            // de registrarla. Revalidar las dos tablas del zip aquí.
            guard (try? fuente.resourceValues(
                      forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  Self.zipConArchivos(fuente),
                  let datos = fuente.datosSiNoPasaDe(512 << 20) else {
                throw NSError(domain: "Partidas", code: 6, userInfo: [
                    NSLocalizedDescriptionKey:
                        "ese zip no se pudo leer o pesa más de "
                        + "512 MiB: impórtalo descomprimido como carpeta"])
            }
            // Total descomprimido según el directorio
            // central, antes de inflar nada en memoria.
            guard ModKits.totalDescomprimidoEnZip(
                    datos, maximo: 512 << 20,
                    maximoEntradas: 100_000) else {
                throw NSError(domain: "Partidas", code: 6, userInfo: [
                    NSLocalizedDescriptionKey:
                        "ese zip descomprime más de 512 MiB o no "
                        + "se puede comprobar: impórtalo "
                        + "descomprimido como carpeta"])
            }
            let entradas: [(nombre: String, datos: Data)]
            do {
                entradas = try ZipPnc.leer(
                    datos, maximoTotal: 512 << 20,
                    maximoEntradas: 100_000)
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
            // Espacio para lo descomprimido antes de escribir
            // la primera entrada: si no, el disco se llenaba
            // a mitad de restaurar.
            try comprobarEspacio(
                bytes: entradas.reduce(0) { $0 + $1.datos.count },
                en: temporal)
            var vistas: Set<String> = []
            var rutasArchivo: Set<UInt64> = []
            var rutasCarpeta: Set<UInt64> = []
            var archivos = 0
            var bytes = 0
            var bytesNombres = 0
            var carpetasCreadas: Set<String> = []
            for entrada in entradas {
                bytesNombres += entrada.nombre.utf8.count
                guard bytesNombres <= 32 << 20 else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae nombres que suman demasiado "
                            + "para una partida"])
                }
                let nombre = entrada.nombre
                let sinBarra = nombre.hasSuffix("/")
                    ? String(nombre.dropLast()) : nombre
                let partes = sinBarra.split(
                    separator: "/", omittingEmptySubsequences: false)
                    .map(String.init)
                guard nombre.utf8.count <= 1024,
                      partes.count <= 64,
                      partes.allSatisfy({ $0.utf8.count <= 255 }),
                      !sinBarra.isEmpty, !nombre.contains("\\"),
                      !nombre.hasPrefix("/"),
                      nombre.unicodeScalars.allSatisfy({
                          !CharacterSet.controlCharacters
                              .contains($0)
                      }),
                      !esLetraUnidad(nombre),
                      partes.allSatisfy({
                          !$0.isEmpty && $0 != "." && $0 != ".."
                      })
                else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae una ruta insegura o "
                            + "repetida: " + nombre])
                }
                let esDirectorio = nombre.hasSuffix("/")
                // «a» archivo y «a/b» no pueden convivir: al
                // escribir, uno pisaba o rompía al otro.
                // Clave una vez y ancestros por prefijo,
                // como al validar (r64).
                let claveRuta = ModKits.claveAPFS(sinBarra)
                guard vistas.insert(claveRuta).inserted else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae una ruta insegura o "
                            + "repetida: " + nombre])
                }
                let huellas = Self.huellasRutaClave(
                    partes.map { Substring($0) })
                // Con el conjunto de carpetas implícitas:
                // buscar un descendiente recorriendo todos
                // los archivos era cuadrático con 100k.
                guard !huellas.ancestros.contains(where: {
                          rutasArchivo.contains($0) }),
                      esDirectorio
                          || !rutasCarpeta.contains(
                              huellas.ruta)
                else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae una ruta que es archivo y "
                            + "carpeta a la vez: " + nombre])
                }
                rutasCarpeta.formUnion(huellas.ancestros)
                let salida = partes.reduce(temporal) {
                    $0.appendingPathComponent($1)
                }
                if esDirectorio {
                    // El manifiesto de una copia también enumera
                    // directorios vacíos. No descartarlos al extraer.
                    guard entrada.datos.isEmpty else {
                        throw NSError(domain: "Partidas", code: 1, userInfo: [
                            NSLocalizedDescriptionKey:
                                "el zip declara datos en una carpeta"])
                    }
                    rutasCarpeta.insert(huellas.ruta)
                    if carpetasCreadas.insert(
                        salida.path).inserted {
                        try FileManager.default
                            .createDirectory(
                                at: salida,
                                withIntermediateDirectories: true)
                    }
                    continue
                }
                rutasArchivo.insert(huellas.ruta)
                archivos += 1
                bytes += entrada.datos.count
                guard archivos <= 100_000, bytes <= 4 << 30 else {
                    throw NSError(domain: "Partidas", code: 1, userInfo: [
                        NSLocalizedDescriptionKey:
                            "el zip trae demasiados archivos o "
                            + "pesa demasiado para una partida"])
                }
                // Carpetas ya creadas en conjunto
                // (r95), como al escenificar:
                // createDirectory por archivo
                // recorría la cadena 100.000 veces.
                let carpetaSalida = salida
                    .deletingLastPathComponent()
                if carpetasCreadas.insert(
                    carpetaSalida.path).inserted {
                    try FileManager.default
                        .createDirectory(
                            at: carpetaSalida,
                            withIntermediateDirectories: true)
                }
                try entrada.datos.write(to: salida, options: .atomic)
            }
            guard archivos > 0 else {
                throw NSError(domain: "Partidas", code: 2, userInfo: [
                    NSLocalizedDescriptionKey: "ese zip está vacío"])
            }
            // Como la rama de carpeta: una copia propia en
            // zip sin main/ ya es la raíz viva y su única
            // subcarpeta no es un envoltorio.
            try desenvolver(temporal, propia: propia)
            return
        }
        // Archivo suelto regular de verdad: la copia guardada
        // en importadas/ (visible) sustituida por un FIFO
        // colgaba restaurar en copyItem para siempre.
        let valoresFuente = try? fuente.resourceValues(
            forKeys: [.isRegularFileKey, .fileSizeKey])
        guard valoresFuente?.isRegularFile == true else {
            throw NSError(domain: "Partidas", code: 11, userInfo: [
                NSLocalizedDescriptionKey:
                    "esa copia no es un archivo de partida: "
                    + "no se ha tocado la viva"])
        }
        // El tope de importar también aquí: la copia en
        // importadas/ (visible) sustituida por un sparse de
        // 100 GiB se materializaba entera al restaurar.
        let tamanoFuente = valoresFuente?.fileSize ?? Int.max
        guard tamanoFuente > 0, tamanoFuente <= 4 << 30 else {
            throw NSError(domain: "Partidas", code: 11, userInfo: [
                NSLocalizedDescriptionKey:
                    "esa copia está vacía o pasa de 4 GiB: no es una partida "
                    + "y no se ha tocado la viva"])
        }
        try comprobarEspacio(bytes: max(tamanoFuente, 0),
                             en: temporal, origen: fuente)
        try FileManager.default.copyItem(
            at: fuente,
            to: temporal.appendingPathComponent(fuente.lastPathComponent))
    }

    /// La copia del original contra su manifiesto
    /// (SaveStore.source/readManifest): cada archivo con su
    /// SHA-256 y tamaño y cada carpeta, por ruta relativa.
    /// Sin esto, una copia de Android dañada o truncada al
    /// copiarla se restauraba encima de la viva diciendo
    /// «restaurada», y el manifiesto se tiraba al
    /// desenvolver sin mirarlo. Una diferencia es copia
    /// dañada y no se restaura, como el original.
    /// Devuelve el layout del manifiesto (SaveStore:
    /// 1 = los archivos de la partida a secas, ≥2 =
    /// main/ y device/ dentro), que manda qué se
    /// restaura; sin fila layout es 1, como readManifest.
    private func verificarManifiesto(carpeta: URL,
                                     manifiesto: URL) throws -> Int {
        func danada(_ porque: String) -> NSError {
            NSError(domain: "Partidas", code: 14, userInfo: [
                NSLocalizedDescriptionKey:
                    "esa copia no casa con su manifiesto ("
                    + porque + "): está dañada y no se ha "
                    + "restaurado nada"])
        }
        guard let datos = manifiesto.datosSiNoPasaDe(32 << 20),
              let textoCrudo = String(data: datos, encoding: .utf8)
        else { throw danada("el manifiesto no se puede leer") }
        // Saltos contados sobre los bytes antes de partir:
        // 32 MiB de «x\n» son 16,7 millones de líneas que
        // lineasFisicas materializaba enteras (y el bucle
        // de filas las recorría sin que el tope de
        // entradas saltara, porque una fila desconocida se
        // salta), congelando o matando la app al restaurar
        // una copia artesanal. Una copia buena trae como
        // mucho 100.000 entradas más cabecera y filas de
        // metadatos; 200.000 deja margen a filas futuras.
        // CRLF cuenta un salto, como readAllLines.
        var saltos = 0
        var anterior: UInt8 = 0
        for byte in datos {
            if byte == 0x0D || (byte == 0x0A && anterior != 0x0D) {
                saltos += 1
                if saltos > 200_000 {
                    throw danada("demasiadas líneas en el manifiesto")
                }
            }
            anterior = byte
        }
        // BOM al copiarlo por Windows: la cabecera no
        // casaba y una copia buena se rechazaba dañada.
        let texto = textoCrudo.hasPrefix("\u{FEFF}")
            ? String(textoCrudo.dropFirst()) : textoCrudo
        // Líneas físicas como readAllLines del original:
        // CRLF y CR suelto cortan (split(separator: "\n")
        // no corta en CRLF, un solo Character, y un
        // manifiesto con saltos CR era una sola línea y
        // la copia buena se rechazaba dañada, r46). Sin
        // .newlines: U+2028 en una ruta no es un salto
        // para readAllLines tampoco.
        // En trozos (r92): copiar cada línea/campo
        // retenía una ruta de megas en el mapa antes
        // de juzgarla, y removeFirst desplazaba el
        // array de hasta 200.000 líneas.
        let lineas = ModKits.trozosFisicos(texto)
        guard lineas.first == "# nxnative save backup 1"
        else { throw danada("no es un manifiesto de copia") }
        // Ruta juzgada antes de insertarla: el bucle
        // posterior sobre quiere.keys ya no hace
        // falta. Con varios defectos puede salir
        // este aviso antes que otro posterior; la
        // copia se rechaza igual.
        func rutaJuzgada(_ ruta: Substring) throws
            -> String {
            guard ruta.utf8.count <= 1024 else {
                throw danada("una ruta imposible")
            }
            guard !ruta.hasPrefix("/"),
                  !ruta.contains("\\"),
                  ruta.split(separator: "/",
                             omittingEmptySubsequences: false)
                      .allSatisfy({
                          !$0.isEmpty && $0 != "."
                              && $0 != ".."
                      })
            else {
                throw danada("una ruta imposible: "
                    + textoSeguroAcotado(String(ruta),
                                         maximo: 128))
            }
            return String(ruta)
        }
        var layout = 1
        // ruta -> «d» o «f <sha> <bytes>», como sus entries.
        var quiere: [String: String] = [:]
        for linea in lineas.dropFirst()
        where !linea.isEmpty {
            // maxSplits: la fila buena trae como mucho 4
            // campos; sin él, una línea artesanal de
            // 32 MiB de tabuladores materializaba decenas
            // de millones de campos antes de que el
            // guard de c.count la rechazara (r66). Con
            // más campos c.count pasa de 4 y el veredicto
            // es el mismo (f/d/layout se juzgan igual).
            let c = linea.split(separator: "\t", maxSplits: 4,
                                omittingEmptySubsequences: false)
            if c[0] == "f" {
                guard c.count == 4, c[1].utf8.count == 64,
                      c[1].allSatisfy({ $0.isASCII && $0.isHexDigit }),
                      let bytes = Int(c[2]), bytes >= 0,
                      String(bytes) == c[2]
                else { throw danada("una fila de archivo imposible") }
                // Una ruta repetida con otra huella/tamaño
                // no la tapa la última fila: el manifiesto
                // se contradice y la copia está dañada.
                let ruta = try rutaJuzgada(c[3])
                guard quiere[ruta] == nil else {
                    throw danada("una ruta repetida en el manifiesto")
                }
                // Sin bajar a minúsculas: un SHA en
                // mayúsculas difiere del calculado, como
                // el diff del original (copia dañada).
                quiere[ruta] = "f \(c[1]) \(bytes)"
            } else if c[0] == "layout", c.count == 2 {
                // Integer.parseInt del original: una fila
                // layout mal formada no es una fila que se
                // salta, es un manifiesto que no vale.
                // Dígitos Unicode Nd incluidos, como
                // parseInt: con la regex ASCII un layout
                // con dígitos arábigos valía allí y la
                // copia salía dañada aquí (r53).
                guard let valor = ModKits.enteroJava(
                        c[1], bits: 32)
                else { throw danada("una fila layout imposible") }
                layout = Int(valor)
            } else if c[0] == "d" {
                guard c.count == 2 else {
                    throw danada("una fila de carpeta imposible")
                }
                let ruta = try rutaJuzgada(c[1])
                guard quiere[ruta] == nil else {
                    throw danada("una ruta repetida en el manifiesto")
                }
                quiere[ruta] = "d"
            }
            // layout/source/user/files/bytes y filas de una
            // versión posterior se saltan, como readManifest.
            guard quiere.count <= 100_000 else {
                throw danada("demasiadas entradas")
            }
        }
        var tiene: [String: String] = [:]
        var lecturaIncompleta = false
        guard let enumerador = FileManager.default.enumerator(
            at: carpeta, includingPropertiesForKeys: [
                .isSymbolicLinkKey, .isRegularFileKey,
                .isDirectoryKey, .fileSizeKey],
            errorHandler: { _, _ in
                lecturaIncompleta = true
                return false
            }) else {
            throw danada("no se pudo leer la carpeta de la copia")
        }
        var examinados = 0
        while let hijo = enumerador.nextObject() as? URL {
            examinados += 1
            guard examinados <= 100_000 else {
                throw danada("demasiados archivos")
            }
            let relativo = String(hijo.path.dropFirst(
                carpeta.path.hasSuffix("/")
                    ? carpeta.path.count
                    : carpeta.path.count + 1))
            let v = try? hijo.resourceValues(forKeys: [
                .isSymbolicLinkKey, .isRegularFileKey,
                .isDirectoryKey, .fileSizeKey])
            guard v?.isSymbolicLink != true else {
                throw danada("\(relativo) es un enlace")
            }
            if v?.isDirectory == true {
                tiene[relativo] = "d"
            } else if v?.isRegularFile == true {
                // En flujo: un archivo de partida puede
                // pesar cientos de MiB y cargarlo entero
                // solo para su huella era memoria regalada.
                guard let lector = ModKits.lectorRegular(
                    hijo) else {
                    throw danada("\(relativo) no se puede leer")
                }
                var huella = SHA256()
                var bytes = 0
                do {
                    while let trozo = try lector.read(
                        upToCount: 1 << 16), !trozo.isEmpty {
                        huella.update(data: trozo)
                        bytes += trozo.count
                    }
                } catch {
                    try? lector.close()
                    throw danada("\(relativo) no se puede leer")
                }
                try? lector.close()
                let sha = ModKits.hexMinusculas(
                    huella.finalize())
                tiene[relativo] = "f \(sha) \(bytes)"
            } else {
                throw danada(
                    "\(relativo) no es archivo ni carpeta")
            }
        }
        guard !lecturaIncompleta else {
            throw danada("no se pudo leer la copia completa")
        }
        for ruta in quiere.keys.sorted() {
            guard let valor = tiene[ruta] else {
                throw danada("falta \(ruta)")
            }
            guard valor == quiere[ruta] else {
                throw danada("\(ruta) difiere")
            }
        }
        // Sin segunda ordenación si no puede sobrar
        // (r92): quiere ya casó entero con tiene y
        // con el mismo número de entradas no queda
        // ninguna fuera; ordenar 100.000 claves dos
        // veces era trabajo regalado en cada copia
        // buena.
        if tiene.count != quiere.count {
            for ruta in tiene.keys.sorted()
            where quiere[ruta] == nil {
                throw danada("sobra \(ruta)")
            }
        }
        return layout
    }

    /// Deshace el envoltorio en `temporal` (ver arriba).
    private func desenvolver(_ temporal: URL, propia: Bool = false) throws {
        let fm = FileManager.default
        func subir(_ envoltorio: URL) throws {
            // Mover a un temporal hermano: subir en sitio
            // pisaría un archivo del mismo nombre de fuera.
            let paso = temporal.appendingPathComponent(
                ".subir-\(UUID().uuidString)", isDirectory: true)
            try fm.moveItem(at: envoltorio, to: paso)
            for hijo in try hijosPartida(temporal)
            where hijo.lastPathComponent != paso.lastPathComponent {
                try fm.removeItem(at: hijo)
            }
            for hijo in try hijosPartida(paso) {
                try fm.moveItem(
                    at: hijo,
                    to: temporal.appendingPathComponent(
                        hijo.lastPathComponent))
            }
            try fm.removeItem(at: paso)
        }
        let lista = try hijosPartida(temporal)
        // Verificar la copia de Android antes de las heurísticas de
        // emulador. Si la carpeta se llama como el title ID, subirla
        // antes eliminaba el manifiesto sin llegar a comprobarlo.
        let sufijo = ".manifest.tsv"
        // «.manifeſt.tsv» también: sin plegar, el
        // manifiesto no se veía y la copia se restauraba
        // SIN verificar (r55).
        let manifiestos = lista.filter {
            !esCarpeta($0)
                && ModKits.plegadoAPFS($0.lastPathComponent)
                    .hasSuffix(sufijo)
        }
        if !manifiestos.isEmpty {
            guard manifiestos.count == 1, let manifiesto = manifiestos.first else {
                throw NSError(domain: "Partidas", code: 14, userInfo: [
                    NSLocalizedDescriptionKey:
                        "hay varias copias con manifiesto: elige una sola"])
            }
            let nombre = String(manifiesto.lastPathComponent.dropLast(sufijo.count))
            // Sin distinguir caja ni forma Unicode, como
            // el sufijo y como APFS: carpeta «café» con la
            // é descompuesta + «café.manifest.tsv» con la
            // é compuesta se rechazaba por «falta la
            // carpeta» siendo el mismo par (r44). Dos que
            // solo difieran en caja o forma (zip de Linux)
            // son ambiguas: no se elige una.
            // Invariante una vez (r91), no por hija.
            let claveNombre = ModKits.claveAPFS(nombre)
            let candidatas = lista.filter {
                ModKits.claveAPFS($0.lastPathComponent)
                    == claveNombre
                    && esCarpeta($0)
            }
            guard candidatas.count == 1,
                  let carpeta = candidatas.first else {
                throw NSError(domain: "Partidas", code: 14, userInfo: [
                    NSLocalizedDescriptionKey: candidatas.isEmpty
                        ? "falta la carpeta que corresponde al manifiesto"
                        : "hay dos carpetas para el manifiesto "
                            + "que solo difieren en mayúsculas o "
                            + "forma Unicode: deja una sola"])
            }
            let layout = try verificarManifiesto(
                carpeta: carpeta, manifiesto: manifiesto)
            try subir(carpeta)
            // El layout manda, como SaveStore.source: con
            // ≥2 solo main/ y device/ son la partida (un
            // extra/ verificado en el manifiesto entraba
            // en la viva aquí y allí se queda fuera), y
            // con <2 los archivos son la raíz viva tal
            // cual (una única carpeta main/ no es el
            // layout: desenvolverla dejaba la partida un
            // nivel más arriba que en el original).
            if layout >= 2 {
                var hayParte = false
                for hijo in try hijosPartida(temporal) {
                    let bajo = hijo.lastPathComponent.lowercased()
                    if ["main", "device"].contains(bajo) {
                        guard esCarpeta(hijo) else {
                            throw NSError(
                                domain: "Partidas", code: 14,
                                userInfo: [
                                    NSLocalizedDescriptionKey:
                                        "esa copia trae «\(bajo)» "
                                        + "como archivo, no como "
                                        + "carpeta de partida: no "
                                        + "se ha restaurado nada"])
                        }
                        hayParte = true
                    } else {
                        try fm.removeItem(at: hijo)
                    }
                }
                guard hayParte else {
                    throw NSError(domain: "Partidas", code: 14,
                                  userInfo: [
                                    NSLocalizedDescriptionKey:
                                        "esa copia no trae main/ ni "
                                        + "device/: no se ha "
                                        + "restaurado nada"])
                }
            } else {
                // Envuelto en main/ para que restaurar lo
                // tome como la raíz viva que es.
                let paso = temporal.appendingPathComponent(
                    ".envolver-\(UUID().uuidString)",
                    isDirectory: true)
                try fm.createDirectory(
                    at: paso, withIntermediateDirectories: true)
                for hijo in try hijosPartida(temporal)
                where hijo.lastPathComponent != paso.lastPathComponent {
                    try fm.moveItem(
                        at: hijo,
                        to: paso.appendingPathComponent(
                            hijo.lastPathComponent))
                }
                try fm.moveItem(
                    at: paso,
                    to: temporal.appendingPathComponent(
                        "main", isDirectory: true))
            }
            return
        }
        // Las copias locales anteriores, sin main/, ya contenían
        // exactamente la raíz del juego. Tampoco en ellas se debe
        // quitar una carpeta única como si fuera de un emulador.
        if propia { return }
        // Árbol de emulador: carpeta de este title ID bajo
        // nand/user/save/000…/<usuario>/ (EmulatorSave).
        // ASCII: la carpeta ya lleva guarda ASCII (r52),
        // pero el título fabricado con uppercased() de un
        // juegoID con ligadura casaba con la carpeta real
        // «…FF» y restauraba la partida de otro juego
        // sobre la viva (r54).
        // Acotado (r91): se compara con carpetas
        // (≤255 bytes) y se interpola en avisos; un
        // juegoID guardado de megas se copiaba
        // entero y salía entero en el mensaje.
        let titulo: String? = juegoID.utf8.count <= 255
            ? mayusculasASCII(juegoID) : nil
        let tituloTexto = titulo
            ?? textoAcotado(juegoID, maximo: 64)
        // Por bytes y sin plegar de más (r93): dos
        // regex compiladas y un plegado APFS por
        // carpeta hija (la lista puede traer miles)
        // para nombres que casi nunca son camino;
        // el camino plegado más largo es «saves» y
        // el hex, 32: pasado eso no casa nada.
        func esTitulo(_ nombre: String) -> Bool {
            ModKits.esHexASCII(nombre, minimo: 16,
                               maximo: 16)
                && nombre != "0000000000000000"
        }
        func esCamino(_ nombre: String) -> Bool {
            if nombre == "0000000000000000" { return true }
            if ModKits.esHexASCII(nombre, minimo: 32,
                                  maximo: 32) {
                return true
            }
            guard nombre.utf8.count <= 32 else {
                return false
            }
            // «ſave»/«ſaves» del árbol de emulador (r55).
            let bajo = ModKits.plegadoAPFS(nombre)
            return bajo == "nand" || bajo == "user"
                || bajo == "save" || bajo == "saves"
        }
        var encontradas: [URL] = []
        var otrosJuegos = 0
        func buscar(_ hijos: [URL], _ profundidad: Int) throws {
            guard profundidad < 6 else { return }
            for hijo in hijos where esCarpeta(hijo) {
                // Solo ASCII antes de subir (r52):
                // uppercased() expande «\u{FB00}» a «FF»
                // y una carpeta con ligadura contaba
                // como la partida de este juego (se
                // restauraba sobre la viva) donde el
                // original la ve otra carpeta.
                if hijo.lastPathComponent.utf8.allSatisfy({
                       $0 < 0x80
                   }),
                   hijo.lastPathComponent.uppercased()
                       == titulo {
                    if tieneArchivos(hijo) { encontradas.append(hijo) }
                } else if esTitulo(hijo.lastPathComponent) {
                    otrosJuegos += 1
                } else if esCamino(hijo.lastPathComponent) {
                    try buscar(hijosPartida(hijo), profundidad + 1)
                }
            }
        }
        // <titleID>/ + <titleID>_device/ es la pareja de Android.
        // Subir solo la primera como partida del emulador descartaba
        // los datos de dispositivo antes de reconocer la pareja.
        // ASCII antes de subir, como en buscar: la
        // pareja con ligadura «\u{FB00}» no es la
        // pareja <title ID>/<title ID>_device.
        let parejaTitulo = lista.count == 2 && lista.allSatisfy({ esCarpeta($0) })
            && lista.allSatisfy({
                $0.lastPathComponent.utf8.allSatisfy {
                    $0 < 0x80
                }
            })
            && titulo.map {
                Set(lista.map {
                    $0.lastPathComponent.uppercased()
                }) == Set([$0, $0 + "_DEVICE"])
            } == true
        if !parejaTitulo { try buscar(lista, 0) }
        // La de dispositivo del emulador (usuario todo ceros)
        // no es la de un usuario: fuera de las candidatas
        // (EmulatorSave no la ofrece).
        let candidatas = encontradas.filter {
            $0.deletingLastPathComponent().lastPathComponent
                != String(repeating: "0", count: 32)
        }
        // Con más de una candidata no se elige la tocada
        // más recientemente en silencio (el original las
        // ofrece en una lista): de varios usuarios sería
        // restaurar la de otra persona, y del mismo
        // usuario —save/ y saves/, o <TITLE> y <title>—
        // la fecha es la de copia/extracción, no la de
        // juego, y la otra se perdía diciendo solo
        // «restaurada». Que elija la carpeta <title ID>.
        let usuariosEmulador = Set(candidatas.map {
            $0.deletingLastPathComponent().lastPathComponent
                .lowercased()
        })
        if candidatas.count > 1 {
            throw NSError(domain: "Partidas", code: 13, userInfo: [
                NSLocalizedDescriptionKey:
                    usuariosEmulador.count > 1
                    ? "esa carpeta trae la partida de "
                        + "\(usuariosEmulador.count) usuarios del "
                        + "emulador y no se elige una por ti: elige "
                        + "la carpeta \(tituloTexto) del usuario que "
                        + "jugó en el emulador"
                    : "esa carpeta trae \(candidatas.count) copias "
                        + "de la partida de este juego del mismo "
                        + "usuario del emulador y no se elige una "
                        + "por ti: elige la carpeta \(tituloTexto) que "
                        + "quieres restaurar"])
        }
        if let primera = candidatas.first {
            try subir(primera)
            return
        }
        if !encontradas.isEmpty, candidatas.isEmpty {
            throw NSError(domain: "Partidas", code: 5, userInfo: [
                NSLocalizedDescriptionKey:
                    "esa carpeta solo trae la partida de "
                    + "dispositivo del emulador (usuario todo "
                    + "ceros), no la de un usuario: elige la "
                    + "carpeta \(tituloTexto) de tu usuario"])
        }
        if encontradas.isEmpty, otrosJuegos > 0,
           lista.allSatisfy({ esCarpeta($0) }) {
            throw NSError(domain: "Partidas", code: 4, userInfo: [
                NSLocalizedDescriptionKey:
                    "esa carpeta trae partidas de otros juegos "
                    + "y ninguna de este (\(tituloTexto)): elige la "
                    + "carpeta llamada \(tituloTexto) del usuario que "
                    + "jugó en el emulador"])
        }
        // main/ (+device/) ya es el layout de copia: se queda.
        if lista.contains(where: {
            $0.lastPathComponent.lowercased() == "main" && esCarpeta($0)
        }), lista.allSatisfy({
            ["main", "device"].contains($0.lastPathComponent.lowercased())
                && esCarpeta($0)
        }) {
            return
        }
        // Otra disposición de Android: carpeta y hermana <nombre>_device.
        let carpetas = lista.filter { esCarpeta($0) }
        // Sin distinguir mayúsculas ni forma Unicode:
        // «Partida» + «partida_DEVICE» es el mismo par en
        // este sistema de archivos, y «café» compuesta +
        // «café_device» descompuesta también (r44);
        // tratarlo como partida normal metía las dos
        // carpetas dentro de la viva.
        if lista.count == 2, carpetas.count == 2,
           let base = carpetas.first(where: { candidata in
               !ModKits.plegadoAPFS(
                   candidata.lastPathComponent)
                   .hasSuffix("_device")
                   && carpetas.contains {
                       ModKits.claveAPFS(
                           $0.lastPathComponent)
                           == ModKits.claveAPFS(
                               candidata.lastPathComponent)
                               + "_device"
                   }
           }),
           let dispositivo = carpetas.first(where: {
               ModKits.claveAPFS($0.lastPathComponent)
                   == ModKits.claveAPFS(
                       base.lastPathComponent)
                       + "_device"
           }) {
            // A layout main/ + device/, que es lo que
            // restaurar sabe repartir.
            let pasoMain = temporal.appendingPathComponent(
                ".main-\(UUID().uuidString)", isDirectory: true)
            let pasoDevice = temporal.appendingPathComponent(
                ".device-\(UUID().uuidString)", isDirectory: true)
            try fm.moveItem(at: base, to: pasoMain)
            try fm.moveItem(at: dispositivo, to: pasoDevice)
            try fm.moveItem(at: pasoMain, to: temporal
                .appendingPathComponent("main", isDirectory: true))
            try fm.moveItem(at: pasoDevice, to: temporal
                .appendingPathComponent("device", isDirectory: true))
            return
        }
        // save/ de un paquete de sincronización: solo si es
        // la única carpeta. Con otras carpetas al lado es
        // una partida que trae una subcarpeta save/, y
        // subirla borraba las demás de la copia restaurada.
        if let save = lista.first(where: {
            ModKits.plegadoAPFS($0.lastPathComponent)
                == "save" && esCarpeta($0)
        }), carpetas.count == 1 {
            try subir(save)
        } else if lista.count == 1, esCarpeta(lista[0]) {
            try subir(lista[0])
        }
    }

    /// Copia real a la carpeta de importadas del otro usuario y su
    /// registro; sin archivo no hay registro fingido.
    private func copiar(_ copia: CopiaPartida, a otro: Usuario) {
        // El destino puede haber desaparecido desde que
        // se pintó el menú (segunda ventana): copiarle
        // dejaba archivo y registro de un usuario que no
        // existe, invisibles en toda lista.
        guard tienda.superficie.usuarios
            .contains(where: { $0.id == otro.id }) else {
            aviso = "\(otro.nombre) ya no existe: no se ha "
                + "copiado nada."
            return
        }
        guard tienda.superficie.copiasPartida.count < 10_000 else {
            aviso = "Ya hay 10.000 copias guardadas, el tope del "
                + "estado: borra alguna antes de copiar."
            return
        }
        guard let fuente = localizar(copia) else {
            aviso = "No se encuentra el archivo de «\(copia.nombre)»: "
                + "no se ha copiado nada a \(otro.nombre)."
            return
        }
        guard !Self.esEnlace(fuente) else {
            aviso = "«\(copia.nombre)» en importadas/ es un "
                + "enlace simbólico, no la copia: no se ha "
                + "copiado nada a \(otro.nombre)."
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
            barrerHuerfanos(
                en: carpeta, prefijo: ".parcial-",
                proteger: nombresRegistrados(
                    usuarioID: otro.id))
            let (destino, bytesCopia) = try copiarAtomico(
                fuente, en: carpeta,
                nombre: fuente.lastPathComponent)
            var nueva = copia
            nueva.id = UUID().uuidString
            nueva.usuarioID = otro.id
            nueva.fecha = Date()
            // Una propia conserva su marca: sin ella, al
            // restaurarla para el otro usuario se trataba
            // como importada y desenvolver() subía su
            // única subcarpeta si era antigua sin main/.
            // Una importada sigue sin marca y se desenvuelve.
            nueva.origen = copia.origen == "Copia de seguridad"
                || copia.origen == "Automática antes de restaurar"
                || copia.origen
                    == "Copiada de otro usuario (copia de seguridad)"
                ? "Copiada de otro usuario (copia de seguridad)"
                : "Copiada de otro usuario"
            nueva.nombreArchivo = destino.lastPathComponent
            nueva.bookmark = tienda.bookmark(de: destino)
            nueva.tamanoBytes = bytesCopia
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
        // Marcador refrescado si el guardado caducó al
        // resolver (archivo movido, app actualizada):
        // sin guardarlo, un día deja de resolver y el mod
        // hay que borrarlo y reañadirlo perdiendo orden.
        var bookmarkNuevo: Data?
    }

    /// Si sincronizar antes de jugar falló de verdad (no una
    /// limitación declarada ni una línea manual del jugador),
    /// el motivo para no arrancar fingiendo que mods/trucos
    /// van como están en pantalla. nil = se puede jugar.
    static func motivoNoAplicado(_ textos: [String]) -> String? {
        // Marcadores anclados a donde los ponen los
        // estados reales (principio, o la parte de fallos
        // tras «. »): buscarlos en cualquier sitio hacía
        // que una nota de un mod llamado «Sin carpeta de
        // datos» o «No aplicado: prueba» bloqueara el
        // arranque sin fallo alguno (r72).
        let fallos = textos.filter {
            $0.hasPrefix("No aplicado:")
                || $0.contains(". No aplicado:")
                || $0.hasPrefix("Sin carpeta de datos")
                || $0.hasPrefix("No se pudieron escribir")
        }
        guard !fallos.isEmpty else { return nil }
        return "No se ha arrancado: " + fallos.joined(separator: " ")
            + " Apaga ese mod o truco, o arréglalo, y vuelve a jugar."
    }

    /// Línea manual de una clave fuera del entorno extra,
    /// en el orden del arranque (CatalogoInterruptores
    /// .fusionando): interruptores fijados y env.txt van
    /// ANTES del entorno extra —nuestra línea los pisaba en
    /// silencio— y env-<title ID>.txt va DESPUÉS —pisaba
    /// la nuestra y el estado decía «emitido»—. Solo se
    /// miraba el entorno extra, así que un manual en
    /// cualquiera de los otros tres sitios mandaba o era
    /// pisado sin decirlo, y la huella Local contaba lo
    /// escenificado que no corría. Devuelve la última
    /// fuente que la fija, o nil si ninguna.
    // Pares clave=valor de cada env, cacheados por fecha
    // y tamaño: la huella Local pide tres claves en cada
    // render y sincronizar mods/trucos/companion otra
    // cada una, y cada petición releía y partía env.txt
    // y env-<title ID>.txt enteros (hasta 1 MiB cada
    // uno): teclear el nombre en Local era releer
    // megabytes por tecla. Un env con más de 8192 claves
    // distintas no se cachea (se parsea esa vez, como
    // antes), para no guardar un diccionario sin tope.
    private static let cerrojoEnvManual = NSLock()
    private static var cacheEnvManual:
        [String: (sello: String, pares: [String: String])] = [:]

    /// Valor de una línea env ya limpia si es de `clave`:
    /// «CLAVE =valor» vale al arrancar (el original recorta
    /// la clave; Interruptores.lineasManuales lo reescribe),
    /// pero aquí solo se reconocía «CLAVE=» pegado: el
    /// manual con espacio no se veía, nuestra línea se
    /// emitía después y lo pisaba en silencio diciendo
    /// «aplicado», y la huella Local contaba lo
    /// escenificado que no corre. El valor va tal cual
    /// tras el «=», como al arrancar; un comentario
    /// «#CLAVE=…» no casa (la clave lleva la almohadilla).
    static func valorEnv<S: StringProtocol>(
        _ limpia: S, clave: String) -> String? {
        // Con NUL no manda: lineasManuales tira la línea
        // entera al arrancar, y aquí contaba como manual
        // —nuestra línea no se emitía y la huella Local
        // contaba lo escenificado que no corre (r44-ui,
        // r45). El BOM tampoco se quita en los llamadores:
        // la clave «\u{FEFF}DM_…» no pasa claveDeJugador
        // al arrancar (ni en el envLines del original,
        // cuyo trim no quita el BOM), así que un manual
        // con BOM no manda y no debe verse como manual.
        // Rechazo rápido (r90): se escaneaba la línea
        // entera buscando el NUL y el primer «=» y se
        // copiaba la clave para recortarla, tres veces
        // por línea en la huella (variante/límite/
        // aspecto) y otra por cada manual, en cada
        // render antes de la caché: un entorno extra
        // guardado de megas en una línea se recorría
        // una docena de veces por tecla. Si la clave
        // recortada es esta (sin recortables, «=» ni
        // NUL, como todas las DM_…), la línea es
        // relleno Java + clave + relleno Java + «=» +
        // valor, y basta mirar eso; el NUL solo hay
        // que buscarlo si la forma casa, porque sin
        // casar el veredicto es nil con o sin NUL.
        // Recorte Java también en la clave (r70): con
        // .whitespaces, «CLAVE\u{A0}=…» contaba como
        // manual sin correr y «CLAVE\u{1}=…» corría
        // sin contar, al revés que lineasManuales.
        guard !clave.isEmpty,
              clave.unicodeScalars.allSatisfy({
                  $0.value > 0x20 && $0 != "="
              })
        else { return nil }
        // Por escalares, no grafemas: un relleno con
        // marca combinante detrás («\u{1}\u{301}DM_…»)
        // no es la clave al recortar por escalares y
        // dropFirst() se llevaba el grafema entero.
        let escalares = limpia.unicodeScalars
        var i = escalares.startIndex
        while i < escalares.endIndex,
              escalares[i].value <= 0x20 {
            i = escalares.index(after: i)
        }
        for escalar in clave.unicodeScalars {
            guard i < escalares.endIndex,
                  escalares[i] == escalar
            else { return nil }
            i = escalares.index(after: i)
        }
        while i < escalares.endIndex,
              escalares[i].value <= 0x20 {
            i = escalares.index(after: i)
        }
        guard i < escalares.endIndex,
              escalares[i] == "=",
              !limpia.utf8.contains(0)
        else { return nil }
        return String(limpia[escalares.index(after: i)...])
    }

    private static func paresEnvManual(
        _ nombre: String) -> [String: String] {
        guard let documentos = FileManager.default.urls(
                for: .documentDirectory,
                in: .userDomainMask).first else { return [:] }
        let carpeta = documentos
            .appendingPathComponent("Peanuts", isDirectory: true)
        let url = carpeta.appendingPathComponent(nombre)
        // Enlazados no cuentan: lineasArchivoEnv los
        // rechaza al arrancar, y aquí un env.txt enlace
        // a otra carpeta contaba como manual que manda
        // —nuestra línea no se emitía y corría lo de
        // antes (r45).
        guard !PartidasJuegoView.esEnlace(carpeta),
              !PartidasJuegoView.esEnlace(url)
        else { return [:] }
        let valores = try? url.resourceValues(forKeys: [
            .fileSizeKey, .contentModificationDateKey,
            .creationDateKey])
        // Creación en el sello (r83): restaurar env.txt
        // conservando tamaño/mtime servía los pares
        // anteriores y el manual nuevo no se veía.
        let sello = "\(valores?.fileSize ?? -1)\u{1}"
            + "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
            + "\u{1}\((valores?.creationDate?.timeIntervalSince1970) ?? 0)"
        cerrojoEnvManual.lock()
        if let guardado = cacheEnvManual[nombre],
           guardado.sello == sello {
            cerrojoEnvManual.unlock()
            return guardado.pares
        }
        cerrojoEnvManual.unlock()
        var pares: [String: String] = [:]
        var cacheable = true
        if let datos = url.datosSiNoPasaDe(1 << 20) {
            // Con reemplazo U+FFFD, como el envLines del
            // original y el arranque tras r52-ui: un byte
            // Latin-1 en un comentario tiraba aquí el
            // archivo entero y el manual que sí corre no
            // se veía (nuestra línea lo pisaba diciendo
            // «aplicado» y la huella contaba lo
            // escenificado). Sin quitar el BOM y tirando
            // la línea con
            // NUL, como lineasManuales al arrancar: con
            // el BOM quitado aquí, un manual de la
            // primera línea se detectaba pero no mandaba
            // (nuestra línea no se emitía y corría lo de
            // antes), y con NUL se detectaba y la línea
            // se tiraba al fusionar (r44-ui, r45). El
            // original tampoco honra el BOM: su envLines
            // recorta con trim(), que no lo quita.
            let texto = ModKits.textoJavaUTF8(datos)
            // Trozos sin copiar (r95): cada línea
            // se copiaba a String y el recorte la
            // copiaba otra vez, por render antes
            // de la caché de pares.
            for linea in ModKits.trozosEnvSinVacias(texto) {
                // trim() de Java, como lineasManuales
                // (r70): .whitespaces veía un manual
                // con NBSP delante que no corre y no
                // veía uno con U+0001 que sí.
                let limpia = ModKits.recortarJavaTrozo(linea)
                guard !limpia.utf8.contains(0),
                      let igual = limpia.firstIndex(of: "=")
                else { continue }
                // «CLAVE =valor» también en el archivo:
                // sin recortar, el espacio final tumbaba
                // la clave y el manual de env.txt era
                // invisible aquí aunque mandaba al
                // arrancar (ver valorEnv).
                let claveLinea = ModKits.recortarJavaTrozo(
                    limpia[..<igual])
                // Solo ASCII, como claveDeJugador al
                // arrancar: una clave con letras Unicode
                // entraba en el diccionario/caché del
                // detector y nunca manda al fusionar
                // (r53, gemelo del env-<id> Unicode).
                guard claveLinea.utf8.count <= 64,
                      claveLinea.allSatisfy({
                          $0.isASCII && ($0.isLetter
                              || $0.isNumber || $0 == "_")
                      }) else { continue }
                let clave = String(claveLinea)
                if pares[clave] == nil, pares.count >= 8192 {
                    // No se cachea, pero la clave cuenta
                    // esta vez: saltarla hacía invisible un
                    // manual DM_… escrito tras 8192 claves
                    // distintas y nuestra línea lo pisaba.
                    // El archivo va acotado a 1 MiB, así que
                    // el diccionario de esta pasada también.
                    cacheable = false
                }
                // La última línea de cada clave manda,
                // como al recorrerlas en orden.
                pares[clave] = String(
                    limpia[limpia.index(after: igual)...])
            }
        }
        if cacheable {
            cerrojoEnvManual.lock()
            if cacheEnvManual.count > 8 {
                cacheEnvManual.removeAll()
            }
            cacheEnvManual[nombre] = (sello, pares)
            cerrojoEnvManual.unlock()
        }
        return pares
    }

    static func manualFueraDelEntornoExtra(
        clave: String, tienda: Tienda, juegoID: String
    ) -> (fuente: String, valor: String)? {
        var encontrado: (fuente: String, valor: String)?
        if let ajustes = tienda.ajustesDeJuego(id: juegoID)?
            .wrappedValue,
           // Como envTxt al arrancar (gemelo de la huella
           // r58): el fijado del juego con NUL se tira y
           // gana el global, el valor va acotado a 4096
           // bytes y con los saltos aplanados. Crudo, un
           // DM_CHEATS/overlay con NUL contaba como
           // manual que manda sin correr (nuestra línea
           // no se emitía) y uno con saltos hasheaba en
           // la huella distinto de lo que arranca.
           let fijado = [ajustes.interruptores[clave],
                         tienda.ajustes
                             .interruptoresGlobales[clave]]
               .compactMap { $0 }
               .first { !$0.utf8.contains(0) } {
            encontrado = ("interruptores",
                          textoAcotado(fijado, maximo: 4096)
                              .components(
                                  separatedBy: .newlines)
                              .joined(separator: " "))
        }
        if let valor = paresEnvManual("env.txt")[clave] {
            encontrado = ("env.txt", valor)
        }
        if !juegoID.isEmpty,
           // También SINID-… (con guion), como al
           // arrancar (fusionando): sin él, un manual
           // DM_… en env-SINID-….txt mandaba al
           // arrancar pero aquí no se veía, nuestra
           // línea se emitía diciendo «aplicado» y la
           // huella Local contaba lo escenificado.
           // Solo ASCII, como al arrancar (fusionando):
           // con un id guardado con letras Unicode
           // («SINID-é») el arranque no lee ese
           // env-<id>.txt y aquí contaba como manual
           // que manda, suprimiendo nuestra línea por
           // un archivo que no corre (r53).
           // Longitud de componente primero (r91):
           // allSatisfy recorría entero un juegoID
           // guardado de megas en cada detector, y
           // «env-<id>.txt» no cabe en disco con
           // más de 247 bytes de id.
           juegoID.utf8.count <= 247,
           juegoID.allSatisfy({
               $0.isASCII && ($0.isLetter || $0.isNumber
                   || $0 == "-" || $0 == "_")
           }) {
            let nombre = "env-\(juegoID).txt"
            if let valor = paresEnvManual(nombre)[clave] {
                encontrado = (nombre, valor)
            }
        }
        return encontrado
    }

    /// Escenifica los mods activados en su orden y emite el
    /// overlay en el entorno extra. Devuelve el estado veraz
    /// para la pantalla (qué se aplicará al arrancar y qué no).
    static func sincronizarMods(tienda: Tienda, juegoID: String) -> String {
        // El juegoID nombra la carpeta de staging y la
        // limpieza de abajo borra lo que no sea un mod vivo:
        // un ID guardado con «../» borraba hijos de otra
        // carpeta (saves/, packs/).
        // Ni «:» tampoco: el overlay separa carpetas con
        // «:» y un ID con dos puntos partía la ruta en dos
        // carpetas, una de ellas relativa.
        guard PartidasJuegoView.componenteSeguro(juegoID),
              !juegoID.contains(":") else {
            return "El identificador de este juego no es válido: "
                + "los mods no se escenifican."
        }
        // Con este juego en marcha no se reescenifica: el
        // overlay lee los archivos por ruta durante toda la
        // partida y el cambio de carpeta (apartar la vieja,
        // meter la nueva, limpiar la de mods borrados) le
        // cambiaba o le quitaba archivos a mitad, aunque la
        // nota dijera «desde el próximo arranque». El
        // interruptor queda guardado y al jugar tras
        // reabrir la app se escenifica antes de arrancar.
        guard ArranqueJuego.juegoEnMarchaID != juegoID else {
            return "El juego está en marcha: los mods no se "
                + "reescenifican bajo el motor; el cambio queda "
                + "guardado y se aplica al jugar tras reabrir "
                + "Peanuts."
        }
        guard let base = RutasJuego.base else {
            return "Sin carpeta de datos: los mods no se pueden "
                + "escenificar para el motor."
        }
        let fm = FileManager.default
        let raiz = base.appendingPathComponent(
            "root/mods-stage/\(juegoID)", isDirectory: true)
        // La raíz de escenificado como enlace: la limpieza
        // de abajo borra hijos de esa carpeta y escenificar
        // escribe en ella; apuntando a saves/ borraba y
        // pisaba la partida viva.
        guard !PartidasJuegoView.esEnlace(raiz),
              !PartidasJuegoView.esEnlace(
                  base.appendingPathComponent(
                      "root/mods-stage", isDirectory: true)),
              !PartidasJuegoView.esEnlace(
                  base.appendingPathComponent(
                      "root", isDirectory: true))
        else {
            return "No aplicado: la carpeta de escenificado de "
                + "mods es un enlace simbólico; quítalo de "
                + "Application Support y vuelve a intentarlo."
        }
        // Un id repetido en datos viejos escenificaba el
        // mismo mod dos veces en el overlay.
        // Por caja/forma Unicode también: dos id que solo
        // difieren así caen en la misma carpeta de staging
        // en APFS y el segundo pisaba al primero, con el
        // overlay nombrando dos veces la misma carpeta.
        func claveIDMod(_ id: String) -> String {
            // «caſa»/«casa» comparten carpeta de staging
            // en APFS igual que por caja/forma (r55).
            // Resumida (r91): un id guardado de megas
            // se plegaba dos veces por mod (activados
            // y vivos) y quedaba retenido en ambos
            // conjuntos en cada sincronización.
            ModKits.claveAPFSResumida(id)
        }
        // Una pasada (r94): filter de todos, filter
        // de activados y map de vivos copiaban los
        // hasta 10.000 mods tres veces y calculaban
        // la clave dos veces por activado.
        var idsActivados: Set<String> = []
        var activados: [ModJuego] = []
        var idsVivos: Set<String> = []
        for mod in tienda.superficie.mods
        where mod.juegoID == juegoID {
            let clave = claveIDMod(mod.id)
            idsVivos.insert(clave)
            if mod.activado,
               idsActivados.insert(clave).inserted {
                activados.append(mod)
            }
        }
        // Lo escenificado de mods ya borrados no se queda en
        // disco. Enumeración superficial acotada:
        // contentsOfDirectory asignaba todos los hijos.
        let enumeradorRaiz = fm.enumerator(
            at: raiz, includingPropertiesForKeys: nil)
        var examinadosRaiz = 0
        while let hijo = enumeradorRaiz?.nextObject() as? URL {
            enumeradorRaiz?.skipDescendants()
            examinadosRaiz += 1
            if examinadosRaiz > 100_000 { break }
            if !idsVivos.contains(claveIDMod(hijo.lastPathComponent)) {
                // Un apartado de un cambio interrumpido
                // (.viejo-<id>-<uuid>) con su destino ausente
                // es el staging bueno: vuelve a su sitio en
                // vez de borrarse en esta limpieza.
                let nombreHijo = hijo.lastPathComponent
                if ModKits.plegadoAPFS(nombreHijo)
                       .hasPrefix(".viejo-"),
                   nombreHijo.count > 7 + 37 {
                    let idApartado = String(
                        nombreHijo.dropFirst(7).dropLast(37))
                    let destinoApartado = raiz
                        .appendingPathComponent(
                            idApartado, isDirectory: true)
                    // Destino enlace (roto o a algo que
                    // existe): el apartado bueno no se
                    // borra por no poder volver; antes el
                    // moveItem fallaba sobre el enlace y
                    // se caía al removeItem de abajo, y
                    // escenificar rechazaba el enlace ya
                    // sin staging que recuperar (r62).
                    // Igual si el destino está ausente y
                    // el movimiento falla: se conserva.
                    if idsVivos.contains(claveIDMod(idApartado)),
                       !PartidasJuegoView.esEnlace(hijo),
                       PartidasJuegoView.esEnlace(
                           destinoApartado)
                           || !fm.fileExists(
                               atPath: destinoApartado.path) {
                        if !PartidasJuegoView.esEnlace(
                               destinoApartado) {
                            try? fm.moveItem(
                                at: hijo, to: destinoApartado)
                        }
                        continue
                    }
                }
                try? fm.removeItem(at: hijo)
            }
        }
        // Tope de activados procesados: escenificar miles
        // en el hilo principal al abrir/tocar/jugar colgaba
        // la app, y el overlay resultante inflaba el
        // entorno. Pasado el tope no se finge aplicado.
        let activadosProcesados = Array(activados.prefix(256))
        let activadosFuera = activados.count
            - activadosProcesados.count
        var romfsDirs: [String] = []
        var sdDirs: [String] = []
        var exefsDirs: [String] = []
        var fallos: [String] = []
        var notas: [String] = []
        // Una vez para todos: la puerta de contenido de
        // cada mod juzga contra los mismos builds.
        let builds = buildsYModulosDelPack(
            tienda: tienda, juegoID: juegoID)
        let buildsModulos = builds.modulos
        let buildPrincipal = builds.builds.first
        for mod in activadosProcesados {
            do {
                let hecho = try escenificar(
                    mod, juegoID: juegoID, en: raiz,
                    buildsModulos: buildsModulos,
                    buildPrincipal: buildPrincipal)
                if let nuevo = hecho.bookmarkNuevo,
                   let i = tienda.superficie.mods.firstIndex(
                       where: {
                           $0.id == mod.id
                               && $0.juegoID == juegoID
                       }) {
                    tienda.superficie.mods[i].bookmark = nuevo
                }
                if let romfs = hecho.romfs { romfsDirs.append(romfs.path) }
                if let sd = hecho.sd { sdDirs.append(sd.path) }
                if let exefs = hecho.exefs { exefsDirs.append(exefs.path) }
                if hecho.codigoBinario {
                    notas.append("«\(mod.nombre)» trae código "
                        + "(exefs o plugin .nro/skyline): no entra "
                        + "en el arranque normal, necesita "
                        + "construcción con mods.")
                }
                if mod.kitPort != nil {
                    // La receta del kit se analiza y se
                    // guarda, pero aplicarla (editar los
                    // archivos del juego como ModPort.plan/
                    // gamefiles del original) aún no está
                    // implementado en iOS: se escenifica el
                    // mod tal cual y decir «se convierte»
                    // fingía la conversión.
                    notas.append("«\(mod.nombre)» tiene kit de "
                        + "mods, pero su receta aún no se "
                        + "aplica en iOS: se escenifica sin "
                        + "convertir, como viene.")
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
                marcarNoAplicado(mod, en: raiz)
                fallos.append("«\(mod.nombre)»: \(fallo.texto)")
            } catch {
                marcarNoAplicado(mod, en: raiz)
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
            partes.append("Tu \(clave) manual (entorno extra, "
                          + "interruptores o archivo env) manda "
                          + "y no se ha pisado.")
        }
        if sinDondeEmitir {
            partes.append("Mods escenificados, pero este juego no "
                          + "está en la biblioteca y no hay entorno "
                          + "extra donde emitir el overlay: aún no "
                          + "se aplican.")
        }
        // Resumen acotado: miles de notas/fallos se unían
        // enteros en el texto de estado de cada render.
        partes += notas.prefix(20)
        if notas.count > 20 {
            partes.append("Y \(notas.count - 20) nota(s) más "
                          + "de mods.")
        }
        if activadosFuera > 0 {
            fallos.append("\(activadosFuera) mod(s) activado(s) "
                          + "pasan del tope de 256 procesados")
        }
        if !fallos.isEmpty {
            var resumen = fallos.prefix(20)
                .joined(separator: "; ")
            if fallos.count > 20 {
                resumen += "; y \(fallos.count - 20) fallo(s) más"
            }
            partes.append("No aplicado: " + resumen + ".")
        }
        return partes.joined(separator: " ")
    }

    private struct FalloMod: Error { let texto: String }

    /// Marca en el staging de un mod que la última
    /// sincronización no lo aplicó (la puerta de
    /// contenido lo rechazó, su marcador ya no resuelve,
    /// no cabía…): su staging anterior se queda en disco
    /// —puede ser la única copia— pero ya no va en el
    /// overlay emitido, y la huella Local lo seguía
    /// contando como si corriera, así que una sala se
    /// veía incompatible por un mod que ni arranca (o
    /// compatible con quien sí lo trae aplicado). La
    /// marca se va al escenificar bien: el cambio de
    /// carpeta la deja fuera y el acierto de caché la
    /// borra. Sin escribir a través de enlaces.
    static let marcaNoAplicado = ".peanuts-no-aplicado"

    private static func marcarNoAplicado(_ mod: ModJuego,
                                         en raiz: URL) {
        guard PartidasJuegoView.componenteSeguro(mod.id),
              mod.id.utf8.count <= 200,
              !mod.id.contains(":"),
              !PartidasJuegoView.esEnlace(raiz)
        else { return }
        let destino = raiz.appendingPathComponent(
            mod.id, isDirectory: true)
        guard !PartidasJuegoView.esEnlace(destino) else { return }
        try? FileManager.default.createDirectory(
            at: destino, withIntermediateDirectories: true)
        guard !PartidasJuegoView.esEnlace(destino) else { return }
        try? Data().write(
            to: destino.appendingPathComponent(marcaNoAplicado),
            options: .atomic)
    }

    /// Copia lo aplicable de un mod a su carpeta escenificada.
    /// Con la firma (archivo, tamaño, fecha, disposición) ya
    /// escenificada no se vuelve a copiar: tocar el interruptor
    /// o el orden solo cambia la línea del overlay.
    private static func escenificar(
        _ mod: ModJuego, juegoID: String, en raiz: URL,
        buildsModulos: [String],
        buildPrincipal: String?) throws -> Escenificado {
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
        // Caducado se refresca con el acceso abierto, como
        // el de la carpeta de juegos y el de claves: el
        // caducado resuelve hoy y un día ya no, y el mod
        // quedaba para borrar y reañadir (el duplicado por
        // nombre ni dejaba reañadirlo sin borrarlo antes).
        var bookmarkNuevo: Data?
        if caducado {
            bookmarkNuevo = try? url.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
        }
        let fm = FileManager.default
        var esCarpeta: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &esCarpeta)
        else {
            throw FalloMod(texto: "ya no está donde se eligió")
        }
        // La raíz elegida como enlace: se enumeraba y
        // copiaba el árbol apuntado, fuera de la carpeta
        // que el jugador eligió (dentro ya se rechazaba).
        guard !PartidasJuegoView.esEnlace(url) else {
            throw FalloMod(texto: "es un enlace simbólico, no "
                + "el mod: elige la carpeta o archivo de verdad")
        }
        // Archivo suelto especial (FIFO y demás): dentro de
        // una carpeta ya se rechazaba, pero un .ips suelto
        // sustituido por un FIFO colgaba la copia al
        // escenificar, en cada arranque.
        guard esCarpeta.boolValue
                || (try? url.resourceValues(
                    forKeys: [.isRegularFileKey]))?
                    .isRegularFile == true else {
            throw FalloMod(texto: "es un archivo especial, no "
                + "el mod: elige la carpeta o archivo de verdad")
        }
        // Firma antes de leer nada: si ya está escenificado tal
        // cual, ni se enumera la carpeta ni se descomprime el zip
        // en cada sincronización (interruptor, orden, arranque).
        // Y que quepa con los prefijos de trabajo
        // («.nuevo-<id>-<uuid>», «.viejo-<id>-<uuid>»):
        // un id guardado de 250 bytes pasaba como carpeta
        // y cada escenificado fallaba al crear el trabajo.
        guard PartidasJuegoView.componenteSeguro(mod.id),
              mod.id.utf8.count <= 200,
              !mod.id.contains(":") else {
            throw FalloMod(texto: "su identificador guardado no es "
                + "una carpeta válida; quítalo y añádelo otra vez")
        }
        let destino = raiz.appendingPathComponent(mod.id,
                                                  isDirectory: true)
        // Su carpeta escenificada como enlace: borrarla y
        // reescribirla seguiría el enlace y escribiría el
        // mod dentro de la carpeta apuntada.
        guard !PartidasJuegoView.esEnlace(destino),
              !["romfs", "sdcard", "exefs-patches"].contains(
                  where: {
                      PartidasJuegoView.esEnlace(
                          destino.appendingPathComponent(
                              $0, isDirectory: true))
                  }) else {
            throw FalloMod(texto: "su carpeta escenificada es "
                + "un enlace simbólico; quítalo y vuelve a "
                + "activarlo")
        }
        let valores = try? url.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey,
                      .creationDateKey])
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
            var visitadosFirma = 0
            var lecturaIncompleta = false
            guard let enumerador = fm.enumerator(
                at: url,
                includingPropertiesForKeys: [.fileSizeKey,
                    .contentModificationDateKey, .isRegularFileKey,
                    .creationDateKey],
                errorHandler: { _, _ in
                    lecturaIncompleta = true
                    return false
                }) else {
                throw FalloMod(texto: "no se pudo leer la carpeta del mod")
            }
            while let hijo = enumerador.nextObject() as? URL {
                // También cuentan las carpetas vacías: sin
                // esto, millones de directorios se enumeraban
                // en cada sincronización sin tocar el tope
                // de archivos.
                visitadosFirma += 1
                guard visitadosFirma <= 200_000 else {
                    throw FalloMod(texto: "trae demasiados archivos")
                }
                let v = try? hijo.resourceValues(
                    forKeys: [.fileSizeKey,
                        .contentModificationDateKey, .isRegularFileKey,
                        .creationDateKey])
                if v?.isRegularFile == true {
                    // Mismo tope que al escenificar: sin él,
                    // la firma de una carpeta con millones de
                    // archivos se construía entera (y se
                    // ordenaba) en cada sincronización antes
                    // de llegar al tope de entradas.
                    guard lineasFirma.count < 200_000 else {
                        throw FalloMod(texto: "trae demasiados archivos")
                    }
                    let relativo = String(hijo.path.dropFirst(
                        url.path.hasSuffix("/") ? url.path.count
                                                : url.path.count + 1))
                    // Relativo con longitud: un nombre con
                    // salto y «|tamaño|fecha» forjaba la
                    // huella de otro árbol y el acierto de
                    // caché se saltaba reescenificar y la
                    // puerta de contenido (el rechazo de
                    // nombres con controles va después).
                    // Creación por archivo (r83): un mod
                    // reextraído de zip conserva tamaño y
                    // mtime de cada entrada; sin ella la
                    // firma acertaba y el staging viejo
                    // (y su puerta) seguía aplicado.
                    lineasFirma.append(
                        "\(relativo.utf8.count):\(relativo)"
                        + "|\(v?.fileSize ?? 0)|"
                        + "\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)|"
                        + "\((v?.creationDate?.timeIntervalSince1970) ?? 0)")
                }
            }
            // Una subcarpeta ilegible no es un mod más
            // pequeño: sin esto la firma y el escenificado
            // salían de una parte y se anunciaban aplicados.
            guard !lecturaIncompleta else {
                throw FalloMod(
                    texto: "no se pudo leer la carpeta del mod completa")
            }
            // Hash por líneas (r94): el unido de
            // 200.000 líneas y su Data se construían
            // en cada sincronización.
            huellaCarpeta = "|" + ModKits.sha256HexLineas(
                lineasFirma.sorted())
        }
        // Versión del escenificado en la firma: sin ella, un
        // arreglo de qué entra en el staging (la SD junto a
        // atmosphere/ y el envoltorio de más, r12; la SD
        // fuera del envoltorio Yuzu/Eden, r11) nunca llegaba
        // a un mod ya
        // escenificado, porque su firma y su manifiesto viejos
        // casaban entre sí. Subirla reescenifica una vez.
        // La 4: el romfs de un DLC en forma Yuzu/carpeta
        // con nombre de DLC se escenificó como romfs del
        // base; con la firma vieja la caché lo seguía
        // sirviendo aunque la disposición ya lo separa.
        // La 5: «RomFS/» y demás carpetas estructurales con
        // mayúsculas se escenificaron como SD; la caché
        // seguiría sirviendo esa SD sin reescenificar.
        // La 6: un plugin .nro/skyline del romfs (o un .nro
        // de la SD) se escenificó como datos en el overlay;
        // sin subirla, la caché lo seguiría sirviendo.
        // La 7: la 6 se pasó de ancha —quitaba del overlay
        // todo .nro del romfs, todo romfs/skyline/ y el
        // homebrew de switch/ en la SD, que el original
        // sirve como datos— y la canonicalización bajaba
        // a minúsculas carpetas de datos llamadas como
        // las estructurales (romfs/Data/Mods/…), con lo
        // que la huella Local no casaba con el original.
        // La 8: la puerta de contenido (main.npdm, 32
        // bits, build de .ips/.pchtxt) y la profundidad
        // exacta de los conjuntos de parches; sin
        // subirla, un mod ya escenificado de otro juego
        // o con parches hondos seguiría en la caché sin
        // pasar por la puerta ni reescenificarse.
        // La 9: la puerta lee el .pchtxt CRLF/CR y el
        // main.npdm con otra caja, y la carpeta DLC junto
        // a la propia ya no entra como SD; sin subirla, la
        // caché seguiría sirviendo el mod que ahora se
        // rechaza y esa SD vieja.
        // La 10: la carpeta DLC suelta tampoco entra como
        // SD junto a atmosphere/ ni junto a un
        // exefs_patches/ de raíz (la 9 solo apartó la de
        // la carpeta propia); sin subirla, la caché
        // seguiría sirviendo esa SD en esas disposiciones.
        // La 11: la caja del title ID, del envoltorio
        // Yuzu/Eden y del mod Ryujinx se canonicaliza;
        // sin subirla, un mod ya escenificado con lo de
        // la otra caja perdido seguiría en la caché.
        // La 12: esa canonicalización vale a cualquier
        // profundidad previa al contenido (bajo el
        // envoltorio de una descarga desempaquetada la
        // raíz devuelta no casaba con el nombre completo
        // y el romfs se saltaba); sin subirla, la caché
        // seguiría sirviendo ese staging incompleto.
        // La 13: la firma incluye todo lo que cambia el
        // veredicto sin tocar el mod — builds del pack
        // (la puerta de .ips/.pchtxt juzga contra ellos),
        // kitPort y nombre elegido (disposición DLC) — y
        // va hasheada por componentes con longitud: el
        // nombre con «|» o salto forjaba la firma de otro
        // y el acierto de caché se saltaba la puerta.
        // La 14: la huella de carpeta lleva cada relativo
        // con su longitud; sin ella, un nombre con salto
        // dentro del árbol forjaba la huella de otro árbol
        // igual que el nombre del mod forjaba la firma.
        // La 15: la disposición aparta el romfs de DLC
        // también con doble envoltorio (y el envoltorio
        // con nombre de DLC); sin subirla, la caché
        // seguía sirviendo ese romfs como del juego base
        // aunque la disposición ya lo separa.
        // La 17: un oculto bajo romfs/exefs/cheats ya
        // cuenta como contenido al detectar la
        // disposición (r44); sin subirla, un mod ya
        // escenificado sin ese archivo acertaba la
        // caché y nunca lo recibía.
        // La 18: «.» y componentes vacíos se canonicalizan
        // fuera (r45); sin subirla, un mod escenificado
        // como SD por «MiMod//romfs/…» —o con el npdm de
        // otro juego sin juzgar tras «exefs/./»— acertaba
        // la caché y la puerta/disposición nuevas nunca
        // lo volvían a mirar.
        // La 19: un zip con un componente «..» se rechaza
        // entero, como extractZip del original (r46);
        // sin subirla, el ya escenificado ignorando esa
        // entrada acertaba la caché y seguía aplicado.
        // La 20: la puerta de build lee «@nsobid-» con el
        // trim() de Java (r47); sin subirla, un mod ya
        // escenificado con su .pchtxt sin juzgar por un
        // U+0001 delante acertaba la caché y la puerta
        // nueva nunca lo volvía a mirar.
        // La 21: la identidad del juego se pliega solo en
        // ASCII y el DLC exige hex16 (r54); un mod ya
        // escenificado para un juegoID con ligadura como
        // si fuera el juego «…FF» (o con una carpeta DLC
        // de ceros a la izquierda fuera de la SD) acertaba
        // la caché y la disposición/puerta nuevas nunca
        // lo volvían a mirar.
        // La 22: plegado APFS ſ/ς/µ (r55); un mod ya
        // escenificado con su plugin «ſkyline/pluginſ»
        // en el overlay, su «romfſ» como SD o su parche
        // «.ipſ» sin juzgar acertaba la caché y nunca
        // se reescenificaba ni pasaba la puerta nueva.
        let componentesFirma = [
            url.lastPathComponent,
            "\(valores?.fileSize ?? 0)",
            "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)",
            // Creación (r83, como lineasFirma): el zip
            // sustituido conservando tamaño/mtime no
            // reescenificaba. La firma sigue siendo la
            // 22; lo ya escenificado se rehace una vez.
            "\((valores?.creationDate?.timeIntervalSince1970) ?? 0)",
            huellaCarpeta,
            buildsModulos.sorted().joined(separator: ","),
            buildPrincipal ?? "",
            mod.kitPort ?? "",
            mod.nombreArchivo ?? "",
            juegoID,
        ]
        let firma = "escenificado-22|" + ModKits.sha256Hex(Data(
            componentesFirma.map { "\($0.utf8.count):\($0)" }
                .joined(separator: "\n").utf8))
        let marca = destino.appendingPathComponent(".peanuts-firma")
        // Tope por encima del manifiesto posible (nombres
        // hasta 32 MiB más zona y bytes por línea): con
        // 16 MiB, un mod de miles de archivos con nombres
        // largos nunca acertaba la caché y se reescenificaba
        // entero en cada sincronización.
        // Prefijo y saltos por bytes antes de
        // convertir la marca entera a String
        // (r94): una marca tocada de 40 MiB sin la
        // firma se convertía y se contaba entera
        // en cada sincronización, y el conteo no
        // paraba al pasar el tope.
        let prefijoMarca = Array((firma + "\n").utf8)
        func marcaVale(_ datos: Data) -> Bool {
            guard datos.starts(with: prefijoMarca)
            else { return false }
            var saltos = 0
            for byte in datos where byte == 0x0A {
                saltos += 1
                if saltos > 200_002 { return false }
            }
            return true
        }
        // Saltos contados antes de partir (r66,
        // ahora en marcaVale con corte): una marca
        // tocada de 40 MiB de saltos, con la firma
        // buena copiada, materializaba decenas de
        // millones de líneas y su Set en cada
        // sincronización.
        if let datosMarca = marca.datosSiNoPasaDe(40 << 20),
           marcaVale(datosMarca),
           let guardada = String(data: datosMarca,
                                 encoding: .utf8) {
            // Sin copiar cada línea a String dos
            // veces (r94): restoMarca era un array
            // de hasta 200.002 cadenas y el
            // manifiesto filtraba y copiaba otra
            // vez al Set.
            let restoMarca = guardada.dropFirst(firma.count + 1)
                .split(separator: "\n",
                       omittingEmptySubsequences: false)
            // La fila de marcas buena trae 5 bytes
            // («0|1|0»): sin tope, una marca tocada con
            // esa fila de 40 MiB de «a|a|a…» y la firma
            // buena copiada materializaba ~20 millones
            // de campos antes del guard de count == 3,
            // en cada sincronización (r67, gemelo del
            // de saltos de r66). Pasado el tope la caché
            // no vale y se reescenifica, como con
            // cualquier marca que no casa: lo aplicado
            // es lo mismo, solo se pierde la caché.
            let filaMarcas = restoMarca.first ?? ""
            let marcas = filaMarcas.utf8.count <= 64
                ? filaMarcas.split(separator: "|")
                    .map(String.init)
                : []
            // Manifiesto de lo escenificado (zona/ruta|bytes):
            // si falta un archivo, sobra otro o cambió de
            // tamaño, la caché no vale y se reescenifica. Sin
            // esto, borrar un archivo del staging dejaba el
            // overlay incompleto diciendo que estaba aplicado.
            var manifiesto: Set<String> = []
            manifiesto.reserveCapacity(
                min(restoMarca.count, 200_000))
            for linea in restoMarca.dropFirst()
            where !linea.isEmpty {
                manifiesto.insert(String(linea))
            }
            var enDisco: Set<String> = []
            var visitadosDisco = 0
            carpetas: for carpeta in ["romfs", "sdcard",
                                      "exefs-patches"] {
                let dir = destino.appendingPathComponent(
                    carpeta, isDirectory: true)
                var lecturaIncompleta = false
                let enumerador = fm.enumerator(
                    at: dir, includingPropertiesForKeys: [
                        .isRegularFileKey, .fileSizeKey],
                    errorHandler: { _, _ in
                        lecturaIncompleta = true
                        return false
                    })
                while let hijo = enumerador?.nextObject() as? URL {
                    visitadosDisco += 1
                    if visitadosDisco > 200_000 {
                        enDisco.insert("\u{1}demasiados")
                        break carpetas
                    }
                    let v = try? hijo.resourceValues(forKeys: [
                        .isRegularFileKey, .fileSizeKey,
                        .isDirectoryKey, .isSymbolicLinkKey])
                    // Un enlace o especial metido en el staging
                    // no salía en el manifiesto y la caché lo
                    // daba por bueno: el overlay lo servía al
                    // motor siguiendo el enlace fuera del mod.
                    if v?.isSymbolicLink == true
                        || !(v?.isRegularFile == true
                             || v?.isDirectory == true) {
                        enDisco.insert("\u{1}especial")
                        continue
                    }
                    guard v?.isRegularFile == true else { continue }
                    // Staging tocado con millones de archivos:
                    // el conjunto en disco no crece sin fin;
                    // pasado el tope la caché no vale y se
                    // reescenifica (que sí tiene tope).
                    guard enDisco.count < 200_000 else {
                        enDisco.insert("\u{1}demasiados")
                        continue
                    }
                    let relativo = String(hijo.path.dropFirst(
                        dir.path.count + 1))
                    enDisco.insert(
                        "\(carpeta)/\(relativo)|\(v?.fileSize ?? 0)")
                }
                if lecturaIncompleta,
                   fm.fileExists(atPath: dir.path) {
                    enDisco.insert("\u{1}especial")
                }
            }
            if marcas.count == 3, manifiesto == enDisco {
                // Aplicado de verdad: fuera la marca de
                // no-aplicado de un fallo anterior (el
                // cambio de carpeta ya la dejaba fuera,
                // pero el acierto de caché no mueve nada).
                try? fm.removeItem(
                    at: destino.appendingPathComponent(
                        marcaNoAplicado))
                var hecho = Escenificado()
                hecho.bookmarkNuevo = bookmarkNuevo
                hecho.codigoBinario = marcas[0] == "1"
                hecho.trucosDeMod = marcas[1] == "1"
                hecho.dlc = marcas[2] == "1"
                // Zonas desde lo ya enumerado (r94):
                // tieneArchivos reenumeraba las tres
                // zonas que la pasada de manifiesto
                // acababa de recorrer. Con manifiesto
                // == enDisco, una zona tiene archivos
                // si el manifiesto trae alguna línea
                // suya; el «true por lectura
                // incompleta» de tieneArchivos no
                // puede darse aquí, porque eso mete
                // «\u{1}especial» en enDisco y el
                // manifiesto no casaría.
                for (clave, carpeta) in [("romfs", "romfs"),
                                         ("sd", "sdcard"),
                                         ("exefs", "exefs-patches")] {
                    let dir = destino.appendingPathComponent(
                        carpeta, isDirectory: true)
                    guard manifiesto.contains(where: {
                        $0.hasPrefix(carpeta + "/")
                    }) else { continue }
                    if clave == "romfs" { hecho.romfs = dir }
                    if clave == "sd" { hecho.sd = dir }
                    if clave == "exefs" { hecho.exefs = dir }
                }
                return hecho
            }
        }
        // Entradas (nombre relativo, datos o archivo) y nombres.
        // Bytes totales también: el zip tenía tope de
        // 512 MiB, pero una carpeta o un archivo suelto se
        // copiaban enteros sin sumar ni mirar el espacio
        // libre, y el staging anterior se borraba antes de
        // copiar: un mod enorme llenaba el disco y dejaba
        // al juego sin el staging que sí funcionaba.
        var entradas: [(nombre: String, datos: Data?, archivo: URL?)] = []
        var bytesEntradas: Int64 = 0
        func sumaBytes(_ n: Int64) {
            bytesEntradas = n > (1 << 62) - bytesEntradas
                ? 1 << 62 : bytesEntradas + max(n, 0)
        }
        if esCarpeta.boolValue {
            var visitados = 0
            var lecturaIncompleta = false
            guard let enumerador = fm.enumerator(
                at: url, includingPropertiesForKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey,
                    .isDirectoryKey, .fileSizeKey],
                errorHandler: { _, _ in
                    lecturaIncompleta = true
                    return false
                }) else {
                throw FalloMod(texto: "no se pudo leer la carpeta del mod")
            }
            while let hijo = enumerador.nextObject() as? URL {
                visitados += 1
                guard visitados <= 200_000 else {
                    throw FalloMod(texto: "trae demasiados archivos")
                }
                let relativo = String(hijo.path.dropFirst(
                    url.path.hasSuffix("/") ? url.path.count
                                            : url.path.count + 1))
                let valoresHijo = try? hijo.resourceValues(
                    forKeys: [.isRegularFileKey,
                              .isSymbolicLinkKey,
                              .isDirectoryKey, .fileSizeKey])
                // Un enlace dentro del mod copiaba su destino
                // de fuera de la carpeta elegida al overlay
                // (y un FIFO bloqueaba la copia).
                guard valoresHijo?.isSymbolicLink != true,
                      valoresHijo?.isRegularFile == true
                          || valoresHijo?.isDirectory == true
                else {
                    throw FalloMod(
                        texto: "trae un enlace simbólico o un "
                            + "archivo especial (\(relativo))")
                }
                if valoresHijo?.isRegularFile == true {
                    sumaBytes(Int64(valoresHijo?.fileSize ?? 0))
                    entradas.append((relativo, nil, hijo))
                }
                if entradas.count > 200_000 {
                    throw FalloMod(texto: "trae demasiados archivos")
                }
            }
            guard !lecturaIncompleta else {
                throw FalloMod(
                    texto: "no se pudo leer la carpeta del mod completa")
            }
        } else if url.pathExtension.lowercased() == "zip" {
            // Sin tamaño en disco no es «0»: un FIFO o un
            // archivo que crece se cargaba entero sin tope.
            guard let datos = url.datosSiNoPasaDe(512 << 20) else {
                throw FalloMod(texto: "el zip pasa de 512 MiB o no "
                    + "se pudo leer, y en iOS aún no se escenifica "
                    + "sin cargarlo entero; añádelo descomprimido "
                    + "como carpeta")
            }
            guard
                  ModKits.totalDescomprimidoEnZip(
                      datos, maximo: 512 << 20,
                      maximoEntradas: 200_000),
                  let leidas = try? ZipPnc.leer(
                      datos, maximoTotal: 512 << 20,
                      maximoEntradas: 200_000) else {
                throw FalloMod(texto: "ese zip no se puede leer "
                    + "o descomprime más de 512 MiB; añádelo "
                    + "descomprimido como carpeta")
            }
            // «..» en cualquier entrada (también de
            // carpeta) rechaza el zip entero, como
            // extractZip del original: aquí la de
            // «../romfs/…» se filtraba como oculta en la
            // disposición y el resto se escenificaba, y
            // la de dentro del contenido tumbaba el
            // staging con otro motivo. Sin escape
            // demostrado (nunca escenificaba ni la
            // juzgaba la puerta porque tampoco entraba),
            // pero la paridad es rechazarlo entero.
            guard !leidas.contains(where: { entrada in
                entrada.nombre
                    .replacingOccurrences(of: "\\", with: "/")
                    .split(separator: "/")
                    .contains("..")
            }) else {
                throw FalloMod(texto: "el zip trae una ruta "
                    + "insegura («..»): no se ha aplicado")
            }
            entradas = leidas.filter { !$0.nombre.hasSuffix("/") }
                .map { ($0.nombre, $0.datos, nil) }
            for entrada in entradas {
                sumaBytes(Int64(entrada.datos?.count ?? 0))
            }
        } else {
            sumaBytes(Int64(valores?.fileSize ?? 0))
            entradas = [(url.lastPathComponent, nil, url)]
        }
        let nombres = entradas.map { $0.nombre }
        // Sin controles en las rutas: un salto o tabulador
        // en un nombre rompía la firma y el manifiesto del
        // staging (líneas que se pueden forjar) y la huella
        // Local de ese romfs.
        // Ni rutas imposibles: un zip con «romfs/a/a/a…»
        // de decenas de miles de componentes construía la
        // salida componente a componente (cuadrático) y
        // los nombres sumados inflaban firma/manifiesto.
        guard nombres.reduce(0, { $0 + $1.utf8.count })
                <= 32 << 20,
              nombres.allSatisfy({ nombre in
            nombre.utf8.count <= 1024
                && nombre.split(separator: "/").count <= 64
                && nombre.unicodeScalars.allSatisfy {
                !CharacterSet.controlCharacters.contains($0)
            }
        }) else {
            throw FalloMod(texto: "trae un nombre de archivo "
                + "con caracteres de control")
        }
        // Canónicos una vez para disposición,
        // mapa, puerta y bucle (r94): cada uno
        // recanonicalizaba los hasta 200.000
        // nombres.
        let canonicos = ModKits.canonicosMod(nombres)
        guard let disposicion = ModKits.disposicion(
            nombres: nombres, titleID: juegoID,
            nombreElegido: Self.nombreElegido(
                mod.nombreArchivo ?? url.lastPathComponent),
            canonicos: canonicos)
        else {
            throw FalloMod(texto: "sin disposición de mod reconocida "
                + "(romfs/exefs, Atmosphère, Yuzu/Eden o Ryujinx)")
        }
        if let otro = disposicion.otroJuego {
            throw FalloMod(texto: "es para otro juego (title ID "
                + "\(otro))")
        }
        if let rechazo = disposicion.rechazo {
            throw FalloMod(texto: rechazo)
        }
        // La misma puerta de contenido que al registrar:
        // un mod registrado antes de ella, o cambiado
        // en su carpeta/zip tras registrarlo, aplicaba
        // su romfs aunque su main.npdm o sus parches
        // fueran de otro juego o versión. Las entradas
        // ya están leídas (zip) o son archivos de la
        // carpeta elegida sin enlaces (comprobado
        // arriba); solo se lee lo que la puerta pide.
        // Todas las variantes de cada nombre canónico:
        // un zip con «EXEFS/main.npdm» de otro juego y
        // «exefs/main.npdm» de este canonicaliza los dos
        // al mismo nombre, y quedarse con el último
        // dejaba pasar el malo si el bueno iba después
        // (el exefs sin parches no choca de destino al
        // escenificar, así que nada más lo paraba).
        var entradaPorCanonico:
            [String: [(datos: Data?, archivo: URL?)]] = [:]
        for (indice, entrada) in entradas.enumerated() {
            entradaPorCanonico[canonicos[indice],
                               default: []]
                .append((entrada.datos, entrada.archivo))
        }
        if let rechazo = rechazoContenidoMod(
            nombres: nombres, canonicos: canonicos,
            disposicion: disposicion,
            juegoID: juegoID, conKit: mod.kitPort != nil,
            buildsModulos: buildsModulos,
            buildPrincipal: buildPrincipal,
            leer: { pedidos in
                var salida: [String: [Data]] = [:]
                var bytesSalida = 0
                var incompleto = false
                for pedido in pedidos {
                    // Sin variantes idénticas repetidas:
                    // juzgar el mismo contenido miles de
                    // veces no dice nada nuevo. Las de
                    // carpeta son archivos distintos y se
                    // leen igual (≤1 MiB cada uno).
                    var vistos: Set<Data> = []
                    for entrada in entradaPorCanonico[pedido]
                        ?? [] {
                        // Tope como en registrar (r70):
                        // la puerta pide ahora hasta
                        // 4.096 nombres de una vez y sin
                        // tope aquí una carpeta con
                        // 4.096 .pchtxt de 1 MiB cargaba
                        // 4 GiB al escenificar. Lo cortado
                        // se declara incompleto y la
                        // puerta rechaza con motivo.
                        if incompleto { continue }
                        let datos: Data?
                        if let enMemoria = entrada.datos {
                            datos = enMemoria.count <= 1 << 20
                                ? enMemoria : nil
                        } else if let archivo = entrada.archivo {
                            datos = archivo
                                .datosSiNoPasaDe(1 << 20)
                        } else {
                            datos = nil
                        }
                        if let datos,
                           vistos.insert(datos).inserted {
                            if bytesSalida + datos.count
                                > 64 << 20 {
                                incompleto = true
                                continue
                            }
                            bytesSalida += datos.count
                            salida[pedido, default: []]
                                .append(datos)
                        }
                    }
                }
                return (salida, incompleto)
            }) {
            throw FalloMod(texto: rechazo)
        }
        var hecho = Escenificado()
        hecho.bookmarkNuevo = bookmarkNuevo
        hecho.dlc = !disposicion.dlc.isEmpty
        hecho.trucosDeMod = disposicion.tieneTrucos
        // Espacio libre antes de copiar nada: con el staging
        // anterior aún en su sitio (se cambia al final), lo
        // nuevo tiene que caber entero además de él.
        var ancestroLibre = raiz
        while !fm.fileExists(atPath: ancestroLibre.path),
              ancestroLibre.pathComponents.count > 1 {
            ancestroLibre = ancestroLibre
                .deletingLastPathComponent()
        }
        if let libre = (try? ancestroLibre.resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage,
           libre < bytesEntradas + (16 << 20) {
            throw FalloMod(texto: "no hay espacio libre para "
                + "escenificarlo (necesita unos "
                + "\(bytesEntradas / (1 << 20)) MiB además de lo "
                + "ya escenificado); libera espacio o quita "
                + "otros mods")
        }
        // Se escenifica en una carpeta hermana y se cambia
        // al completar: borrar lo anterior antes de copiar
        // dejaba sin staging si la copia fallaba o el disco
        // se llenaba a mitad.
        let destinoTrabajo = raiz.appendingPathComponent(
            ".nuevo-\(mod.id)-\(UUID().uuidString)",
            isDirectory: true)
        var manifiesto: [String] = []
        var destinosVistos: Set<String> = []
        // Conjunto: contains sobre el array por cada
        // entrada era cuadrático con un mod de miles de
        // archivos SD.
        let archivosSD = Set(disposicion.archivosSD)
        // Prefijo de parches una vez (r94): se
        // recalculaba —con su concatenación de
        // raíz— por cada entrada.
        let prefijoParches = prefijoParchesDe(disposicion)
        var carpetasCreadas: Set<String> = []
        do {
            for (indice, entrada) in entradas.enumerated() {
                // La misma canonicalización que la
                // disposición: «RomFS/x» detectado como
                // romfs tiene que casar aquí con «romfs/»
                // o se saltaba al escenificar.
                let nombre = canonicos[indice]
                var relativo: String?
                var zona: String?
                // Solo los parches donde la disposición
                // los pone y a su profundidad exacta
                // (<conjunto>/<archivo>): suelto en
                // exefs_patches/, más hondo, o en un
                // exefs_patches/ de otro sitio del paquete
                // no lo lee el constructor, y escenificarlo
                // emitía como parche lo que el original
                // deja como SD o ignora.
                if let prefijoParches,
                   nombre.hasPrefix(prefijoParches) {
                    let dentro = String(nombre.dropFirst(
                        prefijoParches.count))
                    if dentro.split(separator: "/").count == 2,
                       esParche(dentro) {
                        relativo = dentro
                        zona = "exefs-patches"
                    }
                } else if nombre.hasPrefix(disposicion.raiz) {
                    let resto = String(nombre.dropFirst(
                        disposicion.raiz.count))
                    if resto.hasPrefix("romfs/") {
                        if disposicion.soloDLC { continue }
                        relativo = String(resto.dropFirst(6))
                        zona = "romfs"
                    } else if resto.hasPrefix("exefs/") {
                        // El exefs de una carpeta solo-DLC
                        // no es del mod (dlcSinExefs): ni
                        // sus parches se aplican al base.
                        if disposicion.dlcSinExefs { continue }
                        let dentro = String(resto.dropFirst(6))
                        // Parche hijo directo de exefs/, como
                        // el patchSet del original; en una
                        // subcarpeta es código sin aplicar.
                        if esParche(dentro),
                           !dentro.contains("/") {
                            relativo = dentro
                            zona = "exefs-patches"
                        } else {
                            hecho.codigoBinario = true
                            continue
                        }
                    } else if resto.hasPrefix("cheats/") {
                        if !disposicion.dlcSinExefs {
                            hecho.trucosDeMod = true
                        }
                        continue
                    } else if archivosSD.contains(nombre) {
                        // Solo el nombre entero: la
                        // disposición registra la SD con su
                        // nombre completo (fuera del
                        // envoltorio, o con el prefijo al
                        // desenvolver), y casar también el
                        // resto metía como SD lo de dentro
                        // del envoltorio («MiMod/engage/x»
                        // si fuera había «engage/x»): las
                        // dos caían en el mismo destino y el
                        // mod entero fallaba por duplicado,
                        // o entraba SD no anunciada.
                        relativo = resto
                        zona = "sdcard"
                    } else if esParche(resto), !resto.contains("/") {
                        relativo = resto
                        zona = "exefs-patches"
                    }
                } else if archivosSD.contains(nombre) {
                    // SD fuera del envoltorio Yuzu/Eden (p. ej.
                    // engage/mods/… junto a MiMod/romfs/…): la
                    // disposición la registraba y el resumen la
                    // anunciaba, pero al no llevar el prefijo de
                    // la raíz no entraba en ninguna rama y se
                    // saltaba en silencio; el overlay SD no la
                    // llevaba nunca.
                    // Sin el envoltorio de más: la SD es
                    // engage/…, no <envoltorio>/engage/…
                    relativo = nombre.hasPrefix(
                        disposicion.prefijoSD)
                        ? String(nombre.dropFirst(
                            disposicion.prefijoSD.count))
                        : nombre
                    zona = "sdcard"
                }
                guard let relativo, let zona, !relativo.isEmpty
                else { continue }
                // Código disfrazado de datos: un plugin
                // romfs/skyline/plugins/*.nro o un .nro de
                // la SD (los de Mod.nros del original) no
                // entra en el overlay del arranque normal,
                // como el exefs: necesita la construcción
                // con mods que lo reescribe. Se
                // escenificaba como un archivo más y el
                // resumen lo anunciaba solo como
                // «archivos». El resto del romfs/skyline/,
                // un .nro en otra parte del romfs y el
                // homebrew de switch/ en la SD son datos
                // que el original sirve tal cual.
                // Prefijo/sufijo plegados por los
                // bordes (r94): se plegaba el
                // relativo entero por archivo.
                if (zona == "romfs"
                        && ModKits.prefijoPlegadoAPFS(
                            relativo, "skyline/plugins/")
                        && ModKits.sufijoPlegadoAPFS(
                            relativo, ".nro"))
                    || (zona == "sdcard"
                        && ModKits.sufijoPlegadoAPFS(
                            relativo, ".nro")
                        && !ModKits.prefijoPlegadoAPFS(
                            relativo, "switch/")) {
                    hecho.codigoBinario = true
                    continue
                }
                let partes = relativo.split(separator: "/")
                guard !partes.isEmpty,
                      !partes.contains(".."), !partes.contains("."),
                      !relativo.hasPrefix("/") else {
                    throw FalloMod(texto: "una ruta sale del mod: "
                        + nombre)
                }
                // Ruta canónica (sin componentes vacíos):
                // «romfs//a» y «romfs/a» caen en el mismo
                // archivo y la clave/manifiesto con el
                // relativo crudo no lo veían duplicado ni
                // casaban con lo escenificado en disco.
                // Sin vacíos ni barra final, el relativo
                // ya es el canónico (r94): joined
                // copiaba cada ruta por archivo.
                let canonico = relativo.contains("//")
                        || relativo.hasSuffix("/")
                    ? partes.joined(separator: "/")
                    : relativo
                // Dos entradas a la misma ruta (también por
                // mayúsculas): la última pisaba a la primera
                // en silencio y la huella era de la otra.
                let claveDestino = ModKits.claveAPFS(
                    zona + "/" + canonico)
                guard destinosVistos.insert(claveDestino).inserted
                else {
                    throw FalloMod(texto: "trae dos veces "
                        + zona + "/" + canonico)
                }
                var salida = destinoTrabajo.appendingPathComponent(
                    zona, isDirectory: true)
                for parte in partes {
                    salida.appendPathComponent(String(parte))
                }
                // Carpetas ya creadas, en conjunto
                // (r94): createDirectory por archivo
                // recorría y stat-eaba la cadena de
                // carpetas 200.000 veces.
                let carpetaSalida = salida
                    .deletingLastPathComponent()
                if carpetasCreadas.insert(
                    carpetaSalida.path).inserted {
                    try fm.createDirectory(
                        at: carpetaSalida,
                        withIntermediateDirectories: true)
                }
                if let datos = entrada.datos {
                    try datos.write(to: salida, options: .atomic)
                    manifiesto.append(
                        "\(zona)/\(canonico)|\(datos.count)")
                } else if let archivo = entrada.archivo {
                    try fm.copyItem(at: archivo, to: salida)
                    let bytes = (try? salida.resourceValues(
                        forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    manifiesto.append("\(zona)/\(canonico)|\(bytes)")
                }
            }
            // Las marcas se cierran antes de guardarlas: el
            // .mncf y el exefs sin parches se marcaban después
            // de escribir la firma y la caché los olvidaba.
            if disposicion.tieneExefs, !disposicion.dlcSinExefs,
               !manifiesto.contains(where: {
                   $0.hasPrefix("exefs-patches/")
               }) {
                hecho.codigoBinario = true
            }
            // Sufijo por bytes (r89): lowercased()
            // copiaba entero cada nombre (hasta
            // 200.000 de 1 KiB) para mirar sus
            // últimos 5 bytes, y sin .mncf se
            // recorrían todos al escenificar.
            if nombres.contains(where: {
                tieneSufijoASCII($0, ".mncf")
            }) {
                hecho.codigoBinario = true
            }
            try fm.createDirectory(at: destinoTrabajo,
                                   withIntermediateDirectories: true)
            let marcas = "\(hecho.codigoBinario ? 1 : 0)|"
                + "\(hecho.trucosDeMod ? 1 : 0)|"
                + "\(hecho.dlc ? 1 : 0)"
            try (firma + "\n" + marcas + "\n"
                 + manifiesto.sorted().joined(separator: "\n")).write(
                to: destinoTrabajo
                    .appendingPathComponent(".peanuts-firma"),
                atomically: true, encoding: .utf8)
        } catch {
            // Lo anterior sigue en su sitio: solo se tira
            // el trabajo a medias.
            try? fm.removeItem(at: destinoTrabajo)
            throw error
        }
        // Cambio al completar, con vuelta atrás: el staging
        // anterior se aparta, el nuevo entra por renombrado
        // y solo entonces se borra el apartado.
        let apartada = raiz.appendingPathComponent(
            ".viejo-\(mod.id)-\(UUID().uuidString)",
            isDirectory: true)
        do {
            if fm.fileExists(atPath: destino.path) {
                try fm.moveItem(at: destino, to: apartada)
            }
            do {
                try fm.moveItem(at: destinoTrabajo, to: destino)
            } catch {
                if fm.fileExists(atPath: apartada.path) {
                    try? fm.moveItem(at: apartada, to: destino)
                }
                throw error
            }
        } catch {
            try? fm.removeItem(at: destinoTrabajo)
            throw FalloMod(texto: "no se pudo activar lo "
                + "escenificado; se queda lo anterior")
        }
        try? fm.removeItem(at: apartada)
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

    /// ¿Termina en este sufijo ASCII, sin distinguir
    /// caja ASCII? Por bytes finales: lowercased()
    /// copiaba la cadena entera —un nombre guardado
    /// de megas de la lista vieja, en cada migración
    /// y registro— para mirar el sufijo (r89). Lo
    /// que lowercased() casa aquí es solo la caja
    /// ASCII de las letras del sufijo.
    static func tieneSufijoASCII(_ texto: String,
                                 _ sufijo: String) -> Bool {
        let bytes = texto.utf8
        let buscado = sufijo.utf8
        guard bytes.count >= buscado.count else {
            return false
        }
        return zip(bytes.suffix(buscado.count), buscado)
            .allSatisfy { par in
                let b = par.0 >= 65 && par.0 <= 90
                    ? par.0 + 32 : par.0
                return b == par.1
            }
    }

    /// Nombre elegido sin el «.zip»: una carpeta o zip
    /// llamado como un DLC del juego lleva su romfs
    /// (pickAddOn del original, en ModKits.disposicion).
    static func nombreElegido(_ nombreArchivo: String) -> String {
        tieneSufijoASCII(nombreArchivo, ".zip")
            ? String(nombreArchivo.dropLast(4)) : nombreArchivo
    }

    private static func esParche(
        _ nombre: some StringProtocol) -> Bool {
        // Sufijo por la cola (r94), no plegar el
        // nombre entero por entrada.
        ModKits.algunSufijoPlegadoAPFS(
            nombre, [".ips", ".ips32", ".pchtxt"])
    }


    /// Dónde van los parches de conjunto de esta
    /// disposición: el prefijo que ella declara
    /// (atmosphere/exefs_patches/, exefs_patches/ de la
    /// carpeta propia) o, en Ryujinx/Yuzu, el
    /// exefs_patches/ de su raíz. Un parche en otro
    /// sitio del paquete (exefs_patches/ a secas junto
    /// a atmosphere/, atmosphere/ junto a un envoltorio)
    /// el original no lo lee como parche: escenificarlo
    /// como tal aplicaba lo que allí es un archivo SD
    /// o nada, y la puerta de build rechazaba por un
    /// parche que el original ni mira. Solo-DLC de
    /// contents/Ryujinx/envoltorio: solo el prefijo
    /// declarado (atmosphere/), su raíz no aporta.
    static func prefijoParchesDe(
        _ disposicion: ModKits.Disposicion) -> String? {
        if let prefijo = disposicion.prefijoParches {
            return prefijo
        }
        if disposicion.dlcSinExefs || disposicion.raiz.isEmpty {
            return nil
        }
        return disposicion.raiz + "exefs_patches/"
    }

    /// La puerta de contenido de ModImporter, al
    /// registrar y al escenificar (un mod ya registrado
    /// o cambiado tras registrarlo no se salta la
    /// puerta): main.npdm de otro juego si ninguna
    /// carpeta con el title ID nombra el juego, código
    /// de 32 bits, y parches nombrados por build
    /// (.ips/.ips32 por el nombre, .pchtxt por su
    /// «@nsobid-») si ninguno es de un módulo de este
    /// juego. Con kit de mods no se juzgan los 32 bits
    /// ni el build (su receta lo convierte), pero el
    /// npdm de otro juego sí, como el original, que lo
    /// mira antes de buscar el port. Sin builds del
    /// pack no hay con qué comparar el build y no se
    /// lee ningún .pchtxt. `leer` trae por lotes todas
    /// las variantes del contenido (≤1 MiB cada una) de
    /// los nombres canónicos pedidos —en un zip pueden
    /// convivir dos entradas que canonicalizan al mismo
    /// nombre y hay que juzgar las dos— y declara si el
    /// tope de lectura cortó variantes legibles
    /// (`incompleto`): lo cortado no se da por juzgado.
    /// Lo que no trae no dice nada.
    /// Devuelve el motivo, o nil si pasa.
    static func rechazoContenidoMod(
        nombres: [String],
        canonicos: [String]? = nil,
        disposicion: ModKits.Disposicion,
        juegoID: String, conKit: Bool,
        buildsModulos: [String], buildPrincipal: String?,
        leer: ([String])
            -> (contenidos: [String: [Data]],
                incompleto: Bool)) -> String? {
        let canonicos = canonicos
            ?? ModKits.canonicosMod(nombres)
        // main.npdm en el exefs del mod, con la caja que
        // traiga el nombre: las carpetas estructurales ya
        // se canonicalizan (EXEFS/ es exefs/ en APFS y en
        // un zip de Windows), pero «MAIN.NPDM» quedaba
        // fuera de la puerta y un mod de otro juego o de
        // 32 bits con esa caja entraba y aplicaba su
        // romfs. Se juzgan todas las variantes que haya:
        // en un zip pueden convivir dos y al extraer en
        // APFS ganaría una cualquiera.
        if !disposicion.dlcSinExefs {
            let npdm = disposicion.raiz + "exefs/main.npdm"
            // Invariante plegado una vez y prefiltro
            // por bytes (r90): se plegaba el npdm por
            // cada nombre canónico (hasta 200.000) y
            // cada nombre entero aunque no pudiera
            // plegar a esa ruta —el plegado no borra
            // escalares, así que más de 4 bytes por
            // byte plegado nunca casa—.
            let npdmPlegado = ModKits.plegadoAPFS(npdm)
            // Sin duplicados exactos de nombre: las
            // variantes de contenido de cada nombre ya
            // las trae todas `leer`.
            let variantes = sinDuplicados(canonicos.filter {
                $0.utf8.count <= 4 * npdmPlegado.utf8.count
                    && ModKits.plegadoAPFS($0) == npdmPlegado
            })
            if !variantes.isEmpty {
                let lectura = leer(variantes)
                for variante in variantes {
                    for datos in lectura.contenidos[variante]
                        ?? [] {
                        // ASCII, como el equalsIgnoreCase de
                        // ModImporter: con uppercased() el
                        // npdm de «…FF» pasaba la puerta de
                        // un juegoID con ligadura (r54).
                        // Longitud real (r91): otro es
                        // hex16 y un juegoID guardado de
                        // megas se copiaba dos veces y
                        // salía entero en el aviso.
                        if !disposicion.porTitleID,
                           let otro = ModKits.titleIDDeNpdm(datos),
                           juegoID.utf8.count != 16
                               || otro != mayusculasASCII(
                                   juegoID) {
                            return "es para otro juego: su "
                                + "exefs/main.npdm es del title ID "
                                + "\(otro), no de este "
                                + "(\(textoAcotado(juegoID, maximo: 64)))"
                        }
                        if !conKit, ModKits.npdmEs32(datos) {
                            return "su código es para una versión de "
                                + "32 bits del juego (lo dice su "
                                + "exefs/main.npdm) y aquí solo corren "
                                + "las de 64 bits"
                        }
                    }
                }
                if lectura.incompleto {
                    return "trae demasiadas variantes de "
                        + "exefs/main.npdm para juzgarlas "
                        + "todas; deja una sola"
                }
            }
        }
        guard !conKit, !buildsModulos.isEmpty else { return nil }
        let prefijoParches = prefijoParchesDe(disposicion)
        let prefijoExefs = disposicion.dlcSinExefs
            ? nil : disposicion.raiz + "exefs/"
        // Candidatos donde el original los mira: hijos
        // directos de exefs/ y de cada conjunto de
        // exefs_patches/ (<conjunto>/<archivo>, ni
        // suelto en exefs_patches/ ni más hondo), más
        // el parche suelto directo bajo la raíz del mod,
        // que esta app sí escenifica. Un .ips de datos
        // en el romfs o en
        // una carpeta de copias no juzga el mod.
        var stems: [String?] = []
        var pchtxts: [String] = []
        // En conjunto, como al escenificar: buscar cada
        // parche en la lista SD entera era cuadrático con
        // 100.000 archivos SD y 100.000 parches en la raíz
        // (10^10 comparaciones al registrar, r65).
        let archivosSD = Set(disposicion.archivosSD)
        for nombre in canonicos {
            // Sufijo por la cola (r94): se plegaba
            // cada nombre entero de la puerta.
            let esPchtxt = ModKits.sufijoPlegadoAPFS(
                nombre, ".pchtxt")
            guard esPchtxt
                    || ModKits.algunSufijoPlegadoAPFS(
                        nombre, [".ips", ".ips32"])
            else { continue }
            let enExefs = prefijoExefs.map {
                nombre.hasPrefix($0)
                    && !nombre.dropFirst($0.count).contains("/")
            } ?? false
            let enConjunto = prefijoParches.map {
                nombre.hasPrefix($0)
                    && nombre.dropFirst($0.count)
                        .split(separator: "/").count == 2
            } ?? false
            // Directo bajo la raíz del mod, no solo con
            // raíz vacía: al escenificar, un parche suelto
            // bajo «MiMod/» (Yuzu), «mods/contents/<id>/
            // <mod>/» o «atmosphere/contents/<id>/» entra
            // en exefs-patches igual, pero la puerta no lo
            // juzgaba y un mod de otra versión aplicaba su
            // romfs sin rechazo. El que la disposición
            // registra como SD va a la tarjeta, no es
            // parche, y no juzga.
            let enRaiz = nombre.hasPrefix(disposicion.raiz)
                && !nombre.dropFirst(disposicion.raiz.count)
                    .contains("/")
                && !archivosSD.contains(nombre)
            guard enExefs || enConjunto || enRaiz else { continue }
            if esPchtxt {
                stems.append(nil)
                pchtxts.append(nombre)
            } else {
                // Stem sin NSString (r94): último
                // componente sin su extensión, que
                // es lo que deletingPathExtension
                // más split sacaban copiando la
                // ruta. El sufijo ya casa (.ips/
                // .ips32, ſ incluida), así que el
                // último punto tras la última barra
                // es el de la extensión.
                let componente = nombre.split(
                    separator: "/").last ?? ""
                let stem = componente.lastIndex(of: ".")
                    .map { String(componente[..<$0]) }
                    ?? String(componente)
                stems.append(stem)
            }
        }
        func esHex8(_ texto: String) -> Bool {
            texto.utf8.count >= 8 && texto.utf8.allSatisfy {
                ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70)
                    || ($0 >= 97 && $0 <= 102)
            }
        }
        func build32(_ id: String) -> String {
            // Solo hex ASCII llega aquí (builds del
            // pack y stems esHex8): mayúsculas por
            // bytes y relleno sin contar grafemas
            // por cero (r94).
            var bytes = Array(id.utf8.prefix(32)).map {
                $0 >= 97 && $0 <= 122 ? $0 - 32 : $0
            }
            while bytes.count < 32 { bytes.append(48) }
            return String(decoding: bytes, as: UTF8.self)
        }
        // Conjuntos precalculados: encaja recorría todos
        // los builds por cada stem (200.000 parches por
        // las ~14.000 filas que caben en pack.tsv era
        // cuadrático al registrar, r65). 16 dígitos son
        // los primeros 8 bytes del build, como el
        // original; otra longitud se rellena con ceros
        // hasta 32 y tiene que casar entera.
        let builds32 = buildsModulos.map(build32)
        let prefijos16 = Set(builds32.map { String($0.prefix(16)) })
        let enteros32 = Set(builds32)
        func encaja(_ stem: String) -> Bool {
            stem.count == 16
                ? prefijos16.contains(stem)
                : enteros32.contains(build32(stem))
        }
        var nombrados = stems.compactMap { $0 }
            .filter(esHex8).map(mayusculasASCII)
        if nombrados.contains(where: encaja) { return nil }
        if !pchtxts.isEmpty {
            // El .pchtxt nombra su build dentro: sin
            // leerlo, un mod de otra versión solo con
            // .pchtxt entraba y se escenificaba igual.
            // Sin duplicados y en un solo lote de
            // hasta 4.096: cada leer de registrar
            // reconstruye el mapa de canónicos de
            // todos los nombres y reescanea el
            // directorio central entero del zip, así
            // que en lotes de 64 un zip artesanal de
            // ~64 MiB de central (65.535 entradas con
            // extra de relleno) y 4.096 .pchtxt
            // diminutos sin encaje leía ~4 GiB de
            // central y canonicalizaba 4,2 millones
            // de nombres en el hilo principal al
            // registrar (r70). La memoria no crece:
            // los tres leer acotan lo devuelto a
            // 64 MiB y declaran incompleto lo
            // cortado, que se rechaza con motivo
            // como el resto de topes de la puerta.
            let unicos = sinDuplicados(pchtxts)
            var desde = 0
            var bytesLeidos = 0
            while desde < unicos.count {
                // Tope total: 200.000 .pchtxt de 1 MiB
                // inflaban hasta 200 GiB al registrar
                // (r65). Como con las variantes de
                // main.npdm, lo que no se puede juzgar
                // entero se rechaza con motivo, no pasa
                // en silencio; un encaje dentro del
                // tope sí pasa.
                if desde >= 4096 || bytesLeidos >= 64 << 20 {
                    return "trae demasiados parches .pchtxt "
                        + "para juzgarlos todos; deja los de "
                        + "esta versión"
                }
                let lote = Array(
                    unicos[desde..<min(desde + 4096,
                                        unicos.count)])
                let lectura = leer(lote)
                var nuevos: [String] = []
                for nombre in lote {
                    for datos in lectura.contenidos[nombre]
                        ?? [] {
                        bytesLeidos += datos.count
                        let stem = ModKits.buildDePchtxt(datos)
                        guard esHex8(stem) else { continue }
                        nuevos.append(mayusculasASCII(stem))
                    }
                }
                nombrados.append(contentsOf: nuevos)
                // Solo los del lote: rejudgar todos los
                // nombrados tras cada lote era cuadrático
                // en el número de lotes.
                if nuevos.contains(where: encaja) {
                    return nil
                }
                if lectura.incompleto {
                    return "trae demasiadas variantes de "
                        + "parches .pchtxt para juzgarlas "
                        + "todas; deja una de cada"
                }
                desde += lote.count
            }
        }
        guard let primero = nombrados.first else { return nil }
        let build = buildPrincipal
            ?? String(buildsModulos[0].prefix(16))
        return "es para otro juego u otra versión: sus "
            + "parches son del build "
            + "\(String(primero.prefix(16))) y este juego "
            + "es el \(build); usa el mod de esta versión"
    }

    private static func tieneArchivos(_ dir: URL) -> Bool {
        // Incompleta o pasada del tope no es zona vacía:
        // la zona se emite igual y el manifiesto de la
        // caché ya marca especial si no cuadra.
        var lecturaIncompleta = false
        let enumerador = FileManager.default.enumerator(
            at: dir, includingPropertiesForKeys: [.isRegularFileKey],
            errorHandler: { _, _ in
                lecturaIncompleta = true
                return false
            })
        var examinados = 0
        while let hijo = enumerador?.nextObject() as? URL {
            examinados += 1
            if examinados > 100_000 { return true }
            if (try? hijo.resourceValues(
                forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                return true
            }
        }
        return lecturaIncompleta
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
        // Solo «\n», como lineasManuales (r70): un
        // CRLF deja el «\r» al final y lo quita el
        // recorte Java; un CR/VT/U+2028 suelto no
        // abre línea nueva ni aquí ni al arrancar.
        var lineas = ModKits.trozosEnv(
            ajustes.wrappedValue.entornoExtra)
        var manual = false
        // Nuestra línea también con el id de antes de la
        // migración (SINID-… que pasó a title ID, o el
        // mismo id con otra caja): solo se reconocía el
        // juegoID de hoy, así que la línea vieja contaba
        // como manual, mandaba para siempre con el staging
        // del id retirado y la nueva nunca se emitía: los
        // mods de ese juego no se aplicaban más aunque la
        // pantalla dijera escenificados. Es nuestra si
        // TODAS sus carpetas son de mods-stage y cada una
        // es de este juego, de un SINID- o de un mod de la
        // lista de este juego; una mezclada con carpetas
        // ajenas es manual y no se toca.
        // Perezoso, como en la huella (r89/r90): se
        // plegaba el id de todos los mods del juego
        // —uno guardado de megas se copiaba entero y
        // quedaba retenido en el conjunto— en cada
        // emitir (tres claves por sincronización),
        // aunque el entorno extra no trajera línea
        // que juzgar. Y el juego plegado, una vez:
        // se plegaba por cada carpeta de la línea.
        var idsModsCache: Set<String>?
        func idsMods() -> Set<String> {
            if let idsModsCache { return idsModsCache }
            let ids = Set(tienda.superficie.mods
                .filter { $0.juegoID == juegoID }
                // Resumida (r91): el id de megas se
                // plegaba entero y quedaba retenido.
                .map { ModKits.claveAPFSResumida($0.id) })
            idsModsCache = ids
            return ids
        }
        // Acotado (r91): un juegoID guardado de
        // megas se plegaba entero en cada emitir;
        // su carpeta de staging no pasa de 255
        // bytes y un segmento manual de más de
        // 1.024 no nombra staging que exista: es
        // manual y no se retira.
        let juegoPlegado: String? =
            juegoID.utf8.count <= 1024
            ? ModKits.plegadoAPFS(juegoID) : nil
        // La zona que esta clave emite: una línea manual a
        // mods-stage/<juego>/<mod>/otra-zona o a una
        // subcarpeta de romfs contaba como nuestra, se
        // retiraba al sincronizar y el overlay manual se
        // perdía diciendo «aplicado» lo escenificado.
        let zonaEsperada = clave == "DM_ROMFS_OVERLAY" ? "romfs"
            : clave == "DM_SDCARD_OVERLAY" ? "sdcard"
            : "exefs-patches"
        func esNuestra(_ valor: String) -> Bool {
            // Trozos sin copiar (r95): una línea
            // manual de 1 MiB se copiaba entera
            // por carpeta, y otra vez por
            // segmento, para juzgarla.
            let dirs = valor.split(separator: ":")
            guard !dirs.isEmpty else { return false }
            return dirs.allSatisfy { dir in
                guard let marca = dir.range(
                    of: "root/mods-stage/") else { return false }
                let resto = dir[marca.upperBound...]
                    .split(separator: "/")
                // Prefiltros por bytes (r91): se
                // plegaban los tres segmentos enteros
                // —uno manual puede ser de megas en
                // una línea del entorno— por carpeta;
                // la zona son ≤13 bytes y el plegado
                // no borra escalares.
                guard resto.count == 3,
                      resto[0].utf8.count <= 1024,
                      resto[1].utf8.count <= 1024,
                      resto[2].utf8.count
                          <= 4 * zonaEsperada.utf8.count,
                      ModKits.plegadoAPFS(String(resto[2]))
                          == zonaEsperada
                else { return false }
                // El id de mod solo ata la línea si lo de
                // delante no es el title ID de otro juego:
                // una línea al staging de aquel cuyo mod
                // comparte id con uno de este (id repetido
                // entre juegos) contaba como nuestra, se
                // retiraba y la limpieza de abajo borraba
                // la carpeta escenificada del otro juego.
                // Un SINID- sigue siendo nuestro siempre,
                // también si su mod ya no está en la lista.
                let otroTitulo = resto[0].utf8.count == 16
                    && resto[0].utf8.allSatisfy {
                        ($0 >= 48 && $0 <= 57)
                            || ($0 >= 65 && $0 <= 70)
                            || ($0 >= 97 && $0 <= 102)
                    }
                let resto0Plegado =
                    ModKits.plegadoAPFS(String(resto[0]))
                return resto0Plegado == juegoPlegado
                    || resto0Plegado.hasPrefix("sinid-")
                    || (!otroTitulo
                        && idsMods().contains(
                            ModKits.claveAPFS(
                                String(resto[1]))))
            }
        }
        let lineasAntes = lineas.count
        lineas = lineas.filter { linea in
            // Sin quitar el BOM: una línea «\u{FEFF}DM_…»
            // no pasa lineasManuales al arrancar, manual
            // o nuestra; reconocerla aquí dejaba de
            // emitir la nuestra y corría lo de antes, o
            // retiraba una que nunca mandó (r45).
            let limpia = ModKits.recortarJavaTrozo(linea)
            guard let valor = valorEnv(limpia, clave: clave)
            else { return true }
            if esNuestra(valor) {
                // El staging del id retirado se va con su
                // línea: quedaba huérfano en disco (y si la
                // línea volvía a mano, servía mods viejos).
                // Solo la carpeta de cada mod de este juego
                // bajo ese id, reconstruida desde la base,
                // nunca la ruta absoluta de la línea.
                if let base = RutasJuego.base {
                    for dir in valor.split(separator: ":") {
                        guard let marca = dir.range(
                            of: "root/mods-stage/")
                        else { continue }
                        let resto = dir[marca.upperBound...]
                            .split(separator: "/")
                        // Nunca el title ID de otro juego:
                        // su staging no se borra desde aquí
                        // aunque un mod comparta id.
                        // Componente antes de plegar
                        // (r91): componenteSeguro ya
                        // exige ≤255 bytes, pero se
                        // miraba tras plegar segmentos
                        // manuales de megas enteros.
                        guard resto.count == 3,
                              resto[0].utf8.count <= 255,
                              resto[1].utf8.count <= 255,
                              resto[2].utf8.count
                                  <= 4 * zonaEsperada
                                      .utf8.count
                        else { continue }
                        let resto0Plegado =
                            ModKits.plegadoAPFS(
                                String(resto[0]))
                        guard ModKits.plegadoAPFS(
                                  String(resto[2]))
                                  == zonaEsperada,
                              resto0Plegado != juegoPlegado,
                              resto0Plegado.hasPrefix("sinid-")
                                  || !(resto[0].utf8.count == 16
                                      && resto[0].utf8
                                          .allSatisfy {
                                              ($0 >= 48
                                                  && $0 <= 57)
                                                  || ($0 >= 65
                                                      && $0 <= 70)
                                                  || ($0 >= 97
                                                      && $0 <= 102)
                                          }),
                              idsMods().contains(
                                  ModKits.claveAPFS(
                                      String(resto[1]))),
                              PartidasJuegoView
                                  .componenteSeguro(
                                      String(resto[0])),
                              PartidasJuegoView
                                  .componenteSeguro(
                                      String(resto[1]))
                        else { continue }
                        let vieja = base.appendingPathComponent(
                            "root/mods-stage/\(resto[0])/\(resto[1])",
                            isDirectory: true)
                        // Ancestros también: sincronizarMods
                        // mira root/, mods-stage/ y la raíz
                        // del juego de hoy, no la carpeta
                        // del id retirado; si esa era un
                        // enlace a otra carpeta, borrar
                        // «vieja» a través de él borraba el
                        // directorio apuntado con el nombre
                        // del mod. Solo se borra el staging
                        // de verdad, sin seguir enlaces.
                        if !PartidasJuegoView.esEnlace(vieja),
                           !PartidasJuegoView.esEnlace(
                               base.appendingPathComponent(
                                   "root/mods-stage/\(resto[0])",
                                   isDirectory: true)),
                           !PartidasJuegoView.esEnlace(
                               base.appendingPathComponent(
                                   "root/mods-stage",
                                   isDirectory: true)),
                           !PartidasJuegoView.esEnlace(
                               base.appendingPathComponent(
                                   "root", isDirectory: true)) {
                            try? FileManager.default
                                .removeItem(at: vieja)
                        }
                    }
                }
                return false
            }
            manual = true
            return true
        }
        // Manual también fuera del entorno extra
        // (interruptores, env.txt, env-<title ID>.txt):
        // manda él y nuestra línea no se emite, también
        // sin mods activados (si no, el estado decía
        // «próximo arranque va sin mods» con el overlay
        // manual corriendo).
        if manualFueraDelEntornoExtra(
            clave: clave, tienda: tienda,
            juegoID: juegoID) != nil {
            manual = true
        }
        var cambio = lineas.count != lineasAntes
        if manual {
            manuales.append(clave)
        } else if !dirs.isEmpty {
            lineas.append(Substring(
                "\(clave)=\(dirs.joined(separator: ":"))"))
            cambio = true
        }
        if let nuevo = ModKits.reescribirEnv(
            lineas, cambio: cambio,
            original: ajustes.wrappedValue.entornoExtra) {
            ajustes.wrappedValue.entornoExtra = nuevo
        }
        return !manual && !dirs.isEmpty
    }

    // MARK: Trucos (archivo fusionado + puente en vivo)

    /// Marca de master en el código guardado (ver ModsJuegoView).
    static let marcaMaster = "{master}"

    static func esMaster(_ truco: TrucoJuego) -> Bool {
        // BOM inicial del código guardado (viejo o
        // tocado): importar ya lo quita del archivo,
        // pero guardado escondía la marca {master}
        // —el principal pasaba a depender del
        // interruptor—.
        // Sin quitar el BOM copiando (r87): con
        // dropFirst, un código guardado de megas
        // con BOM se copiaba entero en cada esMaster
        // (los filtros de fusión/huella lo llaman
        // dos veces por truco antes del tope de
        // codigoLimpio). Mirar el prefijo basta.
        guard let codigo = truco.codigo else { return false }
        return codigo.hasPrefix(marcaMaster)
            || codigo.hasPrefix(marcaMasterConBOM)
    }

    private static let marcaMasterConBOM = "\u{FEFF}{master}"

    /// Masters primero en una pasada, con su marca
    /// ya calculada (r94): la fusión, las claves
    /// en vivo y la huella Local hacían dos filter
    /// y una concatenación —tres copias de la
    /// lista— y esMaster tres o cuatro veces por
    /// truco en cada sincronización/render.
    static func mastersPrimero(
        _ trucos: [TrucoJuego]
    ) -> [(truco: TrucoJuego, esMaster: Bool)] {
        var masters: [(TrucoJuego, Bool)] = []
        var normales: [(TrucoJuego, Bool)] = []
        for truco in trucos {
            if esMaster(truco) {
                masters.append((truco, true))
            } else {
                normales.append((truco, false))
            }
        }
        return masters + normales
    }

    static func codigoSinMarca(_ truco: TrucoJuego) -> String {
        guard let crudo = truco.codigo else { return "" }
        // Substring: quitar el BOM no copia el resto
        // (r87, como esMaster); sin marca ni BOM se
        // devuelve tal cual. El BOM se quita también
        // en un truco normal: si no, codigoLimpio
        // descartaba su primera línea de código.
        var codigo = crudo[...]
        let teniaBOM = codigo.hasPrefix("\u{FEFF}")
        if teniaBOM { codigo = codigo.dropFirst() }
        // También CRLF/CR tras la marca: con solo "\n"
        // la marca viajaba en el código y la clave de
        // «ya estaba» no casaba al reimportar.
        if codigo.hasPrefix(marcaMaster) {
            let resto = codigo.dropFirst(marcaMaster.count)
            if resto.hasPrefix("\r\n") {
                return String(resto.dropFirst(2))
            }
            if resto.hasPrefix("\n") || resto.hasPrefix("\r") {
                return String(resto.dropFirst())
            }
            if resto.isEmpty { return "" }
        }
        return teniaBOM ? String(codigo) : crudo
    }

    /// Solo líneas de código hex, como las que importar
    /// acepta. El código guardado se escribía tal cual en el
    /// archivo fusionado y en lo exportado: un código viejo
    /// o tocado con «{otro}» dentro inyectaba un master
    /// siempre activo que nadie importó ni ve en la lista.
    /// Nombre de truco cortado como lo corta el motor:
    /// 127 BYTES UTF-8 sin partir un carácter
    /// (hle_cheats.c CHEAT_NAME_MAX). Cortar a 127
    /// caracteres dejaba nombres Unicode que el motor
    /// truncaba y su clave en .enabled no coincidía:
    /// el truco nunca se encendía.
    static func nombreTrucoCorto(_ nombre: String,
                                 maximo: Int = 127) -> String {
        var salida = ""
        var bytes = 0
        for caracter in nombre {
            // Bytes y escalares contados sin
            // String(caracter) por grafema (r94),
            // parando en el escalar 129.
            var n = 0
            var escalares = 0
            for escalar in caracter.unicodeScalars {
                escalares += 1
                if escalares > 128 { break }
                let v = escalar.value
                n += v < 0x80 ? 1 : v < 0x800 ? 2
                    : v < 0x10000 ? 3 : 4
            }
            if escalares > 128 { break }
            if bytes + n > maximo { break }
            salida.append(caracter)
            bytes += n
        }
        return salida
    }

    /// Nombre que se enseña sin caracteres de formato
    /// invisibles (bidi U+202A–202E/U+2066–2069, marcas
    /// U+200B–200F, U+2060–2064, U+FEFF, U+00AD, U+061C)
    /// ni controles: un truco/mod/sala de un archivo o un
    /// par en la red se pintaba como otro nombre y el
    /// jugador encendía/entrababa en el que no era.
    /// Lista común r50/r51 entera (r52, asignado de UI):
    /// faltaban rellenos hangul U+115F/U+1160, FVS
    /// mongoles U+180B–180D, formato obsoleto
    /// U+206A–206F y anotación interlineal
    /// U+FFF9–FFFB, y un nombre de usuario/Mii/sala con
    /// eso se pintaba disfrazado pese a que kit, packer
    /// y catálogo ya los paraban. Los selectores de
    /// variación U+FE00–FE0F/U+E0100–E01EF siguen aquí
    /// aunque la lista común los deja fuera: en un
    /// nombre visible o clave de truco solo disfrazan.
    static func esInvisible(_ escalar: UnicodeScalar) -> Bool {
        let v = escalar.value
        return (0x200B...0x200F).contains(v)
            || (0x202A...0x202E).contains(v)
            || (0x2060...0x2064).contains(v)
            || (0x2066...0x2069).contains(v)
            || (0x180B...0x180D).contains(v)
            || (0x206A...0x206F).contains(v)
            || (0xFFF9...0xFFFB).contains(v)
            || (0xFE00...0xFE0F).contains(v)
            || (0xE0100...0xE01EF).contains(v)
            || (0xE0020...0xE007F).contains(v)
            || v == 0xFEFF || v == 0x00AD || v == 0x061C
            || v == 0x2028 || v == 0x2029 || v == 0x180E
            || v == 0x034F || v == 0x17B4 || v == 0x17B5
            || v == 0x3164 || v == 0xFFA0 || v == 0xE0001
            || v == 0x115F || v == 0x1160
    }

    static func nombreVisibleSeguro(_ texto: String) -> String {
        // Una pasada (r85): map(String(escalar)).joined()
        // asignaba una cadena por escalar; con un nombre
        // guardado de megas (truco/kit) eran millones de
        // asignaciones en cada exportación/render.
        var salida = ""
        salida.reserveCapacity(min(texto.utf8.count, 8192))
        for escalar in texto.unicodeScalars {
            salida.unicodeScalars.append(
                esInvisible(escalar)
                    || CharacterSet.controlCharacters
                        .contains(escalar)
                    ? " " : escalar)
        }
        return salida
    }

    /// La clave de un truco en el archivo fusionado: sin
    /// corchetes ni controles (un nombre guardado con salto
    /// inyectaba otra cabecera y otra clave en .enabled),
    /// cortada a 127 bytes y única sin distinguir
    /// mayúsculas («Foo»/«foo» son el mismo interruptor en
    /// el motor), con el sufijo « #2» dentro de los 127.
    /// La huella Local la usa igual para contar los bytes
    /// del archivo como la fusión.
    static func claveTruco(nombre: String,
                           usados: [String]) -> String {
        // En flujo y parando a los 127 bytes: un nombre
        // guardado enorme se transformaba entero (varias
        // copias) en cada sincronización y en cada huella,
        // aunque la clave solo usa sus primeros 127 bytes.
        // Sin String(escalar) ni array literal por
        // escalar (r94): cada nombre asignaba una
        // cadena por carácter y el recorte final
        // copiaba la clave. Lo que trimmingCharacters
        // quitaba al final solo pueden ser los « »
        // puestos aquí: todo escalar de .whitespaces
        // es esEspacio y ya entró como « ».
        var limpio = ""
        var bytes = 0
        var examinados = 0
        for escalar in nombre.unicodeScalars {
            examinados += 1
            if examinados > 8192 { break }
            let esEspacio = CharacterSet.whitespaces.contains(escalar)
                || CharacterSet.controlCharacters.contains(escalar)
                || esInvisible(escalar)
            if limpio.isEmpty, esEspacio { continue }
            if esEspacio {
                limpio.append(" ")
                bytes += 1
            } else if escalar.value == 91
                || escalar.value == 93
                || escalar.value == 123
                || escalar.value == 125 {
                limpio.append("_")
                bytes += 1
            } else {
                limpio.unicodeScalars.append(escalar)
                let v = escalar.value
                bytes += v < 0x80 ? 1 : v < 0x800 ? 2
                    : v < 0x10000 ? 3 : 4
            }
            if bytes > 127 { break }
        }
        while limpio.hasSuffix(" ") {
            limpio.removeLast()
        }
        if limpio.isEmpty { limpio = "Truco" }
        limpio = nombreTrucoCorto(limpio)
        // Un primer grafema de más de 128 escalares deja
        // el corte vacío: la cabecera salía «[]» y su
        // código se pegaba al truco anterior en el archivo
        // fusionado (o se perdía), con la clave vacía en
        // .enabled.
        if limpio.isEmpty { limpio = "Truco" }
        var clave = limpio
        var n = 2
        // Conjunto una vez (r94): contains lineal
        // sobre hasta 256 usados por intento.
        let usadosSet = Set(usados)
        while usadosSet.contains(clave.lowercased()) {
            let sufijo = " #\(n)"
            clave = nombreTrucoCorto(
                limpio, maximo: 127 - sufijo.utf8.count) + sufijo
            n += 1
        }
        return clave
    }

    /// Palabras de código de un truco ya limpio. Sin
    /// partir en subcadenas: se cuenta por cada truco en
    /// cada sincronización y en cada clave en vivo.
    static func palabrasCodigo(_ codigo: String) -> Int {
        // Por bytes (r94): el código limpio es hex
        // ASCII y separadores; contar grafemas
        // segmentaba hasta 73 KiB por truco en
        // cada sincronización y huella. «\r\n»
        // como dos separadores suma lo mismo.
        var total = 0
        var largo = 0
        for byte in codigo.utf8 {
            if byte == 32 || byte == 9
                || byte == 10 || byte == 13 {
                total += largo / 8
                largo = 0
            } else {
                largo += 1
            }
        }
        return total + largo / 8
    }

    /// Palabras de un código limpio como enteros, en orden.
    private static func palabrasEnteras(_ codigo: String)
        -> [UInt32] {
        // Por bytes (r94): split en subcadenas y
        // UInt32(radix:) por trozo de 8, dos veces
        // por truco (nulo y no soportado). El
        // código limpio es hex ASCII; un trozo con
        // algo no hex no parseaba entero y se
        // saltaba, igual aquí: el grupo de 8 con
        // un byte no hex no entra.
        var salida: [UInt32] = []
        salida.reserveCapacity(codigo.utf8.count / 9 + 1)
        var valor: UInt32 = 0
        var digitos = 0
        var grupoValido = true
        func cierraGrupo() {
            if digitos > 0, grupoValido {
                salida.append(valor)
            }
            valor = 0
            digitos = 0
            grupoValido = true
        }
        for byte in codigo.utf8 {
            if byte == 32 || byte == 9
                || byte == 10 || byte == 13 {
                cierraGrupo()
                continue
            }
            let digito: UInt32?
            switch byte {
            case 48...57: digito = UInt32(byte - 48)
            case 65...70: digito = UInt32(byte - 55)
            case 97...102: digito = UInt32(byte - 87)
            default: digito = nil
            }
            if let digito {
                valor = (valor << 4) | digito
            } else {
                grupoValido = false
            }
            digitos += 1
            if digitos == 8 { cierraGrupo() }
        }
        cierraGrupo()
        return salida
    }

    /// Solo palabras de fin/else (opcode 2): la cabecera de
    /// grupo de cheatslips ([Item/Misc] sobre 20000000 y su
    /// gemela de cierre sobre 20000001), no un truco
    /// (CheatFile.noop). Entraba como interruptor, ocupaba
    /// una de las 256 plazas del archivo fusionado y su
    /// huella Local no casaba con la del original, que lo
    /// deja fuera de la fusión: con muchos grupos, trucos
    /// de verdad se quedaban fuera por el tope.
    static func esCodigoNulo(_ codigo: String) -> Bool {
        esCodigoNulo(palabras: palabrasEnteras(codigo))
    }

    private static func esCodigoNulo(
        palabras: [UInt32]) -> Bool {
        !palabras.isEmpty
            && palabras.allSatisfy { $0 >> 28 == 2 }
    }

    /// «Restore Code» y afines (CheatFile.restore): el
    /// original lo deja fuera de la fusión porque el motor
    /// pone el código original de vuelta al apagar un
    /// truco. Aquí entraba como interruptor y encenderlo
    /// con los demás encendidos deshacía su código.
    static func esNombreRestaurar(_ nombre: String) -> Bool {
        // \s de Java ([ \t\n\x0B\f\r]), como el patrón
        // RESTORE del original: un nombre guardado
        // «Restore\nCode» entraba en la fusión aquí.
        // Caja solo ASCII: el (?i) de Java no casa
        // «ſ» con «s» y el caseInsensitive de ICU sí,
        // así que un truco «Reſtore Code» se quedaba
        // fuera de la fusión aquí y en el original
        // entra.
        // Sin regex (r93): se compilaba el patrón y
        // se copiaban hasta 8.192 escalares a String
        // por truco en cada sincronización y huella
        // (10.000 trucos). Escáner sobre los mismos
        // 8.192 escalares que claveTruco examina
        // (r83): una frase tras ese punto ni entra
        // en la clave que lee el motor.
        // Alternativas del patrón, sin anclar:
        // restore s+ (the s+)? (original s+)? codes,
        // original s+ codes, codes s+ restore, con
        // codes = code + s opcional.
        let v = Array(nombre.unicodeScalars.prefix(8192))
            .map(\.value)
        func letra(_ i: Int, _ esperada: UInt32) -> Bool {
            guard i < v.count else { return false }
            let c = v[i]
            return c == esperada
                || (c >= 65 && c <= 90 && c + 32 == esperada)
        }
        func palabra(_ i: Int, _ texto: String) -> Int? {
            var j = i
            for b in texto.utf8 {
                guard letra(j, UInt32(b)) else { return nil }
                j += 1
            }
            return j
        }
        func blancos(_ i: Int) -> Int? {
            var j = i
            while j < v.count,
                  [0x20, 0x09, 0x0A, 0x0B, 0x0C, 0x0D]
                      .contains(v[j]) {
                j += 1
            }
            return j > i ? j : nil
        }
        func codes(_ i: Int) -> Bool {
            return palabra(i, "code") != nil
        }
        func trasRestore(_ i: Int) -> Bool {
            // (the s+)? (original s+)? codes, probando
            // las combinaciones como el backtracking.
            var inicios = [i]
            if let j = palabra(i, "the"),
               let k = blancos(j) {
                inicios.append(k)
            }
            for inicio in inicios {
                if codes(inicio) { return true }
                if let j = palabra(inicio, "original"),
                   let k = blancos(j), codes(k) {
                    return true
                }
            }
            return false
        }
        for i in v.indices {
            if let j = palabra(i, "restore"),
               let k = blancos(j), trasRestore(k) {
                return true
            }
            if let j = palabra(i, "original"),
               let k = blancos(j), codes(k) {
                return true
            }
            if let j = palabra(i, "code") {
                // codes: la s opcional puede ser la
                // que abre el hueco o parte de la
                // palabra; «codes restore» y
                // «code restore» valen, «codesrestore»
                // no (sin blancos tras codes).
                let conS = letra(j, 115) ? j + 1 : j
                if let k = blancos(conS),
                   palabra(k, "restore") != nil {
                    return true
                }
            }
        }
        return false
    }

    /// Un opcode, ancho, condición u operando que el motor
    /// no corre (CheatFile.classify, el ins_dec del host):
    /// el original lo deja fuera del archivo fusionado y
    /// aquí ocupaba plaza de las 256 y su interruptor no
    /// hacía nada en silencio. Solo el veredicto, sin la
    /// clase: longitudes y rechazos tal cual classify.
    static func esCodigoNoSoportado(_ codigo: String) -> Bool {
        esCodigoNoSoportado(palabras: palabrasEnteras(codigo))
    }

    private static func esCodigoNoSoportado(
        palabras p: [UInt32]) -> Bool {
        func anchoVale(_ t: UInt32) -> Bool {
            t == 1 || t == 2 || t == 4 || t == 8
        }
        var i = 0
        while i < p.count {
            let w = p[i]
            var op = Int(w >> 28)
            if op >= 0xC { op = (op << 4) | Int((w >> 24) & 0xF) }
            if op >= 0xF0 { op = (op << 4) | Int((w >> 20) & 0xF) }
            let t = (w >> 24) & 0xF
            var len = 1
            var malo = false
            switch op {
            case 0:
                if !anchoVale(t) { malo = true }
                len = t == 8 ? 4 : 3
            case 1:
                let c = (w >> 16) & 0xF
                if !anchoVale(t) || c < 1 || c > 6 { malo = true }
                len = t == 8 ? 4 : 3
            case 2:
                break
            case 3:
                len = ((w >> 24) & 0xF) != 0 ? 1 : 2
            case 4:
                len = 3
            case 5:
                if !anchoVale(t) || ((w >> 12) & 0xF) > 3 {
                    malo = true
                }
                len = 2
            case 6:
                if !anchoVale(t) { malo = true }
                len = 3
            case 7:
                if !anchoVale(t) || ((w >> 12) & 0xF) > 4 {
                    malo = true
                }
                len = 2
            case 8:
                break
            case 9:
                if !anchoVale(t) { malo = true }
                if ((w >> 8) & 0xF) != 0 { len = t == 8 ? 3 : 2 }
            case 0xA:
                let o = (w >> 8) & 0xF
                if !anchoVale(t) || o > 5 { malo = true }
                len = o == 2 || o == 4 || o == 5 ? 2 : 1
            case 0xC0:
                let tt = (w >> 20) & 0xF
                let c = (w >> 16) & 0xF
                let o = (w >> 8) & 0xF
                if !anchoVale(tt) || c < 1 || c > 6 { malo = true }
                if o == 0 || o == 2 { len = 2 }
                else if o == 4 { len = tt == 8 ? 3 : 2 }
                else if o == 1 || o == 3 || o == 5 { len = 1 }
                else { malo = true }
            case 0xC1, 0xC2, 0xC3:
                break
            case 0xC4:
                len = 3
            default:
                malo = true
            }
            if malo || len > p.count - i { return true }
            i += len
        }
        return false
    }

    /// Si un truco entra en el archivo fusionado (y en la
    /// huella y la clave en vivo, que cuentan ese archivo):
    /// un master siempre, como en la fusión del original;
    /// un normal no si es cabecera de grupo, «Restore Code»
    /// o no soportado.
    static func entraEnFusion(nombre: String, codigo: String,
                              esMaster: Bool) -> Bool {
        if esMaster { return true }
        if esNombreRestaurar(nombre) { return false }
        // Palabras parseadas una vez (r94): nulo y
        // no soportado parseaban el código entero
        // cada uno, por truco y sincronización.
        let palabras = palabrasEnteras(codigo)
        return !esCodigoNulo(palabras: palabras)
            && !esCodigoNoSoportado(palabras: palabras)
    }

    static func codigoLimpio(_ truco: TrucoJuego) -> String {
        // Más que un archivo de trucos entero (256 KiB al
        // importar) no es un truco que corra (8192 palabras
        // son ~73 KiB): limpiarlo línea a línea en cada
        // sincronización/huella congelaba con un código
        // guardado de megas.
        guard (truco.codigo?.utf8.count ?? 0) <= 256 * 1024
        else { return "" }
        // En una pasada y sin copiar cada línea: con miles
        // de trucos guardados, sincronizar limpiaba el
        // código de todos (split/map/filter/joined, varias
        // copias por truco) en cada toque de interruptor.
        // Si ya venía limpio se devuelve tal cual.
        let sinMarca = codigoSinMarca(truco)
        var lineas: [Substring] = []
        // CRLF/CR no es «intacto»: devolverlo tal cual
        // dejaba el salto de Windows en el archivo
        // fusionado (bytes de más contra el tope de
        // 4 MiB) y en la huella Local, que parte por
        // espacios y contaba «\\r\\n» dentro de una
        // palabra: dos dispositivos con el mismo truco
        // se rechazaban por el salto de línea guardado.
        var intacto = !sinMarca.contains("\r")
        // CRLF: split(separator: "\n") no corta y el
        // código guardado con saltos de Windows salía
        // vacío entero (ningún truco corría).
        // Trozos sin copiar cada línea (r94):
        // lineasFisicas copiaba cada línea a String
        // y aquí se volvía a envolver en Substring.
        for cruda in ModKits.trozosFisicos(sinMarca) {
            var linea = cruda
            var recortada = false
            while let primero = linea.first,
                  primero == " " || primero == "\t"
                      || primero == "\r" {
                linea = linea.dropFirst()
                recortada = true
            }
            while let ultimo = linea.last,
                  ultimo == " " || ultimo == "\t"
                      || ultimo == "\r" {
                linea = linea.dropLast()
                recortada = true
            }
            // Sin contar grafemas (r91): linea solo
            // pierde espacios/tabs/CR de los extremos
            // de cruda, así que recortada o no es lo
            // mismo que el count de antes sin
            // segmentar la línea entera por truco.
            if recortada { intacto = false }
            var palabras = 0
            var largo = 0
            var valida = !linea.isEmpty
            // Por bytes (r94): una línea válida es
            // hex ASCII y espacios/tabs; un byte no
            // ASCII la invalida igual que el grafema
            // no hex de antes, marca combinante
            // incluida.
            for byte in linea.utf8 {
                if byte == 32 || byte == 9 {
                    if largo > 0 {
                        if largo % 8 != 0 { valida = false; break }
                        palabras += 1
                        largo = 0
                    }
                } else if (byte >= 48 && byte <= 57)
                    || (byte >= 65 && byte <= 70)
                    || (byte >= 97 && byte <= 102) {
                    largo += 1
                } else {
                    valida = false
                    break
                }
            }
            if valida {
                if largo == 0 || largo % 8 != 0 {
                    valida = false
                } else {
                    palabras += 1
                }
            }
            if valida, palabras > 0 {
                lineas.append(linea)
            } else {
                intacto = false
            }
        }
        return intacto ? sinMarca
            : lineas.joined(separator: "\n")
    }

    /// Handle del proceso, abierto una vez: dlopen en
    /// cada toque de interruptor sin dlclose sumaba una
    /// referencia por llamada (como KitsPnk.proceso).
    nonisolated(unsafe) private static let procesoDlopen:
        UnsafeMutableRawPointer? = dlopen(nil, RTLD_NOW)

    /// Puente real en vivo: nxhost_cheat_set del motor
    /// (hle_cheats.c dm_cheat_set, el panel del original).
    /// 1 = aplicado en vivo; 0 = no es un truco con interruptor
    /// (master, roto o apagado en tiempo de ejecución);
    /// -1 = sin esa clave cargada o sin símbolo.
    static func aplicarTrucoEnVivo(nombre: String,
                                   activado: Bool) -> Int32 {
        typealias Fn = @convention(c) (UnsafePointer<CChar>?, Int32)
            -> Int32
        guard let proceso = procesoDlopen,
              let direccion = dlsym(proceso, "nxhost_cheat_set")
        else { return -1 }
        let funcion = unsafeBitCast(direccion, to: Fn.self)
        return nombre.withCString { funcion($0, activado ? 1 : 0) }
    }

    /// La clave con la que un truco quedó en el archivo
    /// fusionado (limpia, cortada a 127 bytes y única con
    /// « #2»), o nil si no entra en él (otro build, sin
    /// código, pasado un tope del motor). El puente en
    /// vivo recibía el nombre crudo guardado: dos trucos
    /// «A[B» y «A_B» se fusionan como «A_B» y «A_B #2»,
    /// y tocar el segundo en juego encendía el primero
    /// en vivo; uno con corchetes o más de 127 bytes no
    /// se encontraba nunca. Sin clave no se llama al
    /// puente: mandar el nombre crudo puede tocar otro.
    static func claveEnVivo(trucoID: String, tienda: Tienda,
                            juegoID: String) -> String? {
        clavesEnVivo(tienda: tienda, juegoID: juegoID)[trucoID]
    }

    /// Todas las claves en vivo en una pasada: apagar
    /// «Trucos activados» en marcha las pide todas y
    /// buscarlas una a una era cuadrático con miles de
    /// trucos guardados. `todas` lleva una clave por
    /// truco que entra en la fusión (sin principales):
    /// el diccionario por id pierde la segunda fila
    /// con id repetido y apagar todos en vivo dejaba
    /// ese truco encendido, aplicando dos veces la
    /// clave del primero.
    private static func clavesEnVivo(tienda: Tienda,
                                     juegoID: String)
        -> [String: String] {
        clavesEnVivoDetalle(tienda: tienda,
                            juegoID: juegoID).porID
    }

    private static func clavesEnVivoDetalle(
        tienda: Tienda, juegoID: String
    ) -> (porID: [String: String], todas: [String]) {
        guard let build = buildTrucos(tienda: tienda,
                                      juegoID: juegoID)
        else { return ([:], []) }
        let trucos = tienda.superficie.trucos.filter {
            $0.juegoID == juegoID
        }.filter { truco in
            guard let declarado = buildDeclarado(
                    nombreArchivo: truco.nombreArchivo)
            else { return true }
            return declarado == build
        }
        let ordenados = mastersPrimero(trucos)
        var usados: [String] = []
        var bytesArchivo = 0
        var claves: [String: String] = [:]
        var todas: [String] = []
        for (truco, esMaster) in ordenados {
            guard usados.count < 256 else { continue }
            let clave = claveTruco(nombre: truco.nombre,
                                   usados: usados)
            let codigo = codigoLimpio(truco)
            guard !codigo.isEmpty,
                  entraEnFusion(nombre: truco.nombre,
                                codigo: codigo,
                                esMaster: esMaster)
            else { continue }
            let cabecera = esMaster
                ? "{\(clave)}" : "[\(clave)]"
            let bytesBloque = cabecera.utf8.count + 1
                + codigo.utf8.count + 1
            guard palabrasCodigo(codigo) <= 8192,
                  bytesArchivo + bytesBloque <= 4 << 20
            else { continue }
            if claves[truco.id] == nil {
                claves[truco.id] = clave
            }
            if !esMaster { todas.append(clave) }
            bytesArchivo += bytesBloque
            usados.append(clave.lowercased())
        }
        return (claves, todas)
    }

    /// Builds principales del pack (pack.tsv, filas
    /// build/mod_build main=<id>, y pack/cheats/<build>.txt),
    /// en el orden en que aparecen en pack.tsv: el primero
    /// es el mismo que lee Local (RoomCompat.mainBuild, la
    /// primera fila main=). Antes mandaba siempre la fila
    /// build aunque mod_build viniera antes, y la fusión
    /// nombraba el archivo con un build y la huella Local
    /// contaba los trucos con el otro: dos dispositivos
    /// iguales se rechazaban, o entraban trucos excluidos.
    /// Sin pack construido,
    /// vacío: el build de un truco importado no vale como
    /// build del juego (antes sí, y un truco de otro build
    /// definía el nombre del archivo fusionado).
    private static let cerrojoBuildsPack = NSLock()
    private static var cacheBuildsPack:
        [String: (sello: String, builds: [String],
                  modulos: [String])] = [:]

    static func buildsDelPack(tienda: Tienda,
                              juegoID: String) -> [String] {
        buildsPack(tienda: tienda, juegoID: juegoID).builds
    }

    /// Builds completos de todos los módulos del pack
    /// (filas build/mod_build <módulo>=<id> de pack.tsv,
    /// no solo main= ni el de pack/cheats/): contra
    /// ellos se juzgan los parches IPS de un mod, como
    /// gameBuilds del original. Solo con el de main, un
    /// parche para otro módulo del mismo juego se
    /// rechazaba como de otra versión, y con el de
    /// cheats/ se rechazaba sin build de verdad.
    static func buildsModulosDelPack(tienda: Tienda,
                                     juegoID: String) -> [String] {
        buildsPack(tienda: tienda, juegoID: juegoID).modulos
    }

    /// Builds y módulos en una llamada (r94):
    /// registrar pedía los dos por separado y
    /// cada llamada repetía stats de pack/
    /// pack.tsv/cheats y la clave de caché.
    static func buildsYModulosDelPack(
        tienda: Tienda, juegoID: String
    ) -> (builds: [String], modulos: [String]) {
        buildsPack(tienda: tienda, juegoID: juegoID)
    }

    private static func buildsPack(tienda: Tienda,
                                   juegoID: String)
        -> (builds: [String], modulos: [String]) {
        func esHex(_ texto: some StringProtocol,
                   minimo: Int, maximo: Int) -> Bool {
            // Bytes (r91): contar grafemas recorría
            // un id de pack.tsv de hasta 1 MiB por
            // fila; el válido es hex ASCII. Rango,
            // no Array(16...64) creado por fila
            // (r94).
            let n = texto.utf8.count
            return n >= minimo && n <= maximo
                && texto.utf8.allSatisfy {
                    ($0 >= 48 && $0 <= 57)
                        || ($0 >= 65 && $0 <= 70)
                        || ($0 >= 97 && $0 <= 102)
                }
        }
        var salida: [String] = []
        var modulos: [String] = []
        // Conjuntos paralelos, orden intacto: deduplicar
        // con contains lineal era cuadrático con los
        // 100.000 candidatos <build>.txt que admite
        // pack/cheats/ (5·10^9 comparaciones) y con las
        // ~14.000 filas de módulo de pack.tsv, en cada
        // sincronización que cambiara el sello (r65).
        var salidaVista: Set<String> = []
        var modulosVistos: Set<String> = []
        // Ids ya validados hex ASCII: mayúsculas
        // por bytes, no el uppercased Unicode
        // (r94).
        func anade(_ id: some StringProtocol) {
            let corto = mayusculasASCII(
                String(id.prefix(16)))
            if salidaVista.insert(corto).inserted {
                salida.append(corto)
            }
        }
        func anadeModulo(_ id: some StringProtocol) {
            let entero = mayusculasASCII(String(id))
            if modulosVistos.insert(entero).inserted {
                modulos.append(entero)
            }
        }
        guard let pack = RutasJuego.pack(titleID: juegoID),
              // Gemelo de ofreceLocal/archivoEnPack (r80):
              // pack, ancestro, pack.tsv o cheats/ como
              // enlace daba los builds de otra carpeta a
              // la fusión de trucos y la puerta IPS, antes
              // de que preparar rechazara el pack enlazado.
              RutasJuego.packSinEnlaces(pack),
              !PartidasJuegoView.esEnlace(
                  pack.appendingPathComponent("pack.tsv")),
              !PartidasJuegoView.esEnlace(
                  pack.appendingPathComponent("cheats"))
        else { return ([], []) }
        // Cacheado por el sello de pack.tsv y de la
        // carpeta cheats/: importar 500 archivos de
        // trucos lo pedía 500 veces y cada vez releía
        // pack.tsv (hasta 1 MiB) y enumeraba cheats/.
        let cheatsDir = pack.appendingPathComponent(
            "cheats", isDirectory: true)
        func selloDe(_ url: URL) -> String {
            // Creación también (r83): pack.tsv/cheats
            // restaurados con tamaño/mtime servían los
            // builds anteriores a trucos y puerta IPS.
            let v = try? url.resourceValues(forKeys: [
                .fileSizeKey, .contentModificationDateKey,
                .creationDateKey])
            return "\(v?.fileSize ?? -1)\u{1}"
                + "\(v?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
                + "\u{1}\((v?.creationDate?.timeIntervalSince1970) ?? 0)"
        }
        let sello = selloDe(pack.appendingPathComponent("pack.tsv"))
            + "\u{1}" + selloDe(cheatsDir)
        cerrojoBuildsPack.lock()
        if let guardado = cacheBuildsPack[pack.path],
           guardado.sello == sello {
            cerrojoBuildsPack.unlock()
            return (guardado.builds, guardado.modulos)
        }
        cerrojoBuildsPack.unlock()
        // Acotado: pack.tsv vive en Documents, visible en
        // Archivos, y se lee en cada sincronización.
        let textoCrudo = pack.appendingPathComponent("pack.tsv")
            .datosSiNoPasaDe(1 << 20)
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        // BOM: la primera fila build/main= se perdía y
        // no había build para trucos ni puerta de parches.
        let texto = textoCrudo.hasPrefix("\u{FEFF}")
            ? String(textoCrudo.dropFirst()) : textoCrudo
        var primeraFilaMain = true
        var mainRoto = false
        // CRLF: split(separator: "\n") no corta y el
        // pack.tsv entero era una fila inválida, sin
        // build para trucos ni puerta de parches.
        for linea in ModKits.trozosFisicos(texto) {
            // La fila main= exacta de RoomCompat.mainBuild,
            // como en Local (r48): prefijo literal y el id
            // es todo lo que sigue al primer «=», recortado
            // con trim() de Java. Partir por tabs omitiendo
            // vacíos aceptaba «build\t\tmain=<id>» (que el
            // original salta) y «build\tmain=<id>\textra»
            // (que lo invalida y manda), y un NBSP tras el
            // id se recortaba aquí y allí lo invalida: la
            // fusión nombraba el archivo con un build que
            // Local no veía.
            if linea.hasPrefix("build\tmain=")
                || linea.hasPrefix("mod_build\tmain=") {
                let id = linea.firstIndex(of: "=").map {
                    ModKits.recortarJavaTrozo(
                        linea[linea.index(after: $0)...])
                } ?? ""
                if esHex(id, minimo: 16, maximo: 64) {
                    anadeModulo(id)
                    if !mainRoto { anade(id) }
                } else if primeraFilaMain {
                    mainRoto = true
                }
                primeraFilaMain = false
                continue
            }
            // maxSplits (r66): solo se usan los dos
            // primeros campos; el segundo queda exacto
            // y los extra no se materializan.
            // Sin copiar campos (r94): split+map
            // copiaba cada campo de cada fila de
            // pack.tsv antes de saber si era build.
            let partes = linea.split(separator: "\t",
                                     maxSplits: 2)
            guard partes.count >= 2,
                  partes[0] == "build" || partes[0] == "mod_build",
                  let igual = partes[1].firstIndex(of: "=")
            else { continue }
            let modulo = partes[1][..<igual]
            // Una fila main que no es la exacta (tab vacío
            // antes de main=) no es la fila main del
            // original: no manda ni bloquea a la siguiente.
            guard modulo != "main" else { continue }
            let id = ModKits.recortarJavaTrozo(
                partes[1][partes[1].index(after: igual)...])
            guard esHex(id, minimo: 16, maximo: 64)
            else { continue }
            anadeModulo(id)
        }
        // Solo candidatos <build>.txt, filtrados al
        // enumerar: con el tope sobre todos los archivos,
        // 4.096 notas antes que el <build>.txt en el orden
        // de enumeración lo dejaban fuera y la fusión
        // corría sin build (r44). El tope de examinados
        // acota una carpeta patológica sin esconder el
        // build tras archivos que no son candidatos.
        var candidatos: [String] = []
        var examinados = 0
        let enumeradorCheats = FileManager.default.enumerator(
            at: cheatsDir,
            includingPropertiesForKeys: [.isRegularFileKey])
        while examinados < 100_000,
              let archivo = enumeradorCheats?.nextObject() as? URL {
            examinados += 1
            enumeradorCheats?.skipDescendants()
            // Carpeta «<build>.txt» tapaba el real (r57).
            guard archivo.pathExtension.lowercased() == "txt",
                  !PartidasJuegoView.esEnlace(archivo),
                  (try? archivo.resourceValues(
                      forKeys: [.isRegularFileKey]))?
                      .isRegularFile == true
            else { continue }
            let stem = archivo.deletingPathExtension()
                .lastPathComponent
            if stem.utf8.count == 16
                || stem.utf8.count == 32,
               esHex(stem, minimo: 16, maximo: 32) {
                candidatos.append(stem)
            }
        }
        // Ordenados por nombre: sin fila main= manda el
        // primero de pack/cheats/ y el orden de enumerar
        // no es un orden; Local (buildDelPack) elige el
        // mismo o la huella contaba unos trucos y la
        // fusión corría otros.
        for stem in candidatos.sorted() { anade(stem) }
        cerrojoBuildsPack.lock()
        if cacheBuildsPack.count > 64 {
            cacheBuildsPack.removeAll()
        }
        cacheBuildsPack[pack.path] = (sello, salida, modulos)
        cerrojoBuildsPack.unlock()
        return (salida, modulos)
    }

    /// El build que un archivo de trucos declara, como
    /// Cheats.buildOf: el nombre <build>.txt (16 o 32 hex)
    /// o su primera línea no vacía «build <id>». Nil si no
    /// declara ninguno.
    static func buildDeclarado(nombreArchivo: String?,
                               texto: String? = nil) -> String? {
        // Nombre de longitud real (r90): el guardado
        // puede ser de megas y se bajaba a minúsculas
        // entero y se contaba en grafemas por truco
        // en la huella, las claves en vivo, la fusión
        // y la exportación, aunque un «<build>.txt»
        // que declara son 20 o 36 bytes hex ASCII y
        // uno más largo no puede declarar por el
        // nombre (sigue pudiendo por el texto).
        if let nombreArchivo,
           nombreArchivo.utf8.count <= 36 {
            // Solo «<build>.txt» declara por el nombre, como
            // Cheats.buildOf: quitar cualquier extensión
            // hacía declarar a un «<otro build>.dat» con su
            // línea «build» correcta, y se rechazaba o se
            // excluía de la fusión por un build que el
            // archivo no decía.
            let stem = nombreArchivo.lowercased().hasSuffix(".txt")
                ? String(nombreArchivo.dropLast(4))
                : nombreArchivo
            if [16, 32].contains(stem.count),
               stem.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
                return String(stem.prefix(16)).uppercased()
            }
        }
        guard let textoCrudo = texto else { return nil }
        // BOM: «build <id>» en la primera línea no se
        // veía si el llamador no lo quitó antes.
        // Substring: quitarlo no copia el archivo.
        var resto = textoCrudo[...]
        if resto.hasPrefix("\u{FEFF}") {
            resto = resto.dropFirst()
        }
        // Solo la primera línea no vacía manda y
        // lineasFisicas materializaba el archivo
        // entero línea a línea (r90); se corta por
        // CRLF/CR/LF como ella, parando en esa línea.
        while true {
            let corte = resto.firstIndex(where: {
                $0 == "\n" || $0 == "\r" || $0 == "\r\n"
            })
            let linea = corte.map { String(resto[..<$0]) }
                ?? String(resto)
            // trim() y \s de Java, como Cheats.buildOf:
            // con VT/FF antes de «build» o entre «build»
            // y el id, el original lo lee y aquí el
            // archivo no declaraba build.
            let limpia = ModKits.recortarJava(linea)
            if !limpia.isEmpty {
                // Sin copiar las partes: un token de
                // la primera línea se copiaba entero
                // antes de contarlas, y «build» en
                // minúsculas solo puede salir de ≤20
                // bytes (5 escalares de salida).
                let partes = limpia.split(whereSeparator: {
                    $0 == " " || $0 == "\t" || $0 == "\u{0B}"
                        || $0 == "\u{0C}" || $0 == "\r"
                })
                guard partes.count == 2,
                      partes[0].utf8.count <= 20,
                      partes[0].lowercased() == "build",
                      partes[1].utf8.count >= 16,
                      partes[1].allSatisfy({
                          $0.isASCII && $0.isHexDigit
                      })
                else { return nil }
                return String(partes[1].prefix(16)).uppercased()
            }
            guard let corte else { return nil }
            resto = resto[resto.index(after: corte)...]
        }
    }

    private static func buildTrucos(tienda: Tienda,
                                    juegoID: String) -> String? {
        buildsDelPack(tienda: tienda, juegoID: juegoID).first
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
        // Igual que en mods: el juegoID nombra la carpeta y
        // ahí se borran .txt/.enabled de otros builds.
        guard PartidasJuegoView.componenteSeguro(juegoID) else {
            return "El identificador de este juego no es válido: "
                + "los trucos no se escriben."
        }
        // Con este juego en marcha no se escribe la pareja:
        // el motor reescribe <build>.enabled desde su cola
        // de archivos al tocar un truco en vivo (y al
        // dispararse uno de una pasada), con el estado que
        // cargó al arrancar. Esa escritura encolada podía
        // aterrizar DESPUÉS de la nuestra y resucitar
        // interruptores apagados aquí (o borrar los de
        // trucos importados tras arrancar, o encender otro
        // por clave «#2» tras reordenar): «Apagar todos» en
        // el panel dejaba trucos encendidos al próximo
        // arranque aunque la lista dijera apagados. El
        // cambio queda guardado en la lista y la
        // sincronización de antes de jugar (tras reabrir
        // Peanuts, como los mods) escribe la pareja antes
        // de que el motor la lea; en vivo manda el puente.
        guard ArranqueJuego.juegoEnMarchaID != juegoID else {
            // Apagar «Trucos activados» en marcha sí tiene
            // efecto en vivo: sin esto el interruptor decía
            // apagado y cada truco encendido seguía
            // corriendo (y tocar uno lo encendía en vivo)
            // hasta reabrir Peanuts. Se apagan por el
            // puente; los principales no tienen interruptor
            // en vivo y quedan hasta el próximo arranque.
            if tienda.ajustesDeJuego(id: juegoID)?
                .wrappedValue.trucosActivados == false {
                var apagados = 0
                // Una clave por truco de la fusión, no
                // por id: con id repetido el diccionario
                // apagaba dos veces el primero y el
                // segundo seguía encendido en vivo.
                for clave in clavesEnVivoDetalle(
                    tienda: tienda, juegoID: juegoID).todas {
                    if aplicarTrucoEnVivo(
                        nombre: clave, activado: false) == 1 {
                        apagados += 1
                    }
                }
                return "«Trucos activados» está apagado: "
                    + "\(apagados) truco(s) se han apagado en vivo "
                    + "por el puente del motor; los principales, "
                    + "si los hay, quedan hasta el próximo "
                    + "arranque. El archivo se sincroniza al "
                    + "jugar tras reabrir Peanuts."
            }
            return "El juego está en marcha: los trucos no se "
                + "reescriben bajo el motor; el cambio queda "
                + "guardado y se aplica al jugar tras reabrir "
                + "Peanuts."
        }
        guard let base = RutasJuego.base else {
            return "Sin carpeta de datos: los trucos no se pueden "
                + "escribir para el motor."
        }
        let carpeta = base.appendingPathComponent(
            "root/cheats/\(juegoID)", isDirectory: true)
        // Carpeta de trucos como enlace: ahí se escriben el
        // .txt/.enabled y se borran los de otros builds;
        // apuntando a otra carpeta borraba sus .txt.
        guard !PartidasJuegoView.esEnlace(carpeta),
              !PartidasJuegoView.esEnlace(
                  base.appendingPathComponent(
                      "root/cheats", isDirectory: true)),
              !PartidasJuegoView.esEnlace(
                  base.appendingPathComponent(
                      "root", isDirectory: true)) else {
            return "No se pudieron escribir los trucos para el "
                + "motor: la carpeta de trucos es un enlace "
                + "simbólico."
        }
        // El fusionado se rehace desde la lista guardada
        // en cada sincronización: fuera de la copia de
        // seguridad (la lista sí va en el estado). Se
        // marca también la carpeta que ya hubiera de
        // antes, aunque esta vez no se escriba nada
        // (apagado, sin trucos o sin build).
        RutasJuego.excluirDeCopia(carpeta)
        let trucosGuardados = tienda.superficie.trucos.filter {
            $0.juegoID == juegoID
        }
        let ajustes = tienda.ajustesDeJuego(id: juegoID)
        let encendidos = ajustes?.wrappedValue.trucosActivados ?? true
        let build = buildTrucos(tienda: tienda, juegoID: juegoID)
        // Un truco guardado que declara otro build (de una
        // versión anterior del juego, o importado antes de
        // esta puerta) no se fusiona en el archivo de este
        // build: escribiría en las direcciones de otra
        // versión. Sin build declarado no se puede saber y
        // se queda, como hasta ahora.
        let trucos = trucosGuardados.filter { truco in
            guard let build,
                  let declarado = buildDeclarado(
                      nombreArchivo: truco.nombreArchivo)
            else { return true }
            return declarado == build
        }
        let excluidos = trucosGuardados.count - trucos.count
        var quitarLinea = true
        var estado: String
        if !encendidos {
            estado = "«Trucos activados» está apagado: DM_CHEATS no se "
                + "emite y ningún truco (ni los principales) se aplica "
                + "desde el próximo arranque."
        // trucos, no trucosActuales (r93): ese nombre
        // solo existía en la vista y aquí no
        // compilaba; el vacío que manda es el de la
        // fusión ya filtrada por build.
        } else if trucos.isEmpty {
            estado = excluidos > 0
                ? "Los trucos guardados son de otro build del "
                    + "juego: no se aplican a este."
                : "Sin trucos importados: DM_CHEATS no se emite."
        } else if build == nil {
            estado = "Trucos guardados, pero aún no se aplican: falta "
                + "el build del pack (construye el juego) para nombrar "
                + "el archivo que el motor busca."
        } else if let build {
            do {
                try FileManager.default.createDirectory(
                    at: carpeta, withIntermediateDirectories: true)
                RutasJuego.excluirDeCopia(carpeta)
                // Masters primero, como la fusión del original;
                // claves únicas «Nombre #2» también para datos viejos.
                var usados: [String] = []
                var lineas: [String] = []
                var activos: [String] = []
                var fueraPorTope = 0
                var bytesArchivo = 0
                let ordenados = mastersPrimero(trucos)
                for (truco, esMaster) in ordenados {
                    // Topes del motor (hle_cheats.c): 256
                    // trucos por archivo y 8192 palabras por
                    // truco. Pasados, el motor saltaba el
                    // resto en silencio (o las líneas que
                    // sobraban, dejando medio truco corriendo)
                    // y la lista enseñaba interruptores que
                    // no hacían nada. Fuera y dicho. El de 256
                    // va antes de limpiar el código: con
                    // miles de trucos guardados se limpiaba el
                    // código de todos en cada sincronización.
                    guard usados.count < 256 else {
                        fueraPorTope += 1
                        continue
                    }
                    let clave = claveTruco(
                        nombre: truco.nombre, usados: usados)
                    let codigo = codigoLimpio(truco)
                    // Sin código hex no es un truco: una
                    // cabecera vacía en el archivo y su clave
                    // en .enabled fingían un interruptor.
                    // Y una cabecera de grupo, un «Restore
                    // Code» o un no soportado tampoco entra
                    // (entraEnFusion): ocupaban plaza de
                    // las 256 y trucos de verdad se quedaban
                    // fuera por el tope.
                    guard !codigo.isEmpty,
                          entraEnFusion(
                              nombre: truco.nombre,
                              codigo: codigo,
                              esMaster: esMaster)
                    else { continue }
                    // Y 4 MiB el archivo entero (FILE_MAX):
                    // más grande no es un archivo de trucos
                    // para el motor y no corre ninguno,
                    // aunque cada importado pese 256 KiB y
                    // entre varios se pase del tope.
                    let cabecera = esMaster
                        ? "{\(clave)}" : "[\(clave)]"
                    let bytesBloque = cabecera.utf8.count + 1
                        + codigo.utf8.count + 1
                    guard palabrasCodigo(codigo) <= 8192,
                          bytesArchivo + bytesBloque <= 4 << 20
                    else {
                        fueraPorTope += 1
                        continue
                    }
                    bytesArchivo += bytesBloque
                    usados.append(clave.lowercased())
                    lineas.append(cabecera)
                    lineas.append(codigo)
                    if !esMaster, truco.activado {
                        activos.append(clave)
                    }
                }
                // Sin ningún truco que entre (p. ej. el
                // único guardado pasa de 8192 palabras, que
                // importar admite: 8193 palabras son 73 KiB
                // de los 256 KiB del archivo) no es un fallo
                // de escritura: se escribe la pareja vacía
                // y no se emite DM_CHEATS, sin bloquear el
                // arranque. Antes lanzaba y el estado «No
                // se pudieron escribir…» impedía jugar
                // aunque el truco estuviera apagado (r72).
                // Los dos archivos van juntos: si .enabled
                // falla tras escribir .txt, el motor leía
                // trucos nuevos con interruptores viejos y el
                // aviso decía que no se había escrito nada.
                let urlTxt = carpeta
                    .appendingPathComponent("\(build).txt")
                let urlEnabled = carpeta
                    .appendingPathComponent("\(build).enabled")
                let nuevoTxt = lineas.isEmpty ? Data() : Data(
                    (lineas.joined(separator: "\n") + "\n").utf8)
                let nuevoEnabled = Data(
                    (activos.isEmpty ? ""
                     : activos.joined(separator: "\n") + "\n").utf8)
                // El anterior solo para reponerlo si algo
                // falla, y acotado a lo que el motor lee
                // (4 MiB el .txt, 256 claves el .enabled):
                // cargarlo a 64 MiB por archivo en cada
                // sincronización (abrir la pantalla, tocar
                // un interruptor en juego, jugar) era memoria
                // regalada en LiveContainer. Uno mayor no
                // corre en el motor: se sustituye y, si la
                // pareja falla, se retira en vez de reponerse.
                let txtAnterior = urlTxt.datosSiNoPasaDe(4 << 20)
                let enabledAnterior = urlEnabled
                    .datosSiNoPasaDe(256 << 10)
                do {
                    // Solo lo que cambió: tocar un interruptor
                    // reescribía el .txt entero (hasta 4 MiB)
                    // aunque solo cambiara el .enabled, y
                    // abrir la pantalla o jugar reescribía los
                    // dos sin haber tocado nada.
                    if txtAnterior != nuevoTxt {
                        // Corte entre los dos archivos: con el
                        // .enabled viejo sobre el .txt nuevo,
                        // una clave repetida («Nombre #2» al
                        // reordenar o reimportar) encendía
                        // otro truco en el próximo arranque.
                        // Vaciarlo antes deja, si la app muere
                        // a mitad, trucos sin encender en vez
                        // de trucos cambiados; los master no
                        // dependen del .enabled.
                        if enabledAnterior != Data() {
                            try Data().write(to: urlEnabled,
                                             options: .atomic)
                        }
                        try nuevoTxt.write(to: urlTxt,
                                           options: .atomic)
                    }
                    if enabledAnterior != nuevoEnabled
                        || txtAnterior != nuevoTxt {
                        try nuevoEnabled.write(to: urlEnabled,
                                               options: .atomic)
                    }
                } catch {
                    if let txtAnterior {
                        try? txtAnterior.write(
                            to: urlTxt, options: .atomic)
                    } else {
                        // Solo archivo: una carpeta
                        // «<build>.txt» plantada se borraba
                        // recursiva en el rollback (r56,
                        // gemelo r55-ui).
                        _ = borrarSoloArchivo(urlTxt)
                    }
                    if let enabledAnterior {
                        try? enabledAnterior.write(
                            to: urlEnabled, options: .atomic)
                    } else {
                        _ = borrarSoloArchivo(urlEnabled)
                    }
                    throw error
                }
                // Los de otro build se van, como Cheats.merge:
                // un .enabled viejo resucitaba al volver el
                // build anterior.
                let enumeradorCarpeta = FileManager.default
                    .enumerator(at: carpeta,
                                includingPropertiesForKeys: nil)
                var examinadosCarpeta = 0
                // El actual se reconoce plegado, como
                // APFS: creado como «<build>.TXT» o con
                // el build en minúsculas es el mismo
                // archivo que urlTxt/urlEnabled, y con
                // el nombre exacto la limpieza lo
                // borraba tras no reescribirlo por
                // «solo lo que cambió», emitiendo
                // DM_CHEATS sin su .txt/.enabled (r64).
                // Claves una sola vez y extensión antes
                // que resourceValues: por hijo se plegaban
                // tres nombres y se hacía stat aunque no
                // fuera .txt/.enabled. Y el tope sube a
                // 100.000 examinados, como el resto de
                // enumeraciones: con 4.096, un .enabled
                // de otro build tras miles de archivos
                // ajenos quedaba sin borrar y resucitaba
                // al volver ese build (r65).
                let claveTxt = ModKits.claveAPFS("\(build).txt")
                let claveEnabled = ModKits.claveAPFS(
                    "\(build).enabled")
                while let hijo = enumeradorCarpeta?.nextObject()
                        as? URL {
                    enumeradorCarpeta?.skipDescendants()
                    examinadosCarpeta += 1
                    if examinadosCarpeta > 100_000 { break }
                    let extensionHijo = hijo.pathExtension
                        .lowercased()
                    guard extensionHijo == "txt"
                            || extensionHijo == "enabled"
                    else { continue }
                    let claveHijo = ModKits.claveAPFS(
                        hijo.lastPathComponent)
                    guard claveHijo != claveTxt,
                          claveHijo != claveEnabled
                    else { continue }
                    // Solo archivos regulares que no sean
                    // enlace: una carpeta «otro.txt» se
                    // borraba recursiva entera por extensión.
                    let valoresHijo = try? hijo.resourceValues(
                        forKeys: [.isRegularFileKey,
                                  .isSymbolicLinkKey])
                    if valoresHijo?.isRegularFile == true,
                       valoresHijo?.isSymbolicLink != true {
                        try? FileManager.default.removeItem(at: hijo)
                    }
                }
                // Con la pareja vacía nuestra línea se
                // retira (quitarLinea sigue true) y un
                // DM_CHEATS manual ya no resucita la
                // pareja vieja de esta carpeta.
                quitarLinea = lineas.isEmpty
                estado = lineas.isEmpty
                    ? "Ningún truco guardado entra en el archivo "
                        + "del motor (sin código aplicable o fuera "
                        + "de los topes): DM_CHEATS no se emite."
                    : "DM_CHEATS apunta a los trucos de este juego "
                        + "(build \(build)): el motor los lee al "
                        + "arrancar, desde el próximo arranque."
                if fueraPorTope > 0 {
                    estado += " \(fueraPorTope) truco(s) no entran: "
                        + "el motor admite 256 por archivo, 8192 "
                        + "palabras por truco y 4 MiB el archivo."
                }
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
            // Solo «\n» como en emitir (r70).
            var lineas = ModKits.trozosEnv(
                ajustes.wrappedValue.entornoExtra)
            var manual = false
            // Plegado del juego una vez (r90): se
            // plegaba por línea DM_CHEATS, y el
            // segmento —que puede ser de megas en una
            // línea manual— hasta cuatro veces.
            // Acotado (r91), como en emitir: un
            // juegoID/segmento de megas se plegaba
            // entero por línea DM_CHEATS; la carpeta
            // de trucos no pasa de 255 bytes.
            let juegoPlegado: String? =
                juegoID.utf8.count <= 1024
                ? ModKits.plegadoAPFS(juegoID) : nil
            let lineasAntes = lineas.count
            lineas = lineas.filter { linea in
                // Sin quitar el BOM, como en emitir: esa
                // línea no manda al arrancar (r45).
                let limpia = ModKits.recortarJavaTrozo(linea)
                guard let valor = valorEnv(
                        limpia, clave: "DM_CHEATS")
                else { return true }
                // Nuestra también con el id de antes de la
                // migración (SINID-… u otra caja), como en
                // emitir: si no, contaba como manual y los
                // trucos de ese juego no se emitían nunca
                // más, con la carpeta del id retirado
                // mandando al arrancar.
                let segmento = valor.range(
                    of: "root/cheats/", options: .backwards)
                    .map { String(valor[$0.upperBound...]) }
                // SINID- como componente único: una manual
                // a root/cheats/SINID-…/subcarpeta contaba
                // como nuestra por el prefijo y se retiraba.
                let segmentoPlegado = segmento.flatMap {
                    $0.utf8.count <= 1024
                        ? ModKits.plegadoAPFS($0) : nil
                }
                if let segmento, let segmentoPlegado,
                   segmentoPlegado == juegoPlegado
                       || (segmentoPlegado
                           .hasPrefix("sinid-")
                           && PartidasJuegoView
                               .componenteSeguro(segmento)) {
                    // Nunca el id vivo: un SINID-… puede
                    // ser el juegoID de hoy (sin title ID
                    // detectado) y borrar su carpeta se
                    // llevaba el <build>.txt/.enabled
                    // recién escritos, emitiendo DM_CHEATS
                    // a una carpeta ya borrada. Misma
                    // guarda que emitir con el staging.
                    if segmentoPlegado.hasPrefix("sinid-"),
                       segmentoPlegado != juegoPlegado,
                       PartidasJuegoView
                           .componenteSeguro(segmento) {
                        let vieja = base.appendingPathComponent(
                            "root/cheats/\(segmento)",
                            isDirectory: true)
                        if !PartidasJuegoView.esEnlace(vieja) {
                            try? FileManager.default
                                .removeItem(at: vieja)
                        }
                    }
                    return false
                }
                manual = true
                return true
            }
            // Manual fuera del entorno extra también manda
            // (interruptores/env.txt antes, env-<title
            // ID>.txt después): sin esto nuestra línea lo
            // pisaba o era pisada diciendo «apunta a los
            // trucos de este juego».
            if manualFueraDelEntornoExtra(
                clave: "DM_CHEATS", tienda: tienda,
                juegoID: juegoID) != nil {
                manual = true
            }
            if manual, !quitarLinea {
                // Acotado (r91): el estado retenía y
                // enseñaba un juegoID de megas entero.
                estado = "Trucos escritos en root/cheats/"
                    + "\(textoAcotado(juegoID, maximo: 64)), "
                    + "pero tu DM_CHEATS manual (entorno extra, "
                    + "interruptores o archivo env) manda al "
                    + "arrancar y no se ha pisado."
            } else if manual {
                estado += " Tu DM_CHEATS manual (entorno extra, "
                    + "interruptores o archivo env) manda al "
                    + "arrancar y no se ha pisado."
            }
            var cambio = lineas.count != lineasAntes
            if !manual, !quitarLinea {
                lineas.append(Substring(
                    "DM_CHEATS=\(carpeta.path)"))
                cambio = true
            }
            if let nuevo = ModKits.reescribirEnv(
                lineas, cambio: cambio,
                original: ajustes.wrappedValue.entornoExtra) {
                ajustes.wrappedValue.entornoExtra = nuevo
            }
        } else if !quitarLinea {
            estado = "Trucos escritos, pero este juego no está en la "
                + "biblioteca y no hay entorno extra donde emitir "
                + "DM_CHEATS: aún no se aplican."
        }
        if excluidos > 0, !trucos.isEmpty {
            estado += " \(excluidos) truco(s) guardado(s) de otro "
                + "build no se aplican a este."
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
    @State private var exportandoTrucos = false
    // Sin valor inicial con IO: el inicializador de
    // @State se evalúa en cada init de la vista y
    // libroGuardado lee y analiza la lista (hasta 1 MiB)
    // aunque SwiftUI descarte el valor. Se carga una vez
    // al aparecer.
    @State private var libroKits: ModKits.Libro?
    // Qué juego se está viendo con este estado: SwiftUI
    // reutiliza el @State al salir de un juego y entrar
    // en otro en la misma posición, y la comprobación de
    // kits en curso del juego anterior pintaba su
    // catálogo y su aviso en el nuevo al terminar.
    @State private var juegoVisibleID: String?
    // Catálogo y kits en disco, calculados al aparecer y
    // al comprobar: en el cuerpo, cada render reanalizaba
    // la lista (regex por entrada) y leía/hasheaba cada
    // kit para decir si está aquí.
    @State private var entradasCatalogo: [ModKits.EntradaCatalogo] = []
    @State private var kitsAqui: Set<String> = []
    // Kits de este juego, calculados al refrescar
    // (r94): la sección filtraba el libro entero
    // —miles de kits— en cada render.
    @State private var kitsDeEsteJuego: [ModKits.Kit] = []

    private var mods: [ModJuego] {
        tienda.superficie.mods.filter { $0.juegoID == juegoID }
    }
    private var trucos: [TrucoJuego] {
        tienda.superficie.trucos.filter { $0.juegoID == juegoID }
    }

    var body: some View {
        // Índices globales por posición una vez: el get
        // de cada interruptor recorría la lista entera
        // (10.000 filas × 10.000 en cada render). Por
        // posición y no por id: con un id repetido en
        // este juego (datos viejos), el interruptor y
        // el valor de la segunda fila enseñaban y
        // tocaban la primera, así que encender el
        // segundo mod/truco encendía el otro. La
        // identidad del ForEach también es la posición,
        // que con id repetido SwiftUI reutilizaba la
        // fila equivocada.
        var indicesMod: [Int] = []
        for (i, mod) in tienda.superficie.mods.enumerated()
        where mod.juegoID == juegoID {
            indicesMod.append(i)
        }
        var indicesTruco: [Int] = []
        for (i, truco) in tienda.superficie.trucos.enumerated()
        where truco.juegoID == juegoID {
            indicesTruco.append(i)
        }
        // Sin copias por render (r93): r92 dejó una
        // pasada, pero map copiaba los hasta 10.000
        // mods y trucos a arrays nuevos y el
        // ForEach los volvía a copiar enumerados;
        // las filas salen de los índices globales.
        // Y «trucos.isEmpty» de abajo refiltraba los
        // 10.000 pese a tener indicesTruco.
        func globalMod(_ posicion: Int) -> Int? {
            guard posicion >= 0,
                  posicion < indicesMod.count else { return nil }
            let i = indicesMod[posicion]
            return tienda.superficie.mods.indices.contains(i)
                && tienda.superficie.mods[i].juegoID == juegoID
                ? i : nil
        }
        func globalTruco(_ posicion: Int) -> Int? {
            guard posicion >= 0,
                  posicion < indicesTruco.count else { return nil }
            let i = indicesTruco[posicion]
            return tienda.superficie.trucos.indices.contains(i)
                && tienda.superficie.trucos[i].juegoID == juegoID
                ? i : nil
        }
        return Form {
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
                if indicesMod.isEmpty {
                    Text("Ningún mod añadido todavía.")
                        .foregroundStyle(.secondary)
                }
                ForEach(indicesMod.indices,
                        id: \.self) { posicion in
                    let mod = tienda.superficie
                        .mods[indicesMod[posicion]]
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mod.nombre)
                            Text(detalleMod(mod))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("", isOn: Binding<Bool>(
                            get: { globalMod(posicion).map {
                                tienda.superficie.mods[$0].activado
                            } ?? false },
                            set: { nuevo in
                                if let i = globalMod(posicion) {
                                    tienda.superficie.mods[i]
                                        .activado = nuevo
                                }
                                sincronizarMods()
                            }))
                        .labelsHidden()
                        .accessibilityLabel("Activar mod \(mod.nombre)")
                    }
                }
                .onDelete { indices in
                    // Solo las filas elegidas: borrar por id
                    // se llevaba también un mod de otro
                    // juego con el id repetido en datos
                    // viejos, sin que el gesto lo dijera.
                    // remove(atOffsets:) (r94):
                    // remove(at:) por fila desplazaba
                    // la lista entera por cada borrado.
                    var vistos = 0
                    var globales = IndexSet()
                    for (i, mod)
                        in tienda.superficie.mods.enumerated()
                    where mod.juegoID == juegoID {
                        if indices.contains(vistos) {
                            globales.insert(i)
                        }
                        vistos += 1
                    }
                    tienda.superficie.mods
                        .remove(atOffsets: globales)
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
                     + "el próximo arranque. El código (exefs o "
                     + "plugin .nro/skyline) no entra en el arranque "
                     + "normal: necesita construcción "
                     + "con mods, como en el original. Nada se "
                     + "descarga sin tu permiso.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Trucos") {
                if indicesTruco.isEmpty {
                    Text("Sin trucos. Importa un archivo de trucos y cada "
                         + "sección [Nombre] entra con su interruptor; las "
                         + "{Nombre} principales entran siempre activos.")
                        .foregroundStyle(.secondary)
                }
                ForEach(indicesTruco.indices,
                        id: \.self) { posicion in
                    let truco = tienda.superficie
                        .trucos[indicesTruco[posicion]]
                    let esPrincipal = esMaster(truco)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(truco.nombre)
                            if esPrincipal {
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
                        if esPrincipal {
                            Image(systemName: "lock.fill")
                                .foregroundStyle(.secondary)
                        } else {
                            TextField("Valor", text: Binding<String>(
                                get: { globalTruco(posicion).map {
                                    tienda.superficie.trucos[$0]
                                        .valorNumerico
                                } ?? "" },
                                set: { nuevo in
                                    if let i = globalTruco(posicion) {
                                        tienda.superficie.trucos[i]
                                            .valorNumerico =
                                            textoAcotado(nuevo,
                                                         maximo: 64)
                                    }
                                }))
                            // Valor tal cual: el autocorrector
                            // y la mayúscula inicial reescribían
                            // un valor hex/texto al teclearlo
                            // (r84); los demás campos de valor
                            // ya iban así.
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .accessibilityLabel(
                                "Valor del truco \(truco.nombre)")
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                            Toggle("", isOn: Binding<Bool>(
                                get: { globalTruco(posicion).map {
                                    tienda.superficie.trucos[$0]
                                        .activado
                                } ?? false },
                                set: { nuevo in
                                    if let i = globalTruco(posicion) {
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
                    // Solo las filas elegidas, como en mods:
                    // por id caía también un truco de otro
                    // juego con el id repetido.
                    var vistos = 0
                    var globales = IndexSet()
                    for (i, truco)
                        in tienda.superficie.trucos.enumerated()
                    where truco.juegoID == juegoID {
                        if indices.contains(vistos) {
                            globales.insert(i)
                        }
                        vistos += 1
                    }
                    tienda.superficie.trucos
                        .remove(atOffsets: globales)
                    sincronizarTrucos()
                }
                Button("Importar trucos (archivo .txt)") {
                    selector = .trucos
                }
                if !indicesTruco.isEmpty {
                    // Bajo demanda: ShareLink(item:) construía
                    // la exportación entera en cada render.
                    Button {
                        exportandoTrucos = true
                    } label: {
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
                if entradasCatalogo.isEmpty {
                    Text(libroKits == nil
                         ? "Sin lista de kits de mods todavía: el catálogo viene "
                           + "en esa lista firmada. Permite las descargas y "
                           + "comprueba una vez."
                         : "El catálogo no tiene mods probados para este juego.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(entradasCatalogo) { entrada in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entrada.nombre).font(.subheadline.bold())
                        Text("De \(entrada.por)"
                             + (entrada.kit != nil
                                ? " · se convierte con su kit de mods" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(entrada.estados.indices,
                                id: \.self) { indiceEstado in
                            let estado =
                                entrada.estados[indiceEstado]
                            Text("\(estado.mod) en el juego \(estado.juego): "
                                 + "\(textoEstadoCatalogo(estado.estado)) — "
                                 + "\(estado.dice) (\(estado.dispositivo), "
                                 + "\(estado.fecha))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        // Solo web (r94): la URL viene del
                        // catálogo y Link abría cualquier
                        // esquema (tel:, otra app) con el
                        // anfitrión vacío disfrazado de
                        // «otro sitio».
                        if let pagina = entrada.paginaDescarga,
                           let url = URL(string: pagina),
                           url.scheme == "https"
                               || url.scheme == "http",
                           url.host != nil {
                            // Con el anfitrión a la vista: el
                            // texto solo no decía a qué sitio
                            // manda el catálogo.
                            Link("Obtener (página del mod en "
                                 + "\(url.host ?? "otro sitio"))",
                                 destination: url)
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
                if libroKits != nil {
                    let deEsteJuego = kitsDeEsteJuego
                    if deEsteJuego.isEmpty {
                        Text("La lista firmada no trae kit de mods para este juego.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(deEsteJuego) { kit in
                        LabeledContent(
                            "Kit de mods \(kit.port) \(kit.version)",
                            value: !kit.corre
                                ? "necesita una app más nueva"
                                : kitsAqui.contains(kit.sha256)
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
        // Desplazar pliega el teclado (r91): este Form
        // tiene campos y no lo hacía.
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Mods y trucos")
        .toolbar { EditButton() }
        .onAppear {
            juegoVisibleID = juegoID
            migrarLegado()
            // Siempre, no solo la primera vez: la lista y
            // el permiso pueden haber cambiado en la
            // pantalla de otro juego (o en otra ventana)
            // y esta enseñaba el catálogo y el interruptor
            // de antes. El libro va cacheado por sello.
            libroKits = ModKits.libroGuardado()
            kitsPermitidos = ModKits.permitido
            comprobandoKits = ModKits.actualizandoAhora
            refrescarCatalogo()
            sincronizarMods()
            sincronizarTrucos()
        }
        .sheet(isPresented: $exportandoTrucos) {
            NavigationStack {
                Form {
                    ShareLink(item: textoTrucos()) {
                        Label("Compartir trucos exportados",
                              systemImage: "square.and.arrow.up")
                    }
                }.temaFormulario()
                .navigationTitle("Exportar trucos")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Cerrar") {
                            exportandoTrucos = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .fileImporter(isPresented: Binding(
                        get: { selector != nil },
                        set: { if !$0 { selector = nil } }),
                      allowedContentTypes: selector == .mods
                          ? [.item, .folder, .zip] : [.item],
                      // El kit es uno: con selección múltiple
                      // se importaba solo el primero y el
                      // resto se perdía en silencio.
                      allowsMultipleSelection: selector != .kit) { resultado in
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
            let omitidas = max(0, urls.count - 500)
            if destino == .kit {
                if let url = urls.first {
                    importarKit(url)
                } else {
                    aviso = "El selector no devolvió ningún "
                        + "archivo. Inténtalo de nuevo."
                }
            } else if destino == .mods {
                if urls.isEmpty {
                    aviso = "El selector no devolvió ningún "
                        + "archivo. Inténtalo de nuevo."
                    return
                }
                // El aviso de cada mod (rechazo o kit) se
                // recoge antes de sincronizar: el estado
                // de la sincronización lo pisaba siempre
                // y un mod rechazado por otro juego o
                // sin disposición desaparecía sin motivo.
                var avisosMods: [String] = []
                for url in urls.prefix(500) {
                    aviso = nil
                    registrarMod(url)
                    if let aviso { avisosMods.append(aviso) }
                }
                sincronizarMods()
                aviso = (avisosMods.prefix(20)
                    + (avisosMods.count > 20
                       ? ["Y \(avisosMods.count - 20) aviso(s) más de mods."]
                       : [])
                    + (estadoMods.map { [$0] } ?? []))
                    .joined(separator: " ")
                if omitidas > 0 {
                    aviso = (aviso.map { $0 + " " } ?? "")
                        + "\(omitidas) archivo(s) de la selección "
                        + "no se han procesado (máximo 500 por "
                        + "vez); vuelve a elegirlos."
                }
            } else {
                var leidos = 0
                var maestros = 0
                var yaEstaban = 0
                var fallos: [String] = []
                // Índice una vez para todo el lote: cada
                // archivo lo reconstruía sobre todos los
                // trucos guardados (500 archivos × miles de
                // trucos, copiando su código entero como
                // clave del diccionario).
                let indiceTrucos = indiceTrucosImportar()
                for url in urls.prefix(500) {
                    let resultado = registrarTrucos(
                        url, indice: indiceTrucos)
                    leidos += resultado.leidos
                    maestros += resultado.maestros
                    yaEstaban += resultado.yaEstaban
                    if let error = resultado.error { fallos.append(error) }
                }
                sincronizarTrucos()
                if !fallos.isEmpty {
                    // Acotado como partidas/amiibo/mods:
                    // 500 fallos con su nombre de archivo
                    // eran una alerta de ~200 KB.
                    aviso = fallos.prefix(20)
                        .joined(separator: " ")
                        + (fallos.count > 20
                           ? " Y \(fallos.count - 20) fallo(s) "
                               + "más de trucos."
                           : "")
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
                if omitidas > 0 {
                    aviso = (aviso ?? "")
                        + " \(omitidas) archivo(s) de la "
                        + "selección no se han procesado (máximo "
                        + "500 por vez); vuelve a elegirlos."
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
        guard let ajustes = tienda.ajustesDeJuego(id: juegoID),
              !ajustes.wrappedValue.mods.isEmpty else { return }
        // Sin exigir la lista vacía: una migración parcial
        // (tope del estado) dejaba el resto en la lista
        // vieja para siempre, porque ya había mods y no
        // se volvía a migrar; y un mod ya añadido (o
        // migrado de un SINID) bloqueaba igual la
        // migración entera. Lo ya presente por nombre de
        // archivo no se duplica y sale de la lista vieja.
        // Clave acotada (r89): un nombre guardado de
        // megas en la lista vieja (o en un mod) se
        // hasheaba y retenía entero en el conjunto
        // en cada visita a la pantalla; el absurdo
        // se resume por huella y dos iguales siguen
        // contando como el mismo.
        func clavePresente(_ nombre: String) -> String {
            nombre.utf8.count <= 1024 ? nombre
                : "sha256:" + ModKits.sha256Hex(
                    Data(nombre.utf8))
        }
        // Sin filtrar/copiar los mods del juego ni
        // calcular la clave dos veces por nombre
        // (r94): un nombre de megas se hasheaba en
        // contains y otra vez en insert.
        var presentes: Set<String> = []
        for mod in tienda.superficie.mods
        where mod.juegoID == juegoID {
            if let nombreArchivo = mod.nombreArchivo {
                presentes.insert(clavePresente(nombreArchivo))
            }
        }
        var quedan: [String] = []
        for nombre in ajustes.wrappedValue.mods {
            let clave = clavePresente(nombre)
            if presentes.contains(clave) {
                continue
            }
            // Con el tope del estado: migrar más de 10.000
            // filas las enseñaba hoy y al reabrir se
            // perdían. Lo que no cabe se queda en la
            // lista vieja y entra en una visita posterior.
            guard tienda.superficie.mods.count < 10_000 else {
                quedan.append(nombre)
                continue
            }
            presentes.insert(clave)
            // Apagado: el nombre viejo no trae marcador y
            // activado hacía fallar la sincronización
            // («sin marcador») y bloqueaba jugar hasta
            // apagarlo a mano, tras solo abrir esta
            // pantalla. Queda en la lista para quitarlo y
            // añadir el archivo de verdad.
            tienda.superficie.mods.append(ModJuego(
                juegoID: juegoID,
                // Solo se quita «.zip», como el nombre
                // sugerido del original: una carpeta
                // «Mi.Mod» se enseñaba «Mi» (r44).
                nombre: ModsYTrucosAplicados.nombreElegido(nombre),
                tipo: Self.tipo(deNombre: nombre),
                activado: false,
                nombreArchivo: nombre))
        }
        ajustes.wrappedValue.mods = quedan
    }

    static func tipo(deNombre nombre: String) -> String {
        // Plegado acotado (r89): un nombre guardado
        // de megas de la lista vieja se plegaba
        // entero en cada migración para buscar
        // romfs/exefs; un nombre de archivo real
        // ocupa ≤255 bytes y no cambia. El sufijo
        // se mira por bytes sobre el entero.
        let bajo = ModKits.plegadoAPFS(
            textoAcotado(nombre, maximo: 4096))
        if bajo.contains("romfs") { return "romfs" }
        if bajo.contains("exefs") { return "exefs" }
        for (sufijo, tipo) in [(".pchtxt", ".pchtxt"),
                               (".ips", "IPS"),
                               (".mncf", ".mncf"),
                               (".zip", "zip"),
                               (".txt", "Trucos")]
        where nombre.utf8.count <= 4096
            ? bajo.hasSuffix(sufijo)
            : ModsYTrucosAplicados.tieneSufijoASCII(
                nombre, sufijo) {
            return tipo
        }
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
        if mod.bookmark == nil {
            partes.append("sin archivo (de la lista vieja): "
                          + "quítalo y añádelo otra vez")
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

    private func refrescarCatalogo(para visible: String? = nil) {
        let juego = visible ?? juegoID
        // Hex16 o nada (r91), como en la sección
        // de kits: entrada y kit son hex16.
        let tituloJuego: String? = juego.utf8.count == 16
            ? mayusculasASCII(juego) : nil
        // Solo este título (r95): se construía
        // el catálogo entero para filtrarlo.
        // Sin título hex16, vacío, como el
        // filtro de antes.
        entradasCatalogo = tituloJuego.flatMap { titulo in
            libroKits.map {
                ModKits.catalogo(de: $0, titulo: titulo)
            }
        } ?? []
        kitsDeEsteJuego = (libroKits?.kits ?? []).filter {
            $0.titleID == tituloJuego
        }
        kitsAqui = Set(kitsDeEsteJuego
            .filter { ModKits.estaAqui($0) }
            .map(\.sha256))
    }

    private func comprobarKits() {
        comprobandoKits = true
        let juego = juegoID
        Task {
            var texto: String
            do {
                libroKits = try await ModKits.actualizar()
                texto = "Lista de kits de mods comprobada y verificada."
            } catch let error as ModKits.ErrorKits {
                texto = error.texto
            } catch {
                texto = "No se pudo comprobar: \(motivoErrorArchivo(error))"
            }
            // El libro es global y vale para el juego que
            // se vea ahora; el aviso solo si sigue siendo
            // este, y el catálogo se refresca para el
            // visible, no para el que lanzó la tarea.
            if juegoVisibleID == juego { aviso = texto }
            refrescarCatalogo(para: juegoVisibleID ?? juego)
            comprobandoKits = ModKits.actualizandoAhora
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
            refrescarCatalogo()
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
            var lecturaIncompleta = false
            guard let enumerador = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: nil,
                errorHandler: { _, _ in
                    lecturaIncompleta = true
                    return false
                }) else { return [] }
            var nombres: [String] = []
            var bytesNombres = 0
            while let hijo = enumerador.nextObject() as? URL {
                let relativo = String(hijo.path.dropFirst(
                    url.path.hasSuffix("/") ? url.path.count
                                            : url.path.count + 1))
                bytesNombres += relativo.utf8.count
                if bytesNombres > 32 << 20 { return [] }
                nombres.append(relativo)
                // Truncada no vale: con la lista a medias la
                // disposición y el kit se detectaban sobre
                // una parte del mod y se anunciaban como si
                // fueran del mod entero (escenificar luego
                // lo rechaza por demasiados archivos).
                if nombres.count > 200_000 { return [] }
            }
            // Ilegible a medias tampoco vale, por lo mismo.
            if lecturaIncompleta { return [] }
            return nombres
        }
        // Solo el directorio central, por seek: cargar el
        // zip entero (512 MiB y otra copia) solo para
        // listar nombres mataba la app por memoria al
        // importar un mod grande.
        if url.pathExtension.lowercased() == "zip" {
            // Ilegible o pasado de topes: lista vacía, que
            // registrarMod anuncia como tal; fingir el
            // nombre del zip como único archivo lo
            // rechazaba por «no trae romfs».
            return ModKits.nombresEnZip(url: url) ?? []
        }
        return [url.lastPathComponent]
    }


    /// El contenido (≤1 MiB por archivo) de los nombres
    /// canónicos pedidos de un mod elegido, para la
    /// puerta de contenido al registrar: de la carpeta
    /// por su ruta relativa (sin seguir enlaces: al
    /// escenificar se rechazan, y leer a través de uno
    /// miraba un archivo de fuera de la carpeta
    /// elegida), del zip por su directorio central sin
    /// descomprimirlo entero, o del archivo suelto.
    /// Lo que no se puede leer no viene: no dice nada,
    /// como en el original.
    private func contenidoDelMod(
        _ url: URL, nombres: [String],
        canonicos: [String]? = nil,
        pedidos: [String])
        -> (contenidos: [String: [Data]], incompleto: Bool) {
        guard !pedidos.isEmpty else { return ([:], false) }
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        // Todos los nombres crudos de cada canónico, sin
        // repetir el mismo: «EXEFS/main.npdm» y
        // «exefs/main.npdm» canonicalizan igual y la
        // puerta tiene que juzgar los dos, no el último.
        var crudosPorCanonico: [String: [String]] = [:]
        var vistos: Set<String> = []
        for (indice, nombre) in nombres.enumerated() {
            let canonico = canonicos?[indice]
                ?? ModKits.nombreCanonicoMod(
                    nombre.contains("\\")
                        ? nombre.replacingOccurrences(
                            of: "\\", with: "/")
                        : nombre)
            // Conjunto, no contains sobre la lista: miles
            // de variantes de caja del mismo canónico
            // hacían la búsqueda cuadrática al registrar.
            if vistos.insert(canonico + "\u{1}" + nombre)
                .inserted {
                crudosPorCanonico[canonico, default: []]
                    .append(nombre)
            }
        }
        var esCarpeta: ObjCBool = false
        let esDirectorio = FileManager.default.fileExists(
            atPath: url.path, isDirectory: &esCarpeta)
            && esCarpeta.boolValue
        if esDirectorio {
            var salida: [String: [Data]] = [:]
            var bytesSalida = 0
            var incompleto = false
            for pedido in pedidos {
                for crudo in crudosPorCanonico[pedido] ?? [] {
                    // Solo «/» separa en la carpeta
                    // enumerada: una barra invertida es
                    // parte del nombre del archivo en APFS
                    // («exefs\\main.npdm» suelto), y partir
                    // por ella buscaba una subcarpeta que
                    // no existe y la puerta no leía ese
                    // npdm.
                    let partes = crudo
                        .split(separator: "/").map(String.init)
                    guard !partes.isEmpty,
                          !partes.contains(".."),
                          !partes.contains(".") else { continue }
                    var destino = url
                    var enlace = false
                    for parte in partes {
                        destino.appendPathComponent(parte)
                        if PartidasJuegoView.esEnlace(destino) {
                            enlace = true
                            break
                        }
                    }
                    guard !enlace else { continue }
                    // Mismo tope total que en zip: una
                    // carpeta con miles de variantes del
                    // mismo nombre canónico no se carga
                    // entera en memoria al registrar. El
                    // tamaño manda antes de leer: leer
                    // primero y descartar después repetía
                    // la lectura de 1 MiB por variante que
                    // ya no cabía (gemelo de datosEnZip,
                    // r62). La guarda de abajo queda para
                    // lo que crezca entre mirar y leer.
                    let tamanoVariante = (try? destino
                        .resourceValues(
                            forKeys: [.fileSizeKey]))?.fileSize
                    if let tamanoVariante,
                       tamanoVariante <= 1 << 20,
                       bytesSalida + tamanoVariante
                           > 64 << 20 {
                        incompleto = true
                        continue
                    }
                    guard let datos = destino
                              .datosSiNoPasaDe(1 << 20)
                    else { continue }
                    guard bytesSalida + datos.count
                            <= 64 << 20
                    else {
                        incompleto = true
                        continue
                    }
                    bytesSalida += datos.count
                    salida[pedido, default: []].append(datos)
                }
            }
            return (salida, incompleto)
        }
        if url.pathExtension.lowercased() == "zip" {
            var crudos: Set<String> = []
            var canonicoPorCrudo: [String: String] = [:]
            for pedido in pedidos {
                for crudo in crudosPorCanonico[pedido] ?? [] {
                    crudos.insert(crudo)
                    canonicoPorCrudo[crudo] = pedido
                }
            }
            let leidos = ModKits.datosEnZip(
                url: url, nombres: crudos, maximo: 1 << 20)
            var salida: [String: [Data]] = [:]
            for (crudo, variantes) in leidos.datos {
                if let canonico = canonicoPorCrudo[crudo] {
                    salida[canonico, default: []]
                        .append(contentsOf: variantes)
                }
            }
            return (salida, leidos.incompleto)
        }
        // Archivo suelto: solo él mismo, sin enlace.
        guard pedidos.contains(url.lastPathComponent),
              !PartidasJuegoView.esEnlace(url),
              let datos = url.datosSiNoPasaDe(1 << 20)
        else { return ([:], false) }
        return ([url.lastPathComponent: [datos]], false)
    }

    private func registrarMod(_ url: URL) {
        guard tienda.superficie.mods.count < 10_000 else {
            aviso = "Ya hay 10.000 mods guardados, el tope "
                + "del estado: quita alguno antes de añadir "
                + "«\(url.lastPathComponent)»."
            return
        }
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
        // Zip con «..»: el original lo rechaza entero al
        // extraerlo (extractZip); registrarlo aquí lo
        // anunciaba como mod y solo fallaba (o no, si la
        // entrada caía fuera de la disposición) al
        // escenificar. Solo zip: en una carpeta elegida
        // «..» no puede ser un componente enumerado y
        // una barra invertida es parte del nombre.
        var esCarpetaZip: ObjCBool = false
        if url.pathExtension.lowercased() == "zip",
           !(FileManager.default.fileExists(
               atPath: url.path, isDirectory: &esCarpetaZip)
             && esCarpetaZip.boolValue),
           nombres.contains(where: { nombre in
               nombre.replacingOccurrences(of: "\\", with: "/")
                   .split(separator: "/").contains("..")
           }) {
            aviso = "«\(url.lastPathComponent)» trae una ruta "
                + "insegura («..») en el zip: no se ha añadido."
            return
        }
        let canonicos = ModKits.canonicosMod(nombres)
        let disposicion = ModKits.disposicion(
            nombres: nombres, titleID: juegoID,
            nombreElegido: ModsYTrucosAplicados.nombreElegido(
                url.lastPathComponent),
            canonicos: canonicos)
        if let otro = disposicion?.otroJuego {
            aviso = "Ese mod es para otro juego (title ID \(otro)), no "
                + "para este. No se ha añadido."
            return
        }
        if let rechazo = disposicion?.rechazo {
            aviso = "«\(url.lastPathComponent)» " + rechazo
                + ". No se ha añadido."
            return
        }
        // Sin disposición reconocida no entra, como
        // ModImporter: entraba activado igual, la
        // sincronización fallaba («sin disposición») y
        // jugar quedaba bloqueado por un archivo que ni
        // es un mod de este juego (un zip ilegible, una
        // carpeta de solo notas, un .txt de trucos).
        guard let disposicion else {
            // Lista de nombres vacía: no es que no traiga
            // romfs, es que no se pudo ni listar (zip
            // ilegible o más de 200.000 archivos); decir
            // «elige su zip» a quien ya eligió el zip no
            // le deja recuperarse.
            aviso = nombres.isEmpty
                ? "«\(url.lastPathComponent)» no se pudo "
                    + "listar (zip ilegible o más de 200.000 "
                    + "archivos): no se ha añadido. "
                    + "Descomprímelo y elige su carpeta, o "
                    + "reparte el mod en carpetas más "
                    + "pequeñas."
                : "«\(url.lastPathComponent)» no trae romfs, "
                    + "exefs, trucos ni parches reconocibles "
                    + "para este juego: no se ha añadido. "
                    + "Elige la carpeta del mod (con "
                    + "romfs/exefs dentro), su zip "
                    + "Atmosphère/Yuzu/Ryujinx, o importa "
                    + "los trucos desde «Importar trucos»."
            return
        }
        // Un mod con kit lo convierte su receta: el
        // original no le juzga los 32 bits ni los
        // parches por build (solo sin port), pero sí el
        // main.npdm de otro juego, que mira antes de
        // buscar el port.
        let conKit = ModKits.modConKit(titleID: juegoID,
                                       nombres: nombres)
        // La puerta de contenido de ModImporter leyendo
        // el mod al registrarlo: main.npdm de otro
        // juego o de 32 bits y parches de otro build
        // (.ips/.ips32 por el nombre, .pchtxt por su
        // «@nsobid-» dentro). Sin leer el contenido, un
        // mod de otro juego en carpeta propia/Yuzu
        // entraba y su romfs se aplicaba a este, y uno
        // de otra versión solo con .pchtxt se
        // escenificaba como si fuera de esta.
        let builds = ModsYTrucosAplicados
            .buildsYModulosDelPack(tienda: tienda,
                                   juegoID: juegoID)
        if let rechazo = ModsYTrucosAplicados
            .rechazoContenidoMod(
                nombres: nombres, canonicos: canonicos,
                disposicion: disposicion,
                juegoID: juegoID, conKit: conKit != nil,
                buildsModulos: builds.modulos,
                buildPrincipal: builds.builds.first,
                leer: { pedidos in
                    contenidoDelMod(url, nombres: nombres,
                                    canonicos: canonicos,
                                    pedidos: pedidos)
                }) {
            aviso = "Ese mod " + rechazo
                + ". No se ha añadido."
            return
        }
        // Sin marcador no entra: entraba activado igual,
        // la sincronización fallaba («sin marcador») y
        // jugar quedaba bloqueado por un mod que ni se
        // puede escenificar, como el legado sin marcador
        // que migrarLegado deja apagado a propósito.
        guard let marcador = tienda.bookmark(de: url) else {
            aviso = "«\(url.lastPathComponent)» no se pudo "
                + "guardar como mod (sin marcador del archivo "
                + "elegido): no se ha añadido. Elige el "
                + "archivo otra vez."
            return
        }
        var mod = ModJuego(
            juegoID: juegoID,
            // Solo se quita «.zip», como el nombre
            // sugerido del original: una carpeta
            // «Mi.Mod» se enseñaba «Mi» (r44).
            nombre: ModsYTrucosAplicados.nombreVisibleSeguro(
                ModsYTrucosAplicados.nombreElegido(
                    url.lastPathComponent)),
            tipo: Self.tipo(deNombre: url.lastPathComponent),
            nombreArchivo: url.lastPathComponent,
            bookmark: marcador)
        mod.disposicion = disposicion.resumen
        if disposicion.tocaCodigo, mod.tipo == "Carpeta" {
            mod.tipo = "exefs"
        }
        if let conKit {
            mod.kitPort = conKit.port
            mod.nombre = ModsYTrucosAplicados
                .nombreVisibleSeguro(conKit.nombre)
            if let libroKits,
               let kit = ModKits.masNuevo(titleID: juegoID,
                                          port: conKit.port,
                                          en: libroKits) {
                mod.kitVersion = kit.version
                aviso = "«\(conKit.nombre)» tiene kit de mods "
                    + "\(kit.version)"
                    + (ModKits.estaAqui(kit)
                       ? ", que ya está en este iPhone."
                       : kitsPermitidos
                           ? "; se descarga al comprobar los kits de mods."
                           : ". Permite las descargas de kits de mods o usa "
                             + "un archivo de kit.")
                    + " Su receta aún no se aplica en iOS: el "
                    + "mod se escenifica sin convertir."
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
        // BOM inicial como en ModsYTrucosAplicados: sin
        // quitarlo la fila no decía «principal» y la clave
        // de «ya estaba» no casaba con el reimportado.
        // Sin copiar el código entero por el BOM (r87).
        guard let codigo = truco.codigo else { return false }
        return codigo.hasPrefix(Self.marcaMaster)
            || codigo.hasPrefix("\u{FEFF}" + Self.marcaMaster)
    }

    private func codigoSinMarca(_ truco: TrucoJuego) -> String {
        guard let crudo = truco.codigo else { return "" }
        var codigo = crudo[...]
        let teniaBOM = codigo.hasPrefix("\u{FEFF}")
        if teniaBOM { codigo = codigo.dropFirst() }
        for salto in ["\r\n", "\n", "\r"]
        where codigo.hasPrefix(Self.marcaMaster + salto) {
            return String(codigo.dropFirst(
                Self.marcaMaster.count + salto.count))
        }
        if codigo == Self.marcaMaster[...] { return "" }
        return teniaBOM ? String(codigo) : crudo
    }

    /// Lee un archivo de trucos como el original: tope de 256 KiB
    /// (Cheats.MAX_FILE), [Nombre] con interruptor, {Nombre} master
    /// siempre activo, duplicados como «Nombre #2», «#3»… (la clave
    /// del motor), etiquetas sin código y marcadores de sección de
    /// EdiZon fuera. Solo entran líneas de código (palabras hex de
    /// 8 dígitos); la prosa se queda fuera, como en la fusión.
    /// Índice de trucos ya en la lista para importar un
    /// lote sin reconstruirlo por archivo. La clave de
    /// «ya estaba» lleva la huella del código, no el
    /// código: con miles de trucos, el diccionario
    /// guardaba otra copia entera de todos sus códigos.
    private final class IndiceTrucosImportar {
        var nombres: Set<String> = []
        var previos: [String: Int] = [:]
        var siguienteSufijo: [String: Int] = [:]
    }

    /// «Foo #2» -> «Foo» si el sufijo es el que pone la
    /// importación al chocar el nombre; nil si no lo lleva.
    private static func baseSinSufijo(_ nombre: String) -> String? {
        // « #[0-9]+\z» desde el final, sin regex ni
        // copia (r93): se compilaba por truco al
        // construir el índice de importación
        // (10.000). Mismo veredicto: n entero >= 2
        // (con ceros a la izquierda como Int, y
        // desbordado = nil).
        var resto = nombre.utf8[...]
        var valor = 0
        var digitos = 0
        var desborda = false
        while let b = resto.last, (48...57).contains(b) {
            if !desborda {
                let d = Int(b - 48)
                var peso = 1
                for _ in 0..<digitos {
                    if peso > Int.max / 10 {
                        desborda = true
                        break
                    }
                    peso *= 10
                }
                if !desborda {
                    if d > 0, peso > (Int.max - valor) / d {
                        desborda = true
                    } else {
                        valor += d * peso
                    }
                }
            }
            digitos += 1
            resto = resto.dropLast()
        }
        guard digitos >= 1, !desborda, valor >= 2,
              resto.count >= 2,
              resto.last == 35,
              resto.dropLast().last == 32
        else { return nil }
        // La base puede llevar no-ASCII: se corta por
        // el espacio, que es frontera de escalar.
        let base = String(nombre[..<resto.dropLast()
            .dropLast().endIndex])
        return base.isEmpty ? nil : base
    }

    private func clavePrevio(nombre: String, archivo: String,
                             codigo: String) -> String {
        // Con longitudes, como cubre (r62): un nombre o
        // archivo guardado con el propio separador
        // desplazaba los campos y reimportar contaba
        // como «ya estaba» (o cambiaba a master) el
        // truco de otra fila con el mismo código (r63).
        [nombre, archivo,
         ModKits.sha256Hex(Data(codigo.utf8))]
            .map { "\($0.utf8.count):\($0)" }
            .joined(separator: "\u{1}")
    }

    private func indiceTrucosImportar() -> IndiceTrucosImportar {
        let indice = IndiceTrucosImportar()
        // Nombre/archivo de longitud real (r87): el
        // código ya se acotaba a 256 KiB, pero un
        // nombre guardado de megas se bajaba a
        // minúsculas entero, pasaba la regex de
        // baseSinSufijo y entraba entero en la clave
        // del índice en cada importación. Un nombre
        // real es ≤127+sufijo y un archivo ≤255: el
        // absurdo no se indexa (no puede casar con
        // una cabecera importada, que viene acotada).
        indice.nombres = Set(tienda.superficie.trucos
            .filter { $0.juegoID == juegoID
                && $0.nombre.utf8.count <= 1024 }
            .map { $0.nombre.lowercased() })
        for (i, truco) in tienda.superficie.trucos.enumerated()
        where truco.juegoID == juegoID
            && truco.nombre.utf8.count <= 1024
            && (truco.nombreArchivo?.utf8.count ?? 0) <= 1024
            && (truco.codigo?.utf8.count ?? 0) <= 256 * 1024 {
            let clave = clavePrevio(
                nombre: truco.nombre,
                archivo: truco.nombreArchivo ?? "",
                codigo: codigoSinMarca(truco))
            if indice.previos[clave] == nil {
                indice.previos[clave] = i
            }
            // También por su base sin el « #n» que ganó al
            // entrar: reimportar su archivo busca por la
            // cabecera («Foo») y la fila se guardó como
            // «Foo #2» porque «Foo» ya existía de otro
            // archivo; sin esto cada reimportación creaba
            // «Foo #3», «Foo #4»… duplicados (un master
            // duplicado corre dos veces y ocupa plaza).
            if let base = Self.baseSinSufijo(truco.nombre) {
                let claveBase = clavePrevio(
                    nombre: base,
                    archivo: truco.nombreArchivo ?? "",
                    codigo: codigoSinMarca(truco))
                if indice.previos[claveBase] == nil {
                    indice.previos[claveBase] = i
                }
            }
        }
        return indice
    }

    private func registrarTrucos(_ url: URL,
                                 indice: IndiceTrucosImportar)
        -> (leidos: Int, maestros: Int, yaEstaban: Int,
            error: String?) {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        // Por trozos con tope: sin tamaño en disco el «?? 0»
        // dejaba cargar entero un archivo de gigas (o un
        // FIFO que bloqueaba) antes de rechazarlo.
        guard let datos = url.datosSiNoPasaDe(256 * 1024) else {
            return (0, 0, 0, "«\(url.lastPathComponent)» pesa más de "
                + "256 KiB, el tope de un archivo de trucos, o no "
                + "se pudo leer: no se ha importado nada de él.")
        }
        // Como Cheats.checkImport: new String(UTF_8)
        // con reemplazo, no estricto. Un truco guardado
        // en Windows con un acento Latin-1 en el nombre
        // («Pok\xE9mon») se rechazaba entero aquí y el
        // original lo importa con U+FFFD. El NUL sigue
        // fuera, como allí.
        var texto = ModKits.textoJavaUTF8(datos)
        guard !texto.contains("\0") else {
            return (0, 0, 0, "«\(url.lastPathComponent)» no es texto UTF-8.")
        }
        // Un BOM al principio escondía la primera cabecera
        // y su truco se perdía entero.
        if texto.hasPrefix("\u{FEFF}") { texto.removeFirst() }
        // La puerta del original (Cheats.checkImport): el
        // archivo declara su build y tiene que ser el de
        // este juego. Sin ella, trucos de otra versión se
        // fusionaban en el archivo de este build y el motor
        // escribía en direcciones de otra versión.
        let declarado = ModsYTrucosAplicados.buildDeclarado(
            nombreArchivo: url.lastPathComponent, texto: texto)
        guard let declarado else {
            return (0, 0, 0, "«\(url.lastPathComponent)» no dice "
                + "para qué build del juego es: nómbralo "
                + "<build>.txt o empieza el archivo con una "
                + "línea «build <build>». No se ha importado.")
        }
        let delPack = ModsYTrucosAplicados.buildsDelPack(
            tienda: tienda, juegoID: juegoID)
        guard !delPack.isEmpty else {
            return (0, 0, 0, "Aún no se conoce el build de este "
                + "juego: constrúyelo primero y luego importa "
                + "los trucos, para comprobar que son de su "
                + "versión.")
        }
        // Solo el primero, que es el del archivo fusionado:
        // aceptar también los demás builds del pack (otra
        // fila o un pack/cheats/<build>.txt) importaba
        // trucos que la fusión excluye por declarar otro
        // build, con aviso de importados y sin correr nunca.
        guard declarado == delPack[0] else {
            return (0, 0, 0, "«\(url.lastPathComponent)» es para "
                + "el build \(declarado) y este juego es el "
                + "\(delPack[0]): los trucos de otro build "
                + "escriben donde no deben, así que no se ha "
                + "importado.")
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
        var omitidosPorTope = 0
        var omitidosFormato = 0
        func cerrar() {
            guard let baseCruda = nombre else { return }
            nombre = nil
            // Sin mayúsculas: la clave en vivo del motor
            // compara así y «Foo»/«foo» eran el mismo
            // interruptor (tocar uno movía el otro).
            let veces = (cabecerasVistas[baseCruda.lowercased()]
                ?? 0) + 1
            cabecerasVistas[baseCruda.lowercased()] = veces
            let base = veces == 1 ? baseCruda : "\(baseCruda) #\(veces)"
            // Sin código es una etiqueta (créditos, secciones): no
            // es un truco con interruptor ni un master.
            guard !codigo.isEmpty else { codigo = []; return }
            // Cabecera de grupo (solo 20000000/1), «Restore
            // Code» y no soportado: el original los deja
            // fuera de la fusión (CheatFile/CheatSources) y
            // aquí entraban como interruptores que ocupaban
            // plaza de las 256 del motor. La cabecera ya
            // contó para el «#2», como en su parse. Un
            // master sí entra, como en su fusión.
            if !maestro,
               !ModsYTrucosAplicados.entraEnFusion(
                   nombre: baseCruda,
                   codigo: codigo.joined(separator: "\n"),
                   esMaster: false) {
                omitidosFormato += 1
                codigo = []
                return
            }
            // Reimportar el mismo archivo no duplica: mismo
            // nombre, mismo archivo y mismo código ya está.
            // Si cambió de [normal] a {master} (o al revés) se
            // actualiza el que hay: antes contaba como «ya
            // estaba» y el master nunca entraba.
            let cuerpoPrevio = codigo.joined(separator: "\n")
            if let i = indice.previos[clavePrevio(
                    nombre: base,
                    archivo: url.lastPathComponent,
                    codigo: cuerpoPrevio)] {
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
            // Tope del estado guardado (10.000 filas al
            // decodificar): importar más los enseñaba hoy y
            // al reabrir la app se perdían en silencio.
            guard tienda.superficie.trucos.count < 10_000 else {
                omitidosPorTope += 1
                codigo = []
                return
            }
            var clave = base
            if indice.nombres.contains(clave.lowercased()) {
                // Siguiente sufijo recordado por base: buscar
                // desde #2 en cada cabecera era cuadrático
                // con miles de duplicados ya en la lista.
                var n = indice.siguienteSufijo[base.lowercased()] ?? 2
                repeat {
                    clave = "\(base) #\(n)"
                    n += 1
                } while indice.nombres.contains(clave.lowercased())
                indice.siguienteSufijo[base.lowercased()] = n
            }
            indice.nombres.insert(clave.lowercased())
            let cuerpo = codigo.joined(separator: "\n")
            // Por la clave final y por la cabecera: el
            // mismo archivo otra vez en este lote (o el
            // siguiente) busca por «Foo» aunque la fila
            // haya entrado como «Foo #2».
            for nombrePrevio in [clave, base] {
                let clavePrevia = clavePrevio(
                    nombre: nombrePrevio,
                    archivo: url.lastPathComponent,
                    codigo: cuerpo)
                if indice.previos[clavePrevia] == nil {
                    indice.previos[clavePrevia] =
                        tienda.superficie.trucos.count
                }
            }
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
        // CRLF: split(separator: "\n") no corta (un
        // solo Character) y un archivo de trucos de
        // Windows entero era una línea: no entraba
        // ningún truco, o solo se veía la primera
        // cabecera sin código.
        // Trozos sin copiar (r95): el archivo
        // entero se copiaba línea a línea y el
        // BOM reconstruía cada una.
        for lineaCruda in ModKits.trozosFisicos(texto) {
            // CheatFile.parse: el BOM se quita de la línea
            // entera y se recorta con trim() de Java; con
            // solo « \t\r» una cabecera tras VT/FF/U+0001
            // (o un BOM a mitad de archivo) no se veía y su
            // código se pegaba al truco anterior, y una
            // línea de código con NBSP al final entraba
            // aquí y allí no es código.
            let sinBom = lineaCruda.contains("\u{FEFF}")
                ? Substring(lineaCruda
                    .replacingOccurrences(
                        of: "\u{FEFF}", with: ""))
                : lineaCruda
            let linea = ModKits.recortarJavaTrozo(sinBom)
            var resto = linea
            if linea.hasPrefix("[") || linea.hasPrefix("{") {
                let cierre: Character = linea.hasPrefix("[") ? "]" : "}"
                if let fin = linea.firstIndex(of: cierre),
                   linea.distance(from: linea.startIndex, to: fin) > 1 {
                    cerrar()
                    var cabecera = String(
                        linea[linea.index(after: linea.startIndex)..<fin])
                    cabecera = ModsYTrucosAplicados
                        .nombreVisibleSeguro(cabecera)
                        .trimmingCharacters(in: .whitespaces)
                    cabecera = ModsYTrucosAplicados
                        .nombreTrucoCorto(cabecera)
                    // Cabecera de solo espacios («[ ]»): en
                    // Cheats.parse es una entrada más y su
                    // código corre; aquí se descartaba la
                    // entrada y su código entero. Entra
                    // como «Truco». Y una sección
                    // --SectionStart: con código también es
                    // una entrada en su parse (sin código
                    // cerrar() la deja fuera como etiqueta):
                    // tirar su código siempre lo perdía.
                    nombre = cabecera.isEmpty ? "Truco" : cabecera
                    maestro = linea.hasPrefix("{")
                    resto = ModKits.recortarJavaTrozo(
                        linea[linea.index(after: fin)...])
                }
            }
            if nombre != nil, esLineaCodigo(String(resto)) {
                codigo.append(String(resto))
            }
        }
        cerrar()
        var avisos: [String] = []
        if omitidosFormato > 0 {
            avisos.append(
                "\(omitidosFormato) entrada(s) de "
                    + "«\(url.lastPathComponent)» se han dejado "
                    + "fuera, como el original: cabeceras de "
                    + "grupo, «Restore Code» (el motor pone el "
                    + "código original de vuelta al apagar un "
                    + "truco) o trucos que el motor no corre.")
        }
        if omitidosPorTope > 0 {
            avisos.append(
                "\(omitidosPorTope) truco(s) de "
                    + "«\(url.lastPathComponent)» no han "
                    + "entrado: ya hay 10.000 trucos "
                    + "guardados, el tope del estado.")
        }
        return (leidos, maestros, yaEstaban,
                avisos.isEmpty ? nil
                    : avisos.joined(separator: " "))
    }

    /// Línea de código: palabras hex cuya longitud es múltiplo de 8.
    private func esLineaCodigo(_ linea: String) -> Bool {
        // CheatFile.codeLine parte por [ \t\r]+ tras trim().
        let palabras = linea.split(whereSeparator: {
            $0 == " " || $0 == "\t" || $0 == "\r"
        })
        return !palabras.isEmpty && palabras.allSatisfy {
            $0.count % 8 == 0 && $0.allSatisfy { $0.isASCII && $0.isHexDigit }
        }
    }

    private func textoTrucos() -> String {
        // Con su build en la primera línea: sin él, el
        // archivo exportado no se podía reimportar aquí
        // (la puerta de importación exige declarar el
        // build y ShareLink no nombra <build>.txt). La
        // línea es prosa para el motor, como al importar.
        let build = ModsYTrucosAplicados
            .buildsDelPack(tienda: tienda, juegoID: juegoID).first
        let cabeceraBuild = build.map { "build \($0)\n\n" } ?? ""
        // Los de otro build no salen bajo este: exportarlos
        // con la cabecera nueva los haría pasar por trucos
        // de esta versión al reimportar.
        return cabeceraBuild + trucos.filter { truco in
            guard let build,
                  let declarado = ModsYTrucosAplicados
                      .buildDeclarado(
                          nombreArchivo: truco.nombreArchivo)
            else { return true }
            return declarado == build
        }.map { truco in
            let codigo = ModsYTrucosAplicados.codigoLimpio(truco)
            // Acotado antes de transformar (r87): la
            // cabecera se queda en 127 bytes, pero un
            // nombre guardado de megas pasaba entero
            // por nombreVisibleSeguro y cuatro
            // replacingOccurrences en cada exportación.
            let nombre = ModsYTrucosAplicados
                .nombreVisibleSeguro(
                    textoAcotado(truco.nombre, maximo: 4096))
                .replacingOccurrences(of: "[", with: "_")
                .replacingOccurrences(of: "]", with: "_")
                .replacingOccurrences(of: "{", with: "_")
                .replacingOccurrences(of: "}", with: "_")
            // Nombre solo invisible o primer grafema enorme:
            // «[]» no es cabecera al reimportar y el código
            // se pegaba al truco anterior (si era master,
            // quedaba siempre activo sin que nadie lo dijera).
            let corto = ModsYTrucosAplicados.nombreTrucoCorto(nombre)
            let nombreCorto = corto.isEmpty ? "Truco" : corto
            var texto = esMaster(truco)
                ? "{\(nombreCorto)}\n" : "[\(nombreCorto)]\n"
            if !codigo.isEmpty {
                texto += codigo + "\n"
            } else if !truco.valorNumerico.isEmpty {
                // El valor guardado no inyecta cabeceras ni
                // código en lo exportado: una línea de prosa,
                // sin corchetes. Tal cual, un valor
                // «04000000 00000001» se reimportaba como
                // código del truco (siempre activo si era
                // master), aunque nunca fue código.
                // Acotado y en una pasada (r87): el
                // valor real es corto y uno guardado de
                // megas se mapeaba escalar a escalar
                // —una cadena por escalar— y salía
                // entero en lo exportado.
                let valor = ModsYTrucosAplicados
                    .nombreVisibleSeguro(textoAcotado(
                        truco.valorNumerico, maximo: 4096))
                    .replacingOccurrences(of: "[", with: "_")
                    .replacingOccurrences(of: "]", with: "_")
                    .replacingOccurrences(of: "{", with: "_")
                    .replacingOccurrences(of: "}", with: "_")
                texto += "Valor: " + valor + "\n"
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
        // Índices y una sola construcción (r94):
        // filter de este juego, filter de otros y
        // concatenación copiaban los hasta 10.000
        // mods tres veces por arrastre. Mismo
        // resultado: los de este juego movidos
        // primero y los demás en su orden.
        var deEsteJuego: [Int] = []
        var otros: [Int] = []
        for (i, mod) in tienda.superficie.mods.enumerated() {
            if mod.juegoID == juegoID {
                deEsteJuego.append(i)
            } else {
                otros.append(i)
            }
        }
        deEsteJuego.move(fromOffsets: origen,
                         toOffset: destino)
        let todos = tienda.superficie.mods
        tienda.superficie.mods =
            (deEsteJuego + otros).map { todos[$0] }
        sincronizarMods()
    }
}
