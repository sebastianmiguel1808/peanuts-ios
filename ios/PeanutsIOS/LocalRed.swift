import CryptoKit
import Darwin
import Foundation

/// Peanuts Local de verdad, traducción de `local/RoomTxt.java`,
/// `local/RoomCode.java`, `local/PlayerId.java`,
/// `local/RoomCompat.java`, `local/RoomBeacon.java`,
/// `local/RoomBrowser.java` y `local/ModsFingerprint.java` del
/// original 0.2.3. El protocolo no se inventa:
///
/// - La sala se anuncia por DNS-SD `_peanuts-local._tcp` con el
///   registro TXT v1 del original (v/t/b/m/n/c/p/d). En Android lo
///   registra NsdManager sin ligar el puerto; en iOS
///   `NetService.publish` hace lo mismo (el puerto de control,
///   47600, lo escucha el módulo coop del motor, no la app).
/// - Las salas cercanas se buscan por Bonjour y se resuelven a su
///   IPv4; el endpoint elegido se pasa al motor
///   (`nxhost_peanuts_local_hosts`) y la sala en curso se lee de
///   `nxhost_peanuts_local_room`; expulsar es
///   `nxhost_peanuts_local_kick`. El transporte entre dispositivos
///   (TCP de control + UDP de datagramas, nn::ldn sobre IP) ya va
///   en el motor (`engine/peanuts/coop`), no en la app.
/// - El arranque armado escribe DM_COOP/DM_UID/DM_COOP_MODS/
///   DM_COOP_DISCOVERY=0 (`lineasEntorno`); ponerlas en el entorno
///   del juego es de quien arranca, antes de las líneas del
///   jugador, que ganan.
enum LocalRed {
    static let tipoServicio = "_peanuts-local._tcp"
    static let puertoPorDefecto = 47600
    static let sinMods = "0000000000000000"
    /// El Uid fijo del primer usuario (PlayerId.FIRST del original).
    static let primerUID = "78626c000000000153574e4154495645"

    // MARK: Registro TXT de la sala (RoomTxt, CONTRACT C3)

    struct SalaAnunciada: Identifiable, Equatable {
        var version: Int
        var titleID: String?
        var build: String?
        var mods: String
        var nombre: String
        var cuenta: Int
        var maximo: Int
        var puerto: Int
        var versionVisible: String?
        var servicio: String = ""
        var direccion: String = ""
        var id: String { servicio + "@" + direccion }
        var abierta: Bool { maximo > 0 }
        var llena: Bool { abierta && cuenta >= maximo }
    }

    /// Codifica el TXT como el original; nil si title ID o mods no
    /// son 16 hex o no queda nombre.
    static func codificarTXT(titleID: String, build: String?,
                             versionVisible: String?, mods: String,
                             apodo: String, cuenta: Int, maximo: Int,
                             puerto: Int) -> [String: String]? {
        guard titleID.range(of: "^[0-9A-Fa-f]{16}$",
                            options: .regularExpression) != nil,
              mods.range(of: "^[0-9A-Fa-f]{16}$",
                         options: .regularExpression) != nil
        else { return nil }
        let nombre = recortarUTF8(
            apodo.unicodeScalars.map {
                CharacterSet.controlCharacters.contains($0) ? " " : String($0)
            }.joined().trimmingCharacters(in: .whitespaces),
            maximoBytes: 32)
        guard !nombre.isEmpty else { return nil }
        let buildTexto: String
        if let build,
           build.range(of: "^[0-9A-Fa-f]{16,64}$",
                       options: .regularExpression) != nil {
            buildTexto = String(build.prefix(16)).lowercased()
        } else {
            buildTexto = "-"
        }
        let visibleTexto: String
        if let versionVisible,
           versionVisible.range(
               of: "^[0-9A-Za-z][0-9A-Za-z.]{0,15}$",
               options: .regularExpression) != nil {
            visibleTexto = versionVisible
        } else {
            visibleTexto = "-"
        }
        return [
            "v": "1",
            "t": titleID.uppercased(),
            "b": buildTexto,
            "m": mods.lowercased(),
            "n": nombre,
            // Como RoomTxt.encode y su propio decodificador:
            // cuenta recortada al máximo y máximo de sala
            // válido, o «-» (antes anunciaba «9/8» que el
            // otro lado rechazaba entero).
            "c": (1...8).contains(maximo)
                ? "\(min(max(cuenta, 0), maximo))/\(maximo)" : "-",
            // Un puerto fuera de rango (del motor o dañado)
            // no viaja en el TXT ni llega a Int32(puerto).
            "p": String((1...65535).contains(puerto)
                        ? puerto : puertoPorDefecto),
            "d": visibleTexto,
        ]
    }

