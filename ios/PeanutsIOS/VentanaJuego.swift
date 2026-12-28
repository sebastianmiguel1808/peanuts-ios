import Darwin
import Metal
import SwiftUI
import UIKit

/// Ventana de juego desde SwiftUI (frente 1/5: arranque real del host).
///
/// No es un MTKView nuevo: el backend Metal presenta en la CAMetalLayer
/// que front_ios.m guarda en `g_layer` al crear su DmGameView dentro
/// de DmRootVC (layout 16:9/forma del juego, mando táctil, teclado
/// software, foco, thermal, Hz de pantalla: todo el front del
/// original). Una capa propia de SwiftUI nunca recibiría frames
/// (`front_metal_layer()` seguiría siendo NULL) y duplicaría ese
/// layout peor. Aquí se presenta ese controlador tal cual con
/// UIViewControllerRepresentable, tras preparar el arranque en
/// engine/puente/ArranqueHost.c (env, log, precarga e hilo host).
///
/// 120 Hz: CADisableMinimumFrameDurationOnPhone ya está en el
/// Info.plist; front_ios lee maximumFramesPerSecond de la pantalla
/// del juego (60 en Low Power Mode) y nvn_mtl.m pone el
/// preferredFrameRateRange del CAMetalDisplayLink (60–120 solo en
/// modo 120). Swift no crea su propio display link: dos ritmos
/// peleando por la misma capa es justo lo que el original evita.
///
/// Un juego por proceso, como Android (`:game` aparte) y nxnative
/// (una app por juego): al terminar o parar, el proceso termina con
/// la salida limpia del host. No hay «volver a la biblioteca» en el
/// mismo proceso y no se finge.

// MARK: - Rutas canónicas del juego construido en iOS

