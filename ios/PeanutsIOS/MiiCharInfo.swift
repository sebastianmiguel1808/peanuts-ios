import Foundation
import UIKit

/// Miis de verdad, traducción de `mii/MiiStore.java`,
/// `mii/MiiImport.java`, `users/FirmwarePictures.java` y
/// `users/Yaz0.java` del original 0.2.3.
///
/// - Cada Mii es un CharInfo de consola (0x58 bytes): create ID,
///   apodo y los campos con sus rangos. La base que lee el motor
///   (`database.bin`, «PNMII1», DM_MII_DB) se escribe en
///   Application Support/mii/ cada vez que la lista cambia.
/// - Importar acepta lo del original: `MiiDatabase.dat` (NFDB) de
///   otro emulador, un zip que lo traiga, un StoreData (0x44) o un
///   CharInfo (0x58).
/// - El dibujo exacto sale de las piezas del firmware del jugador
///   (MiiModel 0100000000000802, que el original extrae a
///   files/firmware/miimodel con nximport y dibuja con MiiGl). En
///   iOS esa extracción aún no está: aquí se puede importar la
///   carpeta ya extraída y se comprueba que es la de verdad
///   (NFTR/NFSR), y las fotos de perfil del firmware
///   (AvatarImage, chara/*.szs Yaz0) sí se dibujan tal cual. La
///   vista previa de la app se declara como tal, sin fingir el
///   render de consola.
enum MiiCharInfo {
    struct Campo {
        let clave: String
        let etiqueta: String
        let seccion: String
        let desplazamiento: Int
        let minimo: Int
        let maximo: Int
    }

