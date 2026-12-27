import SwiftUI

/// Peanuts Local, traducción de `local/*` del original 0.2.3: juego
/// local inalámbrico en la misma Wi-Fi, crear/unirse a sala, salas
/// cercanas por Bonjour con el registro del original, código de
/// sala, IDs de jugador, pestaña Jugadores con expulsar
/// (anfitrión), paquetes grandes por el enlace de la sala y reloj
/// del anfitrión. La red es real: el anuncio y la búsqueda van por
/// DNS-SD y el transporte del juego por el módulo coop del motor;
/// la sala del juego se abre desde su propio juego local, como en
/// una consola. Peanuts Online: en Android funciona con Nextendo;
/// en iOS aún no está portado.
struct LocalView: View {
    @EnvironmentObject var tienda: Tienda
    var juegoID: String? = nil
    @StateObject private var red = RedLocalBonjour()
    @State private var aviso: String?
    @State private var salaMotor: LocalRed.SalaMotor?

    private var juego: JuegoBiblioteca? {
        guard let juegoID else { return nil }
        return tienda.biblioteca.first { $0.id == juegoID }
    }

    private var nombreJugador: String {
        tienda.superficie.usuarioActivo(paraJuego: juegoID)?.nombre
            ?? "Jugador 1"
    }

    private var huella: String {
        let trucos = tienda.superficie.trucos.filter {
            $0.juegoID == juegoID
        }
        return LocalRed.huellaMods(lineas: LocalRed.lineasTrucos(trucos))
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
                LabeledContent("Jugador", value: nombreJugador)
                if let codigoPropio {
                    LabeledContent("Tu código de sala", value: codigoPropio)
                }
                Text("Misma Wi-Fi, sin cuenta y sin salir de tu red local. "
                     + "Cada uno juega en su dispositivo con su copia; "
                     + "solo viaja el tráfico local del juego.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Crear una sala") {
                TextField("Nombre de la sala",
                          text: $tienda.superficie.local.nombreSala)
                Stepper("Jugadores máximo: \(tienda.superficie.local.maxJugadores)",
                        value: $tienda.superficie.local.maxJugadores, in: 2...8)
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
                    LabeledContent("Unido a",
                                   value: tienda.superficie.local.endpointUnion)
                    Text("Abre el juego y entra en su juego local: la sala "
                         + "aparece en su lista en cuanto el anfitrión la "
                         + "cree dentro del juego.")
                        .font(.caption).foregroundStyle(.secondary)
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
                                    _ = LocalRed.expulsar(nodo: nodo.indice)
                                    salaMotor = LocalRed.salaDelMotor()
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
            Section("Ajustes de la sala") {
                Toggle("Todos en el reloj del anfitrión",
                       isOn: $tienda.superficie.local.relojDelAnfitrion)
                Toggle("Paquetes grandes por el enlace de la sala",
                       isOn: $tienda.superficie.local.paquetesGrandesPorSala)
                Text("El reloj del anfitrión mantiene a todos en paso entre "
                     + "pantallas distintas, como en el original.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Peanuts Online") {
                LabeledContent("Estado", value: "No portado aún")
                Text("En Android funciona con Nextendo; en iOS aún no está "
                     + "portado. Local no depende de eso.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.temaFormulario()
        .navigationTitle("Peanuts Local")
        .onAppear {
            asegurarIDJugador()
            salaMotor = LocalRed.salaDelMotor()
            red.buscar()
        }
        .onDisappear { red.pararBusqueda() }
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
        if tienda.superficie.local.nombreSala
            .trimmingCharacters(in: .whitespaces).isEmpty {
            aviso = "Ponle un nombre a la sala."
            return
        }
        asegurarIDJugador()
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
            titleID: juegoID, build: nil,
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
                sala: sala, titleID: $0, build: nil, mods: huella,
                construido: juego != nil)
        }
        return Button {
            unirse(a: sala)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(sala.nombre).foregroundStyle(.primary)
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
        guard !sala.direccion.isEmpty,
              let endpoint = LocalRed.endpointDeDireccion(
                  "\(sala.direccion):\(sala.puerto)") else {
            aviso = "Esa sala aún no se ha resuelto en esta Wi-Fi. "
                + "Espera un momento o usa su código."
            return
        }
        armarUnion(endpoint)
        aviso = sala.abierta
            ? "Unido a la sala de \(sala.nombre). Abre el juego y entra "
              + "en su juego local."
            : "La sala de \(sala.nombre) aún no está abierta en el "
              + "juego; puedes entrar ya y aparecerá en cuanto la cree."
    }

    private func unirseConCodigo() {
        guard let endpoint = LocalRed.endpoint(
            deCodigoOTexto: tienda.superficie.local.codigoUnion) else {
            aviso = "Eso no es un código de sala ni una dirección. El "
                + "código te lo dice el anfitrión en su pantalla."
            return
        }
        armarUnion(endpoint)
        aviso = "Unido a \(endpoint.texto). Si no responde, comprueba "
            + "que estáis en la misma Wi-Fi o usa el punto de acceso "
            + "de un teléfono."
    }

    /// Arma el arranque como estación y pasa el anfitrión al motor.
    private func armarUnion(_ endpoint: LocalRed.Endpoint) {
        asegurarIDJugador()
        tienda.superficie.local.rol = "unirse"
        tienda.superficie.local.endpointUnion = endpoint.texto
        tienda.superficie.local.salaPreparada = false
        red.pararAnuncio()
        var sala = LocalRed.SalaAnunciada(
            version: 1, titleID: juegoID, build: nil, mods: huella,
            nombre: nombreJugador, cuenta: 0, maximo: 0,
            puerto: endpoint.puerto, versionVisible: nil)
        sala.direccion = endpoint.direccion
        _ = LocalRed.pasarAnfitriones([sala] + red.salas)
    }
}
