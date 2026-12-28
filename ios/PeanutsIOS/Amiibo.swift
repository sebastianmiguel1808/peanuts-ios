import SwiftUI
import UniformTypeIdentifiers

/// amiibo virtual, traducción de `amiibo/*` del original 0.2.3: apagado
/// por defecto, interruptor global y por juego, la lista completa
/// offline (AmiiboAPI, MIT, en el bundle), tu colección importada o
/// de la lista, asignado por juego y tarjeta en el juego cuando lo
/// busca. Sin NFC real: se coloca por software en el soporte del
/// motor, que es el modelo del original.
struct AmiiboColeccionView: View {
    @EnvironmentObject var tienda: Tienda
    /// Si viene de un juego, tocar un amiibo lo asigna a ese juego.
    var juegoID: String? = nil
    @State private var nombreNuevo = ""
    @State private var serieNueva = ""
    @State private var busqueda = ""
    @State private var selector: SelectorAmiibo?
    @State private var fotoPara: AmiiboVirtual?
    @State private var fotos = AmiiboBase.fotosPermitidas
    enum SelectorAmiibo { case archivo, foto }
    @State private var aviso: String?

    /// AmiiboPictures.picturesOn del original: fotos solo si el
    /// amiibo está encendido en algún sitio (global o la elección
    /// expresa de algún juego, tri-estado).
    private var amiiboEncendidoEnAlgunSitio: Bool {
        tienda.ajustes.amiiboGlobal
            || tienda.biblioteca.contains {
                $0.ajustes.amiiboEleccion == true
            }
    }

    private var deLaLista: [AmiiboBase.Entrada] {
        let base = juegoID != nil && AmiiboBase.usaAmiibo(titleID: juegoID)
            ? AmiiboBase.paraJuego(titleID: juegoID)
            : AmiiboBase.todos()
        return AmiiboBase.buscar(busqueda, en: base)
    }