    /// En el orden del editor del original, etiquetas en español.
    static let campos: [Campo] = [
        Campo(clave: "gender", etiqueta: "Sexo", seccion: "Perfil", desplazamiento: 40, minimo: 0, maximo: 1),
        Campo(clave: "favorite_color", etiqueta: "Color favorito", seccion: "Perfil", desplazamiento: 39, minimo: 0, maximo: 11),
        Campo(clave: "height", etiqueta: "Altura", seccion: "Perfil", desplazamiento: 41, minimo: 0, maximo: 127),
        Campo(clave: "build", etiqueta: "Complexión", seccion: "Perfil", desplazamiento: 42, minimo: 0, maximo: 127),
        Campo(clave: "faceline_type", etiqueta: "Forma de la cara", seccion: "Cara", desplazamiento: 45, minimo: 0, maximo: 11),
        Campo(clave: "faceline_color", etiqueta: "Piel", seccion: "Cara", desplazamiento: 46, minimo: 0, maximo: 9),
        Campo(clave: "faceline_wrinkle", etiqueta: "Arrugas", seccion: "Cara", desplazamiento: 47, minimo: 0, maximo: 11),
        Campo(clave: "faceline_make", etiqueta: "Maquillaje", seccion: "Cara", desplazamiento: 48, minimo: 0, maximo: 11),
        Campo(clave: "hair_type", etiqueta: "Pelo", seccion: "Pelo", desplazamiento: 49, minimo: 0, maximo: 131),
        Campo(clave: "hair_color", etiqueta: "Color del pelo", seccion: "Pelo", desplazamiento: 50, minimo: 0, maximo: 99),
        Campo(clave: "hair_flip", etiqueta: "Raya al otro lado", seccion: "Pelo", desplazamiento: 51, minimo: 0, maximo: 1),
        Campo(clave: "eye_type", etiqueta: "Ojos", seccion: "Ojos", desplazamiento: 52, minimo: 0, maximo: 59),
        Campo(clave: "eye_color", etiqueta: "Color de ojos", seccion: "Ojos", desplazamiento: 53, minimo: 0, maximo: 99),
        Campo(clave: "eye_scale", etiqueta: "Tamaño de ojos", seccion: "Ojos", desplazamiento: 54, minimo: 0, maximo: 7),
        Campo(clave: "eye_aspect", etiqueta: "Altura de ojos", seccion: "Ojos", desplazamiento: 55, minimo: 0, maximo: 6),
        Campo(clave: "eye_rotate", etiqueta: "Inclinación de ojos", seccion: "Ojos", desplazamiento: 56, minimo: 0, maximo: 7),
        Campo(clave: "eye_x", etiqueta: "Separación de ojos", seccion: "Ojos", desplazamiento: 57, minimo: 0, maximo: 12),
        Campo(clave: "eye_y", etiqueta: "Posición de ojos", seccion: "Ojos", desplazamiento: 58, minimo: 0, maximo: 18),
        Campo(clave: "eyebrow_type", etiqueta: "Cejas", seccion: "Cejas", desplazamiento: 59, minimo: 0, maximo: 23),
        Campo(clave: "eyebrow_color", etiqueta: "Color de cejas", seccion: "Cejas", desplazamiento: 60, minimo: 0, maximo: 99),
        Campo(clave: "eyebrow_scale", etiqueta: "Tamaño de cejas", seccion: "Cejas", desplazamiento: 61, minimo: 0, maximo: 8),
        Campo(clave: "eyebrow_aspect", etiqueta: "Altura de cejas", seccion: "Cejas", desplazamiento: 62, minimo: 0, maximo: 6),
        Campo(clave: "eyebrow_rotate", etiqueta: "Inclinación de cejas", seccion: "Cejas", desplazamiento: 63, minimo: 0, maximo: 11),
        Campo(clave: "eyebrow_x", etiqueta: "Separación de cejas", seccion: "Cejas", desplazamiento: 64, minimo: 0, maximo: 12),
        Campo(clave: "eyebrow_y", etiqueta: "Posición de cejas", seccion: "Cejas", desplazamiento: 65, minimo: 3, maximo: 18),
        Campo(clave: "nose_type", etiqueta: "Nariz", seccion: "Nariz", desplazamiento: 66, minimo: 0, maximo: 17),
        Campo(clave: "nose_scale", etiqueta: "Tamaño de nariz", seccion: "Nariz", desplazamiento: 67, minimo: 0, maximo: 8),
        Campo(clave: "nose_y", etiqueta: "Posición de nariz", seccion: "Nariz", desplazamiento: 68, minimo: 0, maximo: 18),
        Campo(clave: "mouth_type", etiqueta: "Boca", seccion: "Boca", desplazamiento: 69, minimo: 0, maximo: 35),
        Campo(clave: "mouth_color", etiqueta: "Color de boca", seccion: "Boca", desplazamiento: 70, minimo: 0, maximo: 99),
        Campo(clave: "mouth_scale", etiqueta: "Tamaño de boca", seccion: "Boca", desplazamiento: 71, minimo: 0, maximo: 8),
        Campo(clave: "mouth_aspect", etiqueta: "Altura de boca", seccion: "Boca", desplazamiento: 72, minimo: 0, maximo: 6),
        Campo(clave: "mouth_y", etiqueta: "Posición de boca", seccion: "Boca", desplazamiento: 73, minimo: 0, maximo: 18),
        Campo(clave: "beard_type", etiqueta: "Barba", seccion: "Vello facial", desplazamiento: 75, minimo: 0, maximo: 5),
        Campo(clave: "beard_color", etiqueta: "Color de barba", seccion: "Vello facial", desplazamiento: 74, minimo: 0, maximo: 99),
        Campo(clave: "mustache_type", etiqueta: "Bigote", seccion: "Vello facial", desplazamiento: 76, minimo: 0, maximo: 5),
        Campo(clave: "mustache_scale", etiqueta: "Tamaño de bigote", seccion: "Vello facial", desplazamiento: 77, minimo: 0, maximo: 8),
        Campo(clave: "mustache_y", etiqueta: "Posición de bigote", seccion: "Vello facial", desplazamiento: 78, minimo: 0, maximo: 16),
        Campo(clave: "glass_type", etiqueta: "Gafas", seccion: "Gafas", desplazamiento: 79, minimo: 0, maximo: 19),
        Campo(clave: "glass_color", etiqueta: "Color de gafas", seccion: "Gafas", desplazamiento: 80, minimo: 0, maximo: 99),
        Campo(clave: "glass_scale", etiqueta: "Tamaño de gafas", seccion: "Gafas", desplazamiento: 81, minimo: 0, maximo: 7),
        Campo(clave: "glass_y", etiqueta: "Posición de gafas", seccion: "Gafas", desplazamiento: 82, minimo: 0, maximo: 20),
        Campo(clave: "mole_type", etiqueta: "Lunar", seccion: "Lunar", desplazamiento: 83, minimo: 0, maximo: 1),
        Campo(clave: "mole_scale", etiqueta: "Tamaño de lunar", seccion: "Lunar", desplazamiento: 84, minimo: 0, maximo: 8),
        Campo(clave: "mole_x", etiqueta: "Lunar a lo ancho", seccion: "Lunar", desplazamiento: 85, minimo: 0, maximo: 16),
        Campo(clave: "mole_y", etiqueta: "Lunar a lo alto", seccion: "Lunar", desplazamiento: 86, minimo: 0, maximo: 30),
    ]

