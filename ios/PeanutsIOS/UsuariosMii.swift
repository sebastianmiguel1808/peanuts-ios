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
                }
                .onDelete { indices in borrar(indices) }
            }
            Section("Añadir usuario") {
                TextField("Nombre", text: $nombreNuevo)
                Button("Crear usuario") {
                    let nombre = nombreNuevo.trimmingCharacters(in: .whitespaces)
                    guard !nombre.isEmpty else {
                        aviso = "Escribe un nombre primero."
                        return
                    }
                    tienda.superficie.usuarios.append(Usuario(nombre: nombre))
                    nombreNuevo = ""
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
    }

    private func subtitulo(_ usuario: Usuario) -> String {
        if let miiID = usuario.miiID,
           let mii = tienda.superficie.miis.first(where: { $0.id == miiID }) {
            return "Mii: \(mii.nombre)"
        }
        return usuario.tieneFoto ? "Foto propia" : "Sin foto"
    }

    private func borrar(_ indices: IndexSet) {
        let borrados = indices.map { tienda.superficie.usuarios[$0] }
        tienda.superficie.usuarios.remove(atOffsets: indices)
        for usuario in borrados {
            tienda.borrarFotoUsuario(id: usuario.id)
            if tienda.superficie.usuarioActivoID == usuario.id {
                tienda.superficie.usuarioActivoID = tienda.superficie.usuarios.first?.id
            }
            tienda.superficie.usuarioPorJuego = tienda.superficie.usuarioPorJuego
                .filter { $0.value != usuario.id }
            // Sus registros de copias se van con él (el archivo no se toca).
            tienda.superficie.copiasPartida.removeAll { $0.usuarioID == usuario.id }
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
                    colorElegido.opacity(0.45)
                    Text(String(usuario.nombre.prefix(1)).uppercased())
                        .font(.headline)
                        .foregroundStyle(.primary)
                }
            }
        }
        .frame(width: tamano, height: tamano)
        .background(colorElegido.opacity(0.25))
        .clipShape(Circle())
    }

    /// El color elegido en el editor del usuario tiñe su avatar.
    private var colorElegido: Color {
        switch usuario.color {
        case "Verde": return .green
        case "Azul": return .blue
        case "Rosa": return .pink
        case "Naranja": return .orange
        case "Violeta": return .purple
        default: return .yellow   // Amarillo
        }
    }
}

struct UsuarioEditorView: View {
    @EnvironmentObject var tienda: Tienda
    let usuarioID: String
    @State private var eligiendoFoto = false
    @State private var eligiendoFotoFirmware = false
    @State private var aviso: String?

    private var indice: Int? {
        tienda.superficie.usuarios.firstIndex { $0.id == usuarioID }
    }

    /// Enlace por id: un borrado con la pantalla abierta no escribe en otro.
    private func campoUsuario(_ clave: WritableKeyPath<Usuario, String>)
        -> Binding<String> {
        Binding(
            get: { tienda.superficie.usuarios
                .first { $0.id == usuarioID }?[keyPath: clave] ?? "" },
            set: { nuevo in
                if let i = indice { tienda.superficie.usuarios[i][keyPath: clave] = nuevo }
            })
    }

