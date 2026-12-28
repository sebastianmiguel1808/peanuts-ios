import Darwin
import Foundation
import SwiftUI

/// Construcción de un juego en el propio iPhone (el «Build» del
/// original Android), en español y con sus pasos: importar ->
/// convertir el código -> encontrar los shaders -> hacer los shaders
/// para este iPhone -> terminar. Sin etapa de companion: en iOS es
/// un panel en el juego.
///
/// Habla con `engine/puente/ConstructorJuego.h` por `dlsym`, como
/// KitsPnk: la app compila y corre igual antes y después de que CI
/// enlace el constructor en PeanutsMotor. Si aún no está enlazado,
/// se dice tal cual; nunca se finge un build. Construir no necesita
/// JIT (es transformar datos); el JIT solo hace falta para jugar.
///
/// Reglas del original: un build a la vez con cola, nada se descarga
/// sin permiso (la tarjeta de permiso de kit para el build antes de
/// escribir nada), el kit queda fijado durante el build, cancelar
/// deja lo construido para reanudar, y las claves y el juego nunca
/// salen del iPhone.
@MainActor
final class ConstructorJuego: ObservableObject {
    /// El constructor de la app: un solo build a la vez con cola,
    /// como el original; la página del juego y el área Construir
    /// comparten este estado.
    static let compartido = ConstructorJuego()

    enum Estado: String, Sendable {
        case sinTrabajo = "sin_trabajo"
        case enCola = "en_cola"
        case enMarcha = "en_marcha"
        case esperandoPermisoKit = "esperando_permiso_kit"
        case listo
        case cancelado
        case error
        case noEnlazado = "no_enlazado"
    }

    struct Etapa: Identifiable, Sendable {
        let clave: String
        let texto: String
        let estado: String // listo | en_marcha | pendiente | error
        var id: String { clave }
    }

    /// Qué permitió el jugador para el kit (como el original).
    enum PermisoKit: Int32, Sendable {
        case sinPermiso = 0          // solo kit en caché o local
        case descargaPermitida = 1   // «Permitir descargar kits…»
        case kitLocal = 2            // «Usar un archivo de kit…»
    }

    @Published private(set) var estado: Estado = .sinTrabajo
    @Published private(set) var etapaTexto = ""
    @Published private(set) var porcentaje = 0
    @Published private(set) var detalle = ""
    @Published private(set) var nombreJuego = ""
    /// Title ID del trabajo actual o del último (del JSON del puente
    /// o del último encolado): para sincronizar la biblioteca.
    @Published private(set) var titleIDActual = ""
    @Published private(set) var enCola = 0
    /// Qué actualización/DLC entran en la construcción encolada, en
    /// español y veraz (lo fija construir(juego:tienda:) según los
    /// archivos encontrados): la tarjeta lo muestra tal cual.
    @Published private(set) var detalleEntradas = ""
    @Published private(set) var etapas: [Etapa] = ConstructorJuego.etapasOriginales
    /// Capacidades reales del binario (bits del puente C): 1
    /// importador, 2 traductor C#, 4 Python embebido, 8 backend
    /// completo. La UI promete solo lo que estos bits dicen.
    @Published private(set) var capacidades: UInt32 = 0

    static let etapasOriginales: [Etapa] = [
        Etapa(clave: "kit", texto: "Comprobando el kit de construcción", estado: "pendiente"),
        Etapa(clave: "importar", texto: "Importando el juego", estado: "pendiente"),
        Etapa(clave: "reescribir", texto: "Convirtiendo el código del juego", estado: "pendiente"),
        Etapa(clave: "encontrar", texto: "Encontrando los shaders", estado: "pendiente"),
        Etapa(clave: "shaders", texto: "Haciendo los shaders para este iPhone", estado: "pendiente"),
        Etapa(clave: "terminar", texto: "Terminando", estado: "pendiente"),
    ]

    var enlazado: Bool { Self.simbolo("pn_constructor_encolar") != nil }
    var backendCompleto: Bool { capacidades & 8 != 0 }
    var enMarcha: Bool { estado == .enMarcha || estado == .enCola }
    var esperandoPermiso: Bool { estado == .esperandoPermisoKit }

