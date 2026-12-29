import CryptoKit
import SwiftUI
import UIKit

/// Temas de Peanuts Native, con sus colores exactos
/// (`app/src/main/res/values/peanuts_themes.xml` y `peanuts_classic_colors.xml`).
/// Sebastián: replicar los menús y el aspecto tal cual, en español.
struct TemaPeanuts: Identifiable {
    let nombre: String
    let fondo: Color
    let tarjeta: Color
    let bordeTarjeta: Color
    let tinte: Color
    let primario: Color
    let sobrePrimario: Color
    let texto: Color
    let texto2: Color
    let acento: Color
    let hoja: Color          // "Listo" (Ready)
    let peligro: Color
    var id: String { nombre }

    static func hex(_ valor: UInt32) -> Color {
        Color(red: Double((valor >> 16) & 0xFF) / 255,
              green: Double((valor >> 8) & 0xFF) / 255,
              blue: Double(valor & 0xFF) / 255)
    }

    /// Color que sigue el modo claro/oscuro del sistema, como
    /// los dos juegos de colores del Clásico del original
    /// (values/ y values-night/peanuts_classic_colors.xml).
    /// Aviso (naranja) legible en los dos esquemas: el
    /// naranja del sistema da 2,1:1 sobre las tarjetas
    /// claras (Clásico de día, Papel, Escarcha) y los
    /// avisos en caption no se leían; este da ≥4,5:1
    /// sobre tarjeta clara y conserva el del sistema
    /// en oscuro, donde ya daba ~8:1 (r85). Dinámico:
    /// sigue el esquema que temaFormulario fuerza.
    static let aviso = dinamico(claro: 0x9A5200,
                                 oscuro: 0xFF9F0A)

    static func dinamico(claro: UInt32, oscuro: UInt32) -> Color {
        Color(uiColor: UIColor { rasgos in
            let valor: UInt32 = rasgos.userInterfaceStyle == .dark
                ? oscuro : claro
            return UIColor(
                red: CGFloat((valor >> 16) & 0xFF) / 255,
                green: CGFloat((valor >> 8) & 0xFF) / 255,
                blue: CGFloat(valor & 0xFF) / 255,
                alpha: 1)
        })
    }

    /// Clásico: crema cálida de día y marrón noche de noche;
    /// sigue el modo oscuro del sistema, como el original
    /// («Follows Android's dark mode», Themes.line).
    static let clasico = TemaPeanuts(
        nombre: "Clásico",
        fondo: dinamico(claro: 0xFFF6E0, oscuro: 0x17120C),
        tarjeta: dinamico(claro: 0xFFFDF6, oscuro: 0x241C14),
        bordeTarjeta: dinamico(claro: 0xF1DFAE, oscuro: 0x3A2E20),
        tinte: dinamico(claro: 0xFFF0C2, oscuro: 0x3A2D17),
        primario: hex(0xFFD43B), sobrePrimario: hex(0x3B2611),
        texto: dinamico(claro: 0x3B2A1A, oscuro: 0xFFF1D2),
        texto2: dinamico(claro: 0x7A6347, oscuro: 0xCDB48C),
        acento: dinamico(claro: 0x9A6400, oscuro: 0xFFD43B),
        hoja: dinamico(claro: 0x1E5B3A, oscuro: 0x7FC79A),
        peligro: dinamico(claro: 0xB83A12, oscuro: 0xFF9670))

    /// Invierno (Winter): el tema limitado del original. No
    /// está en `todos`: solo sale en la lista, el primero,
    /// una vez desbloqueado por archivo (Themes.shown).
    static let invierno = TemaPeanuts(
        nombre: "Invierno",
        fondo: hex(0x0B1426), tarjeta: hex(0x13203A),
        bordeTarjeta: hex(0x26385A), tinte: hex(0x1B2B47),
        primario: hex(0xF4C866), sobrePrimario: hex(0x2B1B04),
        texto: hex(0xF2F6FC), texto2: hex(0xB7C4DA),
        acento: hex(0x8FCBFF), hoja: hex(0x86DDAA),
        peligro: hex(0xFF8F8F))