    var body: some View {
        Form {
            Section {
                Toggle("amiibo (global)", isOn: $tienda.ajustes.amiiboGlobal)
                Toggle("Fotos de amiibo", isOn: $fotos)
                    .onChange(of: fotos) { _, nuevo in
                        AmiiboBase.fotosPermitidas = nuevo
                    }
                Text("Apagado por defecto, como el original. En iPhone es "
                     + "virtual, por software: no hay NFC de consola que fingir. "
                     + "Las fotos, si las enciendes, se bajan de AmiiboAPI "
                     + "cuando una página las muestra y se guardan; sin "
                     + "encenderlas no se baja nada."
                     + (amiiboEncendidoEnAlgunSitio ? ""
                        : " Con amiibo apagado en todas partes no se "
                          + "baja ninguna foto aunque el interruptor "
                          + "esté encendido, como en el original."))
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Cuando un juego busca un amiibo",
                       selection: $tienda.superficie.amiiboCuando) {
                    Text("Sugerir uno de los míos").tag(0)
                    Text("Solo encender la pestaña").tag(1)
                    Text("Colocar el último al momento").tag(2)
                }
                Text("Sugerir enseña una tarjeta sobre el juego tras "
                     + "un momento buscando; el juego sigue buscando "
                     + "hasta que colocas uno o deja de buscar. En iOS "
                     + "esta elección se guarda pero aún no tiene "
                     + "efecto: la tarjeta en el juego todavía no la "
                     + "lee (sin efecto en iOS).")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Tu colección") {
                if tienda.superficie.amiibos.isEmpty {
                    Text("Ningún amiibo todavía. Elige uno de la lista o importa el tuyo.")
                        .foregroundStyle(.secondary)
                }
                ForEach(tienda.superficie.amiibos) { amiibo in
                    fila(amiibo)
                }
                .onDelete { indices in borrar(indices) }
            }
            Section(juegoID != nil && AmiiboBase.usaAmiibo(titleID: juegoID)
                    ? "Para este juego (sin conexión)"
                    : "Todos los amiibo (sin conexión)") {
                TextField("Buscar por nombre o serie", text: $busqueda)
                    .autocorrectionDisabled()
                if deLaLista.isEmpty {
                    Text("Ningún amiibo coincide con «\(busqueda)».")
                        .foregroundStyle(.secondary)
                }
                ForEach(deLaLista.prefix(120)) { entrada in
                    filaLista(entrada)
                }
                if deLaLista.count > 120 {
                    Text("Y \(deLaLista.count - 120) más: busca para acotar. "
                         + "La tabla completa (\(AmiiboBase.total) amiibo) va "
                         + "en la app, sin conexión.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("De AmiiboAPI (MIT), la misma tabla del original. "
                     + "Tocar uno lo hace tuyo con su propio UID y lo "
                     + "asigna a este juego si venías de uno.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Importar") {
                Button("Importar amiibo virtual (.bin)") { selector = .archivo }
                Text("De tu archivo se lee su ID y su UID; si es un volcado "
                     + "descifrado, también los datos de juego que trae. "
                     + "Lo cifrado no se lee y ninguna clave se pide. Tu "
                     + "archivo no se toca.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Añadir por nombre") {
                TextField("Nombre (p. ej. Link)", text: $nombreNuevo)
                TextField("Serie (opcional)", text: $serieNueva)
                Button("Añadir a la colección") {
                    let nombre = nombreNuevo.trimmingCharacters(in: .whitespaces)
                    guard !nombre.isEmpty else {
                        aviso = "Escribe un nombre primero."
                        return
                    }
                    tienda.superficie.amiibos.append(AmiiboVirtual(
                        nombre: nombre,
                        serie: serieNueva.trimmingCharacters(in: .whitespaces),
                        origen: "Por nombre"))
                    nombreNuevo = ""; serieNueva = ""
                }
                Text("Sin ID de la lista ni de un archivo, un amiibo por "
                     + "nombre no se puede colocar en el soporte: el juego "
                     + "lee su ID.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("amiibo")
        .fileImporter(isPresented: Binding(
                        get: { selector != nil },
                        set: { if !$0 { selector = nil } }),
                      allowedContentTypes: selector == .foto ? [.image] : [.item],
                      allowsMultipleSelection: selector == .archivo) { resultado in
            let destino = selector
            selector = nil
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                // Cancelar no avisa; un fallo real del selector, sí.
                aviso = mensajeErrorSelector(error, que: destino == .foto ? "la foto" : "el archivo amiibo")
                return
            }
            if destino == .foto {
                guard let url = urls.first, let amiibo = fotoPara else { return }
                let accediendo = url.startAccessingSecurityScopedResource()
                defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
                if let datos = url.datosSiNoPasaDe(5 * 1024 * 1024),
                   UIImage(data: datos) != nil {
                    if guardarFotoVerificada(datos, de: amiibo) {
                        aviso = nil
                    } else {
                        aviso = "La foto no se pudo guardar en el "
                            + "iPhone: no se ha marcado como foto "
                            + "del amiibo."
                    }
                } else {
                    aviso = "Esa imagen no se pudo leer o pesa más de 5 MB."
                }
                fotoPara = nil
            } else {
                var importados = 0
                var yaEstaban = 0
                var rechazados: [String] = []
                for url in urls {
                    switch importar(url) {
                    case .nuevo: importados += 1
                    case .yaEstaba: yaEstaban += 1
                    case .rechazado:
                        rechazados.append(url.lastPathComponent)
                    }
                }
                if !rechazados.isEmpty {
                    aviso = "No son volcados de amiibo que se puedan leer: "
                        + rechazados.joined(separator: ", ")
                        + ". Un .bin de amiibo tiene 532, 540 o 572 bytes."
                } else if importados > 0 || yaEstaban > 0 {
                    aviso = "\(importados) amiibo importado(s) a tu "
                        + "colección."
                        + (yaEstaban > 0
                           ? " \(yaEstaban) ya estaba(n): no se ha "
                               + "duplicado ni reemplazado su área."
                           : "")
                }
            }
        }
        .alert("amiibo", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
    }

    /// Guarda la foto y solo marca tieneFoto si la Tienda
    /// verifica la escritura en disco byte a byte, como la
    /// foto de usuario: sin foto fingida que desaparece al
    /// reabrir.
    private func guardarFotoVerificada(_ datos: Data,
                                       de amiibo: AmiiboVirtual) -> Bool {
        guard PartidasJuegoView.componenteSeguro(amiibo.id)
        else { return false }
        let clave = "amiibo-" + amiibo.id
        let guardada = tienda.guardarFotoUsuario(
            id: clave, datos: datos)
        let indice = tienda.superficie.amiibos
            .firstIndex { $0.id == amiibo.id }
        guard guardada, let indice else {
            tienda.borrarFotoUsuario(id: clave)
            if let indice {
                tienda.superficie.amiibos[indice].tieneFoto = false
            }
            return false
        }
        tienda.superficie.amiibos[indice].tieneFoto = true
        return true
    }

    /// Importa un .bin: ID y UID de AmiiboBin, nombre y serie de la
    /// tabla, área si el volcado venía descifrado. El mismo ID y UID
    /// es el mismo amiibo: no se duplica ni se reemplaza su área.
    private enum ResultadoImportar { case nuevo, yaEstaba, rechazado }

    private func importar(_ url: URL) -> ResultadoImportar {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let datos = url.datosSiNoPasaDe(1024),
              let volcado = AmiiboBase.leerVolcado(datos)
        else { return .rechazado }
        if tienda.superficie.amiibos.contains(where: {
            $0.amiiboID?.lowercased() == volcado.id
                && $0.uid?.lowercased() == volcado.uid
        }) { return .yaEstaba }
        let entrada = AmiiboBase.entrada(id: volcado.id)
        var amiibo = AmiiboVirtual(
            nombre: entrada.titulo,
            serie: AmiiboBase.serie(entrada) ?? "",
            origen: volcado.descifrado
                ? "Importado (con sus datos de juego)"
                : "Importado (los datos de la figura quedan en tu archivo)",
            nombreArchivo: url.lastPathComponent,
            bookmark: tienda.bookmark(de: url))
        amiibo.amiiboID = volcado.id
        amiibo.uid = volcado.uid
        amiibo.areaAccess = volcado.areaAccess
        amiibo.areaHex = volcado.areaHex
        tienda.superficie.amiibos.append(amiibo)
        return .nuevo
    }

    /// De la lista a tu colección: un segundo toque del mismo amiibo
    /// reusa el tuyo, con sus datos, como el original.
    private func elegirDeLista(_ entrada: AmiiboBase.Entrada) {
        var mio = tienda.superficie.amiibos.first {
            $0.amiiboID?.lowercased() == entrada.id
                && $0.origen == "De la lista"
        }
        if mio == nil {
            var nuevo = AmiiboVirtual(
                nombre: entrada.titulo,
                serie: AmiiboBase.serie(entrada) ?? "",
                origen: "De la lista")
            nuevo.amiiboID = entrada.id
            nuevo.uid = AmiiboBase.uidNuevo()
            tienda.superficie.amiibos.append(nuevo)
            mio = nuevo
        }
        guard let mio else { return }
        if let juegoID {
            tienda.superficie.amiiboPorJuego[juegoID] = mio.id
            sincronizarAjuste(juegoID: juegoID, nombre: mio.nombre)
            aviso = "«\(mio.nombre)» queda asignado a este juego. Cuando "
                + "el juego busque un amiibo, colócalo desde su menú rápido."
        } else {
            aviso = "«\(mio.nombre)» está en tu colección. Ábrela desde "
                + "un juego para asignarlo."
        }
    }

    private func filaLista(_ entrada: AmiiboBase.Entrada) -> some View {
        Button { elegirDeLista(entrada) } label: {
            HStack(spacing: 12) {
                FotoAmiibo(amiiboID: entrada.id,
                           encendido: amiiboEncendidoEnAlgunSitio)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entrada.titulo).foregroundStyle(.primary)
                    Text(detalleLista(entrada)).font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if tienda.superficie.amiibos.contains(where: {
                    $0.amiiboID?.lowercased() == entrada.id
                        && $0.origen == "De la lista"
                }) {
                    Label("Tuyo", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func detalleLista(_ entrada: AmiiboBase.Entrada) -> String {
        var partes: [String] = []
        if let serie = AmiiboBase.serie(entrada) { partes.append(serie) }
        if let tipo = AmiiboBase.tipo(entrada) { partes.append(tipo) }
        if let juegoID {
            let usos = AmiiboBase.usosEn(titleID: juegoID, id: entrada.id)
            if !usos.isEmpty { partes.append(usos.joined(separator: "; ")) }
            if AmiiboBase.guardaDatos(titleID: juegoID, id: entrada.id) {
                partes.append("el juego guarda datos en él")
            }
        }
        return partes.joined(separator: " · ")
    }

    private func fila(_ amiibo: AmiiboVirtual) -> some View {
        let asignadoAqui = juegoID.map {
            tienda.superficie.amiiboPorJuego[$0] == amiibo.id
        } ?? false
        return Button {
            guard let juegoID else {
                aviso = "Abre la colección desde un juego (su área amiibo o "
                    + "el menú rápido) para asignar «\(amiibo.nombre)» a ese juego."
                return
            }
            if asignadoAqui {
                tienda.superficie.amiiboPorJuego[juegoID] = nil
                sincronizarAjuste(juegoID: juegoID, nombre: nil)
            } else {
                tienda.superficie.amiiboPorJuego[juegoID] = amiibo.id
                sincronizarAjuste(juegoID: juegoID, nombre: amiibo.nombre)
            }
        } label: {
            HStack(spacing: 12) {
                if let datos = tienda.fotosUsuarios["amiibo-" + amiibo.id],
                   let imagen = UIImage(data: datos) {
                    Image(uiImage: imagen).resizable().scaledToFill()
                        .frame(width: 36, height: 36).clipShape(Circle())
                } else if let id = amiibo.amiiboID {
                    FotoAmiibo(amiiboID: id,
                               encendido: amiiboEncendidoEnAlgunSitio)
                } else {
                    Image(systemName: "figure.stand")
                        .foregroundStyle(Color.accentColor)
                }
                VStack(alignment: .leading) {
                    Text(amiibo.nombre).foregroundStyle(.primary)
                    Text(detalle(amiibo)).font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if asignadoAqui {
                    Label("En este juego", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(.green)
                }
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Elegir foto del amiibo") {
                fotoPara = amiibo
                selector = .foto
            }
            if juegoID != nil, amiibo.amiiboID != nil {
                Button("Colocar en el soporte") { colocar(amiibo) }
            }
        }
    }

    /// Coloca en el soporte del motor ahora (o queda listo para la
    /// próxima búsqueda), con el Mii del usuario del juego de dueño.
    func colocar(_ amiibo: AmiiboVirtual) {
        guard let juegoID else { return }
        let usuario = tienda.superficie.usuarioActivo(paraJuego: juegoID)
        let mii = usuario?.miiID.flatMap { id in
            tienda.superficie.miis.first { $0.id == id }
        }
        let miiHex = MiiCharInfo.hex(MiiCharInfo.charInfo(
            de: mii ?? Mii(nombre: usuario?.nombre ?? "Jugador 1")))
        guard let descripcion = AmiiboBase.descripcion(
            amiibo: amiibo, titleID: juegoID, miiHex: miiHex) else {
            aviso = "«\(amiibo.nombre)» no tiene ID de amiibo: elige uno "
                + "de la lista o importa tu .bin para colocarlo."
            return
        }
        switch AmiiboBase.colocar(descripcion) {
        case 1:
            aviso = "«\(amiibo.nombre)» está en el soporte y el juego lo lee."
        case 2:
            aviso = "«\(amiibo.nombre)» queda listo en el soporte para "
                + "cuando el juego lo busque."
        case -1:
            aviso = "El soporte amiibo del motor no está en esta "
                + "compilación; no se ha colocado nada."
        default:
            aviso = "No se colocó: amiibo tiene que estar encendido para "
                + "este juego desde su arranque."
        }
    }

    private func detalle(_ amiibo: AmiiboVirtual) -> String {
        var partes = [amiibo.origen]
        if !amiibo.serie.isEmpty { partes.append(amiibo.serie) }
        if let archivo = amiibo.nombreArchivo { partes.append(archivo) }
        let juegos = tienda.superficie.amiiboPorJuego.values
            .filter { $0 == amiibo.id }.count
        if juegos > 0 { partes.append("asignado a \(juegos) juego(s)") }
        return partes.joined(separator: " · ")
    }

    private func sincronizarAjuste(juegoID: String, nombre: String?) {
        guard let ajustes = tienda.ajustesDeJuego(id: juegoID) else { return }
        ajustes.wrappedValue.amiiboVirtual = nombre
    }

    private func borrar(_ indices: IndexSet) {
        let borrados = indices.map { tienda.superficie.amiibos[$0].id }
        for id in borrados
        where PartidasJuegoView.componenteSeguro(id) {
            tienda.borrarFotoUsuario(id: "amiibo-" + id)
        }
        // Su carpeta propia (áreas que el juego guardó) se va
        // con él, como AmiiboStore.remove: si no, reimportar
        // el mismo .bin resucitaba datos de un amiibo borrado.
        for indice in indices {
            let amiibo = tienda.superficie.amiibos[indice]
            let quedaOtro = tienda.superficie.amiibos.enumerated()
                .contains { otroIndice, otro in
                    !indices.contains(otroIndice)
                        && amiibo.amiiboID != nil
                        && otro.amiiboID?.lowercased()
                            == amiibo.amiiboID?.lowercased()
                        && otro.uid?.lowercased()
                            == amiibo.uid?.lowercased()
                }
            if !quedaOtro, let id = amiibo.amiiboID,
               let uid = amiibo.uid,
               let carpeta = AmiiboBase.carpetaPropia(id: id, uid: uid) {
                try? FileManager.default.removeItem(at: carpeta)
            }
        }
        for (juegoID, amiiboID) in tienda.superficie.amiiboPorJuego
        where borrados.contains(amiiboID) {
            sincronizarAjuste(juegoID: juegoID, nombre: nil)
        }
        tienda.superficie.amiibos.remove(atOffsets: indices)
        tienda.superficie.amiiboPorJuego = tienda.superficie.amiiboPorJuego
            .filter { !borrados.contains($0.value) }
    }
}

/// Foto de un amiibo si el jugador encendió las fotos; si no, la
/// tarjeta propia de Peanuts (icono), sin bajar nada.
struct FotoAmiibo: View {
    let amiiboID: String
    var encendido: Bool
    @State private var datos: Data?

    var body: some View {
        Group {
            if let datos, let imagen = UIImage(data: datos) {
                Image(uiImage: imagen).resizable().scaledToFit()
            } else {
                Image(systemName: "figure.stand")
                    .foregroundStyle(Color.accentColor)
            }
        }
        .frame(width: 36, height: 36)
        .task(id: amiiboID + (encendido ? "-on" : "-off")) {
            // Al encender amiibo/fotos la tarea se relanza (con
            // id solo amiiboID no lo hacía y la foto nunca
            // llegaba); al cambiar de amiibo no se enseña la
            // foto del anterior mientras baja la suya.
            datos = nil
            datos = await AmiiboBase.foto(id: amiiboID,
                                          amiiboEncendido: encendido)
        }
    }
}