/// Dónde vive cada pieza en el contenedor. El constructor (frente 2)
/// deja el pack en `packs/<titleID>/` con main.patched.bin, pack.tsv,
/// profile.bin y shader_map.tsv; el RomFS no va en el pack (como en
/// Android): sale del .nup construido o de `romfs.txt` del pack si el
/// constructor escribió ahí la especificación DM_ROMFS exacta.
enum RutasJuego {
    /// Datos internos (trabajo, temp, logs, home): Application
    /// Support, no visibles en Archivos.
    static var base: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("peanuts", isDirectory: true)
    }

    /// Lo del jugador, visible en Archivos (decisión tanda 36):
    /// `Documents/Peanuts/` con `packs/` y `saves/`, una subcarpeta
    /// por title ID. `UIFileSharingEnabled` +
    /// `LSSupportsOpeningDocumentsInPlace` ya van en Info.plist; en
    /// LiveContainer es la carpeta de documentos de la app invitada.
    static var visible: URL? {
        FileManager.default.urls(for: .documentDirectory,
                                 in: .userDomainMask).first?
            .appendingPathComponent("Peanuts", isDirectory: true)
    }

    static func pack(titleID: String) -> URL? {
        visible?.appendingPathComponent("packs/\(titleID)", isDirectory: true)
    }

    static func saves(titleID: String) -> URL? {
        visible?.appendingPathComponent("saves/\(titleID)", isDirectory: true)
    }

    /// Partida viva de un usuario, con el esquema del motor
    /// (hle_account.c dm_account_save_dir): DM_SAVE es la base
    /// `saves/<titleID>` y cada usuario de DM_USERS guarda en el
    /// hermano `saves/<titleID>_user_<uid32hex>`. Sin usuario queda
    /// la base (la partida de siempre).
    static func saves(titleID: String, usuarioID: String?) -> URL? {
        guard let raiz = saves(titleID: titleID) else { return nil }
        guard let usuarioID else { return raiz }
        let uid = usuarioID.replacingOccurrences(of: "-", with: "")
            .lowercased()
        guard uid.count == 32, uid.allSatisfy({ $0.isHexDigit })
        else { return raiz }
        return URL(fileURLWithPath: raiz.path + "_user_" + uid,
                   isDirectory: true)
    }

    /// Crea la carpeta de partidas del usuario y migra por COPIA lo
    /// que hubiera en la carpeta antigua `saves/<titleID>/` (antes de
    /// separar por usuario), sin pisar nada que ya exista en destino
    /// y sin tocar el origen: si algo sale mal, la partida vieja
    /// sigue donde estaba. Las subcarpetas de los usuarios y
    /// `importadas/` no se copian. La de dispositivo común
    /// (`<DM_SAVE>_device`, hle_fs) se queda donde el motor
    /// la lee, sin copia por usuario.
    static func prepararSaves(titleID: String, usuarioID: String?,
                              otrosUsuarios: [String]) -> URL? {
        guard let destino = saves(titleID: titleID, usuarioID: usuarioID)
        else { return nil }
        let fm = FileManager.default
        // Migración una sola vez, con marca hermana al
        // completarla: si la carpeta del usuario ya existía
        // pero la copia quedó a medias (corte, disco lleno),
        // sin marca se reintenta lo que falte; con marca, una
        // partida borrada a propósito no resucita. Antes la
        // carpeta creada marcaba la migración como hecha
        // aunque cada copia hubiera fallado en silencio.
        let marca = URL(fileURLWithPath: destino.path + ".migracion-ok")
        let destinoExistia = fm.fileExists(atPath: destino.path)
        try? fm.createDirectory(at: destino, withIntermediateDirectories: true)
        guard let usuarioID, !usuarioID.isEmpty,
              let antigua = saves(titleID: titleID),
              antigua.path != destino.path,
              fm.fileExists(atPath: antigua.path) else { return destino }
        if destinoExistia, fm.fileExists(atPath: marca.path) {
            return destino
        }
        // Las subcarpetas de los usuarios y las importadas no
        // son la partida antigua: copiarlas metía partidas
        // ajenas dentro de la de este usuario.
        let noCopiar = Set(otrosUsuarios + ["importadas"])
        var completa = true
        if let hijos = try? fm.contentsOfDirectory(
            at: antigua, includingPropertiesForKeys: nil) {
            for hijo in hijos where !noCopiar.contains(hijo.lastPathComponent) {
                let copia = destino.appendingPathComponent(hijo.lastPathComponent)
                if fm.fileExists(atPath: copia.path) { continue }
                // Escenificado y renombrado: un corte no deja
                // un archivo a medias con nombre bueno.
                let parcial = destino.appendingPathComponent(
                    ".parcial-\(UUID().uuidString)")
                do {
                    try fm.copyItem(at: hijo, to: parcial)
                    try fm.moveItem(at: parcial, to: copia)
                } catch {
                    try? fm.removeItem(at: parcial)
                    completa = false
                }
            }
        } else {
            completa = false
        }
        // La de dispositivo es común (`<DM_SAVE>_device`): no
        // se copia una por usuario, que divergía de la que el
        // motor lee y de la que copia Partidas.
        if completa {
            try? Data().write(to: marca, options: .atomic)
        }
        return destino
    }

    /// Archivo del pack si existe y no está vacío (profile.bin,
    /// seed.bin, programs.bin, shader_map.tsv…); nil si falta, para
    /// no pasarle al host rutas que no existen.
    static func archivoEnPack(titleID: String, nombre: String) -> URL? {
        guard let pack = pack(titleID: titleID) else { return nil }
        let url = pack.appendingPathComponent(nombre)
        guard let valores = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let tamano = valores.fileSize, tamano > 0 else { return nil }
        return url
    }

    /// ¿Está construido de verdad? El pack en Documents con su
    /// pack.tsv y su main.patched.bin. profile.bin no se exige aquí
    /// (llega con el kit; si falta, ArranqueHost lo dirá al arrancar),
    /// y un .nup suelto en la carpeta de juegos ya no es la única
    /// señal de «listo»: el constructor deja el pack, no un .nup.
    static func packListo(titleID: String) -> Bool {
        archivoEnPack(titleID: titleID, nombre: "pack.tsv") != nil
            && archivoEnPack(titleID: titleID, nombre: "main.patched.bin") != nil
    }

    /// Crea `Documents/Peanuts/{packs,saves}` y migra lo que tandas
    /// anteriores dejaron en Application Support (`peanuts/packs`,
    /// `peanuts/saves`): se mueve cada title ID solo si el destino
    /// no existe; si ya existe, lo viejo se queda donde está y se
    /// devuelve el aviso, sin pisar nada del jugador.
    @discardableResult
    static func prepararCarpetasVisibles() -> [String] {
        var avisos: [String] = []
        guard let visible else {
            return ["iOS no dio la carpeta de documentos de la app."]
        }
        let fm = FileManager.default
        for nombre in ["packs", "saves", "importadas"] {
            let destino = visible.appendingPathComponent(nombre, isDirectory: true)
            try? fm.createDirectory(at: destino, withIntermediateDirectories: true)
            guard let base else { continue }
            let origen = base.appendingPathComponent(nombre, isDirectory: true)
            guard let hijos = try? fm.contentsOfDirectory(
                at: origen, includingPropertiesForKeys: nil) else { continue }
            for hijo in hijos {
                let destinoHijo = destino.appendingPathComponent(
                    hijo.lastPathComponent, isDirectory: true)
                if fm.fileExists(atPath: destinoHijo.path) {
                    avisos.append(
                        "En Archivos ya había \(nombre)/\(hijo.lastPathComponent); "
                        + "la copia anterior se quedó en los datos internos sin tocar.")
                } else {
                    do { try fm.moveItem(at: hijo, to: destinoHijo) }
                    catch {
                        avisos.append(
                            "No se pudo mover \(nombre)/\(hijo.lastPathComponent) "
                            + "a Archivos: \(motivoErrorArchivo(error))")
                    }
                }
            }
        }
        let leeme = visible.appendingPathComponent("LEEME.txt")
        if !fm.fileExists(atPath: leeme.path) {
            let texto = """
            Peanuts Native — tus archivos

            packs/<title ID>/   el juego construido (pack). Puedes copiarlo
                                fuera o traer uno de otro sitio; no borres
                                archivos de dentro si quieres seguir jugando.
            saves/<title ID>/   tus partidas de ese juego (cada usuario
                                en saves/<title ID>_user_<uid>/).
            importadas/         copias e importadas desde la app.

            Todo esto es tuyo y vive en la carpeta de documentos de la app,
            visible en Archivos. Nada sale del iPhone.
            """
            try? Data(texto.utf8).write(to: leeme, options: .atomic)
        }
        return avisos
    }

    /// Especificación DM_ROMFS, en orden: la fila `romfs` de
    /// `pack.tsv` (lo que el constructor dejó escrito, resuelta
    /// contra el pack, el trabajo/importado o la ruta guardada);
    /// `romfs.txt` del pack; el .nup construido de la carpeta de
    /// juegos como `<ruta>.nup:base/romfs` (Nup.spec del original);
    /// la carpeta volcada del juego (`romfs/` dentro); y la carpeta
    /// `romfs/` del pack o del trabajo importado. nil = no hay
    /// RomFS que montar.
    static func romfs(juego: JuegoBiblioteca, carpetaJuegos: URL?) -> String? {
        let titleID = juego.catalogo.titleID
        guard let pack = pack(titleID: titleID) else { return nil }
        if let fila = filaPackTSV(pack: pack, clave: "romfs"),
           let spec = resolverSpec(fila, pack: pack, titleID: titleID,
                                   carpetaJuegos: carpetaJuegos,
                                   juego: juego) {
            return spec
        }
        if let texto = try? String(
               contentsOf: pack.appendingPathComponent("romfs.txt"),
               encoding: .utf8),
           let spec = resolverSpec(texto, pack: pack, titleID: titleID,
                                   carpetaJuegos: carpetaJuegos,
                                   juego: juego) {
            return spec
        }
        // Directo NSP/XCI ya importado: su nsp-direct.tsv dice qué
        // archivo es el base y cuál la actualización; el host lee
        // «nsp:<base>|<actualización>» (Pack.romfsPath del original).
        if let manifiesto = manifiestoDirecto(titleID: titleID),
           let spec = specDesdeManifiesto(manifiesto, juego: juego,
                                          carpetaJuegos: carpetaJuegos) {
            return spec
        }
        if let carpetaJuegos,
           let construido = juego.archivos.first(where: { $0.tipo == .construido }) {
            let ruta = carpetaJuegos
                .appendingPathComponent(construido.rutaRelativa).path
            if FileManager.default.fileExists(atPath: ruta) {
                if ruta.lowercased().hasSuffix(".nup") {
                    // La versión del pack manda: construido con la
                    // actualización, su RomFS es update/<versión>,
                    // no el del base (Pack.romfsSelector).
                    let version = filaPackTSV(pack: pack, clave: "version")
                        .flatMap { Int($0) } ?? 0
                    return ruta + (version > 0
                        ? ":update/\(version)/romfs" : ":base/romfs")
                }
                return ruta
            }
        }
        if let carpetaJuegos,
           let volcada = juego.archivos.first(where: { $0.tipo == .carpeta }) {
            let carpeta = carpetaJuegos
                .appendingPathComponent(volcada.rutaRelativa)
                .appendingPathComponent("romfs", isDirectory: true)
            if FileManager.default.fileExists(atPath: carpeta.path) {
                return carpeta.path
            }
        }
        var candidatas = [pack.appendingPathComponent("romfs", isDirectory: true)]
        if let base {
            let trabajo = base.appendingPathComponent(
                "trabajo/\(titleID)", isDirectory: true)
            candidatas.append(trabajo.appendingPathComponent(
                "importado/romfs", isDirectory: true))
            candidatas.append(trabajo.appendingPathComponent(
                "romfs", isDirectory: true))
        }
        for carpeta in candidatas
        where FileManager.default.fileExists(atPath: carpeta.path) {
            return carpeta.path
        }
        return nil
    }

    /// Fila `clave<TAB>valor` de pack.tsv (también `clave=valor` por
    /// si un pack traído de fuera lo escribe así).
    private static func filaPackTSV(pack: URL, clave: String) -> String? {
        filasPackTSV(pack: pack, clave: clave).first
    }

    /// Todas las filas de una clave (las `aoc` son una por DLC:
    /// `aoc<TAB><índice><TAB><ruta>`, el valor lleva su tabulador).
    private static func filasPackTSV(pack: URL, clave: String) -> [String] {
        guard let texto = try? String(
            contentsOf: pack.appendingPathComponent("pack.tsv"),
            encoding: .utf8) else { return [] }
        var valores: [String] = []
        for linea in texto.split(separator: "\n") {
            let limpia = linea.trimmingCharacters(
                in: CharacterSet(charactersIn: "\r"))
            let campos = limpia.split(separator: "\t", maxSplits: 1)
            if campos.count == 2,
               campos[0].trimmingCharacters(in: .whitespaces).lowercased() == clave {
                let valor = campos[1].trimmingCharacters(in: .whitespaces)
                if !valor.isEmpty { valores.append(valor) }
            } else if limpia.lowercased().hasPrefix(clave + "=") {
                let valor = String(limpia.dropFirst(clave.count + 1))
                    .trimmingCharacters(in: .whitespaces)
                if !valor.isEmpty { valores.append(valor) }
            }
        }
        return valores
    }

    /// Resuelve una especificación guardada (fila romfs o romfs.txt)
    /// a algo que el host monte hoy: `nsp:<base>[|<actualización>]`
    /// con cada archivo rebasado si el contenedor cambió;
    /// `<directo>/nsp-direct.tsv:romfs` (la forma que pack_ios
    /// guarda de un build directo) traducida a esa `nsp:` leyendo el
    /// manifiesto, como Pack.romfsPath del original;
    /// `<ruta>.nup:base/romfs` y hermanas con la ruta rebasada;
    /// ruta absoluta si existe; ruta relativa contra el pack, el
    /// trabajo, trabajo/importado, la carpeta de juegos y la
    /// carpeta de volcado del juego. nil si nada de eso existe,
    /// para que el siguiente candidato de `romfs` pueda ganar.
    private static func resolverSpec(_ valor: String, pack: URL,
                                     titleID: String,
                                     carpetaJuegos: URL?,
                                     juego: JuegoBiblioteca?) -> String? {
        let spec = valor.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spec.isEmpty else { return nil }
        let minusculas = spec.lowercased()
        if minusculas.hasPrefix("nsp:") {
            // Cada archivo se rebasa por su nombre contra lo
            // escaneado; el que no aparezca queda tal cual y la
            // validación de preparar lo nombra en español.
            let partes = spec.dropFirst(4).split(separator: "|")
                .map(String.init)
            let resueltas = partes.map {
                rebasarVolcado($0, juego: juego,
                               carpetaJuegos: carpetaJuegos) ?? $0
            }
            return "nsp:" + resueltas.joined(separator: "|")
        }
        if minusculas.hasPrefix("nup:") || minusculas.hasPrefix("xci:") {
            return spec
        }
        if let rango = spec.range(of: "nsp-direct.tsv:romfs",
                                  options: .caseInsensitive) {
            let rutaManifiesto = String(spec[..<rango.upperBound])
                .replacingOccurrences(of: ":romfs", with: "")
            let manifiesto = leerManifiestoDirecto(
                    ruta: resolverRuta(rutaManifiesto, pack: pack,
                                       titleID: titleID,
                                       carpetaJuegos: carpetaJuegos,
                                       juego: juego) ?? rutaManifiesto)
                ?? manifiestoDirecto(titleID: titleID)
            guard let manifiesto else { return nil }
            return specDesdeManifiesto(manifiesto, juego: juego,
                                       carpetaJuegos: carpetaJuegos)
        }
        // «<ruta>:base/romfs» y hermanas: se resuelve la ruta y se
        // conserva el sufijo de montaje.
        for marca in [":base/", ":update/", ":addon/", ":aoc/"] {
            if let rango = spec.range(of: marca, options: .caseInsensitive) {
                let ruta = String(spec[..<rango.lowerBound])
                let sufijo = String(spec[rango.lowerBound...])
                if let resuelta = resolverRuta(ruta, pack: pack,
                                               titleID: titleID,
                                               carpetaJuegos: carpetaJuegos,
                                               juego: juego) {
                    return resuelta + sufijo
                }
                return nil
            }
        }
        guard let ruta = resolverRuta(spec, pack: pack, titleID: titleID,
                                      carpetaJuegos: carpetaJuegos,
                                      juego: juego)
        else { return nil }
        return ruta.lowercased().hasSuffix(".nup") ? ruta + ":base/romfs" : ruta
    }

    /// Ruta hoy de un archivo de volcado guardado (base,
    /// actualización o DLC de un manifiesto directo): tal cual si
    /// existe; si el contenedor cambió, por su nombre contra los
    /// archivos escaneados del juego y la carpeta de juegos.
    private static func rebasarVolcado(_ ruta: String,
                                       juego: JuegoBiblioteca?,
                                       carpetaJuegos: URL?) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: ruta) { return ruta }
        let nombre = URL(fileURLWithPath: ruta).lastPathComponent
        if let carpetaJuegos, let juego {
            for archivo in juego.archivos where archivo.nombre == nombre {
                let candidata = carpetaJuegos
                    .appendingPathComponent(archivo.rutaRelativa)
                if fm.fileExists(atPath: candidata.path) {
                    return candidata.path
                }
            }
            let suelta = carpetaJuegos.appendingPathComponent(nombre)
            if fm.fileExists(atPath: suelta.path) { return suelta.path }
        }
        return nil
    }

    private static func resolverRuta(_ ruta: String, pack: URL,
                                     titleID: String,
                                     carpetaJuegos: URL?,
                                     juego: JuegoBiblioteca? = nil) -> String? {
        let fm = FileManager.default
        if fm.fileExists(atPath: ruta) { return ruta }
        var candidatas: [URL] = []
        if ruta.hasPrefix("/") {
            // Ruta guardada de otro contenedor (LiveContainer cambia
            // el UUID): se rebasa por el tramo conocido que traiga.
            for marca in ["/packs/\(titleID)/", "/trabajo/\(titleID)/"] {
                if let rango = ruta.range(of: marca) {
                    let resto = String(ruta[rango.upperBound...])
                    candidatas.append(pack.appendingPathComponent(resto))
                    if let base {
                        candidatas.append(base.appendingPathComponent(
                            "trabajo/\(titleID)/\(resto)"))
                        candidatas.append(base.appendingPathComponent(
                            "trabajo/\(titleID)/importado/\(resto)"))
                    }
                }
            }
            let nombre = URL(fileURLWithPath: ruta).lastPathComponent
            candidatas.append(pack.appendingPathComponent(nombre))
            if let base {
                candidatas.append(base.appendingPathComponent(
                    "trabajo/\(titleID)/importado/\(nombre)"))
                candidatas.append(base.appendingPathComponent(
                    "trabajo/\(titleID)/\(nombre)"))
            }
            if let carpetaJuegos {
                candidatas.append(carpetaJuegos.appendingPathComponent(nombre))
                if let juego {
                    for archivo in juego.archivos
                    where archivo.nombre == nombre {
                        candidatas.append(carpetaJuegos
                            .appendingPathComponent(archivo.rutaRelativa))
                    }
                }
            }
        } else {
            candidatas.append(pack.appendingPathComponent(ruta))
            if let base {
                candidatas.append(base.appendingPathComponent(
                    "trabajo/\(titleID)/\(ruta)"))
                candidatas.append(base.appendingPathComponent(
                    "trabajo/\(titleID)/importado/\(ruta)"))
                candidatas.append(base.appendingPathComponent(ruta))
            }
            if let carpetaJuegos {
                candidatas.append(carpetaJuegos.appendingPathComponent(ruta))
                // Las filas de un volcado en carpeta son relativas
                // a ESA carpeta (updates/<v>/romfs, dlc/<id>/0/romfs),
                // no a la raíz de la carpeta de juegos.
                if let juego {
                    for archivo in juego.archivos {
                        candidatas.append(carpetaJuegos
                            .appendingPathComponent(archivo.rutaRelativa)
                            .appendingPathComponent(ruta))
                    }
                }
            }
            // Relativa guardada con su prefijo de carpeta incluido.
            for prefijo in ["packs/\(titleID)/", "trabajo/\(titleID)/",
                            "importado/"] where ruta.hasPrefix(prefijo) {
                let resto = String(ruta.dropFirst(prefijo.count))
                candidatas.append(pack.appendingPathComponent(resto))
                if let base {
                    candidatas.append(base.appendingPathComponent(
                        "trabajo/\(titleID)/importado/\(resto)"))
                    candidatas.append(base.appendingPathComponent(
                        "trabajo/\(titleID)/\(resto)"))
                }
            }
        }
        for candidata in candidatas where fm.fileExists(atPath: candidata.path) {
            return candidata.path
        }
        return nil
    }

    // MARK: - Directo NSP/XCI y DLC (AOC)

    /// Manifiesto de una importación directa (`nsp-direct.tsv` de
    /// nximport_extract_exefs): qué archivo es el base, cuál la
    /// actualización y qué archivo trae cada DLC por su índice.
    struct ManifiestoDirecto {
        var base: String?
        var actualizacion: String?
        var aoc: [Int: String] = [:]
    }

    private static func leerManifiestoDirecto(ruta: String)
        -> ManifiestoDirecto? {
        guard let texto = try? String(contentsOfFile: ruta,
                                      encoding: .utf8)
        else { return nil }
        var manifiesto = ManifiestoDirecto()
        var formatoOK = false
        for linea in texto.split(separator: "\n") {
            let campos = linea.split(separator: "\t",
                                     omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(
                    in: CharacterSet(charactersIn: "\r")) }
            guard campos.count >= 2 else { continue }
            switch campos[0] {
            case "format": formatoOK = campos[1] == "1"
            case "base": manifiesto.base = campos[1]
            case "update": manifiesto.actualizacion = campos[1]
            case "aoc":
                if campos.count >= 4, let indice = Int(campos[1]) {
                    manifiesto.aoc[indice] = campos[3]
                }
            default: break
            }
        }
        return formatoOK && manifiesto.base != nil ? manifiesto : nil
    }

    /// El manifiesto directo de este juego en el trabajo de
    /// construcción: el más reciente de la importación completa
    /// (con actualización/DLC) y la solo-base del backend, para
    /// que una importación vieja no resucite partes ya quitadas.
    private static func manifiestoDirecto(titleID: String)
        -> ManifiestoDirecto? {
        guard let base else { return nil }
        let trabajo = base.appendingPathComponent(
            "trabajo/\(titleID)", isDirectory: true)
        let candidatas = [
            trabajo.appendingPathComponent(
                "importado/\(titleID)-completo/nsp-direct.tsv"),
            trabajo.appendingPathComponent(
                "importado/\(titleID)/nsp-direct.tsv"),
            trabajo.appendingPathComponent("nsp-direct.tsv"),
        ].sorted {
            let fecha = { (url: URL) in
                (try? url.resourceValues(
                    forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
            }
            return fecha($0) > fecha($1)
        }
        for candidata in candidatas {
            if let manifiesto = leerManifiestoDirecto(ruta: candidata.path) {
                return manifiesto
            }
        }
        return nil
    }

    /// `nsp:<base>[|<actualización>]` de un manifiesto, con las
    /// rutas rebasadas a hoy (la que no aparezca queda tal cual
    /// para que la validación la nombre).
    private static func specDesdeManifiesto(
        _ manifiesto: ManifiestoDirecto, juego: JuegoBiblioteca?,
        carpetaJuegos: URL?) -> String? {
        guard let baseRuta = manifiesto.base else { return nil }
        var spec = "nsp:" + (rebasarVolcado(baseRuta, juego: juego,
                                            carpetaJuegos: carpetaJuegos)
                             ?? baseRuta)
        if let actualizacion = manifiesto.actualizacion,
           actualizacion != baseRuta {
            spec += "|" + (rebasarVolcado(actualizacion, juego: juego,
                                          carpetaJuegos: carpetaJuegos)
                           ?? actualizacion)
        }
        return spec
    }

    struct ResultadoAOC {
        var directorio: URL?
        var montados: [Int] = []
        var saltados: [String] = []
        /// Algún DLC se lee de su NSP/XCI cifrado: el host necesita
        /// prod.keys (DM_NX_KEYS) para montarlo.
        var necesitaClaves = false
    }

    /// Monta los DLC del pack en DM_AOC_DIR como Pack.aocLinks +
    /// GameActivity.aocLinks del original: enlaces simbólicos
    /// `<índice>` → carpeta RomFS del volcado, `<índice>.nup` →
    /// el .nup que trae el addon, `<índice>.nsp` → el NSP del DLC
    /// (directo), que es lo que hle_fs.c aoc_dir busca y de donde
    /// el motor saca la lista de DLC que tienes. Las filas salen
    /// de aoc.txt del pack (lo que este build importó) o, en packs
    /// anteriores, de las filas aoc de pack.tsv. Un DLC que ya no
    /// está se salta y se dice; el juego arranca sin él, como en
    /// el original. Los enlaces de arranques anteriores se quitan
    /// antes, para que un DLC retirado no siga montado.
    static func montarAOC(juego: JuegoBiblioteca,
                          carpetaJuegos: URL?) -> ResultadoAOC {
        var resultado = ResultadoAOC()
        let titleID = juego.catalogo.titleID
        guard let base, let pack = pack(titleID: titleID) else {
            return resultado
        }
        let directorio = base.appendingPathComponent(
            "aoc/\(titleID)", isDirectory: true)
        resultado.directorio = directorio
        let fm = FileManager.default
        try? fm.createDirectory(at: directorio,
                                withIntermediateDirectories: true)
        // Enlaces/archivos de arranques anteriores fuera; una
        // carpeta real `<índice>` se respeta (es una forma válida
        // de montar y puede ser del jugador).
        var carpetasReales: Set<String> = []
        if let hijos = try? fm.contentsOfDirectory(
            at: directorio, includingPropertiesForKeys: nil) {
            for hijo in hijos {
                let nombre = hijo.lastPathComponent
                let esEnlace = (try? fm.destinationOfSymbolicLink(
                    atPath: hijo.path)) != nil
                var esCarpeta: ObjCBool = false
                _ = fm.fileExists(atPath: hijo.path,
                                  isDirectory: &esCarpeta)
                if !esEnlace && esCarpeta.boolValue {
                    carpetasReales.insert(nombre)
                } else {
                    try? fm.removeItem(at: hijo)
                }
            }
        }
        // Filas «índice \t especificación» de este build.
        var filas: [(indice: Int, spec: String)] = []
        let aocTxt = pack.appendingPathComponent("aoc.txt")
        if fm.fileExists(atPath: aocTxt.path) {
            let texto = (try? String(contentsOf: aocTxt,
                                     encoding: .utf8)) ?? ""
            for linea in texto.split(separator: "\n") {
                let campos = linea.split(separator: "\t", maxSplits: 1)
                if campos.count == 2, let indice = Int(campos[0]) {
                    filas.append((indice, String(campos[1])
                        .trimmingCharacters(in: .whitespaces)))
                }
            }
        } else {
            for valor in filasPackTSV(pack: pack, clave: "aoc") {
                let campos = valor.split(separator: "\t", maxSplits: 1)
                if campos.count == 2, let indice = Int(campos[0]) {
                    filas.append((indice, String(campos[1])
                        .trimmingCharacters(in: .whitespaces)))
                }
            }
        }
        let manifiesto = manifiestoDirecto(titleID: titleID)
        for fila in filas.sorted(by: { $0.indice < $1.indice }) {
            let indice = fila.indice
            guard (1...2000).contains(indice) else { continue }
            if carpetasReales.contains(String(indice)) {
                resultado.montados.append(indice)
                continue
            }
            var nombreEnlace: String?
            var destino: String?
            let spec = fila.spec
            let minusculas = spec.lowercased()
            if minusculas.contains("nsp-direct.tsv:aoc/"),
               let archivo = manifiesto?.aoc[indice] {
                destino = rebasarVolcado(archivo, juego: juego,
                                         carpetaJuegos: carpetaJuegos)
                nombreEnlace = "\(indice).nsp"
            } else if minusculas.hasPrefix("nsp:"),
                      let rango = spec.range(of: "|aoc/", options: .caseInsensitive) {
                let archivo = String(spec[spec.index(spec.startIndex,
                                                      offsetBy: 4)
                                          ..<rango.lowerBound])
                destino = rebasarVolcado(archivo, juego: juego,
                                         carpetaJuegos: carpetaJuegos)
                nombreEnlace = "\(indice).nsp"
            } else if let rango = spec.range(of: ":addon/", options: .caseInsensitive) {
                let archivo = String(spec[..<rango.lowerBound])
                destino = resolverRuta(archivo, pack: pack,
                                       titleID: titleID,
                                       carpetaJuegos: carpetaJuegos,
                                       juego: juego)
                nombreEnlace = destino?.lowercased().hasSuffix(".nsp")
                    == true ? "\(indice).nsp" : "\(indice).nup"
            } else if let resuelta = resolverRuta(
                        spec, pack: pack, titleID: titleID,
                        carpetaJuegos: carpetaJuegos, juego: juego) {
                destino = resuelta
                var esCarpeta: ObjCBool = false
                _ = fm.fileExists(atPath: resuelta,
                                  isDirectory: &esCarpeta)
                if esCarpeta.boolValue {
                    nombreEnlace = String(indice)
                } else {
                    let ext = URL(fileURLWithPath: resuelta)
                        .pathExtension.lowercased()
                    if ["nup", "nsp", "img"].contains(ext) {
                        nombreEnlace = "\(indice).\(ext)"
                    }
                }
            }
            guard let nombreEnlace, let destino,
                  fm.fileExists(atPath: destino) else {
                resultado.saltados.append(
                    "DLC \(indice): no se encontró \(spec); "
                    + "el juego arrancará sin él.")
                continue
            }
            let enlace = directorio.appendingPathComponent(nombreEnlace)
            do {
                try fm.createSymbolicLink(
                    at: enlace,
                    withDestinationURL: URL(fileURLWithPath: destino))
                resultado.montados.append(indice)
                if nombreEnlace.hasSuffix(".nsp") {
                    resultado.necesitaClaves = true
                }
            } catch {
                resultado.saltados.append(
                    "DLC \(indice): no se pudo enlazar "
                    + "(\(motivoErrorArchivo(error))); "
                    + "el juego arrancará sin él.")
            }
        }
        // Carpetas reales de índices que el pack no nombra: el
        // motor las contará como DLC que tienes; se dicen igual.
        for nombre in carpetasReales.sorted() {
            if let indice = Int(nombre),
               !resultado.montados.contains(indice) {
                resultado.montados.append(indice)
            }
        }
        resultado.montados.sort()
        return resultado
    }
}

// MARK: - Preparar el arranque

enum ArranqueJuego {
    struct Resultado {
        let correcto: Bool
        let mensaje: String
    }

    /// Prepara el host para este juego (env, log, precarga). Si
    /// devuelve correcto, hay que presentar VentanaJuegoView enseguida:
    /// la precarga ya carga módulos y el proceso queda comprometido
    /// con este juego. `carpetaJuegos` debe venir con acceso de
    /// seguridad ya abierto y no se cierra: el juego lee su .nup
    /// durante todo el proceso, como el fd que Android mantiene.
    /// Juego de este proceso (un juego por proceso): lo fija
    /// preparar y lo lee la ventana para poner el overlay y los
    /// menús sobre DmRootVC con los ajustes de ese juego.
    private(set) static var juegoEnMarchaID: String?
    /// DM_OVERLAY efectivo del env de arranque (la última línea
    /// gana, como en el original): false esconde la píldora
    /// aunque el ajuste «Overlay» la muestre.
    private(set) static var overlayPermitido = true

    static func preparar(juego: JuegoBiblioteca,
                         carpetaJuegos: URL?,
                         envTxt: String,
                         ajustesGlobales: AjustesApp? = nil,
                         lineasLocal: [String] = []) -> Resultado {
        let titleID = juego.catalogo.titleID
        RutasJuego.prepararCarpetasVisibles()
        guard let base = RutasJuego.base,
              let pack = RutasJuego.pack(titleID: titleID) else {
            return Resultado(correcto: false,
                             mensaje: "No se encontró la carpeta de la app "
                                 + "donde vive el juego construido.")
        }
        guard let romfs = RutasJuego.romfs(juego: juego,
                                           carpetaJuegos: carpetaJuegos) else {
            return Resultado(correcto: false,
                             mensaje: "«\(juego.catalogo.nombre)» está marcado "
                                 + "como construido pero no se encuentra su "
                                 + "RomFS (la fila romfs de pack.tsv, romfs.txt, "
                                 + "el .nup construido o la carpeta volcada). "
                                 + "Constrúyelo de nuevo.")
        }
        // Actualización directa: si el RomFS se lee de los NSP/XCI
        // (nsp:<base>|<actualización>), los dos archivos tienen que
        // estar hoy; si falta uno se dice cuál en vez de arrancar
        // con el RomFS del base contra el código de la actualización.
        if romfs.hasPrefix("nsp:") {
            for (posicion, archivo) in romfs.dropFirst(4)
                .split(separator: "|").enumerated() {
                if !FileManager.default.fileExists(atPath: String(archivo)) {
                    return Resultado(correcto: false,
                        mensaje: "Falta el archivo "
                            + (posicion == 0 ? "del juego base"
                                             : "de la actualización")
                            + " (\(URL(fileURLWithPath: String(archivo)).lastPathComponent)) "
                            + "en tu carpeta de juegos. Vuelve a "
                            + "escanearla o construye el juego de nuevo.")
                }
            }
        }
        // DLC: enlaces en DM_AOC_DIR como el original, antes de
        // preparar el host. Lo que no se pudo montar se dice en el
        // log y el juego arranca sin ese DLC.
        let aoc = RutasJuego.montarAOC(juego: juego,
                                       carpetaJuegos: carpetaJuegos)
        // Claves: leer el RomFS/DLC directo de los NSP/XCI cifrados
        // exige prod.keys en el host (DM_NX_KEYS); antes iba nil
        // siempre y el directo no podía descifrar nada al jugar.
        let clavesURL = resolverClaves()
        if (romfs.hasPrefix("nsp:") || aoc.necesitaClaves),
           clavesURL == nil {
            return Resultado(correcto: false,
                mensaje: "Este juego se lee directamente de tus "
                    + "archivos NSP/XCI (actualización y DLC "
                    + "incluidos) y hacen falta tus claves "
                    + "(prod.keys) para jugar. Añádelas en Importar.")
        }
        // Sonda JIT antes de comprometer el proceso: sin JIT el loader
        // no puede sellar el código guest y moriría sin mensaje.
        let sonda = PuenteMotor.sonda()
        guard sonda.jitEjecutable else {
            return Resultado(correcto: false,
                             mensaje: "El JIT no está activo en LiveContainer, "
                                 + "así que el juego no puede arrancar. "
                                 + sonda.texto)
        }

        let hz = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.maximumFramesPerSecond ?? 0

        // Cadena DM_* completa: primero los ajustes amables
        // traducidos (settingsEnv del original, ver
        // CatalogoInterruptores.lineasAjustes) y después el
        // envTxt del llamador (catálogo global+juego, entorno
        // extra, PN_AMIIBO), que gana si repite clave. Sin esto
        // el límite de fps, la escala, el modo consola y demás
        // ajustes de la página del juego nunca llegaban al motor.
        // Los globales vienen del llamador si los pasa; si no, del
        // estado guardado de la app (la Tienda lo escribe en cada
        // cambio, con 400 ms de pausa: un ajuste tocado en el
        // último instante puede no estar aún en el archivo, por
        // eso el parámetro es la vía exacta).
        let global = ajustesGlobales ?? ajustesGuardados() ?? AjustesApp()
        // Antes de las líneas del jugador (envTxt, que gana si
        // repite clave, como OwnEnv/LocalStart del original):
        // la base Mii si existe, el coop armado si lo hay y los
        // ajustes amables traducidos.
        var previas: [String] = []
        // Tarjeta SD del juego (ModRuntime.sdcardEnv del original:
        // DM_SDCARD=<carpeta del juego>/sdcard, las escrituras del
        // juego; los mods leen antes por DM_SDCARD_OVERLAY). Sin esta
        // línea el host caía a run/platform/sdcard relativo al cwd,
        // compartido por todos los juegos. Álbum igual que main.m de
        // nxnative (DM_ALBUM_DIR): sin él, la captura sin permiso de
        // Fotos no tenía dónde caer. Van antes del envTxt del jugador,
        // que gana si repite clave, como en el original.
        previas.append("DM_SDCARD="
            + base.appendingPathComponent("sdcard/\(titleID)").path)
        previas.append("DM_ALBUM_DIR="
            + base.appendingPathComponent("album").path)
        if let mii = MiiCharInfo.lineaEntorno() { previas.append(mii) }
        previas += lineasLocal
        previas += CatalogoInterruptores.lineasAjustes(
            juego: juego.ajustes, global: global, hzPantalla: hz)
        // Usuario de este juego (el fijado por juego, si no el activo,
        // si no el primero) y partidas separadas por usuario:
        // DM_SAVE=saves/<titleID> vía directorio_guardado
        // (ArranqueHost protege DM_SAVE en env_txt: lo pone el
        // launcher) y DM_USER/DM_USERS al final del env, que el
        // puente sí admite por env_txt y así ganan a cualquier
        // interruptor guardado. La superficie sale de la Tienda viva
        // si está accesible; si no, del estado guardado.
        let superficie = Tienda.compartida?.superficie
            ?? superficieGuardada() ?? EstadoSuperficie()
        let usuario = superficie.usuarioActivo(paraJuego: juego.id)
        // DM_SAVE es la base; el motor separa por usuario con
        // DM_USERS (saves/<id>_user_<uid>). prepararSaves crea la
        // carpeta del usuario y migra por copia la partida antigua.
        _ = RutasJuego.prepararSaves(
            titleID: titleID, usuarioID: usuario?.id,
            otrosUsuarios: superficie.usuarios.map(\.id))
        let savesURL = RutasJuego.saves(titleID: titleID) ?? base
        let lineasUsuario = lineasEntornoUsuario(superficie: superficie,
                                                 activo: usuario)
        let partesEnv = [previas.joined(separator: "\n"), envTxt,
                         lineasUsuario.joined(separator: "\n")]
            .filter { !$0.isEmpty }
        let envFinal = partesEnv.joined(separator: "\n")
        juegoEnMarchaID = juego.id
        overlayPermitido = true
        for linea in envFinal.split(separator: "\n") {
            if linea.hasPrefix("DM_OVERLAY=") {
                overlayPermitido = linea.dropFirst("DM_OVERLAY=".count)
                    .trimmingCharacters(in: .whitespaces) != "0"
            }
        }

        // Piezas del pack solo si existen de verdad: sin profile.bin
        // se pasa nil y decide ArranqueHost (hoy lo exige y rechaza
        // con su motivo en español); seed.bin va como semilla del
        // perfil y shader_map.tsv solo si está, para no apuntar
        // DM_NVN_SHMAP a un archivo fantasma.
        let perfilTexto = RutasJuego.archivoEnPack(
            titleID: titleID, nombre: "profile.bin")
            .map { $0.path as NSString }
        let semillaTexto = RutasJuego.archivoEnPack(
            titleID: titleID, nombre: "seed.bin")
            .map { $0.path as NSString }
        let mapaTexto = RutasJuego.archivoEnPack(
            titleID: titleID, nombre: "shader_map.tsv")
            .map { $0.path as NSString }
        // programs.bin no tiene campo en pn_arranque_params_t y
        // DM_PROFILE_PROGRAMS está protegido en env_txt, así que la
        // única vía es fijarlo en el entorno del proceso antes de
        // preparar (ArranqueHost no lo limpia: solo tira el online).
        if let programas = RutasJuego.archivoEnPack(
            titleID: titleID, nombre: "programs.bin") {
            setenv("DM_PROFILE_PROGRAMS", programas.path, 1)
        } else {
            unsetenv("DM_PROFILE_PROGRAMS")
        }

        // Las NSString viven durante la llamada; ArranqueHost copia todo.
        var textos: [NSString] = [
            titleID as NSString,
            pack.path as NSString,
            romfs as NSString,
            savesURL.path as NSString,
            base.appendingPathComponent("temp/\(titleID)").path as NSString,
            base.appendingPathComponent("root").path as NSString,
            (aoc.directorio
                ?? base.appendingPathComponent("aoc/\(titleID)")).path as NSString,
            pack.appendingPathComponent("msl").path as NSString,
            base.appendingPathComponent("home").path as NSString,
            NSTemporaryDirectory() as NSString,
            base.appendingPathComponent("logs/\(titleID)-log.txt").path as NSString,
            base.path as NSString,
            envFinal as NSString,
        ]
        if let perfilTexto { textos.append(perfilTexto) }
        if let semillaTexto { textos.append(semillaTexto) }
        if let mapaTexto { textos.append(mapaTexto) }
        let clavesTexto = (romfs.hasPrefix("nsp:") || aoc.necesitaClaves)
            ? clavesURL.map { $0.path as NSString } : nil
        if let clavesTexto { textos.append(clavesTexto) }
        var params = pn_arranque_params_t()
        params.title_id = textos[0].utf8String
        params.directorio_pack = textos[1].utf8String
        params.romfs = textos[2].utf8String
        params.ruta_perfil = perfilTexto?.utf8String
        params.ruta_semilla = semillaTexto?.utf8String
        params.directorio_guardado = textos[3].utf8String
        params.directorio_temporal = textos[4].utf8String
        params.directorio_raiz = textos[5].utf8String
        params.directorio_aoc = textos[6].utf8String
        params.ruta_claves = clavesTexto?.utf8String
        params.directorio_msl = textos[7].utf8String
        params.ruta_mapa_shaders = mapaTexto?.utf8String
        // Fuente compartida (GameFonts del original): standard.ttf del
        // bundle copiada a fonts/ si falta o difiere, y DM_FONT_DIR a
        // esa carpeta. Antes nil y DM_FONT_DIR protegido en env_txt:
        // hle_sdk16 no encontraba ninguna fuente en iOS (sus rutas de
        // sistema son /system/fonts de Android) y el tipo 0 quedaba
        // vacío, que es el crash que su comentario documenta. Las
        // fuentes que el jugador ponga en fonts/ (cjk_*.ttf) se
        // respetan: solo standard.ttf se repone.
        let carpetaFuentes = base.appendingPathComponent("fonts")
        try? FileManager.default.createDirectory(
            at: carpetaFuentes, withIntermediateDirectories: true)
        if let origen = Bundle.main.url(forResource: "standard",
                                        withExtension: "ttf"),
           let datos = try? Data(contentsOf: origen) {
            let destino = carpetaFuentes
                .appendingPathComponent("standard.ttf")
            if (try? Data(contentsOf: destino)) != datos {
                try? datos.write(to: destino, options: .atomic)
            }
        }
        let fuentesTexto = carpetaFuentes.path as NSString
        textos.append(fuentesTexto)
        params.directorio_fuentes = fuentesTexto.utf8String
        params.directorio_casa = textos[8].utf8String
        params.directorio_tmp = textos[9].utf8String
        params.ruta_registro = textos[10].utf8String
        params.directorio_trabajo = textos[11].utf8String
        params.env_txt = textos[12].utf8String
        params.hz_pantalla = Int32(hz)

        try? FileManager.default.createDirectory(
            at: base.appendingPathComponent("logs", isDirectory: true),
            withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(
            at: base.appendingPathComponent("home", isDirectory: true),
            withIntermediateDirectories: true)

        // Estado a disco ya, sin esperar la pausa de 400 ms: el
        // proceso queda comprometido con el juego y puede no volver
        // a la biblioteca en este proceso.
        Tienda.compartida?.guardarEstadoAhora()
        var error = [CChar](repeating: 0, count: 512)
        let codigo = withExtendedLifetime(textos) {
            error.withUnsafeMutableBufferPointer { bufer in
                pn_arranque_preparar(&params, bufer.baseAddress, bufer.count)
            }
        }
        let mensaje = String(cString: error)
        if codigo == PN_ARRANQUE_OK {
            // ultimoJugado = ahora y guardado inmediato, antes de
            // presentar la ventana: «seguir jugando» y el orden por
            // reciente quedan verdad aunque el juego cierre el proceso.
            Tienda.compartida?.registrarArranque(juegoID: juego.id)
            // Qué DLC quedaron montados y cuáles no, en el log del
            // juego (la línea DLC del original), en español.
            let lineaDLC = aoc.montados.isEmpty
                ? "DLC: ninguno montado"
                : "DLC montados: "
                    + aoc.montados.map(String.init).joined(separator: ", ")
            lineaDLC.withCString { pn_arranque_nota($0) }
            for saltado in aoc.saltados {
                saltado.withCString { pn_arranque_nota($0) }
            }
        }
        return Resultado(correcto: codigo == PN_ARRANQUE_OK,
                         mensaje: mensaje)
    }

    /// Acceso de seguridad de prod.keys, abierto durante todo el
    /// proceso (el host lee las claves al montar el RomFS/DLC
    /// directo, como el fd que Android mantiene).
    private static var accesoClaves: URL?

    /// prod.keys del jugador (bookmark de la configuración
    /// inicial) si existe hoy; nil si no hay o ya no está.
    private static func resolverClaves() -> URL? {
        if let accesoClaves,
           FileManager.default.fileExists(atPath: accesoClaves.path) {
            return accesoClaves
        }
        guard let marca = Tienda.compartida?.configuracion.bookmarkClaves
        else { return nil }
        var caducado = false
        guard let url = try? URL(resolvingBookmarkData: marca,
                                 options: [.withoutUI],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &caducado),
              FileManager.default.fileExists(atPath: url.path)
        else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        accesoClaves = url
        return url
    }

    /// DM_USERS/DM_USER como los lee hle_account.c:
    /// `<uid 32 hex>:<nombre %codificado, máx. 32 bytes>,…` y el uid
    /// del que empieza. El uid sale del id del usuario (UUID sin
    /// guiones); un usuario sin uid válido se salta en vez de
    /// inventarle uno que cambiaría en cada arranque.
    private static func lineasEntornoUsuario(superficie: EstadoSuperficie,
                                             activo: Usuario?) -> [String] {
        var entradas: [String] = []
        var uidActivo: String? = nil
        for usuario in superficie.usuarios {
            guard let uid = uidHex(usuario.id) else { continue }
            entradas.append(uid + ":" + nombreCodificado(usuario.nombre))
            if usuario.id == activo?.id { uidActivo = uid }
        }
        guard !entradas.isEmpty else { return [] }
        var lineas = ["DM_USERS=" + entradas.joined(separator: ",")]
        if let uidActivo { lineas.append("DM_USER=" + uidActivo) }
        return lineas
    }

    private static func uidHex(_ id: String) -> String? {
        let limpio = id.replacingOccurrences(of: "-", with: "").lowercased()
        guard limpio.count == 32,
              limpio.allSatisfy({ $0.isHexDigit }) else { return nil }
        return limpio
    }

    private static func nombreCodificado(_ nombre: String) -> String {
        var recortado = ""
        var bytes = 0
        for caracter in nombre {
            let n = String(caracter).utf8.count
            if bytes + n > 32 { break }
            recortado.append(caracter)
            bytes += n
        }
        if recortado.isEmpty { recortado = "Jugador" }
        var salida = ""
        for byte in recortado.utf8 {
            let esSeguro = (byte >= 65 && byte <= 90)
                || (byte >= 97 && byte <= 122)
                || (byte >= 48 && byte <= 57)
                || byte == 46 || byte == 45 || byte == 95
            if esSeguro {
                salida.append(Character(UnicodeScalar(byte)))
            } else {
                salida += String(format: "%%%02X", byte)
            }
        }
        return salida
    }

    /// Superficie (usuarios) del estado guardado, para cuando la
    /// Tienda viva no está accesible; mismo archivo que ajustes.
    private struct EstadoSoloSuperficie: Decodable {
        var superficie: EstadoSuperficie?
    }

    private static func superficieGuardada() -> EstadoSuperficie? {
        guard let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask).first,
              let datos = try? Data(contentsOf: base
                .appendingPathComponent("peanuts-estado.json")),
              let estado = try? JSONDecoder()
                .decode(EstadoSoloSuperficie.self, from: datos)
        else { return nil }
        return estado.superficie
    }

    /// Ajustes globales del estado guardado (peanuts-estado.json
    /// en Application Support, el mismo archivo que escribe la
    /// Tienda): solo el campo ajustes, tolerante a lo demás.
    private struct EstadoSoloAjustes: Decodable {
        var ajustes: AjustesApp?
    }

    private static func ajustesGuardados() -> AjustesApp? {
        guard let base = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask).first,
              let datos = try? Data(contentsOf: base
                .appendingPathComponent("peanuts-estado.json")),
              let estado = try? JSONDecoder()
                .decode(EstadoSoloAjustes.self, from: datos)
        else { return nil }
        return estado.ajustes
    }

    static var estadoTexto: String {
        String(cString: pn_arranque_estado_texto())
    }

    static var enMarcha: Bool {
        pn_arranque_estado() == PN_ARRANQUE_EN_MARCHA
            || pn_arranque_estado() == PN_ARRANQUE_PREPARADO
    }
}