    /// En el orden de la página de temas del original
    /// (`Themes.ALL`, sin Personalizado, que va aparte y al
    /// final, y sin Invierno, que es limitado).
    static let todos: [TemaPeanuts] = [
        clasico,
        // Negro: negro verdadero, tarjetas apenas por encima
        TemaPeanuts(nombre: "Negro",
                    fondo: hex(0x000000), tarjeta: hex(0x141210), bordeTarjeta: hex(0x2A2622),
                    tinte: hex(0x221F1B), primario: hex(0xFFD43B), sobrePrimario: hex(0x3B2611),
                    texto: hex(0xF7F2EA), texto2: hex(0xADA497), acento: hex(0xFFD43B),
                    hoja: hex(0x7FC79A), peligro: hex(0xFF8A65)),
        // Aurora: verde azulado nocturno, botones violeta
        TemaPeanuts(nombre: "Aurora",
                    fondo: hex(0x071219), tarjeta: hex(0x0F1F27), bordeTarjeta: hex(0x1C333D),
                    tinte: hex(0x163039), primario: hex(0xB9A4FF), sobrePrimario: hex(0x1A0F3D),
                    texto: hex(0xE7F3F2), texto2: hex(0x9DBAB7), acento: hex(0xB9A4FF),
                    hoja: hex(0x74E0AE), peligro: hex(0xFF8F85)),
        // Contornos: pizarra y naranja sendero
        TemaPeanuts(nombre: "Contornos",
                    fondo: hex(0x12171A), tarjeta: hex(0x1A2125), bordeTarjeta: hex(0x2A3338),
                    tinte: hex(0x232C31), primario: hex(0xFF9F5A), sobrePrimario: hex(0x2E1404),
                    texto: hex(0xECEFEA), texto2: hex(0xA3AEAA), acento: hex(0xFF9F5A),
                    hoja: hex(0x8BD3A4), peligro: hex(0xFF8C82)),
        // Horizonte: noche ciruela y ámbar atardecer
        TemaPeanuts(nombre: "Horizonte",
                    fondo: hex(0x1B1230), tarjeta: hex(0x22172F), bordeTarjeta: hex(0x3A2A4A),
                    tinte: hex(0x31233F), primario: hex(0xFFB36B), sobrePrimario: hex(0x3A1A05),
                    texto: hex(0xFBF0F2), texto2: hex(0xCDB0C2), acento: hex(0xFFB36B),
                    hoja: hex(0x8EDDB0), peligro: hex(0xFF8A8A)),
        // Papel: el claro, papel cálido y botones azul tinta
        TemaPeanuts(nombre: "Papel",
                    fondo: hex(0xF5F2EA), tarjeta: hex(0xFFFDF8), bordeTarjeta: hex(0xE3DDD0),
                    tinte: hex(0xECE6DA), primario: hex(0x2D5BA8), sobrePrimario: hex(0xFFFFFF),
                    texto: hex(0x1E2226), texto2: hex(0x5A616B), acento: hex(0x2D5BA8),
                    hoja: hex(0x2E7A4E), peligro: hex(0xB3261E)),
        // Monocromo: solo grises
        TemaPeanuts(nombre: "Monocromo",
                    fondo: hex(0x111111), tarjeta: hex(0x1B1B1B), bordeTarjeta: hex(0x2E2E2E),
                    tinte: hex(0x262626), primario: hex(0xEDEDED), sobrePrimario: hex(0x111111),
                    texto: hex(0xF2F2F2), texto2: hex(0xA8A8A8), acento: hex(0xEDEDED),
                    hoja: hex(0xD4D4D4), peligro: hex(0xE6E6E6)),
        // Escarcha (Liquid frost): cristal helado claro, azul hielo
        TemaPeanuts(nombre: "Escarcha",
                    fondo: hex(0xE6EEF5), tarjeta: hex(0xF8FBFD), bordeTarjeta: hex(0xD2DEE8),
                    tinte: hex(0xE2EBF2), primario: hex(0x2C6CAA), sobrePrimario: hex(0xFFFFFF),
                    texto: hex(0x13202D), texto2: hex(0x4C5D6E), acento: hex(0x2C6CAA),
                    hoja: hex(0x2E7A4E), peligro: hex(0xB3261E)),
        // Iridiscente: noche, botones lila, foco cian
        TemaPeanuts(nombre: "Iridiscente",
                    fondo: hex(0x0E0B16), tarjeta: hex(0x17131F), bordeTarjeta: hex(0x2C2538),
                    tinte: hex(0x221C2E), primario: hex(0xF0A8E8), sobrePrimario: hex(0x2A0A28),
                    texto: hex(0xF5F0FA), texto2: hex(0xB9AFC8), acento: hex(0x8FE3E0),
                    hoja: hex(0x9BE8B4), peligro: hex(0xFF8F8F)),
        // Cristal (Lens): tinta profunda, paneles de cristal, perla
        TemaPeanuts(nombre: "Cristal",
                    fondo: hex(0x070A14), tarjeta: hex(0x161C30), bordeTarjeta: hex(0x2E3757),
                    tinte: hex(0x222A47), primario: hex(0xEAF2FF), sobrePrimario: hex(0x0B1430),
                    texto: hex(0xF5F8FF), texto2: hex(0xCDD5EC), acento: hex(0x9CCFFF),
                    hoja: hex(0x7FE3B0), peligro: hex(0xFF8FA0)),
        // Arte del juego: grises neutros bajo cualquier carátula
        TemaPeanuts(nombre: "Arte del juego",
                    fondo: hex(0x0E0D0C), tarjeta: hex(0x191714), bordeTarjeta: hex(0x2C2925),
                    tinte: hex(0x242120), primario: hex(0xFFD43B), sobrePrimario: hex(0x3B2611),
                    texto: hex(0xF7F2EA), texto2: hex(0xB8AFA3), acento: hex(0xFFD43B),
                    hoja: hex(0x7FC79A), peligro: hex(0xFF8A65)),
    ]