    var body: some View {
        Form {
            if let indice {
                Section {
                    HStack {
                        AvatarUsuario(usuario: tienda.superficie.usuarios[indice],
                                      tamano: 64)
                        TextField("Nombre", text: campoUsuario(\.nombre))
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
                    Picker("Color", selection: campoUsuario(\.color)) {
                        ForEach(["Amarillo", "Verde", "Azul", "Rosa", "Naranja", "Violeta"],
                                id: \.self) { Text($0).tag($0) }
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
        .fileImporter(isPresented: $eligiendoFoto, allowedContentTypes: [.image],
                      allowsMultipleSelection: false) { resultado in
            guard case .success(let urls) = resultado, let url = urls.first,
                  let indice else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            if let datos = try? Data(contentsOf: url), datos.count <= 5 * 1024 * 1024 {
                tienda.guardarFotoUsuario(id: usuarioID, datos: datos)
                tienda.superficie.usuarios[indice].tieneFoto = true
            } else {
                aviso = "Esa imagen no se pudo leer o pesa más de 5 MB."
            }
        }
        .fileImporter(isPresented: $eligiendoFotoFirmware,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: false) { resultado in
            guard case .success(let urls) = resultado, let url = urls.first,
                  let indice else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            // AvatarImage del firmware propio: 256x256 RGBA en Yaz0.
            if let datos = try? Data(contentsOf: url),
               let imagen = MiiCharInfo.fotoFirmware(datos),
               let png = imagen.pngData() {
                tienda.guardarFotoUsuario(id: usuarioID, datos: png)
                tienda.superficie.usuarios[indice].tieneFoto = true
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
}

// MARK: - Miis

struct MiisView: View {
    @EnvironmentObject var tienda: Tienda
    @State private var nombreNuevo = ""
    @State private var importando = false
    @State private var comprobandoPiezas = false
    @State private var aviso: String?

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
                    let borrados = indices.map { tienda.superficie.miis[$0].id }
                    tienda.superficie.miis.remove(atOffsets: indices)
                    MiiCharInfo.guardarBase(tienda.superficie.miis)
                    for i in tienda.superficie.usuarios.indices
                    where borrados.contains(tienda.superficie.usuarios[i].miiID ?? "") {
                        tienda.superficie.usuarios[i].miiID = nil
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
                     + "(mismo create ID) se saltan, no se reemplazan.")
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
            guard case .success(let urls) = resultado, let url = urls.first
            else { return }
            let accediendo = url.startAccessingSecurityScopedResource()
            defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
            guard let datos = try? Data(contentsOf: url),
                  datos.count <= 64 * 1024 * 1024 else {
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
                ? "Era \(encontrados.queEs), pero esos Miis ya los tienes."
                : "\(nuevos.count) Mii(s) importados de \(encontrados.queEs)."
        }
        .fileImporter(isPresented: $comprobandoPiezas,
                      allowedContentTypes: [.folder],
                      allowsMultipleSelection: false) { resultado in
            guard case .success(let urls) = resultado, let url = urls.first
            else { return }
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
    }
}

struct MiiEditorView: View {
    @EnvironmentObject var tienda: Tienda
    let miiID: String

    private var indice: Int? {
        tienda.superficie.miis.firstIndex { $0.id == miiID }
    }

    private func campoMii(_ clave: WritableKeyPath<Mii, String>) -> Binding<String> {
        Binding(
            get: { tienda.superficie.miis.first { $0.id == miiID }?[keyPath: clave] ?? "" },
            set: { nuevo in
                if let i = indice { tienda.superficie.miis[i][keyPath: clave] = nuevo }
            })
    }

    private func campoMiiDoble(_ clave: WritableKeyPath<Mii, Double>) -> Binding<Double> {
        Binding(
            get: { tienda.superficie.miis.first { $0.id == miiID }?[keyPath: clave] ?? 0.5 },
            set: { nuevo in
                if let i = indice { tienda.superficie.miis[i][keyPath: clave] = nuevo }
            })
    }

    var body: some View {
        Form {
            if let indice {
                Section {
                    HStack {
                        MiiVista(mii: tienda.superficie.miis[indice])
                            .frame(width: 88, height: 88)
                            .clipShape(Circle())
                        TextField("Nombre", text: campoMii(\.nombre))
                    }
                    Text("Vista previa dibujada por la app. El dibujo exacto "
                         + "sale de las piezas MiiModel de tu firmware, "
                         + "que en iOS aún no se extraen ni se dibujan.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Cara") {
                    selector("Piel", campoMii(\.piel),
                             ["Muy clara", "Clara", "Media", "Morena", "Oscura"])
                    selector("Ojos", campoMii(\.ojos),
                             ["Normales", "Grandes", "Pequeños", "Cerrados", "Guiño"])
                    selector("Cejas", campoMii(\.cejas),
                             ["Normales", "Gruesas", "Finas", "Arqueadas"])
                    selector("Nariz", campoMii(\.nariz),
                             ["Normal", "Pequeña", "Grande", "Redonda"])
                    selector("Boca", campoMii(\.boca),
                             ["Sonrisa", "Abierta", "Seria", "Pequeña"])
                }
                Section("Pelo") {
                    selector("Estilo", campoMii(\.peloEstilo),
                             ["Corto", "Largo", "Rizado", "Cresta", "Calvo", "Coleta"])
                    selector("Color", campoMii(\.peloColor),
                             ["Negro", "Castaño", "Rubio", "Rojo", "Gris", "Azul", "Rosa"])
                }
                Section("Extras") {
                    selector("Gafas", campoMii(\.gafas),
                             ["Sin gafas", "Redondas", "Cuadradas", "De sol"])
                    selector("Barba", campoMii(\.barba),
                             ["Sin barba", "Bigote", "Barba corta", "Barba larga"])
                    selector("Color favorito", campoMii(\.colorFavorito),
                             ["Amarillo", "Verde", "Azul", "Rosa", "Naranja", "Violeta"])
                }
                Section("Cuerpo") {
                    HStack {
                        Text("Altura")
                        Slider(value: campoMiiDoble(\.altura), in: 0...1)
                    }
                    HStack {
                        Text("Complexión")
                        Slider(value: campoMiiDoble(\.complexion), in: 0...1)
                    }
                }
                ForEach(seccionesCharInfo, id: \.self) { seccion in
                    Section(seccion) {
                        ForEach(MiiCharInfo.campos.filter {
                            $0.seccion == seccion
                        }, id: \.clave) { campo in
                            Stepper(
                                "\(campo.etiqueta): \(valorCampo(campo))",
                                value: enlaceCampo(campo),
                                in: campo.minimo...campo.maximo)
                        }
                    }
                }
                Section {
                    ShareLink(item: textoMii(tienda.superficie.miis[indice])) {
                        Label("Compartir Mii", systemImage: "square.and.arrow.up")
                    }
                    Text("Cada campo es el del CharInfo de consola, con su "
                         + "rango; al cambiarlo se reescribe la base que "
                         + "lee el motor (DM_MII_DB).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Este Mii ya no existe.").foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Editar Mii")
    }

    private var seccionesCharInfo: [String] {
        var salida: [String] = []
        for campo in MiiCharInfo.campos where !salida.contains(campo.seccion) {
            salida.append(campo.seccion)
        }
        return salida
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
