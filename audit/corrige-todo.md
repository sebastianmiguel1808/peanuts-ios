# Corrige todo — tanda 41 (2026-12-27 20:52 CET)

Orden de Sebastián: «Corrige todo» + «Analiza y todo Hn». Cada frente
analizado contra el original 0.2.3-1 y el árbol antes de corregir.
Detalle con evidencia: `audit/corrige-todo/01..05-*.md`. Nada subido;
la CI de la tanda 40 sigue siendo la que manda sobre el árbol anterior.

## 1. Packer completo en dispositivo (01-packer.md)
Backend C de 6 etapas real (`PackerBackend.c/.h`, CPython en proceso,
runpy, cancelación), `tools/pack_ios.py` gemelo de `pack_android.py
--in-process` (kit firmado ECDSA P-256 verificado, permiso antes de
escribir, `patch_nso.py --target apple`, shaders por lotes vía
`dmsh_xlate_main`, `pack.tsv` target ios), tools.zip espejo de
`nxPackTools` (2070 archivos, 282 perfiles, 7,3 MiB en local).
CI: CPython 3.14.6 XCFramework oficial python.org, capstone 5.0.7 +
lz4 4.4.5 con SHA del original, zbic/cra/rwspin desde fuentes fijadas,
`build needs: dmsh-xlate-ios` y enlace NativeAOT+Python+motor con
asserts de símbolos y bundle. Harness local real verde.
Decide CI/dispositivo: estructura del XCFramework, enlace completo,
LiveContainer cargando frameworks sin firmar, build de un juego real.

## 2. Coherencia sparse + 3. Shim (02-sparse-shim.md)
`nvn_vpool.c` adaptado del mecanismo nxnative: vm_remap zero-copy en
alineado, shadow por run con dirty faults/writeback en desalineado
4 KiB/16 KiB, runs 4 MiB, unmap diferido, reserva iPhone 1 GiB.
Shim: mdi_n/mdi_stride recompuestos en OP_MULTI_DRAW, exec_rest/
sub_index reales con handles traducidos, tex_write_region con staging.
Harness ASan/UBSan: sparse 83/0 en 20/20, shim 24/0 y 20/0.
Limitación declarada: más allá de 1 GiB solo tabla de páginas (como
upstream). Decide CI + LiveContainer con el test exacto del informe.

## 4. DM_* de verdad + 5a. Overlay real (03-dm-overlay.md)
Cadena UI→env.txt→ArranqueHost→motor verificada; los ajustes amables
(fps, escala, modo, idioma…) ahora salen como DM_* con lector iOS real.
Medido: 229/662 con lector, 209 honradas, 453 sin efecto en iPhone
declaradas en fila con motivo. En vivo real vía dm_gfx_ctl_env +
dm_setting_live. Overlay sobre DmRootVC real: fps/frametime de
mtl_present_count y anillo pn_ft (present Metal ahora llama
peanuts_tick), presets HudSettings, pausa real suspend_apply, sin
°C/W fingidos. PN_AMIIBO tri-estado como el original.

## 5b. Documents + BGTask + 8. Barrido superficie (04-superficie.md)
Packs/saves en Documents/Peanuts/{packs,saves} visibles en Archivos,
migración sin pisar, importar partidas real. BGTask del feed
registrado/programado solo con permiso, declarado que LiveContainer
puede no correrlo. RetroArch/ARMSX2 implementados (ImportarMandos);
skins .pnc de imágenes declaradas no instaladas aún. Biblioteca
Jugar/Construir reales; Online corregido (apagado también en Android);
cada pantalla con veredicto fila a fila: corregida o declarada en
pantalla con motivo exacto.

## 6. amiibo/Mii/mods/companion/Local (05-amiibo-mii-mods-local.md)
amiibo: DB offline real 932 (AmiiboAPI MIT, atribución), import .bin
cifrado/descifrado, colocar/quitar contra el motor. Mii: CharInfo
0x58 real, import NFDB/zip, database.bin; render 3D declarado no
portado con evidencia (sin extracción firmware en iOS, MiiGl es GL
Android). Get mods: como el original, nunca descarga el mod; mod kits
firmados ECDSA con permiso, anti-rollback; aplicar receta declarado
pendiente de RomFS/motor. Layouts detectados (Atmosphère/Ryujinx/…).
Companion: validación .dsmod espejo, panel real en juego, instalación
a packs/peanuts; módulo android-arm64 declarado no cargable en iOS.
Local: Bonjour real, TXT v1 exacto, código Crockford, DM_UID válido,
DM_COOP* al arranque solo con sala armada.

## Integración cruzada
ajustesGlobales desde PaginaJuego y biblioteca; DM_MII_DB/DM_COOP*
antes de líneas del jugador; raíces -Wl,-u amiibo; AreaCompanion
conectado; workflow con ambos cambios (packer + assert BGTask);
manifiesto 3571 archivos/97 propios, --check OK; ci-repo 185 archivos
8,23 MiB, simulación reunir+--check+diff vacío.

## Sigue abierto, declarado sin fingir
- CI de esta tanda: Swift/Metal/NativeAOT+Python enlazados no compilan
  en esta VM; primera CI decide (10 análisis por fallo).
- Dispositivo: abrir en LiveContainer, sonda JIT/memoria, build de un
  juego pequeño, coherencia sparse en juego real, overlay/pausa.
- Skins .pnc de imágenes, render Mii 3D, aplicar recetas mod kit,
  módulo companion iOS, tarjeta amiibo automática 0,4 s, selector de
  carpeta externa de partidas, importar .zip de pack con verificación.
- 453 DM_* sin lector iOS: declarados en pantalla, no honrados.