    /// Nombres en el orden que muestra la página de temas:
    /// Invierno primero si está desbloqueado, luego `todos` y
    /// Personalizado al final (Themes.shown + ALL).
    static func nombresEnOrden(inviernoDesbloqueado: Bool) -> [String] {
        var nombres: [String] = inviernoDesbloqueado
            ? [invierno.nombre] : []
        nombres += todos.map { $0.nombre }
        nombres.append("Personalizado")
        return nombres
    }

    /// Una línea sobre qué es el tema (`Themes.line`, en español).
    static func descripcion(_ nombre: String) -> String {
        switch nombre {
        case "Negro": return "Negro verdadero, y nada se mueve."
        case "Aurora":
            return "Auroras boreales moviéndose despacio."
        case "Contornos":
            return "Las líneas de un mapa, quietas."
        case "Horizonte":
            return "Cielo arriba, colinas abajo. Estrellitas a la deriva."
        case "Papel":
            return "Claro y tranquilo, igual de día que de noche."
        case "Monocromo":
            return "Solo grises, del blanco al negro. Nada se mueve."
        case "Escarcha":
            return "Cristal helado, con formas de luz fluyendo detrás."
        case "Iridiscente":
            return "Colores que cambian como una pompa de jabón, despacio."
        case "Cristal":
            return "Paneles de cristal claro que doblan la luz de detrás."
        case "Arte del juego":
            return "El juego en el que estás llena la pantalla, difuminado."
        case "Personalizado":
            return "Tu propio color de fondo, con tu acento."
        case "Invierno":
            return "Edición limitada, invierno de 2026. Nieve cayendo suave."
        default:
            return "Cacahuetes a la deriva. Sigue el modo oscuro del sistema."
        }
    }

    static func buscar(_ nombre: String) -> TemaPeanuts {
        if nombre == invierno.nombre { return invierno }
        return todos.first { $0.nombre == nombre } ?? clasico
    }

    /// Tema personalizado del original: un fondo (página, tarjetas, texto,
    /// Listo y avisos) + un acento (botones y foco), colores exactos de
    /// PeanutsGround.* y PeanutsAccent.* en peanuts_themes.xml.
    static let fondosPersonalizados = ["Carbón", "Medianoche", "Bosque", "Claro"]
    static let acentosPersonalizados = ["Amarillo", "Naranja", "Coral", "Rosa",
                                        "Violeta", "Azul", "Cian", "Verde",
                                        "Lima", "Plata"]

    /// Colores de fondo del personalizado (CustomTheme
    /// COLOURS/COLOUR_NAMES, en su orden, nombres en español).
    static let coloresPersonalizados: [(nombre: String, valor: UInt32)] = [
        ("Pizarra", 0x2B3A55), ("Verde azulado", 0x1F4E5F),
        ("Pino", 0x2F5D3A), ("Bronce", 0x5C4A1E),
        ("Ladrillo", 0x6B2E2E), ("Ciruela", 0x5A2D5E),
        ("Iris", 0x3B3355), ("Grafito", 0x3A3A3A),
        ("Niebla", 0xC9D6E8), ("Arena", 0xE8D9C4),
        ("Salvia", 0xD5E8D4), ("Rosa", 0xF0D3DC),
    ]

    static func personalizado(fondo: String, acento: String) -> TemaPeanuts {
        personalizado(fondo: fondo, acento: acento,
                      color: nil, atenuacion: 0)
    }

