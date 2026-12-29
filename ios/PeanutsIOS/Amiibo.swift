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
    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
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
    /// Amiibo a la espera del sí para salir de la colección
    /// (AmiiboPage.removeOwn confirma en el original).
    @State private var confirmarBorrar: [AmiiboVirtual] = []

    /// AmiiboPictures.picturesOn del original: fotos solo si el
    /// amiibo está encendido en algún sitio (global o la elección
    /// expresa de algún juego, tri-estado).
    private var amiiboEncendidoEnAlgunSitio: Bool {
        tienda.ajustes.amiiboGlobal
            || tienda.biblioteca.contains {
                $0.ajustes.amiiboEleccion == true
            }
    }

    // Identidad de forma real antes de bajarla a
    // minúsculas (r87): un amiiboID/UID guardado de
    // megas se copiaba entero en cada render de la
    // colección, en el índice de importación y al
    // borrar, aunque nunca puede casar con un ID de
    // la lista (16 hex) ni con un UID (14 hex).
    private func idAmiiboValido(_ id: String?) -> String? {
        guard let id, AmiiboBase.esHex(id, 16) else { return nil }
        return minusculasASCII(id)
    }

    private func uidAmiiboValido(_ uid: String?) -> String? {
        guard let uid, AmiiboBase.esHex(uid, 14) else { return nil }
        return minusculasASCII(uid)
    }

    private func anadirPorNombre() {
        // Invisibles/controles a espacio antes de
        // recortar: un nombre solo de invisibles
        // entraba y la fila salía en blanco (r44).
        // trim() de Java (r59): un nombre de
        // solo NBSP vale en el original y aquí
        // se rechazaba como vacío.
        let nombre = ModKits.recortarJava(
            ModsYTrucosAplicados
                .nombreVisibleSeguro(nombreNuevo))
        guard !nombre.isEmpty else {
            aviso = "Escribe un nombre primero."
            return
        }
        // Tope del estado guardado: pasar de
        // 10.000 los enseñaba hoy y al reabrir
        // se perdían en silencio.
        guard tienda.superficie.amiibos.count < 10_000
        else {
            aviso = "Ya hay 10.000 amiibo guardados, "
                + "el tope del estado: quita alguno."
            return
        }
        tienda.superficie.amiibos.append(AmiiboVirtual(
            nombre: textoAcotado(nombre,
                                 maximo: 64),
            serie: textoAcotado(
                ModKits.recortarJava(
                    ModsYTrucosAplicados
                        .nombreVisibleSeguro(
                            serieNueva)),
                maximo: 64),
            origen: "Por nombre"))
        nombreNuevo = ""; serieNueva = ""
    }

    var body: some View {
        // Asignaciones contadas una vez: cada fila filtraba
        // todo el diccionario (10.000 amiibo × 10.000
        // asignaciones en cada render).
        // Sin claves de megas (r92): un id guardado
        // enorme quedaba retenido como clave y se
        // hasheaba entero por fila y render; el id
        // real es corto y uno absurdo cuenta 0.
        // En una pasada (r93): Dictionary(grouping:)
        // materializaba el array filtrado y un array
        // por id para contarlos después, en cada
        // render y cada tecla de búsqueda.
        var conteos: [String: Int] = [:]
        for id in tienda.superficie.amiiboPorJuego.values
        where id.utf8.count <= 128 {
            conteos[id, default: 0] += 1
        }
        // La lista se filtraba y ordenaba cuatro veces por
        // render (isEmpty, prefix y dos count sobre la
        // propiedad) y cada fila buscaba en toda la
        // colección: con miles de amiibo propios era el
        // tirón de esta pantalla.
        // usaAmiibo una vez (r93): deLaLista y el
        // título de la sección lo preguntaban dos
        // veces por render, con su cerrojo y carga.
        let usaEsteJuego = juegoID != nil
            && AmiiboBase.usaAmiibo(titleID: juegoID)
        // Solo las 120 que se pintan y el total
        // (r94), y el tema una vez por render: se
        // recalculaba por fila con marca y por
        // foto.
        let busquedaLista = AmiiboBase.buscar(
            busqueda,
            en: usaEsteJuego
                ? AmiiboBase.paraJuego(titleID: juegoID)
                : AmiiboBase.todos(),
            limite: 120)
        let lista = busquedaLista.entradas
        let totalLista = busquedaLista.total
        let temaActual = tema
        // Sin arrays intermedios (r93): filter
        // copiaba los hasta 10.000 amiibo y
        // compactMap sus ids antes del Set.
        var tuyosDeLista: Set<String> = []
        for amiibo in tienda.superficie.amiibos
        where amiibo.origen == "De la lista" {
            if let id = idAmiiboValido(amiibo.amiiboID) {
                tuyosDeLista.insert(id)
            }
        }
        // Una vez por render: cada fila (120 de la lista
        // más la colección visible) escaneaba la
        // biblioteca entera buscando un juego con amiibo
        // encendido, en cada tecla de búsqueda.
        let encendido = amiiboEncendidoEnAlgunSitio
        return Form {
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
                     + (encendido ? ""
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
                } else {
                    // Foto y soporte solo salían en el
                    // menú contextual, sin pista en
                    // pantalla (r92): quien no mantiene
                    // pulsado por costumbre no los
                    // encontraba nunca.
                    Text("Mantén pulsado un amiibo para "
                         + "elegir su foto o colocarlo en "
                         + "el soporte.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // Identidad por posición: con id repetido
                // SwiftUI reutilizaba la fila de otro amiibo.
                // Por índices (r93): Array(enumerated())
                // copiaba los hasta 10.000 amiibo en
                // cada render.
                ForEach(tienda.superficie.amiibos.indices,
                        id: \.self) { i in
                    let amiibo = tienda.superficie.amiibos[i]
                    fila(amiibo,
                         asignaciones: amiibo.id.utf8.count <= 128
                             ? conteos[amiibo.id] ?? 0 : 0,
                         encendido: encendido,
                         temaActual: temaActual)
                }
                // Deslizar borraba al instante, con su foto,
                // su carpeta de áreas y su asignación; el
                // original pregunta antes (removeOwn).
                .onDelete { indices in
                    confirmarBorrar = indices.map {
                        tienda.superficie.amiibos[$0]
                    }
                }
            }
            Section(usaEsteJuego
                    ? "Para este juego (sin conexión)"
                    : "Todos los amiibo (sin conexión)") {
                HStack(spacing: 8) {
                TextField("Buscar por nombre o serie", text: $busqueda)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onChange(of: busqueda) { _, nuevo in
                        if nuevo.utf8.count > 256 {
                            busqueda = textoAcotado(nuevo, maximo: 256)
                        }
                    }
                // Limpiar en el propio campo (r93), como
                // el buscador de Biblioteca: aquí había
                // que seleccionar y borrar a mano.
                if !busqueda.isEmpty {
                    Button {
                        busqueda = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Limpiar búsqueda")
                }
                }
                if lista.isEmpty {
                    Text("Ningún amiibo coincide con «\(consultaAcotada(busqueda))».")
                        .foregroundStyle(.secondary)
                }
                ForEach(lista) { entrada in
                    filaLista(entrada,
                              tuyo: tuyosDeLista.contains(entrada.id),
                              encendido: encendido,
                              temaActual: temaActual)
                }
                if totalLista > 120 {
                    Text("Y \(totalLista - 120) más: busca para acotar. "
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
                    // Nombre propio: mayúscula por palabra,
                    // como el de usuario/Mii (r84).
                    .textInputAutocapitalization(.words)
                    .onSubmit { anadirPorNombre() }
                    .onChange(of: nombreNuevo) { _, nuevo in
                        if nuevo.utf8.count > 64 {
                            nombreNuevo = textoAcotado(nuevo, maximo: 64)
                        }
                    }
                TextField("Serie (opcional)", text: $serieNueva)
                    .textInputAutocapitalization(.words)
                    .onSubmit { anadirPorNombre() }
                    .onChange(of: serieNueva) { _, nuevo in
                        if nuevo.utf8.count > 64 {
                            serieNueva = textoAcotado(nuevo, maximo: 64)
                        }
                    }
                Button("Añadir a la colección") {
                    anadirPorNombre()
                }
                Text("Sin ID de la lista ni de un archivo, un amiibo por "
                     + "nombre no se puede colocar en el soporte: el juego "
                     + "lee su ID.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        // Desplazar pliega el teclado (r91): este Form
        // tiene campos y no lo hacía.
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("amiibo")
        .onAppear {
            // Espejo releído al aparecer: la colección vive
            // en Ajustes y en la página de cada juego, y la
            // instancia que quedó detrás enseñaba «Fotos de
            // amiibo» como estaba antes de cambiarlo en la
            // otra (encendido sin bajar nada, o apagado
            // mientras sí bajaba).
            fotos = AmiiboBase.fotosPermitidas
        }
        .onChange(of: juegoID) { _, _ in
            // Selector/diálogo/aviso eran de la otra
            // página (r67).
            selector = nil; fotoPara = nil
            confirmarBorrar = []; aviso = nil
        }
        .fileImporter(isPresented: Binding(
                        get: { selector != nil },
                        set: { if !$0 { selector = nil } }),
                      allowedContentTypes: selector == .foto ? [.image] : [.item],
                      allowsMultipleSelection: selector == .archivo) { resultado in
            let destino = selector
            selector = nil
            guard let destino else { return } // (r67)
            let urls: [URL]
            switch resultado {
            case .success(let elegidas): urls = elegidas
            case .failure(let error):
                // Cancelar no avisa; un fallo real del selector, sí.
                aviso = mensajeErrorSelector(error, que: destino == .foto ? "la foto" : "el archivo amiibo")
                return
            }
            if destino == .foto {
                guard let url = urls.first, let amiibo = fotoPara else {
                    // Selector sin archivo: mudo en esta
                    // pantalla y con aviso en las demás.
                    aviso = "El selector no devolvió ninguna "
                        + "foto. Inténtalo de nuevo."
                    fotoPara = nil
                    return
                }
                let accediendo = url.startAccessingSecurityScopedResource()
                defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
                if let datos = url.datosSiNoPasaDe(5 * 1024 * 1024),
                   AmiiboBase.esFotoSegura(datos),
                   AmiiboBase.imagenAcotada(datos, maximoLado: 64) != nil {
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
            } else if urls.isEmpty {
                aviso = "El selector no devolvió ningún "
                    + "archivo. Inténtalo de nuevo."
            } else {
                var importados = 0
                var yaEstaban = 0
                var sinSitio = 0
                var rechazados: [String] = []
                let omitidas = max(0, urls.count - 1000)
                // Índice ID/UID una vez: cada archivo
                // recorría la colección entera en minúsculas
                // (1.000 archivos × 10.000 amiibo).
                var indice: Set<String> = Set(
                    tienda.superficie.amiibos.compactMap { amiibo in
                        guard let id = idAmiiboValido(amiibo.amiiboID),
                              let uid = uidAmiiboValido(amiibo.uid)
                        else { return nil }
                        return id + "\u{1}" + uid
                    })
                for url in urls.prefix(1000) {
                    switch importar(url, indice: &indice) {
                    case .nuevo: importados += 1
                    case .yaEstaba: yaEstaban += 1
                    case .sinSitio: sinSitio += 1
                    case .rechazado:
                        rechazados.append(url.lastPathComponent)
                    }
                }
                // Resumen entero: con algún rechazado, el
                // aviso solo nombraba los malos y los
                // importados quedaban sin decir (el jugador
                // reimportaba creyendo que no entró nada);
                // y el tope de 10.000 contaba como «no se
                // puede leer», que era falso.
                var partes: [String] = []
                if importados > 0 || yaEstaban > 0 {
                    partes.append(
                        textoCantidad(importados, "amiibo importado",
                                      "amiibos importados")
                        + " a tu colección."
                        + (yaEstaban > 0
                           ? " " + textoCantidad(yaEstaban,
                                                 "ya estaba",
                                                 "ya estaban")
                               + ": no se ha duplicado ni "
                               + "reemplazado su área."
                           : ""))
                }
                if sinSitio > 0 {
                    partes.append(
                        textoCantidad(sinSitio, "no cupo", "no cabían") + ": ya hay "
                        + "10.000 amiibo guardados, el tope del "
                        + "estado; quita alguno y vuelve a "
                        + "elegirlos.")
                }
                if !rechazados.isEmpty {
                    partes.append(
                        "No son volcados de amiibo que se puedan "
                        + "leer: "
                        + rechazados.prefix(20).joined(separator: ", ")
                        + (rechazados.count > 20
                           ? ", y \(rechazados.count - 20) más" : "")
                        + ". Un .bin de amiibo tiene 532, 540 o "
                        + "572 bytes.")
                }
                if !partes.isEmpty {
                    aviso = partes.joined(separator: " ")
                }
                if omitidas > 0 {
                    aviso = (aviso.map { $0 + " " } ?? "")
                        + textoCantidad(omitidas, "archivo",
                                        "archivos")
                        + " de la selección no se "
                        + (omitidas == 1 ? "ha" : "han")
                        + " procesado (máximo 1000 por vez); "
                        + "vuelve a elegirlos."
                }
            }
        }
        .alert("amiibo", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
        .confirmationDialog(
            Text(confirmarBorrar.count == 1
                ? "¿Quitar «\(confirmarBorrar[0].nombre)» de los tuyos?"
                : "¿Quitar estos amiibo de los tuyos?"),
            isPresented: Binding(
                get: { !confirmarBorrar.isEmpty },
                set: { if !$0 { confirmarBorrar = [] } }),
            titleVisibility: .visible) {
            Button("Seguir sin quitar", role: .cancel) {
                confirmarBorrar = []
            }
            Button("Quitar", role: .destructive) {
                // Índices de ahora: la colección pudo
                // cambiar con el diálogo abierto en otra
                // instancia de esta pantalla. Solo tantas
                // filas por id como se confirmaron (primero
                // las iguales): por conjunto de ids, un id
                // repetido en datos viejos borraba también
                // la fila no elegida, con su foto y áreas.
                // Agrupado por id (r91): firstIndex y
                // contains por fila hacían cuadrático
                // el borrado masivo de una colección
                // de hasta 10.000. Mismo orden y
                // mismas filas: primero las iguales,
                // después por id, tantas como se
                // confirmaron de cada id.
                var pendientesPorID:
                    [String: [AmiiboVirtual]] = [:]
                for pendiente in confirmarBorrar {
                    pendientesPorID[pendiente.id,
                                    default: []]
                        .append(pendiente)
                }
                confirmarBorrar = []
                var elegidos: [Int] = []
                var elegidosSet: Set<Int> = []
                for (i, amiibo)
                    in tienda.superficie.amiibos.enumerated() {
                    if var lista = pendientesPorID[amiibo.id],
                       let j = lista.firstIndex(
                           where: { $0 == amiibo }) {
                        lista.remove(at: j)
                        pendientesPorID[amiibo.id] = lista
                        elegidos.append(i)
                        elegidosSet.insert(i)
                    }
                }
                for (i, amiibo)
                    in tienda.superficie.amiibos.enumerated()
                where !elegidosSet.contains(i) {
                    if var lista = pendientesPorID[amiibo.id],
                       !lista.isEmpty {
                        lista.removeFirst()
                        pendientesPorID[amiibo.id] = lista
                        elegidos.append(i)
                    }
                }
                if !elegidos.isEmpty {
                    borrar(IndexSet(elegidos))
                }
            }
        } message: {
            Text("Sale de tu colección con los datos de cada juego en él, su foto propia y su asignación. El archivo del que lo importaste se queda donde está.")
        }
    }

    /// Guarda la foto y solo marca tieneFoto si la Tienda
    /// verifica la escritura en disco byte a byte, como la
    /// foto de usuario: sin foto fingida que desaparece al
    /// reabrir.
    private func guardarFotoVerificada(_ datos: Data,
                                       de amiibo: AmiiboVirtual) -> Bool {
        guard PartidasJuegoView.componenteSeguro(amiibo.id)
        else { return false }
        // Borrado con el selector abierto: escribir la
        // foto y no encontrar la fila dejaba el archivo
        // huérfano en disco diciendo que no se guardó.
        guard tienda.superficie.amiibos
            .contains(where: { $0.id == amiibo.id })
        else { return false }
        let clave = "amiibo-" + amiibo.id
        let guardada = tienda.guardarFotoUsuario(
            id: clave, datos: datos)
        let indice = tienda.superficie.amiibos
            .firstIndex { $0.id == amiibo.id }
        guard guardada, let indice else {
            // Como la foto de usuario: no borrar la anterior
            // si la escritura atómica de la nueva falló.
            return false
        }
        tienda.superficie.amiibos[indice].tieneFoto = true
        return true
    }

    /// Importa un .bin: ID y UID de AmiiboBin, nombre y serie de la
    /// tabla, área si el volcado venía descifrado. El mismo ID y UID
    /// es el mismo amiibo: no se duplica ni se reemplaza su área.
    private enum ResultadoImportar {
        case nuevo, yaEstaba, sinSitio, rechazado
    }

    private func importar(_ url: URL,
                          indice: inout Set<String>) -> ResultadoImportar {
        let accediendo = url.startAccessingSecurityScopedResource()
        defer { if accediendo { url.stopAccessingSecurityScopedResource() } }
        guard let datos = url.datosSiNoPasaDe(1024),
              let volcado = AmiiboBase.leerVolcado(datos)
        else { return .rechazado }
        let clave = volcado.id + "\u{1}" + volcado.uid
        if indice.contains(clave) { return .yaEstaba }
        guard tienda.superficie.amiibos.count < 10_000 else {
            return .sinSitio
        }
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
        indice.insert(clave)
        return .nuevo
    }

    /// De la lista a tu colección: un segundo toque del mismo amiibo
    /// reusa el tuyo, con sus datos, como el original.
    private func elegirDeLista(_ entrada: AmiiboBase.Entrada) {
        var mio = tienda.superficie.amiibos.first {
            idAmiiboValido($0.amiiboID) == entrada.id
                && $0.origen == "De la lista"
        }
        if mio == nil {
            guard tienda.superficie.amiibos.count < 10_000 else {
                aviso = "Ya hay 10.000 amiibo guardados, el tope "
                    + "del estado: quita alguno antes de añadir "
                    + "«\(entrada.titulo)»."
                return
            }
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

    private func filaLista(_ entrada: AmiiboBase.Entrada,
                           tuyo: Bool, encendido: Bool,
                           temaActual: TemaPeanuts) -> some View {
        Button { elegirDeLista(entrada) } label: {
            HStack(spacing: 12) {
                // encendido = amiibo en algún sitio Y fotos
                // permitidas: solo con lo primero, apagar
                // «Fotos de amiibo» dejaba pintada la foto
                // ya bajada y encenderlas no relanzaba la
                // tarea si el amiibo ya estaba encendido.
                FotoAmiibo(amiiboID: entrada.id,
                           encendido: encendido && fotos,
                           acento: temaActual.acento)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entrada.titulo).foregroundStyle(.primary)
                    Text(detalleLista(entrada)).font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if tuyo {
                    Label("Tuyo", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(temaActual.hoja)
                }
            }
            // Objetivo 44 pt (r91): foto de 36 y dos
            // textos no llegaban.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detalleLista(_ entrada: AmiiboBase.Entrada) -> String {
        AmiiboBase.partesDetalle(entrada, titleID: juegoID)
            .joined(separator: " · ")
    }

    private func fila(_ amiibo: AmiiboVirtual,
                      asignaciones: Int, encendido: Bool,
                      temaActual: TemaPeanuts) -> some View {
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
                   let imagen = AmiiboBase.imagenAcotada(
                    datos, maximoLado: 256) {
                    Image(uiImage: imagen).resizable().scaledToFill()
                        .frame(width: 36, height: 36).clipShape(Circle())
                } else if let id = amiibo.amiiboID {
                    FotoAmiibo(amiiboID: id,
                               encendido: encendido && fotos,
                               acento: temaActual.acento)
                } else {
                    Image(systemName: "figure.stand")
                        .foregroundStyle(temaActual.acento)
                }
                VStack(alignment: .leading) {
                    Text(amiibo.nombre).foregroundStyle(.primary)
                    Text(detalle(amiibo, asignaciones: asignaciones))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if asignadoAqui {
                    Label("En este juego", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(temaActual.hoja)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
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
        // El soporte es del proceso, no de este juego:
        // colocar desde la pantalla de otro juego (segunda
        // ventana) con uno en marcha metía este amiibo en
        // la partida que corre, con las áreas de aquel.
        if let enMarcha = ArranqueJuego.juegoEnMarchaID,
           enMarcha != juegoID {
            aviso = "Hay otro juego en marcha en este proceso: "
                + "no se ha colocado nada en su soporte. "
                + "Colócalo desde el menú de ese juego."
            return
        }
        let usuario = tienda.superficie.usuarioActivo(paraJuego: juegoID)
        let mii = usuario?.miiID.flatMap { id in
            tienda.superficie.miis.first { $0.id == id }
        }
        let miiHex = MiiCharInfo.hex(MiiCharInfo.charInfo(
            de: mii ?? MiiCharInfo.dueno(
                nombre: usuario?.nombre ?? "Jugador 1",
                usuarioID: usuario?.id)))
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

    private func detalle(_ amiibo: AmiiboVirtual,
                         asignaciones: Int) -> String {
        // Acotados (r92): origen/serie guardados de
        // megas se copiaban enteros por fila y render.
        var partes = [textoSeguroAcotado(amiibo.origen,
                                         maximo: 128)]
        if !amiibo.serie.isEmpty {
            partes.append(textoSeguroAcotado(amiibo.serie,
                                             maximo: 128))
        }
        if let archivo = amiibo.nombreArchivo {
            partes.append(textoSeguroAcotado(archivo, maximo: 256))
        }
        if asignaciones > 0 {
            partes.append("asignado a " + textoCantidad(asignaciones, "juego", "juegos"))
        }
        return partes.joined(separator: " · ")
    }

    private func sincronizarAjuste(juegoID: String, nombre: String?) {
        guard let ajustes = tienda.ajustesDeJuego(id: juegoID) else { return }
        ajustes.wrappedValue.amiiboVirtual = nombre
    }

    private func borrar(_ indices: IndexSet) {
        let borrados = indices.map { tienda.superficie.amiibos[$0].id }
        // Si el borrado está en el soporte (o listo para la
        // próxima búsqueda), fuera del soporte antes de
        // tocar foto, carpeta o colección: el motor seguía
        // con él colocado y sus escrituras de área fallaban
        // en silencio contra la carpeta borrada (el juego
        // creía guardar en el amiibo y no se guardaba nada).
        // Si el motor no lo quita, no se borra nada.
        if let estado = AmiiboBase.estado() {
            let clavesBorradas = Set(indices.compactMap { indice in
                let amiibo = tienda.superficie.amiibos[indice]
                guard let id = idAmiiboValido(amiibo.amiiboID),
                      let uid = uidAmiiboValido(amiibo.uid)
                else { return nil }
                return id + "-" + uid
            })
            // Minúsculas una vez y solo si hay
            // claves que cotejar (r95).
            if !clavesBorradas.isEmpty,
               clavesBorradas.contains(
                   estado.enSoporte.lowercased())
                || clavesBorradas.contains(
                    estado.listo.lowercased()),
               !AmiiboBase.quitar() {
                aviso = "No se ha quitado: está en el soporte "
                    + "y el motor no aceptó quitarlo. Quítalo "
                    + "del soporte y vuelve a intentarlo."
                return
            }
        }
        // Borrar veraz: foto, soporte y carpeta se miran.
        // Con try? y resultados descartados, un borrado
        // que no borraba dejaba foto/área en disco y al
        // reimportar el mismo .bin resucitaban, contra lo
        // que el gesto de borrar promete.
        // Ids que de verdad se van: con un id repetido en
        // datos viejos y otra fila que se queda, borrar su
        // foto y sus asignaciones dejaba al que queda sin
        // foto ni asignación sin que el diálogo lo dijera.
        func claveCarpeta(_ amiibo: AmiiboVirtual) -> String? {
            guard let id = idAmiiboValido(amiibo.amiiboID)
            else { return nil }
            return id + "\u{1}"
                + (uidAmiiboValido(amiibo.uid) ?? "")
        }
        // Una pasada para ids que quedan y claves
        // de carpeta que quedan (r94): enumerated/
        // filter/map creaban dos arrays intermedios
        // y luego se recorría la colección otra vez
        // para quedanPorClave.
        var idsQueQuedan: Set<String> = []
        var quedanPorClave: [String: Int] = [:]
        // Clave de cada borrado una vez (r95):
        // se recalculaba por índice al borrar
        // su carpeta, tras la pasada de conteo.
        var clavePorIndice: [Int: String] = [:]
        for indice in indices {
            if let clave = claveCarpeta(
                tienda.superficie.amiibos[indice]) {
                clavePorIndice[indice] = clave
            }
        }
        for (otroIndice, otro)
            in tienda.superficie.amiibos.enumerated()
        where !indices.contains(otroIndice) {
            idsQueQuedan.insert(otro.id)
            if let clave = claveCarpeta(otro) {
                quedanPorClave[clave, default: 0] += 1
            }
        }
        let idsQueSeVan = sinDuplicados(borrados.filter {
            !idsQueQuedan.contains($0)
        })
        var quedan: [String] = []
        for id in idsQueSeVan
        where PartidasJuegoView.componenteSeguro(id) {
            if !tienda.borrarFotoUsuario(id: "amiibo-" + id) {
                quedan.append("su foto propia")
            }
        }
        // Su carpeta propia (áreas que el juego guardó) se va
        // con él, como AmiiboStore.remove: si no, reimportar
        // el mismo .bin resucitaba datos de un amiibo borrado.
        // Quién comparte carpeta (amiiboID+UID) ya
        // se contó en la pasada de arriba.
        for indice in indices {
            let amiibo = tienda.superficie.amiibos[indice]
            let quedaOtro = clavePorIndice[indice]
                .map { (quedanPorClave[$0] ?? 0) > 0 } ?? false
            if !quedaOtro, let id = amiibo.amiiboID,
               let uid = amiibo.uid,
               AmiiboBase.esHex(id, 16), AmiiboBase.esHex(uid, 14) {
                // carpetaPropia nil (enlace en el camino) no
                // es «ya no estaba»: las áreas quedan y al
                // reimportar resucitan, y hay que decirlo.
                if let carpeta = AmiiboBase.carpetaPropia(
                       id: id, uid: uid) {
                    if FileManager.default.fileExists(
                           atPath: carpeta.path),
                       (try? FileManager.default
                           .removeItem(at: carpeta)) == nil
                           || FileManager.default.fileExists(
                               atPath: carpeta.path) {
                        quedan.append(
                            "su carpeta de áreas guardadas")
                    }
                } else {
                    quedan.append("su carpeta de áreas guardadas")
                }
            }
        }
        // Conjunto para buscar (r92): contains sobre
        // el array por asignación y otra vez en el
        // filtro era cuadrático con colección y
        // asignaciones de 10.000.
        let idsQueSeVanSet = Set(idsQueSeVan)
        // Ajustes en lote (r94): sincronizarAjuste
        // escaneaba la biblioteca para comprobar el
        // juego y el Binding volvía a escanear al
        // escribir, por cada asignación borrada.
        // Índice una vez y mutación directa, solo
        // en juegos que existen, como el Binding.
        var juegosTocados: [String] = []
        for (juegoID, amiiboID) in tienda.superficie.amiiboPorJuego
        where idsQueSeVanSet.contains(amiiboID) {
            juegosTocados.append(juegoID)
        }
        if !juegosTocados.isEmpty {
            var indiceBiblioteca: [String: Int] = [:]
            for (i, juego) in tienda.biblioteca.enumerated()
            where indiceBiblioteca[juego.id] == nil {
                indiceBiblioteca[juego.id] = i
            }
            for juegoID in juegosTocados {
                if let i = indiceBiblioteca[juegoID] {
                    tienda.biblioteca[i].ajustes
                        .amiiboVirtual = nil
                }
            }
        }
        tienda.superficie.amiibos.remove(atOffsets: indices)
        // Sin copiar el diccionario entero si
        // ninguna asignación se va (r94).
        if !juegosTocados.isEmpty {
            tienda.superficie.amiiboPorJuego =
                tienda.superficie.amiiboPorJuego
                    .filter { !idsQueSeVanSet.contains($0.value) }
        }
        if !quedan.isEmpty {
            aviso = "Se quitó de la colección, pero no se pudo "
                + "borrar " + sinDuplicados(quedan).joined(separator: " ni ")
                + ": si reimportas el mismo .bin, eso puede "
                + "resucitar. Revisa el espacio libre y "
                + "vuelve a intentarlo."
        }
    }
}

/// Foto de un amiibo si el jugador encendió las fotos; si no, la
/// tarjeta propia de Peanuts (icono), sin bajar nada.
struct FotoAmiibo: View {
    let amiiboID: String
    var encendido: Bool
    // Acento del render que la pinta (r94): cada
    // foto recalculaba el tema efectivo.
    var acento: Color
    @State private var datos: Data?

    var body: some View {
        Group {
            // Sin encendido no se pinta ni lo ya bajado:
            // apagar fotos/amiibo la retira al momento,
            // sin esperar a que la tarea relanzada limpie.
            if encendido, let datos,
               let imagen = AmiiboBase.imagenAcotada(
                datos, maximoLado: 256) {
                Image(uiImage: imagen).resizable().scaledToFit()
            } else {
                Image(systemName: "figure.stand")
                    .foregroundStyle(acento)
            }
        }
        .frame(width: 36, height: 36)
        .task(id: amiiboID + (encendido ? "-on" : "-off")) {
            // Al encender amiibo/fotos la tarea se relanza (con
            // id solo amiiboID no lo hacía y la foto nunca
            // llegaba); al cambiar de amiibo no se enseña la
            // foto del anterior mientras baja la suya.
            datos = nil
            let bajada = await AmiiboBase.foto(
                id: amiiboID, amiiboEncendido: encendido)
            // La tarea cancelada (otro amiibo) no pinta su foto
            // sobre la fila nueva al volver de la red.
            if !Task.isCancelled { datos = bajada }
        }
    }
}
