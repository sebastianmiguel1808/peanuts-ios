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
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    @State private var nombreNuevo = ""
    @State private var aviso: String?
    @State private var confirmarBorrar: Usuario?

    /// Tope de la consola (USERS_MAX del motor): 8 usuarios.
    private static let maxUsuarios = 8

    var body: some View {
        // Activo y nombres de Mii una vez por
        // render (r95): usuarioActivo() se
        // preguntaba por fila y otra vez para
        // accesibilidad, y subtitulo escaneaba
        // los Miis (hasta 100) por usuario.
        // El primer Mii con cada id manda,
        // como first(where:).
        let activoID = tienda.superficie
            .usuarioActivo()?.id
        var nombresMii: [String: String] = [:]
        for mii in tienda.superficie.miis
        where nombresMii[mii.id] == nil {
            nombresMii[mii.id] = mii.nombre
        }
        return Form {
            Section("¿Quién juega?") {
                Toggle("Preguntar «¿Quién juega?» al abrir",
                       isOn: $tienda.superficie.preguntarQuienJuega)
                // Identidad por posición: con id repetido
                // SwiftUI reutilizaba la fila de otro usuario.
                ForEach(Array(tienda.superficie.usuarios
                                .enumerated()),
                        id: \.offset) { _, usuario in
                    NavigationLink {
                        UsuarioEditorView(usuarioID: usuario.id).id(usuario.id) // (r67)
                    } label: {
                        HStack(spacing: 12) {
                            AvatarUsuario(usuario: usuario, tamano: 44)
                            VStack(alignment: .leading) {
                                Text(usuario.nombre)
                                Text(subtitulo(
                                    usuario,
                                    nombresMii: nombresMii))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if activoID == usuario.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(tema.hoja)
                            }
                        }
                    }
                    // Activo solo por el checkmark verde:
                    // VoiceOver no lo decía (r44).
                    .accessibilityValue(
                        activoID == usuario.id
                            ? "Usuario activo" : "")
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
                // CAP_WORDS del nameDialog original: cada
                // palabra con mayúscula, no solo la primera
                // de la frase que pone SwiftUI (r58).
                TextField("Nombre", text: $nombreNuevo)
                    .textInputAutocapitalization(.words)
                    // Intro = OK, como el Done del
                    // nameDialog original (r60).
                    .onSubmit { crearUsuario() }
                    .onChange(of: nombreNuevo) { _, nuevo in
                        if nuevo.utf8.count > 128 {
                            nombreNuevo = textoAcotado(nuevo, maximo: 128)
                        }
                    }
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
                                ? TemaPeanuts.aviso : .secondary)
                }
                Button("Crear usuario") { crearUsuario() }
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
        // Desplazar pliega el teclado (r91): este Form
        // tiene campos y no lo hacía.
        .scrollDismissesKeyboard(.interactively)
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

    private func crearUsuario() {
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

    private func subtitulo(
        _ usuario: Usuario,
        nombresMii: [String: String]) -> String {
        if let miiID = usuario.miiID,
           let nombre = nombresMii[miiID] {
            return "Mii: \(nombre)"
        }
        return usuario.tieneFoto ? "Foto propia" : "Sin foto"
    }

    private func borrar(_ usuario: Usuario) {
        // El primer usuario nunca se borra, ni por esta vía.
        guard tienda.superficie.usuarios.first?.id != usuario.id else {
            aviso = "El primer usuario no se puede borrar."
            return
        }
        // Una sola fila, la confirmada: con un id repetido
        // en datos viejos, buscar por id borraba la primera
        // fila con ese id aunque el diálogo nombrara a la
        // otra (la clase de la confirmación amiibo de r29),
        // y removeAll borraba también al otro usuario que
        // lo comparte. Foto, activo y registros solo se
        // limpian si no queda nadie con ese id.
        if let indice = tienda.superficie.usuarios
            .firstIndex(of: usuario)
            ?? tienda.superficie.usuarios
            .firstIndex(where: { $0.id == usuario.id }) {
            tienda.superficie.usuarios.remove(at: indice)
        }
        let quedaOtro = tienda.superficie.usuarios
            .contains { $0.id == usuario.id }
        // La foto se promete borrada en el diálogo: si no
        // se pudo, se dice en vez de dejarla en disco en
        // silencio tras quitar al usuario.
        var fotoQueda = false
        if !quedaOtro,
           PartidasJuegoView.componenteSeguro(usuario.id) {
            fotoQueda = !tienda.borrarFotoUsuario(id: usuario.id)
        }
        if !quedaOtro,
           tienda.superficie.usuarioActivoID == usuario.id {
            tienda.superficie.usuarioActivoID =
                tienda.superficie.usuarios.first?.id
        }
        if !quedaOtro {
            tienda.superficie.usuarioPorJuego =
                tienda.superficie.usuarioPorJuego
                .filter { $0.value != usuario.id }
            // Sus registros de copias se van con él
            // (el archivo no se toca).
            tienda.superficie.copiasPartida.removeAll {
                $0.usuarioID == usuario.id
            }
        }
        if tienda.superficie.usuarios.isEmpty {
            tienda.superficie.usuarios = [Usuario(nombre: "Jugador 1")]
        }
        if fotoQueda {
            aviso = "Se borró el usuario, pero su foto no se "
                + "pudo borrar del iPhone."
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
               let imagen = AmiiboBase.imagenAcotada(
                datos, maximoLado: 256) {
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
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    @Environment(\.scenePhase) private var faseEscena
    let usuarioID: String
    @State private var eligiendoFoto = false
    @State private var eligiendoFotoFirmware = false
    @State private var destinoFoto: String? // (r67)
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
                            .textInputAutocapitalization(.words)
                            .onSubmit { confirmarNombre() }
                            .onChange(of: nombreBorrador) { _, nuevo in
                                if nuevo.utf8.count > 128 {
                                    nombreBorrador = textoAcotado(nuevo, maximo: 128)
                                }
                            }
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
                                    ? TemaPeanuts.aviso : .secondary)
                    }
                    Button("Usar como usuario activo") {
                        tienda.superficie.usuarioActivoID = usuarioID
                    }
                    if tienda.superficie.usuarioActivo()?.id == usuarioID {
                        Label("Usuario activo", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(tema.hoja)
                    }
                }
                Section("Imagen") {
                    Button("Elegir foto") { destinoFoto = usuarioID; eligiendoFoto = true }
                    Button("Foto de mi firmware (.szs de chara/)") {
                        destinoFoto = usuarioID
                        eligiendoFotoFirmware = true
                    }
                    if tienda.superficie.usuarios[indice].tieneFoto {
                        Button("Quitar foto", role: .destructive) {
                            if tienda.borrarFotoUsuario(id: usuarioID) {
                                // Por id al tocar, no el índice
                                // del render: borrado en otra
                                // ventana, ese índice era de
                                // otro usuario o fuera de rango.
                                if let i = tienda.superficie.usuarios
                                    .firstIndex(where: {
                                        $0.id == usuarioID
                                    }) {
                                    tienda.superficie.usuarios[i]
                                        .tieneFoto = false
                                }
                            } else {
                                aviso = "La foto no se pudo borrar "
                                    + "del iPhone y sigue puesta: "
                                    + "comprueba que queda espacio "
                                    + "libre y vuelve a intentarlo."
                            }
                        }
                    }
                    Picker("Color de fondo", selection: Binding(
                        get: { Usuario.colorValido(
                            tienda.superficie.usuarios
                                .first { $0.id == usuarioID }?.color
                                ?? "") },
                        set: { nuevo in
                            if let i = tienda.superficie.usuarios
                                    .firstIndex(where: {
                                        $0.id == usuarioID
                                    }) {
                                tienda.superficie.usuarios[i]
                                    .color = nuevo
                            }
                        })) {
                        ForEach(Usuario.colores.map { $0.nombre },
                                id: \.self) { nombre in
                            Text(nombre).tag(nombre)
                        }
                    }
                }
                Section("Mii") {
                    Picker("Mii de este usuario", selection: Binding(
                        get: { tienda.superficie.usuarios
                            .first { $0.id == usuarioID }?.miiID ?? "" },
                        set: { nuevo in
                            if let i = tienda.superficie.usuarios
                                    .firstIndex(where: {
                                        $0.id == usuarioID
                                    }) {
                                tienda.superficie.usuarios[i].miiID =
                                    nuevo.isEmpty ? nil : nuevo
                            }
                        })) {
                        Text("Ninguno").tag("")
                        ForEach(Array(tienda.superficie.miis
                                        .enumerated()),
                                id: \.offset) { _, mii in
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
        // Desplazar pliega el teclado (r91): este Form
        // tiene campos y no lo hacía.
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Usuario")
        .onAppear {
            nombreBorrador = tienda.superficie.usuarios
                .first { $0.id == usuarioID }?.nombre ?? ""
        }
        .onDisappear { confirmarNombre(alSalir: true) }
        .onChange(of: usuarioID) { antes, nuevo in
            // Confirmar el borrador del anterior: resembrar
            // lo descartaba en silencio (r67).
            confirmarNombre(alSalir: true, id: antes)
            destinoFoto = nil
            // Vista reusada con otro usuario: el borrador
            // era del anterior y al salir se lo ponía a
            // este (gemelo del editor táctil r64) (r65).
            nombreBorrador = tienda.superficie.usuarios
                .first { $0.id == nuevo }?.nombre ?? ""
            aviso = nil
            eligiendoFoto = false
            eligiendoFotoFirmware = false
        }
        .onChange(of: faseEscena) { _, nueva in
            // Como en Local: sin esto, editar el nombre y
            // que el sistema mate la app en segundo plano
            // lo perdía (onDisappear no llega).
            if nueva == .background {
                confirmarNombre(alSalir: true)
                tienda.guardarEstadoAhora()
            }
        }
        .fileImporter(isPresented: $eligiendoFoto, allowedContentTypes: [.image],
                      allowsMultipleSelection: false) { resultado in
            // Selector abierto al cambiar de usuario: la
            // foto no va al nuevo (r67).
            guard destinoFoto == usuarioID else { return }
            destinoFoto = nil
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                aviso = mensajeErrorSelector(error, que: "la foto")
                return
            }
            guard let url = urls.first, indice != nil else {
                aviso = "El selector no devolvió ningún "
                    + "archivo. Inténtalo de nuevo."
                return
            }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            if let datos = url.datosSiNoPasaDe(5 * 1024 * 1024),
               AmiiboBase.esFotoSegura(datos),
               AmiiboBase.imagenAcotada(datos, maximoLado: 64) != nil {
                if guardarFotoVerificada(datos) {
                    aviso = nil
                } else {
                    aviso = "La foto no se pudo guardar en el iPhone: "
                        + "no se ha marcado como foto del usuario."
                }
            } else {
                aviso = "Esa imagen no se pudo leer, pesa más de "
                    + "5 MB o tiene unas dimensiones imposibles."
            }
        }
        .fileImporter(isPresented: $eligiendoFotoFirmware,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: false) { resultado in
            guard destinoFoto == usuarioID else { return }
            destinoFoto = nil
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                aviso = mensajeErrorSelector(
                    error, que: "la foto del firmware")
                return
            }
            guard let url = urls.first, indice != nil else {
                aviso = "El selector no devolvió ningún "
                    + "archivo. Inténtalo de nuevo."
                return
            }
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
    /// Al salir, el aviso va al global: el de esta pantalla
    /// se iba con ella y el nombre rechazado volvía en
    /// silencio al anterior.
    private func confirmarNombre(alSalir: Bool = false,
                                 id: String? = nil) {
        let destino = id ?? usuarioID
        guard let indice = tienda.superficie.usuarios
            .firstIndex(where: { $0.id == destino })
        else { return }
        let limpio = Usuario.nombreLimpio(nombreBorrador)
        let actual = tienda.superficie.usuarios[indice].nombre
        guard limpio != actual else { return }
        guard !limpio.isEmpty else {
            let texto = "El nombre no puede quedar vacío: se queda "
                + "«\(actual)»."
            if alSalir { tienda.aviso = texto } else { aviso = texto }
            nombreBorrador = actual
            return
        }
        guard !tienda.superficie.nombreUsuarioEnUso(
            limpio, excepto: destino) else {
            let texto = "Ya hay un usuario llamado «\(limpio)»: se "
                + "queda «\(actual)»."
            if alSalir { tienda.aviso = texto } else { aviso = texto }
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
        // Borrado con el selector abierto: escribir la
        // foto y no encontrar la fila dejaba el archivo
        // huérfano en disco diciendo que no se guardó.
        guard tienda.superficie.usuarios
            .contains(where: { $0.id == usuarioID })
        else { return false }
        let guardada = tienda.guardarFotoUsuario(
            id: usuarioID, datos: datos)
        let indice = tienda.superficie.usuarios
            .firstIndex { $0.id == usuarioID }
        guard guardada, let indice else {
            // No borrar: la escritura atómica falló y la foto
            // anterior sigue en disco y en memoria; borrarla
            // aquí la perdía y el aviso decía que nada cambió.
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

    /// La base del motor se reescribe y, si no se pudo, se
    /// dice: antes el fallo se tragaba y el juego seguía
    /// viendo la lista vieja sin que nadie lo supiera.
    private func crearMii() {
        // trim() de Java (r59), como cleanName:
        // un nombre de solo NBSP no es vacío.
        let nombre = ModKits.recortarJava(nombreNuevo)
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
        _ = guardarBaseYAvisar()
        nombreNuevo = ""
    }

    private func guardarBaseYAvisar() -> Bool {
        if MiiCharInfo.guardarBase(tienda.superficie.miis) == nil {
            aviso = "La lista se ha guardado en la app, pero la "
                + "base que lee el motor no se pudo escribir: "
                + "comprueba que queda espacio libre."
            return false
        }
        return true
    }

    /// Duplicar, como el original (MiiActivity.duplicate):
    /// misma cara, nombre con « 2» e ID de creación nuevo;
    /// sin él no había forma de copiar un Mii (r62).
    private func duplicar(_ mii: Mii) {
        guard tienda.superficie.miis.count < MiiCharInfo.maxMiis
        else {
            aviso = "Ya tienes \(MiiCharInfo.maxMiis) Miis. "
                + "Borra uno primero."
            return
        }
        var copia = mii
        copia.id = UUID().uuidString
        copia.nombre = MiiCharInfo.nombreCopia(mii.nombre)
        copia.createID = MiiCharInfo.createIDNuevo()
        tienda.superficie.miis.append(copia)
        _ = guardarBaseYAvisar()
    }

    var body: some View {
        Form {
            Section("Tus Miis") {
                if tienda.superficie.miis.isEmpty {
                    Text("Ningún Mii todavía. Crea uno o importa uno tuyo.")
                        .foregroundStyle(.secondary)
                } else {
                    // Duplicar solo salía en el menú
                    // contextual, sin pista (r92).
                    Text("Mantén pulsado un Mii para "
                         + "duplicarlo.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // Identidad por posición, como usuarios.
                // Por índices (r93): Array(enumerated())
                // copiaba los 100 Miis en cada render.
                ForEach(tienda.superficie.miis.indices,
                        id: \.self) { i in
                    let mii = tienda.superficie.miis[i]
                    NavigationLink {
                        MiiEditorView(miiID: mii.id).id(mii.id) // (r67)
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
                    // Duplicar, como el original (r62).
                    .contextMenu {
                        Button("Duplicar \(mii.nombre)") {
                            duplicar(mii)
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
                    // Como el nombre de usuario (r84).
                    .textInputAutocapitalization(.words)
                    .onSubmit { crearMii() }
                    .onChange(of: nombreNuevo) { _, nuevo in
                        if nuevo.utf8.count > 64 {
                            nombreNuevo = textoAcotado(nuevo, maximo: 64)
                        }
                    }
                Button("Crear Mii") { crearMii() }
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
        // Desplazar pliega el teclado (r91): este Form
        // tiene campos y no lo hacía.
        .scrollDismissesKeyboard(.interactively)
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
            guard let url = urls.first else {
                aviso = "El selector no devolvió ningún "
                    + "archivo. Inténtalo de nuevo."
                return
            }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            // 20 MiB basta: fuera de zip el tope es 1 MiB y
            // el zip descomprime como mucho 16 MiB. Cargar
            // 64 MiB para rechazarlos después era memoria
            // regalada en LiveContainer.
            guard let datos = url.datosSiNoPasaDe(20 * 1024 * 1024)
            else {
                aviso = "Ese archivo no se pudo leer o es "
                    + "demasiado grande para traer Miis."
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
            let baseGuardada = guardarBaseYAvisar()
            aviso = !baseGuardada ? aviso : nuevos.isEmpty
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
            guard let url = urls.first else {
                aviso = "El selector no devolvió ningún "
                    + "archivo. Inténtalo de nuevo."
                return
            }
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
        // Una sola fila, la confirmada: un id repetido en
        // datos viejos borraba también al otro Mii con
        // removeAll, y buscando por id caía la primera fila
        // con ese id aunque el diálogo nombrara a la otra.
        // Los usuarios que lo usan solo quedan sin Mii si
        // no queda otro con ese id.
        if let indice = tienda.superficie.miis
            .firstIndex(of: mii)
            ?? tienda.superficie.miis
            .firstIndex(where: { $0.id == mii.id }) {
            tienda.superficie.miis.remove(at: indice)
        }
        _ = guardarBaseYAvisar()
        guard !tienda.superficie.miis
            .contains(where: { $0.id == mii.id }) else { return }
        for i in tienda.superficie.usuarios.indices
        where tienda.superficie.usuarios[i].miiID == mii.id {
            tienda.superficie.usuarios[i].miiID = nil
        }
    }
}

struct MiiEditorView: View {
    @EnvironmentObject var tienda: Tienda
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    @Environment(\.scenePhase) private var faseEscena
    let miiID: String
    /// Pestaña elegida, en el orden del original
    /// (MiiEditor.TABS): Pelo, Ojos, Boca, Cejas, Nariz,
    /// Cara, Extras y Cuerpo. Cada una enseña solo sus
    /// campos CharInfo, no todo el editor de una vez.
    @State private var pestana: String = "Pelo"
    @State private var nombreBorrador = ""
    @State private var aviso: String?
    @State private var tareaGuardadoBase: Task<Void, Never>?
    @State private var guardadoBasePendiente = false
    /// Deshacer del original (MiiEditor.undo): una foto
    /// por cambio; el arrastre de un deslizador, una sola
    /// (r62).
    @State private var pilaDeshacer: [Mii] = []
    @State private var ultimoEmpujeDeslizador = Date.distantPast
    @State private var exportandoMii = false

    private func empujarDeshacer() {
        guard let i = indice else { return }
        pilaDeshacer.append(tienda.superficie.miis[i])
        if pilaDeshacer.count > 50 {
            pilaDeshacer.removeFirst()
        }
    }

    private func deshacer() {
        guard let i = indice else { return }
        // La foto es de campos (snapshot del original):
        // id, nombre, createID y origen son de este Mii
        // y deshacer no los revierte; una foto igual a
        // lo de ahora se descarta sin tragarse el paso
        // bueno de debajo (gemelo r64) (r65).
        while let foto = pilaDeshacer.popLast() {
            var restaurado = foto
            let actual = tienda.superficie.miis[i]
            restaurado.id = actual.id
            restaurado.nombre = actual.nombre
            restaurado.createID = actual.createID
            restaurado.origen = actual.origen
            if restaurado == actual { continue }
            tienda.superficie.miis[i] = restaurado
            guardarBaseYAvisar()
            return
        }
    }

    private func aleatorio() {
        guard let i = indice else { return }
        let antes = tienda.superficie.miis[i]
        empujarDeshacer()
        MiiCharInfo.aleatorizar(&tienda.superficie.miis[i])
        if tienda.superficie.miis[i] == antes,
           !pilaDeshacer.isEmpty {
            pilaDeshacer.removeLast()
        }
        guardarBaseYAvisar()
    }

    /// Al salir, el aviso va al global: el volcado final
    /// (onDisappear) avisaba en una pantalla que ya se iba
    /// y el fallo de la base quedaba en silencio.
    private func guardarBaseYAvisar(alSalir: Bool = false) {
        tareaGuardadoBase?.cancel()
        tareaGuardadoBase = nil
        guardadoBasePendiente = false
        if MiiCharInfo.guardarBase(tienda.superficie.miis) == nil {
            let texto = "El cambio se ha guardado en la app, pero la "
                + "base que lee el motor no se pudo escribir: "
                + "comprueba que queda espacio libre."
            if alSalir {
                if tienda.aviso == nil { tienda.aviso = texto }
            } else if aviso == nil {
                aviso = texto
            }
        }
    }

    /// Para los sliders: cada tick reescribía miis.tsv y
    /// database.bin (con relectura de lo anterior) en el
    /// hilo principal. Se agrupa a 400 ms y se vuelca al
    /// salir del editor.
    private func programarGuardadoBase() {
        guardadoBasePendiente = true
        tareaGuardadoBase?.cancel()
        tareaGuardadoBase = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            guardarBaseYAvisar()
        }
    }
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
                if tienda.superficie.miis[i][keyPath: clave]
                    != nuevo {
                    empujarDeshacer()
                }
                tienda.superficie.miis[i][keyPath: clave] = nuevo
                MiiCharInfo.asegurarCharInfo(
                    &tienda.superficie.miis[i])
                switch clave {
                case \Mii.piel:
                    tienda.superficie.miis[i].campos["faceline_color"] =
                        MiiCharInfo.pielACampo[nuevo] ?? 7
                case \Mii.peloColor:
                    let color = MiiCharInfo.peloACampo[nuevo]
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
                    if let j = MiiCharInfo.coloresFavoritos
                        .firstIndex(of: nuevo) {
                        tienda.superficie.miis[i]
                            .campos["favorite_color"] = j
                    }
                default:
                    break
                }
                guardarBaseYAvisar()
            })
    }

    private func campoMiiDoble(_ clave: WritableKeyPath<Mii, Double>) -> Binding<Double> {
        Binding(
            get: { tienda.superficie.miis.first { $0.id == miiID }?[keyPath: clave] ?? 0.5 },
            set: { nuevo in
                guard let i = indice else { return }
                // NaN no se acota con min/max (r85): en
                // Swift min(max(NaN,0),1) es NaN y el
                // Int((NaN*127).rounded()) de abajo
                // crasheaba; asegurarCharInfo sanea el
                // campo guardado, no esta variable.
                let limitado = nuevo.isFinite
                    ? min(max(nuevo, 0), 1) : 0.5
                // Un arrastre, una foto de Deshacer (r62);
                // sin cambio no hay foto (r65). Edad
                // negativa (reloj movido atrás, r96)
                // también empuja: si no, el primer
                // arrastre tras el cambio de hora no
                // dejaba foto y no se podía deshacer.
                let desdeEmpuje = Date().timeIntervalSince(
                    ultimoEmpujeDeslizador)
                if limitado != tienda.superficie.miis[i][keyPath: clave],
                   desdeEmpuje > 0.8 || desdeEmpuje < 0 {
                    empujarDeshacer()
                }
                ultimoEmpujeDeslizador = Date()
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
                programarGuardadoBase()
            })
    }

    /// Nombre confirmado al salir o con Intro: limpio (10
    /// caracteres, como el CharInfo) y base reescrita. Antes
    /// el campo escribía directo: vacío o larguísimo quedaba
    /// en la lista y la base del motor ni se enteraba.
    private func confirmarNombreMii(alSalir: Bool = false,
                                    id: String? = nil) {
        guard let i = tienda.superficie.miis
            .firstIndex(where: { $0.id == (id ?? miiID) })
        else { return }
        let limpio = MiiCharInfo.nombreLimpio(nombreBorrador)
        tienda.superficie.miis[i].nombre = limpio
        nombreBorrador = limpio
        guardarBaseYAvisar(alSalir: alSalir)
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
                            .textInputAutocapitalization(.words)
                            .onSubmit { confirmarNombreMii() }
                            .onChange(of: nombreBorrador) { _, nuevo in
                                if nuevo.utf8.count > 64 {
                                    nombreBorrador = textoAcotado(nuevo, maximo: 64)
                                }
                            }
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
                                            ? tema.acento.opacity(0.18)
                                            : Color.secondary.opacity(0.12),
                                        in: Capsule())
                                    .foregroundStyle(
                                        pestana == nombre
                                            ? tema.acento : .primary)
                                    // Objetivo 44 pt (r89):
                                    // la píldora medía ~32.
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                    .buttonStyle(.plain)
                                    .accessibilityAddTraits(
                                        pestana == nombre
                                            ? AccessibilityTraits(
                                                [.isButton, .isSelected])
                                            : .isButton)
                            }
                        }
                    }
                }
                contenidoPestana
                Section(pestana) {
                    ForEach(camposPestana, id: \.clave) { campo in
                        Stepper(
                            "\(campo.etiqueta): \(valorCampo(campo, indice: indice))",
                            value: enlaceCampo(campo, indice: indice),
                            in: campo.minimo...campo.maximo)
                    }
                }
                Section {
                    // Aleatorio y Deshacer, como el
                    // original (MiiEditor, r62).
                    Button("Aleatorio") { aleatorio() }
                    Button("Deshacer") { deshacer() }
                        .disabled(pilaDeshacer.isEmpty)
                    // Bajo demanda (r94): ShareLink
                    // construía la exportación JSON en
                    // cada render del editor, también
                    // en cada tick de slider.
                    Button {
                        exportandoMii = true
                    } label: {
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
        // Desplazar pliega el teclado (r91): este Form
        // tiene campos y no lo hacía.
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Editar Mii")
        .sheet(isPresented: $exportandoMii) {
            NavigationStack {
                Form {
                    if let indice {
                        ShareLink(
                            item: textoMii(
                                tienda.superficie
                                    .miis[indice])) {
                            Label("Compartir Mii",
                                  systemImage:
                                    "square.and.arrow.up")
                        }
                    }
                }.temaFormulario()
                .navigationTitle("Compartir Mii")
                .toolbar {
                    ToolbarItem(
                        placement: .confirmationAction) {
                        Button("Cerrar") {
                            exportandoMii = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .alert("Editar Mii", isPresented: Binding(
                    get: { aviso != nil },
                    set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .onAppear {
            nombreBorrador = tienda.superficie.miis
                .first { $0.id == miiID }?.nombre ?? ""
        }
        .onChange(of: miiID) { antes, nuevo in
            confirmarNombreMii(alSalir: true, id: antes) // (r67)
            // Otro Mii en la misma vista: pila y borrador
            // eran del anterior; deshacer lo convertía
            // en aquel y al salir le ponía su nombre
            // (r65).
            // Lo pendiente del deslizador se vuelca ya:
            // la tarea de 400 ms avisaba en el editor
            // del Mii nuevo (r66).
            if guardadoBasePendiente {
                guardarBaseYAvisar(alSalir: true)
            }
            pilaDeshacer = []
            ultimoEmpujeDeslizador = .distantPast
            aviso = nil
            nombreBorrador = tienda.superficie.miis
                .first { $0.id == nuevo }?.nombre ?? ""
        }
        .onDisappear {
            // confirmarNombreMii vuelca la base entera, con
            // lo pendiente del slider incluido.
            confirmarNombreMii(alSalir: true)
        }
        .onChange(of: faseEscena) { _, nueva in
            // Al segundo plano se vuelca todo ya: el nombre
            // en borrador y la base Mii pendiente del
            // deslizador (400 ms) quedaban solo en memoria
            // y, si el sistema mataba la app ahí, la base
            // que lee el motor seguía con el Mii de antes
            // mientras la app enseñaba el nuevo.
            if nueva == .background {
                confirmarNombreMii(alSalir: true)
                tienda.guardarEstadoAhora()
            }
        }
    }

    /// Los campos CharInfo de la pestaña, por su clave, como
    /// los grupos de cada pestaña del original (MiiEditor.TABS
    /// y EXTRA_FIELDS): Extras junta gafas, barba, bigote y
    /// lunar; Cuerpo lleva sexo, color favorito, altura y
    /// complexión.
    // Campos por pestaña una vez (r94): se
    // filtraban los 46 campos en cada render.
    private static let camposPorPestana:
        [String: [MiiCharInfo.Campo]] = {
        let prefijosPorPestana: [String: [String]] = [
            "Pelo": ["hair_"],
            "Ojos": ["eye_"],
            "Boca": ["mouth_"],
            "Cejas": ["eyebrow_"],
            "Nariz": ["nose_"],
            "Cara": ["faceline_"],
            "Extras": ["glass_", "beard_",
                       "mustache_", "mole_"],
        ]
        var salida: [String: [MiiCharInfo.Campo]] = [:]
        for (nombre, prefijos) in prefijosPorPestana {
            salida[nombre] = MiiCharInfo.campos.filter {
                campo in
                prefijos.contains {
                    campo.clave.hasPrefix($0)
                }
            }
        }
        salida["Cuerpo"] = MiiCharInfo.campos.filter {
            ["gender", "favorite_color", "height",
             "build"].contains($0.clave)
        }
        return salida
    }()

    private var camposPestana: [MiiCharInfo.Campo] {
        Self.camposPorPestana[pestana]
            ?? Self.camposPorPestana["Cuerpo"] ?? []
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
                         MiiCharInfo.coloresFavoritos)
                HStack {
                    Text("Altura")
                    // SeekBar 0…127 de 1 en 1 (r61).
                    Slider(value: campoMiiDoble(\.altura), in: 0...1, step: 1.0 / 127)
                        .accessibilityLabel("Altura")
                        .accessibilityValue(
                            "\(Int((campoMiiDoble(\.altura).wrappedValue * 127).rounded())) de 127")
                }
                HStack {
                    Text("Complexión")
                    Slider(value: campoMiiDoble(\.complexion), in: 0...1, step: 1.0 / 127)
                        .accessibilityLabel("Complexión")
                        .accessibilityValue(
                            "\(Int((campoMiiDoble(\.complexion).wrappedValue * 127).rounded())) de 127")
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

    private func valorCampo(_ campo: MiiCharInfo.Campo,
                            indice: Int? = nil) -> Int {
        // Sin campo guardado, el defecto de consola que
        // asegurarCharInfo pondrá, no el mínimo: el editor
        // enseñaba 0 y el primer toque saltaba desde ahí
        // pisando el defecto real de la cara.
        // Índice del render (r94): buscar el Mii
        // por id en cada stepper y cada get.
        let miiActual = indice.flatMap { i in
            tienda.superficie.miis.indices.contains(i)
                && tienda.superficie.miis[i].id == miiID
                ? tienda.superficie.miis[i] : nil
        } ?? tienda.superficie.miis
            .first(where: { $0.id == miiID })
        if let valor = miiActual?.campos[campo.clave] {
            // Guardado fuera de rango: el stepper recibía un
            // valor fuera de su rango y enseñaba eso.
            return max(campo.minimo, min(campo.maximo, valor))
        }
        if let i = MiiCharInfo.campos.firstIndex(
            where: { $0.clave == campo.clave }) {
            return MiiCharInfo.porDefecto[0][i]
        }
        return campo.minimo
    }

    private func enlaceCampo(_ campo: MiiCharInfo.Campo,
                             indice: Int) -> Binding<Int> {
        Binding(
            get: { valorCampo(campo, indice: indice) },
            set: { nuevo in
                let indice = tienda.superficie.miis
                    .indices.contains(indice)
                    && tienda.superficie.miis[indice].id
                        == miiID
                    ? indice
                    : tienda.superficie.miis.firstIndex {
                        $0.id == miiID
                    }
                guard let indice else { return }
                if max(campo.minimo,
                       min(campo.maximo, nuevo))
                    != valorCampo(campo, indice: indice) {
                    empujarDeshacer()
                }
                MiiCharInfo.asegurarCharInfo(
                    &tienda.superficie.miis[indice])
                tienda.superficie.miis[indice].campos[campo.clave] =
                    max(campo.minimo, min(campo.maximo, nuevo))
                MiiCharInfo.sincronizarVistaPrevia(
                    &tienda.superficie.miis[indice])
                guardarBaseYAvisar()
            })
    }

    private func selector(_ titulo: String, _ valor: Binding<String>,
                          _ opciones: [String]) -> some View {
        Picker(titulo, selection: valor) {
            ForEach(opciones, id: \.self) { Text($0).tag($0) }
        }
    }

    private func textoMii(_ mii: Mii) -> String {
        // ShareLink lo pide en cada render: un nombre
        // guardado de megas (o un diccionario de
        // campos enorme) se codificaba entero a JSON
        // en cada pasada de la vista. Se comparte la
        // copia saneada —nombre limpio de CharInfo,
        // IDs y opciones acotados, solo campos
        // conocidos—; un Mii real sale igual (r89).
        var copia = mii
        copia.id = textoAcotado(copia.id, maximo: 128)
        copia.nombre = MiiCharInfo.nombreLimpio(copia.nombre)
        copia.piel = textoAcotado(copia.piel, maximo: 64)
        copia.peloEstilo = textoAcotado(copia.peloEstilo,
                                        maximo: 64)
        copia.peloColor = textoAcotado(copia.peloColor,
                                       maximo: 64)
        copia.ojos = textoAcotado(copia.ojos, maximo: 64)
        copia.cejas = textoAcotado(copia.cejas, maximo: 64)
        copia.nariz = textoAcotado(copia.nariz, maximo: 64)
        copia.boca = textoAcotado(copia.boca, maximo: 64)
        copia.gafas = textoAcotado(copia.gafas, maximo: 64)
        copia.barba = textoAcotado(copia.barba, maximo: 64)
        copia.colorFavorito = textoAcotado(
            copia.colorFavorito, maximo: 64)
        copia.origen = textoAcotado(copia.origen, maximo: 128)
        copia.createID = textoAcotado(copia.createID,
                                      maximo: 64)
        // Por claves conocidas (r93): filter
        // recorría el diccionario entero —enorme en
        // datos restaurados— y el Set de conocidas
        // se construía en cada render; son 46
        // consultas directas.
        var camposConocidos: [String: Int] = [:]
        for campo in MiiCharInfo.campos {
            if let valor = copia.campos[campo.clave] {
                camposConocidos[campo.clave] = valor
            }
        }
        copia.campos = camposConocidos
        guard let datos = try? JSONEncoder().encode(copia),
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
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    @Environment(\.dismiss) private var cerrar

    var body: some View {
        NavigationStack {
            // Identidad por posición, como la lista de
            // usuarios: con id repetido en datos viejos
            // SwiftUI reutilizaba la fila de otro.
            List(Array(tienda.superficie.usuarios
                           .enumerated()),
                 id: \.offset) { _, usuario in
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
                                .foregroundStyle(tema.hoja)
                        }
                    }
                }
                .accessibilityAddTraits(
                    tienda.superficie.usuarioActivo()?.id
                        == usuario.id
                        ? AccessibilityTraits(
                            [.isButton, .isSelected])
                        : .isButton)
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