    /// Los seis Miis por defecto de la consola, en el orden de
    /// `campos` (la misma tabla del original y del host).
    static let porDefecto: [[Int]] = [
        [0, 4, 64, 64, 0, 4, 0, 0, 68, 8, 0, 2, 8, 4, 3, 4, 2, 12, 6, 8, 4, 3, 6, 2, 10, 1, 4, 9, 23, 19, 4, 3, 13, 0, 8, 0, 4, 10, 0, 8, 4, 10, 0, 4, 2, 20],
        [0, 5, 64, 64, 0, 0, 0, 0, 55, 6, 0, 2, 12, 4, 3, 4, 2, 12, 6, 6, 4, 3, 6, 2, 10, 1, 4, 9, 23, 19, 4, 3, 13, 0, 8, 0, 4, 10, 0, 8, 4, 10, 0, 4, 2, 20],
        [0, 0, 64, 64, 0, 1, 0, 0, 33, 1, 0, 2, 8, 4, 3, 4, 2, 12, 6, 1, 4, 3, 6, 2, 10, 1, 4, 9, 23, 19, 4, 3, 13, 0, 8, 0, 4, 10, 0, 8, 4, 10, 0, 4, 2, 20],
        [1, 2, 64, 64, 0, 2, 0, 0, 24, 8, 0, 4, 8, 4, 3, 3, 2, 12, 0, 8, 4, 3, 6, 2, 10, 1, 4, 9, 23, 19, 4, 3, 13, 0, 8, 0, 4, 10, 0, 8, 4, 10, 0, 4, 2, 20],
        [1, 6, 64, 64, 0, 0, 0, 0, 14, 7, 0, 4, 13, 4, 3, 3, 2, 12, 0, 7, 4, 3, 6, 2, 10, 1, 4, 9, 23, 19, 4, 3, 13, 0, 8, 0, 4, 10, 0, 8, 4, 10, 0, 4, 2, 20],
        [1, 7, 64, 64, 0, 0, 0, 0, 12, 1, 0, 4, 8, 4, 3, 3, 2, 12, 0, 1, 4, 3, 6, 2, 10, 1, 4, 9, 23, 19, 4, 3, 13, 0, 8, 0, 4, 10, 0, 8, 4, 10, 0, 4, 2, 20],
    ]

    static let maxMiis = 100

