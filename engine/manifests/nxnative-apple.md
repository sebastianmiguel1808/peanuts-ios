# Manifiesto: mitad Apple/Metal de nxnative -> engine/apple/

Origen: `upstream/nxnative/` (clon del 2026-12-26; fijar versión al
copiar y no perseguir upstream durante el port).
Estado: **COPIADO en tanda 5 (2026-12-27)** con autorización expresa
de Sebastián. Licencia MIT conservada. Front iOS real localizado en
`dm/ios/Sources/front_ios.m` y copiado a `engine/apple/front/`.

Ojo: la auditoría anterior (`audit/motor-ios.md`) describía la mitad
borrada por Peanuts el 2026-12-09 con nombres de entonces
(`plat_apple.h`, `nvn_mtl.m`, `host_msl.m`, `nvn_deswizzle_gpu.m`,
`memstat.m`). En el nxnative actual esos nombres han derivado: no hay
`plat_apple.h` en `dm/host/` y el código Apple vive disperso
(`front_mac.m`, `haptics_apple.m`, `pad_apple.h`, `motion_apple.h`,
`hle_ssl_apple.m`, `save_sync_apple.m`, `web_apple.m`, `memstat.m`…),
muy orientado a Mac. La lista de abajo es archivo a archivo sobre el
árbol real leído, no sobre la foto de diciembre.

## Reponer (destino engine/apple/)

| Origen | Destino | Para qué |
|---|---|---|
| `dm/gfx/nvn/nvn_mtl.m`, `nvn_mtl.h` | `engine/apple/gfx/nvn/` | Backend Metal de NVN: pools como buffers Metal sobre memoria guest, texturas BC, PSO, present en CAMetalLayer, MetalFX |
| `dm/gfx/nvn/nvn_refl.m/.h`, `host_msl.m/.h`, `nvn_owner.m/.h`, `nvn_gpuarchiver.m/.h` | `engine/apple/gfx/nvn/` | Reflexión, MSL del host, propiedad de recursos, archivo GPU/PSO |
| `dm/gfx/nvn/*.inc`, cabeceras `nvn_*.h` solo-Metal | `engine/apple/gfx/nvn/` | Solo las que el backend Metal incluya; las duplicadas con Peanuts se resuelven en el drift, no se copian dos veces |
| `dm/gfx/msl/*.metal` | `engine/apple/gfx/msl/` | Kernels Metal del host (present, clear, copy, deswz, draw_tex, fgwarp…) |
| `dm/gfx/tex/nvn_deswizzle_gpu.m/.h`, `nvn_fmt_mtl.c/.h` | `engine/apple/gfx/tex/` | Deswizzle en GPU y formatos Metal |
| `dm/gfx/gl/hle_gl.m`, `gl_aliases.h` | `engine/apple/gfx/gl/` | Juegos OpenGL guest -> Metal; sin esto esos perfiles quedan fuera también en iOS |
| `dm/gfx/vk/hle_vk.m`, `vk_spirv.cpp/.h` | `engine/apple/gfx/vk/` | Juegos Vulkan guest -> Metal (SPIR-V a MSL) |
| `dm/host/memstat.m` | `engine/apple/host/` | Estadísticas de memoria del host |
| `dm/host/haptics_apple.m/.h`, `motion_apple.h`, `pad_apple.h`, `pad_switch2_apple.m/.h` | `engine/apple/host/` | Háptica, movimiento y mandos Apple (recortar lo solo-Mac al copiar) |
| `dm/host/hle_ssl_apple.m`, `ssl_backend.h`, `web_apple.m`, `lan_discovery.m`, `save_sync_apple.m` | `engine/apple/host/` | SSL/web Apple, descubrimiento LAN, sync de partidas. Online sigue apagado como en el original |
| Front iOS / DmIOS | `engine/apple/front/` | **Sin archivo único localizado por lectura plana**: `dm/host/front.h` + `front_mac.m` son Mac; la GUI Swift vive en `gui/Sources/NxNativeGUI` + `NxNativeCore` y el empaquetado iOS en scripts. Hay que inventariar el front iOS real (CAMetalLayer, teclado software, táctil, GameController, ciclo de vida) antes de copiar nada de aquí; en Peanuts iOS se funde como vista dentro de la app biblioteca |
| Audio CoreAudio/AAC | `engine/apple/host/` | `hle_audio.c` es común (Peanuts); el sumidero Apple hay que localizarlo en el árbol actual (`audio_input*.m` es entrada y Mac). AAC por AudioToolbox; H.264 ya está en Peanuts (`hle_movie_avc.c`) |
| Cadena de shaders Metal: `dm/gfx/tools/dmsh_*.py`, `dmsh_pull.metal`, `dm/gfx/nvn/dmsh_abi.h`, `dmsh_chain.h`, `dm/gfx/tools/dmsh_chain.lock`, `spirv_cross_bin/`, `dmsh_xlate/` | `engine/apple/tools/` (fuera del IPA salvo lo que corra en el iPhone) | SPIR-V -> SPIRV-Cross -> MSL -> Metal. Reconciliar `DMSH_CHAIN` con Peanuts antes de usar tablas de perfil |
| `dm/tools/patch_nso.py` (target apple) | referencia | El rewriter de Peanuts ya soporta `--target apple`; no se duplica, se verifica que ambos coinciden |

## No reponer / fuera de alcance del original

- Núcleo duplicado de nxnative (`dm/host/hle_*.c`, `loader.c`, `main.c`,
  `thread.c`, `crash.c`, `probe.c`, `entry.S`, `dm/gfx/nvn/nvn_*.c`
  comunes): la base es Peanuts 0.2.3; de nxnative solo entra lo Apple.
  Copiar ambos árboles tal cual colisiona en decenas de nombres.
- Solo-Mac: `front_mac.m`, `front_mac_*.h`, `err_dialog_mac.h`,
  `modal_alert_mac.h`, `user_select_mac.h`, `audio_input_mac.m`,
  `audio_input_dualsense_mac.m`, `dualsense_mic_mac.c`, `pad_*_mac.h`,
  `motion_pro_mac.h`, `home_quit_mac.h`, `kbd_hid_mac.h`.
- Fuera del original Switch 1: `arm32*`, `switch2_proto.h`,
  `hle_arm32.c` y perfiles Switch 2 de `dm/games/` (Peanuts es Switch 1;
  Elden Ring Tarnished no entra por aquí).
- `dm/games/**` de nxnative: no se duplican perfiles; mandan los de
  Peanuts vía kits (ver `../README.md`).
- Tests (`dm/host/tests/**`, `dm/gfx/tests/**`): referencia para CI,
  no entran al IPA.