    /// Personalizado con color de fondo: el color elegido,
    /// atenuado hacia el fondo (ground) al menos lo que el
    /// texto tranquilo necesita para leerse (Shade.least,
    /// contraste 4,6:1) y más si el jugador pide más
    /// atenuación (CustomTheme.dim). Sin color, el fondo es
    /// el del ground, como antes. La imagen de fondo, los
    /// paneles/esquinas/foco y exportar/importar del original
    /// aún no están: el fondo de las pantallas es un Color y
    /// eso pide tocar su render (otro frente).
    static func personalizado(fondo: String, acento: String,
                              color: String?,
                              atenuacion: Double) -> TemaPeanuts {
        let g = suelo(fondo)
        // Acento en versión para fondos oscuros o para Claro, como el original.
        let claro = g.8 == 1
        let a: (UInt32, UInt32)
        switch (acento, claro) {
        case ("Naranja", false): a = (0xFF9F5A, 0x2E1404)
        case ("Naranja", true): a = (0xB04E18, 0xFFFFFF)
        case ("Coral", false): a = (0xFF8A7A, 0x3A0F0A)
        case ("Coral", true): a = (0xB83A2E, 0xFFFFFF)
        case ("Rosa", false): a = (0xFF8FC8, 0x3A0A24)
        case ("Rosa", true): a = (0xA83370, 0xFFFFFF)
        case ("Violeta", false): a = (0xB9A4FF, 0x1A0F3D)
        case ("Violeta", true): a = (0x5B45B8, 0xFFFFFF)
        case ("Azul", false): a = (0x8DB8FF, 0x0A1A3A)
        case ("Azul", true): a = (0x2D5BA8, 0xFFFFFF)
        case ("Cian", false): a = (0x6FD8E8, 0x062A30)
        case ("Cian", true): a = (0x0B6E80, 0xFFFFFF)
        case ("Verde", false): a = (0x8EDDB0, 0x0E2619)
        case ("Verde", true): a = (0x2E7A4E, 0xFFFFFF)
        case ("Lima", false): a = (0xCBE36A, 0x1F2A05)
        case ("Lima", true): a = (0x4F6B0E, 0xFFFFFF)
        case ("Plata", false): a = (0xE4E0D8, 0x24211D)
        case ("Plata", true): a = (0x4A4F57, 0xFFFFFF)
        case (_, true): a = (0x8A6400, 0xFFFFFF)
        default: a = (0xFFD43B, 0x3B2611)
        }
        var fondoPagina: UInt32 = g.0
        if let color,
           let elegido = coloresPersonalizados.first(
            where: { $0.nombre == color }) {
            let minima: Double = atenuacionMinima(
                color: elegido.valor, fondo: g.0, textoTranquilo: g.5)
            let parte: Double = min(0.95, max(minima, atenuacion))
            fondoPagina = mezclado(elegido.valor, hacia: g.0,
                                   parte: parte)
        }
        return TemaPeanuts(nombre: "Personalizado",
                           fondo: hex(fondoPagina), tarjeta: hex(g.1), bordeTarjeta: hex(g.2),
                           tinte: hex(g.3), primario: hex(a.0), sobrePrimario: hex(a.1),
                           texto: hex(g.4), texto2: hex(g.5), acento: hex(a.0),
                           hoja: hex(g.6), peligro: hex(g.7))
    }

    private static func suelo(_ fondo: String)
        -> (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32,
            UInt32, UInt32, UInt32) {
        switch fondo {
        case "Medianoche": return (0x0B1020, 0x141A2E, 0x26304A, 0x1C2440, 0xEEF2F8, 0xA9B4C8, 0x7FD6A6, 0xFF8F85, 0)
        case "Bosque": return (0x0C1511, 0x14201A, 0x25352C, 0x1C2B23, 0xEDF3EE, 0xA6B8AD, 0x8EDDB0, 0xFF8C82, 0)
        case "Claro": return (0xF4F1EC, 0xFFFFFF, 0xE2DDD4, 0xECE7DF, 0x1E2226, 0x59606A, 0x2E7A4E, 0xB3261E, 1)
        default: return (0x0E0D0C, 0x191714, 0x2C2925, 0x242120, 0xF7F2EA, 0xB8AFA3, 0x7FC79A, 0xFF8A65, 0)
        }
    }

    /// La mínima del color/fondo elegidos: el slider de
    /// atenuación nace ahí, como ThemePage (r61).
    static func atenuacionMinima(fondo: String,
                                 color: String?) -> Double {
        guard let color,
              let elegido = coloresPersonalizados.first(
                where: { $0.nombre == color }) else { return 0 }
        let g = suelo(fondo)
        return atenuacionMinima(color: elegido.valor,
                                fondo: g.0, textoTranquilo: g.5)
    }

    /// Tema efectivo según ajustes (incluye Personalizado).
    /// Invierno sin desbloquear lee como Clásico, como
    /// `Themes.current` con una elección restaurada.
    static func efectivo(_ ajustes: AjustesApp) -> TemaPeanuts {
        if ajustes.tema == "Personalizado" {
            return personalizado(
                fondo: ajustes.temaFondoPersonalizado,
                acento: ajustes.temaAcentoPersonalizado,
                color: ajustes.temaColorPersonalizado,
                atenuacion: ajustes.temaAtenuacionPersonalizado)
        }
        if ajustes.tema == invierno.nombre,
           !ajustes.temaInviernoDesbloqueado {
            return clasico
        }
        return buscar(ajustes.tema)
    }