    /// Lee un TXT de la red: todo lo que viene de fuera no es de
    /// fiar, cada campo se comprueba y lo que no encaja devuelve
    /// nil sin lanzar. Otra versión de protocolo conserva solo
    /// nombre y title ID.
    static func decodificarTXT(_ txt: [String: String]) -> SalaAnunciada? {
        // Como RoomTxt.decode: versión 1..9999 en dígitos,
        // nombre obligatorio limpio de 32 bytes en cualquier
        // versión, hex sin distinguir mayúsculas y «c»
        // obligatorio en v1.
        guard let v = txt["v"],
              v.range(of: "^[0-9]{1,4}$",
                      options: .regularExpression) != nil,
              let version = Int(v), version >= 1 else { return nil }
        let titleID = txt["t"].flatMap {
            $0.range(of: "^[0-9A-Fa-f]{16}$",
                     options: .regularExpression) != nil
                ? $0.uppercased() : nil
        }
        let nombreLimpio = (txt["n"] ?? "").unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0)
                ? " " : String($0)
        }.joined().trimmingCharacters(in: .whitespaces)
        guard !nombreLimpio.isEmpty,
              nombreLimpio.utf8.count <= 32 else { return nil }
        if version != 1 {
            return SalaAnunciada(
                version: version, titleID: titleID, build: nil,
                mods: sinMods, nombre: nombreLimpio,
                cuenta: 0, maximo: 0, puerto: puertoPorDefecto,
                versionVisible: nil)
        }
        guard let titleID,
              let modsCrudos = txt["m"],
              modsCrudos.range(of: "^[0-9A-Fa-f]{16}$",
                               options: .regularExpression) != nil,
              let puertoTexto = txt["p"],
              puertoTexto.range(of: "^[0-9]{1,5}$",
                                options: .regularExpression) != nil,
              let puerto = Int(puertoTexto),
              (1...65535).contains(puerto),
              txt["c"] != nil
        else { return nil }
        let mods = modsCrudos.lowercased()
        var build: String?
        if let b = txt["b"], b != "-" {
            guard b.range(of: "^[0-9A-Fa-f]{16}$",
                          options: .regularExpression) != nil
            else { return nil }
            build = b.lowercased()
        }
        var cuenta = 0
        var maximo = 0
        if let c = txt["c"], c != "-" {
            let partes = c.split(separator: "/").map(String.init)
            guard partes.count == 2,
                  let n = Int(partes[0]), let m = Int(partes[1]),
                  n >= 0, m >= 1, m <= 8, n <= m
            else { return nil }
            cuenta = n
            maximo = m
        }
        var visible: String?
        if let d = txt["d"], d != "-",
           d.range(of: "^[0-9A-Za-z][0-9A-Za-z.]{0,15}$",
                   options: .regularExpression) != nil {
            visible = d
        }
        return SalaAnunciada(
            version: 1, titleID: titleID, build: build, mods: mods,
            nombre: nombreLimpio, cuenta: cuenta, maximo: maximo,
            puerto: puerto, versionVisible: visible)
    }

    private static func recortarUTF8(_ texto: String,
                                     maximoBytes: Int) -> String {
        var salida = ""
        var bytes = 0
        for caracter in texto {
            let n = String(caracter).utf8.count
            if bytes + n > maximoBytes { break }
            salida.append(caracter)
            bytes += n
        }
        return salida
    }

    static func nombreServicioNuevo() -> String {
        String(format: "Peanuts-%08x", UInt32.random(in: 0...UInt32.max))
    }

    // MARK: Código de sala (RoomCode)

    private static let base32 = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")

    struct Endpoint: Equatable {
        let ip: UInt32
        let puerto: Int
        var direccion: String {
            "\((ip >> 24) & 0xFF).\((ip >> 16) & 0xFF)"
                + ".\((ip >> 8) & 0xFF).\(ip & 0xFF)"
        }
        var texto: String { "\(direccion):\(puerto)" }
    }

    private static func b32(_ valor: UInt64, _ caracteres: Int) -> String {
        var salida = ""
        var v = valor
        for _ in 0..<caracteres {
            salida = String(base32[Int(v & 31)]) + salida
            v >>= 5
        }
        return salida
    }

    static func codigoSala(ip: UInt32, puerto: Int) -> String? {
        guard (1...65535).contains(puerto) else { return nil }
        let codigo: String
        if ip >> 16 == 0xC0A8 {
            codigo = "C" + b32(UInt64(ip & 0xFFFF), 4)
        } else if ip >> 20 == 0xAC1 {
            codigo = "B" + b32(UInt64(ip & 0xFFFFF), 4)
        } else if ip >> 24 == 10 {
            codigo = "A" + b32(UInt64(ip & 0xFFFFFF), 5)
        } else {
            codigo = "D" + b32(UInt64(ip), 7)
        }
        return puerto == puertoPorDefecto
            ? codigo : codigo + b32(UInt64(puerto), 4)
    }

    /// Lee un código de sala o una dirección «a.b.c.d[:puerto]».
    static func endpoint(deCodigoOTexto texto: String) -> Endpoint? {
        let limpio = texto.trimmingCharacters(in: .whitespaces)
        if let endpoint = endpointDeDireccion(limpio) { return endpoint }
        var s = limpio.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "I", with: "1")
            .replacingOccurrences(of: "L", with: "1")
            .replacingOccurrences(of: "O", with: "0")
        guard let primera = s.first else { return nil }
        let cuerpo: Int
        let maximo: UInt64
        switch primera {
        case "C": cuerpo = 4; maximo = 1 << 16
        case "B": cuerpo = 4; maximo = 1 << 20
        case "A": cuerpo = 5; maximo = 1 << 24
        case "D": cuerpo = 7; maximo = 1 << 32
        default: return nil
        }
        guard s.count == 1 + cuerpo || s.count == 1 + cuerpo + 4
        else { return nil }
        s = String(s.dropFirst())
        func valor(_ trozo: String) -> UInt64? {
            var v: UInt64 = 0
            for caracter in trozo {
                guard let i = base32.firstIndex(of: caracter)
                else { return nil }
                v = v << 5 | UInt64(i)
            }
            return v
        }
        guard let v = valor(String(s.prefix(cuerpo))), v < maximo
        else { return nil }
        let ip: UInt32
        switch primera {
        case "C": ip = 0xC0A8_0000 | UInt32(v)
        case "B": ip = 0xAC10_0000 | UInt32(v)
        case "A": ip = 0x0A00_0000 | UInt32(v)
        default: ip = UInt32(v)
        }
        var puerto = puertoPorDefecto
        if s.count > cuerpo {
            guard let p = valor(String(s.dropFirst(cuerpo))),
                  p >= 1, p <= 65535 else { return nil }
            puerto = Int(p)
        }
        return Endpoint(ip: ip, puerto: puerto)
    }

    static func endpointDeDireccion(_ texto: String) -> Endpoint? {
        let partes = texto.split(separator: ":").map(String.init)
        guard partes.count == 1 || partes.count == 2 else { return nil }
        let octetos = partes[0].split(separator: ".").map(String.init)
        guard octetos.count == 4 else { return nil }
        var ip: UInt32 = 0
        for octeto in octetos {
            guard let n = UInt32(octeto), n <= 255,
                  String(n) == octeto else { return nil }
            ip = ip << 8 | n
        }
        var puerto = puertoPorDefecto
        if partes.count == 2 {
            guard let p = Int(partes[1]), (1...65535).contains(p)
            else { return nil }
            puerto = p
        }
        return Endpoint(ip: ip, puerto: puerto)
    }

    /// La IPv4 de esta Wi-Fi (en0), para el código de sala propio.
    static func ipLocal() -> UInt32? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let primera = interfaces
        else { return nil }
        defer { freeifaddrs(interfaces) }
        var actual: UnsafeMutablePointer<ifaddrs>? = primera
        var reserva: UInt32?
        while let interfaz = actual {
            defer { actual = interfaz.pointee.ifa_next }
            guard let direccion = interfaz.pointee.ifa_addr,
                  direccion.pointee.sa_family == sa_family_t(AF_INET)
            else { continue }
            let nombre = String(cString: interfaz.pointee.ifa_name)
            let ip = direccion.withMemoryRebound(
                to: sockaddr_in.self, capacity: 1) {
                UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
            }
            if nombre == "en0" { return ip }
            if reserva == nil, ip >> 24 != 127 { reserva = ip }
        }
        return reserva
    }

    // MARK: ID de jugador (PlayerId, DM_UID)

    static func idJugadorValido(_ texto: String) -> Bool {
        texto.range(of: "^[0-9a-f]{32}$",
                    options: .regularExpression) != nil
            && texto != primerUID
            && texto != String(repeating: "0", count: 32)
    }

    static func idJugadorNuevo() -> String {
        var id = ""
        repeat {
            id = (0..<16).map {
                _ in String(format: "%02x", UInt8.random(in: 0...255))
            }.joined()
        } while !idJugadorValido(id)
        return id
    }

    // MARK: Compatibilidad de una sala (RoomCompat)

    enum Compatibilidad {
        case bien, otroProtocolo, otroJuego, otraVersion
        case otrosMods, sinConstruir, llena
        var texto: String {
            switch self {
            case .bien: return "Abierta"
            case .otroProtocolo: return "Necesita un Peanuts más nuevo"
            case .otroJuego: return "Otro juego"
            case .otraVersion: return "Otra versión"
            case .otrosMods: return "Otros mods"
            case .sinConstruir: return "Construye el juego primero"
            case .llena: return "Llena"
            }
        }
    }

    static func compatibilidad(
        sala: SalaAnunciada, titleID: String, build: String?,
        mods: String, construido: Bool
    ) -> Compatibilidad {
        // Orden de RoomCompat: protocolo, juego, construido,
        // build, mods; llena al final (antes una sala llena
        // tapaba el «construye el juego primero»).
        if sala.version != 1 { return .otroProtocolo }
        if sala.titleID != titleID.uppercased() { return .otroJuego }
        if !construido || build == nil { return .sinConstruir }
        if let suya = sala.build, let mia = build,
           suya != String(mia.prefix(16)).lowercased() {
            return .otraVersion
        }
        if sala.mods != mods.lowercased() { return .otrosMods }
        if sala.llena { return .llena }
        return .bien
    }

    // MARK: Huella de mods (ModsFingerprint, DM_COOP_MODS)

    /// FNV-1a 64 de las líneas canónicas ordenadas; sin líneas, el
    /// valor de «nada activo». Las líneas las da quien conoce los
    /// archivos que el arranque lee (romfs/trucos/variante).
    static func huellaMods(lineas: [String]) -> String {
        guard !lineas.isEmpty else { return sinMods }
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for linea in lineas.sorted() {
            for byte in (linea + "\n").utf8 {
                h ^= UInt64(byte)
                h &*= 0x100_0000_01b3
            }
        }
        return String(format: "%016llx", h)
    }

    /// Líneas de trucos que corren para la huella, como
    /// ModsFingerprint: master siempre (con «Trucos
    /// activados») y los encendidos; clave = build (el stem
    /// del archivo fusionado), no el nombre del archivo
    /// importado, que en otro dispositivo puede ser otro.
    /// Palabras de código en mayúsculas cortadas a 8 dígitos.
    static func lineasTrucos(_ trucos: [TrucoJuego],
                             build: String? = nil,
                             trucosActivados: Bool = true) -> [String] {
        guard trucosActivados else { return [] }
        // Sin líneas repetidas: el mismo truco dos veces en
        // la lista es el mismo conjunto que corre.
        return Array(Set(trucos.compactMap { truco in
            let esMaster = truco.codigo?.hasPrefix("{master}") ?? false
            guard esMaster || truco.activado,
                  let codigo = truco.codigo, !codigo.isEmpty
            else { return nil }
            var palabras: [String] = []
            for linea in codigo.split(separator: "\n") {
                let trozos = linea.split(whereSeparator: {
                    $0 == " " || $0 == "\t" || $0 == "\r"
                }).map(String.init)
                guard !trozos.isEmpty, trozos.allSatisfy({
                    $0.count % 8 == 0
                        && $0.allSatisfy { $0.isHexDigit }
                }) else { continue }
                for trozo in trozos {
                    var resto = trozo.uppercased()
                    while !resto.isEmpty {
                        palabras.append(String(resto.prefix(8)))
                        resto = String(resto.dropFirst(8))
                    }
                }
            }
            guard !palabras.isEmpty else { return nil }
            // Clave canónica sin tabuladores ni saltos: una
            // clave con ellos rompía la línea de la huella y
            // dos dispositivos no coincidían nunca.
            let claveCruda: String
            if let build,
               build.range(of: "^[0-9A-Fa-f]{16,64}$",
                           options: .regularExpression) != nil {
                claveCruda = String(build.prefix(16)).uppercased()
            } else {
                claveCruda = (truco.nombreArchivo as NSString?)?
                    .deletingPathExtension.uppercased()
                    ?? truco.nombre
            }
            let clave = claveCruda.unicodeScalars.map {
                CharacterSet.controlCharacters.contains($0)
                    ? "_" : String($0)
            }.joined()
            return "k\t\(clave)\t"
                + ModKits.sha256Hex(
                    Data(palabras.joined(separator: " ").utf8))
        }))
    }

    /// Huella completa del próximo arranque, como
    /// ModsFingerprint: romfs de los mods activados (el
    /// primero en el orden gana cada ruta, sobre lo ya
    /// escenificado en root/mods-stage) + trucos que corren.
    /// Antes solo contaban los trucos y con otra clave: dos
    /// dispositivos con mods distintos se veían compatibles
    /// aquí y el módulo los rechazaba al unirse. Un archivo
    /// ilegible vale «unreadable», como el original.
    static func huellaActual(juegoID: String, mods: [ModJuego],
                             trucos: [TrucoJuego],
                             trucosActivados: Bool,
                             build: String?) -> String {
        var lineas = lineasTrucos(
            trucos.filter { $0.juegoID == juegoID },
            build: build, trucosActivados: trucosActivados)
        if let base = RutasJuego.base,
           PartidasJuegoView.componenteSeguro(juegoID) {
            var ganadas: Set<String> = []
            for mod in mods where mod.juegoID == juegoID
                && mod.activado
                && PartidasJuegoView.componenteSeguro(mod.id) {
                let romfs = base
                    .appendingPathComponent("root/mods-stage",
                                            isDirectory: true)
                    .appendingPathComponent(juegoID, isDirectory: true)
                    .appendingPathComponent(mod.id, isDirectory: true)
                    .appendingPathComponent("romfs", isDirectory: true)
                let enumerador = FileManager.default.enumerator(
                    at: romfs,
                    includingPropertiesForKeys: [.isRegularFileKey])
                while let hijo = enumerador?.nextObject() as? URL {
                    guard (try? hijo.resourceValues(
                        forKeys: [.isRegularFileKey]))?
                        .isRegularFile == true else { continue }
                    let relativo = String(hijo.path.dropFirst(
                        romfs.path.count + 1))
                    // La ruta ganada se compara como la monta
                    // el sistema de archivos: sin mayúsculas
                    // ni forma Unicode distinta.
                    guard ganadas.insert(relativo.lowercased()
                        .precomposedStringWithCanonicalMapping).inserted
                    else { continue }
                    lineas.append(
                        "r\t\(relativo)\t\(sha256Archivo(hijo))")
                }
            }
        }
        return huellaMods(lineas: lineas)
    }

    // Caché de hashes como ModsFingerprint.Hashes del
    // original (ruta, tamaño, fecha): la huella se pide en
    // cada fila de sala y en cada arranque, y rehashear un
    // romfs de gigas en LiveContainer es tiempo y memoria.
    private static let cerrojoHash = NSLock()
    private static var cacheHash: [String: String]?

    private static func sha256Archivo(_ url: URL) -> String {
        let valores = try? url.resourceValues(forKeys: [
            .fileSizeKey, .contentModificationDateKey])
        let claveCache = "\(url.path)\t\(valores?.fileSize ?? -1)\t"
            + "\(valores?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        let cacheable = !url.path.contains("\t")
            && !url.path.contains("\n")
        if cacheable {
            cerrojoHash.lock()
            if cacheHash == nil {
                cacheHash = [:]
                if let base = RutasJuego.base,
                   let texto = try? String(
                       contentsOf: base.appendingPathComponent(
                           "local-hash-cache.tsv"),
                       encoding: .utf8) {
                    for linea in texto.split(separator: "\n") {
                        let partes = linea.split(separator: "\t")
                            .map(String.init)
                        if partes.count == 4, partes[3].count == 64 {
                            cacheHash?[partes[..3].joined(
                                separator: "\t")] = partes[3]
                        }
                    }
                }
            }
            let guardado = cacheHash?[claveCache]
            cerrojoHash.unlock()
            if let guardado { return guardado }
        }
        guard let lector = try? FileHandle(forReadingFrom: url)
        else { return "unreadable" }
        defer { try? lector.close() }
        var hash = SHA256()
        do {
            while let trozo = try lector.read(upToCount: 1 << 16),
                  !trozo.isEmpty {
                hash.update(data: trozo)
            }
        } catch {
            return "unreadable"
        }
        let resultado = hash.finalize().map {
            String(format: "%02x", $0)
        }.joined()
        if cacheable, let base = RutasJuego.base {
            cerrojoHash.lock()
            cacheHash?[claveCache] = resultado
            let texto = (cacheHash ?? [:])
                .map { "\($0.key)\t\($0.value)" }
                .sorted().joined(separator: "\n") + "\n"
            try? FileManager.default.createDirectory(
                at: base, withIntermediateDirectories: true)
            try? texto.write(
                to: base.appendingPathComponent(
                    "local-hash-cache.tsv"),
                atomically: true, encoding: .utf8)
            cerrojoHash.unlock()
        }
        return resultado
    }

    /// Build principal del pack (pack.tsv), para la clave de
    /// trucos de la huella; nil sin construir.
    static func buildDelPack(juegoID: String) -> String? {
        guard let pack = RutasJuego.pack(titleID: juegoID),
              let texto = try? String(
                contentsOf: pack.appendingPathComponent("pack.tsv"),
                encoding: .utf8) else { return nil }
        for linea in texto.split(separator: "\n") {
            let partes = linea.split(separator: "\t").map(String.init)
            if partes.count >= 2,
               partes[0] == "build" || partes[0] == "mod_build",
               partes[1].hasPrefix("main=") {
                let id = String(partes[1].dropFirst("main=".count))
                if id.count >= 16, id.allSatisfy({ $0.isHexDigit }) {
                    return String(id.prefix(16)).uppercased()
                }
            }
        }
        return nil
    }

    // MARK: Unión armada (caduca a los 2 minutos, por título)

    /// Una unión armada solo vale para el título en el que se
    /// armó y durante 2 minutos: pasado eso, o al arrancar otro
    /// juego, el arranque es normal y la unión guardada se
    /// limpia (antes el endpoint persistía para siempre y cada
    /// arranque entraba como estación de una sala vieja). Se
    /// guarda fuera de AjustesLocal para no tocar el modelo:
    /// title ID -> «endpoint|caduca (epoch)».
    static let caducidadUnion: TimeInterval = 120
    private static let claveUnionArmada = "peanuts.local.unionArmada.v1"

    private static func leerUnionesArmadas() -> [String: String] {
        UserDefaults.standard.dictionary(
            forKey: claveUnionArmada) as? [String: String] ?? [:]
    }

    static func armarUnion(titleID: String, endpoint: Endpoint,
                           ahora: Date = Date()) {
        var armadas = leerUnionesArmadas()
        armadas[titleID.uppercased()] = endpoint.texto + "|"
            + String(ahora.addingTimeInterval(caducidadUnion)
                .timeIntervalSince1970)
        UserDefaults.standard.set(armadas, forKey: claveUnionArmada)
    }

    /// La unión armada vigente para este título, o nil si no hay,
    /// es de otro título o caducó (y entonces se limpia).
    static func unionArmada(titleID: String,
                            ahora: Date = Date()) -> Endpoint? {
        var armadas = leerUnionesArmadas()
        guard let guardada = armadas[titleID.uppercased()] else {
            return nil
        }
        let partes = guardada.split(separator: "|").map(String.init)
        // Caducidad finita y como mucho a 2 minutos: un
        // valor guardado «inf» o muy futuro no arma una
        // unión eterna.
        guard partes.count == 2, let caduca = Double(partes[1]),
              caduca.isFinite,
              ahora.timeIntervalSince1970 < caduca,
              caduca <= ahora.timeIntervalSince1970
                  + caducidadUnion + 5,
              let endpoint = endpointDeDireccion(partes[0]) else {
            armadas[titleID.uppercased()] = nil
            UserDefaults.standard.set(armadas, forKey: claveUnionArmada)
            return nil
        }
        return endpoint
    }

    /// ¿Sigue vigente la unión armada de este título y
    /// endpoint? Solo lee (para decidir pestañas al dibujar,
    /// sin limpiar nada en mitad de un render).
    static func hayUnionArmada(titleID: String,
                               endpointTexto: String,
                               ahora: Date = Date()) -> Bool {
        guard let guardada = leerUnionesArmadas()[
                titleID.uppercased()] else { return false }
        let partes = guardada.split(separator: "|").map(String.init)
        guard partes.count == 2, partes[0] == endpointTexto,
              let caduca = Double(partes[1]), caduca.isFinite
        else { return false }
        return ahora.timeIntervalSince1970 < caduca
            && caduca <= ahora.timeIntervalSince1970
                + caducidadUnion + 5
    }

    static func limpiarUnionArmada(titleID: String? = nil) {
        guard let titleID else {
            UserDefaults.standard.removeObject(
                forKey: claveUnionArmada)
            return
        }
        var armadas = leerUnionesArmadas()
        armadas[titleID.uppercased()] = nil
        UserDefaults.standard.set(armadas, forKey: claveUnionArmada)
    }

    /// Arranque normal: sin unión armada vigente no queda
    /// endpoint ni rol de estación guardados para el siguiente.
    private static func limpiarArranqueNormal() {
        MainActor.assumeIsolated {
            guard let tienda = Tienda.compartida else { return }
            if !tienda.superficie.local.endpointUnion.isEmpty
                || tienda.superficie.local.rol == "unirse" {
                tienda.superficie.local.endpointUnion = ""
                tienda.superficie.local.rol = "anfitrion"
            }
        }
    }

    // MARK: Líneas de arranque (LocalStart)

    /// DM_COOP/DM_UID/DM_COOP_MODS/DM_COOP_DISCOVERY=0 del arranque
    /// armado, con el internet siempre apagado
    /// (DM_COOP_INTERNET=0 y DM_COOP_ROOM= vacío: Local es solo
    /// LAN y ninguna sala de internet se hereda de un env viejo).
    /// Las líneas que el jugador escribió van después y ganan,
    /// como el original.
    /// Las líneas DM_COOP* solo si el arranque está armado de
    /// verdad: sala creada en esta sesión (anfitrión) o unión
    /// armada vigente para este título (2 minutos, ver arriba).
    /// Sin armar no se escribe nada y lo guardado se limpia: el
    /// juego arranca sin nodo coop, como el original sin sala.
    /// La unión vigente se consume al emitirla: el siguiente
    /// arranque ya es normal. El DM_UID sale del ajuste guardado;
    /// si no es válido no se inventa uno aquí (lo asegura la
    /// pantalla Local al armar).
    static func lineasEntornoArmado(local: AjustesLocal,
                                    trucos: [TrucoJuego],
                                    juegoID: String) -> [String] {
        // Huella completa (mods + trucos) de la Tienda viva:
        // la misma que anuncia/compara la pantalla Local.
        let tienda = Tienda.compartida
        let huella = huellaActual(
            juegoID: juegoID,
            mods: tienda?.superficie.mods ?? [],
            trucos: trucos,
            trucosActivados: tienda?.ajustesDeJuego(id: juegoID)?
                .wrappedValue.trucosActivados ?? true,
            build: buildDelPack(juegoID: juegoID))
        if local.rol == "unirse" {
            guard let guardado = endpointDeDireccion(
                      local.endpointUnion),
                  let armada = unionArmada(titleID: juegoID),
                  armada == guardado,
                  idJugadorValido(local.idJugador) else {
                limpiarUnionArmada(titleID: juegoID)
                limpiarArranqueNormal()
                return []
            }
            limpiarUnionArmada(titleID: juegoID)
            limpiarArranqueNormal()
            return lineasEntorno(rol: local.rol, endpoint: armada,
                                 idJugador: local.idJugador,
                                 huellaMods: huella)
        }
        guard local.salaPreparada,
              idJugadorValido(local.idJugador) else {
            limpiarArranqueNormal()
            return []
        }
        limpiarUnionArmada(titleID: juegoID)
        if !local.endpointUnion.isEmpty { limpiarArranqueNormal() }
        return lineasEntorno(rol: local.rol, endpoint: nil,
                             idJugador: local.idJugador,
                             huellaMods: huella)
    }

    static func lineasEntorno(rol: String, endpoint: Endpoint?,
                              idJugador: String,
                              huellaMods: String) -> [String] {
        // Sin endpoint válido no hay «join::puerto», y un
        // ID/huella con saltos no inyecta líneas de entorno.
        guard idJugadorValido(idJugador),
              huellaMods.range(of: "^[0-9a-f]{16}$",
                               options: .regularExpression) != nil,
              rol != "unirse" || endpoint != nil else { return [] }
        let coop = rol == "unirse"
            ? "join:\(endpoint?.direccion ?? ""):\(endpoint?.puerto ?? puertoPorDefecto)"
            : "auto"
        return [
            "DM_COOP=\(coop)",
            "DM_UID=\(idJugador)",
            "DM_COOP_MODS=\(huellaMods)",
            "DM_COOP_DISCOVERY=0",
            "DM_COOP_INTERNET=0",
            "DM_COOP_ROOM=",
        ]
    }

    // MARK: Sala del motor (dlsym)

    struct Nodo: Identifiable, Equatable {
        let indice: Int
        let direccion: String
        let nombre: String
        var id: Int { indice }
    }

    struct SalaMotor: Equatable {
        var rol = ""
        var fase = ""
        var motivo: String?
        var buscando = false
        var puerto = 0
        var maximo = 0
        var cuenta = 0
        var propio = -1
        var nodos: [Nodo] = []
    }

    private typealias FnSala = @convention(c)
        (UnsafeMutablePointer<CChar>?, Int) -> Int
    private typealias FnExpulsar = @convention(c) (Int32) -> Int32
    private typealias FnAnfitriones = @convention(c)
        (UnsafePointer<CChar>?) -> Int32

    private static func simbolo<T>(_ nombre: String, como tipo: T.Type) -> T? {
        guard let proceso = dlopen(nil, RTLD_NOW),
              let direccion = dlsym(proceso, nombre) else { return nil }
        return unsafeBitCast(direccion, to: T.self)
    }

    /// La sala en curso según el motor; nil sin nodo coop en este
    /// arranque (DM_COOP sin poner) o sin símbolo.
    static func salaDelMotor() -> SalaMotor? {
        guard let funcion = simbolo("nxhost_peanuts_local_room",
                                    como: FnSala.self) else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let largo = buffer.withUnsafeMutableBufferPointer {
            funcion($0.baseAddress, $0.count)
        }
        guard largo > 0 else { return nil }
        var sala = SalaMotor()
        for linea in String(cString: buffer).split(separator: "\n") {
            let partes = linea.split(separator: "=", maxSplits: 1)
                .map(String.init)
            guard partes.count == 2 else { continue }
            switch partes[0] {
            case "role": sala.rol = partes[1]
            case "phase": sala.fase = partes[1]
            case "reason": sala.motivo = partes[1]
            case "looking": sala.buscando = partes[1] == "1"
            case "port": sala.puerto = Int(partes[1]) ?? 0
            case "max": sala.maximo = Int(partes[1]) ?? 0
            case "count": sala.cuenta = Int(partes[1]) ?? 0
            case "self": sala.propio = Int(partes[1]) ?? -1
            case "node":
                let campos = partes[1].split(separator: "\t",
                                             omittingEmptySubsequences: false)
                    .map(String.init)
                if campos.count >= 3, let indice = Int(campos[0]) {
                    sala.nodos.append(Nodo(indice: indice,
                                           direccion: campos[1],
                                           nombre: campos[2]))
                }
            default: break
            }
        }
        sala.nodos.sort { $0.indice < $1.indice }
        return sala
    }

    /// Expulsa a un jugador (solo anfitrión): 0 hecho, otro código
    /// el error del módulo, -1 sin símbolo.
    static func expulsar(nodo: Int) -> Int32 {
        simbolo("nxhost_peanuts_local_kick", como: FnExpulsar.self)?(
            Int32(nodo)) ?? -1
    }

    /// Las salas encontradas, al nodo coop: «nombre\tip\tpuerto»
    /// por línea. Devuelve cuántas guardó, -1 sin nodo aún (se
    /// reenvían cuando el juego use el inalámbrico local).
    static func pasarAnfitriones(_ salas: [SalaAnunciada]) -> Int32 {
        guard let funcion = simbolo("nxhost_peanuts_local_hosts",
                                    como: FnAnfitriones.self)
        else { return -1 }
        let texto = salas.compactMap { sala -> String? in
            // Dirección IPv4 y puerto de verdad: una con
            // tabulador/salto inyectaba anfitriones falsos.
            let octetos = sala.direccion.split(separator: ".")
            guard octetos.count == 4,
                  octetos.allSatisfy({ octeto in
                      !octeto.isEmpty && octeto.count <= 3
                          && octeto.allSatisfy { $0.isNumber }
                          && (Int(octeto) ?? 256) <= 255
                  }),
                  (1...65535).contains(sala.puerto) else { return nil }
            let nombre = sala.nombre.unicodeScalars.map {
                CharacterSet.controlCharacters.contains($0)
                    ? " " : String($0)
            }.joined()
            return "\(nombre)\t\(sala.direccion)\t\(sala.puerto)"
        }.joined(separator: "\n")
        return texto.withCString { funcion($0) }
    }
}