// MARK: - La ventana (DmRootVC de front_ios.m)

private struct ControladorJuego: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController {
        guard let puntero = pn_arranque_vista_raiz() else {
            // No debería pasar: solo se presenta tras preparar bien.
            // Si pasa, se dice en español en vez de la pantalla negra
            // con el aviso en inglés del front sin juego montado.
            let vc = UIViewController()
            vc.view.backgroundColor = .black
            let etiqueta = UILabel()
            etiqueta.text = "El juego no está preparado. "
                + String(cString: pn_arranque_mensaje())
            etiqueta.textColor = .white
            etiqueta.numberOfLines = 0
            etiqueta.textAlignment = .center
            etiqueta.translatesAutoresizingMaskIntoConstraints = false
            vc.view.addSubview(etiqueta)
            NSLayoutConstraint.activate([
                etiqueta.centerYAnchor.constraint(equalTo: vc.view.centerYAnchor),
                etiqueta.leadingAnchor.constraint(
                    equalTo: vc.view.leadingAnchor, constant: 40),
                etiqueta.trailingAnchor.constraint(
                    equalTo: vc.view.trailingAnchor, constant: -40),
            ])
            return vc
        }
        // front_ios_root devuelve el DmRootVC nuevo (+0 por ARC);
        // el representable lo retiene mientras se presenta.
        return Unmanaged<UIViewController>.fromOpaque(puntero)
            .takeUnretainedValue()
    }

    func updateUIViewController(_ vc: UIViewController, context: Context) {}
}

