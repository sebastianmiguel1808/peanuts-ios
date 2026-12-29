# Peanuts Native para iOS

Traducción de Peanuts Native v0.2.3-1 (Android) para que haga
exactamente lo mismo en iOS, con la interfaz en español, para
instalar sin firmar en LiveContainer. Solo cambian las adaptaciones
que iOS obliga: Metal en vez de Vulkan/Turnip, el companion como
panel en una pantalla y los selectores de archivos de iOS.

## Qué hay en este repo (y qué no)

Solo código nuestro: app SwiftUI en español (`ios/`), herramientas
(`tools/`) y archivos propios/modificados del motor. Auditorías en
local (límite 16 MiB); `catalogo.json`, `interruptores.json`,
`amiibo_db.tsv`, `standard.ttf`, `controller-art.txt`,
`nintendo_ext.ttf`, el PNG del icono, las copias de licencias
en `ios/`, `project.yml`, `fuentes-motor.txt` y
`host_msl_gen.h` los genera/copia CI (del upstream fijado o
con las herramientas del repo). El motor completo no se sube:
CI clona Peanuts
Native y nxnative fijados y reconstruye `engine/` según
`tools/motor-origenes.tsv` (compacto sin pérdida), verificando el
sha256 de cada copia (`tools/ci_reunir_motor.py`); el propio más
grande, `nvn_mtl.m`, viaja como parche en `tools/parches/` y se
reconstruye desde la base fijada con doble verificación de hash.

**Sin juegos, sin claves, sin firmware.** Como el original, cada
jugador aporta los archivos de su propia consola; nunca salen del
iPhone y nada se descarga sin su permiso.

## Licencia

GPL-3.0-or-later (ver `LICENSE` y el aviso en `NOTICE`), como
Peanuts Native. La mitad Apple/Metal viene de nxnative (MIT, ver
`LICENSE-MIT-nxnative`) y los terceros vendored conservan cada uno
su licencia.

## Compilar

GitHub Actions (`workflow_dispatch` o push): dmsh compila el
traductor NativeAOT; build clona upstream fijado, reúne el motor,
pasa tests Rust de kits, compila kits/packer/app en macOS, firma
ad-hoc con Increased Memory Limit, verifica Mach-O e IPA y sube
`PeanutsNative-iOS.ipa` (+ `.sha256`) y `build.log`.
