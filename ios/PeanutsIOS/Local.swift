import SwiftUI

/// Peanuts Local, traducción de `local/*` del original 0.2.3: juego
/// local inalámbrico en la misma Wi-Fi, crear/unirse a sala, salas
/// cercanas por Bonjour con el registro del original, código de
/// sala, IDs de jugador y pestaña Jugadores con expulsar
/// (anfitrión). Sin interruptores inventados: el original no tiene
/// reloj del anfitrión ni paquetes grandes que ajustar aquí. La
/// compatibilidad se compara con el build real del pack
/// (pack.tsv); sin pack construido se dice, no se finge. La red es
/// real: el anuncio y la búsqueda van por DNS-SD y el transporte
/// del juego por el módulo coop del motor;
/// la sala del juego se abre desde su propio juego local, como en
/// una consola. Peanuts Online está apagado también en
/// Android: Nextendo cerró sus servidores.
struct LocalView: View {
    @EnvironmentObject var tienda: Tienda
    var juegoID: String? = nil
    @StateObject private var red = RedLocalBonjour()
    @State private var aviso: String?
    @State private var nombreBorrador = ""
    @State private var salaMotor: LocalRed.SalaMotor?

    private var juego: JuegoBiblioteca? {
        guard let juegoID else { return nil }
        return tienda.biblioteca.first { $0.id == juegoID }
    }

    private var nombreJugador: String {
        tienda.superficie.usuarioActivo(paraJuego: juegoID)?.nombre
            ?? "Jugador 1"
    }

    /// Renombrar al usuario activo (el «Cambiar» de Tu nombre
    /// del original): borrador confirmado al salir o con
    /// Intro, limpio (32 bytes), ni vacío ni duplicado, como
    /// en Usuarios. Antes escribía cada tecla tal cual en su
    /// ficha: vacío, duplicado o larguísimo quedaba guardado.
    private func confirmarNombreJugador() {
        guard let activo = tienda.superficie
            .usuarioActivo(paraJuego: juegoID),
              let i = tienda.superficie.usuarios
                .firstIndex(where: { $0.id == activo.id })
        else { return }
        let limpio = Usuario.nombreLimpio(nombreBorrador)
        guard limpio != activo.nombre else {
            nombreBorrador = activo.nombre
            return
        }
        guard !limpio.isEmpty else {
            aviso = "El nombre no puede quedar vacío: se queda "
                + "«\(activo.nombre)»."
            nombreBorrador = activo.nombre
            return
        }
        guard !tienda.superficie.nombreUsuarioEnUso(
            limpio, excepto: activo.id) else {
            aviso = "Ya hay un usuario llamado «\(limpio)»: se "
                + "queda «\(activo.nombre)»."
            nombreBorrador = activo.nombre
            return
        }
        tienda.superficie.usuarios[i].nombre = limpio
        nombreBorrador = limpio
        if tienda.superficie.local.salaPreparada { anunciar() }
    }

    private func notaSala(_ texto: String) -> some View {
        Text(texto).font(.caption).foregroundStyle(.secondary)
    }

    private var huella: String {
        guard let juegoID else { return LocalRed.sinMods }
        return LocalRed.huellaActual(
            juegoID: juegoID,
            mods: tienda.superficie.mods,
            trucos: tienda.superficie.trucos,
            trucosActivados: tienda.ajustesDeJuego(id: juegoID)?
                .wrappedValue.trucosActivados ?? true,
            build: buildReal)
    }

    /// Build principal real del pack construido (pack.tsv, fila
    /// build main=<id>); nil si el juego aún no está construido.
    private var buildReal: String? {
        guard let juegoID,
              let pack = RutasJuego.pack(titleID: juegoID),
              let texto = try? String(
                  contentsOf: pack.appendingPathComponent("pack.tsv"),
                  encoding: .utf8) else { return nil }
        for linea in texto.split(separator: "\n") {
            let partes = linea.split(separator: "\t").map(String.init)
            // La primera fila build/mod_build, como
            // RoomCompat.mainBuild: con un mod de código el
            // main es el suyo y la pantalla, los trucos y la
            // huella tienen que nombrar el mismo build.
            if partes.count >= 2,
               partes[0] == "build" || partes[0] == "mod_build",
               partes[1].hasPrefix("main=") {
                let id = String(partes[1].dropFirst("main=".count))
                if id.count >= 16, id.allSatisfy({ $0.isHexDigit }) {
                    return String(id.prefix(16)).lowercased()
                }
            }
        }
        return nil
    }