/// Buscador y anuncio Bonjour de salas, como RoomBrowser/RoomBeacon:
/// busca `_peanuts-local._tcp`, resuelve cada sala a su IPv4 y lee
/// su TXT; anuncia la propia sin ligar el puerto de control.
@MainActor
final class RedLocalBonjour: NSObject, ObservableObject,
    NetServiceBrowserDelegate, NetServiceDelegate {
    @Published var salas: [LocalRed.SalaAnunciada] = []
    @Published var buscando = false
    @Published var anunciando = false
    @Published var error: String?

    private let navegador = NetServiceBrowser()
    private var servicios: [String: NetService] = [:]
    private var anuncio: NetService?
    private var nombreAnuncio = ""

    override init() {
        super.init()
        navegador.delegate = self
    }

    func buscar() {
        guard !buscando else { return }
        buscando = true
        error = nil
        navegador.searchForServices(
            ofType: LocalRed.tipoServicio, inDomain: "local.")
    }

    func pararBusqueda() {
        navegador.stop()
        buscando = false
        // Al parar, lo descubierto deja de ser «cercano»:
        // la lista vieja no se une a salas que ya no están.
        servicios.removeAll()
        salas.removeAll()
    }

    /// Anuncia la sala del anfitrión; al cambiar el TXT (jugadores,
    /// puerto) se vuelve a registrar, como el original cada segundo.
    func anunciar(txt: [String: String], puerto: Int) {
        if nombreAnuncio.isEmpty {
            nombreAnuncio = LocalRed.nombreServicioNuevo()
        }
        pararAnuncio()
        let puertoSeguro = (1...65535).contains(puerto)
            ? puerto : LocalRed.puertoPorDefecto
        let servicio = NetService(
            domain: "local.", type: LocalRed.tipoServicio,
            name: nombreAnuncio, port: Int32(puertoSeguro))
        servicio.delegate = self
        servicio.setTXTRecord(NetService.data(
            fromTXTRecord: txt.mapValues { Data($0.utf8) }))
        anuncio = servicio
        servicio.publish()
    }

    func pararAnuncio() {
        anuncio?.stop()
        anuncio = nil
        anunciando = false
    }

    // MARK: NetServiceBrowserDelegate

    func netServiceBrowser(_ browser: NetServiceBrowser,
                           didFind service: NetService,
                           moreComing: Bool) {
        servicios[service.name] = service
        service.delegate = self
        service.resolve(withTimeout: 5)
        service.startMonitoring()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser,
                           didRemove service: NetService,
                           moreComing: Bool) {
        servicios[service.name] = nil
        salas.removeAll { $0.servicio == service.name }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser,
                           didNotSearch errorDict: [String: NSNumber]) {
        buscando = false
        error = "No se pudo buscar salas en esta Wi-Fi. Revisa el "
            + "permiso de red local de la app."
    }

    // MARK: NetServiceDelegate

    func netServiceDidResolveAddress(_ sender: NetService) {
        actualizar(sender)
    }

    func netService(_ sender: NetService,
                    didUpdateTXTRecord data: Data) {
        actualizar(sender)
    }

    func netServiceDidPublish(_ sender: NetService) {
        if sender === anuncio {
            anunciando = true
            salas.removeAll { $0.servicio == nombreAnuncio }
        }
    }

    func netService(_ sender: NetService,
                    didNotPublish errorDict: [String: NSNumber]) {
        if sender === anuncio {
            anunciando = false
            error = "La sala no se pudo anunciar en esta Wi-Fi."
        }
    }

    private func actualizar(_ servicio: NetService) {
        // El propio anuncio nunca es una sala cercana,
        // también tras parar el anuncio (anuncio ya nil).
        guard servicio !== anuncio,
              servicio.name != nombreAnuncio,
              let datosTXT = servicio.txtRecordData() else { return }
        let txt = NetService.dictionary(fromTXTRecord: datosTXT)
            .mapValues { String(decoding: $0, as: UTF8.self) }
        guard var sala = LocalRed.decodificarTXT(txt) else {
            // TXT que pasó a inválido: la sala vieja no
            // sigue en la lista como compatible.
            salas.removeAll { $0.servicio == servicio.name }
            return
        }
        sala.servicio = servicio.name
        sala.direccion = Self.ipv4(de: servicio) ?? ""
        if let i = salas.firstIndex(where: {
            $0.servicio == servicio.name
        }) {
            salas[i] = sala
        } else {
            salas.append(sala)
        }
        salas.sort { $0.nombre.lowercased() < $1.nombre.lowercased() }
    }

    private static func ipv4(de servicio: NetService) -> String? {
        for datos in servicio.addresses ?? [] {
            var direccion = sockaddr()
            datos.withUnsafeBytes { buffer in
                if let base = buffer.baseAddress {
                    memcpy(&direccion, base,
                           min(buffer.count, MemoryLayout<sockaddr>.size))
                }
            }
            guard direccion.sa_family == sa_family_t(AF_INET) else {
                continue
            }
            var texto = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var copia = direccion
            let resultado = withUnsafePointer(to: &copia) { puntero in
                puntero.withMemoryRebound(to: sockaddr_in.self,
                                          capacity: 1) { entrada in
                    var addr = entrada.pointee.sin_addr
                    return inet_ntop(AF_INET, &addr, &texto,
                                     socklen_t(texto.count))
                }
            }
            if resultado != nil { return String(cString: texto) }
        }
        return nil
    }
}