    private var sondeo: Task<Void, Never>?
    /// Refrescos seguidos sin un JSON válido del puente: si
    /// el puente se rompe a mitad, el sondeo no gira para
    /// siempre enseñando un estado viejo como si fuera vivo.
    private var fallosSeguidos = 0
    /// URLs con acceso de seguridad abierto por trabajo (title ID):
    /// en «Construir todo» cada juego encolado conserva los suyos
    /// hasta que SU build termina; antes un solo array se pisaba al
    /// encolar el siguiente y se cerraba todo al terminar el primero,
    /// dejando a los de la cola sin acceso a su dump/claves/firmware.
    fileprivate var accesosPorTrabajo: [String: [URL]] = [:]
    /// Title IDs encolados o en marcha en esta sesión: el mismo
    /// juego no entra dos veces en la cola.
    private var trabajosEnCola: Set<String> = []

    /// Motivo si ese juego ya está en cola/en marcha; nil si puede
    /// encolar (un trabajo anterior ya terminado se limpia aquí,
    /// cerrando sus accesos antes de que se abran los nuevos).
    func motivoSiYaEnCola(titleID: String, nombre: String) -> String? {
        guard trabajosEnCola.contains(titleID) else { return nil }
        refrescar()
        if trabajosEnCola.contains(titleID)
            && (enMarcha || esperandoPermiso || enCola > 0) {
            return "«\(nombre)» ya está en la cola de construcción."
        }
        trabajosEnCola.remove(titleID)
        cerrarAccesos(titleID: titleID)
        return nil
    }

    // MARK: - Acciones

    /// Encola la construcción. Las rutas son locales (dump, claves y
    /// firmware del jugador, ya con bookmark resuelto por quien
    /// llama); nada de esto sale del iPhone. Devuelve el motivo en
    /// español si no se pudo encolar, o nil si entró en la cola.
    func construir(titleID: String,
                   nombre: String,
                   rutaJuego: String,
                   rutaClaves: String?,
                   rutaFirmware: String?,
                   directorioPack: String,
                   directorioTrabajo: String,
                   permisoKit: PermisoKit,
                   rutaKitLocal: String?) -> String? {
        if let motivo = motivoSiYaEnCola(titleID: titleID, nombre: nombre) {
            return motivo
        }
        guard let encolar = Self.simbolo("pn_constructor_encolar") else {
            estado = .noEnlazado
            detalle = "El constructor aún no está enlazado en esta compilación, así que no se ha construido nada."
            return detalle
        }
        var error = [CChar](repeating: 0, count: 512)
        let resultado: Int32 = conCadenas(
            [titleID, nombre, rutaJuego, rutaClaves, rutaFirmware,
             directorioPack, directorioTrabajo, rutaKitLocal]
        ) { punteros in
            var peticion = PeticionC(
                titleID: punteros[0], nombre: punteros[1],
                rutaJuego: punteros[2], rutaClaves: punteros[3],
                rutaFirmware: punteros[4], directorioPack: punteros[5],
                directorioTrabajo: punteros[6],
                permisoKit: permisoKit.rawValue, rutaKitLocal: punteros[7])
            return withUnsafePointer(to: &peticion) { puntero in
                error.withUnsafeMutableBufferPointer { buffer in
                    encolar(UnsafeRawPointer(puntero), buffer.baseAddress, buffer.count)
                }
            }
        }
        if resultado < 0 {
            let motivo = String(cString: error)
            detalle = motivo.isEmpty ? "No se pudo encolar la construcción." : motivo
            return detalle
        }
        trabajosEnCola.insert(titleID)
        titleIDActual = titleID
        nombreJuego = nombre
        arrancarSondeo()
        return nil
    }

    /// «Permitir descargar kits de construcción» (true) o no descargar
    /// nada y cancelar sin haber escrito nada (false), como la
    /// tarjeta del original.
    func responderPermisoKit(permitir: Bool) {
        Self.simboloResponder()?(permitir ? 1 : 0)
        refrescar()
    }

    /// Cancelar deja lo ya construido guardado para reanudar
    /// (reuse del original); no borra el pack a medias ni la caché.
    func cancelar() {
        Self.simboloCancelar()?()
        refrescar()
    }