    /// Construido de verdad: pack con su main.patched.bin y build.
    private var construidoReal: Bool {
        guard let juegoID, buildReal != nil,
              let pack = RutasJuego.pack(titleID: juegoID) else {
            return false
        }
        return FileManager.default.fileExists(
            atPath: pack.appendingPathComponent("main.patched.bin").path)
    }

    private var codigoPropio: String? {
        guard let ip = LocalRed.ipLocal() else { return nil }
        return LocalRed.codigoSala(ip: ip,
                                   puerto: LocalRed.puertoPorDefecto)
    }

    var body: some View {
        Form {
            Section("Peanuts Local") {
                if let juego {
                    LabeledContent("Juego", value: juego.catalogo.nombre)
                }
                // Tu nombre es el de la sala («Sala de …»): es
                // el nombre del usuario activo, como el apodo
                // del original (LocalStart.nickname). Cambiarlo
                // aquí renombra ese usuario.
                HStack {
                    Text("Tu nombre")
                    Spacer()
                    TextField("Tu nombre", text: $nombreBorrador)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 180)
                        .onSubmit { confirmarNombreJugador() }
                }
                LabeledContent("Sala", value: "Sala de \(nombreJugador)")
                if let codigoPropio {
                    LabeledContent("Tu código de sala", value: codigoPropio)
                }
                if juegoID != nil {
                    if let buildReal {
                        LabeledContent("Build de tu copia",
                                       value: buildReal)
                    } else {
                        Text("Este juego aún no está construido: la sala "
                             + "se anuncia sin build y la compatibilidad "
                             + "con las salas cercanas dirá «Construye el "
                             + "juego primero», porque sin pack no hay "
                             + "versión de código que comparar.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Misma Wi-Fi, sin cuenta y sin salir de tu red local. "
                     + "Cada uno juega en su dispositivo con su copia; "
                     + "solo viaja el tráfico local del juego.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Crear una sala") {
                // Sin nombre de sala ni máximo que ajustar: el
                // original no los tiene. La sala lleva tu
                // nombre, caben hasta 8 y el máximo real lo
                // dice la sala del juego al abrirla.
                LabeledContent("Jugadores", value: "Hasta 8")
                notaSala("Los demás necesitan la misma versión del juego y los mismos mods.")
                if tienda.superficie.local.salaPreparada {
                    Label(red.anunciando
                          ? "Sala anunciada en tu Wi-Fi"
                          : "Anunciando la sala…",
                          systemImage: "wifi")
                    Text("Abre el juego y crea la sala en su juego local "
                         + "inalámbrico; los demás la verán en su lista. "
                         + "Mantén la pantalla encendida: si tu juego se "
                         + "para, la sala se cierra para todos.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Cerrar la sala", role: .destructive) {
                        tienda.superficie.local.salaPreparada = false
                        red.pararAnuncio()
                    }
                } else {
                    Button("Crear sala") { crearSala() }
                }
            }
            Section("Salas cercanas") {
                if red.salas.isEmpty {
                    Text(red.buscando
                         ? "Buscando salas en esta Wi-Fi…"
                         : "Sin salas en esta Wi-Fi todavía. Comprueba que "
                           + "todos estáis en la misma Wi-Fi; algunas redes "
                           + "de invitados separan los dispositivos.")
                        .foregroundStyle(.secondary)
                }
                ForEach(red.salas) { sala in
                    filaSala(sala)
                }
                Button(red.buscando ? "Buscando…" : "Buscar salas en esta Wi-Fi") {
                    red.buscar()
                }
                .disabled(red.buscando)
                if let error = red.error {
                    Text(error).font(.caption).foregroundStyle(.orange)
                }
            }
            Section("Unirse con código o dirección") {
                TextField("Código de sala o dirección",
                          text: $tienda.superficie.local.codigoUnion)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.characters)
                Button("Unirse") { unirseConCodigo() }
                if !tienda.superficie.local.endpointUnion.isEmpty {
                    LabeledContent("Unión armada a",
                                   value: tienda.superficie.local.endpointUnion)
                    Text("Abre el juego y entra en su juego local: la sala "
                         + "aparece en su lista en cuanto el anfitrión la "
                         + "cree dentro del juego. La unión arma solo el "
                         + "próximo arranque de este juego y caduca a "
                         + "los 2 minutos; al arrancar se consume y el "
                         + "siguiente arranque ya es normal.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Salir de la sala", role: .destructive) {
                        salirDeLaSala()
                    }
                }
            }
            Section("Jugadores") {
                if let salaMotor, !salaMotor.nodos.isEmpty {
                    ForEach(salaMotor.nodos) { nodo in
                        HStack {
                            Label(nodo.nombre.isEmpty
                                  ? "Jugador \(nodo.indice)" : nodo.nombre,
                                  systemImage: nodo.indice == 0
                                      ? "crown" : "person")
                            Spacer()
                            if nodo.indice == salaMotor.propio {
                                Text("Este dispositivo").font(.caption)
                                    .foregroundStyle(.secondary)
                            } else if salaMotor.rol == "host" {
                                Button("Expulsar", role: .destructive) {
                                    expulsar(nodo)
                                }
                                .font(.caption)
                            }
                        }
                    }
                    Text("\(salaMotor.cuenta) de \(salaMotor.maximo) en la "
                         + "sala. Expulsar es del anfitrión; quien sale "
                         + "puede volver a unirse.")
                        .font(.caption).foregroundStyle(.secondary)
                } else if tienda.superficie.local.salaPreparada {
                    Label("\(nombreJugador) (anfitrión)",
                          systemImage: "crown")
                    Text("Todavía solo estás tú. Los jugadores aparecen "
                         + "cuando entren en la sala del juego.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Sin sala.").foregroundStyle(.secondary)
                }
                Button("Actualizar jugadores") {
                    salaMotor = LocalRed.salaDelMotor()
                }
            }
            Section("Peanuts Online") {
                LabeledContent("Estado", value: "Apagado")
                Text("Apagado también en Android: Nextendo cerró sus "
                     + "servidores. Local no depende de eso.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Peanuts Local")
        .onAppear {
            nombreBorrador = nombreJugador
            asegurarIDJugador()
            comprobarUnionArmada()
            salaMotor = LocalRed.salaDelMotor()
            red.buscar()
        }
        .onDisappear {
            confirmarNombreJugador()
            red.pararBusqueda()
        }
        .onChange(of: red.salas) { _, salas in
            // Las salas encontradas van al nodo coop del motor para
            // que el juego las vea al buscar; sin nodo aún, se
            // reenvían al volver a esta pantalla.
            _ = LocalRed.pasarAnfitriones(salas)
        }
        .alert("Peanuts Local", isPresented: Binding(
                    get: { aviso != nil }, set: { if !$0 { aviso = nil } })) {
            Button("Vale", role: .cancel) {}
        } message: { Text(aviso ?? "") }
    }

    /// DM_UID de este dispositivo: 32 hex propios, nunca el fijo del
    /// primer usuario (dos dispositivos serían un jugador).
    private func asegurarIDJugador() {
        if !LocalRed.idJugadorValido(tienda.superficie.local.idJugador) {
            tienda.superficie.local.idJugador = LocalRed.idJugadorNuevo()
        }
    }

    private func crearSala() {
        guard juegoID != nil else {
            aviso = "Abre Peanuts Local desde un juego: la sala es de "
                + "ese juego, con su versión y sus mods."
            return
        }
        if nombreJugador
            .trimmingCharacters(in: .whitespaces).isEmpty {
            aviso = "Pon tu nombre primero: es el nombre de la sala."
            return
        }
        asegurarIDJugador()
        if let juegoID { LocalRed.limpiarUnionArmada(titleID: juegoID) }
        tienda.superficie.local.rol = "anfitrion"
        tienda.superficie.local.endpointUnion = ""
        tienda.superficie.local.salaPreparada = true
        anunciar()
    }

    /// Anuncio Bonjour con el TXT del original; cuenta y puerto los
    /// dice la sala del motor cuando el juego la abre.
    private func anunciar() {
        guard let juegoID else { return }
        let sala = LocalRed.salaDelMotor()
        guard let txt = LocalRed.codificarTXT(
            titleID: juegoID, build: buildReal,
            versionVisible: juego?.versionDetectada,
            mods: huella, apodo: nombreJugador,
            cuenta: sala?.cuenta ?? 0, maximo: sala?.maximo ?? 0,
            puerto: sala?.puerto ?? 0) else {
            aviso = "La sala no se pudo anunciar: falta el nombre del "
                + "jugador o el juego no es válido."
            tienda.superficie.local.salaPreparada = false
            return
        }
        red.anunciar(txt: txt,
                     puerto: sala?.puerto ?? LocalRed.puertoPorDefecto)
    }

    private func filaSala(_ sala: LocalRed.SalaAnunciada) -> some View {
        let compatibilidad = juegoID.map {
            LocalRed.compatibilidad(
                sala: sala, titleID: $0, build: buildReal, mods: huella,
                construido: construidoReal)
        }
        return Button {
            unirse(a: sala)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sala.nombre.hasPrefix("Sala de ")
                         ? sala.nombre : "Sala de \(sala.nombre)")
                        .foregroundStyle(.primary)
                    Text(detalleSala(sala)).font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let compatibilidad {
                    Text(sala.abierta ? compatibilidad.texto
                         : "Sala aún no abierta")
                        .font(.caption)
                        .foregroundStyle(compatibilidad == .bien
                                         ? .green : .secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func detalleSala(_ sala: LocalRed.SalaAnunciada) -> String {
        var partes: [String] = []
        if let version = sala.versionVisible {
            partes.append("versión \(version)")
        }
        if sala.abierta {
            partes.append("\(sala.cuenta)/\(sala.maximo) jugadores")
        }
        if !sala.direccion.isEmpty { partes.append(sala.direccion) }
        return partes.joined(separator: " · ")
    }

    private func unirse(a sala: LocalRed.SalaAnunciada) {
        guard let juegoID else {
            aviso = "Abre Peanuts Local desde un juego: la unión es "
                + "para ese juego, con su versión y sus mods."
            return
        }
        // Incompatible no se arma: el motivo es el de la fila
        // (otro juego, otra versión, otros mods, llena, sin
        // construir o protocolo más nuevo).
        let compatibilidad = LocalRed.compatibilidad(
            sala: sala, titleID: juegoID, build: buildReal,
            mods: huella, construido: construidoReal)
        guard compatibilidad == .bien else {
            aviso = "No te puedes unir a la sala de \(sala.nombre): "
                + "\(compatibilidad.texto). No se ha armado ninguna "
                + "unión."
            return
        }
        guard !sala.direccion.isEmpty,
              let endpoint = LocalRed.endpointDeDireccion(
                  "\(sala.direccion):\(sala.puerto)") else {
            aviso = "Esa sala aún no se ha resuelto en esta Wi-Fi. "
                + "Espera un momento o usa su código."
            return
        }
        armarUnion(endpoint)
        aviso = sala.abierta
            ? "Unión armada a la sala de \(sala.nombre) para el "
              + "próximo arranque de este juego (caduca a los "
              + "2 minutos). Abre el juego y entra en su juego local."
            : "La sala de \(sala.nombre) aún no está abierta en el "
              + "juego; la unión queda armada 2 minutos para el "
              + "próximo arranque y aparecerá en cuanto la cree."
    }

    private func unirseConCodigo() {
        guard juegoID != nil else {
            aviso = "Abre Peanuts Local desde un juego: la unión es "
                + "para ese juego, con su versión y sus mods."
            return
        }
        guard let endpoint = LocalRed.endpoint(
            deCodigoOTexto: tienda.superficie.local.codigoUnion) else {
            aviso = "Eso no es un código de sala ni una dirección. El "
                + "código te lo dice el anfitrión en su pantalla."
            return
        }
        armarUnion(endpoint)
        aviso = "Unión armada a \(endpoint.texto) para el próximo "
            + "arranque de este juego (caduca a los 2 minutos; con "
            + "código no se puede comprobar la versión ni los mods "
            + "del anfitrión antes de arrancar). Si no responde, "
            + "comprueba que estáis en la misma Wi-Fi o usa el punto "
            + "de acceso de un teléfono."
    }

    /// Sale de la sala unida: limpia el endpoint y el rol guardados
    /// (AjustesLocal los persiste; sin esto la unión duraba para
    /// siempre y cada arranque entraba armado como estación). El
    /// código escrito se conserva por si quieres volver a unirte.
    private func salirDeLaSala() {
        if let juegoID { LocalRed.limpiarUnionArmada(titleID: juegoID) }
        tienda.superficie.local.endpointUnion = ""
        tienda.superficie.local.rol = "anfitrion"
        tienda.superficie.local.salaPreparada = false
        aviso = "Has salido de la sala y la unión armada se ha "
            + "limpiado. El próximo arranque ya no entrará unido a ella."
    }

    /// Si lo guardado ya no es una unión armada vigente de este
    /// juego (caducó o era de otro título), se limpia aquí en
    /// vez de enseñar un «Unido a» que ya no arma nada.
    private func comprobarUnionArmada() {
        guard tienda.superficie.local.rol == "unirse",
              !tienda.superficie.local.endpointUnion.isEmpty
        else { return }
        let vigente = juegoID.flatMap {
            LocalRed.unionArmada(titleID: $0)
        }
        if vigente?.texto != tienda.superficie.local.endpointUnion {
            if let juegoID {
                LocalRed.limpiarUnionArmada(titleID: juegoID)
            }
            tienda.superficie.local.endpointUnion = ""
            tienda.superficie.local.rol = "anfitrion"
            aviso = "La unión armada caducó (vale 2 minutos y solo "
                + "para su juego) y se ha limpiado: el próximo "
                + "arranque será normal. Únete otra vez si la sala "
                + "sigue ahí."
        }
    }

    /// Expulsar con resultado: el código del motor manda y se
    /// dice si salió o no, no se finge.
    private func expulsar(_ nodo: LocalRed.Nodo) {
        let codigo = LocalRed.expulsar(nodo: nodo.indice)
        salaMotor = LocalRed.salaDelMotor()
        let nombre = nodo.nombre.isEmpty
            ? "Jugador \(nodo.indice)" : nodo.nombre
        switch codigo {
        case 0:
            aviso = "\(nombre) expulsado de la sala. Puede volver "
                + "a unirse."
        case -1:
            aviso = "No se pudo expulsar a \(nombre): el módulo "
                + "local del motor no está en este arranque."
        default:
            aviso = "No se pudo expulsar a \(nombre): el motor "
                + "devolvió el error \(codigo)."
        }
    }

    /// Arma el arranque como estación (2 minutos, solo este
    /// título) y pasa el anfitrión al motor.
    private func armarUnion(_ endpoint: LocalRed.Endpoint) {
        asegurarIDJugador()
        if let juegoID {
            LocalRed.armarUnion(titleID: juegoID, endpoint: endpoint)
        }
        tienda.superficie.local.rol = "unirse"
        tienda.superficie.local.endpointUnion = endpoint.texto
        tienda.superficie.local.salaPreparada = false
        red.pararAnuncio()
        var sala = LocalRed.SalaAnunciada(
            version: 1, titleID: juegoID, build: buildReal, mods: huella,
            nombre: nombreJugador, cuenta: 0, maximo: 0,
            puerto: endpoint.puerto, versionVisible: nil)
        sala.direccion = endpoint.direccion
        _ = LocalRed.pasarAnfitriones([sala] + red.salas)
    }
}