    static func nombreLimpio(_ texto: String) -> String {
        var t = texto.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0)
                ? " " : String($0)
        }.joined().trimmingCharacters(in: .whitespaces)
        if t.isEmpty { t = "Mii" }
        // 10 caracteres y 10 unidades UTF-16: un emoji cuenta
        // dos y cortarlo a 10 grafemas partía el par
        // sustituto en el CharInfo.
        var salida = ""
        var unidades = 0
        for caracter in t {
            let n = String(caracter).utf16.count
            if salida.count >= 10 || unidades + n > 10 { break }
            salida.append(caracter)
            unidades += n
        }
        return salida.isEmpty ? "Mii" : salida
    }

    static func createIDNuevo() -> String {
        var b = (0..<16).map { _ in UInt8.random(in: 0...255) }
        b[6] = (b[6] & 0x0F) | 0x40
        b[8] = (b[8] & 0x3F) | 0x80
        return hex(b)
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func bytesHex(_ texto: String) -> [UInt8]? {
        let limpio = texto.lowercased()
        guard limpio.count % 2 == 0,
              limpio.allSatisfy({ $0.isHexDigit }) else { return nil }
        var salida: [UInt8] = []
        var i = limpio.startIndex
        while i < limpio.endIndex {
            let j = limpio.index(i, offsetBy: 2)
            guard let v = UInt8(limpio[i..<j], radix: 16) else { return nil }
            salida.append(v)
            i = j
        }
        return salida
    }

    /// Un Mii nuevo desde uno por defecto, con create ID nuevo.
    static func nuevo(nombre: String, defecto: Int = 0) -> Mii {
        var mii = Mii(nombre: nombreLimpio(nombre))
        mii.createID = createIDNuevo()
        let d = porDefecto[max(0, min(5, defecto))]
        for (i, campo) in campos.enumerated() {
            mii.campos[campo.clave] = d[i]
        }
        sincronizarVistaPrevia(&mii)
        return mii
    }

    /// Que un Mii guardado por la versión anterior (solo opciones de
    /// la vista previa) gane su CharInfo sin perder su cara.
    static func asegurarCharInfo(_ mii: inout Mii) {
        // Hex de verdad: un create ID guardado con tab o
        // salto inyectaba líneas en miis.tsv y en el CharInfo
        // salía el ID a cero.
        if mii.createID.count != 32
            || !mii.createID.allSatisfy({ $0.isHexDigit }) {
            mii.createID = createIDNuevo()
        } else {
            mii.createID = mii.createID.lowercased()
        }
        mii.altura = min(1, max(0,
            mii.altura.isFinite ? mii.altura : 0.5))
        mii.complexion = min(1, max(0,
            mii.complexion.isFinite ? mii.complexion : 0.5))
        if mii.campos.isEmpty {
            let d = porDefecto[0]
            for (i, campo) in campos.enumerated() {
                mii.campos[campo.clave] = d[i]
            }
            mii.campos["faceline_color"] = ["Muy clara": 0, "Clara": 2,
                "Media": 4, "Morena": 6, "Oscura": 8][mii.piel] ?? 2
            mii.campos["hair_color"] = ["Negro": 8, "Castaño": 6,
                "Rubio": 3, "Rojo": 1, "Gris": 7][mii.peloColor] ?? 8
            mii.campos["eyebrow_color"] = mii.campos["hair_color"]
            mii.campos["height"] = Int(mii.altura * 127)
            mii.campos["build"] = Int(mii.complexion * 127)
            if mii.gafas != "Sin gafas" { mii.campos["glass_type"] = 1 }
            if mii.barba != "Sin barba" { mii.campos["beard_type"] = 1 }
        }
        // Campos que falten en datos parciales: el defecto de
        // consola, no el mínimo (una cara a cero no es la suya).
        let defecto = porDefecto[0]
        for (i, campo) in campos.enumerated() {
            let v = mii.campos[campo.clave] ?? defecto[i]
            mii.campos[campo.clave] = max(campo.minimo, min(campo.maximo, v))
        }
    }

    /// La vista previa sigue al CharInfo en lo que sabe dibujar.
    static func sincronizarVistaPrevia(_ mii: inout Mii) {
        if let piel = mii.campos["faceline_color"] {
            mii.piel = piel <= 1 ? "Muy clara" : piel <= 3 ? "Clara"
                : piel <= 5 ? "Media" : piel <= 7 ? "Morena" : "Oscura"
        }
        if let altura = mii.campos["height"] {
            mii.altura = Double(altura) / 127
        }
        if let complexion = mii.campos["build"] {
            mii.complexion = Double(complexion) / 127
        }
        switch mii.campos["glass_type"] ?? 0 {
        case 0: mii.gafas = "Sin gafas"
        case 2: mii.gafas = "Cuadradas"
        case 3: mii.gafas = "De sol"
        default: mii.gafas = "Redondas"
        }
        if (mii.campos["beard_type"] ?? 0) != 0 {
            mii.barba = (mii.campos["beard_type"] ?? 0) >= 2
                ? "Barba larga" : "Barba corta"
        } else if (mii.campos["mustache_type"] ?? 0) != 0 {
            mii.barba = "Bigote"
        } else {
            mii.barba = "Sin barba"
        }
    }

    /// El CharInfo de consola (0x58 bytes, little-endian).
    static func charInfo(de mii: Mii) -> [UInt8] {
        var copia = mii
        asegurarCharInfo(&copia)
        var b = [UInt8](repeating: 0, count: 0x58)
        if let id = bytesHex(copia.createID), id.count == 16 {
            b.replaceSubrange(0..<16, with: id)
        }
        let nombre = Array(nombreLimpio(copia.nombre).utf16)
        for i in 0..<11 {
            let unidad: UInt16 = i < nombre.count ? nombre[i] : 0
            b[16 + 2 * i] = UInt8(unidad & 0xFF)
            b[17 + 2 * i] = UInt8(unidad >> 8)
        }
        for campo in campos {
            let v = copia.campos[campo.clave] ?? campo.minimo
            b[campo.desplazamiento] = UInt8(
                max(campo.minimo, min(campo.maximo, v)))
        }
        return b
    }

    // MARK: - Importar (MiiImport)

    struct Encontrados {
        let miis: [Mii]
        let queEs: String
    }

    /// Lee un archivo elegido: zip con MiiDatabase.dat, la base NFDB,
    /// un StoreData o un CharInfo. Nada más se acepta como Mii.
    static func leer(_ datos: Data) -> Encontrados {
        let b = [UInt8](datos)
        if b.count >= 4, b[0] == 0x50, b[1] == 0x4B, b[2] == 3, b[3] == 4 {
            return deZip(datos)
        }
        guard datos.count <= 1 << 20 else {
            return Encontrados(miis: [], queEs: "demasiado grande")
        }
        return analizar(b)
    }

    private static func deZip(_ datos: Data) -> Encontrados {
        guard let entradas = try? ZipPnc.leer(datos) else {
            return Encontrados(miis: [], queEs: "un zip que no se puede leer")
        }
        var mejor: Data?
        var mejorEnPartida = false
        var ambiguo = false
        for entrada in entradas {
            let nombre = entrada.nombre.replacingOccurrences(
                of: "\\", with: "/").lowercased()
            // Nombre exacto: «fakemiidatabase.dat» no es la base.
            guard nombre == "miidatabase.dat"
                    || nombre.hasSuffix("/miidatabase.dat"),
                  entrada.datos.count <= 1 << 20 else { continue }
            let enPartida = nombre.contains("/8000000000000030/")
                || nombre.hasPrefix("8000000000000030/")
            if mejor == nil || (enPartida && !mejorEnPartida) {
                mejor = entrada.datos
                mejorEnPartida = enPartida
                ambiguo = false
            } else if enPartida == mejorEnPartida,
                      entrada.datos != mejor {
                ambiguo = true
            }
        }
        if ambiguo {
            return Encontrados(
                miis: [],
                queEs: "un zip con dos bases de Miis distintas")
        }
        guard let mejor else {
            return Encontrados(miis: [], queEs: "un zip sin MiiDatabase.dat")
        }
        return analizar([UInt8](mejor))
    }

    static func analizar(_ b: [UInt8]) -> Encontrados {
        // NFDB: magia, 100 StoreData de 0x44, versión, cuenta, CRC.
        if b.count == 0x1A98, b[0] == 0x4E, b[1] == 0x46,
           b[2] == 0x44, b[3] == 0x42 {
            let cuenta = min(Int(b[4 + 100 * 0x44 + 1]), 100)
            var salida: [Mii] = []
            for i in 0..<cuenta {
                if let mii = deStoreData(b, en: 4 + i * 0x44) {
                    salida.append(mii)
                }
            }
            return Encontrados(miis: salida, queEs: "una base de Miis")
        }
        if b.count == 0x44, let mii = deStoreData(b, en: 0) {
            return Encontrados(miis: [mii], queEs: "un Mii")
        }
        if b.count == 0x58, let mii = deCharInfo(b, en: 0) {
            return Encontrados(miis: [mii], queEs: "un Mii")
        }
        return Encontrados(miis: [], queEs: "ningún archivo de Mii")
    }

    private static func bits(_ palabra: UInt32, _ en: Int, _ n: Int) -> Int {
        Int((palabra >> UInt32(en)) & ((1 << UInt32(n)) - 1))
    }

    private static func palabra(_ b: [UInt8], _ en: Int) -> UInt32 {
        UInt32(b[en]) | UInt32(b[en + 1]) << 8
            | UInt32(b[en + 2]) << 16 | UInt32(b[en + 3]) << 24
    }

    private static func nombreUTF16(_ b: [UInt8], en: Int,
                                    unidades: Int) -> String {
        var unidades16: [UInt16] = []
        for i in 0..<unidades {
            let u = UInt16(b[en + 2 * i]) | UInt16(b[en + 2 * i + 1]) << 8
            if u == 0 { break }
            unidades16.append(u)
        }
        return String(decoding: unidades16, as: UTF16.self)
    }

    private static func deStoreData(_ b: [UInt8], en: Int) -> Mii? {
        let id = Array(b[(en + 0x30)..<(en + 0x40)])
        guard id.contains(where: { $0 != 0 }) else { return nil }
        var mii = Mii(nombre: nombreLimpio(
            nombreUTF16(b, en: en + 0x1C, unidades: 10)))
        mii.createID = hex(id)
        mii.origen = "Importado"
        let w = (0..<7).map { palabra(b, en + 4 * $0) }
        func pon(_ clave: String, _ valor: Int) { mii.campos[clave] = valor }
        pon("hair_type", bits(w[0], 0, 8)); pon("height", bits(w[0], 8, 7))
        pon("mole_type", bits(w[0], 15, 1)); pon("build", bits(w[0], 16, 7))
        pon("hair_flip", bits(w[0], 23, 1)); pon("hair_color", bits(w[0], 24, 7))
        pon("eye_color", bits(w[1], 0, 7)); pon("gender", bits(w[1], 7, 1))
        pon("eyebrow_color", bits(w[1], 8, 7)); pon("mouth_color", bits(w[1], 16, 7))
        pon("beard_color", bits(w[1], 24, 7))
        pon("glass_color", bits(w[2], 0, 7)); pon("eye_type", bits(w[2], 8, 6))
        pon("mouth_type", bits(w[2], 16, 6)); pon("eye_y", bits(w[2], 24, 5))
        pon("glass_scale", bits(w[2], 29, 3))
        pon("eyebrow_type", bits(w[3], 0, 5)); pon("mustache_type", bits(w[3], 5, 3))
        pon("nose_type", bits(w[3], 8, 5)); pon("beard_type", bits(w[3], 13, 3))
        pon("nose_y", bits(w[3], 16, 5)); pon("mouth_aspect", bits(w[3], 21, 3))
        pon("mouth_y", bits(w[3], 24, 5)); pon("eyebrow_aspect", bits(w[3], 29, 3))
        pon("mustache_y", bits(w[4], 0, 5)); pon("eye_rotate", bits(w[4], 5, 3))
        pon("glass_y", bits(w[4], 8, 5)); pon("eye_aspect", bits(w[4], 13, 3))
        pon("mole_x", bits(w[4], 16, 5)); pon("eye_scale", bits(w[4], 21, 3))
        pon("mole_y", bits(w[4], 24, 5))
        pon("glass_type", bits(w[5], 0, 5)); pon("favorite_color", bits(w[5], 8, 4))
        pon("faceline_type", bits(w[5], 12, 4)); pon("faceline_color", bits(w[5], 16, 4))
        pon("faceline_wrinkle", bits(w[5], 20, 4)); pon("faceline_make", bits(w[5], 24, 4))
        pon("eye_x", bits(w[5], 28, 4))
        pon("eyebrow_scale", bits(w[6], 0, 4)); pon("eyebrow_rotate", bits(w[6], 4, 4))
        pon("eyebrow_x", bits(w[6], 8, 4)); pon("eyebrow_y", bits(w[6], 12, 4) + 3)
        pon("nose_scale", bits(w[6], 16, 4)); pon("mouth_scale", bits(w[6], 20, 4))
        pon("mustache_scale", bits(w[6], 24, 4)); pon("mole_scale", bits(w[6], 28, 4))
        asegurarCharInfo(&mii)
        sincronizarVistaPrevia(&mii)
        return mii
    }

    private static func deCharInfo(_ b: [UInt8], en: Int) -> Mii? {
        let id = Array(b[en..<(en + 16)])
        guard id.contains(where: { $0 != 0 }) else { return nil }
        var mii = Mii(nombre: nombreLimpio(
            nombreUTF16(b, en: en + 16, unidades: 11)))
        mii.createID = hex(id)
        mii.origen = "Importado"
        for campo in campos {
            mii.campos[campo.clave] = Int(b[en + campo.desplazamiento])
        }
        asegurarCharInfo(&mii)
        sincronizarVistaPrevia(&mii)
        return mii
    }

    /// Los que entran: create ID nuevo para ti y sitio bajo el tope;
    /// uno que ya tienes se salta, no se reemplaza.
    static func nuevos(mios: [Mii], encontrados: [Mii]) -> [Mii] {
        var vistos = Set(mios.map { $0.createID.lowercased() })
        var salida: [Mii] = []
        for mii in encontrados {
            if mios.count + salida.count >= maxMiis { break }
            if vistos.insert(mii.createID.lowercased()).inserted {
                salida.append(mii)
            }
        }
        return salida
    }

    // MARK: - Base para el motor (DM_MII_DB)

    static func carpeta() -> URL? {
        guard let base = FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let carpeta = base.appendingPathComponent("mii", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: carpeta, withIntermediateDirectories: true)
        return carpeta
    }

    /// Escribe `miis.tsv` y `database.bin` (PNMII1) como el original;
    /// devuelve la ruta de la base para la línea DM_MII_DB del
    /// arranque. Sin Miis escribe la base vacía: el host no lista
    /// ninguno, como sin archivo.
    @discardableResult
    static func guardarBase(_ miis: [Mii]) -> URL? {
        guard let carpeta = carpeta() else { return nil }
        var lineas: [String] = []
        var base = Data("PNMII1\0\0".utf8)
        let cuenta = UInt32(min(miis.count, maxMiis))
        base.append(Data([UInt8(cuenta & 0xFF), UInt8(cuenta >> 8),
                          UInt8(cuenta >> 16), UInt8(cuenta >> 24)]))
        var createIDs: Set<String> = []
        for mii in miis.prefix(maxMiis) {
            var copia = mii
            asegurarCharInfo(&copia)
            guard createIDs.insert(copia.createID).inserted
            else { continue }
            let valores = campos.map {
                "\($0.clave)=\(copia.campos[$0.clave] ?? $0.minimo)"
            }.joined(separator: ",")
            lineas.append("\(copia.createID)\t\(nombreLimpio(copia.nombre))\t\(valores)")
            base.append(Data(charInfo(de: copia)))
        }
        // La cuenta de la cabecera es la de las líneas que
        // salen (sin duplicados), no la de la lista.
        let cuentaReal = UInt32(lineas.count)
        base.replaceSubrange(8..<12, with: Data([
            UInt8(cuentaReal & 0xFF), UInt8(cuentaReal >> 8),
            UInt8(cuentaReal >> 16), UInt8(cuentaReal >> 24)]))
        // Sin fingir: si una escritura falla, nil y la base
        // vieja no se presenta como la nueva.
        do {
            try (lineas.joined(separator: "\n")
                 + (lineas.isEmpty ? "" : "\n"))
                .write(to: carpeta.appendingPathComponent("miis.tsv"),
                       atomically: true, encoding: .utf8)
            let destino = carpeta.appendingPathComponent("database.bin")
            try base.write(to: destino, options: .atomic)
            return destino
        } catch {
            return nil
        }
    }

    /// La línea de entorno del arranque, como `OwnEnv` del original.
    /// La pone quien arranca el juego, antes de las líneas del
    /// jugador (las suyas ganan); aquí solo se prepara.
    static func lineaEntorno() -> String? {
        // Solo si la base existe de verdad: sin Miis guardados no
        // se apunta al motor a un archivo que no está.
        guard let carpeta = carpeta() else { return nil }
        let base = carpeta.appendingPathComponent("database.bin")
        guard FileManager.default.fileExists(atPath: base.path)
        else { return nil }
        return "DM_MII_DB=\(base.path)"
    }

    // MARK: - Firmware del jugador: fotos y piezas

    /// Yaz0 deshecho (Yaz0.java): se rechaza lo que no es Yaz0, lo
    /// que pasa del tope y las referencias antes del principio.
    static func yaz0(_ datos: Data, maximo: Int) -> Data? {
        let b = [UInt8](datos)
        guard b.count >= 16, b[0] == 0x59, b[1] == 0x61,
              b[2] == 0x7A, b[3] == 0x30 else { return nil }
        let tamano = Int(b[4]) << 24 | Int(b[5]) << 16
            | Int(b[6]) << 8 | Int(b[7])
        guard tamano <= maximo else { return nil }
        var salida: [UInt8] = []
        salida.reserveCapacity(tamano)
        var s = 16
        while salida.count < tamano {
            guard s < b.count else { return nil }
            let banderas = b[s]; s += 1
            for bit in stride(from: 7, through: 0, by: -1)
            where salida.count < tamano {
                if (banderas >> UInt8(bit)) & 1 != 0 {
                    guard s < b.count else { return nil }
                    salida.append(b[s]); s += 1
                    continue
                }
                guard s + 1 < b.count else { return nil }
                let b1 = Int(b[s]), b2 = Int(b[s + 1]); s += 2
                let distancia = ((b1 & 0x0F) << 8 | b2) + 1
                var n = b1 >> 4
                if n == 0 {
                    guard s < b.count else { return nil }
                    n = Int(b[s]) + 0x12; s += 1
                } else {
                    n += 2
                }
                let desde = salida.count - distancia
                guard desde >= 0 else { return nil }
                for k in 0..<n where salida.count < tamano {
                    salida.append(salida[desde + k])
                }
            }
        }
        return Data(salida)
    }

    /// Una foto de perfil del firmware (chara/*.szs: 256×256 RGBA en
    /// Yaz0) como imagen, con su fondo transparente.
    static func fotoFirmware(_ datosSzs: Data) -> UIImage? {
        guard let rgba = yaz0(datosSzs, maximo: 256 * 256 * 4),
              rgba.count == 256 * 256 * 4,
              let proveedor = CGDataProvider(data: rgba as CFData),
              let imagen = CGImage(
                width: 256, height: 256, bitsPerComponent: 8,
                bitsPerPixel: 32, bytesPerRow: 256 * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue:
                    CGImageAlphaInfo.last.rawValue),
                provider: proveedor, decode: nil,
                shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: imagen)
    }

    struct PiezasFirmware {
        let texturas: String     // archivo NXTexture*.dat encontrado
        let formas: String       // archivo Shape*.dat encontrado
        let partesTextura: Int
        let partesForma: Int
    }

    /// Comprueba una carpeta miimodel ya extraída del firmware del
    /// jugador (MiiParts.java): el archivo de texturas NFTR y el de
    /// formas NFSR, con sus cuentas de partes. El dibujo 3D exacto
    /// (MiiGl, OpenGL en Android) aún no está en iOS: esto verifica
    /// las piezas y lo declara, no finge el render.
    static func comprobarPiezas(carpeta: URL) -> PiezasFirmware? {
        let fm = FileManager.default
        func primero(_ nombres: [String], magia: [UInt8],
                     minimo: Int) -> String? {
            for nombre in nombres {
                let url = carpeta.appendingPathComponent(nombre)
                let tamano = (try? url.resourceValues(
                    forKeys: [.fileSizeKey]))?.fileSize ?? 0
                guard tamano >= minimo, tamano <= 64 << 20,
                      let lector = try? FileHandle(
                          forReadingFrom: url),
                      let cabecera = try? lector.read(upToCount: 4),
                      [UInt8](cabecera) == magia
                else { continue }
                try? lector.close()
                return nombre
            }
            return nil
        }
        // NFTR / NFSR en little-endian tal cual los lee MiiParts.
        guard let texturas = primero(
                ["NXTextureMidSRGB.dat", "NXTextureMidLinear.dat",
                 "NXTextureLowSRGB.dat", "NXTextureLowLinear.dat"],
                magia: [0x4E, 0x46, 0x54, 0x52],
                minimo: 0x64 + 0x1C * 327),
              let formas = primero(["ShapeMid.dat", "ShapeHigh.dat"],
                                   magia: [0x4E, 0x46, 0x53, 0x52],
                                   minimo: 0x6C + 0x58 * 857
                                       + 0x48 * 132 + 0x24 * 12),
              fm.fileExists(atPath: carpeta.path)
        else { return nil }
        return PiezasFirmware(
            texturas: texturas, formas: formas,
            partesTextura: [132, 62, 24, 2, 12, 12, 20, 2, 37, 6, 18]
                .reduce(0, +),
            partesForma: [4, 12, 12, 132, 132, 132, 132, 132, 132, 1, 18, 18]
                .reduce(0, +))
    }
}
