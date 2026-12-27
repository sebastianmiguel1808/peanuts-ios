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
    @Published private(set) var enCola = 0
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
    /// URLs con acceso de seguridad abierto mientras un build lee
    /// el dump/claves/firmware del jugador; se cierran al terminar.
    fileprivate var accesosAbiertos: [URL] = []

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
        guard necesarios > 0 else { return }
        var buffer = [CChar](repeating: 0, count: necesarios + 1)
        _ = funcion(&buffer, buffer.count)
        let json = String(cString: buffer)
        guard let datos = json.data(using: .utf8),
              let objeto = try? JSONSerialization.jsonObject(with: datos),
              let diccionario = objeto as? [String: Any] else { return }
        estado = Estado(rawValue: diccionario["estado"] as? String ?? "") ?? .error
        etapaTexto = diccionario["etapa_texto"] as? String ?? ""
        porcentaje = diccionario["porcentaje"] as? Int ?? 0
        detalle = diccionario["detalle"] as? String ?? ""
        enCola = diccionario["en_cola"] as? Int ?? 0
        capacidades = UInt32(diccionario["capacidades"] as? Int ?? 0)
        if let nombre = diccionario["nombre"] as? String, !nombre.isEmpty {
            nombreJuego = nombre
        }
        if let lista = diccionario["etapas"] as? [[String: Any]], !lista.isEmpty {
            etapas = lista.map {
                Etapa(clave: $0["clave"] as? String ?? "",
                      texto: $0["texto"] as? String ?? "",
                      estado: $0["estado"] as? String ?? "pendiente")
            }
        }
        if !enMarcha && !esperandoPermiso {
            sondeo?.cancel()
            sondeo = nil
            cerrarAccesos()
        }
    }

    private func arrancarSondeo() {
        refrescar()
        guard sondeo == nil else { return }
        sondeo = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                self.refrescar()
                if !self.enMarcha && !self.esperandoPermiso { return }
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
        guard let base = juego.archivoBase else {
            return "Este juego no tiene archivo base encontrado en tu carpeta."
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
        accesosAbiertos = [carpeta, claves, firmware].filter {
            $0.startAccessingSecurityScopedResource()
        }
        let motivo = construir(
            titleID: juego.catalogo.titleID,
            nombre: juego.catalogo.nombre,
            rutaJuego: carpeta.appendingPathComponent(base.rutaRelativa).path,
            rutaClaves: claves.path,
            rutaFirmware: firmware.path,
            directorioPack: pack.path,
            directorioTrabajo: trabajo.path,
            permisoKit: .sinPermiso,
            rutaKitLocal: nil)
        if motivo != nil { cerrarAccesos() }
        return motivo
    }

    private func resolver(_ marca: Data?) -> URL? {
        guard let marca else { return nil }
        var caducado = false
        return try? URL(resolvingBookmarkData: marca,
                        options: [.withoutUI],
                        relativeTo: nil,
                        bookmarkDataIsStale: &caducado)
    }

    fileprivate func cerrarAccesos() {
        for url in accesosAbiertos {
            url.stopAccessingSecurityScopedResource()
        }
        accesosAbiertos = []
    }
}
