# Peanuts Native para iOS

Traducción de Peanuts Native v0.2.3-1 (Android) para que haga
exactamente lo mismo en iOS, con la interfaz en español, para
instalar sin firmar en LiveContainer. Solo cambian las adaptaciones
que iOS obliga: Metal en vez de Vulkan/Turnip, el companion como
panel en una pantalla y los selectores de archivos de iOS.

## Qué hay en este repo (y qué no)

Solo código nuestro: la app SwiftUI en español (`ios/`), herramientas
(`tools/`), auditorías (`audit/`) y los archivos propios/modificados
del motor. El motor completo no se sube: el workflow de CI clona
Peanuts Native y nxnative en commits fijados y reconstruye `engine/`
archivo a archivo según `tools/motor-origenes.tsv`, verificando el
sha256 de cada copia (`tools/ci_reunir_motor.py`).

**Sin juegos, sin claves, sin firmware.** Como el original, cada
jugador aporta los archivos de su propia consola; nunca salen del
iPhone y nada se descarga sin su permiso.

## Licencia

GPL-3.0-or-later (ver `LICENSE` y el aviso en `NOTICE`), como
Peanuts Native. La mitad Apple/Metal viene de nxnative (MIT, ver
`LICENSE-MIT-nxnative`) y los terceros vendored conservan cada uno
su licencia.

## Compilar

GitHub Actions (`workflow_dispatch` o push): el job dmsh compila el
traductor NativeAOT y el job build clona upstream fijado, reúne el
motor, comprueba `schema_stamp.h`, regenera `host_msl_gen.h`, pasa
los tests Rust de kits `.pnk`, compila `libpeanuts_kits.a`, el
packer (CPython/capstone/lz4) y la app en macOS, firma ad-hoc el
ejecutable con Increased Memory Limit para LiveContainer, verifica
el Mach-O y el contenido de la IPA, y sube `PeanutsNative-iOS.ipa`
(con su `.sha256`) y `build.log` como artefactos.