    // MARK: - Estado

    func refrescar() {
        guard let funcion = Self.simboloEstado() else {
            if estado != .noEnlazado {
                estado = .sinTrabajo
                detalle = "El constructor aún no está enlazado en esta compilación."
            }
            return
        }
        let necesarios = funcion(nil, 0)
        // Un tamaño absurdo del puente no debe intentar
        // reservar gigabytes para un JSON de estado.
        guard necesarios > 0, necesarios <= 1 << 20 else {
            registrarFalloDeEstado()
            return
        }
        var buffer = [CChar](repeating: 0, count: necesarios + 1)
        _ = funcion(&buffer, buffer.count)
        let json = String(cString: buffer)
        guard let datos = json.data(using: .utf8),
              let objeto = try? JSONSerialization.jsonObject(with: datos),
              let diccionario = objeto as? [String: Any] else {
            registrarFalloDeEstado()
            return
        }
        fallosSeguidos = 0
        estado = Estado(rawValue: diccionario["estado"] as? String ?? "") ?? .error
        etapaTexto = diccionario["etapa_texto"] as? String ?? ""
        // NSNumber: un 45.5 del puente no debe leerse como 0.
        porcentaje = min(100, max(0,
            (diccionario["porcentaje"] as? NSNumber)?.intValue ?? 0))
        detalle = diccionario["detalle"] as? String ?? ""
        enCola = max(0,
            (diccionario["en_cola"] as? NSNumber)?.intValue ?? 0)
        // UInt32(negativo) crashea: un JSON dañado no debe
        // tumbar la app al refrescar el constructor.
        capacidades = UInt32(clamping:
            (diccionario["capacidades"] as? NSNumber)?.intValue ?? 0)
        if let nombre = diccionario["nombre"] as? String, !nombre.isEmpty {
            nombreJuego = nombre
        }
        if let titleID = diccionario["title_id"] as? String, !titleID.isEmpty {
            titleIDActual = titleID
        }
        if let lista = diccionario["etapas"] as? [[String: Any]], !lista.isEmpty {
            // Claves repetidas o vacías romperían la identidad
            // del ForEach: la primera gana, como en el original.
            var claves: Set<String> = []
            etapas = lista.compactMap { fila in
                let clave = fila["clave"] as? String ?? ""
                guard !clave.isEmpty, claves.insert(clave).inserted
                else { return nil }
                return Etapa(clave: clave,
                             texto: fila["texto"] as? String ?? "",
                             estado: fila["estado"] as? String
                                 ?? "pendiente")
            }
        }
        // La biblioteca refleja el trabajo actual (construyendo /
        // listo si el pack está / error) sin esperar a reescanear.
        if !titleIDActual.isEmpty {
            Tienda.compartida?.sincronizarEstadoConstructor(
                titleID: titleIDActual, estado: estado)
        }
        if !enMarcha && !esperandoPermiso {
            // Trabajo actual terminado: salen de la cola y se cierran
            // SOLO sus accesos; los de los juegos que esperan en la
            // cola siguen abiertos. Si queda cola, el sondeo sigue
            // hasta ver el siguiente trabajo en marcha.
            if !titleIDActual.isEmpty {
                trabajosEnCola.remove(titleIDActual)
                cerrarAccesos(titleID: titleIDActual)
            }
            if enCola == 0 {
                sondeo?.cancel()
                sondeo = nil
            }
        }
    }

    /// A los 40 fallos seguidos (~20 s de sondeo) se para de
    /// sondear y se declara: el trabajo puede seguir en el
    /// motor, pero esta pantalla ya no recibe su estado y no
    /// debe fingir el último porcentaje como vivo. No se
    /// marca error en la biblioteca ni se cierran accesos.
    private func registrarFalloDeEstado() {
        fallosSeguidos += 1
        guard fallosSeguidos >= 40 else { return }
        sondeo?.cancel()
        sondeo = nil
        detalle = "El constructor dejó de responder a la app: "
            + "el porcentaje de arriba puede estar viejo. "
            + "El trabajo puede seguir en el motor; reabre "
            + "esta pantalla para volver a comprobarlo."
    }