    /// Nombre que se enseña como elegido: el del tema efectivo
    /// (Invierno sin desbloquear y un nombre desconocido leen
    /// como Clásico, `Themes.current`).
    static func nombreVisible(_ ajustes: AjustesApp) -> String {
        efectivo(ajustes).nombre
    }

    // MARK: - Atenuación (Shade)

    /// `color` con la parte `parte` de `hacia` encima, opaco
    /// (Shade.blend).
    static func mezclado(_ color: UInt32, hacia: UInt32,
                         parte: Double) -> UInt32 {
        // parte fuera de 0...1 (o NaN de un ajuste
        // guardado roto) salía de 0...255 y UInt32(...)
        // crasheaba al pintar el tema.
        let parte = parte.isFinite
            ? min(1, max(0, parte)) : 0
        func canal(_ desplazamiento: UInt32) -> UInt32 {
            let a: Double = Double((color >> desplazamiento) & 0xFF)
            let b: Double = Double((hacia >> desplazamiento) & 0xFF)
            return UInt32((a * (1 - parte) + b * parte).rounded())
        }
        return (canal(16) << 16) | (canal(8) << 8) | canal(0)
    }

    /// La menor atenuación (0...0,95) con la que el texto
    /// tranquilo da 4,6:1 sobre el color atenuado
    /// (Shade.least de un color).
    static func atenuacionMinima(color: UInt32, fondo: UInt32,
                                 textoTranquilo: UInt32) -> Double {
        for paso in 0...95 {
            let parte: Double = Double(paso) / 100
            if contraste(mezclado(color, hacia: fondo, parte: parte),
                         textoTranquilo) >= 4.6 {
                return parte
            }
        }
        return 0.95
    }

