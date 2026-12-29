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

    /// Marca un archivo o carpeta regenerable fuera de la
    /// copia de seguridad: lo que se puede rehacer desde
    /// el estado guardado o volviendo a bajar (trucos
    /// fusionados, caché de hashes, caché del feed) no
    /// tiene que inflar la copia de iCloud ni volver de
    /// una restauración como si fuera dato. Solo la hoja
    /// regenerable, nunca una carpeta padre: bajo
    /// Application Support también vive lo que puede ser
    /// la única copia (el staging de mods si el marcador
    /// de su origen deja de resolver, los kits .pnk
    /// traídos a mano, la confianza del feed), y excluir
    /// el padre lo perdería en la restauración. En una
    /// carpeta la marca cubre su contenido; en un archivo
    /// escrito atómicamente hay que repetirla tras cada
    /// escritura, porque el archivo nuevo no la hereda.
    /// Sin seguir enlaces: marcar a través de uno
    /// excluiría de la copia la carpeta apuntada.
    static func excluirDeCopia(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path),
              !PartidasJuegoView.esEnlace(url),
              (try? url.resourceValues(
                  forKeys: [.isExcludedFromBackupKey]))?
                  .isExcludedFromBackup != true
        else { return }
        var valores = URLResourceValues()
        valores.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(valores)
    }

    static func pack(titleID: String) -> URL? {
        // Un title ID guardado con «../» salía de packs/ en
        // lecturas, copias y borrados: solo componente seguro
        // (los internos SINID-… siguen valiendo).
        guard PartidasJuegoView.componenteSeguro(titleID)
        else { return nil }
        return visible?.appendingPathComponent(
            "packs", isDirectory: true)
            .appendingPathComponent(titleID, isDirectory: true)
    }

    static func saves(titleID: String) -> URL? {
        guard PartidasJuegoView.componenteSeguro(titleID)
        else { return nil }
        return visible?.appendingPathComponent(
            "saves", isDirectory: true)
            .appendingPathComponent(titleID, isDirectory: true)
    }

    /// Partida viva de un usuario, con el esquema del motor
    /// (hle_account.c dm_account_save_dir): DM_SAVE es la base
    /// `saves/<titleID>` y cada usuario de DM_USERS guarda en el
    /// hermano `saves/<titleID>_user_<uid32hex>`. Sin usuario o con el
    /// UID fijo de hle_account.c se usa la partida de siempre.
    static func saves(titleID: String, usuarioID: String?) -> URL? {
        guard let raiz = saves(titleID: titleID) else { return nil }
        guard let usuarioID else { return raiz }
        let uid = usuarioID.replacingOccurrences(of: "-", with: "")
            .lowercased()
        guard uid.count == 32, uid.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              uid != String(repeating: "0", count: 32) else { return nil }
        if uid == LocalRed.primerUID { return raiz }
        return URL(fileURLWithPath: raiz.path + "_user_" + uid,
                   isDirectory: true)
    }

    // Restauración cortada entre apartar la viva y
    // meter la nueva: la apartada lleva su destino
    // en el nombre y vuelve a su sitio antes de
    // crear una carpeta vacía encima. Solo se
    // recuperaba al restaurar o copiar otra vez;
    // jugar (lo natural tras reabrir) creaba una
    // partida nueva y la apartada quedaba huérfana
    // para siempre. Igual la de dispositivo, común.
    static func recuperarApartada(_ objetivo: URL) -> Bool {
        let fm = FileManager.default
        let nombreDestino = objetivo.lastPathComponent
        let padre = objetivo.deletingLastPathComponent()
        guard !PartidasJuegoView.esEnlace(objetivo),
              !PartidasJuegoView.esEnlace(padre),
              !PartidasJuegoView.esEnlace(padre.deletingLastPathComponent())
        else { return false }
        if !fm.fileExists(atPath: padre.path) { return true }
        var esCarpeta: ObjCBool = false
        if fm.fileExists(atPath: objetivo.path, isDirectory: &esCarpeta) {
            return esCarpeta.boolValue
        }
        // Una búsqueda incompleta o un traslado fallido no son
        // «sin partida»: no crear una carpeta vacía que la oculte.
        guard let listado = hijosSuperficiales(padre, maximo: 100_000),
              !listado.truncado else { return false }
        let prefijo = ".antes-\(nombreDestino)-"
        var candidatas: [(url: URL, fecha: Date)] = []
        for hijo in listado.hijos
        where hijo.lastPathComponent.hasPrefix(prefijo) {
            let nombre = hijo.lastPathComponent
            var esCarpeta: ObjCBool = false
            guard UUID(uuidString: String(
                      nombre.dropFirst(prefijo.count)))
                    != nil,
                  !PartidasJuegoView.esEnlace(hijo),
                  fm.fileExists(atPath: hijo.path,
                                isDirectory: &esCarpeta),
                  esCarpeta.boolValue else { continue }
            let fecha = (try? hijo.resourceValues(
                forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            candidatas.append((hijo, fecha))
        }
        guard let apartada = candidatas.max(by: {
            ($0.fecha, $0.url.lastPathComponent)
                < ($1.fecha, $1.url.lastPathComponent)
        })?.url else { return true }
        return (try? fm.moveItem(at: apartada, to: objetivo)) != nil
    }

    /// Crea la carpeta de partidas del usuario y, solo para el
    /// primer usuario, migra por COPIA lo
    /// que hubiera en la carpeta antigua `saves/<titleID>/` (antes de
    /// separar por usuario), sin pisar nada que ya exista en destino
    /// y sin tocar el origen: si algo sale mal, la partida vieja
    /// sigue donde estaba. Las subcarpetas de los usuarios y
    /// `importadas/` no se copian. La de dispositivo común
    /// (`<DM_SAVE>_device`, hle_fs) se queda donde el motor
    /// la lee, sin copia por usuario.
    static func prepararSaves(titleID: String, usuarioID: String?,
                              otrosUsuarios: [String]) -> URL? {
        guard let destino = saves(titleID: titleID, usuarioID: usuarioID),
              let antigua = saves(titleID: titleID)
        else { return nil }
        // Ni la carpeta ni sus ancestros visibles enlazados:
        // solo se miraba la final, y con saves/ o Peanuts/
        // como enlace la migración copiaba dentro del
        // destino apuntado y el motor guardaba ahí la
        // partida viva (Partidas ya lo guardaba así).
        guard !PartidasJuegoView.esEnlace(destino),
              !PartidasJuegoView.esEnlace(
                  destino.deletingLastPathComponent()),
              visible.map({ !PartidasJuegoView.esEnlace($0) })
                  ?? false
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
        let padre = destino.deletingLastPathComponent()
        guard !PartidasJuegoView.esEnlace(marca),
              !PartidasJuegoView.esEnlace(antigua) else { return nil }
        do {
            try fm.createDirectory(at: padre, withIntermediateDirectories: true)
        } catch { return nil }
        let dispositivo = URL(fileURLWithPath: antigua.path + "_device",
                               isDirectory: true)
        guard recuperarApartada(destino), recuperarApartada(dispositivo)
        else { return nil }
        try? fm.createDirectory(at: destino, withIntermediateDirectories: true)
        // La carpeta tiene que existir de verdad y ser
        // carpeta (no un archivo ni un enlace puesto en
        // Documents/Peanuts/saves): sin esto se arrancaba
        // igual y el motor no podía guardar la partida,
        // sin decirlo hasta perder lo jugado.
        var esDirectorio: ObjCBool = false
        guard fm.fileExists(atPath: destino.path,
                            isDirectory: &esDirectorio),
              esDirectorio.boolValue,
              (try? destino.resourceValues(
                  forKeys: [.isSymbolicLinkKey]))?
                  .isSymbolicLink != true
        else { return nil }
        // Igual que carpetaVivaExistente en Partidas: la partida
        // anterior a las cuentas solo pertenece al primer usuario.
        guard let usuarioID, antigua.path != destino.path
        else { return destino }
        if fm.fileExists(atPath: marca.path) {
            return (try? marca.resourceValues(forKeys: [.isRegularFileKey]))?
                .isRegularFile == true ? destino : nil
        }
        // La partida de antes de separar por usuario es
        // del primer usuario (en el original su carpeta
        // es la base misma y los demás nacen con la
        // suya vacía): copiarla a cada usuario nuevo que
        // jugara por primera vez le daba la partida del
        // primero, y la antigua se queda en su sitio, así
        // que heredaba también el tercero. Al que no es
        // el primero se le sella la marca sin copiar: si
        // el primero se borra y este pasa a serlo, la
        // base no se le mezcla entonces en su partida.
        // La guarda anterior devolvía destino antes de
        // llegar a este sellado, que era inalcanzable:
        // al borrar el primer usuario, su partida se
        // mezclaba en la carpeta ya existente del segundo
        // (r29). Sin marca no se juega: sellar es lo que
        // protege la partida de cada uno.
        guard otrosUsuarios.first == usuarioID else {
            do {
                try Data().write(to: marca, options: .atomic)
            } catch { return nil }
            return destino
        }
        guard fm.fileExists(atPath: antigua.path) else {
            // Sin carpeta antigua no hay nada que migrar:
            // se sella igual que al no primero. Antes se
            // jugaba sin marca y una base copiada o
            // restaurada después en Archivos se mezclaba
            // en la partida ya viva del primer usuario,
            // resucitando archivos borrados (r30).
            do {
                try Data().write(to: marca, options: .atomic)
            } catch { return nil }
            return destino
        }
        // Las subcarpetas de los usuarios y las importadas no
        // son la partida antigua: copiarlas metía partidas
        // ajenas dentro de la de este usuario. También la
        // de un usuario ya borrado (UUID o su hex de 32,
        // ya no en la lista, como en Partidas): solo se
        // saltaban los de la lista y la partida del
        // borrado entraba en la migración del que jugara
        // primero. Sin distinguir mayúsculas: en APFS
        // «Importadas» y el UUID en minúsculas son la
        // misma carpeta.
        // Plegado APFS, no lowercased(): «importadaſ» es
        // la misma carpeta que «importadas» y se copiaba
        // dentro de la partida del primer usuario (r56).
        let noCopiar = Set(
            otrosUsuarios.map(plegadoAPFS)
                + ["importadas"])
        guard let listado = hijosSuperficiales(antigua, maximo: 100_000),
              !listado.truncado else { return nil }
        var saltar = Set<String>()
        for hijo in listado.hijos {
            let nombre = hijo.lastPathComponent
            let plegado = plegadoAPFS(nombre)
            if noCopiar.contains(plegado)
                || plegado.hasPrefix(".antes-")
                || plegado.hasPrefix(".restaurar-")
                || (PartidasJuegoView.esNombreUsuario(nombre)
                    && (try? hijo.resourceValues(forKeys: [.isDirectoryKey]))?
                        .isDirectory == true) {
                saltar.insert(nombre)
            }
        }
        do {
            // Revisar también los descendientes antes de copiar:
            // ni enlaces ni archivos especiales en la partida viva.
            _ = try PartidasJuegoView.revisarArbolPartida(antigua, saltar: saltar)
            for hijo in listado.hijos where !saltar.contains(hijo.lastPathComponent) {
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
                    throw error
                }
            }
            try Data().write(to: marca, options: .atomic)
            return destino
        } catch {
            // Sin marca, el reintento completará lo que falta.
            return nil
        }
    }

    /// Archivo del pack si existe y no está vacío (profile.bin,
    /// seed.bin, programs.bin, shader_map.tsv…); nil si falta, para
    /// no pasarle al host rutas que no existen.
    /// Ni el pack ni sus ancestros visibles son enlace:
    /// r26 cerró los enlaces dentro del pack (overlays) y
    /// el archivo final, pero packs/<id> o packs/ como
    /// enlace servía un pack de otra carpeta como si
    /// fuera el construido (Documents es visible).
    static func packSinEnlaces(_ pack: URL) -> Bool {
        !PartidasJuegoView.esEnlace(pack)
            && !PartidasJuegoView.esEnlace(
                pack.deletingLastPathComponent())
            && (visible.map {
                !PartidasJuegoView.esEnlace($0)
            } ?? false)
    }

    static func archivoEnPack(titleID: String, nombre: String) -> URL? {
        guard let pack = pack(titleID: titleID),
              packSinEnlaces(pack) else { return nil }
        let url = pack.appendingPathComponent(nombre)
        guard let valores = try? url.resourceValues(
            forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
              valores.isRegularFile == true, valores.isSymbolicLink != true,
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

    /// Pack que se puede compartir entero sin que lo
    /// compartido siga un enlace a otra carpeta (una
    /// partida o las claves): carpeta de verdad, sin
    /// enlaces dentro y con un número de entradas que
    /// se pudo revisar entero. El constructor no crea
    /// enlaces dentro del pack; uno ahí vino de fuera.
    static func packExportable(_ pack: URL) -> Bool {
        guard packSinEnlaces(pack) else { return false }
        var esCarpeta: ObjCBool = false
        guard FileManager.default.fileExists(
                  atPath: pack.path, isDirectory: &esCarpeta),
              esCarpeta.boolValue else { return false }
        var lecturaIncompleta = false
        guard let enumerador = FileManager.default.enumerator(
            at: pack,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            errorHandler: { _, _ in
                lecturaIncompleta = true
                return false
            }) else { return false }
        var entradas = 0
        // Detached y hasta 200.000 entradas con
        // resourceValues por vuelta: sin pool por
        // vuelta los temporales ObjC se acumulaban
        // hasta el final de la revisión.
        while true {
            let veredicto = autoreleasepool { () -> Int in
                guard let hijo = enumerador.nextObject()
                    as? URL else { return 0 }
                entradas += 1
                if entradas > 200_000 { return -1 }
                if PartidasJuegoView.esEnlace(hijo) {
                    return -1
                }
                return 1
            }
            if veredicto == 0 { break }
            if veredicto < 0 { return false }
        }
        return !lecturaIncompleta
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
        // La raíz visible o una de sus carpetas como enlace:
        // migrar movía packs/partidas dentro de la carpeta
        // apuntada (p. ej. la partida viva) y el LEEME se
        // escribía allí. Se dice y no se mueve nada por esa
        // vía; lo interno se queda donde estaba.
        if PartidasJuegoView.esEnlace(visible) {
            return ["Documents/Peanuts es un enlace simbólico: "
                + "no se ha migrado nada a Archivos. Quita el "
                + "enlace y deja una carpeta de verdad."]
        }
        let fm = FileManager.default
        for nombre in ["packs", "saves", "importadas"] {
            let destino = visible.appendingPathComponent(nombre, isDirectory: true)
            if PartidasJuegoView.esEnlace(destino) {
                avisos.append(
                    "En Archivos, \(nombre)/ es un enlace "
                    + "simbólico: no se ha movido nada ahí. "
                    + "Quita el enlace y deja una carpeta "
                    + "de verdad.")
                continue
            }
            try? fm.createDirectory(at: destino, withIntermediateDirectories: true)
            guard let base else { continue }
            let origen = base.appendingPathComponent(nombre, isDirectory: true)
            // El origen interno enlazado (o su padre): el
            // listado seguía el enlace y moveItem movía los
            // hijos de la carpeta apuntada a Archivos (r29).
            if PartidasJuegoView.esEnlace(base)
                || PartidasJuegoView.esEnlace(origen) {
                if avisos.count < 50 {
                    avisos.append(
                        "En los datos internos, \(nombre)/ es un "
                        + "enlace simbólico: no se ha movido nada "
                        + "desde ahí a Archivos.")
                }
                continue
            }
            guard let listado = hijosSuperficiales(
                origen, maximo: 100_000) else { continue }
            if listado.truncado, avisos.count < 50 {
                avisos.append(
                    "En \(nombre)/ había demasiadas carpetas "
                    + "para moverlas todas a Archivos de una vez.")
            }
            for hijo in listado.hijos {
                let destinoHijo = destino.appendingPathComponent(
                    hijo.lastPathComponent, isDirectory: true)
                if fm.fileExists(atPath: destinoHijo.path) {
                    if avisos.count < 50 { avisos.append(
                        "En Archivos ya había \(nombre)/\(textoSeguroAcotado(hijo.lastPathComponent, maximo: 128)); "
                        + "la copia anterior se quedó en los datos internos sin tocar.") }
                } else {
                    do { try fm.moveItem(at: hijo, to: destinoHijo) }
                    catch {
                        if avisos.count < 50 {
                            avisos.append(
                                "No se pudo mover \(nombre)/\(textoSeguroAcotado(hijo.lastPathComponent, maximo: 128)) "
                                + "a Archivos: \(motivoErrorArchivo(error))")
                        }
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
        // Pack o ancestro enlazado (r28): archivoEnPack y
        // overlaysPack ya lo rechazaban, pero romfs leía
        // pack.tsv/romfs.txt a través del enlace y servía
        // el RomFS de otra carpeta como el construido.
        // Las vías que no salen del pack (.nup, carpeta
        // volcada, manifiesto del trabajo) siguen valiendo.
        let packReal = packSinEnlaces(pack)
        if packReal,
           let fila = filaPackTSV(pack: pack, clave: "romfs"),
           let spec = resolverSpec(fila, pack: pack, titleID: titleID,
                                   carpetaJuegos: carpetaJuegos,
                                   juego: juego) {
            return spec
        }
        // Textos del pack con tope (1 MiB, como pack.tsv en
        // LocalRed): el pack vive en Documents visible y un
        // archivo enorme o un FIFO colgaba/tumbaba el
        // arranque al leerlo entero.
        if packReal,
           !PartidasJuegoView.esEnlace(
               pack.appendingPathComponent("romfs.txt")),
           let datos = pack.appendingPathComponent("romfs.txt")
               .datosSiNoPasaDe(1 << 20),
           let texto = String(data: datos, encoding: .utf8),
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
                    let version = (packReal
                        ? filaPackTSV(pack: pack, clave: "version")
                        : nil)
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
        var candidatas = packReal
            ? [pack.appendingPathComponent("romfs", isDirectory: true)]
            : []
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
        // pack.tsv enlazado dentro de un pack real: sus
        // filas (romfs, aoc, overlays) salían de otra
        // carpeta como si fueran del pack construido.
        guard !PartidasJuegoView.esEnlace(
                  pack.appendingPathComponent("pack.tsv")),
              let datos = pack.appendingPathComponent("pack.tsv")
                .datosSiNoPasaDe(1 << 20),
              let texto = String(data: datos, encoding: .utf8)
        else { return [] }
        var valores: [String] = []
        // Líneas físicas: isNewline parte también por
        // U+2028/U+2029/NEL/VT/FF y una ruta con uno de
        // esos caracteres se cortaba y su cola salía
        // como otra fila (aoc/romfs) del pack (r54).
        for linea in ModKits.lineasFisicas(texto) {
            let limpia = linea
            let campos = limpia.split(
                separator: "\t", maxSplits: 1,
                omittingEmptySubsequences: false)
            // trim() de Java, como Pack.read: con
            // .whitespaces un NBSP alrededor de clave o
            // valor se quitaba y aplicaba un overlay/
            // RomFS que allí no casa, y un U+0001 que
            // allí se recorta aquí rompía la fila. El
            // valor vacío también cuenta: la primera
            // fila ui_shape vacía manda allí y aquí se
            // saltaba a la segunda con carpeta.
            if campos.count == 2,
               ModKits.recortarJava(String(campos[0]))
                   .lowercased() == clave {
                valores.append(
                    ModKits.recortarJava(String(campos[1])))
            } else if limpia.lowercased().hasPrefix(clave + "=") {
                valores.append(ModKits.recortarJava(
                    String(limpia.dropFirst(clave.count + 1))))
            }
        }
        return valores
    }

    /// Overlays que el pack trae en sus filas `scene_res`,
    /// `variant` y `ui_shape` (pack_android.py
    /// scene_overlays/variant_overlays/ui_overlay), ya
    /// validados contra el pack: nombre con el alfabeto del
    /// original, carpeta relativa sin salir del pack, sin
    /// enlaces y existente. El packer los escribía y nadie
    /// los consumía al arrancar (r21-packer, pasada 39):
    /// la escena elegida, la UI a otra forma y el RomFS de
    /// la variante nunca llegaban al motor.
    struct OverlaysPack {
        var escenas: [(nombre: String, carpeta: String)] = []
        var variantes: [(nombre: String, overlay: String?,
                         lista: Bool)] = []
        var uiForma: String?
    }

    private static let cerrojoOverlays = NSLock()
    private static var cacheOverlays:
        [String: (sello: String, valor: OverlaysPack)] = [:]

    static func overlaysPack(titleID: String, usarCache: Bool = true) -> OverlaysPack {
        guard let pack = pack(titleID: titleID),
              packSinEnlaces(pack) else {
            return OverlaysPack()
        }
        // Cacheado por sello de pack.tsv: la página del juego
        // lo pide en cada render y releer hasta 1 MiB por
        // tecla era el coste que LocalRed ya evitó igual.
        let valores = try? pack.appendingPathComponent("pack.tsv")
            .resourceValues(forKeys: [.fileSizeKey,
                                      .contentModificationDateKey])
        let sello = "\(valores?.fileSize ?? -1)\u{1}"
            + "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        cerrojoOverlays.lock()
        let guardado = usarCache ? cacheOverlays[titleID] : nil
        cerrojoOverlays.unlock()
        if let guardado, guardado.sello == sello {
            // El sello es solo pack.tsv: borrar o restaurar
            // el main.patched.bin de una variante (o una
            // carpeta de overlay) sin tocar pack.tsv
            // dejaba la caché diciendo «lista» de una
            // variante que ya no está, y el arranque
            // emitía DM_PATCH_VARIANT a un main ausente.
            // Se revalida lo que la caché afirma que
            // existe; si algo cambió, se relee entero.
            func carpetaExiste(_ ruta: String?) -> Bool {
                guard let ruta else { return true }
                // Sin enlaces, como la lectura fresca
                // (carpetaValida): sustituir la carpeta de
                // escena/UI/variante —o un ancestro suyo
                // dentro del pack— por un enlace a otra
                // carpeta pasaba la revalidación y el
                // arranque emitía el overlay enlazado.
                var url = URL(fileURLWithPath: ruta)
                while url.path != pack.path,
                      url.path.hasPrefix(pack.path + "/") {
                    if PartidasJuegoView.esEnlace(url) {
                        return false
                    }
                    url = url.deletingLastPathComponent()
                }
                var esCarpeta: ObjCBool = false
                return FileManager.default.fileExists(
                    atPath: ruta, isDirectory: &esCarpeta)
                    && esCarpeta.boolValue
            }
            let valor = guardado.valor
            let vigente = valor.escenas.allSatisfy {
                    carpetaExiste($0.carpeta)
                }
                && carpetaExiste(valor.uiForma)
                && valor.variantes.allSatisfy { variante in
                    guard carpetaExiste(variante.overlay)
                    else { return false }
                    let main = pack
                        .appendingPathComponent(
                            variante.nombre, isDirectory: true)
                        .appendingPathComponent(
                            "main.patched.bin")
                    let lista = !PartidasJuegoView.esEnlace(
                            main.deletingLastPathComponent())
                        && !PartidasJuegoView.esEnlace(main)
                        && ((try? main.resourceValues(
                            forKeys: [.fileSizeKey,
                                      .isRegularFileKey]))
                            .map { ($0.fileSize ?? 0) > 0
                                && $0.isRegularFile == true }
                            ?? false)
                    return lista == variante.lista
                }
            if vigente { return valor }
        }
        var resultado = OverlaysPack()
        func nombreValido(_ nombre: String) -> Bool {
            !nombre.isEmpty && nombre.count <= 64
                && nombre.allSatisfy {
                    $0.isLetter || $0.isNumber
                        || $0 == "_" || $0 == "-"
                }
        }
        // Carpeta del overlay dentro del pack, como
        // SceneRes.overlay/Pack.variantRomfs del original
        // (nunca fuera del pack) y sin seguir enlaces: el
        // pack vive en Documents visible y un enlace en
        // scene_res/<preset> servía archivos de otra carpeta
        // como si fueran del pack.
        func carpetaValida(_ relativa: String) -> String? {
            // trim() de Java: un NBSP pegado a la carpeta
            // no se quita allí y la carpeta no casa.
            let limpia = ModKits.recortarJava(relativa)
            guard !limpia.isEmpty, limpia != "-",
                  !limpia.hasPrefix("/"), !limpia.contains(":")
            else { return nil }
            let componentes = limpia.split(separator: "/")
                .map(String.init)
            guard !componentes.isEmpty,
                  componentes.allSatisfy({
                      !$0.isEmpty && $0 != "." && $0 != ".."
                  })
            else { return nil }
            var url = pack
            for componente in componentes {
                url = url.appendingPathComponent(
                    componente, isDirectory: true)
                if PartidasJuegoView.esEnlace(url) { return nil }
            }
            var esCarpeta: ObjCBool = false
            guard FileManager.default.fileExists(
                atPath: url.path, isDirectory: &esCarpeta),
                  esCarpeta.boolValue
            else { return nil }
            return url.path
        }
        for fila in filasPackTSV(pack: pack, clave: "scene_res") {
            let campos = fila.split(separator: "\t", maxSplits: 1,
                      omittingEmptySubsequences: false)
                .map(String.init)
            guard campos.count == 2, nombreValido(campos[0])
            else { continue }
            // Fila repetida: la última gana, como el mapa
            // Pack.scenes del original, también si su
            // carpeta no está: conservar la anterior
            // aplicaba un overlay que allí no se aplica.
            resultado.escenas.removeAll { $0.nombre == campos[0] }
            if let carpeta = carpetaValida(campos[1]) {
                resultado.escenas.append((campos[0], carpeta))
            }
        }
        for fila in filasPackTSV(pack: pack, clave: "variant") {
            let campos = fila.split(separator: "\t", maxSplits: 1,
                      omittingEmptySubsequences: false)
                .map(String.init)
            guard campos.count == 2, nombreValido(campos[0])
            else { continue }
            // Completa como Pack.variantReady: su fila y su
            // main.patched.bin en <pack>/<variante>/.
            let carpetaVariante = pack.appendingPathComponent(
                campos[0], isDirectory: true)
            let mainVariante = carpetaVariante
                .appendingPathComponent("main.patched.bin")
            // «-» significa que la variante solo cambia el código.
            // Si el pack declara datos, el código los necesita.
            let overlay = carpetaValida(campos[1])
            let lista = (campos[1] == "-" || overlay != nil)
                && !PartidasJuegoView.esEnlace(carpetaVariante)
                && !PartidasJuegoView.esEnlace(mainVariante)
                && ((try? mainVariante.resourceValues(
                    forKeys: [.fileSizeKey, .isRegularFileKey]))
                    .map { ($0.fileSize ?? 0) > 0
                        && $0.isRegularFile == true } ?? false)
            resultado.variantes.removeAll { $0.nombre == campos[0] }
            resultado.variantes.append(
                (campos[0], overlay, lista))
        }
        if let fila = filaPackTSV(pack: pack, clave: "ui_shape") {
            resultado.uiForma = carpetaValida(fila)
        }
        cerrojoOverlays.lock()
        if cacheOverlays.count > 64 { cacheOverlays.removeAll() }
        cacheOverlays[titleID] = (sello, resultado)
        cerrojoOverlays.unlock()
        return resultado
    }

    /// Variante que el arranque dispara sin línea manual,
    /// como GameActivity del original: la de fps cuando el
    /// límite efectivo (elección, defecto del perfil o
    /// global) es el ritmo de su etiqueta («60fps» de
    /// Animal Crossing, que por defecto ya arranca a 60) y
    /// la de aspecto cuando la relación elegida es su
    /// etiqueta («4:3»). La etiqueta sale del catálogo
    /// (fila variant del perfil); sin catálogo se cae al
    /// nombre de la fila del pack («60», «43»), como antes.
    /// La de fps gana a la de aspecto (un main por
    /// arranque). nil = ninguna.
    static func varianteDisparada(
        overlays: OverlaysPack, limiteFps: Int?,
        relacionAspecto: String?,
        catalogo: JuegoCatalogo? = nil
    ) -> (nombre: String, esFps: Bool, lista: Bool,
          overlay: String?)? {
        func fila(_ nombre: String)
            -> (nombre: String, overlay: String?, lista: Bool)? {
            overlays.variantes.first(where: { $0.nombre == nombre })
        }
        if let limiteFps, limiteFps > 0 {
            if let v = catalogo?.variantes.first(where: {
                $0.etiqueta == "\(limiteFps)fps"
            }), let fps = fila(v.nombre) {
                return (fps.nombre, true, fps.lista, fps.overlay)
            }
            if catalogo == nil || catalogo?.variantes.isEmpty == true,
               let fps = fila("\(limiteFps)") {
                return (fps.nombre, true, fps.lista, fps.overlay)
            }
        }
        if let relacionAspecto, relacionAspecto != "16:9" {
            if let v = catalogo?.variantes.first(where: {
                $0.etiqueta == relacionAspecto
            }), let aspecto = fila(v.nombre) {
                return (aspecto.nombre, false, aspecto.lista,
                        aspecto.overlay)
            }
            if catalogo == nil || catalogo?.variantes.isEmpty == true {
                let digitos = relacionAspecto
                    .replacingOccurrences(of: ":", with: "")
                if let aspecto = fila(digitos) {
                    return (aspecto.nombre, false, aspecto.lista,
                            aspecto.overlay)
                }
            }
        }
        return nil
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
        let spec = ModKits.recortarJava(valor)
        guard !spec.isEmpty, !spec.utf8.contains(0) else { return nil }
        let minusculas = minusculasASCII(spec)
        if minusculas.hasPrefix("nsp:") {
            // Cada archivo se rebasa por su nombre contra lo
            // escaneado; el que no aparezca queda tal cual y la
            // validación de preparar lo nombra en español.
            let partes = spec.dropFirst(4)
                .split(separator: "|", omittingEmptySubsequences: false)
                .map(String.init)
            guard (1...2).contains(partes.count),
                  partes.allSatisfy({ !$0.isEmpty }) else { return nil }
            let resueltas = partes.map {
                rebasarVolcado($0, juego: juego,
                               carpetaJuegos: carpetaJuegos) ?? $0
            }
            return "nsp:" + resueltas.joined(separator: "|")
        }
        if minusculas.hasPrefix("nup:")
            || minusculas.hasPrefix("xci:") {
            // No es una forma que el host monte: tal cual
            // bloqueaba los demás candidatos y arrancaba
            // contra una ruta inexistente. Se resuelve el
            // archivo que nombra, como una ruta guardada.
            return resolverSpec(String(spec.dropFirst(4)),
                                pack: pack, titleID: titleID,
                                carpetaJuegos: carpetaJuegos,
                                juego: juego)
        }
        if let rango = rangoMarcadorASCII(
            "nsp-direct.tsv:romfs", en: spec) {
            let rutaManifiesto = String(spec[..<rango.upperBound]
                .dropLast(":romfs".count))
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
            if let rango = rangoMarcadorASCII(marca, en: spec) {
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
        let minuscula = minusculasASCII(ruta)
        if minuscula.hasSuffix(".nup") { return ruta + ":base/romfs" }
        // Un NSP/XCI suelto se monta por el lector de
        // volcados (nsp:), no como carpeta RomFS.
        if minuscula.hasSuffix(".nsp")
            || minuscula.hasSuffix(".xci") {
            return "nsp:" + ruta
        }
        return ruta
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
        // Una ruta relativa pertenece al volcado o al pack, nunca
        // al directorio de trabajo incidental del proceso.
        guard !ruta.isEmpty, !ruta.utf8.contains(0),
              !ruta.split(separator: "/").contains("..") else { return nil }
        if ruta.hasPrefix("/"), fm.fileExists(atPath: ruta) { return ruta }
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
        guard !PartidasJuegoView.esEnlace(
                  URL(fileURLWithPath: ruta)),
              let datos = URL(fileURLWithPath: ruta)
                .datosSiNoPasaDe(1 << 20),
              let texto = String(data: datos, encoding: .utf8)
        else { return nil }
        var manifiesto = ManifiestoDirecto()
        var formatoOK = false
        for linea in ModKits.lineasFisicas(texto) {
            let campos = linea.split(separator: "\t",
                                     omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(
                    in: CharacterSet(charactersIn: "\r")) }
            guard campos.count >= 2 else { continue }
            switch campos[0] {
            case "format": formatoOK = campos[1] == "1"
            case "base":
                guard !campos[1].isEmpty else { return nil }
                manifiesto.base = campos[1]
            case "update":
                manifiesto.actualizacion = campos[1].isEmpty ? nil : campos[1]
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
        let fm = FileManager.default
        // La limpieza de abajo borra hijos que no sean
        // carpetas reales: si `aoc/` o `aoc/<title ID>` es un
        // enlace simbólico, enumeraba y borraba archivos del
        // destino (p. ej. la partida viva) y creaba allí los
        // enlaces DLC. Se monta en la primera carpeta real
        // disponible; si ninguna lo es, no se monta nada y
        // el motor recibe una carpeta vacía, no el enlace.
        var directorio: URL?
        for candidato in [
            base.appendingPathComponent(
                "aoc/\(titleID)", isDirectory: true),
            base.appendingPathComponent(
                "aoc-real/\(titleID)", isDirectory: true),
        ] where !PartidasJuegoView.esEnlace(
                    candidato.deletingLastPathComponent())
                && !PartidasJuegoView.esEnlace(candidato) {
            try? fm.createDirectory(
                at: candidato, withIntermediateDirectories: true)
            var esCarpeta: ObjCBool = false
            if fm.fileExists(atPath: candidato.path,
                             isDirectory: &esCarpeta),
               esCarpeta.boolValue,
               !PartidasJuegoView.esEnlace(candidato) {
                directorio = candidato
                break
            }
        }
        guard let directorio else {
            resultado.saltados.append(
                "DLC: la carpeta de montaje no es una carpeta "
                + "real (enlace o archivo); no se montó ningún DLC")
            return resultado
        }
        resultado.directorio = directorio
        // Enlaces/archivos de arranques anteriores fuera; una
        // carpeta real `<índice>` se respeta (es una forma válida
        // de montar y puede ser del jugador).
        var carpetasReales: Set<String> = []
        if let listado = hijosSuperficiales(
            directorio, maximo: 4096) {
            if listado.truncado {
                // Enlaces viejos más allá del tope pueden
                // quedar montados: se dice, no se finge
                // una limpieza completa.
                resultado.saltados.append(
                    "DLC: la carpeta de montaje trae más de "
                    + "4096 entradas; algún enlace viejo puede "
                    + "seguir montado")
            }
            for hijo in listado.hijos {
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
        } else {
            // Sin listado no se sabe qué enlaces viejos
            // quedan montados: seguir creaba enlaces
            // encima (o fallaba «sin DLC») con un DLC
            // retirado aún montado por el host. No se
            // monta nada y el motor recibe la carpeta
            // vacía (r30).
            resultado.directorio = nil
            resultado.saltados.append(
                "DLC: no se pudo leer la carpeta de montaje; "
                + "no se montó ningún DLC")
            return resultado
        }
        // Filas «índice \t especificación» de este build.
        // De un pack enlazado no se leen (r28, como romfs):
        // sus filas montarían DLC de otra carpeta; el
        // manifiesto del trabajo sigue valiendo abajo.
        var filas: [(indice: Int, spec: String)] = []
        let packReal = packSinEnlaces(pack)
        if !packReal {
            resultado.saltados.append(
                "DLC: el pack es un enlace simbólico (o lo es "
                + "packs/ o Peanuts/); no se montó ningún DLC "
                + "de sus filas")
        }
        let aocTxt = pack.appendingPathComponent("aoc.txt")
        // aoc.txt enlazado, enorme o no UTF-8: antes
        // quedaba en cero filas sin decirlo y sin caer a
        // las filas aoc de pack.tsv (r29).
        let textoAoc = packReal
            && !PartidasJuegoView.esEnlace(aocTxt)
            ? aocTxt.datosSiNoPasaDe(1 << 20)
                .flatMap { String(data: $0, encoding: .utf8) }
            : nil
        if packReal, fm.fileExists(atPath: aocTxt.path),
           textoAoc == nil {
            resultado.saltados.append(
                "DLC: aoc.txt del pack no se pudo leer "
                + "(enlace, demasiado grande o no es texto); "
                + "se usan las filas de pack.tsv")
        }
        if let textoAoc {
            for linea in ModKits.lineasFisicas(textoAoc) {
                let campos = linea.split(separator: "\t", maxSplits: 1,
                      omittingEmptySubsequences: false)
                if campos.count == 2, let indice = Int(campos[0]) {
                    filas.append((indice, ModKits.recortarJava(
                        String(campos[1]))))
                }
            }
        } else if packReal {
            for valor in filasPackTSV(pack: pack, clave: "aoc") {
                let campos = valor.split(separator: "\t", maxSplits: 1,
                      omittingEmptySubsequences: false)
                if campos.count == 2, let indice = Int(campos[0]) {
                    filas.append((indice, ModKits.recortarJava(
                        String(campos[1]))))
                }
            }
        }
        // Primera fila por índice y spec acotada: miles de
        // duplicados en 1 MiB reintentaban el mismo enlace
        // y acumulaban mensajes con la spec entera.
        var indicesVistos: Set<Int> = []
        filas = filas.filter {
            (1...2000).contains($0.indice)
                && indicesVistos.insert($0.indice).inserted
        }.map { ($0.indice, textoAcotado($0.spec, maximo: 4096)) }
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
            let minusculas = minusculasASCII(spec)
            if minusculas.contains("nsp-direct.tsv:aoc/"),
               let archivo = manifiesto?.aoc[indice] {
                destino = rebasarVolcado(archivo, juego: juego,
                                         carpetaJuegos: carpetaJuegos)
                nombreEnlace = "\(indice).nsp"
            } else if minusculas.hasPrefix("nsp:"),
                      let rango = rangoMarcadorASCII("|aoc/", en: spec) {
                let archivo = String(spec[spec.index(spec.startIndex,
                                                      offsetBy: 4)
                                          ..<rango.lowerBound])
                destino = rebasarVolcado(archivo, juego: juego,
                                         carpetaJuegos: carpetaJuegos)
                nombreEnlace = "\(indice).nsp"
            } else if let rango = rangoMarcadorASCII(":addon/", en: spec) {
                let archivo = String(spec[..<rango.lowerBound])
                destino = resolverRuta(archivo, pack: pack,
                                       titleID: titleID,
                                       carpetaJuegos: carpetaJuegos,
                                       juego: juego)
                nombreEnlace = destino.map(minusculasASCII)?.hasSuffix(".nsp")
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
                    let ext = minusculasASCII(
                        URL(fileURLWithPath: resuelta).pathExtension)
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
        for nombre in carpetasReales.sorted(by: antesUTF16) {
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
    /// Solo una orden manual fija la visibilidad durante la partida.
    /// Sin ella, la píldora sigue los cambios del menú en vivo.
    private(set) static var overlayManual: Bool?
    /// Último DM_COOP de las líneas del jugador en
    /// este arranque (nil sin línea manual). Si no
    /// empieza por «auto» —«automatic» cuenta, es
    /// startsWith en el original— cancela el ready:
    /// sin pestaña Jugadores ni anuncio de sala,
    /// aunque el armado/ready emitieran auto/join
    /// antes (la línea manual va después y gana).
    private(set) static var coopManual: String?
    static var coopManualCancelaLocal: Bool {
        coopManual.map { !$0.hasPrefix("auto") } ?? false
    }
    /// PN_AMIIBO/PN_COMPANION efectivos de este
    /// arranque (última línea del env del jugador,
    /// valor crudo: el motor compara «1»/«off»
    /// exactos, un « 1» no enciende amiibo). La
    /// pestaña amiibo y el panel companion del
    /// juego en marcha leen esto, no el
    /// interruptor: un manual manda sobre el
    /// toggle y cambiar la elección en el menú
    /// es para el próximo arranque, no esconde
    /// el soporte de la partida en curso (r80).
    private(set) static var amiiboEnArranque: String?
    private(set) static var companionEnArranque: String?

    /// Líneas Local del arranque (ready incluido,
    /// r79) y su consumo diferido. Asegura el
    /// idJugador antes de pedirlas —un ready sin ID
    /// válido caería al Uid fijo compartido— y pasa
    /// la fila localPlay tal cual (ausente = "").
    /// Consumir solo con líneas emitidas y armado
    /// casado con ESTE juego: el ready de un juego
    /// no consume el armado ajeno ni limpia su
    /// sala preparada/anuncio (consumirArmado
    /// limpia el estado global), y un armado que
    /// no emitió (sin casar) queda para reintentar
    /// dentro de su vigencia.
    static func lineasLocal(tienda: Tienda,
                            juego: JuegoBiblioteca)
        -> (lineas: [String], consumir: () -> Void) {
        if !LocalRed.idJugadorValido(
            tienda.superficie.local.idJugador) {
            tienda.superficie.local.idJugador =
                LocalRed.idJugadorNuevo()
        }
        let local = tienda.superficie.local
        let lineas = LocalRed.lineasEntornoArmado(
            local: local,
            trucos: tienda.superficie.trucos,
            juegoID: juego.id,
            localPlay: juego.catalogo.localPlay,
            consumirAlEmitir: false)
        let consumir = {
            guard !lineas.isEmpty else { return }
            let armado = (local.salaPreparada
                && LocalRed.anfitrionArmado(
                    titleID: juego.id))
                || (local.rol == "unirse"
                    && LocalRed.hayUnionArmada(
                        titleID: juego.id,
                        endpointTexto: local.endpointUnion))
            if armado {
                LocalRed.consumirArmado(titleID: juego.id)
            }
        }
        return (lineas, consumir)
    }

    static func preparar(juego: JuegoBiblioteca,
                         carpetaJuegos: URL?,
                         envTxt: String,
                         ajustesGlobales: AjustesApp? = nil,
                         lineasLocal: [String] = [],
                         consumirLocal: () -> Void = {})
        -> Resultado {
        // Un juego por proceso: preparar un segundo encima
        // del ya preparado corrompía el estado del host y
        // la ventana enseñaba un juego con el motor en otro.
        if let enMarcha = juegoEnMarchaID {
            return Resultado(
                correcto: false,
                mensaje: enMarcha == juego.id
                    ? "«\(juego.catalogo.nombre)» ya está preparado en este proceso."
                    : "Ya hay un juego preparado en este proceso: cierra Peanuts y ábrelo de nuevo para jugar a otro.")
        }
        let titleID = juego.catalogo.titleID
        RutasJuego.prepararCarpetasVisibles()
        guard let base = RutasJuego.base,
              let pack = RutasJuego.pack(titleID: titleID) else {
            return Resultado(correcto: false,
                             mensaje: "No se encontró la carpeta de la app "
                                 + "donde vive el juego construido.")
        }
        // Pack enlazado no arranca (r28): las piezas ya
        // salían nil (archivoEnPack) y el host rechazaba
        // por profile.bin ausente, un motivo que no decía
        // la causa; y montarAOC ya había creado enlaces
        // con filas del pack apuntado. Un pack ausente
        // (juego listo por su .nup) no es un enlace y
        // sigue su vía de siempre.
        guard RutasJuego.packSinEnlaces(pack) else {
            return Resultado(correcto: false,
                             mensaje: "El pack de «\(juego.catalogo.nombre)» "
                                 + "es un enlace simbólico (o lo es "
                                 + "packs/ o Peanuts/ en Archivos), así "
                                 + "que no se ha arrancado: el juego "
                                 + "construido tiene que ser una carpeta "
                                 + "de verdad en Archivos › Peanuts › "
                                 + "packs. Quita el enlace, deja la "
                                 + "carpeta real o construye de nuevo.")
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
            juego: juego.ajustes, catalogo: juego.catalogo,
            global: global, hzPantalla: hz)
        // Overlays del pack (filas scene_res/variant/ui_shape):
        // el packer los dejaba en el pack y el launcher no
        // los consumía, así que la escena elegida, la UI a
        // otra forma y el código+RomFS de la variante nunca
        // corrían. Orden del original (GameActivity): la
        // variante primero (su código necesita su RomFS),
        // después los mods, la escena y por último la UI;
        // una línea DM_ROMFS_OVERLAY manual del jugador gana
        // entera y no se compone nada encima.
        var notasPack: [String] = []
        var lineaOverlayPack: String?
        func ultimoValor(_ clave: String,
                         en textos: [String],
                         recortarValor: Bool = true)
            -> String? {
            var encontrado: String?
            for texto in textos {
                // Solo \n: el env ya viene unido por \n y
                // un U+2028 dentro de un valor manual no
                // es otra línea DM_PATCH_VARIANT (r54).
                for linea in texto.split(
                    separator: "\n",
                    omittingEmptySubsequences: false) {
                    // trim() de Java (r69): un valor con
                    // NBSP alrededor no es la variante/
                    // overlay que el motor lee, y con
                    // .whitespaces se reconocía aquí.
                    let limpia = ModKits.recortarJava(
                        String(linea))
                    if limpia.hasPrefix(clave + "=") {
                        let crudo = String(limpia.dropFirst(
                            clave.count + 1))
                        encontrado = recortarValor
                            ? ModKits.recortarJava(crudo)
                            : crudo
                    }
                }
            }
            return encontrado
        }
        var descartarVariante = false
        do {
            // Los archivos o enlaces pueden haber cambiado en Archivos
            // sin cambiar el tamaño ni la fecha de pack.tsv.
            let overlays = RutasJuego.overlaysPack(
                titleID: titleID, usarCache: false)
            // Variante efectiva: la manual (catálogo, env.txt,
            // entorno extra o env del juego, en envTxt) manda;
            // sin ella dispara el límite/aspecto elegido.
            var varianteOverlay: String?
            let manualVariante = ultimoValor(
                "DM_PATCH_VARIANT", en: [envTxt])
            // El fps/aspecto manual del jugador va tras
            // las líneas amables y gana: la variante que
            // dispara sigue a ese valor efectivo, no a la
            // elección de la página. Sin esto, un
            // DM_FPS_LIMIT=30 manual viejo en Animal
            // Crossing arrancaba su variante 60 (defecto
            // de r23) paceada a 30, y un manual a 60 con
            // elección 30 no la disparaba nunca.
            // Una línea manual vacía quita la clave al
            // arrancar (ArranqueHost: KEY= deshace la línea
            // amable) y una inválida la pisa con un valor
            // que el lector no pacea: en ambos casos la
            // variante/UI no debe seguir al valor amable
            // como si la línea no existiera.
            let lineaManualLimite = ultimoValor(
                "DM_FPS_LIMIT", en: [envTxt])
            // Como atoi del host: «60fps» pacea a 60 y la
            // variante de fps debe seguir a ese valor, no
            // quedarse sin disparar por no ser un Int.
            let manualLimite = lineaManualLimite.flatMap {
                texto -> Int? in
                var resto = Substring(texto)
                var signo = 1
                if resto.hasPrefix("-") {
                    signo = -1
                    resto = resto.dropFirst()
                } else if resto.hasPrefix("+") {
                    resto = resto.dropFirst()
                }
                // Solo dígitos ASCII: con isNumber, «60²» daba
                // el prefijo entero, Int() fallaba y el límite
                // manual se leía como ausente, mientras el
                // motor (atoi) lee 60 (r50).
                let digitos = resto.prefix {
                    $0.isASCII && $0.isNumber
                }
                guard !digitos.isEmpty,
                      let valor = Int(digitos) else { return nil }
                return signo * valor
            }
            let lineaManualAspecto = ultimoValor(
                "DM_VK_PICTURE_ASPECT", en: [envTxt])
            let manualAspecto = lineaManualAspecto.flatMap {
                $0.range(of: "^[1-9][0-9]{0,2}:[1-9][0-9]{0,2}\\z",
                         options: .regularExpression) != nil
                    ? $0 : nil
            }
            let aspectoEfectivo = lineaManualAspecto != nil
                ? manualAspecto
                : juego.catalogo.relacionAspectoValida(
                    juego.ajustes.relacionAspecto)
            if let manualVariante {
                if !manualVariante.isEmpty,
                   let fila = overlays.variantes.first(
                       where: { $0.nombre == manualVariante }) {
                    if fila.lista {
                        varianteOverlay = fila.overlay
                        // La de fps va a un fotograma por tick
                        // de pantalla, como el original; una
                        // línea suya del jugador va después y
                        // gana.
                        let esDeFps = juego.catalogo.variantes
                            .contains(where: {
                                $0.nombre == fila.nombre
                                    && $0.etiqueta.hasSuffix("fps")
                            }) || Int(fila.nombre) != nil
                        if esDeFps,
                           ultimoValor("DM_PRESENT_INTERVAL",
                                       en: [envTxt]) == nil {
                            previas.append(
                                "DM_PRESENT_INTERVAL=display")
                        }
                    } else {
                        // El loader también lee DM_PATCH_VARIANT. Sin
                        // borrarlo aún cargaría el módulo incompleto.
                        descartarVariante = true
                        notasPack.append(
                            "La variante «\(manualVariante)» del "
                            + "pack está incompleta (falta código "
                            + "o RomFS): arranca el "
                            + "código normal, construye de nuevo.")
                    }
                } else if !manualVariante.isEmpty {
                    // Manual que el pack no declara: el
                    // loader lo descartaba con el log en
                    // rojo y aquí no se decía nada (r29).
                    descartarVariante = true
                    notasPack.append(
                        "Tu DM_PATCH_VARIANT=\(manualVariante) "
                        + "no es una variante de este pack: "
                        + "arranca el código normal.")
                }
            } else if let disparada = RutasJuego
                .varianteDisparada(
                    overlays: overlays,
                    // La variante sigue al límite que corre
                    // en esta pantalla (fpsModeAtStart
                    // capado del original): un 120 guardado
                    // en 60 Hz dispara la de 60, no la de
                    // 120 (r63).
                    limiteFps: JuegoCatalogo.capadoPantalla(
                        lineaManualLimite != nil
                            ? manualLimite
                            : juego.catalogo
                                .limiteFpsEfectivo(
                                    eleccion: juego.ajustes
                                        .limiteFps,
                                    global: global
                                        .limiteFpsGlobal),
                        hz: hz),
                    relacionAspecto: aspectoEfectivo,
                    catalogo: juego.catalogo) {
                if disparada.lista {
                    previas.append(
                        "DM_PATCH_VARIANT=\(disparada.nombre)")
                    if disparada.esFps,
                       ultimoValor("DM_PRESENT_INTERVAL", en: [envTxt]) == nil {
                        previas.append(
                            "DM_PRESENT_INTERVAL=display")
                    }
                    varianteOverlay = disparada.overlay
                    notasPack.append(
                        "Variante «\(disparada.nombre)» del pack "
                        + "en marcha (código y RomFS de la "
                        + "variante), por "
                        + (disparada.esFps
                           ? "el límite de fps efectivo."
                           : "la relación de aspecto efectiva."))
                } else {
                    notasPack.append(
                        "La variante «\(disparada.nombre)» del "
                        + "pack está incompleta (falta código "
                        + "o RomFS): arranca el juego "
                        + "tal cual, construye de nuevo.")
                    if disparada.esFps,
                       lineaManualLimite == nil {
                        // Sin su código, el límite de la
                        // variante dejaría el juego a otra
                        // velocidad: el del juego, como el
                        // Game owned del original. Con un
                        // límite manual expreso manda él,
                        // que va después en el env.
                        previas.append("DM_FPS_LIMIT=0")
                    }
                }
            }
            // Escena 3D elegida en la página del juego.
            var escenaOverlay: String?
            if let eleccion = juego.ajustes.escenaResolucion {
                if let escena = overlays.escenas.first(
                    where: { $0.nombre == eleccion }) {
                    escenaOverlay = escena.carpeta
                    notasPack.append(
                        "Escena 3D «\(eleccion)» del pack en "
                        + "el overlay de RomFS.")
                } else {
                    notasPack.append(
                        "La escena 3D «\(eleccion)» no está en "
                        + "este pack (construye de nuevo): la "
                        + "paleta del juego.")
                }
            }
            // UI a otra forma: solo con una relación de
            // aspecto efectiva distinta de 16:9 (la manual
            // gana a la de los ajustes), como
            // Pack.uiOverlay del original.
            var uiOverlay: String?
            // «screen» se resuelve a la forma real antes
            // de juzgar la UI (Pack.uiOverlay mira el
            // DM_VK_PICTURE_ASPECT emitido): con la
            // palabra cruda nunca entraba (r63).
            let aspectoUI = aspectoEfectivo == "screen"
                ? JuegoCatalogo.formaPantalla()
                : aspectoEfectivo
            if let uiForma = overlays.uiForma,
               let aspecto = aspectoUI {
                let lados = aspecto.split(separator: ":")
                    .compactMap { Double($0) }
                if lados.count == 2, lados[1] > 0,
                   abs(lados[0] / lados[1] - 16.0 / 9.0) > 0.01 {
                    uiOverlay = uiForma
                    notasPack.append(
                        "UI del pack a la forma \(aspecto) en "
                        + "el overlay de RomFS.")
                }
            }
            // Cadena final: variante, mods escenificados (su
            // línea ya va en el entorno extra), escena, UI.
            // Manual del jugador (cualquier carpeta que no
            // sea de mods-stage, o vacía) gana entera.
            let overlayEnEnv = ultimoValor(
                "DM_ROMFS_OVERLAY", en: [envTxt])
            var dirsMods: [String] = []
            var manualOverlay = false
            if let overlayEnEnv {
                let dirs = overlayEnEnv.split(separator: ":")
                    .map(String.init)
                    .filter { !$0.isEmpty }
                if !dirs.isEmpty, dirs.allSatisfy({
                    $0.contains("root/mods-stage/")
                }) {
                    dirsMods = dirs
                } else {
                    manualOverlay = true
                }
            }
            let delPack = [varianteOverlay, escenaOverlay,
                           uiOverlay].compactMap { $0 }
            if manualOverlay {
                if !delPack.isEmpty {
                    notasPack.append(
                        "Tu DM_ROMFS_OVERLAY manual manda: los "
                        + "overlays del pack (variante/escena/UI) "
                        + "no se añaden.")
                }
            } else if !delPack.isEmpty {
                var cadena: [String] = []
                for dir in [varianteOverlay].compactMap({ $0 })
                    + dirsMods
                    + [escenaOverlay, uiOverlay]
                        .compactMap({ $0 })
                where !cadena.contains(dir) {
                    cadena.append(dir)
                }
                lineaOverlayPack = "DM_ROMFS_OVERLAY="
                    + cadena.joined(separator: ":")
            }
        }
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
        guard RutasJuego.prepararSaves(
            titleID: titleID, usuarioID: usuario?.id,
            otrosUsuarios: superficie.usuarios.map(\.id)) != nil
        else {
            return Resultado(
                correcto: false,
                mensaje: "No se pudo preparar la carpeta de "
                    + "partidas de este usuario en "
                    + "Documents/Peanuts/saves (¿un archivo o "
                    + "enlace con ese nombre, sin espacio, o la "
                    + "partida antigua no se pudo copiar entera?). "
                    + "No se ha arrancado: jugar así sería jugar "
                    + "sin poder guardar o pisar la partida "
                    + "anterior. Libera espacio, revisa esa "
                    + "carpeta en Archivos y vuelve a jugar.")
        }
        let savesURL = RutasJuego.saves(titleID: titleID) ?? base
        let lineasUsuario = lineasEntornoUsuario(superficie: superficie,
                                                 activo: usuario)
        // La cadena compuesta va tras el envTxt (pisa la
        // línea de solo-mods del entorno extra con la misma
        // cadena más los overlays del pack en su orden) y
        // antes de las líneas de usuario.
        let partesEnv = [previas.joined(separator: "\n"), envTxt,
                         descartarVariante ? "DM_PATCH_VARIANT=" : "",
                         lineaOverlayPack ?? "",
                         lineasUsuario.joined(separator: "\n")]
            .filter { !$0.isEmpty }
        let envFinal = partesEnv.joined(separator: "\n")
        // juegoEnMarchaID se fija solo si el host acepta:
        // antes un fallo dejaba un juego «en marcha» falso
        // y bloqueaba cualquier otro intento.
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
        let programasTexto = RutasJuego.archivoEnPack(
            titleID: titleID, nombre: "programs.bin")
            .map { $0.path as NSString }

        // Las NSString viven durante la llamada; ArranqueHost copia todo.
        var textos: [NSString] = [
            titleID as NSString,
            pack.path as NSString,
            romfs as NSString,
            savesURL.path as NSString,
            base.appendingPathComponent("temp/\(titleID)").path as NSString,
            base.appendingPathComponent("root").path as NSString,
            // Sin montaje (pack ausente o carpeta de montaje
            // enlazada) el motor recibe una carpeta vacía
            // propia, nunca la ruta enlazada de `aoc/`.
            (aoc.directorio
                ?? base.appendingPathComponent(
                    "aoc-vacio/\(titleID)")).path as NSString,
            pack.appendingPathComponent("msl").path as NSString,
            base.appendingPathComponent("home").path as NSString,
            NSTemporaryDirectory() as NSString,
            base.appendingPathComponent("logs/\(titleID)-log.txt").path as NSString,
            base.path as NSString,
            envFinal as NSString,
        ]
        if let perfilTexto { textos.append(perfilTexto) }
        if let semillaTexto { textos.append(semillaTexto) }
        if let programasTexto { textos.append(programasTexto) }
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
        params.ruta_programas = programasTexto?.utf8String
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
        // fonts/ enlazada: reponer standard.ttf escribía
        // en la carpeta apuntada y el motor leía las
        // fuentes de allí (r28, misma clase que packs/).
        guard !PartidasJuegoView.esEnlace(carpetaFuentes) else {
            return Resultado(
                correcto: false,
                mensaje: "La carpeta fonts/ de los datos de la "
                    + "app es un enlace simbólico, así que no "
                    + "se ha arrancado: sin la fuente "
                    + "standard.ttf en una carpeta de verdad el "
                    + "juego se cierra al abrir un menú. Quita "
                    + "el enlace y vuelve a jugar.")
        }
        try? FileManager.default.createDirectory(
            at: carpetaFuentes, withIntermediateDirectories: true)
        let destinoFuente = carpetaFuentes
            .appendingPathComponent("standard.ttf")
        if let origen = Bundle.main.url(forResource: "standard",
                                        withExtension: "ttf"),
           let datos = try? Data(contentsOf: origen) {
            // Comparar con tope: una standard.ttf enorme
            // puesta a mano en fonts/ se cargaba entera en
            // cada arranque para ver que difería.
            if PartidasJuegoView.esEnlace(destinoFuente)
                || destinoFuente.datosSiNoPasaDe(datos.count) != datos {
                // Sin try? silencioso: si la copia fallaba
                // (sin espacio, fonts/ enlace a carpeta sin
                // permiso) se arrancaba igual y el motor
                // caía por el tipo 0 vacío que el comentario
                // de arriba documenta, sin motivo visible.
                do {
                    try datos.write(to: destinoFuente,
                                    options: .atomic)
                } catch {
                    return Resultado(
                        correcto: false,
                        mensaje: "No se pudo dejar la fuente "
                            + "standard.ttf en fonts/: libera "
                            + "espacio y vuelve a jugar. Sin esa "
                            + "fuente el juego se cierra al abrir "
                            + "un menú.")
                }
            }
        } else if ((try? destinoFuente.resourceValues(
                        forKeys: [.fileSizeKey]))?.fileSize ?? 0) == 0 {
            // Ni en el bundle ni puesta a mano: arrancar es
            // el mismo cierre sin motivo.
            return Resultado(
                correcto: false,
                mensaje: "Falta la fuente standard.ttf (ni en "
                    + "la app ni en fonts/): sin ella el juego "
                    + "se cierra al abrir un menú, así que no "
                    + "se ha arrancado.")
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
        let mensaje = textoDeBufferC(error)
        if codigo == PN_ARRANQUE_OK {
            switch ultimoValor("DM_OVERLAY", en: [envTxt]) {
            case "0": overlayManual = false
            case "1": overlayManual = true
            default: overlayManual = nil
            }
            coopManual = ultimoValor("DM_COOP", en: [envTxt])
            amiiboEnArranque = ultimoValor(
                "PN_AMIIBO", en: [envTxt],
                recortarValor: false)
            companionEnArranque = ultimoValor(
                "PN_COMPANION", en: [envTxt],
                recortarValor: false)
            juegoEnMarchaID = juego.id
            // El armado Local se consume solo ahora: si
            // preparar fallaba antes (JIT, RomFS, fuente,
            // host), ya estaba consumido y el reintento
            // arrancaba sin sala ni unión.
            consumirLocal()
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
            for nota in notasPack {
                nota.withCString { pn_arranque_nota($0) }
            }
        }
        // Sin motivo del host, la alerta salía vacía y
        // no decía ni que no arrancó ni qué hacer.
        return Resultado(
            correcto: codigo == PN_ARRANQUE_OK,
            mensaje: mensaje.isEmpty && codigo != PN_ARRANQUE_OK
                ? "El juego no pudo arrancar y el motor no "
                  + "devolvió el motivo (código \(codigo)). "
                  + "No se ha consumido la sala ni la unión "
                  + "armada: vuelve a tocar Jugar; si se repite, "
                  + "comparte el registro desde Ayuda."
                : mensaje)
    }

    /// Acceso de seguridad de prod.keys, abierto durante todo el
    /// proceso (el host lee las claves al montar el RomFS/DLC
    /// directo, como el fd que Android mantiene).
    private static var accesoClaves: (marca: Data, url: URL)?

    /// prod.keys del jugador (bookmark de la configuración
    /// inicial) si existe hoy; nil si no hay o ya no está.
    private static func resolverClaves() -> URL? {
        guard let tienda = Tienda.compartida,
              let marca = tienda.configuracion.bookmarkClaves
        else { return nil }
        // La caché va ligada al bookmark vigente: elegir
        // otro prod.keys en Importar cambiaba el guardado
        // pero el arranque directo seguía con el acceso
        // viejo abierto hasta reiniciar la app, si el
        // archivo anterior aún existía (r55).
        if let accesoClaves, accesoClaves.marca == marca,
           FileManager.default.fileExists(
               atPath: accesoClaves.url.path) {
            return accesoClaves.url
        }
        var caducado = false
        guard let url = try? URL(resolvingBookmarkData: marca,
                                 options: [.withoutUI],
                                 relativeTo: nil,
                                 bookmarkDataIsStale: &caducado)
        else { return nil }
        // El acceso se abre ANTES de mirar si existe: fuera
        // del contenedor, fileExists sin acceso dice que no
        // existe aunque el bookmark sea bueno (como en el
        // resolver del constructor), y jugar directo de
        // NSP/XCI pedía «añade tus claves en Importar» con
        // las claves ya añadidas. Queda abierto todo el
        // proceso, como la carpeta de juegos.
        let abierto = url.startAccessingSecurityScopedResource()
        guard FileManager.default.fileExists(atPath: url.path)
        else {
            if abierto { url.stopAccessingSecurityScopedResource() }
            return nil
        }
        // Caducado: se refresca el bookmark guardado, como
        // el de la carpeta de juegos, en vez de resolver la
        // ruta vieja en cada arranque. El refresco abre y
        // cierra su propio acceso: se cierra el de arriba
        // antes y se reabre el que queda para el proceso.
        var marcaVigente = marca
        if caducado {
            if abierto { url.stopAccessingSecurityScopedResource() }
            if let nueva = tienda.bookmark(de: url) {
                tienda.configuracion.bookmarkClaves = nueva
                marcaVigente = nueva
            }
            _ = url.startAccessingSecurityScopedResource()
        }
        accesoClaves = (marcaVigente, url)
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
              limpio.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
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
              // Mismo tope que la Tienda (64 MiB): sin él un
              // estado enorme se cargaba entero al arrancar.
              let datos = base
                .appendingPathComponent("peanuts-estado.json")
                .datosSiNoPasaDe(64 << 20),
              !ValorJSON.anidamientoExcesivo(datos),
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
              let datos = base
                .appendingPathComponent("peanuts-estado.json")
                .datosSiNoPasaDe(64 << 20),
              !ValorJSON.anidamientoExcesivo(datos),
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
    @Environment(\.dismiss) private var cerrar
    @Environment(\.scenePhase) private var faseEscena
    @State private var faseAnterior: ScenePhase = .active
    @State private var textoTermico = ""
    /// Pausa manual del menú de sesión (ver EnJuegoRealView).
    @State private var pausado = false

    var body: some View {
        ZStack {
            ControladorJuego()
            if let juegoID = ArranqueJuego.juegoEnMarchaID {
                EnJuegoRealView(juegoID: juegoID, pausado: $pausado)
            } else {
                // Sin juego en marcha no hay menú de sesión
                // que parar y la pantalla completa no se
                // cierra deslizando: la etiqueta de «no está
                // preparado» era un callejón sin salida y
                // solo quedaba matar la app (r87).
                VStack {
                    HStack {
                        Button("Cerrar") { cerrar() }
                            .font(.headline).foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(.black.opacity(0.55),
                                        in: Capsule())
                            .frame(minWidth: 44, minHeight: 44)
                        Spacer()
                    }
                    Spacer()
                }
                // La ventana ignora el área segura: a
                // 16 pt del borde el «Cerrar» caía bajo
                // la Dynamic Island en vertical y bajo
                // el recorte en horizontal (r92), como
                // los botones de borde de EnJuego.
                .padding(.top,
                         16 + AreaSeguraVentana.insets.top)
                .padding(.leading,
                         16 + AreaSeguraVentana.insets.leading)
                .padding(.trailing,
                         16 + AreaSeguraVentana.insets.trailing)
            }
        }
            .ignoresSafeArea()
            .statusBarHidden(true)
            .persistentSystemOverlays(.hidden)
            .onChange(of: faseEscena) { _, nueva in
                // Como el SceneDelegate de main.m: 0 resign, 1 fondo,
                // 2 primer plano, 3 activa. SwiftUI pasa
                // fondo -> inactive -> active; ese inactive es el 2.
                let veniaDeFondo = faseAnterior == .background
                switch nueva {
                case .background:
                    pn_arranque_evento_foco(1)
                case .inactive:
                    pn_arranque_evento_foco(veniaDeFondo ? 2 : 0)
                case .active:
                    pn_arranque_evento_foco(3)
                @unknown default:
                    break
                }
                // Con la pausa manual puesta, volver a primer
                // plano deshacía media pausa: el foco 2 reabre
                // la puerta gráfica (dm_gfx_suspend(0)) y el 3
                // devuelve el foco y la película al juego,
                // mientras la interfaz seguía diciendo
                // «Pausa» y el reloj de tiempo jugado parado.
                // Los hilos guest y el reloj seguían congelados
                // por sus motivos propios, pero el juego recibía
                // foco en plena pausa. Se reaplica la pausa
                // entera tras el evento de foco; sus
                // interruptores son booleanos y repetirla no
                // cambia nada más.
                // «Pausa al volver» (r72): nadie lo leía y
                // al volver de segundo plano el juego
                // seguía solo aunque viniera encendido
                // (su defecto). Se pausa como a mano,
                // reloj incluido, antes de reaplicar.
                if veniaDeFondo, nueva == .inactive,
                   !pausado,
                   tienda.biblioteca.first(
                       where: {
                           $0.id == ArranqueJuego
                               .juegoEnMarchaID
                       })?.ajustes.pausaAlVolver == true {
                    pausado = true
                    TiempoJugado.compartido.pausar()
                }
                if pausado, nueva == .active
                    || (nueva == .inactive && veniaDeFondo) {
                    PuenteMotor.pausar()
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
