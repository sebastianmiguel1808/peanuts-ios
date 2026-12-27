import Foundation

/// Importar mandos de RetroArch y ARMSX2, como el original 0.2.3-1
/// (`touch/OverlayImport.java` + `touch/Armsx2Import.java`, leídos por
/// `Pnc.read`): el formato ajeno se convierte a nuestra disposición y
/// no se guarda ni se exporta tal cual. Lo que no tiene botón de
/// Switch queda fuera y se lista, igual que en el original. Un
/// control que el archivo no trae queda oculto en su sitio por
/// defecto.
enum ImportarMandos {
    struct Resultado {
        let disposicion: DisposicionTactil
        let fuera: [String]
        let origen: String   // «RetroArch» / «ARMSX2»
    }

    /// nil si no es ni un overlay de RetroArch ni un perfil ARMSX2
    /// (entonces manda el lector `.pnc`).
    static func convertir(_ datos: Data) -> Resultado? {
        guard datos.count <= 4 << 20,
              var texto = String(data: datos, encoding: .utf8)
        else { return nil }
        if texto.hasPrefix("\u{FEFF}") { texto.removeFirst() }
        if let armsx2 = armsx2(texto) { return armsx2 }
        return retroArch(texto)
    }

    // MARK: Común

    /// id nuestro (ElementoTactil) por id del original (ControlsDoc).
    private static let nuestro: [String: String] = [
        "a": "A", "b": "B", "x": "X", "y": "Y", "l": "L", "r": "R",
        "zl": "ZL", "zr": "ZR", "l3": "L3", "r3": "R3",
        "plus": "mas", "minus": "menos", "dpad": "cruceta",
        "stick_l": "stickL", "stick_r": "stickR",
        "home": "home", "capture": "capture",
    ]
    private static let etiqueta: [String: String] = [
        "A": "A", "B": "B", "X": "X", "Y": "Y", "L": "L", "R": "R",
        "ZL": "ZL", "ZR": "ZR", "L3": "L3", "R3": "R3",
        "mas": "+", "menos": "−", "cruceta": "✚",
        "stickL": "◉", "stickR": "◉", "home": "⌂", "capture": "▣",
    ]

    private static func disposicion(
        colocados: [String: (x: Double, y: Double, escala: Double, visible: Bool)],
        combinados: [String]
    ) -> DisposicionTactil {
        var d = DisposicionTactil()
        d.elementos = DisposicionTactil.elementosPorDefecto.map { defecto in
            guard let c = colocados[defecto.id] else {
                var oculto = defecto
                oculto.visible = false
                return oculto
            }
            return ElementoTactil(
                id: defecto.id, etiqueta: defecto.etiqueta,
                x: min(max(c.x, 0), 1), y: min(max(c.y, 0), 1),
                escala: min(max(c.escala, 0.5), 4.0), visible: c.visible)
        }
        d.botonesCombinados = combinados
        return d
    }

    // MARK: RetroArch (overlay .cfg)