    private static func contraste(_ a: UInt32, _ b: UInt32) -> Double {
        let la: Double = luminancia(a)
        let lb: Double = luminancia(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func luminancia(_ color: UInt32) -> Double {
        func lineal(_ desplazamiento: UInt32) -> Double {
            let v: Double = Double((color >> desplazamiento) & 0xFF) / 255
            return v <= 0.03928 ? v / 12.92
                : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * lineal(16) + 0.7152 * lineal(8)
            + 0.0722 * lineal(0)
    }

    // MARK: - Desbloqueo de Invierno (ThemeUnlock)

    /// SHA-256 del código de Invierno, el mismo que guarda el
    /// original (`ThemeUnlock.KNOWN`): el archivo no se puede
    /// fabricar desde las fuentes.
    private static let huellaInvierno: String =
        "8c5a3cff8e66aa65609fb9296ffce665137c5bda075cd6cdb6fe51013b7fcbdc"

    /// El tema que desbloquea este archivo, o nil: un zip con
    /// una entrada `peanuts-unlock.txt` de líneas
    /// `theme=<clave>` y `code=<código>`, como el original.
    /// Devuelve el nombre en español («Invierno»).
    static func temaDesbloqueado(porArchivo datos: Data) -> String? {
        guard let texto = entradaDesbloqueo(datos) else { return nil }
        var tema: String?
        var codigo: String?
        // Como ThemeUnlock: split("\\r?\\n") y trim()
        // de Java. .newlines partía también por
        // U+2028/CR suelto y .whitespaces recortaba el
        // NBSP: un archivo que allí no desbloquea
        // desbloqueaba aquí (r54).
        for linea in texto.split(separator: "\n",
                                 omittingEmptySubsequences: false) {
            guard let corte = linea.firstIndex(of: "=") else { continue }
            let clave = ModKits.recortarJava(
                String(linea[..<corte]))
            let valor = ModKits.recortarJava(
                String(linea[linea.index(after: corte)...]))
            if clave == "theme" { tema = valor }
            if clave == "code" { codigo = valor }
        }
        guard tema == "winter", let codigo else { return nil }
        let huella: String = SHA256.hash(data: Data(codigo.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return huella == huellaInvierno ? invierno.nombre : nil
    }

    /// La entrada de desbloqueo del zip (máx. 4 KB, como el
    /// original), guardada o deflate (Inflar, el lector de
    /// FormatoPncV2). Solo se mira la primera entrada con ese
    /// nombre; un zip ilegible no desbloquea nada.
    private static func entradaDesbloqueo(_ datos: Data) -> String? {
        // Primero el directorio central: un zip escrito en
        // flujo (data descriptor, bit 3) lleva los tamaños
        // a cero en la cabecera local y el escaneo local no
        // encontraba la entrada ni saltaba a la siguiente,
        // aunque el ZipInputStream del original lo lee sin
        // problema (r35). Sin directorio central legible se
        // cae al escaneo local de siempre.
        let central = entradaDesbloqueoCentral([UInt8](datos))
        if central.encontrada { return central.texto }
        return entradaDesbloqueoLocal(datos)
    }

    /// La entrada según el directorio central (EOCD +
    /// cabeceras PK\x01\x02), con el extra zip64 cuando un
    /// tamaño o el desplazamiento vienen saturados.
    /// `encontrada` distingue «no hay directorio/entrada»
    /// (se prueba el escaneo local) de «la entrada está
    /// pero no vale» (no desbloquea, como el original).
    private static func entradaDesbloqueoCentral(
        _ bytes: [UInt8]) -> (encontrada: Bool, texto: String?) {
        func u16(_ i: Int) -> Int? {
            guard i >= 0, i + 1 < bytes.count else { return nil }
            return Int(bytes[i]) | Int(bytes[i + 1]) << 8
        }
        func u32(_ i: Int) -> Int? {
            guard i >= 0, i + 3 < bytes.count else { return nil }
            return Int(bytes[i]) | Int(bytes[i + 1]) << 8
                | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24
        }
        func u64(_ i: Int) -> UInt64? {
            guard i >= 0, i + 7 < bytes.count else { return nil }
            var valor: UInt64 = 0
            for k in 0..<8 {
                valor |= UInt64(bytes[i + k]) << UInt64(8 * k)
            }
            return valor
        }
        guard bytes.count >= 22 else { return (false, nil) }
        // EOCD: firma PK\x05\x06 con su comentario cerrando
        // el archivo, en los últimos 64 KB + 22.
        var eocd: Int?
        let suelo = max(0, bytes.count - 22 - 65_535)
        var i = bytes.count - 22
        while i >= suelo {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B,
               bytes[i + 2] == 0x05, bytes[i + 3] == 0x06,
               let comentario = u16(i + 20),
               i + 22 + comentario == bytes.count {
                eocd = i
                break
            }
            i -= 1
        }
        guard let eocd, let entradas16 = u16(eocd + 10),
              let cdTam32 = u32(eocd + 12),
              let cdInicio32 = u32(eocd + 16)
        else { return (false, nil) }
        var entradas = entradas16
        var cdTam = cdTam32
        var cdInicio = cdInicio32
        if entradas == 0xFFFF || cdTam == 0xFFFF_FFFF
            || cdInicio == 0xFFFF_FFFF {
            // EOCD zip64 (localizador PK\x06\x07 justo
            // antes del EOCD y registro PK\x06\x06):
            // un zip pequeño escrito con extensiones
            // zip64 saturaba los campos clásicos y
            // caía al escaneo local, que con
            // descriptor de datos no encuentra la
            // entrada; el lector en flujo del
            // original lo desbloquea (r73).
            let loc = eocd - 20
            guard loc >= 0,
                  bytes[loc] == 0x50, bytes[loc + 1] == 0x4B,
                  bytes[loc + 2] == 0x06,
                  bytes[loc + 3] == 0x07,
                  u32(loc + 4) == 0, u32(loc + 16) == 1,
                  let rec64 = u64(loc + 8),
                  rec64 <= UInt64(bytes.count),
                  let total64 = u64(Int(rec64) + 32),
                  let tam64 = u64(Int(rec64) + 40),
                  let inicio64 = u64(Int(rec64) + 48),
                  Int(rec64) + 56 <= loc,
                  bytes[Int(rec64)] == 0x50,
                  bytes[Int(rec64) + 1] == 0x4B,
                  bytes[Int(rec64) + 2] == 0x06,
                  bytes[Int(rec64) + 3] == 0x06,
                  u32(Int(rec64) + 16) == 0,
                  u32(Int(rec64) + 20) == 0,
                  total64 <= UInt64(bytes.count),
                  tam64 <= UInt64(bytes.count),
                  inicio64 <= UInt64(bytes.count)
            else { return (false, nil) }
            entradas = Int(total64)
            cdTam = Int(tam64)
            cdInicio = Int(inicio64)
        }
        guard cdInicio + cdTam <= bytes.count
        else { return (false, nil) }
        // Duplicadas con el mismo nombre: el original lee
        // en flujo y gana la primera del archivo; el
        // central puede listarlas en otro orden y aquí
        // ganaba la primera del central, otra entrada
        // (r55). Se elige la de menor desplazamiento
        // local antes de procesar ninguna.
        var posElegida: Int?
        var offsetElegido = Int.max
        var pre = cdInicio
        for _ in 0..<entradas {
            guard pre + 46 <= cdInicio + cdTam,
                  bytes[pre] == 0x50, bytes[pre + 1] == 0x4B,
                  bytes[pre + 2] == 0x01, bytes[pre + 3] == 0x02,
                  let nLargo = u16(pre + 28),
                  let eLargo = u16(pre + 30),
                  let cLargo = u16(pre + 32),
                  let off = u32(pre + 42),
                  pre + 46 + nLargo + eLargo + cLargo
                      <= cdInicio + cdTam
            else { return (false, nil) }
            if String(bytes: bytes[(pre + 46)
                                   ..<(pre + 46 + nLargo)],
                      encoding: .utf8)
                == "peanuts-unlock.txt",
               off < offsetElegido {
                offsetElegido = off
                posElegida = pre
            }
            pre += 46 + nLargo + eLargo + cLargo
        }
        var pos = cdInicio
        for _ in 0..<entradas {
            guard pos + 46 <= cdInicio + cdTam,
                  bytes[pos] == 0x50, bytes[pos + 1] == 0x4B,
                  bytes[pos + 2] == 0x01, bytes[pos + 3] == 0x02,
                  let banderas = u16(pos + 8),
                  let metodo = u16(pos + 10),
                  let crcCentral = u32(pos + 16),
                  let comprimido32 = u32(pos + 20),
                  let sinComprimir32 = u32(pos + 24),
                  let nombreLargo = u16(pos + 28),
                  let extraLargo = u16(pos + 30),
                  let comentarioLargo = u16(pos + 32),
                  let offset32 = u32(pos + 42)
            else { return (false, nil) }
            let nombreInicio = pos + 46
            let extraInicio = nombreInicio + nombreLargo
            let siguiente = extraInicio + extraLargo + comentarioLargo
            guard siguiente <= cdInicio + cdTam else {
                return (false, nil)
            }
            let nombre = String(
                bytes: bytes[nombreInicio..<extraInicio],
                encoding: .utf8)
            if nombre == "peanuts-unlock.txt",
               pos == posElegida {
                var comprimido = UInt64(comprimido32)
                var sinComprimir = UInt64(sinComprimir32)
                var offset = UInt64(offset32)
                if comprimido32 == 0xFFFF_FFFF
                    || sinComprimir32 == 0xFFFF_FFFF
                    || offset32 == 0xFFFF_FFFF {
                    // Extra zip64 (0x0001): sin comprimir,
                    // comprimido y desplazamiento, solo los
                    // que venían saturados, en ese orden.
                    var campo = extraInicio
                    var resuelto = false
                    while campo + 4 <= extraInicio + extraLargo {
                        guard let id = u16(campo),
                              let tam = u16(campo + 2),
                              campo + 4 + tam
                                <= extraInicio + extraLargo
                        else { break }
                        if id == 0x0001 {
                            // Cada valor dentro del campo
                            // extra: u64 solo miraba el
                            // archivo entero y un extra
                            // truncado leía el campo o el
                            // comentario siguiente como
                            // tamaño/desplazamiento.
                            let finCampo = campo + 4 + tam
                            var cursor = campo + 4
                            if sinComprimir32 == 0xFFFF_FFFF {
                                guard cursor + 8 <= finCampo,
                                      let v = u64(cursor)
                                else { return (true, nil) }
                                sinComprimir = v
                                cursor += 8
                            }
                            if comprimido32 == 0xFFFF_FFFF {
                                guard cursor + 8 <= finCampo,
                                      let v = u64(cursor)
                                else { return (true, nil) }
                                comprimido = v
                                cursor += 8
                            }
                            if offset32 == 0xFFFF_FFFF {
                                guard cursor + 8 <= finCampo,
                                      let v = u64(cursor)
                                else { return (true, nil) }
                                offset = v
                            }
                            resuelto = true
                            break
                        }
                        campo += 4 + tam
                    }
                    guard resuelto else { return (true, nil) }
                }
                // Sin comprimir declarado dentro del
                // tope antes de copiar/inflar, y sin
                // cifrar (bit 0): una entrada guardada
                // de MiB se copiaba entera para tirar
                // luego por el tope de 4 KB.
                guard offset <= UInt64(bytes.count),
                      comprimido <= UInt64(bytes.count),
                      sinComprimir <= 4096,
                      metodo != 0 || comprimido <= 4096,
                      banderas & 1 == 0
                else { return (true, nil) }
                let local = Int(offset)
                guard local + 30 <= bytes.count,
                      bytes[local] == 0x50, bytes[local + 1] == 0x4B,
                      bytes[local + 2] == 0x03,
                      bytes[local + 3] == 0x04,
                      let banderasLocal = u16(local + 6),
                      let metodoLocal = u16(local + 8),
                      let nombreLocal = u16(local + 26),
                      let extraLocal = u16(local + 28),
                      banderasLocal & 1 == 0,
                      metodoLocal == metodo
                else { return (true, nil) }
                // La cabecera local tiene que ser la
                // misma entrada que nombra el central:
                // sin contrastar, un central falso
                // apuntaba a los datos de otra entrada
                // y desbloqueaba con un código que el
                // lector en flujo del original nunca
                // veía bajo ese nombre (r36 nombrado).
                let nombreLocalInicio = local + 30
                guard nombreLocalInicio + nombreLocal
                        <= bytes.count,
                      String(
                          bytes: bytes[nombreLocalInicio
                              ..<(nombreLocalInicio
                                  + nombreLocal)],
                          encoding: .utf8)
                          == "peanuts-unlock.txt"
                else { return (true, nil) }
                let datosInicio = local + 30 + nombreLocal + extraLocal
                let datosFin = datosInicio + Int(comprimido)
                guard datosInicio <= bytes.count,
                      datosFin <= bytes.count
                else { return (true, nil) }
                let crudo = Data(bytes[datosInicio..<datosFin])
                let claro: Data?
                switch metodo {
                case 0: claro = crudo
                case 8: claro = try? Inflar.descomprimir(
                    crudo, maximo: 4096)
                default: claro = nil
                }
                // CRC como ZipInputStream: sin mirarlo, una
                // entrada corrupta con el código legible
                // desbloqueaba aquí y allí no (r55).
                guard let claro, claro.count <= 4096,
                      ZipPnc.crc32(claro) == UInt32(crcCentral)
                else {
                    return (true, nil)
                }
                // Con reemplazo, como el toString(UTF-8)
                // del original: un byte Latin-1 en un
                // comentario rechazaba aquí el archivo
                // entero y allí desbloqueaba (r55).
                return (true, String(decoding: claro,
                                     as: UTF8.self))
            }
            pos = siguiente
        }
        return (false, nil)
    }

    private static func entradaDesbloqueoLocal(_ datos: Data) -> String? {
        let bytes: [UInt8] = [UInt8](datos)
        func u16(_ i: Int) -> Int? {
            guard i + 1 < bytes.count else { return nil }
            return Int(bytes[i]) | Int(bytes[i + 1]) << 8
        }
        func u32(_ i: Int) -> Int? {
            guard i + 3 < bytes.count else { return nil }
            return Int(bytes[i]) | Int(bytes[i + 1]) << 8
                | Int(bytes[i + 2]) << 16 | Int(bytes[i + 3]) << 24
        }
        var i: Int = 0
        // Cabeceras locales PK\x03\x04, una tras otra.
        while i + 30 <= bytes.count, bytes[i] == 0x50,
              bytes[i + 1] == 0x4B, bytes[i + 2] == 0x03,
              bytes[i + 3] == 0x04 {
            guard let banderas = u16(i + 6),
                  let metodo = u16(i + 8),
                  let crcLocal = u32(i + 14),
                  let comprimido = u32(i + 18),
                  let sinComprimir = u32(i + 22),
                  let nombreLargo = u16(i + 26),
                  let extraLargo = u16(i + 28) else { return nil }
            let nombreInicio: Int = i + 30
            let datosInicio: Int = nombreInicio + nombreLargo + extraLargo
            guard datosInicio + comprimido <= bytes.count,
                  nombreInicio + nombreLargo <= bytes.count
            else { return nil }
            let nombre = String(
                bytes: bytes[nombreInicio..<(nombreInicio + nombreLargo)],
                encoding: .utf8)
            if nombre == "peanuts-unlock.txt" {
                // Cifrada o con más de 4 KB declarados no
                // vale, como en la vía central: sin esto
                // una guardada de MiB se copiaba entera
                // para tirarla por el tope.
                guard banderas & 1 == 0, sinComprimir <= 4096,
                      metodo != 0 || comprimido <= 4096
                else { return nil }
                let crudo = Data(bytes[datosInicio..<(datosInicio + comprimido)])
                let claro: Data?
                switch metodo {
                case 0: claro = crudo
                // Tope al inflar, no después: la entrada vale
                // 4 KB y sin tope inflaba hasta 96 MiB.
                case 8: claro = try? Inflar.descomprimir(
                    crudo, maximo: 4096)
                default: claro = nil
                }
                // CRC de la cabecera local, como la vía
                // central (con descriptor va a cero aquí y
                // manda el central; esta vía es el respaldo).
                guard let claro, claro.count <= 4096,
                      banderas & 8 != 0
                          || ZipPnc.crc32(claro)
                              == UInt32(crcLocal)
                else { return nil }
                return String(decoding: claro, as: UTF8.self)
            }
            i = datosInicio + comprimido
        }
        return nil
    }
}