/// Pantalla completa del juego: la ventana del front (DmRootVC)
/// con el overlay de Peanuts encima (píldora de rendimiento,
/// menú de sesión y menú rápido, EnJuego.swift), el ciclo de
/// vida de la escena y el estado térmico conectados al host.
/// La píldora no captura toques; los botones de borde y los
/// menús sí, como las muescas del original. La Tienda llega por
/// el entorno de la vista que presenta la pantalla completa.
struct VentanaJuegoView: View {
    @EnvironmentObject var tienda: Tienda
    @Environment(\.scenePhase) private var faseEscena
    @State private var faseAnterior: ScenePhase = .active
    @State private var textoTermico = ""

    var body: some View {
        ZStack {
            ControladorJuego()
            if let juegoID = ArranqueJuego.juegoEnMarchaID {
                EnJuegoRealView(juegoID: juegoID)
            }
        }
            .ignoresSafeArea()
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .onChange(of: faseEscena) { _, nueva in
                // Como el SceneDelegate de main.m: 0 resign, 1 fondo,
                // 2 primer plano, 3 activa. SwiftUI pasa
                // fondo -> inactive -> active; ese inactive es el 2.
                switch nueva {
                case .background:
                    pn_arranque_evento_foco(1)
                case .inactive:
                    pn_arranque_evento_foco(faseAnterior == .background ? 2 : 0)
                case .active:
                    pn_arranque_evento_foco(3)
                @unknown default:
                    break
                }
                faseAnterior = nueva
            }
            .onReceive(NotificationCenter.default.publisher(
                for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
                // El host ya lee dm_thermal_now() y aplica DM_THERMAL_CAP
                // si el perfil lo pide; aquí solo queda en el log, sin
                // inventar un recorte de fps que el original no hace.
                let estado = ProcessInfo.processInfo.thermalState
                textoTermico = Self.texto(estado)
                "estado térmico: \(textoTermico)".withCString {
                    pn_arranque_nota($0)
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: Notification.Name.NSProcessInfoPowerStateDidChange)) { _ in
                // Low Power Mode baja la pantalla a 60 Hz: front_ios lo
                // relee (screen_refresh) y el display link se ajusta.
                let bajo = ProcessInfo.processInfo.isLowPowerModeEnabled
                "modo de bajo consumo: \(bajo ? "sí" : "no")".withCString {
                    pn_arranque_nota($0)
                }
            }
    }

    private static func texto(_ estado: ProcessInfo.ThermalState) -> String {
        switch estado {
        case .nominal: return "normal"
        case .fair: return "templado"
        case .serious: return "caliente"
        case .critical: return "crítico"
        @unknown default: return "desconocido"
        }
    }
}

// MARK: - Chequeo de dispositivo que front_ios espera de main.m

/// front_ios_device_check (main.m de nxnative): sin texturas BC el
/// juego no puede correr y se dice en pantalla en vez de abortar en
/// la primera textura. Definición fuerte que desplaza a la débil de
/// front_adaptador.m (NULL = compatible sin comprobar). El iPhone 17
/// Pro tiene BC; esto protege iPads/iPhones viejos.
private enum ChequeoDispositivo {
    // Lo llama el front (hilo principal, al crear DmRootVC) vía
    // @_cdecl, fuera de todo actor: estado global declarado tal
    // cual, sin fingir aislamiento que el callback C no tiene.
    nonisolated(unsafe) static var mensaje: UnsafeMutablePointer<CChar>?
    nonisolated(unsafe) static var comprobado = false
}

@_cdecl("front_ios_device_check")
func frontIosDeviceCheck() -> UnsafePointer<CChar>? {
    if ChequeoDispositivo.comprobado {
        return ChequeoDispositivo.mensaje.map { UnsafePointer($0) }
    }
    ChequeoDispositivo.comprobado = true
    let gpu = MTLCreateSystemDefaultDevice()
    if let gpu, gpu.supportsBCTextureCompression { return nil }
    let nombre = gpu?.name ?? "sin dispositivo Metal"
    let texto = "La GPU de este dispositivo (\(nombre)) no puede leer "
        + "las texturas BC que usan los juegos. Hace falta un iPhone "
        + "15 Pro o más nuevo (A17 Pro o posterior) o un iPad con M1 "
        + "o posterior."
    ChequeoDispositivo.mensaje = strdup(texto)
    return ChequeoDispositivo.mensaje.map { UnsafePointer($0) }
}