    private func arrancarSondeo() {
        refrescar()
        guard sondeo == nil else { return }
        sondeo = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.refrescar()
                if !self.enMarcha && !self.esperandoPermiso
                    && self.enCola == 0 { return }
            }
        }
    }

    // MARK: - Puente C por dlsym (mismo patrón que KitsPnk)

    /// Espejo exacto de `pn_constructor_peticion_t` (ConstructorJuego.h).
    private struct PeticionC {
        var titleID: UnsafePointer<CChar>?
        var nombre: UnsafePointer<CChar>?
        var rutaJuego: UnsafePointer<CChar>?
        var rutaClaves: UnsafePointer<CChar>?
        var rutaFirmware: UnsafePointer<CChar>?
        var directorioPack: UnsafePointer<CChar>?
        var directorioTrabajo: UnsafePointer<CChar>?
        var permisoKit: Int32
        var rutaKitLocal: UnsafePointer<CChar>?
    }

    // Puntero crudo: PeticionC es struct Swift y @convention(c) exige
    // tipos representables en ObjC (CI #104). El layout espeja
    // pn_constructor_peticion_t; C lo lee como tal.
    private typealias FnEncolar = @convention(c) (
        UnsafeRawPointer?, UnsafeMutablePointer<CChar>?, Int) -> Int32
    private typealias FnEstado = @convention(c) (
        UnsafeMutablePointer<CChar>?, Int) -> Int
    private typealias FnResponder = @convention(c) (Int32) -> Int32
    private typealias FnCancelar = @convention(c) () -> Int32

    private static func direccion(_ nombre: String) -> UnsafeMutableRawPointer? {
        guard let proceso = dlopen(nil, RTLD_NOW) else { return nil }
        return dlsym(proceso, nombre)
    }

    private static func simbolo(_ nombre: String) -> FnEncolar? {
        guard let direccion = direccion(nombre) else { return nil }
        return unsafeBitCast(direccion, to: FnEncolar.self)
    }

    private static func simboloEstado() -> FnEstado? {
        guard let direccion = direccion("pn_constructor_estado_json")
        else { return nil }
        return unsafeBitCast(direccion, to: FnEstado.self)
    }

    private static func simboloResponder() -> FnResponder? {
        guard let direccion = direccion("pn_constructor_responder_permiso_kit")
        else { return nil }
        return unsafeBitCast(direccion, to: FnResponder.self)
    }

    private static func simboloCancelar() -> FnCancelar? {
        guard let direccion = direccion("pn_constructor_cancelar")
        else { return nil }
        return unsafeBitCast(direccion, to: FnCancelar.self)
    }

    /// Presta los punteros C de varias cadenas opcionales a la vez,
    /// en el mismo orden, solo durante la llamada.
    private func conCadenas<T>(_ cadenas: [String?],
                               _ cuerpo: ([UnsafePointer<CChar>?]) -> T) -> T {
        func paso(_ indice: Int, _ acumulado: [UnsafePointer<CChar>?]) -> T {
            if indice == cadenas.count { return cuerpo(acumulado) }
            guard let cadena = cadenas[indice] else {
                return paso(indice + 1, acumulado + [nil])
            }
            return cadena.withCString { puntero in
                paso(indice + 1, acumulado + [puntero])
            }
        }
        return paso(0, [])
    }
}

