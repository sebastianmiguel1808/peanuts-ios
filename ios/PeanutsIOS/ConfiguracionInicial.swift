import SwiftUI
import UniformTypeIdentifiers

/// Asistente de configuración inicial del original (Peanuts Native
/// 0.2.3, `ui/SetupPage` + `setup/SetupSteps`): bienvenida y 5 pasos
/// —acceso a archivos, claves, firmware, carpeta de juegos y buscar
/// kits nuevos— y el final. Una pregunta por pantalla, pasos
/// numerados, pastilla verde al completar cada paso y botón amarillo
/// «Continuar» abajo a la derecha. «Más tarde» solo en claves y
/// firmware, como el original; harán falta antes de la primera
/// construcción. Sin carpeta de juegos no se puede terminar.
///
/// Adaptación forzada por iOS: no existe «acceso a todos los archivos»;
/// cada elección entra por el selector de documentos y queda guardada como
/// bookmark con alcance de seguridad (ver `Tienda`).
struct ConfiguracionInicialView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.dynamicTypeSize) private var tamanoTexto
    @State private var selector: Selector?
    @State private var destino: Selector?   // copia para el cierre del selector
    @State private var bienvenidaVista = false
    /// Paso 5: encendido hasta que el jugador lo apaga, como el
    /// original; se guarda con «Continuar», nada se descarga antes.
    @State private var buscarKits = !FeedKits.respondido || FeedKits.permitido
    /// Si el jugador tocó el interruptor en este
    /// asistente: sin tocar, el espejo puede quedar
    /// rancio si el permiso cambia en otra ventana
    /// y Continuar guardaba el valor viejo (r42).
    @State private var buscarKitsTocado = false
    /// Lo que el interruptor enseña y Continuar guarda:
    /// tocado, lo del jugador; sin tocar, lo vigente
    /// ahora (sin responder aún, el sí por defecto del
    /// original). Antes el interruptor y el texto bajo
    /// él enseñaban el espejo de cuando nació la vista
    /// si el permiso cambiaba en otra ventana con el
    /// paso 5 ya visible, aunque Continuar ya guardaba
    /// lo vigente (residual r43, r44).
    private var buscarKitsEfectivo: Bool {
        buscarKitsTocado
            ? buscarKits
            : !FeedKits.respondido || FeedKits.permitido
    }

    enum Selector: String, Identifiable {
        case claves, firmware, carpetaJuegos
        var id: String { rawValue }

        var tipos: [UTType] {
            switch self {
            case .claves: return [.item]                 // prod.keys, sin extensión conocida
            case .firmware: return [.folder, .zip]       // carpeta o .zip, como el original
            case .carpetaJuegos: return [.folder]
            }
        }
    }

    private var tema: TemaPeanuts { TemaPeanuts.efectivo(tienda.ajustes) }
    private var paso: Int { min(max(tienda.configuracion.pasoActual, 1), 5) }

    /// La bienvenida del original, antes del paso 1, cuando aún no se
    /// ha hecho nada.
    private var enBienvenida: Bool {
        !bienvenidaVista && paso == 1 && !tienda.configuracion.accesoConfirmado
    }

    var body: some View {
        ZStack {
            tema.fondo.ignoresSafeArea()
            // Al cambiar de paso se vuelve arriba (r93):
            // «Continuar» vive abajo y el paso nuevo
            // nacía con el desplazamiento del anterior,
            // su título y su texto fuera de pantalla;
            // con VoiceOver el foco quedaba en un botón
            // que ya era de otro paso.
            ScrollViewReader { lector in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    cabecera
                    if enBienvenida {
                        tarjetaBienvenida
                    } else {
                        indicadoresPasos
                        tarjetaPaso
                        botones
                    }
                }
                .padding(20)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
                .id("arriba")
            }
            .onChange(of: paso) { _, nuevo in
                lector.scrollTo("arriba", anchor: .top)
                AccessibilityNotification
                    .Announcement("Paso \(nuevo) de 5: "
                                  + tituloPaso).post()
            }
            .onChange(of: enBienvenida) { _, _ in
                lector.scrollTo("arriba", anchor: .top)
            }
            }
        }
        .fileImporter(isPresented: Binding(
                        get: { selector != nil },
                        set: { if !$0 { selector = nil } }),
                      allowedContentTypes: selector?.tipos ?? [.item],
                      allowsMultipleSelection: false) { resultado in
            defer { selector = nil; destino = nil }
            // Ningún fallo del selector queda silencioso: cancelar
            // no avisa, todo lo demás dice qué pasó y qué hacer. El
            // aviso lo presenta la raíz de la app (tienda.aviso).
            switch resultado {
            case .success(let urls):
                guard let url = urls.first else {
                    tienda.aviso = "El selector no devolvió ningún "
                        + "archivo. Inténtalo de nuevo."
                    return
                }
                switch destino {
                case .claves: tienda.registrarClaves(url)
                case .firmware: tienda.registrarFirmware(url)
                case .carpetaJuegos: tienda.registrarCarpetaJuegos(url)
                case nil:
                    tienda.aviso = "No se supo qué ibas a elegir. "
                        + "Pulsa de nuevo el botón de este paso."
                }
            case .failure(let error):
                let que: String
                switch destino {
                case .claves: que = "tu prod.keys"
                case .firmware: que = "tu firmware"
                case .carpetaJuegos: que = "la carpeta de juegos"
                case nil: que = "el archivo"
                }
                tienda.aviso = mensajeErrorSelector(error, que: que)
            }
        }
    }

    // MARK: Cabecera

    private var cabecera: some View {
        HStack(spacing: 16) {
            // Logo grande en círculo, como en el original.
            ZStack {
                Circle().fill(tema.primario)
                Image(systemName: "leaf.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(tema.hoja)
            }
            .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 2) {
                Text("Peanuts Native")
                    .font(.title2.bold())
                    .foregroundStyle(tema.texto)
                Text("peanuts-native-0.2.3-1")
                    .font(.caption)
                    .foregroundStyle(tema.texto2)
                Text(enBienvenida ? "Bienvenido" : "Paso \(paso) de 5")
                    .font(.subheadline.bold())
                    .foregroundStyle(tema.acento)
            }
        }
    }

    private var indicadoresPasos: some View {
        HStack(spacing: 8) {
            ForEach(1...5, id: \.self) { numero in
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(tienda.configuracion.pasoHecho(numero)
                                  ? tema.hoja
                                  : (numero == paso ? tema.primario : tema.tinte))
                        if tienda.configuracion.pasoHecho(numero) {
                            Image(systemName: "checkmark")
                                .font(.caption.bold())
                                .foregroundStyle(tema.tarjeta)
                        } else {
                            Text("\(numero)")
                                .font(.caption.bold())
                                .foregroundStyle(numero == paso ? tema.sobrePrimario : tema.texto2)
                        }
                    }
                    .frame(width: 26, height: 26)
                    .accessibilityLabel(
                        "Paso \(numero)"
                        + (tienda.configuracion.pasoHecho(numero)
                           ? ", hecho" : numero == paso
                               ? ", actual" : ""))
                    if numero < 5 {
                        Rectangle()
                            .fill(tema.bordeTarjeta)
                            .frame(height: 2)
                    }
                }
            }
        }
    }

    private var tarjetaBienvenida: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Tus propios juegos de Switch, construidos para este dispositivo. Cinco pasos cortos: acceso a archivos, tus claves, tu firmware, tus juegos y sus actualizaciones.")
                .foregroundStyle(tema.texto2)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                botonCerrarReabierta
                Spacer()
                botonAmarillo("Configurar") { bienvenidaVista = true }
            }
            Text("Las claves, el firmware y las carpetas se quedan en este dispositivo.")
                .font(.caption)
                .foregroundStyle(tema.texto2)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(tema.bordeTarjeta))
    }

    // MARK: Tarjeta del paso

    private var tarjetaPaso: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(tituloPaso, systemImage: iconoPaso)
                .font(.title3.bold())
                .foregroundStyle(tema.texto)
            Text(textoPaso)
                .foregroundStyle(tema.texto2)
                .fixedSize(horizontal: false, vertical: true)
            if paso == 5 && !tienda.configuracion.carpetaElegida {
                // Sin carpeta no se puede terminar: se dice aquí,
                // no se salta al paso 4 sin explicación al tocar
                // Continuar.
                Text("Falta tu carpeta de juegos: sin ella no se puede "
                     + "terminar. Vuelve al paso 4 y elígela.")
                    .font(.subheadline.bold())
                    .foregroundStyle(tema.peligro)
            }
            if paso == 5 {
                Toggle(isOn: Binding(
                    get: { buscarKitsEfectivo },
                    set: { buscarKits = $0
                           buscarKitsTocado = true })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Buscar kits nuevos").bold()
                            .foregroundStyle(tema.texto)
                        Text("Una vez al día en Wi-Fi, desde peanuts-kits en GitHub")
                            .font(.caption)
                            .foregroundStyle(tema.texto2)
                    }
                }
                .tint(tema.acento)
                .onAppear {
                    if !buscarKitsTocado {
                        buscarKits = !FeedKits.respondido
                            || FeedKits.permitido
                    }
                }
                Text(buscarKitsEfectivo
                     ? "Cada kit viene firmado y la app lo comprueba antes de usarlo."
                     : "No se descarga nada. Puedes encenderlo luego en Ajustes, en App.")
                    .font(.caption)
                    .foregroundStyle(tema.texto2)
            }
            if let pastilla = pastillaPaso {
                Label(pastilla, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.bold())
                    .foregroundStyle(tema.hoja)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(tema.tinte, in: Capsule())
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tema.tarjeta, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(tema.bordeTarjeta))
    }

    private var tituloPaso: String {
        switch paso {
        case 1: return "Permitir el acceso a archivos"
        case 2: return "Añade tus claves"
        case 3: return "Añade tu firmware"
        case 4: return "¿Dónde están tus juegos?"
        default: return "¿Mantener tus juegos al día?"
        }
    }

    private var iconoPaso: String {
        switch paso {
        case 1: return "folder"
        case 2: return "key.fill"
        case 3: return "cpu"
        case 4: return "folder.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var textoPaso: String {
        switch paso {
        case 1:
            return "La app lee tus juegos y tu firmware donde los guardes. "
                 + "En iOS no hay acceso a todos los archivos: cada vez que elijas "
                 + "un archivo o una carpeta, iOS te lo pedirá en su selector y la "
                 + "app recordará esa elección."
        case 2:
            return "El prod.keys de tu propia consola. La app abre con él tus archivos "
                 + "NSP y XCI; nunca sale de este dispositivo."
        case 3:
            return "Los juegos toman de él sus fuentes y los Miis sus piezas. "
                 + "La misma versión que tus claves. Puede ser una carpeta o un .zip."
        case 4:
            return "La carpeta con archivos NSP, NSZ, XCI, XCZ, .nup o carpetas volcadas. "
                 + "Esta traducción guarda una carpeta de juegos (el original "
                 + "admite varias); mete ahí también actualizaciones y DLC."
        default:
            return "Los juegos nuevos y las correcciones llegan como kits de construcción "
                 + "pequeños, sin actualizar la app. La app pregunta antes de cambiar un juego."
        }
    }

    private var pastillaPaso: String? {
        let c = tienda.configuracion
        switch paso {
        case 1: return c.accesoConfirmado ? "Acceso a archivos permitido" : nil
        case 2: return c.nombreClaves.map { "Claves añadidas: \($0)" }
        case 3: return c.nombreFirmware.map { "Firmware añadido: \($0)" }
        case 4: return c.nombreCarpetaJuegos.map { "Carpeta elegida: \($0)" }
        default:
            // La pastilla es lo guardado, no el interruptor
            // sin guardar: si el jugador lo cambió y aún no
            // tocó Continuar, decir «Buscará/No buscará»
            // según el valor viejo mentía (r34).
            return FeedKits.respondido
                && buscarKitsEfectivo == FeedKits.permitido
                ? (FeedKits.permitido
                   ? "Buscará kits nuevos"
                   : "No buscará kits nuevos")
                : nil
        }
    }

    // MARK: Botones

    private var botones: some View {
        VStack(spacing: 12) {
            HStack {
                botonCerrarReabierta
                if paso > 1 {
                    Button("Atrás") { tienda.retrocederPaso() }
                        .foregroundStyle(tema.acento)
                        // Objetivo 44 pt (r90): texto plano
                        // fuera de Form, ~22 pt de alto.
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                Spacer()
                if (paso == 2 || paso == 3) && !tienda.configuracion.pasoHecho(paso) {
                    Button("Más tarde") { tienda.avanzarPaso() }
                        .foregroundStyle(tema.acento)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
            }
            // Dynamic Type enorme: «Elegir otro…» y
            // «Continuar» en columna a la derecha; en fila
            // se aplastaban y Continuar se cortaba justo
            // en el primer arranque.
            if tamanoTexto.isAccessibilitySize {
                VStack(alignment: .trailing, spacing: 10) {
                    botonPrincipal
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                HStack {
                    Spacer()
                    botonPrincipal
                }
            }
        }
    }

    @ViewBuilder
    private var botonPrincipal: some View {
        switch paso {
        case 1:
            botonAmarillo("Continuar") { tienda.confirmarAccesoArchivos() }
        case 2:
            botonAmarillo(tienda.configuracion.clavesImportadas
                          ? "Elegir otro prod.keys" : "Elegir prod.keys",
                          icono: "key.fill") { abrir(.claves) }
            if tienda.configuracion.clavesImportadas {
                botonAmarillo("Continuar") { tienda.avanzarPaso() }
            }
        case 3:
            botonAmarillo(tienda.configuracion.firmwareImportado
                          ? "Elegir otro" : "Elegir firmware") { abrir(.firmware) }
            if tienda.configuracion.firmwareImportado {
                botonAmarillo("Continuar") { tienda.avanzarPaso() }
            }
        case 4:
            botonAmarillo(tienda.configuracion.carpetaElegida
                          ? "Usar otra carpeta" : "Añadir una carpeta",
                          icono: "folder") { abrir(.carpetaJuegos) }
            if tienda.configuracion.carpetaElegida {
                botonAmarillo("Continuar") { tienda.avanzarPaso() }
            }
        default:
            botonAmarillo("Continuar") {
                // La respuesta se guarda solo si el setup
                // termina: sin carpeta, Continuar vuelve al
                // paso 4 y guardar el sí aquí encendía la
                // búsqueda diaria (y su descarga) con el
                // asistente aún sin terminar, contra el
                // «se guarda con Continuar» de este paso.
                if tienda.configuracion.carpetaElegida {
                    // Sin tocar el interruptor manda
                    // lo guardado ahora, no el espejo
                    // de cuando nació la vista.
                    FeedKits.permitir(buscarKitsEfectivo)
                }
                tienda.completarConfiguracion()
            }
        }
    }

    /// Salida del asistente reabierto a mano (r94):
    /// reabrirlo desde Importar/Ajustes ponía
    /// completada=false y paso 1, y no había forma de
    /// volver atrás sin recorrer los 5 pasos —si la
    /// app moría en medio, el próximo arranque
    /// volvía al asistente como si nunca se hubiera
    /// terminado—. Lo ya elegido en esta reapertura
    /// queda registrado al elegirlo, así que cerrar
    /// solo devuelve a la app; el paso 5 sin tocar
    /// Continuar no guarda su interruptor, como
    /// antes. En el primer arranque no sale: ahí
    /// terminar sí exige la carpeta.
    @ViewBuilder private var botonCerrarReabierta: some View {
        if tienda.configuracion.reabiertaManual {
            Button("Cerrar") {
                tienda.configuracion.completada = true
                tienda.configuracion.reabiertaManual = false
            }
            .foregroundStyle(tema.acento)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(
                "Cerrar la configuración inicial")
        }
    }

    private func abrir(_ nuevo: Selector) {
        destino = nuevo
        selector = nuevo
    }

    private func botonAmarillo(_ titulo: String, icono: String? = nil,
                               accion: @escaping () -> Void) -> some View {
        Button(action: accion) {
            HStack(spacing: 6) {
                if let icono { Image(systemName: icono) }
                Text(titulo).bold()
            }
            .foregroundStyle(tema.sobrePrimario)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(tema.primario, in: Capsule())
        }
    }
}
