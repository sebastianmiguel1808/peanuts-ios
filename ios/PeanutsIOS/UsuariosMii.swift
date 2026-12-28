import SwiftUI
import UniformTypeIdentifiers

/// Usuarios y Miis, traducción de `users/*` y `mii/*` del original 0.2.3:
/// foto de galería, foto del firmware propio o Mii como imagen,
/// «¿Quién juega?», partidas separadas por usuario, lista de Miis y
/// editor completo sobre el CharInfo real (MiiCharInfo). El dibujo 3D
/// exacto sale de las piezas MiiModel del firmware del jugador, que en
/// iOS aún no se extraen: la vista previa se dibuja aquí y se declara,
/// sin fingir el render de consola.
struct UsuariosView: View {
    @EnvironmentObject var tienda: Tienda
    @State private var nombreNuevo = ""
    @State private var aviso: String?
    @State private var confirmarBorrar: Usuario?

    /// Tope de la consola (USERS_MAX del motor): 8 usuarios.
    private static let maxUsuarios = 8

    var body: some View {
        Form {
            Section("¿Quién juega?") {
                Toggle("Preguntar «¿Quién juega?» al abrir",
                       isOn: $tienda.superficie.preguntarQuienJuega)
                ForEach(tienda.superficie.usuarios) { usuario in
                    NavigationLink {
                        UsuarioEditorView(usuarioID: usuario.id)
                    } label: {
                        HStack(spacing: 12) {
                            AvatarUsuario(usuario: usuario, tamano: 44)
                            VStack(alignment: .leading) {
                                Text(usuario.nombre)
                                Text(subtitulo(usuario))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if tienda.superficie.usuarioActivo()?.id == usuario.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                    // El primer usuario es el de la partida de siempre:
                    // no se puede borrar.
                    .deleteDisabled(
                        tienda.superficie.usuarios.first?.id == usuario.id)
                }
                .onDelete { indices in
                    // Confirmación antes de borrar, como el original.
                    if let indice = indices.first,
                       indice > 0,
                       indice < tienda.superficie.usuarios.count {
                        confirmarBorrar = tienda.superficie.usuarios[indice]
                    } else if indices.contains(0) {
                        aviso = "El primer usuario no se puede borrar: "
                            + "es el dueño de la partida de siempre."
                    }
                }
                Text("Hasta \(Self.maxUsuarios) usuarios, como en la "
                     + "consola. El primero no se puede borrar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Añadir usuario") {
                TextField("Nombre", text: $nombreNuevo)
                HStack {
                    Text("Los juegos enseñan hasta 10 caracteres; "
                         + "más largo se guarda igual (32 bytes como "
                         + "mucho) y un juego puede cortarlo.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(Usuario.contadorNombre(nombreNuevo))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(
                            Usuario.nombreLargoParaJuegos(nombreNuevo)
                                ? .orange : .secondary)
                }
                Button("Crear usuario") {
                    let nombre = Usuario.nombreLimpio(nombreNuevo)
                    guard !nombre.isEmpty else {
                        aviso = "Escribe un nombre primero."
                        return
                    }
                    guard !tienda.superficie.nombreUsuarioEnUso(nombre)
                    else {
                        aviso = "Ya hay un usuario llamado «\(nombre)»: "
                            + "dos con el mismo nombre no se distinguen."
                        return
                    }
                    guard tienda.superficie.usuarios.count
                            < Self.maxUsuarios else {
                        aviso = "Ya tienes \(Self.maxUsuarios) usuarios, "
                            + "el tope de la consola."
                        return
                    }
                    tienda.superficie.usuarios.append(Usuario(nombre: nombre))
                    nombreNuevo = ""
                }
                .disabled(tienda.superficie.usuarios.count
                          >= Self.maxUsuarios)
                if tienda.superficie.usuarios.count >= Self.maxUsuarios {
                    Text("Tope alcanzado: "
                         + textoCantidad(tienda.superficie.usuarios.count,
                                        "usuario", "usuarios") + ", "
                         + "máximo \(Self.maxUsuarios).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                NavigationLink("Miis (\(tienda.superficie.miis.count))") {
                    MiisView()
                }
                Text("Las partidas se guardan por usuario, como en el original. "
                     + "El usuario activo global se puede cambiar por juego en "
                     + "su página, en Partidas.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Usuarios")
        .alert("Usuarios", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .confirmationDialog("¿Borrar este usuario?",
                            isPresented: Binding(
                                get: { confirmarBorrar != nil },
                                set: { if !$0 { confirmarBorrar = nil } }),
                            titleVisibility: .visible) {
            Button("Seguir sin borrar", role: .cancel) {}
            Button("Borrar usuario", role: .destructive) {
                if let usuario = confirmarBorrar { borrar(usuario) }
                confirmarBorrar = nil
            }
        } message: {
            Text("Se borra «\(confirmarBorrar?.nombre ?? "")», su foto y "
                 + "sus registros de copias. Los archivos de sus copias "
                 + "en importadas/ y su partida viva en saves/ no se "
                 + "tocan: si lo vuelves a crear con otro ID, esa "
                 + "partida no será la suya.")
        }
    }

    private func subtitulo(_ usuario: Usuario) -> String {
        if let miiID = usuario.miiID,
           let mii = tienda.superficie.miis.first(where: { $0.id == miiID }) {
            return "Mii: \(mii.nombre)"
        }
        return usuario.tieneFoto ? "Foto propia" : "Sin foto"
    }

    private func borrar(_ usuario: Usuario) {
        // El primer usuario nunca se borra, ni por esta vía.
        guard tienda.superficie.usuarios.first?.id != usuario.id else {
            aviso = "El primer usuario no se puede borrar."
            return
        }
        tienda.superficie.usuarios.removeAll { $0.id == usuario.id }
        if PartidasJuegoView.componenteSeguro(usuario.id) {
            tienda.borrarFotoUsuario(id: usuario.id)
        }
        if tienda.superficie.usuarioActivoID == usuario.id {
            tienda.superficie.usuarioActivoID =
                tienda.superficie.usuarios.first?.id
        }
        tienda.superficie.usuarioPorJuego = tienda.superficie.usuarioPorJuego
            .filter { $0.value != usuario.id }
        // Sus registros de copias se van con él (el archivo no se toca).
        tienda.superficie.copiasPartida.removeAll {
            $0.usuarioID == usuario.id
        }
        if tienda.superficie.usuarios.isEmpty {
            tienda.superficie.usuarios = [Usuario(nombre: "Jugador 1")]
        }
    }
}

struct AvatarUsuario: View {
    @EnvironmentObject var tienda: Tienda
    let usuario: Usuario
    var tamano: CGFloat = 44

    var body: some View {
        Group {
            if let datos = tienda.fotosUsuarios[usuario.id],
               let imagen = UIImage(data: datos) {
                Image(uiImage: imagen).resizable().scaledToFill()
            } else if let miiID = usuario.miiID,
                      let mii = tienda.superficie.miis.first(where: { $0.id == miiID }) {
                MiiVista(mii: mii)
            } else {
                ZStack {
                    colorElegido
                    Text(String(usuario.nombre.prefix(1)).uppercased())
                        .font(.headline)
                        .foregroundStyle(.white)
                }
            }
        }
        .frame(width: tamano, height: tamano)
        .background(colorElegido)
        .clipShape(Circle())
    }

    /// El fondo elegido (los 8 del original, con su tono
    /// exacto) tiñe su avatar; un nombre guardado de la
    /// versión anterior se traduce al fondo más cercano.
    private var colorElegido: Color {
        let nombre = Usuario.colorValido(usuario.color)
        guard let fondo = Usuario.colores.first(
            where: { $0.nombre == nombre }) else { return .yellow }
        return Color(red: fondo.rojo, green: fondo.verde,
                     blue: fondo.azul)
    }
}

struct UsuarioEditorView: View {
    @EnvironmentObject var tienda: Tienda
    let usuarioID: String
    @State private var eligiendoFoto = false
    @State private var eligiendoFotoFirmware = false
    @State private var aviso: String?
    /// Borrador del nombre: se confirma al salir o con
    /// Intro, limpio y sin vacío ni duplicado; si no vale,
    /// se queda el nombre de antes y se dice por qué.
    @State private var nombreBorrador = ""

    private var indice: Int? {
        tienda.superficie.usuarios.firstIndex { $0.id == usuarioID }
    }

    var body: some View {
        Form {
            if let indice {
                Section {
                    HStack {
                        AvatarUsuario(usuario: tienda.superficie.usuarios[indice],
                                      tamano: 64)
                        TextField("Nombre", text: $nombreBorrador)
                            .onSubmit { confirmarNombre() }
                    }
                    HStack {
                        Text("Los juegos enseñan hasta 10 caracteres; "
                             + "más largo se guarda igual (32 bytes "
                             + "como mucho) y un juego puede cortarlo.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Text(Usuario.contadorNombre(nombreBorrador))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(
                                Usuario.nombreLargoParaJuegos(
                                    nombreBorrador)
                                    ? .orange : .secondary)
                    }
                    Button("Usar como usuario activo") {
                        tienda.superficie.usuarioActivoID = usuarioID
                    }
                    if tienda.superficie.usuarioActivo()?.id == usuarioID {
                        Label("Usuario activo", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                }
                Section("Imagen") {
                    Button("Elegir foto") { eligiendoFoto = true }
                    Button("Foto de mi firmware (.szs de chara/)") {
                        eligiendoFotoFirmware = true
                    }
                    if tienda.superficie.usuarios[indice].tieneFoto {
                        Button("Quitar foto", role: .destructive) {
                            tienda.borrarFotoUsuario(id: usuarioID)
                            tienda.superficie.usuarios[indice].tieneFoto = false
                        }
                    }
                    Picker("Color de fondo", selection: Binding(
                        get: { Usuario.colorValido(
                            tienda.superficie.usuarios[indice].color) },
                        set: { tienda.superficie.usuarios[indice].color = $0 })) {
                        ForEach(Usuario.colores.map { $0.nombre },
                                id: \.self) { nombre in
                            Text(nombre).tag(nombre)
                        }
                    }
                }
                Section("Mii") {
                    Picker("Mii de este usuario", selection: Binding(
                        get: { tienda.superficie.usuarios[indice].miiID ?? "" },
                        set: { tienda.superficie.usuarios[indice].miiID =
                            $0.isEmpty ? nil : $0 })) {
                        Text("Ninguno").tag("")
                        ForEach(tienda.superficie.miis) { mii in
                            Text(mii.nombre).tag(mii.id)
                        }
                    }
                    NavigationLink("Editar Miis") { MiisView() }
                    Text("La foto del Mii puede ser la imagen del usuario, como "
                         + "en el original.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Este usuario ya no existe.").foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Usuario")
        .onAppear {
            nombreBorrador = tienda.superficie.usuarios
                .first { $0.id == usuarioID }?.nombre ?? ""
        }
        .onDisappear { confirmarNombre() }
        .fileImporter(isPresented: $eligiendoFoto, allowedContentTypes: [.image],
                      allowsMultipleSelection: false) { resultado in
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                aviso = mensajeErrorSelector(error, que: "la foto")
                return
            }
            guard let url = urls.first, indice != nil else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            if let datos = url.datosSiNoPasaDe(5 * 1024 * 1024),
               UIImage(data: datos) != nil {
                if guardarFotoVerificada(datos) {
                    aviso = nil
                } else {
                    aviso = "La foto no se pudo guardar en el iPhone: "
                        + "no se ha marcado como foto del usuario."
                }
            } else {
                aviso = "Esa imagen no se pudo leer o pesa más de 5 MB."
            }
        }
        .fileImporter(isPresented: $eligiendoFotoFirmware,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: false) { resultado in
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                aviso = mensajeErrorSelector(
                    error, que: "la foto del firmware")
                return
            }
            guard let url = urls.first, indice != nil else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            // AvatarImage del firmware propio: 256x256 RGBA en
            // Yaz0 (salida de 256 KiB); un archivo de gigas no
            // es eso y no se carga entero para comprobarlo.
            if let datos = url.datosSiNoPasaDe(4 * 1024 * 1024),
               let imagen = MiiCharInfo.fotoFirmware(datos),
               let png = imagen.pngData() {
                if !guardarFotoVerificada(png) {
                    aviso = "La foto del firmware no se pudo guardar "
                        + "en el iPhone: nada se ha cambiado."
                }
            } else {
                aviso = "Esa no es una foto de perfil de firmware "
                    + "(chara/*.szs). Nada se ha cambiado."
            }
        }
        .alert("Usuario", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
    }

    /// Confirma el borrador: limpio (32 bytes), ni vacío ni
    /// repetido. Si no vale, el nombre guardado no cambia.
    private func confirmarNombre() {
        guard let indice else { return }
        let limpio = Usuario.nombreLimpio(nombreBorrador)
        let actual = tienda.superficie.usuarios[indice].nombre
        guard limpio != actual else { return }
        guard !limpio.isEmpty else {
            aviso = "El nombre no puede quedar vacío: se queda "
                + "«\(actual)»."
            nombreBorrador = actual
            return
        }
        guard !tienda.superficie.nombreUsuarioEnUso(
            limpio, excepto: usuarioID) else {
            aviso = "Ya hay un usuario llamado «\(limpio)»: se "
                + "queda «\(actual)»."
            nombreBorrador = actual
            return
        }
        tienda.superficie.usuarios[indice].nombre = limpio
        nombreBorrador = limpio
    }

    /// Guarda la foto y solo marca tieneFoto si la Tienda
    /// verifica la escritura en disco byte a byte. Si no
    /// está, se limpia la memoria y se devuelve false: sin
    /// foto fingida que desaparece al reabrir.
    private func guardarFotoVerificada(_ datos: Data) -> Bool {
        guard PartidasJuegoView.componenteSeguro(usuarioID)
        else { return false }
        let guardada = tienda.guardarFotoUsuario(
            id: usuarioID, datos: datos)
        let indice = tienda.superficie.usuarios
            .firstIndex { $0.id == usuarioID }
        guard guardada, let indice else {
            tienda.borrarFotoUsuario(id: usuarioID)
            if let indice {
                tienda.superficie.usuarios[indice].tieneFoto = false
            }
            return false
        }
        tienda.superficie.usuarios[indice].tieneFoto = true
        return true
    }
}

// MARK: - Miis

struct MiisView: View {
    @EnvironmentObject var tienda: Tienda
    @State private var nombreNuevo = ""
    @State private var importando = false
    @State private var comprobandoPiezas = false
    @State private var aviso: String?
    @State private var confirmarBorrar: Mii?

    var body: some View {
        Form {
            Section("Tus Miis") {
                if tienda.superficie.miis.isEmpty {
                    Text("Ningún Mii todavía. Crea uno o importa uno tuyo.")
                        .foregroundStyle(.secondary)
                }
                ForEach(tienda.superficie.miis) { mii in
                    NavigationLink {
                        MiiEditorView(miiID: mii.id)
                    } label: {
                        HStack(spacing: 12) {
                            MiiVista(mii: mii).frame(width: 44, height: 44)
                                .clipShape(Circle())
                            VStack(alignment: .leading) {
                                Text(mii.nombre)
                                Text(mii.origen).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .onDelete { indices in
                    // Confirmación antes de borrar, como el original.
                    if let indice = indices.first,
                       indice < tienda.superficie.miis.count {
                        confirmarBorrar = tienda.superficie.miis[indice]
                    }
                }
            }
            Section("Añadir") {
                TextField("Nombre del Mii", text: $nombreNuevo)
                Button("Crear Mii") {
                    let nombre = nombreNuevo.trimmingCharacters(in: .whitespaces)
                    guard !nombre.isEmpty else {
                        aviso = "Escribe un nombre primero."
                        return
                    }
                    guard tienda.superficie.miis.count < MiiCharInfo.maxMiis
                    else {
                        aviso = "Ya tienes \(MiiCharInfo.maxMiis) Miis, el "
                            + "tope de la consola."
                        return
                    }
                    tienda.superficie.miis.append(MiiCharInfo.nuevo(
                        nombre: nombre,
                        defecto: tienda.superficie.miis.count % 6))
                    MiiCharInfo.guardarBase(tienda.superficie.miis)
                    nombreNuevo = ""
                }
                Button("Importar Miis (MiiDatabase.dat, zip, StoreData o CharInfo)") {
                    importando = true
                }
                Text("Como el original: la base de otro emulador, un zip "
                     + "que la traiga o un Mii suelto. Los que ya tienes "
                     + "(mismo ID de creación) se saltan, no se reemplazan.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Firmware") {
                Button("Comprobar piezas Mii de mi firmware (carpeta miimodel)") {
                    comprobandoPiezas = true
                }
                Text("El dibujo exacto de consola sale de las piezas "
                     + "MiiModel de tu propio firmware. En Android la app "
                     + "las extrae al añadir el firmware; en iOS esa "
                     + "extracción aún no está, así que aquí se comprueba "
                     + "la carpeta ya extraída y la vista previa se "
                     + "declara dibujada por la app, no por la consola.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Miis")
        .fileImporter(isPresented: $importando, allowedContentTypes: [.item],
                      allowsMultipleSelection: false) { resultado in
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                aviso = mensajeErrorSelector(error, que: "los Miis")
                return
            }
            guard let url = urls.first else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            guard let datos = url.datosSiNoPasaDe(64 * 1024 * 1024)
            else {
                aviso = "Ese archivo no se pudo leer."
                return
            }
            let encontrados = MiiCharInfo.leer(datos)
            guard !encontrados.miis.isEmpty else {
                aviso = "Eso es \(encontrados.queEs): no trae ningún Mii "
                    + "que se pueda importar."
                return
            }
            let nuevos = MiiCharInfo.nuevos(
                mios: tienda.superficie.miis, encontrados: encontrados.miis)
            tienda.superficie.miis.append(contentsOf: nuevos)
            MiiCharInfo.guardarBase(tienda.superficie.miis)
            aviso = nuevos.isEmpty
                ? "Era \(encontrados.queEs), pero esos Miis ya los tienes "
                    + "o ya estás en el tope de \(MiiCharInfo.maxMiis)."
                : textoCantidad(nuevos.count, "Mii importado",
                                "Miis importados") + " de "
                    + "\(encontrados.queEs)."
                    + (nuevos.count < encontrados.miis.count
                       ? " Los demás ya los tenías o no cabían "
                           + "bajo el tope de \(MiiCharInfo.maxMiis)."
                       : "")
        }
        .fileImporter(isPresented: $comprobandoPiezas,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { resultado in
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                aviso = mensajeErrorSelector(
                    error, que: "la carpeta de piezas")
                return
            }
            guard let url = urls.first else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            if let piezas = MiiCharInfo.comprobarPiezas(carpeta: url) {
                aviso = "Piezas de tu firmware comprobadas: "
                    + "\(piezas.texturas) (\(piezas.partesTextura) partes) y "
                    + "\(piezas.formas) (\(piezas.partesForma) partes). El "
                    + "dibujo 3D exacto con ellas aún no está en iOS; la "
                    + "vista previa sigue siendo la de la app."
            } else {
                aviso = "Ahí no están las piezas MiiModel de un firmware "
                    + "(NXTexture*.dat y Shape*.dat). Nada se ha cambiado."
            }
        }
        .alert("Miis", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .confirmationDialog("¿Borrar este Mii?",
                            isPresented: Binding(
                                get: { confirmarBorrar != nil },
                                set: { if !$0 { confirmarBorrar = nil } }),
                            titleVisibility: .visible) {
            Button("Seguir sin borrar", role: .cancel) {}
            Button("Borrar Mii", role: .destructive) {
                if let mii = confirmarBorrar { borrar(mii) }
                confirmarBorrar = nil
            }
        } message: {
            Text("Se borra «\(confirmarBorrar?.nombre ?? "")» de tu "
                 + "lista y de la base que lee el motor. Los usuarios "
                 + "que lo usan quedan sin Mii.")
        }
    }

    private func borrar(_ mii: Mii) {
        tienda.superficie.miis.removeAll { $0.id == mii.id }
        MiiCharInfo.guardarBase(tienda.superficie.miis)
        for i in tienda.superficie.usuarios.indices
        where tienda.superficie.usuarios[i].miiID == mii.id {
            tienda.superficie.usuarios[i].miiID = nil
        }
    }
}

struct MiiEditorView: View {
    @EnvironmentObject var tienda: Tienda
    let miiID: String
    /// Pestaña elegida, en el orden del original
    /// (MiiEditor.TABS): Pelo, Ojos, Boca, Cejas, Nariz,
    /// Cara, Extras y Cuerpo. Cada una enseña solo sus
    /// campos CharInfo, no todo el editor de una vez.
    @State private var pestana: String = "Pelo"
    @State private var nombreBorrador = ""
    private static let pestanas: [String] = [
        "Pelo", "Ojos", "Boca", "Cejas", "Nariz", "Cara",
        "Extras", "Cuerpo",
    ]

    private var indice: Int? {
        tienda.superficie.miis.firstIndex { $0.id == miiID }
    }

    /// Selector de vista previa: escribe también su campo
    /// CharInfo y reescribe la base del motor. Antes solo
    /// cambiaba el dibujo y el juego seguía viendo el Mii de
    /// antes (piel, pelo, gafas, barba, favorito).
    private func campoMii(_ clave: WritableKeyPath<Mii, String>) -> Binding<String> {
        Binding(
            get: { tienda.superficie.miis.first { $0.id == miiID }?[keyPath: clave] ?? "" },
            set: { nuevo in
                guard let i = indice else { return }
                tienda.superficie.miis[i][keyPath: clave] = nuevo
                MiiCharInfo.asegurarCharInfo(
                    &tienda.superficie.miis[i])
                switch clave {
                case \Mii.piel:
                    tienda.superficie.miis[i].campos["faceline_color"] =
                        ["Muy clara": 0, "Clara": 2, "Media": 4,
                         "Morena": 6, "Oscura": 8][nuevo] ?? 2
                case \Mii.peloColor:
                    let color = ["Negro": 8, "Castaño": 6,
                        "Rubio": 3, "Rojo": 1, "Gris": 7][nuevo]
                    if let color {
                        tienda.superficie.miis[i]
                            .campos["hair_color"] = color
                        tienda.superficie.miis[i]
                            .campos["eyebrow_color"] = color
                    }
                case \Mii.gafas:
                    tienda.superficie.miis[i].campos["glass_type"] =
                        ["Sin gafas": 0, "Redondas": 1,
                         "Cuadradas": 2, "De sol": 3][nuevo] ?? 1
                case \Mii.barba:
                    // «Bigote» es mustache_type, no barba.
                    tienda.superficie.miis[i].campos["beard_type"] =
                        ["Sin barba": 0, "Bigote": 0,
                         "Barba corta": 1, "Barba larga": 2][nuevo] ?? 0
                    tienda.superficie.miis[i].campos["mustache_type"] =
                        nuevo == "Bigote" ? 1 : 0
                case \Mii.colorFavorito:
                    if let j = Usuario.colores.firstIndex(where: {
                        $0.nombre == nuevo
                    }) {
                        tienda.superficie.miis[i]
                            .campos["favorite_color"] = j
                    }
                default:
                    break
                }
                MiiCharInfo.guardarBase(tienda.superficie.miis)
            })
    }

    private func campoMiiDoble(_ clave: WritableKeyPath<Mii, Double>) -> Binding<Double> {
        Binding(
            get: { tienda.superficie.miis.first { $0.id == miiID }?[keyPath: clave] ?? 0.5 },
            set: { nuevo in
                guard let i = indice else { return }
                let limitado = min(max(nuevo, 0), 1)
                tienda.superficie.miis[i][keyPath: clave] = limitado
                MiiCharInfo.asegurarCharInfo(
                    &tienda.superficie.miis[i])
                if clave == \Mii.altura {
                    tienda.superficie.miis[i].campos["height"] =
                        Int((limitado * 127).rounded())
                } else if clave == \Mii.complexion {
                    tienda.superficie.miis[i].campos["build"] =
                        Int((limitado * 127).rounded())
                }
                MiiCharInfo.guardarBase(tienda.superficie.miis)
            })
    }

    /// Nombre confirmado al salir o con Intro: limpio (10
    /// caracteres, como el CharInfo) y base reescrita. Antes
    /// el campo escribía directo: vacío o larguísimo quedaba
    /// en la lista y la base del motor ni se enteraba.
    private func confirmarNombreMii() {
        guard let i = indice else { return }
        let limpio = MiiCharInfo.nombreLimpio(nombreBorrador)
        tienda.superficie.miis[i].nombre = limpio
        nombreBorrador = limpio
        MiiCharInfo.guardarBase(tienda.superficie.miis)
    }

    var body: some View {
        Form {
            if let indice {
                Section {
                    HStack {
                        MiiVista(mii: tienda.superficie.miis[indice])
                            .frame(width: 88, height: 88)
                            .clipShape(Circle())
                        TextField("Nombre", text: $nombreBorrador)
                            .onSubmit { confirmarNombreMii() }
                    }
                    Text("Vista previa dibujada por la app. El dibujo exacto "
                         + "sale de las piezas MiiModel de tu firmware, "
                         + "que en iOS aún no se extraen ni se dibujan.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.pestanas, id: \.self) { nombre in
                                Button(nombre) { pestana = nombre }
                                    .font(.subheadline.bold())
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        pestana == nombre
                                            ? Color.accentColor.opacity(0.18)
                                            : Color.secondary.opacity(0.12),
                                        in: Capsule())
                                    .foregroundStyle(
                                        pestana == nombre
                                            ? Color.accentColor : .primary)
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
                contenidoPestana
                Section(pestana) {
                    ForEach(camposPestana, id: \.clave) { campo in
                        Stepper(
                            "\(campo.etiqueta): \(valorCampo(campo))",
                            value: enlaceCampo(campo),
                            in: campo.minimo...campo.maximo)
                    }
                }
                Section {
                    ShareLink(item: textoMii(tienda.superficie.miis[indice])) {
                        Label("Compartir Mii", systemImage: "square.and.arrow.up")
                    }
                    Text("Cada campo es el del CharInfo de consola, con su "
                         + "rango; al cambiarlo se reescribe la base que "
                         + "lee el motor (DM_MII_DB). Los selectores de "
                         + "vista previa de estilo de pelo, ojos, boca, "
                         + "cejas y nariz solo dibujan: su campo de "
                         + "verdad es el paso a paso de esta pestaña.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Este Mii ya no existe.").foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Editar Mii")
        .onAppear {
            nombreBorrador = tienda.superficie.miis
                .first { $0.id == miiID }?.nombre ?? ""
        }
        .onDisappear { confirmarNombreMii() }
    }

    /// Los campos CharInfo de la pestaña, por su clave, como
    /// los grupos de cada pestaña del original (MiiEditor.TABS
    /// y EXTRA_FIELDS): Extras junta gafas, barba, bigote y
    /// lunar; Cuerpo lleva sexo, color favorito, altura y
    /// complexión.
    private var camposPestana: [MiiCharInfo.Campo] {
        let prefijos: [String]
        switch pestana {
        case "Pelo": prefijos = ["hair_"]
        case "Ojos": prefijos = ["eye_"]
        case "Boca": prefijos = ["mouth_"]
        case "Cejas": prefijos = ["eyebrow_"]
        case "Nariz": prefijos = ["nose_"]
        case "Cara": prefijos = ["faceline_"]
        case "Extras":
            prefijos = ["glass_", "beard_", "mustache_", "mole_"]
        default:
            return MiiCharInfo.campos.filter {
                ["gender", "favorite_color", "height", "build"]
                    .contains($0.clave)
            }
        }
        return MiiCharInfo.campos.filter { campo in
            prefijos.contains { campo.clave.hasPrefix($0) }
        }
    }

    /// Los selectores rápidos de la vista previa, en su
    /// pestaña: la piel en Cara, el estilo y color en Pelo,
    /// gafas y barba en Extras y el cuerpo en Cuerpo.
    @ViewBuilder private var contenidoPestana: some View {
        switch pestana {
        case "Cara":
            Section("Vista previa") {
                selector("Piel", campoMii(\.piel),
                         ["Muy clara", "Clara", "Media", "Morena", "Oscura"])
            }
        case "Ojos":
            Section("Vista previa") {
                selector("Ojos", campoMii(\.ojos),
                         ["Normales", "Grandes", "Pequeños", "Cerrados", "Guiño"])
            }
        case "Boca":
            Section("Vista previa") {
                selector("Boca", campoMii(\.boca),
                         ["Sonrisa", "Abierta", "Seria", "Pequeña"])
            }
        case "Cejas":
            Section("Vista previa") {
                selector("Cejas", campoMii(\.cejas),
                         ["Normales", "Gruesas", "Finas", "Arqueadas"])
            }
        case "Nariz":
            Section("Vista previa") {
                selector("Nariz", campoMii(\.nariz),
                         ["Normal", "Pequeña", "Grande", "Redonda"])
            }
        case "Extras":
            Section("Vista previa") {
                selector("Gafas", campoMii(\.gafas),
                         ["Sin gafas", "Redondas", "Cuadradas", "De sol"])
                selector("Barba", campoMii(\.barba),
                         ["Sin barba", "Bigote", "Barba corta", "Barba larga"])
            }
        case "Cuerpo":
            Section("Vista previa") {
                selector("Color favorito", campoMii(\.colorFavorito),
                         Usuario.colores.map { $0.nombre })
                HStack {
                    Text("Altura")
                    Slider(value: campoMiiDoble(\.altura), in: 0...1)
                }
                HStack {
                    Text("Complexión")
                    Slider(value: campoMiiDoble(\.complexion), in: 0...1)
                }
            }
        default:
            Section("Vista previa") {
                selector("Estilo", campoMii(\.peloEstilo),
                         ["Corto", "Largo", "Rizado", "Cresta", "Calvo", "Coleta"])
                selector("Color", campoMii(\.peloColor),
                         ["Negro", "Castaño", "Rubio", "Rojo", "Gris", "Azul", "Rosa"])
            }
        }
    }

    private func valorCampo(_ campo: MiiCharInfo.Campo) -> Int {
        tienda.superficie.miis.first { $0.id == miiID }?
            .campos[campo.clave] ?? campo.minimo
    }

    private func enlaceCampo(_ campo: MiiCharInfo.Campo) -> Binding<Int> {
        Binding(
            get: { valorCampo(campo) },
            set: { nuevo in
                guard let indice else { return }
                MiiCharInfo.asegurarCharInfo(
                    &tienda.superficie.miis[indice])
                tienda.superficie.miis[indice].campos[campo.clave] =
                    max(campo.minimo, min(campo.maximo, nuevo))
                MiiCharInfo.sincronizarVistaPrevia(
                    &tienda.superficie.miis[indice])
                MiiCharInfo.guardarBase(tienda.superficie.miis)
            })
    }

    private func selector(_ titulo: String, _ valor: Binding<String>,
                          _ opciones: [String]) -> some View {
        Picker(titulo, selection: valor) {
            ForEach(opciones, id: \.self) { Text($0).tag($0) }
        }
    }

    private func textoMii(_ mii: Mii) -> String {
        guard let datos = try? JSONEncoder().encode(mii),
              let texto = String(data: datos, encoding: .utf8) else { return "{}" }
        return texto
    }
}

/// Vista previa del Mii dibujada con formas: piel, pelo, ojos, boca, gafas.
struct MiiVista: View {
    let mii: Mii

    private var piel: Color {
        switch mii.piel {
        case "Muy clara": return Color(red: 1.0, green: 0.90, blue: 0.80)
        case "Media": return Color(red: 0.93, green: 0.74, blue: 0.58)
        case "Morena": return Color(red: 0.76, green: 0.54, blue: 0.38)
        case "Oscura": return Color(red: 0.52, green: 0.35, blue: 0.24)
        default: return Color(red: 0.98, green: 0.83, blue: 0.68)
        }
    }

    private var pelo: Color {
        switch mii.peloColor {
        case "Castaño": return .brown
        case "Rubio": return .yellow
        case "Rojo": return .orange
        case "Gris": return .gray
        case "Azul": return .blue
        case "Rosa": return .pink
        default: return .black
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w: CGFloat = geo.size.width
            let h: CGFloat = geo.size.height
            let altoPelo: CGFloat = h * (mii.peloEstilo == "Largo"
                ? CGFloat(0.62) : CGFloat(0.42))
            ZStack {
                Circle().fill(piel)
                if mii.peloEstilo != "Calvo" {
                    Ellipse().fill(pelo)
                        .frame(width: w * 0.92, height: altoPelo)
                        .position(x: w / 2, y: h * 0.20)
                }
                // Ojos
                HStack(spacing: w * 0.24) {
                    ojo; ojo
                }
                .position(x: w / 2, y: h * 0.48)
                // Nariz y boca
                Capsule().fill(Color.black.opacity(0.35))
                    .frame(width: w * 0.05, height: h * 0.12)
                    .position(x: w / 2, y: h * 0.62)
                boca(w: w, h: h)
                if mii.gafas != "Sin gafas" {
                    HStack(spacing: w * 0.08) {
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.black.opacity(0.75), lineWidth: 2)
                            .frame(width: w * 0.30, height: h * 0.22)
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.black.opacity(0.75), lineWidth: 2)
                            .frame(width: w * 0.30, height: h * 0.22)
                    }
                    .position(x: w / 2, y: h * 0.48)
                }
                if mii.barba != "Sin barba" {
                    Ellipse().fill(pelo.opacity(0.85))
                        .frame(width: w * 0.62, height: h * 0.30)
                        .position(x: w / 2, y: h * 0.86)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder private var ojo: some View {
        let ladoOjo: CGFloat = mii.ojos == "Grandes" ? 9 : 6
        if mii.ojos == "Cerrados" {
            Capsule().fill(Color.black).frame(width: 12, height: 2)
        } else {
            Circle().fill(Color.black)
                .frame(width: ladoOjo, height: ladoOjo)
        }
    }

    private func boca(w: CGFloat, h: CGFloat) -> some View {
        let anchoBoca: CGFloat = w * (mii.boca == "Pequeña"
            ? CGFloat(0.14) : CGFloat(0.28))
        return Group {
            if mii.boca == "Abierta" {
                Ellipse().fill(Color.black.opacity(0.7))
                    .frame(width: w * 0.22, height: h * 0.14)
            } else if mii.boca == "Seria" {
                Capsule().fill(Color.black.opacity(0.7))
                    .frame(width: w * 0.24, height: 2)
            } else {
                Capsule().fill(Color.black.opacity(0.7))
                    .frame(width: anchoBoca, height: 3)
            }
        }
        .position(x: w / 2, y: h * 0.76)
    }
}

/// «¿Quién juega?» al abrir, como el original si hay varios usuarios.
struct QuienJuegaView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dismiss) private var cerrar

    var body: some View {
        NavigationStack {
            List(tienda.superficie.usuarios) { usuario in
                Button {
                    tienda.superficie.usuarioActivoID = usuario.id
                    cerrar()
                } label: {
                    HStack(spacing: 12) {
                        AvatarUsuario(usuario: usuario, tamano: 52)
                        Text(usuario.nombre).foregroundStyle(.primary)
                        Spacer()
                        if tienda.superficie.usuarioActivo()?.id == usuario.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                }
            }.temaFormulario()
            .navigationTitle("¿Quién juega?")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Ahora no") { cerrar() }
                }
            }
        }
    }
}