/// Tarjeta de construcción como la página Builds del original: pasos
/// en orden con su estado, porcentaje, detalle, permiso de kit y
/// cancelar. Sin promesas: si el backend no está completo, lo dice.
struct VistaConstructorJuego: View {
    @ObservedObject var constructor: ConstructorJuego
    /// «Usar un archivo de kit…»: lo presenta quien monta la vista
    /// (selector de archivos de iOS); aquí solo se ofrece.
    var usarArchivoDeKit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !constructor.nombreJuego.isEmpty {
                Text(constructor.nombreJuego)
                    .font(.headline)
            }
            ForEach(constructor.etapas) { etapa in
                HStack(spacing: 8) {
                    Image(systemName: simbolo(etapa.estado))
                    Text(etapa.texto)
                        .foregroundStyle(etapa.estado == "pendiente"
                                         ? .secondary : .primary)
                    Spacer()
                    if etapa.estado == "en_marcha" {
                        Text("\(constructor.porcentaje) %")
                            .monospacedDigit()
                    }
                }
            }
            if constructor.enMarcha {
                ProgressView(value: Double(constructor.porcentaje),
                             total: 100)
            }
            if !constructor.detalle.isEmpty {
                Text(constructor.detalle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !constructor.detalleEntradas.isEmpty {
                Text(constructor.detalleEntradas)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if constructor.enCola > 0 {
                Text("En cola: \(constructor.enCola)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if constructor.esperandoPermiso {
                Button("Permitir descargar kits de construcción") {
                    constructor.responderPermisoKit(permitir: true)
                }
                if let usarArchivoDeKit {
                    Button("Usar un archivo de kit…") { usarArchivoDeKit() }
                }
                Button("No descargar nada", role: .cancel) {
                    constructor.responderPermisoKit(permitir: false)
                }
            }
            if constructor.enMarcha || constructor.esperandoPermiso {
                Button("Cancelar la construcción", role: .destructive) {
                    constructor.cancelar()
                }
            }
            if constructor.estado == .listo {
                Label("Listo para jugar", systemImage: "checkmark.circle.fill")
            }
        }
        .onAppear { constructor.refrescar() }
    }

    private func simbolo(_ estado: String) -> String {
        switch estado {
        case "listo": return "checkmark.circle.fill"
        case "en_marcha": return "arrow.triangle.2.circlepath"
        case "error": return "exclamationmark.circle.fill"
        default: return "circle"
        }
    }
}

extension ConstructorJuego {
    /// Encola la construcción de un juego de la biblioteca con las
    /// rutas reales del jugador: su dump en la carpeta de juegos,
    /// sus prod.keys y su firmware (bookmarks de la configuración
    /// inicial). El acceso con alcance de seguridad queda abierto
    /// mientras el build corre (el hilo constructor lee esos
    /// archivos) y se cierra al llegar a un estado final. El pack vive en Documents/Peanuts/packs (visible en
    /// Archivos) y el trabajo en Application Support:
    /// nada sale del iPhone. Sin permiso de kit al encolar: si falta
    /// el kit, la tarjeta de permiso para el build antes de escribir
    /// nada, como el original.
    func construir(juego: JuegoBiblioteca, tienda: Tienda) -> String? {
        // Dedup antes de abrir accesos: si ya está en cola, no se
        // tocan los accesos del trabajo que ya espera.
        if let motivo = motivoSiYaEnCola(titleID: juego.catalogo.titleID,
                                         nombre: juego.catalogo.nombre) {
            return motivo
        }
        // Archivo principal: el base; si no hay, un .nup (trae
        // dentro base/actualización/DLC) o la actualización sola
        // (una actualización completa puede ser todo el juego,
        // como el volcado solo-actualización del original; si no
        // trae el juego entero, el importador lo dirá).
        guard let principal = juego.archivoBase
            ?? juego.archivos.first(where: { $0.tipo == .construido })
            ?? juego.archivoActualizacion else {
            return "Este juego no tiene archivo base, .nup ni actualización encontrados en tu carpeta."
        }
        guard let carpeta = resolver(tienda.configuracion.bookmarkCarpetaJuegos),
              let claves = resolver(tienda.configuracion.bookmarkClaves),
              let firmware = resolver(tienda.configuracion.bookmarkFirmware)
        else {
            return "Antes de construir hacen falta tu carpeta de juegos, tus claves (prod.keys) y tu firmware. Añádelos en Importar."
        }
        let soporte = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        guard let soporte else {
            return "iOS no dio carpeta de datos para guardar el pack."
        }
        let raiz = soporte.appendingPathComponent("peanuts", isDirectory: true)
        // El pack va a Documents/Peanuts/packs (visible en Archivos,
        // tanda 36/5b); el trabajo sigue en Application Support.
        RutasJuego.prepararCarpetasVisibles()
        guard let pack = RutasJuego.pack(titleID: juego.catalogo.titleID) else {
            return "iOS no dio la carpeta de documentos para guardar el pack."
        }
        let trabajo = raiz.appendingPathComponent(
            "trabajo/\(juego.catalogo.titleID)", isDirectory: true)
        for carpetaDestino in [pack, trabajo] {
            try? FileManager.default.createDirectory(
                at: carpetaDestino, withIntermediateDirectories: true)
        }
        // Espacio como el original (MIN_PACK_FREE 512 MiB): sin él
        // no se empieza, en vez de morir a mitad dejando el pack y
        // el trabajo a medias para el siguiente de la cola.
        if let libre = try? pack.resourceValues(
                forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage,
           libre < 512 * 1024 * 1024 {
            let mb = libre / (1024 * 1024)
            return "No hay espacio libre suficiente para construir: "
                + "quedan \(mb) MB y hacen falta más de 512 MB. "
                + "Libera espacio y vuelve a intentarlo."
        }
        // Accesos de ESTE trabajo, sin pisar los de otros encolados.
        cerrarAccesos(titleID: juego.catalogo.titleID)
        // Los tres accesos o ninguno: antes el que fallaba se
        // filtraba en silencio y el build moría luego sin motivo.
        var abiertos: [URL] = []
        for url in [carpeta, claves, firmware] {
            if url.startAccessingSecurityScopedResource() {
                abiertos.append(url)
            } else {
                for abierta in abiertos {
                    abierta.stopAccessingSecurityScopedResource()
                }
                return "iOS no dio acceso a tu carpeta de juegos, tus "
                    + "claves o tu firmware. Vuelve a elegirlos en Importar."
            }
        }
        accesosPorTrabajo[juego.catalogo.titleID] = abiertos
        // Actualización y DLC, como el original (BuildService
        // importa base + actualización + DLC en una pasada): el
        // backend C solo recibe el archivo principal, así que las
        // entradas encontradas quedan en trabajo/entradas.tsv y
        // pack_ios.py reimporta con todas antes de construir. Una
        // carpeta de volcado o un .nup ya los traen dentro y no
        // necesitan entradas sueltas.
        let formatosVolcado: Set<String> = ["NSP", "XCI", "NSZ", "XCZ"]
        let principalEsVolcado = formatosVolcado.contains(principal.formato)
        var entradas: [(tipo: String, archivo: ArchivoJuego)] = [
            (principal.tipo == .actualizacion ? "actualizacion" : "base",
             principal)
        ]
        if principalEsVolcado {
            for archivo in juego.archivos
            where archivo.rutaRelativa != principal.rutaRelativa
                && formatosVolcado.contains(archivo.formato)
                && (archivo.tipo == .actualizacion || archivo.tipo == .dlc) {
                entradas.append((
                    archivo.tipo == .actualizacion
                        ? "actualizacion" : "dlc", archivo))
            }
        }
        let textoEntradas = entradas.map {
            "\($0.tipo)\t\(carpeta.appendingPathComponent($0.archivo.rutaRelativa).path)"
        }.joined(separator: "\n") + "\n"
        do {
            try Data(textoEntradas.utf8).write(
                to: trabajo.appendingPathComponent("entradas.tsv"),
                options: .atomic)
        } catch {
            // Sin entradas.tsv el packer construiría solo el base
            // fingiendo que la actualización/DLC entraron.
            cerrarAccesos(titleID: juego.catalogo.titleID)
            return "No se pudo guardar la lista de archivos a construir "
                + "(actualización/DLC). Revisa el espacio libre y reintenta."
        }
        let nActualizaciones = entradas.filter {
            $0.tipo == "actualizacion" && $0.archivo.rutaRelativa != principal.rutaRelativa
        }.count
        let nDLC = entradas.filter { $0.tipo == "dlc" }.count
        if principal.tipo == .carpeta {
            detalleEntradas = "La actualización y los DLC que traiga "
                + "la carpeta de volcado entran en la construcción."
        } else if principal.tipo == .construido {
            detalleEntradas = "La actualización y los DLC que traiga "
                + "el .nup entran en la construcción."
        } else if juego.archivoBase == nil {
            detalleEntradas = "Sin juego base encontrado: se "
                + "construirá solo con la actualización"
                + (nDLC > 0 ? " y \(nDLC) DLC" : "")
                + "; si no trae el juego completo, la construcción lo dirá."
        } else if nActualizaciones == 0 && nDLC == 0 {
            detalleEntradas = "No se encontró actualización ni DLC "
                + "junto al juego: se construye solo el juego base."
        } else {
            var partes: [String] = []
            if nActualizaciones > 0 {
                partes.append(nActualizaciones == 1
                    ? "la actualización encontrada"
                    : "\(nActualizaciones) actualizaciones encontradas "
                        + "(se usa la más nueva)")
            }
            if nDLC > 0 {
                partes.append(nDLC == 1 ? "1 DLC encontrado"
                                        : "\(nDLC) DLC encontrados")
            }
            detalleEntradas = "Entrarán también "
                + partes.joined(separator: " y ") + "."
        }
        // Kit local ya registrado para este juego (importado a mano
        // o bajado del feed): se encola con él y no hace falta pedir
        // permiso de descarga. Sin kit local, sin permiso al
        // encolar: la tarjeta para el build antes de escribir nada.
        let kitLocal = Self.kitLocalRegistrado(
            titleID: juego.catalogo.titleID, tienda: tienda)
        let motivo = construir(
            titleID: juego.catalogo.titleID,
            nombre: juego.catalogo.nombre,
            rutaJuego: carpeta.appendingPathComponent(principal.rutaRelativa).path,
            rutaClaves: claves.path,
            rutaFirmware: firmware.path,
            directorioPack: pack.path,
            directorioTrabajo: trabajo.path,
            permisoKit: kitLocal == nil ? .sinPermiso : .kitLocal,
            rutaKitLocal: kitLocal)
        if motivo != nil {
            cerrarAccesos(titleID: juego.catalogo.titleID)
            detalleEntradas = ""
        }
        return motivo
    }

    /// Kit `.pnk` local registrado en ajustes para este title ID:
    /// primero por nombre de archivo (el feed los guarda como
    /// `<titleID>-<huella>.pnk`), y si no, preguntando al
    /// verificador de kits qué title_id declara cada uno. Solo
    /// rutas que existen hoy; un registro viejo con solo el nombre
    /// se resuelve contra Application Support/kits.
    private static func kitLocalRegistrado(titleID: String,
                                           tienda: Tienda) -> String? {
        let fm = FileManager.default
        var candidatos: [String] = []
        for registrada in tienda.ajustes.kitsImportados {
            if fm.fileExists(atPath: registrada) {
                candidatos.append(registrada)
            } else if !registrada.contains("/"),
                      let soporte = fm.urls(
                        for: .applicationSupportDirectory,
                        in: .userDomainMask).first {
                let enKits = soporte.appendingPathComponent(
                    "kits/\(registrada)").path
                if fm.fileExists(atPath: enKits) { candidatos.append(enKits) }
            }
        }
        candidatos = candidatos.filter {
            $0.lowercased().hasSuffix(".pnk")
        }
        let buscado = titleID.uppercased()
        // Manda el contenido verificado, no el nombre: un archivo
        // renombrado con el title ID de otro juego ya no se encola
        // como kit de este (antes ganaba por nombre y el build
        // moría en la etapa del kit). Por nombre solo si el
        // verificador no está enlazado y no puede decir qué es.
        var porNombre: String?
        for ruta in candidatos {
            if URL(fileURLWithPath: ruta).lastPathComponent
                .uppercased().contains(buscado), porNombre == nil {
                porNombre = ruta
            }
            let ficha = KitsPnk.verificarDetallado(ruta: ruta)
            if ficha.correcto, ficha.titleID.uppercased() == buscado {
                return ruta
            }
            if KitsPnk.verificar(ruta: ruta).noEnlazado {
                return porNombre
            }
        }
        return nil
    }

    private func resolver(_ marca: Data?) -> URL? {
        guard let marca else { return nil }
        var caducado = false
        return try? URL(resolvingBookmarkData: marca,
                        options: [.withoutUI],
                        relativeTo: nil,
                        bookmarkDataIsStale: &caducado)
    }

    fileprivate func cerrarAccesos(titleID: String) {
        for url in accesosPorTrabajo[titleID] ?? [] {
            url.stopAccessingSecurityScopedResource()
        }
        accesosPorTrabajo[titleID] = nil
    }
}
