import SwiftUI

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

    static let todos: [TemaPeanuts] = [
        // Clásico: crema cálida, amarillo Peanuts, verde hoja
        TemaPeanuts(nombre: "Clásico",
                    fondo: hex(0xFFF6E0), tarjeta: hex(0xFFFDF6), bordeTarjeta: hex(0xF1DFAE),
                    tinte: hex(0xFFF0C2), primario: hex(0xFFD43B), sobrePrimario: hex(0x3B2611),
                    texto: hex(0x3B2A1A), texto2: hex(0x7A6347), acento: hex(0x9A6400),
                    hoja: hex(0x1E5B3A), peligro: hex(0xB83A12)),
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
        // Arte del juego: grises neutros bajo cualquier carátula, amarillo de la app
        TemaPeanuts(nombre: "Arte del juego",
                    fondo: hex(0x0E0D0C), tarjeta: hex(0x191714), bordeTarjeta: hex(0x2C2925),
                    tinte: hex(0x242120), primario: hex(0xFFD43B), sobrePrimario: hex(0x3B2611),
                    texto: hex(0xF7F2EA), texto2: hex(0xB8AFA3), acento: hex(0xFFD43B),
                    hoja: hex(0x7FC79A), peligro: hex(0xFF8A65)),
        // Invierno: azul marino de noche nevada, dorado vela
        TemaPeanuts(nombre: "Invierno",
                    fondo: hex(0x0B1426), tarjeta: hex(0x13203A), bordeTarjeta: hex(0x26385A),
                    tinte: hex(0x1B2B47), primario: hex(0xF4C866), sobrePrimario: hex(0x2B1B04),
                    texto: hex(0xF2F6FC), texto2: hex(0xB7C4DA), acento: hex(0x8FCBFF),
                    hoja: hex(0x86DDAA), peligro: hex(0xFF8F8F)),
        // Monocromo: solo grises
        TemaPeanuts(nombre: "Monocromo",
                    fondo: hex(0x111111), tarjeta: hex(0x1B1B1B), bordeTarjeta: hex(0x2E2E2E),
                    tinte: hex(0x262626), primario: hex(0xEDEDED), sobrePrimario: hex(0x111111),
                    texto: hex(0xF2F2F2), texto2: hex(0xA8A8A8), acento: hex(0xEDEDED),
                    hoja: hex(0xD4D4D4), peligro: hex(0xE6E6E6)),
        // Escarcha: cristal helado claro, azul hielo profundo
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
        // Cristal (Lens/Glass): tinta profunda, paneles de cristal, botones perla
        TemaPeanuts(nombre: "Cristal",
                    fondo: hex(0x070A14), tarjeta: hex(0x161C30), bordeTarjeta: hex(0x2E3757),
                    tinte: hex(0x222A47), primario: hex(0xEAF2FF), sobrePrimario: hex(0x0B1430),
                    texto: hex(0xF5F8FF), texto2: hex(0xCDD5EC), acento: hex(0x9CCFFF),
                    hoja: hex(0x7FE3B0), peligro: hex(0xFF8FA0)),
    ]

    static func buscar(_ nombre: String) -> TemaPeanuts {
        todos.first { $0.nombre == nombre } ?? todos[0]
    }

    /// Tema personalizado del original: un fondo (página, tarjetas, texto,
    /// Listo y avisos) + un acento (botones y foco), colores exactos de
    /// PeanutsGround.* y PeanutsAccent.* en peanuts_themes.xml.
    static let fondosPersonalizados = ["Carbón", "Medianoche", "Bosque", "Claro"]
    static let acentosPersonalizados = ["Amarillo", "Naranja", "Coral", "Rosa",
                                        "Violeta", "Azul", "Cian", "Verde",
                                        "Lima", "Plata"]

    static func personalizado(fondo: String, acento: String) -> TemaPeanuts {
        let g: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32)
        switch fondo {
        case "Medianoche": g = (0x0B1020, 0x141A2E, 0x26304A, 0x1C2440, 0xEEF2F8, 0xA9B4C8, 0x7FD6A6, 0xFF8F85, 0)
        case "Bosque": g = (0x0C1511, 0x14201A, 0x25352C, 0x1C2B23, 0xEDF3EE, 0xA6B8AD, 0x8EDDB0, 0xFF8C82, 0)
        case "Claro": g = (0xF4F1EC, 0xFFFFFF, 0xE2DDD4, 0xECE7DF, 0x1E2226, 0x59606A, 0x2E7A4E, 0xB3261E, 1)
        default: g = (0x0E0D0C, 0x191714, 0x2C2925, 0x242120, 0xF7F2EA, 0xB8AFA3, 0x7FC79A, 0xFF8A65, 0)
        }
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
        return TemaPeanuts(nombre: "Personalizado",
                           fondo: hex(g.0), tarjeta: hex(g.1), bordeTarjeta: hex(g.2),
                           tinte: hex(g.3), primario: hex(a.0), sobrePrimario: hex(a.1),
                           texto: hex(g.4), texto2: hex(g.5), acento: hex(a.0),
                           hoja: hex(g.6), peligro: hex(g.7))
    }

    /// Tema efectivo según ajustes (incluye Personalizado).
    static func efectivo(_ ajustes: AjustesApp) -> TemaPeanuts {
        ajustes.tema == "Personalizado"
            ? personalizado(fondo: ajustes.temaFondoPersonalizado,
                            acento: ajustes.temaAcentoPersonalizado)
            : buscar(ajustes.tema)
    }
}