    private static func retroArch(_ texto: String) -> Resultado? {
        // Como OverlayImport.looksLike: lo nuestro/ARMSX2 es JSON.
        guard !texto.trimmingCharacters(in: .whitespacesAndNewlines)
            .hasPrefix("{") else { return nil }
        var kv: [String: String] = [:]
        for linea in texto.split(separator: "\n") {
            let t = linea.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") { continue }
            guard let eq = t.firstIndex(of: "="), eq > t.startIndex
            else { continue }
            var v = String(t[t.index(after: eq)...])
                .trimmingCharacters(in: .whitespaces)
            if v.hasPrefix("\"") {
                let resto = v.dropFirst()
                v = resto.firstIndex(of: "\"").map { String(resto[..<$0]) }
                    ?? String(resto)
            } else if let hash = v.firstIndex(of: "#") {
                v = String(v[..<hash]).trimmingCharacters(in: .whitespaces)
            }
            kv[String(t[..<eq]).trimmingCharacters(in: .whitespaces)
                .lowercased()] = v
        }
        func cuenta(_ clave: String, _ maximo: Int) -> Int {
            guard let n = kv[clave].flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) })
            else { return 0 }
            return min(max(n, 0), maximo)
        }
        func numeros(_ texto: String?, _ n: Int) -> [Double]? {
            guard let texto else { return nil }
            let partes = texto.split(separator: ",")
            guard partes.count == n else { return nil }
            var salida: [Double] = []
            for parte in partes {
                guard let v = Double(parte.trimmingCharacters(in: .whitespaces)),
                      v.isFinite else { return nil }
                salida.append(v)
            }
            return salida
        }
        let overlays = cuenta("overlays", 16)
        guard overlays > 0 else { return nil }

        var mejor: (colocados: [String: (Double, Double, Double, Bool)],
                    combinados: [String], fuera: [String], tomados: Int)?
        var algunoNormalizado = false
        for i in 0..<overlays {
            let o = "overlay\(i)_"
            let descs = cuenta(o + "descs", 128)
            if descs > 0, kv[o + "normalized"]?.lowercased() != "true" {
                continue
            }
            algunoNormalizado = true
            var rect = numeros(kv[o + "rect"], 4) ?? [0, 0, 1, 1]
            if rect[2] <= 0 || rect[3] <= 0 { rect = [0, 0, 1, 1] }
            var colocados: [String: (Double, Double, Double, Bool)] = [:]
            var combinados: [String] = []
            var fuera: [String] = []
            var tomados = 0
            var pad: (Double, Double, Double, Double)?  // l, t, r, b
            for j in 0..<descs {
                guard let d = kv[o + "desc\(j)"] else { continue }
                let f = d.split(separator: ",", omittingEmptySubsequences: false)
                guard f.count >= 6,
                      let n = numeros("\(f[1]),\(f[2]),\(f[4]),\(f[5])", 4)
                else { continue }
                let x = rect[0] + n[0] * rect[2]
                let y = rect[1] + n[1] * rect[3]
                let rx = abs(n[2] * rect[2]), ry = abs(n[3] * rect[3])
                var pulsaciones: [String] = []
                var propio: String?
                var direcciones = true
                for crudo in f[0].lowercased().split(separator: "|") {
                    let nombre = crudo.trimmingCharacters(in: .whitespaces)
                    let id = idRetroArch(nombre)
                    if id == nil {
                        if !nombre.isEmpty, nombre != "null",
                           !fuera.contains(nombre) { fuera.append(nombre) }
                        continue
                    }
                    if id != "dpad" { direcciones = false }
                    if let pulsa = pulsacionRetroArch(nombre) {
                        pulsaciones.append(pulsa)
                    }
                    if propio == nil { propio = id }
                }
                guard let propio else { continue }
                if direcciones {
                    let a = (x - rx, y - ry, x + rx, y + ry)
                    pad = pad.map {
                        (min($0.0, a.0), min($0.1, a.1),
                         max($0.2, a.2), max($0.3, a.3))
                    } ?? a
                    continue
                }
                // Diámetro como fracción de pantalla → escala 0,5×–4×
                // (un botón por defecto ocupa ~0,10 de ancho).
                let escala = (2 * (rx * ry).squareRoot()) / 0.10
                guard let idNuestro = nuestro[propio] else { continue }
                if pulsaciones.count <= 1, colocados[idNuestro] == nil {
                    colocados[idNuestro] = (x, y, escala, true)
                    tomados += 1
                } else if !pulsaciones.isEmpty {
                    let combo = pulsaciones
                        .compactMap { nuestro[$0] ?? $0 }
                        .map { etiqueta[$0] ?? $0 }
                        .joined(separator: "+")
                    if !combinados.contains(combo) {
                        combinados.append(combo)
                        tomados += 1
                    }
                }
            }
            if let pad, let idPad = nuestro["dpad"] {
                let ancho = pad.2 - pad.0, alto = pad.3 - pad.1
                colocados[idPad] = ((pad.0 + pad.2) / 2, (pad.1 + pad.3) / 2,
                                    max(ancho, alto) / 0.13, true)
                tomados += 1
            }
            if mejor == nil || tomados > mejor!.tomados {
                mejor = (colocados, combinados, fuera, tomados)
            }
        }
        guard algunoNormalizado, let mejor, mejor.tomados > 0 else {
            return nil
        }
        return Resultado(
            disposicion: disposicion(colocados: mejor.colocados,
                                     combinados: mejor.combinados),
            fuera: mejor.fuera, origen: "RetroArch")
    }

    private static func idRetroArch(_ nombre: String) -> String? {
        switch nombre {
        case "a", "b", "x", "y", "l", "r", "l3", "r3": return nombre
        case "l2": return "zl"
        case "r2": return "zr"
        case "start": return "plus"
        case "select": return "minus"
        case "up", "down", "left", "right", "dpad_area": return "dpad"
        case "analog_left": return "stick_l"
        case "analog_right": return "stick_r"
        case "menu_toggle": return "home"
        case "screenshot": return "capture"
        default: return nil
        }
    }

    private static func pulsacionRetroArch(_ nombre: String) -> String? {
        guard let id = idRetroArch(nombre) else { return nil }
        switch nombre {
        case "up", "down", "left", "right": return nombre
        case "dpad_area", "analog_left", "analog_right",
             "menu_toggle", "screenshot": return nil
        default: return id
        }
    }

    // MARK: ARMSX2 (perfil .touch.json)

    private static func armsx2(_ texto: String) -> Resultado? {
        guard let datos = texto.data(using: .utf8),
              let raiz = try? JSONSerialization.jsonObject(with: datos)
                as? [String: Any],
              let layout = raiz["layout"] as? [String: Any],
              let botones = layout["buttons"] as? [[String: Any]]
        else { return nil }
        var colocados: [String: (Double, Double, Double, Bool)] = [:]
        var fuera: [String] = []
        for boton in botones.prefix(128) {
            let suyo = boton["id"] as? String ?? ""
            guard let id = idArmsx2(suyo), let idNuestro = nuestro[id]
            else {
                if !suyo.isEmpty {
                    let nombre = nombreArmsx2(suyo)
                    if !fuera.contains(nombre) { fuera.append(nombre) }
                }
                continue
            }
            if colocados[idNuestro] != nil { continue }
            func numero(_ clave: String, _ defecto: Double) -> Double {
                let v = (boton[clave] as? NSNumber)?.doubleValue ?? defecto
                return v.isFinite ? v : defecto
            }
            // size en dp; 64 dp = escala 1, como el original.
            colocados[idNuestro] = (
                min(max(numero("x", 0.5), 0), 1),
                min(max(numero("y", 0.5), 0), 1),
                numero("size", 64) / 64,
                (boton["on"] as? Bool) != false)
            if (boton["hold"] as? Bool) == true {
                let nota = "mantener con un toque en \(nombreArmsx2(suyo))"
                if !fuera.contains(nota) { fuera.append(nota) }
            }
            if numero("turbo", 0) > 0 {
                let nota = "fuego rápido en \(nombreArmsx2(suyo))"
                if !fuera.contains(nota) { fuera.append(nota) }
            }
        }
        guard !colocados.isEmpty else { return nil }
        if raiz["portraitLayout"] is [String: Any] {
            fuera.append("la disposición vertical (aquí manda la horizontal)")
        }
        return Resultado(
            disposicion: disposicion(colocados: colocados, combinados: []),
            fuera: fuera, origen: "ARMSX2")
    }

    private static func idArmsx2(_ suyo: String) -> String? {
        switch suyo {
        case "CIRCLE": return "a"
        case "CROSS": return "b"
        case "TRIANGLE": return "x"
        case "SQUARE": return "y"
        case "L1": return "l"
        case "R1": return "r"
        case "L2": return "zl"
        case "R2": return "zr"
        case "START": return "plus"
        case "SELECT": return "minus"
        case "L3": return "l3"
        case "R3": return "r3"
        case "DPAD": return "dpad"
        case "L_STICK": return "stick_l"
        case "R_STICK": return "stick_r"
        case "SCREENSHOT": return "capture"
        default: return nil
        }
    }

    private static func nombreArmsx2(_ suyo: String) -> String {
        if suyo.range(of: "^[LR][1-3]$", options: .regularExpression) != nil {
            return suyo
        }
        let s = suyo.lowercased().replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? s : s.prefix(1).uppercased() + s.dropFirst()
    }
}
